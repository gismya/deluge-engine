// PROTOTYPE — throwaway. The items the Kits screens add to the #145 catalogue, written by hand:
// - the five Kit-row items (research catalogue `kit_row_menu_vars` with "Kit row only"),
// - the Kit FX menu (`kit_fx_menu`: Master, Kit arpeggiator, Compressor, Filters, FX, Sidechain),
// - a DX7 subtree (#145 only summarised it; E54 completes the real one).
// Ranges are the Deluge's displayed ones; the DX7 ranges are the DX7's own (0..99, 0..31, ...).

import 'catalogue.dart';
import 'catalogue.g.dart';

Item _base(String id) => catalogue.firstWhere((i) => i.id == id);

/// A Kit FX copy of a synth item: same name, range and options, unpatched, in a Kit FX section.
Item _fx(String section, String group, String id, {String? name}) {
  final b = _base(id);
  return Item('kfx.$id', section, group, name ?? b.name, Kind.unpatched, b.disp, b.min, b.max, options: b.options);
}

/// The Kit-row-only items a drum shows and a Synth doesn't.
const kitRowItems = <Item>[
  Item('arpNoteModeMenuForDrums', 'Arpeggiator', 'Pattern', 'Note Mode', Kind.arp, Disp.enum_, 0, 4, options: ['Up', 'Down', 'Up & Down', 'Random', 'Played order'], shown: 'Kit row only'),
  Item('arpChordSimulatorMenuKit', 'Arpeggiator', 'Pattern', 'Chord Simulator', Kind.arp, Disp.enum_, 0, 3, options: ['Off', 'Fifth', 'Major', 'Minor'], shown: 'Kit row only'),
  Item('arpIncludeInKitArpMenu', 'Arpeggiator', '', 'Include in Kit Arp', Kind.arp, Disp.toggle, 0, 1, shown: 'Kit row only'),
  Item('sidechainSendMenu', 'Sidechain', '', 'Send to sidechain', Kind.sound, Disp.std50, 0, 50, shown: 'Kit row only'),
  Item('outputMidiNoteForDrumMenu', 'MIDI', '', 'Note', Kind.sound, Disp.int, 0, 127, shown: 'Kit row only'),
];

/// The Kit FX menu: what a Kit's own effects edit, after every drum.
final kitFxItems = <Item>[
  const Item('kfx.globalLevelMenu', 'KFX Master', '', 'Volume', Kind.unpatched, Disp.std50, 0, 50),
  const Item('kfx.globalPanMenu', 'KFX Master', '', 'Pan', Kind.unpatched, Disp.pan25, -25, 25),
  const Item('kfx.globalPitchMenu', 'KFX Master', '', 'Pitch', Kind.unpatched, Disp.cents, -25, 25),
  _fx('KFX Arp', '', 'arpModeMenu'),
  _fx('KFX Arp', 'Basic', 'arpPresetModeMenu'),
  _fx('KFX Arp', 'Basic', 'arpGateMenu'),
  _fx('KFX Arp', 'Basic', 'arpSyncMenu'),
  const Item('kfx.arpKitRateMenu', 'KFX Arp', 'Basic', 'Rate', Kind.unpatched, Disp.std50, 0, 50),
  _fx('KFX Arp', 'Pattern', 'arpOctavesMenu'),
  _fx('KFX Arp', 'Pattern', 'arpStepRepeatMenu'),
  _fx('KFX Comp', '', 'threshold'),
  _fx('KFX Comp', '', 'compRatio'),
  _fx('KFX Comp', '', 'compBlend'),
  _fx('KFX Comp', '', 'compAttack'),
  _fx('KFX Comp', '', 'compRelease'),
  _fx('KFX Comp', '', 'compHPF'),
  _fx('KFX Filters', 'Lpf', 'lpfModeMenu'),
  const Item('kfx.globalLPFFreqMenu', 'KFX Filters', 'Lpf', 'Frequency', Kind.unpatched, Disp.std50, 0, 50),
  const Item('kfx.globalLPFResMenu', 'KFX Filters', 'Lpf', 'Resonance', Kind.unpatched, Disp.std50, 0, 50),
  const Item('kfx.globalLPFMorphMenu', 'KFX Filters', 'Lpf', 'Morph', Kind.unpatched, Disp.std50, 0, 50),
  _fx('KFX Filters', 'Hpf', 'hpfModeMenu'),
  const Item('kfx.globalHPFFreqMenu', 'KFX Filters', 'Hpf', 'Frequency', Kind.unpatched, Disp.std50, 0, 50),
  const Item('kfx.globalHPFResMenu', 'KFX Filters', 'Hpf', 'Resonance', Kind.unpatched, Disp.std50, 0, 50),
  _fx('KFX Filters', '', 'filterRoutingMenu'),
  _fx('KFX EQ', '', 'bassMenu'),
  _fx('KFX EQ', '', 'trebleMenu'),
  _fx('KFX EQ', '', 'bassFreqMenu'),
  _fx('KFX EQ', '', 'trebleFreqMenu'),
  const Item('kfx.globalDelayFeedbackMenu', 'KFX Delay', '', 'Amount', Kind.unpatched, Disp.std50, 0, 50),
  const Item('kfx.globalDelayRateMenu', 'KFX Delay', '', 'Rate', Kind.unpatched, Disp.std50, 0, 50),
  _fx('KFX Delay', '', 'delayPingPongMenu'),
  _fx('KFX Delay', '', 'delaySyncMenu'),
  _fx('KFX Delay', '', 'delayAnalogMenu'),
  const Item('kfx.globalReverbSendAmountMenu', 'KFX Reverb', '', 'Amount', Kind.unpatched, Disp.std50, 0, 50),
  _fx('KFX Reverb', '', 'reverbRoomSizeMenu'),
  _fx('KFX Reverb', '', 'reverbDampingMenu'),
  _fx('KFX Reverb', '', 'reverbWidthMenu'),
  _fx('KFX Mod-FX', '', 'modFXTypeMenu'),
  const Item('kfx.globalModFXDepthMenu', 'KFX Mod-FX', '', 'Depth', Kind.unpatched, Disp.std50, 0, 50),
  const Item('kfx.globalModFXRateMenu', 'KFX Mod-FX', '', 'Rate', Kind.unpatched, Disp.std50, 0, 50),
  _fx('KFX Distortion', '', 'srrMenu'),
  _fx('KFX Distortion', '', 'bitcrushMenu'),
  _fx('KFX Stutter', '', 'stutterRateMenu'),
  _fx('KFX Stutter', '', 'stutterDirectionMenu'),
  _fx('KFX Stutter', '', 'stutterQuantizedMenu'),
  const Item('kfx.globalSidechainVolumeMenu', 'KFX Sidechain', '', 'Volume ducking', Kind.unpatched, Disp.std50, 0, 50),
  _fx('KFX Sidechain', '', 'sidechainSyncMenu'),
  _fx('KFX Sidechain', '', 'sidechainShapeMenu'),
  _fx('KFX Sidechain', '', 'sidechainAttackMenu'),
  _fx('KFX Sidechain', '', 'sidechainReleaseMenu'),
];

