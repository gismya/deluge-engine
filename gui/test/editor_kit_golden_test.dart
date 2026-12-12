import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/catalogue/catalogue.g.dart';
import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:deluge_engine_gui/editor/wavetable_panel.dart';
import 'package:deluge_engine_gui/model/dx7.dart';
import 'package:deluge_engine_gui/model/editor_model.dart';
import 'package:deluge_engine_gui/model/samples.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'editor_helper.dart';
import 'golden_helper.dart';

/// The Editor's capabilities with Kits and samples (spec-v2 §13).
const kitCapabilities = [
  ...editorScreenCapabilities,
  Capabilities.kits,
  Capabilities.samples,
];

/// The capabilities with DX7 banks too (spec-v2 §13.4).
const dx7Capabilities = [...kitCapabilities, Capabilities.dx7Banks];

/// Opens a Synth from [attrs] (a `<sound>`'s attributes) as [name], shows
/// Oscillator 1 and plays A1 at velocity 92, as the prototype's goldens.
Future<EditorEnv> _pumpSynthFrom(
  WidgetTester tester,
  Size size,
  String name,
  Map<String, String> attrs, {
  String cables = '',
}) async {
  final env = await pumpEditor(
    tester,
    size: size,
    capabilities: dx7Capabilities,
  );
  final e = env.model.editor;
  await e.open(
    xml:
        '<sound ${attrs.entries.map((a) => '${a.key}="${a.value}"').join(' ')}>'
        '$cables</sound>',
    name: name,
    sourcePath: 'SYNTHS/$name.XML',
  );
  e.selectModule('Oscillator 1');
  await env.settle();
  return env;
}

Future<void> _playA1(EditorEnv env) async {
  await env.model.editor.playNote(45, on: true, velocity: 92);
  env.backend.setVoices(2);
  await env.settle();
}

/// The prototype's wavetable state: Glass Table's oscillator 1 plays Glass
/// Steps at wave index 18 (cycle 24 of 64), with LFO 2 into it, the wave
/// index row selected.
Future<EditorEnv> pumpWavetable(WidgetTester tester, Size size) async {
  final index = waveIndexName(1);
  final s = settingNamed(index)!;
  final env = await _pumpSynthFrom(
    tester,
    size,
    'Glass Table',
    {
      'osc1.type': 'wavetable',
      'osc1.fileName': 'SAMPLES/WAVETABLES/Glass Steps.wav',
      'osc1.sampleRanges': '1',
      index: '${storedNumber(s, 18)}',
      'osc2.type': 'analogSaw',
    },
    cables:
        '<patchCable source="lfo2" destination="$index" amount="343597384"/>',
  );
  env.model.editor.selectSetting(index);
  await _playA1(env);
  return env;
}

/// The prototype's DX7 state: Felt Keys DX's oscillator 1 plays voice 31 of
/// Hand Made 1.SYX, operator 3 shown.
Future<EditorEnv> pumpDx7(WidgetTester tester, Size size) async {
  final env = await _pumpSynthFrom(tester, size, 'Felt Keys DX', {
    'osc1.type': 'dx7',
    'osc2.type': 'sine',
  });
  final e = env.model.editor;
  e.dx7.openPicker();
  await env.settle();
  await e.dx7.load('DX7/Hand Made 1.SYX', 30);
  await env.settle();
  await env.tester.pump(kDx7TryLength);
  await env.settle();
  e.dx7.selectOp(3);
  await _playA1(env);
  return env;
}

/// Add sample…'s picker in the goldens: a file in Downloads.
class GoldenSamplePicker implements SampleFilePicker {
  @override
  Future<String?> pickSample() async => '/Users/me/Downloads/Field Clap.wav';
}

