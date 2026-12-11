import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:deluge_engine_gui/editor/wavetable_panel.dart';
import 'package:deluge_engine_gui/model/dx7.dart';
import 'package:deluge_engine_gui/model/samples.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:fixnum/fixnum.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'editor_helper.dart';

/// The Editor's capabilities with Kits, samples and DX7 banks (spec-v2
/// §13).
const _capabilities = [
  ...editorScreenCapabilities,
  Capabilities.kits,
  Capabilities.samples,
  Capabilities.dx7Banks,
];

const _reed = 'SAMPLES/WAVETABLES/Reed Morph.wav';
const _bank1 = 'DX7/Hand Made 1.SYX';

Finder _key(String k) => find.byKey(ValueKey(k));

/// A Synth whose oscillator 1 is [type] (with [attrs]), Oscillator 1 shown.
Future<EditorEnv> _pumpSynth(
  WidgetTester tester,
  String type, {
  Map<String, String> attrs = const {},
  Size size = const Size(1440, 900),
  bool holdWaveforms = false,
}) async {
  final env = await pumpEditor(tester, size: size, capabilities: _capabilities);
  env.backend.holdWaveforms = holdWaveforms;
  final e = env.model.editor;
  final all = {'osc1.type': type, 'osc2.type': 'sine', ...attrs};
  await e.open(
    xml:
        '<sound ${all.entries.map((a) => '${a.key}="${a.value}"').join(' ')}>'
        '</sound>',
    name: 'Test Sound',
    sourcePath: 'SYNTHS/Test Sound.XML',
  );
  e.selectModule('Oscillator 1');
  await env.settle();
  return env;
}

extension on EditorEnv {
  List<pb.Edit> get edits => [
    for (final m in sent(pb.ToEngine_Kind.edit)) m.edit,
  ];

  List<pb.Note> get notes => [
    for (final m in sent(pb.ToEngine_Kind.note)) m.note,
  ];

  /// Scrolls [f] into view, then taps it.
  Future<void> tapShown(Finder f) async {
    await tester.ensureVisible(f);
    await settle();
    await tap(f);
  }

  String text(String key) => tester.widget<Text>(_key(key)).data!;
}

