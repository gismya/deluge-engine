import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:deluge_engine_gui/model/samples.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'editor_helper.dart';

/// The Editor's capabilities with Kits and samples (spec-v2 §13).
const _capabilities = [
  ...editorScreenCapabilities,
  Capabilities.kits,
  Capabilities.samples,
];

const _kit = 'KITS/000 TR-808.XML';
const _loose = 'SAMPLES/Tape Snares/Snare Loose.wav';

Finder _key(String k) => find.byKey(ValueKey(k));

class _Picker implements SampleFilePicker {
  String? next = '/Users/me/Downloads/Field Clap.wav';
  @override
  Future<String?> pickSample() async => next;
}

/// The Kit open on drum [drum], Oscillator 1 shown.
Future<EditorEnv> _pumpKit(
  WidgetTester tester, {
  int drum = 0,
  Size size = const Size(1440, 900),
  List<String> capabilities = _capabilities,
}) async {
  final env = await pumpEditor(
    tester,
    size: size,
    capabilities: capabilities,
    open: _kit,
  );
  env.model.editor
    ..selectDrum(drum)
    ..selectModule('Oscillator 1');
  await env.settle();
  return env;
}

extension on EditorEnv {
  List<pb.Edit> get edits => [
    for (final m in sent(pb.ToEngine_Kind.edit)) m.edit,
  ];

  /// Scrolls a browser row into view, then taps it.
  Future<void> tapRow(Finder f) async {
    await tester.ensureVisible(f);
    await settle();
    await tap(f);
  }

  /// Taps [f] and waits for a menu or dialog to open or close.
  Future<void> tapMenu(Finder f) async {
    await tester.tap(f);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await settle();
  }
}

