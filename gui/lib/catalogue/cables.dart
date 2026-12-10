import 'package:deluge_engine_gui/catalogue/catalogue.g.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;

/// Patch cables by the catalogue's rules (spec-v2 §5.3, §11.5): which
/// sources may patch to which destinations, a hand reading of
/// `Sound::maySourcePatchToParam` that the catalogue generates. The Engine
/// refuses the rest anyway (§5.4).

/// A cable's amount the menu shows as +25.00: what a new cable starts at,
/// as in the reference design.
const int kNewCableAmount = 536870912;

/// The largest cable amount the firmware stores (2^30 - 1); the smallest is
/// its negative.
const int kCableMax = 1073741823;

/// The key a cable goes by in the GUI: `source->destination`, and
/// `[depthOf]` for a cable on another cable's amount. A cable-row Setting
/// (Vibrato, Volume ducking) is named the same way.
String cableKey(String source, String destination, [String? depthOf]) =>
    depthOf == null || depthOf.isEmpty
    ? '$source->$destination'
    : '$source->$destination[$depthOf]';

/// Whether [name] is a cable's key, not a Setting's: a cable-row Setting
/// (Vibrato) is both.
bool isCableKey(String name) => name.contains('->');

/// A cable key's source, destination and the source of the cable it
/// controls (null for a cable to a param).
(String, String, String?) parseCableKey(String key) {
  final arrow = key.indexOf('->');
  final source = key.substring(0, arrow);
  var destination = key.substring(arrow + 2);
  String? depthOf;
  final bracket = destination.indexOf('[');
  if (bracket >= 0 && destination.endsWith(']')) {
    depthOf = destination.substring(bracket + 1, destination.length - 1);
    destination = destination.substring(0, bracket);
  }
  return (source, destination, depthOf);
}

/// [c]'s key ([cableKey]).
String keyOf(pb.PatchCable c) => cableKey(
  c.cable.source,
  c.cable.destination,
  c.hasDepthOf() ? c.depthOf : null,
);

final Map<String, CableDestination> _destinations = {
  for (final d in cableDestinations) d.name: d,
};

final Map<String, CatalogueSource> _sources = {
  for (final s in patchSources) s.name: s,
};

/// The cable destination called [name] (§5.3).
CableDestination? cableDestinationNamed(String name) => _destinations[name];

/// The firmware param [name] stands for from [source], or null when no
/// target of [name] takes [source] (an unknown name, never aliased).
CableTarget? cableTarget(String name, String source) {
  final d = _destinations[name];
  if (d == null) return null;
  for (final t in d.targets) {
    if (t.sources.contains(source)) return t;
  }
  return null;
}

/// Whether [source] is one per sound (LFO 1 and 3, the sidechain).
bool isGlobalSource(String source) => _sources[source]?.global ?? false;

/// Whether [source] has a polarity: MPE X and Y ignore it, as the Deluge's
/// menu does (`PatchCable::hasPolarity`).
bool hasPolarity(String source) => source != 'x' && source != 'y';

/// The polarity a new cable from [source] gets (`PatchCable::
/// getDefaultPolarity`, with the Deluge's default setting, bipolar).
String defaultPolarity(String source) =>
    source == 'aftertouch' ? 'unipolar' : 'bipolar';

/// Whether the condition of a [CableStateRule] holds for the sound whose
/// Setting values [valueOf] gives. Keyed by the firmware's text, so a rule
/// the GUI doesn't know fails a test (`editor_cables_test.dart`).
final Map<String, bool Function(pb.Value? Function(String) valueOf)>
stateConditions = {
  // The Editor sound is a Synth (§5.1): never a Kit drum.
  's == PatchSource::NOTE && isDrum()': (_) => false,
  // The rule refuses the rate when the LFO is synced; the firmware's text
  // is the condition that allows it.
  'lfoConfig[LFO1_ID].syncLevel == SYNC_LEVEL_NONE': (v) =>
      _synced(v('lfo1.sync')),
  'lfoConfig[LFO3_ID].syncLevel == SYNC_LEVEL_NONE': (v) =>
      _synced(v('lfo3.sync')),
  'synthMode != SynthMode::FM': (v) => v('mode')?.text != 'fm',
  'hpfMode == FilterMode::OFF': (v) => v('hpfMode')?.text == 'Off',
  'lpfMode == FilterMode::OFF': (v) => v('lpfMode')?.text == 'Off',
  'synthMode == SynthMode::FM': (v) => v('mode')?.text == 'fm',
  'getSynthMode() == SynthMode::RINGMOD': (v) => v('mode')?.text == 'ringmod',
};

/// A sync value `<syncType>:<syncLevel>` is synced when its level isn't 0.
bool _synced(pb.Value? v) {
  final parts = (v?.text ?? '').split(':');
  return parts.length == 2 && parts[1] != '0' && parts[1].isNotEmpty;
}

