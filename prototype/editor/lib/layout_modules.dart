// PROTOTYPE — throwaway. Layout C: a module list and a detail pane.
//
// - The left column lists the sound as modules in groups (Sources, Filters, Modulation, Play, FX,
//   Output, Not in the preset). A group's header collapses it. Each module shows a one-line summary;
//   the selected one opens to show its main values.
// - The detail pane edits the selected module: a row per setting, label, control, and a cable
//   button. A row lists the cables into it under it.
// - Patch cable, two ways: a row's cable button (pick a source; the row then sets the amount and
//   polarity), or the Patch cables module (+ New cable: a source, then a destination from every
//   setting that can take it). That module is also the whole mod matrix.
// - Settings the synth mode doesn't use leave the module, and each module ends with what it hides
//   and why. Modules with nothing to show (FM mod 1 and 2 outside FM) leave the list; "Show hidden"
//   brings them back, greyed.
// Under 900 dp the list sits above the pane.

import 'package:material_ui/material_ui.dart';

import 'catalogue.dart';
import 'catalogue.g.dart';
import 'controls.dart';
import 'kit_catalogue.dart';
import 'model.dart';
import 'sample_views.dart';
import 'ui.dart';

class _Module {
  const _Module(this.key, this.title, this.icon, this.items, {this.summary});
  final String key;
  final String title;
  final IconData icon;
  final List<Item> Function(EditorModel m) items; // all of them, shown or not
  final String Function(EditorModel m)? summary;
}

List<Item> _sec(String s, [String? group]) => [for (final i in allItems) if (i.section == s && (group == null || i.group == group)) i];

String _vals(EditorModel m, List<String> ids) => ids.map((id) => m.fmt(item(id))).join(' · ');

final _groups = <(String, List<_Module>)>[
  ('Sources', [
    _Module('Synth', 'Synth mode', Icons.tune_rounded, (_) => [item('synthModeMenu')], summary: (m) => m.modeName),
    for (final o in [0, 1])
      _Module('Oscillator ${o + 1}', 'Oscillator ${o + 1}', Icons.waves_rounded, (_) => _sec('Oscillator ${o + 1}'),
          summary: (m) => m.fm ? 'Carrier · ${_vals(m, ['source${o}TransposeMenu', 'source${o}FeedbackMenu'])}' : '${m.oscType(o)} · ${m.fmt(item('source${o}TransposeMenu'))} st'),
    for (final o in [1, 2]) _Module('FM mod $o', 'FM modulator $o', Icons.waves_rounded, (_) => _sec('FM mod $o')),
    _Module('Osc mixer', 'Mixer', Icons.merge_type_rounded, (_) => _sec('Osc mixer'), summary: (m) => m.fm ? _vals(m, ['source0VolumeMenu', 'source1VolumeMenu', 'modulator0Volume', 'modulator1Volume']) : _vals(m, ['source0VolumeMenu', 'source1VolumeMenu', 'noiseMenu'])),
  ]),
  ('Filters', [
    _Module('Filters', 'Filters', Icons.filter_alt_outlined, (_) => _sec('Filters'), summary: (m) => 'LPF ${_vals(m, ['lpfModeMenu', 'lpfFreqMenu'])}  ·  HPF ${m.fmt(item('hpfModeMenu'))}'),
  ]),
  ('Modulation', [
    for (final n in [1, 2, 3, 4])
      _Module('Envelope $n', n == 1 ? 'Envelope 1  ·  amp' : 'Envelope $n', Icons.show_chart_rounded, (_) => _sec('Envelope $n'),
          summary: (m) => 'A ${m.fmt(item('env${n}AttackMenu'))}  D ${m.fmt(item('env${n}DecayMenu'))}  S ${m.fmt(item('env${n}SustainMenu'))}  R ${m.fmt(item('env${n}ReleaseMenu'))}'),
    for (final n in [1, 2, 3, 4])
      _Module('LFO $n', 'LFO $n  ·  ${n.isOdd ? 'per sound' : 'per voice'}', Icons.waves_outlined, (_) => _sec('LFO $n'), summary: (m) => _vals(m, ['lfo${n}TypeMenu', 'lfo${n}RateMenu', 'lfo${n}SyncMenu'])),
    _Module('Cables', 'Patch cables', Icons.cable_rounded, (_) => const [], summary: (m) => '${m.cables.length} cables'),
  ]),
  ('Play', [
    _Module('Master', 'Master', Icons.volume_up_outlined, (_) => [for (final i in _sec('Master')) if (i.id != 'synthModeMenu') i], summary: (m) => _vals(m, ['volumeMenu', 'panMenu'])),
    _Module('Voice', 'Voice and unison', Icons.people_outline_rounded, (_) => _sec('Voice'), summary: (m) => '${m.fmt(item('polyphonyMenu'))} · unison ${m.fmt(item('numUnisonMenu'))}'),
    _Module('Arpeggiator', 'Arpeggiator', Icons.stairs_outlined, (_) => _sec('Arpeggiator'), summary: (m) => m.arpOn ? m.fmt(item('arpPresetModeMenu')) : 'Off'),
    _Module('Randomizer', 'Randomizer', Icons.casino_outlined, (_) => _sec('Randomizer')),
  ]),
  ('FX', [
    for (final g in ['EQ', 'Distortion', 'Mod-FX', 'Delay', 'Stutter']) _Module(g, g, Icons.auto_awesome_outlined, (_) => _sec('FX', g)),
    _Module('Reverb', 'Reverb send', Icons.blur_on_rounded, (_) => [item('reverbAmountMenu')]),
    _Module('Compressor', 'Compressor', Icons.compress_rounded, (_) => _sec('Compressor')),
    _Module('Sidechain', 'Sidechain', Icons.compare_arrows_rounded, (_) => _sec('Sidechain')),
  ]),
  ('Output', [
    _Module('MIDI', 'MIDI out', Icons.settings_input_svideo_rounded, (_) => _sec('MIDI'), summary: (m) => 'Channel ${m.fmt(item('outputMidiChannelMenu'))}'),
  ]),
  ('Not in the preset', [
    _Module('Song reverb', 'Song reverb', Icons.blur_on_rounded, (_) => [for (final i in _sec('FX', 'Reverb')) if (i.kind == Kind.song) i, ..._sec('FX', 'Reverb > Sidechain')]),
    _Module('Clip', 'Bend range, play direction', Icons.content_cut_rounded, (_) => [..._sec('Bend range'), ..._sec('Play direction')]),
  ]),
];

