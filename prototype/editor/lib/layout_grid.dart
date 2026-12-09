// PROTOTYPE — throwaway. Layout A: the Deluge's own shortcut grid as the way in to each setting.
//
// The 16 x 8 grid is the firmware's paramShortcutsForSounds (gui/ui/menus.cpp at the pin), with its
// second layer (paramShortcutsForSoundsSecondLayer: Env 3/4, LFO 3/4, voice count, unison spread,
// compressor ratio, stutter direction), and the two mod-source columns are modSourceShortcuts
// (gui/ui/sound_editor.cpp). Colours follow the Deluge's shortcut colours, muted to a stripe.
//
// - Tap a pad: the screen beside the grid (the Deluge's OLED, grown up) shows and edits it.
//   Tap the selected pad again: its second layer, as on the Deluge.
// - Patch cable: with a setting selected, tap a source pad (right two columns). The screen then
//   edits that cable's amount and polarity. Source pads that already feed the setting are lit.
// - Settings the synth mode doesn't use are greyed, as the Deluge greys them; a tap says why.
// - The rest (what has no pad: arp pattern, most of the randomizer, compressor, DX7, mod matrix,
//   MIDI out, ...): the Full menu button, the Deluge's menu as a list.
// In a window under 1240 dp the source columns move into the screen, and under 900 dp the screen
// goes below the grid.

import 'package:material_ui/material_ui.dart';

import 'catalogue.dart';
import 'catalogue.g.dart';
import 'controls.dart';
import 'model.dart';
import 'ui.dart';

// Each column lists its pads from the bottom row (y = 0) up, as the firmware does.
const _grid = <List<String?>>[
  ['sample0RepeatMenu', 'sample0ReverseMenu', 'sample0TimeStretchMenu', 'sample0PitchSpeedMenu', 'sample0RecorderMenu', 'file0SelectorMenu', 'sample0InterpolationMenu', 'sample0StartMenu'],
  ['sample1RepeatMenu', 'sample1ReverseMenu', 'sample1TimeStretchMenu', 'sample1PitchSpeedMenu', 'sample1RecorderMenu', 'file1SelectorMenu', 'sample1InterpolationMenu', 'sample1StartMenu'],
  ['source0VolumeMenu', 'source0TransposeMenu', 'osc0TypeMenu', 'osc0PulseWidthMenu', 'osc0PhaseMenu', 'source0FeedbackMenu', 'source0WaveIndexMenu', 'noiseMenu'],
  ['source1VolumeMenu', 'source1TransposeMenu', 'osc1TypeMenu', 'osc1PulseWidthMenu', 'osc1PhaseMenu', 'source1FeedbackMenu', 'source1WaveIndexMenu', 'oscSyncMenu'],
  ['modulator0Volume', 'modulator0TransposeMenu', null, null, 'modulator0PhaseMenu', 'modulator0FeedbackMenu', null, 'sequenceDirectionMenu'],
  ['modulator1Volume', 'modulator1TransposeMenu', null, null, 'modulator1PhaseMenu', 'modulator1FeedbackMenu', 'modulatorDestMenu', 'stutterRateMenu'],
  ['volumeMenu', 'masterTransposeMenu', 'vibratoMenu', 'panMenu', 'synthModeMenu', 'srrMenu', 'bitcrushMenu', 'clippingMenu'],
  ['portaMenu', 'polyphonyMenu', 'priorityMenu', 'unisonDetuneMenu', 'numUnisonMenu', 'threshold', null, 'foldMenu'],
  ['env1ReleaseMenu', 'env1SustainMenu', 'env1DecayMenu', 'env1AttackMenu', 'lpfMorphMenu', 'lpfModeMenu', 'lpfResMenu', 'lpfFreqMenu'],
  ['env2ReleaseMenu', 'env2SustainMenu', 'env2DecayMenu', 'env2AttackMenu', 'hpfMorphMenu', 'hpfModeMenu', 'hpfResMenu', 'hpfFreqMenu'],
  ['sidechainReleaseMenu', 'sidechainSyncMenu', 'sidechainVolumeShortcutMenu', 'sidechainAttackMenu', 'sidechainShapeMenu', null, 'bassMenu', 'bassFreqMenu'],
  ['arpRateMenu', 'arpSyncMenu', 'arpGateMenu', 'arpOctavesMenu', 'arpPresetModeMenu', '@name', 'trebleMenu', 'trebleFreqMenu'],
  ['lfo1RateMenu', 'lfo1SyncMenu', 'lfo1TypeMenu', 'modFXTypeMenu', 'modFXOffsetMenu', 'modFXFeedbackMenu', 'modFXDepthMenu', 'modFXRateMenu'],
  ['lfo2RateMenu', 'lfo2SyncMenu', 'lfo2TypeMenu', 'reverbAmountMenu', 'reverbPanMenu', 'reverbWidthMenu', 'reverbDampingMenu', 'reverbRoomSizeMenu'],
  ['delayRateMenu', 'delaySyncMenu', 'delayAnalogMenu', 'delayFeedbackMenu', 'delayPingPongMenu', null, null, null],
  [null, 'spreadVelocityMenu', 'randomizerLockMenu', 'randomizerNoteProbabilityMenu', null, null, null, null],
];

