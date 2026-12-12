import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'editor_helper.dart';

// The slice view (spec-v2 §13.6, G35) on FakeBackend's Kit and its fake
// slicer.

const _capabilities = [
  ...editorScreenCapabilities,
  Capabilities.kits,
  Capabilities.samples,
];

const _break = 'SAMPLES/Breaks/Break Loop 01.wav'; // 4 s, 176400 frames

Finder _key(String k) => find.byKey(ValueKey(k));

String _text(WidgetTester tester, String key) =>
    tester.widget<Text>(_key(key)).data!;

/// New Kit from [_break]: one drum playing it, Oscillator 1 shown; with
/// [slice], Slice… tapped.
Future<EditorEnv> _pumpOneDrum(
  WidgetTester tester, {
  bool slice = true,
  Size size = const Size(1440, 900),
}) async {
  final env = await pumpEditor(tester, size: size, capabilities: _capabilities);
  await env.model.editor.openKitFromSample(_break);
  await env.settle();
  if (slice) await env.tap(_key('sample-slice-1'));
  return env;
}

extension on EditorEnv {
  List<pb.Audition> get auditions => [
    for (final m in sent(pb.ToEngine_Kind.audition)) m.audition,
  ];
}

void main() {
  testWidgets('equal slices: − and + and the counts set the count; the '
      'title says what it becomes; Slice into N slices', (tester) async {
    final env = await _pumpOneDrum(tester);
    expect(_key('slice-view'), findsOneWidget);
    // The drum list and the pads stay.
    expect(_key('drum-column'), findsOneWidget);
    expect(_text(tester, 'slice-title'), 'Slice Break Loop 01.wav');
    expect(
      _text(tester, 'slice-sub'),
      '4.00 s  ·  becomes 16 drums, C1 to D#2',
    );
    expect(_text(tester, 'slice-count'), '16');
    expect(
      _text(tester, 'slice-rule'),
      '16 slices of 250 ms. Slices under 2 s play Once; longer ones take '
      'the default slice mode.',
    );
    await env.tap(_key('slice-more'));
    expect(_text(tester, 'slice-count'), '17');
    await env.tap(find.text('4'));
    expect(_text(tester, 'slice-count'), '4');
    await env.tap(_key('slice-fewer'));
    await env.tap(_key('slice-fewer'));
    expect(_text(tester, 'slice-count'), '2');
    // Two is the least.
    await env.tap(_key('slice-fewer'));
    expect(_text(tester, 'slice-count'), '2');
    await env.tap(find.text('8'));
    expect(find.text('Slice into 8'), findsOneWidget);
    // Past 92 drums the notes run out at G8 (MIDI 127).
    env.model.editor.slicer.setCount(100);
    await env.settle();
    expect(
      _text(tester, 'slice-sub'),
      "4.00 s  ·  becomes 100 drums, C1 to G8, 8 past MIDI's last note",
    );
    await env.tap(find.text('8'));

    await env.tap(_key('slice-go'));
    final slice = env.sent(pb.ToEngine_Kind.sliceSample).single.sliceSample;
    expect(slice.path, _break);
    expect(slice.count, 8);
    final e = env.model.editor;
    expect(e.drumCount, 8);
    expect(_key('slice-view'), findsNothing);
    // The pads read Slice 2 … and each plays its drum.
    expect(_text(tester, 'drum-pad-name-0'), 'Slice 1');
    expect(_text(tester, 'drum-pad-name-4'), 'Slice 5');
    // A drum renamed off the slicer's number keeps its own name, and so
    // does the first once the second is renamed.
    e.selectDrum(1);
    await e.renameDrum('808');
    await env.settle();
    expect(_text(tester, 'drum-pad-name-1'), '808');
    expect(_text(tester, 'drum-pad-name-0'), 'Break Loop 01');
    expect(_text(tester, 'drum-pad-name-2'), 'Slice 3');
    e.selectDrum(4);
    await e.renameDrum('1');
    await env.settle();
    expect(_text(tester, 'drum-pad-name-4'), '1');
    await e.undo();
    await e.undo();
    await env.settle();
    // One undo puts the drum back.
    await e.undo();
    await env.settle();
    expect(e.drumCount, 1);
  });

  testWidgets('a tap on a slice plays its range; the bar has previous, Play '
      'slice N and next, and says what is playing', (tester) async {
    final env = await _pumpOneDrum(tester);
    expect(
      _text(tester, 'slice-playing'),
      'Hear a slice before slicing: tap it on the waveform, or the buttons '
      'here',
    );
    // Slice 6 of 16 sits from 5/16 to 6/16 of the width.
    final box = tester.getRect(_key('slice-wave'));
    await tester.tapAt(Offset(box.left + box.width * 5.5 / 16, box.center.dy));
    await env.settle();
    final a = env.auditions.last;
    expect(a.path, _break);
    expect((a.startFrame, a.endFrame), (55125, 66150));
    expect(
      _text(tester, 'slice-playing'),
      'Playing slice 6 of 16  ·  1.25 s to 1.50 s',
    );
    expect(find.text('Play slice 6'), findsOneWidget);
    await env.tap(_key('slice-next'));
    expect(
      (env.auditions.last.startFrame, env.auditions.last.endFrame),
      (66150, 77175),
    );
    await env.tap(_key('slice-prev'));
    await env.tap(_key('slice-prev'));
    expect(env.auditions.last.startFrame, 44100);
    // The playhead runs out with the slice.
    await tester.pump(const Duration(milliseconds: 300));
    await env.settle();
    expect(find.text('Play slice 5'), findsOneWidget);
    expect(env.model.editor.slicer.playing, isNull);
  });

  testWidgets('manual points: a tap adds one, each row has its start, note, '
      '▶, transpose and delete; they slice with their transposes', (
    tester,
  ) async {
    final env = await _pumpOneDrum(tester);
    await env.tap(find.text('4'));
    await env.tap(find.text('Manual points'));
    expect(
      _text(tester, 'slice-rule'),
      "Each point starts a slice, which ends at the next point. A point's "
      'transpose shifts its drum.',
    );
    expect(_key('slice-point-3'), findsOneWidget);
    expect(_text(tester, 'slice-point-start-1'), '1.00 s');
    // A tap at 3/8 of the file adds a point between 1 s and 2 s.
    final box = tester.getRect(_key('slice-wave'));
    await tester.tapAt(Offset(box.left + box.width * 3 / 8, box.center.dy));
    await env.settle();
    expect(env.model.editor.slicer.points, hasLength(5));
    expect(_text(tester, 'slice-point-start-2'), '1.50 s');
    expect(find.text('Slice into 5'), findsOneWidget);
    expect(_text(tester, 'slice-sub'), '4.00 s  ·  becomes 5 drums, C1 to E1');

    await tester.ensureVisible(_key('slice-point-up-2'));
    await env.settle();
    await env.tap(_key('slice-point-up-2'));
    await env.tap(_key('slice-point-up-2'));
    expect(_text(tester, 'slice-point-transpose-2'), '+2');
    await env.tap(_key('slice-point-down-3'));
    expect(_text(tester, 'slice-point-transpose-3'), '−1');
    await env.tap(_key('slice-point-play-2'));
    final a = env.auditions.last;
    expect((a.startFrame, a.endFrame), (66150, 88200));
    await tester.ensureVisible(_key('slice-point-remove-0'));
    await env.settle();
    await env.tap(_key('slice-point-remove-0'));
    expect(env.model.editor.slicer.points, hasLength(4));

    // Back up to the header.
    await tester.drag(_key('slice-view'), const Offset(0, 2000));
    await env.settle();
    await env.tap(_key('slice-go'));
    final slice = env.sent(pb.ToEngine_Kind.sliceSample).single.sliceSample;
    expect(slice.count, 0);
    expect(
      [for (final p in slice.points) (p.start, p.transpose)],
      [(44100, 0), (66150, 2), (88200, -1), (132300, 0)],
    );
    expect(env.model.editor.drumCount, 4);
  });

  testWidgets('on a Kit with more than one drum, Slice… explains the '
      'one-drum rule; Back goes back', (tester) async {
    final env = await pumpEditor(
      tester,
      capabilities: _capabilities,
      open: 'KITS/000 TR-808.XML',
    );
    env.model.editor.selectModule('Oscillator 1');
    await env.settle();
    await env.tap(_key('sample-slice-1'));
    expect(_key('slice-refused'), findsOneWidget);
    expect(find.text('Slicing needs a Kit with one drum'), findsOneWidget);
    expect(
      _text(tester, 'slice-refused-why'),
      "The slicer turns a Kit's only drum into one drum per slice, as the "
      "Deluge's does. This Kit has 10 drums.",
    );
    expect(_key('slice-go'), findsNothing);
    await env.tap(_key('slice-back'));
    expect(_key('slice-refused'), findsNothing);
    expect(_key('sample-panel-1'), findsOneWidget);
    expect(env.sent(pb.ToEngine_Kind.sliceSample), isEmpty);
  });

  testWidgets('fits 800 wide beside the drum column', (tester) async {
    final env = await _pumpOneDrum(tester, size: const Size(800, 1280));
    expect(_key('slice-view'), findsOneWidget);
    await env.tap(find.text('Manual points'));
    expect(_key('slice-point-0'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
