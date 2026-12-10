import 'package:deluge_engine_gui/catalogue/catalogue.g.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:fixnum/fixnum.dart';

/// Values as the Deluge shows them (spec-v2 §5.3), from the catalogue's
/// display kinds (`tools/sound_catalogue.py`'s docstring). A Setting's value
/// is what the file stores; the editor shows and steps the menu's value.

const int _int32Min = -2147483648;
const int _int32Max = 2147483647;
const int _two31 = 2147483648;

/// 2^32 / 50, the firmware's step for a 0..50 knob.
const int _std50Step = 85899345;

/// 2^31 / 25, the firmware's pan step (`computeFinalValueForPan`: 2^31 / 50 * 2).
const int _pan25Step = 42949672 * 2;

/// Degrees to the stored phase.
const int _phaseStep = 11930464;

/// A cable amount's full scale (2^30) and its menu's (±50.00 as ±5000).
const int _cableFull = 1073741824;
const int _cableMenu = 5000;

final Map<String, CatalogueSetting> _byName = {
  for (final s in catalogueSettings) s.name: s,
};

/// The catalogue's Setting called [name], or null.
CatalogueSetting? settingNamed(String name) => _byName[name];

/// How [s] scales: the items not in the preset hold the menu's own value, and
/// `std50_named` (Rhythm) scales as `std50`.
String _kind(CatalogueSetting s) =>
    s.notInPreset ? 'int' : (s.display == 'std50_named' ? 'std50' : s.display);

/// What the Deluge's menu shows for [stored].
int shownNumber(CatalogueSetting s, int stored) {
  final mapped = s.displayMap?[stored];
  if (mapped != null) return mapped;
  return switch (_kind(s)) {
    'std50' => ((stored + _two31) * 50 + _two31) >> 32,
    'half50' => (stored * 50 + (1 << 30)) >> 31,
    'pan25' => (stored * 50 + _two31) >> 32,
    'cable' => (stored * _cableMenu + (1 << 29)) >> 30,
    'knob128' => stored >> 24,
    'phase' => (stored & 0xFFFFFFFF) ~/ _phaseStep,
    'midi_channel' => stored + 1,
    'rate_table' => _nearestEntry(s.displayTable, stored),
    _ => stored,
  };
}

/// The index of [table]'s entry nearest [stored] ([stored] itself without a
/// table).
int _nearestEntry(List<int>? table, int stored) {
  if (table == null || table.isEmpty) return stored;
  var best = 0;
  for (var i = 1; i < table.length; i++) {
    if ((table[i] - stored).abs() < (table[best] - stored).abs()) best = i;
  }
  return best;
}

/// The stored value that shows as [shown], [shown] first held to
/// [shownRange].
int storedNumber(CatalogueSetting s, int shown) {
  final range = shownRange(s);
  final v = range == null ? shown : shown.clamp(range.$1, range.$2);
  final map = s.displayMap;
  if (map != null) {
    for (final e in map.entries) {
      if (e.value == v) return e.key;
    }
  }
  final stored = switch (_kind(s)) {
    'std50' => v >= 50 ? _int32Max : v * _std50Step - _two31,
    // computeFinalValueForHalfPrecisionMenuItem: (uint32)v * 85899345 >> 1.
    'half50' => v >= 50 ? _int32Max : (v <= 0 ? 0 : (v * _std50Step) >> 1),
    'pan25' => v >= 25 ? _int32Max : (v <= -25 ? _int32Min : v * _pan25Step),
    'cable' => (v * _cableFull / _cableMenu).round(),
    'knob128' => v << 24,
    'phase' => (v * _phaseStep).toSigned(32),
    'midi_channel' => v - 1,
    'rate_table' => s.displayTable?[v] ?? v,
    _ => v,
  };
  final lo = s.min, hi = s.max;
  if (lo == null || hi == null) return stored;
  return stored.clamp(lo, hi);
}

/// The shown value's range: the catalogue's `display_range`, else its stored
/// `range` (shown as stored); null when it has neither.
(int, int)? shownRange(CatalogueSetting s) {
  final lo = s.displayMin ?? s.min;
  final hi = s.displayMax ?? s.max;
  if (lo == null || hi == null) return null;
  return (lo, hi);
}

/// Whether [s]'s bar grows from its middle (a value with a sign).
bool isCentred(CatalogueSetting s) =>
    const {'pan25', 'cable', 'semitones', 'cents'}.contains(s.display);

/// [stored] moved [steps] shown steps, held to the range.
int steppedStored(CatalogueSetting s, int stored, int steps) =>
    storedNumber(s, shownNumber(s, stored) + steps);

