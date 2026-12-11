import 'dart:async';

import 'package:deluge_engine_gui/catalogue/cables.dart';
import 'package:deluge_engine_gui/catalogue/catalogue.g.dart';
import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:deluge_engine_gui/editor/cables_pane.dart';
import 'package:deluge_engine_gui/editor/controls.dart';
import 'package:deluge_engine_gui/editor/dx7_panel.dart';
import 'package:deluge_engine_gui/editor/module_list.dart';
import 'package:deluge_engine_gui/editor/modules.dart';
import 'package:deluge_engine_gui/editor/sample_panel.dart';
import 'package:deluge_engine_gui/editor/shapes.dart';
import 'package:deluge_engine_gui/editor/sources.dart';
import 'package:deluge_engine_gui/editor/wavetable_panel.dart';
import 'package:deluge_engine_gui/model/editor_model.dart';
import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:material_ui/material_ui.dart';

/// A choice with more options than this is a menu, not chips (the syncs).
const int _maxChips = 12;

/// A drag this far up or down moves a knob through its whole range.
const double kKnobDragSpan = 200;

/// The detail pane (spec-v2 §11.3): the selected module, its drawn shape,
/// one row per Setting, then what it hides and why (§11.4). A tap on a knob
/// selects its Setting ([EditorModel.selected]), and the selected knob's
/// row shows the bar that sets it. In a pane under [kCompactPane] wide (the
/// pad view's) each row puts its name above its control; with [reveal], a
/// newly selected row scrolls into view (a pad selects a Setting the pane
/// may not show yet).
class DetailPane extends StatefulWidget {
  const DetailPane({
    super.key,
    required this.editor,
    this.reveal = false,
    this.viewToggle = false,
  });

  final EditorModel editor;
  final bool reveal;

  /// Modules | Pads at the right end of the pane's title (the module view).
  final bool viewToggle;

  @override
  State<DetailPane> createState() => _DetailPaneState();
}

/// A pane narrower than this lays each row out in two lines.
const double kCompactPane = 480;

class _DetailPaneState extends State<DetailPane> {
  /// The selection, and what was open under it, last scrolled into view.
  (String?, String?, String?)? _revealed;

