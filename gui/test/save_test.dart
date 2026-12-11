import 'dart:async';

import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/backend/fake_backend.dart';
import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/model/editor_model.dart';
import 'package:deluge_engine_gui/model/own_files.dart';
import 'package:deluge_engine_gui/model/save_flow.dart';
import 'package:deluge_engine_gui/model/state_store.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:flutter_test/flutter_test.dart';

const _caps = [
  Capabilities.setups,
  Capabilities.audition,
  Capabilities.pieces,
  Capabilities.render,
  Capabilities.editor,
  Capabilities.save,
];

const _card = '/cards/test';
const _richSaw = 'SYNTHS/000 Rich Saw Bass.XML';

/// A FakeBackend that can hold back `SoundXml`, as the Engine does for about
/// 1 s after an edit (spec-v2 §5.7).
class _SlowXmlBackend extends FakeBackend {
  _SlowXmlBackend()
    : super(
        capabilities: _caps,
        stepDelay: Duration.zero,
        restartDelay: Duration.zero,
      );

  bool holdXml = false;

  @override
  Stream<pb.FromEngine> get events =>
      super.events.where((m) => !(holdXml && m.hasSoundXml()));
}

class _Env {
  _Env({
    Map<int, String> bindings = const {},
    Map<String, List<String>> own = const {},
    DateTime Function()? now,
    List<String> caps = _caps,
    FakeBackend? using,
  }) : backend =
           using ??
           FakeBackend(
             capabilities: caps,
             stepDelay: Duration.zero,
             restartDelay: Duration.zero,
           ) {
    store = MemoryStateStore(
      initial: AppDocumentState(
        cardFolder: _card,
        setupBindings: bindings,
        ownFiles: OwnFiles.fromJson(own),
      ),
    );
    model = AppModel(backend: backend, store: store, now: now);
  }

  final FakeBackend backend;
  late final MemoryStateStore store;
  late final AppModel model;
  EditorModel get editor => model.editor;
  SaveFlow get saving => model.saving;

  Future<void> start() async {
    await model.init();
    await pumpEventQueue();
  }

  Future<void> open(String path) async {
    await editor.open(path: path);
    await pumpEventQueue();
  }

  int _resonance = 30;

  /// An edit with a change: the resonance one higher each time.
  Future<void> edit() async {
    final s = settingNamed('defaultParams.lpfResonance')!;
    await editor.setValue(s.name, numberValue(storedNumber(s, _resonance++)));
    await pumpEventQueue();
  }

  List<pb.SaveSound> get saves => [
    for (final m in backend.sentMessages)
      if (m.hasSaveSound()) m.saveSound,
  ];

  List<pb.SetCard> get setCards => [
    for (final m in backend.sentMessages)
      if (m.hasSetCard()) m.setCard,
  ];
}