/// The prototype's sample-loop state: a Synth playing a pad sample that
/// loops, Loop end picked.
Future<EditorEnv> pumpSampleSynth(WidgetTester tester, Size size) async {
  final env = await pumpEditor(
    tester,
    size: size,
    capabilities: kitCapabilities,
  );
  final e = env.model.editor;
  const attrs = {
    'osc1.type': 'sample',
    'osc1.fileName': 'SAMPLES/Pads/Tape Choir Ah.wav',
    'osc1.sampleRanges': '1',
    'osc1.loopMode': '2',
    'osc1.zone.startSamplePos': '13230',
    'osc1.zone.startLoopPos': '147000',
    'osc1.zone.endLoopPos': '285768',
    'osc1.zone.endSamplePos': '344000',
    'osc2.type': 'sine',
  };
  await e.open(
    xml:
        '<sound ${attrs.entries.map((a) => '${a.key}="${a.value}"').join(' ')}>'
        '</sound>',
    name: 'Tape Choir',
    sourcePath: 'SYNTHS/Tape Choir.XML',
  );
  e.selectModule('Oscillator 1');
  e.samples.selectMarker('endLoopPos');
  await e.playNote(64, on: true, velocity: 92);
  env.backend.setVoices(2);
  await env.settle();
  return env;
}

/// The fake Kit the Kit goldens open (FakeBackend's drums, `fakeKitDrums`).
const kitPath = 'KITS/000 TR-808.XML';

/// The prototype's kit-drum state (`prototype/editor` a73e0b1): the Kit
/// open on its first drum, Oscillator 1 shown, the first pad played.
Future<EditorEnv> pumpKit(
  WidgetTester tester,
  Size size, {
  int drum = 0,
  String module = 'Oscillator 1',
}) async {
  final env = await pumpEditor(
    tester,
    size: size,
    capabilities: kitCapabilities,
    open: kitPath,
  );
  final e = env.model.editor;
  e.selectDrum(drum);
  e.selectModule(module);
  await e.playNote(
    kFirstDrumNote + (drum < 0 ? 0 : drum),
    on: true,
    velocity: 92,
  );
  env.backend.setVoices(2);
  await env.settle();
  return env;
}

/// The prototype's slice state: Break Chop, a saved Kit whose one drum
/// plays Break Loop 01 (4 s), Oscillator 1 shown, A1 played; with [slice],
/// Slice… open on equal slices.
Future<EditorEnv> pumpBreakChop(
  WidgetTester tester,
  Size size, {
  bool slice = true,
}) async {
  final env = await pumpEditor(
    tester,
    size: size,
    capabilities: kitCapabilities,
  );
  final e = env.model.editor;
  await e.open(
    xml:
        '<kit><soundSources><sound name="Break Loop 01" osc1.type="sample" '
        'osc1.fileName="$_breakLoop" osc1.sampleRanges="1" '
        'osc1.zone.endSamplePos="176400" osc1.loopMode="0" '
        'osc2.type="square"></sound></soundSources></kit>',
    name: 'Break Chop',
    sourcePath: 'KITS/Break Chop.XML',
  );
  await env.settle();
  e.selectDrum(0);
  e.selectModule('Oscillator 1');
  await e.playNote(kFirstDrumNote, on: true, velocity: 92);
  env.backend.setVoices(2);
  await env.settle();
  if (slice) {
    e.slicer.open(_breakLoop);
    await env.settle();
  }
  return env;
}

const _breakLoop = 'SAMPLES/Breaks/Break Loop 01.wav';

/// Manual points as the prototype's: 0, 0.75, 1, 2, 2.75, 3 and 3.5 s,
/// the third selected.
Future<void> _prototypePoints(EditorEnv env) async {
  final s = env.model.editor.slicer
    ..setCount(4)
    ..setManual(true);
  for (final ms in [750, 2750, 3500]) {
    s.addPointAt(ms * 441 ~/ 10);
  }
  s.selectPoint(2);
  await env.settle();
}

const _sizes = [
  Size(1440, 900),
  Size(1280, 800),
  Size(1100, 720),
  Size(800, 1280),
];

