import 'dart:math' as math;

import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:fixnum/fixnum.dart';

/// What a fake sample sounds like, to draw its waveform.
enum FakeSampleShape {
  kick,
  snare,
  hat,
  clap,
  tom,
  shaker,
  found,
  breakLoop,
  pad,
}

/// One WAV on the fake card: invented names, generated waveforms, no audio
/// (spec-v2 §11.12: the fake data may use invented names, never factory
/// audio).
class FakeSampleFile {
  const FakeSampleFile(
    this.path,
    this.shape, {
    required this.ms,
    this.channels = 1,
    this.rate = 44100,
  });

  /// Its card path, `SAMPLES/<folder>/<name>.wav`.
  final String path;
  final FakeSampleShape shape;
  final int ms;
  final int channels;
  final int rate;

  int get frames => rate * ms ~/ 1000;

  /// A 16-bit WAV's size: the data and a 44-byte header.
  int get size => frames * channels * 2 + 44;

  String get name => path.substring(path.lastIndexOf('/') + 1);
}

/// The fake card's samples (`SAMPLES/`, the prototype's invented folders at
/// `prototype/editor` a73e0b1): every [fakeKitDrums] sample and a few more.
const List<FakeSampleFile> fakeSampleFiles = [
  FakeSampleFile(
    'SAMPLES/Tape Kicks/Kick Tape 03.wav',
    FakeSampleShape.kick,
    ms: 510,
  ),
  FakeSampleFile(
    'SAMPLES/Tape Kicks/Kick Tape 01.wav',
    FakeSampleShape.kick,
    ms: 620,
  ),
  FakeSampleFile(
    'SAMPLES/Tape Kicks/Kick Tape 02.wav',
    FakeSampleShape.kick,
    ms: 450,
  ),
  FakeSampleFile(
    'SAMPLES/Tape Snares/Snare Tight.wav',
    FakeSampleShape.snare,
    ms: 350,
  ),
  FakeSampleFile(
    'SAMPLES/Tape Snares/Snare Loose.wav',
    FakeSampleShape.snare,
    ms: 520,
  ),
  FakeSampleFile(
    'SAMPLES/Tape Snares/Snare Brush Hit.wav',
    FakeSampleShape.snare,
    ms: 600,
  ),
  FakeSampleFile(
    'SAMPLES/Tape Snares/Snare Rim Click.wav',
    FakeSampleShape.hat,
    ms: 120,
  ),
  FakeSampleFile(
    'SAMPLES/Tape Snares/Snare Paper.wav',
    FakeSampleShape.snare,
    ms: 410,
  ),
  FakeSampleFile(
    'SAMPLES/Tape Snares/Snare Cardboard.wav',
    FakeSampleShape.snare,
    ms: 450,
  ),
  FakeSampleFile(
    'SAMPLES/Hats/Hat Closed Tin.wav',
    FakeSampleShape.hat,
    ms: 140,
  ),
  FakeSampleFile('SAMPLES/Hats/Hat Open Tin.wav', FakeSampleShape.hat, ms: 480),
  FakeSampleFile('SAMPLES/Claps/Clap Dry.wav', FakeSampleShape.clap, ms: 300),
  FakeSampleFile('SAMPLES/Toms/Tom Low Box.wav', FakeSampleShape.tom, ms: 560),
  FakeSampleFile(
    'SAMPLES/Shakers/Shaker Seed.wav',
    FakeSampleShape.shaker,
    ms: 220,
  ),
  FakeSampleFile(
    'SAMPLES/Found/Field Bottle.wav',
    FakeSampleShape.found,
    ms: 380,
  ),
  FakeSampleFile(
    'SAMPLES/Found/Rain on Tin.wav',
    FakeSampleShape.pad,
    ms: 3200,
    channels: 2,
  ),
  FakeSampleFile(
    'SAMPLES/Breaks/Break Loop 01.wav',
    FakeSampleShape.breakLoop,
    ms: 4000,
    channels: 2,
  ),
  FakeSampleFile(
    'SAMPLES/Breaks/Break Loop 02.wav',
    FakeSampleShape.breakLoop,
    ms: 4800,
    channels: 2,
  ),
  FakeSampleFile(
    'SAMPLES/Pads/Tape Choir Ah.wav',
    FakeSampleShape.pad,
    ms: 8000,
    channels: 2,
  ),
  FakeSampleFile(
    'SAMPLES/IMPORTED/Field Clap.wav',
    FakeSampleShape.clap,
    ms: 330,
  ),
];

