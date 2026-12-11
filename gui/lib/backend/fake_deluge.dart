import 'package:deluge_engine_gui/backend/fake_kit.dart';
import 'package:deluge_engine_gui/backend/fake_samples.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:fixnum/fixnum.dart';

/// A sample a preset names, and its size in the card folder (-1: the card
/// folder hasn't got it).
typedef FakeSendSample = (String path, int size);

/// The samples every fake Kit names: its drums' (spec-v2 §13.5), at the fake
/// card's sizes. A Synth names none.
List<FakeSendSample> fakeKitSamples(String presetPath) {
  if (!presetPath.toUpperCase().startsWith('KITS/')) return const [];
  return [
    for (final (_, sample) in fakeKitDrums)
      if (sample != null)
        (sample, fakeSampleFiles.firstWhere((f) => f.path == sample).size),
  ];
}

/// A Deluge on the end of the fake's MIDI port (spec-v2 §7.2, §11.12): it
/// answers `SendToDeluge` as serve's sender does (E55, §13.5), with
/// `SendProgress`, `SendClash` and `SendDone`, and keeps the files sent to
/// it.
class FakeDeluge {
  FakeDeluge(this._emit);

  final void Function(pb.FromEngine) _emit;

  /// The bytes every fake send's preset has.
  static const int fileBytes = 7400;

  /// The files on the Deluge's card, as card paths. Paths compare without
  /// case, as FAT does.
  final Set<String> files = <String>{};

  /// The sizes of [files] that have one; a file without is a preset's
  /// [fileBytes], or a sample's card-folder size.
  final Map<String, int> sizes = <String, int>{};

  /// The samples the preset at a card path names (E55): [fakeKitSamples]
  /// unless a test sets its own.
  List<FakeSendSample> Function(String presetPath) samplesOf = fakeKitSamples;

  /// When set, the next send fails with this error (after its first block).
  String? nextError;

  /// When `true`, a send stops at [holdAt] of its bytes until [release] (or
  /// a `CancelSend`).
  bool hold = false;

  /// The share of a held send's bytes sent before it holds.
  double holdAt = 0.5;

  /// When `true`, a send stops after its first `SendProgress` (no files: the
  /// Deluge is being checked) until [release].
  bool holdChecking = false;

  void Function()? _checking;
  String? _checkingId;

  /// When `true`, the preset's path turns up on the Deluge while the next
  /// send's samples go, so E55's second check, just before the preset's
  /// write, finds it: Ask gives `SendClash` (the samples stay), Keep both
  /// picks a free name again, Replace writes.
  bool clashBeforePreset = false;

  _Held? _held;

  /// The id of the send [hold] holds.
  String? get heldId => _held?.id;

  String? _find(String path) {
    for (final f in files) {
      if (f.toLowerCase() == path.toLowerCase()) return f;
    }
    return null;
  }

