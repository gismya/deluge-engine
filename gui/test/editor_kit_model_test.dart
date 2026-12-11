import 'dart:async';


import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/backend/fake_backend.dart';
import 'package:deluge_engine_gui/catalogue/catalogue.g.dart';
import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/model/editor_model.dart';
import 'package:deluge_engine_gui/model/kit_xml.dart';
import 'package:deluge_engine_gui/model/state_store.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:flutter_test/flutter_test.dart';

const _capabilities = [
  Capabilities.setups,
  Capabilities.audition,
  Capabilities.pieces,
  Capabilities.render,
  Capabilities.editor,
  Capabilities.save,
  Capabilities.kits,
];

const _kit = 'KITS/000 TR-808.XML';

class _Env {
  _Env()
    : backend = FakeBackend(
        capabilities: _capabilities,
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
  EditorModel get e => model.editor;

  List<pb.EditKit> get kitEdits => [
    for (final m in backend.sentMessages)
      if (m.hasEditKit()) m.editKit,
  ];

  List<pb.Edit> get edits => [
    for (final m in backend.sentMessages)
      if (m.hasEdit()) m.edit,
  ];

  List<String> get names => [for (final d in e.drums) d.name];

  String get xml => backend.editor.kit!.xml();

  Future<void> openKit() async {
    await model.init();
    await pumpEventQueue();
    await e.open(path: _kit);
    await pumpEventQueue();
  }

  Future<void> run(Future<void> Function() f) async {
    await f();
    await pumpEventQueue();
  }
}

final CatalogueSetting _lpfMode = settingNamed('lpfMode')!;

void main() {
  test('a Kit opens on its first drum, its Settings under the drum\'s '
      'names', () async {
    final env = _Env();
    await env.openKit();
    final e = env.e;
    expect(e.isKit, isTrue);
    expect(e.drums, hasLength(10));
    expect(e.drum, 0);
    expect(e.kitFx, isFalse);
    expect(e.module, 'Oscillator 1');
    expect(env.model.statusMessage, contains('10 drums'));
    expect(env.model.statusMessage, contains('MIDI note 36 (C1)'));
    // The drum's own names: the model maps them to soundSources.0.
    expect(e.value('osc1.type')!.text, 'sample');
    expect(e.hidden, contains('mode'));
    expect(e.hidden.keys.any((k) => k.startsWith('soundSources.')), isFalse);
    expect(e.cables, isNotEmpty);
    expect(
      e.cables.every((c) => !c.cable.destination.startsWith('soundSources.')),
      isTrue,
    );
    // A Kit offers no Not saved values and no pad view.
    expect(e.tryUnsaved, isFalse);
  });

  test('an edit on a drum goes under its prefix; switching drums keeps the '
      'module; Kit FX edits its own', () async {
    final env = _Env();
    await env.openKit();
    final e = env.e;
    e.selectDrum(2);
    e.selectModule('Filters');
    await env.run(() => e.setValue('lpfMode', pb.Value(text: 'Off')));
    expect(env.edits.last.settings.single.name, 'soundSources.2.lpfMode');
    expect(e.value('lpfMode')!.text, 'Off');
    expect(e.edited, isTrue);
    e.selectDrum(3);
    expect(e.module, 'Filters');
    expect(e.value('lpfMode')!.text, isNot('Off'));
    e.selectDrum(kKitFx);
    expect(e.kitFx, isTrue);
    expect(e.drum, isNull);
    expect(e.module, 'Master');
    expect(e.cables, isEmpty);
    await env.run(() => e.setValue('hpfMode', pb.Value(text: 'Off')));
    expect(env.edits.last.settings.single.name, 'hpfMode');
    expect(e.hidden, contains('defaultParams.hpf.frequency'));
    e.selectDrum(2);
    expect(e.module, 'Filters');
  });

  test('remove is one undo step that puts the drum back byte for byte; '
      'redo removes it again', () async {
    final env = _Env();
    await env.openKit();
    final e = env.e;
    final before = env.xml;
    e.selectDrum(4);
    await env.run(e.removeDrum);
    expect(env.kitEdits.last.removeDrum.index, 4);
    expect(env.names, hasLength(9));
    expect(e.drum, 4);
    expect(e.drumName(4), 'Tom Low');
    expect(e.edited, isTrue);
    expect(env.model.statusMessage, contains('Removed Clap Dry. Undo puts it'));
    expect(e.canUndo, isTrue);

    await env.run(e.undo);
    final undo = env.kitEdits.last.addDrum;
    expect(undo.after, 3);
    expect(undo.xml, contains('Clap Dry'));
    expect(undo.selected, isFalse);
    expect(env.names[4], 'Clap Dry');
    expect(e.drum, 4);
    expect(env.xml, before);

    await env.run(e.redo);
    expect(env.kitEdits.last.removeDrum.index, 4);
    expect(env.names, hasLength(9));
  });

  test(
    'the undo of removing the selected drum passes its selection back',
    () async {
      final env = _Env();
      await env.openKit();
      env.backend.editor.kit!.selectedDrum = 1;
      final before = env.xml;
      env.e.selectDrum(1);
      await env.run(env.e.removeDrum);
      await env.run(env.e.undo);
      expect(env.kitEdits.last.addDrum.selected, isTrue);
      expect(env.xml, before);
    },
  );

  test('add: a new drum after the shown one; its undo removes it, and the '
      'redo adds the very drum back, never selected', () async {
    final env = _Env();
    await env.openKit();
    final e = env.e;
    e.selectDrum(1);
    await env.run(e.addSampleDrum);
    final add = env.kitEdits.last.addDrum;
    expect(add.after, 1);
    expect(add.hasXml(), isFalse);
    expect(add.selected, isFalse);
    expect(env.names[2], 'U1');
    expect(e.drum, 2);
    final added = env.xml;

    await env.run(e.undo);
    expect(env.kitEdits.last.removeDrum.index, 2);
    expect(env.names[2], 'Hat Closed');

    await env.run(e.redo);
    final redo = env.kitEdits.last.addDrum;
    expect(redo.after, 1);
    expect(redo.xml, contains('U1'));
    expect(redo.selected, isFalse);
    expect(env.xml, added);
  });

  test(
    'a synth drum is the new drum with oscillators, in one undo step',
    () async {
      final env = _Env();
      await env.openKit();
      final e = env.e;
      await env.run(e.addSynthDrum);
      expect(env.edits.last.settings.single.name, 'soundSources.1.osc1.type');
      expect(e.drum, 1);
      expect(e.value('osc1.type')!.text, kSynthDrumOscType);
      await env.run(e.undo);
      expect(env.names, hasLength(10));
      expect(e.canUndo, isFalse);
      await env.run(e.redo);
      expect(env.kitEdits.last.addDrum.xml, contains('osc1.type="square"'));
      e.selectDrum(1);
      expect(e.value('osc1.type')!.text, kSynthDrumOscType);
    },
  );

  test('a copy of a drum takes a name no other drum has', () async {
    final env = _Env();
    await env.openKit();
    final e = env.e;
    e.selectDrum(1);
    await env.run(e.copyDrum);
    final add = env.kitEdits.last.addDrum;
    expect(add.after, 1);
    expect(add.selected, isFalse);
    expect(env.names[2], 'Snare Tight 2');
    // The copy shows; copy the first again.
    expect(e.drum, 2);
    e.selectDrum(1);
    await env.run(e.copyDrum);
    expect(env.names[2], 'Snare Tight 3');
    expect(env.names[3], 'Snare Tight 2');
  });

  test('a MIDI drum says its output, read from the Kit\'s XML, after an '
      'open and after each list change', () async {
    final env = _Env();
    await env.openKit();
    final e = env.e;
    expect(e.drumOutput(7), 'MIDI ch 10 · note 56');
    expect(e.drumOutput(6), isNull);
    // The drum list moves; the output follows its drum.
    e.selectDrum(7);
    await env.run(() => e.moveDrum(-1));
    expect(e.drumOutput(6), 'MIDI ch 10 · note 56');
    expect(e.drumOutput(7), isNull);
    e.selectDrum(0);
    await env.run(e.removeDrum);
    expect(e.drumOutput(5), 'MIDI ch 10 · note 56');
    await env.run(e.undo);
    expect(e.drumOutput(6), 'MIDI ch 10 · note 56');
  });

  test('the drum list is built once per change, and Add\'s choices close '
      'when another sound opens', () async {
    final env = _Env();
    await env.openKit();
    final e = env.e;
    expect(identical(e.drums, e.drums), isTrue);
    expect(e.drumCount, e.drums.length);
    expect(e.drumAt(1).name, 'Snare Tight');
    e.setAddDrumOpen(true);
    expect(e.addDrumOpen, isTrue);
    await e.open(path: _kit);
    await pumpEventQueue();
    expect(e.addDrumOpen, isFalse);
  });

  test('move: up and down a note, undone as one step', () async {
    final env = _Env();
    await env.openKit();
    final e = env.e;
    e.selectDrum(2);
    await env.run(() => e.moveDrum(-1));
    expect(env.kitEdits.last.moveDrum.fromIndex, 2);
    expect(env.kitEdits.last.moveDrum.toIndex, 1);
    expect(env.names.take(3), ['Kick Tape', 'Hat Closed', 'Snare Tight']);
    expect(e.drum, 1);
    await env.run(e.undo);
    expect(env.kitEdits.last.moveDrum.fromIndex, 1);
    expect(env.kitEdits.last.moveDrum.toIndex, 2);
    expect(env.names.take(3), ['Kick Tape', 'Snare Tight', 'Hat Closed']);
  });

  test('rename: a Setting edit, one undo step; another drum\'s name in any '
      'case is refused', () async {
    final env = _Env();
    await env.openKit();
    final e = env.e;
    e.selectDrum(0);
    expect(e.drumNameError(0, 'snare TIGHT'), contains('Snare Tight'));
    expect(e.drumNameError(0, ' '), isNotNull);
    await env.run(() => e.renameDrum('Kick Dusty'));
    expect(env.edits.last.settings.single.name, 'soundSources.0.name');
    expect(e.drumName(0), 'Kick Dusty');
    expect(env.names.first, 'Kick Dusty');
    await env.run(e.undo);
    expect(e.drumName(0), 'Kick Tape');
  });

  test('no Edit goes while an EditKit waits; undo steps from before a list '
      'change apply once it is undone', () async {
    final env = _Env();
    await env.openKit();
    final e = env.e;
    e.selectDrum(5);
    await env.run(
      () => e.setValue(
        'lpfMode',
        pb.Value(text: _lpfMode.options!.last.value as String),
      ),
    );
    expect(env.edits.last.settings.single.name, 'soundSources.5.lpfMode');
    e.selectDrum(4);
    final sent = env.edits.length;
    // The EditKit goes; an Edit right after it waits for nothing: it is
    // dropped while the names may shift.
    final remove = e.removeDrum();
    expect(e.kitPending, isTrue);
    await e.setValue('lpfMode', pb.Value(text: 'Off'));
    expect(env.edits, hasLength(sent));
    await remove;
    await pumpEventQueue();
    expect(e.kitPending, isFalse);
    // Undo the remove, then the edit on drum 5 (Tom Low, back at 5).
    await env.run(e.undo);
    await env.run(e.undo);
    expect(env.edits.last.settings.single.name, 'soundSources.5.lpfMode');
  });

  test(
    'an ErrorReply{edit_kit} makes no step and leaves the Kit as it was',
    () async {
      final env = _Env();
      await env.openKit();
      final e = env.e;
      for (var i = 0; i < 9; i++) {
        e.selectDrum(0);
        await env.run(e.removeDrum);
      }
      expect(env.names, hasLength(1));
      // The model refuses the last drum itself; the Engine's refusal of
      // another bad change ends the wait without a step.
      await env.run(e.removeDrum);
      expect(env.names, hasLength(1));
      await env.run(
        () => env.backend.send(
          pb.ToEngine(
            editKit: pb.EditKit(addDrum: pb.AddDrum(after: 0, xml: '<x/>')),
          ),
        ),
      );
      expect(e.kitPending, isFalse);
    },
  );

  test('Save as a Kit offers KITS', () async {
    final env = _Env();
    await env.openKit();
    expect(env.model.saving.root, 'KITS');
    expect(env.model.saving.folders.first, 'KITS');
    final d = env.model.saving.defaultSaveAs();
    expect(d.folder, 'KITS');
    final out = await env.model.saving.saveAs('KITS', 'My Tin Kit');
    expect(out.path, 'KITS/My Tin Kit.XML');
    await pumpEventQueue();
    expect(env.e.sourcePath, 'KITS/My Tin Kit.XML');
    expect(env.model.catalog.kits.map((k) => k.path), contains(out.path));
    expect(env.model.saving.check('SYNTHS', 'X').message, contains('KITS/'));
  });

  test('a refused ask for the output drums\' XML ends no currentXml asked '
      'after it', () async {
    final env = _Env();
    env.backend.holdGetSoundXml = true;
    await env.openKit();
    // The open asked for the Kit's XML (its MIDI drum's output): held.
    expect(env.backend.heldSoundXmlCount, 1);
    String? got;
    var done = false;
    unawaited(
      env.e.currentXml(fresh: true).then((xml) {
        got = xml;
        done = true;
      }),
    );
    await pumpEventQueue();
    expect(env.backend.heldSoundXmlCount, 2);
    // The first ask is refused: it answers the outputs' ask, not this one.
    env.backend.emitEvent(
      pb.FromEngine(
        error: pb.ErrorReply(command: 'get_sound_xml', message: 'busy'),
      ),
    );
    await pumpEventQueue();
    expect(done, isFalse);
    env.backend.releaseSoundXml();
    await pumpEventQueue();
    expect(done, isTrue);
    expect(got, contains('<kit'));
  });

  test('a refused ask of currentXml\'s own ends it with the recovery copy', () async {
    final env = _Env();
    await env.openKit();
    await pumpEventQueue();
    env.backend.failGetSoundXml = 'busy';
    final xml = await env.e.currentXml(fresh: true);
    expect(xml, env.e.recoveryFiles.read());
    expect(env.model.statusMessage, contains('busy'));
  });

  group('kit_xml', () {
    const kit =
        '<kit a="1"><soundSources>\n'
        '<sound name="A" x="a>b"><osc1 type="sample"/><x></x></sound>\n'
        '<!-- c --><midiOutput name="M" channel="9"/>\n'
        '<sound><name>Old</name></sound>\n'
        '</soundSources><selectedDrumIndex>1</selectedDrumIndex></kit>';

    test('finds every drum element, of any kind, in order', () {
      expect(
        drumElementAt(kit, 0),
        '<sound name="A" x="a>b"><osc1 type="sample"/><x></x></sound>',
      );
      expect(drumElementAt(kit, 1), '<midiOutput name="M" channel="9"/>');
      expect(drumElementAt(kit, 2), '<sound><name>Old</name></sound>');
      expect(drumElementAt(kit, 3), isNull);
    });

    test('renames by the attribute, the child, or a new attribute', () {
      expect(
        withDrumName(drumElementAt(kit, 0)!, 'B'),
        startsWith('<sound name="B" x="a>b">'),
      );
      expect(
        withDrumName(drumElementAt(kit, 2)!, 'New'),
        '<sound><name>New</name></sound>',
      );
      expect(withDrumName('<sound x="1"/>', 'N'), '<sound name="N" x="1"/>');
    });

    test('a MIDI or gate drum\'s output, as the firmware reads it', () {
      // The file stores the channel 0-based; the list shows it 1-based.
      expect(drumOutputOf(drumElementAt(kit, 1)!), (
        gate: false,
        channel: 9,
        note: 0,
      ));
      expect(
        drumOutputLabel(drumOutputOf('<midiOutput channel="9" note="56"/>')!),
        'MIDI ch 10 · note 56',
      );
      // Child tags (older files), and the constructor's values for what a
      // file leaves out.
      expect(
        drumOutputOf(
          '<midiOutput><channel>3</channel><note>40</note></midiOutput>',
        ),
        (gate: false, channel: 3, note: 40),
      );
      expect(
        drumOutputLabel(drumOutputOf('<gateOutput channel="1"/>')!),
        'Gate 2',
      );
      expect(drumOutputLabel(drumOutputOf('<gateOutput/>')!), 'Gate 3');
      expect(drumOutputOf(drumElementAt(kit, 0)!), isNull);
      expect(drumElements(kit).length, 3);
    });

    test('a free name, compared without case', () {
      expect(freeDrumName('Snare', ['snare 2']), 'Snare 3');
      expect(freeDrumName('Snare 2', ['Snare 2']), 'Snare 3');
      expect(freeDrumName('TR 808', ['TR 808']), 'TR 808 2');
    });
  });
}
