import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:deluge_engine_gui/model/starting_sounds.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'editor_helper.dart';
import 'golden_helper.dart';

const _nightBass = 'SYNTHS/Night Bass 2.XML';

Finder _key(String k) => find.byKey(ValueKey(k));

/// Starting sound's menu, its submenus and its questions (spec-v2 §11.9).
void main() {
  setUpAll(() async {
    installTolerantGoldenComparator('test/starting_sounds_golden_test.dart');
    await loadTestFonts();
  });

  Future<void> menu(EditorEnv env, [String? then]) async {
    await env.tester.ensureVisible(_key('starting-sound'));
    for (final k in ['starting-sound', ?then]) {
      await env.tester.tap(_key(k));
      await env.tester.pump();
      await env.tester.pump(const Duration(milliseconds: 400));
      await env.settle();
    }
  }

  /// Two rolls from Night Bass 2: Pad 4120, then Pad 4121, with an edit.
  Future<EditorEnv> rolled(WidgetTester tester, Size size) async {
    final env = await pumpEditor(tester, size: size, open: _nightBass);
    for (var i = 0; i < 2; i++) {
      await env.model.starting.roll('pad');
      await env.settle();
      await tester.pump(kRollAuditionLength);
    }
    final lpf = settingNamed('defaultParams.lpfFrequency')!;
    await env.model.editor.setValue(
      lpf.name,
      numberValue(storedNumber(lpf, 45)),
    );
    await env.settle();
    return env;
  }

  for (final size in const [
    Size(1440, 900),
    Size(1100, 720),
    Size(1280, 800),
    Size(800, 1280),
  ]) {
    final tag = '${size.width.toInt()}x${size.height.toInt()}';

    testWidgets('starting-sound-menu-$tag', (tester) async {
      final env = await rolled(tester, size);
      await menu(env);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/starting-sound-menu-$tag.png'),
      );
    });
  }

  const size = Size(1440, 900);

  testWidgets('starting-sound-history-1440x900', (tester) async {
    final env = await rolled(tester, size);
    await menu(env, 'roll-history');
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/starting-sound-history-1440x900.png'),
    );
  });

  testWidgets('starting-sound-areas-1440x900', (tester) async {
    final env = await pumpEditor(tester, size: size, open: _nightBass);
    await menu(env, 'roll-areas');
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/starting-sound-areas-1440x900.png'),
    );
  });

  testWidgets('starting-sound-ask-1440x900', (tester) async {
    final env = await pumpEditor(tester, size: size, open: _nightBass);
    await menu(env, 'roll-areas');
    await tester.tap(_key('roll-area-filter'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await env.settle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/starting-sound-ask-1440x900.png'),
    );
  });

  testWidgets('starting-sound-roll-number-1440x900', (tester) async {
    final env = await rolled(tester, size);
    await menu(env, 'roll-number');
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/starting-sound-roll-number-1440x900.png'),
    );
  });

  // Rolling with no sound open: the button says so.
  testWidgets('starting-sound-rolling-1440x900', (tester) async {
    final env = await pumpEditor(tester, size: size);
    env.backend.holdRolls = true;
    await env.model.starting.roll('bell');
    await env.settle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/starting-sound-rolling-1440x900.png'),
    );
  });
}
