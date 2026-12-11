import 'dart:async';

import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/model/editor_model.dart';
import 'package:deluge_engine_gui/model/flow_outcome.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:flutter/foundation.dart';

export 'package:deluge_engine_gui/model/flow_outcome.dart';

/// About how fast a send goes over USB MIDI (spec-v2 §13.5): the time left
/// until the send's own rate is known.
const double kDelugeBytesPerSecond = 37000;

/// Where a send is, for the send dock and the top bar's send trigger
/// (spec-v2 §13.5).
enum SendPhase {
  /// The session is open; the Deluge is being checked for the samples.
  checking,

  /// Bytes are going.
  sending,

  /// It landed.
  sent,

  /// The user's Cancel stopped it.
  cancelled,

  /// The preset's path is on the Deluge: the Replace or Keep both question
  /// is up (spec-v2 §7.2 step 2).
  asking,

  /// The preset wasn't sent: a sample at the same path with another size or
  /// one nobody has (nothing was written), or the preset's clash left
  /// unanswered (the samples sent before it stay, [SendFlow.sentFiles]).
  notSent,

  /// It failed, or the Engine stopped.
  failed,
}

/// What the Deluge does with a preset it already has loaded (spec-v2 §7.2).
const String kSentNote =
    'A preset the Deluge already has loaded keeps its old version until you '
    'load it again.';

/// The end of one [SendFlow.send]. A [FlowEnd.clash] asks Replace or Keep
/// both, then sends again with the answer (spec-v2 §7.2 step 2).
class SendOutcome extends FlowOutcome {
  const SendOutcome(
    super.end, {
    super.path,
    this.delugePath = '',
    super.error,
    this.withoutEdits = false,
  });

  /// Where the file landed on the Deluge (Keep both may rename it).
  final String delugePath;

  /// The send went out without the sound's unsaved edits (the saved file).
  final bool withoutEdits;
}

