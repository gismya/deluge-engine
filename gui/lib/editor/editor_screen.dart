import 'dart:async';
import 'dart:math' as math;

import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/editor/detail_pane.dart';
import 'package:deluge_engine_gui/editor/drums.dart';
import 'package:deluge_engine_gui/editor/module_list.dart';
import 'package:deluge_engine_gui/editor/pad_view.dart';
import 'package:deluge_engine_gui/editor/dx7_bank_view.dart';
import 'package:deluge_engine_gui/editor/sample_browser.dart';
import 'package:deluge_engine_gui/editor/slice_view.dart';
import 'package:deluge_engine_gui/editor/save_dialog.dart';
import 'package:deluge_engine_gui/editor/send_dialog.dart';
import 'package:deluge_engine_gui/editor/send_dock.dart';
import 'package:deluge_engine_gui/editor/starting_sound.dart';
import 'package:deluge_engine_gui/editor/try_in_piece.dart';
import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/model/editor_model.dart';
import 'package:deluge_engine_gui/model/samples.dart';
import 'package:deluge_engine_gui/picker/picker.dart';
import 'package:deluge_engine_gui/setup/audition_keyboard.dart';
import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Below this width the detail pane goes under the module list (spec-v2
/// §11.3), and the preset bar and play strip take two rows.
const double kEditorNarrow = 900;

/// The least height of the module list and detail pane; under it the
/// screen scrolls (G8's `FillOrScroll`).
const double _modulesMinHeight = 300;

/// A Kit's: the drum bar over them.
const double _kitMinHeight = _modulesMinHeight + kDrumBarHeight;

/// The Editor screen (spec-v2 §11.2): the preset bar, the module list and
/// detail pane (or, with no sound open, Open and Starting sound), and the
/// play strip.
class EditorScreen extends StatelessWidget {
  const EditorScreen({super.key, required this.model});

  final AppModel model;

  @override
  Widget build(BuildContext context) {
    if (!model.hasCapability(Capabilities.editor)) {
      final t = AppTokens.of(context);
      return Center(
        child: Text("This Backend doesn't offer the editor.", style: t.small),
      );
    }
    return ListenableBuilder(
      listenable: Listenable.merge([
        model.editor,
        model.saving,
        model.editor.samples,
        model.editor.dx7,
        model.editor.slicer,
      ]),
      builder: (context, _) {
        final e = model.editor;
        // New Kit from a sample takes the whole editing area (spec-v2
        // §13.3): it isn't about the sound open.
        final newKit = e.samples.browser?.mode == BrowserMode.newKit;
        final body = newKit
            ? SampleBrowserView(
                editor: e,
                confirmDiscard: () => confirmDiscard(context, e),
              )
            : e.isOpen
            ? _Modules(editor: e)
            : _NothingOpen(model: model);
        final main = LayoutBuilder(
          builder: (context, box) {
            final narrow = box.maxWidth < kEditorNarrow;
            return FillOrScroll(
              child: Column(
                children: [
                  if (e.isOpen) ...[
                    // A fixed height: FillOrScroll asks the column for its
                    // intrinsic height (G8).
                    SizedBox(
                      height: PresetBar.twoRows(box.maxWidth)
                          ? PresetBar.narrowHeight
                          : PresetBar.height,
                      child: PresetBar(model: model, width: box.maxWidth),
                    ),
                    const Hr(),
                    TryStrip(model: model),
                  ],
                  // Every send, whatever sound is open (spec-v2 §13.5).
                  SendDock(model: model),
                  Expanded(
                    child: FillOrScroll.minHeight(
                      e.isKit
                          ? _kitMinHeight
                          : !e.isOpen || !e.padView
                          ? _modulesMinHeight
                          : narrow
                          ? padViewNarrowHeight(_modulesMinHeight)
                          : kPadGridHeight,
                      body,
                    ),
                  ),
                  const Hr(),
                  PlayStrip(model: model),
                ],
              ),
            );
          },
        );
        return _UndoKeys(
          editor: e,
          onSendKey: model.delugeSend.toggleDock,
          child: !e.pickerOpen ? main : _withPicker(context, e, main),
        );
      },
    );
  }

  Widget _withPicker(BuildContext context, EditorModel e, Widget main) =>
      PickerSplit(
        mainFlex: 3,
        pickerFlex: 2,
        main: main,
        picker: SoundPicker(
          key: const ValueKey('editor-picker'),
          model: model,
          target: 'editor',
          heading: model.hasCapability(Capabilities.kits)
              ? 'Open in the editor'
              : 'Open in the editor  ·  Synth',
          current: e.isOpen && e.sourcePath.isNotEmpty ? e.sourcePath : null,
          kinds: model.hasCapability(Capabilities.kits)
              ? const [PresetKind.synth, PresetKind.kit]
              : const [PresetKind.synth],
          auditionOnPick: false,
          onPick: (path) => unawaited(openInEditor(context, model, path)),
          actions: [
            AppIconButton(
              Icons.close_rounded,
              key: const ValueKey('editor-picker-close'),
              tooltip: 'Close the picker',
              onTap: () => e.setPickerOpen(false),
            ),
          ],
        ),
      );
}

/// ⌘Z and ⇧⌘Z (spec-v2 §11.2: extras beside the Undo and Redo buttons),
/// in a Kit ⇧⌘D, which makes the drum column a rail and back (§13.0), and
/// ⇧⌘U, which minimizes the send dock and brings it back (§13.5).
///
/// A text field added under it later (a typed value, Save as's name) must
/// keep ⌘Z for its text, not the sound: give it its own undo shortcuts, or
/// skip these while it has focus.
class _UndoKeys extends StatelessWidget {
  const _UndoKeys({
    required this.editor,
    required this.onSendKey,
    required this.child,
  });

  final EditorModel editor;
  final VoidCallback onSendKey;
  final Widget child;

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.keyZ, meta: true): () =>
          unawaited(editor.undo()),
      const SingleActivator(
        LogicalKeyboardKey.keyZ,
        meta: true,
        shift: true,
      ): () =>
          unawaited(editor.redo()),
      const SingleActivator(
        LogicalKeyboardKey.keyD,
        meta: true,
        shift: true,
      ): () {
        if (editor.isKit) editor.setDrumsCollapsed(!editor.drumsCollapsed);
      },
      const SingleActivator(LogicalKeyboardKey.keyU, meta: true, shift: true):
          onSendKey,
    },
    child: Focus(autofocus: true, child: child),
  );
}

