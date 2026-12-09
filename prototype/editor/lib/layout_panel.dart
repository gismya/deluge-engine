// PROTOTYPE — throwaway. Layout B: a classic synth front panel.
//
// - Sections in signal order, each a row of knob tiles: Synth mode, Osc 1, Osc 2 (Carrier 1 and 2
//   in FM), FM mod 1 and 2 (FM only), Mixer, Master; then LPF, HPF, Envelopes 1-4 (tabs, with the
//   shape drawn), LFOs 1-4 (tabs); then Voice, Unison, Arp, Randomizer; then the FX rack (EQ,
//   Distortion, Mod-FX, Delay, Reverb send, Stutter, Compressor, Sidechain); then the mod matrix
//   and MIDI out. The panel scrolls when the window is short.
// - Knobs are drawn, never dragged. Tap a knob to select it; the edit strip on top sets it (−, +,
//   or a tap on its bar), like a hardware synth's one data-entry knob.
// - Patch cable: select a knob, tap "Patch a cable" in the strip, tap a source. The strip then sets
//   that cable's amount and polarity. A knob shows a coloured dot per cable into it; the Mod
//   matrix section lists every cable.
// - Settings the synth mode doesn't use are gone from the panel, and the sections reflow. Each
//   section says how many it hides; FM swaps the oscillator sections for carriers and modulators.
// - What isn't the sound's (the Song's reverb, the clip's bend range and play direction) sits at
//   the bottom, greyed, marked "not in the preset".

import 'package:material_ui/material_ui.dart';

import 'catalogue.dart';
import 'catalogue.g.dart';
import 'controls.dart';
import 'model.dart';
import 'ui.dart';

class PanelLayout extends StatelessWidget {
  const PanelLayout({super.key, required this.model});
  final EditorModel model;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    final m = model;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _EditStrip(model: m),
      const Hr(),
      Expanded(
        child: Container(
          color: t.bg0,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 64),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _row('Sound', [
                _Section(model: m, title: 'Synth', items: [item('synthModeMenu')], wide: true, hidden: 0, footer: m.fm ? 'FM: the oscillators are carriers' : null),
                _osc(m, 0),
                _osc(m, 1),
                if (m.fm) ...[_sec(m, 'FM mod 1', 'FM mod 1'), _sec(m, 'FM mod 2', 'FM mod 2')],
                _sec(m, 'Mixer', 'Osc mixer'),
                _Section(model: m, title: 'Master', items: [for (final i in m.section('Master')) if (i.id != 'synthModeMenu') i], hidden: 0),
              ]),
              _row('Filters and modulation', [
                _filter(m, 'LPF', 'Lpf'),
                _filter(m, 'HPF', 'Hpf'),
                _Section(model: m, title: 'Route', items: [item('filterRoutingMenu')], hidden: 0, wide: true),
                _Env(model: m),
                _Lfo(model: m),
              ]),
              _row('Voice and arp', [
                _Section(model: m, title: 'Voice', items: [for (final i in m.section('Voice')) if (i.group.isEmpty) i], hidden: m.hiddenIn('Voice').length),
                _Section(model: m, title: 'Unison', items: [for (final i in m.section('Voice')) if (i.group == 'Unison') i], hidden: 0),
                _sec(m, 'Arpeggiator', 'Arpeggiator'),
                _sec(m, 'Randomizer', 'Randomizer'),
              ]),
              _row('FX', [
                _fx(m, 'EQ'),
                _fx(m, 'Distortion'),
                _fx(m, 'Mod-FX'),
                _fx(m, 'Delay'),
                _Section(model: m, title: 'Reverb', items: [item('reverbAmountMenu')], hidden: 0, footer: 'Send. The reverb is the Song\'s'),
                _fx(m, 'Stutter'),
                _sec(m, 'Compressor', 'Compressor'),
                _sec(m, 'Sidechain', 'Sidechain'),
              ]),
              _row('Cables and output', [
                _Matrix(model: m),
                _Section(model: m, title: 'MIDI out', items: [item('outputMidiChannelMenu')], hidden: 0),
              ]),
              _row('Not in the preset', [
                _Section(model: m, title: 'Song reverb', items: [for (final i in m.section('FX')) if (i.kind == Kind.song) i], hidden: 0, greyed: true),
                _Section(model: m, title: 'Clip', items: [...m.section('Bend range'), item('sequenceDirectionMenu')], hidden: 0, greyed: true),
              ]),
            ]),
          ),
        ),
      ),
    ]);
  }

  Widget _row(String name, List<Widget> sections) => Builder(builder: (context) {
        final t = Tk.of(context);
        return Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(padding: const EdgeInsets.only(left: 4, bottom: 6), child: Text(name, style: t.cap.copyWith(color: t.text3))),
            Wrap(spacing: 8, runSpacing: 8, children: sections),
          ]),
        );
      });

  Widget _osc(EditorModel m, int o) {
    final s = 'Oscillator ${o + 1}';
    final items = m.section(s);
    return _Section(model: m, title: m.fm ? 'Carrier ${o + 1}' : 'Osc ${o + 1}', items: items, hidden: m.hiddenIn(s).length, typeFirst: true);
  }

  Widget _sec(EditorModel m, String title, String section) => _Section(model: m, title: title, items: m.section(section), hidden: m.hiddenIn(section).length);

  Widget _filter(EditorModel m, String title, String group) {
    final all = [for (final i in catalogue) if (i.section == 'Filters' && i.group == group) i];
    return _Section(model: m, title: title, items: [for (final i in all) if (m.shows(i)) i], hidden: all.where((i) => !m.shows(i)).length, typeFirst: true);
  }

  Widget _fx(EditorModel m, String group) {
    final all = [for (final i in catalogue) if (i.section == 'FX' && i.group == group && !i.notInPreset) i];
    return _Section(model: m, title: group, items: [for (final i in all) if (m.shows(i)) i], hidden: all.where((i) => !m.shows(i)).length, typeFirst: true);
  }
}

