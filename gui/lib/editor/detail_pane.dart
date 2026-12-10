import 'dart:async';

import 'package:deluge_engine_gui/catalogue/catalogue.g.dart';
import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:deluge_engine_gui/editor/controls.dart';
import 'package:deluge_engine_gui/editor/module_list.dart';
import 'package:deluge_engine_gui/editor/modules.dart';
import 'package:deluge_engine_gui/editor/shapes.dart';
import 'package:deluge_engine_gui/model/editor_model.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:material_ui/material_ui.dart';

/// A choice with more options than this is a menu, not chips (the syncs).
const int _maxChips = 12;

/// A drag this far up or down moves a knob through its whole range.
const double kKnobDragSpan = 200;

/// The detail pane (spec-v2 §11.3): the selected module, its drawn shape,
/// one row per Setting, then what it hides and why (§11.4). It keeps which
/// knob is selected: a tap on a knob selects it, and the selected knob's
/// row shows the bar that sets it.
class DetailPane extends StatefulWidget {
  const DetailPane({super.key, required this.editor});

  final EditorModel editor;

  @override
  State<DetailPane> createState() => _DetailPaneState();
}

class _DetailPaneState extends State<DetailPane> {
  /// The selected knob's Setting name, in [_selectedIn].
  String? _selected;

  /// The module and the sound [_selected] was selected in: another module or
  /// another sound clears it.
  (String, int)? _selectedIn;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final e = widget.editor;
    final m = moduleNamed(e.module) ?? editorModules.first;
    final place = (m.key, e.soundGeneration);
    if (_selectedIn != place) {
      _selected = null;
      _selectedIn = place;
    }
    final shape = moduleShape(e, m);
    final rows = <Widget>[];
    String? lastSection;
    for (final s in visibleSettings(e, m)) {
      final section = sectionOf(s);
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
        SettingRow(
          key: ValueKey('setting-${s.name}'),
          editor: e,
          setting: s,
          selected: _selected == s.name,
          onSelect: () => setState(() => _selected = s.name),
        ),
      );
    }
    final hidden = e.showHidden
        ? const <CatalogueSetting>[]
        : hiddenSettings(e, m);
    return Container(
      color: t.bg0,
      child: ListView(
        primary: false,
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
        children: [
          Row(
            children: [
              Icon(m.icon, size: 22, color: t.text3),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  m.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.display,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (shape != null) ...[shape, const SizedBox(height: 8)],
          if (rows.isEmpty)
            Text('Nothing to show in ${modeName(e)}.', style: t.small),
          ...rows,
          if (hidden.isNotEmpty) ...[
            const SizedBox(height: 20),
            SectionLabel('Hidden in ${modeName(e)}  ·  ${hidden.length}'),
            const SizedBox(height: 6),
            for (final s in hidden)
              Padding(
                key: ValueKey('hidden-${s.name}'),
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
                            TextSpan(
                              text: '  ·  ${e.hidden[s.name]}',
                              style: t.cap,
                            ),
                          ],
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
          ],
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
  });

  final EditorModel editor;
  final CatalogueSetting setting;
  final bool selected;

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

    final name = SizedBox(
      width: narrow ? 120 : 160,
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
          Row(
            children: [
              name,
              const SizedBox(width: 12),
              Expanded(
                child: Align(alignment: Alignment.centerLeft, child: control),
              ),
              const SizedBox(width: 8),
              if (s.isCableDestination)
                _CableCount(count: into.length)
              else
                const SizedBox(width: 48),
            ],
          ),
          for (final c in into)
            Padding(
              padding: EdgeInsets.only(left: narrow ? 132 : 172, right: 56),
              child: _CableLine(cable: c),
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
          for (final c in e.cablesInto(s.name)) sourceColor(c.cable.source),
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

/// How many cables go into a Setting. Making and changing cables comes with
/// G22, which turns this into the row's cable button.
class _CableCount extends StatelessWidget {
  const _CableCount({required this.count});
  final int count;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return SizedBox(
      width: 48,
      height: 48,
      child: Center(
        child: Container(
          height: t.ctl,
          width: t.ctl,
          decoration: BoxDecoration(
            color: t.bg2,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: count == 0 ? t.line : t.accentLine),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.cable_rounded,
                size: 18,
                color: count == 0 ? t.text3 : t.accent,
              ),
              if (count > 0) ...[
                const SizedBox(width: 2),
                Text('$count', style: t.numSmall.copyWith(color: t.text)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A cable into a Setting: its source, polarity and amount.
class _CableLine extends StatelessWidget {
  const _CableLine({required this.cable});
  final pb.PatchCable cable;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final c = cable;
    final amount = formatCableAmount(c.amount.toInt());
    return SizedBox(
      height: 32,
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: sourceColor(c.cable.source),
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 8),
          Text(sourceLabel(c.cable.source), style: t.bodyM),
          const SizedBox(width: 6),
          if (c.polarity.isNotEmpty) Text(c.polarity, style: t.cap),
          const Spacer(),
          Text(amount, style: t.numSmall.copyWith(color: t.text)),
        ],
      ),
    );
  }
}
