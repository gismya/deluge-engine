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
}