const _second = <(int, int), String>{
  (5, 7): 'stutterDirectionMenu',
  (7, 1): 'polyphonicVoiceCountMenu',
  (7, 4): 'stereoSpreadMenu',
  (7, 5): 'compRatio',
  (8, 0): 'env3ReleaseMenu', (8, 1): 'env3SustainMenu', (8, 2): 'env3DecayMenu', (8, 3): 'env3AttackMenu',
  (9, 0): 'env4ReleaseMenu', (9, 1): 'env4SustainMenu', (9, 2): 'env4DecayMenu', (9, 3): 'env4AttackMenu',
  (12, 0): 'lfo3RateMenu', (12, 1): 'lfo3SyncMenu', (12, 2): 'lfo3TypeMenu',
  (13, 0): 'lfo4RateMenu', (13, 1): 'lfo4SyncMenu', (13, 2): 'lfo4TypeMenu',
};

// The mod-source columns, bottom up; the second layer swaps LFO 1/2 for 3/4 and Env 1/2 for 3/4.
const _sources = <List<String?>>[
  [null, null, null, null, null, 'lfo1', 'envelope1', 'x'],
  ['aftertouch', 'velocity', 'random', 'note', 'compressor', 'lfo2', 'envelope2', 'y'],
];
const _sourceSecond = {'lfo1': 'lfo3', 'envelope1': 'envelope3', 'lfo2': 'lfo4', 'envelope2': 'envelope4'};

const _heads = ['Sample 1', 'Sample 2', 'Osc 1', 'Osc 2', 'FM 1', 'FM 2', 'Master', 'Voice', 'Env 1 · LPF', 'Env 2 · HPF', 'Sidech · EQ', 'Arp · EQ', 'LFO 1 · FX', 'LFO 2 · Rev', 'Delay', 'Random'];

// The Deluge's shortcut colours per pad, bottom up, as letters.
const _colours = ['SSSSSSSS', 'SSSSSSSS', 'OOOOOOON', 'OOOOOOOO', 'FF--FF-W', 'FF--FFFG', 'GGGGGRRR', 'GGGGGRRR', 'EEEEffff', 'EEEEffff', 'CCCCCCQQ', 'AAAAAWQQ', 'LLLXXXXX', 'LLLVVVVV', 'DDDDD---', '-GGG----'];
const _hue = {
  'S': Color(0xFF5FAF6A), 'O': Color(0xFF5E86D6), 'N': Color(0xFF4A5FA8), 'F': Color(0xFF9A72D0), 'G': Color(0xFFD9A441),
  'R': Color(0xFFD0605A), 'E': Color(0xFF5FAF6A), 'f': Color(0xFFDB7A4A), 'C': Color(0xFFE0B04A), 'Q': Color(0xFFC867B5),
  'A': Color(0xFF86A8D8), 'L': Color(0xFF9CCB9C), 'X': Color(0xFFE08E45), 'V': Color(0xFFD0605A), 'D': Color(0xFF52B8C4), 'W': Color(0xFFBFC3CA),
};

