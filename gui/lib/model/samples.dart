import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/backend/commands.dart';
import 'package:deluge_engine_gui/model/editor_model.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:flutter/foundation.dart';

/// The card folder samples live under (spec-v2 §13.2).
const String kSamplesFolder = 'SAMPLES';

/// Where Choose… opens for a wavetable without a file (spec-v2 §13.4).
const String kWavetablesFolder = 'SAMPLES/WAVETABLES';

/// Where Add sample… copies a file (spec-v2 §13.3).
const String kImportedFolder = 'SAMPLES/IMPORTED';

/// The four markers' names after `osc<n>.zone.`, in their order on the
/// waveform (`MarkerType` START, LOOP_START, LOOP_END, END; spec-v2 §13.2).
const List<String> kSampleMarkers = [
  'startSamplePos',
  'startLoopPos',
  'endLoopPos',
  'endSamplePos',
];

/// How many waveforms the app keeps; the oldest asked for goes first.
const int _kWaveformsKept = 300;

/// What the sample browser is for (spec-v2 §13.2, §13.3).
enum BrowserMode {
  /// Use this sample: assigns it to an oscillator of the shown sound.
  assign,

  /// Use this wavetable: a Wavetable oscillator's file (spec-v2 §13.4).
  wavetable,

  /// New Kit from a sample: Make a Kit opens a one-drum Kit that plays it.
  newKit,
}

/// The sample browser, in the editing area (spec-v2 §13.0): a card folder,
/// the file highlighted, and after Add sample… the file it added.
@immutable
class SampleBrowser {
  const SampleBrowser({
    required this.mode,
    required this.osc,
    required this.folder,
    this.highlighted,
    this.added,
    this.message,
  });

  final BrowserMode mode;

  /// The oscillator Use this sample assigns (1 or 2).
  final int osc;

  /// The card folder shown, `SAMPLES/…`.
  final String folder;

  /// The card path of the file highlighted, or null.
  final String? highlighted;

  /// The card path Add sample… copied in and assigned (tagged Added).
  final String? added;

  /// What Add sample… did, shown over the list.
  final String? message;

  SampleBrowser copyWith({
    String? folder,
    String? highlighted,
    bool clearHighlight = false,
    String? added,
    String? message,
    bool clearAdded = false,
  }) => SampleBrowser(
    mode: mode,
    osc: osc,
    folder: folder ?? this.folder,
    highlighted: clearHighlight ? null : highlighted ?? this.highlighted,
    added: clearAdded ? null : added ?? this.added,
    message: clearAdded ? null : message ?? this.message,
  );
}

/// Picks a WAV or AIFF elsewhere on the computer (injectable in tests).
abstract class SampleFilePicker {
  Future<String?> pickSample();
}

/// macOS's open panel through `osascript`, as the card folder picker does
/// (the app isn't sandboxed).
class PlatformSampleFilePicker implements SampleFilePicker {
  const PlatformSampleFilePicker();

  @override
  Future<String?> pickSample() async {
    if (!Platform.isMacOS) return null;
    final result = await Process.run('osascript', [
      '-e',
      'POSIX path of (choose file with prompt "Add a sample (WAV or AIFF)" '
          'of type {"public.audio"})',
    ]);
    if (result.exitCode != 0) return null;
    final chosen = (result.stdout as String).trim();
    return chosen.isEmpty ? null : chosen;
  }
}

/// A file's name from its path, `SAMPLES/Hats/Hat 1.wav`: `Hat 1.wav`.
String sampleFileName(String path) => path.substring(path.lastIndexOf('/') + 1);

/// A path's folder, `SAMPLES/Hats/Hat 1.wav`: `SAMPLES/Hats`.
String folderOf(String path) {
  final slash = path.lastIndexOf('/');
  return slash < 0 ? '' : path.substring(0, slash);
}

/// Why an import's card name differs from host file [host]'s: ` ("X" was
/// taken)` when the Engine added a number, else ` (saved as "Y")` (the
/// card's characters, an extension); nothing when they match.
String importRenameNote(String host, String path) {
  final from = sampleFileName(host), to = sampleFileName(path);
  if (from.toUpperCase() == to.toUpperCase()) return '';
  final dot = from.lastIndexOf('.');
  final stem = RegExp.escape(dot < 0 ? from : from.substring(0, dot));
  final ext = RegExp.escape(dot < 0 ? '' : from.substring(dot));
  final numbered = RegExp('^$stem [0-9]+$ext\$', caseSensitive: false);
  return numbered.hasMatch(to) ? ' ("$from" was taken)' : ' (saved as "$to")';
}

