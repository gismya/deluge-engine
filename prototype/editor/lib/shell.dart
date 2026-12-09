// PROTOTYPE — throwaway. The editor's window, the same in all three layouts:
// - the v1 top bar, with a third screen, Editor, beside Piece and Setup;
// - the preset bar: the editor's own preset (name, file, saved or not) and its five buttons,
//   Starting sound, Save, Save as, Send to Deluge, Try in a Piece;
// - the layout in the middle;
// - the play strip: the MIDI input and channel the editor plays from, their activity, and an
//   audition keyboard;
// - the status line.
// Only the middle differs between the layouts.

import 'package:material_ui/material_ui.dart';

import 'controls.dart';
import 'layout_grid.dart';
import 'layout_modules.dart';
import 'layout_panel.dart';
import 'model.dart';
import 'ui.dart';

class Shell extends StatelessWidget {
  const Shell({super.key, required this.model, this.trailing = const []});
  final EditorModel model;
  final List<Widget> trailing;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    return Material(
      color: t.bg0,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _TopBar(model: model, trailing: trailing),
        PresetBar(model: model),
        const Hr(),
        Expanded(
          child: switch (model.layout) {
            Layout.grid => GridLayout(model: model),
            Layout.panel => PanelLayout(model: model),
            Layout.modules => ModuleLayout(model: model),
          },
        ),
        const Hr(),
        PlayStrip(model: model),
        _StatusBar(model: model),
      ]),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.model, required this.trailing});
  final EditorModel model;
  final List<Widget> trailing;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    final narrow = MediaQuery.sizeOf(context).width < 900;
    return Container(
      height: t.top,
      decoration: BoxDecoration(color: t.bg1, border: Border(bottom: BorderSide(color: t.line))),
      padding: const EdgeInsets.only(left: 16, right: 8),
      child: Row(children: [
        Container(
          width: 24,
          height: 24,
          decoration: BoxDecoration(color: t.accent, borderRadius: BorderRadius.circular(6)),
          child: Icon(Icons.graphic_eq_rounded, size: 17, color: t.onAccent),
        ),
        const SizedBox(width: 10),
        if (!narrow) Text('Deluge Engine', style: t.bodyM.copyWith(fontWeight: FontWeight.w600)),
        const SizedBox(width: 16),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Seg<String>(
            items: const {'piece': 'Piece', 'setup': 'Setup', 'editor': 'Editor'},
            value: 'editor',
            onChanged: (s) {
              if (s != 'editor') {
                model.status = '${s == 'piece' ? 'Piece' : 'Setup'}: see the v1 prototype (prototype/screens)';
                model.select(model.selected);
              }
            },
          ),
        ),
        const Spacer(),
        if (!narrow) ...[
          Icon(Icons.sd_card_outlined, size: 20, color: t.text3),
          const SizedBox(width: 8),
          Text('~/Music/Deluge card', style: t.small),
          const SizedBox(width: 16),
        ],
        Container(width: 8, height: 8, decoration: BoxDecoration(color: t.ok, shape: BoxShape.circle)),
        const SizedBox(width: 8),
        Text('Engine', style: t.small),
        const SizedBox(width: 10),
        Meter(value: model.voices, max: 16, segments: 8, height: 10),
        const SizedBox(width: 4),
        SizedBox(width: 62, child: Text('${model.voices} voices', textAlign: TextAlign.right, softWrap: false, style: t.numSmall.copyWith(color: t.text3))),
        const SizedBox(width: 4),
        ...trailing,
      ]),
    );
  }
}

