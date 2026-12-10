import 'package:deluge_engine_gui/backend/fake_backend.dart';
import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:deluge_engine_gui/editor/editor.dart';
import 'package:deluge_engine_gui/model/editor_model.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:fixnum/fixnum.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'editor_helper.dart';

/// G21: B's knob arcs and the drawn shapes in the detail pane (spec-v2
/// §11.3).

const _nightBass = 'SYNTHS/Night Bass 2.XML';
const _res = 'defaultParams.lpfResonance';

Finder _key(String k) => find.byKey(ValueKey(k));

Future<EditorEnv> _filters(WidgetTester tester) async {
  final env = await pumpEditor(tester, open: _nightBass);
  env.model.editor.selectModule('Filters');
  await env.settle();
  return env;
}

int _shown(EditorEnv env, String name) => shownNumber(
  settingNamed(name)!,
  env.model.editor.value(name)!.number.toInt(),
);

List<pb.Edit> _edits(EditorEnv env, {required bool drag}) => [
  for (final m in env.sent(pb.ToEngine_Kind.edit))
    if (m.edit.drag == drag) m.edit,
];

/// Counts the drag calls a row makes.
class _SpyEditor extends EditorModel {
  _SpyEditor() : super(backend: FakeBackend(stepDelay: Duration.zero));

  int drags = 0;
  int ends = 0;

  @override
  void dragValue(String name, pb.Value v) => drags++;

  @override
  void endDrag() => ends++;
}

/// [_res]'s row alone, shown while [show] says so.
Widget _row(_SpyEditor e, ValueNotifier<bool> show) => MaterialApp(
  theme: buildAppTheme(),
  home: Scaffold(
    body: ValueListenableBuilder<bool>(
      valueListenable: show,
      builder: (_, on, _) => on
          ? SettingRow(editor: e, setting: settingNamed(_res)!)
          : const SizedBox(),
    ),
  ),
);

