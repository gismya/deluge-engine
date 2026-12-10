import 'package:deluge_engine_gui/catalogue/cables.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:fixnum/fixnum.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'editor_helper.dart';
import 'golden_helper.dart';

/// Patch cables both ways (spec-v2 §11.5): from a Setting's cable button and
/// from the Patch cables module.

const _nightBass = 'SYNTHS/Night Bass 2.XML';

Finder _key(String k) => find.byKey(ValueKey(k));

/// The cable edits sent so far.
List<pb.PatchCable> _cableEdits(EditorEnv env) => [
  for (final m in env.sent(pb.ToEngine_Kind.edit)) ...m.edit.cables,
];

/// Whether [f] sits under an [IgnorePointer] that ignores, greyed.
bool _greyed(WidgetTester tester, Finder f) => tester
    .widgetList<IgnorePointer>(
      find.ancestor(of: f, matching: find.byType(IgnorePointer)),
    )
    .any((w) => w.ignoring);

pb.PatchCable _kept(
  String source,
  String destination,
  int amount, {
  String? depthOf,
}) {
  final c = pb.PatchCable(
    cable: pb.Cable(source: source, destination: destination),
    amount: Int64(amount),
    polarity: 'bipolar',
  );
  if (depthOf != null) c.depthOf = depthOf;
  return c;
}

Future<EditorEnv> _openWith(
  WidgetTester tester,
  List<pb.PatchCable> fileCables, {
  String module = 'Patch cables',
}) async {
  final env = await pumpEditor(tester);
  env.backend.editor.fileCables.addAll(fileCables);
  await env.open(_nightBass);
  env.model.editor.selectModule(module);
  await env.settle();
  return env;
}

Future<void> _tapVisible(EditorEnv env, Finder f) async {
  await env.tester.ensureVisible(f);
  await env.settle();
  await env.tap(f);
}

