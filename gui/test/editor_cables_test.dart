import 'package:deluge_engine_gui/catalogue/cables.dart';
import 'package:deluge_engine_gui/catalogue/catalogue.g.dart';
import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:flutter_test/flutter_test.dart';

/// A subtractive sound with both filters on and the LFOs free.
Map<String, pb.Value> _sound([Map<String, String> over = const {}]) => {
  for (final e in {
    'mode': 'subtractive',
    'lpfMode': '24dB',
    'hpfMode': 'HPLadder',
    'lfo1.sync': '0:0',
    'lfo3.sync': '0:0',
    ...over,
  }.entries)
    e.key: pb.Value(text: e.value),
};

void main() {
  test('every state rule the catalogue holds is one the GUI knows', () {
    for (final r in cableStateRules) {
      expect(stateConditions, contains(r.firmware), reason: r.when);
    }
  });

  test('a cable key names source, destination and the cable it controls', () {
    expect(cableKey('lfo1', 'cable.pitch'), 'lfo1->cable.pitch');
    expect(
      cableKey('lfo1', 'defaultParams.volume', 'velocity'),
      'lfo1->defaultParams.volume[velocity]',
    );
    // The cable-row Settings go by the same key.
    expect(settingNamed('lfo1->cable.pitch'), isNotNull);
  });

  group('cableRefusal', () {
    final v = _sound();
    pb.Value? at(String n) => v[n];

    test('allows an envelope to the LPF frequency', () {
      expect(
        cableRefusal('envelope2', 'defaultParams.lpfFrequency', valueOf: at),
        isNull,
      );
    });

    test('refuses a source per voice to a setting per sound', () {
      expect(
        cableRefusal('envelope1', 'defaultParams.reverbAmount', valueOf: at),
        isNotNull,
      );
      expect(
        cableRefusal('lfo1', 'defaultParams.reverbAmount', valueOf: at),
        isNull,
      );
    });

    test('Volume takes every source but the envelopes (§5.3)', () {
      final sources = sourcesFor('defaultParams.volume', valueOf: at);
      expect(sources, containsAll(['velocity', 'lfo1', 'compressor']));
      expect(sources.where((s) => s.startsWith('envelope')), isEmpty);
    });

    test('MPE X never patches to pitch', () {
      expect(sourcesFor('cable.pitch', valueOf: at), isNot(contains('x')));
      expect(cableRefusal('x', 'cable.pitch', valueOf: at), isNotNull);
    });

    test('the volume targets the menu never makes are refused', () {
      for (final s in patchSources) {
        expect(
          cableRefusal(s.name, 'cable.volumePostFX', valueOf: at),
          isNotNull,
        );
      }
      expect(
        cableRefusal('compressor', 'cable.localVolume', valueOf: at),
        isNotNull,
      );
    });

    test('a name with the wrong source is unknown, never aliased', () {
      expect(
        cableRefusal('velocity', 'cable.localVolume', valueOf: at),
        isNotNull,
      );
    });

    test('follows the sound: filters off, FM, ringmod, a synced LFO', () {
      final off = _sound({'lpfMode': 'Off'});
      expect(
        cableRefusal(
          'envelope2',
          'defaultParams.lpfFrequency',
          valueOf: (n) => off[n],
        ),
        isNotNull,
      );
      final fm = _sound({'mode': 'fm'});
      expect(
        cableRefusal(
          'lfo1',
          'defaultParams.oscAPulseWidth',
          valueOf: (n) => fm[n],
        ),
        isNotNull,
      );
      expect(
        cableRefusal(
          'lfo1',
          'defaultParams.modulator1Amount',
          valueOf: (n) => fm[n],
        ),
        isNull,
      );
      expect(
        cableRefusal('lfo1', 'defaultParams.modulator1Amount', valueOf: at),
        isNotNull,
      );
      final ring = _sound({'mode': 'ringmod'});
      expect(
        cableRefusal(
          'lfo1',
          'defaultParams.oscAVolume',
          valueOf: (n) => ring[n],
        ),
        isNotNull,
      );
      final synced = _sound({'lfo1.sync': '1:7'});
      expect(
        cableRefusal(
          'envelope1',
          'defaultParams.lfo1Rate',
          valueOf: (n) => synced[n],
        ),
        isNotNull,
      );
      expect(
        cableRefusal('lfo3', 'defaultParams.lfo1Rate', valueOf: at),
        isNull,
      );
    });

    test('a depth cable: a source per sound controls any cable', () {
      expect(
        cableRefusal(
          'lfo1',
          'defaultParams.volume',
          depthOf: 'envelope2',
          valueOf: at,
        ),
        isNull,
      );
      expect(
        cableRefusal(
          'envelope1',
          'defaultParams.lpfFrequency',
          depthOf: 'velocity',
          valueOf: at,
        ),
        isNull,
      );
      expect(
        cableRefusal(
          'envelope1',
          'defaultParams.reverbAmount',
          depthOf: 'lfo1',
          valueOf: at,
        ),
        isNotNull,
      );
    });
  });

  test('new cables from x and y have no polarity; aftertouch is unipolar', () {
    expect(hasPolarity('x'), isFalse);
    expect(hasPolarity('lfo1'), isTrue);
    expect(defaultPolarity('aftertouch'), 'unipolar');
    expect(defaultPolarity('velocity'), 'bipolar');
  });

  test('destinations read as the menu names them', () {
    expect(
      destinationLabel('defaultParams.oscBPulseWidth'),
      'Osc 2 · Pulse Width',
    );
    expect(destinationLabel('defaultParams.lpfFrequency'), 'LPF · Frequency');
    expect(destinationLabel('cable.pitch'), 'Pitch');
    expect(destinationLabel('defaultParams.volume'), 'Volume');
  });
}
