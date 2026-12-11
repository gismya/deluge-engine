// PROTOTYPE — throwaway. The editor's fake state: one preset being edited, its values and patch
// cables, the MIDI it listens to, and the view state of the three layouts. No Engine, no protocol.
//
// The items, ranges, options and "shown when" rules come from the #145 catalogue
// (catalogue.g.dart). [shows] turns each rule into a test on this state, so a layout can hide
// what the current synth mode and oscillator types don't use, the way the Deluge's menu does.

import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'catalogue.dart';
import 'catalogue.g.dart';
import 'kit_catalogue.dart';
import 'kit_model.dart';

enum Layout { grid, panel, modules }

const layoutNames = {Layout.grid: 'Pad grid', Layout.panel: 'Synth panel', Layout.modules: 'Module list'};

final itemsById = {for (final i in allItems) i.id: i};
Item item(String id) => itemsById[id]!;

/// A patch cable: a source, a destination param, an amount of −50…50 and a polarity.
class Cable {
  Cable(this.source, this.dest, this.amount, {this.bipolar = true});
  final String source;
  final String dest;
  int amount;
  bool bipolar;
  Map<String, Object> toJson() => {'source': source, 'destination': dest, 'amount': amount, 'polarity': bipolar ? 'bipolar' : 'unipolar'};
}

/// The made-up Starting-sound templates. The map hasn't defined any yet.
const templates = ['Bass', 'Lead', 'Pad', 'Pluck', 'Keys', 'FM bell'];

/// The Parts of the Piece open on the Piece screen, for "Try in a Piece".
const pieceParts = ['ACID  ·  Acid Arp', 'DRONE  ·  Detuned Saw Pad', 'BASS  ·  Sub Bass', 'LEAD  ·  Sync Lead'];

const _osc = ['Sine', 'Triangle', 'Square', 'Analog square', 'Saw', 'Analog saw', 'Wavetable', 'Sample', 'Dx7', 'Input (left)', 'Input (right)', 'Input (stereo)', 'Input'];
int oscIndex(String name) => _osc.indexOf(name);

/// The fake preset: a mono bass, started from the Bass template and edited since.
Map<String, int> _bass() => {
      'synthModeMenu': 0,
      'volumeMenu': 40,
      'osc0TypeMenu': oscIndex('Analog saw'),
      'osc1TypeMenu': oscIndex('Square'),
      'source1TransposeMenu': -12,
      'source0VolumeMenu': 50,
      'source1VolumeMenu': 32,
      'noiseMenu': 0,
      'osc0PulseWidthMenu': 0,
      'osc1PulseWidthMenu': 18,
      'lpfModeMenu': 1,
      'lpfFreqMenu': 18,
      'lpfResMenu': 22,
      'lpfMorphMenu': 0,
      'hpfModeMenu': 3,
      'env1AttackMenu': 0,
      'env1DecayMenu': 20,
      'env1SustainMenu': 35,
      'env1ReleaseMenu': 8,
      'env2AttackMenu': 0,
      'env2DecayMenu': 14,
      'env2SustainMenu': 0,
      'env2ReleaseMenu': 10,
      'lfo1TypeMenu': 1,
      'lfo1RateMenu': 30,
      'lfo2RateMenu': 22,
      'polyphonyMenu': 3,
      'portaMenu': 6,
      'numUnisonMenu': 2,
      'unisonDetuneMenu': 8,
      'reverbAmountMenu': 6,
      'delayFeedbackMenu': 0,
      'clippingMenu': 2,
      'modFXTypeMenu': 0,
      'arpModeMenu': 0,
      'reverbSidechainVolumeMenu': -1,
      'outputMidiChannelMenu': 0,
    };

/// The round-1 preset: a mono bass, from the Bass template, edited since.
SoundState nightBassSound() {
  final s = SoundState();
  s.v.addAll(_bass());
  s.v['osc0PulseWidthMenu'] = 0;
  s.cables.addAll([
    Cable('envelope2', 'lpfFrequency', 18, bipolar: false),
    Cable('velocity', 'lpfFrequency', 12, bipolar: false),
    Cable('lfo2', 'oscBPhaseWidth', 20),
  ]);
  return s;
}

class EditorModel extends ChangeNotifier {
  EditorModel({this.layout = Layout.grid}) {
    cur = nightBassSound();
  }

  Layout layout;