/// Why the firmware refuses a cable from [source] to destination [name]
/// (with [depthOf], on the amount of `depthOf -> name`) in the sound whose
/// values [valueOf] gives, or null when it allows it.
///
/// For a cable to a param, `Sound::maySourcePatchToParam`. For a cable on
/// another cable's amount, the menu's rule for a range
/// (`SourceSelection::sourceIsAllowed`, as E43 follows it): a source per
/// sound may control any cable's amount, a source per voice only that of a
/// cable to a param per voice.
String? cableRefusal(
  String source,
  String name, {
  String? depthOf,
  required pb.Value? Function(String) valueOf,
}) {
  final depth = depthOf != null && depthOf.isNotEmpty;
  final t = cableTarget(name, depth ? depthOf : source);
  if (t == null) return 'no such cable';
  if (depth) {
    if (!isGlobalSource(source) && t.param.startsWith('GLOBAL_')) {
      return 'a source per voice can only control a cable to a setting per '
          'voice';
    }
    return null;
  }
  if (t.refused.contains(source)) {
    return t.param.startsWith('GLOBAL_') && !isGlobalSource(source)
        ? 'a source per voice can\'t patch to a setting per sound'
        : 'the Deluge doesn\'t allow this cable';
  }
  for (final r in cableStateRules) {
    if (r.params != null && !r.params!.contains(t.param)) continue;
    if (r.sources != null && !r.sources!.contains(source)) continue;
    final holds = stateConditions[r.firmware];
    if (holds != null && holds(valueOf)) return 'not while ${r.when}';
  }
  return null;
}

/// The sources that may patch to destination [name] now, in the firmware's
/// order (§11.5: a row's cable button lists them).
List<String> sourcesFor(
  String name, {
  required pb.Value? Function(String) valueOf,
}) => [
  for (final s in patchSources)
    if (cableRefusal(s.name, name, valueOf: valueOf) == null) s.name,
];

/// The destinations [source] may patch to now, in catalogue order (§11.5:
/// New cable's second step).
List<CableDestination> destinationsFor(
  String source, {
  required pb.Value? Function(String) valueOf,
}) => [
  for (final d in cableDestinations)
    if (cableRefusal(source, d.name, valueOf: valueOf) == null) d,
];

/// The pitch adjusts the Transpose items patch to (spec-v2 §5.3): each
/// Transpose is two Settings, so neither names the cable.
const Map<String, String> _pitchOfTranspose = {
  'transpose': 'cable.pitch',
  'osc1.transpose': 'cable.oscAPitch',
  'osc2.transpose': 'cable.oscBPitch',
  'modulator1.transpose': 'cable.modulator1Pitch',
  'modulator2.transpose': 'cable.modulator2Pitch',
};

/// The cable destination Setting [s]'s row patches to, as its menu item
/// does, or null when it takes no cables.
String? patchTargetOf(CatalogueSetting s) =>
    s.isCableDestination ? s.name : _pitchOfTranspose[s.name];

/// The Setting whose row patches to destination [name], or null (the volume
/// targets the menu never makes).
String? settingOfDestination(String name) {
  final setting = _destinations[name]?.setting;
  if (setting != null) return setting;
  for (final e in _pitchOfTranspose.entries) {
    if (e.value == name) return e.key;
  }
  return null;
}

/// How destination [name] reads on screen: its Setting's menu label
/// (`Osc 2 · Pulse Width`), or the pitch adjust or volume it stands for.
String destinationLabel(String name) {
  final d = _destinations[name];
  final setting = d?.setting;
  if (setting != null) {
    for (final s in catalogueSettings) {
      if (s.name == setting) return _menuLabel(s.menuPath);
    }
  }
  return switch (name) {
    'cable.pitch' => 'Pitch',
    'cable.oscAPitch' => 'Osc 1 · Pitch',
    'cable.oscBPitch' => 'Osc 2 · Pitch',
    'cable.modulator1Pitch' => 'FM mod 1 · Pitch',
    'cable.modulator2Pitch' => 'FM mod 2 · Pitch',
    'cable.localVolume' => 'Volume (per voice)',
    'cable.volumePostFX' => 'Volume (post FX)',
    'cable.volumePostReverbSend' => 'Volume (post reverb send)',
    _ => name,
  };
}

String _menuLabel(List<String> path) {
  final top = switch (path.first) {
    'Oscillator 1' => 'Osc 1',
    'Oscillator 2' => 'Osc 2',
    'Osc mixer' || 'Master' => null,
    'Envelope 1' => 'Env 1',
    'Envelope 2' => 'Env 2',
    'Envelope 3' => 'Env 3',
    'Envelope 4' => 'Env 4',
    'Filters' => path.length > 2 ? path[1].toUpperCase() : null,
    'FX' => path.length > 2 ? path[1] : null,
    'Arpeggiator' => 'Arp',
    final other => other,
  };
  final leaf = path.last;
  return top == null ? leaf : '$top · $leaf';
}
