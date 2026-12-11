import 'package:deluge_engine_gui/catalogue/cables.dart';
import 'package:deluge_engine_gui/catalogue/catalogue.g.dart';
import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:deluge_engine_gui/editor/editor.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:fixnum/fixnum.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'editor_helper.dart';

/// The pad grid view (spec-v2 §11.6): the Deluge's 16 × 8 shortcut grid
/// from the catalogue's `pad` data, over the same detail pane.

const _nightBass = 'SYNTHS/Night Bass 2.XML';

Finder _key(String k) => find.byKey(ValueKey(k));

String _note(WidgetTester tester) =>
    tester.widget<Text>(_key('pad-note')).data ?? '';

/// The editor on Night Bass 2 in the pad view.
Future<EditorEnv> _pads(
  WidgetTester tester, {
  Size size = const Size(1440, 900),
}) async {
  final env = await pumpEditor(tester, size: size, open: _nightBass);
  await env.tap(find.text('Pads'));
  return env;
}

void main() {
  group('pad places', () {
    test('a pad holds the Setting the firmware puts there', () {
      expect(padSettingAt(8, 7, 1)?.name, 'defaultParams.lpfFrequency');
      expect(padSettingAt(8, 3, 2)?.name, 'defaultParams.envelope3.attack');
      expect(padSettingAt(7, 1, 2)?.name, 'maxVoices');
      // Transpose and Cents share one item: the pad edits the transpose.
      expect(padSettingAt(2, 1, 1)?.name, 'osc1.transpose');
      expect(padSettingAt(4, 6, 1), isNull);
      // Only some pads have a second layer; the others show their first.
      expect(padSettingAt(8, 7, 2), isNull);
    });

    test('the two mod-source columns hold the sources at their places', () {
      expect(padSourceAt(14, 5, 1), 'lfo1');
      expect(padSourceAt(14, 5, 2), 'lfo3');
      expect(padSourceAt(15, 6, 2), 'envelope4');
      expect(padSourceAt(15, 1, 1), 'velocity');
      expect(padSourceAt(14, 0, 1), isNull);
    });

    test('second layers', () {
      expect(hasSecondLayer(8, 0), isTrue);
      expect(hasSecondLayer(7, 5), isTrue);
      expect(hasSecondLayer(8, 7), isFalse);
      expect(sourceHasSecondLayer(14, 6), isTrue);
      expect(sourceHasSecondLayer(15, 1), isFalse);
    });

    test('no two Settings share a pad but a transpose and its cents (a pin '
        'move that adds one fails here)', () {
      final at = <String, List<String>>{};
      for (final s in catalogueSettings) {
        final p = s.pad;
        if (p == null) continue;
        at.putIfAbsent('${p.x},${p.y},${p.layer}', () => []).add(s.name);
      }
      for (final names in at.values) {
        if (names.length == 1) continue;
        expect(names, hasLength(2), reason: '$names');
        expect(names.map((n) => settingNamed(n)!.display).toSet(), {
          'semitones',
          'cents',
        }, reason: '$names');
      }
      for (final s in patchSources) {
        final p = s.pad!;
        expect(p.x, inInclusiveRange(14, 15), reason: s.name);
      }
    });

    test('the action pads sit where no Setting does', () {
      for (final (x, y) in const [
        (0, 4),
        (1, 4),
        (0, 5),
        (1, 5),
        (11, 4),
        (11, 5),
        (10, 5),
      ]) {
        expect(padActionAt(x, y), isNotNull, reason: '$x,$y');
        expect(padSettingAt(x, y, 1), isNull, reason: '$x,$y');
      }
    });

    test('every pad has a short label', () {
      for (final s in catalogueSettings) {
        if (s.pad == null) continue;
        final label = padLabel(s);
        expect(label, isNotEmpty, reason: s.name);
        expect(label.length, lessThanOrEqualTo(8), reason: '${s.name}: $label');
      }
    });
  });

  group('selection', () {
    testWidgets('selecting a Setting opens its module; another module or '
        'another sound clears it', (tester) async {
      final env = await pumpEditor(tester, open: _nightBass);
      final e = env.model.editor;
      e.selectSetting('defaultParams.envelope2.decay', module: 'Envelope 2');
      expect(e.module, 'Envelope 2');
      expect(e.selected, 'defaultParams.envelope2.decay');
      e.selectModule('Envelope 2');
      expect(e.selected, 'defaultParams.envelope2.decay');
      e.selectModule('Filters');
      expect(e.selected, isNull);
      e.selectSetting('defaultParams.lpfFrequency', module: 'Filters');
      await env.open(_nightBass);
      expect(e.selected, isNull);
    });
  });

  group('the pad view', () {
    testWidgets('Modules | Pads switches the view', (tester) async {
      final env = await pumpEditor(tester, open: _nightBass);
      expect(_key('pad-8-7'), findsNothing);
      await env.tap(find.text('Pads'));
      expect(_key('pad-8-7'), findsOneWidget);
      expect(_key('editor-module-Filters'), findsNothing);
      await env.tap(find.text('Modules'));
      expect(_key('pad-8-7'), findsNothing);
      expect(_key('editor-module-Filters'), findsOneWidget);
    });

    testWidgets('a pad selects its Setting in the detail pane', (tester) async {
      final env = await _pads(tester);
      final e = env.model.editor;
      await env.tap(_key('pad-9-2'));
      expect(e.selected, 'defaultParams.envelope2.decay');
      expect(e.module, 'Envelope 2');
      // The same detail pane: the Setting's row is selected, its bar shows.
      expect(_key('bar-defaultParams.envelope2.decay'), findsOneWidget);
      // The bar edits it, as in the module view.
      final before = e.value('defaultParams.envelope2.decay')!.number;
      await env.tap(
        find.descendant(
          of: _key('bar-defaultParams.envelope2.decay'),
          matching: find.byTooltip('Up one'),
        ),
      );
      expect(e.value('defaultParams.envelope2.decay')!.number, isNot(before));
    });

    testWidgets('a second tap on a pad with a second layer shows it', (
      tester,
    ) async {
      final env = await _pads(tester);
      final e = env.model.editor;
      await env.tap(_key('pad-8-3'));
      expect(e.selected, 'defaultParams.envelope1.attack');
      expect(find.text('Env 1 · LPF'), findsOneWidget);
      await env.tap(_key('pad-8-3'));
      expect(e.selected, 'defaultParams.envelope3.attack');
      expect(e.module, 'Envelope 3');
      // The whole column shows its second layer, as its head says.
      expect(find.text('Env 3 · LPF'), findsOneWidget);
      expect(
        tester.widget<Text>(_key('pad-label-8-0')).data,
        padLabel(settingNamed('defaultParams.envelope3.release')!),
      );
      await env.tap(_key('pad-8-3'));
      expect(e.selected, 'defaultParams.envelope1.attack');
      expect(find.text('Env 1 · LPF'), findsOneWidget);
    });

    testWidgets('a pad the sound doesn\'t use is greyed and a tap says why', (
      tester,
    ) async {
      final env = await _pads(tester);
      final e = env.model.editor;
      // Subtractive: the FM modulators are hidden.
      const name = 'defaultParams.modulator1Feedback';
      expect(e.hidden.containsKey(name), isTrue);
      expect(tester.widget<Opacity>(_key('pad-dim-4-5')).opacity, lessThan(1));
      expect(tester.widget<Opacity>(_key('pad-dim-8-7')).opacity, 1);
      await env.tap(_key('pad-4-5'));
      expect(_note(tester), contains(e.hidden[name]!));
      expect(_note(tester), contains('The Deluge greys this pad too'));
    });

    testWidgets('a pad not in the preset is greyed and says why', (
      tester,
    ) async {
      final env = await _pads(tester);
      final e = env.model.editor;
      await env.tap(_key('pad-8-7'));
      expect(tester.widget<Opacity>(_key('pad-dim-13-7')).opacity, lessThan(1));
      await env.tap(_key('pad-13-7'));
      expect(_note(tester), contains("the Song's reverb"));
      // It isn't in the editor, so the selection stays.
      expect(e.selected, 'defaultParams.lpfFrequency');
    });

    testWidgets('select a Setting, then tap a source: a cable', (tester) async {
      final env = await _pads(tester);
      final e = env.model.editor;
      const pan = 'defaultParams.pan';
      expect(e.cablesInto(pan), isEmpty);
      await env.tap(_key('pad-6-3'));
      expect(e.selected, pan);
      await env.tap(_key('pad-source-14-5'));
      final key = cableKey('lfo1', pan);
      expect(e.cableNamed(key)?.amount.toInt(), kNewCableAmount);
      // The pane opens the new cable's amount and polarity.
      expect(e.editingCable, key);
      expect(_key('cable-bar-$key'), findsOneWidget);
      // The source pad lights and shows its amount.
      expect(
        find.descendant(
          of: _key('pad-source-14-5'),
          matching: find.text(formatCableAmount(kNewCableAmount)),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a second tap on LFO 1 patches LFO 3 instead, taking back '
        'the untouched LFO 1 cable', (tester) async {
      final env = await _pads(tester);
      final e = env.model.editor;
      const pan = 'defaultParams.pan';
      await env.tap(_key('pad-6-3'));
      await env.tap(_key('pad-source-14-5'));
      expect(e.cableNamed(cableKey('lfo1', pan)), isNotNull);
      await env.tap(_key('pad-source-14-5'));
      expect(e.cableNamed(cableKey('lfo1', pan)), isNull);
      expect(e.cableNamed(cableKey('lfo3', pan)), isNotNull);
      expect(e.editingCable, cableKey('lfo3', pan));
      expect(
        find.descendant(
          of: _key('pad-source-14-5'),
          matching: find.text('LFO 3'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a source with a cable already opens it', (tester) async {
      final env = await _pads(tester);
      final e = env.model.editor;
      const freq = 'defaultParams.lpfFrequency';
      final into = e.cablesInto(freq);
      expect(into, isNotEmpty);
      final source = into.first.cable.source;
      final place = patchSources.firstWhere((s) => s.name == source).pad!;
      final before = e.cables.length;
      await env.tap(_key('pad-8-7'));
      await env.tap(_key('pad-source-${place.x}-${place.y}'));
      expect(e.cables.length, before);
      expect(e.editingCable, cableKey(source, freq));
    });

    testWidgets('a source that may not patch to the Setting says why', (
      tester,
    ) async {
      final env = await _pads(tester);
      final e = env.model.editor;
      // Nothing selected yet.
      await env.tap(_key('pad-source-14-5'));
      expect(_note(tester), contains('Select a Setting first'));
      // A choice takes no cable.
      await env.tap(_key('pad-8-5'));
      await env.tap(_key('pad-source-14-5'));
      expect(_note(tester), contains("can't take a cable"));
      expect(e.editingCable, isNull);
      // A greyed Setting takes none either, as its row has no cable button.
      final cables = e.cables.length;
      await env.tap(_key('pad-4-0'));
      expect(e.hidden.containsKey('defaultParams.modulator1Amount'), isTrue);
      await env.tap(_key('pad-source-14-5'));
      expect(_note(tester), contains('greyed'));
      expect(e.cables.length, cables);
    });

    testWidgets('under 1240 dp the source columns leave the grid', (
      tester,
    ) async {
      await _pads(tester, size: const Size(1100, 720));
      expect(_key('pad-8-7'), findsOneWidget);
      expect(_key('pad-source-14-5'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('under 900 dp the pane goes below the grid', (tester) async {
      final env = await _pads(tester, size: const Size(800, 1280));
      await env.tap(_key('pad-8-7'));
      final pad = tester.getRect(_key('pad-8-7'));
      final bar = tester.getRect(_key('bar-defaultParams.lpfFrequency'));
      expect(bar.top, greaterThan(pad.bottom));
      expect(tester.takeException(), isNull);
    });
  });

  group('review round 1', () {
    pb.PatchCable kept(String source, String destination, int amount) =>
        pb.PatchCable(
          cable: pb.Cable(source: source, destination: destination),
          amount: Int64(amount),
          polarity: 'bipolar',
        );

    testWidgets('a second tap never takes back a cable from another sound', (
      tester,
    ) async {
      final env = await _pads(tester);
      final e = env.model.editor;
      const pan = 'defaultParams.pan';
      final key = cableKey('lfo1', pan);
      await env.tap(_key('pad-6-3'));
      await env.tap(_key('pad-source-14-5'));
      expect(e.cableNamed(key), isNotNull);
      // Another sound whose file holds the same cable at +25.00.
      env.backend.editor.fileCables.add(kept('lfo1', pan, kNewCableAmount));
      await env.open(_nightBass);
      e.selectSetting(pan, module: 'Master');
      e.editCable(key);
      await env.settle();
      await env.tap(_key('pad-source-14-5'));
      expect(e.cableNamed(key), isNotNull);
      expect(e.cableNamed(cableKey('lfo3', pan)), isNotNull);
    });

    testWidgets('a third tap before the take-back was answered makes the '
        'cable again', (tester) async {
      final env = await _pads(tester);
      final e = env.model.editor;
      const pan = 'defaultParams.pan';
      final lfo1 = cableKey('lfo1', pan);
      await env.tap(_key('pad-6-3'));
      await env.tap(_key('pad-source-14-5'));
      expect(e.cableNamed(lfo1), isNotNull);
      final box = tester.widget<HoverBox>(
        find.descendant(
          of: _key('pad-source-14-5'),
          matching: find.byType(HoverBox),
        ),
      );
      // Tap 2 takes LFO 1 back and makes LFO 3; tap 3 comes before the
      // Engine answered either, while LFO 1 is still in its last reply.
      box.onTap!();
      box.onTap!();
      await env.settle();
      expect(e.editingCable, lfo1);
      expect(e.cableNamed(lfo1), isNotNull);
      expect(e.cableAmount(lfo1), isNot(0));
      expect(e.cableNamed(cableKey('lfo3', pan)), isNull);
    });

    testWidgets('a second tap never takes back a cable the user changed', (
      tester,
    ) async {
      final env = await _pads(tester);
      final e = env.model.editor;
      const pan = 'defaultParams.pan';
      final key = cableKey('lfo1', pan);
      await env.tap(_key('pad-6-3'));
      await env.tap(_key('pad-source-14-5'));
      await e.setCablePolarity(key, 'unipolar');
      await env.settle();
      expect(e.cableAmount(key), kNewCableAmount);
      await env.tap(_key('pad-source-14-5'));
      expect(e.cableNamed(key), isNotNull);
      expect(e.cableNamed(cableKey('lfo3', pan)), isNotNull);
    });

    testWidgets('a disallowed cable kept from a file opens from its pad', (
      tester,
    ) async {
      final env = await pumpEditor(tester);
      env.backend.editor.fileCables.add(
        kept('envelope2', 'defaultParams.volume', 214748000),
      );
      await env.open(_nightBass);
      await env.tap(find.text('Pads'));
      final e = env.model.editor;
      final key = cableKey('envelope2', 'defaultParams.volume');
      expect(e.cableRefusal(key), isNotNull);
      final edits = env.sent(pb.ToEngine_Kind.edit).length;
      await env.tap(_key('pad-6-0'));
      await env.tap(_key('pad-source-15-6'));
      expect(e.editingCable, key);
      expect(env.sent(pb.ToEngine_Kind.edit).length, edits);
    });

    for (final size in const [Size(1440, 900), Size(1100, 720)]) {
      testWidgets('a new cable\'s amount and polarity scroll into view at '
          '${size.width.toInt()}', (tester) async {
        final env = await _pads(tester, size: size);
        const pw = 'defaultParams.oscBPulseWidth';
        await env.tap(_key('pad-3-3'));
        if (size.width >= 1240) {
          await env.tap(_key('pad-source-14-5'));
        } else {
          // No source columns: the row's cable button, as the module view.
          await env.tap(_key('cable-button-$pw'));
          await env.tap(_key('cable-source-$pw:lfo1'));
        }
        await tester.pump(const Duration(milliseconds: 300));
        await env.settle();
        final key = cableKey('lfo1', 'defaultParams.oscBPulseWidth');
        final pane = tester.getRect(find.byType(DetailPane));
        final bar = tester.getRect(_key('cable-bar-$key'));
        expect(bar.bottom, lessThanOrEqualTo(pane.bottom));
        expect(bar.top, greaterThanOrEqualTo(pane.top));
      });
    }

    for (final size in const [
      Size(1440, 900),
      Size(1280, 800),
      Size(1100, 720),
      Size(800, 1280),
    ]) {
      testWidgets('pads keep 48 dp hit areas at '
          '${size.width.toInt()} × ${size.height.toInt()}', (tester) async {
        await _pads(tester, size: size);
        final a = tester.getRect(_key('pad-8-7'));
        final below = tester.getRect(_key('pad-8-6'));
        final right = tester.getRect(_key('pad-9-7'));
        expect(below.top - a.top, greaterThanOrEqualTo(48));
        expect(right.left - a.left, greaterThanOrEqualTo(48));
      });
    }

    testWidgets('the note clears when another sound opens or the pane '
        'selects', (tester) async {
      final env = await _pads(tester);
      final e = env.model.editor;
      await env.tap(_key('pad-4-5'));
      expect(_note(tester), contains('greyed.'));
      await env.open(_nightBass);
      expect(_note(tester), contains('pads greyed'));
      await env.tap(_key('pad-4-5'));
      e.selectSetting('defaultParams.lpfFrequency', module: 'Filters');
      await env.settle();
      expect(_note(tester), contains('pads greyed'));
    });

    testWidgets('the action pads show their legends and say what they do', (
      tester,
    ) async {
      final env = await _pads(tester);
      final e = env.model.editor;
      expect(tester.widget<Text>(_key('pad-label-0-5')).data, 'File');
      expect(tester.widget<Text>(_key('pad-label-1-4')).data, 'Rec');
      expect(tester.widget<Text>(_key('pad-label-11-4')).data, 'Arp');
      expect(tester.widget<Text>(_key('pad-label-11-5')).data, 'Name');
      final before = e.selected;
      await env.tap(_key('pad-11-4'));
      expect(_note(tester), contains('module view'));
      expect(e.selected, before);
    });

    testWidgets('the sample start pad is editable once a sample shows (E53)', (
      tester,
    ) async {
      final env = await _pads(tester);
      final e = env.model.editor;
      const start = 'osc1.zone.startSamplePos';
      expect(settingNamed(start)!.readOnly, isFalse);
      // A sample Setting shows only with a file loaded (spec-v2 §5.5).
      await e.setValue(
        'osc1.fileName',
        pb.Value(text: 'SAMPLES/Tape Kicks/Kick Tape 03.wav'),
      );
      await env.settle();
      expect(e.hidden.containsKey(start), isFalse);
      expect(tester.widget<Opacity>(_key('pad-dim-0-7')).opacity, 1);
      await env.tap(_key('pad-0-7'));
      expect(_note(tester), isNot(contains('Not editable in the app yet')));
    });

    testWidgets('a grid that scrolls sideways shows its scrollbar', (
      tester,
    ) async {
      await _pads(tester, size: const Size(1000, 720));
      final bar = tester.widget<Scrollbar>(
        find.ancestor(
          of: _key('pad-grid-scroll'),
          matching: find.byType(Scrollbar),
        ),
      );
      expect(bar.thumbVisibility, isTrue);
    });
  });

  group('review round 2', () {
    pb.PatchCable kept(String source, String destination, int amount) =>
        pb.PatchCable(
          cable: pb.Cable(source: source, destination: destination),
          amount: Int64(amount),
          polarity: 'unipolar',
        );

    testWidgets('a second tap never takes back a cable a recovery reopen '
        'brought back', (tester) async {
      final env = await _pads(tester);
      final e = env.model.editor;
      const pan = 'defaultParams.pan';
      final key = cableKey('lfo1', pan);
      final gen = e.soundGeneration;
      await env.tap(_key('pad-6-3'));
      await env.tap(_key('pad-source-14-5'));
      // The Engine fails; its reopen holds the file's cable at that key.
      env.backend.editor.fileCables.add(kept('lfo1', pan, kNewCableAmount));
      await env.backend.simulateFreeze();
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(e.isOpen, isTrue);
      expect(e.soundGeneration, gen);
      expect(e.cableNamed(key), isNotNull);
      e.selectSetting(pan, module: 'Master');
      if (e.editingCable != key) e.editCable(key);
      await env.settle();
      await env.tap(_key('pad-source-14-5'));
      expect(e.cableNamed(key), isNotNull);
    });

    testWidgets('a second tap before the Engine answered the make takes it '
        'back too', (tester) async {
      final env = await _pads(tester);
      final e = env.model.editor;
      const pan = 'defaultParams.pan';
      await env.tap(_key('pad-6-3'));
      final box = tester.widget<HoverBox>(
        find.descendant(
          of: _key('pad-source-14-5'),
          matching: find.byType(HoverBox),
        ),
      );
      box.onTap!();
      box.onTap!();
      await env.settle();
      expect(e.cableNamed(cableKey('lfo1', pan)), isNull);
      expect(e.cableNamed(cableKey('lfo3', pan)), isNotNull);
    });

    testWidgets('Send is greyed on a Synth and says why', (tester) async {
      final env = await _pads(tester);
      expect(env.model.editor.kind, isNot('kit'));
      expect(tester.widget<Opacity>(_key('pad-dim-10-5')).opacity, lessThan(1));
      await env.tap(_key('pad-10-5'));
      expect(_note(tester), contains("A Synth doesn't have it"));
    });

    for (final size in const [
      Size(1440, 900),
      Size(1280, 800),
      Size(1100, 720),
      Size(800, 1280),
    ]) {
      testWidgets('Modules | Pads stays at the top right in both views at '
          '${size.width.toInt()} × ${size.height.toInt()}', (tester) async {
        final env = await pumpEditor(tester, size: size, open: _nightBass);
        final modules = tester.getRect(_key('editor-view'));
        expect(modules.right, greaterThan(size.width - 40));
        expect(modules.height, greaterThanOrEqualTo(48));
        await env.tap(find.text('Pads'));
        final pads = tester.getRect(_key('editor-view'));
        expect(pads.right, greaterThan(size.width - 40));
        // Under 900 dp too: the list's header holds it over the pane.
        expect(pads.topRight, modules.topRight);
        // Scrolling the pane leaves it in place.
        await env.tap(find.text('Modules'));
        env.model.editor.selectModule('Oscillator 1');
        await env.settle();
        await tester.drag(find.byType(DetailPane), const Offset(0, -300));
        await env.settle();
        expect(tester.getRect(_key('editor-view')), modules);
      });

      testWidgets('the module list header gives Show hidden its width and the '
          'caption the rest at ${size.width.toInt()} × '
          '${size.height.toInt()}', (tester) async {
        await pumpEditor(tester, size: size, open: _nightBass);
        final list = tester.getRect(find.byType(ModuleList));
        final button = _key('editor-show-hidden');
        final label = tester.renderObject<RenderParagraph>(
          find.descendant(of: button, matching: find.text('Show hidden')),
        );
        expect(label.didExceedMaxLines, isFalse);
        // At the end of the row: before Modules | Pads when it is there.
        final toggle = tester.getRect(_key('editor-view'));
        if (size.width < 900) expect(list.contains(toggle.center), isTrue);
        final end = size.width < 900 ? toggle.left : list.right;
        expect(tester.getRect(button).right, closeTo(end, 16));
      });
    }
  });
}
