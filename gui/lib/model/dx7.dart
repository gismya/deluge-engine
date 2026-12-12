import 'dart:async';
import 'dart:collection';

import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/backend/commands.dart';
import 'package:deluge_engine_gui/model/editor_model.dart';
import 'package:deluge_engine_gui/model/samples.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:flutter/foundation.dart';

/// The card folder DX7 banks live in, where the firmware's DX7 browser
/// opens (spec-v2 §13.4).
const String kDx7Folder = 'DX7';

/// The note a loaded voice plays in a Synth: C3 (spec-v2 §13.4).
const int kDx7TryNote = 60;

/// How long the note a load plays sounds.
const Duration kDx7TryLength = Duration(milliseconds: 900);

/// The prefix of the DX7 voice's Settings: only oscillator 1 can be DX7
/// (spec-v2 §13.4).
const String kDx7Patch = 'osc1.dx7patch';

/// Whether card [name] is a DX7 bank file.
bool isDx7BankFile(String name) => name.toLowerCase().endsWith('.syx');

/// A voice loaded from a bank this session: which bank, which voice and the
/// name it had.
@immutable
class Dx7Source {
  const Dx7Source(this.path, this.index, this.name);

  /// The bank's card path, `DX7/…`.
  final String path;

  /// The voice, 0 to 31.
  final int index;

  /// Its name as the bank listed it.
  final String name;
}

/// Load from a bank… (spec-v2 §13.4): the folder of banks shown and the
/// bank whose voices show.
@immutable
class Dx7Picker {
  const Dx7Picker({required this.folder, this.bank});

  /// The card folder listed, `DX7/…`.
  final String folder;

  /// The bank shown, or null for the folder's first.
  final String? bank;
}

/// The DX7 voice in the editor (spec-v2 §13.4): its banks' voice names,
/// the bank picker that replaces the editing area, the operator shown, and
/// which bank voice the shown sound plays. [EditorModel] owns it.
///
/// `ListDx7Bank` gets one reply per request in the order sent, beside
/// `ListFolder` and `GetWaveform` (spec-v2 §10.9): replies are matched to
/// the oldest ask waiting.
class Dx7Model extends ChangeNotifier {
  Dx7Model(this.editor);

  final EditorModel editor;
  Backend get backend => editor.backend;

  bool _disposed = false;

  bool get _canAsk =>
      !_disposed &&
      backend.status == BackendStatus.running &&
      backend.capabilities.contains(Capabilities.dx7Banks);

  /// Whether the Engine reads DX7 banks (capability `dx7_banks`).
  bool get offered => backend.capabilities.contains(Capabilities.dx7Banks);

  // ---- Banks ----

  final Map<String, List<String>> _banks = {};
  final Map<String, String> _bankErrors = {};
  final ListQueue<String> _asks = ListQueue();

  /// Bank [path]'s voice names, or null until they come (they are asked
  /// for then).
  List<String>? bank(String path) {
    final names = _banks[path];
    if (names == null &&
        !_bankErrors.containsKey(path) &&
        !_asks.contains(path) &&
        _canAsk) {
      _asks.add(path);
      unawaited(
        backend.listDx7Bank(path).catchError((Object e) {
          _asks.remove(path);
        }),
      );
    }
    return names;
  }

  /// Why bank [path] couldn't be read, or null.
  String? bankError(String path) => _bankErrors[path];

  /// Takes a `Dx7Bank` or an `ErrorReply{list_dx7_bank}`.
  void handleEvent(pb.FromEngine msg) {
    if (_disposed) return;
    switch (msg.whichKind()) {
      case pb.FromEngine_Kind.dx7Bank:
        final b = msg.dx7Bank;
        _asks.remove(b.path);
        _banks[b.path] = [for (final n in b.names) n.trimRight()];
        _bankErrors.remove(b.path);
      case pb.FromEngine_Kind.error:
        if (msg.error.answers != pb.ToEngine_Kind.listDx7Bank) return;
        if (_asks.isEmpty) return;
        _bankErrors[_asks.removeFirst()] = msg.error.message;
      default:
        return;
    }
    notifyListeners();
  }

  /// The card changed: its banks may have too.
  void cardChanged() {
    _banks.clear();
    _bankErrors.clear();
    notifyListeners();
  }