/// One section of the panel: a title, a hidden count, and a tile per setting.
class _Section extends StatelessWidget {
  const _Section({required this.model, required this.title, required this.items, required this.hidden, this.wide = false, this.typeFirst = false, this.footer, this.greyed = false, this.extra});
  final EditorModel model;
  final String title;
  final List<Item> items;
  final int hidden;
  final bool wide;
  final bool typeFirst;
  final String? footer;
  final bool greyed;
  final Widget? extra; // drawn above the tiles (envelope shape, tabs)
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    return Opacity(
      opacity: greyed ? 0.55 : 1,
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
        decoration: BoxDecoration(color: t.bg1, borderRadius: BorderRadius.circular(10), border: Border.all(color: t.line)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          SizedBox(
            height: 22,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Label(title, color: t.text2),
              if (hidden > 0) ...[const SizedBox(width: 8), Text('$hidden hidden', style: t.cap.copyWith(fontSize: 11))],
            ]),
          ),
          ?extra,
          const SizedBox(height: 6),
          Wrap(children: [
            for (final i in items) _Tile(model: model, item: i, wide: wide || i.disp == Disp.enum_ && i.options.length > 2),
          ]),
          if (footer != null) ...[const SizedBox(height: 4), Text(footer!, style: t.cap.copyWith(fontSize: 11))],
        ]),
      ),
    );
  }
}

/// A knob, or a selector for a choice. A tap selects it for the edit strip.
class _Tile extends StatelessWidget {
  const _Tile({required this.model, required this.item, this.wide = false});
  final EditorModel model;
  final Item item;
  final bool wide;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    final m = model;
    final i = item;
    final on = m.selected == i.id;
    final mods = [for (final c in m.cablesInto(i)) sourceColor(c.source)];
    final choice = i.disp == Disp.enum_ || i.disp == Disp.toggle || i.isAction;
    final name = switch (i.name) {
      'LPF morph' || 'HPF Morph' => 'Morph',
      'Retrigger phase' => 'Phase',
      'Master transpose' => 'Transpose',
      'Oscillator sync' => 'Sync',
      String n => n,
    };
    return Hover(
      onTap: () => m.select(i.id),
      builder: (_, h) => Container(
        width: wide ? 120 : 72,
        height: 84,
        margin: const EdgeInsets.only(right: 4),
        padding: const EdgeInsets.fromLTRB(6, 6, 6, 6),
        decoration: BoxDecoration(
          color: on ? t.accentSoft : (h ? t.bg2 : Colors.transparent),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: on ? t.accent : Colors.transparent),
        ),
        child: Column(children: [
          if (choice)
            Container(
              height: 34,
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              decoration: BoxDecoration(color: t.bg0, borderRadius: BorderRadius.circular(6), border: Border.all(color: t.lineStrong)),
              child: Text(m.fmt(i), maxLines: 1, overflow: TextOverflow.ellipsis, style: t.small.copyWith(color: t.text, fontWeight: FontWeight.w500)),
            )
          else
            KnobArc(frac: m.frac(i), centred: m.centred(i), size: 34, on: on, mods: mods),
          const Spacer(),
          if (!choice) Text(m.fmt(i), maxLines: 1, style: t.numSmall.copyWith(fontSize: 12, color: t.text)),
          Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.cap.copyWith(fontSize: 11)),
        ]),
      ),
    );
  }
}