void main() {
  testWidgets('browse and audition: Browse… opens the drum\'s folder in the '
      'editing area; crumbs go up, a folder goes in, a file plays', (
    tester,
  ) async {
    final env = await _pumpKit(tester, drum: 1);
    expect(_key('sample-panel-1'), findsOneWidget);
    await env.tap(_key('sample-browse-1'));
    expect(_key('sample-browser'), findsOneWidget);
    // The drum list and the pads stay.
    expect(_key('drum-column'), findsOneWidget);
    expect(_key('drum-1'), findsOneWidget);
    expect(find.text('Tape Snares'), findsOneWidget);
    expect(find.text('for Snare Tight  ·  Oscillator 1'), findsOneWidget);
    // Its own file is highlighted.
    expect(
      tester.widget<Text>(_key('browser-preview-name')).data,
      'Snare Tight.wav',
    );
    // Up to SAMPLES, then into Hats.
    await env.tap(_key('browser-crumb-0'));
    expect(_key('browser-folder-Hats'), findsOneWidget);
    expect(
      find.descendant(
        of: _key('browser-folder-Tape Snares'),
        matching: find.text('6 files'),
      ),
      findsOneWidget,
    );
    await env.tapRow(_key('browser-folder-Tape Snares'));
    await env.tap(_key('browser-file-Snare Loose.wav'));
    final audition = env.sent(pb.ToEngine_Kind.audition).last.audition;
    expect(audition.path, _loose);
    expect(
      tester.widget<Text>(_key('browser-preview-name')).data,
      'Snare Loose.wav',
    );
    expect(find.textContaining('mono  ·  520 ms'), findsWidgets);
    await env.tap(_key('browser-play-again'));
    expect(env.sent(pb.ToEngine_Kind.audition), hasLength(2));
    // A pad plays its drum; the browser stays, for the drum shown.
    await env.tap(_key('drum-2'));
    expect(_key('sample-browser'), findsOneWidget);
    expect(find.text('for Hat Closed  ·  Oscillator 1'), findsOneWidget);
    await env.tap(_key('browser-close'));
    expect(_key('sample-browser'), findsNothing);
    expect(_key('sample-panel-1'), findsOneWidget);
  });

  testWidgets('assign: Use this sample sets the drum\'s file as one edit '
      'and one undo step', (tester) async {
    final env = await _pumpKit(tester, drum: 1);
    await env.tap(_key('sample-browse-1'));
    await env.tap(_key('browser-file-Snare Loose.wav'));
    await env.tap(_key('browser-use'));
    expect(_key('sample-browser'), findsNothing);
    final edit = env.edits.last;
    expect(edit.settings.single.name, 'soundSources.1.osc1.fileName');
    expect(edit.settings.single.value.text, _loose);
    expect(tester.widget<Text>(_key('sample-path-1')).data, _loose);
    // The drum takes the file's name; its row shows the sample.
    expect(
      find.descendant(of: _key('drum-1'), matching: find.text('Snare Loose')),
      findsOneWidget,
    );
    expect(env.model.editor.canUndo, isTrue);
    await env.model.editor.undo();
    await env.settle();
    expect(
      tester.widget<Text>(_key('sample-path-1')).data,
      'SAMPLES/Tape Snares/Snare Tight.wav',
    );
  });

  testWidgets('start and end are set on the waveform by taps, nudged by '
      '1 ms, and zoom asks for the range it shows', (tester) async {
    final env = await _pumpKit(tester);
    final e = env.model.editor;
    final frames = e.value('osc1.zone.endSamplePos')!.number.toInt();
    expect(frames, 44100 * 510 ~/ 1000);
    final wave = _key('sample-wave-1');
    await tester.ensureVisible(wave);
    await env.settle();
    final box = tester.getRect(wave);
    // Start: a tap a quarter of the way in.
    await tester.tapAt(Offset(box.left + box.width / 4, box.center.dy));
    await env.settle();
    final start = e.value('osc1.zone.startSamplePos')!.number.toInt();
    expect(start, closeTo(frames / 4, frames / 100));
    expect(
      env.edits.last.settings.single.name,
      'soundSources.0.osc1.zone.startSamplePos',
    );
    expect(
      tester.widget<Text>(_key('sample-marker-frame-1')).data,
      'sample $start',
    );
    // + nudges it by 1 ms (44 samples).
    await env.tap(_key('sample-nudge-up-1'));
    expect(e.value('osc1.zone.startSamplePos')!.number.toInt(), start + 44);
    // End: three quarters in.
    await env.tap(
      find.descendant(of: _key('sample-markers-1'), matching: find.text('End')),
    );
    await tester.tapAt(Offset(box.left + box.width * 3 / 4, box.center.dy));
    await env.settle();
    final end = e.value('osc1.zone.endSamplePos')!.number.toInt();
    expect(end, closeTo(frames * 3 / 4, frames / 100));
    // A tap before the start can't put the end there: it stays after it.
    await tester.tapAt(Offset(box.left + 2, box.center.dy));
    await env.settle();
    expect(
      e.value('osc1.zone.endSamplePos')!.number.toInt(),
      e.value('osc1.zone.startSamplePos')!.number.toInt() + 1,
    );
    // Each placement is its own undo step.
    await e.undo();
    await env.settle();
    expect(e.value('osc1.zone.endSamplePos')!.number.toInt(), end);
    // ×64 asks for the range around the marker; − then moves one sample.
    await env.tap(
      find.descendant(of: _key('sample-zoom-1'), matching: find.text('×64')),
    );
    final ask = env.sent(pb.ToEngine_Kind.getWaveform).last.getWaveform;
    expect(ask.hasStartFrame() && ask.hasEndFrame(), isTrue);
    expect(ask.endFrame.toInt() - ask.startFrame.toInt(), frames ~/ 64);
    expect(
      ask.startFrame.toInt() <= end && end <= ask.endFrame.toInt(),
      isTrue,
    );
    expect(find.textContaining('Zoomed ×64 around End'), findsOneWidget);
    await env.tap(_key('sample-nudge-down-1'));
    expect(e.value('osc1.zone.endSamplePos')!.number.toInt(), end - 1);
  });

  testWidgets('the loop markers show only when Repeat is Loop', (tester) async {
    final env = await _pumpKit(tester);
    final markers = _key('sample-markers-1');
    expect(
      find.descendant(of: markers, matching: find.text('Loop start')),
      findsNothing,
    );
    await env.model.editor.setValue('osc1.loopMode', numberValue(2));
    await env.settle();
    expect(
      find.descendant(of: markers, matching: find.text('Loop start')),
      findsOneWidget,
    );
    await env.tap(
      find.descendant(of: markers, matching: find.text('Loop end')),
    );
    // No loop end yet: Off, at the end.
    expect(tester.widget<Text>(_key('sample-marker-time-1')).data, 'Off');
  });

  testWidgets('Add sample imports the file and assigns it; the browser '
      'shows it in IMPORTED, tagged Added, with Done', (tester) async {
    final env = await _pumpKit(tester, drum: 4);
    final picker = _Picker();
    env.model.editor.samples.picker = picker;
    await env.tap(_key('sample-add-1'));
    await env.settle();
    expect(
      env.sent(pb.ToEngine_Kind.importSample).single.importSample.hostPath,
      picker.next,
    );
    const landed = 'SAMPLES/IMPORTED/Field Clap 2.wav';
    expect(env.edits.last.settings.single.name, 'soundSources.4.osc1.fileName');
    expect(env.edits.last.settings.single.value.text, landed);
    expect(_key('sample-browser'), findsOneWidget);
    expect(find.text('IMPORTED'), findsOneWidget);
    expect(_key('browser-added'), findsOneWidget);
    expect(
      find.descendant(
        of: _key('browser-file-Field Clap 2.wav'),
        matching: _key('browser-added'),
      ),
      findsOneWidget,
    );
    expect(_key('browser-message'), findsOneWidget);
    expect(_key('browser-use'), findsNothing);
    await env.tap(_key('browser-done'));
    expect(_key('sample-browser'), findsNothing);
    expect(tester.widget<Text>(_key('sample-path-1')).data, landed);
  });

  testWidgets('Add, from a sample: the new drum, and the browser on it', (
    tester,
  ) async {
    final env = await _pumpKit(tester, drum: 2);
    await env.tap(_key('drum-add'));
    await env.tap(_key('drum-add-sample'));
    expect(env.model.editor.drum, 3);
    expect(_key('sample-browser'), findsOneWidget);
    expect(find.text('No file chosen'), findsOneWidget);
  });

  testWidgets('New Kit from a sample: in Starting sound and on the empty '
      'screen, the browser in its own mode, Make a Kit opens it', (
    tester,
  ) async {
    final env = await pumpEditor(tester, capabilities: _capabilities);
    expect(_key('editor-new-kit'), findsOneWidget);
    await env.tap(_key('editor-new-kit'));
    expect(find.text('New Kit from a sample'), findsOneWidget);
    expect(_key('browser-add'), findsNothing);
    await env.tapRow(_key('browser-folder-Breaks'));
    await env.tap(_key('browser-file-Break Loop 02.wav'));
    await env.tap(_key('browser-make-kit'));
    final open = env.sent(pb.ToEngine_Kind.openSound).last.openSound;
    expect(open.kitFromSample, 'SAMPLES/Breaks/Break Loop 02.wav');
    final e = env.model.editor;
    expect(e.isKit, isTrue);
    expect(e.name, 'Break Loop 02 Kit');
    expect(_key('sample-browser'), findsNothing);
    expect(_key('sample-panel-1'), findsOneWidget);
    expect(_key('sample-slice-1'), findsOneWidget);

    // From Starting sound, over unsaved edits: it asks first.
    await env.tapMenu(_key('starting-sound'));
    expect(_key('new-kit-from-sample'), findsOneWidget);
    await env.tapMenu(_key('new-kit-from-sample'));
    expect(find.text('New Kit from a sample'), findsOneWidget);
    await env.tapRow(_key('browser-folder-Breaks'));
    await env.tap(_key('browser-file-Break Loop 01.wav'));
    await env.tapMenu(_key('browser-make-kit'));
    expect(
      find.text('Discard unsaved changes to Break Loop 02 Kit?'),
      findsOneWidget,
    );
    await env.tapMenu(_key('discard-cancel'));
    expect(e.name, 'Break Loop 02 Kit');
    await env.tapMenu(_key('browser-make-kit'));
    await env.tapMenu(_key('discard-ok'));
    expect(e.name, 'Break Loop 01 Kit');
  });

  testWidgets('a multisample oscillator is read-only', (tester) async {
    final env = await pumpEditor(tester, capabilities: _capabilities);
    await env.model.editor.open(
      xml:
          '<sound osc1.type="sample" osc1.sampleRanges="3" '
          'osc2.type="square"></sound>',
      name: 'Multi',
    );
    env.model.editor.selectModule('Oscillator 1');
    await env.settle();
    expect(_key('sample-multisample-1'), findsOneWidget);
    expect(
      find.text('Multisample, 3 zones: edit on the Deluge'),
      findsOneWidget,
    );
    expect(_key('sample-browse-1'), findsNothing);
    expect(_key('sample-wave-1'), findsNothing);
  });

  testWidgets('without `samples` Browse and Add sample are off and no '
      'folder is asked for', (tester) async {
    final env = await _pumpKit(
      tester,
      capabilities: [...editorScreenCapabilities, Capabilities.kits],
    );
    await env.tap(_key('sample-browse-1'));
    expect(_key('sample-browser'), findsNothing);
    expect(env.sent(pb.ToEngine_Kind.listFolder), isEmpty);
    expect(_key('editor-new-kit'), findsNothing);
  });

  testWidgets('a file whose own markers are out of order says so under '
      'its waveform', (tester) async {
    final env = await pumpEditor(tester, capabilities: _capabilities);
    final e = env.model.editor;
    await e.open(
      xml:
          '<sound osc1.type="sample" osc1.fileName="$_loose" '
          'osc1.sampleRanges="1" osc1.zone.startSamplePos="9000" '
          'osc1.zone.endSamplePos="100" osc2.type="square"></sound>',
      name: 'Odd',
      sourcePath: 'SYNTHS/Odd.XML',
    );
    e.selectModule('Oscillator 1');
    await env.settle();
    expect(
      tester.widget<Text>(_key('sample-caption-1')).data,
      "The file's markers are out of order: start, loop start, loop end, end",
    );
  });
}
