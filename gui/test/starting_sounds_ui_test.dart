import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:deluge_engine_gui/model/starting_sounds.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'editor_helper.dart';

const _nightBass = 'SYNTHS/Night Bass 2.XML';

Finder _key(String k) => find.byKey(ValueKey(k));

extension on EditorEnv {
  List<pb.Roll> get rolls => [
    for (final m in sent(pb.ToEngine_Kind.roll)) m.roll,
  ];

  List<pb.Note> get notes => [
    for (final m in sent(pb.ToEngine_Kind.note)) m.note,
  ];

  /// Taps [f] and waits for a menu or dialog to open or close.
  Future<void> tapMenu(Finder f) async {
    await tester.tap(f);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await settle();
  }

  Future<void> openMenu() async {
    await tester.ensureVisible(_key('starting-sound'));
    await tapMenu(_key('starting-sound'));
  }

  /// Rolls [template] through the model, and lets its audition end.
  Future<void> rollNow(String template, {int? rollNumber}) async {
    await model.starting.roll(template, rollNumber: rollNumber);
    await settle();
    await tester.pump(kRollAuditionLength);
  }

  String get nameShown =>
      (tester.widget(_key('editor-name')) as Text).data ?? '';

  String get fileShown =>
      (tester.widget(_key('editor-file')) as Text).data ?? '';
}