/// The editor's samples (spec-v2 §13.2, §13.3): card folders and waveforms
/// from the Engine, the sample browser, Add sample… and the sample panel's
/// view state. [EditorModel] owns it; edits go through it.
///
/// `ListFolder` and `GetWaveform` each get one reply per request, in the
/// order sent (spec-v2 §10.8): their replies are matched to the oldest ask
/// waiting. Asks go out lazily, when a view first asks for a folder or a
/// waveform, and each is asked once until the card changes.
class SamplesModel extends ChangeNotifier {
  SamplesModel(this.editor);

  final EditorModel editor;
  Backend get backend => editor.backend;

  /// Plays card sample [path] for [ms] (v1's `Audition`); [AppModel]
  /// sets it.
  void Function(String path, int ms)? onAudition;

  /// How long an audition of [path] plays: the file, when its length is
  /// known, from 0.6 s to 30 s.
  int _auditionMs(String path) {
    final w = _waveforms[_waveKey(path, null, null)];
    if (w == null || w.sampleRate == 0) return 2000;
    return (w.frames.toInt() * 1000 ~/ w.sampleRate).clamp(600, 30000);
  }

  void _audition(String path) => onAudition?.call(path, _auditionMs(path));

  /// Add sample…'s file picker.
  SampleFilePicker picker = const PlatformSampleFilePicker();

  bool _disposed = false;

  // ---- Folders ----

  final Map<String, pb.FolderListing> _listings = {};
  final Map<String, String> _listingErrors = {};
  final ListQueue<String> _listAsks = ListQueue();

  /// Card folder [path]'s listing, or null until it comes (it is asked for
  /// then).
  pb.FolderListing? listing(String path) {
    final l = _listings[path];
    if (l == null && !_listingErrors.containsKey(path)) _askListing(path);
    return l;
  }

  /// Why [path] couldn't be listed, or null.
  String? listingError(String path) => _listingErrors[path];

  void _askListing(String path) {
    if (_listAsks.contains(path) || !_canAsk) return;
    _listAsks.add(path);
    unawaited(
      backend.listFolder(path).catchError((Object e) {
        _listAsks.remove(path);
      }),
    );
  }

  bool get _canAsk =>
      !_disposed &&
      backend.status == BackendStatus.running &&
      backend.capabilities.contains(Capabilities.samples);

  /// Card file [path]'s size in bytes, from its folder's listing, or null.
  int? sizeOf(String path) {
    final name = sampleFileName(path).toUpperCase();
    final l = listing(folderOf(path));
    if (l == null) return null;
    for (final f in l.files) {
      if (f.name.toUpperCase() == name) return f.size.toInt();
    }
    return null;
  }

  // ---- Waveforms ----

  /// Kept oldest first, so the oldest goes when there are too many.
  final LinkedHashMap<String, pb.Waveform> _waveforms = LinkedHashMap();
  final Map<String, String> _waveformErrors = {};
  final ListQueue<String> _waveAsks = ListQueue();

  static String _waveKey(String path, int? start, int? end) =>
      '$path|${start ?? ''}|${end ?? ''}';

  /// [path]'s waveform over frames [start] to [end] (the whole file
  /// without them), or null until it comes (it is asked for then).
  pb.Waveform? waveform(String path, {int? start, int? end}) {
    final key = _waveKey(path, start, end);
    final w = _waveforms[key];
    if (w == null &&
        !_waveformErrors.containsKey(key) &&
        !_waveAsks.contains(key) &&
        _canAsk) {
      _waveAsks.add(key);
      unawaited(
        backend.getWaveform(path, start: start, end: end).catchError((
          Object e,
        ) {
          _waveAsks.remove(key);
        }),
      );
    }
    return w;
  }

  /// Why [path]'s waveform couldn't be read (an AIFF), or null.
  String? waveformError(String path) =>
      _waveformErrors[_waveKey(path, null, null)];

  // ---- Replies ----