/// A Kit's drum: the Synth's modules, without what a preset doesn't hold.
final _drumGroups = [for (final g in _groups) if (g.$1 != 'Not in the preset') g];

/// Kit FX: the Kit's own effects (the Kit FX menu), unpatched.
final _kitFxGroups = <(String, List<_Module>)>[
  ('Kit', [
    _Module('KFX Master', 'Master', Icons.volume_up_outlined, (_) => _sec('KFX Master'), summary: (m) => _vals(m, ['kfx.globalLevelMenu', 'kfx.globalPanMenu', 'kfx.globalPitchMenu'])),
    _Module('KFX Arp', 'Kit arpeggiator', Icons.stairs_outlined, (_) => _sec('KFX Arp'), summary: (m) => m.v['kfx.arpModeMenu'] == 1 ? 'On' : 'Off'),
  ]),
  ('Filters', [
    _Module('KFX Filters', 'Filters', Icons.filter_alt_outlined, (_) => _sec('KFX Filters'), summary: (m) => 'LPF ${_vals(m, ['kfx.lpfModeMenu', 'kfx.globalLPFFreqMenu'])}  ·  HPF ${_vals(m, ['kfx.hpfModeMenu'])}'),
  ]),
  ('FX', [
    for (final g in ['EQ', 'Delay', 'Reverb', 'Mod-FX', 'Distortion', 'Stutter'])
      _Module('KFX $g', g == 'Reverb' ? 'Reverb send' : g, Icons.auto_awesome_outlined, (_) => _sec('KFX $g')),
    _Module('KFX Comp', 'Compressor', Icons.compress_rounded, (_) => _sec('KFX Comp')),
    _Module('KFX Sidechain', 'Sidechain', Icons.compare_arrows_rounded, (_) => _sec('KFX Sidechain')),
  ]),
];

