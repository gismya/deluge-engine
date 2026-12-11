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
import 'kit_actions.dart';
import 'kit_layout.dart';
import 'kit_model.dart';
import 'layout_grid.dart';
import 'layout_modules.dart';
import 'layout_panel.dart';
import 'model.dart';
import 'sample_views.dart';
import 'scenes.dart';
import 'send_view.dart';
import 'ui.dart';

class Shell extends StatelessWidget {
  const Shell({super.key, required this.model, this.trailing = const []});
  final EditorModel model;
  final List<Widget> trailing;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    final m = model;
    // A Synth's pickers take the module list and pane's place, as in a Kit.
    final synthPicker = m.kit == null && m.layout == Layout.modules
        ? (m.browser != null && m.browserStyle == BrowserStyle.pane ? SampleBrowser(model: m) : (m.dx7Bank ? Dx7BankPicker(model: m) : null))
        : null;
    final browserDialog = m.browser != null && m.browserStyle == BrowserStyle.dialog;
    final sendDialog = m.sending != null && m.sendStyle == SendStyle.dialog;
    final size = MediaQuery.sizeOf(context);
    return Material(
      color: t.bg0,
      child: Stack(children: [
        Positioned.fill(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _TopBar(model: m, trailing: trailing),
            PresetBar(model: m),
            const Hr(),
            if (m.sending != null && m.sendStyle == SendStyle.dock && !m.dockCollapsed) SendPanel(model: m),
            Expanded(
              child: m.kit != null
                  ? KitLayout(model: m)
                  : synthPicker != null
                      ? Container(color: t.bg0, child: synthPicker)
                      : switch (m.layout) {
                          Layout.grid => GridLayout(model: m),
                          Layout.panel => PanelLayout(model: m),
                          Layout.modules => ModuleLayout(model: m),
                        },
            ),
            const Hr(),
            PlayStrip(model: m),
            _StatusBar(model: m),
          ]),
        ),
        if (browserDialog || sendDialog) Positioned.fill(child: Container(color: Colors.black.withValues(alpha: 0.55))),
        if (browserDialog)
          Center(
            child: Container(
              width: (size.width - 64).clamp(320.0, 1000.0),
              height: (size.height - 160).clamp(400.0, 680.0),
              decoration: BoxDecoration(color: t.bg0, borderRadius: BorderRadius.circular(12), border: Border.all(color: t.lineStrong)),
              clipBehavior: Clip.antiAlias,
              child: SampleBrowser(model: m),
            ),
          ),
        if (sendDialog) Center(child: Padding(padding: const EdgeInsets.all(24), child: SendPanel(model: m, dialog: true))),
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
          const SizedBox(width: 8),
        ],
        // The send trigger: while a send runs (and until its dock is closed), next to the card.
        if (model.sending != null && model.sendStyle == SendStyle.dock) ...[SendTrigger(model: model), const SizedBox(width: 8)] else if (!narrow) const SizedBox(width: 8),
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
        Icon(m.kit != null ? Icons.grid_view_rounded : Icons.piano, size: 22, color: t.text3),
        const SizedBox(width: 12),
        Flexible(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(m.saved ? '${m.folder}/${m.name}.XML' : (m.template == null ? 'Not saved yet' : 'Not saved yet  ·  from the ${m.template} template'), maxLines: 1, overflow: TextOverflow.ellipsis, style: t.cap),
            const SizedBox(height: 2),
            Text(m.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.display.copyWith(fontSize: 20)),
          ]),
        ),
        const SizedBox(width: 10),
        if (m.dirty) Tag('Edited', color: t.warn) else Tag('Saved', color: t.ok),
      ]);
      final canSave = m.saved && m.userMade && m.dirty;
      final actions = <Widget>[
        _OpenMenu(model: m),
        IconBtn(Icons.close_rounded, tooltip: 'Close the sound', onTap: () {
          m.status = 'Close: the screen then offers Open and Starting sound (not in this prototype)';
          m.changed();
        }),
        const SizedBox(width: 8),
        _MenuBtn<String>(
          icon: Icons.casino_outlined,
          text: short ? 'Starting sound' : 'Starting sound…',
          tooltip: 'Roll a new sound from a template, within the ranges it allows',
          items: {for (final x in templates) x: x == m.template ? '$x  (again)' : x, newKitItem: 'New Kit from a sample…'},
          header: 'Roll from a template',
          onPick: (x) => x == newKitItem ? m.newKitFromSample() : m.startingSound(x),
        ),
        const SizedBox(width: 8),
        Btn('Save', icon: Icons.save_outlined, tooltip: canSave ? 'Overwrite ${m.name}.XML: you made it' : (m.userMade ? 'Nothing to save' : 'Only files you made can be overwritten: use Save as'), onTap: canSave ? m.save : null),
        const SizedBox(width: 8),
        Btn('Save as', icon: Icons.save_as_outlined, kind: BtnKind.primary, tooltip: 'Save a new preset file in the card folder', onTap: m.saveAs),
        const SizedBox(width: 8),
        Btn(short ? 'Send' : 'Send to Deluge', icon: Icons.send_to_mobile_outlined, tooltip: 'Send the saved file, and the samples the Deluge lacks, over MIDI', onTap: m.saved && m.sending?.phase != SendPhase.sending ? () => m.startSend(at: 0) : null),
        const SizedBox(width: 8),
        _MenuBtn<String>(
          icon: Icons.queue_music_rounded,
          text: short ? 'Try in Piece' : 'Try in a Piece',
          tooltip: 'Use this sound as a Part\'s pick in the open Piece',
          items: {for (final p in pieceParts) p: p},
          header: 'Play it as the pick for',
          onPick: m.tryInPiece,
        ),
        const SizedBox(width: 4),
        IconBtn(Icons.undo_rounded, tooltip: m.undo.isEmpty ? 'Nothing to undo' : 'Undo ${m.undo.last.$1}', onTap: m.undo.isEmpty ? null : m.doUndo),
        IconBtn(Icons.redo_rounded, tooltip: m.redo.isEmpty ? 'Nothing to redo' : 'Redo ${m.redo.last.$1}', onTap: m.redo.isEmpty ? null : m.doRedo),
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
      Row(children: [_channelMenu(m)]),
    ]);
    if (MediaQuery.sizeOf(context).width < 900) {
      return Container(
        color: t.bg1,
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: Column(children: [
          SizedBox(height: 48, child: Row(children: [
            _channelMenu(m),
            const Spacer(),
            Container(width: 8, height: 8, decoration: BoxDecoration(color: m.lastNote != null ? t.ok : t.bg3, shape: BoxShape.circle)),
            const SizedBox(width: 6),
            Text(m.lastNote == null ? 'No notes' : '${EditorModel.noteName(m.lastNote!)}  vel ${m.lastVelocity}', style: t.numSmall),
            const SizedBox(width: 8),
            Meter(value: m.voices, max: 4, segments: 6),
          ])),
          const SizedBox(height: 8),
          m.kit != null ? DrumPads(model: m, height: 88) : AuditionKeys(model: m, height: 88),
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
          Expanded(child: m.kit != null ? DrumPads(model: m, height: 96) : AuditionKeys(model: m, height: 96)),
        ]),
      ),
    );
  }
}

