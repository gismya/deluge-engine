import 'dart:async';

import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/compare/compare_tab.dart';
import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/model/piece_slots.dart';
import 'package:deluge_engine_gui/picker/picker.dart';
import 'package:deluge_engine_gui/shell/folder_picker.dart';
import 'package:deluge_engine_gui/timeline/timeline.dart';
import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// The Piece screen (spec §8): one bar with the Compare | Timeline tabs and
/// what belongs to the Piece, then the tab beside the picker (under it below
/// 900 dp). The tabs keep no state of their own.
class PieceScreen extends StatelessWidget {
  const PieceScreen({
    super.key,
    required this.model,
    this.savePicker = const PlatformSaveFilePicker(),
  });

  final AppModel model;
  final SaveFilePicker savePicker;

  Future<void> _export(String id) async {
    final path = await savePicker.pickSavePath(
      prompt: 'Export ${renderLabel(id)} as a WAV',
      defaultName:
          '${model.activeGenre?.name ?? 'Piece'} '
          '${model.seed} ${renderLabel(id)}.wav',
    );
    if (path != null) await model.exportRender(id, path);
  }

  void _move(int d) {
    final keys = [for (final s in model.slots) s.key];
    if (keys.isEmpty) return;
    final i = keys.indexOf(model.selectedSlot?.key ?? '');
    model.selectSlot(keys[(i + d).clamp(0, keys.length - 1)]);
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    if (!model.hasCapability('pieces')) {
      return Center(
        child: Text("This Backend doesn't offer Pieces.", style: t.small),
      );
    }
    final slot = model.selectedSlot;
    return KeyBindings(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.space): () =>
            unawaited(model.togglePlay()),
        const SingleActivator(LogicalKeyboardKey.tab): () =>
            model.setAB(model.ab == 'A' ? 'B' : 'A'),
        const SingleActivator(LogicalKeyboardKey.keyR, meta: true): () =>
            unawaited(model.renderB()),
        const SingleActivator(LogicalKeyboardKey.keyN): () =>
            unawaited(model.rollSeed()),
        const SingleActivator(LogicalKeyboardKey.keyT): () => model.setPieceTab(
          model.pieceTab == PieceTab.compare
              ? PieceTab.timeline
              : PieceTab.compare,
        ),
        const SingleActivator(LogicalKeyboardKey.keyL): () {
          if (model.hasCapability('play_live')) unawaited(model.toggleLive());
        },
        const SingleActivator(LogicalKeyboardKey.arrowDown): () => _move(1),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () => _move(-1),
        const SingleActivator(LogicalKeyboardKey.enter): () =>
            model.setPickerOpen(true),
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            model.setPickerOpen(false),
        const SingleActivator(LogicalKeyboardKey.keyR): () {
          if (slot == null) return;
          final p = model.reroll(slot.key);
          if (p != null) unawaited(model.auditionSound(p));
        },
      },
      child: LayoutBuilder(
        builder: (context, box) {
          final narrow = PickerSplit.isNarrow(box.maxWidth);
          final open = model.pickerOpen;
          return Column(
            children: [
              PieceBar(model: model, width: box.maxWidth),
              const Hr(),
              Expanded(
                child: PickerSplit(
                  open: open,
                  mainFlex: 5,
                  pickerFlex: 4,
                  main: model.pieceTab == PieceTab.compare
                      ? CompareTab(model: model, onExport: _export)
                      : TimelineTab(model: model),
                  picker: open
                      ? PiecePicker(model: model, narrow: narrow)
                      : PickerClosed(
                          rowName: slot?.name,
                          sound: slot == null ? null : model.picks[slot.key],
                          narrow: narrow,
                          onOpen: () => model.setPickerOpen(true),
                        ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// The picker on the selected Part or lane (spec §8): its Palette as pads
/// with shares and a Re-roll button, then a search over every Synth preset.
/// A Drums lane takes a sample, which the catalogue doesn't list, so it
/// offers its Palette only.
class PiecePicker extends StatelessWidget {
  const PiecePicker({super.key, required this.model, this.narrow = false});

  final AppModel model;
  final bool narrow;

  @override
  Widget build(BuildContext context) {
    final slot = model.selectedSlot;
    final close = AppIconButton(
      Icons.close_rounded,
      key: const ValueKey('picker-close'),
      tooltip: 'Close the picker  (Esc)',
      onTap: () => model.setPickerOpen(false),
    );
    if (slot == null) {
      return SoundPicker(
        model: model,
        target: '',
        heading: 'Nothing selected',
        current: null,
        onPick: (_) {},
        kinds: const [],
        noListText: 'Choose a genre to pick its sounds.',
        actions: [close],
      );
    }
    final current = model.picks[slot.key];
    return SoundPicker(
      model: model,
      target: slot.key,
      heading: '${slot.name}  ·  ${slot.role}  ·  pick for B',
      current: current,
      onPick: (path) => model.setPick(slot.key, path),
      kinds: slot.takesSynth ? const [PresetKind.synth] : const [],
      noListText:
          'A Kit lane plays a sample. The card\'s samples aren\'t listed '
          'yet, so pick from the Palette.',
      actions: [close],
      top: PalettePads(
        slot: slot,
        current: current,
        auditioning: model.auditioningPath,
        perRow: narrow ? 4 : 2,
        onPick: (path) {
          model.setPick(slot.key, path);
          unawaited(model.auditionSound(path));
        },
        onReroll: () {
          final p = model.reroll(slot.key);
          if (p != null) unawaited(model.auditionSound(p));
        },
      ),
    );
  }
}

/// The Piece's bar: the tab control, then what both tabs share. Below
/// 900 dp (1040 dp with Play live) the tabs get a row of their own.
class PieceBar extends StatelessWidget {
  const PieceBar({super.key, required this.model, required this.width});

  final AppModel model;
  final double width;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final live = model.hasCapability('play_live');
    // The tabs and the controls need about 920 dp in one row, 1040 with Play
    // live (the genre menu shrinks a little).
    final narrow = width < (live ? 1040 : 900);
    // At the window's 640 dp minimum, Play live leaves the genre menu little
    // room: it drops its label, and Play live says Live.
    final tight = live && width < 720;
    final genre = model.activeGenre;
    final played = model.playedRecipe;
    final running = model.backendStatus == BackendStatus.running;
    // The facts take the free space themselves (left-aligned).
    final facts = width >= 1360 && played != null;
    final genreMenu = genre == null
        ? null
        : ConstrainedBox(
            constraints: BoxConstraints(maxWidth: narrow ? 200 : 240),
            child: AppMenu<String>(
              key: const ValueKey('piece-genre'),
              value: genre.id,
              items: {for (final g in model.genres) g.id: g.name},
              onChanged: (id) => unawaited(model.setGenre(id)),
              label: tight ? null : 'Genre',
            ),
          );
    final controls = <Widget>[
      // The genre, the Seed and the facts take the free space, so the
      // buttons end at the right edge. The genre menu shrinks when short;
      // with the facts (≥ 1360 dp) it has room and keeps its width, so the
      // facts get all the rest rather than half.
      Expanded(
        child: Row(
          children: [
            if (genreMenu != null)
              facts ? genreMenu : Flexible(child: genreMenu),
            const SizedBox(width: 8),
            SeedField(model: model),
            if (facts) ...[
              const SizedBox(width: 16),
              Expanded(
                child: Text(
                  [
                    if (played.hasTempo()) '${played.tempo.round()} BPM',
                    if (played.hasKey()) keyName(played),
                  ].join('  ·  '),
                  key: const ValueKey('piece-facts'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.numSmall.copyWith(color: t.text3),
                ),
              ),
            ],
          ],
        ),
      ),
      HoverBox(
        key: const ValueKey('piece-auto-render'),
        tooltip: 'Render B again after every change to a Sound pick',
        onTap: () => model.setAutoRender(!model.autoRender),
        builder: (_, h) => hitBox(
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppSwitch(on: model.autoRender),
              const SizedBox(width: 10),
              Text(
                width >= 1200 ? 'Auto-render' : 'Auto',
                style: t.bodyM.copyWith(color: h ? t.text : t.text2),
              ),
            ],
          ),
        ),
      ),
      const SizedBox(width: 16),
      if (live) ...[
        AppButton(
          tight ? 'Live' : (model.livePlaying ? 'Stop live' : 'Play live'),
          key: const ValueKey('piece-live'),
          icon: model.livePlaying ? Icons.stop_rounded : Icons.sensors_rounded,
          // The short label reads the same either way: the tooltip (and so
          // the semantics label) names the state.
          tooltip: model.livePlaying
              ? 'Stop live (L)'
              : 'Play live (L): the Engine plays the Piece in real time. '
                    'Stop live before changing it',
          onTap: running ? () => unawaited(model.toggleLive()) : null,
        ),
        const SizedBox(width: 8),
      ],
      AppButton(
        'Render B',
        key: const ValueKey('piece-render'),
        icon: Icons.graphic_eq_rounded,
        kind: BtnKind.primary,
        tooltip: 'Render the working Piece to a WAV  (⌘R)',
        onTap: running && model.hasCapability('render') && genre != null
            ? () => unawaited(model.renderB())
            : null,
      ),
    ];
    if (narrow) {
      return Container(
        color: t.bg1,
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: Column(
          children: [
            PieceTabs(model: model, expand: true),
            SizedBox(height: 64, child: Row(children: controls)),
          ],
        ),
      );
    }
    return Container(
      height: t.bar,
      color: t.bg1,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          PieceTabs(model: model),
          const SizedBox(width: 16),
          ...controls,
        ],
      ),
    );
  }
}

/// The tab control: Compare | Timeline, the first thing in the Piece's bar.
class PieceTabs extends StatelessWidget {
  const PieceTabs({super.key, required this.model, this.expand = false});

  final AppModel model;
  final bool expand;

  static const _items = [
    (
      PieceTab.compare,
      'Compare',
      Icons.compare_arrows_rounded,
      'A against B: waveforms and the Sound picks that differ',
    ),
    (
      PieceTab.timeline,
      'Timeline',
      Icons.view_timeline_outlined,
      'What each Part plays across the Sections',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return Container(
      height: 56,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: t.bg0,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: t.lineStrong),
      ),
      child: Row(
        mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (tab, name, icon, tip) in _items)
            () {
              final on = model.pieceTab == tab;
              final cell = HoverBox(
                key: ValueKey('tab-${tab.name}'),
                onTap: () => model.setPieceTab(tab),
                tooltip: '$tip  (T)',
                builder: (_, h) => Container(
                  constraints: const BoxConstraints(minWidth: 148),
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  decoration: BoxDecoration(
                    color: on ? t.accentSoft : (h ? t.bg2 : Colors.transparent),
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(
                      color: on ? t.accentLine : Colors.transparent,
                    ),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(icon, size: 22, color: on ? t.accent : t.text3),
                      const SizedBox(width: 10),
                      Text(
                        name,
                        style: t.title.copyWith(color: on ? t.text : t.text2),
                      ),
                    ],
                  ),
                ),
              );
              return expand ? Expanded(child: cell) : cell;
            }(),
        ],
      ),
    );
  }
}