/// What the pad says: short, like the legend printed on the Deluge.
String _short(Item i) {
  const names = {
    'sample0TimeStretchMenu': 'Speed', 'sample1TimeStretchMenu': 'Speed', 'sample0PitchSpeedMenu': 'Pitch/spd', 'sample1PitchSpeedMenu': 'Pitch/spd',
    'sample0RecorderMenu': 'Record', 'sample1RecorderMenu': 'Record', 'file0SelectorMenu': 'File', 'file1SelectorMenu': 'File',
    'sample0InterpolationMenu': 'Interp', 'sample1InterpolationMenu': 'Interp', 'sample0StartMenu': 'Start', 'sample1StartMenu': 'Start',
    'sample0RepeatMenu': 'Repeat', 'sample1RepeatMenu': 'Repeat',
    'source0VolumeMenu': 'Level', 'source1VolumeMenu': 'Level', 'modulator0Volume': 'Level', 'modulator1Volume': 'Level',
    'osc0PulseWidthMenu': 'PW', 'osc1PulseWidthMenu': 'PW', 'osc0PhaseMenu': 'Phase', 'osc1PhaseMenu': 'Phase', 'modulator0PhaseMenu': 'Phase', 'modulator1PhaseMenu': 'Phase',
    'source0WaveIndexMenu': 'Wave idx', 'source1WaveIndexMenu': 'Wave idx', 'noiseMenu': 'Noise', 'oscSyncMenu': 'Sync',
    'sequenceDirectionMenu': 'Play dir', 'modulatorDestMenu': 'Dest', 'stutterRateMenu': 'Stutter', 'stutterDirectionMenu': 'Stut dir',
    'masterTransposeMenu': 'Transpose', 'synthModeMenu': 'Mode', 'srrMenu': 'Decimate', 'bitcrushMenu': 'Bitcrush', 'clippingMenu': 'Saturate',
    'portaMenu': 'Porta', 'polyphonyMenu': 'Poly', 'unisonDetuneMenu': 'Detune', 'numUnisonMenu': 'Unison', 'threshold': 'Comp', 'foldMenu': 'Fold',
    'polyphonicVoiceCountMenu': 'Voices', 'stereoSpreadMenu': 'Spread', 'compRatio': 'Ratio',
    'lpfMorphMenu': 'Morph', 'hpfMorphMenu': 'Morph', 'lpfResMenu': 'Res', 'hpfResMenu': 'Res', 'lpfFreqMenu': 'Freq', 'hpfFreqMenu': 'Freq',
    'sidechainVolumeShortcutMenu': 'Duck', 'bassFreqMenu': 'Bass Hz', 'trebleFreqMenu': 'Treb Hz',
    'arpPresetModeMenu': 'Arp', 'arpOctavesMenu': 'Octaves', 'modFXTypeMenu': 'Mod FX', 'modFXFeedbackMenu': 'Feedback',
    'reverbAmountMenu': 'Reverb', 'reverbDampingMenu': 'Damping', 'reverbRoomSizeMenu': 'Room', 'delayFeedbackMenu': 'Amount', 'delayAnalogMenu': 'Type',
    'spreadVelocityMenu': 'Vel spread', 'randomizerLockMenu': 'Lock', 'randomizerNoteProbabilityMenu': 'Note prob',
  };
  const shorter = {
    'Transpose': 'Transp', 'Release': 'Rel', 'Attack': 'Atk', 'Decay': 'Dec', 'Sustain': 'Sus', 'Feedback': 'Fdbk',
    'Wave idx': 'Wave', 'Pitch/spd': 'P/spd', 'Saturate': 'Satur', 'Bitcrush': 'Crush', 'Decimate': 'Decim', 'Damping': 'Damp',
    'Pingpong': 'Ping', 'Vel spread': 'Vel spr', 'Note prob': 'Note %', 'Priority': 'Prior', 'Octaves': 'Oct', 'Vibrato': 'Vibr',
    'Reverse': 'Rev', 'Record': 'Rec', 'Stutter': 'Stut', 'Play dir': 'Dir', 'Unison': 'Unis', 'Detune': 'Detun', 'Volume': 'Vol',
  };
  final n = names[i.id] ?? i.name;
  return shorter[n] ?? n;
}

String _shortSource(String s) => const {'compressor': 'Sidech', 'aftertouch': 'AftTch', 'velocity': 'Veloc', 'random': 'Rand'}[s] ?? sourceLabel(s);

