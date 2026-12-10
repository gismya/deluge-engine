import 'dart:async';

import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/model/editor_model.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:flutter/foundation.dart';

/// What the Deluge does with a preset it already has loaded (spec-v2 §7.2).
const String kSentNote =
    'A preset the Deluge already has loaded keeps its old version until you '
    'load it again.';

/// How a [DelugeSend.send] ended.
enum SendEnd {
  /// The file is on the Deluge, at [SendOutcome.delugePath].
  sent,

  /// The Deluge has a file at that path: ask Replace or Keep both, then send
  /// again with the answer (spec-v2 §7.2 step 2).
  clash,

  /// The Engine reported an error ([SendOutcome.error]).
  failed,

  /// Nothing was sent: no file, or a send is under way.
  refused,

  /// The Engine went away before it answered.
  abandoned,
}

/// The end of one [DelugeSend.send].
class SendOutcome {
  const SendOutcome(
    this.end, {
    this.path = '',
    this.delugePath = '',
    this.error = '',
    this.withoutEdits = false,
  });

  final SendEnd end;

  /// The card path asked for.
  final String path;

  /// Where the file landed on the Deluge (Keep both may rename it).
  final String delugePath;
  final String error;

  /// The send went out without the sound's unsaved edits (the saved file).
  final bool withoutEdits;
}

/// Send to Deluge (spec-v2 §7, §11.11): sends the Editor sound's saved file
/// to the same path on a Deluge, one send at a time, and follows its
/// `SendProgress`, `SendClash` and `SendDone`.
///
/// [AppModel] owns it and hands it those messages ([handleEvent]).
class DelugeSend extends ChangeNotifier {
  DelugeSend({required this.backend, required this.editor, this.onStatus});

  final Backend backend;
  final EditorModel editor;

  /// Shows a line in the status bar (the app's, through [AppModel]).
  final void Function(String message, {bool error})? onStatus;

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

  /// A send is under way.
  bool get busy => _id != null;

  /// How far the send under way is, 0 to 1 (0 before its first
  /// `SendProgress`).
  double get progress => _total <= 0 ? 0 : (_done / _total).clamp(0, 1);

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
    if (busy || file.isEmpty) return SendOutcome(SendEnd.refused, path: file);
    final id = 'send-${++_next}';
    _id = id;
    _path = file;
    _withoutEdits = resend?.withoutEdits ?? editor.edited;
    _savedSince = false;
    _done = 0;
    _total = 0;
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
        notifyListeners();
      case pb.FromEngine_Kind.sendClash:
        final c = msg.sendClash;
        if (c.id != _id) return;
        _status('${c.path} is already on the Deluge');
        // The resend asks for the same path as this send, not the Engine's
        // normalised one.
        _end(
          SendOutcome(SendEnd.clash, path: _path, withoutEdits: _withoutEdits),
        );
      case pb.FromEngine_Kind.sendDone:
        final d = msg.sendDone;
        if (d.id != _id) return;
        if (d.ok) {
          _sentPath = _savedSince ? null : _path;
          _sentTo = d.delugePath.isNotEmpty ? d.delugePath : _path;
          final what = _withoutEdits
              ? 'the saved file $_sentTo, without the unsaved edits'
              : _sentTo;
          _status('Sent $what. $kSentNote');
          _end(
            SendOutcome(
              SendEnd.sent,
              path: _path,
              delugePath: _sentTo,
              withoutEdits: _withoutEdits,
            ),
          );
        } else {
          final error = d.error.isNotEmpty ? d.error : 'the send failed';
          failed(error);
        }
      default:
        return;
    }
  }

  /// The send under way failed: `SendDone{ok: false}`, or an `ErrorReply`
  /// for `send_to_deluge`. The error shows in the status line.
  void failed(String error) {
    if (!busy) return;
    _status("Couldn't send $_path to the Deluge: $error", error: true);
    _end(
      SendOutcome(
        SendEnd.failed,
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

  /// The user cancelled a clash's question: nothing was sent.
  void notSent(String path) =>
      _status('Not sent: $path is already on the Deluge');

  /// The Engine restarted, crashed or stopped: the send under way ends, and
  /// so does the one shown as sent.
  void abandon() {
    _sentPath = null;
    if (!busy) {
      notifyListeners();
      return;
    }
    _end(SendOutcome(SendEnd.abandoned, path: _path));
  }

  void _end(SendOutcome outcome) {
    _id = null;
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
      waiting.complete(SendOutcome(SendEnd.abandoned, path: _path));
    }
    super.dispose();
  }
}