  /// Takes a `FolderListing`, `Waveform` or `SampleImported`, or an
  /// `ErrorReply` for `list_folder`, `get_waveform` or `import_sample`.
  void handleEvent(pb.FromEngine msg) {
    if (_disposed) return;
    switch (msg.whichKind()) {
      case pb.FromEngine_Kind.folderListing:
        final l = msg.folderListing;
        _listAsks.remove(l.path);
        _listings[l.path] = l;
        _listingErrors.remove(l.path);
      case pb.FromEngine_Kind.waveform:
        final w = msg.waveform;
        // It answers the oldest ask (a whole file's echoes the file's range).
        final key = _waveAsks.isNotEmpty
            ? _waveAsks.removeFirst()
            : _waveKey(w.path, w.startFrame.toInt(), w.endFrame.toInt());
        _waveforms.remove(key);
        _waveforms[key] = w;
        while (_waveforms.length > _kWaveformsKept) {
          _waveforms.remove(_waveforms.keys.first);
        }
      case pb.FromEngine_Kind.sampleImported:
        _onImported(msg.sampleImported);
      case pb.FromEngine_Kind.error:
        switch (msg.error.answers) {
          case pb.ToEngine_Kind.listFolder:
            if (_listAsks.isEmpty) return;
            _listingErrors[_listAsks.removeFirst()] = msg.error.message;
          case pb.ToEngine_Kind.getWaveform:
            if (_waveAsks.isEmpty) return;
            _waveformErrors[_waveAsks.removeFirst()] = msg.error.message;
          case pb.ToEngine_Kind.importSample:
            _importFailed(msg.error.message);
          default:
            return;
        }
      default:
        return;
    }
    notifyListeners();
  }

  /// The card was refreshed: its folders may hold new files. With
  /// [newCard] every waveform goes too.
  void cardChanged({required bool newCard}) {
    _listings.clear();
    _listingErrors.clear();
    if (newCard) {
      _waveforms.clear();
      _waveformErrors.clear();
    }
    notifyListeners();
  }

  /// The Engine restarted: its asks are lost.
  void reset() {
    _listAsks.clear();
    _waveAsks.clear();
    final import = _import;
    _import = null;
    import?.complete(null);
    notifyListeners();
  }

  // ---- The browser ----

  SampleBrowser? _browser;

  /// The sample browser, or null when it is closed.
  SampleBrowser? get browser => _browser;

  /// The folder the browser showed last this session.
  String _lastFolder = kSamplesFolder;

  /// Opens the browser for oscillator [osc] (or New Kit from a sample), at
  /// [folder], else the folder of the file the oscillator plays, else the
  /// last folder browsed (for a wavetable, `SAMPLES/WAVETABLES`).
  void openBrowser({
    BrowserMode mode = BrowserMode.assign,
    int osc = 1,
    String? folder,
    String? highlight,
  }) {
    editor.dx7.closePicker();
    editor.slicer.close();
    final playing = mode != BrowserMode.newKit
        ? editor.value('osc$osc.fileName')?.text ?? ''
        : '';
    final at =
        folder ??
        (playing.isNotEmpty ? folderOf(playing) : null) ??
        (mode == BrowserMode.wavetable ? kWavetablesFolder : _lastFolder);
    _browser = SampleBrowser(
      mode: mode,
      osc: osc,
      folder: at,
      highlighted: highlight ?? (playing.isNotEmpty ? playing : null),
    );
    _lastFolder = at;
    notifyListeners();
  }

  /// Closes the browser when it chooses for the shown sound (another sound
  /// opened, or Kit FX shown).
  void closeAssigning() {
    if (_browser != null && _browser!.mode != BrowserMode.newKit) {
      closeBrowser();
    }
  }

  void closeBrowser() {
    if (_browser == null) return;
    _browser = null;
    notifyListeners();
  }

  /// Shows card folder [folder] (a breadcrumb or a folder row).
  void goTo(String folder) {
    final b = _browser;
    if (b == null) return;
    _browser = b.copyWith(folder: folder);
    _lastFolder = folder;
    notifyListeners();
  }

  /// Highlights file [path], shows its waveform and plays it.
  void highlight(String path) {
    final b = _browser;
    if (b == null) return;
    _browser = b.copyWith(highlighted: path);
    notifyListeners();
    _audition(path);
  }

  /// Plays the highlighted file again.
  void playAgain() {
    final path = _browser?.highlighted;
    if (path != null) _audition(path);
  }

  /// Use this sample (or wavetable): sets the oscillator's file to the
  /// highlighted one, an edit and one undo step (spec-v2 §13.2, §13.4),
  /// and closes the browser.
  Future<void> useHighlighted() async {
    final b = _browser;
    final path = b?.highlighted;
    if (b == null || path == null || b.mode == BrowserMode.newKit) return;
    final target = _targetName(b.osc);
    _browser = null;
    notifyListeners();
    // Said once the Engine took it: a refusal says why instead.
    await assign(
      b.osc,
      path,
      then: () => editor.onStatus?.call(
        '$target plays '
        '${b.mode == BrowserMode.wavetable ? 'the wavetable ' : ''}'
        '${sampleFileName(path)}',
      ),
    );
  }

