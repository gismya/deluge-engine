// PROTOTYPE — throwaway. The Editor with a Kit open (spec-v2 §13.1, G31): the drum list beside the
// module list and detail pane of layout C. Kit FX is the list's first entry. Each drum is a full
// sound, edited with the same modules; a MIDI or gate drum shows, plays and saves, but isn't edited.
// The drum bar over the editing area renames, moves and removes the selected drum; Add in the
// drum list adds one after it (from a sample, a copy, or an empty synth drum). Every change to
// the list is one undo step (EditKit, KitChanged).
//
// Where the drum list sits is the open choice; three variants:
//   column  a column left of the module list; at 800 wide, beside the module list above the pane
//   strip   a row of drum tiles across the top, the same at every size
//   drill   the drum list replaces the module list; a drum opens its modules, "‹ Drums" goes back
// Pickers (sample browser in the pane, DX7 bank, slicer) take the module list and pane's place,
// and leave the drum list and the pads where they are.

import 'package:material_ui/material_ui.dart';

import 'fake_audio.dart';
import 'kit_actions.dart';
import 'kit_model.dart';
import 'layout_modules.dart';
import 'model.dart';
import 'sample_views.dart';
import 'slice_view.dart';
import 'ui.dart';

class KitLayout extends StatelessWidget {
  const KitLayout({super.key, required this.model});
  final EditorModel model;

  /// What replaces the module list and pane: a picker, or a note for a MIDI drum.
  Widget? _overlay(EditorModel m) {
    if (m.slicing != null) return SliceView(model: m);
    if (m.browser != null && m.browserStyle == BrowserStyle.pane) return SampleBrowser(model: m);
    if (m.dx7Bank) return Dx7BankPicker(model: m);
    if (m.drum != null && m.drum!.kind != DrumKind.sound) return _MidiDrumNote(model: m);
    return null;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final m = model;
        final t = Tk.of(context);
        final w = box.maxWidth;
        final narrow = w < 900;
        final overlay = _overlay(m);
        Widget listAndPane({double? listW}) {
          if (overlay != null) return Container(color: t.bg0, child: overlay);
          if (narrow) return Column(children: [SizedBox(height: box.maxHeight * 0.36, child: ModuleList(model: m)), const Hr(), Expanded(child: ModuleDetail(model: m))]);
          return Row(children: [SizedBox(width: listW ?? (w >= 1240 ? 320 : 280), child: ModuleList(model: m)), const Vr(), Expanded(child: ModuleDetail(model: m))]);
        }

        // The drum column, or its rail when collapsed (⌘⇧D).
        Widget drums(double width) => m.drumsCollapsed ? SizedBox(width: DrumRail.width, child: DrumRail(model: m)) : SizedBox(width: width, child: DrumList(model: m, compact: width < 248 || narrow));

        switch (m.drumPlacement) {
          case DrumPlacement.column:
            if (narrow) {
              // Portrait: the drums and the modules side by side, the pane below.
              return Column(children: [
                DrumBar(model: m),
                const Hr(),
                if (overlay != null)
                  Expanded(child: Row(children: [drums(248), const Vr(), Expanded(child: Container(color: t.bg0, child: overlay))]))
                else ...[
                  SizedBox(height: box.maxHeight * 0.38, child: Row(children: [drums(248), const Vr(), Expanded(child: ModuleList(model: m))])),
                  const Hr(),
                  Expanded(child: ModuleDetail(model: m)),
                ],
              ]);
            }
            final dw = w >= 1240 ? 248.0 : 216.0;
            return Row(children: [
              drums(dw),
              const Vr(),
              Expanded(child: Column(children: [DrumBar(model: m), const Hr(), Expanded(child: listAndPane(listW: w >= 1240 ? 300 : 260))])),
            ]);
          case DrumPlacement.strip:
            return Column(children: [
              DrumStrip(model: m),
              if (m.addingDrum) Container(color: t.bg1, alignment: Alignment.centerRight, child: SizedBox(width: 380, child: _AddDrum(model: m))),
              const Hr(),
              DrumBar(model: m),
              const Hr(),
              Expanded(child: listAndPane()),
            ]);
          case DrumPlacement.drill:
            final left = m.drillIn
                ? ModuleList(model: m, header: _DrillBack(model: m))
                : DrumList(model: m);
            if (narrow) {
              return Column(children: [
                if (overlay != null) Expanded(child: Container(color: t.bg0, child: overlay)) else ...[
                  SizedBox(height: box.maxHeight * 0.4, child: left),
                  const Hr(),
                  Expanded(child: m.drillIn ? ModuleDetail(model: m) : const _PickADrum()),
                ],
              ]);
            }
            return Row(children: [
              SizedBox(width: w >= 1240 ? 340 : 300, child: left),
              const Vr(),
              Expanded(child: overlay != null ? Container(color: t.bg0, child: overlay) : (m.drillIn ? ModuleDetail(model: m) : const _PickADrum())),
            ]);
        }
      });
}

