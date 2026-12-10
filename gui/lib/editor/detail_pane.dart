import 'dart:async';

import 'package:deluge_engine_gui/catalogue/catalogue.g.dart';
import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:deluge_engine_gui/editor/controls.dart';
import 'package:deluge_engine_gui/editor/module_list.dart';
import 'package:deluge_engine_gui/editor/modules.dart';
import 'package:deluge_engine_gui/model/editor_model.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

/// A choice with more options than this is a menu, not chips (the syncs).
const int _maxChips = 12;

/// The detail pane (spec-v2 §11.3): the selected module, one row per
/// Setting, then what it hides and why (§11.4).
class DetailPane extends StatelessWidget {
  const DetailPane({super.key, required this.editor});

  final EditorModel editor;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final e = editor;
    final m = moduleNamed(e.module) ?? editorModules.first;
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
      rows.add(SettingRow(key: ValueKey('setting-${s.name}'), editor: e, setting: s));
    }
    final hidden = e.showHidden ? const <CatalogueSetting>[] : hiddenSettings(e, m);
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
/// can't be changed.
class SettingRow extends StatelessWidget {
  const SettingRow({super.key, required this.editor, required this.setting});

  final EditorModel editor;
  final CatalogueSetting setting;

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

    return Container(
      margin: const EdgeInsets.only(bottom: 4),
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
      return ValueBar(
        key: ValueKey('bar-${s.name}'),
        fraction: fractionOf(s, stored),
        text: formatValue(s, v, null),
        centred: isCentred(s),
        onStep: (steps) => unawaited(
          e.setValue(s.name, numberValue(steppedStored(s, stored, steps))),
        ),
        onFraction: (f) => unawaited(
          e.setValue(s.name, numberValue(storedAtFraction(s, f))),
        ),
        onDrag: (f) => e.dragValue(s.name, numberValue(storedAtFraction(s, f))),
        onDragEnd: e.endDrag,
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
          if (c.polarity.isNotEmpty)
            Flexible(
              child: Text(
                c.polarity,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.cap,
              ),
            ),
          const Spacer(),
          Text(amount, style: t.numSmall.copyWith(color: t.text)),
        ],
      ),
    );
  }
}
