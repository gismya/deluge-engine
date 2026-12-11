import 'dart:async';

import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/backend/fake_backend.dart';
import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/model/send_flow.dart';
import 'package:deluge_engine_gui/model/state_store.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:fixnum/fixnum.dart';
import 'package:flutter_test/flutter_test.dart';

const _caps = [
  Capabilities.setups,
  Capabilities.audition,
  Capabilities.pieces,
  Capabilities.render,
  Capabilities.editor,
  Capabilities.sendToDeluge,
];

const _nightBass = 'SYNTHS/Night Bass 2.XML';

/// A FakeBackend whose SendToDeluge fails before it reaches the Engine
/// ([throwOnSend]), or whose ASK sends get a `SendClash` naming the path as
/// the Engine normalises it ([normalisedClash]: no leading slash, other case).
class _OddBackend extends FakeBackend {
  _OddBackend({
    this.throwOnSend = false,
    this.normalisedClash = false,
    this.throwOnCancel = false,
  })
    : super(
        capabilities: _caps,
        stepDelay: Duration.zero,
        restartDelay: Duration.zero,
      );

  final bool throwOnSend;

  /// CancelSend fails before it reaches the Engine.
  final bool throwOnCancel;
  final bool normalisedClash;

  @override
  Future<void> send(pb.ToEngine message) async {
    if (throwOnCancel && message.hasCancelSend()) {
      sentMessages.add(message);
      throw StateError('the Engine is gone');
    }
    if (message.hasSendToDeluge()) {
      final s = message.sendToDeluge;
      if (throwOnSend) {
        sentMessages.add(message);
        throw StateError('the Engine is gone');
      }
      if (normalisedClash && s.onClash == pb.SendToDeluge_OnClash.ASK) {
        sentMessages.add(message);
        emitEvent(
          pb.FromEngine(
            sendClash: pb.SendClash(id: s.id, path: 'synths/night bass 2.xml'),
          ),
        );
        return;
      }
    }
    return super.send(message);
  }
}

class _Env {
  _Env({List<String> delugePorts = const ['Deluge Port 1'], FakeBackend? using})
    : backend =
          using ??
          FakeBackend(
            capabilities: _caps,
            stepDelay: Duration.zero,
            restartDelay: Duration.zero,
            delugePorts: delugePorts,
          ) {
    model = AppModel(
      backend: backend,
      store: MemoryStateStore(
        initial: const AppDocumentState(cardFolder: '/cards/test'),
      ),
    );
  }

  final FakeBackend backend;
  late final AppModel model;
  SendFlow get send => model.delugeSend;

  Future<void> start({String? open = _nightBass}) async {
    await model.init();
    await pumpEventQueue();
    if (open != null) {
      await model.editor.open(path: open);
      await pumpEventQueue();
    }
  }

  List<pb.SendToDeluge> get sends => [
    for (final m in backend.sentMessages)
      if (m.hasSendToDeluge()) m.sendToDeluge,
  ];
}