List<(String, List<_Module>)> groupsFor(EditorModel m) => m.kitFx ? _kitFxGroups : (m.kit != null ? _drumGroups : _groups);

_Module _find(String key) => [..._groups, ..._kitFxGroups].expand((g) => g.$2).firstWhere((x) => x.key == key);

class ModuleLayout extends StatelessWidget {
  const ModuleLayout({super.key, required this.model});
  final EditorModel model;
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final narrow = box.maxWidth < 900;
        final list = ModuleList(model: model);
        final pane = ModuleDetail(model: model);
        if (narrow) {
          return Column(children: [SizedBox(height: box.maxHeight * 0.42, child: list), const Hr(), Expanded(child: pane)]);
        }
        return Row(children: [SizedBox(width: box.maxWidth >= 1240 ? 360 : 320, child: list), const Vr(), Expanded(child: pane)]);
      });
}

class ModuleList extends StatelessWidget {
  const ModuleList({super.key, required this.model, this.header});
  final EditorModel model;
  final Widget? header; // the drill-down variant's way back to the drums
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    final m = model;
    return Container(
      color: t.bg1,
      child: Column(children: [
        ?header,
        if (m.kitFx)
          SizedBox(height: 48, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Align(alignment: Alignment.centerLeft, child: Text('Kit FX  ·  the whole Kit, after every drum', maxLines: 1, overflow: TextOverflow.ellipsis, style: t.cap))))
        else
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
          child: Row(children: [
            Expanded(child: LayoutBuilder(builder: (_, b) => Text(b.maxWidth < 150 ? '${m.hiddenCount} hidden' : '${m.modeName}  ·  ${m.hiddenCount} hidden', maxLines: 1, overflow: TextOverflow.ellipsis, style: t.cap))),
            Hover(
              onTap: () => m.setShowHidden(!m.showHidden),
              builder: (_, h) => hitBox(Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(m.showHidden ? Icons.visibility_rounded : Icons.visibility_off_outlined, size: 18, color: m.showHidden ? t.accent : t.text3),
                const SizedBox(width: 6),
                Text('Show hidden', style: t.small.copyWith(color: h || m.showHidden ? t.text : t.text2)),
              ])),
            ),
          ]),
        ),
        const Hr(),
        Expanded(
          child: ListView(padding: const EdgeInsets.only(bottom: 56), children: [
            for (final (g, mods) in groupsFor(m)) ...[
              Hover(
                onTap: () => m.toggleGroup(g),
                builder: (_, h) => Container(
                  height: 44,
                  padding: const EdgeInsets.only(left: 12, right: 16),
                  color: h ? t.bg2 : Colors.transparent,
                  child: Row(children: [
                    Icon(m.collapsed.contains(g) ? Icons.chevron_right_rounded : Icons.expand_more_rounded, size: 20, color: t.text3),
                    const SizedBox(width: 6),
                    Label(g),
                    const Spacer(),
                    if (m.collapsed.contains(g)) Text('${mods.length}', style: t.cap),
                  ]),
                ),
              ),
              if (!m.collapsed.contains(g))
                for (final x in mods)
                  if (m.showHidden || x.key == 'Cables' || x.items(m).any(m.shows)) _row(context, x),
              if (!m.collapsed.contains(g) && !m.showHidden)
                for (final x in mods)
                  if (x.key != 'Cables' && !x.items(m).any(m.shows))
                    Padding(padding: const EdgeInsets.fromLTRB(44, 0, 16, 8), child: Text('${x.title}: ${m.hiddenWhy(x.items(m).first)}', style: t.cap.copyWith(fontSize: 11))),
            ],
          ]),
        ),
      ]),
    );
  }

  Widget _row(BuildContext context, _Module x) {
    final t = Tk.of(context);
    final m = model;
    final on = m.module == x.key;
    final items = x.items(m);
    final hidden = x.key != 'Cables' && !items.any(m.shows);
    final cables = x.key == 'Cables' ? 0 : m.cables.where((c) => items.any((i) => i.dest == c.dest) || c.source == _sourceOf(x.key)).length;
    final shown = [for (final i in items) if (m.shows(i) && !i.isAction) i];
    return Opacity(
      opacity: hidden ? 0.4 : 1,
      child: Hover(
        onTap: () => m.setModule(x.key),
        builder: (_, h) => Container(
          margin: const EdgeInsets.fromLTRB(8, 0, 8, 2),
          padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
          constraints: const BoxConstraints(minHeight: 52),
          decoration: BoxDecoration(
            color: on ? t.accentSoft : (h ? t.bg2 : Colors.transparent),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: on ? t.accentLine : Colors.transparent),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(x.icon, size: 18, color: on ? t.accent : t.text3),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(x.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodyM),
                  Text(x.summary?.call(m) ?? (shown.isEmpty ? '—' : shown.take(3).map(m.fmt).join(' · ')), maxLines: 1, overflow: TextOverflow.ellipsis, style: t.cap),
                ]),
              ),
              if (cables > 0) ...[const SizedBox(width: 6), Tag('$cables', color: t.accent)],
            ]),
            // The selected module opens: its main values at a glance.
            if (on && shown.isNotEmpty && x.key != 'Synth')
              Padding(
                padding: const EdgeInsets.only(left: 28, top: 6),
                child: Column(children: [
                  for (final i in shown.take(4))
                    SizedBox(
                      height: 20,
                      child: Row(children: [
                        SizedBox(width: 90, child: Text(i.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.cap.copyWith(fontSize: 11))),
                        Expanded(child: Container(height: 3, alignment: Alignment.centerLeft, color: t.bg3, child: FractionallySizedBox(widthFactor: m.frac(i).clamp(0.02, 1.0), child: Container(color: t.accent.withValues(alpha: 0.7))))),
                        SizedBox(width: 72, child: Text(m.fmt(i), textAlign: TextAlign.right, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.numSmall.copyWith(fontSize: 11))),
                      ]),
                    ),
                ]),
              ),
          ]),
        ),
      ),
    );
  }
}

