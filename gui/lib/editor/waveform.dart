import 'dart:math' as math;

import 'package:deluge_engine_gui/model/samples.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

/// [frames] at [rate] as the browser and the sample panel show a length:
/// `510 ms` under a second, `4.80 s` from one.
String sampleLength(int frames, int rate) {
  if (rate <= 0) return '';
  final ms = frames * 1000 / rate;
  return ms < 1000 ? '${ms.round()} ms' : '${(ms / 1000).toStringAsFixed(2)} s';
}

/// A position [frame] at [rate]: `6 ms`, `6.48 s`.
String samplePosition(int frame, int rate) => sampleLength(frame, rate);

/// A sample rate, `44.1 kHz`.
String sampleRateLabel(int rate) {
  final k = rate / 1000;
  return '${k == k.roundToDouble() ? k.round() : k.toStringAsFixed(1)} kHz';
}

/// A file size, `88 KB`, `1.4 MB`.
String sampleSize(int bytes) {
  if (bytes >= 1000000) return '${(bytes / 1000000).toStringAsFixed(1)} MB';
  return '${math.max(1, (bytes / 1000).round())} KB';
}

/// The file line under a sample's name: `44.1 kHz · mono · 520 ms · 88 KB`
/// (spec-v2 §13.2), what is known of it.
String sampleFacts(pb.Waveform? w, int? size) => [
  if (w != null) ...[
    sampleRateLabel(w.sampleRate),
    if (w.channels > 0)
      w.channels == 1
          ? 'mono'
          : (w.channels == 2 ? 'stereo' : '${w.channels} channels'),
    sampleLength(w.frames.toInt(), w.sampleRate),
  ],
  if (size != null) sampleSize(size),
].join('  ·  ');

/// Draws [wave]'s peaks over frames [from] to [to] of the file: each column
/// takes the min and max of the peaks it covers, so a whole-file waveform
/// can stand in for a zoomed one until that comes. Outside [dimBefore] to
/// [dimAfter] is dimmed.
class WaveformPainter extends CustomPainter {
  WaveformPainter({
    required this.wave,
    required this.from,
    required this.to,
    required this.color,
    this.dimColor,
    this.dimBefore,
    this.dimAfter,
    this.centreLine,
  });

  final pb.Waveform? wave;
  final int from;
  final int to;
  final Color color;
  final Color? dimColor;
  final int? dimBefore;
  final int? dimAfter;
  final Color? centreLine;

  @override
  void paint(Canvas canvas, Size size) {
    final mid = size.height / 2;
    if (centreLine != null) {
      canvas.drawLine(
        Offset(0, mid),
        Offset(size.width, mid),
        Paint()
          ..color = centreLine!
          ..strokeWidth = 1,
      );
    }
    final w = wave;
    if (w == null || w.peaks.isEmpty || to <= from) return;
    final peaksFrom = w.startFrame.toInt();
    final peaksTo = w.endFrame.toInt();
    final n = w.peaks.length;
    final span = to - from;
    final columns = math.max(1, size.width.floor());
    final paint = Paint()..strokeWidth = 1;
    final perPeak = (peaksTo - peaksFrom) / n;
    for (var x = 0; x < columns; x++) {
      final f0 = from + span * x / columns;
      final f1 = from + span * (x + 1) / columns;
      if (f1 <= peaksFrom || f0 >= peaksTo) continue;
      var i0 = ((f0 - peaksFrom) / perPeak).floor().clamp(0, n - 1);
      final i1 = ((f1 - peaksFrom) / perPeak).ceil().clamp(i0 + 1, n);
      var lo = 1.0, hi = -1.0;
      for (; i0 < i1; i0++) {
        lo = math.min(lo, w.peaks[i0].min);
        hi = math.max(hi, w.peaks[i0].max);
      }
      final centre = (f0 + f1) / 2;
      final dim =
          (dimBefore != null && centre < dimBefore!) ||
          (dimAfter != null && centre > dimAfter!);
      paint.color = dim ? (dimColor ?? color.withValues(alpha: 0.3)) : color;
      final px = x + 0.5;
      canvas.drawLine(
        Offset(px, mid - hi * mid * 0.95),
        Offset(px, mid - lo * mid * 0.95 + 0.5),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(WaveformPainter old) =>
      old.wave != wave ||
      old.from != from ||
      old.to != to ||
      old.color != color ||
      old.dimBefore != dimBefore ||
      old.dimAfter != dimAfter;
}

/// A small waveform of card sample [path] (a drum row, a browser row): the
/// whole file, asked for when first shown.
class MiniWaveform extends StatelessWidget {
  const MiniWaveform({
    super.key,
    required this.samples,
    required this.path,
    this.width = 56,
    this.height = 26,
    this.on = false,
  });

  final SamplesModel samples;
  final String path;
  final double width;
  final double height;
  final bool on;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: samples,
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) {
    final t = AppTokens.of(context);
    final w = samples.waveform(path);
    return SizedBox(
      width: width,
      height: height,
      child: CustomPaint(
        painter: WaveformPainter(
          wave: w,
          from: 0,
          to: w?.frames.toInt() ?? 0,
          color: on ? t.accent : t.text3,
          centreLine: t.line,
        ),
      ),
    );
  }
}
