import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'golden_helper.dart';
import 'send_helper.dart';

void main() {
  setUpAll(() async {
    installTolerantGoldenComparator('test/send_golden_test.dart');
    await loadTestFonts();
  });

  for (final size in const [
    Size(1440, 900),
    Size(1100, 720),
    Size(1280, 800),
    Size(800, 1280),
  ]) {
    final tag = '${size.width.toInt()}x${size.height.toInt()}';

    // The clash question (spec-v2 §7.2 step 2): Night Bass 2 is already on
    // the Deluge.
    testWidgets('send-clash-$tag', (tester) async {
      final env = await pumpSend(tester, size: size);
      env.backend.deluge.files.add('SYNTHS/Night Bass 2.XML');
      await tester.ensureVisible(find.byKey(const ValueKey('editor-send')));
      await env.tap(find.byKey(const ValueKey('editor-send')));
      await tester.pump(const Duration(milliseconds: 400));
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/send-clash-$tag.png'),
      );
    });

    // Settings with the Deluge port (spec-v2 §11.11): two Deluge ports, Auto.
    testWidgets('settings-deluge-port-$tag', (tester) async {
      final env = await pumpSend(
        tester,
        size: size,
        delugePorts: const ['Deluge Port 1', 'Deluge Port 2'],
        open: null,
      );
      await env.tap(find.byKey(const ValueKey('open-settings')));
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/settings-deluge-port-$tag.png'),
      );
    });
  }
}