  bool _has(String path) => _find(path) != null;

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
    // The session is open: the Deluge is being checked.
    _emit(pb.FromEngine(sendProgress: pb.SendProgress(id: s.id)));
    if (holdChecking) {
      _checking = () => _afterChecking(s);
      _checkingId = s.id;
      return;
    }
    _afterChecking(s);
  }

  void _afterChecking(pb.SendToDeluge s) {
    // The samples first: by path and size (E55).
    final toSend = <pb.SendProgress_File>[];
    final present = <String>[];
    final clashes = <pb.SendDone_SizeClash>[];
    final missing = <String>[];
    for (final (path, size) in samplesOf(s.path)) {
      final there = _find(path);
      if (there != null) {
        final delugeSize = sizes[there] ?? size;
        if (size < 0 || delugeSize == size) {
          present.add(path);
        } else {
          clashes.add(
            pb.SendDone_SizeClash(
              path: path,
              size: Int64(size),
              delugeSize: Int64(delugeSize),
            ),
          );
        }
      } else if (size < 0) {
        missing.add(path);
      } else {
        toSend.add(pb.SendProgress_File(path: path, size: Int64(size)));
      }
    }
    if (clashes.isNotEmpty || missing.isNotEmpty) {
      final what = [
        if (clashes.isNotEmpty)
          'the Deluge has ${clashes.map((c) => c.path).join(', ')} at '
              'another size',
        if (missing.isNotEmpty)
          'neither the card folder nor the Deluge has '
              '${missing.join(', ')}',
      ].join('; ');
      _emit(
        pb.FromEngine(
          sendDone: pb.SendDone(
            id: s.id,
            ok: false,
            error: '$what; nothing was sent',
            present: present,
            sizeClashes: clashes,
            missing: missing,
          ),
        ),
      );
      return;
    }

    // Then the preset's clash.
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
    final send = _Held(s, [
      ...toSend,
      pb.SendProgress_File(path: path, size: Int64(fileBytes)),
    ], present);
    _progressTo(send, 0);
    if (hold) {
      _progressTo(send, (send.total * holdAt).round());
      _held = send;
      return;
    }
    _finish(send);
  }

  /// Lets the held send go on: past its check ([holdChecking]), or to its
  /// end ([hold]).
  void release() {
    final checking = _checking;
    if (checking != null) {
      _checking = null;
      _checkingId = null;
      holdChecking = false;
      checking();
      return;
    }
    final h = _held;
    if (h == null) return;
    _held = null;
    _finish(h);
  }

  /// `CancelSend` (spec-v2 §7.2, §13.5): the held send stops, its partial
  /// file goes, and the samples sent whole before it stay.
  void cancel(String id) {
    if (_checking != null && _checkingId == id) {
      // Stopped while the Deluge was checked: nothing was written.
      _checking = null;
      _checkingId = null;
      holdChecking = false;
      _done(id, ok: false, error: 'cancelled');
      return;
    }
    final h = _held;
    if (h?.id != id) return;
    _held = null;
    final kept = h!.whole;
    for (final f in kept) {
      files.add(f.path);
    }
    final file = h.files[h.current].path;
    final last = h.current == h.files.length - 1;
    final error = h.files.length == 1
        ? 'cancelled; partial file removed'
        : 'cancelled; partial file removed (${last ? 'the preset' : 'sample $file'}); '
              "the preset wasn't sent; ${kept.length} sample(s) sent before "
              'it stay on the Deluge';
    _emit(
      pb.FromEngine(
        sendDone: pb.SendDone(
          id: id,
          ok: false,
          error: error,
          sent: [for (final f in kept) f.path],
          present: h.present,
          bytesSent: Int64(h.done),
        ),
      ),
    );
  }

  void _finish(_Held send) {
    final error = nextError;
    if (error != null) {
      // As the Engine's failure: the samples sent whole stay.
      nextError = null;
      final kept = send.whole;
      for (final f in kept) {
        files.add(f.path);
      }
      _emit(
        pb.FromEngine(
          sendDone: pb.SendDone(
            id: send.id,
            ok: false,
            error: error,
            sent: [for (final f in kept) f.path],
            present: send.present,
            bytesSent: Int64(send.done),
          ),
        ),
      );
      return;
    }
    if (clashBeforePreset && send.files.length > 1) {
      // The samples are whole; then the preset's path is checked again.
      clashBeforePreset = false;
      final preset = send.files.length - 1;
      _progressTo(send, send.total - send.files[preset].size.toInt());
      for (final f in send.files.take(preset)) {
        files.add(f.path);
      }
      files.add(send.files[preset].path);
      switch (send.request.onClash) {
        case pb.SendToDeluge_OnClash.REPLACE:
          break;
        case pb.SendToDeluge_OnClash.KEEP_BOTH:
          send.files[preset] = pb.SendProgress_File(
            path: _keepBothName(send.request.path),
            size: send.files[preset].size,
          );
        default:
          _emit(
            pb.FromEngine(
              sendClash: pb.SendClash(id: send.id, path: send.request.path),
            ),
          );
          return;
      }
    }
    _progressTo(send, send.total);
    for (final f in send.files) {
      files.add(f.path);
    }
    _emit(
      pb.FromEngine(
        sendDone: pb.SendDone(
          id: send.id,
          ok: true,
          delugePath: send.files.last.path,
          sent: [for (final f in send.files) f.path],
          present: send.present,
          bytesSent: Int64(send.total),
        ),
      ),
    );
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

  /// A `SendProgress` with [done] of [send]'s bytes sent.
  void _progressTo(_Held send, int done) {
    send.done = done;
    var before = 0;
    var current = 0;
    while (current < send.files.length - 1 &&
        before + send.files[current].size.toInt() <= done) {
      before += send.files[current].size.toInt();
      current++;
    }
    send.current = current;
    _emit(
      pb.FromEngine(
        sendProgress: pb.SendProgress(
          id: send.id,
          doneBytes: Int64(done),
          totalBytes: Int64(send.total),
          files: send.files,
          current: current,
          fileDoneBytes: Int64(done - before),
          present: send.present,
        ),
      ),
    );
  }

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

/// A send under way: what it writes, and how far it is.
class _Held {
  _Held(this.request, this.files, this.present);

  final pb.SendToDeluge request;
  String get id => request.id;
  final List<pb.SendProgress_File> files;
  final List<String> present;
  int done = 0;
  int current = 0;

  int get total => files.fold(0, (sum, f) => sum + f.size.toInt());

  /// The files sent whole before [current].
  List<pb.SendProgress_File> get whole => files.sublist(0, current);
}
