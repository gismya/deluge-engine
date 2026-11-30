import 'dart:async';
import 'dart:io';

import 'package:deluge_engine_gui/model/piece_slots.dart';
import 'package:deluge_engine_gui/model/render_files.dart';
import 'package:deluge_engine_gui/model/sound_paths.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'golden_helper.dart';
import 'piece_helper.dart';

const _darkFm = 'SYNTHS/126 Dark FM Pad.XML';
const _coldPad = 'SYNTHS/149 Cold 5th Pad.XML';
const _warmPad = 'SYNTHS/148 Warm 5th Pad.XML';

void main() {
  // The real fonts: the Piece bar is laid out for Inter, not Ahem.
  setUpAll(loadTestFonts);

  testWidgets('a genre change renders and fills the working picks', (
    tester,
  ) async {
    final env = await pumpPiece(tester);
    await env.tapMenu(byKey('piece-genre'));
    await env.tapMenu(find.text('Melodic techno').last);
    final req = env.sent(pb.ToEngine_Kind.renderPiece).single.renderPiece;
    expect(req.recipe.genre, 'techno-melodic');
    expect(req.recipe.picks, isEmpty);
    expect(env.model.picks, isNotEmpty);
    // The rows show the new genre and its picks.
    expect(find.text('BASS'), findsOneWidget);
    final bass = env.model.picks['part:0']!;
    expect(
      find.descendant(
        of: byKey('slot-row-part:0'),
        matching: find.textContaining(
          splitSoundName(bass).$2,
          findRichText: true,
        ),
      ),
      findsWidgets,
    );
  });

  testWidgets('a Palette pick with Auto-render on renders B and auditions', (
    tester,
  ) async {
    final env = await pumpPiece(tester);
    await renderA(env);
    await env.tap(byKey('slot-row-part:1'));
    final pick = env.model.picks['part:1'] == _coldPad ? _warmPad : _coldPad;
    await env.tap(byKey('palette-pad-$pick'));
    final req = env.sent(pb.ToEngine_Kind.renderPiece).last.renderPiece;
    expect(picksOf(req.recipe)['part:1'], pick);
    expect(env.model.slotBId, req.id);
    expect(env.sent(pb.ToEngine_Kind.audition).last.audition.path, pick);
    // The row differs from A now.
    expect(byKey('copy-from-a-part:1'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('a second pick cancels the first auto-render', (tester) async {
    final env = await pumpPiece(
      tester,
      stepDelay: const Duration(milliseconds: 10),
    );
    await env.tap(byKey('piece-render'));
    await tester.pump(const Duration(milliseconds: 100));
    await env.settle();
    await env.tap(byKey('slot-row-part:1'));
    await env.tap(byKey('palette-pad-$_coldPad'));
    final first = env.sent(pb.ToEngine_Kind.renderPiece).last.renderPiece.id;
    await tester.pump(const Duration(milliseconds: 15));
    expect(find.textContaining('Rendering…'), findsOneWidget);
    await env.tap(byKey('palette-pad-$_warmPad'));
    final second = env.sent(pb.ToEngine_Kind.renderPiece).last.renderPiece.id;
    expect(
      env.sent(pb.ToEngine_Kind.cancelRender).map((m) => m.cancelRender.id),
      [first],
    );
    await tester.pump(const Duration(milliseconds: 100));
    await env.settle();
    expect(env.model.slotBId, second);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('A/B switches the playing Render at the same position', (
    tester,
  ) async {
    final env = await pumpPiece(tester);
    await renderA(env);
    await env.tap(byKey('slot-row-part:1'));
    await env.tap(byKey('palette-pad-$_darkFm'));
    await tester.pump(const Duration(seconds: 1));
    final a = env.model.slotADone!.wavPath;
    final b = env.model.slotBDone!.wavPath;

    await env.tap(byKey('compare-key-A'));
    await env.tap(byKey('compare-play'));
    expect(env.sent(pb.ToEngine_Kind.play).last.play.wavPath, a);
    // A tap on the upper (A) half seeks.
    final waves = tester.getRect(byKey('compare-waves'));
    await tester.tapAt(Offset(waves.left + waves.width / 4, waves.top + 4));
    await env.settle();
    final at = env.model.playheadPositionS;
    expect(at, closeTo(15, 0.6));
    expect(find.text('0:${at.floor()}'), findsOneWidget);

    await env.tap(byKey('compare-key-B'));
    final play = env.sent(pb.ToEngine_Kind.play).last.play;
    expect(play.wavPath, b);
    expect(play.positionS, at);

    await env.tap(byKey('compare-play'));
    expect(env.sent(pb.ToEngine_Kind.stop), isNotEmpty);
    expect(env.model.playingWavPath, isNull);
  });

  testWidgets('Keep B as A, Revert to A and the copy-back arrow', (
    tester,
  ) async {
    final env = await pumpPiece(tester, autoRender: false);
    await renderA(env);
    final aPicks = Map.of(env.model.picks);
    await env.tap(byKey('slot-row-part:1'));
    final pick = aPicks['part:1'] == _coldPad ? _warmPad : _coldPad;
    await env.tap(byKey('palette-pad-$pick'));
    expect(find.text('1 differs'), findsOneWidget);

    await env.tap(byKey('copy-from-a-part:1'));
    expect(env.model.picks['part:1'], aPicks['part:1']);
    expect(find.text('same as A'), findsOneWidget);

    await env.tap(byKey('reroll-part:0'));
    expect(env.model.selectedSlotKey, 'part:0');
    await env.tap(byKey('slot-row-part:1'));
    await env.tap(byKey('palette-pad-$pick'));
    await env.tap(byKey('compare-revert'));
    expect(env.model.picks, aPicks);

    await env.tap(byKey('palette-pad-$pick'));
    await env.tap(byKey('piece-render'));
    final b = env.model.slotBId!;
    expect(find.text('Candidate'), findsOneWidget);
    await env.tap(byKey('compare-keep-b'));
    expect(env.model.slotAId, b);
    expect(find.text('same as A'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('a failed render shows its code', (tester) async {
    final env = await pumpPiece(tester);
    env.backend.nextRenderFailure = pb.RenderFailed(
      error: 'the firmware froze',
      freezeCode: 'E380',
    );
    await env.tap(byKey('piece-render'));
    // No A yet: the render was meant for A, so A's card says it failed.
    Finder on(String ab) => find.descendant(
      of: byKey('compare-key-$ab'),
      matching: find.text('Failed (E380)'),
    );
    expect(on('A'), findsOneWidget);
    expect(on('B'), findsNothing);
    expect(find.textContaining('E380'), findsWidgets);

    await env.tap(byKey('piece-render')); // A
    expect(find.text('Failed (E380)'), findsNothing);
    env.backend.nextRenderFailure = pb.RenderFailed(
      error: 'the firmware froze',
      freezeCode: 'E380',
    );
    await env.tap(byKey('piece-render'));
    expect(on('A'), findsNothing);
    expect(on('B'), findsOneWidget);
  });

  testWidgets('while A is another genre, Revert and the arrows are off', (
    tester,
  ) async {
    final env = await pumpPiece(tester, autoRender: false);
    await renderA(env);
    env.backend.nextRenderFailure = pb.RenderFailed(error: 'froze');
    await env.tapMenu(byKey('piece-genre'));
    await env.tapMenu(find.text('Melodic techno').last);
    expect(find.text('another genre'), findsOneWidget);
    await env.tap(byKey('slot-row-part:0'));
    await env.tap(
      byKey('palette-pad-${env.model.slots.first.palette.first.path}'),
    );
    expect(find.byKey(const ValueKey('copy-from-a-part:0')), findsNothing);
    final revert = tester.widget<Opacity>(
      find
          .descendant(
            of: byKey('compare-revert'),
            matching: find.byType(Opacity),
          )
          .first,
    );
    expect(revert.opacity, lessThan(1));
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('warnings from RenderDone are shown', (tester) async {
    final env = await pumpPiece(tester);
    env.backend.renderWarnings.add('GEN Riser.XML: missing sample');
    await env.tap(byKey('piece-render'));
    expect(byKey('compare-warnings'), findsOneWidget);
    expect(
      find.textContaining('1 warning: GEN Riser.XML: missing sample'),
      findsWidgets,
    );
  });

  group('Render files', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('de_piece_'));
    tearDown(() => dir.deleteSync(recursive: true));

    List<String> wavs() => [
      for (final f in dir.listSync())
        if (f.path.endsWith('.wav')) f.uri.pathSegments.last,
    ]..sort();

    testWidgets('with 12 Renders the two outside the keep rule are deleted', (
      tester,
    ) async {
      final env = await pumpPiece(
        tester,
        writeFiles: true,
        files: FileRenderFiles(dir.path),
      );
      for (var i = 0; i < 12; i++) {
        await env.tap(byKey('piece-render'));
      }
      expect(wavs(), hasLength(11)); // A (r1) and the 10 newest
      await env.tap(byKey('compare-keep-b'));
      expect(wavs(), hasLength(10));
      expect(wavs(), isNot(contains('r1.wav')));
      expect(wavs(), isNot(contains('r2.wav')));
    });

    testWidgets('quitting leaves only kept Renders', (tester) async {
      final export = '${dir.path}/out.wav';
      final env = await pumpPiece(
        tester,
        writeFiles: true,
        files: FileRenderFiles(dir.path),
        savePicker: StubSavePicker(export),
      );
      for (var i = 0; i < 3; i++) {
        await env.tap(byKey('piece-render'));
      }
      // Keep A (r1) from its menu, export B (r3).
      await env.tapMenu(byKey('render-menu-A'));
      await env.tapMenu(byKey('render-keep-A'));
      await env.tapMenu(byKey('render-menu-B'));
      await env.tapMenu(byKey('render-export-B'));
      // The copy is real async IO, which fake time doesn't run. Wait until it
      // is done: the file shows when the copy starts, and B is kept only
      // after it ends.
      bool exported() =>
          File(export).existsSync() &&
          env.model.renders.any((r) => r.id == 'r3' && r.kept);
      // 10 s of real time at most (the copy is real IO); pump between waits
      // so the model's code after the copy runs.
      final waited = Stopwatch()..start();
      while (!exported() && waited.elapsed < const Duration(seconds: 10)) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      await env.settle();
      expect(exported(), isTrue);

      await env.model.quit();
      expect(wavs(), ['out.wav', 'r1.wav', 'r3.wav']);
    });
  });

  testWidgets('without audition and play_live their buttons are hidden', (
    tester,
  ) async {
    await pumpPiece(tester, capabilities: const ['pieces', 'render']);
    expect(byKey('piece-live'), findsNothing);
    expect(byKey('picker-audition'), findsNothing);
    expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget); // transport
  });

  testWidgets('Play live shows with play_live', (tester) async {
    final env = await pumpPiece(
      tester,
      capabilities: const ['pieces', 'render', 'audition', 'play_live'],
    );
    await env.tap(byKey('piece-live'));
    expect(env.sent(pb.ToEngine_Kind.playPiece), hasLength(1));
    expect(find.text('Stop live'), findsOneWidget);
  });

  Finder genreLabel() =>
      find.descendant(of: byKey('piece-genre'), matching: find.text('Genre'));

  testWidgets('below 720 dp without Play live the genre menu keeps its label', (
    tester,
  ) async {
    await pumpPiece(
      tester,
      size: const Size(700, 720),
      capabilities: const ['pieces', 'render', 'audition'],
    );
    expect(genreLabel(), findsOneWidget);
  });

  testWidgets('below 720 dp with Play live the genre menu drops its label', (
    tester,
  ) async {
    await pumpPiece(
      tester,
      size: const Size(700, 720),
      capabilities: const ['pieces', 'render', 'audition', 'play_live'],
    );
    expect(genreLabel(), findsNothing);
    expect(find.text('Live'), findsOneWidget);
  });

  testWidgets('the short Live button tells playing from stopped in its tooltip', (
    tester,
  ) async {
    final env = await pumpPiece(
      tester,
      size: const Size(640, 560),
      capabilities: const ['pieces', 'render', 'audition', 'play_live'],
    );
    final live = byKey('piece-live');
    expect(
      find.descendant(of: live, matching: find.byType(Tooltip)),
      findsOneWidget,
    );
    String tip() => tester
        .widget<Tooltip>(find.descendant(of: live, matching: find.byType(Tooltip)))
        .message!;
    expect(tip(), startsWith('Play live (L)'));
    await env.tap(live);
    expect(env.model.livePlaying, isTrue);
    expect(find.text('Live'), findsOneWidget);
    expect(tip(), startsWith('Stop live (L)'));
  });

  testWidgets('at 1360 dp the tempo and key take all the free width', (
    tester,
  ) async {
    final env = await pumpPiece(
      tester,
      size: const Size(1360, 900),
      capabilities: const ['pieces', 'render', 'audition', 'play_live'],
    );
    await renderA(env);
    final facts = tester.getRect(byKey('piece-facts'));
    final auto = tester.getRect(byKey('piece-auto-render'));
    final genre = tester.getRect(byKey('piece-genre'));
    // The genre menu keeps its own width; the facts run up to Auto-render.
    expect(facts.right, moreOrLessEquals(auto.left, epsilon: 0.5));
    expect(genre.width, lessThanOrEqualTo(240));
  });

  testWidgets('the closed picker opens on the row it names', (tester) async {
    final env = await pumpPiece(tester, size: const Size(1100, 720));
    await renderA(env);
    await env.tap(byKey('picker-close'));
    expect(env.model.pickerOpen, isFalse);
    expect(byKey('picker-closed'), findsOneWidget);
    await env.tap(byKey('change-sound-part:1'));
    expect(env.model.pickerOpen, isTrue);
    expect(env.model.selectedSlotKey, 'part:1');
    expect(byKey('palette-pad-$_darkFm'), findsOneWidget);
  });

  testWidgets('a Kit lane offers its Palette, not the preset list', (
    tester,
  ) async {
    final env = await pumpPiece(tester);
    await renderA(env);
    await env.tap(byKey('slot-row-lane:0'));
    expect(byKey('palette-pad-SAMPLES/DRUMS/909 Kick.wav'), findsOneWidget);
    expect(byKey('picker-search'), findsNothing);
    expect(find.textContaining('plays a sample'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('a render after a genre change shows its progress on A', (
    tester,
  ) async {
    final env = await pumpPiece(
      tester,
      stepDelay: const Duration(milliseconds: 10),
      autoRender: false,
    );
    await env.tap(byKey('piece-render'));
    await tester.pump(const Duration(milliseconds: 15));
    String role(String ab) =>
        tester.widget<Text>(byKey('compare-role-$ab')).data!;
    expect(role('A'), startsWith('Rendering…'));
    expect(role('B'), isNot(startsWith('Rendering…')));
    await tester.pump(const Duration(milliseconds: 200));
    await env.settle();
    await env.tap(byKey('piece-render')); // B
    await tester.pump(const Duration(milliseconds: 15));
    expect(role('A'), isNot(startsWith('Rendering…')));
    expect(role('B'), startsWith('Rendering…'));
    await tester.pump(const Duration(milliseconds: 200));
    await env.settle();

    unawaited(env.model.setGenre('techno-melodic'));
    await tester.pump(const Duration(milliseconds: 15));
    expect(env.model.rendering, isTrue);
    expect(role('A'), startsWith('Rendering…'));
    expect(role('B'), isNot(startsWith('Rendering…')));
    await tester.pump(const Duration(seconds: 1));
    await env.settle();
  });
}
