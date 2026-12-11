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

  /// A wavetable whose cycles step from a soft saw to a hard one.
  tableSteps,

  /// A wavetable that morphs from a sine to a square.
  tableMorph,

  /// A wavetable whose cycles walk a formant up.
  tableFormant,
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
    this.cycles = 0,
  });

  /// Its card path, `SAMPLES/<folder>/<name>.wav`.
  final String path;
  final FakeSampleShape shape;
  final int ms;
  final int channels;
  final int rate;

  /// A wavetable's cycles of [kFakeCycleFrames] frames (0 for a sample).
  final int cycles;

  int get frames => cycles > 0 ? cycles * kFakeCycleFrames : rate * ms ~/ 1000;

  /// `Waveform.cycle_frames` (E54): a wavetable's cycle, 0 for a sample.
  int get cycleFrames => cycles > 0 ? kFakeCycleFrames : 0;

  /// A 16-bit WAV's size: the data and a 44-byte header.
  int get size => frames * channels * 2 + 44;

  String get name => path.substring(path.lastIndexOf('/') + 1);
}

/// The cycle length of the fake card's wavetables: the firmware's default.
const int kFakeCycleFrames = 2048;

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
  // Wavetables (spec-v2 §13.4): mono WAVs of whole 2048-frame cycles.
  FakeSampleFile(
    'SAMPLES/WAVETABLES/Glass Steps.wav',
    FakeSampleShape.tableSteps,
    ms: 2972,
    cycles: 64,
  ),
  FakeSampleFile(
    'SAMPLES/WAVETABLES/Reed Morph.wav',
    FakeSampleShape.tableMorph,
    ms: 2972,
    cycles: 64,
  ),
  FakeSampleFile(
    'SAMPLES/WAVETABLES/Formant Walk.wav',
    FakeSampleShape.tableFormant,
    ms: 1486,
    cycles: 32,
  ),
];

/// A DX7 bank on the fake card (`DX7/`): invented voice names, as the
/// prototype's (`prototype/editor` a73e0b1), never a factory bank's.
class FakeDx7Bank {
  const FakeDx7Bank(this.path, this.names);

  /// Its card path, `DX7/<name>.SYX`.
  final String path;

  /// Its 32 voices' names.
  final List<String> names;

  String get name => path.substring(path.lastIndexOf('/') + 1);

  /// A 32-voice bank's size: the packed voices and the SysEx frame.
  int get size => 4104;
}

