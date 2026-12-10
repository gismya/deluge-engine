import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'editor_helper.dart';
import 'golden_helper.dart';

const _nightBass = 'SYNTHS/Night Bass 2.XML';

Finder _key(String k) => find.byKey(ValueKey(k));

/// Opens the Try in a Piece menu, with A rendered so each Part shows its
/// working pick.
Future<EditorEnv> _pumpMenu(WidgetTester tester, Size size) async {
  final env = await pumpEditor(tester, size: size, open: _nightBass);
  await env.model.renderB();
  await env.settle();
  await tester.pump(const Duration(milliseconds: 700));
  await env.settle();
  await tester.ensureVisible(_key('editor-try'));
  await env.settle();
  await env.tap(_key('editor-try'));
  await tester.pump(const Duration(milliseconds: 400));
  await env.settle();
  return env;
}

void main() {
  setUpAll(() async {
    installTolerantGoldenComparator('test/try_golden_test.dart');
    await loadTestFonts();
  });

  for (final size in const [
    Size(1440, 900),
    Size(1100, 720),
    Size(1280, 800),
    Size(800, 1280),
  ]) {
    final tag = '${size.width.toInt()}x${size.height.toInt()}';

    // The menu (spec-v2 §11.10): Acid techno's Synth Parts, each with its
    // working pick.
    testWidgets('try-menu-$tag', (tester) async {
      await _pumpMenu(tester, size);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/try-menu-$tag.png'),
      );
    });
  }

  // After a pick: Open in Piece and Try again under the preset bar.
  for (final size in const [Size(1440, 900), Size(800, 1280)]) {
    final tag = '${size.width.toInt()}x${size.height.toInt()}';
    testWidgets('try-done-$tag', (tester) async {
      final env = await _pumpMenu(tester, size);
      await env.tap(_key('try-part-part:0'));
      await tester.pump(const Duration(milliseconds: 400));
      await env.settle();
      await tester.pump(const Duration(milliseconds: 700));
      await env.settle();
      expect(_key('try-open-piece'), findsOneWidget);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/try-done-$tag.png'),
      );
    });
  }
}