class GridLayout extends StatelessWidget {
  const GridLayout({super.key, required this.model});
  final EditorModel model;
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final w = box.maxWidth;
        final narrow = w < 900;
        final sourcesOnGrid = w >= 1240;
        final grid = Padding(padding: const EdgeInsets.fromLTRB(12, 8, 8, 8), child: _Grid(model: model, sources: sourcesOnGrid));
        final screen = _Screen(model: model, sourceChips: !sourcesOnGrid);
        if (narrow) {
          return Column(children: [
            SizedBox(height: 8 * 56 + 48, child: grid),
            const Hr(),
            Expanded(child: screen),
          ]);
        }
        return Row(children: [
          Expanded(child: grid),
          const Vr(),
          SizedBox(width: sourcesOnGrid ? 380 : 300, child: screen),
        ]);
      });
}

class _Grid extends StatelessWidget {
  const _Grid({required this.model, required this.sources});
  final EditorModel model;
  final bool sources;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    final cols = 16 + (sources ? 2 : 0);
    return Column(children: [
      SizedBox(
        height: 28,
        child: Row(children: [
          for (var x = 0; x < cols; x++) ...[
            if (x == 16) const SizedBox(width: 12),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Text(
                  x < 16 ? _head(x) : (x == 16 ? 'Mod' : 'sources'),
                  maxLines: 2,
                  overflow: TextOverflow.clip,
                  style: t.label.copyWith(fontSize: 10, letterSpacing: 0.2, height: 1.2, color: x >= 16 ? t.accent : t.text3),
                ),
              ),
            ),
          ],
        ]),
      ),
      const SizedBox(height: 4),
      for (var y = 7; y >= 0; y--)
        Expanded(
          child: Padding(
            padding: EdgeInsets.zero,
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (var x = 0; x < cols; x++) ...[
                if (x == 16) const SizedBox(width: 12),
                Expanded(child: x < 16 ? _pad(context, x, y) : _source(context, x - 16, y)),
              ],
            ]),
          ),
        ),
    ]);
  }

  String _head(int x) {
    final l2 = model.secondLayer.contains(x);
    return switch (x) {
      8 => l2 ? 'Env 3 · LPF' : _heads[x],
      9 => l2 ? 'Env 4 · HPF' : _heads[x],
      12 => l2 ? 'LFO 3 · FX' : _heads[x],
      13 => l2 ? 'LFO 4 · Rev' : _heads[x],
      _ => model.fm && (x == 2 || x == 3) ? 'Carrier ${x - 1}' : _heads[x],
    };
  }

  String? _at(int x, int y) => model.secondLayer.contains(x) && _second.containsKey((x, y)) ? _second[(x, y)] : _grid[x][y];

  Widget _pad(BuildContext context, int x, int y) {
    final t = Tk.of(context);
    final id = _at(x, y);
    if (id == null) {
      return Padding(padding: const EdgeInsets.only(right: 4, bottom: 4), child: Container(decoration: BoxDecoration(borderRadius: BorderRadius.circular(6), border: Border.all(color: t.line.withValues(alpha: 0.5)))));
    }
    final m = model;
    final hue = _hue[_colours[x][y]] ?? t.text3;
    if (id == '@name') {
      return _PadBox(hue: hue, label: 'Name', value: m.name, on: false, dim: false, onTap: () {
        m.status = 'The preset\'s name: rename it in the bar above';
        m.select(m.selected);
      });
    }
    final i = item(id);
    final shows = m.shows(i);
    final on = m.selected == id;
    final layered = _second.containsKey((x, y));
    return _PadBox(
      hue: hue,
      label: _short(i),
      value: i.isAction ? '' : m.fmt(i),
      on: on,
      dim: !shows,
      song: i.notInPreset,
      layer: layered ? (m.secondLayer.contains(x) ? 2 : 1) : null,
      mods: [for (final c in m.cablesInto(i)) sourceColor(c.source)],
      onTap: () {
        if (on && layered) {
          m.toggleLayer(x);
          m.select(_at(x, y)!);
        } else {
          m.select(id);
        }
      },
    );
  }

  Widget _source(BuildContext context, int col, int y) {
    final t = Tk.of(context);
    final m = model;
    final base = _sources[col][y];
    if (base == null) {
      return Padding(padding: const EdgeInsets.only(right: 4, bottom: 4), child: Container(decoration: BoxDecoration(borderRadius: BorderRadius.circular(6), border: Border.all(color: t.line.withValues(alpha: 0.5)))));
    }
    final second = _sourceSecond[base];
    final s = second != null && m.cableSource == second ? second : base;
    final sel = m.item0!;
    final feeds = sel.dest != null && m.cableFor(s, sel.dest!) != null;
    final can = sel.dest != null && m.cantPatch(s, sel) == null;
    return _PadBox(
      hue: sourceColor(s),
      label: _shortSource(s),
      value: feeds ? EditorModel.amount(m.cableFor(s, sel.dest!)!.amount) : '',
      on: m.cableSource == s,
      lit: feeds,
      dim: !can,
      layer: second == null ? null : (s == second ? 2 : 1),
      onTap: () {
        // A second tap on a source with a second layer switches to it, as on the Deluge.
        if (second != null && m.cableSource == base) {
          m.patch(second);
        } else if (second != null && m.cableSource == second) {
          m.patch(base);
        } else {
          m.patch(s);
        }
      },
    );
  }
}