void main() {
  setUpAll(loadTestFonts);

  testWidgets('a row\'s cable button offers only the sources that may patch '
      'to it; a pick makes the cable and the row edits it', (tester) async {
    final env = await pumpEditor(tester, open: _nightBass);
    env.model.editor.selectModule('Master');
    await env.settle();

    await _tapVisible(env, _key('cable-button-defaultParams.volume'));
    // Volume takes every source but the envelopes (spec-v2 §5.3).
    expect(_key('cable-source-defaultParams.volume:lfo1'), findsOneWidget);
    expect(
      _key('cable-source-defaultParams.volume:compressor'),
      findsOneWidget,
    );
    expect(_key('cable-source-defaultParams.volume:envelope1'), findsNothing);

    await _tapVisible(env, _key('cable-source-defaultParams.volume:lfo1'));
    final made = _cableEdits(env).single;
    expect(made.cable.source, 'lfo1');
    expect(made.cable.destination, 'defaultParams.volume');
    expect(made.amount.toInt(), kNewCableAmount);
    expect(made.polarity, '');
    expect(env.sent(pb.ToEngine_Kind.edit).single.edit.drag, isFalse);
    // The row now sets the new cable's amount and polarity.
    final key = cableKey('lfo1', 'defaultParams.volume');
    expect(_key('cable-bar-$key'), findsOneWidget);
    expect(_key('cable-polarity-$key:unipolar'), findsOneWidget);
    expect(find.text('+25.00'), findsWidgets);
  });

  testWidgets('a source already patched in opens its cable, not a new one', (
    tester,
  ) async {
    final env = await pumpEditor(tester, open: _nightBass);
    env.model.editor.selectModule('Filters');
    await env.settle();
    await _tapVisible(env, _key('cable-button-defaultParams.lpfFrequency'));
    await _tapVisible(
      env,
      _key('cable-source-defaultParams.lpfFrequency:envelope2'),
    );
    expect(_cableEdits(env), isEmpty);
    expect(
      _key('cable-bar-${cableKey('envelope2', 'defaultParams.lpfFrequency')}'),
      findsOneWidget,
    );
  });

  testWidgets('New cable: a source, then a destination it can reach', (
    tester,
  ) async {
    final env = await pumpEditor(tester, open: _nightBass);
    env.model.editor.selectModule('Patch cables');
    await env.settle();
    expect(find.text('3 CABLES'), findsOneWidget);
    await _tapVisible(env, _key('new-cable'));
    await _tapVisible(env, _key('new-cable-source:envelope3'));
    // A source per voice can't reach a setting per sound.
    expect(
      _key(
        'new-cable-to:${cableKey('envelope3', 'defaultParams.reverbAmount')}',
      ),
      findsNothing,
    );
    final to = _key(
      'new-cable-to:${cableKey('envelope3', 'defaultParams.oscAPulseWidth')}',
    );
    await _tapVisible(env, to);
    final made = _cableEdits(env).single;
    expect(made.cable.source, 'envelope3');
    expect(made.cable.destination, 'defaultParams.oscAPulseWidth');
    expect(made.amount.toInt(), kNewCableAmount);
    expect(
      _key(
        'cable-row-${cableKey('envelope3', 'defaultParams.oscAPulseWidth')}',
      ),
      findsOneWidget,
    );
  });

  testWidgets('a cable\'s amount and polarity, then delete', (tester) async {
    final env = await _openWith(tester, const []);
    final key = cableKey('velocity', 'defaultParams.lpfFrequency');
    await _tapVisible(env, _key('cable-row-$key'));
    final plus = find.descendant(
      of: _key('cable-bar-$key'),
      matching: find.byIcon(Icons.add_rounded),
    );
    await _tapVisible(env, plus);
    var sent = _cableEdits(env).last;
    expect(sent.cable.source, 'velocity');
    expect(sent.polarity, '');
    expect(find.text('+12.01'), findsWidgets);

    await _tapVisible(env, _key('cable-polarity-$key:bipolar'));
    sent = _cableEdits(env).last;
    expect(sent.polarity, 'bipolar');
    expect(env.model.editor.cableNamed(key)!.polarity, 'bipolar');

    await _tapVisible(env, _key('cable-delete-$key'));
    sent = _cableEdits(env).last;
    expect(sent.amount.toInt(), 0);
    expect(env.model.editor.cableNamed(key), isNull);
    expect(_key('cable-row-$key'), findsNothing);
  });

  testWidgets('the amount bar never deletes: a step through 0 skips it', (
    tester,
  ) async {
    final env = await _openWith(tester, const []);
    final key = cableKey('velocity', 'defaultParams.lpfFrequency');
    await env.model.editor.setValue(key, pb.Value(number: Int64(214748)));
    await env.settle();
    expect(find.text('+0.01'), findsWidgets);
    await _tapVisible(env, _key('cable-row-$key'));
    final minus = find.descendant(
      of: _key('cable-bar-$key'),
      matching: find.byIcon(Icons.remove_rounded),
    );
    await _tapVisible(env, minus);
    expect(_cableEdits(env).last.amount.toInt(), isNot(0));
    expect(env.model.editor.cableNamed(key), isNotNull);
    expect(find.text('-0.01'), findsWidgets);
  });

  testWidgets('a depth cable is listed, named by the cable it controls', (
    tester,
  ) async {
    final env = await _openWith(tester, [
      _kept('lfo1', 'defaultParams.volume', 107374182, depthOf: 'velocity'),
    ]);
    final key = cableKey('lfo1', 'defaultParams.volume', 'velocity');
    expect(_key('cable-row-$key'), findsOneWidget);
    expect(
      find.descendant(
        of: _key('cable-row-$key'),
        matching: find.textContaining('Velocity → Volume'),
      ),
      findsOneWidget,
    );
    await _tapVisible(env, _key('cable-row-$key'));
    await _tapVisible(env, _key('cable-delete-$key'));
    final sent = _cableEdits(env).single;
    expect(sent.depthOf, 'velocity');
    expect(sent.amount.toInt(), 0);
  });

  testWidgets('a disallowed cable kept from a file is greyed and can only be '
      'deleted', (tester) async {
    final env = await _openWith(tester, [
      _kept('envelope2', 'defaultParams.volume', 214748000),
    ]);
    final key = cableKey('envelope2', 'defaultParams.volume');
    await _tapVisible(env, _key('cable-row-$key'));
    expect(_greyed(tester, _key('cable-bar-$key')), isTrue);
    expect(_greyed(tester, _key('cable-polarity-$key:unipolar')), isTrue);
    expect(_greyed(tester, _key('cable-delete-$key')), isFalse);
    expect(find.textContaining("doesn't allow"), findsWidgets);
    expect(find.textContaining("can't be undone"), findsOneWidget);
    // Its line greys its amount too; an allowed cable's stays bright.
    final t = AppTokens.of(tester.element(_key('cable-row-$key')));
    Color? amountColor(String k) =>
        tester.widget<Text>(_key('cable-amount-$k')).style?.color;
    expect(amountColor(key), t.text3);
    expect(amountColor(cableKey('velocity', 'defaultParams.volume')), t.text);
    await _tapVisible(env, _key('cable-delete-$key'));
    expect(_cableEdits(env).single.amount.toInt(), 0);
    expect(env.model.editor.cableNamed(key), isNull);
  });

  testWidgets('an envelope module lists what it patches to', (tester) async {
    final env = await pumpEditor(tester, open: _nightBass);
    env.model.editor.selectModule('Envelope 2');
    await env.settle();
    final key = cableKey('envelope2', 'defaultParams.lpfFrequency');
    await tester.ensureVisible(_key('cable-row-$key'));
    expect(
      find.descendant(
        of: _key('cable-row-$key'),
        matching: find.textContaining('LPF · Frequency'),
      ),
      findsOneWidget,
    );
    env.model.editor.selectModule('LFO 2');
    await env.settle();
    expect(find.textContaining('Nothing yet'), findsOneWidget);
  });

  testWidgets('the oscillator\'s Transpose row patches to its pitch', (
    tester,
  ) async {
    final env = await pumpEditor(tester, open: _nightBass);
    env.model.editor.selectModule('Oscillator 2');
    await env.settle();
    await _tapVisible(env, _key('cable-button-osc2.transpose'));
    await _tapVisible(env, _key('cable-source-osc2.transpose:lfo1'));
    final made = _cableEdits(env).single;
    expect(made.cable.destination, 'cable.oscBPitch');
  });
}
