import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/model/send_flow.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'editor_helper.dart';
import 'golden_helper.dart';
import 'send_helper.dart';

const _kit = 'KITS/000 TR-808.XML';
const _kick = 'SAMPLES/Long/Kick Room.wav';
const _rain = 'SAMPLES/Long/Rain Long.wav';
const _hat = 'SAMPLES/Long/Hat.wav';

Finder _key(String k) => find.byKey(ValueKey(k));

String _text(WidgetTester tester, String key) =>
    tester.widget<Text>(_key(key)).data!;

bool _enabled(WidgetTester tester, Finder f) =>
    tester.widget<AppButton>(f).onTap != null;

/// The Kit names a 1 MB and a 2 MB sample the Deluge lacks, and a hat it has
/// at the same size: 3,007,400 bytes to send with the preset.
Future<EditorEnv> _pumpKit(
  WidgetTester tester, {
  Size size = const Size(1440, 900),
  DateTime Function()? now,
}) async {
  final env = await pumpSend(tester, size: size, open: _kit, now: now);
  final deluge = env.backend.deluge;
  deluge.samplesOf = (_) => const [
    (_kick, 1000000),
    (_rain, 2000000),
    (_hat, 40000),
  ];
  deluge.files.add(_hat);
  deluge.sizes[_hat] = 40000;
  return env;
}

Future<void> _send(EditorEnv env) async {
  await env.tester.ensureVisible(_key('editor-send'));
  await env.tap(_key('editor-send'));
}

