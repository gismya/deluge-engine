import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/backend/fake_backend.dart';
import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/model/state_store.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'editor_helper.dart';
import 'golden_helper.dart';

const _nightBass = 'SYNTHS/Night Bass 2.XML';
const _label = 'Night Bass 2 (editor, unsaved)';

Finder _key(String k) => find.byKey(ValueKey(k));

/// The RenderPiece messages sent so far.
List<pb.RenderPiece> _renders(EditorEnv env) => [
  for (final m in env.sent(pb.ToEngine_Kind.renderPiece)) m.renderPiece,
];

/// Request [r]'s pick for Part [part], or null.
pb.SoundPick? _partPick(pb.Recipe r, int part) {
  for (final p in r.picks) {
    if (p.whichTarget() == pb.SoundPick_Target.part && p.part == part) {
      return p;
    }
  }
  return null;
}

/// The ids of the CancelRender messages sent so far.
List<String> _cancels(EditorEnv env) => [
  for (final m in env.sent(pb.ToEngine_Kind.cancelRender)) m.cancelRender.id,
];

/// Opens the Try in a Piece menu.
Future<void> _openMenu(EditorEnv env) async {
  await env.tap(_key('editor-try'));
  await env.tester.pump(const Duration(milliseconds: 400));
  await env.settle();
}

/// Opens the menu and picks Part [key].
Future<void> _pick(EditorEnv env, String key) async {
  await _openMenu(env);
  await env.tap(_key('try-part-$key'));
  await env.tester.pump(const Duration(milliseconds: 400));
  await env.settle();
}

/// Waits out the renders and the audition timer.
Future<void> _finish(EditorEnv env) async {
  await env.settle();
  await env.tester.pump(const Duration(milliseconds: 700));
  await env.settle();
}

