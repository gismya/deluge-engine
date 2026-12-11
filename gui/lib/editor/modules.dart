import 'package:deluge_engine_gui/catalogue/catalogue.g.dart';
import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:material_ui/material_ui.dart';

/// The module list's groups (spec-v2 §11.3, the prototype's C).
const List<String> editorGroups = [
  'Sources',
  'Filters',
  'Modulation',
  'Play',
  'FX',
  'Output',
];

/// One module of the list: its Settings, from the catalogue, in menu order.
class EditorModule {
  const EditorModule({
    required this.key,
    required this.title,
    required this.group,
    required this.icon,
    required this.settings,
  });

  final String key;
  final String title;
  final String group;
  final IconData icon;
  final List<CatalogueSetting> settings;
}

/// Which module a Setting is in, by the catalogue's menu place.
class _Rule {
  const _Rule(this.key, this.title, this.group, this.icon, this.test);
  final String key;
  final String title;
  final String group;
  final IconData icon;
  final bool Function(CatalogueSetting s) test;
}

bool _top(CatalogueSetting s, String top) => s.menuPath.first == top;

bool _under(CatalogueSetting s, String top, String second) =>
    s.menuPath.length > 1 && _top(s, top) && s.menuPath[1] == second;

final List<_Rule> _rules = [
  _Rule(
    'Synth mode',
    'Synth mode',
    'Sources',
    Icons.tune_rounded,
    (s) => s.name == 'mode',
  ),
  for (final n in [1, 2])
    _Rule(
      'Oscillator $n',
      'Oscillator $n',
      'Sources',
      Icons.waves_rounded,
      (s) => _top(s, 'Oscillator $n'),
    ),
  for (final n in [1, 2])
    _Rule(
      'FM mod $n',
      'FM modulator $n',
      'Sources',
      Icons.waves_rounded,
      (s) => _top(s, 'FM mod $n'),
    ),
  _Rule(
    'Mixer',
    'Mixer',
    'Sources',
    Icons.merge_type_rounded,
    (s) => _top(s, 'Osc mixer') || s.name == 'defaultParams.noiseVolume',
  ),
  _Rule(
    'Filters',
    'Filters',
    'Filters',
    Icons.filter_alt_outlined,
    (s) => _top(s, 'Filters'),
  ),
  for (final n in [1, 2, 3, 4])
    _Rule(
      'Envelope $n',
      n == 1 ? 'Envelope 1  ·  amp' : 'Envelope $n',
      'Modulation',
      Icons.show_chart_rounded,
      (s) => _top(s, 'Envelope $n'),
    ),
  for (final n in [1, 2, 3, 4])
    _Rule(
      'LFO $n',
      'LFO $n  ·  ${n.isOdd ? 'per sound' : 'per voice'}',
      'Modulation',
      Icons.waves_outlined,
      (s) => _top(s, 'LFO $n'),
    ),
  // Every cable (spec-v2 §11.5): no Settings of its own.
  _Rule(
    'Patch cables',
    'Patch cables',
    'Modulation',
    Icons.cable_rounded,
    (s) => false,
  ),
  _Rule(
    'Master',
    'Master',
    'Play',
    Icons.volume_up_outlined,
    (s) => _top(s, 'Master') && s.name != 'mode',
  ),
  _Rule(
    'Voice',
    'Voice and unison',
    'Play',
    Icons.people_outline_rounded,
    (s) => _top(s, 'Voice'),
  ),
  _Rule(
    'Arpeggiator',
    'Arpeggiator',
    'Play',
    Icons.stairs_outlined,
    (s) => _top(s, 'Arpeggiator'),
  ),
  _Rule(
    'Randomizer',
    'Randomizer',
    'Play',
    Icons.casino_outlined,
    (s) => _top(s, 'Randomizer'),
  ),
  for (final g in ['EQ', 'Distortion', 'Mod-FX', 'Delay', 'Stutter'])
    _Rule(g, g, 'FX', Icons.auto_awesome_outlined, (s) => _under(s, 'FX', g)),
  _Rule(
    'Reverb',
    'Reverb send',
    'FX',
    Icons.blur_on_rounded,
    (s) => _under(s, 'FX', 'Reverb'),
  ),
  _Rule(
    'Compressor',
    'Compressor',
    'FX',
    Icons.compress_rounded,
    (s) => _top(s, 'Compressor'),
  ),
  _Rule(
    'Sidechain',
    'Sidechain',
    'FX',
    Icons.compare_arrows_rounded,
    (s) => _top(s, 'Sidechain'),
  ),
  _Rule(
    'MIDI',
    'MIDI out',
    'Output',
    Icons.settings_input_svideo_rounded,
    (s) => _top(s, 'MIDI'),
  ),
];