void main() {
  setUpAll(loadTestFonts);

  testWidgets('progress counts bytes over every file sent', (tester) async {
    var clock = DateTime(2026, 12, 11, 12);
    final env = await _pumpKit(tester, now: () => clock);
    env.backend.deluge.hold = true;
    await _send(env);

    expect(_key('send-dock'), findsOneWidget);
    expect(
      _text(tester, 'send-dock-title'),
      'Sending 000 TR-808 to the Deluge',
    );
    // Half of 3,007,400 bytes; the time left at 37 KB/s until the send's own
    // rate is known.
    expect(
      _text(tester, 'send-dock-line'),
      '1.5 MB of 3.0 MB  ·  sample 2 of 2  ·  about 41 s left',
    );
    expect(_text(tester, 'send-trigger-text'), '50%');
    final bar = tester.getSize(_key('send-dock-bar'));
    final fill = tester.getSize(
      find.descendant(
        of: _key('send-dock-bar'),
        matching: find.byType(FractionallySizedBox),
      ),
    );
    expect(fill.width / bar.width, closeTo(0.5, 0.01));
    // What's done, the file being sent with its percent, the preset last.
    expect(
      find.text('1 sent  ·  1 on the Deluge already, so not sent'),
      findsOneWidget,
    );
    expect(find.text(_rain), findsOneWidget);
    expect(find.text('25%'), findsOneWidget);
    final dock = _key('send-dock');
    expect(
      find.descendant(of: dock, matching: find.text(_kit)),
      findsOneWidget,
    );
    expect(find.text('last'), findsOneWidget);
    // Send is disabled while a send runs.
    expect(_enabled(tester, _key('editor-send')), isFalse);

    // Once it has run a while, the send's own rate: 1,503,700 bytes in 10 s.
    clock = clock.add(const Duration(seconds: 10));
    env.model.delugeSend.notifyListeners();
    await tester.pump();
    expect(_text(tester, 'send-dock-line'), endsWith('about 10 s left'));

    // Hide files shrinks it to the bar and its line.
    await env.tap(_key('send-dock-files'));
    expect(find.text(_rain), findsNothing);
    expect(_key('send-dock-line'), findsOneWidget);
    await env.tap(_key('send-dock-files'));
    expect(find.text(_rain), findsOneWidget);

    env.backend.deluge.release();
    await env.settle();
    expect(_text(tester, 'send-dock-title'), 'Sent 000 TR-808');
    expect(
      _text(tester, 'send-dock-line'),
      '2 samples and the preset, 3.0 MB in 10 s. 1 sample was on the Deluge '
      'already, so not sent.',
    );
    expect(find.text(kSentNote), findsOneWidget);
    expect(_text(tester, 'send-trigger-text'), 'Sent');
    expect(_enabled(tester, _key('editor-send')), isTrue);
    expect(env.backend.deluge.files, containsAll([_kick, _rain, _kit]));

    // Close ends the dock and the trigger.
    await env.tap(_key('send-dock-close'));
    expect(_key('send-dock'), findsNothing);
    expect(_key('send-trigger'), findsNothing);
  });

  testWidgets('a first SendProgress with no files: the Deluge is checked', (
    tester,
  ) async {
    final env = await _pumpKit(tester);
    env.backend.deluge.holdChecking = true;
    await _send(env);
    expect(_text(tester, 'send-dock-title'), 'Checking what the Deluge has');
    expect(_text(tester, 'send-trigger-text'), '0%');
    expect(_key('send-dock-files'), findsNothing);
    env.backend.deluge.release();
    await env.settle();
    expect(_text(tester, 'send-dock-title'), 'Sent 000 TR-808');
  });

  testWidgets('Cancel sends CancelSend and ends cleanly', (tester) async {
    final env = await _pumpKit(tester);
    env.backend.deluge.hold = true;
    await _send(env);
    final id = env.sent(pb.ToEngine_Kind.sendToDeluge).single.sendToDeluge.id;

    await env.tap(_key('send-dock-cancel'));
    final cancels = env.sent(pb.ToEngine_Kind.cancelSend);
    expect(cancels.single.cancelSend.id, id);

    expect(_text(tester, 'send-dock-title'), 'Send cancelled');
    expect(
      _text(tester, 'send-dock-line'),
      '1 of 2 samples was sent and stay on the Deluge; a later send skips '
      "them. $_kit wasn't sent, so the Deluge never has it without its "
      'samples.',
    );
    expect(_text(tester, 'send-trigger-text'), 'Cancelled');
    expect(env.model.delugeSend.busy, isFalse);
    expect(_enabled(tester, _key('editor-send')), isTrue);
    // The sample sent whole stays; the preset never went.
    expect(env.backend.deluge.files, contains(_kick));
    expect(env.backend.deluge.files, isNot(contains(_kit)));
    expect(env.model.statusMessage, 'Send cancelled: $_kit was not sent');

    await env.tap(_key('send-dock-close'));
    expect(_key('send-trigger'), findsNothing);
  });

  testWidgets('a sample at the same path with another size: nothing is sent, '
      'and the error lists the samples', (tester) async {
    final env = await _pumpKit(tester);
    final deluge = env.backend.deluge;
    deluge.files.addAll([_kick, _rain]);
    deluge.sizes[_kick] = 55000;
    deluge.sizes[_rain] = 26000;
    await _send(env);

    expect(_text(tester, 'send-dock-title'), 'Nothing was sent');
    expect(
      _text(tester, 'send-dock-line'),
      "2 samples on the Deluge have the same path as this sound's but "
      "another size. They may be other presets' samples, so the app never "
      'replaces them, and nothing was written:',
    );
    for (final (path, here, there) in const [
      (_kick, '1.0 MB', '55 KB'),
      (_rain, '2.0 MB', '26 KB'),
    ]) {
      final row = _key('send-dock-clash-$path');
      expect(row, findsOneWidget);
      expect(
        find.descendant(of: row, matching: find.text('here $here')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row, matching: find.text('on the Deluge $there')),
        findsOneWidget,
      );
    }
    expect(_text(tester, 'send-dock-way-out'), contains('"Add sample…"'));
    expect(_text(tester, 'send-dock-way-out'), contains('SAMPLES/IMPORTED/'));
    expect(_text(tester, 'send-trigger-text'), 'Not sent');
    expect(deluge.files, isNot(contains(_kit)));
    expect(deluge.sizes[_kick], 55000);
    expect(
      env.model.statusMessage,
      'Nothing sent: 2 samples on the Deluge have the same path and another '
      'size',
    );
  });

  testWidgets("the preset's clash after its samples: they stay, the preset "
      "isn't sent", (tester) async {
    final env = await _pumpKit(tester);
    final deluge = env.backend.deluge;
    // E55's second check: the preset's path turns up while the samples go.
    deluge.clashBeforePreset = true;
    await _send(env);

    // The question is up; the dock no longer says sending.
    expect(_key('send-clash'), findsOneWidget);
    expect(_text(tester, 'send-dock-title'), 'Replace or keep both?');
    expect(_text(tester, 'send-trigger-text'), 'Asking');
    expect(
      _text(tester, 'send-dock-line'),
      startsWith('2 samples were sent and stay on the Deluge'),
    );

    await env.tap(_key('send-clash-cancel'));
    expect(_text(tester, 'send-dock-title'), "000 TR-808 wasn't sent");
    expect(
      _text(tester, 'send-dock-line'),
      '2 samples were sent and stay on the Deluge; a later send skips them. '
      "$_kit is already on the Deluge, so the preset wasn't sent.",
    );
    expect(_text(tester, 'send-trigger-text'), 'Not sent');
    expect(deluge.files, containsAll([_kick, _rain]));
    expect(env.model.delugeSend.sentFiles, [_kick, _rain]);
  });

  testWidgets("the preset's clash after its samples, then Keep both", (
    tester,
  ) async {
    final env = await _pumpKit(tester);
    env.backend.deluge.clashBeforePreset = true;
    await _send(env);
    await env.tap(_key('send-clash-keep-both'));
    // The resend finds the samples there, and sends the preset under a new
    // name.
    expect(_text(tester, 'send-dock-title'), 'Sent 000 TR-808');
    expect(
      _text(tester, 'send-dock-line'),
      contains('It landed as KITS/000 TR-808 2.XML.'),
    );
  });

  testWidgets('a cancel while the Deluge is checked: nothing was written', (
    tester,
  ) async {
    final env = await _pumpKit(tester);
    env.backend.deluge.holdChecking = true;
    await _send(env);
    await env.tap(_key('send-dock-cancel'));
    expect(_text(tester, 'send-dock-title'), 'Send cancelled');
    expect(
      _text(tester, 'send-dock-line'),
      'Nothing was written: the send stopped while the Deluge was checked.',
    );
    expect(env.backend.deluge.files, [_hat]);
  });

  testWidgets('a failure after a sample: the sample sent stays', (
    tester,
  ) async {
    final env = await _pumpKit(tester);
    final deluge = env.backend.deluge;
    deluge.hold = true;
    deluge.nextError = 'write failed: FR_DISK_ERR';
    await _send(env);
    deluge.release();
    await env.settle();
    expect(_text(tester, 'send-dock-title'), 'Send failed');
    expect(env.model.delugeSend.sentFiles, [_kick]);
    expect(env.model.delugeSend.bytesSent, 1503700);
    expect(deluge.files, contains(_kick));
  });

  testWidgets('an Engine restart after a sample names the sample that stays', (
    tester,
  ) async {
    final env = await _pumpKit(tester);
    env.backend.deluge.hold = true;
    await _send(env);
    await env.model.restartBackend();
    await env.settle();
    expect(_text(tester, 'send-dock-title'), 'Send failed');
    expect(
      _text(tester, 'send-dock-line'),
      contains("the preset wasn't sent; 1 sample sent before it stays"),
    );
    expect(env.model.delugeSend.sentFiles, [_kick]);
  });

  testWidgets('a sample nobody has is listed, and nothing is sent', (
    tester,
  ) async {
    final env = await _pumpKit(tester);
    env.backend.deluge.samplesOf = (_) => const [(_kick, -1)];
    await _send(env);
    expect(_text(tester, 'send-dock-title'), 'Nothing was sent');
    expect(_key('send-dock-missing-$_kick'), findsOneWidget);
    expect(env.backend.deluge.files, isNot(contains(_kit)));
  });

  testWidgets("the preset's own clash, left unanswered: Not sent", (
    tester,
  ) async {
    final env = await pumpSend(tester);
    env.backend.deluge.files.add(nightBass2);
    await _send(env);
    expect(_key('send-clash'), findsOneWidget);
    await env.tap(_key('send-clash-cancel'));
    expect(_text(tester, 'send-dock-title'), 'Nothing was sent');
    expect(
      _text(tester, 'send-dock-line'),
      "$nightBass2 is already on the Deluge, and it wasn't replaced.",
    );
    expect(_text(tester, 'send-trigger-text'), 'Not sent');
  });

  testWidgets('the dock minimizes to the trigger and comes back', (
    tester,
  ) async {
    final env = await _pumpKit(tester);
    env.backend.deluge.hold = true;
    await _send(env);

    await env.tap(_key('send-dock-minimize'));
    expect(_key('send-dock'), findsNothing);
    expect(_text(tester, 'send-trigger-text'), '50%');
    await env.tap(_key('send-trigger'));
    expect(_key('send-dock'), findsOneWidget);
    await env.tap(_key('send-trigger'));
    expect(_key('send-dock'), findsNothing);

    // ⌘⇧U, as the trigger.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyU);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump();
    expect(_key('send-dock'), findsOneWidget);

    // From another screen, the trigger opens the Editor with the dock.
    await env.tap(_key('send-dock-minimize'));
    env.model.setMode(AppMode.piece);
    await env.settle();
    await env.tap(_key('send-trigger'));
    expect(env.model.mode, AppMode.editor);
    expect(_key('send-dock'), findsOneWidget);

    // The choice lasts the session: minimized, the send ends in the
    // trigger, and the next send starts there too.
    await env.tap(_key('send-dock-minimize'));
    env.backend.deluge.release();
    await env.settle();
    expect(_key('send-dock'), findsNothing);
    expect(_text(tester, 'send-trigger-text'), 'Sent');
    env.backend.deluge.hold = false;
    env.backend.deluge.files.remove(_kit);
    await _send(env);
    expect(_key('send-dock'), findsNothing);
    expect(_text(tester, 'send-trigger-text'), 'Sent');
    await env.tap(_key('send-trigger'));
    await env.tap(_key('send-dock-close'));
    expect(_key('send-trigger'), findsNothing);
  });

  for (final size in const [Size(1100, 720), Size(800, 1280), Size(640, 560)]) {
    testWidgets('the dock and the trigger fit at '
        '${size.width.toInt()}x${size.height.toInt()}', (tester) async {
      final env = await _pumpKit(tester, size: size);
      env.backend.deluge.hold = true;
      await _send(env);
      expect(_key('send-dock'), findsOneWidget);
      expect(_key('send-trigger'), findsOneWidget);
      expect(tester.takeException(), isNull);
      // The trigger sits in the top bar.
      expect(tester.getRect(_key('send-trigger')).top, lessThan(56));
      // At the least widths, the ring alone.
      expect(
        _key('send-trigger-text'),
        size.width < 720 ? findsNothing : findsOneWidget,
      );
    });
  }
}