  // The preset.
  String name = 'Night Bass 2';
  String folder = 'SYNTHS';
  bool userMade = true; // overwrite only files the user made
  bool saved = true; // has a file at all
  bool dirty = true;
  String? template = 'Bass';

  // MIDI and audition.
  String midiIn = 'KeyStep 37';
  int channel = 0; // 0 = Auto
  int? lastNote = 45;
  int lastVelocity = 92;
  int voices = 2;
  bool delugeConnected = true;

  // The sound being edited: the Synth, or the selected drum of a Kit, or its Kit FX.
  SoundState cur = SoundState();
  Map<String, int> get v => cur.v;
  List<Cable> get cables => cur.cables;

  // Kits and samples (spec-v2 §13). [kit] is set while the editor sound is a Kit.
  KitState? kit;
  bool get kitFx => kit != null && kit!.sel < 0;
  Drum? get drum => kit == null || kit!.sel < 0 ? null : kit!.drums[kit!.sel];
  DrumPlacement drumPlacement = DrumPlacement.column;
  // Kept for the session (not across quits), whatever sound is open.
  bool drumsCollapsed = false; // the drum column is a rail
  bool dockCollapsed = false; // the send dock lives only as the top bar's send trigger
  BrowserStyle browserStyle = BrowserStyle.pane;
  SendStyle sendStyle = SendStyle.dock;
  bool drillIn = true; // drill-down variant: showing the selected drum's modules
  bool addingDrum = false; // the add-drum choices are open
  BrowserState? browser;
  Marker marker = Marker.start;
  int zoom = 1;
  bool dx7Bank = false; // the bank picker is open
  String dx7BankFile = 'Hand Made 1.SYX';
  int dx7Op = 1;
  SendState? sending;
  SliceState? slicing;
  int padPage = 0;
  int? lastPad;
  final undo = <(String, void Function())>[];
  final redo = <(String, void Function())>[];
  int scene = 0; // the prototype's own scene switcher

  void changed() => notifyListeners();

  // What's selected, in every layout: an item, and while making or editing a cable, its source.
  String selected = 'lpfFreqMenu';
  String? cableSource;
  bool choosingSource = false; // the source chooser is open for [selected]

  // Layout A: which columns show their second layer (Env 3/4, LFO 3/4, ...), and the full menu.
  final secondLayer = <int>{};
  bool gridMenu = false;

  // Layout B: the envelope and LFO each section shows.
  int panelEnv = 1;
  int panelLfo = 1;

  // Layout C: the selected module, collapsed groups, and the new-cable flow.
  String module = 'Filters';
  final collapsed = <String>{'Not in the preset'};
  bool showHidden = false;
  String? newCableSource; // step 1 done, choosing the destination

  String status = 'Night Bass 2: started from the Bass template, edited since. Not saved yet.';

  // ---------------------------------------------------------------------------------------------
  // Reading the sound

  int synthMode() => v['synthModeMenu']!; // 0 Subtractive, 1 FM, 2 Ringmod
  bool get fm => synthMode() == 1;
  bool get sub => synthMode() == 0;
  bool get ring => synthMode() == 2;
  String get modeName => const ['Subtractive', 'FM', 'Ringmod'][synthMode()];
  String oscType(int o) => _osc[v[o == 0 ? 'osc0TypeMenu' : 'osc1TypeMenu']!];
  bool _isSample(int o) => oscType(o) == 'Sample';
  bool _isInput(int o) => oscType(o).startsWith('Input');
  bool get arpOn => v['arpModeMenu'] == 1;
  String get modFx => item('modFXTypeMenu').options[v['modFXTypeMenu']!];