/// A DX7 voice's settings, as the Deluge's DX7 menu edits them. `dx7.op<k>.*` is operator k.
final dx7Items = <Item>[
  const Item('dx7.algorithm', 'DX7', 'Voice', 'Algorithm', Kind.source, Disp.int, 1, 32),
  const Item('dx7.feedback', 'DX7', 'Voice', 'Feedback', Kind.source, Disp.int, 0, 7),
  const Item('dx7.transpose', 'DX7', 'Voice', 'Transpose', Kind.source, Disp.cents, -24, 24),
  const Item('dx7.oscKeySync', 'DX7', 'Voice', 'Osc key sync', Kind.source, Disp.toggle, 0, 1),
  const Item('dx7.lfoWave', 'DX7', 'LFO', 'Wave', Kind.source, Disp.enum_, 0, 5, options: ['Triangle', 'Saw down', 'Saw up', 'Square', 'Sine', 'S&H']),
  const Item('dx7.lfoSpeed', 'DX7', 'LFO', 'Speed', Kind.source, Disp.int, 0, 99),
  const Item('dx7.lfoDelay', 'DX7', 'LFO', 'Delay', Kind.source, Disp.int, 0, 99),
  const Item('dx7.lfoPmd', 'DX7', 'LFO', 'Pitch depth', Kind.source, Disp.int, 0, 99),
  const Item('dx7.lfoAmd', 'DX7', 'LFO', 'Amp depth', Kind.source, Disp.int, 0, 99),
  for (var k = 1; k <= 6; k++) ...[
    Item('dx7.op$k.level', 'DX7', 'Op $k', 'Output level', Kind.source, Disp.int, 0, 99),
    Item('dx7.op$k.mode', 'DX7', 'Op $k', 'Frequency mode', Kind.source, Disp.enum_, 0, 1, options: const ['Ratio', 'Fixed']),
    Item('dx7.op$k.coarse', 'DX7', 'Op $k', 'Coarse', Kind.source, Disp.int, 0, 31),
    Item('dx7.op$k.fine', 'DX7', 'Op $k', 'Fine', Kind.source, Disp.int, 0, 99),
    Item('dx7.op$k.detune', 'DX7', 'Op $k', 'Detune', Kind.source, Disp.cents, -7, 7),
    for (var r = 1; r <= 4; r++) Item('dx7.op$k.r$r', 'DX7', 'Op $k', 'Rate $r', Kind.source, Disp.int, 0, 99),
    for (var r = 1; r <= 4; r++) Item('dx7.op$k.l$r', 'DX7', 'Op $k', 'Level $r', Kind.source, Disp.int, 0, 99),
    Item('dx7.op$k.velSens', 'DX7', 'Op $k', 'Velocity sens', Kind.source, Disp.int, 0, 7),
    Item('dx7.op$k.ampModSens', 'DX7', 'Op $k', 'Amp mod sens', Kind.source, Disp.int, 0, 3),
    Item('dx7.op$k.rateScale', 'DX7', 'Op $k', 'Rate scaling', Kind.source, Disp.int, 0, 7),
  ],
];

/// Every item the prototype knows: the synth catalogue, then the Kits additions.
final allItems = <Item>[...catalogue, ...kitRowItems, ...kitFxItems, ...dx7Items];
