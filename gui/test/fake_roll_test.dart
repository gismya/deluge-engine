import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/backend/fake_backend.dart';
import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:fixnum/fixnum.dart';
import 'package:flutter_test/flutter_test.dart';

/// FakeBackend's rolls follow spec-v2 §8.5 and §10.5 (G25): the GUI's area
/// rolls are built against it until E50.
void main() {
  late FakeBackend backend;
  late List<pb.FromEngine> got;

  Future<void> start({bool card = true}) async {
    backend = FakeBackend(
      capabilities: const [Capabilities.editor, Capabilities.roll],
      stepDelay: Duration.zero,
      restartDelay: Duration.zero,
    );
    got = [];
    backend.events.listen(got.add);
    await backend.start();
    if (card) await backend.setCard('/cards/test');
    await pumpEventQueue();
    got.clear();
  }

  tearDown(() => backend.dispose());

  Future<List<pb.FromEngine>> roll(pb.Roll r) async {
    got.clear();
    await backend.roll(r);
    await pumpEventQueue();
    return List.of(got);
  }

  test('Templates follow Genres after a card', () async {
    await start(card: false);
    await backend.setCard('/cards/test');
    await pumpEventQueue();
    final kinds = [for (final m in got) m.whichKind()];
    final genres = kinds.indexOf(pb.FromEngine_Kind.genres);
    expect(genres, greaterThanOrEqualTo(0));
    expect(kinds[genres + 1], pb.FromEngine_Kind.templates);
    final bell = got[genres + 1].templates.templates.firstWhere(
      (t) => t.id == 'bell',
    );
    expect(bell.areas, ['oscillators', 'envelopes', 'modulation', 'fx']);
  });

  test('a Roll before a card, or for an unknown template, fails with its '
      'id', () async {
    await start(card: false);
    var r = await roll(pb.Roll(id: 'r1', templateId: 'pad'));
    expect(r.single.rollFailed.id, 'r1');
    expect(r.single.rollFailed.error, 'no card: send SetCard first');

    await backend.setCard('/cards/test');
    await pumpEventQueue();
    r = await roll(pb.Roll(id: 'r2', templateId: 'nope'));
    expect(r.single.rollFailed.id, 'r2');
    expect(r.single.rollFailed.error, "unknown template 'nope'");
  });

  test('the same Roll number gives the same sound', () async {
    await start();
    final a = await roll(pb.Roll(id: 'a', templateId: 'pad', rollNumber: 7));
    final b = await roll(pb.Roll(id: 'b', templateId: 'pad', rollNumber: 7));
    final c = await roll(pb.Roll(id: 'c', templateId: 'pad', rollNumber: 8));
    expect(a.single.rollDone.xml, b.single.rollDone.xml);
    expect(a.single.rollDone.xml, isNot(c.single.rollDone.xml));
    final drawn = await roll(pb.Roll(id: 'd', templateId: 'pad'));
    expect(drawn.single.rollDone.rollNumber, greaterThan(0));
  });

  test('an area roll answers with the area\'s Settings and the cable edits '
      'to the rolled cables (deleted at 0)', () async {
    await start();
    var r = await roll(pb.Roll(id: 'x', templateId: 'pad', area: 'filter'));
    expect(r.single.rollFailed.error, 'no sound is open in the editor');

    await backend.openSound(
      pb.OpenSound(path: 'SYNTHS/Night Bass 2.XML', name: 'Night Bass 2'),
    );
    await pumpEventQueue();
    for (final area in const [
      'oscillators',
      'filter',
      'envelopes',
      'modulation',
      'fx',
    ]) {
      r = await roll(
        pb.Roll(id: area, templateId: 'pad', area: area, rollNumber: 3),
      );
      final done = r.single.rollDone;
      expect(done.id, area);
      expect(done.hasAreaEdit(), isTrue, reason: area);
      expect(done.areaEdit.settings, isNotEmpty, reason: area);
      for (final sv in done.areaEdit.settings) {
        expect(settingNamed(sv.name)!.rollArea, area, reason: sv.name);
      }
      if (area == 'modulation') {
        // The file's envelope 2 cable stays, at a new amount; nothing else
        // from an envelope or an LFO is left.
        expect(done.areaEdit.cables, isNotEmpty);
      } else {
        expect(done.areaEdit.cables, isEmpty, reason: area);
      }
    }
    // An LFO cable the roll doesn't make is deleted: amount 0.
    await backend.editSound(
      pb.Edit(
        seq: Int64(1),
        cables: [
          pb.PatchCable(
            cable: pb.Cable(source: 'lfo2', destination: 'defaultParams.pan'),
            amount: Int64(100000000),
          ),
        ],
      ),
    );
    await pumpEventQueue();
    r = await roll(
      pb.Roll(id: 'm', templateId: 'pad', area: 'modulation', rollNumber: 3),
    );
    final cables = r.single.rollDone.areaEdit.cables;
    final lfo2 = cables.firstWhere((c) => c.cable.source == 'lfo2');
    expect(lfo2.amount.toInt(), 0);
  });

  test('an area the template doesn\'t roll fails', () async {
    await start();
    await backend.openSound(pb.OpenSound(path: 'SYNTHS/X.XML', name: 'X'));
    await pumpEventQueue();
    var r = await roll(pb.Roll(id: 'b', templateId: 'bell', area: 'filter'));
    expect(r.single.rollFailed.id, 'b');
    expect(
      r.single.rollFailed.error,
      "the template 'bell' draws nothing in the filter area",
    );
    r = await roll(pb.Roll(id: 'c', templateId: 'pad', area: 'lfo'));
    expect(r.single.rollFailed.id, 'c');
    expect(
      r.single.rollFailed.error,
      "unknown area 'lfo': oscillators, filter, envelopes, modulation or fx",
    );
  });

  test('a new Roll cancels the one running; "cancelled" comes after the new '
      'Roll\'s own reply', () async {
    await start();
    backend.holdRolls = true;
    var r = await roll(pb.Roll(id: 'one', templateId: 'pad'));
    expect(r, isEmpty);
    expect(backend.heldRollId, 'one');
    backend.holdRolls = false;
    r = await roll(pb.Roll(id: 'two', templateId: 'bell'));
    expect(r, hasLength(2));
    expect(r[0].rollDone.id, 'two');
    expect(r[1].rollFailed.id, 'one');
    expect(r[1].rollFailed.error, 'cancelled');
    expect(backend.heldRollId, isNull);
  });

  test('a held roll gets no reply across a restart', () async {
    await start();
    backend.holdRolls = true;
    await roll(pb.Roll(id: 'one', templateId: 'pad'));
    await backend.simulateFreeze();
    await pumpEventQueue();
    expect(backend.heldRollId, isNull);
    expect(got.where((m) => m.hasRollDone() || m.hasRollFailed()), isEmpty);
  });
}
