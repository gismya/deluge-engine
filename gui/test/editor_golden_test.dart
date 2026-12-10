import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'editor_helper.dart';
import 'golden_helper.dart';

/// The prototype's C state (spec-v2 §11.12): Night Bass 2 edited, Filters
/// selected, a note played on the keyboard; with B's knobs, the [knob]
/// selected (B's golden selects LPF Frequency).
Future<EditorEnv> _pumpNightBass(
  WidgetTester tester,
  Size size, {
  String path = 'SYNTHS/Night Bass 2.XML',
  String module = 'Filters',
  String? knob = 'defaultParams.lpfFrequency',
}) async {
  final env = await pumpEditor(tester, size: size, open: path);
  final e = env.model.editor;
  e.selectModule(module);
  final freq = settingNamed('defaultParams.lpfFrequency')!;
  await e.setValue(freq.name, numberValue(storedNumber(freq, 18)));
  await e.playNote(33, on: true, velocity: 92);
  env.backend.setVoices(2);
  await env.settle();
  if (knob != null) await env.tap(find.byKey(ValueKey('knob-$knob')));
  return env;
}

void main() {
  setUpAll(() async {
    installTolerantGoldenComparator('test/editor_golden_test.dart');
    await loadTestFonts();
  });

  for (final size in const [
    Size(1440, 900),
    Size(1100, 720),
    Size(1280, 800),
    Size(800, 1280),
  ]) {
    final tag = '${size.width.toInt()}x${size.height.toInt()}';
    testWidgets('editor-$tag', (tester) async {
      await _pumpNightBass(tester, size);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/editor-$tag.png'),
      );
    });
  }

  testWidgets('editor-fm-1440x900', (tester) async {
    await _pumpNightBass(
      tester,
      const Size(1440, 900),
      path: 'SYNTHS/FM Bell.XML',
      module: 'Oscillator 1',
      knob: null,
    );
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/editor-fm-1440x900.png'),
    );
  });

  testWidgets('editor-show-hidden-1440x900', (tester) async {
    final env = await _pumpNightBass(
      tester,
      const Size(1440, 900),
      module: 'Oscillator 1',
      knob: null,
    );
    env.model.editor.setShowHidden(true);
    await env.settle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/editor-show-hidden-1440x900.png'),
    );
  });

  // G21's drawn shapes (spec-v2 §11.3): no prototype golden, a human check.
  for (final (tag, module, knob) in const [
    ('envelope', 'Envelope 1', 'defaultParams.envelope1.decay'),
    ('lfo', 'LFO 1', 'defaultParams.lfo1Rate'),
  ]) {
    testWidgets('editor-$tag-1440x900', (tester) async {
      await _pumpNightBass(
        tester,
        const Size(1440, 900),
        module: module,
        knob: knob,
      );
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/editor-$tag-1440x900.png'),
      );
    });
  }

  testWidgets('editor-empty-1440x900', (tester) async {
    await pumpEditor(tester);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/editor-empty-1440x900.png'),
    );
  });
}
