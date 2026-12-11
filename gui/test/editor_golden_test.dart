import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:deluge_engine_gui/editor/module_list.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'editor_helper.dart';
import 'golden_helper.dart';

/// The prototype's C state (spec-v2 §11.12): Night Bass 2 edited, Filters
/// selected, a note played on the keyboard; with B's knobs, [knob] (if
/// any) selected. B's golden selects LPF Frequency.
Future<EditorEnv> _pumpNightBass(
  WidgetTester tester,
  Size size, {
  String path = 'SYNTHS/Night Bass 2.XML',
  String module = 'Filters',
  String? knob,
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
      await _pumpNightBass(tester, size, knob: 'defaultParams.lpfFrequency');
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/editor-$tag.png'),
      );
    });
  }

  // A cable being made (spec-v2 §11.12), as the prototype's patching
  // golden: LFO 1 patched to Osc 2's pulse width from the row, its amount
  // and polarity open.
  for (final size in const [
    Size(1440, 900),
    Size(1100, 720),
    Size(1280, 800),
    Size(800, 1280),
  ]) {
    final tag = '${size.width.toInt()}x${size.height.toInt()}';
    testWidgets('editor-cable-$tag', (tester) async {
      final env = await _pumpNightBass(tester, size, module: 'Oscillator 2');
      final e = env.model.editor;
      e.openSources('defaultParams.oscBPulseWidth');
      await e.makeCable('lfo1', 'defaultParams.oscBPulseWidth');
      await env.settle();
      // The row and its new cable in view, as the user sees them.
      await Scrollable.ensureVisible(
        tester.element(
          find.byKey(const ValueKey('setting-defaultParams.oscBPulseWidth')),
        ),
        alignment: 0.2,
      );
      await env.settle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/editor-cable-$tag.png'),
      );
    });
  }

  testWidgets('editor-cable-sources-1440x900', (tester) async {
    final env = await _pumpNightBass(
      tester,
      const Size(1440, 900),
      module: 'Oscillator 2',
    );
    env.model.editor.openSources('defaultParams.oscBPulseWidth');
    await env.settle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/editor-cable-sources-1440x900.png'),
    );
  });

  testWidgets('editor-new-cable-1440x900', (tester) async {
    final env = await _pumpNightBass(
      tester,
      const Size(1440, 900),
      module: 'Patch cables',
    );
    env.model.editor.startNewCable('lfo1');
    await env.settle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/editor-new-cable-1440x900.png'),
    );
  });

  // FM and Show hidden (spec-v2 §11.12), at v1's four sizes.
  for (final size in const [
    Size(1440, 900),
    Size(1100, 720),
    Size(1280, 800),
    Size(800, 1280),
  ]) {
    final tag = '${size.width.toInt()}x${size.height.toInt()}';
    testWidgets('editor-fm-$tag', (tester) async {
      await _pumpNightBass(
        tester,
        size,
        path: 'SYNTHS/FM Bell.XML',
        module: 'Oscillator 1',
      );
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/editor-fm-$tag.png'),
      );
    });

    testWidgets('editor-show-hidden-$tag', (tester) async {
      final env = await _pumpNightBass(tester, size, module: 'Oscillator 1');
      env.model.editor.setShowHidden(true);
      await env.settle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/editor-show-hidden-$tag.png'),
      );
    });
  }

  // The hidden list open (spec-v2 §11.4, G38), scrolled to its end.
  testWidgets('editor-hidden-open-1440x900', (tester) async {
    final env = await _pumpNightBass(
      tester,
      const Size(1440, 900),
      module: 'Oscillator 1',
    );
    env.model.editor.setHiddenListOpen(true);
    await env.settle();
    await Scrollable.ensureVisible(
      tester.element(find.byKey(const ValueKey('hidden-osc1.reversed'))),
      alignment: 0.5,
    );
    await env.settle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/editor-hidden-open-1440x900.png'),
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

  // The pad grid view (spec-v2 §11.6), as the prototype's A: LPF Frequency
  // selected from its pad. The reviewer compares these with
  // `a-pad-grid-*.png`.
  for (final size in const [Size(1440, 900), Size(1100, 720)]) {
    final tag = '${size.width.toInt()}x${size.height.toInt()}';
    testWidgets('editor-pads-$tag', (tester) async {
      final env = await _pumpNightBass(tester, size);
      await env.tap(find.text('Pads'));
      await env.tap(find.byKey(const ValueKey('pad-8-7')));
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/editor-pads-$tag.png'),
      );
    });
  }

  // A cable made on the grid: Osc 2's pulse width, then LFO 1's pad (the
  // prototype's `a-pad-grid-patching-1440x900.png`).
  testWidgets('editor-pads-patching-1440x900', (tester) async {
    final env = await _pumpNightBass(tester, const Size(1440, 900));
    await env.tap(find.text('Pads'));
    await env.tap(find.byKey(const ValueKey('pad-3-3')));
    await env.tap(find.byKey(const ValueKey('pad-source-14-5')));
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/editor-pads-patching-1440x900.png'),
    );
  });

  // The stretch goal's Not saved group (spec-v2 §15), with `try_unsaved`:
  // collapsed at the end of the module list, then open with the Song's
  // reverb in the pane. The prototype's "Not in the preset" group is the
  // nearest reference (`c-module-list-*.png` show it collapsed).
  for (final (tag, size, open) in const [
    ('not-saved-1440x900', Size(1440, 900), false),
    ('not-saved-open-1440x900', Size(1440, 900), true),
    ('not-saved-open-1100x720', Size(1100, 720), true),
  ]) {
    testWidgets('editor-$tag', (tester) async {
      final env = await pumpEditor(
        tester,
        size: size,
        capabilities: [...editorScreenCapabilities, Capabilities.tryUnsaved],
        open: 'SYNTHS/Night Bass 2.XML',
      );
      final e = env.model.editor;
      if (open) {
        e
          ..setNotSavedOpen(true)
          ..selectModule('Song reverb');
        final room = settingNamed('song.reverb.roomSize')!;
        await e.setValue(room.name, numberValue(storedNumber(room, 42)));
      }
      await env.settle();
      await tester.scrollUntilVisible(
        find.byKey(
          ValueKey(
            open ? 'editor-module-Bend range' : 'editor-group-not-saved',
          ),
        ),
        200,
        scrollable: find.descendant(
          of: find.byType(ModuleList),
          matching: find.byType(Scrollable),
        ),
      );
      await env.settle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/editor-$tag.png'),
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