/// The editor channel, as shipped: Auto (the first channel with no Binding), or a channel.
Widget _channelMenu(EditorModel m) => Menu<int>(value: m.channel, items: {0: 'Auto  ·  ch 16', for (var c = 1; c <= 16; c++) c: 'Ch $c'}, onChanged: m.setChannel);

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

const newKitItem = '__newkit';

/// The user picked one variant of each (H1); `--dart-define=VARIANTS=true` brings the others back.
const showVariants = bool.fromEnvironment('VARIANTS');

/// The prototype's own control: jumps between the scenes of the Kits round, and cycles the
/// variant that applies to the scene. Not part of the design.
class LayoutSwitcher extends StatelessWidget {
  const LayoutSwitcher({super.key, required this.model});
  final EditorModel model;
  @override
  Widget build(BuildContext context) {
    final m = model;
    final sc = scenes[m.scene];
    void go(int d) => applyScene(m, (m.scene + d) % scenes.length);
    const ink = TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: Colors.black87);
    return Material(
      color: const Color(0xFFF2F2F5),
      elevation: 8,
      shadowColor: Colors.black,
      shape: const StadiumBorder(),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        IconBtn(Icons.chevron_left_rounded, tooltip: 'Previous scene (←)', color: Colors.black87, onTap: () => go(-1)),
        PopupMenuButton<int>(
          tooltip: 'Scenes',
          onSelected: (i) => applyScene(m, i),
          itemBuilder: (_) => [for (var i = 0; i < scenes.length; i++) PopupMenuItem(value: i, height: 40, child: Text(scenes[i].title))],
          child: SizedBox(width: 250, height: 48, child: Center(child: Text(sc.title, textAlign: TextAlign.center, style: ink))),
        ),
        IconBtn(Icons.chevron_right_rounded, tooltip: 'Next scene (→)', color: Colors.black87, onTap: () => go(1)),
        if (sc.variant != null && showVariants) ...[
          Container(width: 1, height: 28, color: Colors.black26),
          TextButton.icon(
            onPressed: () => cycleVariant(m, sc.variant!),
            icon: const Icon(Icons.swap_horiz_rounded, color: Colors.black87, size: 18),
            label: Text(variantName(m, sc.variant!), style: ink),
          ),
          const SizedBox(width: 8),
        ],
      ]),
    );
  }
}

/// Open: v1's picker in the real app; here, the prototype's fake sounds.
class _OpenMenu extends StatelessWidget {
  const _OpenMenu({required this.model});
  final EditorModel model;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    const items = {'synth-c': 'Night Bass 2  ·  Synth', 'kit-drum': 'Tin Roof Kit  ·  Kit', 'slice': 'Break Chop  ·  Kit, one drum', 'sample-loop': 'Tape Choir  ·  Synth, sample', 'wavetable': 'Glass Table  ·  Synth, wavetable', 'dx7-edit': 'Felt Keys DX  ·  Synth, DX7'};
    return PopupMenuButton<String>(
      tooltip: 'Open a sound (v1\'s picker in the app)',
      position: PopupMenuPosition.under,
      onSelected: (id) => applyScene(model, scenes.indexWhere((s) => s.id == id)),
      itemBuilder: (_) => [for (final e in items.entries) PopupMenuItem(value: e.key, height: 48, child: Text(e.value, style: t.body))],
      child: IgnorePointer(child: IconBtn(Icons.folder_open_outlined, onTap: () {})),
    );
  }
}