/// Opens [path] in the editor, asking first when the open sound has unsaved
/// edits (spec-v2 §11.2).
Future<void> openInEditor(
  BuildContext context,
  AppModel model,
  String path,
) async {
  final e = model.editor;
  if (!await confirmDiscard(context, e)) return;
  e.setPickerOpen(false);
  await e.open(path: path);
}

/// Edit on a Setup pad (spec-v2 §11.2): opens the preset channel [channel]
/// plays in the editor, as a copy (the Binding plays on as loaded), asking
/// first when the open sound has unsaved edits. After a save the app offers
/// to point the Binding at the saved file.
Future<void> editSetupPad(
  BuildContext context,
  AppModel model,
  int channel,
) async {
  final path = model.setupBindings[channel];
  if (path == null) return;
  final e = model.editor;
  if (!await confirmDiscard(context, e)) return;
  model.setMode(AppMode.editor);
  e.setPickerOpen(false);
  await e.open(path: path, fromBinding: BindingOrigin(channel, path));
}

/// Closes the editor's sound, asking first when it has unsaved edits.
Future<void> closeInEditor(BuildContext context, EditorModel e) async {
  if (!await confirmDiscard(context, e)) return;
  await e.close();
}

/// "Discard unsaved changes to `<name>`?" when the open sound has edits; true
/// to go on (spec-v2 §11.2).
Future<bool> confirmDiscard(BuildContext context, EditorModel e) async {
  if (!e.isOpen || !e.edited) return true;
  final t = AppTokens.of(context);
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: t.bg1,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: t.lineStrong),
      ),
      title: Text('Discard unsaved changes to ${e.name}?', style: t.title),
      content: Text('Its edits since it was opened are lost.', style: t.small),
      actions: [
        AppButton(
          'Cancel',
          key: const ValueKey('discard-cancel'),
          kind: BtnKind.ghost,
          onTap: () => Navigator.of(context).pop(false),
        ),
        AppButton(
          'Discard',
          key: const ValueKey('discard-ok'),
          kind: BtnKind.primary,
          onTap: () => Navigator.of(context).pop(true),
        ),
      ],
    ),
  );
  return ok ?? false;
}

