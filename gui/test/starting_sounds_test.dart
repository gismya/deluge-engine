import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/backend/fake_backend.dart';
import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/model/editor_model.dart';
import 'package:deluge_engine_gui/model/starting_sounds.dart';
import 'package:deluge_engine_gui/model/state_store.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

const _caps = [
  Capabilities.setups,
  Capabilities.audition,
  Capabilities.pieces,
  Capabilities.render,
  Capabilities.editor,
  Capabilities.save,
  Capabilities.roll,
];

const _nightBass = 'SYNTHS/Night Bass 2.XML';

class _Env {
  _Env()
    : backend = FakeBackend(
        capabilities: _caps,
        stepDelay: Duration.zero,
        restartDelay: Duration.zero,
      ) {
    model = AppModel(
      backend: backend,
      store: MemoryStateStore(
        initial: const AppDocumentState(cardFolder: '/cards/test'),
      ),
    );
  }

  final FakeBackend backend;
  late final AppModel model;
  StartingSounds get starting => model.starting;

  Future<void> start({String? open}) async {
    await model.init();
    await pumpEventQueue();
    if (open != null) {
      await model.editor.open(path: open);
      await pumpEventQueue();
    }
  }

  List<pb.ToEngine> sent(pb.ToEngine_Kind kind) => [
    for (final m in backend.sentMessages)
      if (m.whichKind() == kind) m,
  ];

  List<pb.Roll> get rolls => [
    for (final m in sent(pb.ToEngine_Kind.roll)) m.roll,
  ];

  List<pb.OpenSound> get opens => [
    for (final m in sent(pb.ToEngine_Kind.openSound)) m.openSound,
  ];

  List<pb.Edit> get edits => [
    for (final m in sent(pb.ToEngine_Kind.edit)) m.edit,
  ];

  List<pb.Note> get notes => [
    for (final m in sent(pb.ToEngine_Kind.note)) m.note,
  ];

  Future<void> roll(String template, {int? rollNumber}) async {
    await starting.roll(template, rollNumber: rollNumber);
    await pumpEventQueue();
  }
}

final _lpf = settingNamed('defaultParams.lpfFrequency')!;