class _PadBox extends StatelessWidget {
  const _PadBox({required this.hue, required this.label, required this.value, required this.on, required this.dim, required this.onTap, this.layer, this.mods = const [], this.lit = false, this.song = false});
  final Color hue;
  final String label;
  final String value;
  final bool on;
  final bool dim;
  final bool lit;
  final bool song;
  final int? layer;
  final List<Color> mods;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    return Opacity(
      opacity: dim ? 0.3 : 1,
      child: Hover(
        onTap: onTap,
        builder: (_, h) => Padding(padding: const EdgeInsets.only(right: 4, bottom: 4), child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: on ? t.accentSoft : (lit ? hue.withValues(alpha: 0.16) : (h ? t.bg2 : t.bg1)),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: on ? t.accent : (lit ? hue.withValues(alpha: 0.6) : t.line)),
          ),
          child: Stack(children: [
            Positioned(left: 0, top: 0, bottom: 0, width: 3, child: ColoredBox(color: dim ? t.bg3 : hue.withValues(alpha: 0.8))),
            Padding(
              padding: const EdgeInsets.fromLTRB(7, 5, 4, 4),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(label, maxLines: 1, style: t.cap.copyWith(fontSize: 11, color: on ? t.text : t.text2, fontWeight: FontWeight.w600)),
                    ),
                  ),
                  if (layer != null) Text(layer == 2 ? '2' : '1', style: t.label.copyWith(fontSize: 9, color: layer == 2 ? t.warn : t.text3.withValues(alpha: 0.7))),
                ]),
                const Spacer(),
                Row(children: [
                  Expanded(child: Text(value, maxLines: 1, overflow: TextOverflow.clip, softWrap: false, style: t.numSmall.copyWith(fontSize: 11, color: t.text3))),
                  for (final c in mods) Container(width: 5, height: 5, margin: const EdgeInsets.only(left: 2), decoration: BoxDecoration(color: c, shape: BoxShape.circle)),
                ]),
              ]),
            ),
          ]),
        )),
      ),
    );
  }
}