class _PickADrum extends StatelessWidget {
  const _PickADrum();
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    return Container(color: t.bg0, alignment: Alignment.center, child: Text('Pick a drum, or Kit FX, to edit it', style: t.small));
  }
}

/// The drill-down variant's way back from a drum's modules to the drum list.
class _DrillBack extends StatelessWidget {
  const _DrillBack({required this.model});
  final EditorModel model;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    final m = model;
    return Column(children: [
      Hover(
        onTap: () => m.drill(false),
        builder: (_, h) => Container(
          height: 56,
          color: h ? t.bg2 : Colors.transparent,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(children: [
            Icon(Icons.chevron_left_rounded, color: t.text2),
            Text('Drums', style: t.bodyM.copyWith(color: t.text2)),
            const SizedBox(width: 10),
            Expanded(child: Text(m.kitFx ? 'Kit FX' : '${EditorModel.noteName(36 + m.kit!.sel)}  ${m.drum!.name}', maxLines: 1, overflow: TextOverflow.ellipsis, style: t.title)),
          ]),
        ),
      ),
      const Hr(),
    ]);
  }
}

/// The selected drum (or Kit FX): its name, where it plays, and what you can do to it.
class DrumBar extends StatelessWidget {
  const DrumBar({super.key, required this.model});
  final EditorModel model;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    final m = model;
    final k = m.kit!;
    final d = m.drum;
    final wide = MediaQuery.sizeOf(context).width >= 1100;
    if (d == null) {
      return Container(
        height: 60,
        color: t.bg1,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(children: [
          Icon(Icons.tune_rounded, color: t.accent, size: 22),
          const SizedBox(width: 12),
          Text('Kit FX', style: t.title),
          const SizedBox(width: 12),
          Expanded(child: Text('The Kit\'s own effects, on every drum together. Saved in the Kit file.', maxLines: 1, overflow: TextOverflow.ellipsis, style: t.cap)),
        ]),
      );
    }
    final i = k.sel;
    final sub = [
      'drum ${i + 1} of ${k.drums.length}',
      'note ${EditorModel.noteName(36 + i)}',
      if (d.sample != null) d.sample!.name,
      if (d.kind == DrumKind.midi) 'MIDI drum',
    ].join('  ·  ');
    return Container(
      height: 60,
      color: t.bg1,
      padding: const EdgeInsets.only(left: 16, right: 8),
      child: Row(children: [
        Container(
          width: 36,
          height: 36,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: t.accentSoft, borderRadius: BorderRadius.circular(6)),
          child: Text(EditorModel.noteName(36 + i), style: t.numSmall.copyWith(color: t.accent, fontWeight: FontWeight.w600)),
        ),
        const SizedBox(width: 12),
        Flexible(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(d.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.title),
            Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.cap),
          ]),
        ),
        IconBtn(Icons.edit_outlined, tooltip: 'Rename the drum', onTap: m.renameDrum),
        const Spacer(),
        IconBtn(Icons.arrow_upward_rounded, tooltip: 'Move up a note', onTap: i > 0 ? () => m.moveDrum(-1) : null),
        IconBtn(Icons.arrow_downward_rounded, tooltip: 'Move down a note', onTap: i < k.drums.length - 1 ? () => m.moveDrum(1) : null),
        const SizedBox(width: 4),
        if (wide)
          Btn('Remove', icon: Icons.delete_outline_rounded, kind: BtnKind.ghost, tooltip: 'Remove this drum; undo puts it back', onTap: k.drums.length > 1 ? m.removeDrum : null)
        else
          IconBtn(Icons.delete_outline_rounded, tooltip: 'Remove this drum; undo puts it back', onTap: k.drums.length > 1 ? m.removeDrum : null),
      ]),
    );
  }
}