void main() {
  group('StartingSounds', () {
    test('lists the templates the Engine sends after a card', () async {
      final env = _Env();
      addTearDown(env.model.dispose);
      expect(env.starting.templates, isEmpty);
      await env.start();
      expect(
        [for (final t in env.starting.templates) t.id],
        [
          'blank',
          'bass',
          'lead',
          'pad',
          'pluck',
          'keys',
          'bell',
          'texture',
          'fx',
        ],
      );
      expect(env.starting.templateName('texture'), 'Texture/Drone');
    });

    test('a roll opens "<Template> <Roll number>" unsaved and auditions C3 '
        'for 1 s', () {
      fakeAsync((async) {
        final env = _Env();
        env.start();
        async.flushMicrotasks();
        env.starting.roll('pad');
        expect(env.starting.rolling, isTrue);
        async.flushMicrotasks();

        final roll = env.rolls.single;
        expect(roll.templateId, 'pad');
        expect(roll.hasRollNumber(), isFalse);
        expect(roll.hasArea(), isFalse);
        expect(env.starting.rolling, isFalse);

        final open = env.opens.single;
        expect(open.hasXml(), isTrue);
        expect(open.xml, isNotEmpty);
        expect(open.name, 'Pad 4120');
        expect(open.sourcePath, '');
        final e = env.model.editor;
        expect(e.isOpen, isTrue);
        expect(e.name, 'Pad 4120');
        expect(e.sourcePath, '');
        expect(e.edited, isFalse);
        expect(e.recovery!.template, 'pad');
        expect(e.recovery!.rollNumber, 4120);

        // C3 on the editor (channel 0), for 1 s.
        final on = env.notes.single;
        expect(on.channel, 0);
        expect(on.note, 60);
        expect(on.on, isTrue);
        async.elapse(const Duration(milliseconds: 990));
        expect(env.notes, hasLength(1));
        async.elapse(const Duration(milliseconds: 20));
        expect(env.notes, hasLength(2));
        expect(env.notes.last.note, 60);
        expect(env.notes.last.on, isFalse);
        env.model.dispose();
      });
    });

    test('a Roll number typed is sent, and names the sound', () async {
      final env = _Env();
      addTearDown(env.model.dispose);
      await env.start();
      await env.roll('bell', rollNumber: 77);
      expect(env.rolls.single.rollNumber, 77);
      expect(env.model.editor.name, 'Bell 77');
      expect(env.model.editor.recovery!.rollNumber, 77);
    });

    test('the history keeps the last 10 rolls, newest first, plus Before '
        'rolling, and reopens one', () async {
      final env = _Env();
      addTearDown(env.model.dispose);
      await env.start(open: _nightBass);
      for (var i = 0; i < 12; i++) {
        await env.roll('pad', rollNumber: 100 + i);
      }
      final h = env.starting.history;
      expect(h, hasLength(kRollHistoryLength));
      expect(
        [for (final r in h) r.rollNumber],
        [for (var i = 11; i >= 2; i--) 100 + i],
      );
      expect(h.first.label, 'Pad 111');
      final before = env.starting.beforeRolling!;
      expect(before.label, 'Before rolling');
      expect(before.name, 'Night Bass 2');
      expect(before.sourcePath, _nightBass);

      // A roll from the history opens its XML again, unsaved, without an
      // audition.
      final notes = env.notes.length;
      final third = h[2];
      await env.starting.openEntry(third);
      await pumpEventQueue();
      expect(env.opens.last.xml, third.xml);
      expect(env.opens.last.name, 'Pad 109');
      expect(env.model.editor.name, 'Pad 109');
      expect(env.model.editor.recovery!.rollNumber, 109);
      expect(env.notes.length, notes);
      expect(env.starting.current, same(third));

      // Before rolling opens the file it was.
      await env.starting.openEntry(before);
      await pumpEventQueue();
      expect(env.opens.last.path, _nightBass);
      expect(env.model.editor.name, 'Night Bass 2');
      expect(env.model.editor.sourcePath, _nightBass);
      expect(env.starting.history, hasLength(kRollHistoryLength));
    });

    test('a roll keeps the sound it replaces with its edits', () async {
      final env = _Env();
      addTearDown(env.model.dispose);
      await env.start(open: _nightBass);
      final e = env.model.editor;
      await e.setValue(_lpf.name, numberValue(storedNumber(_lpf, 33)));
      await pumpEventQueue();
      expect(e.edited, isTrue);

      await env.roll('pad', rollNumber: 5);
      final before = env.starting.beforeRolling!;
      expect(before.edited, isTrue);
      expect(before.xml, isNotNull);

      // The roll is edited too (to a value outside the fake's filter range),
      // then replaced by another roll: its entry keeps the edit.
      await e.setValue(_lpf.name, numberValue(storedNumber(_lpf, 45)));
      await pumpEventQueue();
      await env.roll('pad', rollNumber: 6);
      final first = env.starting.history.last;
      expect(first.rollNumber, 5);
      expect(first.edited, isTrue);

      await env.starting.openEntry(first);
      await pumpEventQueue();
      expect(e.name, 'Pad 5');
      expect(e.edited, isTrue);
      expect(shownNumber(_lpf, e.value(_lpf.name)!.number.toInt()), 45);

      await env.starting.openEntry(before);
      await pumpEventQueue();
      expect(env.opens.last.xml, before.xml);
      expect(env.opens.last.sourcePath, _nightBass);
      expect(e.name, 'Night Bass 2');
      expect(e.sourcePath, _nightBass);
      expect(e.edited, isTrue);
      expect(shownNumber(_lpf, e.value(_lpf.name)!.number.toInt()), 33);
    });

    test('an area roll sends RollDone.area_edit as one Edit: one undo step, '
        'not a history entry', () async {
      final env = _Env();
      addTearDown(env.model.dispose);
      await env.start();
      await env.roll('pad', rollNumber: 9);
      final e = env.model.editor;
      final lpfBefore = e.value(_lpf.name)!.number.toInt();
      expect(e.canUndo, isFalse);
      expect(env.starting.areaTemplate, 'pad');

      await env.starting.rollArea('filter', templateId: 'pad');
      await pumpEventQueue();
      final roll = env.rolls.last;
      expect(roll.area, 'filter');
      expect(roll.templateId, 'pad');
      expect(roll.hasRollNumber(), isFalse);

      final edit = env.edits.single;
      expect(edit.drag, isFalse);
      expect(edit.settings, isNotEmpty);
      for (final sv in edit.settings) {
        expect(settingNamed(sv.name)!.rollArea, 'filter', reason: sv.name);
      }
      expect(e.value(_lpf.name)!.number.toInt(), isNot(lpfBefore));
      expect(env.starting.history, hasLength(1));
      expect(e.name, 'Pad 9');
      expect(e.edited, isTrue);

      expect(e.canUndo, isTrue);
      await e.undo();
      await pumpEventQueue();
      expect(e.value(_lpf.name)!.number.toInt(), lpfBefore);
      expect(e.canUndo, isFalse);
    });

    test('an area roll of the modulation edits cables too', () async {
      final env = _Env();
      addTearDown(env.model.dispose);
      await env.start(open: _nightBass);
      await env.starting.rollArea('modulation', templateId: 'pad');
      await pumpEventQueue();
      final edit = env.edits.single;
      expect(edit.cables, isNotEmpty);
      expect(env.model.editor.canUndo, isTrue);
    });

    test('an unrolled sound asks for the template: the last used, else '
        'Blank', () async {
      final env = _Env();
      addTearDown(env.model.dispose);
      await env.start(open: _nightBass);
      final s = env.starting;
      expect(s.areaTemplate, isNull);
      expect(s.defaultTemplateFor('filter'), 'blank');

      await env.roll('lead', rollNumber: 3);
      expect(s.areaTemplate, 'lead');
      await s.openEntry(s.beforeRolling!);
      await pumpEventQueue();
      expect(s.areaTemplate, isNull);
      expect(s.defaultTemplateFor('filter'), 'lead');
      // Bell rolls no filter: the default falls back to Blank.
      await env.roll('bell', rollNumber: 4);
      await s.openEntry(s.beforeRolling!);
      await pumpEventQueue();
      expect(s.defaultTemplateFor('filter'), 'blank');
      expect(s.defaultTemplateFor('envelopes'), 'bell');
      expect(
        s.templatesFor('filter').map((t) => t.id),
        isNot(contains('bell')),
      );
    });

    test('a newer roll cancels the first, and a cancelled roll shows nothing '
        'stale', () async {
      final env = _Env();
      addTearDown(env.model.dispose);
      await env.start();
      env.backend.holdRolls = true;
      await env.roll('pad', rollNumber: 1);
      expect(env.starting.rolling, isTrue);
      final first = env.rolls.single.id;
      await env.roll('bell', rollNumber: 2);
      expect(env.starting.rolling, isTrue);
      expect(env.starting.pending!.templateId, 'bell');
      expect(env.model.statusMessage, isNot(contains('cancelled')));

      // The first's late RollDone (sent before the cancel took) is ignored.
      env.backend.emitEvent(
        pb.FromEngine(
          rollDone: pb.RollDone(
            id: first,
            templateId: 'pad',
            rollNumber: 1,
            xml: '<sound/>',
          ),
        ),
      );
      await pumpEventQueue();
      expect(env.model.editor.isOpen, isFalse);
      expect(env.starting.history, isEmpty);
      expect(env.starting.rolling, isTrue);

      env.backend.releaseRoll();
      await pumpEventQueue();
      expect(env.starting.rolling, isFalse);
      expect(env.model.editor.name, 'Bell 2');
      expect(env.starting.history.single.label, 'Bell 2');

      // Unheld, the old roll's "cancelled" comes after the new one's RollDone:
      // matched by id, it changes nothing.
      env.backend.holdRolls = true;
      await env.roll('pad', rollNumber: 3);
      env.backend.holdRolls = false;
      await env.roll('lead', rollNumber: 4);
      expect(env.starting.rolling, isFalse);
      expect(env.model.editor.name, 'Lead 4');
      expect(env.model.statusMessage, isNot(contains('cancelled')));
      expect(env.model.lastError ?? '', isNot(contains('cancelled')));
    });

    test('a failed roll says why', () async {
      final env = _Env();
      addTearDown(env.model.dispose);
      await env.start();
      env.backend.nextRollFailure = pb.RollFailed(
        error: "in 20: 'rms' failed 20 times",
      );
      await env.roll('pad');
      expect(env.starting.rolling, isFalse);
      expect(env.model.editor.isOpen, isFalse);
      expect(env.model.statusMessage, contains("'rms' failed 20 times"));
      expect(env.model.statusMessage, contains('Pad'));
      // Only a roll that came back is the last used.
      expect(env.starting.lastTemplate, isNull);
    });

    test('an Engine restart clears Rolling…: the roll gets no reply', () async {
      final env = _Env();
      addTearDown(env.model.dispose);
      await env.start();
      env.backend.holdRolls = true;
      await env.roll('pad');
      expect(env.starting.rolling, isTrue);
      await env.backend.simulateFreeze();
      await pumpEventQueue();
      expect(env.starting.rolling, isFalse);
      expect(env.starting.templates, isNotEmpty);
    });

    test('a roll that lands after another sound was opened goes to the '
        'history, not the editor', () async {
      final env = _Env();
      addTearDown(env.model.dispose);
      await env.start();
      env.backend.holdRolls = true;
      await env.roll('pad', rollNumber: 8);
      await env.model.editor.open(path: _nightBass);
      await pumpEventQueue();
      env.backend.releaseRoll();
      await pumpEventQueue();
      expect(env.model.editor.name, 'Night Bass 2');
      expect(env.starting.history.single.label, 'Pad 8');
      expect(env.notes, isEmpty);
    });

    // Re-check round (25bf62a): the Engine numbers each sound's edits from 0.
    test('a roll over a reopened edited sound, with no new edit, opens at '
        'once: the reply isn\'t matched by the GUI\'s seq', () async {
      final env = _Env();
      addTearDown(env.model.dispose);
      await env.start(open: _nightBass);
      final e = env.model.editor;
      await e.setValue(_lpf.name, numberValue(storedNumber(_lpf, 47)));
      await pumpEventQueue();
      await env.roll('pad', rollNumber: 5);
      await env.starting.openEntry(env.starting.beforeRolling!);
      await pumpEventQueue();
      expect(e.edited, isTrue);
      expect(e.editSeq, greaterThan(0));
      // No timeout is left to end a wait: a reply matched by seq would hang.
      await env.roll('bell', rollNumber: 6);
      expect(e.name, 'Bell 6');
      // Night Bass 2 was open from Before rolling: that entry keeps it.
      expect(env.starting.beforeRolling!.name, 'Night Bass 2');
      expect(env.starting.beforeRolling!.edited, isTrue);
    }, timeout: const Timeout(Duration(seconds: 10)));

    Future<_Env> editedAndWaiting() async {
      final env = _Env();
      await env.start(open: _nightBass);
      env.backend
        ..delaySoundXml = true
        ..holdGetSoundXml = true;
      await env.model.editor.setValue(
        _lpf.name,
        numberValue(storedNumber(_lpf, 47)),
      );
      await pumpEventQueue();
      await env.roll('pad', rollNumber: 5);
      expect(env.backend.heldSoundXmlCount, 1);
      expect(env.model.editor.name, 'Night Bass 2');
      return env;
    }

    test('a roll waits for a slow GetSoundXml, then keeps the sound as it '
        'is', () async {
      final env = await editedAndWaiting();
      addTearDown(env.model.dispose);
      final e = env.model.editor;
      await pumpEventQueue(times: 50);
      expect(e.name, 'Night Bass 2');
      env.backend.releaseSoundXml();
      await pumpEventQueue();
      expect(e.name, 'Pad 5');
      await env.starting.openEntry(env.starting.beforeRolling!);
      await pumpEventQueue();
      expect(shownNumber(_lpf, e.value(_lpf.name)!.number.toInt()), 47);
    });

    test('edits sent while it waits are asked for again', () async {
      final env = await editedAndWaiting();
      addTearDown(env.model.dispose);
      final e = env.model.editor;
      await e.setValue(_lpf.name, numberValue(storedNumber(_lpf, 9)));
      await pumpEventQueue();
      // The first reply was made before that edit.
      env.backend.releaseSoundXml();
      await pumpEventQueue();
      expect(env.sent(pb.ToEngine_Kind.getSoundXml), hasLength(2));
      expect(e.name, 'Night Bass 2');
      env.backend.releaseSoundXml();
      await pumpEventQueue();
      expect(e.name, 'Pad 5');
      await env.starting.openEntry(env.starting.beforeRolling!);
      await pumpEventQueue();
      expect(shownNumber(_lpf, e.value(_lpf.name)!.number.toInt()), 9);
    });

    test('ErrorReply{get_sound_xml} ends the wait and says an older copy was '
        'kept', () async {
      final env = _Env();
      addTearDown(env.model.dispose);
      await env.start(open: _nightBass);
      env.backend
        ..delaySoundXml = true
        ..failGetSoundXml = 'busy';
      await env.model.editor.setValue(
        _lpf.name,
        numberValue(storedNumber(_lpf, 47)),
      );
      await pumpEventQueue();
      final statuses = <String>[];
      env.model.addListener(() => statuses.add(env.model.statusMessage));
      await env.roll('pad', rollNumber: 5);
      expect(env.model.editor.name, 'Pad 5');
      expect(statuses.join('\n'), contains('kept its last copy'));
      expect(env.starting.beforeRolling!.edited, isTrue);
    });

    test('an Engine restart during the wait puts the roll in the history '
        'only, and the recovery copy reopens', () async {
      final env = await editedAndWaiting();
      addTearDown(env.model.dispose);
      final e = env.model.editor;
      final statuses = <String>[];
      env.model.addListener(() => statuses.add(env.model.statusMessage));
      await env.backend.simulateFreeze();
      await pumpEventQueue(times: 50);
      expect(env.starting.history.single.label, 'Pad 5');
      expect([for (final o in env.opens) o.name], isNot(contains('Pad 5')));
      expect(statuses.join('\n'), contains('as the Engine restarted'));
      expect(e.opening, isFalse);
      expect(e.isOpen, isTrue);
      expect(e.name, 'Night Bass 2');
    });

    test(
      'a history over 10 because every entry is edited says so once',
      () async {
        final env = _Env();
        addTearDown(env.model.dispose);
        await env.start();
        final e = env.model.editor;
        final statuses = <String>[];
        env.model.addListener(() => statuses.add(env.model.statusMessage));
        for (var i = 1; i <= 13; i++) {
          await env.roll('pad', rollNumber: i);
          await e.setValue(
            _lpf.name,
            numberValue(storedNumber(_lpf, 41 + i % 9)),
          );
          await pumpEventQueue();
        }
        expect(env.starting.history, hasLength(13));
        final said = statuses.toSet().where((m) => m.contains('more than 10'));
        expect(said, hasLength(1));
        expect(
          statuses.where((m) => m.contains('more than 10')).toSet(),
          hasLength(1),
        );
        expect(said.single, contains("isn't saved anywhere"));
      },
    );

    test('a second roll during the wait: Rolling… stays, only the newest '
        'opens, and the sound is kept once', () async {
      final env = await editedAndWaiting();
      addTearDown(env.model.dispose);
      final s = env.starting;
      final e = env.model.editor;
      expect(s.rolling, isTrue);
      await env.roll('bell', rollNumber: 6);
      expect(s.rolling, isTrue);
      env.backend.releaseSoundXml();
      await pumpEventQueue();
      // Pad 5 was superseded: history only. Bell 6 keeps the same sound,
      // asking again.
      expect(e.name, 'Night Bass 2');
      env.backend.releaseSoundXml();
      await pumpEventQueue();
      expect(e.name, 'Bell 6');
      expect(s.rolling, isFalse);
      expect([for (final r in s.history) r.label], ['Bell 6', 'Pad 5']);
      expect(s.beforeRolling!.name, 'Night Bass 2');
      expect(s.beforeRolling!.edited, isTrue);
    });

    test('edits that keep coming: after 3 rounds it keeps the last reply '
        'and says it may miss the newest edits', () async {
      final env = await editedAndWaiting();
      addTearDown(env.model.dispose);
      final e = env.model.editor;
      final statuses = <String>[];
      env.model.addListener(() => statuses.add(env.model.statusMessage));
      for (var i = 0; i < 3; i++) {
        await e.setValue(_lpf.name, numberValue(storedNumber(_lpf, 10 + i)));
        await pumpEventQueue();
        env.backend.releaseSoundXml();
        await pumpEventQueue();
      }
      expect(env.sent(pb.ToEngine_Kind.getSoundXml), hasLength(3));
      expect(e.name, 'Pad 5');
      expect(statuses.join('\n'), contains('may miss the newest edits'));
    });

    test('a SoundXml that comes before an edit\'s reply doesn\'t end the '
        'wait', () async {
      final env = _Env();
      addTearDown(env.model.dispose);
      await env.start(open: _nightBass);
      env.backend
        ..delaySoundXml = true
        ..holdEdits = true;
      final e = env.model.editor;
      await e.setValue(_lpf.name, numberValue(storedNumber(_lpf, 47)));
      await pumpEventQueue();
      await env.roll('pad', rollNumber: 5);
      // The Engine's own copy from before that edit lands now.
      env.backend.emitEvent(
        pb.FromEngine(soundXml: pb.SoundXml(xml: '<sound stale="1"/>')),
      );
      await pumpEventQueue();
      expect(e.name, 'Night Bass 2');
      expect(env.starting.rolling, isTrue);
      await env.backend.releaseEdits();
      await pumpEventQueue();
      expect(e.name, 'Pad 5');
      final before = env.starting.beforeRolling!;
      expect(before.xml, isNot(contains('stale')));
      await env.starting.openEntry(before);
      await pumpEventQueue();
      expect(shownNumber(_lpf, e.value(_lpf.name)!.number.toInt()), 47);
    });

    test('an area roll for a sound since closed is dropped', () async {
      final env = _Env();
      addTearDown(env.model.dispose);
      await env.start(open: _nightBass);
      env.backend.holdRolls = true;
      await env.starting.rollArea('fx', templateId: 'pad');
      await pumpEventQueue();
      await env.model.editor.open(path: 'SYNTHS/000 Rich Saw Bass.XML');
      await pumpEventQueue();
      env.backend.releaseRoll();
      await pumpEventQueue();
      expect(env.edits, isEmpty);
      expect(env.starting.rolling, isFalse);
    });

    test('a second roll never drops an edited Before rolling: it stays in '
        'the history under its name (review MUST 1)', () async {
      final env = _Env();
      addTearDown(env.model.dispose);
      await env.start(open: _nightBass);
      final e = env.model.editor;
      await e.setValue(_lpf.name, numberValue(storedNumber(_lpf, 47)));
      await pumpEventQueue();
      await env.roll('pad', rollNumber: 5);
      expect(env.starting.beforeRolling!.name, 'Night Bass 2');

      // Pad 5 isn't edited, so opening a file asks nothing; then a roll.
      await e.open(path: 'SYNTHS/000 Rich Saw Bass.XML');
      await pumpEventQueue();
      await env.roll('pad', rollNumber: 6);
      final s = env.starting;
      expect(s.beforeRolling!.name, '000 Rich Saw Bass');
      final kept = s.history.firstWhere((r) => r.label == 'Night Bass 2');
      expect(kept.edited, isTrue);
      expect(kept.isBeforeRolling, isFalse);
      await s.openEntry(kept);
      await pumpEventQueue();
      expect(e.name, 'Night Bass 2');
      expect(e.edited, isTrue);
      expect(shownNumber(_lpf, e.value(_lpf.name)!.number.toInt()), 47);
    });

    test('a history tap keeps only a sound from the history: a discarded '
        'sound doesn\'t replace Before rolling (review MUST 1)', () async {
      final env = _Env();
      addTearDown(env.model.dispose);
      await env.start(open: _nightBass);
      final e = env.model.editor;
      await e.setValue(_lpf.name, numberValue(storedNumber(_lpf, 47)));
      await pumpEventQueue();
      await env.roll('pad', rollNumber: 5);
      final before = env.starting.beforeRolling!;

      // Another file, edited: the history doesn't hold it, so a tap asks
      // (the UI's question); the user said Discard.
      await e.open(path: 'SYNTHS/000 Rich Saw Bass.XML');
      await pumpEventQueue();
      await e.setValue(_lpf.name, numberValue(storedNumber(_lpf, 3)));
      await pumpEventQueue();
      expect(env.starting.openingEntryLosesEdits, isTrue);
      await env.starting.openEntry(env.starting.history.first);
      await pumpEventQueue();
      expect(e.name, 'Pad 5');
      expect(env.starting.beforeRolling, same(before));
      expect(before.name, 'Night Bass 2');
      expect(before.edited, isTrue);
      expect(env.starting.openingEntryLosesEdits, isFalse);
    });

    test('a roll keeps the edits the Engine hasn\'t copied yet: it asks for '
        'the XML first (review MUST 2)', () async {
      final env = _Env();
      addTearDown(env.model.dispose);
      await env.start(open: _nightBass);
      env.backend.delaySoundXml = true;
      final e = env.model.editor;
      await e.setValue(_lpf.name, numberValue(storedNumber(_lpf, 47)));
      await pumpEventQueue();
      expect(e.recoveryFiles.read(), isNull);
      await env.roll('pad', rollNumber: 5);
      expect(env.sent(pb.ToEngine_Kind.getSoundXml), hasLength(1));
      await env.starting.openEntry(env.starting.beforeRolling!);
      await pumpEventQueue();
      expect(e.name, 'Night Bass 2');
      expect(shownNumber(_lpf, e.value(_lpf.name)!.number.toInt()), 47);
    });

    test('a history tap keeps the edits the Engine hasn\'t copied yet, after '
        'a save too (review MUST 2)', () async {
      final env = _Env();
      addTearDown(env.model.dispose);
      await env.start();
      env.backend.delaySoundXml = true;
      await env.roll('pad', rollNumber: 5);
      final e = env.model.editor;
      final pad = env.starting.history.single;
      await e.setValue(_lpf.name, numberValue(storedNumber(_lpf, 47)));
      await pumpEventQueue();
      await env.roll('bell', rollNumber: 6);
      await env.starting.openEntry(pad);
      await pumpEventQueue();
      expect(shownNumber(_lpf, e.value(_lpf.name)!.number.toInt()), 47);

      // Saved (the copy goes), then edited again: the tap keeps that edit.
      e.markSaved('SYNTHS/Pad 5.XML');
      await e.setValue(_lpf.name, numberValue(storedNumber(_lpf, 2)));
      await pumpEventQueue();
      await env.starting.openEntry(env.starting.history.first);
      await pumpEventQueue();
      expect(e.name, 'Bell 6');
      expect(pad.edited, isTrue);
      expect(pad.sourcePath, 'SYNTHS/Pad 5.XML');
      await env.starting.openEntry(pad);
      await pumpEventQueue();
      expect(e.name, 'Pad 5');
      expect(e.sourcePath, 'SYNTHS/Pad 5.XML');
      expect(e.edited, isTrue);
      expect(shownNumber(_lpf, e.value(_lpf.name)!.number.toInt()), 2);
    });

    test('a full history drops the oldest entry without edits, never an '
        'edited one', () async {
      final env = _Env();
      addTearDown(env.model.dispose);
      await env.start();
      await env.roll('pad', rollNumber: 1);
      final e = env.model.editor;
      await e.setValue(_lpf.name, numberValue(storedNumber(_lpf, 47)));
      await pumpEventQueue();
      for (var i = 2; i <= 12; i++) {
        await env.roll('pad', rollNumber: i);
      }
      final h = env.starting.history;
      expect(h, hasLength(kRollHistoryLength));
      expect(h.last.rollNumber, 1);
      expect(h.last.edited, isTrue);
      expect(
        [for (final r in h.take(9)) r.rollNumber],
        [for (var i = 12; i >= 4; i--) i],
      );
    });

    test('a roll within a second of the last ends its note first', () {
      fakeAsync((async) {
        final env = _Env();
        env.start();
        async.flushMicrotasks();
        env.starting.roll('pad');
        async.flushMicrotasks();
        async.elapse(const Duration(milliseconds: 500));
        env.starting.roll('bell');
        async.flushMicrotasks();
        expect([for (final n in env.notes) n.on], [true, false, true]);
        async.elapse(const Duration(seconds: 1));
        expect([for (final n in env.notes) n.on], [true, false, true, false]);
        env.model.dispose();
      });
    });

    test('a sound reopened from the history keeps the Setup Binding it came '
        'from', () async {
      final env = _Env();
      addTearDown(env.model.dispose);
      await env.start();
      final e = env.model.editor;
      await e.open(
        path: _nightBass,
        fromBinding: const BindingOrigin(3, _nightBass),
      );
      await pumpEventQueue();
      await env.roll('pad', rollNumber: 5);
      expect(e.fromBinding, isNull);
      await env.starting.openEntry(env.starting.beforeRolling!);
      await pumpEventQueue();
      expect(e.fromBinding?.channel, 3);
    });

    test('a roll that lands after the sound was closed says so', () async {
      final env = _Env();
      addTearDown(env.model.dispose);
      await env.start(open: _nightBass);
      env.backend.holdRolls = true;
      await env.roll('pad', rollNumber: 8);
      await env.model.editor.close();
      await pumpEventQueue();
      env.backend.releaseRoll();
      await pumpEventQueue();
      expect(env.model.editor.isOpen, isFalse);
      expect(env.model.statusMessage, contains('after the sound was closed'));
      expect(env.starting.history.single.label, 'Pad 8');
    });
  });
}
