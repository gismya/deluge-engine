// PROTOTYPE — throwaway. The Kits-and-samples state (spec-v2 §13), all fake:
// - a sound's own state ([SoundState]): values, cables, the samples its oscillators play, a DX7 patch;
// - a Kit ([KitState]): drums, each a full sound (or a MIDI or gate drum, read-only), and Kit FX;
// - the sample browser, the waveform's markers, the wavetable and DX7 pickers;
// - a send with samples (progress over bytes, Cancel, the size clash);
// - the slicer (equal slices or manual points with transposes).
// Every name, path and voice below is invented. Waveforms are generated in fake_audio.dart.

import 'dart:math';

import 'catalogue.dart';
import 'kit_catalogue.dart';
import 'model.dart';

/// What a waveform is drawn from: generated, never a real file.
enum Wave { kick, snare, hat, clap, tom, perc, breakLoop, choir, wavetable, field }

/// A WAV on the card, as `FolderListing` and `Waveform` would describe it.
class SampleFile {
  const SampleFile(this.name, this.bytes, this.seconds, this.wave, {this.rate = 44100, this.stereo = false, this.seed = 0});
  final String name;
  final int bytes;
  final double seconds;
  final Wave wave;
  final int rate;
  final bool stereo;
  final int seed;
  int get frames => (seconds * rate).round();
  String get size => fmtBytes(bytes);
}

String fmtBytes(int b) => b >= 1000000 ? '${(b / 1000000).toStringAsFixed(1)} MB' : '${(b / 1000).round()} KB';

/// The fake card folder's SAMPLES and DX7 trees. Folder → (subfolders, files).
final card = <String, (List<String>, List<SampleFile>)>{
  'SAMPLES': (['Tape Kicks', 'Tape Snares', 'Hats and Shakers', 'Claps', 'Toms', 'Breaks', 'Field', 'Pads', 'WAVETABLES', 'IMPORTED'], []),
  'SAMPLES/Tape Kicks': ([], [
    for (var i = 1; i <= 9; i++) SampleFile('Kick Tape 0$i.wav', 38000 + i * 4100, 0.42 + i * 0.03, Wave.kick, seed: i),
  ]),
  'SAMPLES/Tape Snares': ([], [
    const SampleFile('Snare Tight.wav', 61200, 0.36, Wave.snare, seed: 1),
    const SampleFile('Snare Loose.wav', 88400, 0.52, Wave.snare, seed: 2),
    const SampleFile('Snare Brush Hit.wav', 103800, 0.61, Wave.snare, seed: 3),
    const SampleFile('Snare Rim Click.wav', 21400, 0.12, Wave.perc, seed: 4),
    const SampleFile('Snare Paper.wav', 70500, 0.41, Wave.snare, seed: 5),
    const SampleFile('Snare Cardboard.wav', 77900, 0.45, Wave.snare, seed: 6),
  ]),
  'SAMPLES/Hats and Shakers': ([], [
    const SampleFile('Hat Closed Tin.wav', 17600, 0.10, Wave.hat, seed: 1),
    const SampleFile('Hat Open Tin.wav', 79400, 0.46, Wave.hat, seed: 2),
    const SampleFile('Shaker Seed.wav', 33100, 0.19, Wave.hat, seed: 3),
  ]),
  'SAMPLES/Claps': ([], [
    const SampleFile('Clap Dry.wav', 41700, 0.24, Wave.clap, seed: 1),
    const SampleFile('Clap Room.wav', 129300, 0.75, Wave.clap, seed: 2),
  ]),
  'SAMPLES/Toms': ([], [
    const SampleFile('Tom Low Box.wav', 96000, 0.56, Wave.tom, seed: 1),
    const SampleFile('Tom High Box.wav', 71000, 0.41, Wave.tom, seed: 2),
  ]),
  'SAMPLES/Breaks': ([], [
    const SampleFile('Break Loop 01.wav', 705600, 4.0, Wave.breakLoop, seed: 1, stereo: true),
    const SampleFile('Break Loop 02.wav', 846700, 4.8, Wave.breakLoop, seed: 2, stereo: true),
  ]),
  'SAMPLES/Field': ([], [
    const SampleFile('Field Bottle.wav', 52000, 0.31, Wave.perc, seed: 7),
    const SampleFile('Field Door.wav', 160200, 0.93, Wave.field, seed: 8),
    const SampleFile('Rain on Tin.wav', 5292000, 30.0, Wave.field, seed: 12, stereo: true),
  ]),
  'SAMPLES/Pads': ([], [
    const SampleFile('Tape Choir Ah.wav', 1411200, 8.0, Wave.choir, seed: 1, stereo: true),
  ]),
  'SAMPLES/WAVETABLES': ([], [
    const SampleFile('Glass Steps.wav', 262144, 2.97, Wave.wavetable, seed: 1),
    const SampleFile('Reed Morph.wav', 262144, 2.97, Wave.wavetable, seed: 2),
    const SampleFile('Formant Walk.wav', 131072, 1.49, Wave.wavetable, seed: 3),
  ]),
  'SAMPLES/IMPORTED': ([], [
    const SampleFile('Field Clap.wav', 58800, 0.33, Wave.clap, seed: 9),
  ]),
  'DX7': ([], []),
};

