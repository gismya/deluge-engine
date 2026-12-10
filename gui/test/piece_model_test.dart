import 'dart:io';
import 'dart:math';

import 'package:deluge_engine_gui/backend/fake_backend.dart';
import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/model/piece_slots.dart';
import 'package:deluge_engine_gui/model/render_files.dart';
import 'package:deluge_engine_gui/model/state_store.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:flutter_test/flutter_test.dart';

const _sweetMono = 'SYNTHS/005 Sweet Mono Bass.XML';
const _darkFm = 'SYNTHS/126 Dark FM Pad.XML';

class _Env {
  _Env(this.backend, this.model, this.store);
  final FakeBackend backend;
  final AppModel model;
  final MemoryStateStore store;

  Iterable<pb.ToEngine> sent(pb.ToEngine_Kind kind) =>
      backend.sentMessages.where((m) => m.whichKind() == kind);
}

Future<_Env> _start({
  RenderFiles? files,
  FakeBackend? backend,
  AppDocumentState? doc,
}) async {
  final b = backend ?? FakeBackend(stepDelay: Duration.zero);
  final store = MemoryStateStore(
    initial:
        doc ??
        const AppDocumentState(
          cardFolder: '/card',
          genreId: 'techno-acid',
          autoRender: false,
        ),
  );
  final model = AppModel(
    backend: b,
    store: store,
    renderFiles: files ?? MemoryRenderFiles(),
    random: Random(1),
  );
  addTearDown(model.dispose);
  await model.init();
  for (var i = 0; i < 100 && model.cardState != CardState.ready; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  await pumpEventQueue();
  expect(model.cardState, CardState.ready);
  return _Env(b, model, store);
}

/// A Palette sound of row [key] other than its working pick.
String _other(AppModel model, String key) => model.slots
    .firstWhere((s) => s.key == key)
    .palette
    .map((e) => e.path)
    .firstWhere((p) => p != model.picks[key]);

void main() {
  group('slotsOf', () {
    test('lists Parts first, then the lanes of each Drums and FX Part', () {
      final genre = FakeBackend().genres.genres.first;
      final slots = slotsOf(genre);
      expect(slots.take(2).map((s) => s.key), ['part:0', 'part:1']);
      expect(slots[2].key, 'lane:0');
      expect(slots[2].group, 'DRUMS');
      expect(slots.last.key, 'lane:14');
      expect(slots.first.takesSynth, isTrue);
      expect(slots[2].takesSynth, isFalse);
    });

    test('rollByWeight picks every sound in proportion to its weight', () {
      final palette = [
        pb.PaletteEntry(path: 'a', weight: 3),
        pb.PaletteEntry(path: 'b', weight: 1),
      ];
      final rng = Random(7);
      final counts = <String, int>{};
      for (var i = 0; i < 4000; i++) {
        final p = rollByWeight(palette, rng)!;
        counts[p] = (counts[p] ?? 0) + 1;
      }
      expect(counts['a']! / 4000, closeTo(0.75, 0.03));
    });
  });

  group('keep rule', () {
    RenderRecord rec(String id, {bool kept = false}) => RenderRecord(
      id: id,
      wavPath: '/r/$id.wav',
      genreId: 'g',
      seed: 1,
      durationS: 60,
      peakVoices: 1,
      kept: kept,
      createdAt: DateTime.utc(2026),
    );

    test('keeps A, B, the 10 newest and the kept ones', () {
      // r14 newest .. r1 oldest.
      final list = [for (var i = 14; i >= 1; i--) rec('r$i', kept: i == 2)];
      expect(rendersOutsideKeepRule(list, slotA: 'r1', slotB: 'r14'), {
        'r3',
        'r4',
      });
    });
  });

  group('Piece', () {
    test(
      'a genre change renders with no picks and fills the working picks',
      () async {
        final env = await _start();
        await env.model.setGenre('techno-melodic');
        await pumpEventQueue();

        final req = env.sent(pb.ToEngine_Kind.renderPiece).single.renderPiece;
        expect(req.recipe.genre, 'techno-melodic');
        expect(req.recipe.picks, isEmpty);
        expect(req.recipe.seed, env.model.seed);

        final done = env.model.renderDetails[env.model.slotAId]!;
        expect(env.model.picks, picksOf(done.recipe));
        expect(env.model.picks.keys, containsAll(['part:0', 'lane:0']));
        // The Render's RenderDone is stored beside its WAV.
        expect(env.store.saved!.genreId, 'techno-melodic');
      },
    );

    test('a Seed change renders and refills the working picks', () async {
      final env = await _start();
      await env.model.setSeed(777);
      await pumpEventQueue();
      final req = env.sent(pb.ToEngine_Kind.renderPiece).single.renderPiece;
      expect(req.recipe.seed, 777);
      expect(req.recipe.picks, isEmpty);
      expect(env.model.picks, isNotEmpty);
    });

    test('after the first render every pick is sent', () async {
      final env = await _start();
      await env.model.setGenre('techno-melodic');
      await pumpEventQueue();
      await env.model.renderB();
      await pumpEventQueue();
      final req = env.sent(pb.ToEngine_Kind.renderPiece).last.renderPiece;
      expect(req.recipe.picks.length, env.model.slots.length);
      expect(env.model.slotBId, req.id);
    });

    test('a pick with Auto-render on renders B with it', () async {
      final env = await _start();
      await env.model.setGenre('techno-acid');
      await env.model.renderB();
      await pumpEventQueue();
      env.model.setAutoRender(true);
      final before = env.sent(pb.ToEngine_Kind.renderPiece).length;
      env.model.setPick('part:1', _darkFm);
      await pumpEventQueue();
      final reqs = env.sent(pb.ToEngine_Kind.renderPiece).toList();
      expect(reqs.length, before + 1);
      expect(picksOf(reqs.last.renderPiece.recipe)['part:1'], _darkFm);
      expect(env.model.slotBId, reqs.last.renderPiece.id);
    });

    test('a newer auto-render cancels an older one', () async {
      // Held renders, not timing: the first is still running when the second
      // starts, whatever the machine's speed.
      final backend = FakeBackend(stepDelay: Duration.zero);
      final env = await _start(backend: backend);
      await env.model.renderB();
      await pumpEventQueue();
      backend.holdRenders = true;
      env.model.setAutoRender(true);
      env.model.setPick('part:1', _darkFm);
      await pumpEventQueue();
      final first = env.sent(pb.ToEngine_Kind.renderPiece).last.renderPiece.id;
      expect(backend.heldRenderIds, [first]);
      env.model.setPick('part:0', _sweetMono);
      await pumpEventQueue();
      final second = env.sent(pb.ToEngine_Kind.renderPiece).last.renderPiece.id;
      expect(
        env.sent(pb.ToEngine_Kind.cancelRender).map((m) => m.cancelRender.id),
        [first],
      );
      backend
        ..releaseRender(first)
        ..releaseRender(second);
      await pumpEventQueue();
      expect(env.model.slotBId, second);
      expect(env.model.renders.map((r) => r.id), isNot(contains(first)));
    });

    test('Keep B as A, Revert to A and the copy-back arrow', () async {
      final env = await _start();
      await env.model.renderB(); // A
      await pumpEventQueue();
      final a = env.model.slotAId!;
      final aPicks = Map.of(env.model.picks);
      env.model.setPick('part:1', _other(env.model, 'part:1'));
      env.model.setPick('part:0', _other(env.model, 'part:0'));
      expect(env.model.differingSlotKeys, ['part:0', 'part:1']);

      env.model.copyFromA('part:0');
      expect(env.model.picks['part:0'], aPicks['part:0']);
      env.model.revertToA();
      expect(env.model.picks, aPicks);

      env.model.setPick('part:1', _other(env.model, 'part:1'));
      await env.model.renderB();
      await pumpEventQueue();
      final b = env.model.slotBId!;
      expect(b, isNot(a));
      env.model.keepBAsA();
      expect(env.model.slotAId, b);
      expect(env.model.differingSlotKeys, isEmpty);
      expect(env.model.ab, 'A');
    });

    test('A/B switches the playing Render at the same position', () async {
      final env = await _start();
      await env.model.renderB();
      await pumpEventQueue();
      env.model.setPick('part:1', _darkFm);
      await env.model.renderB();
      await pumpEventQueue();
      final a = env.model.slotADone!.wavPath;
      final b = env.model.slotBDone!.wavPath;

      env.model.setAB('A');
      await env.model.togglePlay();
      await pumpEventQueue();
      expect(env.model.playingWavPath, a);
      await env.model.seekTo(12.5);
      await pumpEventQueue();
      expect(env.model.playheadPositionS, 12.5);

      env.model.setAB('B');
      await pumpEventQueue();
      final play = env.sent(pb.ToEngine_Kind.play).last.play;
      expect(play.wavPath, b);
      expect(play.positionS, 12.5);
      expect(env.model.playingWavPath, b);

      await env.model.togglePlay();
      expect(env.sent(pb.ToEngine_Kind.stop), isNotEmpty);
      expect(env.model.playingWavPath, isNull);
    });

    test('playing a Render stops the live Piece first', () async {
      final env = await _start(
        backend: FakeBackend(
          stepDelay: Duration.zero,
          capabilities: const ['pieces', 'render', 'audition', 'play_live'],
        ),
      );
      await env.model.renderB();
      await pumpEventQueue();
      await env.model.toggleLive();
      expect(env.sent(pb.ToEngine_Kind.playPiece), hasLength(1));
      expect(env.model.livePlaying, isTrue);

      await env.model.togglePlay();
      await pumpEventQueue();
      expect(env.model.livePlaying, isFalse);
      expect(env.sent(pb.ToEngine_Kind.stopPiece), hasLength(1));
      final kinds = env.backend.sentMessages.map((m) => m.whichKind()).toList();
      expect(
        kinds.lastIndexOf(pb.ToEngine_Kind.stopPiece),
        lessThan(kinds.lastIndexOf(pb.ToEngine_Kind.play)),
      );
      expect(env.model.playingWavPath, env.model.activeRender!.wavPath);
    });

    test('a Piece that fails to leave shows Stop live again', () async {
      final env = await _start(
        backend: FakeBackend(
          stepDelay: Duration.zero,
          capabilities: const ['pieces', 'render', 'audition', 'play_live'],
        ),
      );
      await env.model.toggleLive();
      await env.model.toggleLive();
      expect(env.model.livePlaying, isFalse);
      expect(env.sent(pb.ToEngine_Kind.stopPiece), hasLength(1));

      // Still in Perform: the Piece plays on, so the button stops it again.
      env.backend.emitEvent(
        pb.FromEngine(
          error: pb.ErrorReply(
            command: 'stop_piece',
            message: "the Piece couldn't leave Perform: no gen_left",
          ),
        ),
      );
      await pumpEventQueue();
      expect(env.model.livePlaying, isTrue);
      expect(env.model.lastError, contains('stop_piece'));

      await env.model.toggleLive();
      expect(env.sent(pb.ToEngine_Kind.stopPiece), hasLength(2));
      expect(env.sent(pb.ToEngine_Kind.playPiece), hasLength(1));
      expect(env.model.livePlaying, isFalse);
    });

    test('a failed render keeps its code', () async {
      final backend = FakeBackend(stepDelay: Duration.zero)
        ..nextRenderFailure = pb.RenderFailed(
          error: 'firmware froze',
          freezeCode: 'E380',
        );
      final env = await _start(backend: backend);
      await env.model.renderB();
      await pumpEventQueue();
      expect(env.model.lastRenderFailure?.freezeCode, 'E380');
      expect(env.model.statusMessage, contains('E380'));
      expect(env.model.slotAId, isNull);
    });

    test('the last Position at a Render\'s end stops play', () async {
      final env = await _start();
      await env.model.renderB();
      await pumpEventQueue();
      final a = env.model.slotADone!;
      await env.model.togglePlay();
      await pumpEventQueue();
      expect(env.model.playingWavPath, a.wavPath);

      env.backend.emitPosition(a.wavPath, a.durationS - 0.1);
      await pumpEventQueue();
      expect(env.model.playingWavPath, a.wavPath);

      // The Engine sends one last Position at the length (spec §6.5).
      env.backend.emitPosition(a.wavPath, a.durationS);
      await pumpEventQueue();
      expect(env.model.playingWavPath, isNull);
      expect(env.sent(pb.ToEngine_Kind.stop), hasLength(1));

      // The next play starts over from the top.
      await env.model.togglePlay();
      await pumpEventQueue();
      final play = env.sent(pb.ToEngine_Kind.play).last.play;
      expect(play.wavPath, a.wavPath);
      expect(play.positionS, 0);
      expect(env.model.playingWavPath, a.wavPath);
    });

    test('a Position just short of the length (within 1 ms) also ends play: the next play starts at 0', () async {
      final env = await _start();
      await env.model.renderB();
      await pumpEventQueue();
      final a = env.model.slotADone!;
      await env.model.togglePlay();
      await pumpEventQueue();

      env.backend.emitPosition(a.wavPath, a.durationS - 0.0005);
      await pumpEventQueue();
      expect(env.model.playingWavPath, isNull);

      await env.model.togglePlay();
      await pumpEventQueue();
      expect(env.sent(pb.ToEngine_Kind.play).last.play.positionS, 0);
    });

    test('a failed render shows on the slot it was meant for', () async {
      final backend = FakeBackend(stepDelay: Duration.zero)
        ..nextRenderFailure = pb.RenderFailed(error: 'boom');
      final env = await _start(backend: backend);
      await env.model.renderB(); // meant for A: there is no A
      await pumpEventQueue();
      expect(env.model.lastRenderFailure, isNotNull);
      expect(env.model.lastRenderFailureSlot, 'A');

      await env.model.renderB(); // A
      await pumpEventQueue();
      expect(env.model.lastRenderFailure, isNull);
      expect(env.model.lastRenderFailureSlot, isNull);
      backend.nextRenderFailure = pb.RenderFailed(error: 'boom');
      await env.model.renderB(); // meant for B
      await pumpEventQueue();
      expect(env.model.lastRenderFailureSlot, 'B');
    });

    test('the newest render of the working Piece wins B', () async {
      final backend = FakeBackend(stepDelay: Duration.zero);
      final env = await _start(backend: backend);
      await env.model.renderB(); // A
      await pumpEventQueue();
      final a = env.model.slotAId!;

      backend.holdRenders = true;
      await env.model.renderB(); // manual: not cancelled by a pick
      await pumpEventQueue();
      env.model.setAutoRender(true);
      env.model.setPick('part:1', _other(env.model, 'part:1'));
      await pumpEventQueue();
      final ids = env
          .sent(pb.ToEngine_Kind.renderPiece)
          .map((m) => m.renderPiece.id)
          .toList();
      final manual = ids[ids.length - 2];
      final auto = ids.last;
      expect(backend.heldRenderIds, [manual, auto]);

      backend.releaseRender(auto);
      await pumpEventQueue();
      expect(env.model.slotBId, auto);
      backend.releaseRender(manual);
      await pumpEventQueue();
      expect(env.model.slotAId, a);
      expect(env.model.slotBId, auto, reason: 'an older render lands late');
      expect(env.model.renders.map((r) => r.id), contains(manual));
      expect(env.model.rendering, isFalse);
    });

    test('each render lands in the slot it was started for', () async {
      final backend = FakeBackend(stepDelay: Duration.zero)
        ..holdRenders = true;
      final env = await _start(backend: backend);
      await env.model.renderB(); // meant for A: there is no A
      await env.model.renderB(); // meant for B
      await pumpEventQueue();
      final [first, second] = backend.heldRenderIds;
      expect(env.model.renderingInto, 'B');

      backend.releaseRender(second); // B finishes first
      await pumpEventQueue();
      expect(env.model.slotAId, isNull);
      expect(env.model.slotBId, second);
      expect(env.model.ab, 'B');
      expect(env.model.renderingInto, 'A');

      backend.releaseRender(first);
      await pumpEventQueue();
      expect(env.model.slotAId, first);
      expect(env.model.slotBId, second);
      expect(env.model.ab, 'B', reason: 'a late A leaves B selected');
      expect(env.model.rendering, isFalse);
    });

    test('a B whose A fails moves to A', () async {
      final backend = FakeBackend(stepDelay: Duration.zero)
        ..holdRenders = true;
      final env = await _start(backend: backend);
      await env.model.renderB(); // meant for A
      await env.model.renderB(); // meant for B
      await pumpEventQueue();
      final [first, second] = backend.heldRenderIds;
      backend.releaseRender(second);
      await pumpEventQueue();
      expect(env.model.slotBId, second);

      backend.nextRenderFailure = pb.RenderFailed(error: 'boom');
      backend.releaseRender(first);
      await pumpEventQueue();
      expect(env.model.slotAId, second);
      expect(env.model.slotBId, isNull);
      expect(env.model.ab, 'A');
      // A holds a good Render now: it doesn't read as failed. The failure
      // stays on the status line.
      expect(env.model.lastRenderFailure, isNotNull);
      expect(env.model.lastRenderFailureSlot, isNull);
      expect(env.model.statusMessage, contains('boom'));

      backend.holdRenders = false;
      await env.model.renderB();
      await pumpEventQueue();
      expect(env.model.slotAId, second);
      expect(env.model.slotBId, isNot(second));
      expect(env.model.slotBId, isNotNull);
    });

    test('A fails, then B lands in A', () async {
      final backend = FakeBackend(stepDelay: Duration.zero)
        ..holdRenders = true;
      final env = await _start(backend: backend);
      await env.model.renderB(); // meant for A
      await env.model.renderB(); // meant for B
      await pumpEventQueue();
      final [first, second] = backend.heldRenderIds;
      backend.nextRenderFailure = pb.RenderFailed(error: 'boom');
      backend.releaseRender(first);
      await pumpEventQueue();
      expect(env.model.lastRenderFailureSlot, 'A');

      backend.releaseRender(second);
      await pumpEventQueue();
      expect(env.model.slotAId, second);
      expect(env.model.slotBId, isNull);
      // A holds a good Render: it doesn't read as failed.
      expect(env.model.lastRenderFailureSlot, isNull);
      expect(env.model.lastRenderFailure, isNotNull);
    });

    test('a late A selected while empty takes over playback', () async {
      final backend = FakeBackend(stepDelay: Duration.zero)
        ..holdRenders = true;
      final env = await _start(backend: backend);
      await env.model.renderB(); // meant for A
      await env.model.renderB(); // meant for B
      await pumpEventQueue();
      final [first, second] = backend.heldRenderIds;
      backend.releaseRender(second);
      await pumpEventQueue();
      await env.model.togglePlay();
      await pumpEventQueue();
      expect(env.model.playingWavPath, env.model.activeRender!.wavPath);

      env.model.setAB('A'); // Tab: A is still empty, B plays on
      backend.releaseRender(first);
      await pumpEventQueue();
      expect(env.model.ab, 'A');
      expect(env.model.slotAId, first);
      expect(env.model.playingWavPath, env.model.slotADone!.wavPath);
      expect(
        env.sent(pb.ToEngine_Kind.play).last.play.wavPath,
        env.model.slotADone!.wavPath,
      );
    });

    test('a late A leaves B playing when B is selected', () async {
      final backend = FakeBackend(stepDelay: Duration.zero)
        ..holdRenders = true;
      final env = await _start(backend: backend);
      await env.model.renderB(); // meant for A
      await env.model.renderB(); // meant for B
      await pumpEventQueue();
      final [first, second] = backend.heldRenderIds;
      backend.releaseRender(second);
      await pumpEventQueue();
      await env.model.togglePlay();
      await pumpEventQueue();
      final plays = env.sent(pb.ToEngine_Kind.play).length;

      backend.releaseRender(first);
      await pumpEventQueue();
      expect(env.model.ab, 'B');
      expect(env.model.playingWavPath, env.model.activeRender!.wavPath);
      expect(env.sent(pb.ToEngine_Kind.play), hasLength(plays));
    });

    test('a B whose A is cancelled moves to A', () async {
      final backend = FakeBackend(stepDelay: Duration.zero)
        ..holdRenders = true;
      final env = await _start(backend: backend);
      await env.model.renderB(auto: true); // meant for A
      await env.model.renderB(); // manual, meant for B
      await pumpEventQueue();
      final [first, second] = backend.heldRenderIds;
      backend.releaseRender(second);
      await pumpEventQueue();
      expect(env.model.slotBId, second);

      await env.model.renderB(auto: true); // cancels the first
      await pumpEventQueue();
      expect(
        env.sent(pb.ToEngine_Kind.cancelRender).map((m) => m.cancelRender.id),
        [first],
      );
      expect(env.model.slotAId, second);
      expect(env.model.slotBId, isNull);
      expect(env.model.renderingInto, 'B');
    });

    test('warnings from RenderDone reach the status line', () async {
      final backend = FakeBackend(stepDelay: Duration.zero)
        ..renderWarnings.add('Missing SAMPLES/FX/Riser.wav');
      final env = await _start(backend: backend);
      await env.model.renderB();
      await pumpEventQueue();
      expect(env.model.slotADone!.warnings, ['Missing SAMPLES/FX/Riser.wav']);
      expect(env.model.statusMessage, contains('1 warning'));
    });
  });

  group('Render slot status', () {
    test('both slots are idle with no render under way or failed', () async {
      final env = await _start();
      for (final ab in ['A', 'B']) {
        final s = env.model.slotStatus(ab);
        expect(s.progress, isNull);
        expect(s.failure, isNull);
        expect(s.label, isNull);
      }
    });

    test('a render under way shows on the slot it fills', () async {
      final backend = FakeBackend(stepDelay: Duration.zero)
        ..holdRenders = true;
      final env = await _start(backend: backend);
      await env.model.renderB(); // meant for A
      await pumpEventQueue();
      expect(env.model.slotStatus('A').progress, isNotNull);
      expect(env.model.slotStatus('A').label, startsWith('Rendering… '));
      expect(env.model.slotStatus('A').failed, isFalse);
      expect(env.model.slotStatus('B').label, isNull);
    });

    test('a failed render shows on the slot it was meant for, with its code',
        () async {
      final backend = FakeBackend(stepDelay: Duration.zero)
        ..nextRenderFailure = pb.RenderFailed(error: 'boom', freezeCode: 'E380');
      final env = await _start(backend: backend);
      await env.model.renderB(); // meant for A
      await pumpEventQueue();
      expect(env.model.slotStatus('A').failed, isTrue);
      expect(env.model.slotStatus('A').label, 'Failed (E380)');
      expect(env.model.slotStatus('B').label, isNull);

      await env.model.renderB(); // A
      await pumpEventQueue();
      backend.nextRenderFailure = pb.RenderFailed(error: 'boom');
      await env.model.renderB(); // meant for B
      await pumpEventQueue();
      expect(env.model.slotStatus('A').label, isNull);
      expect(env.model.slotStatus('B').failed, isTrue);
      expect(env.model.slotStatus('B').label, 'Render failed');
    });

    test('a B-meant render failing while A is still under way shows on B',
        () async {
      final backend = FakeBackend(stepDelay: Duration.zero)
        ..holdRenders = true;
      final env = await _start(backend: backend);
      await env.model.renderB(); // meant for A
      await env.model.renderB(); // meant for B
      await pumpEventQueue();
      final [_, second] = backend.heldRenderIds;
      backend.nextRenderFailure = pb.RenderFailed(error: 'boom');
      backend.releaseRender(second);
      await pumpEventQueue();
      expect(env.model.slotStatus('B').failed, isTrue);
      expect(env.model.slotStatus('A').failed, isFalse);
      expect(env.model.slotStatus('A').progress, isNotNull);
    });
  });

  group('playSlot', () {
    Future<_Env> twoRenders() async {
      final env = await _start();
      await env.model.renderB(); // A
      await pumpEventQueue();
      env.model.setPick('part:0', _other(env.model, 'part:0'));
      await env.model.renderB(); // B
      await pumpEventQueue();
      expect(env.model.slotBId, isNotNull);
      return env;
    }

    test('plays the slot from the playhead, and stops it when it plays',
        () async {
      final env = await twoRenders();
      env.model.setAB('B');
      await env.model.seekTo(5);
      await env.model.playSlot('A');
      await pumpEventQueue();
      expect(env.model.ab, 'A');
      expect(env.model.playingWavPath, env.model.slotADone!.wavPath);
      final play = env.sent(pb.ToEngine_Kind.play).last.play;
      expect(play.wavPath, env.model.slotADone!.wavPath);
      expect(play.positionS, 5);

      await env.model.playSlot('A');
      await pumpEventQueue();
      expect(env.model.playingWavPath, isNull);
      expect(env.sent(pb.ToEngine_Kind.stop), hasLength(1));
    });

    test('while one slot plays, the other takes over at the same position',
        () async {
      final env = await twoRenders();
      env.model.setAB('A');
      await env.model.seekTo(5);
      await env.model.playSlot('A');
      await pumpEventQueue();
      final plays = env.sent(pb.ToEngine_Kind.play).length;

      await env.model.playSlot('B');
      await pumpEventQueue();
      expect(env.model.ab, 'B');
      expect(env.model.playingWavPath, env.model.slotBDone!.wavPath);
      final sent = env.sent(pb.ToEngine_Kind.play).toList();
      expect(sent, hasLength(plays + 1), reason: 'one hand-over, no stop');
      expect(sent.last.play.positionS, 5);
      expect(env.sent(pb.ToEngine_Kind.stop), isEmpty);
    });

    test('a slot at its end plays from the top', () async {
      final env = await twoRenders();
      final a = env.model.slotADone!;
      env.model.setAB('A');
      await env.model.seekTo(a.durationS - 0.0005);
      await env.model.playSlot('A');
      await pumpEventQueue();
      expect(env.sent(pb.ToEngine_Kind.play).last.play.positionS, 0);
    });

    test('an empty slot plays nothing', () async {
      final env = await _start();
      await env.model.renderB(); // A only
      await pumpEventQueue();
      await env.model.playSlot('B');
      await pumpEventQueue();
      expect(env.model.ab, 'A');
      expect(env.sent(pb.ToEngine_Kind.play), isEmpty);
    });
  });

  group('Piece while A is another genre', () {
    test('A\'s picks are not matched to the new genre\'s rows', () async {
      final env = await _start();
      await env.model.renderB(); // A: techno-acid
      await pumpEventQueue();
      final seed = env.model.seed;
      env.backend.nextRenderFailure = pb.RenderFailed(
        error: 'the firmware froze',
        freezeCode: 'E380',
      );
      await env.model.setGenre('techno-dub');
      await pumpEventQueue();
      expect(env.model.slotADone!.recipe.genre, 'techno-acid');
      expect(env.model.slotAMatchesGenre, isFalse);
      expect(env.model.slotAPicks, isNull);

      final dubBass = env.model.slots.first.palette.first.path;
      env.model.setPick('part:0', dubBass);
      expect(env.model.differingSlotKeys, isEmpty);

      env.model.copyFromA('part:0');
      env.model.revertToA();
      expect(env.model.genreId, 'techno-dub');
      expect(env.model.seed, seed);
      expect(env.model.picks, {'part:0': dubBass});

      // Once the new genre renders, it becomes A and A compares again.
      await env.model.renderB();
      await pumpEventQueue();
      expect(env.model.slotAMatchesGenre, isTrue);
      expect(env.model.slotAPicks!['part:0'], dubBass);
    });
  });

  group('Player and deletes', () {
    test('Keep B as A hands the player over to the new A', () async {
      final env = await _start();
      await env.model.renderB();
      await pumpEventQueue();
      env.model.setPick('part:1', _other(env.model, 'part:1'));
      await env.model.renderB();
      await pumpEventQueue();
      final b = env.model.slotBDone!.wavPath;
      env.model.setAB('A');
      await env.model.seekTo(20);
      await env.model.togglePlay();
      env.model.keepBAsA();
      await pumpEventQueue();
      final play = env.sent(pb.ToEngine_Kind.play).last.play;
      expect(play.wavPath, b);
      expect(play.positionS, 20);
      expect(env.model.playingWavPath, b);
    });

    test(
      'a playing Render is stopped or replaced before it is deleted',
      () async {
        late FakeBackend backend;
        final files = _OrderedFiles(() => backend.sentMessages);
        backend = FakeBackend(stepDelay: Duration.zero);
        final env = await _start(backend: backend, files: files);
        for (var i = 0; i < 11; i++) {
          await env.model.renderB();
          await pumpEventQueue();
        }
        // A is r1, B r11: nothing outside the rule yet. Play A, then make
        // B the new A: r1 leaves the rule while it plays.
        env.model.setAB('A');
        await env.model.togglePlay();
        final r1 = env.model.slotADone!.wavPath;
        env.model.keepBAsA();
        final before = files.sentBeforeDelete[r1]!;
        expect(
          before
              .where((m) => m.whichKind() == pb.ToEngine_Kind.play)
              .last
              .play
              .wavPath,
          isNot(r1),
          reason: 'the player moved off r1 before r1 was deleted',
        );

        // Quit while B plays: Stop goes out before any delete.
        await env.model.togglePlay();
        await env.model.togglePlay();
        final playing = env.model.playingWavPath!;
        await env.model.quit();
        expect(
          files.sentBeforeDelete[playing]!.last.whichKind(),
          pb.ToEngine_Kind.stop,
        );
      },
    );
  });

  group('Render files', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('de_renders_'));
    tearDown(() => dir.deleteSync(recursive: true));

    List<String> wavs() => [
      for (final f in dir.listSync())
        if (f.path.endsWith('.wav')) f.uri.pathSegments.last,
    ]..sort();

    test('with 12 Renders the two outside the keep rule are deleted', () async {
      final backend = FakeBackend(
        stepDelay: Duration.zero,
        writeRenderFiles: true,
      );
      final env = await _start(
        backend: backend,
        files: FileRenderFiles(dir.path),
      );
      for (var i = 0; i < 12; i++) {
        await env.model.renderB();
        await pumpEventQueue();
      }
      // A is r1, B r12, the 10 newest r3..r12: r2 goes at once.
      expect(env.model.slotAId, 'r1');
      expect(wavs(), hasLength(11));
      expect(wavs(), isNot(contains('r2.wav')));
      expect(
        File('${dir.path}/r1.done.pb').existsSync(),
        isTrue,
        reason: 'RenderDone is stored beside the WAV',
      );

      env.model.keepBAsA();
      expect(wavs(), hasLength(10));
      expect(wavs(), isNot(contains('r1.wav')));
      expect(File('${dir.path}/r1.done.pb').existsSync(), isFalse);
      expect(env.model.renders.map((r) => r.id), isNot(contains('r1')));
    });

    test('quitting leaves only kept Renders', () async {
      final backend = FakeBackend(
        stepDelay: Duration.zero,
        writeRenderFiles: true,
      );
      final env = await _start(
        backend: backend,
        files: FileRenderFiles(dir.path),
      );
      for (var i = 0; i < 3; i++) {
        await env.model.renderB();
        await pumpEventQueue();
      }
      env.model.setKept('r2', true);
      final export = '${dir.path}/exported.wav';
      await env.model.exportRender('r3', export);
      expect(File(export).existsSync(), isTrue);
      expect(env.model.renders.firstWhere((r) => r.id == 'r3').kept, isTrue);

      await env.model.togglePlay();
      await env.model.quit();
      expect(wavs(), ['exported.wav', 'r2.wav', 'r3.wav']);
      expect(env.model.renders.map((r) => r.id), ['r3', 'r2']);
      expect(env.store.saved!.renders.map((r) => r.id), ['r3', 'r2']);
      // The playing file was stopped before it was deleted.
      expect(env.sent(pb.ToEngine_Kind.stop), isNotEmpty);
    });

    test('Renders and their RenderDone come back after a restart', () async {
      final backend = FakeBackend(
        stepDelay: Duration.zero,
        writeRenderFiles: true,
      );
      final env = await _start(
        backend: backend,
        files: FileRenderFiles(dir.path),
      );
      await env.model.renderB();
      await pumpEventQueue();
      final saved = env.store.saved!;

      final backend2 = FakeBackend(stepDelay: Duration.zero);
      final model2 = AppModel(
        backend: backend2,
        store: MemoryStateStore(initial: saved),
        renderFiles: FileRenderFiles(dir.path),
      );
      addTearDown(model2.dispose);
      await model2.init();
      expect(model2.slotAId, 'r1');
      expect(model2.slotADone?.peaks, isNotEmpty);
      // The next Render doesn't reuse r1.
      await pumpEventQueue();
      await model2.renderB();
      expect(backend2.sentMessages.last.renderPiece.id, 'r2');
    });
  });
}

/// [MemoryRenderFiles] that records what had been sent to the Backend when
/// each file was deleted.
class _OrderedFiles extends MemoryRenderFiles {
  _OrderedFiles(this._sent);
  final List<pb.ToEngine> Function() _sent;
  final Map<String, List<pb.ToEngine>> sentBeforeDelete = {};

  @override
  void delete(String wavPath) {
    sentBeforeDelete[wavPath] = List.of(_sent());
    super.delete(wavPath);
  }
}
