import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:deluge_engine_gui/model/send_flow.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:deluge_engine_gui/shell/settings_screen.dart';
import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'editor_helper.dart';
import 'golden_helper.dart';
import 'send_helper.dart';

const _nightBass = nightBass2;

Finder _key(String k) => find.byKey(ValueKey(k));

/// The SendToDeluge messages sent so far.
List<pb.SendToDeluge> _sends(EditorEnv env) => [
  for (final m in env.sent(pb.ToEngine_Kind.sendToDeluge)) m.sendToDeluge,
];

/// Whether [f]'s button is greyed: its tap does nothing.
bool _enabled(WidgetTester tester, Finder f) =>
    tester.widget<AppButton>(f).onTap != null;

void main() {
  // The real fonts: the preset bar is laid out for Inter (G8).
  setUpAll(loadTestFonts);

  group('Send to Deluge shows', () {
    testWidgets('not with no Deluge port and none set', (tester) async {
      final env = await pumpSend(tester, delugePorts: const []);
      expect(env.model.editor.isOpen, isTrue);
      expect(_key('editor-send'), findsNothing);
    });

    testWidgets('with a Deluge port listed', (tester) async {
      await pumpSend(tester);
      expect(_key('editor-send'), findsOneWidget);
      expect(find.text('Send to Deluge'), findsOneWidget);
    });

    testWidgets('with a port set and none listed', (tester) async {
      await pumpSend(
        tester,
        delugePorts: const [],
        delugePort: 'Deluge Port 1',
      );
      expect(_key('editor-send'), findsOneWidget);
    });

    testWidgets('not when the Backend can\'t send', (tester) async {
      await pumpSend(
        tester,
        capabilities: [
          for (final c in editorScreenCapabilities)
            if (c != Capabilities.sendToDeluge) c,
        ],
      );
      expect(_key('editor-send'), findsNothing);
    });

    testWidgets('when a Deluge is plugged in, and goes when it is unplugged', (
      tester,
    ) async {
      final env = await pumpSend(tester, delugePorts: const []);
      expect(_key('editor-send'), findsNothing);
      env.backend.emitDevices(
        audioOutputs: const ['MacBook Pro Speakers'],
        midiInputs: const ['KeyStep 37'],
        delugePorts: const ['Deluge Port 1', 'Deluge Port 2'],
      );
      await env.settle();
      expect(_key('editor-send'), findsOneWidget);
      env.backend.emitDevices(
        audioOutputs: const ['MacBook Pro Speakers'],
        midiInputs: const ['KeyStep 37'],
        delugePorts: const [],
      );
      await env.settle();
      expect(_key('editor-send'), findsNothing);
    });
  });

  testWidgets('Send is enabled only when the sound has a file', (tester) async {
    final env = await pumpSend(tester, open: null);
    await env.model.editor.open(xml: '<sound/>', name: 'Unsaved pad');
    await env.settle();
    expect(find.text('Unsaved'), findsOneWidget);
    expect(_enabled(tester, _key('editor-send')), isFalse);
    await env.tap(_key('editor-send'));
    expect(_sends(env), isEmpty);

    await env.open(_nightBass);
    expect(_enabled(tester, _key('editor-send')), isTrue);
  });

  testWidgets('a send shows its progress, then "Sent" with its note', (
    tester,
  ) async {
    final env = await pumpSend(tester);
    final name = tester.getRect(_key('editor-name'));
    env.backend.deluge.hold = true;
    await env.tap(_key('editor-send'));

    final send = _sends(env).single;
    expect(send.path, _nightBass);
    expect(send.onClash, pb.SendToDeluge_OnClash.ASK);
    // The send dock and the top bar's trigger show it (spec-v2 §13.5); Send
    // is disabled while it runs.
    expect(_key('send-dock'), findsOneWidget);
    expect(tester.widget<Text>(_key('send-trigger-text')).data, '50%');
    expect(_enabled(tester, _key('editor-send')), isFalse);
    expect(env.model.statusMessage, 'Sending $_nightBass to the Deluge…');

    env.backend.deluge.release();
    await env.settle();
    expect(_enabled(tester, _key('editor-send')), isTrue);
    expect(_key('editor-sent'), findsOneWidget);
    // The tag beside the file, and the trigger's end.
    expect(find.text('Sent'), findsNWidgets(2));
    // Beside the file, and the name stays put (G36).
    expect(tester.getRect(_key('editor-name')), name);
    expect(env.model.statusMessage, 'Sent $_nightBass. $kSentNote');
    expect(
      kSentNote,
      'A preset the Deluge already has loaded keeps its old version until '
      'you load it again.',
    );
    expect(env.backend.deluge.files, contains(_nightBass));

    // "Sent" is about this sound's file: opening another ends it.
    await env.open('SYNTHS/FM Bell.XML');
    expect(_key('editor-sent'), findsNothing);
  });

  testWidgets('with unsaved edits it sends the saved file and says so', (
    tester,
  ) async {
    final env = await pumpSend(tester);
    final e = env.model.editor;
    final freq = settingNamed('defaultParams.lpfFrequency')!;
    await e.setValue(freq.name, numberValue(storedNumber(freq, 18)));
    await env.settle();
    expect(e.edited, isTrue);
    expect(
      tester.widget<AppButton>(_key('editor-send')).tooltip,
      'Send the saved file, without the unsaved edits',
    );

    env.backend.deluge.hold = true;
    await env.tap(_key('editor-send'));
    expect(_sends(env).single.path, _nightBass);
    expect(
      env.model.statusMessage,
      'Sending the saved file $_nightBass to the Deluge, without the unsaved '
      'edits…',
    );
    env.backend.deluge.release();
    await env.settle();
    expect(
      env.model.statusMessage,
      'Sent the saved file $_nightBass, without the unsaved edits. '
      '$kSentNote',
    );
    // The edits stay: nothing was saved.
    expect(e.edited, isTrue);
  });

  group('a clash', () {
    testWidgets('asks, and Replace sends again with REPLACE', (tester) async {
      final env = await pumpSend(tester);
      env.backend.deluge.files.add(_nightBass);
      await env.tap(_key('editor-send'));
      expect(_key('send-clash'), findsOneWidget);
      expect(
        find.descendant(
          of: _key('send-clash'),
          matching: find.text('$_nightBass is already on the Deluge'),
        ),
        findsOneWidget,
      );

      await env.tap(_key('send-clash-replace'));
      await tester.pump(const Duration(milliseconds: 400));
      await env.settle();
      expect(_key('send-clash'), findsNothing);
      final sends = _sends(env);
      expect(sends.map((s) => s.onClash), [
        pb.SendToDeluge_OnClash.ASK,
        pb.SendToDeluge_OnClash.REPLACE,
      ]);
      expect(sends.map((s) => s.path), [_nightBass, _nightBass]);
      expect(_key('editor-sent'), findsOneWidget);
      expect(env.model.statusMessage, 'Sent $_nightBass. $kSentNote');
    });

    testWidgets('Keep both sends again with KEEP_BOTH, under a new name', (
      tester,
    ) async {
      final env = await pumpSend(tester);
      env.backend.deluge.files.add(_nightBass);
      await env.tap(_key('editor-send'));
      await env.tap(_key('send-clash-keep-both'));
      await tester.pump(const Duration(milliseconds: 400));
      await env.settle();
      final sends = _sends(env);
      expect(sends.map((s) => s.onClash), [
        pb.SendToDeluge_OnClash.ASK,
        pb.SendToDeluge_OnClash.KEEP_BOTH,
      ]);
      expect(sends.last.path, _nightBass);
      const renamed = 'SYNTHS/Night Bass 2 2.XML';
      expect(env.backend.deluge.files, contains(renamed));
      expect(env.model.statusMessage, 'Sent $renamed. $kSentNote');
    });

    testWidgets('Cancel sends nothing more', (tester) async {
      final env = await pumpSend(tester);
      env.backend.deluge.files.add(_nightBass);
      await env.tap(_key('editor-send'));
      await env.tap(_key('send-clash-cancel'));
      await tester.pump(const Duration(milliseconds: 400));
      await env.settle();
      expect(_sends(env), hasLength(1));
      expect(_key('editor-sent'), findsNothing);
      expect(
        env.model.statusMessage,
        'Not sent: $_nightBass is already on the Deluge',
      );
      expect(_enabled(tester, _key('editor-send')), isTrue);
    });
  });

  testWidgets('an error shows in the status line', (tester) async {
    final env = await pumpSend(tester);
    env.backend.deluge.nextError =
        'write failed (FR_DISK_ERR); partial file removed';
    await env.tap(_key('editor-send'));
    const line =
        "Couldn't send $_nightBass to the Deluge: write failed (FR_DISK_ERR); "
        'partial file removed';
    expect(env.model.statusMessage, line);
    expect(env.model.lastError, line);
    expect(find.text(line), findsOneWidget);
    expect(_key('editor-sent'), findsNothing);
    expect(_enabled(tester, _key('editor-send')), isTrue);
  });

  testWidgets('a set port that is gone fails with the Engine\'s error', (
    tester,
  ) async {
    final env = await pumpSend(
      tester,
      delugePorts: const [],
      delugePort: 'Deluge Port 1',
    );
    await env.tap(_key('editor-send'));
    expect(
      env.model.statusMessage,
      "Couldn't send $_nightBass to the Deluge: no MIDI port named "
      "'Deluge Port 1' is there now",
    );
  });

  testWidgets('an ErrorReply for send_to_deluge ends the send', (tester) async {
    final env = await pumpSend(tester);
    env.backend.deluge.hold = true;
    await env.tap(_key('editor-send'));
    env.backend.emitEvent(
      pb.FromEngine(
        error: pb.ErrorReply(
          command: 'send_to_deluge',
          message: 'no route to a Deluge here',
        ),
      ),
    );
    await env.settle();
    expect(env.model.delugeSend.busy, isFalse);
    expect(find.text('Send failed'), findsOneWidget);
    expect(
      env.model.statusMessage,
      "Couldn't send $_nightBass to the Deluge: no route to a Deluge here",
    );
  });

  group('the Deluge port in Settings', () {
    testWidgets('is sent in SetDevices with the audio output and MIDI '
        'inputs', (tester) async {
      final env = await pumpSend(
        tester,
        delugePorts: const ['Deluge Port 1', 'Deluge Port 2'],
      );
      // The saved devices go out whole when the Engine starts.
      var d = env.sent(pb.ToEngine_Kind.setDevices).last.setDevices;
      expect(d.delugePort, '');

      await env.tap(_key('open-settings'));
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(
        tester.widget<Text>(_key('settings-deluge-port-status')).data,
        'Send to Deluge uses Deluge Port 1.',
      );
      await tester.tap(_key('settings-deluge-port'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Deluge Port 2').last);
      await tester.pumpAndSettle();

      d = env.sent(pb.ToEngine_Kind.setDevices).last.setDevices;
      expect(d.delugePort, 'Deluge Port 2');
      expect(d.audioOutput, 'External Headphones');
      expect(d.midiInputs, ['KeyStep 37']);
      expect(env.model.selectedDelugePort, 'Deluge Port 2');
      expect(env.model.toDocumentState().delugePort, 'Deluge Port 2');
      expect(env.backend.delugePortSet, 'Deluge Port 2');
      expect(
        tester.widget<Text>(_key('settings-deluge-port-status')).data,
        'Send to Deluge uses Deluge Port 2.',
      );

      // Auto goes back to '': found by name.
      await tester.tap(_key('settings-deluge-port'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Auto').last);
      await tester.pumpAndSettle();
      d = env.sent(pb.ToEngine_Kind.setDevices).last.setDevices;
      expect(d.delugePort, '');
      expect(d.audioOutput, 'External Headphones');
    });

    testWidgets('a saved port goes out at start, and is marked when it isn\'t '
        'connected', (tester) async {
      final env = await pumpSend(
        tester,
        delugePorts: const [],
        delugePort: 'Deluge Port 1',
      );
      final d = env.sent(pb.ToEngine_Kind.setDevices).first.setDevices;
      expect(d.delugePort, 'Deluge Port 1');
      expect(d.audioOutput, 'External Headphones');
      await env.tap(_key('open-settings'));
      expect(find.text('Deluge Port 1 (not connected)'), findsOneWidget);
    });

    testWidgets('isn\'t there when the Backend can\'t send', (tester) async {
      final env = await pumpSend(
        tester,
        capabilities: [
          for (final c in editorScreenCapabilities)
            if (c != Capabilities.sendToDeluge) c,
        ],
      );
      await env.tap(_key('open-settings'));
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(_key('settings-deluge-port'), findsNothing);
    });
  });

  testWidgets('an Engine restart ends a send under way', (tester) async {
    final env = await pumpSend(tester);
    env.backend.deluge.hold = true;
    await env.tap(_key('editor-send'));
    expect(env.model.delugeSend.busy, isTrue);
    await env.model.restartBackend();
    await env.settle();
    expect(env.model.delugeSend.busy, isFalse);
  });

  for (final size in const [Size(1100, 720), Size(800, 1280), Size(640, 560)]) {
    testWidgets('the preset bar fits Send and "Sent" at '
        '${size.width.toInt()}x${size.height.toInt()}', (tester) async {
      final env = await pumpSend(tester, size: size);
      await tester.ensureVisible(_key('editor-send'));
      await env.tap(_key('editor-send'));
      expect(_key('editor-sent'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