/// A card path's file, or null.
SampleFile? fileAt(String path) {
  final cut = path.lastIndexOf('/');
  final entry = card[path.substring(0, cut)];
  if (entry == null) return null;
  for (final f in entry.$2) {
    if (f.name == path.substring(cut + 1)) return f;
  }
  return null;
}

/// The DX7 banks in the card's DX7 folder, each with its 32 voice names (all invented).
final dx7Banks = <String, List<String>>{
  'Hand Made 1.SYX': [
    'WARM HORN', 'GLASS KEYS', 'WOOD BELL', 'TIN PLUCK', 'SLOW CHOIR', 'NIGHT PAD', 'FUZZ ORGAN', 'DRY CLAV', //
    'BOTTLE FL', 'SOFT MARIM', 'ICE PIANO', 'RUBBER BS', 'SAW STACK', 'REED LEAD', 'TINE TOY', 'FOG STR', //
    'BRASS STAK', 'DUST VOX', 'METAL HIT', 'HOLLOW BS', 'SINE CHIME', 'SHIMMER', 'TAPE HARP', 'LOW DRONE', //
    'CLOUD KEY', 'SNAP PERC', 'RAIN DROP', 'PIPE BELL', 'WIRE PICK', 'GONG SOFT', 'FELT KEYS', 'ODD SYNC',
  ],
  'Hand Made 2.SYX': [
    for (final n in ['PAD', 'BASS', 'BELL', 'LEAD', 'KEYS', 'PERC', 'FX', 'ORGAN']) for (var k = 1; k <= 4; k++) '$n DRAFT $k',
  ],
  'Odd Bells.SYX': [for (var k = 1; k <= 32; k++) 'ODD BELL ${k.toString().padLeft(2, '0')}'],
};

/// The sample an oscillator plays, and its markers as fractions of the file (§13.2: start and end;
/// the loop points when Repeat is Loop).
class SampleRef {
  SampleRef(this.path, this.file, {this.start = 0, this.end = 1, this.loopStart, this.loopEnd});
  String path;
  SampleFile file;
  double start;
  double end;
  double? loopStart;
  double? loopEnd;
  String get name => file.name;
}

/// A DX7 patch loaded into an oscillator: its bank and voice.
class Dx7Ref {
  Dx7Ref(this.bank, this.index);
  String bank;
  int index;
  String get name => dx7Banks[bank]![index];
}

/// One sound: a Synth, a drum, or a Kit's FX (values only).
class SoundState {
  SoundState() {
    for (final i in allItems) {
      v[i.id] = defaultOf(i);
    }
  }
  final v = <String, int>{};
  final cables = <Cable>[];
  final samples = <int, SampleRef>{}; // oscillator → its sample or wavetable
  final dx7 = <int, Dx7Ref>{};
}

enum DrumKind { sound, midi, gate }

class Drum {
  Drum(this.name, {this.kind = DrumKind.sound, SoundState? sound, this.midi = ''}) : sound = sound ?? SoundState();
  String name;
  DrumKind kind;
  final SoundState sound;
  final String midi; // a MIDI or gate drum's output, read-only here
  SampleRef? get sample => sound.samples[0];
}

class KitState {
  KitState(this.drums);
  final List<Drum> drums;
  int sel = 0; // -1: Kit FX
  final fx = SoundState();
}

/// Where the drum list sits (the main open choice; prototype variant).
enum DrumPlacement { column, strip, drill }