/// Every module, in list order. The Settings not in the preset (the Song's
/// reverb, the clip's bend ranges and play direction) are left out (§11.4).
final List<EditorModule> editorModules = _modulesOf(catalogueSettings);

/// A Kit drum's modules (spec-v2 §13.1): a Synth's, with the Kit-row items
/// in theirs (Arpeggiator, Sidechain, MIDI out); one that replaces a sound
/// Setting takes its place. Synth-only Settings stay, and the Engine reports
/// them hidden ("Not in a Kit drum"). The drum's name is the drum bar's.
final List<EditorModule> drumModules = _modulesOf([
  for (final s in catalogueSettings)
    catalogueKitRowSettings
            .where((r) => r.replaces && r.name == s.name)
            .firstOrNull ??
        s,
  for (final r in catalogueKitRowSettings)
    if (!r.replaces && r.name != 'name') r,
]);

List<EditorModule> _modulesOf(List<CatalogueSetting> settings) => [
  for (final r in _rules)
    EditorModule(
      key: r.key,
      title: r.title,
      group: r.group,
      icon: r.icon,
      settings: _ownMenuFirst([
        for (final s in settings)
          if (!s.notInPreset &&
              !isOnTheWaveform(s) &&
              !isInTheDx7View(s) &&
              r.test(s) &&
              _firstRule(s) == r)
            s,
      ]),
    ),
];

/// E53's sample Settings that are no row: an oscillator's file, its range
/// count and its four markers, which the sample panel shows on the
/// sample's waveform (spec-v2 §13.2).
bool isOnTheWaveform(CatalogueSetting s) =>
    s.route == 'sample_file' || s.route == 'loop_point';

/// E54's DX7 voice: its 147 parameter Settings (`osc1.dx7patch.*`, the
/// random detune) are no rows. G33 shows them in the DX7 view: the voice,
/// the algorithm, six operator tiles and the LFO (spec-v2 §13.4). The engine
/// version stays a row.
bool isInTheDx7View(CatalogueSetting s) =>
    s.route == 'dx7' && !s.name.endsWith('.dx7enginemode');

/// Kit FX's groups (spec-v2 §13.1, the prototype's kit-fx).
const List<String> kitFxGroups = ['Kit', 'Filters', 'FX'];

/// Kit FX's modules (spec-v2 §13.1): the Kit FX menu's Master, the Kit
/// arpeggiator, Filters, EQ, Delay, Reverb send, Mod-FX, Distortion,
/// Stutter, Compressor and Sidechain. What a Kit file doesn't hold (the
/// clip's arpeggiator mode, the Song's reverb) is left out.
final List<EditorModule> kitFxModules = [
  for (final (key, title, group, icon, test)
      in <(String, String, String, IconData, bool Function(CatalogueSetting))>[
        (
          'Master',
          'Master',
          'Kit',
          Icons.volume_up_outlined,
          (s) => _top(s, 'Master'),
        ),
        (
          'Kit arpeggiator',
          'Kit arpeggiator',
          'Kit',
          Icons.stairs_outlined,
          (s) => _top(s, 'Kit Arpeggiator'),
        ),
        (
          'Filters',
          'Filters',
          'Filters',
          Icons.filter_alt_outlined,
          (s) => _top(s, 'Filters'),
        ),
        for (final (g, title) in const [
          ('EQ', 'EQ'),
          ('Delay', 'Delay'),
          ('Reverb', 'Reverb send'),
          ('Mod-FX', 'Mod-FX'),
          ('Distortion', 'Distortion'),
          ('Stutter', 'Stutter'),
        ])
          (
            g,
            title,
            'FX',
            Icons.auto_awesome_outlined,
            (s) => _under(s, 'FX', g),
          ),
        (
          'Compressor',
          'Compressor',
          'FX',
          Icons.compress_rounded,
          (s) => _top(s, 'Compressor'),
        ),
        (
          'Sidechain',
          'Sidechain',
          'FX',
          Icons.compare_arrows_rounded,
          (s) => _top(s, 'Sidechain'),
        ),
      ])
    EditorModule(
      key: key,
      title: title,
      group: group,
      icon: icon,
      settings: [
        for (final s in catalogueKitFxSettings)
          if (!s.notInPreset && test(s)) s,
      ],
    ),
];

