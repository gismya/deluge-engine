import 'dart:async';

import 'package:deluge_engine_gui/catalogue/cables.dart';
import 'package:deluge_engine_gui/catalogue/catalogue.g.dart';
import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:deluge_engine_gui/editor/controls.dart';
import 'package:deluge_engine_gui/editor/modules.dart';
import 'package:deluge_engine_gui/editor/sources.dart';
import 'package:deluge_engine_gui/model/editor_model.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

/// Patch cables both ways (spec-v2 §11.5): a Setting's cable button and the
/// sources it lists, a cable's line and its amount, polarity and delete, and
/// the Patch cables module with New cable.

/// The key of the Patch cables module.
const String patchCablesModule = 'Patch cables';

/// The scale every cable amount shows in, −50.00 to +50.00: Vibrato's, a
/// cable-row Setting's.
final CatalogueSetting _amountScale = settingNamed('lfo1->cable.pitch')!;

/// How cable [c] reads: `Env 2 → LPF · Frequency`, a cable on another's
/// amount `LFO 1 → Velocity → Volume amount`.
String cableTitle(
  pb.PatchCable c, {
  bool showSource = true,
  bool showDestination = true,
}) {
  final dest = c.hasDepthOf()
      ? '${SourceLook.of(c.depthOf).label} → '
            '${destinationLabel(c.cable.destination)} amount'
      : destinationLabel(c.cable.destination);
  return [
    if (showSource) SourceLook.of(c.cable.source).label,
    if (showDestination) dest,
  ].join('  →  ');
}

/// A Setting's cable button: how many cables go into it; a tap lists the
/// sources that may patch to it.
class CableButton extends StatelessWidget {
  const CableButton({super.key, required this.editor, required this.setting});