/// Envelopes 1-4: tabs, the shape, and A D S R.
class _Env extends StatelessWidget {
  const _Env({required this.model});
  final EditorModel model;
  @override
  Widget build(BuildContext context) {
    final m = model;
    final n = m.panelEnv;
    final items = m.section('Envelope $n');
    String v(String p) => 'env$n${p}Menu';
    return _Section(
      model: m,
      title: n == 1 ? 'Envelope 1 · amp' : 'Envelope $n',
      items: items,
      hidden: 0,
      extra: Column(children: [
        const SizedBox(height: 6),
        _Tabs(n: n, count: 4, onTap: m.setPanelEnv, used: (k) => k == 1 || m.cables.any((c) => c.source == 'envelope$k')),
        const SizedBox(height: 6),
        SizedBox(width: 4 * 76 - 4, height: 40, child: CustomPaint(painter: _AdsrPainter(m.v[v('Attack')]!, m.v[v('Decay')]!, m.v[v('Sustain')]!, m.v[v('Release')]!, Tk.of(context)))),
      ]),
    );
  }
}

class _Lfo extends StatelessWidget {
  const _Lfo({required this.model});
  final EditorModel model;
  @override
  Widget build(BuildContext context) {
    final m = model;
    final n = m.panelLfo;
    return _Section(
      model: m,
      title: 'LFO $n  ·  ${n.isOdd ? 'one per sound' : 'per voice'}',
      items: m.section('LFO $n'),
      hidden: 0,
      extra: Column(children: [
        const SizedBox(height: 6),
        _Tabs(n: n, count: 4, onTap: m.setPanelLfo, used: (k) => m.cables.any((c) => c.source == 'lfo$k') || (k == 1 && m.cableFor('lfo1', 'pitch') != null)),
        const SizedBox(height: 46),
      ]),
    );
  }
}

/// 1 2 3 4 as 48 dp tabs; a dot under the ones in use.
class _Tabs extends StatelessWidget {
  const _Tabs({required this.n, required this.count, required this.onTap, required this.used});
  final int n;
  final int count;
  final void Function(int) onTap;
  final bool Function(int) used;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      for (var k = 1; k <= count; k++)
        Hover(
          onTap: () => onTap(k),
          builder: (_, h) => Container(
            width: 52,
            height: 44,
            margin: const EdgeInsets.only(right: 4),
            decoration: BoxDecoration(
              color: k == n ? t.bg3 : (h ? t.bg2 : t.bg0),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: k == n ? t.lineStrong : t.line),
            ),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Text('$k', style: t.bodyM.copyWith(color: k == n ? t.text : t.text2)),
              Container(width: 4, height: 4, margin: const EdgeInsets.only(top: 2), decoration: BoxDecoration(color: used(k) ? t.accent : Colors.transparent, shape: BoxShape.circle)),
            ]),
          ),
        ),
    ]);
  }
}

class _AdsrPainter extends CustomPainter {
  _AdsrPainter(this.a, this.d, this.s, this.r, this.t);
  final int a, d, s, r;
  final Tk t;
  @override
  void paint(Canvas c, Size z) {
    final w = z.width / 4;
    final h = z.height;
    final sy = h - h * s / 50;
    final path = Path()
      ..moveTo(0, h)
      ..lineTo(w * a / 50, 2)
      ..lineTo(w + w * d / 50, sy)
      ..lineTo(w * 3, sy)
      ..lineTo(w * 3 + w * r / 50, h);
    c.drawPath(Path.from(path)..lineTo(0, h), Paint()..color = t.accent.withValues(alpha: 0.12));
    c.drawPath(path, Paint()
      ..color = t.accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5);
  }

