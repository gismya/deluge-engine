import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:fixnum/fixnum.dart';

/// A Deluge on the end of the fake's MIDI port (spec-v2 §7.2, §11.12): it
/// answers `SendToDeluge` as serve's sender does, with `SendClash`,
/// `SendProgress` and `SendDone`, and keeps the files sent to it.
class FakeDeluge {
  FakeDeluge(this._emit);

  final void Function(pb.FromEngine) _emit;

  /// The bytes every fake send has.
  static const int fileBytes = 7400;

  /// The files on the Deluge's card, as card paths. Paths compare without
  /// case, as FAT does.
  final Set<String> files = <String>{};

  /// When set, the next send fails with this error (after its first block).
  String? nextError;

  /// When `true`, a send stops after its first `SendProgress` until
  /// [release] (or a `CancelSend`).
  bool hold = false;

  _Held? _held;

  /// The id of the send [hold] holds.
  String? get heldId => _held?.id;

  bool _has(String path) =>
      files.any((f) => f.toLowerCase() == path.toLowerCase());

  /// Answers [s]. [port] is the port `SetDevices` named ('' for Auto) and
  /// [ports] the ones `Devices` lists.
  void send(
    pb.SendToDeluge s, {
    required String port,
    required List<String> ports,
  }) {
    if (port.isEmpty && ports.isEmpty) {
      _done(
        s.id,
        ok: false,
        error: 'no Deluge found: no MIDI port has "Deluge" in its name',
      );
      return;
    }
    if (port.isNotEmpty && !ports.contains(port)) {
      _done(s.id, ok: false, error: "no MIDI port named '$port' is there now");
      return;
    }
    var path = s.path;
    if (_has(path)) {
      switch (s.onClash) {
        case pb.SendToDeluge_OnClash.REPLACE:
          break;
        case pb.SendToDeluge_OnClash.KEEP_BOTH:
          path = _keepBothName(path);
        default:
          _emit(
            pb.FromEngine(
              sendClash: pb.SendClash(id: s.id, path: s.path),
            ),
          );
          return;
      }
    }
    _progress(s.id, fileBytes ~/ 2);
    if (hold) {
      _held = _Held(s.id, path);
      return;
    }
    _finish(s.id, path);
  }

  /// Lets the held send finish.
  void release() {
    final h = _held;
    if (h == null) return;
    _held = null;
    _finish(h.id, h.path);
  }

  /// `CancelSend` (spec-v2 §7.2): the held send stops and its partial file
  /// goes.
  void cancel(String id) {
    if (_held?.id != id) return;
    _held = null;
    _done(id, ok: false, error: 'cancelled; partial file removed');
  }

  void _finish(String id, String path) {
    final error = nextError;
    if (error != null) {
      nextError = null;
      _done(id, ok: false, error: error);
      return;
    }
    _progress(id, fileBytes);
    files.add(path);
    _done(id, ok: true, delugePath: path);
  }

  /// The first of `<name> 2.XML`, `<name> 3.XML`, … the Deluge doesn't have.
  String _keepBothName(String path) {
    final dot = path.lastIndexOf('.');
    final stem = dot < 0 ? path : path.substring(0, dot);
    final ext = dot < 0 ? '' : path.substring(dot);
    for (var n = 2; ; n++) {
      final candidate = '$stem $n$ext';
      if (!_has(candidate)) return candidate;
    }
  }

  void _progress(String id, int done) => _emit(
    pb.FromEngine(
      sendProgress: pb.SendProgress(
        id: id,
        doneBytes: Int64(done),
        totalBytes: Int64(fileBytes),
      ),
    ),
  );

  void _done(
    String id, {
    required bool ok,
    String error = '',
    String delugePath = '',
  }) => _emit(
    pb.FromEngine(
      sendDone: pb.SendDone(
        id: id,
        ok: ok,
        error: error,
        delugePath: delugePath,
      ),
    ),
  );
}

class _Held {
  _Held(this.id, this.path);

  final String id;
  final String path;
}
