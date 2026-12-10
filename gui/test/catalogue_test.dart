// The generated catalogue table (E40, spec-v2 §4.1): gui/lib/catalogue/catalogue.g.dart, written by
// tools/sound_catalogue.py from the firmware.
import 'package:deluge_engine_gui/catalogue/catalogue.g.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('every Setting has one name', () {
    final names = catalogueSettings.map((s) => s.name).toList();
    expect(names.toSet().length, names.length);
    expect(names, containsAll(['osc1.type', 'defaultParams.lpfFrequency', 'arpeggiator.arpMode', 'lpfMode']));
  });

  test('choices carry their stored values', () {
    final lpf = catalogueSettings.firstWhere((s) => s.name == 'lpfMode');
    expect(lpf.options!.first.value, '12dB');
    expect(lpf.options!.last.value, 'Off');
  });

  test('cable destinations have unique names and pads come from the firmware', () {
    final names = cableDestinations.map((d) => d.name).toList();
    expect(names.toSet().length, names.length);
    final volume = catalogueSettings.firstWhere((s) => s.name == 'defaultParams.volume');
    expect([volume.pad!.x, volume.pad!.y, volume.pad!.layer], [6, 0, 1]);
    expect(patchSources.firstWhere((s) => s.name == 'lfo1').global, isTrue);
  });

  test('a Setting keeps its display map and stored parts', () {
    final maxVoices = catalogueSettings.firstWhere((s) => s.name == 'maxVoices');
    expect(maxVoices.displayMap, {127: 0});
    final arpSync = catalogueSettings.firstWhere((s) => s.name == 'arpeggiator.sync');
    expect(arpSync.stores, ['arpeggiator.syncType', 'arpeggiator.syncLevel']);
    expect(catalogueSettings.firstWhere((s) => s.name == 'osc1.type').displayMap, isNull);
  });

  test('the arp rhythm is a std50 param that names its pattern (#210)', () {
    final rhythm = catalogueSettings.firstWhere((s) => s.name == 'defaultParams.rhythm');
    expect(rhythm.display, 'std50_named');
    expect([rhythm.min, rhythm.max, rhythm.displayMin, rhythm.displayMax], [-2147483648, 2147483647, 0, 50]);
    expect(rhythm.options, hasLength(51));
    expect(rhythm.options!.first.value, -2147483648);
    expect(rhythm.options!.first.label, 'None');
    expect(rhythm.options![3].value, 3 * 85899345 - 2147483648);
    expect(rhythm.options![3].label, '0-0');
    expect(rhythm.options!.last.value, 2147483647);
  });
}
