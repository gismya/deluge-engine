import 'dart:async';
import 'dart:math' as math;

import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';

/// The selected knob's control: a bar with − and + around it (spec-v2
/// §11.3, the prototype's value bar). A tap on the bar sets the value at
/// that point; − and + step it by one; dragging works too but isn't needed.
class ValueBar extends StatelessWidget {
  const ValueBar({
    super.key,
    required this.fraction,
    required this.text,
    required this.onStep,
    required this.onFraction,
    this.onDrag,
    this.onDragEnd,
    this.centred = false,
  });

  /// Where the value sits in its range, 0..1.
  final double fraction;
  final String text;
  final void Function(int steps) onStep;

  /// A tap at [fraction] of the bar.
  final void Function(double fraction) onFraction;

  /// A drag step at [fraction]; [onDragEnd] when it ends.
  final void Function(double fraction)? onDrag;
  final VoidCallback? onDragEnd;

  /// Fill from the middle, for a value with a sign.
  final bool centred;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return Row(
      children: [
        AppIconButton(
          Icons.remove_rounded,
          tooltip: 'Down one',
          filled: true,
          onTap: () => onStep(-1),
        ),
        const SizedBox(width: 4),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) {
              double at(Offset p) =>
                  box.maxWidth <= 0 ? 0 : (p.dx / box.maxWidth).clamp(0.0, 1.0);
              return _EndsDragOnDispose(
                onDragEnd: onDragEnd,
                builder: (dragging) => GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (d) => onFraction(at(d.localPosition)),
                  onHorizontalDragUpdate: onDrag == null
                      ? null
                      : (d) {
                          dragging(true);
                          onDrag!(at(d.localPosition));
                        },
                  onHorizontalDragEnd: onDragEnd == null
                      ? null
                      : (_) {
                          dragging(false);
                          onDragEnd!();
                        },
                  child: Container(
                    height: t.ctl,
                    margin: const EdgeInsets.symmetric(vertical: 2),
                    decoration: BoxDecoration(
                      color: t.bg0,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: t.line),
                    ),
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: CustomPaint(
                            painter: _FillPainter(
                              fraction,
                              centred,
                              t.accent.withValues(alpha: 0.35),
                              t.accent,
                            ),
                          ),
                        ),
                        Center(
                          child: Text(
                            text,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: t.num.copyWith(fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(width: 4),
        AppIconButton(
          Icons.add_rounded,
          tooltip: 'Up one',
          filled: true,
          onTap: () => onStep(1),
        ),
      ],
    );
  }
}

/// Ends a drag still under way when the bar goes from the tree mid-drag (a
/// layout switch, another module), so the editor's drag doesn't stay open.
class _EndsDragOnDispose extends StatefulWidget {
  const _EndsDragOnDispose({required this.onDragEnd, required this.builder});

  final VoidCallback? onDragEnd;

  /// Builds the bar; it reports a drag's start and end through `dragging`.
  final Widget Function(void Function(bool) dragging) builder;

  @override
  State<_EndsDragOnDispose> createState() => _EndsDragOnDisposeState();
}

class _EndsDragOnDisposeState extends State<_EndsDragOnDispose> {
  bool _dragging = false;

  @override
  Widget build(BuildContext context) =>
      widget.builder((dragging) => _dragging = dragging);

  @override
  void dispose() {
    final end = widget.onDragEnd;
    // After the frame: ending the drag notifies the tree being torn down.
    if (_dragging && end != null) scheduleMicrotask(end);
    super.dispose();
  }
}

class _FillPainter extends CustomPainter {
  _FillPainter(this.fraction, this.centred, this.fill, this.edge);
  final double fraction;
  final bool centred;
  final Color fill;
  final Color edge;

  @override
  void paint(Canvas canvas, Size size) {
    final x = size.width * fraction;
    final from = centred ? size.width / 2 : 0.0;
    final rect = Rect.fromLTRB(
      from < x ? from : x,
      0,
      from < x ? x : from,
      size.height,
    );
    final r = RRect.fromRectAndRadius(rect, const Radius.circular(7));
    canvas.drawRRect(r, Paint()..color = fill);
    // A bar from the middle shows its value by its fill alone.
    if (centred) return;
    canvas.drawRect(
      Rect.fromLTWH((x - 1).clamp(0, size.width - 2), 0, 2, size.height),
      Paint()..color = edge,
    );
  }

  @override
  bool shouldRepaint(_FillPainter old) =>
      old.fraction != fraction ||
      old.centred != centred ||
      old.fill != fill ||
      old.edge != edge;
}

/// B's knob arc (spec-v2 §11.3): a drawn gauge from 7 to 5 o'clock, lit
/// from the start (or from the top, for a value with a sign) to the value,
/// with a dot per cable into it. It only shows the value: the row around it
/// selects it, and the bar sets it.
class KnobArc extends StatelessWidget {
  const KnobArc({
    super.key,
    required this.fraction,
    this.centred = false,
    this.selected = false,
    this.cables = const [],
    this.size = 34,
  });

  /// Where the value sits in its range, 0..1.
  final double fraction;

  /// Lit from the top, for a value with a sign.
  final bool centred;
  final bool selected;

  /// A dot's colour per cable into the Setting.
  final List<Color> cables;
  final double size;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _ArcPainter(
          fraction: fraction,
          centred: centred,
          fg: selected ? t.accent : t.text2,
          bg: t.bg3,
          cables: cables,
        ),
      ),
    );
  }
}