  /// Scrolls [name]'s row into view once it is laid out, when it or what
  /// shows under it (its [sources], an open [cable]) changed.
  void _revealSoon(String? name, String? sources, String? cable) {
    if (!widget.reveal || (name, sources, cable) == _revealed) return;
    _revealed = (name, sources, cable);
    if (name == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final row = _rowKeys[name]?.currentContext;
      if (row == null || !row.mounted) return;
      unawaited(
        Scrollable.ensureVisible(
          row,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        ),
      );
      unawaited(
        Scrollable.ensureVisible(
          row,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
        ),
      );
    });
  }

  final Map<String, GlobalKey> _rowKeys = {};

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => _build(context, box.maxWidth < kCompactPane),
  );

  Widget _build(BuildContext context, bool compact) {
    final t = AppTokens.of(context);
    final e = widget.editor;
    final named = moduleIn(e, e.module);
    final m = named == null || (named.group == notSavedGroup && !e.tryUnsaved)
        ? modulesOf(e).first
        : named;
    final selected = e.selected;
    _revealSoon(selected, e.patchingInto, e.editingCable);
    final toggle = widget.viewToggle ? EditorViewToggle(editor: e) : null;
    if (m.key == patchCablesModule) {
      return PatchCablesPane(editor: e, trailing: toggle);
    }
    final source = sourceOfModule(m.key);
    // Kit FX's names aren't a Synth's: its filters draw no shape.
    final shape = e.kitFx ? null : moduleShape(e, m);
    final rows = <Widget>[];
    String? lastSection;
    for (final s in visibleSettings(e, m)) {
      final section = sectionOf(s, inModule: m);
      if (section != null && section != lastSection) {
        rows.add(
          Padding(
            padding: const EdgeInsets.only(top: 12, bottom: 4),
            child: SectionLabel(section),
          ),
        );
      }
      lastSection = section;
      rows.add(
        KeyedSubtree(
          key: _rowKeys.putIfAbsent(s.name, GlobalKey.new),
          child: SettingRow(
            key: ValueKey('setting-${s.name}'),
            editor: e,
            setting: s,
            compact: compact,
            selected: selected == s.name,
            onSelect: () => e.selectSetting(s.name),
          ),
        ),
      );
      // A Sample oscillator's file and markers, a Wavetable's cycles, a
      // DX7's voice, under its Type (spec-v2 §13.2, §13.4). Kit FX has no
      // oscillators.
      final osc = RegExp(r'^osc([12])\.type$').firstMatch(s.name);
      if (osc != null && !e.kitFx) {
        final n = int.parse(osc.group(1)!);
        switch (e.value(s.name)?.text) {
          case 'sample':
            rows.add(SamplePanel(editor: e, osc: n, compact: compact));
          case 'wavetable':
            rows.add(WavetablePanel(editor: e, osc: n));
          case 'dx7' when n == 1:
            rows.add(Dx7Panel(editor: e, compact: compact));
        }
      }
    }
    final hidden = e.showHidden
        ? const <CatalogueSetting>[]
        : hiddenSettings(e, m);
    final side = compact ? 16.0 : 20.0;
    return Container(
      color: t.bg0,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          paneTitle(
            context,
            icon: m.icon,
            title: m.title,
            left: side,
            trailing: toggle,
          ),
          Expanded(
            child: ListView(
              primary: false,
              // Every row built, so a selected one can scroll into view.
              scrollCacheExtent: const ScrollCacheExtent.pixels(4000),
              padding: EdgeInsets.fromLTRB(side, 4, side, 32),
              children: [
                if (m.group == notSavedGroup) ...[
                  _NotSavedNote(module: m),
                  const SizedBox(height: 8),
                ],
                if (shape != null) ...[shape, const SizedBox(height: 8)],
                if (rows.isEmpty)
                  Text('Nothing to show in ${modeName(e)}.', style: t.small),
                ...rows,
                if (source != null) SourcePatches(editor: e, source: source),
                if (hidden.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  _HiddenListHeader(
                    editor: e,
                    label: 'Hidden in ${modeName(e)}  ·  ${hidden.length}',
                  ),
                  if (e.hiddenListOpen)
                    for (final s in hidden)
                      _HiddenRow(
                        key: ValueKey('hidden-${s.name}'),
                        editor: e,
                        setting: s,
                      ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The header of a module's hidden Settings (spec-v2 §11.4): a chevron, the
/// label and the count. A click, or Enter or Space while it has focus, opens
/// and closes the list; [EditorModel.hiddenListOpen] holds for every module.
class _HiddenListHeader extends StatefulWidget {
  const _HiddenListHeader({required this.editor, required this.label});

  final EditorModel editor;
  final String label;

  @override
  State<_HiddenListHeader> createState() => _HiddenListHeaderState();
}

class _HiddenListHeaderState extends State<_HiddenListHeader> {
  bool _focused = false;

  void _toggle() =>
      widget.editor.setHiddenListOpen(!widget.editor.hiddenListOpen);

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final open = widget.editor.hiddenListOpen;
    return Semantics(
      key: const ValueKey('editor-hidden-list'),
      button: true,
      expanded: open,
      child: FocusableActionDetector(
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              _toggle();
              return null;
            },
          ),
        },
        onShowFocusHighlight: (v) => setState(() => _focused = v),
        child: HoverBox(
          onTap: _toggle,
          builder: (_, hovered) => Container(
            constraints: const BoxConstraints(minHeight: 48),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: _focused ? t.accentLine : Colors.transparent,
              ),
            ),
            child: Row(
              children: [
                Icon(
                  open
                      ? Icons.expand_more_rounded
                      : Icons.chevron_right_rounded,
                  size: 20,
                  color: hovered ? t.text2 : t.text3,
                ),
                const SizedBox(width: 4),
                Flexible(
                  child: SectionLabel(
                    widget.label,
                    color: hovered ? t.text2 : null,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A hidden Setting and why the sound doesn't use it.
class _HiddenRow extends StatelessWidget {
  const _HiddenRow({super.key, required this.editor, required this.setting});

  final EditorModel editor;
  final CatalogueSetting setting;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final e = editor;
    final s = setting;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(
              Icons.visibility_off_outlined,
              size: 14,
              color: t.text3,
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: rowLabel(s),
                    style: t.small.copyWith(color: t.text3),
                  ),
                  TextSpan(text: '  ·  ${e.hidden[s.name]}', style: t.cap),
                ],
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

/// One Setting: its name, its control and its cables (spec-v2 §11.3). A
/// read-only Setting, and a hidden one under Show hidden, is greyed and
/// can't be changed. A continuous Setting is a knob and its value; when
/// [selected], the bar with − and + beside the knob sets it.
class SettingRow extends StatelessWidget {
  const SettingRow({
    super.key,
    required this.editor,
    required this.setting,
    this.selected = false,
    this.onSelect,
    this.compact = false,
  });

  final EditorModel editor;
  final CatalogueSetting setting;
  final bool selected;

  /// The name above the control, for a narrow pane.
  final bool compact;

  /// A tap (or a drag) on the knob.
  final VoidCallback? onSelect;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final e = editor;
    final s = setting;
    final hiddenWhy = e.hidden[s.name];
    final greyed = s.readOnly || hiddenWhy != null;
    final note = s.readOnly ? 'Not editable in the app yet' : hiddenWhy;
    final narrow = MediaQuery.sizeOf(context).width < 1100;
    final into = e.cablesInto(s.name);
    final target = patchTargetOf(s);

    final indent = compact ? 0.0 : (narrow ? 132.0 : 172.0);
    final name = SizedBox(
      width: compact ? null : (narrow ? 120 : 160),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            rowLabel(s),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: t.body.copyWith(color: greyed ? t.text3 : t.text2),
          ),
          if (note != null)
            Text(
              note,
              key: ValueKey('setting-note-${s.name}'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: t.cap.copyWith(fontSize: 11),
            ),
        ],
      ),
    );

    Widget control = _control(context);
    if (greyed) {
      control = IgnorePointer(child: Opacity(opacity: 0.4, child: control));
    }

    final content = Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (compact) ...[
            Row(
              children: [
                Expanded(child: name),
                if (target != null && !greyed)
                  CableButton(editor: e, setting: s),
              ],
            ),
            Align(alignment: Alignment.centerLeft, child: control),
          ] else
            Row(
              children: [
                name,
                const SizedBox(width: 12),
                Expanded(
                  child: Align(alignment: Alignment.centerLeft, child: control),
                ),
                const SizedBox(width: 8),
                if (target != null && !greyed)
                  CableButton(editor: e, setting: s)
                else
                  const SizedBox(width: 48),
              ],
            ),
          for (final c in into)
            Padding(
              padding: EdgeInsets.only(left: indent, right: compact ? 0 : 56),
              child: CableItem(
                key: ValueKey('row-cable-${keyOf(c)}'),
                editor: e,
                cable: c,
                showDestination: false,
              ),
            ),
          if (target != null && e.patchingInto == s.name)
            Padding(
              padding: EdgeInsets.only(left: indent, right: compact ? 0 : 56),
              child: SourcePicker(editor: e, setting: s, destination: target),
            ),
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // The selected row's background, 8 dp wider than the row so its
          // text doesn't touch the edge. Always there, so selecting the row
          // mid-drag keeps the knob's gesture.
          Positioned(
            left: -8,
            right: -8,
            top: 0,
            bottom: 0,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: selected ? t.bg1 : Colors.transparent,
                borderRadius: BorderRadius.circular(8),
              ),
            ),
          ),
          content,
        ],
      ),
    );
  }

  Widget _control(BuildContext context) {
    final t = AppTokens.of(context);
    final e = editor;
    final s = setting;
    final v = e.value(s.name);
    if (isChoice(s)) {
      final choices = choicesFor(s, e.optionsFor(s.name));
      if (choices.length > _maxChips) {
        Choice? current;
        for (final c in choices) {
          if (isSelected(v, c)) current = c;
        }
        return AppMenu<String>(
          key: ValueKey('choice-menu-${s.name}'),
          value: current?.value ?? '',
          text: current?.label ?? (v == null ? '—' : valueText(v)),
          items: {for (final c in choices) c.value: c.label},
          itemKey: (value) => ValueKey('choice-${s.name}:$value'),
          onChanged: (value) {
            final c = choices.firstWhere((c) => c.value == value);
            unawaited(e.setValue(s.name, choiceValue(s, c)));
          },
        );
      }
      return ChoiceChips(
        keyPrefix: 'choice-${s.name}',
        choices: choices,
        selected: (c) => isSelected(v, c),
        onPick: (c) => unawaited(e.setValue(s.name, choiceValue(s, c))),
      );
    }
    if (s.valueType == 'number' && shownRange(s) != null) {
      final stored = v?.number.toInt() ?? storedNumber(s, shownRange(s)!.$1);
      final fraction = fractionOf(s, stored);
      final text = formatValue(s, v, null);
      final knob = _Knob(
        setting: s,
        fraction: fraction,
        selected: selected,
        cables: [
          for (final c in e.cablesInto(s.name))
            SourceLook.of(c.cable.source).color,
        ],
        onSelect: onSelect,
        onDrag: (f) => e.dragValue(s.name, numberValue(storedAtFraction(s, f))),
        onDragEnd: e.endDrag,
      );
      final Widget value;
      if (selected) {
        value = ValueBar(
          key: ValueKey('bar-${s.name}'),
          fraction: fraction,
          text: text,
          centred: isCentred(s),
          onStep: (steps) => unawaited(
            e.setValue(s.name, numberValue(steppedStored(s, stored, steps))),
          ),
          onFraction: (f) => unawaited(
            e.setValue(s.name, numberValue(storedAtFraction(s, f))),
          ),
          onDrag: (f) =>
              e.dragValue(s.name, numberValue(storedAtFraction(s, f))),
          onDragEnd: e.endDrag,
        );
      } else {
        value = HoverBox(
          key: ValueKey('knob-value-${s.name}'),
          onTap: onSelect,
          builder: (_, hovered) => Container(
            height: t.hit,
            alignment: Alignment.centerLeft,
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.num.copyWith(
                color: hovered ? t.text : t.text2,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        );
      }
      return Row(
        children: [
          knob,
          const SizedBox(width: 8),
          Expanded(child: value),
        ],
      );
    }
    return Container(
      height: t.ctl,
      alignment: Alignment.centerLeft,
      child: Text(
        formatValue(s, v, null),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: t.num.copyWith(color: t.text2),
      ),
    );
  }
}

/// A Setting's knob in its 48 dp hit area: a tap selects it, and a drag up
/// or down (an extra, never needed) sets it as drag edits.
class _Knob extends StatefulWidget {
  const _Knob({
    required this.setting,
    required this.fraction,
    required this.selected,
    required this.cables,
    required this.onSelect,
    required this.onDrag,
    required this.onDragEnd,
  });

  final CatalogueSetting setting;
  final double fraction;
  final bool selected;
  final List<Color> cables;
  final VoidCallback? onSelect;
  final void Function(double fraction) onDrag;
  final VoidCallback onDragEnd;

  @override
  State<_Knob> createState() => _KnobState();
}

class _KnobState extends State<_Knob> {
  double _from = 0;
  double _startY = 0;
  bool _dragging = false;

  void _end() {
    _dragging = false;
    widget.onDragEnd();
  }

  @override
  void dispose() {
    // A knob that leaves the tree mid-drag (another module, a layout
    // switch, its Setting hidden) ends the drag, or the editor's drag stays
    // open (G23: it blocks undo). After the frame: ending the drag notifies
    // the tree being torn down.
    if (_dragging) scheduleMicrotask(widget.onDragEnd);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.setting;
    return GestureDetector(
      key: ValueKey('knob-tap-${s.name}'),
      behavior: HitTestBehavior.opaque,
      dragStartBehavior: DragStartBehavior.down,
      onTap: widget.onSelect,
      onVerticalDragStart: (d) {
        _from = widget.fraction;
        _startY = d.globalPosition.dy;
        _dragging = true;
        widget.onSelect?.call();
      },
      onVerticalDragUpdate: (d) => widget.onDrag(
        (_from + (_startY - d.globalPosition.dy) / kKnobDragSpan).clamp(
          0.0,
          1.0,
        ),
      ),
      onVerticalDragEnd: (_) => _end(),
      onVerticalDragCancel: () {
        if (_dragging) _end();
      },
      child: SizedBox(
        width: 48,
        height: 48,
        child: Center(
          child: KnobArc(
            key: ValueKey('knob-${s.name}'),
            fraction: widget.fraction,
            centred: isCentred(s),
            selected: widget.selected,
            cables: widget.cables,
          ),
        ),
      ),
    );
  }
}

/// What a Not saved module's values are (spec-v2 §15): for trying only,
/// never in the file, the recovery copy or undo. The reverb is the Song's.
class _NotSavedNote extends StatelessWidget {
  const _NotSavedNote({required this.module});

  final EditorModule module;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final reverb = module.key == 'Song reverb';
    return Container(
      key: const ValueKey('not-saved-note'),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: t.warn.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: t.warn.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline_rounded, size: 16, color: t.warn),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              reverb
                  ? "For trying only: not saved, and Undo leaves it. It's "
                        "the Song's reverb, so it changes for the Setup's "
                        "Bindings too, and it goes back to the FX song's (or "
                        "the blank song's) when the sound closes, the FX song "
                        'changes, or the Engine restarts.'
                  : 'For trying only: not saved, and Undo leaves them. They '
                        'go back when the sound closes.',
              style: t.small.copyWith(color: t.text2),
            ),
          ),
        ],
      ),
    );
  }
}