  /// Whether the Deluge's menu would show [i] for this sound (the catalogue's `shown` rule).
  bool shows(Item i) {
    final o = i.osc ?? (i.id.contains('0') ? 0 : 1);
    if (i.id.startsWith('kfx.')) return true;
    if (i.id.startsWith('dx7.')) return !fm && (oscType(0) == 'Dx7' || oscType(1) == 'Dx7');
    if (i.shown == 'Kit row only' || i.shown == 'Kit only') return drum != null;
    if (drum != null && _notInDrum.contains(i.shown)) return false;
    return switch (i.shown) {
      'FM only' => fm,
      'synthMode != FM' => !fm,
      'synthMode != Ringmod' => !ring,
      'synthMode == Subtractive' => sub,
      'FM, or the oscillator is DX7' => fm || oscType(o) == 'Dx7',
      'Subtractive, a Sample with a file loaded' => sub && _isSample(o),
      'Subtractive, a Sample with a file loaded, or an Input' => sub && (_isSample(o) || _isInput(o)),
      'Subtractive; or Ringmod with a Wavetable osc' => sub || (ring && oscType(o) == 'Wavetable'),
      'Velocity spread, Note and Reverse probability: always; the rest: arp on' =>
        const ['spreadVelocityMenu', 'randomizerNoteProbabilityMenu', 'reverseProbabilityMenu'].contains(i.id) || arpOn,
      'arp on (not Kit affect-entire)' || 'arp on, not in a Kit' => arpOn,
      'both oscillators are Sine..Wavetable (not Sample, DX7 or Input)' => oscIndex(oscType(0)) < 7 && oscIndex(oscType(1)) < 7,
      'mod FX != None' => modFx != 'None',
      'mod FX is Chorus, Stereo chorus, Grain, Phaser, Warble or Dimension' => const ['Chorus', 'Stereo chorus', 'Grain', 'Phaser', 'Warble', 'Dimension'].contains(modFx),
      'mod FX is Chorus, Stereo chorus, Grain, Warble or Dimension' => const ['Chorus', 'Stereo chorus', 'Grain', 'Warble', 'Dimension'].contains(modFx),
      'mod FX is Flanger, Phaser, Grain or Warble' => const ['Flanger', 'Phaser', 'Grain', 'Warble'].contains(modFx),
      'not FM, and neither oscillator is a Sample' => !fm && !_isSample(0) && !_isSample(1),
      'not FM; Wavetable with a file loaded' => !fm && oscType(o) == 'Wavetable',
      'not FM; not Sample or Input; a Wavetable needs a file' => !fm && !_isSample(o) && !_isInput(o),
      'oscillator type DX7' => !fm && oscType(o) == 'Dx7',
      'oscillator: not a Sample unless FM; a Wavetable needs a file. Modulator: FM only' =>
        i.section.startsWith('FM mod') ? fm : (fm || !_isSample(o)),
      'polyphony is Polyphonic' => v['polyphonyMenu'] == 1,
      'reverb model is Mutable or Digital' => v['reverbModelMenu']! > 0,
      'reverb sidechain volume is not Auto' => v['reverbSidechainVolumeMenu'] != -1,
      "the filter's mode != Off" => i.id.startsWith('lpf') ? v['lpfModeMenu'] != 5 : v['hpfModeMenu'] != 3,
      _ => true,
    };
  }

  static const _notInDrum = {'not a Kit row', 'arp on, not in a Kit', 'Synth, MIDI and CV only (not Kit rows)'};

  /// Why [i] is hidden, in a few words.
  String hiddenWhy(Item i) => switch (i.shown) {
        'Kit row only' || 'Kit only' => 'Kit drums only',
        String s when drum != null && _notInDrum.contains(s) => 'not in a Kit drum',
        'FM only' => 'FM only',
        'synthMode != FM' => 'not in FM',
        'synthMode != Ringmod' => 'not in Ringmod',
        'synthMode == Subtractive' => 'Subtractive only',
        "the filter's mode != Off" => 'the filter is Off',
        'polyphony is Polyphonic' => 'only when Polyphonic',
        'reverb model is Mutable or Digital' => 'Mutable or Digital reverb only',
        'arp on (not Kit affect-entire)' || 'arp on, not in a Kit' => 'arp is off',
        'Velocity spread, Note and Reverse probability: always; the rest: arp on' => 'arp is off',
        String s when s.startsWith('mod FX') => 'not for Mod-FX $modFx',
        String s when s.contains('Sample') || s.contains('Wavetable') || s.contains('DX7') => fm ? 'not in FM' : 'not for a ${oscType(i.osc ?? 0)} oscillator',
        String s => s,
      };

  List<Item> section(String s, {bool all = false}) => [for (final i in catalogue) if (i.section == s && (all || shows(i))) i];
  List<Item> hiddenIn(String s) => [for (final i in catalogue) if (i.section == s && !shows(i)) i];

  // ---------------------------------------------------------------------------------------------
  // Formatting