String? _sourceOf(String module) {
  if (module.startsWith('Envelope ')) return 'envelope${module.substring(9)}';
  if (module.startsWith('LFO ')) return 'lfo${module.substring(4)}';
  return null;
}

class ModuleDetail extends StatelessWidget {
  const ModuleDetail({super.key, required this.model});
  final EditorModel model;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    final m = model;
    final x = _find(m.module);
    if (x.key == 'Cables') return _Cables(model: m);
    final all = x.items(m);
    final shown = [for (final i in all) if (m.shows(i)) i];
    final hidden = [for (final i in all) if (!m.shows(i)) i];
    final src = _sourceOf(x.key);
    final rows = <Widget>[];
    String? lastGroup;
    final osc = x.key == 'Oscillator 1' ? 0 : (x.key == 'Oscillator 2' ? 1 : null);
    final type = osc == null || m.fm ? null : m.oscType(osc);
    for (final i in shown) {
      // Start and end are markers on the waveform (§13.2), not rows.
      if (i.id.endsWith('StartMenu') || i.id.endsWith('EndMenu')) continue;
      if (i.id.startsWith('file') && i.id.endsWith('SelectorMenu') && (type == 'Sample' || type == 'Wavetable')) continue;
      if (i.kind == Kind.dx7 && type == 'Dx7') continue;
      if (i.group.isNotEmpty && i.group != lastGroup) rows.add(Padding(padding: const EdgeInsets.only(top: 12, bottom: 4), child: Label(i.group.replaceAll(' > ', ' › '))));
      lastGroup = i.group;
      rows.add(SettingRow(model: m, item: i));
      // The sample, wavetable or DX7 patch sits under the oscillator's Type.
      if (osc != null && i.id == 'osc${osc}TypeMenu') {
        final panel = oscPanel(m, osc);
        if (panel != null) rows.add(Padding(padding: const EdgeInsets.only(top: 8, bottom: 12), child: panel));
      }
    }
    return Container(
      color: t.bg0,
      child: ListView(padding: const EdgeInsets.fromLTRB(20, 16, 20, 64), children: [
        Row(children: [
          Icon(x.icon, size: 22, color: t.text3),
          const SizedBox(width: 10),
          Expanded(child: Text(x.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.display)),
          if (x.key == 'Song reverb' || x.key == 'Clip') Tag('not in the preset', color: t.warn),
        ]),
        const SizedBox(height: 12),
        ...rows,
        if (src != null) ...[
          const SizedBox(height: 16),
          Label('${sourceLabel(src)} patches to'),
          const SizedBox(height: 4),
          for (final c in m.cables.where((c) => c.source == src)) CableRow(model: m, cable: c, showSource: false),
          if (!m.cables.any((c) => c.source == src)) Text('Nothing yet. Patch it from a setting\'s cable button, or in Patch cables.', style: t.small),
        ],
        if (hidden.isNotEmpty) ...[
          const SizedBox(height: 20),
          Label('Hidden in ${m.modeName}  ·  ${hidden.length}'),
          const SizedBox(height: 6),
          for (final i in hidden)
            SizedBox(
              height: 28,
              child: Row(children: [
                Icon(Icons.visibility_off_outlined, size: 14, color: t.text3),
                const SizedBox(width: 8),
                Text(i.name, style: t.small.copyWith(color: t.text3)),
                Text('  ·  ${m.hiddenWhy(i)}', style: t.cap),
              ]),
            ),
        ],
      ]),
    );
  }
}