/// The fake card's DX7 banks.
const List<FakeDx7Bank> fakeDx7Banks = [
  FakeDx7Bank('DX7/Hand Made 1.SYX', [
    'WARM HORN', 'GLASS KEYS', 'WOOD BELL', 'TIN PLUCK', //
    'SLOW CHOIR', 'NIGHT PAD', 'FUZZ ORGAN', 'DRY CLAV',
    'BOTTLE FL', 'SOFT MARIM', 'ICE PIANO', 'RUBBER BS',
    'SAW STACK', 'REED LEAD', 'TINE TOY', 'FOG STR',
    'BRASS STAK', 'DUST VOX', 'METAL HIT', 'HOLLOW BS',
    'SINE CHIME', 'SHIMMER', 'TAPE HARP', 'LOW DRONE',
    'CLOUD KEY', 'SNAP PERC', 'RAIN DROP', 'PIPE BELL',
    'WIRE PICK', 'GONG SOFT', 'FELT KEYS', 'ODD SYNC',
  ]),
  FakeDx7Bank('DX7/Hand Made 2.SYX', [
    'COPPER EP', 'MOSS PAD', 'SLATE BASS', 'KITE LEAD', //
    'STEAM ORG', 'PAPER HARP', 'COLD BELL', 'BENT TINE',
    'SALT CHOIR', 'IRON PLUCK', 'MILK GLASS', 'DUSK STR',
    'GRAIN KEYS', 'OWL FLUTE', 'TAR BASS', 'SILK BRASS',
    'ROPE CLAV', 'FERN PAD', 'BONE MARIM', 'NEON SYNC',
    'CHALK EP', 'SAND BELL', 'LAKE DRONE', 'TWIG PERC',
    'HONEY VOX', 'RUST LEAD', 'CLAY TOM', 'STAR CHIME',
    'MIST ORG', 'COAL BASS', 'PINE HORN', 'WAX PIANO',
  ]),
  FakeDx7Bank('DX7/Odd Bells.SYX', [
    'BELL 1', 'BELL 2', 'BELL 3', 'BELL 4', //
    'BELL 5', 'BELL 6', 'BELL 7', 'BELL 8',
    'TUBE 1', 'TUBE 2', 'TUBE 3', 'TUBE 4',
    'PLATE 1', 'PLATE 2', 'PLATE 3', 'PLATE 4',
    'BOWL 1', 'BOWL 2', 'BOWL 3', 'BOWL 4',
    'GONG 1', 'GONG 2', 'GONG 3', 'GONG 4',
    'CHIME 1', 'CHIME 2', 'CHIME 3', 'CHIME 4',
    'BAR 1', 'BAR 2', 'BAR 3', 'BAR 4',
  ]),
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
    final files = <(String, int)>[];
    var found = path == 'SAMPLES' || path == 'DX7';
    final all = [
      for (final f in _files.values) (f.path, f.size),
      for (final b in fakeDx7Banks) (b.path, b.size),
    ];
    for (final (filePath, size) in all) {
      if (!filePath.toUpperCase().startsWith(prefix)) continue;
      found = true;
      final rest = filePath.substring(prefix.length);
      final slash = rest.indexOf('/');
      if (slash < 0) {
        files.add((rest, size));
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
    files.sort((a, b) => byName(a.$1, b.$1));
    return pb.FromEngine(
      folderListing: pb.FolderListing(
        path: path,
        folders: [
          for (final n in names)
            pb.FolderEntry(name: n, fileCount: folders[n]!),
        ],
        files: [
          for (final (name, size) in files)
            pb.FileEntry(name: name, size: Int64(size)),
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
        cycleFrames: f.cycleFrames,
        startFrame: Int64(start),
        endFrame: Int64(end),
        peaks: fakePeaks(f, start, end),
      ),
    );
  }

  /// The DX7 bank at card [path] (any case), or null.
  static FakeDx7Bank? dx7Bank(String path) {
    final key = path.toUpperCase();
    for (final b in fakeDx7Banks) {
      if (b.path.toUpperCase() == key) return b;
    }
    return null;
  }

  /// `ListDx7Bank`'s answer: `Dx7Bank`, or `ErrorReply{list_dx7_bank}`.
  pb.FromEngine listDx7Bank(pb.ListDx7Bank req) {
    if (!req.path.toUpperCase().startsWith('DX7/')) {
      return _error('list_dx7_bank', '${req.path} is outside DX7');
    }
    final bank = dx7Bank(req.path);
    if (bank == null) {
      return _error('list_dx7_bank', "${req.path} isn't a DX7 bank");
    }
    return pb.FromEngine(
      dx7Bank: pb.Dx7Bank(path: req.path, names: bank.names),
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
    FakeSampleShape.tableSteps ||
    FakeSampleShape.tableMorph ||
    FakeSampleShape.tableFormant => _tableAt(f, i),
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

/// Frame [i] of wavetable [f]: cycle c of its cycles, each a shape that
/// moves with c.
double _tableAt(FakeSampleFile f, int i) {
  final c = i ~/ kFakeCycleFrames;
  final p = (i % kFakeCycleFrames) / kFakeCycleFrames;
  final m = f.cycles > 1 ? c / (f.cycles - 1) : 0.0;
  switch (f.shape) {
    case FakeSampleShape.tableSteps:
      // A falling saw with a step that moves and grows.
      final step = p > 0.3 + 0.4 * m ? 0.15 + 0.5 * m : 0.0;
      return (0.8 - 1.4 * p - step).clamp(-1.0, 1.0);
    case FakeSampleShape.tableMorph:
      final sine = math.sin(2 * math.pi * p);
      final square = (sine >= 0 ? 0.8 : -0.8);
      return (1 - m) * sine * 0.9 + m * square;
    default:
      final formant = math.sin(2 * math.pi * p * (1 + 6 * m));
      return 0.8 * math.sin(math.pi * p) * formant;
  }
}

/// A number from -1 to 1 that frame [i] always gives.
double _noise(int i) {
  var x = (i * 2654435761) & 0xffffffff;
  x ^= x >> 13;
  x = (x * 1274126177) & 0xffffffff;
  return (x & 0xffff) / 32767.5 - 1;
}
