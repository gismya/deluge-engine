import 'dart:math';

import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:material_ui/material_ui.dart';

/// What one Part or lane plays across a Render (spec §6.2, §8): a clip
/// behind each Section it plays in, and its notes on the time axis. A
/// [pitched] Part draws pitch against time, a lane draws its hits, each as
/// tall as it is loud.
class NoteLane extends StatelessWidget {
  const NoteLane({
    super.key,
    required this.notes,
    required this.sections,
    required this.durationS,
    required this.pitched,
    required this.color,
    this.tempo,
    this.selected = false,
  });

  final List<pb.TimelineNote> notes;
  final List<pb.SectionMarker> sections;

  /// The length of the time axis, the full width.
  final double durationS;
  final bool pitched;
  final Color color;

  /// The Render's tempo in BPM, which sets how long a hit must be to draw
  /// a tail.
  final double? tempo;

  /// How long a hit must be to draw a tail: half a bar (in 4/4) at
  /// [tempo], else [defaultTailS]. Ordinary hits (a Snare, a hat) stay
  /// ticks however wide the window; a Crash or a Riser gets its tail.
  double get minTailS {
    final bpm = tempo;
    return bpm == null || bpm <= 0 ? defaultTailS : 120 / bpm;
  }

  /// [minTailS] without a tempo: half a bar at 120 BPM.
  static const defaultTailS = 1.0;

  /// Whether the row is the selected one (it is drawn in [color] then).
  final bool selected;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _NotePainter(notes, sections, durationS, pitched, color, minTailS),
    size: Size.infinite,
  );
}

class _NotePainter extends CustomPainter {
  _NotePainter(
    this.notes,
    this.sections,
    this.durationS,
    this.pitched,
    this.color,
    this.minTailS,
  );

  final List<pb.TimelineNote> notes;
  final List<pb.SectionMarker> sections;
  final double durationS;
  final bool pitched;
  final Color color;

  /// [NoteLane.minTailS].
  final double minTailS;

  /// Ticks closer than this merge into one, so a dense lane stays ticks.
  static const _minTickGap = 3.0;

  @override
  void paint(Canvas canvas, Size size) {
    if (durationS <= 0 || notes.isEmpty || size.width <= 0) return;
    double x(double s) => (s / durationS).clamp(0.0, 1.0) * size.width;
    _clips(canvas, size, x);
    final ink = Paint()..color = color.withValues(alpha: 0.85);
    if (pitched) {
      _pitches(canvas, size, x, ink);
    } else {
      _hits(canvas, size, x, ink);
    }
  }

  /// A clip behind each Section with more than one note: a one-shot (a
  /// Crash, a Riser) stands on its own.
  void _clips(Canvas canvas, Size size, double Function(double) x) {
    if (sections.isEmpty) return;
    final clip = Paint()..color = color.withValues(alpha: 0.10);
    for (var i = 0; i < sections.length; i++) {
      final from = sections[i].timeS;
      final to = i + 1 < sections.length ? sections[i + 1].timeS : durationS;
      final count = notes
          .where((n) => n.startS >= from && n.startS < to)
          .length;
      if (count < 2) continue;
      final x0 = x(from) + 1.5;
      final w = x(to) - x(from) - 3;
      if (w <= 0) continue;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x0, 0, w, size.height),
          const Radius.circular(3),
        ),
        clip,
      );
    }
  }

  /// A dash per note, its height on the row's pitch range.
  void _pitches(
    Canvas canvas,
    Size size,
    double Function(double) x,
    Paint ink,
  ) {
    var lo = 127;
    var hi = 0;
    for (final n in notes) {
      lo = min(lo, n.pitch);
      hi = max(hi, n.pitch);
    }
    const dash = 3.0;
    const pad = 3.0;
    final span = size.height - 2 * pad - dash;
    for (final n in notes) {
      final y = hi == lo
          ? (size.height - dash) / 2
          : pad + (hi - n.pitch) / (hi - lo) * span;
      final x0 = x(n.startS);
      final w = max(dash, x(n.startS + n.lengthS) - x0 - 1);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x0 + 0.5, y, w, dash),
          const Radius.circular(dash / 2),
        ),
        ink,
      );
    }
  }

  /// A tick per hit, taller the louder, and a tail for one of half a bar
  /// or more.
  void _hits(Canvas canvas, Size size, double Function(double) x, Paint ink) {
    final tail = Paint()..color = color.withValues(alpha: 0.35);
    final sorted = [...notes]..sort((a, b) => a.startS.compareTo(b.startS));
    var last = double.negativeInfinity;
    for (final n in sorted) {
      final x0 = x(n.startS);
      final len = x(n.startS + n.lengthS) - x0;
      if (n.lengthS >= minTailS && len >= 6) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x0, size.height / 2 - 1.5, len, 3),
            const Radius.circular(1.5),
          ),
          tail,
        );
      }
      if (x0 - last < _minTickGap) continue;
      last = x0;
      final loud = n.velocity.clamp(1, 127) / 127;
      final h = (size.height - 4) * (0.35 + 0.65 * loud);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x0 + 0.5, (size.height - h) / 2, 1.5, h),
          const Radius.circular(0.75),
        ),
        ink,
      );
    }
  }

  @override
  bool shouldRepaint(_NotePainter o) =>
      !identical(o.notes, notes) ||
      !identical(o.sections, sections) ||
      o.durationS != durationS ||
      o.pitched != pitched ||
      o.color != color ||
      o.minTailS != minTailS;
}
