import 'dart:math';

import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

/// Which way a [PeakWave] grows: on the Compare tab A up from the Section
/// ruler and B down; on the Timeline both ways from the middle.
enum WaveAlign { up, down, center }

/// A Render's peaks as bars (spec §6.2): each bar the loudest peak of its
/// stretch. Bars before [progress] (0 to 1) are [color], the rest [rest];
/// with no [progress] every bar is [color].
class PeakWave extends StatelessWidget {
  const PeakWave({
    super.key,
    required this.peaks,
    required this.align,
    required this.color,
    required this.rest,
    this.progress,
    this.bar = 3,
    this.gap = 1.5,
  });

  final List<pb.PeakPair> peaks;
  final WaveAlign align;
  final Color color;
  final Color rest;
  final double? progress;
  final double bar;
  final double gap;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _WavePainter(peaks, align, color, rest, progress, bar, gap),
    size: Size.infinite,
  );
}

class _WavePainter extends CustomPainter {
  _WavePainter(
    this.peaks,
    this.align,
    this.color,
    this.rest,
    this.progress,
    this.bar,
    this.gap,
  );

  final List<pb.PeakPair> peaks;
  final WaveAlign align;
  final Color color;
  final Color rest;
  final double? progress;
  final double bar;
  final double gap;

  @override
  void paint(Canvas canvas, Size size) {
    final n = (size.width / (bar + gap)).floor();
    if (n <= 0 || peaks.isEmpty) return;
    final on = Paint()..color = color;
    final off = Paint()..color = rest;
    final r = Radius.circular(bar / 2);
    for (var i = 0; i < n; i++) {
      final from = i * peaks.length ~/ n;
      final to = max(from + 1, (i + 1) * peaks.length ~/ n);
      var level = 0.0;
      for (var j = from; j < to && j < peaks.length; j++) {
        final p = peaks[j];
        level = max(level, switch (align) {
          WaveAlign.up => p.max,
          WaveAlign.down => -p.min,
          WaveAlign.center => max(p.max, -p.min),
        });
      }
      final h = max(2.0, level.clamp(0.0, 1.0) * size.height);
      final x = i * (bar + gap);
      final top = switch (align) {
        WaveAlign.up => size.height - h,
        WaveAlign.down => 0.0,
        WaveAlign.center => (size.height - h) / 2,
      };
      final played = progress == null || i / n <= progress!;
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(x, top, bar, h), r),
        played ? on : off,
      );
    }
  }

  @override
  bool shouldRepaint(_WavePainter o) =>
      !identical(o.peaks, peaks) ||
      o.progress != progress ||
      o.color != color ||
      o.rest != rest ||
      o.align != align;
}

/// The Sections of a Render on its time axis: a tick and the name at each
/// start, and the bar it starts on when the tempo is known and there's room.
class SectionRuler extends StatelessWidget {
  const SectionRuler({
    super.key,
    required this.sections,
    required this.durationS,
    this.tempo,
    this.height = 22,
  });

  final List<pb.SectionMarker> sections;
  final double durationS;

  /// BPM; with it, each Section shows its first bar (4/4).
  final double? tempo;
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    child: CustomPaint(
      painter: _RulerPainter(AppTokens.of(context), sections, durationS, tempo),
      size: Size.infinite,
    ),
  );
}

class _RulerPainter extends CustomPainter {
  _RulerPainter(this.t, this.sections, this.durationS, this.tempo);
  final AppTokens t;
  final List<pb.SectionMarker> sections;
  final double durationS;
  final double? tempo;

  @override
  void paint(Canvas canvas, Size size) {
    if (durationS <= 0) return;
    final line = Paint()..color = t.lineStrong;
    for (var i = 0; i < sections.length; i++) {
      final s = sections[i];
      final x = (s.timeS / durationS).clamp(0.0, 1.0) * size.width;
      final end = i + 1 < sections.length
          ? (sections[i + 1].timeS / durationS).clamp(0.0, 1.0) * size.width
          : size.width;
      canvas.drawRect(Rect.fromLTWH(x, 0, 1, size.height), line);
      final name = TextPainter(
        text: TextSpan(
          text: s.name.toUpperCase(),
          style: TextStyle(
            fontFamily: 'Inter',
            fontSize: 11,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.6,
            color: t.text3,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '',
      )..layout(maxWidth: max(0.0, end - x - 8));
      name.paint(canvas, Offset(x + 6, (size.height - name.height) / 2));
      final bpm = tempo;
      if (bpm != null && bpm > 0) {
        final barNo = (s.timeS * bpm / 240).floor() + 1;
        final number = TextPainter(
          text: TextSpan(
            text: '$barNo',
            style: TextStyle(
              fontFamily: 'Inter',
              fontSize: 11,
              fontWeight: FontWeight.w500,
              color: t.text3.withValues(alpha: 0.6),
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        if (name.width + number.width + 20 < end - x) {
          number.paint(
            canvas,
            Offset(x + 6 + name.width + 6, (size.height - number.height) / 2),
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(_RulerPainter o) =>
      o.t != t ||
      !identical(o.sections, sections) ||
      o.durationS != durationS ||
      o.tempo != tempo;
}