/// One setting: its name, its control, its cable button; the cables into it underneath.
class SettingRow extends StatelessWidget {
  const SettingRow({super.key, required this.model, required this.item});
  final EditorModel model;
  final Item item;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    final m = model;
    final i = item;
    final into = m.cablesInto(i);
    final on = m.selected == i.id;
    final narrow = MediaQuery.sizeOf(context).width < 1100;
    final cableBtn = i.dest == null
        ? const SizedBox(width: 48)
        : Hover(
            tooltip: 'Patch a cable into ${m.label(i)}',
            onTap: () {
              m.select(i.id);
              m.openSources();
            },
            builder: (_, h) => hitBox(Container(
              height: 44,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(color: h ? t.bg3 : t.bg2, borderRadius: BorderRadius.circular(8), border: Border.all(color: into.isEmpty ? t.line : t.accentLine)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.cable_rounded, size: 18, color: into.isEmpty ? t.text3 : t.accent),
                if (into.isNotEmpty) ...[const SizedBox(width: 4), Text('${into.length}', style: t.numSmall.copyWith(color: t.text))],
              ]),
            )),
          );
    final name = SizedBox(
      width: narrow ? 120 : 160,
      child: Text(i.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.body.copyWith(color: on ? t.text : t.text2, fontWeight: on ? FontWeight.w600 : FontWeight.w400)),
    );
    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          name,
          const SizedBox(width: 12),
          Expanded(child: Align(alignment: Alignment.centerLeft, child: _control(context, on, into))),
          const SizedBox(width: 8),
          cableBtn,
        ]),
        for (final c in into)
          Padding(
            padding: EdgeInsets.only(left: narrow ? 120 : 172),
            child: m.cableSource == c.source && on
                ? Container(
                    padding: const EdgeInsets.all(8),
                    margin: const EdgeInsets.only(top: 4),
                    decoration: BoxDecoration(color: t.bg1, borderRadius: BorderRadius.circular(8), border: Border.all(color: t.line)),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Container(width: 8, height: 8, decoration: BoxDecoration(color: sourceColor(c.source), shape: BoxShape.circle)),
                        const SizedBox(width: 8),
                        Expanded(child: Text('${sourceLabel(c.source)} → ${m.label(i)}', style: t.bodyM)),
                        Btn('Done', kind: BtnKind.ghost, onTap: m.doneCable),
                      ]),
                      CableBar(model: m, cable: c),
                    ]),
                  )
                : CableRow(model: m, cable: c, showDest: false),
          ),
        if (on && m.choosingSource)
          Container(
            margin: EdgeInsets.only(left: narrow ? 120 : 172, top: 4),
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(color: t.bg1, borderRadius: BorderRadius.circular(8), border: Border.all(color: t.accentLine)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text('Patch into ${m.label(i)} from:', style: t.bodyM)),
                Btn('Cancel', kind: BtnKind.ghost, onTap: m.doneCable),
              ]),
              SourceChips(model: m, item: i, onPick: m.patch),
            ]),
          ),
      ]),
    );
  }
}