const drumPlacementNames = {DrumPlacement.column: 'Drum column', DrumPlacement.strip: 'Drum strip', DrumPlacement.drill: 'Drill-down'};

/// How the sample browser opens.
enum BrowserStyle { pane, dialog }

const browserStyleNames = {BrowserStyle.pane: 'Browser in the pane', BrowserStyle.dialog: 'Browser dialog'};

/// How a long send shows.
enum SendStyle { dock, dialog }

const sendStyleNames = {SendStyle.dock: 'Send dock', SendStyle.dialog: 'Send dialog'};

/// What the sample browser is choosing for.
enum Browse { sample, wavetable, newKit }

class BrowserState {
  BrowserState(this.purpose, this.osc, this.folder);
  final Browse purpose;
  final int osc;
  String folder;
  String? highlight; // a file name in [folder]
  String? justAdded;
  bool playing = false;
}

/// A marker on the sample waveform.
enum Marker { start, loopStart, loopEnd, end }

const markerNames = {Marker.start: 'Start', Marker.loopStart: 'Loop start', Marker.loopEnd: 'Loop end', Marker.end: 'End'};

/// One file of a send.
class SendFile {
  SendFile(this.path, this.bytes, {this.onDeluge = false, this.delugeBytes});
  final String path;
  final int bytes;
  final bool onDeluge; // same path and size on the Deluge: not sent
  final int? delugeBytes; // same path, another size: the clash
  int sent = 0;
  bool get clash => delugeBytes != null && delugeBytes != bytes;
}

enum SendPhase { checking, sending, done, cancelled, clash }

class SendState {
  SendState(this.what, this.files);
  final String what;
  final List<SendFile> files;
  SendPhase phase = SendPhase.sending;
  bool showFiles = true;
  int elapsed = 0; // seconds

  List<SendFile> get toSend => [for (final f in files) if (!f.onDeluge) f];
  int get total => toSend.fold(0, (a, f) => a + f.bytes);
  int get done => toSend.fold(0, (a, f) => a + f.sent);
  int get secondsLeft => ((total - done) / 37000).round();
}

/// The slicer: equal slices (region mode, 2..256) or manual points (up to 64, each a transpose).
class SliceState {
  SliceState(this.path, this.file);
  final String path;
  final SampleFile file;
  bool manual = false;
  int count = 16;
  final points = <(double, int)>[]; // start as a fraction, transpose
  int? selPoint;
  int? auditioned;
}

String secs(double s) => s < 1 ? '${(s * 1000).round()} ms' : '${s.toStringAsFixed(s < 10 ? 2 : 1)} s';

String timeLeft(int s) => s >= 60 ? '${s ~/ 60} min ${s % 60} s' : '$s s';

/// A drum sound that plays [path]: osc 1 a sample, osc 2 silent, Repeat Once.
SoundState drumSound(String? path, {int transpose = 0}) {
  final s = SoundState();
  s.v['osc0TypeMenu'] = oscIndex('Sample');
  s.v['osc1TypeMenu'] = oscIndex('Square');
  s.v['source1VolumeMenu'] = 0;
  s.v['source0VolumeMenu'] = 50;
  s.v['sample0RepeatMenu'] = 1;
  s.v['source0TransposeMenu'] = transpose;
  s.v['env1AttackMenu'] = 0;
  s.v['env1DecayMenu'] = 30;
  s.v['env1SustainMenu'] = 50;
  s.v['env1ReleaseMenu'] = 4;
  s.v['lpfModeMenu'] = 5;
  s.v['hpfModeMenu'] = 3;
  s.v['volumeMenu'] = 40;
  if (path != null) s.samples[0] = SampleRef(path, fileAt(path)!, start: 0, end: 1);
  return s;
}