/// Add a drum after the selected one.
class _AddDrum extends StatelessWidget {
  const _AddDrum({required this.model});
  final EditorModel model;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    final m = model;
    final after = m.drum?.name ?? 'Kit FX';
    Widget opt(IconData icon, String text, String sub, String how) => Hover(
          onTap: () => m.addDrum(how),
          builder: (_, h) => Container(
            constraints: const BoxConstraints(minHeight: 52),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(color: h ? t.bg3 : Colors.transparent, borderRadius: BorderRadius.circular(8)),
            child: Row(children: [
              Icon(icon, size: 18, color: t.accent),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodyM),
                  Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.cap),
                ]),
              ),
            ]),
          ),
        );
    return Container(
      margin: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(color: t.bg2, borderRadius: BorderRadius.circular(10), border: Border.all(color: t.accentLine)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(padding: const EdgeInsets.fromLTRB(10, 6, 10, 4), child: Text('Add a drum after $after', maxLines: 1, overflow: TextOverflow.ellipsis, style: t.cap)),
        opt(Icons.library_music_outlined, 'From a sample…', 'It plays a WAV you pick', 'sample'),
        if (m.drum != null && m.drum!.kind == DrumKind.sound) opt(Icons.copy_rounded, 'Copy of ${m.drum!.name}', 'Same sample and settings', 'copy'),
        opt(Icons.graphic_eq_rounded, 'Synth drum', 'Oscillators, no sample', 'empty'),
      ]),
    );
  }
}

/// The drum list as a column: Kit FX first, then each drum on its note.
class DrumList extends StatelessWidget {
  const DrumList({super.key, required this.model, this.compact = false});
  final EditorModel model;
  final bool compact;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    final m = model;
    final k = m.kit!;
    Widget row(int i) {
      final fx = i < 0;
      final on = k.sel == i;
      final d = fx ? null : k.drums[i];
      final midi = d != null && d.kind != DrumKind.sound;
      final s = d?.sample;
      return Opacity(
        opacity: midi ? 0.6 : 1,
        child: Hover(
          onTap: () => m.selectDrum(i),
          builder: (_, h) => Container(
            margin: const EdgeInsets.fromLTRB(8, 0, 8, 2),
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
            constraints: const BoxConstraints(minHeight: 52),
            decoration: BoxDecoration(
              color: on ? t.accentSoft : (h ? t.bg2 : Colors.transparent),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: on ? t.accentLine : Colors.transparent),
            ),
            child: Row(children: [
              SizedBox(
                width: 34,
                child: fx ? Icon(Icons.tune_rounded, size: 18, color: on ? t.accent : t.text3) : Text(EditorModel.noteName(36 + i), style: t.numSmall.copyWith(color: on ? t.accent : t.text3, fontSize: 12)),
              ),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(fx ? 'Kit FX' : d!.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodyM),
                  Text(
                    fx ? 'Filters, delay, reverb, comp' : (midi ? d.midi : (s?.name ?? 'Synth drum')),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.cap.copyWith(fontSize: 11),
                  ),
                ]),
              ),
              if (!compact && s != null) ...[const SizedBox(width: 6), MiniWave(s.file, width: 44, height: 22, color: on ? t.accent : t.text3)],
              if (midi) Icon(Icons.settings_input_svideo_rounded, size: 16, color: t.text3),
            ]),
          ),
        ),
      );
    }

    return Container(
      color: t.bg1,
      child: Column(children: [
        SizedBox(
          height: 52,
          child: Padding(
            padding: const EdgeInsets.only(left: 16, right: 4),
            child: Row(children: [
              Expanded(child: Label('Drums  ·  ${k.drums.length}')),
              if (compact)
                IconBtn(m.addingDrum ? Icons.close_rounded : Icons.add_rounded, tooltip: 'Add a drum', onTap: m.toggleAddDrum)
              else
                Btn('Add', icon: m.addingDrum ? Icons.close_rounded : Icons.add_rounded, kind: BtnKind.ghost, onTap: m.toggleAddDrum),
              if (m.drumPlacement == DrumPlacement.column) IconBtn(Icons.keyboard_double_arrow_left_rounded, tooltip: 'Make the drum list a rail (⌘⇧D)', onTap: m.toggleDrums),
            ]),
          ),
        ),
        const Hr(),
        Expanded(
          child: ListView(padding: const EdgeInsets.only(top: 6, bottom: 24), children: [
            row(-1),
            Padding(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4), child: Container(height: 1, color: t.line)),
            for (var i = 0; i < k.drums.length; i++) ...[
              row(i),
              if (m.addingDrum && i == k.sel) _AddDrum(model: m),
            ],
            if (m.addingDrum && k.sel < 0) _AddDrum(model: m),
          ]),
        ),
      ]),
    );
  }
}

