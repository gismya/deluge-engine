import 'package:deluge_engine_gui/backend/fake_editor.dart';
import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:fixnum/fixnum.dart';
import 'package:flutter_test/flutter_test.dart';

pb.SoundOpened _open(FakeEditor e, {String path = 'SYNTHS/Night Bass 2.XML'}) {
  final out = e.handle(
    pb.ToEngine(
      openSound: pb.OpenSound(
        path: path,
        name: 'Night Bass 2',
        sourcePath: path,
      ),
    ),
  );
  return out.single.soundOpened;
}

pb.SoundChanged _edit(
  FakeEditor e,
  Map<String, pb.Value> settings, {
  int seq = 1,
  bool drag = false,
}) {
  final out = e.handle(
    pb.ToEngine(
      edit: pb.Edit(
        seq: Int64(seq),
        drag: drag,
        settings: [
          for (final s in settings.entries)
            pb.SettingValue(name: s.key, value: s.value),
        ],
      ),
    ),
  );
  return out.single.soundChanged;
}

pb.Value _t(String s) => pb.Value(text: s);

Map<String, String> _hidden(List<pb.HiddenSetting> h) => {
  for (final x in h) x.name: x.reason,
};

void main() {
  test(
    'opening gives every Setting in the preset, hidden ones and options',
    () {
      final e = FakeEditor();
      final o = _open(e);
      expect(o.ok, isTrue);
      expect(o.name, 'Night Bass 2');
      expect(o.kind, 'synth');
      final names = {for (final v in o.values) v.name};
      expect(names, contains('defaultParams.lpfFrequency'));
      expect(names, isNot(contains('song.reverb.roomSize')));
      // Subtractive hides the FM modulators.
      expect(_hidden(o.hidden), contains('modulator1.transpose'));
      expect(_hidden(o.hidden), isNot(contains('osc1.type')));
      final types = o.options.firstWhere((x) => x.name == 'osc1.type');
      expect(types.choices.length, 12);
    },
  );

  test('an edit answers with its seq and every changed value', () {
    final e = FakeEditor();
    _open(e);
    final s = settingNamed('defaultParams.lpfResonance')!;
    final c = _edit(e, {
      'defaultParams.lpfResonance': numberValue(storedNumber(s, 30)),
    }, seq: 7);
    expect(c.seq.toInt(), 7);
    expect(c.changes.single.name, 'defaultParams.lpfResonance');
    expect(shownNumber(s, c.changes.single.newValue.number.toInt()), 30);
    expect(c.hiddenChanged, isFalse);
  });

  test('the filter mode Off hides its knobs, with the reason', () {
    final e = FakeEditor();
    _open(e);
    final c = _edit(e, {'lpfMode': _t('Off')});
    expect(c.hiddenChanged, isTrue);
    expect(_hidden(c.hidden)['defaultParams.lpfFrequency'], isNotEmpty);
  });

  test('FM hides the oscillator types and shows the modulators; a mode '
      'change resets the oscillator sync and releases the voices', () {
    final e = FakeEditor();
    _open(e);
    _edit(e, {'osc2.oscillatorSync': numberValue(1)});
    final c = _edit(e, {'mode': _t('fm')}, seq: 2);
    expect(c.voicesReleased, isTrue);
    final hidden = _hidden(c.hidden);
    expect(hidden, contains('osc1.type'));
    expect(hidden, isNot(contains('modulator1.transpose')));
    expect(
      c.changes.map((x) => x.name),
      containsAll(['mode', 'osc2.oscillatorSync']),
    );
  });

  test('Ringmod offers fewer oscillator types', () {
    final e = FakeEditor();
    _open(e);
    final c = _edit(e, {'mode': _t('ringmod')});
    final types = c.options.firstWhere((x) => x.name == 'osc1.type');
    expect(types.choices.map((x) => x.value), isNot(contains('sample')));
    expect(types.choices.length, 7);
  });

  test(
    'a hidden, read-only or unknown Setting is refused, the rest applies',
    () {
      final e = FakeEditor();
      _open(e);
      final c = _edit(e, {
        'modulator1.transpose': numberValue(5),
        'osc1.zone.startSamplePos': numberValue(10),
        'nope': numberValue(1),
        'osc1.transpose': numberValue(3),
      });
      expect(c.errors.map((x) => x.name), [
        'modulator1.transpose',
        'osc1.zone.startSamplePos',
        'nope',
      ]);
      expect(c.changes.single.name, 'osc1.transpose');
    },
  );

  test('a Setting the same edit makes visible is applied (spec-v2 §5.4)', () {
    final e = FakeEditor();
    _open(e);
    _edit(e, {'lpfMode': _t('Off')});
    final freq = settingNamed('defaultParams.lpfFrequency')!;
    final c = _edit(e, {
      'defaultParams.lpfFrequency': numberValue(storedNumber(freq, 40)),
      'lpfMode': _t('24dB'),
    }, seq: 2);
    expect(c.errors, isEmpty);
    expect(
      c.changes.map((x) => x.name),
      containsAll(['lpfMode', 'defaultParams.lpfFrequency']),
    );
    expect(shownNumber(freq, e.valueOf(freq.name)!.number.toInt()), 40);
  });

  test('a synth mode and an oscillator type it shows apply in one edit', () {
    final e = FakeEditor();
    final o = _open(e, path: 'SYNTHS/FM Bell.XML');
    expect(_hidden(o.hidden), contains('osc1.type'));
    final before = e.valueOf('osc1.type')!.text;
    final type = o.options
        .firstWhere((x) => x.name == 'osc1.type')
        .choices
        .map((x) => x.value)
        .firstWhere((v) => v != before);
    final c = _edit(e, {'mode': _t('subtractive'), 'osc1.type': _t(type)});
    expect(c.errors, isEmpty);
    expect(e.valueOf('osc1.type')!.text, type);
  });

  test('a mode change after the oscillator type it shows still applies', () {
    final e = FakeEditor();
    _open(e, path: 'SYNTHS/FM Bell.XML');
    // osc1.type is listed first, while FM still hides it.
    final c = _edit(e, {'osc1.type': _t('square'), 'mode': _t('subtractive')});
    expect(c.errors, isEmpty);
    expect(e.valueOf('mode')!.text, 'subtractive');
    expect(e.valueOf('osc1.type')!.text, 'square');
  });

  for (final order in const [
    ['osc1.type', 'mode'],
    ['mode', 'osc1.type'],
  ]) {
    test('from a Sample oscillator, ${order.join(' and ')} to FM apply in one '
        'edit', () {
      final e = FakeEditor();
      _open(e);
      // A Sample oscillator hides the synth mode.
      final sample = _edit(e, {'osc1.type': _t('sample')}, seq: 2);
      expect(_hidden(sample.hidden), contains('mode'));
      final values = {'osc1.type': _t('square'), 'mode': _t('fm')};
      final c = _edit(e, {for (final n in order) n: values[n]!}, seq: 3);
      expect(c.errors, isEmpty);
      expect(e.valueOf('mode')!.text, 'fm');
      expect(e.valueOf('osc1.type')!.text, 'square');
    });
  }

  test('the first pass is the catalogue\'s changesShown (E43)', () {
    expect(
      FakeEditor.showsFirst,
      containsAll([
        'mode',
        'osc1.type',
        'osc2.type',
        'lpfMode',
        'hpfMode',
        'modFXType',
        'arpeggiator.arpMode',
        'polyphonic',
      ]),
    );
    expect(FakeEditor.showsFirst, isNot(contains('defaultParams.modFXDepth')));
  });

  test('a Setting a Mod-FX type, the arp or polyphony shows applies when '
      'listed first', () {
    final e = FakeEditor();
    _open(e);
    expect(e.valueOf('modFXType')!.text, 'none');
    final depth = settingNamed('defaultParams.modFXDepth')!;
    final c = _edit(e, {
      'defaultParams.modFXDepth': numberValue(storedNumber(depth, 30)),
      'maxVoices': numberValue(5),
      'modFXType': _t('chorus'),
      'polyphonic': _t('poly'),
    }, seq: 2);
    expect(c.errors, isEmpty);
    expect(shownNumber(depth, e.valueOf(depth.name)!.number.toInt()), 30);
    expect(e.valueOf('maxVoices')!.number.toInt(), 5);
  });

  for (final (order, wins, refused) in const [
    (['osc1.type', 'mode'], 'osc1.type', 'mode'),
    (['mode', 'osc1.type'], 'mode', 'osc1.type'),
  ]) {
    test('of two Settings that can\'t both hold, the one listed first wins '
        '(${order.join(', ')})', () {
      final e = FakeEditor();
      _open(e);
      // A Sample oscillator hides the synth mode; ring mod offers no Sample.
      final values = {'osc1.type': _t('sample'), 'mode': _t('ringmod')};
      final c = _edit(e, {for (final n in order) n: values[n]!}, seq: 2);
      expect(e.valueOf(wins)!.text, values[wins]!.text);
      expect(e.valueOf(refused)!.text, isNot(values[refused]!.text));
      expect(c.errors.map((x) => x.name), [refused]);
    });
  }

  test('a value out of range is clamped', () {
    final e = FakeEditor();
    _open(e);
    final c = _edit(e, {'unison.num': numberValue(40)});
    expect(c.changes.single.newValue.number.toInt(), 8);
  });

  test('a cable row edits its cable', () {
    final e = FakeEditor();
    _open(e);
    final out = e.handle(
      pb.ToEngine(
        edit: pb.Edit(
          seq: Int64(3),
          cables: [
            pb.PatchCable(
              cable: pb.Cable(source: 'lfo1', destination: 'cable.pitch'),
              amount: Int64(214748 * 10),
            ),
          ],
        ),
      ),
    );
    final c = out.single.soundChanged;
    expect(c.cableChanges.single.cable.source, 'lfo1');
    expect(c.cableChanges.single.oldAmount.toInt(), 0);
    expect(c.cableChanges.single.newAmount.toInt(), 214748 * 10);
  });

  test('an FX-named path opens an FM sound', () {
    final e = FakeEditor();
    final o = _open(e, path: 'SYNTHS/FM Bell.XML');
    final mode = o.values.firstWhere((v) => v.name == 'mode');
    expect(mode.value.text, 'fm');
  });

  test('an edit with no sound open is an error', () {
    final e = FakeEditor();
    final out = e.handle(pb.ToEngine(edit: pb.Edit(seq: Int64(1))));
    expect(out.single.error.command, 'edit');
  });
}