/// The editor's preset and what you can do with it.
class PresetBar extends StatelessWidget {
  const PresetBar({super.key, required this.model});
  final EditorModel model;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    final m = model;
    return LayoutBuilder(builder: (context, box) {
      final w = box.maxWidth;
      final narrow = w < 900;
      final short = w < 1300;
      final name = Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.piano, size: 22, color: t.text3),
        const SizedBox(width: 12),
        Flexible(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(m.saved ? '${m.folder}/${m.name}.XML' : 'Not saved yet  ·  from the ${m.template} template', maxLines: 1, overflow: TextOverflow.ellipsis, style: t.cap),
            const SizedBox(height: 2),
            Text(m.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.display.copyWith(fontSize: 20)),
          ]),
        ),
        const SizedBox(width: 10),
        if (m.dirty) Tag('Edited', color: t.warn) else Tag('Saved', color: t.ok),
        const SizedBox(width: 2),
        IconBtn(Icons.edit_outlined, tooltip: 'Rename (Save as writes the new name)', onTap: () {
          m.status = 'Rename: a text field, not in this prototype';
          m.select(m.selected);
        }),
      ]);
      final canSave = m.saved && m.userMade && m.dirty;
      final actions = <Widget>[
        _MenuBtn<String>(
          icon: Icons.casino_outlined,
          text: short ? 'Starting sound' : 'Starting sound…',
          tooltip: 'Roll a new sound from a template, within the ranges it allows',
          items: {for (final x in templates) x: x == m.template ? '$x  (again)' : x},
          header: 'Roll from a template',
          onPick: m.startingSound,
        ),
        const SizedBox(width: 8),
        if (!narrow) ...[const Vr(height: 28), const SizedBox(width: 8)],
        Btn('Save', icon: Icons.save_outlined, tooltip: canSave ? 'Overwrite ${m.name}.XML: you made it' : (m.userMade ? 'Nothing to save' : 'Only files you made can be overwritten: use Save as'), onTap: canSave ? m.save : null),
        const SizedBox(width: 8),
        Btn('Save as', icon: Icons.save_as_outlined, kind: BtnKind.primary, tooltip: 'Save a new preset file in the card folder', onTap: m.saveAs),
        const SizedBox(width: 8),
        Btn(short ? 'Send' : 'Send to Deluge', icon: Icons.send_to_mobile_outlined, tooltip: 'Send the saved file to a Deluge over MIDI', onTap: m.saved ? m.send : null),
        const SizedBox(width: 8),
        _MenuBtn<String>(
          icon: Icons.queue_music_rounded,
          text: short ? 'Try in Piece' : 'Try in a Piece',
          tooltip: 'Use this sound as a Part\'s pick in the open Piece',
          items: {for (final p in pieceParts) p: p},
          header: 'Play it as the pick for',
          onPick: m.tryInPiece,
        ),
      ];
      if (narrow) {
        return Container(
          color: t.bg1,
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(height: 52, child: name),
            SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: actions)),
          ]),
        );
      }
      return Container(
        height: t.bar,
        color: t.bg1,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(children: [Expanded(child: name), const SizedBox(width: 12), ...actions]),
      );
    });
  }
}

/// A secondary button that opens a short list.
class _MenuBtn<T> extends StatelessWidget {
  const _MenuBtn({required this.icon, required this.text, required this.items, required this.onPick, this.tooltip, this.header});
  final IconData icon;
  final String text;
  final Map<T, String> items;
  final void Function(T) onPick;
  final String? tooltip;
  final String? header;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    return PopupMenuButton<T>(
      tooltip: tooltip ?? '',
      position: PopupMenuPosition.under,
      onSelected: onPick,
      itemBuilder: (_) => [
        if (header != null) PopupMenuItem<T>(enabled: false, height: 36, child: Label(header!)),
        for (final e in items.entries) PopupMenuItem<T>(value: e.key, height: 48, child: Text(e.value, style: t.body)),
      ],
      child: IgnorePointer(child: Btn(text, icon: icon, onTap: () {})),
    );
  }
}