class _ArcPainter extends CustomPainter {
  _ArcPainter({
    required this.fraction,
    required this.centred,
    required this.fg,
    required this.bg,
    required this.cables,
  });
  final double fraction;
  final bool centred;
  final Color fg;
  final Color bg;
  final List<Color> cables;

  static const double _start = math.pi * 0.75;
  static const double _sweep = math.pi * 1.5;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromCircle(
      center: size.center(Offset.zero),
      radius: size.shortestSide / 2 - 3,
    );
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, _start, _sweep, false, p..color = bg);
    final f = fraction.clamp(0.0, 1.0);
    final from = centred ? 0.5 : 0.0;
    final lit = (f - from).abs();
    if (lit > 0) {
      canvas.drawArc(
        rect,
        _start + _sweep * math.min(from, f),
        _sweep * lit,
        false,
        p..color = fg,
      );
    } else {
      // A value at the start (or the middle) still shows where it is.
      final a = _start + _sweep * f;
      canvas.drawCircle(
        rect.center + Offset(math.cos(a), math.sin(a)) * rect.width / 2,
        1.5,
        Paint()..color = fg,
      );
    }
    for (var k = 0; k < cables.length; k++) {
      canvas.drawCircle(
        Offset(
          size.width / 2 - (cables.length - 1) * 3 + k * 6,
          size.height / 2,
        ),
        2.4,
        Paint()..color = cables[k],
      );
    }
  }

  @override
  bool shouldRepaint(_ArcPainter old) =>
      old.fraction != fraction ||
      old.centred != centred ||
      old.fg != fg ||
      old.bg != bg ||
      !listEquals(old.cables, cables);
}

/// A choice Setting's control: a 44 dp chip per option, in a 48 dp hit area
/// (spec-v2 §11.3). The options are the Engine's.
class ChoiceChips extends StatelessWidget {
  const ChoiceChips({
    super.key,
    required this.choices,
    required this.selected,
    required this.onPick,
    this.keyPrefix,
  });

  final List<Choice> choices;
  final bool Function(Choice c) selected;
  final void Function(Choice c) onPick;

  /// Keys each chip `<keyPrefix>:<value>`, for tests.
  final String? keyPrefix;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return Wrap(
      spacing: 4,
      children: [
        for (final c in choices)
          HoverBox(
            key: keyPrefix == null ? null : ValueKey('$keyPrefix:${c.value}'),
            onTap: () => onPick(c),
            builder: (_, hovered) {
              final on = selected(c);
              return hitBox(
                Container(
                  height: t.ctl,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: on ? t.accentSoft : (hovered ? t.bg3 : t.bg2),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: on ? t.accentLine : t.line),
                  ),
                  child: Center(
                    widthFactor: 1,
                    child: Text(
                      c.label,
                      maxLines: 1,
                      style: t.bodyM.copyWith(
                        color: on ? t.text : t.text2,
                        fontWeight: on ? FontWeight.w600 : FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
      ],
    );
  }
}

/// How a patch-cable source reads on screen.
String sourceLabel(String source) {
  final env = RegExp(r'^envelope(\d)$').firstMatch(source);
  if (env != null) return 'Env ${env.group(1)}';
  final lfo = RegExp(r'^lfo(\d)$').firstMatch(source);
  if (lfo != null) return 'LFO ${lfo.group(1)}';
  return switch (source) {
    'compressor' => 'Sidechain',
    'velocity' => 'Velocity',
    'aftertouch' => 'Aftertouch',
    'note' => 'Note',
    'random' => 'Random',
    'x' => 'MPE X',
    'y' => 'MPE Y',
    _ => source,
  };
}

/// A source's colour dot.
Color sourceColor(String source) {
  if (source.startsWith('envelope')) return const Color(0xFF4CC38A);
  if (source.startsWith('lfo')) return const Color(0xFF56B6F2);
  if (source == 'velocity') return const Color(0xFFB98CFF);
  if (source == 'compressor') return const Color(0xFFE5A53A);
  return const Color(0xFFA3A7AF);
}

/// The height of the module list's header, the pane titles and the pad
/// view's header.
const double kEditorHeaderHeight = 52;

/// A pane's title row, pinned over its list: [icon], [title], then
/// [actions] and [trailing] (Modules | Pads) at the right end. As tall as
/// the module list's header, so the toggle sits at the same place in both
/// views.
Widget paneTitle(
  BuildContext context, {
  required IconData icon,
  required String title,
  double left = 20,
  List<Widget> actions = const [],
  Widget? trailing,
}) {
  final t = AppTokens.of(context);
  return SizedBox(
    height: kEditorHeaderHeight,
    child: Padding(
      padding: EdgeInsets.only(left: left, right: trailing != null ? 4 : left),
      child: Row(
        children: [
          Icon(icon, size: 22, color: t.text3),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.display,
            ),
          ),
          ...actions,
          if (trailing != null) ...[const SizedBox(width: 12), trailing],
        ],
      ),
    ),
  );
}