  /// Sets oscillator [osc]'s file (in a Kit, the shown drum's) to card
  /// [path]: an edit, so one undo step. [then] runs when the Engine has
  /// taken it.
  Future<void> assign(int osc, String path, {void Function()? then}) {
    // The drum it goes to, named now: another may be shown by the reply.
    final d = editor.drum;
    final name = d == null
        ? 'osc$osc.fileName'
        : 'soundSources.$d.osc$osc.fileName';
    return editor.setValue(
      'osc$osc.fileName',
      pb.Value(text: path),
      then: then == null
          ? null
          : (reply) {
              if (!reply.errors.any((e) => e.name == name)) then();
            },
    );
  }

  /// What plays a sample assigned now: the drum on its note, or the
  /// oscillator.
  String _targetName(int osc) {
    final d = editor.drum;
    return d != null ? 'The drum on ${drumNoteName(d)}' : 'Oscillator $osc';
  }

  // ---- Add sample… (spec-v2 §13.3) ----

  Completer<pb.SampleImported?>? _import;

  /// Whether an import waits for its reply.
  bool get importing => _import != null;

  /// Add sample…: picks a file on the computer, copies it into the card's
  /// `SAMPLES/IMPORTED/`, assigns it to oscillator [osc] and opens the
  /// browser there with it highlighted and tagged Added.
  Future<void> addSample({int osc = 1}) async {
    if (importing || !_canAsk) return;
    final host = await picker.pickSample();
    if (host == null || _disposed) return;
    final wait = _import = Completer<pb.SampleImported?>();
    notifyListeners();
    try {
      await backend.importSample(host);
    } catch (e) {
      _importFailed('$e');
    }
    final done = await wait.future;
    if (done == null || _disposed) return;
    if (!done.ok) {
      editor.onStatus?.call(
        "Couldn't add ${sampleFileName(host)}: ${done.error}",
        error: true,
      );
      return;
    }
    final path = done.cardPath;
    final target = _targetName(osc);
    final plays = '${target[0].toLowerCase()}${target.substring(1)} plays it';
    _listings.remove(folderOf(path));
    _listingErrors.remove(folderOf(path));
    final mode = _browser?.mode == BrowserMode.newKit
        ? BrowserMode.newKit
        : BrowserMode.assign;
    SampleBrowser added(String message) => SampleBrowser(
      mode: mode,
      osc: osc,
      folder: folderOf(path),
      highlighted: path,
      added: path,
      message: message,
    );
    _browser = added(
      'Copied into the card folder. The original stays where it was.',
    );
    _lastFolder = folderOf(path);
    notifyListeners();
    final copied = 'Copied $host to $path${importRenameNote(host, path)}';
    editor.onStatus?.call(copied);
    // Says it plays once the Engine took it: a refusal says why instead.
    await assign(
      osc,
      path,
      then: () {
        if (_browser?.added == path) {
          _browser = added(
            'Copied into the card folder, and $plays now. The original '
            'stays where it was.',
          );
          notifyListeners();
        }
        editor.onStatus?.call('$copied, and $plays');
      },
    );
  }

  void _onImported(pb.SampleImported s) {
    final wait = _import;
    _import = null;
    wait?.complete(s);
  }

  void _importFailed(String error) {
    final wait = _import;
    if (wait == null) return;
    _import = null;
    wait.complete(pb.SampleImported(ok: false, error: error));
  }

  // ---- New Kit from a sample (spec-v2 §13.3) ----

  /// Make a Kit: opens a new unsaved Kit with one drum playing the
  /// highlighted file, on Oscillator 1. The caller has asked about
  /// unsaved edits.
  Future<void> makeKit() async {
    final b = _browser;
    final path = b?.highlighted;
    if (b == null || path == null || b.mode != BrowserMode.newKit) return;
    _browser = null;
    notifyListeners();
    await editor.openKitFromSample(path);
  }

  // ---- The sample panel's view (spec-v2 §13.2) ----

  String _marker = kSampleMarkers.first;
  int _zoom = 1;

  /// The marker a tap on the waveform places.
  String get marker => _marker;

  /// Whole (1), ×8 or ×64: the waveform's zoom around the marker.
  int get zoom => _zoom;

  void selectMarker(String marker) {
    if (_marker == marker) return;
    _marker = marker;
    notifyListeners();
  }

  void setZoom(int zoom) {
    if (_zoom == zoom) return;
    _zoom = zoom;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