/// [settings] with those from the module's own menu first, in menu order,
/// then the ones it borrows (the Mixer's noise level, from FX).
List<CatalogueSetting> _ownMenuFirst(List<CatalogueSetting> settings) {
  if (settings.isEmpty) return settings;
  final counts = <String, int>{};
  for (final s in settings) {
    counts[s.menuPath.first] = (counts[s.menuPath.first] ?? 0) + 1;
  }
  final own = counts.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
  return [
    for (final s in settings)
      if (s.menuPath.first == own) s,
    for (final s in settings)
      if (s.menuPath.first != own) s,
  ];
}

_Rule? _firstRule(CatalogueSetting s) {
  for (final r in _rules) {
    if (r.test(s)) return r;
  }
  return null;
}

/// The stretch goal's group (spec-v2 §15), shown with `try_unsaved` only.
const String notSavedGroup = 'Not saved';

/// The Not saved group's modules (spec-v2 §15): the Song's reverb with its
/// sidechain, and the clip's two bend ranges ([isNotSaved]). They sit apart
/// from [editorModules], so the hidden count and the cable lists leave them
/// out.
final List<EditorModule> notSavedModules = [
  EditorModule(
    key: 'Song reverb',
    title: 'Song reverb',
    group: notSavedGroup,
    icon: Icons.blur_on_rounded,
    settings: [
      for (final s in catalogueSettings)
        if (isNotSaved(s) && s.name.startsWith('song.reverb.')) s,
    ],
  ),
  EditorModule(
    key: 'Bend range',
    title: 'Bend range',
    group: notSavedGroup,
    icon: Icons.swap_vert_rounded,
    settings: [
      for (final s in catalogueSettings)
        if (isNotSaved(s) && s.name.startsWith('clip.')) s,
    ],
  ),
];

final Map<String, EditorModule> _moduleByKey = {
  for (final m in [...editorModules, ...notSavedModules]) m.key: m,
};

final Map<String, EditorModule> _moduleBySetting = {
  for (final m in [...editorModules, ...notSavedModules])
    for (final s in m.settings) s.name: m,
};

/// The module called [key].
EditorModule? moduleNamed(String key) => _moduleByKey[key];

/// The module Setting [name] is in.
EditorModule? moduleFor(String name) => _moduleBySetting[name];

/// The catalogue's Setting called [name].
CatalogueSetting? settingByName(String name) => settingNamed(name);

/// The menu levels between a Setting's module and its item (`Lpf`,
/// `Pattern`), or null when it sits at the module's top. [inModule] is the
/// module it shows in (Kit FX's names are a Synth's too).
String? sectionOf(CatalogueSetting s, {EditorModule? inModule}) {
  if (s.menuPath.length < 3) return null;
  final module = inModule ?? moduleFor(s.name);
  // An FX module, and the Song reverb, is the second level already.
  final second =
      module != null &&
      (module.group == 'FX' || module.key == 'Song reverb') &&
      _top(s, 'FX');
  final from = second ? 2 : 1;
  final levels = s.menuPath.sublist(from, s.menuPath.length - 1);
  return levels.isEmpty ? null : levels.join(' › ');
}

/// A Setting's name on its row. A transpose is two Settings with one menu
/// item, so they read Transpose and Cents.
String rowLabel(CatalogueSetting s) => switch (s.display) {
  _ when isInTheDx7View(s) => dx7Label(s),
  'semitones' => 'Transpose',
  'cents' => 'Cents',
  _ => s.label,
};

/// The DX7 Setting [s]'s row label: its DX7 parameter name in words
/// (`op3.outputLevel`: Output level, `lfoSpeed`: LFO speed), as spec-v2
/// §13.4 names them, not the firmware's menu's.
String dx7Label(CatalogueSetting s) {
  final last = s.name.split('.').last;
  const named = {
    'algorithm': 'Algorithm',
    'feedback': 'Feedback',
    'oscKeySync': 'Osc key sync',
    'dx7randomdetune': 'Random detune',
    'lfoSpeed': 'LFO speed',
    'lfoDelay': 'LFO delay',
    'lfoPitchModDepth': 'LFO pitch mod depth',
    'lfoAmpModDepth': 'LFO amp mod depth',
    'lfoWaveform': 'LFO wave',
    'lfoKeySync': 'LFO key sync',
    'oscMode': 'Frequency mode',
    'freqCoarse': 'Frequency coarse',
    'freqFine': 'Frequency fine',
  };
  if (named[last] case final n?) return n;
  // camelCase and digits to words: rateScaling → Rate scaling, rate1 →
  // Rate 1.
  final words = last
      .replaceAllMapped(RegExp(r'([a-z])([A-Z0-9])'), (m) => '${m[1]} ${m[2]}')
      .toLowerCase();
  return words[0].toUpperCase() + words.substring(1);
}