/// The drum column collapsed (⌘⇧D): a rail of notes, the selected drum lit, still a way to pick
/// a drum. The drum bar beside it keeps the selected drum's name and actions.
class DrumRail extends StatelessWidget {
  const DrumRail({super.key, required this.model});
  final EditorModel model;
  static const width = 76.0;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    final m = model;
    final k = m.kit!;
    Widget cell(int i) {
      final fx = i < 0;
      final on = k.sel == i;
      final d = fx ? null : k.drums[i];
      final midi = d != null && d.kind != DrumKind.sound;
      final short = fx ? 'Kit FX' : (d!.name.contains(' · ') ? 'Slice ${d.name.split(' · ').last}' : d.name);
      return Opacity(
        opacity: midi ? 0.6 : 1,
        child: Hover(
          tooltip: fx ? 'Kit FX' : '${EditorModel.noteName(36 + i)}  ${d!.name}',
          onTap: () => m.selectDrum(i),
          builder: (_, h) => Container(
            height: 52,
            margin: const EdgeInsets.fromLTRB(6, 0, 6, 2),
            decoration: BoxDecoration(
              color: on ? t.accentSoft : (h ? t.bg2 : Colors.transparent),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: on ? t.accentLine : Colors.transparent),
            ),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              fx ? Icon(Icons.tune_rounded, size: 18, color: on ? t.accent : t.text3) : Text(EditorModel.noteName(36 + i), style: t.numSmall.copyWith(fontSize: 12, color: on ? t.accent : t.text3, fontWeight: on ? FontWeight.w600 : FontWeight.w400)),
              const SizedBox(height: 2),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Text(short, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.cap.copyWith(fontSize: 11, color: on ? t.text : t.text2)),
              ),
            ]),
          ),
        ),
      );
    }

    return Container(
      color: t.bg1,
      child: Column(children: [
        SizedBox(height: 52, child: Center(child: IconBtn(Icons.keyboard_double_arrow_right_rounded, tooltip: 'Show the drum list (⌘⇧D)', onTap: m.toggleDrums))),
        const Hr(),
        Expanded(
          child: ListView(padding: const EdgeInsets.only(top: 6, bottom: 24), children: [
            cell(-1),
            Padding(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4), child: Container(height: 1, color: t.line)),
            for (var i = 0; i < k.drums.length; i++) cell(i),
            Center(
              child: IconBtn(Icons.add_rounded, tooltip: 'Add a drum', onTap: () {
                m.toggleDrums();
                m.toggleAddDrum();
              }),
            ),
          ]),
        ),
      ]),
    );
  }
}

