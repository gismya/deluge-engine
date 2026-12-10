import 'package:deluge_engine_gui/catalogue/catalogue.g.dart';
import 'package:material_ui/material_ui.dart';

/// The shortcut grid's places (spec-v2 §11.6), from the catalogue's `pad`
/// data: the firmware's `paramShortcutsForSounds`, its second layer and
/// `modSourceShortcuts`. x counts from the left (0-15), y from the bottom
/// (0-7). The mod sources sit in columns 14 and 15, beside the Settings
/// there; the pad view draws them as two columns of their own.

/// The first mod-source column's x.
const int kSourceColumn = 14;

String _place(int x, int y, int layer) => '$x,$y,$layer';

final Map<String, String> _sourceAt = {
  for (final s in patchSources)
    if (s.pad != null) _place(s.pad!.x, s.pad!.y, s.pad!.layer): s.name,
};

/// The Setting at pad ([x], [y]) on [layer] (1 or 2), or null. A transpose
/// and its cents share a pad: it edits the transpose, which comes first.
CatalogueSetting? padSettingAt(int x, int y, int layer) =>
    padSettingsAt(x, y, layer).firstOrNull;

final Map<String, List<CatalogueSetting>> _allAt = () {
  final at = <String, List<CatalogueSetting>>{};
  for (final s in catalogueSettings) {
    final p = s.pad;
    if (p != null) at.putIfAbsent(_place(p.x, p.y, p.layer), () => []).add(s);
  }
  return at;
}();

/// Every Setting at pad ([x], [y]) on [layer]: a transpose and its cents.
List<CatalogueSetting> padSettingsAt(int x, int y, int layer) =>
    _allAt[_place(x, y, layer)] ?? const [];

/// The mod source at pad ([x], [y]) on [layer], or null.
String? padSourceAt(int x, int y, int layer) => _sourceAt[_place(x, y, layer)];

/// Whether the Setting pad ([x], [y]) has a second layer.
bool hasSecondLayer(int x, int y) => padSettingAt(x, y, 2) != null;

/// Whether the source pad ([x], [y]) has a second layer (LFO 3, Env 3 ...).
bool sourceHasSecondLayer(int x, int y) => padSourceAt(x, y, 2) != null;

/// What a pad says: short, like the legend printed on the Deluge.
String padLabel(CatalogueSetting s) =>
    _byName[s.name] ?? _byLabel[s.label] ?? s.label;

const Map<String, String> _byName = {
  'defaultParams.reverbAmount': 'Reverb',
  'defaultParams.stutterRate': 'Stut',
  'stutter.direction': 'Stut dir',
  'modFXType': 'Mod FX',
  'clip.sequenceDirection': 'Dir',
  'unison.num': 'Unis',
  'defaultParams.compressorThreshold': 'Comp',
  'defaultParams.delayFeedback': 'Amount',
};

const Map<String, String> _byLabel = {
  'Synth Mode': 'Mode',
  'Volume': 'Vol',
  'Master transpose': 'Transp',
  'Transpose': 'Transp',
  'Vibrato': 'Vibr',
  'Octaves': 'Oct',
  'Lock Randomizer': 'Lock',
  'Velocity Spread': 'Vel spr',
  'Note Probability': 'Note %',
  'Frequency': 'Freq',
  'Resonance': 'Res',
  'LPF morph': 'Morph',
  'HPF Morph': 'Morph',
  'Bass Frequency': 'Bass Hz',
  'Treble Frequency': 'Treb Hz',
  'Pingpong': 'Ping',
  'Room Size': 'Room',
  'Damping': 'Damp',
  'Feedback': 'Fdbk',
  'Saturation': 'Satur',
  'Bitcrush': 'Crush',
  'Decimation': 'Decim',
  'Wavefold': 'Fold',
  'Noise level': 'Noise',
  'Volume ducking': 'Duck',
  'Attack': 'Atk',
  'Decay': 'Dec',
  'Sustain': 'Sus',
  'Release': 'Rel',
  'Wave-index': 'Wave',
  'Pulse Width': 'PW',
  'Retrigger phase': 'Phase',
  'Reverse': 'Rev',
  'Repeat Mode': 'Repeat',
  'Pitch/Speed': 'P/spd',
  'Interpolation': 'Interp',
  'Start-point': 'Start',
  'Destination': 'Dest',
  'Osc1 level': 'Level',
  'Osc2 level': 'Level',
  'FM Mod1 level': 'Level',
  'FM Mod2 level': 'Level',
  'Oscillator sync': 'Sync',
  'Priority': 'Prior',
  'Polyphony': 'Poly',
  'Max Voices': 'Voices',
  'Portamento': 'Porta',
  'Detune': 'Detune',
};

/// A pad whose item isn't a Setting: an action or the arp preset shortcut
/// (the catalogue's `not_settings`, spec-v2 §4.2). Its legend, what it does
/// on the Deluge, and whether the sound has it (Send is a Kit row's).
typedef PadAction = ({String label, String note, bool used});

typedef _Action = ({String label, String note, String? kitNote});

