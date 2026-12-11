import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/catalogue/catalogue.g.dart';
import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:deluge_engine_gui/model/editor_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'editor_helper.dart';
import 'golden_helper.dart';

/// The Editor's capabilities with Kits (spec-v2 §13).
const kitCapabilities = [...editorScreenCapabilities, Capabilities.kits];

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