String _tag(Size s) => '${s.width.toInt()}x${s.height.toInt()}';

Future<void> _golden(String name) => expectLater(
  find.byType(MaterialApp),
  matchesGoldenFile('goldens/kits/$name.png'),
);

void main() {
  setUpAll(() async {
    installTolerantGoldenComparator('test/editor_kit_golden_test.dart');
    await loadTestFonts();
  });

  for (final size in _sizes) {
    testWidgets('kit-drum-${_tag(size)}', (tester) async {
      await pumpKit(tester, size);
      await _golden('kit-drum-${_tag(size)}');
    });

    testWidgets('kit-fx-${_tag(size)}', (tester) async {
      final env = await pumpKit(tester, size, drum: kKitFx, module: 'Filters');
      final e = env.model.editor;
      final freq = catalogueKitFxSettings.firstWhere(
        (s) => s.name == 'defaultParams.lpf.frequency',
      );
      e.selectSetting(freq.name);
      await env.settle();
      await _golden('kit-fx-${_tag(size)}');
    });

    testWidgets('kit-add-drum-${_tag(size)}', (tester) async {
      final env = await pumpKit(tester, size, drum: 1);
      env.model.editor.setAddDrumOpen(true);
      await env.settle();
      await _golden('kit-add-drum-${_tag(size)}');
    });

    testWidgets('kit-drums-collapsed-${_tag(size)}', (tester) async {
      final env = await pumpKit(tester, size, drum: 1);
      env.model.editor.setDrumsCollapsed(true);
      await env.settle();
      await _golden('kit-drums-collapsed-${_tag(size)}');
    });
  }

  for (final size in _sizes) {
    testWidgets('browser-${_tag(size)}', (tester) async {
      final env = await pumpKit(tester, size, drum: 1);
      final s = env.model.editor.samples;
      s.openBrowser();
      s.highlight('SAMPLES/Tape Snares/Snare Loose.wav');
      await env.settle();
      await _golden('browser-${_tag(size)}');
    });

    testWidgets('add-sample-${_tag(size)}', (tester) async {
      final env = await pumpKit(tester, size, drum: 4);
      final s = env.model.editor.samples..picker = GoldenSamplePicker();
      await s.addSample();
      await env.settle();
      await _golden('add-sample-${_tag(size)}');
    });

    testWidgets('new-kit-browse-${_tag(size)}', (tester) async {
      final env = await pumpEditor(
        tester,
        size: size,
        capabilities: kitCapabilities,
        open: 'SYNTHS/000 Rich Saw Bass.XML',
      );
      final s = env.model.editor.samples;
      s.openBrowser(mode: BrowserMode.newKit, folder: 'SAMPLES/Breaks');
      s.highlight('SAMPLES/Breaks/Break Loop 02.wav');
      await env.settle();
      await _golden('new-kit-browse-${_tag(size)}');
    });

    testWidgets('new-kit-${_tag(size)}', (tester) async {
      final env = await pumpEditor(
        tester,
        size: size,
        capabilities: kitCapabilities,
      );
      final s = env.model.editor.samples;
      s.openBrowser(mode: BrowserMode.newKit, folder: 'SAMPLES/Breaks');
      s.highlight('SAMPLES/Breaks/Break Loop 02.wav');
      await s.makeKit();
      await env.settle();
      await env.model.editor.playNote(kFirstDrumNote, on: true, velocity: 92);
      await env.settle();
      await _golden('new-kit-${_tag(size)}');
    });

    testWidgets('sample-loop-${_tag(size)}', (tester) async {
      await pumpSampleSynth(tester, size);
      await _golden('sample-loop-${_tag(size)}');
    });
  }

  for (final size in _sizes) {
    testWidgets('wavetable-${_tag(size)}', (tester) async {
      await pumpWavetable(tester, size);
      await _golden('wavetable-${_tag(size)}');
    });

    testWidgets('dx7-bank-${_tag(size)}', (tester) async {
      await pumpDx7(tester, size);
      await _golden('dx7-bank-${_tag(size)}');
    });

    testWidgets('dx7-edit-${_tag(size)}', (tester) async {
      final env = await pumpDx7(tester, size);
      final e = env.model.editor;
      e.dx7.closePicker();
      e.selectSetting('$kDx7Patch.op3.outputLevel');
      await env.settle();
      await _golden('dx7-edit-${_tag(size)}');
    });
  }

  for (final size in _sizes) {
    testWidgets('slice-${_tag(size)}', (tester) async {
      await pumpBreakChop(tester, size);
      await _golden('slice-${_tag(size)}');
    });

    testWidgets('slice-manual-${_tag(size)}', (tester) async {
      final env = await pumpBreakChop(tester, size);
      await _prototypePoints(env);
      await _golden('slice-manual-${_tag(size)}');
    });

    testWidgets('slice-audition-${_tag(size)}', (tester) async {
      final env = await pumpBreakChop(tester, size);
      env.model.editor.slicer.audition(5);
      await env.settle();
      // The playhead 40% through the slice, as the prototype's.
      await tester.pump(const Duration(milliseconds: 100));
      await _golden('slice-audition-${_tag(size)}');
    });

    testWidgets('sliced-${_tag(size)}', (tester) async {
      final env = await pumpBreakChop(tester, size);
      final e = env.model.editor;
      await e.slicer.slice();
      await env.settle();
      e
        ..selectDrum(4)
        ..selectModule('Oscillator 1');
      await e.playNote(kFirstDrumNote + 4, on: true, velocity: 100);
      await env.settle();
      await _golden('sliced-${_tag(size)}');
    });
  }

  testWidgets('slice-audition-manual-1440x900', (tester) async {
    final env = await pumpBreakChop(tester, const Size(1440, 900));
    await _prototypePoints(env);
    env.model.editor.slicer.audition(2);
    await env.settle();
    await tester.pump(const Duration(milliseconds: 100));
    await _golden('slice-audition-manual-1440x900');
  });

  testWidgets('slice-refused-1440x900', (tester) async {
    final env = await pumpKit(tester, const Size(1440, 900));
    final e = env.model.editor;
    e.slicer.open(e.drumAt(0).samplePath);
    await env.settle();
    await _golden('slice-refused-1440x900');
  });

  testWidgets('wavetable-browse-1440x900', (tester) async {
    final env = await pumpWavetable(tester, const Size(1440, 900));
    final s = env.model.editor.samples;
    s.openBrowser(mode: BrowserMode.wavetable);
    s.highlight('SAMPLES/WAVETABLES/Reed Morph.wav');
    await env.settle();
    await _golden('wavetable-browse-1440x900');
  });

  testWidgets('sample-zoom-1440x900', (tester) async {
    final env = await pumpSampleSynth(tester, const Size(1440, 900));
    env.model.editor.samples.setZoom(64);
    await env.settle();
    await _golden('sample-zoom-1440x900');
  });

  testWidgets('kit-midi-drum-1440x900', (tester) async {
    await pumpKit(tester, const Size(1440, 900), drum: 7);
    await _golden('kit-midi-drum-1440x900');
  });

  testWidgets('kit-removed-1440x900', (tester) async {
    final env = await pumpKit(tester, const Size(1440, 900), drum: 4);
    await env.model.editor.removeDrum();
    await env.settle();
    await _golden('kit-removed-1440x900');
  });

  // The value a golden shows doesn't come from a std50 the fake rounds.
  test('Kit FX frequency shows as the prototype\'s', () {
    final freq = catalogueKitFxSettings.firstWhere(
      (s) => s.name == 'defaultParams.lpf.frequency',
    );
    expect(shownNumber(freq, storedNumber(freq, 42)), 42);
  });
}
