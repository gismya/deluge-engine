import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'editor_helper.dart';
import 'editor_kit_golden_test.dart' show kitCapabilities, kitPath;
import 'golden_helper.dart';

Finder _key(String k) => find.byKey(ValueKey(k));

/// Option [label] of choice Setting [name]'s chips in the detail pane.
Finder _chip(String name, String label) =>
    find.descendant(of: _key('setting-$name'), matching: find.text(label));

Future<EditorEnv> _pumpKit(
  WidgetTester tester, {
  Size size = const Size(1440, 900),
}) => pumpEditor(
  tester,
  size: size,
  capabilities: kitCapabilities,
  open: kitPath,
);

List<pb.Edit> _edits(EditorEnv env) => [
  for (final m in env.sent(pb.ToEngine_Kind.edit)) m.edit,
];

List<pb.EditKit> _kitEdits(EditorEnv env) => [
  for (final m in env.sent(pb.ToEngine_Kind.editKit)) m.editKit,
];

String _bar(WidgetTester tester) =>
    tester.widget<Text>(_key('drum-bar-name')).data!;

void main() {
  // The real fonts: the drum column and the bar are laid out for Inter.
  setUpAll(loadTestFonts);

  testWidgets('select a drum and edit it: the edit goes under its prefix', (
    tester,
  ) async {
    final env = await _pumpKit(tester);
    await env.tap(_key('drum-2'));
    expect(_bar(tester), 'Hat Closed');
    await env.tap(_key('editor-module-Filters'));
    await env.tap(_chip('lpfMode', 'Off'));
    expect(_edits(env).last.settings.single.name, 'soundSources.2.lpfMode');
    expect(_edits(env).last.settings.single.value.text, 'Off');
    expect(_key('editor-edited'), findsOneWidget);
    // Another drum keeps the module (spec-v2 §13.0).
    await env.tap(_key('drum-3'));
    expect(_bar(tester), 'Hat Open');
    expect(env.model.editor.module, 'Filters');
    expect(_key('setting-lpfMode'), findsOneWidget);
  });

  testWidgets('Kit FX edits the Kit\'s own Settings', (tester) async {
    final env = await _pumpKit(tester);
    await env.tap(_key('drum-kit-fx'));
    await env.tap(_key('editor-module-Filters'));
    await env.tap(_chip('hpfMode', 'Off'));
    expect(_edits(env).last.settings.single.name, 'hpfMode');
    // Its frequency hides with the filter off.
    expect(env.model.editor.hidden, contains('defaultParams.hpf.frequency'));
    // Kit FX has no cables and no drum bar actions.
    expect(_key('drum-remove'), findsNothing);
  });

  testWidgets('add a synth drum, remove it, undo puts it back; move a drum', (
    tester,
  ) async {
    final env = await _pumpKit(tester);
    final e = env.model.editor;
    await env.tap(_key('drum-1'));
    await env.tap(_key('drum-add'));
    expect(_key('drum-add-choices'), findsOneWidget);
    expect(find.text('Add a drum after Snare Tight'), findsOneWidget);
    await env.tap(_key('drum-add-synth'));
    expect(_key('drum-add-choices'), findsNothing);
    expect(_kitEdits(env).last.addDrum.after, 1);
    expect(e.drums, hasLength(11));
    expect(_bar(tester), 'U1');
    expect(e.value('osc1.type')!.text, 'square');

    await env.tap(_key('drum-remove'));
    expect(_kitEdits(env).last.removeDrum.index, 2);
    expect(e.drums, hasLength(10));
    expect(env.model.statusMessage, contains('Undo puts it back'));
    await env.tap(_key('editor-undo'));
    expect(e.drums, hasLength(11));
    expect(_bar(tester), 'U1');

    await env.tap(_key('drum-down'));
    final move = _kitEdits(env).last.moveDrum;
    expect((move.fromIndex, move.toIndex), (2, 3));
    expect(e.drumName(3), 'U1');
    expect(_bar(tester), 'U1');
    await env.tap(_key('drum-up'));
    expect(e.drumName(2), 'U1');
  });

  testWidgets('a copy of a drum gets a free name', (tester) async {
    final env = await _pumpKit(tester);
    await env.tap(_key('drum-1'));
    await env.tap(_key('drum-add'));
    await env.tap(_key('drum-add-copy'));
    await env.settle();
    expect(_kitEdits(env).last.addDrum.xml, contains('Snare Tight 2'));
    expect(_kitEdits(env).last.addDrum.selected, isFalse);
    expect(_bar(tester), 'Snare Tight 2');
  });

  testWidgets('rename a drum; another drum\'s name is refused', (tester) async {
    final env = await _pumpKit(tester);
    await env.tap(_key('drum-rename'));
    await tester.pumpAndSettle();
    final field = find.descendant(
      of: _key('drum-rename-name'),
      matching: find.byType(TextField),
    );
    await tester.enterText(field, 'hat open');
    await tester.pump();
    expect(find.text('Another drum is called Hat Open'), findsOneWidget);
    await tester.tap(_key('drum-rename-ok'));
    await tester.pumpAndSettle();
    expect(_key('drum-rename-ok'), findsOneWidget);
    await tester.enterText(field, 'Kick Dust');
    await tester.pump();
    await tester.tap(_key('drum-rename-ok'));
    await tester.pumpAndSettle();
    expect(_edits(env).last.settings.single.name, 'soundSources.0.name');
    expect(_bar(tester), 'Kick Dust');
    await env.tap(_key('editor-undo'));
    expect(_bar(tester), 'Kick Tape');
  });

  testWidgets('Save as saves a Kit under KITS/', (tester) async {
    final env = await _pumpKit(tester);
    await env.tap(_key('editor-save-as'));
    await tester.pumpAndSettle();
    expect(find.text('KITS/'), findsOneWidget);
    await tester.tap(_key('save-as-ok'));
    await tester.pumpAndSettle();
    final save = env.sent(pb.ToEngine_Kind.saveSound).single.saveSound;
    expect(save.path, 'KITS/000 TR-808 2.XML');
    expect(save.overwrite, isFalse);
    expect(env.model.editor.sourcePath, 'KITS/000 TR-808 2.XML');
  });

  testWidgets('the drum column collapses to a rail and back, by its buttons '
      'and ⇧⌘D; the rail picks a drum', (tester) async {
    final env = await _pumpKit(tester);
    await env.tap(_key('drum-collapse'));
    expect(_key('drum-rail'), findsOneWidget);
    expect(_key('drum-column'), findsNothing);
    await env.tap(_key('drum-4'));
    expect(_bar(tester), 'Clap Dry');
    await env.tap(_key('drum-expand'));
    expect(_key('drum-column'), findsOneWidget);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await env.settle();
    expect(_key('drum-rail'), findsOneWidget);
    // + on the rail opens the column with Add's choices.
    await tester.scrollUntilVisible(
      _key('drum-rail-add'),
      200,
      scrollable: find.descendant(
        of: _key('drum-rail'),
        matching: find.byType(Scrollable),
      ),
    );
    await env.tap(_key('drum-rail-add'));
    expect(_key('drum-add-choices'), findsOneWidget);
    // The state lasts the session, whatever sound is open.
    await env.tap(_key('drum-collapse'));
    await env.open('SYNTHS/Night Bass 2.XML');
    await env.open(kitPath);
    expect(_key('drum-rail'), findsOneWidget);
  });

  testWidgets('a drum pad plays note 36 + i and shows the drum', (
    tester,
  ) async {
    final env = await _pumpKit(tester);
    expect(_key('editor-keyboard'), findsNothing);
    final gesture = await tester.startGesture(
      tester.getCenter(_key('drum-pad-3')),
    );
    await env.settle();
    await gesture.up();
    await env.settle();
    final notes = [for (final m in env.sent(pb.ToEngine_Kind.note)) m.note];
    expect(notes.map((n) => (n.channel, n.note, n.on)), [
      (0, 39, true),
      (0, 39, false),
    ]);
    expect(_bar(tester), 'Hat Open');
  });

  testWidgets('a MIDI drum is listed and moved, never edited', (tester) async {
    final env = await _pumpKit(tester);
    await env.tap(_key('drum-7'));
    expect(_key('drum-output-panel'), findsOneWidget);
    expect(find.text('Cowbell out is a MIDI drum'), findsOneWidget);
    // Its output, in the panel, the drum bar and its row (spec-v2 §13.1).
    expect(
      tester.widget<Text>(_key('drum-output')).data,
      'It sends MIDI ch 10 · note 56 instead of making a sound. The app '
      'keeps it in the Kit, on its note, and saves it as it was. Edit it on '
      'the Deluge.',
    );
    expect(
      find.descendant(
        of: _key('drum-7'),
        matching: find.text('MIDI ch 10 · note 56'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: _key('drum-bar'),
        matching: find.text(
          'drum 8 of 10  ·  note G1  ·  MIDI ch 10 · note 56',
        ),
      ),
      findsOneWidget,
    );
    expect(_key('drum-rename'), findsNothing);
    expect(_key('editor-module-Filters'), findsNothing);
    await env.tap(_key('drum-add'));
    expect(_key('drum-add-copy'), findsNothing);
    await env.tap(_key('drum-add'));
    await env.tap(_key('drum-up'));
    expect(env.model.editor.drumName(6), 'Cowbell out');
  });

  testWidgets('the Kit fits at 800 × 1280 and in the smallest window', (
    tester,
  ) async {
    for (final size in const [Size(800, 1280), Size(640, 560)]) {
      final env = await _pumpKit(tester, size: size);
      env.model.editor.setAddDrumOpen(true);
      await env.settle();
      expect(tester.takeException(), isNull);
      env.model.editor.setDrumsCollapsed(true);
      await env.settle();
      expect(tester.takeException(), isNull);
      env.model.editor.setDrumsCollapsed(false);
    }
  });
}