void main() {
  // The real fonts: the preset bar is laid out for Inter (G8).
  setUpAll(loadTestFonts);

  testWidgets('the menu lists only the Synth Parts, with the genre\'s name', (
    tester,
  ) async {
    final env = await pumpEditor(tester, open: _nightBass);
    await _openMenu(env);
    expect(find.text('Acid techno'), findsOneWidget);
    expect(_key('try-part-part:0'), findsOneWidget);
    expect(_key('try-part-part:1'), findsOneWidget);
    expect(find.text('ACID'), findsOneWidget);
    expect(find.text('DRONE'), findsOneWidget);
    // The Drums and FX Parts' lanes aren't offered (spec-v2 §9).
    expect(find.text('DRUMS'), findsNothing);
    expect(find.text('Kick'), findsNothing);
    expect(find.text('FX'), findsNothing);
  });

  testWidgets('a Part shows its working pick', (tester) async {
    final env = await pumpEditor(tester, open: _nightBass);
    env.model.setPick('part:1', 'SYNTHS/148 Warm 5th Pad.XML');
    await env.settle();
    await _openMenu(env);
    expect(find.text('148 Warm 5th Pad'), findsOneWidget);
  });

  testWidgets('disabled, with the reason, when there is no Piece', (
    tester,
  ) async {
    await pumpEditor(tester, open: _nightBass, genres: pb.Genres());
    final button = tester.widget<AppButton>(_key('editor-try'));
    expect(button.onTap, isNull);
    expect(button.tooltip, 'No Piece: the card has no genres');
  });

  testWidgets('disabled, with the reason, when the Backend can\'t render', (
    tester,
  ) async {
    await pumpEditor(
      tester,
      open: _nightBass,
      capabilities: [
        for (final c in editorScreenCapabilities)
          if (c != Capabilities.render) c,
      ],
    );
    final button = tester.widget<AppButton>(_key('editor-try'));
    expect(button.onTap, isNull);
    expect(button.tooltip, "No Piece: this Engine doesn't render Pieces");
  });

  testWidgets('hidden when the Backend has no try_in_piece', (tester) async {
    await pumpEditor(
      tester,
      open: _nightBass,
      capabilities: [
        for (final c in editorScreenCapabilities)
          if (c != Capabilities.tryInPiece) c,
      ],
    );
    expect(_key('editor-try'), findsNothing);
  });

  testWidgets('with no A, a pick renders A with the working picks first, '
      'then B with the editor pick', (tester) async {
    final env = await pumpEditor(tester, open: _nightBass);
    expect(env.model.slotAId, isNull);
    await _pick(env, 'part:0');
    await _finish(env);

    final sent = _renders(env);
    expect(sent, hasLength(2));
    expect(
      sent[0].recipe.picks.where((p) => p.hasEditor()),
      isEmpty,
      reason: 'A renders with the working picks',
    );
    expect(_partPick(sent[1].recipe, 0)!.hasEditor(), isTrue);
    expect(env.model.slotAId, sent[0].id);
    expect(env.model.slotBId, sent[1].id);
    // B plays the sound as an XML pick; A doesn't.
    final b = _partPick(env.model.slotBDone!.recipe, 0)!;
    expect(b.hasXml(), isTrue);
    expect(b.xml.name, 'Night Bass 2');
    expect(_partPick(env.model.slotADone!.recipe, 0)!.hasPath(), isTrue);
    // B starts when A lands, so only the tried Part differs.
    expect(env.model.differingSlotKeys, ['part:0']);
    expect(env.model.bOutOfDate, isFalse);
    // The user stays in the editor.
    expect(env.model.mode, AppMode.editor);
  });

  testWidgets('another sound opened while A renders drops the try', (
    tester,
  ) async {
    final env = await pumpEditor(tester, open: _nightBass);
    env.backend.holdRenders = true;
    await _pick(env, 'part:0');
    await env.open('SYNTHS/FM Bell.XML');
    env.backend.releaseRender(env.backend.heldRenderIds.single);
    await _finish(env);
    expect(_renders(env), hasLength(1));
    expect(env.model.slotAId, isNotNull);
    expect(_key('try-strip'), findsNothing);
  });

  testWidgets('with an A, a pick renders only B, against that A', (
    tester,
  ) async {
    final env = await pumpEditor(tester, open: _nightBass);
    await env.model.renderB();
    await _finish(env);
    final a = env.model.slotAId;
    expect(a, isNotNull);

    await _pick(env, 'part:1');
    await _finish(env);
    final sent = _renders(env);
    expect(sent, hasLength(2));
    expect(_partPick(sent[1].recipe, 1)!.hasEditor(), isTrue);
    expect(env.model.slotAId, a);
    expect(env.model.slotBId, sent[1].id);
  });

  testWidgets('"Rendering…", then Open in Piece, a link to Compare', (
    tester,
  ) async {
    final env = await pumpEditor(tester, open: _nightBass);
    env.backend.holdRenders = true;
    await _pick(env, 'part:0');
    expect(find.text('Rendering…'), findsOneWidget);
    expect(_key('try-open-piece'), findsNothing);

    // A, then B, which starts when A lands.
    expect(env.backend.heldRenderIds, hasLength(1));
    expect(
      find.textContaining('The Piece first, then ACID plays'),
      findsOneWidget,
    );
    env.backend.releaseRender(env.backend.heldRenderIds.single);
    await env.settle();
    expect(find.text('Rendering…'), findsOneWidget);
    expect(find.textContaining('ACID plays Night Bass 2 in B'), findsOneWidget);
    env.backend.releaseRender(env.backend.heldRenderIds.single);
    await _finish(env);
    expect(find.text('Rendering…'), findsNothing);
    expect(_key('try-open-piece'), findsOneWidget);
    expect(find.text('Open in Piece'), findsOneWidget);

    await env.tap(_key('try-open-piece'));
    expect(env.model.mode, AppMode.piece);
    expect(env.model.pieceTab, PieceTab.compare);
    expect(env.model.selectedSlot?.key, 'part:0');
  });

  testWidgets('the working pick becomes the XML pick, "<name> (editor, '
      'unsaved)" in the Compare table', (tester) async {
    final env = await pumpEditor(tester, open: _nightBass);
    await _pick(env, 'part:0');
    await _finish(env);

    final pick = env.model.picks['part:0']!;
    expect(shortSoundName(pick), _label);
    expect(env.model.bOutOfDate, isFalse);

    await env.tap(_key('try-open-piece'));
    await _finish(env);
    expect(
      find.descendant(
        of: _key('slot-row-part:0'),
        matching: find.text(_label, findRichText: true),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a render after the try sends the XML pick, not the editor', (
    tester,
  ) async {
    final env = await pumpEditor(tester, open: _nightBass);
    await _pick(env, 'part:0');
    await _finish(env);
    final played = _partPick(env.model.slotBDone!.recipe, 0)!.xml;

    // Later edits reach the Piece only through Try again.
    final freq = settingNamed('defaultParams.lpfFrequency')!;
    await env.model.editor.setValue(
      freq.name,
      numberValue(storedNumber(freq, 7)),
    );
    await env.settle();
    await env.model.renderB();
    await _finish(env);
    final p = _partPick(_renders(env).last.recipe, 0)!;
    expect(p.hasXml(), isTrue);
    expect(p.xml, played);
  });

  testWidgets('Try again renders a new B with the sound as it is now', (
    tester,
  ) async {
    final env = await pumpEditor(tester, open: _nightBass);
    await _pick(env, 'part:0');
    await _finish(env);
    final a = env.model.slotAId;
    final firstXml = _partPick(env.model.slotBDone!.recipe, 0)!.xml.xml;

    final freq = settingNamed('defaultParams.lpfFrequency')!;
    await env.model.editor.setValue(
      freq.name,
      numberValue(storedNumber(freq, 7)),
    );
    await env.settle();
    await env.tap(_key('try-again'));
    await _finish(env);

    final sent = _renders(env);
    expect(sent, hasLength(3));
    expect(_partPick(sent[2].recipe, 0)!.hasEditor(), isTrue);
    expect(env.model.slotAId, a);
    expect(env.model.slotBId, sent[2].id);
    final again = _partPick(env.model.slotBDone!.recipe, 0)!.xml.xml;
    expect(again, isNot(firstXml));
    expect(env.model.picks['part:0'], xmlPickToken('Night Bass 2', again));
    expect(_key('try-open-piece'), findsOneWidget);
  });

  testWidgets('an auto-render that replaces the render a try waits on '
      'keeps the try', (tester) async {
    final env = await pumpEditor(tester, open: _nightBass);
    env.backend.holdRenders = true;
    // No A: a pick on the Piece screen auto-renders r1.
    env.model.setPick('part:1', 'SYNTHS/148 Warm 5th Pad.XML');
    await env.settle();
    await _pick(env, 'part:0');
    expect(_renders(env).map((r) => r.id), ['r1']);
    // Another pick: r2 replaces r1, and the try waits on r2.
    env.model.setPick('part:1', 'SYNTHS/126 Dark FM Pad.XML');
    await env.settle();
    expect(_cancels(env), ['r1']);
    expect(_renders(env).map((r) => r.id), ['r1', 'r2']);
    expect(find.text('Rendering…'), findsOneWidget);

    env.backend.releaseRender('r2');
    await env.settle();
    expect(env.model.slotAId, 'r2');
    final b = _renders(env).last;
    expect(b.id, 'r3');
    expect(_partPick(b.recipe, 0)!.hasEditor(), isTrue);
    env.backend.releaseRender('r3');
    await _finish(env);
    expect(env.model.slotBId, 'r3');
    expect(_key('try-open-piece'), findsOneWidget);
  });

  testWidgets('after a new Seed, B waits for the Piece, so it differs from '
      'it only in the tried Part', (tester) async {
    final env = await pumpEditor(tester, open: _nightBass);
    await env.model.renderB();
    await _finish(env);
    env.backend.holdRenders = true;
    // An A of the old Seed stays; the working picks are empty again.
    await env.model.setSeed(777);
    await env.settle();
    await _pick(env, 'part:0');
    expect(_renders(env).map((r) => r.id), ['r1', 'r2']);

    env.backend.releaseRender('r2');
    await env.settle();
    final b = _renders(env).last;
    expect(b.id, 'r3');
    expect(b.recipe.seed, 777);
    final piece = env.model.renderDetails['r2']!.recipe;
    for (final p in piece.picks) {
      if (p.whichTarget() == pb.SoundPick_Target.part && p.part == 0) continue;
      expect(b.recipe.picks, contains(p));
    }
    env.backend.releaseRender('r3');
    await _finish(env);
    expect(env.model.slotBId, 'r3');
  });

  testWidgets('a try that lands after a newer B says it isn\'t in B', (
    tester,
  ) async {
    final env = await pumpEditor(tester, open: _nightBass);
    await env.model.renderB();
    await _finish(env);
    env.backend.holdRenders = true;
    await _pick(env, 'part:0');
    await env.model.renderB();
    await env.settle();
    expect(_renders(env).map((r) => r.id), ['r1', 'r2', 'r3']);
    env.backend.releaseRender('r3');
    await env.settle();
    env.backend.releaseRender('r2');
    await _finish(env);
    expect(env.model.slotBId, 'r3');
    expect(_key('try-open-piece'), findsNothing);
    expect(_key('try-late'), findsOneWidget);
    expect(find.textContaining('a newer render took B'), findsOneWidget);
    expect(_key('try-again'), findsOneWidget);
  });

  testWidgets('picking another Part while a try renders cancels its B', (
    tester,
  ) async {
    final env = await pumpEditor(tester, open: _nightBass);
    await env.model.renderB();
    await _finish(env);
    final before = env.model.picks['part:0'];
    env.backend.holdRenders = true;
    await _pick(env, 'part:0');
    await _pick(env, 'part:1');
    expect(_cancels(env), ['r2']);
    final b = _renders(env).last;
    expect(b.id, 'r3');
    expect(_partPick(b.recipe, 1)!.hasEditor(), isTrue);
    expect(_partPick(b.recipe, 0)!.path, before);
    env.backend.releaseRender('r3');
    await _finish(env);
    expect(env.model.slotBId, 'r3');
    expect(env.model.picks['part:0'], before);
    expect(
      find.textContaining('DRONE plays Night Bass 2 in B'),
      findsOneWidget,
    );
  });

  group('the Engine drops the sound after a live Piece (#228)', () {
    /// The editor with a live Piece playing whose stop drops the sound.
    Future<EditorEnv> withLivePiece(WidgetTester tester) async {
      final env = await pumpEditor(
        tester,
        open: _nightBass,
        capabilities: [...editorScreenCapabilities, Capabilities.playLive],
      );
      env.backend.reloadFailsAfterPiece = 'out of memory';
      await env.backend.playPiece(pb.Recipe());
      await env.settle();
      return env;
    }

    Future<void> dropSound(EditorEnv env) async {
      await env.backend.stopPiece();
      await env.settle();
      expect(env.model.editor.isOpen, isFalse);
    }

    testWidgets('a try waiting for the Piece sends no B', (tester) async {
      final env = await withLivePiece(tester);
      env.backend.holdRenders = true;
      await _pick(env, 'part:0');
      expect(_key('try-strip'), findsOneWidget);
      await dropSound(env);
      expect(_key('try-strip'), findsNothing);
      env.backend.releaseRender(env.backend.heldRenderIds.single);
      await _finish(env);
      // A lands; B, which would play the editor's sound, never goes.
      expect(_renders(env), hasLength(1));
      expect(env.model.slotAId, isNotNull);
      expect(env.model.statusMessage, contains('Try in a Piece stopped'));
      expect(_key('try-strip'), findsNothing);
    });

    testWidgets('a try whose B renders lands, playing the sound it sent', (
      tester,
    ) async {
      final env = await withLivePiece(tester);
      await env.model.renderB();
      await _finish(env);
      env.backend.holdRenders = true;
      await _pick(env, 'part:0');
      final b = _renders(env).last;
      expect(_partPick(b.recipe, 0)!.hasEditor(), isTrue);
      await dropSound(env);
      env.backend.releaseRender(b.id);
      await _finish(env);
      expect(env.model.slotBId, b.id);
      // The Engine took the sound's XML when B was asked for.
      expect(shortSoundName(env.model.picks['part:0']!), _label);
      // The editor has no sound: the strip and its Try again are gone.
      expect(_key('try-strip'), findsNothing);
      expect(env.model.tryState, isNull);
    });
  });

  testWidgets('disabled while the editor opens a sound', (tester) async {
    final env = await pumpEditor(tester, open: _nightBass);
    final opening = env.model.editor.open(path: 'SYNTHS/FM Bell.XML');
    expect(env.model.tryUnavailableReason, 'Opening the sound…');
    await opening;
    await env.settle();
    expect(env.model.tryUnavailableReason, isNull);
  });

  testWidgets('an Engine without try_in_piece rolls an XML pick\'s row', (
    tester,
  ) async {
    final env = await pumpEditor(tester, open: _nightBass);
    await _pick(env, 'part:0');
    await _finish(env);
    final saved = AppDocumentState.fromJson(
      env.model.toDocumentState().toJson(),
    )!;
    final backend = FakeBackend(
      capabilities: [
        for (final c in editorScreenCapabilities)
          if (c != Capabilities.tryInPiece) c,
      ],
      stepDelay: Duration.zero,
      restartDelay: Duration.zero,
    );
    final model = AppModel(
      backend: backend,
      store: MemoryStateStore(initial: saved),
    );
    addTearDown(model.dispose);
    await model.init();
    await tester.pump();
    await model.renderB();
    await tester.pump();
    final recipe = backend.sentMessages.last.renderPiece.recipe;
    expect(_partPick(recipe, 0), isNull);
    expect(_partPick(recipe, 1)!.hasPath(), isTrue);
  });

  testWidgets('a failed try says so and offers Try again', (tester) async {
    final env = await pumpEditor(tester, open: _nightBass);
    await env.model.renderB();
    await _finish(env);
    env.backend.nextRenderFailure = pb.RenderFailed(error: 'froze');
    await _pick(env, 'part:0');
    await _finish(env);
    expect(_key('try-open-piece'), findsNothing);
    expect(_key('try-failed'), findsOneWidget);
    expect(_key('try-again'), findsOneWidget);
    expect(env.model.statusMessage, contains('froze'));
  });

  testWidgets('opening another sound ends the try in the preset bar', (
    tester,
  ) async {
    final env = await pumpEditor(tester, open: _nightBass);
    await _pick(env, 'part:0');
    await _finish(env);
    expect(_key('try-open-piece'), findsOneWidget);
    await env.open('SYNTHS/FM Bell.XML');
    expect(_key('try-open-piece'), findsNothing);
    // The Piece keeps the pick.
    expect(shortSoundName(env.model.picks['part:0']!), _label);
  });

  testWidgets('an XML pick survives a restart of the app', (tester) async {
    final env = await pumpEditor(tester, open: _nightBass);
    await _pick(env, 'part:0');
    await _finish(env);
    final played = _partPick(env.model.slotBDone!.recipe, 0)!.xml;
    final saved = AppDocumentState.fromJson(
      env.model.toDocumentState().toJson(),
    )!;

    final backend = FakeBackend(
      capabilities: editorScreenCapabilities,
      stepDelay: Duration.zero,
      restartDelay: Duration.zero,
    );
    final model = AppModel(
      backend: backend,
      store: MemoryStateStore(initial: saved),
    );
    addTearDown(model.dispose);
    await model.init();
    await tester.pump();
    await model.renderB();
    await tester.pump();
    final p = _partPick(backend.sentMessages.last.renderPiece.recipe, 0)!;
    expect(p.xml, played);
    expect(model.picks['part:0'], env.model.picks['part:0']);
  });

  testWidgets('state.json keeps the XML of an XML pick', (tester) async {
    final env = await pumpEditor(tester, open: _nightBass);
    await _pick(env, 'part:0');
    await _finish(env);
    final saved = AppDocumentState.fromJson(
      env.model.toDocumentState().toJson(),
    )!;
    expect(saved.picks['part:0'], env.model.picks['part:0']);
    expect(saved.xmlPicks.keys, contains(env.model.picks['part:0']));
    final xml = saved.xmlPicks[env.model.picks['part:0']]!;
    expect(xml.name, 'Night Bass 2');
  });
}
