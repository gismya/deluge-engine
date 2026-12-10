import 'package:deluge_engine_gui/catalogue/catalogue.g.dart';
import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:fixnum/fixnum.dart';
import 'package:flutter_test/flutter_test.dart';

CatalogueSetting _s(String name) => settingNamed(name)!;

pb.Value _n(int n) => pb.Value(number: Int64(n));

void main() {
  group('shown values (spec-v2 §5.3, the catalogue display kinds)', () {
    test('std50 shows int32 as 0..50', () {
      final s = _s('defaultParams.lpfFrequency');
      expect(shownNumber(s, -2147483648), 0);
      expect(shownNumber(s, 2147483647), 50);
      expect(shownNumber(s, 0), 25);
    });

    test('half50 shows 0..INT32_MAX as 0..50', () {
      final s = _s('defaultParams.oscAPulseWidth');
      expect(shownNumber(s, 0), 0);
      expect(shownNumber(s, 2147483647), 50);
    });

    test('pan25 shows int32 as -25..25', () {
      final s = _s('defaultParams.pan');
      expect(shownNumber(s, -2147483648), -25);
      expect(shownNumber(s, 0), 0);
      expect(shownNumber(s, 2147483647), 25);
      expect(formatNumber(s, storedNumber(s, -12)), '-12');
      expect(formatNumber(s, storedNumber(s, 5)), '+5');
    });

    test('std50, half50 and pan25 store what the firmware stores', () {
      // value_scaling.cpp's computeFinalValueFor* functions.
      final std = _s('defaultParams.lpfFrequency');
      expect(storedNumber(std, 25), -23);
      expect(storedNumber(std, 0), -2147483648);
      final half = _s('defaultParams.oscAPulseWidth');
      expect(storedNumber(half, 25), 1073741812);
      expect(storedNumber(half, 1), 42949672);
      expect(storedNumber(half, 0), 0);
      expect(storedNumber(half, 50), 2147483647);
      final pan = _s('defaultParams.pan');
      expect(storedNumber(pan, 10), 858993440);
      expect(storedNumber(pan, -24), -2061584256);
      expect(storedNumber(pan, -25), -2147483648);
    });

    test('std50_named scales as std50 and shows its option label', () {
      // Rhythm (#210): stored as std50, each step's stored value named.
      final names = ['Off', for (var i = 1; i <= 50; i++) 'Pattern $i'];
      final rhythm = CatalogueSetting(
        name: 'defaultParams.rhythm',
        label: 'Rhythm',
        menuPath: const ['Arpeggiator', 'Rhythm'],
        storedIn: 'unpatched',
        route: 'unpatched',
        valueType: 'number',
        display: 'std50_named',
        min: -2147483648,
        max: 2147483647,
        displayMin: 0,
        displayMax: 50,
        options: [
          for (var v = 0; v <= 50; v++)
            CatalogueOption(
              storedNumber(_s('defaultParams.lpfFrequency'), v),
              names[v],
            ),
        ],
      );
      expect(storedNumber(rhythm, 25), -23);
      expect(storedNumber(rhythm, 0), -2147483648);
      expect(storedNumber(rhythm, 50), 2147483647);
      expect(shownNumber(rhythm, -23), 25);
      expect(shownNumber(rhythm, 2147483647), 50);
      expect(formatNumber(rhythm, -2147483648), 'Off');
      expect(formatNumber(rhythm, storedNumber(rhythm, 7)), 'Pattern 7');
      // A stored value between two steps shows the nearest step's name.
      expect(formatNumber(rhythm, storedNumber(rhythm, 7) + 1000), 'Pattern 7');
      expect(isChoice(rhythm), isFalse);
    });

    test('knob128 is stored >> 24', () {
      final s = _s('audioCompressor.ratio');
      expect(shownNumber(s, 64 << 24), 64);
      expect(storedNumber(s, 64), 64 << 24);
      // 128 << 24 doesn't fit an int32: the top is kept at the stored max.
      expect(storedNumber(s, 128), 2147483647);
    });

    test('phase is (uint32)stored / 11930464, -1 off', () {
      final s = _s('osc1.retrigPhase');
      expect(shownNumber(s, -1), -1);
      expect(formatNumber(s, -1), 'Off');
      expect(shownNumber(s, 90 * 11930464), 90);
      // 270 degrees is negative in the file.
      expect(shownNumber(s, -1073742016), 270);
      expect(storedNumber(s, 270), -1073742016);
      expect(storedNumber(s, -1), -1);
    });

    test('midi_channel is stored + 1, 255 off', () {
      final s = _s('midiOutput.channel');
      expect(shownNumber(s, 0), 1);
      expect(shownNumber(s, 15), 16);
      expect(shownNumber(s, 255), 0);
      expect(formatNumber(s, 255), 'Off');
      expect(storedNumber(s, 0), 255);
      expect(storedNumber(s, 3), 2);
    });

    test("Max Voices' 127 shows as 0, and 0 sets 127", () {
      final s = _s('maxVoices');
      expect(shownNumber(s, 127), 0);
      expect(shownNumber(s, 8), 8);
      expect(storedNumber(s, 0), 127);
      expect(shownRange(s), (0, 16));
    });

    test("a rate_table shows the nearest table entry's index", () {
      final s = _s('sidechain.attack');
      final table = s.displayTable!;
      expect(table, hasLength(51));
      expect(shownNumber(s, table[7]), 7);
      expect(shownNumber(s, table[7] + 1), 7);
      expect(storedNumber(s, 7), table[7]);
    });

    test('a cable amount shows as -50.00..+50.00', () {
      final s = _s('lfo1->cable.pitch');
      expect(formatNumber(s, 0), '0.00');
      expect(formatNumber(s, storedNumber(s, 1800)), '+18.00');
      expect(formatNumber(s, storedNumber(s, -5000)), '-50.00');
      expect(shownNumber(s, 1073741823), 5000);
    });

    test('every shown value of every number Setting round-trips', () {
      for (final s in catalogueSettings) {
        if (s.valueType != 'number' || s.options != null) continue;
        final range = shownRange(s);
        if (range == null) continue;
        final (lo, hi) = range;
        // Every value of short ranges, a sample of long ones.
        final step = (hi - lo) > 200 ? (hi - lo) ~/ 97 : 1;
        for (var v = lo; v <= hi; v += step) {
          final stored = storedNumber(s, v);
          if (s.display == 'knob128' && v == 128) continue;
          expect(shownNumber(s, stored), v, reason: '${s.name} shown $v');
          if (s.min != null) {
            final inMap = s.displayMap?.containsKey(stored) ?? false;
            expect(
              inMap || (stored >= s.min! && stored <= s.max!),
              isTrue,
              reason: '${s.name} stored $stored for $v',
            );
          }
        }
      }
    });

    test('a step moves the shown value by one and stays in range', () {
      final s = _s('defaultParams.lpfFrequency');
      expect(shownNumber(s, steppedStored(s, storedNumber(s, 18), 1)), 19);
      expect(shownNumber(s, steppedStored(s, storedNumber(s, 50), 1)), 50);
      expect(shownNumber(s, steppedStored(s, storedNumber(s, 0), -1)), 0);
    });
  });

  group('choices', () {
    test("the Engine's options win, and labels come from them", () {
      final s = _s('osc1.type');
      final engine = [
        pb.OptionChoice(value: 'sine', label: 'Sine'),
        pb.OptionChoice(value: 'saw', label: 'Saw'),
      ];
      expect(choicesFor(s, engine).map((c) => c.label), ['Sine', 'Saw']);
      expect(formatValue(s, pb.Value(text: 'saw'), engine), 'Saw');
    });

    test('without Engine options the catalogue options are used', () {
      final s = _s('voicePriority');
      expect(choicesFor(s, null).map((c) => c.value), ['0', '1', '2']);
      expect(formatValue(s, _n(2), null), 'High');
      expect(isSelected(_n(2), choicesFor(s, null)[2]), isTrue);
    });
  });
}