/// The screen beside the grid: the selected setting, its value, the cables into it; or the cable
/// being edited; or the full menu.
class _Screen extends StatelessWidget {
  const _Screen({required this.model, required this.sourceChips});
  final EditorModel model;
  final bool sourceChips;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    final m = model;
    if (m.gridMenu) return _FullMenu(model: m);
    final i = m.item0!;
    final shows = m.shows(i);
    final editing = m.editing;
    final into = m.cablesInto(i);
    return Container(
      color: t.bg1,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 14, 16, 16), children: [
            Label([i.section, if (i.group.isNotEmpty) i.group.replaceAll(' > ', ' › ')].join('  ›  ')),
            const SizedBox(height: 4),
            Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Expanded(child: Text(m.label(i), maxLines: 1, overflow: TextOverflow.ellipsis, style: t.title)),
              Text(m.fmt(i), style: t.display.copyWith(color: shows ? t.text : t.text3, fontFeatures: const [FontFeature.tabularFigures()])),
            ]),
            const SizedBox(height: 10),
            if (!shows) ...[
              _Note(icon: Icons.visibility_off_outlined, text: 'Greyed out: ${m.hiddenWhy(i)}. The Deluge greys this pad too. It keeps its value and returns when the sound uses it.'),
              const SizedBox(height: 10),
            ],
            if (i.notInPreset) ...[
              _Note(icon: Icons.info_outline_rounded, text: i.kind == Kind.song ? 'The Song\'s reverb, not this sound\'s: not saved in the preset.' : 'A clip setting: not saved in the preset.'),
              const SizedBox(height: 10),
            ],
            Opacity(opacity: shows ? 1 : 0.4, child: IgnorePointer(ignoring: !shows, child: ValueControl(model: m, item: i))),
            const SizedBox(height: 20),
            if (editing != null) ...[
              Row(children: [
                Label('Cable'),
                const SizedBox(width: 8),
                Expanded(child: Text('${sourceLabel(editing.source)}  →  ${m.label(i)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodyM)),
                Btn('Done', kind: BtnKind.ghost, onTap: m.doneCable),
              ]),
              const SizedBox(height: 6),
              CableBar(model: m, cable: editing),
              const SizedBox(height: 16),
            ],
            if (i.dest != null) ...[
              Label(into.isEmpty ? 'No cables into it' : 'Cables into it  ·  ${into.length}'),
              const SizedBox(height: 4),
              for (final c in into) CableRow(model: m, cable: c, showDest: false),
              const SizedBox(height: 8),
              if (sourceChips) ...[
                Text('Patch from:', style: t.cap),
                const SizedBox(height: 4),
                SourceChips(model: m, item: i, onPick: m.patch),
              ] else
                Text('To patch a cable into it, tap a source pad: the two columns on the right. Tap LFO or Env again for 3 and 4.', style: t.small),
            ] else if (!i.isAction && i.fixedCable == null)
              Text('Not a cable destination.', style: t.small),
          ]),
        ),
        const Hr(),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(children: [
            Btn('Full menu', icon: Icons.list_rounded, tooltip: 'Everything, including what has no pad', onTap: () => m.setGridMenu(true)),
            const SizedBox(width: 12),
            Expanded(child: Text('${m.modeName}: ${m.hiddenCount} pads greyed', maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.right, style: t.cap)),
          ]),
        ),
      ]),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note({required this.icon, required this.text});
  final IconData icon;
  final String text;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: t.bg2, borderRadius: BorderRadius.circular(8)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, size: 18, color: t.text3),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: t.small)),
      ]),
    );
  }
}

/// The Deluge's menu as one list: every setting, the ones with no pad included. A tap selects it.
class _FullMenu extends StatelessWidget {
  const _FullMenu({required this.model});
  final EditorModel model;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    final m = model;
    final onGrid = {for (final c in _grid) ...c.whereType<String>(), ..._second.values};
    final sections = <String>[];
    for (final i in catalogue) {
      if (!sections.contains(i.section)) sections.add(i.section);
    }
    return Container(
      color: t.bg1,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
          child: Row(children: [
            Expanded(child: Text('Full menu', style: t.title)),
            Text('no pad: ', style: t.cap),
            Container(width: 8, height: 8, decoration: BoxDecoration(color: t.accent, shape: BoxShape.circle)),
            IconBtn(Icons.close_rounded, tooltip: 'Back to the setting', onTap: () => m.setGridMenu(false)),
          ]),
        ),
        const Hr(),
        Expanded(
          child: ListView(padding: const EdgeInsets.symmetric(vertical: 8), children: [
            for (final s in sections) ...[
              Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 4), child: Label(s)),
              for (final i in catalogue)
                if (i.section == s && m.shows(i))
                  Hover(
                    onTap: () {
                      m.setGridMenu(false);
                      m.select(i.id);
                    },
                    builder: (_, h) => Container(
                      height: 48,
                      margin: const EdgeInsets.symmetric(horizontal: 6),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      decoration: BoxDecoration(color: m.selected == i.id ? t.accentSoft : (h ? t.bg2 : Colors.transparent), borderRadius: BorderRadius.circular(6)),
                      child: Row(children: [
                        SizedBox(width: 14, child: onGrid.contains(i.id) ? null : Container(width: 6, height: 6, decoration: BoxDecoration(color: t.accent, shape: BoxShape.circle))),
                        Expanded(child: Text([if (i.group.isNotEmpty) i.group, i.name].join(' › '), maxLines: 1, overflow: TextOverflow.ellipsis, style: t.body.copyWith(color: i.notInPreset ? t.text3 : t.text))),
                        Text(m.fmt(i), style: t.numSmall),
                      ]),
                    ),
                  ),
            ],
          ]),
        ),
      ]),
    );
  }
}