void main() {
  group('knobs', () {
    testWidgets('a continuous Setting is a knob and its value, no bar', (
      tester,
    ) async {
      await _filters(tester);
      expect(_key('knob-$_res'), findsOneWidget);
      expect(
        find.descendant(of: _key('setting-$_res'), matching: find.text('22')),
        findsOneWidget,
      );
      expect(_key('bar-$_res'), findsNothing);
      expect(tester.widget<KnobArc>(_key('knob-$_res')).fraction, 22 / 50);
    });

    testWidgets('a tap selects it and shows the bar with − and +', (
      tester,
    ) async {
      final env = await _filters(tester);
      await env.tap(_key('knob-$_res'));
      expect(_key('bar-$_res'), findsOneWidget);
      expect(tester.widget<KnobArc>(_key('knob-$_res')).selected, isTrue);
      // A tap only selects: nothing is sent.
      expect(env.sent(pb.ToEngine_Kind.edit), isEmpty);

      // Selecting another knob moves the bar.
      const freq = 'defaultParams.lpfFrequency';
      await env.tap(_key('knob-$freq'));
      expect(_key('bar-$freq'), findsOneWidget);
      expect(_key('bar-$_res'), findsNothing);
    });

    testWidgets('another module or another sound clears the selection', (
      tester,
    ) async {
      final env = await _filters(tester);
      final e = env.model.editor;
      await env.tap(_key('knob-$_res'));
      expect(_key('bar-$_res'), findsOneWidget);
      e.selectModule('Mixer');
      await env.settle();
      e.selectModule('Filters');
      await env.settle();
      expect(_key('knob-$_res'), findsOneWidget);
      expect(_key('bar-$_res'), findsNothing);

      await env.tap(_key('knob-$_res'));
      await env.open(_nightBass);
      e.selectModule('Filters');
      await env.settle();
      expect(_key('knob-$_res'), findsOneWidget);
      expect(_key('bar-$_res'), findsNothing);
    });

    testWidgets('a tap on the value selects it too', (tester) async {
      final env = await _filters(tester);
      await env.tap(_key('knob-value-$_res'));
      expect(_key('bar-$_res'), findsOneWidget);
    });

    testWidgets('− and + step the selected knob by one', (tester) async {
      final env = await _filters(tester);
      await env.tap(_key('knob-$_res'));
      Finder button(String tip) =>
          find.descendant(of: _key('bar-$_res'), matching: find.byTooltip(tip));
      await env.tap(button('Up one'));
      expect(_shown(env, _res), 23);
      await env.tap(button('Down one'));
      await env.tap(button('Down one'));
      expect(_shown(env, _res), 21);
      expect(tester.widget<KnobArc>(_key('knob-$_res')).fraction, 21 / 50);
      expect(_edits(env, drag: false), hasLength(3));
    });

    testWidgets('a tap on the bar sets the value at that point', (
      tester,
    ) async {
      final env = await _filters(tester);
      await env.tap(_key('knob-$_res'));
      final track = find.descendant(
        of: _key('bar-$_res'),
        matching: find.byWidgetPredicate(
          (w) => w is GestureDetector && w.onTapUp != null,
        ),
      );
      final rect = tester.getRect(track);
      await env.tap(track);
      expect(_shown(env, _res), 25);
      await tester.tapAt(Offset(rect.left + rect.width * 0.8, rect.center.dy));
      await env.settle();
      expect(_shown(env, _res), 40);
      expect(_edits(env, drag: false), hasLength(2));
    });

    testWidgets('dragging a knob up raises it, as drag edits', (tester) async {
      final env = await _filters(tester);
      final knob = _key('knob-$_res');
      final gesture = await tester.startGesture(tester.getCenter(knob));
      for (var i = 0; i < 6; i++) {
        await gesture.moveBy(const Offset(0, -10));
        await tester.pump(const Duration(milliseconds: 20));
      }
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 100));
      await env.settle();
      // 60 dp up is more than a few steps, below the top.
      final shown = _shown(env, _res);
      expect(shown, greaterThan(30));
      expect(shown, lessThan(50));
      expect(_edits(env, drag: true), isNotEmpty);
      expect(_edits(env, drag: false), isEmpty);
      // A drag selects the knob as well.
      expect(_key('bar-$_res'), findsOneWidget);
    });

    testWidgets('a knob removed mid-drag ends the drag', (tester) async {
      // G23: an open drag blocks undo, so a knob that leaves the tree
      // mid-drag (another module, a layout switch, the Setting hidden) must
      // end it.
      final e = _SpyEditor();
      addTearDown(e.dispose);
      final show = ValueNotifier(true);
      addTearDown(show.dispose);
      await tester.pumpWidget(_row(e, show));
      final gesture = await tester.startGesture(
        tester.getCenter(_key('knob-$_res')),
      );
      for (var i = 0; i < 4; i++) {
        await gesture.moveBy(const Offset(0, -10));
        await tester.pump();
      }
      expect(e.drags, greaterThan(0));
      expect(e.ends, 0);
      show.value = false;
      await tester.pump();
      await tester.pump();
      expect(e.ends, 1);
      await gesture.up();
      await tester.pump();
      expect(e.ends, 1);
    });

    testWidgets('a finished drag ends once, not again on removal', (
      tester,
    ) async {
      final e = _SpyEditor();
      addTearDown(e.dispose);
      final show = ValueNotifier(true);
      addTearDown(show.dispose);
      await tester.pumpWidget(_row(e, show));
      await tester.drag(_key('knob-$_res'), const Offset(0, -40));
      await tester.pump();
      expect(e.ends, 1);
      show.value = false;
      await tester.pump();
      await tester.pump();
      expect(e.ends, 1);
    });

    testWidgets('a greyed Setting\'s knob ignores taps', (tester) async {
      final env = await _filters(tester);
      await env.tap(_key('choice-lpfMode:Off'));
      await env.tap(_key('editor-show-hidden'));
      await tester.tap(_key('knob-$_res'), warnIfMissed: false);
      await env.settle();
      expect(_key('bar-$_res'), findsNothing);
    });

    testWidgets('a knob is touch-sized', (tester) async {
      await _filters(tester);
      final s = tester.getSize(_key('knob-tap-$_res'));
      expect(s.height, greaterThanOrEqualTo(48));
      expect(s.width, greaterThanOrEqualTo(48));
    });

    testWidgets('a knob shows a dot per cable into it', (tester) async {
      await _filters(tester);
      final freq = tester.widget<KnobArc>(
        _key('knob-defaultParams.lpfFrequency'),
      );
      expect(freq.cables, hasLength(2));
      expect(tester.widget<KnobArc>(_key('knob-$_res')).cables, isEmpty);
    });
  });

  group('drawn shapes', () {
    testWidgets('an envelope module draws its envelope', (tester) async {
      final env = await pumpEditor(tester, open: _nightBass);
      env.model.editor.selectModule('Envelope 2');
      await env.settle();
      expect(_key('shape-envelope'), findsOneWidget);
      expect(_key('shape-lfo'), findsNothing);
    });

    testWidgets('an LFO module draws its shape and says its rate', (
      tester,
    ) async {
      final env = await pumpEditor(tester, open: _nightBass);
      env.model.editor.selectModule('LFO 1');
      await env.settle();
      expect(_key('shape-lfo'), findsOneWidget);
      final shape = tester.widget<LfoShape>(_key('shape-lfo'));
      final e = env.model.editor;
      expect(shape.type, e.value('lfo1.type')!.text);
      expect(
        tester.widget<Text>(_key('shape-caption')).data,
        'Sine  ·  Rate 25',
      );
      // A new shape redraws.
      await env.tap(_key('choice-lfo1.type:square'));
      expect(tester.widget<LfoShape>(_key('shape-lfo')).type, 'square');
      // A synced LFO says its sync, not its rate (which it doesn't use).
      await e.setValue('lfo1.sync', pb.Value(text: '0:7'));
      await env.settle();
      expect(
        tester.widget<Text>(_key('shape-caption')).data,
        'Square  ·  synced to 16th',
      );
      // A sync level of 0 is off, whatever its type (the fake offers no
      // such option, so the Engine's reply says it).
      env.backend.emitEvent(
        pb.FromEngine(
          soundChanged: pb.SoundChanged(
            seq: Int64(99),
            changes: [
              pb.SettingChange(
                name: 'lfo1.sync',
                oldValue: pb.Value(text: '0:7'),
                newValue: pb.Value(text: '10:0'),
              ),
            ],
          ),
        ),
      );
      await env.settle();
      expect(
        tester.widget<Text>(_key('shape-caption')).data,
        'Square  ·  Rate 25',
      );
    });

    testWidgets('the filters draw their response', (tester) async {
      await _filters(tester);
      expect(_key('shape-filter'), findsOneWidget);
    });

    testWidgets('other modules draw nothing', (tester) async {
      final env = await pumpEditor(tester, open: _nightBass);
      env.model.editor.selectModule('Mixer');
      await env.settle();
      expect(_key('shape-envelope'), findsNothing);
      expect(_key('shape-lfo'), findsNothing);
      expect(_key('shape-filter'), findsNothing);
    });
  });

  group('shape maths', () {
    test('the envelope: attack rises, sustain holds, release falls', () {
      final p = envelopePoints(
        attack: 0.5,
        decay: 0.5,
        sustain: 0.6,
        release: 0.5,
      );
      expect(p.first, const Offset(0, 0));
      expect(p[1].dy, 1);
      expect(p[2].dy, closeTo(0.6, 1e-9));
      expect(p[3].dy, closeTo(0.6, 1e-9));
      expect(p.last.dy, 0);
      for (var i = 1; i < p.length; i++) {
        expect(p[i].dx, greaterThanOrEqualTo(p[i - 1].dx));
      }
      expect(p.last.dx, lessThanOrEqualTo(1));
      // A zero attack goes straight up.
      final sharp = envelopePoints(
        attack: 0,
        decay: 0.5,
        sustain: 1,
        release: 0,
      );
      expect(sharp[1].dx, 0);
    });

    test('the LFO shapes stay in -1..1 and have their period', () {
      for (final type in const [
        'sine',
        'triangle',
        'square',
        'saw',
        'sah',
        'rwalk',
        'warbler',
      ]) {
        for (var i = 0; i <= 200; i++) {
          final y = lfoSample(type, i / 50);
          expect(y, inInclusiveRange(-1, 1), reason: '$type at ${i / 50}');
        }
      }
      expect(lfoSample('sine', 0.25), closeTo(1, 1e-9));
      expect(lfoSample('square', 0.25), 1);
      expect(lfoSample('square', 0.75), -1);
      expect(lfoSample('triangle', 0.25), closeTo(1, 1e-9));
      expect(lfoSample('sine', 1.25), closeTo(lfoSample('sine', 0.25), 1e-9));
      // S&H holds within a step.
      expect(lfoSample('sah', 0.01), lfoSample('sah', 0.2));
    });

    test('a sync is its level; 0 is off', () {
      expect(lfoSyncLevel('0:0'), 0);
      expect(lfoSyncLevel('10:0'), 0);
      expect(lfoSyncLevel('0:7'), 7);
      expect(lfoSyncLevel('19:4'), 4);
      expect(lfoSyncLevel(''), 0);
      expect(lfoSyncLevel('junk'), 0);
      // A shorter note draws more cycles.
      expect(lfoSyncCycles(1), lessThan(lfoSyncCycles(5)));
      expect(lfoSyncCycles(5), lessThan(lfoSyncCycles(9)));
    });

    test('more rate draws more cycles', () {
      expect(lfoCycles(0), lessThan(lfoCycles(0.5)));
      expect(lfoCycles(0.5), lessThan(lfoCycles(1)));
      expect(lfoCycles(0), greaterThan(0));
    });

    test('the filter response: a low pass passes lows and cuts highs', () {
      const lp = FilterState(mode: '24dB', cutoff: 0.5, resonance: 0);
      const off = FilterState(mode: 'Off', cutoff: 0.5, resonance: 0);
      double db(double u, {FilterState? hpf, String route = 'H2L'}) =>
          filterDb(u, lpf: lp, hpf: hpf ?? off, route: route);
      expect(db(0.1), closeTo(0, 1));
      expect(db(0.9), lessThan(-24));
      // Resonance peaks near the cutoff.
      const res = FilterState(mode: '24dB', cutoff: 0.5, resonance: 1);
      expect(
        filterDb(0.5, lpf: res, hpf: off, route: 'H2L'),
        greaterThan(db(0.5) + 6),
      );
      // Both off: flat.
      expect(filterDb(0.3, lpf: off, hpf: off, route: 'H2L'), 0);
      // A high pass in series cuts the lows too.
      const hp = FilterState(mode: 'HPLadder', cutoff: 0.3, resonance: 0);
      expect(db(0.05, hpf: hp), lessThan(-12));
      expect(db(0.4, hpf: hp), greaterThan(-6));
    });
  });
}