void main() {
  group('Save as (spec-v2 §6.2, §11.8)', () {
    test(
      'a factory preset saves as a new file; it is then the user\'s own',
      () async {
        final env = _Env();
        await env.start();
        await env.open(_richSaw);
        await env.edit();
        expect(env.saving.canSave, isFalse);

        final d = env.saving.defaultSaveAs();
        expect((d.folder, d.name), ('SYNTHS', '000 Rich Saw Bass 2'));
        final out = await env.saving.saveAs(d.folder, d.name);

        expect(out.end, FlowEnd.done);
        expect(env.saves.single.path, 'SYNTHS/000 Rich Saw Bass 2.XML');
        expect(env.saves.single.overwrite, isFalse);
        expect(env.editor.sourcePath, 'SYNTHS/000 Rich Saw Bass 2.XML');
        expect(env.editor.name, '000 Rich Saw Bass 2');
        expect(env.editor.edited, isFalse);
        expect(env.saving.canSave, isFalse, reason: 'nothing to save yet');
        await env.edit();
        expect(env.saving.canSave, isTrue);
        expect(
          env.store.saved!.ownFiles.contains(
            _card,
            'SYNTHS/000 Rich Saw Bass 2.XML',
          ),
          isTrue,
        );
        expect(
          env.model.catalog.synths.map((s) => s.path),
          contains('SYNTHS/000 Rich Saw Bass 2.XML'),
        );
      },
    );

    test("never overwrites a file the app didn't save", () async {
      final env = _Env();
      await env.start();
      await env.open(_richSaw);
      await env.edit();

      for (final replace in [false, true]) {
        final out = await env.saving.saveAs(
          'SYNTHS',
          '001 Sync Bass',
          replace: replace,
        );
        expect(out.end, FlowEnd.refused);
        expect(out.check!.verdict, SaveAsVerdict.notOwn);
        expect(out.check!.suggestion, '001 Sync Bass 2');
      }
      expect(env.saves, isEmpty);
      expect(env.editor.edited, isTrue);
    });

    test('overwriting an own file asks first, then sends overwrite', () async {
      final env = _Env(
        own: {
          _card: ['SYNTHS/000 Rich Saw Bass.XML'],
        },
      );
      await env.start();
      await env.open('SYNTHS/001 Sync Bass.XML');
      await env.edit();

      final ask = await env.saving.saveAs('SYNTHS', '000 Rich Saw Bass');
      expect(ask.end, FlowEnd.clash);
      expect(ask.check!.verdict, SaveAsVerdict.replaceOwn);
      expect(env.saves, isEmpty);

      final out = await env.saving.saveAs(
        'SYNTHS',
        '000 Rich Saw Bass',
        replace: true,
      );
      expect(out.end, FlowEnd.done);
      expect(env.saves.single.overwrite, isTrue);
      expect(env.editor.sourcePath, _richSaw);
    });

    test('own files are per card folder', () async {
      final env = _Env(
        own: {
          '/cards/other': [_richSaw],
        },
      );
      await env.start();
      await env.open(_richSaw);
      await env.edit();
      expect(env.saving.canSave, isFalse);
      final out = await env.saving.saveAs('SYNTHS', '000 Rich Saw Bass');
      expect(out.check!.verdict, SaveAsVerdict.notOwn);
      expect(env.saves, isEmpty);
    });

    test("the folder of the sound's own file is the default", () async {
      final env = _Env(
        own: {
          _card: ['SYNTHS/MINE/Deep.XML'],
        },
      );
      env.backend.addCardFile('SYNTHS/MINE/Deep.XML');
      await env.start();
      await env.open('SYNTHS/MINE/Deep.XML');
      final d = env.saving.defaultSaveAs();
      expect((d.folder, d.name), ('SYNTHS/MINE', 'Deep 2'));
      expect(env.saving.folders, containsAll(['SYNTHS', 'SYNTHS/MINE']));
    });

    test("the Engine's exists shows in the status line", () async {
      final env = _Env();
      await env.start();
      await env.open(_richSaw);
      await env.edit();
      // An agent added it; the Catalog doesn't list it yet.
      env.backend.addCardFile('SYNTHS/Agent Bass.XML');
      final out = await env.saving.saveAs('SYNTHS', 'Agent Bass');
      expect(out.end, FlowEnd.failed);
      expect(out.error, 'exists');
      expect(env.model.statusMessage, contains('Agent Bass'));
      expect(env.editor.sourcePath, _richSaw);
      expect(env.editor.edited, isTrue);
      expect(
        env.store.saved?.ownFiles.contains(_card, 'SYNTHS/Agent Bass.XML'),
        isNot(isTrue),
      );
    });
  });

  group('an ErrorReply for save_sound (spec-v2 §5.8, §10.1)', () {
    test('unimplemented: the save ends, and the next one goes out', () async {
      final env = _Env(
        caps: _caps.where((c) => c != Capabilities.save).toList(),
      );
      await env.start();
      await env.open(_richSaw);
      await env.edit();
      final out = await env.saving
          .saveAs('SYNTHS', 'Mine')
          .timeout(const Duration(seconds: 1));
      expect(out.end, FlowEnd.failed);
      expect(out.error, contains('not implemented'));
      expect(env.saving.busy, isFalse);
      expect(env.model.statusMessage, contains('save_sound'));
      final again = await env.saving
          .saveAs('SYNTHS', 'Mine')
          .timeout(const Duration(seconds: 1));
      expect(again.end, FlowEnd.failed);
      expect(env.saves, hasLength(2));
    });

    test('a Piece playing live: refused; after Stop, Save as works', () async {
      final env = _Env(caps: [..._caps, Capabilities.playLive]);
      await env.start();
      await env.open(_richSaw);
      await env.edit();
      await env.backend.playPiece(pb.Recipe());
      final out = await env.saving
          .saveAs('SYNTHS', 'Mine')
          .timeout(const Duration(seconds: 1));
      expect(out.end, FlowEnd.failed);
      expect(env.saving.busy, isFalse);

      await env.backend.stopPiece();
      final again = await env.saving
          .saveAs('SYNTHS', 'Mine')
          .timeout(const Duration(seconds: 1));
      expect(again.end, FlowEnd.done);
      expect(env.editor.sourcePath, 'SYNTHS/Mine.XML');
    });

    test("SoundSaved's path matches the waiting save without case", () async {
      final env = _Env();
      await env.start();
      await env.open(_richSaw);
      await env.edit();
      final waiting = env.saving.saveAs('SYNTHS', 'Mine');
      env.saving.handleSaved(pb.SoundSaved(path: 'SYNTHS/MINE.XML', ok: true));
      final out = await waiting.timeout(const Duration(seconds: 1));
      expect(out.end, FlowEnd.done);
      expect(env.saving.busy, isFalse);
      await pumpEventQueue();
    });

    test("another command's ErrorReply doesn't end a save", () async {
      final env = _Env();
      await env.start();
      await env.open(_richSaw);
      await env.edit();
      final waiting = env.saving.saveAs('SYNTHS', 'Mine');
      expect(env.saving.busy, isTrue);
      env.backend.emitEvent(
        pb.FromEngine(
          error: pb.ErrorReply(command: 'audition', message: 'x'),
        ),
      );
      env.saving.handleSaved(pb.SoundSaved(path: 'SYNTHS/Other.XML', ok: true));
      expect(env.saving.busy, isTrue);
      final out = await waiting.timeout(const Duration(seconds: 1));
      expect(out.end, FlowEnd.done);
      expect(out.path, 'SYNTHS/Mine.XML');
    });
  });

  group('Save (spec-v2 §6.2)', () {
    test('an own file: overwrite true to its path', () async {
      final env = _Env(
        own: {
          _card: [_richSaw],
        },
      );
      await env.start();
      await env.open(_richSaw);
      expect(env.saving.canSave, isFalse, reason: 'no edits');
      await env.edit();
      expect(env.saving.canSave, isTrue);
      final out = await env.saving.save();
      expect(out.end, FlowEnd.done);
      expect(env.saves.single.path, _richSaw);
      expect(env.saves.single.overwrite, isTrue);
      expect(env.editor.edited, isFalse);
    });

    test('a file not on the list: Save sends nothing', () async {
      final env = _Env();
      await env.start();
      await env.open(_richSaw);
      await env.edit();
      final out = await env.saving.save();
      expect(out.end, FlowEnd.refused);
      expect(env.saves, isEmpty);
    });

    test('an Engine restart abandons the save waiting for its reply', () async {
      final env = _Env();
      await env.start();
      await env.open(_richSaw);
      await env.edit();
      final out = env.saving.saveAs('SYNTHS', 'Mine');
      // The restart lands before the SoundSaved, a microtask later.
      unawaited(env.backend.simulateFreeze());
      final end = await out.timeout(const Duration(seconds: 1));
      expect(end.end, FlowEnd.abandoned);
      expect(end.error, 'The Engine stopped before saving');
      expect(env.saving.busy, isFalse);
    });
  });

  group('a sound from a Setup Binding (spec-v2 §6.2, §11.8)', () {
    const bound = {1: _richSaw};

    Future<_Env> fromPad() async {
      final env = _Env(bindings: bound);
      await env.start();
      await env.editor.open(
        path: _richSaw,
        fromBinding: const BindingOrigin(1, _richSaw),
      );
      await pumpEventQueue();
      await env.edit();
      return env;
    }

    test('after Save as: offers channel 1; yes points the Binding', () async {
      final env = await fromPad();
      final out = await env.saving.saveAs('SYNTHS', 'Mine');
      expect(out.offer?.channel, 1);
      await env.saving.useInSetup(out.offer!, out.path);
      await pumpEventQueue();
      expect(env.model.setupBindings[1], 'SYNTHS/Mine.XML');
      final setup = env.backend.sentMessages.lastWhere((m) => m.hasSetSetup());
      expect(
        setup.setSetup.bindings.where((b) => b.channel == 1).single.path,
        'SYNTHS/Mine.XML',
      );
      // Saved again to the file the Binding now plays: no offer.
      await env.edit();
      final again = await env.saving.save();
      expect(again.end, FlowEnd.done);
      expect(again.offer, isNull);
    });

    test('no: not asked again for this sound', () async {
      final env = await fromPad();
      final out = await env.saving.saveAs('SYNTHS', 'Mine');
      env.saving.declineSetup();
      await env.edit();
      final again = await env.saving.saveAs('SYNTHS', 'Mine 2');
      expect(again.end, FlowEnd.done);
      expect(again.offer, isNull);
      expect(env.model.setupBindings[1], _richSaw);
      expect(out.end, FlowEnd.done);
    });

    test('a Binding changed since Edit: no offer', () async {
      final env = await fromPad();
      await env.model.setBinding(1, 'SYNTHS/001 Sync Bass.XML');
      final out = await env.saving.saveAs('SYNTHS', 'Mine');
      expect(out.end, FlowEnd.done);
      expect(out.offer, isNull);
    });

    test('a sound opened from the picker: no offer', () async {
      final env = _Env(bindings: bound);
      await env.start();
      await env.open(_richSaw);
      await env.edit();
      final out = await env.saving.saveAs('SYNTHS', 'Mine');
      expect(out.offer, isNull);
    });
  });

  group('the window-active SetCard (spec-v2 §6.3)', () {
    test(
      "the Engine's own refresh (after a save, §6.1 step 5) is no card change",
      () async {
        final env = _Env(bindings: const {1: _richSaw});
        await env.start();
        int setups() =>
            env.backend.sentMessages.where((m) => m.hasSetSetup()).length;
        final before = setups();
        env.backend.advanceCardProgress(1, 4);
        await pumpEventQueue();
        expect(env.model.cardState, CardState.ready);
        expect(env.model.statusMessage, isNot(contains('Building')));
        env.backend.completeCardBuild();
        await pumpEventQueue();
        expect(env.model.cardState, CardState.ready);
        expect(setups(), before);
      },
    );

    test(
      'a refresh that ends with only a Catalog blocks no later one',
      () async {
        var now = DateTime(2026, 12, 10, 12);
        final env = _Env(now: () => now);
        await env.start();
        env.backend.holdCardBuild = true;
        now = now.add(const Duration(seconds: 10));
        await env.model.windowBecameActive();
        await pumpEventQueue();
        expect(env.setCards, hasLength(2));
        // A newer refresh (a save's) took over: only its Catalog comes.
        env.backend.emitEvent(pb.FromEngine(catalog: env.backend.catalog));
        await pumpEventQueue();

        env.backend.holdCardBuild = false;
        now = now.add(const Duration(seconds: 10));
        await env.model.windowBecameActive();
        await pumpEventQueue();
        expect(env.setCards, hasLength(3));
      },
    );

    test(
      'same folder, at most once every 10 s; the Catalog shows new files',
      () async {
        var now = DateTime(2026, 12, 10, 12);
        final env = _Env(now: () => now);
        await env.start();
        expect(env.setCards, hasLength(1));
        env.backend.addCardFile('SYNTHS/AGENT/Rolled.XML');

        // Right after the card came: its Catalog is new.
        await env.model.windowBecameActive();
        await pumpEventQueue();
        expect(env.setCards, hasLength(1));

        now = now.add(const Duration(seconds: 10));
        await env.model.windowBecameActive();
        await pumpEventQueue();
        expect(env.setCards, hasLength(2));
        expect(env.setCards.last.folder, _card);
        expect(
          env.model.catalog.synths.map((s) => s.path),
          contains('SYNTHS/AGENT/Rolled.XML'),
        );
        expect(env.model.cardState, CardState.ready);

        now = now.add(const Duration(seconds: 9));
        await env.model.windowBecameActive();
        await pumpEventQueue();
        expect(env.setCards, hasLength(2));

        now = now.add(const Duration(seconds: 1));
        await env.model.windowBecameActive();
        await pumpEventQueue();
        expect(env.setCards, hasLength(3));
      },
    );

    test(
      "isn't a card change: the card stays ready, the Setup isn't resent",
      () async {
        final env = _Env(bindings: const {1: _richSaw});
        await env.start();
        env.backend.holdCardBuild = true;
        final setups = env.backend.sentMessages.where((m) => m.hasSetSetup());
        final before = setups.length;

        await env.model.windowBecameActive();
        await pumpEventQueue();
        expect(env.model.cardState, CardState.ready);
        env.backend.advanceCardProgress(1, 4);
        await pumpEventQueue();
        expect(env.model.cardState, CardState.ready);
        expect(env.model.statusMessage, isNot(contains('Building')));
        env.backend.completeCardBuild();
        await pumpEventQueue();
        expect(env.model.cardState, CardState.ready);
        expect(
          env.backend.sentMessages.where((m) => m.hasSetSetup()).length,
          before,
        );
        expect(env.backend.status, BackendStatus.running);
      },
    );

    test('no card folder, or a card still building: nothing sent', () async {
      final env = _Env();
      env.backend.holdCardBuild = true;
      await env.start();
      expect(env.model.cardState, CardState.building);
      await env.model.windowBecameActive();
      await pumpEventQueue();
      expect(env.setCards, hasLength(1));
    });
  });

  group('with the recovery copy (G23, spec-v2 §11.8)', () {
    Future<void> restart(_Env env) async {
      await env.backend.simulateFreeze();
      for (var i = 0; i < 5; i++) {
        await pumpEventQueue();
      }
    }

    test('after Save as, the record is the saved file\'s; a restart reopens '
        'it unedited, and Save writes that file', () async {
      final env = _Env();
      await env.start();
      await env.open(_richSaw);
      await env.edit();
      expect(env.store.saved!.editorRecovery!.edited, isTrue);

      final out = await env.saving.saveAs('SYNTHS', 'Mine');
      expect(out.end, FlowEnd.done);
      await pumpEventQueue();
      final record = env.store.saved!.editorRecovery!;
      expect(record.sourcePath, 'SYNTHS/Mine.XML');
      expect(record.name, 'Mine');
      expect(record.edited, isFalse);

      env.backend.sentMessages.clear();
      await restart(env);
      final reopen = env.backend.sentMessages
          .lastWhere((m) => m.hasOpenSound())
          .openSound;
      expect(reopen.sourcePath, 'SYNTHS/Mine.XML');
      expect(reopen.name, 'Mine');
      expect(env.editor.isOpen, isTrue);
      expect(env.editor.sourcePath, 'SYNTHS/Mine.XML');
      expect(env.editor.edited, isFalse);

      await env.edit();
      final again = await env.saving.save();
      expect(again.end, FlowEnd.done);
      expect(env.saves.last.path, 'SYNTHS/Mine.XML');
      expect(env.saves.last.overwrite, isTrue);
    });

    test('Save before the edit\'s SoundXml: the stale copy goes, and a '
        'restart reopens the saved file itself', () async {
      final backend = _SlowXmlBackend();
      final env = _Env(
        using: backend,
        own: {
          _card: [_richSaw],
        },
      );
      await env.start();
      await env.open(_richSaw);
      await env.edit();
      expect(env.model.recoveryFiles.read(), isNotNull);

      // The last edit's SoundXml hasn't come when Save lands.
      backend.holdXml = true;
      await env.edit();
      final out = await env.saving.save();
      expect(out.end, FlowEnd.done);
      expect(env.model.recoveryFiles.read(), isNull);

      env.backend.sentMessages.clear();
      await restart(env);
      final reopen = env.backend.sentMessages
          .lastWhere((m) => m.hasOpenSound())
          .openSound;
      expect(reopen.hasXml(), isFalse);
      expect(reopen.path, _richSaw);
      expect(env.editor.isOpen, isTrue);
      expect(env.editor.edited, isFalse);
    });

    test('after Save as and another edit, the record is edited, at the new '
        'path', () async {
      final env = _Env();
      await env.start();
      await env.open(_richSaw);
      await env.edit();
      final out = await env.saving.saveAs('SYNTHS', 'Mine');
      expect(out.end, FlowEnd.done);
      await env.edit();
      await pumpEventQueue();
      final record = env.store.saved!.editorRecovery!;
      expect(record.sourcePath, 'SYNTHS/Mine.XML');
      expect(record.name, 'Mine');
      expect(record.edited, isTrue);
      expect(env.model.recoveryFiles.read(), isNotNull);
    });

    test(
      'a sound from a Setup pad keeps its Binding across a restart',
      () async {
        final env = _Env(bindings: const {1: _richSaw});
        await env.start();
        await env.editor.open(
          path: _richSaw,
          fromBinding: const BindingOrigin(1, _richSaw),
        );
        await pumpEventQueue();
        await env.edit();

        await restart(env);
        expect(env.editor.isOpen, isTrue);
        expect(env.editor.fromBinding?.channel, 1);
        await env.edit();
        final out = await env.saving.saveAs('SYNTHS', 'Mine');
        expect(out.offer?.channel, 1);
      },
    );

    test('closing forgets the Binding the sound came from', () async {
      final env = _Env(bindings: const {1: _richSaw});
      await env.start();
      await env.editor.open(
        path: _richSaw,
        fromBinding: const BindingOrigin(1, _richSaw),
      );
      await pumpEventQueue();
      await env.editor.close();
      await env.open(_richSaw);
      expect(env.editor.fromBinding, isNull);
    });
  });

  group('Send to Deluge\'s "Sent" (G27, spec-v2 §11.11)', () {
    const caps = [..._caps, Capabilities.sendToDeluge];
    const own = {
      _card: [_richSaw],
    };

    test('Save ends "Sent": the Deluge has the old version', () async {
      final env = _Env(caps: caps, own: own);
      await env.start();
      await env.open(_richSaw);
      await env.model.delugeSend.send();
      await pumpEventQueue();
      expect(env.model.delugeSend.sent, isTrue);

      await env.edit();
      final out = await env.saving.save();
      expect(out.end, FlowEnd.done);
      expect(env.model.delugeSend.sent, isFalse);
    });

    test('Save as ends "Sent", even back to the file that was sent', () async {
      final env = _Env(caps: caps, own: own);
      await env.start();
      await env.open(_richSaw);
      await env.model.delugeSend.send();
      await pumpEventQueue();
      expect(env.model.delugeSend.sent, isTrue);

      await env.edit();
      final out = await env.saving.saveAs(
        'SYNTHS',
        '000 Rich Saw Bass',
        replace: true,
      );
      expect(out.end, FlowEnd.done);
      expect(env.editor.sourcePath, _richSaw);
      expect(env.model.delugeSend.sent, isFalse);
    });

    test('a failed save leaves "Sent" alone', () async {
      final env = _Env(caps: caps, own: own);
      await env.start();
      await env.open(_richSaw);
      await env.model.delugeSend.send();
      await pumpEventQueue();
      expect(env.model.delugeSend.sent, isTrue);

      await env.edit();
      // An agent's file the Catalog doesn't list yet: the Engine says exists.
      env.backend.addCardFile('SYNTHS/Agent Bass.XML');
      final out = await env.saving.saveAs('SYNTHS', 'Agent Bass');
      expect(out.end, FlowEnd.failed);
      expect(env.model.delugeSend.sent, isTrue);
    });

    test(
      'a save while a send is under way: that send ends without "Sent"',
      () async {
        final env = _Env(caps: caps, own: own);
        await env.start();
        await env.open(_richSaw);
        await env.edit();
        env.backend.deluge.hold = true;
        final sending = env.model.delugeSend.send();
        await pumpEventQueue();
        expect(env.model.delugeSend.busy, isTrue);

        final out = await env.saving.save();
        expect(out.end, FlowEnd.done);
        env.backend.deluge.release();
        await sending;
        await pumpEventQueue();
        expect(env.model.delugeSend.sent, isFalse);
      },
    );
  });
}
