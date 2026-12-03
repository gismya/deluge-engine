import 'package:deluge_engine_gui/compare/compare.dart';
import 'package:deluge_engine_gui/model/piece_slots.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:deluge_engine_gui/timeline/timeline.dart';
import 'package:deluge_engine_gui/ui/tokens.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'golden_helper.dart';
import 'piece_helper.dart';

/// The [NoteLane] in the Timeline row of [slotKey].
NoteLane _lane(WidgetTester tester, String slotKey) => tester.widget<NoteLane>(
  find.descendant(
    of: byKey('timeline-row-$slotKey'),
    matching: find.byType(NoteLane),
  ),
);

/// Whether the row of [slotKey] lies inside the Timeline's list.
bool _rowShows(WidgetTester tester, String slotKey) {
  final row = find.byKey(ValueKey('timeline-row-$slotKey'));
  if (row.evaluate().isEmpty) return false;
  final list = tester.getRect(byKey('timeline-rows'));
  final r = tester.getRect(row);
  return r.top >= list.top - 0.5 && r.bottom <= list.bottom + 0.5;
}

Future<void> _key(PieceEnv env, LogicalKeyboardKey key) async {
  await env.tester.sendKeyEvent(key);
  await env.settle();
}

void main() {
  setUpAll(loadTestFonts);

  test('notesBySlot files each note under its Part or lane', () {
    final byRow = notesBySlot([
      pb.TimelineNote(part: 0, startS: 1),
      pb.TimelineNote(lane: 3, startS: 2),
      pb.TimelineNote(part: 0, startS: 3),
      pb.TimelineNote(startS: 4), // no target: dropped
    ]);
    expect(byRow.keys, unorderedEquals(['part:0', 'lane:3']));
    expect(byRow['part:0']!.map((n) => n.startS), [1, 3]);
  });

  testWidgets(
    'switching tabs keeps the selection, A/B, the playhead and the picker',
    (tester) async {
      final env = await pumpPiece(tester);
      final model = env.model;
      await renderA(env);
      await env.tap(byKey('piece-render')); // B
      await env.tap(byKey('slot-row-lane:3'));
      await env.tap(byKey('compare-key-A'));
      await model.seekTo(20);
      await env.tap(byKey('picker-close'));

      await env.tap(byKey('tab-timeline'));
      expect(find.byType(TimelineTab), findsOneWidget);
      expect(find.byType(CompareTab), findsNothing);
      expect(model.selectedSlotKey, 'lane:3');
      expect(model.ab, 'A');
      expect(model.playheadPositionS, 20);
      expect(byKey('picker-closed'), findsOneWidget);
      // The Timeline shows the same state.
      expect(tester.widget<Text>(byKey('timeline-time')).data, '0:20');
      expect(byKey('change-sound-lane:3'), findsOneWidget);
      expect(_lane(tester, 'lane:3').selected, isTrue);

      // The picker opened here is open on the Compare tab, on the same row.
      await env.tap(byKey('change-sound-lane:3'));
      expect(model.pickerOpen, isTrue);
      await _key(env, LogicalKeyboardKey.keyT);
      expect(find.byType(CompareTab), findsOneWidget);
      expect(find.byType(PiecePicker), findsOneWidget);
      expect(model.selectedSlotKey, 'lane:3');
      expect(model.playheadPositionS, 20);
      await _key(env, LogicalKeyboardKey.keyT);
      expect(find.byType(TimelineTab), findsOneWidget);
      expect(find.byType(PiecePicker), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
    },
  );

  testWidgets('a tap on a row selects it and auditions its sound', (
    tester,
  ) async {
    final env = await pumpPiece(tester);
    await renderA(env);
    await env.tap(byKey('tab-timeline'));
    await env.tap(byKey('timeline-row-lane:1'));
    expect(env.model.selectedSlotKey, 'lane:1');
    expect(
      env.sent(pb.ToEngine_Kind.audition).last.audition.path,
      env.model.picks['lane:1'],
    );
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('the rows draw the notes of the Render A/B chooses', (
    tester,
  ) async {
    final env = await pumpPiece(tester);
    await renderA(env);
    await env.tap(byKey('tab-timeline'));
    final notes = env.model.slotADone!.notes;
    final bass = _lane(tester, 'part:0');
    expect(bass.pitched, isTrue);
    expect(
      bass.notes,
      hasLength(notes.where((n) => n.hasPart() && n.part == 0).length),
    );
    expect(bass.notes, isNotEmpty);
    final kick = _lane(tester, 'lane:0');
    expect(kick.pitched, isFalse);
    expect(
      kick.notes,
      hasLength(notes.where((n) => n.hasLane() && n.lane == 0).length),
    );
    expect(find.byType(SectionRuler), findsOneWidget);
    expect(
      tester.widget<SectionRuler>(find.byType(SectionRuler)).sections,
      hasLength(6),
    );
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('a Render without notes draws the Sections and empty rows', (
    tester,
  ) async {
    final env = await pumpPiece(tester);
    env.backend.renderNotes = false;
    await renderA(env);
    await env.tap(byKey('tab-timeline'));
    expect(tester.takeException(), isNull);
    final ruler = tester.widget<SectionRuler>(find.byType(SectionRuler));
    expect(ruler.sections, hasLength(6));
    expect(ruler.durationS, greaterThan(0));
    final lanes = tester.widgetList<NoteLane>(find.byType(NoteLane));
    expect(lanes, isNotEmpty);
    expect(lanes.every((l) => l.notes.isEmpty), isTrue);
    expect(byKey('timeline-no-notes'), findsOneWidget);
    expect(byKey('timeline-row-part:0'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets("A of another genre doesn't draw its notes on the new rows", (
    tester,
  ) async {
    final env = await pumpPiece(tester, autoRender: false);
    await renderA(env);
    env.backend.nextRenderFailure = pb.RenderFailed(error: 'froze');
    await env.tapMenu(byKey('piece-genre'));
    await env.tapMenu(find.text('Melodic techno').last);
    await env.tap(byKey('tab-timeline'));
    final lanes = tester.widgetList<NoteLane>(find.byType(NoteLane));
    expect(lanes.every((l) => l.notes.isEmpty), isTrue);
    // Its Sections and its waveform still show.
    expect(
      tester.widget<SectionRuler>(find.byType(SectionRuler)).sections,
      hasLength(6),
    );
    expect(byKey('timeline-wave-A'), findsOneWidget);
  });

  testWidgets('a tap on the ruler or a waveform seeks', (tester) async {
    final env = await pumpPiece(tester);
    final model = env.model;
    await renderA(env);
    await env.tap(byKey('piece-render')); // B
    await env.tap(byKey('tab-timeline'));
    final axis = model.slotADone!.durationS;

    final ruler = tester.getRect(byKey('timeline-ruler'));
    await tester.tapAt(Offset(ruler.left + ruler.width / 2, ruler.center.dy));
    await env.settle();
    expect(model.playheadPositionS, closeTo(axis / 2, axis / 100));

    expect(model.ab, 'B');
    final wave = tester.getRect(byKey('timeline-wave-A'));
    await tester.tapAt(Offset(wave.left + wave.width / 4, wave.center.dy));
    await env.settle();
    expect(model.playheadPositionS, closeTo(axis / 4, axis / 100));
    expect(model.ab, 'A');

    // The play button of B plays B from there.
    await env.tap(byKey('timeline-play-B'));
    final play = env.sent(pb.ToEngine_Kind.play).last.play;
    expect(play.wavPath, model.slotBDone!.wavPath);
    expect(play.positionS, closeTo(axis / 4, axis / 100));
    expect(model.ab, 'B');
    await env.tap(byKey('timeline-play-B'));
    expect(model.playingWavPath, isNull);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('the selected row scrolls into view at 1100×720', (tester) async {
    final env = await pumpPiece(tester, size: const Size(1100, 720));
    await renderA(env);
    // Selected on the Compare tab, then shown on the Timeline.
    env.model.selectSlot('lane:13');
    await env.tap(byKey('tab-timeline'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(_rowShows(tester, 'lane:13'), isTrue);
    expect(_rowShows(tester, 'part:0'), isFalse);

    // ↑ to the first row and ↓ to the last.
    for (var i = 0; i < 12; i++) {
      await _key(env, LogicalKeyboardKey.arrowUp);
    }
    await tester.pump(const Duration(milliseconds: 400));
    expect(env.model.selectedSlotKey, 'part:0');
    expect(_rowShows(tester, 'part:0'), isTrue);
    for (var i = 0; i < 12; i++) {
      await _key(env, LogicalKeyboardKey.arrowDown);
    }
    await tester.pump(const Duration(milliseconds: 400));
    expect(env.model.selectedSlotKey, 'lane:14');
    expect(_rowShows(tester, 'lane:14'), isTrue);
  });

  testWidgets('opening the picker under the Timeline keeps the row in view', (
    tester,
  ) async {
    final env = await pumpPiece(tester, size: const Size(800, 1280));
    await renderA(env);
    await env.tap(byKey('picker-close'));
    await env.tap(byKey('tab-timeline'));
    await env.tap(byKey('timeline-row-lane:14'));
    expect(_rowShows(tester, 'lane:14'), isTrue);
    // The picker takes the lower part of the window and the list shrinks.
    await env.tap(byKey('change-sound-lane:14'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(env.model.pickerOpen, isTrue);
    expect(_rowShows(tester, 'lane:14'), isTrue);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('L plays the Piece live', (tester) async {
    final env = await pumpPiece(
      tester,
      capabilities: const ['pieces', 'render', 'audition', 'play_live'],
    );
    await env.tap(byKey('tab-timeline'));
    await _key(env, LogicalKeyboardKey.keyL);
    expect(env.sent(pb.ToEngine_Kind.playPiece), hasLength(1));
  });

  testWidgets('while A is another genre the strip says so and the ruler '
      'keeps its bars', (tester) async {
    final env = await pumpPiece(tester, autoRender: false);
    await renderA(env);
    await env.tap(byKey('piece-render')); // B
    await env.tap(byKey('tab-timeline'));
    expect(find.textContaining(' bars'), findsOneWidget);

    env.backend.nextRenderFailure = pb.RenderFailed(error: 'froze');
    await env.tapMenu(byKey('piece-genre'));
    await env.tapMenu(find.text('Melodic techno').last);
    expect(env.model.slotBId, isNotNull);
    expect(
      tester.widget<Text>(byKey('timeline-diff')).data,
      'A is another genre',
    );
    final shown = env.model.activeRender!;
    expect(
      find.text('${(shown.durationS * shown.recipe.tempo / 240).round()} bars'),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('the first render shows its progress on A, the next on B', (
    tester,
  ) async {
    final env = await pumpPiece(
      tester,
      stepDelay: const Duration(milliseconds: 10),
    );
    await env.tap(byKey('tab-timeline'));
    await env.tap(byKey('piece-render'));
    await tester.pump(const Duration(milliseconds: 15));
    Finder rendering(String ab) => find.descendant(
      of: byKey('timeline-render-$ab'),
      matching: find.textContaining('Rendering…', findRichText: true),
    );
    expect(rendering('A'), findsOneWidget);
    expect(rendering('B'), findsNothing);
    await tester.pump(const Duration(milliseconds: 200));
    await env.settle();
    expect(env.model.slotAId, isNotNull);

    await env.tap(byKey('piece-render'));
    await tester.pump(const Duration(milliseconds: 15));
    expect(rendering('A'), findsNothing);
    expect(rendering('B'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await env.settle();
  });

  testWidgets('a failed render shows on the Render row it was meant for', (
    tester,
  ) async {
    final env = await pumpPiece(tester);
    await env.tap(byKey('tab-timeline'));
    final err = AppTokens.of(tester.element(byKey('timeline-render-A'))).err;
    Finder failed(String ab, String text) => find.descendant(
      of: byKey('timeline-render-$ab'),
      matching: find.textContaining(text, findRichText: true),
    );
    // The colour of the span that says the render failed.
    Color? colorOf(Finder f) {
      Color? color;
      tester.widget<RichText>(f).text.visitChildren((span) {
        if (span is TextSpan && (span.text ?? '').contains('ailed')) {
          color = span.style?.color;
          return false;
        }
        return true;
      });
      return color;
    }

    // No A yet: the render was meant for A, an empty row.
    env.backend.nextRenderFailure = pb.RenderFailed(
      error: 'the firmware froze',
      freezeCode: 'E380',
    );
    await env.tap(byKey('piece-render'));
    expect(failed('A', 'Failed (E380)'), findsOneWidget);
    expect(colorOf(failed('A', 'Failed (E380)')), err);
    expect(failed('B', 'Fail'), findsNothing);

    await env.tap(byKey('piece-render')); // A
    expect(failed('A', 'Fail'), findsNothing);

    // Meant for B, with A filled; and on B's filled row once B has a Render.
    env.backend.nextRenderFailure = pb.RenderFailed(error: 'froze');
    await env.tap(byKey('piece-render'));
    expect(failed('B', 'Render failed'), findsOneWidget);
    expect(colorOf(failed('B', 'Render failed')), err);
    expect(failed('A', 'Fail'), findsNothing);
    await env.tap(byKey('piece-render')); // B
    env.backend.nextRenderFailure = pb.RenderFailed(error: 'froze');
    await env.tap(byKey('piece-render'));
    expect(env.model.slotBId, isNotNull);
    expect(failed('B', 'Render failed'), findsOneWidget);
    expect(colorOf(failed('B', 'Render failed')), err);
    await tester.pump(const Duration(seconds: 1));
  });

  test('a hit draws a tail only from half a bar', () {
    // At 120 BPM a bar is 2 s.
    final lane = NoteLane(
      notes: const [],
      sections: const [],
      durationS: 60,
      pitched: false,
      color: const Color(0xFFFFFFFF),
      tempo: 120,
    );
    expect(lane.minTailS, 1.0);
    expect(
      NoteLane(
        notes: const [],
        sections: const [],
        durationS: 60,
        pitched: false,
        color: const Color(0xFFFFFFFF),
      ).minTailS,
      NoteLane.defaultTailS,
    );
  });

  testWidgets('a new tempo repaints the tails; the same one does not', (
    tester,
  ) async {
    final notes = [pb.TimelineNote(startS: 1, lengthS: 1.5, velocity: 100)];
    final sections = <pb.SectionMarker>[];
    Future<CustomPainter> pumpLane(double tempo) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: NoteLane(
            notes: notes,
            sections: sections,
            durationS: 60,
            pitched: false,
            color: const Color(0xFFFFFFFF),
            tempo: tempo,
          ),
        ),
      );
      return tester
          .widget<CustomPaint>(
            find.descendant(
              of: find.byType(NoteLane),
              matching: find.byType(CustomPaint),
            ),
          )
          .painter!;
    }

    final at120 = await pumpLane(120); // 1.5 s ≥ half a bar (1 s): a tail
    final at60 = await pumpLane(60); // half a bar is 2 s now: no tail
    expect(at60.shouldRepaint(at120), isTrue);
    final again = await pumpLane(60);
    expect(again.shouldRepaint(at60), isFalse);
  });
}
