import 'dart:convert';
import 'dart:io';

import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/backend/fake_backend.dart';
import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/model/state_store.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  group('FileStateStore', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('de_gui_state_');
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('round-trips AppDocumentState via atomic write to state.json',
        () async {
      final store = FileStateStore(p.join(tempDir.path, 'state.json'));
      expect(await store.load(), isNull);

      final doc = AppDocumentState(
        cardFolder: '/Users/test/DelugeCard',
        setupBindings: const {
          1: 'SYNTHS/165 Acid Arp.XML',
          10: 'KITS/003 TR-909.XML',
        },
        genreId: 'techno-acid',
        seed: 4242,
        lengthSeconds: 60,
        picks: const {'part:0': 'SYNTHS/165 Acid Arp.XML'},
        autoRender: false,
        audioOutput: 'MacBook Pro Speakers',
        midiInputs: const ['KeyStep 37'],
        voiceWarningThreshold: 24,
        renders: [
          RenderRecord(
            id: 'r1',
            wavPath: '/tmp/r1.wav',
            genreId: 'techno-acid',
            seed: 4242,
            durationS: 60.0,
            peakVoices: 14,
            kept: true,
            createdAt: DateTime.utc(2026, 11, 27, 12, 0),
          ),
        ],
        slotAId: 'r1',
        slotBId: null,
      );

      await store.save(doc);
      final loaded = await store.load();
      expect(loaded, isNotNull);
      expect(loaded!.cardFolder, '/Users/test/DelugeCard');
      expect(loaded.setupBindings[1], 'SYNTHS/165 Acid Arp.XML');
      expect(loaded.setupBindings[10], 'KITS/003 TR-909.XML');
      expect(loaded.genreId, 'techno-acid');
      expect(loaded.seed, 4242);
      expect(loaded.autoRender, isFalse);
      expect(loaded.audioOutput, 'MacBook Pro Speakers');
      expect(loaded.midiInputs, ['KeyStep 37']);
      expect(loaded.voiceWarningThreshold, 24);
      expect(loaded.renders.single.kept, isTrue);
      expect(loaded.slotAId, 'r1');
    });

    test('returns null cleanly on corrupt state.json', () async {
      final path = p.join(tempDir.path, 'state.json');
      File(path).writeAsStringSync('{not valid json');
      final store = FileStateStore(path);
      expect(await store.load(), isNull);
    });

    test('serializes concurrent saves without temp-file races or corruption',
        () async {
      final path = p.join(tempDir.path, 'state.json');
      final store = FileStateStore(path);

      await Future.wait([
        for (var i = 0; i < 20; i++)
          store.save(
            AppDocumentState(
              cardFolder: '/cards/$i',
              seed: 1000 + i,
            ),
          ),
      ]);

      final loaded = await store.load();
      expect(loaded, isNotNull);
      expect(loaded!.cardFolder, '/cards/19');
      expect(loaded.seed, 1019);

      final leftovers = tempDir
          .listSync()
          .where((e) => e.path.endsWith('.tmp'))
          .toList();
      expect(leftovers, isEmpty);
    });
  });

  group('AppModel', () {
    test('first launch stays unselected until card folder is chosen, then persists',
        () async {
      final store = MemoryStateStore();
      final backend = FakeBackend(
        stepDelay: Duration.zero,
        restartDelay: Duration.zero,
      );
      final model = AppModel(backend: backend, store: store);
      addTearDown(() async {
        await model.disposeAsync();
      });

      await model.init();
      expect(model.cardState, CardState.unselected);
      expect(model.cardFolder, isNull);
      expect(model.backendStatus, BackendStatus.running);

      await model.setCardFolder('/Volumes/DELUGE');
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(model.cardState, CardState.ready);
      expect(model.cardFolder, '/Volumes/DELUGE');
      expect(model.catalog.synths, isNotEmpty);
      expect(model.genres, isNotEmpty);
      expect(store.saved?.cardFolder, '/Volumes/DELUGE');
    });

    test('re-sends SetCard, SetDevices, and SetSetup after Backend restart',
        () async {
      final store = MemoryStateStore(
        initial: const AppDocumentState(
          cardFolder: '/Volumes/DELUGE',
          setupBindings: {1: 'SYNTHS/165 Acid Arp.XML'},
          audioOutput: 'MacBook Pro Speakers',
          midiInputs: ['KeyStep 37'],
        ),
      );
      final backend = FakeBackend(
        stepDelay: Duration.zero,
        restartDelay: const Duration(milliseconds: 20),
      );
      final model = AppModel(backend: backend, store: store);
      addTearDown(() async {
        await model.disposeAsync();
      });

      await model.init();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(model.cardState, CardState.ready);

      backend.sentMessages.clear();
      await backend.simulateFreeze(
        code: 'E380',
        message: 'Test freeze',
        loaded: 'SYNTHS/165 Acid Arp.XML',
      );
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(model.backendStatus, BackendStatus.running);
      expect(model.lastFreeze?.code, 'E380');
      expect(model.lastFreeze?.loaded, 'SYNTHS/165 Acid Arp.XML');

      final kinds = backend.sentMessages.map((m) => m.whichKind()).toList();
      expect(kinds, contains(pb.ToEngine_Kind.setCard));
      expect(kinds, contains(pb.ToEngine_Kind.setDevices));
      expect(kinds, contains(pb.ToEngine_Kind.setSetup));

      final debugJson = jsonDecode(model.toDebugJson()) as Map<String, dynamic>;
      expect(debugJson['cardFolder'], '/Volumes/DELUGE');
      expect(debugJson['lastFreeze']['code'], 'E380');
    });

    test('a card change the Engine answers with a planned restart (exit 75) loads the new card, no error shown',
        () async {
      final store = MemoryStateStore(
        initial: const AppDocumentState(
          cardFolder: '/Volumes/DELUGE',
          setupBindings: {1: 'SYNTHS/165 Acid Arp.XML'},
        ),
      );
      final backend = FakeBackend(
        stepDelay: Duration.zero,
        restartDelay: const Duration(milliseconds: 20),
        restartOnCardChange: true,
      );
      final model = AppModel(backend: backend, store: store);
      addTearDown(model.disposeAsync);
      final statuses = <String>[];
      model.addListener(() => statuses.add(model.statusMessage));

      await model.init();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(model.cardState, CardState.ready);

      backend.sentMessages.clear();
      await model.setCardFolder('/Volumes/OTHER');
      expect(model.backendStatus, BackendStatus.restarting);
      expect(model.restartPlanned, isTrue);
      final end = DateTime.now().add(const Duration(seconds: 10));
      while (model.backendStatus != BackendStatus.running ||
          model.cardState != CardState.ready ||
          !backend.sentMessages.any((m) => m.whichKind() == pb.ToEngine_Kind.setSetup)) {
        if (DateTime.now().isAfter(end)) fail('timed out waiting for the new card and the Setup');
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }

      expect(model.backendStatus, BackendStatus.running);
      expect(model.restartPlanned, isFalse);
      expect(model.cardFolder, '/Volumes/OTHER');
      expect(model.cardState, CardState.ready);
      expect(model.lastError, isNull);
      expect(model.lastFreeze, isNull);
      expect(statuses.where((m) => m.contains('froze') || m.contains('EXIT')), isEmpty);
      expect(statuses.where((m) => m.contains('set_card')), isEmpty);

      // The new Engine got the new card, then the Setup again.
      final cards = backend.sentMessages
          .where((m) => m.whichKind() == pb.ToEngine_Kind.setCard)
          .map((m) => m.setCard.folder)
          .toList();
      expect(cards, ['/Volumes/OTHER', '/Volumes/OTHER']);
      final kinds = backend.sentMessages.map((m) => m.whichKind()).toList();
      expect(kinds.lastIndexOf(pb.ToEngine_Kind.setSetup),
          greaterThan(kinds.lastIndexOf(pb.ToEngine_Kind.setCard)));
      expect(model.statusMessage, isNot(contains('froze')));
    });

    test('a boot that failed before the firmware started leaves no restart pending: the next card\'s failure shows',
        () async {
      // serve answers a boot that fails before its firmware starts with ErrorReply{set_card} and stays up; the next
      // SetCard boots again (no exit 75). So a later card change isn't a restart, and its error isn't hidden.
      final backend = FakeBackend(
        stepDelay: Duration.zero,
        restartDelay: Duration.zero,
        holdCardBuild: true,
      );
      final model = AppModel(
        backend: backend,
        store: MemoryStateStore(initial: const AppDocumentState(cardFolder: '/A')),
      );
      addTearDown(model.disposeAsync);
      await model.init();
      await pumpEventQueue();

      backend.emitEvent(
        pb.FromEngine(
          error: pb.ErrorReply(command: 'set_card', message: "the live Engine didn't start on /A: no image"),
        ),
      );
      await pumpEventQueue();
      expect(model.lastError, contains('/A'));

      await model.setCardFolder('/B');
      backend.emitEvent(
        pb.FromEngine(
          error: pb.ErrorReply(command: 'set_card', message: "the live Engine didn't start on /B: no image"),
        ),
      );
      await pumpEventQueue();
      expect(model.lastError, contains('/B'));
      expect(model.statusMessage, isNot(contains('Restarting')));
      expect(model.backendStatus, BackendStatus.running);
    });

    test('two boots failing in a row both show, though the second card was picked before the first error came',
        () async {
      // The user picks /B after /A's boot failed in serve but before its ErrorReply arrives. serve boots /B (no
      // exit 75), so neither reply is part of a restart.
      final backend = FakeBackend(
        stepDelay: Duration.zero,
        restartDelay: Duration.zero,
        holdCardBuild: true,
      );
      final model = AppModel(
        backend: backend,
        store: MemoryStateStore(initial: const AppDocumentState(cardFolder: '/A')),
      );
      addTearDown(model.disposeAsync);
      await model.init();
      await pumpEventQueue();

      await model.setCardFolder('/B');
      backend.emitEvent(
        pb.FromEngine(
          error: pb.ErrorReply(command: 'set_card', message: "the live Engine didn't start on /A: no image"),
        ),
      );
      await pumpEventQueue();
      expect(model.lastError, contains('/A'));

      backend.emitEvent(
        pb.FromEngine(
          error: pb.ErrorReply(command: 'set_card', message: "the live Engine didn't start on /B: no image"),
        ),
      );
      await pumpEventQueue();
      expect(model.lastError, contains('/B'));
      expect(model.statusMessage, isNot(contains('Restarting')));
      expect(model.backendStatus, BackendStatus.running);
    });

    test('the reply\'s reason, not its text, says a set_card ErrorReply is a planned restart', () async {
      final backend = FakeBackend(
        stepDelay: Duration.zero,
        restartDelay: Duration.zero,
        holdCardBuild: true,
      );
      final model = AppModel(
        backend: backend,
        store: MemoryStateStore(initial: const AppDocumentState(cardFolder: '/A')),
      );
      addTearDown(model.disposeAsync);
      await model.init();
      await pumpEventQueue();

      // The reason, whatever the text: a planned restart, no error.
      await model.setCardFolder('/B');
      backend.emitEvent(
        pb.FromEngine(
          error: pb.ErrorReply(
            command: 'set_card',
            message: 'reworded for humans',
            reason: pb.ErrorReply_Reason.REASON_CARD_RESTART,
          ),
        ),
      );
      await pumpEventQueue();
      expect(model.lastError, isNull);
      expect(model.statusMessage, contains('Restarting'));

      // serve's restart text without the reason: an error.
      backend.emitEvent(
        pb.FromEngine(
          error: pb.ErrorReply(
            command: 'set_card',
            message: 'the live Engine plays the card it started on (/A); it restarts to play /B',
          ),
        ),
      );
      await pumpEventQueue();
      expect(model.lastError, contains('/B'));
    });

    test('a set_card ErrorReply that no card change explains is still an error', () async {
      final backend = FakeBackend(
        stepDelay: Duration.zero,
        restartDelay: Duration.zero,
      );
      final model = AppModel(
        backend: backend,
        store: MemoryStateStore(
          initial: const AppDocumentState(cardFolder: '/Volumes/DELUGE'),
        ),
      );
      addTearDown(model.disposeAsync);
      await model.init();
      await Future<void>.delayed(const Duration(milliseconds: 30));

      backend.emitEvent(
        pb.FromEngine(
          error: pb.ErrorReply(
            command: 'set_card',
            message: "the live Engine didn't start on /Volumes/DELUGE: boom; it restarts to try again",
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(model.lastError, contains("didn't start"));
    });

    Future<(AppModel, FakeBackend)> readyModel({
      List<String>? capabilities,
      Map<int, String> bindings = const {},
    }) async {
      final backend = FakeBackend(
        stepDelay: Duration.zero,
        restartDelay: Duration.zero,
        capabilities: capabilities,
      );
      final model = AppModel(
        backend: backend,
        store: MemoryStateStore(
          initial: AppDocumentState(
            cardFolder: '/Volumes/DELUGE',
            setupBindings: bindings,
          ),
        ),
      );
      addTearDown(model.disposeAsync);
      await model.init();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(model.cardState, CardState.ready);
      backend.sentMessages.clear();
      return (model, backend);
    }

    test(
      'auditionSound sends Audition and names the sound until it ends',
      () async {
        final (model, backend) = await readyModel();

        await model.auditionSound('SYNTHS/001 Sync Bass.XML', ms: 30);
        final a = backend.sentMessages.single.audition;
        expect(a.path, 'SYNTHS/001 Sync Bass.XML');
        expect(a.note, 60);
        expect(a.ms, 30);
        expect(model.auditioningPath, 'SYNTHS/001 Sync Bass.XML');

        await Future<void>.delayed(const Duration(milliseconds: 60));
        expect(model.auditioningPath, isNull);

        // A Kit auditions its first drum (note 36, spec §5).
        await model.auditionSound('KITS/003 TR-909.XML', ms: 30);
        expect(backend.sentMessages.last.audition.note, 36);
      },
    );

    test(
      'auditionSound does nothing without the audition capability',
      () async {
        final (model, backend) = await readyModel(
          capabilities: const ['setups'],
        );
        await model.auditionSound('SYNTHS/001 Sync Bass.XML');
        expect(backend.sentMessages, isEmpty);
        expect(model.auditioningPath, isNull);
      },
    );

    test('the Engine stopping ends the audition', () async {
      final (model, backend) = await readyModel();
      await model.auditionSound('SYNTHS/001 Sync Bass.XML', ms: 5000);
      expect(model.auditioningPath, 'SYNTHS/001 Sync Bass.XML');

      await backend.shutdown();
      await Future<void>.delayed(Duration.zero);
      expect(model.backendStatus, BackendStatus.stopped);
      expect(model.auditioningPath, isNull);
    });

    test('an audition ErrorReply ends the audition', () async {
      final (model, _) = await readyModel(
        bindings: {for (var c = 1; c <= 16; c++) c: 'SYNTHS/001 Sync Bass.XML'},
      );
      await model.auditionSound('SYNTHS/165 Acid Arp.XML');
      await Future<void>.delayed(Duration.zero);
      expect(model.auditioningPath, isNull);
      expect(model.statusMessage, contains('audition'));
    });

    test(
      'per-channel SetupApplied errors, cleared when the channel changes',
      () async {
        final (model, backend) = await readyModel(
          bindings: {1: 'SYNTHS/165 Acid Arp.XML'},
        );
        backend.setupErrors[2] = 'Missing sample SAMPLES/x.wav';
        backend.setupErrors[3] = '';

        await model.setBinding(2, 'SYNTHS/131 Warm Strings.XML');
        await model.setBinding(3, 'SYNTHS/142 Phaser.XML');
        await Future<void>.delayed(Duration.zero);

        final sent = backend.sentMessages.last.setSetup.bindings;
        expect(
          {for (final b in sent) b.channel: b.path},
          {
            1: 'SYNTHS/165 Acid Arp.XML',
            2: 'SYNTHS/131 Warm Strings.XML',
            3: 'SYNTHS/142 Phaser.XML',
          },
        );
        expect(model.channelErrors[2], 'Missing sample SAMPLES/x.wav');
        // An error with no text still marks the channel.
        expect(model.channelErrors[3], isNotEmpty);
        expect(model.channelErrors.containsKey(1), isFalse);

        backend.setupErrors.clear();
        await model.setBinding(2, null);
        // Cleared at once, before the Engine answers.
        expect(model.channelErrors.containsKey(2), isFalse);
        expect(model.setupBindings.containsKey(2), isFalse);
      },
    );

    test('sendKeyboardNote sends Note on the given channel', () async {
      final (model, backend) = await readyModel();
      await model.sendKeyboardNote(channel: 4, note: 50, on: true);
      await model.sendKeyboardNote(channel: 4, note: 50, on: false);
      final notes = [for (final m in backend.sentMessages) m.note];
      expect(notes.map((n) => (n.channel, n.note, n.on)), [
        (4, 50, true),
        (4, 50, false),
      ]);
    });
  });

  group('FX song (spec §5.1)', () {
    const song = 'SONGS/Tape Room.XML';

    Future<void> until(String what, bool Function() done) async {
      final end = DateTime.now().add(const Duration(seconds: 10));
      while (!done()) {
        if (DateTime.now().isAfter(end)) fail('timed out waiting for $what');
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }

    Iterable<pb.SetSetup> setups(FakeBackend b) => b.sentMessages
        .where((m) => m.whichKind() == pb.ToEngine_Kind.setSetup)
        .map((m) => m.setSetup);

    test('the status line names a song in a folder as the control does', () async {
      final model = AppModel(
        backend: FakeBackend(stepDelay: Duration.zero),
        store: MemoryStateStore(),
      );
      addTearDown(model.disposeAsync);
      await model.init();
      await model.setFxSong('SONGS/SKETCHES/Slow Bloom.XML');
      expect(model.statusMessage, 'Song FX ← SKETCHES/Slow Bloom');
    });

    test('survives an app restart: saved in state.json, sent with the next card even with no binding', () async {
      final dir = Directory.systemTemp.createTempSync('de_gui_fx_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = p.join(dir.path, 'state.json');
      await FileStateStore(path).save(const AppDocumentState(cardFolder: '/Volumes/DELUGE'));

      final first = AppModel(
        backend: FakeBackend(stepDelay: Duration.zero),
        store: FileStateStore(path),
      );
      await first.init();
      await until('the card', () => first.cardState == CardState.ready);
      await first.setFxSong(song);
      await first.disposeAsync();

      final saved = jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;
      expect(saved['setupFxSong'], song);

      final backend = FakeBackend(stepDelay: Duration.zero);
      final second = AppModel(backend: backend, store: FileStateStore(path));
      addTearDown(second.disposeAsync);
      await second.init();
      expect(second.fxSong, song);
      await until('the Setup', () => setups(backend).isNotEmpty);
      expect(setups(backend).last.fxSong, song);
      expect(setups(backend).last.bindings, isEmpty);
      expect(jsonDecode(second.toDebugJson())['fxSong'], song);
    });

    test('is sent again, with the bindings, after an Engine restart', () async {
      final backend = FakeBackend(
        stepDelay: Duration.zero,
        restartDelay: const Duration(milliseconds: 20),
      );
      final model = AppModel(
        backend: backend,
        store: MemoryStateStore(
          initial: const AppDocumentState(
            cardFolder: '/Volumes/DELUGE',
            setupBindings: {1: 'SYNTHS/165 Acid Arp.XML'},
            fxSong: song,
          ),
        ),
      );
      addTearDown(model.disposeAsync);
      await model.init();
      await until('the Setup', () => setups(backend).isNotEmpty);

      backend.sentMessages.clear();
      await backend.simulateFreeze();
      await until('the Setup again', () => setups(backend).isNotEmpty);
      final again = setups(backend).last;
      expect(again.fxSong, song);
      expect({for (final b in again.bindings) b.channel: b.path}, {1: 'SYNTHS/165 Acid Arp.XML'});
    });
  });
}
