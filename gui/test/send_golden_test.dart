import 'package:deluge_engine_gui/backend/fake_deluge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'editor_helper.dart';
import 'golden_helper.dart';
import 'send_helper.dart';

const _kit = 'KITS/000 TR-808.XML';

/// The prototype's long send (`prototype/editor` a73e0b1, `send-progress`):
/// the Kit's drums, three on the Deluge already, and a 5.3 MB sample last.
const List<FakeSendSample> _samples = [
  ('SAMPLES/Tape Kicks/Kick Tape 03.wav', 50000),
  ('SAMPLES/Tape Snares/Snare Tight.wav', 61000),
  ('SAMPLES/Hats/Hat Closed Tin.wav', 36000),
  ('SAMPLES/Hats/Hat Open Tin.wav', 42000),
  ('SAMPLES/Claps/Clap Dry.wav', 42000),
  ('SAMPLES/Toms/Tom Low Box.wav', 49000),
  ('SAMPLES/Shakers/Shaker Seed.wav', 19000),
  ('SAMPLES/Found/Field Bottle.wav', 30000),
  ('SAMPLES/Found/Rain on Tin.wav', 5300000),
];

/// The Kit open, its send held at 2.3 MB of 5.5 MB: sample 6 of 6.
Future<EditorEnv> _longSend(WidgetTester tester, Size size) async {
  final env = await pumpSend(tester, size: size, open: _kit);
  final deluge = env.backend.deluge;
  deluge.samplesOf = (_) => _samples;
  for (final i in const [2, 3, 6]) {
    deluge.files.add(_samples[i].$1);
  }
  deluge.hold = true;
  deluge.holdAt = 2300000 / 5539400;
  await _tapSend(env);
  return env;
}

Future<void> _tapSend(EditorEnv env) async {
  await env.tester.ensureVisible(find.byKey(const ValueKey('editor-send')));
  await env.tap(find.byKey(const ValueKey('editor-send')));
}

Future<void> _golden(String name) => expectLater(
  find.byType(MaterialApp),
  matchesGoldenFile('goldens/$name.png'),
);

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
    testWidgets('send-preset-clash-$tag', (tester) async {
      final env = await pumpSend(tester, size: size);
      env.backend.deluge.files.add('SYNTHS/Night Bass 2.XML');
      await tester.ensureVisible(find.byKey(const ValueKey('editor-send')));
      await env.tap(find.byKey(const ValueKey('editor-send')));
      await tester.pump(const Duration(milliseconds: 400));
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/send-preset-clash-$tag.png'),
      );
    });

    // The send dock over a long send with samples (spec-v2 §13.5), the
    // trigger lit.
    testWidgets('send-progress-$tag', (tester) async {
      await _longSend(tester, size);
      await _golden('send-progress-$tag');
    });

    // Minimized: the trigger is the send's only presence.
    testWidgets('send-collapsed-$tag', (tester) async {
      final env = await _longSend(tester, size);
      await env.tap(find.byKey(const ValueKey('send-dock-minimize')));
      await _golden('send-collapsed-$tag');
    });

    // Two samples on the Deluge at another size: nothing was sent.
    testWidgets('send-clash-$tag', (tester) async {
      final env = await pumpSend(tester, size: size, open: _kit);
      final deluge = env.backend.deluge;
      deluge.samplesOf = (_) => _samples;
      deluge.files.addAll([_samples[1].$1, _samples[4].$1]);
      deluge.sizes[_samples[1].$1] = 55000;
      deluge.sizes[_samples[4].$1] = 26000;
      await _tapSend(env);
      await _golden('send-clash-$tag');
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

  // The ends, at 1440×900 as the prototype has them.
  testWidgets('send-done-1440x900', (tester) async {
    final env = await _longSend(tester, const Size(1440, 900));
    env.backend.deluge.release();
    await env.settle();
    await _golden('send-done-1440x900');
  });

  testWidgets('send-cancelled-1440x900', (tester) async {
    final env = await _longSend(tester, const Size(1440, 900));
    await env.tap(find.byKey(const ValueKey('send-dock-cancel')));
    await _golden('send-cancelled-1440x900');
  });
}
