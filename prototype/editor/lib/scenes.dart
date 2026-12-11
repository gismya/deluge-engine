// PROTOTYPE — throwaway. The prototype's scenes: each puts the fake state into one screen or state
// of the Kits round, so the switcher (and the golden tests) can jump to it. Each scene names the
// variant kind that applies to it; the switcher cycles that variant. Not part of the design.

import 'kit_actions.dart';
import 'kit_model.dart';
import 'model.dart';

enum VariantKind { drums, browser, send }

class Scene {
  const Scene(this.id, this.title, this.apply, {this.variant});
  final String id;
  final String title;
  final void Function(EditorModel m) apply;
  final VariantKind? variant;
}

void _kit(EditorModel m, {int sel = 0}) {
  m.layout = Layout.modules;
  m.openKit('Tin Roof Kit', tinRoofKit(), sel: sel);
}

SoundState _choir() {
  final s = SoundState();
  s.v.addAll({'osc0TypeMenu': oscIndex('Sample'), 'osc1TypeMenu': oscIndex('Sine'), 'source1VolumeMenu': 0, 'source0VolumeMenu': 50, 'sample0RepeatMenu': 2, 'env1AttackMenu': 14, 'env1ReleaseMenu': 22, 'polyphonyMenu': 1, 'lpfModeMenu': 1, 'lpfFreqMenu': 30});
  s.samples[0] = SampleRef('SAMPLES/Pads/Tape Choir Ah.wav', fileAt('SAMPLES/Pads/Tape Choir Ah.wav')!, start: 0.03, end: 0.97, loopStart: 0.36, loopEnd: 0.81);
  return s;
}

SoundState _glass() {
  final s = SoundState();
  s.v.addAll({'osc0TypeMenu': oscIndex('Wavetable'), 'osc1TypeMenu': oscIndex('Saw'), 'source1VolumeMenu': 12, 'source0VolumeMenu': 50, 'source0WaveIndexMenu': 18, 'lpfModeMenu': 1, 'lpfFreqMenu': 36});
  s.samples[0] = SampleRef('SAMPLES/WAVETABLES/Glass Steps.wav', fileAt('SAMPLES/WAVETABLES/Glass Steps.wav')!);
  s.cables.add(Cable('lfo2', 'oscAWavetablePosition', 16));
  return s;
}

SoundState _felt() {
  final s = SoundState();
  s.v.addAll({'osc0TypeMenu': oscIndex('Dx7'), 'osc1TypeMenu': oscIndex('Sine'), 'source1VolumeMenu': 0, 'source0VolumeMenu': 50});
  s.dx7[0] = Dx7Ref('Hand Made 1.SYX', 30);
  fillDx7(s, 30 * 31 + 'Hand Made 1.SYX'.length);
  return s;
}

void _choirScene(EditorModel m) {
  m.layout = Layout.modules;
  m.openSynth('Tape Choir', _choir(), selected: 'sample0RepeatMenu');
  m.marker = Marker.loopEnd;
  m.zoom = 1;
}

void _glassScene(EditorModel m) {
  m.layout = Layout.modules;
  m.openSynth('Glass Table', _glass(), selected: 'source0WaveIndexMenu');
}

void _feltScene(EditorModel m) {
  m.layout = Layout.modules;
  m.openSynth('Felt Keys DX', _felt(), selected: 'dx7.op3.level');
  m.dx7Op = 3;
}

void _breakScene(EditorModel m) {
  m.layout = Layout.modules;
  m.openKit('Break Chop', breakKit());
  m.openSlicer();
}

void _synth(EditorModel m, Layout l) {
  m.kit = null;
  m.cur = nightBassSound();
  m.name = 'Night Bass 2';
  m.folder = 'SYNTHS';
  m.saved = true;
  m.dirty = true;
  m.browser = null;
  m.sending = null;
  m.slicing = null;
  m.dx7Bank = false;
  m.setLayout(l);
  m.setModule('Filters');
  m.select('lpfFreqMenu');
}

