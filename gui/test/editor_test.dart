import 'dart:async';

import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/catalogue/catalogue.g.dart';
import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:deluge_engine_gui/editor/editor.dart';
import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:deluge_engine_gui/shell/chrome.dart';
import 'package:deluge_engine_gui/setup/setup.dart';
import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:fixnum/fixnum.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'editor_helper.dart';
import 'golden_helper.dart';
import 'send_helper.dart';

const _nightBass = 'SYNTHS/Night Bass 2.XML';

Finder _key(String k) => find.byKey(ValueKey(k));

/// The text of the value bar of Setting [name].
String _barText(WidgetTester tester, String name) =>
    tester.widget<ValueBar>(find.byKey(ValueKey('bar-$name'))).text;

/// Whether [f] sits under an [IgnorePointer] that ignores, greyed.
bool _greyed(WidgetTester tester, Finder f) => tester
    .widgetList<IgnorePointer>(
      find.ancestor(of: f, matching: find.byType(IgnorePointer)),
    )
    .any((w) => w.ignoring);

void main() {
  // The real fonts: the preset bar and the rows are laid out for Inter (G8).
  setUpAll(loadTestFonts);

  testWidgets('the Editor tab shows only when the Backend offers the editor', (
    tester,
  ) async {
    await pumpEditor(
      tester,
      capabilities: const [Capabilities.setups, Capabilities.pieces],
    );
    expect(
      find.descendant(of: find.byType(TopBar), matching: find.text('Editor')),
      findsNothing,
    );
    expect(find.text("This Backend doesn't offer the editor."), findsOneWidget);
  });

  testWidgets('with no sound open: Open, which opens the picker, and '
      'Starting sound', (tester) async {
    final env = await pumpEditor(tester);
    expect(
      find.descendant(of: find.byType(TopBar), matching: find.text('Editor')),
      findsOneWidget,
    );
    expect(find.text('No sound open'), findsOneWidget);
    expect(find.text('Starting sound'), findsOneWidget);
    await env.tap(_key('editor-open'));
    expect(_key('editor-picker'), findsOneWidget);
    const first = 'SYNTHS/000 Rich Saw Bass.XML';
    await env.tap(_key('preset-row-$first'));
    final open = env.sent(pb.ToEngine_Kind.openSound).single.openSound;
    expect(open.path, first);
    expect(open.sourcePath, first);
    expect(_key('editor-picker'), findsNothing);
    expect(find.text('000 Rich Saw Bass'), findsWidgets);
    expect(find.text(first), findsOneWidget);
    expect(_key('editor-saved'), findsOneWidget);
  });

  testWidgets('an edit sends Edit and shows the SoundChanged values', (
    tester,
  ) async {
    final env = await pumpEditor(tester, open: _nightBass);
    env.model.editor.selectModule('Filters');
    await env.settle();
    await env.tap(_key('knob-defaultParams.lpfResonance'));
    expect(_barText(tester, 'defaultParams.lpfResonance'), '22');

    final plus = find.descendant(
      of: _key('bar-defaultParams.lpfResonance'),
      matching: find.byTooltip('Up one'),
    );
    await env.tap(plus);
    final edit = env.sent(pb.ToEngine_Kind.edit).single.edit;
    expect(edit.drag, isFalse);
    expect(edit.settings.single.name, 'defaultParams.lpfResonance');
    expect(_barText(tester, 'defaultParams.lpfResonance'), '23');
    expect(_key('editor-edited'), findsOneWidget);

    // The value shown is the Engine's: a reply naming another value wins.
    final s = settingNamed('defaultParams.lpfResonance')!;
    env.backend.emitEvent(
      pb.FromEngine(
        soundChanged: pb.SoundChanged(
          seq: Int64(99),
          changes: [
            pb.SettingChange(
              name: s.name,
              oldValue: numberValue(storedNumber(s, 23)),
              newValue: numberValue(storedNumber(s, 40)),
            ),
          ],
        ),
      ),
    );
    await env.settle();
    expect(_barText(tester, 'defaultParams.lpfResonance'), '40');
  });

  testWidgets("a choice shows the Engine's options, and picking one sends it", (
    tester,
  ) async {
    final env = await pumpEditor(tester, open: _nightBass);
    env.model.editor.selectModule('Oscillator 1');
    await env.settle();
    expect(_key('choice-osc1.type:sample'), findsOneWidget);

    // Ringmod: the Engine offers Sine..Wavetable only.
    env.model.editor.selectModule('Synth mode');
    await env.settle();
    await env.tap(_key('choice-mode:ringmod'));
    final edit = env.sent(pb.ToEngine_Kind.edit).last.edit;
    expect(edit.settings.single.value.text, 'ringmod');
    env.model.editor.selectModule('Oscillator 1');
    await env.settle();
    expect(_key('choice-osc1.type:sample'), findsNothing);
    expect(_key('choice-osc1.type:wavetable'), findsOneWidget);

    // Options the Engine sends replace the list as they are.
    env.backend.emitEvent(
      pb.FromEngine(
        soundChanged: pb.SoundChanged(
          seq: Int64(50),
          options: [
            pb.SettingOptions(
              name: 'osc1.type',
              choices: [
                pb.OptionChoice(value: 'sine', label: 'Sine wave'),
                pb.OptionChoice(value: 'analogSaw', label: 'Old saw'),
              ],
            ),
          ],
        ),
      ),
    );
    await env.settle();
    expect(_key('choice-osc1.type:analogSaw'), findsOneWidget);
    expect(find.text('Old saw'), findsWidgets);
    expect(_key('choice-osc1.type:wavetable'), findsNothing);
  });

  testWidgets('hidden Settings leave their module, which ends with them and '
      'why; Show hidden brings them back greyed', (tester) async {
    final env = await pumpEditor(tester, open: _nightBass);
    env.model.editor.selectModule('Filters');
    await env.settle();
    const freq = 'setting-defaultParams.lpfFrequency';
    expect(_key(freq), findsOneWidget);

    await env.tap(_key('choice-lpfMode:Off'));
    expect(_key(freq), findsNothing);
    await env.tap(_key('editor-hidden-list'));
    expect(_key('hidden-defaultParams.lpfFrequency'), findsOneWidget);
    expect(
      find.textContaining('The filter is off', findRichText: true),
      findsWidgets,
    );

    await env.tap(_key('editor-show-hidden'));
    expect(_key(freq), findsOneWidget);
    expect(_key('setting-note-defaultParams.lpfFrequency'), findsOneWidget);
    final bar = _key('knob-defaultParams.lpfFrequency');
    expect(_greyed(tester, bar), isTrue);
    // Read-only: a tap sends nothing.
    final before = env.sent(pb.ToEngine_Kind.edit).length;
    await tester.tap(bar, warnIfMissed: false);
    await env.settle();
    expect(env.sent(pb.ToEngine_Kind.edit).length, before);
  });

  testWidgets('the hidden list starts collapsed and opens on a click, Enter '
      'or Space; one flag for every module', (tester) async {
    final env = await pumpEditor(tester, open: _nightBass);
    final e = env.model.editor;
    e.selectModule('Filters');
    await env.settle();
    await env.tap(_key('choice-lpfMode:Off'));
    final header = _key('editor-hidden-list');
    final rowFreq = _key('hidden-defaultParams.lpfFrequency');
    final count = hiddenSettings(e, moduleNamed('Filters')!).length;
    expect(count, greaterThan(1));

    // Collapsed: the label and count, no rows.
    expect(header, findsOneWidget);
    expect(
      find.descendant(
        of: header,
        matching: find.text(
          'HIDDEN IN ${modeName(e).toUpperCase()}  ·  '
          '$count',
        ),
      ),
      findsOneWidget,
    );
    expect(rowFreq, findsNothing);

    // A click opens it and closes it.
    await env.tap(header);
    expect(rowFreq, findsOneWidget);
    expect(
      find.byKey(const ValueKey('hidden-defaultParams.lpfResonance')),
      findsOneWidget,
    );
    await env.tap(header);
    expect(rowFreq, findsNothing);

    // The keyboard: focusable, Enter and Space.
    final icon = find.descendant(of: header, matching: find.byType(Icon));
    Focus.of(tester.element(icon.first)).requestFocus();
    await env.settle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await env.settle();
    expect(rowFreq, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await env.settle();
    expect(rowFreq, findsNothing);

    // One flag: open stays open in another module, and after an edit.
    await env.tap(header);
    e.selectModule('Oscillator 1');
    await env.settle();
    // Night Bass's Osc 1 is no sample: its sample Settings are hidden.
    expect(_key('hidden-osc1.reversed'), findsOneWidget);
    e.selectModule('Filters');
    await env.settle();
    expect(rowFreq, findsOneWidget);
    await env.tap(_key('choice-lpfMode:24dB'));
    await env.tap(_key('choice-lpfMode:Off'));
    expect(rowFreq, findsOneWidget);
  });

  testWidgets('a module with nothing to show leaves the list with a reason', (
    tester,
  ) async {
    final env = await pumpEditor(tester, open: _nightBass);
    expect(_key('editor-module-FM mod 1'), findsNothing);
    expect(_key('editor-module-gone-FM mod 1'), findsOneWidget);
    await env.tap(_key('editor-show-hidden'));
    expect(_key('editor-module-FM mod 1'), findsOneWidget);
    expect(_key('editor-module-gone-FM mod 1'), findsNothing);
  });

  testWidgets('a DX7 oscillator shows its engine version, editable (E54)', (
    tester,
  ) async {
    final env = await pumpEditor(tester, open: _nightBass);
    env.model.editor.selectModule('Oscillator 1');
    await env.settle();
    await env.tap(_key('choice-osc1.type:dx7'));
    // The catalogue has no read-only row left: E53 made the markers editable,
    // E54 the DX7 voice, whose parameters G33's DX7 view shows.
    const mode = 'osc1.dx7enginemode';
    // It comes after G33's DX7 view, further down the pane.
    await tester.scrollUntilVisible(
      _key('setting-$mode'),
      400,
      scrollable: find
          .descendant(
            of: find.byType(DetailPane),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(_key('setting-$mode'), findsOneWidget);
    expect(_key('setting-note-$mode'), findsNothing);
    // The voice's parameters show only in G33's DX7 view.
    expect(_key('setting-osc1.dx7patch.algorithm'), findsOneWidget);
    expect(
      find.descendant(
        of: _key('dx7-panel'),
        matching: _key('setting-osc1.dx7patch.algorithm'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a read_only Setting is greyed: Not editable in the app yet', (
    tester,
  ) async {
    final env = await pumpEditor(tester, open: _nightBass);
    // No module row is read-only now (E54): a made-up read-only copy of a
    // real Setting.
    final real = settingNamed('defaultParams.lpfResonance')!;
    final made = CatalogueSetting(
      name: real.name,
      label: real.label,
      menuPath: real.menuPath,
      storedIn: real.storedIn,
      route: real.route,
      valueType: real.valueType,
      display: real.display,
      param: real.param,
      min: real.min,
      max: real.max,
      readOnly: true,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: SettingRow(editor: env.model.editor, setting: made),
        ),
      ),
    );
    await tester.pump();
    final note = tester.widget<Text>(_key('setting-note-${real.name}'));
    expect(note.data, 'Not editable in the app yet');
  });

  testWidgets('the discard prompt asks before closing an edited sound', (
    tester,
  ) async {
    final env = await pumpEditor(tester, open: _nightBass);
    // Not edited: no prompt.
    await env.tap(_key('editor-close'));
    expect(find.byType(AlertDialog), findsNothing);
    expect(env.model.editor.isOpen, isFalse);

    await env.open(_nightBass);
    env.model.editor.selectModule('Filters');
    await env.settle();
    await env.tap(_key('choice-hpfMode:HPLadder'));
    await tester.tap(_key('editor-close'));
    await tester.pumpAndSettle();
    expect(
      find.text('Discard unsaved changes to Night Bass 2?'),
      findsOneWidget,
    );
    await tester.tap(_key('discard-cancel'));
    await tester.pumpAndSettle();
    expect(env.model.editor.isOpen, isTrue);
    expect(env.sent(pb.ToEngine_Kind.closeSound), hasLength(1));

    await tester.tap(_key('editor-close'));
    await tester.pumpAndSettle();
    await tester.tap(_key('discard-ok'));
    await tester.pumpAndSettle();
    expect(env.model.editor.isOpen, isFalse);
    expect(env.sent(pb.ToEngine_Kind.closeSound), hasLength(2));
  });

  testWidgets('the discard prompt asks before opening another sound', (
    tester,
  ) async {
    final env = await pumpEditor(tester, open: _nightBass);
    env.model.editor.selectModule('Filters');
    await env.settle();
    await env.tap(_key('choice-hpfMode:HPLadder'));
    await env.tap(_key('editor-open-another'));
    const other = 'SYNTHS/001 Sync Bass.XML';
    await tester.tap(_key('preset-row-$other'));
    await tester.pumpAndSettle();
    expect(
      find.text('Discard unsaved changes to Night Bass 2?'),
      findsOneWidget,
    );
    await tester.tap(_key('discard-ok'));
    await tester.pumpAndSettle();
    expect(env.sent(pb.ToEngine_Kind.openSound).last.openSound.path, other);
    expect(env.model.editor.name, '001 Sync Bass');
  });

  testWidgets('the editor channel menu offers Auto and free channels only', (
    tester,
  ) async {
    final env = await pumpEditor(tester, open: _nightBass);
    expect(find.text('Auto  ·  ch 16'), findsOneWidget);
    await tester.tap(_key('editor-channel'));
    await tester.pumpAndSettle();
    expect(_key('editor-channel-0'), findsOneWidget);
    expect(_key('editor-channel-3'), findsOneWidget);
    for (final bound in editorTestBindings.keys) {
      expect(_key('editor-channel-$bound'), findsNothing);
    }
    await tester.tap(_key('editor-channel-3'));
    await tester.pumpAndSettle();
    await env.settle();
    expect(env.sent(pb.ToEngine_Kind.setSetup).last.setSetup.editorChannel, 3);
    expect(find.text('Ch 3'), findsOneWidget);
  });

  testWidgets('with all 16 channels bound the keyboard still plays the '
      'editor, on channel 0', (tester) async {
    final env = await pumpEditor(
      tester,
      open: _nightBass,
      bindings: {for (var c = 1; c <= 16; c++) c: 'SYNTHS/165 Acid Arp.XML'},
    );
    expect(find.text('Auto  ·  keyboard only'), findsOneWidget);
    final key = _key('key-48');
    final gesture = await tester.startGesture(tester.getCenter(key));
    await env.settle();
    await gesture.up();
    await env.settle();
    final notes = env.sent(pb.ToEngine_Kind.note);
    expect(notes.map((m) => m.note.channel), everyElement(0));
    expect(notes.first.note.on, isTrue);
    expect(notes.last.note.on, isFalse);
    expect(find.text('C3  vel 100'), findsOneWidget);
    expect(env.model.lastError, isNull);
  });

  testWidgets('octave buttons move the keyboard; black keys stay 48 dp wide', (
    tester,
  ) async {
    final env = await pumpEditor(tester, open: _nightBass);
    expect(_key('key-36'), findsOneWidget);
    await env.tap(_key('editor-octave-up'));
    expect(_key('key-36'), findsNothing);
    expect(_key('key-48'), findsOneWidget);
    await env.tap(_key('editor-octave-down'));
    await env.tap(_key('editor-octave-down'));
    expect(_key('key-24'), findsOneWidget);
    for (final e in find.byWidgetPredicate((w) {
      final k = w.key;
      return k is ValueKey<String> &&
          k.value.startsWith('key-') &&
          isBlackKey(int.parse(k.value.substring(4)));
    }).evaluate()) {
      expect(e.size!.width, greaterThanOrEqualTo(48));
    }
  });

  testWidgets('the keyboard has no key above note 127, however wide', (
    tester,
  ) async {
    final env = await pumpEditor(
      tester,
      size: const Size(2400, 900),
      open: _nightBass,
    );
    for (var i = 0; i < 10; i++) {
      final up = _key('editor-octave-up');
      final b = tester.widget<AppIconButton>(up);
      if (b.onTap == null) break;
      await env.tap(up);
    }
    expect(_key('key-127'), findsOneWidget);
    final notes = [
      for (final e in find.byWidgetPredicate((w) {
        final k = w.key;
        return k is ValueKey<String> && k.value.startsWith('key-');
      }).evaluate())
        int.parse((e.widget.key! as ValueKey<String>).value.substring(4)),
    ];
    expect(notes.reduce((a, b) => a > b ? a : b), 127);
  });

  testWidgets('dragging a bar sends drag edits and ends with one more', (
    tester,
  ) async {
    final env = await pumpEditor(tester, open: _nightBass);
    env.model.editor.selectModule('Filters');
    await env.settle();
    await env.tap(_key('knob-defaultParams.lpfResonance'));
    final bar = _key('bar-defaultParams.lpfResonance');
    final track = find.descendant(
      of: bar,
      matching: find.byWidgetPredicate(
        (w) => w is GestureDetector && w.onHorizontalDragUpdate != null,
      ),
    );
    final rect = tester.getRect(track);
    final gesture = await tester.startGesture(
      rect.centerLeft + const Offset(20, 0),
    );
    for (var i = 0; i < 20; i++) {
      await gesture.moveBy(const Offset(10, 0));
      await tester.pump(const Duration(milliseconds: 4));
    }
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 50));
    final drags = [
      for (final m in env.sent(pb.ToEngine_Kind.edit))
        if (m.edit.drag) m.edit,
    ];
    // 80 ms of dragging: a handful of sends, never one per move.
    expect(drags.length, inInclusiveRange(2, 8));
  });

  testWidgets('Undo and Redo take a step back and forth; disabled with none '
      '(spec-v2 §11.7)', (tester) async {
    final env = await pumpEditor(tester, open: _nightBass);
    AppIconButton button(String k) => tester.widget<AppIconButton>(_key(k));
    expect(button('editor-undo').onTap, isNull);
    expect(button('editor-redo').onTap, isNull);

    await env.model.editor.setValue('lpfMode', pb.Value(text: 'Off'));
    await env.settle();
    expect(button('editor-undo').onTap, isNotNull);

    await env.tap(_key('editor-undo'));
    expect(
      env.sent(pb.ToEngine_Kind.edit).last.edit.settings.single.value.text,
      '24dB',
    );
    expect(env.model.editor.value('lpfMode')!.text, '24dB');
    expect(button('editor-undo').onTap, isNull);
    expect(button('editor-redo').onTap, isNotNull);

    await env.tap(_key('editor-redo'));
    expect(env.model.editor.value('lpfMode')!.text, 'Off');
  });

  // G36: at 1100 × 720 and 800 × 1280 Redo sat past the bar's end, out of
  // sight in its scrolling row. v1's four sizes and the narrowest one row,
  // in the bar's widest states: Sent, a send under way, a roll under way.
  for (final size in const [
    Size(1440, 900),
    Size(1100, 720),
    Size(1280, 800),
    Size(800, 1280),
    Size(PresetBar.oneRowFrom, 720),
  ]) {
    for (final state in const ['idle', 'sent', 'sending', 'rolling']) {
      testWidgets('every preset bar button shows whole at '
          '${size.width.toInt()} × ${size.height.toInt()}, $state', (
        tester,
      ) async {
        final env = await pumpSend(tester, size: size);
        switch (state) {
          case 'sent' || 'sending':
            env.backend.deluge.hold = true;
            await env.tap(_key('editor-send'));
            if (state == 'sent') {
              env.backend.deluge.release();
              await env.settle();
              expect(_key('editor-sent'), findsOneWidget);
            } else {
              // The send dock shows it; Send stays in the bar, disabled.
              expect(_key('send-dock'), findsOneWidget);
              expect(env.model.delugeSend.busy, isTrue);
            }
          case 'rolling':
            env.backend.holdRolls = true;
            unawaited(env.model.starting.roll('pad'));
            await env.settle();
            expect(find.text('Rolling…'), findsOneWidget);
        }
        final bar = tester.getRect(find.byType(PresetBar));
        final parts = find.descendant(
          of: find.byType(PresetBar),
          matching: find.byWidgetPredicate(
            (w) =>
                w is AppButton ||
                w is AppIconButton ||
                w is Tag,
          ),
        );
        expect(parts, findsAtLeast(9));
        for (final b in parts.evaluate()) {
          final r = tester.getRect(find.byWidget(b.widget));
          expect(
            r.left >= bar.left + 16 && r.right <= bar.right - 16,
            isTrue,
            reason: '${b.widget.key ?? b.widget} at $r, the bar $bar',
          );
        }
      });
    }
  }

  testWidgets('⌘Z and ⇧⌘Z undo and redo', (tester) async {
    final env = await pumpEditor(tester, open: _nightBass);
    await env.model.editor.setValue('lpfMode', pb.Value(text: 'Off'));
    await env.settle();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await env.settle();
    expect(env.model.editor.value('lpfMode')!.text, '24dB');

    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await env.settle();
    expect(env.model.editor.value('lpfMode')!.text, 'Off');
  });

  testWidgets('a cancelled drag ends the drag, so Undo takes it back', (
    tester,
  ) async {
    final env = await pumpEditor(tester, open: _nightBass);
    env.model.editor.selectModule('Filters');
    await env.settle();
    await env.tap(_key('knob-defaultParams.lpfResonance'));
    final track = find.descendant(
      of: _key('bar-defaultParams.lpfResonance'),
      matching: find.byWidgetPredicate(
        (w) => w is GestureDetector && w.onHorizontalDragUpdate != null,
      ),
    );
    final rect = tester.getRect(track);
    final gesture = await tester.startGesture(
      rect.centerLeft + const Offset(20, 0),
    );
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(const Offset(10, 0));
      await tester.pump(const Duration(milliseconds: 4));
    }
    await gesture.cancel();
    await tester.pump(const Duration(milliseconds: 50));
    expect(env.model.editor.canUndo, isTrue);
    await env.tap(_key('editor-undo'));
    expect(env.sent(pb.ToEngine_Kind.edit).last.edit.drag, isFalse);
  });

  testWidgets('a bar removed mid-drag ends the drag, so Undo still works', (
    tester,
  ) async {
    final env = await pumpEditor(tester, open: _nightBass);
    env.model.editor.selectModule('Filters');
    await env.settle();
    await env.tap(_key('knob-defaultParams.lpfResonance'));
    final track = find.descendant(
      of: _key('bar-defaultParams.lpfResonance'),
      matching: find.byWidgetPredicate(
        (w) => w is GestureDetector && w.onHorizontalDragUpdate != null,
      ),
    );
    final rect = tester.getRect(track);
    final gesture = await tester.startGesture(
      rect.centerLeft + const Offset(20, 0),
    );
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(const Offset(10, 0));
      await tester.pump(const Duration(milliseconds: 4));
    }
    // The row goes while the finger is still down.
    env.model.editor.selectModule('Envelope 1');
    await tester.pump(const Duration(milliseconds: 50));
    expect(_key('bar-defaultParams.lpfResonance'), findsNothing);
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 50));

    expect(env.model.editor.canUndo, isTrue);
    await env.model.editor.undo();
    await env.settle();
    expect(env.sent(pb.ToEngine_Kind.edit).last.edit.drag, isFalse);
  });

  for (final removed in [false, true]) {
    final how = removed ? 'removed mid-drag' : 'cancelled';
    testWidgets('a knob drag $how ends the drag, so Undo still works', (
      tester,
    ) async {
      final env = await pumpEditor(tester, open: _nightBass);
      env.model.editor.selectModule('Filters');
      await env.settle();
      final gesture = await tester.startGesture(
        tester.getCenter(_key('knob-defaultParams.lpfResonance')),
      );
      for (var i = 0; i < 10; i++) {
        await gesture.moveBy(const Offset(0, -6));
        await tester.pump(const Duration(milliseconds: 4));
      }
      if (removed) {
        // The knob goes while the finger is still down.
        env.model.editor.selectModule('Envelope 1');
        await tester.pump(const Duration(milliseconds: 50));
        expect(_key('knob-defaultParams.lpfResonance'), findsNothing);
        await gesture.up();
      } else {
        await gesture.cancel();
      }
      await tester.pump(const Duration(milliseconds: 50));
      expect(env.model.editor.canUndo, isTrue);
      await env.model.editor.undo();
      await env.settle();
      expect(env.sent(pb.ToEngine_Kind.edit).last.edit.drag, isFalse);
    });
  }

  testWidgets('a Setting row is touch-sized', (tester) async {
    final env = await pumpEditor(tester, open: _nightBass);
    env.model.editor.selectModule('Filters');
    await env.settle();
    final chip = tester.getSize(_key('choice-lpfMode:Off'));
    expect(chip.height, greaterThanOrEqualTo(48));
    await env.tap(_key('knob-defaultParams.lpfResonance'));
    final minus = tester.getSize(
      find.descendant(
        of: _key('bar-defaultParams.lpfResonance'),
        matching: find.byTooltip('Down one'),
      ),
    );
    expect(minus.height, greaterThanOrEqualTo(48));
    expect(env.model.mode, AppMode.editor);
  });
}
