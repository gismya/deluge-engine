import 'package:deluge_engine_gui/backend/fake_editor.dart';
import 'package:deluge_engine_gui/backend/fake_kit.dart';
import 'package:deluge_engine_gui/catalogue/catalogue.g.dart';
import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:fixnum/fixnum.dart';
import 'package:flutter_test/flutter_test.dart';

/// FakeBackend's Kit (G31): what the Kit screens' tests stand on.
/// A Setting only a Synth shows that no Kit-row item replaces.
final CatalogueSetting _synthOnly = catalogueSettings.firstWhere(
  (s) =>
      !s.inKitDrum &&
      !s.notInPreset &&
      !catalogueKitRowSettings.any((r) => r.name == s.name),
);

void main() {
  late FakeEditor editor;
  late pb.SoundOpened opened;

  List<pb.FromEngine> send(pb.ToEngine m) => editor.handle(m);
  pb.FromEngine editKit(pb.EditKit k) => send(pb.ToEngine(editKit: k)).single;
  String xml() =>
      send(pb.ToEngine(getSoundXml: pb.GetSoundXml())).single.soundXml.xml;

  setUp(() {
    editor = FakeEditor();
    opened = send(
      pb.ToEngine(
        openSound: pb.OpenSound(
          path: 'KITS/000 TR-808.XML',
          name: '000 TR-808',
          sourcePath: 'KITS/000 TR-808.XML',
        ),
      ),
    ).single.soundOpened;
  });

  test('a Kit opens with its drums, Kit FX and each drum under its prefix', () {
    expect(opened.ok, isTrue);
    expect(opened.kind, 'kit');
    expect(opened.drums.map((d) => d.name), [
      for (final (n, _) in fakeKitDrums) n,
    ]);
    expect(opened.drums[7].kind, 'midi');
    expect(opened.drums[0].samplePath, 'SAMPLES/Tape Kicks/Kick Tape 03.wav');
    final names = {for (final v in opened.values) v.name};
    expect(names, contains('lpfMode'));
    expect(names, contains('soundSources.0.name'));
    expect(names, contains('soundSources.0.lpfMode'));
    expect(names, contains('soundSources.0.sideChainSend'));
    // A MIDI drum has no Settings.
    expect(names.any((n) => n.startsWith('soundSources.7.')), isFalse);
    // A drum's cables are named under its prefix; Kit FX has none.
    expect(
      opened.cables.every(
        (c) => c.cable.destination.startsWith('soundSources.'),
      ),
      isTrue,
    );
    // Synth-only Settings hide in a drum.
    final hidden = {for (final h in opened.hidden) h.name: h.reason};
    expect(hidden['soundSources.0.${_synthOnly.name}'], kitDrumHiddenReason);
  });

  test('an edit goes to its drum or to Kit FX, under the same names', () {
    final reply = send(
      pb.ToEngine(
        edit: pb.Edit(
          seq: Int64(4),
          settings: [
            pb.SettingValue(
              name: 'soundSources.1.lpfMode',
              value: pb.Value(text: 'Off'),
            ),
            pb.SettingValue(
              name: 'hpfMode',
              value: pb.Value(text: 'Off'),
            ),
          ],
        ),
      ),
    ).single.soundChanged;
    expect(reply.seq.toInt(), 4);
    expect(reply.errors, isEmpty);
    expect(
      reply.changes.map((c) => c.name),
      containsAll(['soundSources.1.lpfMode', 'hpfMode']),
    );
    // The filter off hides its frequency, in the drum and in Kit FX; the
    // list is the whole Kit's.
    expect(reply.hiddenChanged, isTrue);
    final hidden = {for (final h in reply.hidden) h.name};
    expect(hidden, contains('soundSources.1.defaultParams.lpfFrequency'));
    expect(hidden, contains('defaultParams.hpf.frequency'));
    expect(hidden, contains('soundSources.0.${_synthOnly.name}'));
  });

  test('a drum name refuses another drum\'s, in any case', () {
    final reply = send(
      pb.ToEngine(
        edit: pb.Edit(
          seq: Int64(1),
          settings: [
            pb.SettingValue(
              name: 'soundSources.0.name',
              value: pb.Value(text: 'snare tight'),
            ),
          ],
        ),
      ),
    ).single.soundChanged;
    expect(reply.errors.single.message, contains('another drum'));
    expect(reply.changes, isEmpty);
  });

  test('remove, then add its XML back, puts the Kit back as it was', () {
    final before = xml();
    final removed = editKit(pb.EditKit(removeDrum: pb.RemoveDrum(index: 4)))
        .kitChanged;
    expect(removed.drums, hasLength(9));
    expect(removed.drums[4].name, 'Tom Low');
    expect(removed.removedXml.single, contains('Clap Dry'));
    expect(removed.removedSelected.single, isFalse);
    // The names shift: drum 4 is Tom Low now.
    final values = {for (final v in removed.values) v.name: v.value};
    expect(values['soundSources.4.name']!.text, 'Tom Low');
    final back = editKit(
      pb.EditKit(addDrum: pb.AddDrum(after: 3, xml: removed.removedXml.single)),
    ).kitChanged;
    expect(back.drums[4].name, 'Clap Dry');
    expect(xml(), before);
  });

  test('add without XML is the firmware new drum, U1; move follows', () {
    final added = editKit(pb.EditKit(addDrum: pb.AddDrum(after: 0))).kitChanged;
    expect(added.drums[1].name, 'U1');
    expect(added.drums[1].kind, 'sound');
    final moved = editKit(
      pb.EditKit(moveDrum: pb.MoveDrum(fromIndex: 1, toIndex: 3)),
    ).kitChanged;
    expect(moved.drums.map((d) => d.name).take(4), [
      'Kick Tape',
      'Snare Tight',
      'Hat Closed',
      'U1',
    ]);
  });

  test('refusals change nothing', () {
    expect(
      editKit(pb.EditKit(addDrum: pb.AddDrum(after: 0, xml: '<kit/>')))
          .error
          .message,
      'not a drum',
    );
    expect(
      editKit(pb.EditKit(removeDrum: pb.RemoveDrum(index: 10))).error.command,
      'edit_kit',
    );
    // An index past every drum, up to the largest uint32, is refused as
    // the Engine does, not thrown. (A negative one can't be sent: the
    // proto library refuses it for a uint32 field.)
    const top = 0xFFFFFFFF;
    expect(() => pb.RemoveDrum(index: -1), throwsArgumentError);
    final before = editor.kit!.drums.map((d) => d.name).toList();
    for (final k in [
      pb.EditKit(removeDrum: pb.RemoveDrum(index: top)),
      pb.EditKit(moveDrum: pb.MoveDrum(fromIndex: top, toIndex: 1)),
      pb.EditKit(moveDrum: pb.MoveDrum(fromIndex: 1, toIndex: top)),
    ]) {
      expect(editKit(k).error.command, 'edit_kit');
    }
    expect(editor.kit!.drums.map((d) => d.name), before);
    for (var i = 0; i < 9; i++) {
      editKit(pb.EditKit(removeDrum: pb.RemoveDrum(index: 0)));
    }
    expect(
      editKit(pb.EditKit(removeDrum: pb.RemoveDrum(index: 0))).error.message,
      contains('at least one drum'),
    );
  });

  test('the selected drum moves with its drum and comes back on undo', () {
    final kit = editor.kit!;
    kit.selectedDrum = 2;
    final removed = editKit(pb.EditKit(removeDrum: pb.RemoveDrum(index: 2)))
        .kitChanged;
    expect(removed.removedSelected.single, isTrue);
    expect(kit.selectedDrum, isNull);
    editKit(
      pb.EditKit(
        addDrum: pb.AddDrum(
          after: 1,
          xml: removed.removedXml.single,
          selected: true,
        ),
      ),
    );
    expect(kit.selectedDrum, 2);
  });

  test('a Kit reopens from its own XML', () {
    send(
      pb.ToEngine(
        edit: pb.Edit(
          seq: Int64(1),
          settings: [
            pb.SettingValue(
              name: 'soundSources.2.name',
              value: pb.Value(text: 'Hat Shut'),
            ),
            pb.SettingValue(
              name: 'defaultParams.volume',
              value: numberValue(
                storedNumber(catalogueKitFxSettings.first, 20),
              ),
            ),
          ],
        ),
      ),
    );
    final saved = xml();
    final again = FakeEditor()
        .handle(
          pb.ToEngine(
            openSound: pb.OpenSound(name: 'Again', xml: saved),
          ),
        )
        .single
        .soundOpened;
    expect(again.kind, 'kit');
    expect(again.drums[2].name, 'Hat Shut');
    expect(again.drums[7].kind, 'midi');
    final volume = again.values.firstWhere(
      (v) => v.name == 'defaultParams.volume',
    );
    expect(
      shownNumber(catalogueKitFxSettings.first, volume.value.number.toInt()),
      20,
    );
  });
}