  String fmt(Item i, [int? value]) {
    final x = value ?? v[i.id] ?? 0;
    if (i.fixedCable != null) {
      final c = cableFor(i.fixedCable!.$1, i.fixedCable!.$2);
      return c == null ? 'Off' : amount(c.amount);
    }
    if (i.id == 'synthModeMenu') return const ['Subtractive', 'FM', 'Ringmod'][x];
    return switch (i.disp) {
      Disp.pan25 => x == 0 ? 'C' : (x < 0 ? '${-x}L' : '${x}R'),
      Disp.cents => x == 0 ? '0' : (x > 0 ? '+$x' : '−${-x}'),
      Disp.cable => amount(x),
      Disp.phase => x < 0 ? 'Off' : '$x°',
      Disp.sync => syncLabels[x.clamp(0, syncLabels.length - 1)],
      Disp.enum_ => i.options.isEmpty ? '$x' : i.options[x.clamp(0, i.options.length - 1)],
      Disp.toggle => x == 0 ? 'Off' : 'On',
      Disp.none => i.kind == Kind.dx7 ? 'Open' : '…',
      _ when i.id == 'polyphonicVoiceCountMenu' && x == 0 => 'Off',
      _ when (i.id == 'clippingMenu' || i.id == 'outputMidiChannelMenu') && x == 0 => 'Off',
      _ when i.id == 'reverbSidechainVolumeMenu' && x < 0 => 'Auto',
      _ => '$x',
    };
  }

  static String amount(int a) => '${a > 0 ? '+' : (a < 0 ? '−' : '')}${a.abs()}.00';

  /// 0..1 for a bar; cables and pan from the middle.
  double frac(Item i) {
    final x = (i.fixedCable != null ? (cableFor(i.fixedCable!.$1, i.fixedCable!.$2)?.amount ?? 0) : v[i.id] ?? 0);
    if (i.max == i.min) return 0;
    return ((x - i.min) / (i.max - i.min)).clamp(0.0, 1.0);
  }

  bool centred(Item i) => i.disp == Disp.pan25 || i.disp == Disp.cents || i.disp == Disp.cable || i.fixedCable != null;

  /// A short name for [i] that says where it is: "LPF Frequency", "Env 2 Attack", "Osc 1 Transpose".
  String label(Item i) {
    final where = switch (i.section) {
      'Filters' when i.group == 'Lpf' => 'LPF',
      'Filters' when i.group == 'Hpf' => 'HPF',
      'Oscillator 1' => fm ? 'Carrier 1' : 'Osc 1',
      'Oscillator 2' => fm ? 'Carrier 2' : 'Osc 2',
      'FX' => i.group.split(' > ').first,
      String s when s.startsWith('Envelope ') => 'Env ${s.substring(9)}',
      String s when s.startsWith('KFX ') => 'Kit FX',
      'Master' || 'Osc mixer' || 'Voice' || 'Filters' => '',
      String s => s,
    };
    final n = i.name.replaceFirst(RegExp('^(LPF|HPF) ', caseSensitive: false), '');
    return where.isEmpty ? i.name : '$where $n';
  }

  Item? destItem(String dest) {
    for (final i in catalogue) {
      if (i.dest == dest && i.kind != Kind.cable) return i;
    }
    return null;
  }

  String destLabel(String dest) => switch (dest) {
        'volume' => 'Volume (per voice)',
        'volumePostReverbSend' => 'Ducking',
        'pitch' => 'Pitch',
        _ => destItem(dest) == null ? dest : label(destItem(dest)!),
      };

  // ---------------------------------------------------------------------------------------------
  // Cables

  Cable? cableFor(String source, String dest) {
    for (final c in cables) {
      if (c.source == source && c.dest == dest) return c;
    }
    return null;
  }

  List<Cable> cablesInto(Item i) => i.dest == null ? const [] : [for (final c in cables) if (c.dest == i.dest) c];

  static bool sourceGlobal(String s) => patchSources.firstWhere((p) => p.$1 == s).$2;

  /// Why [source] can't patch to [i], or null if it can (a part of Sound::maySourcePatchToParam).
  String? cantPatch(String source, Item i) {
    if (i.dest == null) return '${i.name} isn\'t a cable destination';
    if (i.global && !sourceGlobal(source)) return '${sourceLabel(source)} is per voice; ${label(i)} is per sound';
    if (source == 'x' && i.dest!.toLowerCase().contains('pitch')) return 'MPE X can\'t patch to pitch';
    if (i.id == 'lfo1RateMenu' && source == 'lfo1') return 'an LFO can\'t patch to its own rate';
    return null;
  }

