import 'package:deluge_engine_gui/backend/fake_editor.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:fixnum/fixnum.dart';
import 'package:flutter_test/flutter_test.dart';

/// The fake answers cable edits as E42's Engine does (spec-v2 §5.3, §5.4,
/// engine/edit/editor.cpp `applyCable`).

FakeEditor _opened({List<pb.PatchCable> fileCables = const []}) {
  final e = FakeEditor()..fileCables.addAll(fileCables);
  e.handle(
    pb.ToEngine(
      openSound: pb.OpenSound(
        path: 'SYNTHS/Night Bass 2.XML',
        name: 'Night Bass 2',
        sourcePath: 'SYNTHS/Night Bass 2.XML',
      ),
    ),
  );
  return e;
}

pb.PatchCable _c(
  String source,
  String destination,
  int amount, {
  String polarity = '',
  String? depthOf,
}) {
  final c = pb.PatchCable(
    cable: pb.Cable(source: source, destination: destination),
    amount: Int64(amount),
    polarity: polarity,
  );
  if (depthOf != null) c.depthOf = depthOf;
  return c;
}

pb.SoundChanged _edit(
  FakeEditor e,
  List<pb.PatchCable> cables, {
  Map<String, pb.Value> settings = const {},
  int seq = 1,
}) => e
    .handle(
      pb.ToEngine(
        edit: pb.Edit(
          seq: Int64(seq),
          settings: [
            for (final s in settings.entries)
              pb.SettingValue(name: s.key, value: s.value),
          ],
          cables: cables,
        ),
      ),
    )
    .single
    .soundChanged;

void main() {
  test('making a cable with no polarity gives the source\'s default', () {
    final e = _opened();
    var r = _edit(e, [_c('lfo1', 'defaultParams.oscBPulseWidth', 3000000)]);
    expect(r.errors, isEmpty);
    final cc = r.cableChanges.single;
    expect(cc.oldAmount.toInt(), 0);
    expect(cc.oldPolarity, '');
    expect(cc.newAmount.toInt(), 3000000);
    expect(cc.newPolarity, 'bipolar');
    r = _edit(e, [_c('aftertouch', 'defaultParams.oscBPulseWidth', 3000000)]);
    expect(r.cableChanges.single.newPolarity, 'unipolar');
  });

  test('an empty polarity keeps the cable\'s own; the same values change '
      'nothing', () {
    final e = _opened();
    // velocity -> lpfFrequency is unipolar in the fake's sound.
    var r = _edit(e, [_c('velocity', 'defaultParams.lpfFrequency', 4000000)]);
    expect(r.cableChanges.single.newPolarity, 'unipolar');
    r = _edit(e, [_c('velocity', 'defaultParams.lpfFrequency', 4000000)]);
    expect(r.cableChanges, isEmpty);
    expect(r.errors, isEmpty);
    r = _edit(e, [
      _c(
        'velocity',
        'defaultParams.lpfFrequency',
        4000000,
        polarity: 'bipolar',
      ),
    ]);
    final cc = r.cableChanges.single;
    expect((cc.oldPolarity, cc.newPolarity), ('unipolar', 'bipolar'));
    expect(cc.oldAmount, cc.newAmount);
  });

  test('X and Y ignore a polarity', () {
    final e = _opened();
    _edit(e, [_c('y', 'defaultParams.lpfFrequency', 1000000)]);
    final r = _edit(e, [
      _c('y', 'defaultParams.lpfFrequency', 1000000, polarity: 'unipolar'),
    ]);
    expect(r.cableChanges, isEmpty);
    expect(r.errors, isEmpty);
  });

  test('amount 0 deletes; deleting a missing cable changes nothing', () {
    final e = _opened();
    var r = _edit(e, [_c('velocity', 'defaultParams.volume', 0)]);
    final cc = r.cableChanges.single;
    expect(cc.newAmount.toInt(), 0);
    expect(cc.newPolarity, '');
    r = _edit(e, [_c('velocity', 'defaultParams.volume', 0)]);
    expect(r.cableChanges, isEmpty);
    expect(r.errors, isEmpty);
  });

  test('an amount is clamped to the firmware\'s range', () {
    final e = _opened();
    final r = _edit(e, [_c('lfo1', 'cable.pitch', 1 << 31)]);
    expect(r.cableChanges.single.newAmount.toInt(), 1073741823);
  });

  test('unknown names and refused cables are errors; the rest applies', () {
    final e = _opened();
    final r = _edit(e, [
      _c('nothing', 'cable.pitch', 1000),
      _c('velocity', 'cable.localVolume', 1000),
      _c('envelope1', 'defaultParams.reverbAmount', 1000),
      _c('x', 'cable.pitch', 1000),
      _c('lfo1', 'cable.pitch', 1000, polarity: 'sideways'),
      _c('lfo1', 'defaultParams.pan', 1000),
    ]);
    expect(
      [for (final x in r.errors) x.name],
      [
        'nothing->cable.pitch',
        'velocity->cable.localVolume',
        'envelope1->defaultParams.reverbAmount',
        'x->cable.pitch',
        'lfo1->cable.pitch',
      ],
    );
    expect(r.cableChanges.single.cable.destination, 'defaultParams.pan');
  });

  test('the sound\'s state decides: no cable to the LPF while it is off', () {
    final e = _opened();
    final r = _edit(
      e,
      [_c('lfo1', 'defaultParams.lpfResonance', 1000000)],
      settings: {'lpfMode': pb.Value(text: 'Off')},
    );
    expect(r.errors.single.name, 'lfo1->defaultParams.lpfResonance');
  });

  test('a depth cable needs the cable it controls, and is named by it', () {
    final e = _opened();
    var r = _edit(e, [
      _c('lfo1', 'defaultParams.pan', 1000000, depthOf: 'velocity'),
    ]);
    expect(r.errors.single.name, 'lfo1->defaultParams.pan[velocity]');
    r = _edit(e, [
      _c('lfo1', 'defaultParams.volume', 1000000, depthOf: 'velocity'),
    ]);
    expect(r.errors, isEmpty);
    final cc = r.cableChanges.single;
    expect(cc.hasDepthOf(), isTrue);
    expect(cc.depthOf, 'velocity');
    expect(cc.cable.source, 'lfo1');
  });

  test('a disallowed cable kept from a file can only be deleted', () {
    final e = _opened(
      fileCables: [
        _c('envelope2', 'defaultParams.volume', 214748000, polarity: 'bipolar'),
      ],
    );
    var r = _edit(e, [_c('envelope2', 'defaultParams.volume', 300000000)]);
    expect(r.errors.single.name, 'envelope2->defaultParams.volume');
    expect(r.cableChanges, isEmpty);
    r = _edit(e, [
      _c('envelope2', 'defaultParams.volume', 214748000, polarity: 'unipolar'),
    ]);
    expect(r.errors, hasLength(1));
    // The same amount and no polarity: no change, no error.
    r = _edit(e, [_c('envelope2', 'defaultParams.volume', 214748000)]);
    expect(r.errors, isEmpty);
    expect(r.cableChanges, isEmpty);
    r = _edit(e, [_c('envelope2', 'defaultParams.volume', 0)]);
    expect(r.errors, isEmpty);
    expect(r.cableChanges.single.newAmount.toInt(), 0);
  });
}