/// The action pads in `paramShortcutsForSounds` (`gui/ui/menus.cpp` at the
/// pin): `sample0/1RecorderMenu`, `file0/1SelectorMenu`,
/// `arpPresetModeMenu`, `editNameMenu`, and `sidechainSendMenu` (Kit only:
/// [_Action.kitNote]).
const Map<(int, int), _Action> _actions = {
  (0, 4): (
    label: 'Rec',
    note:
        'On the Deluge this pad records audio into oscillator 1. Not in the '
        'app.',
    kitNote: null,
  ),
  (1, 4): (
    label: 'Rec',
    note:
        'On the Deluge this pad records audio into oscillator 2. Not in the '
        'app.',
    kitNote: null,
  ),
  (0, 5): (
    label: 'File',
    note:
        "On the Deluge this pad opens oscillator 1's sample browser. The app "
        "doesn't load samples yet.",
    kitNote: null,
  ),
  (1, 5): (
    label: 'File',
    note:
        "On the Deluge this pad opens oscillator 2's sample browser. The app "
        "doesn't load samples yet.",
    kitNote: null,
  ),
  (11, 4): (
    label: 'Arp',
    note:
        'On the Deluge this pad opens the arp preset, which sets Arp mode, '
        'Note mode and Octave mode: set those in the module view '
        '(Arpeggiator).',
    kitNote: null,
  ),
  (11, 5): (
    label: 'Name',
    note: 'On the Deluge this pad renames the preset. Save as names it here.',
    kitNote: null,
  ),
  (10, 5): (
    label: 'Send',
    note:
        'On the Deluge this pad sends a Kit row to the sidechain. A Synth '
        "doesn't have it.",
    kitNote:
        'On the Deluge this pad sends this Kit row to the sidechain. Not in '
        'the app yet.',
  ),
};

/// The action at pad ([x], [y]) in a sound of [kind] (`SoundOpened.kind`),
/// or null.
PadAction? padActionAt(int x, int y, {String kind = ''}) {
  final a = _actions[(x, y)];
  if (a == null) return null;
  final kitOnly = a.kitNote != null;
  final kit = kind == 'kit';
  return (
    label: a.label,
    note: kitOnly && kit ? a.kitNote! : a.note,
    used: !kitOnly || kit,
  );
}

/// What a source pad says.
String padSourceLabel(String source) => switch (source) {
  'compressor' => 'Sidech',
  'aftertouch' => 'AftTch',
  'velocity' => 'Veloc',
  'random' => 'Rand',
  'note' => 'Note',
  'x' => 'MPE X',
  'y' => 'MPE Y',
  _ when source.startsWith('envelope') => 'Env ${source.substring(8)}',
  _ when source.startsWith('lfo') => 'LFO ${source.substring(3)}',
  _ => source,
};

const List<String> _heads = [
  'Sample 1',
  'Sample 2',
  'Osc 1',
  'Osc 2',
  'FM 1',
  'FM 2',
  'Master',
  'Voice',
  'Env 1 · LPF',
  'Env 2 · HPF',
  'Sidech · EQ',
  'Arp · EQ',
  'LFO 1 · FX',
  'LFO 2 · Rev',
  'Delay',
  'Random',
];

/// Column [x]'s head, on its [layer]; the oscillators are carriers in FM.
String padColumnHead(int x, {int layer = 1, bool fm = false}) {
  if (layer == 2) {
    switch (x) {
      case 8:
        return 'Env 3 · LPF';
      case 9:
        return 'Env 4 · HPF';
      case 12:
        return 'LFO 3 · FX';
      case 13:
        return 'LFO 4 · Rev';
    }
  }
  if (fm && (x == 2 || x == 3)) return 'Carrier ${x - 1}';
  return _heads[x];
}

// The Deluge's shortcut colours per pad, each column bottom up, as letters
// (the prototype's, muted to a stripe).
const List<String> _colours = [
  'SSSSSSSS',
  'SSSSSSSS',
  'OOOOOOON',
  'OOOOOOOO',
  'FF--FF-W',
  'FF--FFFG',
  'GGGGGRRR',
  'GGGGGRRR',
  'EEEEffff',
  'EEEEffff',
  'CCCCCCQQ',
  'AAAAAWQQ',
  'LLLXXXXX',
  'LLLVVVVV',
  'DDDDD---',
  '-GGG----',
];

const Map<String, Color> _hue = {
  'S': Color(0xFF5FAF6A),
  'O': Color(0xFF5E86D6),
  'N': Color(0xFF4A5FA8),
  'F': Color(0xFF9A72D0),
  'G': Color(0xFFD9A441),
  'R': Color(0xFFD0605A),
  'E': Color(0xFF5FAF6A),
  'f': Color(0xFFDB7A4A),
  'C': Color(0xFFE0B04A),
  'Q': Color(0xFFC867B5),
  'A': Color(0xFF86A8D8),
  'L': Color(0xFF9CCB9C),
  'X': Color(0xFFE08E45),
  'V': Color(0xFFD0605A),
  'D': Color(0xFF52B8C4),
  'W': Color(0xFFBFC3CA),
};

/// Pad ([x], [y])'s shortcut colour, or null for none.
Color? padHue(int x, int y) => _hue[_colours[x][y]];