/// The Seed: a number to type (committed on Enter or when the field loses
/// focus), and a die for a new one. Either renders the new Piece.
class SeedField extends StatefulWidget {
  const SeedField({super.key, required this.model});

  final AppModel model;

  @override
  State<SeedField> createState() => _SeedFieldState();
}

class _SeedFieldState extends State<SeedField> {
  late final _controller = TextEditingController(text: '${widget.model.seed}');
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) _commit();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _commit() {
    final n = int.tryParse(_controller.text);
    if (n == null) {
      _controller.text = '${widget.model.seed}';
    } else if (n != widget.model.seed) {
      unawaited(widget.model.setSeed(n));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final s = '${widget.model.seed}';
    if (!_focus.hasFocus && _controller.text != s) _controller.text = s;
    final digits = _controller.text.length.clamp(5, 10);
    return Container(
      height: 48,
      padding: const EdgeInsets.only(left: 14),
      decoration: BoxDecoration(
        color: t.bg0,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: t.line),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Seed', style: t.small.copyWith(color: t.text3)),
          const SizedBox(width: 8),
          SizedBox(
            width: 10.5 * digits,
            child: TextField(
              key: const ValueKey('piece-seed'),
              controller: _controller,
              focusNode: _focus,
              style: t.num.copyWith(fontWeight: FontWeight.w500),
              cursorWidth: 1.2,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(10),
              ],
              decoration: const InputDecoration.collapsed(hintText: ''),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _commit(),
            ),
          ),
          AppIconButton(
            Icons.casino_outlined,
            key: const ValueKey('piece-new-seed'),
            tooltip: 'New seed  (N)',
            onTap: () => unawaited(widget.model.rollSeed()),
          ),
        ],
      ),
    );
  }
}