/// Send to Deluge (spec-v2 §7, §11.11): sends the Editor sound's saved file
/// to the same path on a Deluge, one send at a time, and follows its
/// `SendProgress`, `SendClash` and `SendDone`.
///
/// [AppModel] owns it and hands it those messages ([handleEvent]).
class SendFlow extends ChangeNotifier {
  SendFlow({
    required this.backend,
    required this.editor,
    this.onStatus,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final Backend backend;
  final EditorModel editor;

  /// Shows a line in the status bar (the app's, through [AppModel]).
  final void Function(String message, {bool error})? onStatus;

  final DateTime Function() _now;

  int _next = 0;
  bool _disposed = false;

  String? _id;
  String _path = '';
  bool _withoutEdits = false;

  /// The file the send under way reads was saved over since it started: the
  /// Deluge gets the old version, so the send doesn't show as Sent.
  bool _savedSince = false;
  int _done = 0;
  int _total = 0;
  Completer<SendOutcome>? _waiting;

  /// The card path of the last send that worked, and where it landed.
  String? _sentPath;
  String _sentTo = '';

  // The send dock (spec-v2 §13.5): the send under way, or the last one,
  // until its Close.
  SendPhase? _phase;
  List<pb.SendProgress_File> _files = const [];
  int _current = 0;
  int _fileDone = 0;
  List<String> _present = const [];
  List<String> _sentFiles = const [];
  List<pb.SendDone_SizeClash> _sizeClashes = const [];
  List<String> _missing = const [];
  String? _presetClash;
  String _error = '';
  int _bytesSent = 0;
  DateTime? _bytesFrom;
  DateTime? _endedAt;
  bool _cancelling = false;

  // The session's choices (spec-v2 §13.0): not across quits.
  bool _minimized = false;
  bool _showFiles = true;

  /// A send is under way.
  bool get busy => _id != null;

  /// How far the send under way is, 0 to 1 (0 before its first
  /// `SendProgress`).
  double get progress => _total <= 0 ? 0 : (_done / _total).clamp(0, 1);

  /// The send dock's send, from its start until the dock's Close: null when
  /// there is none (spec-v2 §13.5).
  SendPhase? get phase => _phase;

  /// The send trigger shows in the top bar.
  bool get shown => _phase != null;

  /// The dock shows under the preset bar: there is a send, and the dock
  /// isn't minimized to the trigger.
  bool get dockOpen => shown && !_minimized;

  /// The dock lists the files (Hide files).
  bool get showFiles => _showFiles;

  /// The card path the send sends: the preset.
  String get path => _path;

  /// The send sends the saved file, without the sound's unsaved edits.
  bool get withoutEdits => _withoutEdits;

  /// What the send writes, in order: the samples the Deluge lacks, then the
  /// preset (E55). Empty while the Deluge is checked.
  List<pb.SendProgress_File> get files => _files;

  /// `files[current]` is being sent, with [fileDone] of its bytes.
  int get current => _current;
  int get fileDone => _fileDone;

  /// Bytes sent and to send, over every file.
  int get doneBytes => _done;
  int get totalBytes => _total;

  /// Samples the Deluge has already (same path and size): not sent.
  List<String> get present => _present;

  /// At the end: the files whole on the Deluge (after a cancel or a failure,
  /// the samples that stay there).
  List<String> get sentFiles => _sentFiles;

  /// Samples the Deluge has at another size: nothing was sent.
  List<pb.SendDone_SizeClash> get sizeClashes => _sizeClashes;

  /// Samples neither the card folder nor the Deluge has: nothing was sent.
  List<String> get missing => _missing;

  /// The preset's own clash, left unanswered: nothing was sent.
  String? get presetClash => _presetClash;

  /// A failure's error, as the Engine said it.
  String get error => _error;

  /// Every byte written, at the end.
  int get bytesSent => _bytesSent;

  /// A Cancel went to the Engine; the send stops after its current request.
  bool get cancelling => _cancelling;

  /// The samples among [files] (the preset is last).
  int get sampleCount => _files.isEmpty ? 0 : _files.length - 1;

  /// How long the bytes took (to now while they go).
  Duration get elapsed {
    final from = _bytesFrom;
    if (from == null) return Duration.zero;
    return (_endedAt ?? _now()).difference(from);
  }

  /// About how long the rest takes: [kDelugeBytesPerSecond] for the first
  /// 3 s, then blended into the send's own rate until [_rateSettles], so an
  /// early stall (a timeout and a retry) doesn't read as hours.
  Duration? get timeLeft {
    if (_phase != SendPhase.sending || _total <= 0) return null;
    var rate = kDelugeBytesPerSecond;
    final secs = elapsed.inMilliseconds / 1000;
    if (secs >= 3 && _done > 0) {
      final own = (secs / _rateSettles.inSeconds).clamp(0.0, 1.0);
      rate = own * (_done / secs) + (1 - own) * kDelugeBytesPerSecond;
    }
    if (rate <= 0) return null;
    return Duration(seconds: ((_total - _done) / rate).round());
  }

  static const Duration _rateSettles = Duration(seconds: 10);

  /// Minimizes the dock to the send trigger, or brings it back (the dock's
  /// minimize button, the trigger, ⌘⇧U).
  void toggleDock() {
    if (!shown) return;
    _minimized = !_minimized;
    notifyListeners();
  }

  /// Brings the dock back from the trigger.
  void showDock() {
    if (!shown || !_minimized) return;
    _minimized = false;
    notifyListeners();
  }

  /// Hide files, and back.
  void toggleFiles() {
    _showFiles = !_showFiles;
    notifyListeners();
  }

  /// The dock's Close, once the send has ended: the dock and the trigger go.
  void closeDock() {
    if (busy || _phase == null) return;
    _phase = null;
    notifyListeners();
  }

  /// Cancel (spec-v2 §7.2): `CancelSend`; the send stops after its current
  /// request, and its `SendDone` ends it.
  Future<void> cancel() async {
    final id = _id;
    if (id == null || _cancelling) return;
    _cancelling = true;
    _status('Cancelling the send…');
    notifyListeners();
    try {
      await backend.cancelSend(id);
    } catch (e) {
      // The Cancel never reached the Engine: the send goes on, and Cancel
      // can be tapped again.
      if (_id != id) return;
      _cancelling = false;
      _status("Couldn't cancel the send: $e", error: true);
      if (!_disposed) notifyListeners();
    }
  }

  /// The send has a file to send and none is under way: the sound has a file
  /// (spec-v2 §11.11).
  bool get canSend => editor.isOpen && editor.sourcePath.isNotEmpty && !busy;

  /// The open sound's file is on the Deluge: the last send that worked sent
  /// it. Opening another sound ends that.
  bool get sent =>
      !busy &&
      _sentPath != null &&
      editor.isOpen &&
      _sentPath!.toLowerCase() == editor.sourcePath.toLowerCase();

  /// Where the last send landed on the Deluge.
  String get sentTo => _sentTo;

  /// Sends the open sound's file. With unsaved edits it sends the saved file
  /// and says so (spec-v2 §11.11). [resend] resends a clash's file with the
  /// user's answer in [onClash]: the path the first send asked for, and its
  /// unsaved-edits note. Completes when the Engine answers.
  Future<SendOutcome> send({
    SendOutcome? resend,
    pb.SendToDeluge_OnClash onClash = pb.SendToDeluge_OnClash.ASK,
  }) async {
    final file = resend?.path ?? editor.sourcePath;
    if (busy || file.isEmpty) return SendOutcome(FlowEnd.refused, path: file);
    final id = 'send-${++_next}';
    _id = id;
    _path = file;
    _withoutEdits = resend?.withoutEdits ?? editor.edited;
    _savedSince = false;
    _done = 0;
    _total = 0;
    _phase = SendPhase.checking;
    _files = const [];
    _current = 0;
    _fileDone = 0;
    _present = const [];
    _sentFiles = const [];
    _sizeClashes = const [];
    _missing = const [];
    _presetClash = null;
    _error = '';
    _bytesSent = 0;
    _bytesFrom = null;
    _endedAt = null;
    _cancelling = false;
    final waiting = _waiting = Completer<SendOutcome>();
    _status(
      _withoutEdits
          ? 'Sending the saved file $file to the Deluge, without the unsaved '
                'edits…'
          : 'Sending $file to the Deluge…',
    );
    notifyListeners();
    try {
      await backend.sendToDeluge(id: id, path: file, onClash: onClash);
    } catch (e) {
      // The request never reached the Engine: say so, as for its errors.
      failed('$e');
    }
    return waiting.future;
  }

  /// Takes `SendProgress`, `SendClash` and `SendDone` for the send under way.
  void handleEvent(pb.FromEngine msg) {
    switch (msg.whichKind()) {
      case pb.FromEngine_Kind.sendProgress:
        final p = msg.sendProgress;
        if (p.id != _id) return;
        _done = p.doneBytes.toInt();
        _total = p.totalBytes.toInt();
        // A first SendProgress with no files: the Deluge is being checked
        // (E55).
        if (p.files.isNotEmpty) {
          _phase = SendPhase.sending;
          _files = List.unmodifiable(p.files);
          _current = p.current;
          _fileDone = p.fileDoneBytes.toInt();
          _present = List.unmodifiable(p.present);
          _bytesFrom ??= _now();
        }
        notifyListeners();
      case pb.FromEngine_Kind.sendClash:
        final c = msg.sendClash;
        if (c.id != _id) return;
        _status('${c.path} is already on the Deluge');
        // After samples, the Engine checks the preset's path again just
        // before its write (E55): every sample before it is whole on the
        // Deluge and stays there.
        if (_files.length > 1) {
          _sentFiles = List.unmodifiable([
            for (final f in _files.take(_files.length - 1)) f.path,
          ]);
        }
        _phase = SendPhase.asking;
        _presetClash = c.path;
        // The resend asks for the same path as this send, not the Engine's
        // normalised one.
        _end(
          SendOutcome(FlowEnd.clash, path: _path, withoutEdits: _withoutEdits),
        );
      case pb.FromEngine_Kind.sendDone:
        final d = msg.sendDone;
        if (d.id != _id) return;
        _sentFiles = List.unmodifiable(d.sent);
        if (d.present.isNotEmpty) _present = List.unmodifiable(d.present);
        _sizeClashes = List.unmodifiable(d.sizeClashes);
        _missing = List.unmodifiable(d.missing);
        _bytesSent = d.bytesSent.toInt();
        if (d.ok) {
          _phase = SendPhase.sent;
          _sentPath = _savedSince ? null : _path;
          _sentTo = d.delugePath.isNotEmpty ? d.delugePath : _path;
          final what = _withoutEdits
              ? 'the saved file $_sentTo, without the unsaved edits'
              : _sentTo;
          _status('Sent $what. $kSentNote');
          _end(
            SendOutcome(
              FlowEnd.done,
              path: _path,
              delugePath: _sentTo,
              withoutEdits: _withoutEdits,
            ),
          );
        } else {
          final error = d.error.isNotEmpty ? d.error : 'the send failed';
          if (_sizeClashes.isNotEmpty || _missing.isNotEmpty) {
            _phase = SendPhase.notSent;
            _status(_notSentLine());
            _end(
              SendOutcome(
                FlowEnd.failed,
                path: _path,
                error: error,
                withoutEdits: _withoutEdits,
              ),
            );
          } else if (_cancelling && error.startsWith('cancelled')) {
            _phase = SendPhase.cancelled;
            _error = error;
            _status('Send cancelled: $_path was not sent');
            _end(
              SendOutcome(
                FlowEnd.failed,
                path: _path,
                error: error,
                withoutEdits: _withoutEdits,
              ),
            );
          } else {
            failed(error);
          }
        }
      default:
        return;
    }
  }

  /// The send under way failed: `SendDone{ok: false}`, or an `ErrorReply`
  /// for `send_to_deluge`. The error shows in the status line.
  void failed(String error) {
    if (!busy) return;
    _phase = SendPhase.failed;
    _error = error;
    _status("Couldn't send $_path to the Deluge: $error", error: true);
    _end(
      SendOutcome(
        FlowEnd.failed,
        path: _path,
        error: error,
        withoutEdits: _withoutEdits,
      ),
    );
  }

  /// The app saved the sound (`SoundSaved`, G24): the Deluge holds an older
  /// version of the file, so "Sent" ends, and a send under way that started
  /// before the save doesn't show as Sent when it lands.
  void fileSaved() {
    if (busy) _savedSince = true;
    if (_sentPath == null && !busy) return;
    _sentPath = null;
    if (!_disposed) notifyListeners();
  }

  /// The user cancelled a clash's question: the preset wasn't sent (and
  /// the samples sent before the question stay, [sentFiles]).
  void notSent(String path) {
    _status('Not sent: $path is already on the Deluge');
    if (busy || _phase == null) return;
    _phase = SendPhase.notSent;
    _presetClash = path;
    _endedAt = _now();
    notifyListeners();
  }

  String _notSentLine() {
    final n = _sizeClashes.length + _missing.length;
    if (_sizeClashes.isNotEmpty && _missing.isEmpty) {
      return 'Nothing sent: $n ${n == 1 ? 'sample' : 'samples'} on the '
          'Deluge ${n == 1 ? 'has' : 'have'} the same path and another size';
    }
    return 'Nothing sent: $n ${n == 1 ? 'sample' : 'samples'} '
        "can't be sent as they are";
  }

  /// The Engine restarted, crashed or stopped: the send under way ends, and
  /// so does the one shown as sent.
  void abandon() {
    _sentPath = null;
    if (!busy) {
      notifyListeners();
      return;
    }
    _phase = SendPhase.failed;
    _error = 'the Engine stopped during the send';
    // The samples before the one under way were whole on the Deluge.
    if (_files.length > 1 && _current > 0) {
      _sentFiles = List.unmodifiable([
        for (final f in _files.take(_current)) f.path,
      ]);
      final n = _current;
      _error +=
          "; the preset wasn't sent; $n ${n == 1 ? 'sample' : 'samples'} "
          'sent before it ${n == 1 ? 'stays' : 'stay'} on the Deluge';
    }
    _end(SendOutcome(FlowEnd.abandoned, path: _path));
  }

  void _end(SendOutcome outcome) {
    _id = null;
    _endedAt = _now();
    final waiting = _waiting;
    _waiting = null;
    if (waiting != null && !waiting.isCompleted) waiting.complete(outcome);
    if (!_disposed) notifyListeners();
  }

  void _status(String message, {bool error = false}) =>
      onStatus?.call(message, error: error);

  @override
  void dispose() {
    _disposed = true;
    final waiting = _waiting;
    _waiting = null;
    if (waiting != null && !waiting.isCompleted) {
      waiting.complete(SendOutcome(FlowEnd.abandoned, path: _path));
    }
    super.dispose();
  }
}