  @override
  bool shouldRepaint(_AdsrPainter o) => true;
}

/// Every cable, as a list; a tap edits it in the strip.
class _Matrix extends StatelessWidget {
  const _Matrix({required this.model});
  final EditorModel model;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    final m = model;
    return Container(
      width: 420,
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: BoxDecoration(color: t.bg1, borderRadius: BorderRadius.circular(10), border: Border.all(color: t.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(height: 22, child: Label('Mod matrix  ·  ${m.cables.length} cables', color: t.text2)),
        for (final c in m.cables) CableRow(model: m, cable: c),
        Text('To add one: select a knob, then Patch a cable.', style: t.cap.copyWith(fontSize: 11)),
      ]),
    );
  }
}

/// The strip on top: the selected knob, its value, and its cables.
class _EditStrip extends StatelessWidget {
  const _EditStrip({required this.model});
  final EditorModel model;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    final m = model;
    final i = m.item0!;
    final into = m.cablesInto(i);
    final editing = m.editing;
    final narrow = MediaQuery.sizeOf(context).width < 900;
    final head = SizedBox(
      width: narrow ? null : 220,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
        Label([i.section, if (i.group.isNotEmpty) i.group].join(' › ')),
        const SizedBox(height: 2),
        Text(m.label(i), maxLines: 1, overflow: TextOverflow.ellipsis, style: t.title),
      ]),
    );
    final patch = i.dest == null
        ? const SizedBox()
        : Btn(m.choosingSource ? 'Cancel' : 'Patch a cable', icon: m.choosingSource ? Icons.close_rounded : Icons.cable_rounded, onTap: m.choosingSource ? m.doneCable : m.openSources);
    final value = i.notInPreset
        ? Row(children: [Expanded(child: ValueControl(model: m, item: i)), const SizedBox(width: 8), Tag('not in the preset')])
        : ValueControl(model: m, item: i);
    Widget second;
    if (m.choosingSource) {
      second = Row(children: [
        Text('From:', style: t.small),
        const SizedBox(width: 8),
        Expanded(child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: SourceChips(model: m, item: i, onPick: m.patch))),
      ]);
    } else if (editing != null) {
      second = Row(children: [
        Container(width: 8, height: 8, decoration: BoxDecoration(color: sourceColor(editing.source), shape: BoxShape.circle)),
        const SizedBox(width: 8),
        Text('${sourceLabel(editing.source)} → ${m.label(i)}', style: t.bodyM),
        const SizedBox(width: 12),
        Expanded(child: CableBar(model: m, cable: editing, compact: true)),
        const SizedBox(width: 8),
        if (!narrow) SizedBox(width: 220, child: Options(options: const ['Bipolar', 'Unipolar'], value: editing.bipolar ? 0 : 1, onPick: (k) => m.setPolarity(editing, k == 0), dense: true)),
        Btn('Done', kind: BtnKind.ghost, onTap: m.doneCable),
      ]);
    } else if (into.isNotEmpty) {
      second = Row(children: [
        Text('Cables in:', style: t.small),
        const SizedBox(width: 8),
        for (final c in into)
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: Hover(
              onTap: () => m.editCable(c),
              builder: (_, h) => hitBox(Container(
                height: 40,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(color: h ? t.bg3 : t.bg2, borderRadius: BorderRadius.circular(20), border: Border.all(color: t.line)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Container(width: 8, height: 8, decoration: BoxDecoration(color: sourceColor(c.source), shape: BoxShape.circle)),
                  const SizedBox(width: 8),
                  Text('${sourceLabel(c.source)}  ${EditorModel.amount(c.amount)}', style: t.numSmall.copyWith(color: t.text)),
                ]),
              )),
            ),
          ),
      ]);
    } else {
      second = Text(i.dest == null ? 'Not a cable destination.' : 'No cables into it.', style: t.small.copyWith(color: t.text3));
    }
    return Container(
      color: t.bg1,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (narrow) ...[
          Row(children: [Expanded(child: head), patch]),
          const SizedBox(height: 4),
          value,
        ] else
          Row(children: [head, const SizedBox(width: 12), Expanded(child: value), const SizedBox(width: 12), patch]),
        const SizedBox(height: 4),
        SizedBox(height: 48, child: second),
      ]),
    );
  }
}