/// The module list (or the pad grid, spec-v2 §11.6) beside the detail
/// pane, or above it under 900 dp.
class _Modules extends StatelessWidget {
  const _Modules({required this.editor});

  final EditorModel editor;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      if (editor.isKit) return _kit(context, box);
      // The sample browser and the DX7 bank picker take the module list's
      // and pane's place (spec-v2 §13.0, §13.4).
      if (_browsing) return _browser(context);
      final narrow = box.maxWidth < kEditorNarrow;
      final pane = DetailPane(
        editor: editor,
        reveal: editor.padView,
        viewToggle: !editor.padView && !narrow,
      );
      if (editor.padView) {
        // The pad grid takes what the pane leaves: about 1060 dp, as the
        // prototype's A.
        return PadView(
          editor: editor,
          pane: pane,
          narrow: narrow,
          sources: box.maxWidth >= kPadSources,
          paneWidth: box.maxWidth >= kPadSources
              ? (box.maxWidth - 1060).clamp(340, 480).toDouble()
              : 300,
        );
      }
      // Under 900 dp the list's header holds Modules | Pads, at the top as
      // in the pad view.
      final list = ModuleList(editor: editor, viewToggle: narrow);
      if (narrow) {
        return Column(
          children: [
            SizedBox(height: box.maxHeight * 0.42, child: list),
            const Hr(),
            Expanded(child: pane),
          ],
        );
      }
      return Row(
        children: [
          SizedBox(width: box.maxWidth >= 1240 ? 360 : 320, child: list),
          const Vr(),
          Expanded(child: pane),
        ],
      );
    },
  );

  bool get _browsing =>
      editor.samples.browser != null ||
      editor.dx7.picker != null ||
      editor.slicer.isOpen;

  /// The browser, the DX7 bank picker or the slice view (spec-v2 §13.6),
  /// in the editing area.
  Widget _browser(BuildContext context) => editor.slicer.isOpen
      ? SliceView(editor: editor)
      : editor.dx7.picker != null
      ? Dx7BankView(editor: editor)
      : SampleBrowserView(
          editor: editor,
          confirmDiscard: () => confirmDiscard(context, editor),
        );

  /// A Kit (spec-v2 §13.0): the drum column (or its rail) left of the
  /// module list, the drum bar over the editing area. Under 900 dp the drum
  /// bar spans the screen and the column sits beside the module list,
  /// above the detail pane. A MIDI or gate drum shows what it is instead of
  /// modules.
  Widget _kit(BuildContext context, BoxConstraints box) {
    final e = editor;
    final narrow = box.maxWidth < kEditorNarrow;
    final drums = e.drumsCollapsed
        ? DrumRail(editor: e)
        : DrumColumn(
            editor: e,
            width: drumColumnWidth(box.maxWidth),
            waves: !narrow,
          );
    final i = e.drum;
    final output = i != null && e.isOutputDrum(i);
    final bar = SizedBox(
      height: kDrumBarHeight,
      child: DrumBar(editor: e, compact: narrow),
    );
    final list = ModuleList(editor: e);
    final pane = DetailPane(editor: e);
    final browsing = _browsing;
    if (narrow && browsing) {
      // The drum list stays usable beside the browser.
      return Column(
        children: [
          bar,
          const Hr(),
          Expanded(
            child: Row(
              children: [
                drums,
                const Vr(),
                Expanded(child: _browser(context)),
              ],
            ),
          ),
        ],
      );
    }
    if (narrow) {
      final top = box.maxHeight * 0.42;
      return Column(
        children: [
          bar,
          const Hr(),
          SizedBox(
            height: top,
            child: Row(
              children: [
                drums,
                const Vr(),
                Expanded(
                  child: output ? OutputDrumPanel(editor: e, index: i) : list,
                ),
              ],
            ),
          ),
          const Hr(),
          Expanded(child: output ? Container() : pane),
        ],
      );
    }
    return Row(
      children: [
        drums,
        const Vr(),
        Expanded(
          child: Column(
            children: [
              bar,
              const Hr(),
              Expanded(
                child: browsing
                    ? _browser(context)
                    : output
                    ? OutputDrumPanel(editor: e, index: i)
                    : Row(
                        children: [
                          SizedBox(
                            width: box.maxWidth >= 1240 ? 300 : 262,
                            child: list,
                          ),
                          const Vr(),
                          Expanded(child: pane),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// From this width the pad grid shows the two mod-source columns; under
/// it, the selected row's cable button picks a source (as in the module
/// view).
const double kPadSources = 1240;

/// With no sound open: Open (v1's picker) and Starting sound (spec-v2 §11.2).
class _NothingOpen extends StatelessWidget {
  const _NothingOpen({required this.model});

  final AppModel model;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final e = model.editor;
    return Container(
      color: t.bg0,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.piano_outlined, size: 40, color: t.text3),
          const SizedBox(height: 12),
          Text(e.opening ? 'Opening…' : 'No sound open', style: t.title),
          const SizedBox(height: 6),
          Text(
            model.hasCapability(Capabilities.kits)
                ? 'Open a Synth or a Kit from the card to edit it.'
                : 'Open a Synth preset from the card to edit it.',
            textAlign: TextAlign.center,
            style: t.small,
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            alignment: WrapAlignment.center,
            children: [
              AppButton(
                'Open',
                key: const ValueKey('editor-open'),
                icon: Icons.folder_open_outlined,
                kind: BtnKind.primary,
                onTap: () => e.setPickerOpen(true),
              ),
              if (model.hasCapability(Capabilities.roll))
                StartingSoundButton(model: model, short: true),
              if (model.hasCapability(Capabilities.samples) &&
                  model.hasCapability(Capabilities.kits))
                AppButton(
                  'New Kit from a sample…',
                  key: const ValueKey('editor-new-kit'),
                  icon: Icons.grid_view_rounded,
                  onTap: () => e.samples.openBrowser(
                    mode: BrowserMode.newKit,
                    folder: kSamplesFolder,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The editor's preset (spec-v2 §11.2): its file (or "Unsaved"), its name,
/// Edited or Saved, Open and Close, and the buttons the Backend offers:
/// Starting sound, Save, Save as, Send to Deluge (only when a Deluge port
/// exists, spec-v2 §11.11) and Try in a Piece.
class PresetBar extends StatelessWidget {
  const PresetBar({super.key, required this.model, required this.width});

  final AppModel model;

  /// The screen's width, which picks one row or two.
  final double width;

  /// Its height in one row, and in two under [oneRowFrom].
  static const double height = 72;
  static const double narrowHeight = 112;

  /// The narrowest screen that fits the bar in one row: its buttons with
  /// their short labels, about 830 wide, and [_nameMin] (G36).
  static const double oneRowFrom = 1080;

  /// Whether a screen [width] wide has the bar in two rows.
  static bool twoRows(double width) => width < oneRowFrom;

  /// The least the file and name keep in one row: a few letters of each
  /// and the Edited tag. They give up the rest to the buttons.
  static const double _nameMin = 200;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final e = model.editor;
    bool has(String c) => model.hasCapability(c);
    final running = model.backendStatus == BackendStatus.running;
    return Builder(
      builder: (context) {
        final w = width;
        final narrow = twoRows(w);
        final short = w < 1300;
        final name = Row(
          children: [
            Icon(Icons.piano, size: 22, color: t.text3),
            const SizedBox(width: 12),
            Flexible(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Sent beside the file it sent, so the name keeps its room
                  // in a narrow bar (G36).
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          e.sourcePath.isEmpty ? 'Unsaved' : e.sourcePath,
                          key: const ValueKey('editor-file'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.cap,
                        ),
                      ),
                      SentTag(model: model),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    e.name,
                    key: const ValueKey('editor-name'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.display.copyWith(fontSize: 20),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            if (e.edited)
              Tag('Edited', key: const ValueKey('editor-edited'), color: t.warn)
            else
              Tag('Saved', key: const ValueKey('editor-saved'), color: t.ok),
          ],
        );
        final file = <Widget>[
          AppIconButton(
            Icons.folder_open_outlined,
            key: const ValueKey('editor-open-another'),
            tooltip: 'Open another sound',
            onTap: () => e.setPickerOpen(true),
          ),
          AppIconButton(
            Icons.close_rounded,
            key: const ValueKey('editor-close'),
            tooltip: 'Close the sound',
            onTap: () => unawaited(closeInEditor(context, e)),
          ),
        ];
        final actions = <Widget>[
          if (!narrow) ...[...file, const SizedBox(width: 4)],
          if (has(Capabilities.roll)) ...[
            StartingSoundButton(model: model, short: short),
            const SizedBox(width: 8),
          ],
          if (has(Capabilities.save)) ...[
            AppButton(
              'Save',
              key: const ValueKey('editor-save'),
              icon: Icons.save_outlined,
              tooltip: _saveTip(model),
              onTap: model.saving.canSave
                  ? () => unawaited(saveSound(context, model))
                  : null,
            ),
            const SizedBox(width: 8),
            AppButton(
              'Save as',
              key: const ValueKey('editor-save-as'),
              icon: Icons.save_as_outlined,
              kind: BtnKind.primary,
              tooltip: 'Save a new preset file in the card folder',
              onTap: model.saving.busy || !running
                  ? null
                  : () => unawaited(saveSoundAs(context, model)),
            ),
            const SizedBox(width: 8),
          ],
          if (model.delugeSendShown) ...[
            SendButton(model: model, short: short),
            const SizedBox(width: 8),
          ],
          if (has(Capabilities.tryInPiece)) ...[
            TryInPieceButton(model: model, short: short),
            const SizedBox(width: 8),
          ],
          AppIconButton(
            Icons.undo_rounded,
            key: const ValueKey('editor-undo'),
            tooltip: 'Undo (⌘Z)',
            onTap: e.canUndo ? () => unawaited(e.undo()) : null,
          ),
          AppIconButton(
            Icons.redo_rounded,
            key: const ValueKey('editor-redo'),
            tooltip: 'Redo (⇧⌘Z)',
            onTap: e.canRedo ? () => unawaited(e.redo()) : null,
          ),
        ];
        final buttons = SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          primary: false,
          child: Row(children: actions),
        );
        if (narrow) {
          return Container(
            color: t.bg1,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Open and Close beside the name, so the second row holds
                // the rest at 800 wide (G36).
                SizedBox(
                  height: 52,
                  child: Row(
                    children: [
                      Expanded(child: name),
                      const SizedBox(width: 12),
                      ...file,
                    ],
                  ),
                ),
                buttons,
              ],
            ),
          );
        }
        return Container(
          color: t.bg1,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              Expanded(child: name),
              const SizedBox(width: 12),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: w - 32 - 12 - _nameMin),
                child: buttons,
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Why Save is or isn't offered (spec-v2 §6.2).
String _saveTip(AppModel model) {
  final e = model.editor;
  if (!model.saving.soundIsOwn) {
    return 'Only files the app saved can be overwritten: use Save as';
  }
  if (!e.edited) return 'Nothing to save';
  return 'Overwrite ${e.sourcePath}: you saved it with the app';
}

/// The play strip (spec-v2 §11.2): the editor channel, the last note and its
/// velocity, a voice meter, and the audition keyboard with octave buttons.
/// The keyboard plays the Editor sound through `Note` on channel 0.
class PlayStrip extends StatefulWidget {
  const PlayStrip({super.key, required this.model});

  final AppModel model;

  @override
  State<PlayStrip> createState() => _PlayStripState();
}

class _PlayStripState extends State<PlayStrip> {
  /// The keyboard's lowest key, C2.
  int _low = 36;

  static const int _lowest = 0;
  static const int _highest = 96;

  void _octave(int d) => setState(
    () => _low = math.min(_highest, math.max(_lowest, _low + 12 * d)),
  );

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final model = widget.model;
    final e = model.editor;
    final playing = e.isOpen && model.backendStatus == BackendStatus.running;
    final narrow = MediaQuery.sizeOf(context).width < kEditorNarrow;

    final channel = Flexible(
      child: AppMenu<int>(
        key: const ValueKey('editor-channel'),
        value: model.editorChannel,
        text: _channelText(model),
        items: {
          for (final c in model.editorChannelChoices)
            c: c == 0 ? 'Auto' : 'Ch $c',
        },
        itemKey: (c) => ValueKey('editor-channel-$c'),
        onChanged: (c) => unawaited(model.setEditorChannel(c)),
      ),
    );
    final note = e.lastNote;
    final activity = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            color: note != null ? t.ok : t.bg3,
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            note == null
                ? 'No notes yet'
                : '${e.isKit ? delugeNoteName(note) : noteName(note)}  '
                      'vel ${e.lastVelocity}',
            key: const ValueKey('editor-last-note'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.numSmall,
          ),
        ),
        const SizedBox(width: 8),
        Meter(value: model.voices, max: 8, segments: 6),
      ],
    );
    final octaves = Column(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        AppIconButton(
          Icons.keyboard_arrow_up_rounded,
          key: const ValueKey('editor-octave-up'),
          tooltip: 'An octave up',
          onTap: _low < _highest ? () => _octave(1) : null,
        ),
        AppIconButton(
          Icons.keyboard_arrow_down_rounded,
          key: const ValueKey('editor-octave-down'),
          tooltip: 'An octave down',
          onTap: _low > _lowest ? () => _octave(-1) : null,
        ),
      ],
    );
    final kit = e.isKit;
    Widget keyboard(double height) => kit
        ? DrumPads(
            key: const ValueKey('editor-drum-pads'),
            editor: e,
            enabled: playing,
            height: height,
          )
        : AuditionKeyboard(
            key: const ValueKey('editor-keyboard'),
            channel: 0,
            lowNote: _low,
            height: height,
            enabled: playing,
            onNote: (_, n, on) => unawaited(e.playNote(n, on: on)),
          );

    if (narrow) {
      return Container(
        color: t.bg1,
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: Column(
          children: [
            SizedBox(
              height: 48,
              child: Row(
                children: [
                  channel,
                  const SizedBox(width: 12),
                  Flexible(child: activity),
                ],
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 96,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!kit) ...[octaves, const SizedBox(width: 8)],
                  Expanded(child: keyboard(96)),
                ],
              ),
            ),
          ],
        ),
      );
    }
    return Container(
      color: t.bg1,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: SizedBox(
        height: 96,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 280,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Row(
                    children: [
                      const Flexible(child: SectionLabel('Plays from')),
                      const SizedBox(width: 8),
                      Flexible(flex: 2, child: activity),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(children: [channel]),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (!kit) ...[octaves, const SizedBox(width: 8)],
            Expanded(child: keyboard(96)),
          ],
        ),
      ),
    );
  }

  /// What the channel button says: the channel asked for and, for Auto,
  /// where it plays now (spec-v2 §5.2).
  static String _channelText(AppModel model) {
    if (model.editorChannel != 0) return 'Ch ${model.editorChannel}';
    if (model.editorKeyboardOnly) return 'Auto  ·  keyboard only';
    if (model.editorAllChannels) return 'Auto  ·  every channel';
    final ch = model.editorChannelApplied;
    return ch == 0 ? 'Auto' : 'Auto  ·  ch $ch';
  }
}