extension on SettingRow {
  /// As the shipped Editor: a continuous Setting is a knob and its value; selected, the bar with
  /// − and + beside the knob sets it. Choices are chips.
  Widget _control(BuildContext context, bool on, List<Cable> into) {
    final t = Tk.of(context);
    final m = model;
    final i = this.item;
    final continuous = !(i.id == 'synthModeMenu' || i.disp == Disp.enum_ || i.disp == Disp.toggle || i.isAction || i.disp == Disp.sync);
    if (!continuous) return ValueControl(model: m, item: i, dense: true);
    final knob = KnobArc(frac: m.frac(i), centred: m.centred(i), size: 34, on: on, mods: [for (final c in into) sourceColor(c.source)]);
    if (on) return Row(children: [knob, const SizedBox(width: 8), Expanded(child: ValueControl(model: m, item: i, dense: true))]);
    return Hover(
      onTap: () => m.select(i.id),
      builder: (_, h) => SizedBox(
        height: 48,
        child: Row(children: [
          knob,
          const SizedBox(width: 12),
          Flexible(child: Text(m.fmt(i), maxLines: 1, overflow: TextOverflow.ellipsis, style: t.num.copyWith(fontWeight: FontWeight.w600, color: h ? t.text : t.text2))),
        ]),
      ),
    );
  }
}

/// The Patch cables module: every cable, and a new one made in two steps.
class _Cables extends StatelessWidget {
  const _Cables({required this.model});
  final EditorModel model;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    final m = model;
    final s = m.newCableSource;
    final editing = m.editing;
    return Container(
      color: t.bg0,
      child: ListView(padding: const EdgeInsets.fromLTRB(20, 16, 20, 64), children: [
        Row(children: [
          Icon(Icons.cable_rounded, size: 22, color: t.text3),
          const SizedBox(width: 10),
          Expanded(child: Text('Patch cables', style: t.display)),
          if (s == null) Btn('New cable', icon: Icons.add_rounded, kind: BtnKind.primary, onTap: () => m.startNewCable('')) else Btn('Cancel', kind: BtnKind.ghost, onTap: () => m.startNewCable(null)),
        ]),
        const SizedBox(height: 12),
        if (s != null && s.isEmpty) ...[
          Label('New cable  ·  1  From'),
          const SizedBox(height: 6),
          SourceChips(model: m, item: item('lpfFreqMenu'), sources: [for (final p in patchSources) p.$1], onPick: m.startNewCable),
          const SizedBox(height: 16),
        ],
        if (s != null && s.isNotEmpty) ...[
          Label('New cable  ·  2  ${sourceLabel(s)} to'),
          const SizedBox(height: 6),
          for (final (g, mods) in _groups)
            for (final x in mods)
              if (x.items(m).any((i) => m.shows(i) && i.dest != null && i.kind != Kind.cable && m.cantPatch(s, i) == null)) ...[
                Padding(padding: const EdgeInsets.only(top: 6, bottom: 2), child: Text('$g › ${x.title}', style: t.cap)),
                Wrap(spacing: 4, children: [
                  for (final i in x.items(m))
                    if (m.shows(i) && i.dest != null && i.kind != Kind.cable && m.cantPatch(s, i) == null)
                      Hover(
                        onTap: () => m.finishNewCable(i),
                        builder: (_, h) => hitBox(Container(
                          height: 40,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          decoration: BoxDecoration(color: h ? t.bg3 : t.bg2, borderRadius: BorderRadius.circular(8), border: Border.all(color: t.line)),
                          child: Center(widthFactor: 1, child: Text(i.name, style: t.small.copyWith(color: t.text))),
                        )),
                      ),
                ]),
              ],
          const SizedBox(height: 16),
        ],
        Label('${m.cables.length} cables'),
        const SizedBox(height: 4),
        for (final c in m.cables) ...[
          CableRow(model: m, cable: c),
          if (editing == c) Padding(padding: const EdgeInsets.fromLTRB(16, 4, 0, 12), child: CableBar(model: m, cable: c)),
        ],
        const SizedBox(height: 12),
        Text('Vibrato (LFO 1 → pitch) and Sidechain ducking are cables too; Master and Sidechain show them as settings.', style: t.cap),
      ]),
    );
  }
}