/// Where [stored] sits in the shown range, 0..1.
double fractionOf(CatalogueSetting s, int stored) {
  final range = shownRange(s);
  if (range == null || range.$2 == range.$1) return 0;
  final f = (shownNumber(s, stored) - range.$1) / (range.$2 - range.$1);
  return f.clamp(0.0, 1.0);
}

/// The stored value at fraction [f] of the shown range.
int storedAtFraction(CatalogueSetting s, double f) {
  final range = shownRange(s);
  if (range == null) return 0;
  final shown = range.$1 + ((range.$2 - range.$1) * f.clamp(0.0, 1.0)).round();
  return storedNumber(s, shown);
}

/// [stored] as the Deluge shows it.
String formatNumber(CatalogueSetting s, int stored) {
  final v = shownNumber(s, stored);
  switch (s.display) {
    case 'cable':
      return _signedHundredths(v);
    case 'pan25':
    case 'semitones':
    case 'cents':
      return v > 0 ? '+$v' : '$v';
    case 'phase':
    case 'midi_channel':
      return v < 0 || (s.display == 'midi_channel' && v == 0) ? 'Off' : '$v';
    case 'std50_named':
      return _namedStep(s, v) ?? '$v';
  }
  // The reverb's ducking below 0 is Auto (`menu_item/reverb/sidechain/
  // volume.h`, `Volume::drawValue`).
  if (s.name == 'song.reverb.compressor.volume' && v < 0) return 'Auto';
  return '$v';
}

/// A `std50_named` Setting's label for shown step [v]: the option whose
/// value is that step's stored value.
String? _namedStep(CatalogueSetting s, int v) {
  final stored = storedNumber(s, v);
  for (final o in s.options ?? const <CatalogueOption>[]) {
    if (o.value == stored) return o.label;
  }
  return null;
}

/// A cable's stored [amount] as the Deluge shows it, -50.00 to +50.00.
String formatCableAmount(int amount) =>
    _signedHundredths((amount * _cableMenu + (1 << 29)) >> 30);

String _signedHundredths(int v) {
  final text = (v.abs() / 100).toStringAsFixed(2);
  return v > 0 ? '+$text' : (v < 0 ? '-$text' : text);
}

/// One choice: the stored value as text, and its label.
class Choice {
  const Choice(this.value, this.label);
  final String value;
  final String label;
}

/// [s]'s choices: the Engine's [engine] options when it sent some (spec-v2
/// §5.5), else the catalogue's.
List<Choice> choicesFor(CatalogueSetting s, List<pb.OptionChoice>? engine) {
  if (engine != null && engine.isNotEmpty) {
    return [for (final o in engine) Choice(o.value, o.label)];
  }
  return [for (final o in s.options ?? const []) Choice('${o.value}', o.label)];
}

/// [v] as the text an option's value is compared with.
String valueText(pb.Value v) =>
    v.hasText() ? v.text : (v.hasNumber() ? '${v.number}' : '');

/// Whether [v] is choice [c].
bool isSelected(pb.Value? v, Choice c) => v != null && valueText(v) == c.value;

/// Choice [c] as the Value [s] stores.
pb.Value choiceValue(CatalogueSetting s, Choice c) {
  if (s.valueType == 'number') {
    final n = int.tryParse(c.value);
    if (n != null) return pb.Value(number: Int64(n));
  }
  return pb.Value(text: c.value);
}

/// Whether [s] is set with choices.
bool isChoice(CatalogueSetting s) =>
    s.display == 'enum' || s.display == 'toggle' || s.display == 'sync';

/// [v] as the Deluge shows it, with [engine]'s labels for a choice.
String formatValue(
  CatalogueSetting s,
  pb.Value? v,
  List<pb.OptionChoice>? engine,
) {
  if (v == null || (!v.hasNumber() && !v.hasText())) return '—';
  if (isChoice(s)) {
    for (final c in choicesFor(s, engine)) {
      if (isSelected(v, c)) return c.label;
    }
    return valueText(v);
  }
  if (v.hasText()) return v.text;
  return formatNumber(s, v.number.toInt());
}

/// A Value holding [n].
pb.Value numberValue(int n) => pb.Value(number: Int64(n));

/// Whether [s] is one of the stretch goal's Not saved values (spec-v2 §15):
/// the Song's reverb and its sidechain (all but the reverb amount, which is
/// the sound's) and the clip's two bend ranges. They are edited through the
/// same `Edit` but never go into the file, the recovery copy or undo. The
/// clip's play direction stays out of the editor (§11.4).
bool isNotSaved(CatalogueSetting s) =>
    s.notInPreset &&
    (s.name.startsWith('song.reverb.') || s.name.startsWith('clip.bendRange'));

/// Whether the Setting called [name] is a Not saved value ([isNotSaved]).
bool isNotSavedName(String name) {
  final s = settingNamed(name);
  return s != null && isNotSaved(s);
}