  final EditorModel editor;
  final CatalogueSetting setting;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final e = editor;
    final count = e.cablesInto(setting.name).length;
    final open = e.patchingInto == setting.name;
    final lit = count > 0 || open;
    return HoverBox(
      key: ValueKey('cable-button-${setting.name}'),
      tooltip: 'Patch a cable into ${setting.label}',
      onTap: () => e.openSources(setting.name),
      builder: (_, hovered) => hitBox(
        Container(
          height: t.ctl,
          constraints: BoxConstraints(minWidth: t.ctl),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: open ? t.accentSoft : (hovered ? t.bg3 : t.bg2),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: lit ? t.accentLine : t.line),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.cable_rounded,
                size: 18,
                color: lit ? t.accent : t.text3,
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

/// The sources that may patch to [destination] now (only those, §11.5). A
/// source already patched in opens its cable; another makes the cable.
class SourcePicker extends StatelessWidget {
  const SourcePicker({
    super.key,
    required this.editor,
    required this.setting,
    required this.destination,
  });

  final EditorModel editor;
  final CatalogueSetting setting;
  final String destination;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final e = editor;
    final sources = e.sourcesInto(destination);
    return Container(
      margin: const EdgeInsets.only(top: 4),
      padding: const EdgeInsets.fromLTRB(12, 4, 4, 8),
      decoration: BoxDecoration(
        color: t.bg1,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: t.accentLine),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Patch into ${rowLabel(setting)} from:',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.bodyM,
                ),
              ),
              AppButton(
                'Cancel',
                kind: BtnKind.ghost,
                onTap: () => e.openSources(setting.name),
              ),
            ],
          ),
          if (sources.isEmpty)
            Text('No source may patch here now.', style: t.small)
          else
            Wrap(
              spacing: 4,
              children: [
                for (final s in sources)
                  SourceChip(
                    key: ValueKey('cable-source-${setting.name}:$s'),
                    source: s,
                    on: e.cableNamed(cableKey(s, destination)) != null,
                    onTap: () {
                      final key = cableKey(s, destination);
                      if (e.cableNamed(key) != null) {
                        e.editCable(key);
                      } else {
                        unawaited(e.makeCable(s, destination));
                      }
                    },
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

/// A source as a 44 dp chip with its colour dot. [on] marks one already
/// patched.
class SourceChip extends StatelessWidget {
  const SourceChip({
    super.key,
    required this.source,
    required this.onTap,
    this.on = false,
  });

  final String source;
  final VoidCallback onTap;
  final bool on;

  @override
  Widget build(BuildContext context) => _Chip(
    label: SourceLook.of(source).label,
    dot: SourceLook.of(source).color,
    on: on,
    round: true,
    onTap: onTap,
  );
}

class _Chip extends StatelessWidget {
  const _Chip({
    required this.label,
    required this.onTap,
    this.dot,
    this.on = false,
    this.round = false,
  });

  final String label;
  final VoidCallback onTap;
  final Color? dot;
  final bool on;
  final bool round;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return HoverBox(
      onTap: onTap,
      builder: (_, hovered) => hitBox(
        Container(
          height: t.ctl,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: on ? t.accentSoft : (hovered ? t.bg3 : t.bg2),
            borderRadius: BorderRadius.circular(round ? t.ctl / 2 : 8),
            border: Border.all(color: on ? t.accentLine : t.line),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (dot != null) ...[
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
                ),
                const SizedBox(width: 8),
              ],
              Text(
                label,
                maxLines: 1,
                style: t.bodyM.copyWith(color: on ? t.text : t.text2),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A cable and, when it's open, its amount, polarity and delete.
class CableItem extends StatelessWidget {
  const CableItem({
    super.key,
    required this.editor,
    required this.cable,
    this.showSource = true,
    this.showDestination = true,
  });

  final EditorModel editor;
  final pb.PatchCable cable;
  final bool showSource;
  final bool showDestination;

  @override
  Widget build(BuildContext context) {
    final key = keyOf(cable);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CableLine(
          editor: editor,
          cable: cable,
          showSource: showSource,
          showDestination: showDestination,
        ),
        if (editor.editingCable == key)
          CableEditor(editor: editor, cable: cable),
      ],
    );
  }
}

/// `Env 2  →  LPF · Frequency  unipolar   +18.00`: a tap opens its editor.
class CableLine extends StatelessWidget {
  const CableLine({
    super.key,
    required this.editor,
    required this.cable,
    this.showSource = true,
    this.showDestination = true,
  });

  final EditorModel editor;
  final pb.PatchCable cable;
  final bool showSource;
  final bool showDestination;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final e = editor;
    final c = cable;
    final key = keyOf(c);
    final on = e.editingCable == key;
    final amount = e.cableAmount(key);
    final color = SourceLook.of(c.cable.source).color;
    // A cable the firmware refuses now shows its values greyed (§11.5).
    final refused = e.cableRefusal(key) != null;
    final valueColor = refused ? t.text3 : t.text;
    return HoverBox(
      key: ValueKey('cable-row-$key'),
      onTap: () => e.editCable(key),
      builder: (_, hovered) => Container(
        height: 48,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: on ? t.accentSoft : (hovered ? t.bg2 : Colors.transparent),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: cableTitle(
                        c,
                        showSource: showSource,
                        showDestination: showDestination,
                      ),
                      style: t.bodyM,
                    ),
                    if (c.polarity == 'unipolar' && hasPolarity(c.cable.source))
                      TextSpan(
                        text: '  unipolar',
                        style: refused ? t.cap.copyWith(color: t.text3) : t.cap,
                      ),
                  ],
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 48,
              height: 4,
              child: Opacity(
                opacity: refused ? 0.4 : 1,
                child: CustomPaint(
                  painter: _MiniFill(
                    fractionOf(_amountScale, amount),
                    color.withValues(alpha: 0.6),
                  ),
                ),
              ),
            ),
            SizedBox(
              width: 72,
              child: Text(
                formatCableAmount(amount),
                key: ValueKey('cable-amount-$key'),
                textAlign: TextAlign.right,
                style: t.numSmall.copyWith(color: valueColor),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MiniFill extends CustomPainter {
  _MiniFill(this.fraction, this.color);
  final double fraction;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final mid = size.width / 2;
    final x = size.width * fraction;
    canvas.drawRect(
      Rect.fromLTRB(mid < x ? mid : x, 0, mid < x ? x : mid, size.height),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_MiniFill old) =>
      old.fraction != fraction || old.color != color;
}

/// A cable's amount (−50.00 to +50.00), polarity and delete. A cable the
/// firmware refuses now (one kept from a file) shows its amount and
/// polarity greyed: it can only be deleted (spec-v2 §11.5).
class CableEditor extends StatelessWidget {
  const CableEditor({super.key, required this.editor, required this.cable});

  final EditorModel editor;
  final pb.PatchCable cable;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final e = editor;
    final c = cable;
    final key = keyOf(c);
    final refused = e.cableRefusal(key);
    final amount = e.cableAmount(key);

    // The bar never sends 0, which deletes: Delete does that.
    int nonZero(int stored, int fallback) => stored == 0 ? fallback : stored;
    Widget bar = ValueBar(
      key: ValueKey('cable-bar-$key'),
      fraction: fractionOf(_amountScale, amount),
      text: formatCableAmount(amount),
      centred: true,
      onStep: (steps) => unawaited(
        e.setValue(
          key,
          numberValue(
            nonZero(
              steppedStored(_amountScale, amount, steps),
              steppedStored(_amountScale, amount, steps + steps.sign),
            ),
          ),
        ),
      ),
      onFraction: (f) => unawaited(
        e.setValue(
          key,
          numberValue(
            nonZero(
              storedAtFraction(_amountScale, f),
              storedNumber(_amountScale, f < 0.5 ? -1 : 1),
            ),
          ),
        ),
      ),
      onDrag: (f) =>
          e.dragValue(key, numberValue(storedAtFraction(_amountScale, f))),
      onDragEnd: e.endDrag,
    );
    Widget polarity = hasPolarity(c.cable.source)
        ? ChoiceChips(
            keyPrefix: 'cable-polarity-$key',
            choices: const [
              Choice('bipolar', 'Bipolar'),
              Choice('unipolar', 'Unipolar'),
            ],
            selected: (choice) => choice.value == c.polarity,
            onPick: (choice) =>
                unawaited(e.setCablePolarity(key, choice.value)),
          )
        : Text('No polarity', style: t.cap);
    if (refused != null) {
      bar = IgnorePointer(child: Opacity(opacity: 0.4, child: bar));
      polarity = IgnorePointer(child: Opacity(opacity: 0.4, child: polarity));
    }
    return Container(
      margin: const EdgeInsets.only(top: 4, bottom: 8),
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
      decoration: BoxDecoration(
        color: t.bg1,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: t.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (refused != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
              child: Text(
                "The Deluge doesn't allow this cable now ($refused). "
                "You can only delete it. Deleting it can't be undone.",
                key: ValueKey('cable-refused-$key'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: t.cap,
              ),
            ),
          bar,
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: Align(alignment: Alignment.centerLeft, child: polarity),
              ),
              AppButton(
                'Done',
                kind: BtnKind.ghost,
                onTap: () => e.editCable(null),
              ),
              AppIconButton(
                Icons.delete_outline_rounded,
                key: ValueKey('cable-delete-$key'),
                tooltip: 'Delete the cable',
                onTap: () => unawaited(e.deleteCable(key)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// What an envelope or LFO module patches to (§11.5), or null for another
/// module.
String? sourceOfModule(String module) {
  final env = RegExp(r'^Envelope (\d)$').firstMatch(module);
  if (env != null) return 'envelope${env.group(1)}';
  final lfo = RegExp(r'^LFO (\d)$').firstMatch(module);
  if (lfo != null) return 'lfo${lfo.group(1)}';
  return null;
}

/// The cables from [source], under its module's Settings.
class SourcePatches extends StatelessWidget {
  const SourcePatches({super.key, required this.editor, required this.source});

  final EditorModel editor;
  final String source;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final from = [
      for (final c in editor.cables)
        if (c.cable.source == source) c,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 16),
        SectionLabel('${SourceLook.of(source).label} patches to'),
        const SizedBox(height: 4),
        for (final c in from)
          CableItem(
            key: ValueKey('source-cable-${keyOf(c)}'),
            editor: editor,
            cable: c,
            showSource: false,
          ),
        if (from.isEmpty)
          Text(
            "Nothing yet. Patch it from a setting's cable button, or in "
            'Patch cables.',
            style: t.small,
          ),
      ],
    );
  }
}

/// The Patch cables module (§11.5): every cable, cables on a cable's amount
/// included, and New cable: a source, then a destination it can reach.
class PatchCablesPane extends StatelessWidget {
  const PatchCablesPane({super.key, required this.editor, this.trailing});

  final EditorModel editor;

  /// At the right end of the title (Modules | Pads).
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final e = editor;
    final s = e.newCableSource;
    return Container(
      color: t.bg0,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          paneTitle(
            context,
            icon: Icons.cable_rounded,
            title: 'Patch cables',
            trailing: trailing,
            actions: [
              if (s == null)
                AppButton(
                  'New cable',
                  key: const ValueKey('new-cable'),
                  icon: Icons.add_rounded,
                  kind: BtnKind.primary,
                  onTap: e.startNewCable,
                )
              else
                AppButton(
                  'Cancel',
                  key: const ValueKey('new-cable-cancel'),
                  kind: BtnKind.ghost,
                  onTap: () => e.startNewCable(null),
                ),
            ],
          ),
          Expanded(
            child: ListView(
              primary: false,
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
              children: [
                if (s != null && s.isEmpty) ...[
                  const SectionLabel('New cable  ·  1  From'),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 4,
                    children: [
                      for (final p in patchSources)
                        SourceChip(
                          key: ValueKey('new-cable-source:${p.name}'),
                          source: p.name,
                          onTap: () => e.startNewCable(p.name),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                ],
                if (s != null && s.isNotEmpty) ...[
                  SectionLabel('New cable  ·  2  ${SourceLook.of(s).label} to'),
                  const SizedBox(height: 6),
                  ..._destinations(context, s),
                  const SizedBox(height: 16),
                ],
                SectionLabel(
                  e.cables.length == 1
                      ? '1 cable'
                      : '${e.cables.length} cables',
                ),
                const SizedBox(height: 4),
                for (final c in e.cables)
                  CableItem(
                    key: ValueKey('patch-cable-${keyOf(c)}'),
                    editor: e,
                    cable: c,
                  ),
                for (final w in e.warnings)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(w, style: t.cap),
                  ),
                const SizedBox(height: 12),
                Text(
                  'Vibrato (LFO 1 → Pitch) and Volume ducking (Sidechain → Volume) '
                  'are cables too: Master and Sidechain show them as settings.',
                  style: t.cap,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// New cable's second step: the destinations [source] may patch to now,
  /// by module, then the cables whose amount it may control.
  List<Widget> _destinations(BuildContext context, String source) {
    final t = AppTokens.of(context);
    final e = editor;
    final reachable = {for (final d in e.destinationsFrom(source)) d.name};
    Widget chip(String key, String label, VoidCallback make) {
      final on = e.cableNamed(key) != null;
      return KeyedSubtree(
        key: ValueKey('new-cable-to:$key'),
        child: _Chip(
          label: label,
          on: on,
          onTap: on ? () => e.editCable(key) : make,
        ),
      );
    }

    final out = <Widget>[];
    for (final m in editorModules) {
      final chips = <Widget>[];
      for (final setting in m.settings) {
        final target = patchTargetOf(setting);
        if (target == null || !reachable.contains(target)) continue;
        if (!e.showHidden && e.hidden.containsKey(setting.name)) continue;
        chips.add(
          chip(
            cableKey(source, target),
            target.startsWith('cable.') ? 'Pitch' : rowLabel(setting),
            () => unawaited(e.makeCable(source, target)),
          ),
        );
      }
      if (chips.isEmpty) continue;
      out
        ..add(
          Padding(
            padding: const EdgeInsets.only(top: 6, bottom: 2),
            child: Text('${m.group} › ${m.title}', style: t.cap),
          ),
        )
        ..add(Wrap(spacing: 4, children: chips));
    }
    final depths = <Widget>[
      for (final c in e.cables)
        if (!c.hasDepthOf() &&
            e.cableRefusal(
                  cableKey(source, c.cable.destination, c.cable.source),
                ) ==
                null)
          chip(
            cableKey(source, c.cable.destination, c.cable.source),
            cableTitle(c),
            () => unawaited(
              e.makeCable(source, c.cable.destination, depthOf: c.cable.source),
            ),
          ),
    ];
    if (depths.isNotEmpty) {
      out
        ..add(
          Padding(
            padding: const EdgeInsets.only(top: 10, bottom: 2),
            child: Text("A cable's amount", style: t.cap),
          ),
        )
        ..add(Wrap(spacing: 4, children: depths));
    }
    if (out.isEmpty) {
      out.add(
        Text(
          '${SourceLook.of(source).label} may patch to nothing now.',
          style: t.small,
        ),
      );
    }
    return out;
  }
}