void main() {
  group('SendFlow', () {
    test('sends the open sound\'s file and completes on SendDone', () async {
      final env = _Env();
      addTearDown(env.model.dispose);
      await env.start();
      expect(env.send.canSend, isTrue);
      final out = await env.send.send();
      expect(out.end, FlowEnd.done);
      expect(out.delugePath, _nightBass);
      expect(env.send.sent, isTrue);
      expect(env.send.sentTo, _nightBass);
      expect(env.sends.single.id, isNotEmpty);
    });

    test('refuses with no file, and while a send runs', () async {
      final env = _Env();
      addTearDown(env.model.dispose);
      await env.start(open: null);
      expect(env.send.canSend, isFalse);
      expect((await env.send.send()).end, FlowEnd.refused);

      await env.model.editor.open(path: _nightBass);
      await pumpEventQueue();
      env.backend.deluge.hold = true;
      final first = env.send.send();
      await pumpEventQueue();
      expect(env.send.busy, isTrue);
      expect(env.send.canSend, isFalse);
      expect((await env.send.send()).end, FlowEnd.refused);
      expect(env.sends, hasLength(1));
      env.backend.deluge.release();
      expect((await first).end, FlowEnd.done);
    });

    test('ignores replies for other ids', () async {
      final env = _Env();
      addTearDown(env.model.dispose);
      await env.start();
      env.backend.deluge.hold = true;
      final out = env.send.send();
      await pumpEventQueue();
      expect(env.send.progress, 0.5);
      env.backend.emitEvent(
        pb.FromEngine(
          sendProgress: pb.SendProgress(
            id: 'someone-else',
            doneBytes: Int64(1),
            totalBytes: Int64(100),
          ),
        ),
      );
      env.backend.emitEvent(
        pb.FromEngine(sendDone: pb.SendDone(id: 'someone-else', ok: false)),
      );
      env.backend.emitEvent(
        pb.FromEngine(
          sendClash: pb.SendClash(id: 'someone-else', path: 'X'),
        ),
      );
      await pumpEventQueue();
      expect(env.send.busy, isTrue);
      expect(env.send.progress, 0.5);
      env.backend.deluge.release();
      expect((await out).end, FlowEnd.done);
    });

    test(
      'a clash ends the send, and the answer goes with the same path',
      () async {
        final env = _Env();
        addTearDown(env.model.dispose);
        await env.start();
        env.backend.deluge.files.add(_nightBass.toLowerCase());
        final clash = await env.send.send();
        expect(clash.end, FlowEnd.clash);
        expect(clash.path, _nightBass);
        expect(env.send.busy, isFalse);
        expect(env.send.sent, isFalse);

        final kept = await env.send.send(
          resend: clash,
          onClash: pb.SendToDeluge_OnClash.KEEP_BOTH,
        );
        expect(kept.end, FlowEnd.done);
        expect(kept.delugePath, 'SYNTHS/Night Bass 2 2.XML');
        expect(env.sends.last.onClash, pb.SendToDeluge_OnClash.KEEP_BOTH);
        expect(env.sends.last.path, _nightBass);
      },
    );

    test('a request that fails to go out shows in the status line', () async {
      final env = _Env(using: _OddBackend(throwOnSend: true));
      addTearDown(env.model.dispose);
      await env.start();
      final out = await env.send.send();
      expect(out.end, FlowEnd.failed);
      expect(env.send.busy, isFalse);
      const line =
          "Couldn't send $_nightBass to the Deluge: Bad state: the Engine is "
          'gone';
      expect(env.model.statusMessage, line);
      expect(env.model.lastError, line);
    });

    test('the resend after a clash asks for the first send\'s path, with its '
        'unsaved-edits note', () async {
      final env = _Env(using: _OddBackend(normalisedClash: true));
      addTearDown(env.model.dispose);
      await env.start();
      final e = env.model.editor;
      final freq = settingNamed('defaultParams.lpfFrequency')!;
      await e.setValue(freq.name, numberValue(storedNumber(freq, 18)));
      await pumpEventQueue();
      expect(e.edited, isTrue);

      final clash = await env.send.send();
      expect(clash.end, FlowEnd.clash);
      expect(clash.path, _nightBass);
      expect(clash.withoutEdits, isTrue);

      final out = await env.send.send(
        resend: clash,
        onClash: pb.SendToDeluge_OnClash.REPLACE,
      );
      expect(env.sends.map((s) => s.path), [_nightBass, _nightBass]);
      expect(out.end, FlowEnd.done);
      expect(out.withoutEdits, isTrue);
      expect(
        env.model.statusMessage,
        'Sent the saved file $_nightBass, without the unsaved edits. '
        '$kSentNote',
      );
    });

    test('an Engine restart abandons the send under way and "Sent"', () async {
      final env = _Env();
      addTearDown(env.model.dispose);
      await env.start();
      await env.send.send();
      expect(env.send.sent, isTrue);
      env.backend.deluge.hold = true;
      final out = env.send.send(onClash: pb.SendToDeluge_OnClash.REPLACE);
      await pumpEventQueue();
      await env.model.restartBackend();
      await pumpEventQueue();
      expect((await out).end, FlowEnd.abandoned);
      expect(env.send.busy, isFalse);
      expect(env.send.sent, isFalse);
    });

    test('an ErrorReply for another command leaves the send alone', () async {
      final env = _Env();
      addTearDown(env.model.dispose);
      await env.start();
      env.backend.deluge.hold = true;
      final out = env.send.send();
      await pumpEventQueue();
      env.backend.emitEvent(
        pb.FromEngine(
          error: pb.ErrorReply(command: 'audition', message: 'nope'),
        ),
      );
      await pumpEventQueue();
      expect(env.send.busy, isTrue);
      env.backend.deluge.release();
      expect((await out).end, FlowEnd.done);
    });
  });

  group('FakeDeluge', () {
    test(
      'Keep both takes the first free " N" name, compared without case',
      () async {
        final env = _Env();
        addTearDown(env.model.dispose);
        await env.start();
        env.backend.deluge.files.addAll([
          _nightBass,
          'synths/night bass 2 2.xml',
        ]);
        final out = await env.send.send(
          onClash: pb.SendToDeluge_OnClash.KEEP_BOTH,
        );
        expect(out.delugePath, 'SYNTHS/Night Bass 2 3.XML');
      },
    );

    test("a Cancel that can't reach the Engine can be tapped again", () async {
      final env = _Env(using: _OddBackend(throwOnCancel: true));
      addTearDown(env.model.dispose);
      await env.start();
      env.backend.deluge.hold = true;
      unawaited(env.send.send());
      await pumpEventQueue();
      await env.send.cancel();
      expect(env.send.busy, isTrue);
      expect(env.send.cancelling, isFalse);
      expect(env.model.statusMessage, startsWith("Couldn't cancel the send"));
      env.backend.deluge.release();
    });

    test('CancelSend stops a held send', () async {
      final env = _Env();
      addTearDown(env.model.dispose);
      await env.start();
      env.backend.deluge.hold = true;
      final out = env.send.send();
      await pumpEventQueue();
      await env.backend.cancelSend(env.backend.deluge.heldId!);
      final done = await out;
      expect(done.end, FlowEnd.failed);
      expect(done.error, contains('partial file removed'));
      expect(env.backend.deluge.files, isEmpty);
    });

    test('without the capability, sends are unimplemented', () async {
      final backend = FakeBackend(capabilities: const [Capabilities.editor]);
      addTearDown(backend.dispose);
      final errors = <String>[];
      backend.events.listen((e) {
        if (e.hasError()) errors.add(e.error.command);
      });
      await backend.start();
      await backend.sendToDeluge(id: 's1', path: _nightBass);
      await backend.cancelSend('s1');
      await pumpEventQueue();
      expect(errors, ['send_to_deluge', 'cancel_send']);
    });
  });

  test('state.json keeps the Deluge port', () {
    const state = AppDocumentState(
      audioOutput: 'Out',
      midiInputs: ['In'],
      delugePort: 'Deluge Port 2',
    );
    final back = AppDocumentState.fromJson(state.toJson())!;
    expect(back.delugePort, 'Deluge Port 2');
    expect(back.audioOutput, 'Out');
    expect(AppDocumentState.fromJson(<String, dynamic>{})!.delugePort, '');
  });
}