  // ---------------------------------------------------------------------------------------------
  // Edits

  void _edited(String s) {
    dirty = true;
    status = s;
    notifyListeners();
  }

  void select(String id) {
    selected = id;
    cableSource = null;
    choosingSource = false;
    final i = item(id);
    status = shows(i) ? '${label(i)}: ${fmt(i)}' : '${label(i)} is hidden: ${hiddenWhy(i)}';
    notifyListeners();
  }

  void set(String id, int value) {
    final i = item(id);
    if (i.fixedCable != null) {
      final (s, d) = i.fixedCable!;
      final c = cableFor(s, d) ?? (Cable(s, d, 0)..let(cables.add));
      c.amount = value.clamp(-50, 50);
      if (c.amount == 0) cables.remove(c);
      return _edited('${label(i)}: ${fmt(i)}');
    }
    v[id] = value.clamp(i.min, i.max);
    _edited('${label(i)}: ${fmt(i)}');
  }

  void nudge(String id, int d) {
    final i = item(id);
    final now = i.fixedCable != null ? (cableFor(i.fixedCable!.$1, i.fixedCable!.$2)?.amount ?? 0) : v[id]!;
    set(id, now + d * i.step);
  }

  void setFrac(String id, double f) {
    final i = item(id);
    set(id, (i.min + f.clamp(0.0, 1.0) * (i.max - i.min)).round());
  }

  void setSynthMode(int m) {
    set('synthModeMenu', m);
    status = 'Synth mode: $modeName. ${_hiddenCount()} settings hidden in $modeName.';
    notifyListeners();
  }

  int _hiddenCount() => catalogue.where((i) => !shows(i) && !i.notInPreset).length;
  int get hiddenCount => _hiddenCount();

  // Patching: pick a destination (selected), then a source, then set the amount.
  void openSources() {
    choosingSource = true;
    cableSource = null;
    notifyListeners();
  }

  void patch(String source) {
    final i = item(selected);
    final why = cantPatch(source, i);
    if (why != null) {
      status = 'Can\'t patch ${sourceLabel(source)} to ${label(i)}: $why.';
      notifyListeners();
      return;
    }
    var c = cableFor(source, i.dest!);
    if (c == null) {
      c = Cable(source, i.dest!, 25, bipolar: source != 'aftertouch');
      cables.add(c);
      dirty = true;
      status = 'New cable: ${sourceLabel(source)} → ${label(i)}, +25.00. Set its amount.';
    } else {
      status = '${sourceLabel(source)} → ${label(i)}: ${amount(c.amount)}';
    }
    cableSource = source;
    choosingSource = false;
    notifyListeners();
  }

  /// The cable being edited: [cableSource] into [selected].
  Cable? get editing {
    final s = cableSource;
    final d = item(selected).dest;
    return s == null || d == null ? null : cableFor(s, d);
  }

  void editCable(Cable c) {
    final d = destItem(c.dest);
    if (d != null) selected = d.id;
    cableSource = c.source;
    choosingSource = false;
    status = '${sourceLabel(c.source)} → ${destLabel(c.dest)}: ${amount(c.amount)}';
    notifyListeners();
  }

  void setAmount(Cable c, int a) {
    c.amount = a.clamp(-50, 50);
    _edited('${sourceLabel(c.source)} → ${destLabel(c.dest)}: ${amount(c.amount)}');
  }

  void setPolarity(Cable c, bool bipolar) {
    c.bipolar = bipolar;
    _edited('${sourceLabel(c.source)} → ${destLabel(c.dest)}: ${bipolar ? 'bipolar' : 'unipolar'}');
  }

  void removeCable(Cable c) {
    cables.remove(c);
    if (cableSource == c.source) cableSource = null;
    _edited('Removed ${sourceLabel(c.source)} → ${destLabel(c.dest)}');
  }

  void doneCable() {
    cableSource = null;
    choosingSource = false;
    notifyListeners();
  }

  // Layout A
  void toggleLayer(int column) {
    secondLayer.contains(column) ? secondLayer.remove(column) : secondLayer.add(column);
    notifyListeners();
  }

  void setGridMenu(bool on) {
    gridMenu = on;
    notifyListeners();
  }

  // Layout B
  void setPanelEnv(int n) {
    panelEnv = n;
    notifyListeners();
  }