final scenes = <Scene>[
  Scene('kit-drum', 'Kit · a drum', (m) => _kit(m), variant: VariantKind.drums),
  Scene('kit-drums-collapsed', 'Kit · drum column as a rail', (m) {
    _kit(m, sel: 1);
    m.drumsCollapsed = true;
  }),
  Scene('kit-fx', 'Kit · Kit FX', (m) {
    _kit(m);
    m.selectDrum(-1);
    m.setModule('KFX Filters');
    m.select('kfx.globalLPFFreqMenu');
  }, variant: VariantKind.drums),
  Scene('kit-add-drum', 'Kit · add a drum', (m) {
    _kit(m, sel: 1);
    m.toggleAddDrum();
  }, variant: VariantKind.drums),
  Scene('kit-removed', 'Kit · a drum removed', (m) {
    _kit(m, sel: 4);
    m.removeDrum();
  }, variant: VariantKind.drums),
  Scene('kit-midi-drum', 'Kit · a MIDI drum', (m) => _kit(m, sel: 7), variant: VariantKind.drums),
  Scene('browser', 'Sample browser', (m) {
    _kit(m, sel: 1);
    m.openBrowser(Browse.sample, 0);
    m.highlightFile('Snare Loose.wav');
  }, variant: VariantKind.browser),
  Scene('add-sample', 'Add sample (imported)', (m) {
    _kit(m, sel: 4);
    m.openBrowser(Browse.sample, 0);
    m.importSample();
  }, variant: VariantKind.browser),
  Scene('new-kit-browse', 'New Kit from a sample · pick', (m) {
    _synth(m, Layout.modules);
    m.newKitFromSample();
    m.highlightFile('Break Loop 02.wav');
  }),
  Scene('new-kit', 'New Kit from a sample · made', (m) {
    _synth(m, Layout.modules);
    m.newKitFromSample();
    m.highlightFile('Break Loop 02.wav');
    m.assignHighlighted();
  }),
  Scene('sample-loop', 'Sample · loop points', _choirScene),
  Scene('sample-zoom', 'Sample · zoomed ×64', (m) {
    _choirScene(m);
    m.zoom = 64;
  }),
  Scene('wavetable', 'Wavetable', _glassScene),
  Scene('wavetable-browse', 'Wavetable · choose', (m) {
    _glassScene(m);
    m.openBrowser(Browse.wavetable, 0);
    m.highlightFile('Reed Morph.wav');
  }, variant: VariantKind.browser),
  Scene('dx7-edit', 'DX7 · operators', _feltScene),
  Scene('dx7-bank', 'DX7 · load from a bank', (m) {
    _feltScene(m);
    m.openDx7Bank();
  }),
  Scene('send-progress', 'Send · progress', (m) {
    _kit(m);
    m.startSend(at: 0.42);
  }, variant: VariantKind.send),
  Scene('send-collapsed', 'Send · minimized to the top bar', (m) {
    _kit(m);
    m.dockCollapsed = true;
    m.startSend(at: 0.42);
  }, variant: VariantKind.send),
  Scene('send-clash', 'Send · sample clash', (m) {
    _kit(m);
    m.startSend(clash: true);
  }, variant: VariantKind.send),
  Scene('send-cancelled', 'Send · cancelled', (m) {
    _kit(m);
    m.startSend(at: 0.55);
    m.cancelSend();
  }, variant: VariantKind.send),
  Scene('send-done', 'Send · done', (m) {
    _kit(m);
    m.startSend(at: 1);
  }, variant: VariantKind.send),
  Scene('slice', 'Slice · equal slices', _breakScene),
  Scene('slice-audition', 'Slice · hearing slice 6', (m) {
    _breakScene(m);
    m.auditionSlice(5);
  }),
  Scene('slice-audition-manual', 'Slice · hearing manual point 3', (m) {
    _breakScene(m);
    m.setSliceManual(true);
    m.slicing!.points
      ..clear()
      ..addAll([(0.0, 0), (0.1875, 0), (0.25, 7), (0.5, 0), (0.6875, -5), (0.75, 0), (0.875, 12)]);
    m.auditionSlice(2);
  }),
  Scene('slice-manual', 'Slice · manual points', (m) {
    _breakScene(m);
    m.setSliceManual(true);
    m.slicing!.points
      ..clear()
      ..addAll([(0.0, 0), (0.1875, 0), (0.25, 7), (0.5, 0), (0.6875, -5), (0.75, 0), (0.875, 12)]);
    m.selectPoint(2);
  }),
  Scene('sliced', 'Slice · sliced into drums', (m) {
    _breakScene(m);
    m.doSlice();
    m.selectDrum(4);
    m.playPad(4);
  }, variant: VariantKind.drums),
  Scene('slice-refused', 'Slice · refused (many drums)', (m) {
    _kit(m);
    m.openSlicer();
  }),
  Scene('synth-c', 'Synth · C module list (round 1)', (m) => _synth(m, Layout.modules)),
  Scene('synth-a', 'Synth · A pad grid (round 1)', (m) => _synth(m, Layout.grid)),
  Scene('synth-b', 'Synth · B synth panel (round 1)', (m) => _synth(m, Layout.panel)),
];

Scene sceneById(String id) => scenes.firstWhere((s) => s.id == id);

void applyScene(EditorModel m, int i) {
  m.scene = i;
  scenes[i].apply(m);
  m.changed();
}

String variantName(EditorModel m, VariantKind k) => switch (k) {
      VariantKind.drums => drumPlacementNames[m.drumPlacement]!,
      VariantKind.browser => browserStyleNames[m.browserStyle]!,
      VariantKind.send => sendStyleNames[m.sendStyle]!,
    };

void cycleVariant(EditorModel m, VariantKind k) {
  switch (k) {
    case VariantKind.drums:
      m.drumPlacement = DrumPlacement.values[(m.drumPlacement.index + 1) % DrumPlacement.values.length];
    case VariantKind.browser:
      m.browserStyle = BrowserStyle.values[(m.browserStyle.index + 1) % BrowserStyle.values.length];
    case VariantKind.send:
      m.sendStyle = SendStyle.values[(m.sendStyle.index + 1) % SendStyle.values.length];
  }
  m.changed();
}