/// The everyday Kit: eight drums and a MIDI drum, from invented samples.
KitState tinRoofKit() {
  Drum d(String name, String path, {double start = 0, double end = 1, int pan = 0}) {
    final s = drumSound(path);
    s.samples[0]!
      ..start = start
      ..end = end;
    s.v['panMenu'] = pan;
    return Drum(name, sound: s);
  }

  final kit = KitState([
    d('Kick Tape', 'SAMPLES/Tape Kicks/Kick Tape 03.wav', start: 0.012, end: 0.86),
    d('Snare Tight', 'SAMPLES/Tape Snares/Snare Tight.wav', end: 0.92),
    d('Hat Closed', 'SAMPLES/Hats and Shakers/Hat Closed Tin.wav', pan: 6),
    d('Hat Open', 'SAMPLES/Hats and Shakers/Hat Open Tin.wav', pan: 6),
    d('Clap Dry', 'SAMPLES/Claps/Clap Dry.wav'),
    d('Tom Low', 'SAMPLES/Toms/Tom Low Box.wav', pan: -8),
    d('Shaker', 'SAMPLES/Hats and Shakers/Shaker Seed.wav', pan: 10),
    Drum('Cowbell out', kind: DrumKind.midi, midi: 'MIDI ch 10 · note 56'),
    d('Bottle', 'SAMPLES/Field/Field Bottle.wav'),
    d('Rain bed', 'SAMPLES/Field/Rain on Tin.wav'),
  ]);
  kit.drums[0].sound.v['lpfModeMenu'] = 1;
  kit.drums[0].sound.v['lpfFreqMenu'] = 34;
  kit.drums[0].sound.cables.add(Cable('velocity', 'volume', 30, bipolar: false));
  kit.drums[1].sound.cables.add(Cable('velocity', 'volume', 22, bipolar: false));
  kit.fx.v['kfx.globalLevelMenu'] = 38;
  kit.fx.v['kfx.lpfModeMenu'] = 1;
  kit.fx.v['kfx.globalLPFFreqMenu'] = 42;
  kit.fx.v['kfx.globalLPFResMenu'] = 8;
  kit.fx.v['kfx.hpfModeMenu'] = 2;
  kit.fx.v['kfx.globalHPFFreqMenu'] = 6;
  kit.fx.v['kfx.globalDelayFeedbackMenu'] = 14;
  kit.fx.v['kfx.globalReverbSendAmountMenu'] = 9;
  kit.fx.v['kfx.threshold'] = 18;
  kit.fx.v['kfx.compRatio'] = 4;
  return kit;
}

/// A Kit with one drum playing a break: what the slicer slices.
KitState breakKit() => KitState([Drum('Break Loop 01', sound: drumSound('SAMPLES/Breaks/Break Loop 01.wav')..v['sample0RepeatMenu'] = 0)]);

/// A plausible DX7 voice for the operator view, varied by [seed].
void fillDx7(SoundState s, int seed) {
  final r = Random(seed);
  s.v['dx7.algorithm'] = 1 + r.nextInt(32);
  s.v['dx7.feedback'] = r.nextInt(8);
  s.v['dx7.lfoSpeed'] = 20 + r.nextInt(50);
  s.v['dx7.lfoDelay'] = r.nextInt(40);
  s.v['dx7.lfoPmd'] = r.nextInt(12);
  for (var k = 1; k <= 6; k++) {
    s.v['dx7.op$k.level'] = k.isOdd ? 80 + r.nextInt(19) : 40 + r.nextInt(50);
    s.v['dx7.op$k.coarse'] = [1, 1, 2, 3, 1, 7][r.nextInt(6)];
    s.v['dx7.op$k.fine'] = r.nextBool() ? 0 : r.nextInt(60);
    s.v['dx7.op$k.detune'] = r.nextInt(7) - 3;
    s.v['dx7.op$k.r1'] = 60 + r.nextInt(39);
    s.v['dx7.op$k.r2'] = 25 + r.nextInt(50);
    s.v['dx7.op$k.r3'] = 20 + r.nextInt(50);
    s.v['dx7.op$k.r4'] = 30 + r.nextInt(50);
    s.v['dx7.op$k.l1'] = 99;
    s.v['dx7.op$k.l2'] = 60 + r.nextInt(39);
    s.v['dx7.op$k.l3'] = 30 + r.nextInt(50);
    s.v['dx7.op$k.l4'] = 0;
    s.v['dx7.op$k.velSens'] = r.nextInt(8);
    s.v['dx7.op$k.rateScale'] = r.nextInt(4);
  }
}

int defaultOf(Item i) => switch (i.disp) {
      Disp.std50 => i.id.contains('Sustain') ? 50 : (i.id.contains('Attack') || i.id.contains('Release') ? 0 : 25),
      Disp.phase => -1,
      _ => i.min.clamp(0, i.max) < i.min ? i.min : i.min.clamp(0, i.max),
    };