  void setPanelLfo(int n) {
    panelLfo = n;
    notifyListeners();
  }

  // Layout C
  void setModule(String m) {
    module = m;
    cableSource = null;
    choosingSource = false;
    newCableSource = null;
    notifyListeners();
  }

  void toggleGroup(String g) {
    collapsed.contains(g) ? collapsed.remove(g) : collapsed.add(g);
    notifyListeners();
  }

  void setShowHidden(bool on) {
    showHidden = on;
    notifyListeners();
  }

  void startNewCable(String? source) {
    newCableSource = source;
    notifyListeners();
  }

  void finishNewCable(Item dest) {
    final s = newCableSource!;
    newCableSource = null;
    selected = dest.id;
    patch(s);
  }

  // ---------------------------------------------------------------------------------------------
  // The preset's buttons

  void setLayout(Layout l) {
    layout = l;
    cableSource = null;
    choosingSource = false;
    status = 'Layout ${String.fromCharCode(65 + l.index)}: ${layoutNames[l]}';
    notifyListeners();
  }

  void startingSound(String t) {
    final r = Random(name.hashCode ^ t.hashCode);
    template = t;
    for (final id in ['lpfFreqMenu', 'lpfResMenu', 'env1DecayMenu', 'env1SustainMenu', 'env2DecayMenu', 'lfo1RateMenu', 'source1VolumeMenu']) {
      v[id] = 5 + r.nextInt(40);
    }
    v['synthModeMenu'] = t == 'FM bell' ? 1 : 0;
    name = 'Untitled ${t.toLowerCase()} ${1 + r.nextInt(9)}';
    saved = false;
    userMade = false;
    dirty = true;
    status = 'Starting sound from the $t template: values rolled within its ranges. Not saved yet.';
    notifyListeners();
  }

  void save() {
    dirty = false;
    status = 'Saved $folder/$name.XML with the firmware\'s writer';
    notifyListeners();
  }

  void saveAs() {
    final m = RegExp(r'^(.*?)(\d+)$').firstMatch(name);
    name = m == null ? '$name 2' : '${m.group(1)}${int.parse(m.group(2)!) + 1}';
    saved = true;
    userMade = true;
    dirty = false;
    status = 'Saved as $folder/$name.XML (a new file; the old one is unchanged)';
    notifyListeners();
  }

  void send() {
    status = delugeConnected
        ? 'Sent $folder/$name.XML to the Deluge over MIDI sysex: 7.4 KB in 0.2 s. Load it there from the SYNTHS folder.'
        : 'No Deluge on MIDI. Connect one by USB and try again.';
    notifyListeners();
  }

  void tryInPiece(String part) {
    status = 'Piece: ${part.split('  ·  ').first} now plays $name as its working pick. Render B to hear it in the music.';
    notifyListeners();
  }

  void play(int note) {
    lastNote = note;
    lastVelocity = 100;
    voices = min(voices + 1, 4);
    status = 'Played ${noteName(note)} on channel ${channel == 0 ? 'any' : channel}';
    notifyListeners();
  }

  void setChannel(int c) {
    channel = c;
    status = c == 0 ? 'The editor plays from every MIDI channel' : 'The editor plays from MIDI channel $c';
    notifyListeners();
  }

  void setMidiIn(String s) {
    midiIn = s;
    notifyListeners();
  }

  static String noteName(int n) => '${const ['C', 'C#', 'D', 'D#', 'E', 'F', 'F#', 'G', 'G#', 'A', 'A#', 'B'][n % 12]}${n ~/ 12 - 2}';

  String toJson() => const JsonEncoder.withIndent('  ').convert({
        'layout': layoutNames[layout],
        'preset': {'name': name, 'file': saved ? '$folder/$name.XML' : null, 'userMade': userMade, 'unsaved': dirty, 'template': template},
        'midi': {'in': midiIn, 'channel': channel == 0 ? 'any' : channel, 'lastNote': lastNote == null ? null : noteName(lastNote!), 'voices': voices},
        'selected': selected,
        'cableSource': cableSource,
        'synthMode': modeName,
        'osc': [oscType(0), oscType(1)],
        'hidden': hiddenCount,
        'cables': [for (final c in cables) c.toJson()],
        'changed': {for (final e in v.entries) if (e.value != defaultOf(item(e.key))) e.key: fmt(item(e.key))},
      });
}

extension<T> on T {
  void let(void Function(T) f) => f(this);
}