  /// The Engine restarted: its asks are lost.
  void reset() {
    _asks.clear();
    _noteOff?.cancel();
    _noteOff = null;
    notifyListeners();
  }

  // ---- Load from a bank… ----

  Dx7Picker? _picker;

  /// The bank picker, or null when it is closed.
  Dx7Picker? get picker => _picker;

  /// Opens the bank picker for the shown sound's oscillator 1: at the bank
  /// its voice came from this session, else the `DX7` folder's first bank.
  /// The sample browser closes: both take the editing area.
  void openPicker() {
    final from = loaded;
    editor.samples.closeBrowser();
    editor.slicer.close();
    _picker = Dx7Picker(
      folder: from == null ? kDx7Folder : folderOf(from.path),
      bank: from?.path,
    );
    notifyListeners();
  }

  void closePicker() {
    if (_picker == null) return;
    _picker = null;
    notifyListeners();
  }

  /// Lists card folder [folder] (a subfolder of `DX7`, or back up).
  void goTo(String folder) {
    if (_picker == null) return;
    _picker = Dx7Picker(folder: folder);
    notifyListeners();
  }

  /// Shows bank [path]'s voices.
  void pickBank(String path) {
    final p = _picker;
    if (p == null || p.bank == path) return;
    _picker = Dx7Picker(folder: p.folder, bank: path);
    notifyListeners();
  }

  /// The bank the picker shows: the one picked, else the first in
  /// [listing].
  String? shownBank(pb.FolderListing? listing) {
    final p = _picker;
    if (p == null) return null;
    if (p.bank != null) return p.bank;
    for (final f in listing?.files ?? const <pb.FileEntry>[]) {
      if (isDx7BankFile(f.name)) return '${p.folder}/${f.name}';
    }
    return null;
  }

  // ---- The loaded voice ----

  /// The bank voice each target (a Synth, or a drum's prefix) loaded last
  /// this session.
  final Map<String, Dx7Source> _loaded = {};

  String get _target => editor.drum == null ? '' : 'drum ${editor.drum}';

  /// The bank voice the shown sound's oscillator 1 plays, while its name
  /// is still the one loaded (an undo or an edit of the name forgets it).
  Dx7Source? get loaded {
    final from = _loaded[_target];
    if (from == null) return null;
    final name = (editor.value('$kDx7Patch.name')?.text ?? '').trimRight();
    return name == from.name ? from : null;
  }

  /// The sound changed: no voice of it came from a bank yet.
  void soundOpened() {
    _loaded.clear();
    _op = 1;
    closePicker();
  }

  /// Loads voice [index] of the picker's bank into oscillator 1, one undo
  /// step, and plays it: C3 in a Synth, the drum's own note in a Kit.
  Future<void> load(String path, int index) async {
    final names = _banks[path];
    final name = names != null && index < names.length ? names[index] : '';
    final target = _target;
    final drum = editor.drum;
    await editor.loadDx7Patch(
      path,
      index,
      then: (_) {
        _loaded[target] = Dx7Source(path, index, name);
        editor.onStatus?.call(
          'Oscillator 1 plays ${name.isEmpty ? 'voice ${index + 1}' : name}, '
          'voice ${index + 1} of ${sampleFileName(path)}',
        );
        notifyListeners();
        unawaited(_try(drum == null ? kDx7TryNote : kFirstDrumNote + drum));
      },
    );
  }

  Timer? _noteOff;
  int? _noteOn;

  /// Plays [note] for [kDx7TryLength]; a new load cuts the last one off.
  Future<void> _try(int note) async {
    if (_disposed) return;
    _noteOff?.cancel();
    final last = _noteOn;
    if (last != null) await editor.playNote(last, on: false);
    _noteOn = note;
    await editor.playNote(note, on: true, velocity: 100);
    if (_disposed) return;
    _noteOff = Timer(kDx7TryLength, () {
      _noteOff = null;
      final on = _noteOn;
      _noteOn = null;
      if (on != null && !_disposed) unawaited(editor.playNote(on, on: false));
    });
  }

  // ---- The operator shown ----

  int _op = 1;

  /// The operator whose envelope and settings show, 1 to 6.
  int get op => _op;

  void selectOp(int k) {
    if (k < 1 || k > 6 || k == _op) return;
    _op = k;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _noteOff?.cancel();
    super.dispose();
  }
}