void main() {
  testWidgets('a template rolls: Rolling…, then "<Template> <Roll number>" '
      'unsaved, auditioned C3 for 1 s', (tester) async {
    final env = await pumpEditor(tester);
    env.backend.holdRolls = true;
    expect(find.text('No sound open'), findsOneWidget);
    await env.openMenu();
    expect(_key('roll-template-pad'), findsOneWidget);
    expect(_key('roll-template-blank'), findsOneWidget);
    await env.tapMenu(_key('roll-template-pad'));
    expect(env.rolls.single.templateId, 'pad');
    expect(find.text('Rolling…'), findsOneWidget);

    env.backend.releaseRoll();
    await env.settle();
    expect(find.text('Rolling…'), findsNothing);
    expect(env.nameShown, 'Pad 4120');
    expect(env.fileShown, 'Unsaved');
    expect(_key('editor-saved'), findsOneWidget);
    expect(env.notes.single.note, 60);
    expect(env.notes.single.channel, 0);
    expect(env.notes.single.on, isTrue);
    await tester.pump(const Duration(seconds: 1));
    expect(env.notes.last.on, isFalse);
    expect(env.notes.last.note, 60);
  });

  testWidgets('a roll replaces a sound with unsaved edits without asking', (
    tester,
  ) async {
    final env = await pumpEditor(tester, open: _nightBass);
    final lpf = settingNamed('defaultParams.lpfFrequency')!;
    await env.model.editor.setValue(
      lpf.name,
      numberValue(storedNumber(lpf, 44)),
    );
    await env.settle();
    expect(_key('editor-edited'), findsOneWidget);
    await env.openMenu();
    await env.tapMenu(_key('roll-template-bell'));
    await tester.pump(kRollAuditionLength);
    expect(_key('discard-ok'), findsNothing);
    expect(env.nameShown, 'Bell 4120');
    expect(env.model.starting.beforeRolling!.edited, isTrue);
  });

  testWidgets('Roll number… sends the number typed', (tester) async {
    final env = await pumpEditor(tester);
    await env.openMenu();
    await env.tapMenu(_key('roll-number'));
    expect(_key('roll-number-dialog'), findsOneWidget);
    await env.tap(_key('roll-number-template:bell'));
    await env.tap(_key('roll-number-field'));
    await tester.enterText(
      find.descendant(
        of: _key('roll-number-field'),
        matching: find.byType(TextField),
      ),
      '4294967296',
    );
    await env.settle();
    expect(_key('roll-number-error'), findsOneWidget);
    await env.tap(_key('roll-number-ok'));
    expect(env.rolls, isEmpty);

    await tester.enterText(
      find.descendant(
        of: _key('roll-number-field'),
        matching: find.byType(TextField),
      ),
      '77',
    );
    await env.settle();
    expect(_key('roll-number-error'), findsNothing);
    await env.tapMenu(_key('roll-number-ok'));
    await tester.pump(kRollAuditionLength);
    final roll = env.rolls.single;
    expect(roll.templateId, 'bell');
    expect(roll.rollNumber, 77);
    expect(env.nameShown, 'Bell 77');
  });

  testWidgets('the history shows the last 10 rolls and Before rolling; a tap '
      'opens one', (tester) async {
    final env = await pumpEditor(tester, open: _nightBass);
    await env.openMenu();
    expect(
      tester.widget<PopupMenuItem<String>>(_key('roll-history')).enabled,
      isFalse,
    );
    await env.tapMenu(find.byType(ModalBarrier).last);
    for (var i = 0; i < 11; i++) {
      await env.rollNow('pad');
    }
    expect(env.nameShown, 'Pad 4130');
    await env.openMenu();
    await env.tapMenu(_key('roll-history'));
    for (var i = 0; i < kRollHistoryLength; i++) {
      expect(_key('roll-entry-$i'), findsOneWidget, reason: 'entry $i');
    }
    expect(_key('roll-entry-$kRollHistoryLength'), findsNothing);
    expect(find.text('Pad 4120'), findsNothing);
    expect(_key('roll-before'), findsOneWidget);
    expect(find.text('Before rolling'), findsOneWidget);

    final notes = env.notes.length;
    await env.tapMenu(_key('roll-entry-3'));
    expect(env.nameShown, 'Pad 4127');
    expect(env.notes.length, notes);

    await env.openMenu();
    await env.tapMenu(_key('roll-history'));
    await env.tapMenu(_key('roll-before'));
    expect(env.nameShown, 'Night Bass 2');
    expect(env.fileShown, _nightBass);
  });

  testWidgets('a history tap asks "Discard…" for an edited sound from '
      'outside the history, not for an edited history entry', (tester) async {
    final env = await pumpEditor(tester);
    final lpf = settingNamed('defaultParams.lpfFrequency')!;
    Future<void> edit(int shown) async {
      await env.model.editor.setValue(
        lpf.name,
        numberValue(storedNumber(lpf, shown)),
      );
      await env.settle();
    }

    Future<void> tapEntry(String key) async {
      await env.openMenu();
      await env.tapMenu(_key('roll-history'));
      await env.tapMenu(_key(key));
    }

    await env.rollNow('pad');
    await env.rollNow('bell');
    // Bell 4121, a history entry, edited: no question, and it keeps its
    // edit.
    await edit(47);
    await tapEntry('roll-entry-1');
    expect(_key('discard-ok'), findsNothing);
    expect(env.nameShown, 'Pad 4120');

    // A file from the picker, edited: the history doesn't hold it.
    await env.open(_nightBass);
    await edit(3);
    await tapEntry('roll-entry-0');
    expect(_key('discard-ok'), findsOneWidget);
    expect(
      find.text('Discard unsaved changes to Night Bass 2?'),
      findsOneWidget,
    );
    await env.tapMenu(_key('discard-cancel'));
    expect(env.nameShown, 'Night Bass 2');

    await tapEntry('roll-entry-0');
    await env.tapMenu(_key('discard-ok'));
    expect(env.nameShown, 'Bell 4121');
    expect(_key('editor-edited'), findsOneWidget);
    expect(
      shownNumber(lpf, env.model.editor.value(lpf.name)!.number.toInt()),
      47,
    );
  });

  testWidgets('an area roll of a rolled sound doesn\'t ask, and is one undo '
      'step', (tester) async {
    final env = await pumpEditor(tester);
    await env.rollNow('pad');
    final lpf = settingNamed('defaultParams.lpfFrequency')!;
    final before = env.model.editor.value(lpf.name)!.number.toInt();
    await env.openMenu();
    await env.tapMenu(_key('roll-areas'));
    expect(_key('roll-area-filter'), findsOneWidget);
    await env.tapMenu(_key('roll-area-filter'));
    expect(_key('roll-ask'), findsNothing);
    final roll = env.rolls.last;
    expect(roll.area, 'filter');
    expect(roll.templateId, 'pad');
    expect(env.sent(pb.ToEngine_Kind.edit), hasLength(1));
    expect(env.model.editor.value(lpf.name)!.number.toInt(), isNot(before));
    expect(env.model.starting.history, hasLength(1));

    await tester.ensureVisible(_key('editor-undo'));
    await env.tap(_key('editor-undo'));
    expect(env.model.editor.value(lpf.name)!.number.toInt(), before);
    expect(env.model.editor.canUndo, isFalse);
  });

  testWidgets('an area the sound\'s template doesn\'t roll is off', (
    tester,
  ) async {
    final env = await pumpEditor(tester);
    await env.rollNow('bell');
    await env.openMenu();
    await env.tapMenu(_key('roll-areas'));
    expect(
      tester.widget<PopupMenuItem<String>>(_key('roll-area-filter')).enabled,
      isFalse,
    );
    expect(find.text("Bell doesn't roll it"), findsOneWidget);
  });

  testWidgets('an area roll of a sound that wasn\'t rolled asks which '
      'template: Blank first, then the last used', (tester) async {
    final env = await pumpEditor(tester, open: _nightBass);
    await env.openMenu();
    await env.tapMenu(_key('roll-areas'));
    await env.tapMenu(_key('roll-area-envelopes'));
    expect(_key('roll-ask'), findsOneWidget);
    await env.tapMenu(_key('roll-ask-ok'));
    expect(env.rolls.single.templateId, 'blank');
    expect(env.rolls.single.area, 'envelopes');

    await env.rollNow('lead');
    await env.model.starting.openEntry(env.model.starting.beforeRolling!);
    await env.settle();
    expect(env.nameShown, 'Night Bass 2');
    await env.openMenu();
    await env.tapMenu(_key('roll-areas'));
    await env.tapMenu(_key('roll-area-filter'));
    await env.tapMenu(_key('roll-ask-ok'));
    expect(env.rolls.last.templateId, 'lead');

    // Cancel rolls nothing.
    final count = env.rolls.length;
    await env.openMenu();
    await env.tapMenu(_key('roll-areas'));
    await env.tapMenu(_key('roll-area-fx'));
    await env.tapMenu(_key('roll-ask-cancel'));
    expect(env.rolls, hasLength(count));
  });

  testWidgets('a cancelled roll shows nothing stale', (tester) async {
    final env = await pumpEditor(tester);
    env.backend.holdRolls = true;
    await env.openMenu();
    await env.tapMenu(_key('roll-template-pad'));
    await env.openMenu();
    await env.tapMenu(_key('roll-template-lead'));
    expect(find.text('Rolling…'), findsOneWidget);
    env.backend.releaseRoll();
    await env.settle();
    await tester.pump(kRollAuditionLength);
    expect(find.text('Rolling…'), findsNothing);
    expect(env.nameShown, 'Lead 4120');
    expect(env.model.statusMessage, isNot(contains('cancelled')));
    expect(env.model.starting.history, hasLength(1));
  });

  testWidgets('an Engine restart clears Rolling…', (tester) async {
    final env = await pumpEditor(tester);
    env.backend.holdRolls = true;
    await env.openMenu();
    await env.tapMenu(_key('roll-template-pad'));
    expect(find.text('Rolling…'), findsOneWidget);
    await env.backend.simulateFreeze();
    await env.settle();
    expect(find.text('Rolling…'), findsNothing);
  });
}