void main() {
  testWidgets('wavetable: Choose… opens the browser at SAMPLES/WAVETABLES; '
      'Use this wavetable sets the file, one edit; the cycles show with '
      'the wave index lit', (tester) async {
    final env = await _pumpSynth(tester, 'wavetable');
    final e = env.model.editor;
    final index = waveIndexName(1);
    expect(_key('wavetable-panel-1'), findsOneWidget);
    expect(env.text('wavetable-path-1'), 'No wavetable yet');
    // Without a file the transpose and the wave index hide (E54's rule).
    expect(e.hidden, contains('osc1.transpose'));
    expect(e.hidden, contains(index));

    await env.tapShown(_key('wavetable-choose-1'));
    expect(_key('sample-browser'), findsOneWidget);
    expect(find.text('Choose a wavetable'), findsOneWidget);
    expect(e.samples.browser!.folder, kWavetablesFolder);
    await env.tap(_key('browser-file-Reed Morph.wav'));
    expect(env.sent(pb.ToEngine_Kind.audition).last.audition.path, _reed);
    expect(find.text('64 cycles of 2048 samples  ·  262 KB'), findsWidgets);
    await env.tap(_key('browser-use'));

    expect(_key('sample-browser'), findsNothing);
    final edit = env.edits.last;
    expect(edit.settings.single.name, 'osc1.fileName');
    expect(edit.settings.single.value.text, _reed);
    expect(e.value('osc1.type')!.text, 'wavetable');
    expect(env.text('wavetable-path-1'), _reed);
    expect(e.hidden, isNot(contains(index)));
    expect(_key('setting-$index'), findsOneWidget);
    expect(_key('wavetable-cycles'), findsOneWidget);

    // Wave index 18 of 50: cycle 24 of 64, its one cycle asked for.
    final s = settingNamed(index)!;
    await e.setValue(index, numberValue(storedNumber(s, 18)));
    await env.settle();
    expect(
      env.text('wavetable-caption-1'),
      startsWith('Wave index 18: cycle 24 of 64.'),
    );
    final ranges = [
      for (final m in env.sent(pb.ToEngine_Kind.getWaveform))
        if (m.getWaveform.path == _reed && m.getWaveform.hasStartFrame())
          (m.getWaveform.startFrame.toInt(), m.getWaveform.endFrame.toInt()),
    ];
    expect(ranges, contains((23 * 2048, 24 * 2048)));

    // One undo step takes the file back out.
    await e.undo();
    await env.settle();
    await e.undo();
    await env.settle();
    expect(env.text('wavetable-path-1'), 'No wavetable yet');
    expect(e.value('osc1.type')!.text, 'wavetable');
  });

  testWidgets('wavetable: a file that isn\'t a wavetable is refused and '
      'the status says why', (tester) async {
    final env = await _pumpSynth(tester, 'wavetable');
    final e = env.model.editor;
    await env.tapShown(_key('wavetable-choose-1'));
    e.samples
      ..goTo('SAMPLES/Hats')
      ..highlight('SAMPLES/Hats/Hat Closed Tin.wav');
    await env.settle();
    await env.tap(_key('browser-use'));
    expect(e.value('osc1.fileName')?.text ?? '', '');
    expect(env.model.statusMessage, contains("isn't a wavetable"));
    expect(e.canUndo, isFalse);
  });

  testWidgets('DX7: Load from a bank… lists the DX7 folder\'s banks and a '
      'bank\'s 32 voices; a tap loads one (LoadDx7Patch, one undo step) '
      'and plays C3', (tester) async {
    final env = await _pumpSynth(tester, 'dx7');
    final e = env.model.editor;
    expect(_key('dx7-panel'), findsOneWidget);
    await env.tapShown(_key('dx7-load'));
    expect(_key('dx7-bank-view'), findsOneWidget);
    expect(_key('dx7-bank-Hand Made 1.SYX'), findsOneWidget);
    expect(_key('dx7-bank-Odd Bells.SYX'), findsOneWidget);
    expect(
      [
        for (final m in env.sent(pb.ToEngine_Kind.listDx7Bank))
          m.listDx7Bank.path,
      ],
      [_bank1],
    );
    for (var i = 0; i < 32; i++) {
      expect(_key('dx7-voice-$i'), findsOneWidget, reason: 'voice $i');
    }
    expect(find.text('WARM HORN'), findsOneWidget);
    expect(find.text('FELT KEYS'), findsOneWidget);

    await env.tap(_key('dx7-voice-30'));
    final load = env.sent(pb.ToEngine_Kind.loadDx7Patch).single.loadDx7Patch;
    expect(load.osc, 1);
    expect(load.path, _bank1);
    expect(load.index, 30);
    expect(load.hasDrum(), isFalse);
    expect(load.seq.toInt(), e.editSeq);
    expect(e.value('$kDx7Patch.name')!.text.trimRight(), 'FELT KEYS');
    expect(e.canUndo, isTrue);
    expect(env.notes.last.note, kDx7TryNote);
    expect(env.notes.last.on, isTrue);
    expect(env.model.statusMessage, contains('FELT KEYS'));
    // The note stops by itself.
    await tester.pump(kDx7TryLength);
    await env.settle();
    expect(env.notes.last.on, isFalse);

    // Another bank lists its own voices.
    await env.tap(_key('dx7-bank-Hand Made 2.SYX'));
    expect(find.text('COPPER EP'), findsOneWidget);
    await env.tap(_key('dx7-done'));
    expect(_key('dx7-bank-view'), findsNothing);
    expect(env.text('dx7-name'), 'FELT KEYS');
    expect(env.text('dx7-source'), '$_bank1  ·  voice 31 of 32');

    // The undo puts the voice back; the bank no longer names it.
    await e.undo();
    await env.settle();
    expect(e.value('$kDx7Patch.name')!.text.trimRight(), isNot('FELT KEYS'));
    expect(env.text('dx7-source'), 'The voice the sound holds');
  });

  testWidgets('DX7: an operator tile shows its envelope and settings; a '
      'DX7 Setting is edited by name', (tester) async {
    final env = await _pumpSynth(tester, 'dx7');
    final e = env.model.editor;
    expect(e.dx7.op, 1);
    await env.tapShown(_key('dx7-op-3'));
    expect(e.dx7.op, 3);
    expect(
      find.descendant(
        of: _key('dx7-envelope-title'),
        matching: find.text('OPERATOR 3  ·  ENVELOPE'),
      ),
      findsOneWidget,
    );
    const level = '$kDx7Patch.op3.outputLevel';
    expect(_key('setting-$level'), findsOneWidget);
    expect(_key('setting-$kDx7Patch.op1.outputLevel'), findsNothing);
    expect(find.text('Output level'), findsOneWidget);
    final before = e.value(level)!.number.toInt();
    e.selectSetting(level);
    await env.settle();
    final plus = find.descendant(
      of: _key('bar-$level'),
      matching: find.byIcon(Icons.add_rounded),
    );
    await env.tapShown(plus);
    final edit = env.edits.last;
    expect(edit.settings.single.name, level);
    expect(edit.settings.single.value.number.toInt(), before + 1);
    expect(e.value(level)!.number.toInt(), before + 1);
  });

  testWidgets('DX7 in a Kit: the load names the drum and plays the drum\'s '
      'note', (tester) async {
    final env = await pumpEditor(
      tester,
      capabilities: _capabilities,
      open: 'KITS/000 TR-808.XML',
    );
    final e = env.model.editor;
    e
      ..selectDrum(1)
      ..selectModule('Oscillator 1');
    await e.setValue('osc1.type', pb.Value(text: 'dx7'));
    await env.settle();
    expect(_key('dx7-panel'), findsOneWidget);
    await env.tapShown(_key('dx7-load'));
    // The drum column stays beside the picker.
    expect(_key('drum-column'), findsOneWidget);
    await env.tap(_key('dx7-voice-2'));
    final load = env.sent(pb.ToEngine_Kind.loadDx7Patch).single.loadDx7Patch;
    expect(load.drum, 1);
    expect(e.value('$kDx7Patch.name')!.text.trimRight(), 'WOOD BELL');
    expect(env.notes.last.note, 36 + 1);
    await tester.pump(kDx7TryLength);
    await env.settle();
    // Kit FX closes the picker.
    e.selectDrum(-1);
    await env.settle();
    expect(_key('dx7-bank-view'), findsNothing);
  });

  testWidgets('DX7: a refused load says why and makes no undo step', (
    tester,
  ) async {
    final env = await _pumpSynth(tester, 'analogSaw');
    final e = env.model.editor;
    await e.dx7.load(_bank1, 0);
    await env.settle();
    expect(env.model.statusMessage, contains("Couldn't load the voice"));
    expect(e.canUndo, isFalse);
    // Edits go on.
    await e.setValue('osc2.transpose', numberValue(3));
    await env.settle();
    expect(e.value('osc2.transpose')!.number.toInt(), 3);
  });

  testWidgets('sample panel: a file of no frames shows "No waveform" at '
      'every zoom', (tester) async {
    final env = await _pumpSynth(
      tester,
      'sample',
      attrs: const {
        'osc1.fileName': 'SAMPLES/Hats/Hat Closed Tin.wav',
        'osc1.sampleRanges': '1',
      },
      holdWaveforms: true,
    );
    final e = env.model.editor;
    // The Engine says the file has no frames.
    e.handleEvent(
      pb.FromEngine(
        waveform: pb.Waveform(
          path: 'SAMPLES/Hats/Hat Closed Tin.wav',
          frames: Int64.ZERO,
          sampleRate: 44100,
        ),
      ),
    );
    for (final zoom in [1, 8, 64]) {
      e.samples.setZoom(zoom);
      await env.settle();
      expect(tester.takeException(), isNull);
      expect(_key('sample-no-wave-1'), findsOneWidget);
    }
  });
}