/// The MIDI the editor plays from, its activity, and the audition keyboard.
class PlayStrip extends StatelessWidget {
  const PlayStrip({super.key, required this.model});
  final EditorModel model;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    final m = model;
    final midi = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
      Row(children: [
        Label('Plays from'),
        const Spacer(),
        Container(width: 8, height: 8, decoration: BoxDecoration(color: m.lastNote != null ? t.ok : t.bg3, shape: BoxShape.circle)),
        const SizedBox(width: 6),
        Text(m.lastNote == null ? 'No notes yet' : '${EditorModel.noteName(m.lastNote!)}  vel ${m.lastVelocity}', style: t.numSmall),
        const SizedBox(width: 8),
        Meter(value: m.voices, max: 4, segments: 6),
      ]),
      const SizedBox(height: 6),
      Row(children: [
        Flexible(
          child: Menu<String>(
            value: m.midiIn,
            items: const {'KeyStep 37': 'KeyStep 37', 'Launchkey Mini': 'Launchkey Mini', 'Any input': 'Any input'},
            onChanged: m.setMidiIn,
            icon: Icons.settings_input_svideo_rounded,
          ),
        ),
        const SizedBox(width: 6),
        Menu<int>(value: m.channel, items: {0: 'Any ch', for (var c = 1; c <= 16; c++) c: 'Ch $c'}, onChanged: m.setChannel),
      ]),
    ]);
    if (MediaQuery.sizeOf(context).width < 900) {
      return Container(
        color: t.bg1,
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: Column(children: [
          SizedBox(height: 48, child: Row(children: [
            Menu<String>(value: m.midiIn, items: const {'KeyStep 37': 'KeyStep 37', 'Launchkey Mini': 'Launchkey Mini', 'Any input': 'Any input'}, onChanged: m.setMidiIn, icon: Icons.settings_input_svideo_rounded),
            const SizedBox(width: 6),
            Menu<int>(value: m.channel, items: {0: 'Any ch', for (var c = 1; c <= 16; c++) c: 'Ch $c'}, onChanged: m.setChannel),
            const Spacer(),
            Container(width: 8, height: 8, decoration: BoxDecoration(color: m.lastNote != null ? t.ok : t.bg3, shape: BoxShape.circle)),
            const SizedBox(width: 6),
            Text(m.lastNote == null ? 'No notes' : '${EditorModel.noteName(m.lastNote!)}  vel ${m.lastVelocity}', style: t.numSmall),
            const SizedBox(width: 8),
            Meter(value: m.voices, max: 4, segments: 6),
          ])),
          const SizedBox(height: 8),
          AuditionKeys(model: m, height: 88),
        ]),
      );
    }
    return Container(
      color: t.bg1,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: SizedBox(
        height: 96,
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(width: 300, child: midi),
          const SizedBox(width: 16),
          Expanded(child: AuditionKeys(model: m, height: 96)),
        ]),
      ),
    );
  }
}

class _StatusBar extends StatelessWidget {
  const _StatusBar({required this.model});
  final EditorModel model;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    return Container(
      height: 28,
      decoration: BoxDecoration(color: t.bg1, border: Border(top: BorderSide(color: t.line))),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      alignment: Alignment.centerLeft,
      child: Text(model.status, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.cap.copyWith(color: t.text2)),
    );
  }
}

/// The prototype's own control: flips between the three layouts. Not part of the design.
class LayoutSwitcher extends StatelessWidget {
  const LayoutSwitcher({super.key, required this.model});
  final EditorModel model;
  @override
  Widget build(BuildContext context) {
    final l = model.layout;
    void go(int d) => model.setLayout(Layout.values[(l.index + d) % Layout.values.length]);
    return Material(
      color: const Color(0xFFF2F2F5),
      elevation: 8,
      shadowColor: Colors.black,
      shape: const StadiumBorder(),
      child: Padding(
        padding: EdgeInsets.zero,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          IconBtn(Icons.chevron_left_rounded, tooltip: 'Previous layout (←)', color: Colors.black87, onTap: () => go(-1)),
          SizedBox(
            width: 168,
            child: Text(
              '${String.fromCharCode(65 + l.index)}  ·  ${layoutNames[l]}',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: Colors.black87),
            ),
          ),
          IconBtn(Icons.chevron_right_rounded, tooltip: 'Next layout (→)', color: Colors.black87, onTap: () => go(1)),
        ]),
      ),
    );
  }
}