/// The fake card's `SAMPLES` folder: it lists folders, draws waveforms and
/// imports files as E53's Engine does (spec-v2 §10.8), on the files in
/// [fakeSampleFiles] and those [import] adds.
class FakeSamples {
  FakeSamples() : _files = {for (final f in fakeSampleFiles) f.path: f};

  final Map<String, FakeSampleFile> _files;

  /// The file at card [path] (any case), or null.
  FakeSampleFile? file(String path) {
    final key = path.toUpperCase();
    for (final f in _files.values) {
      if (f.path.toUpperCase() == key) return f;
    }
    return null;
  }

  /// `ListFolder`'s answer: `FolderListing`, or `ErrorReply{list_folder}`.
  pb.FromEngine list(pb.ListFolder req) {
    final path = req.path;
    final top = path.split('/').first;
    if (top != 'SAMPLES' && top != 'DX7') {
      return _error('list_folder', '$path is outside SAMPLES and DX7');
    }
    final prefix = '${path.toUpperCase()}/';
    final folders = <String, int>{};
    final files = <FakeSampleFile>[];
    var found = path == 'SAMPLES' || path == 'DX7';
    for (final f in _files.values) {
      if (!f.path.toUpperCase().startsWith(prefix)) continue;
      found = true;
      final rest = f.path.substring(prefix.length);
      final slash = rest.indexOf('/');
      if (slash < 0) {
        files.add(f);
      } else {
        final folder = rest.substring(0, slash);
        final direct = !rest.substring(slash + 1).contains('/');
        folders[folder] = (folders[folder] ?? 0) + (direct ? 1 : 0);
      }
    }
    if (!found) return _error('list_folder', 'no folder $path');
    int byName(String a, String b) =>
        a.toLowerCase().compareTo(b.toLowerCase());
    final names = folders.keys.toList()..sort(byName);
    files.sort((a, b) => byName(a.name, b.name));
    return pb.FromEngine(
      folderListing: pb.FolderListing(
        path: path,
        folders: [
          for (final n in names)
            pb.FolderEntry(name: n, fileCount: folders[n]!),
        ],
        files: [
          for (final f in files)
            pb.FileEntry(name: f.name, size: Int64(f.size)),
        ],
      ),
    );
  }

  /// `GetWaveform`'s answer: `Waveform` over the range, or
  /// `ErrorReply{get_waveform}` for a range outside the file (never
  /// clamped).
  pb.FromEngine waveform(pb.GetWaveform req) {
    final f = file(req.path);
    if (f == null) return _error('get_waveform', 'no file ${req.path}');
    final start = req.hasStartFrame() ? req.startFrame.toInt() : 0;
    final end = req.hasEndFrame() ? req.endFrame.toInt() : f.frames;
    if (start >= end || end > f.frames) {
      return _error(
        'get_waveform',
        'the range $start to $end isn\'t inside the file\'s ${f.frames} '
            'frames',
      );
    }
    return pb.FromEngine(
      waveform: pb.Waveform(
        path: req.path,
        frames: Int64(f.frames),
        sampleRate: f.rate,
        channels: f.channels,
        startFrame: Int64(start),
        endFrame: Int64(end),
        peaks: fakePeaks(f, start, end),
      ),
    );
  }