/// The drum list as a row of tiles across the top.
class DrumStrip extends StatelessWidget {
  const DrumStrip({super.key, required this.model});
  final EditorModel model;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    final m = model;
    final k = m.kit!;
    Widget tile(int i) {
      final fx = i < 0;
      final d = fx ? null : k.drums[i];
      final on = k.sel == i;
      final midi = d != null && d.kind != DrumKind.sound;
      return Opacity(
        opacity: midi ? 0.6 : 1,
        child: Hover(
          onTap: () => m.selectDrum(i),
          builder: (_, h) => Container(
            width: fx ? 96 : 128,
            margin: const EdgeInsets.only(right: 6),
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
            decoration: BoxDecoration(color: on ? t.accentSoft : (h ? t.bg3 : t.bg2), borderRadius: BorderRadius.circular(8), border: Border.all(color: on ? t.accentLine : t.line)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              Row(children: [
                Text(fx ? 'Kit' : EditorModel.noteName(36 + i), style: t.cap.copyWith(color: on ? t.accent : t.text3)),
                const Spacer(),
                if (d?.sample != null) MiniWave(d!.sample!.file, width: 40, height: 16, color: on ? t.accent : t.text3),
                if (fx) Icon(Icons.tune_rounded, size: 16, color: on ? t.accent : t.text3),
                if (midi) Icon(Icons.settings_input_svideo_rounded, size: 14, color: t.text3),
              ]),
              Text(fx ? 'Kit FX' : d!.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodyM),
            ]),
          ),
        ),
      );
    }

    return Container(
      height: 80,
      color: t.bg1,
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
      child: Row(children: [
        Expanded(
          child: ListView(scrollDirection: Axis.horizontal, children: [
            tile(-1),
            for (var i = 0; i < k.drums.length; i++) tile(i),
          ]),
        ),
        const SizedBox(width: 6),
        Btn('Add', icon: Icons.add_rounded, onTap: m.toggleAddDrum),
      ]),
    );
  }
}

/// A MIDI or gate drum: kept, played and saved, not edited.
class _MidiDrumNote extends StatelessWidget {
  const _MidiDrumNote({required this.model});
  final EditorModel model;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    final d = model.drum!;
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [Icon(Icons.settings_input_svideo_rounded, color: t.text3), const SizedBox(width: 10), Text('${d.name} is a MIDI drum', style: t.title)]),
        const SizedBox(height: 8),
        Text('It sends ${d.midi} instead of making a sound. The app keeps it in the Kit, on its note, and saves it as it was. Edit it on the Deluge.', style: t.body.copyWith(color: t.text2)),
      ]),
    );
  }
}

/// The play strip's pads for a Kit: MIDI note 36 + i plays drum i, a page of pads at a time.
class DrumPads extends StatelessWidget {
  const DrumPads({super.key, required this.model, this.height = 96});
  final EditorModel model;
  final double height;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    final m = model;
    final k = m.kit!;
    return Row(children: [
      Expanded(
        child: LayoutBuilder(builder: (context, box) {
          final per = (box.maxWidth / 84).floor().clamp(4, 16);
          final pages = (k.drums.length / per).ceil();
          final page = m.padPage.clamp(0, pages - 1);
          final first = page * per;
          return Row(children: [
            if (pages > 1)
              Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                IconBtn(Icons.keyboard_arrow_up_rounded, tooltip: 'Next pads', onTap: page < pages - 1 ? () => m.setPadPage(page + 1) : null),
                IconBtn(Icons.keyboard_arrow_down_rounded, tooltip: 'Previous pads', onTap: page > 0 ? () => m.setPadPage(page - 1) : null),
              ]),
            Expanded(
              child: Row(children: [
                for (var j = 0; j < per; j++)
                  Expanded(
                    child: first + j < k.drums.length
                        ? Padding(
                            padding: const EdgeInsets.only(right: 4),
                            child: Hover(
                              onTap: () => m.playPad(first + j),
                              builder: (_, h) {
                                final i = first + j;
                                final lit = m.lastPad == i;
                                final d = k.drums[i];
                                final midi = d.kind != DrumKind.sound;
                                return Container(
                                  height: height,
                                  padding: const EdgeInsets.all(8),
                                  decoration: BoxDecoration(
                                    color: lit ? t.accent : (h ? t.bg3 : t.bg2),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(color: k.sel == i ? t.accentLine : t.lineStrong.withValues(alpha: 0.6)),
                                  ),
                                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                                    Text(EditorModel.noteName(36 + i), style: t.cap.copyWith(color: lit ? t.onAccent : t.text3)),
                                    Text(d.name.contains(' · ') ? 'Slice ${d.name.split(' · ').last}' : d.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.small.copyWith(fontSize: 12, color: lit ? t.onAccent : (midi ? t.text3 : t.text), fontWeight: FontWeight.w500)),
                                  ]),
                                );
                              },
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
              ]),
            ),
          ]);
        }),
      ),
    ]);
  }
}
