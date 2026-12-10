import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'editor_helper.dart';
import 'golden_helper.dart';

/// The Save as dialog (spec-v2 §6.2, §11.8) over the Editor: Rich Saw Bass
/// edited, its default name, or [name] typed in.
Future<void> _pumpSaveAs(WidgetTester tester, Size size, {String? name}) async {
  final env = await pumpEditor(
    tester,
    size: size,
    open: 'SYNTHS/000 Rich Saw Bass.XML',
  );
  final e = env.model.editor;
  e.selectModule('Filters');
  final res = settingNamed('defaultParams.lpfResonance')!;
  await e.setValue(res.name, numberValue(storedNumber(res, 30)));
  await env.settle();
  await tester.ensureVisible(find.byKey(const ValueKey('editor-save-as')));
  await tester.tap(find.byKey(const ValueKey('editor-save-as')));
  await tester.pumpAndSettle();
  if (name != null) {
    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('save-as-name')),
        matching: find.byType(TextField),
      ),
      name,
    );
    await tester.pump();
  }
}

void main() {
  setUpAll(() async {
    installTolerantGoldenComparator('test/save_golden_test.dart');
    await loadTestFonts();
  });

  testWidgets('save-as-1440x900', (tester) async {
    await _pumpSaveAs(tester, const Size(1440, 900));
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/save-as-1440x900.png'),
    );
  });

  // A factory preset's name: refused, with the next free name (spec-v2
  // §6.2).
  for (final size in const [
    Size(1440, 900),
    Size(1100, 720),
    Size(1280, 800),
    Size(800, 1280),
  ]) {
    final tag = '${size.width.toInt()}x${size.height.toInt()}';
    testWidgets('save-as-refused-$tag', (tester) async {
      await _pumpSaveAs(tester, size, name: '001 Sync Bass');
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/save-as-refused-$tag.png'),
      );
    });
  }

  // Edit on a Setup pad (spec-v2 §11.2): Synth pads with the editor; the
  // Kit on channel 10 has none.
  for (final size in const [Size(1100, 720), Size(640, 560)]) {
    final tag = '${size.width.toInt()}x${size.height.toInt()}';
    testWidgets('setup-edit-$tag', (tester) async {
      await pumpEditor(tester, size: size, mode: AppMode.setup);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/setup-edit-$tag.png'),
      );
    });
  }
}
