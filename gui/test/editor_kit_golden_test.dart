import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/catalogue/catalogue.g.dart';
import 'package:deluge_engine_gui/catalogue/values.dart';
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