  /// `ImportSample`'s answer: the file lands in `SAMPLES/IMPORTED/` under
  /// its own name, with " 2", " 3" … when that is taken in any case.
  pb.FromEngine import(pb.ImportSample req) {
    final host = req.hostPath;
    var name = host.substring(host.lastIndexOf('/') + 1);
    if (name.isEmpty) {
      return pb.FromEngine(
        sampleImported: pb.SampleImported(
          ok: false,
          error: 'not a file',
          hostPath: host,
        ),
      );
    }
    final dot = name.lastIndexOf('.');
    final stem = dot > 0 ? name.substring(0, dot) : name;
    final ext = dot > 0 ? name.substring(dot) : '.wav';
    var path = 'SAMPLES/IMPORTED/$stem$ext';
    for (var n = 2; file(path) != null; n++) {
      path = 'SAMPLES/IMPORTED/$stem $n$ext';
    }
    name = path.substring(path.lastIndexOf('/') + 1);
    _files[path] = FakeSampleFile(path, FakeSampleShape.clap, ms: 330);
    return pb.FromEngine(
      sampleImported: pb.SampleImported(
        cardPath: path,
        ok: true,
        hostPath: host,
      ),
    );
  }

  static pb.FromEngine _error(String command, String message) => pb.FromEngine(
    error: pb.ErrorReply(command: command, message: message),
  );
}

/// About 2000 min/max pairs of [f] over frames [start] to [end] (one per
/// frame when fewer), as E53's `sample_files::waveform` gives them.
List<pb.PeakPair> fakePeaks(FakeSampleFile f, int start, int end) {
  final n = end - start;
  final buckets = math.min(n, 2000);
  final out = <pb.PeakPair>[];
  for (var b = 0; b < buckets; b++) {
    final from = start + b * n ~/ buckets;
    final to = math.max(from + 1, start + (b + 1) * n ~/ buckets);
    var lo = 1.0, hi = -1.0;
    final step = math.max(1, (to - from) ~/ 12);
    for (var i = from; i < to; i += step) {
      final v = _sampleAt(f, i);
      lo = math.min(lo, v);
      hi = math.max(hi, v);
    }
    out.add(pb.PeakPair(min: lo, max: hi));
  }
  return out;
}

/// Frame [i] of [f]: an envelope times a tone and a little noise, all from
/// the frame number, so every waveform is the same each run.
double _sampleAt(FakeSampleFile f, int i) {
  final t = i / f.rate;
  final len = f.ms / 1000;
  double hit(double at, double decay, double freq, double noise) {
    final dt = t - at;
    if (dt < 0) return 0;
    final env = math.exp(-dt / decay) * math.min(1, dt * 400);
    final tone = math.sin(
      2 * math.pi * freq * dt * (1 + 0.6 * math.exp(-dt * 30)),
    );
    return env * ((1 - noise) * tone + noise * _noise(i));
  }

  final v = switch (f.shape) {
    FakeSampleShape.kick => hit(0, 0.12, 55, 0.05),
    FakeSampleShape.snare => hit(0, 0.09, 190, 0.6),
    FakeSampleShape.hat => hit(0, 0.035, 900, 0.9) * 0.7,
    FakeSampleShape.clap =>
      hit(0, 0.02, 1200, 0.9) +
          hit(0.012, 0.02, 1100, 0.9) +
          hit(0.025, 0.09, 1000, 0.85),
    FakeSampleShape.tom => hit(0, 0.16, 95, 0.1),
    FakeSampleShape.shaker => hit(0, 0.06, 2500, 0.95) * 0.6,
    FakeSampleShape.found => hit(0, 0.1, 620, 0.3) * 0.8,
    FakeSampleShape.breakLoop => () {
      final beat = len / 16;
      var sum = 0.0;
      for (var k = 0; k < 16; k++) {
        if (const [0, 3, 4, 6, 8, 10, 11, 12, 14].contains(k)) {
          sum += hit(
            k * beat,
            k.isEven ? 0.07 : 0.04,
            k % 4 == 0 ? 60 : 200,
            0.5,
          );
        }
      }
      return sum * 0.85;
    }(),
    FakeSampleShape.pad =>
      math.min(1.0, t * 3) *
          math.min(1.0, (len - t) * 3) *
          0.35 *
          (math.sin(2 * math.pi * 220 * t) +
              0.5 * math.sin(2 * math.pi * 331 * t) +
              0.2 * _noise(i)),
  };
  return v.clamp(-1.0, 1.0);
}

/// A number from -1 to 1 that frame [i] always gives.
double _noise(int i) {
  var x = (i * 2654435761) & 0xffffffff;
  x ^= x >> 13;
  x = (x * 1274126177) & 0xffffffff;
  return (x & 0xffff) / 32767.5 - 1;
}
