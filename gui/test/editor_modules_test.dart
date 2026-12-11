import 'package:deluge_engine_gui/catalogue/catalogue.g.dart';
import 'package:deluge_engine_gui/editor/modules.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the groups are the prototype C ones, in order (spec-v2 §11.3)', () {
    expect(editorGroups, [
      'Sources',
      'Filters',
      'Modulation',
      'Play',
      'FX',
      'Output',
    ]);
    for (final m in editorModules) {
      expect(editorGroups, contains(m.group));
    }
  });

  test('every Setting in the preset is in exactly one module', () {
    for (final s in catalogueSettings) {
      final homes = [
        for (final m in editorModules)
          if (m.settings.contains(s)) m.key,
      ];
      expect(
        homes,
        hasLength(
          s.notInPreset || isOnTheWaveform(s) || isInTheDx7View(s) ? 0 : 1,
        ),
        reason: '${s.name} is in $homes',
      );
    }
  });

  test('the DX7 voice is no row, its engine version is (E54)', () {
    final names = {
      for (final m in editorModules)
        for (final s in m.settings) s.name,
    };
    expect(names, isNot(contains('osc1.dx7patch.algorithm')));
    expect(names, isNot(contains('osc1.dx7patch.op3.outputLevel')));
    expect(names, isNot(contains('osc1.dx7randomdetune')));
    expect(names, contains('osc1.dx7enginemode'));
  });

  test('the Song reverb, bend ranges and play direction are left out', () {
    final names = {
      for (final m in editorModules)
        for (final s in m.settings) s.name,
    };
    expect(names, isNot(contains('song.reverb.roomSize')));
    expect(names, isNot(contains('clip.bendRange')));
    expect(names, contains('defaultParams.reverbAmount'));
  });

  test('a module keeps the menu order and names its sections', () {
    final filters = moduleNamed('Filters')!;
    expect(filters.settings.first.name, 'lpfMode');
    expect(sectionOf(filters.settings.first), 'Lpf');
    expect(sectionOf(settingByName('filterRoute')!), isNull);
    expect(moduleFor('osc2.type')!.key, 'Oscillator 2');
    expect(moduleFor('defaultParams.noiseVolume')!.key, 'Mixer');
    // The Mixer's own levels come before the noise it borrows from FX.
    expect(
      moduleNamed('Mixer')!.settings.last.name,
      'defaultParams.noiseVolume',
    );
  });

  test('a transpose pair reads Transpose and Cents', () {
    expect(rowLabel(settingByName('transpose')!), 'Transpose');
    expect(rowLabel(settingByName('cents')!), 'Cents');
    expect(rowLabel(settingByName('lpfMode')!), 'Mode');
  });
}
