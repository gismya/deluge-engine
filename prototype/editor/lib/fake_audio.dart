// PROTOTYPE — throwaway. Waveforms made in code, standing in for the Engine's `Waveform` reply
// (about 2000 min/max pairs; 1200 here). Synthetic drum hits, a two-bar break, a slow pad and a
// morphing wavetable. No real audio is read, and nothing plays.

import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'kit_model.dart';

const kPeaks = 1200;

final _cache = <String, (List<double>, List<double>)>{};

/// The min/max pairs of [f], as `Waveform.peaks` would give them.
(List<double>, List<double>) peaksOf(SampleFile f) =>
    _cache.putIfAbsent('${f.name}/${f.seed}/${f.wave}', () => _make(f));

double _env(double t, double rate) => t < 0 ? 0 : exp(-t * rate);

(List<double>, List<double>) _make(SampleFile f) {
  final r = Random(f.seed * 7919 + f.wave.index);
  final noise = List<double>.generate(
    kPeaks * 6,
    (_) => r.nextDouble() * 2 - 1,
  );
  final mins = List<double>.filled(kPeaks, 0);
  final maxs = List<double>.filled(kPeaks, 0);
  final len = f.seconds;
  double hit(double t, Wave w, int k) {
    final n = noise[k % noise.length];
    switch (w) {
      case Wave.kick:
        final ph = 2 * pi * (52 * t + 9 * (1 - exp(-t * 28)));
        return _env(t, 7) * sin(ph) * 0.95 + _env(t, 120) * n * 0.3;
      case Wave.tom:
        final ph = 2 * pi * (95 * t + 4 * (1 - exp(-t * 18)));
        return _env(t, 5) * sin(ph) * 0.85;
      case Wave.snare:
        return _env(t, 22) * sin(2 * pi * 185 * t) * 0.6 +
            _env(t, 8 + f.seed.toDouble()) * n * 0.7;
      case Wave.hat:
        return _env(t, f.seconds < 0.2 ? 38 : 6) * n * 0.6;
      case Wave.clap:
        var a = 0.0;
        for (final d in [0.0, 0.011, 0.023]) {
          a += t >= d ? _env(t - d, 90) : 0;
        }
        return (a * 0.5 + (t > 0.03 ? _env(t - 0.03, 11) * 0.6 : 0)) * n;
      case Wave.perc:
        return _env(t, 30) * (sin(2 * pi * 900 * t) * 0.5 + n * 0.4);
      case Wave.field:
        return (0.15 + 0.6 * _env((t * 3) % 1, 6)) * n * 0.8;
      case Wave.choir:
        final swell = min(1.0, t / 1.6) * (t > len - 1.5 ? (len - t) / 1.5 : 1);
        return swell *
            (0.55 + 0.12 * sin(2 * pi * 0.4 * t)) *
            (sin(2 * pi * 220 * t) * 0.6 + n * 0.25);
      case Wave.wavetable:
        return 0.8 * cycleAt(t / len, (t * 2000) % 1);
      case Wave.breakLoop:
        return 0;
    }
  }

  // The break: two bars at 120 BPM, kicks, snares and hats on a sixteenth grid.
  const kicks = [0, 6, 8, 10, 16, 22, 26];
  const snares = [4, 12, 20, 28];
  for (var c = 0; c < kPeaks; c++) {
    var lo = 0.0, hi = 0.0;
    for (var s = 0; s < 6; s++) {
      final t = (c + s / 6) / kPeaks * len;
      final k = c * 6 + s;
      double y;
      if (f.wave == Wave.breakLoop) {
        final step = len / 32;
        final i = (t / step).floor();
        final dt = t - i * step;
        y = 0;
        for (var back = 0; back < 4 && i - back >= 0; back++) {
          final tt = dt + back * step;
          final j = i - back;
          if (kicks.contains(j)) y += hit(tt, Wave.kick, k);
          if (snares.contains(j)) y += hit(tt, Wave.snare, k) * 0.9;
          if (j.isEven) {
            y += _env(tt, 40) * noise[(k * 3) % noise.length] * (j % 4 == 2 ? 0.45 : 0.25);
          }
        }
        y = y.clamp(-1.0, 1.0);
      } else {
        y = hit(t, f.wave, k).clamp(-1.0, 1.0);
      }
      lo = min(lo, y);
      hi = max(hi, y);
    }
    mins[c] = lo;
    maxs[c] = hi;
  }
  return (mins, maxs);
}

/// A wavetable's cycle at [pos] (0..1 through the table), [x] 0..1 through the cycle:
/// a sine that becomes a saw, then a stepped square.
double cycleAt(double pos, double x) {
  final sine = sin(2 * pi * x);
  final saw = 1 - 2 * x;
  final sq = x < 0.5 ? 0.85 : -0.85;
  final steps = ((sin(2 * pi * x) * 4).round() / 4);
  if (pos < 0.33) return _mix(sine, saw, pos / 0.33);
  if (pos < 0.66) return _mix(saw, sq, (pos - 0.33) / 0.33);
  return _mix(sq, steps, (pos - 0.66) / 0.34);
}

double _mix(double a, double b, double t) => a + (b - a) * t;

/// A marker drawn on a waveform.
class WaveMark {
  const WaveMark(this.at, this.color, this.label, {this.on = false});
  final double at; // 0..1 through the file
  final Color color;
  final String label;
  final bool on;
}

/// Draws [f]'s peaks between [from] and [to] (fractions of the file), with markers, the parts
/// outside [keep] dimmed, and alternate shading between [slices].
class WaveformPainter extends CustomPainter {
  WaveformPainter(
    this.f, {
    required this.color,
    required this.line,
    this.from = 0,
    this.to = 1,
    this.marks = const [],
    this.keep,
    this.slices = const [],
    this.sliceOn,
    this.text,
  });
  final SampleFile f;
  final Color color;
  final Color line;
  final double from;
  final double to;
  final List<WaveMark> marks;
  final (double, double)? keep;
  final List<double> slices;
  final int? sliceOn;
  final TextStyle? text;

  double _x(double at, Size s) => (at - from) / (to - from) * s.width;

  @override
  void paint(Canvas c, Size s) {
    final (mins, maxs) = peaksOf(f);
    final mid = s.height / 2;
    c.drawLine(Offset(0, mid), Offset(s.width, mid), Paint()..color = line);
    // Slices: alternate shading, the one being auditioned lit.
    for (var k = 0; k < slices.length; k++) {
      final a = _x(slices[k], s);
      final b = _x(k + 1 < slices.length ? slices[k + 1] : (keep?.$2 ?? 1), s);
      if (k == sliceOn) {
        c.drawRect(
          Rect.fromLTRB(a, 0, b, s.height),
          Paint()..color = color.withValues(alpha: 0.16),
        );
      } else if (k.isOdd) {
        c.drawRect(
          Rect.fromLTRB(a, 0, b, s.height),
          Paint()..color = Colors.white.withValues(alpha: 0.025),
        );
      }
    }
    final cols = s.width.floor();
    // Zoomed past the peaks' resolution: draw the samples themselves, as a range request
    // (GetWaveform{path, from, to}) would give them.
    if ((to - from) * kPeaks < cols / 3) {
      final path = Path();
      for (var x = 0; x <= cols; x++) {
        final a = from + (to - from) * x / cols;
        final p = (a * kPeaks).clamp(0, kPeaks - 1.001);
        final i = p.floor();
        final amp =
            (maxs[i] - mins[i]) / 2 * (1 - (p - i)) +
            (maxs[min(i + 1, kPeaks - 1)] - mins[min(i + 1, kPeaks - 1)]) /
                2 *
                (p - i);
        final t = a * f.seconds;
        final y =
            amp *
            (0.8 * sin(2 * pi * 220 * t) + 0.2 * sin(2 * pi * 660 * t + 1));
        final pt = Offset(x.toDouble(), mid - y * mid * 0.92);
        x == 0 ? path.moveTo(pt.dx, pt.dy) : path.lineTo(pt.dx, pt.dy);
      }
      c.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = color,
      );
      // Each sample as a dot when they're far enough apart.
      final perSample = s.width / ((to - from) * f.frames);
      if (perSample >= 6) {
        for (var k = (from * f.frames).ceil(); k <= to * f.frames; k++) {
          final a = k / f.frames;
          final x = (a - from) / (to - from) * s.width;
          final p = (a * kPeaks).clamp(0, kPeaks - 1.001);
          final i = p.floor();
          final amp = (maxs[i] - mins[i]) / 2;
          final y =
              amp *
              (0.8 * sin(2 * pi * 220 * a * f.seconds) +
                  0.2 * sin(2 * pi * 660 * a * f.seconds + 1));
          c.drawCircle(
            Offset(x, mid - y * mid * 0.92),
            2,
            Paint()..color = color,
          );
        }
      }
    } else {
      for (var x = 0; x < cols; x++) {
        final a = from + (to - from) * x / cols;
        final b = from + (to - from) * (x + 1) / cols;
        final i0 = (a * kPeaks).floor().clamp(0, kPeaks - 1);
        final i1 = max(i0 + 1, (b * kPeaks).ceil()).clamp(1, kPeaks);
        var lo = 0.0, hi = 0.0;
        for (var i = i0; i < i1; i++) {
          lo = min(lo, mins[i]);
          hi = max(hi, maxs[i]);
        }
        final inside = keep == null || (a >= keep!.$1 && a <= keep!.$2);
        final p = Paint()
          ..color = inside ? color : color.withValues(alpha: 0.28);
        c.drawRect(
          Rect.fromLTRB(
            x.toDouble(),
            mid - hi * mid * 0.92,
            x + 1.0,
            mid - lo * mid * 0.92 + 1,
          ),
          p,
        );
      }
    }
    if (keep != null) {
      final shade = Paint()..color = Colors.black.withValues(alpha: 0.35);
      c.drawRect(
        Rect.fromLTRB(0, 0, _x(keep!.$1, s).clamp(0, s.width), s.height),
        shade,
      );
      c.drawRect(
        Rect.fromLTRB(_x(keep!.$2, s).clamp(0, s.width), 0, s.width, s.height),
        shade,
      );
    }
    for (final m in marks) {
      final x = _x(m.at, s);
      if (x < -1 || x > s.width + 1) continue;
      c.drawRect(
        Rect.fromLTWH(x - (m.on ? 1.5 : 1), 0, m.on ? 3 : 2, s.height),
        Paint()..color = m.color,
      );
      if (m.label.isNotEmpty) {
        final tp = TextPainter(
          text: TextSpan(
            text: m.label,
            style: (text ?? const TextStyle(fontSize: 11)).copyWith(
              fontFamily: 'Inter', color: const Color(0xFF0D0E10),
              fontWeight: FontWeight.w600,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        final w = tp.width + 10;
        final left = (x + w > s.width) ? x - w : x;
        c.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(left, 0, w, 18),
            const Radius.circular(3),
          ),
          Paint()..color = m.color,
        );
        tp.paint(c, Offset(left + 5, 2));
      }
    }
  }

  @override
  bool shouldRepaint(WaveformPainter o) => true;
}

/// A small waveform, for a drum row or a file in the browser.
class MiniWave extends StatelessWidget {
  const MiniWave(
    this.f, {
    super.key,
    this.width = 56,
    this.height = 24,
    this.color,
  });
  final SampleFile f;
  final double width;
  final double height;
  final Color? color;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    height: height,
    child: CustomPaint(
      painter: WaveformPainter(
        f,
        color: color ?? const Color(0xFF8E8CFF),
        line: Colors.transparent,
      ),
    ),
  );
}

/// A wavetable drawn as a stack of its cycles in perspective, the one at [index] (0..1) lit,
/// and that cycle drawn large on the right.
class WavetablePainter extends CustomPainter {
  WavetablePainter({
    required this.index,
    required this.color,
    required this.dim,
    required this.line,
    this.cycles = 64,
  });
  final double index;
  final Color color;
  final Color dim;
  final Color line;
  final int cycles;
  @override
  void paint(Canvas c, Size s) {
    final stackW = s.width * 0.58;
    const shown = 24;
    for (var k = shown - 1; k >= 0; k--) {
      final pos = k / (shown - 1);
      final ox = pos * stackW * 0.28;
      final oy = s.height * 0.62 - pos * s.height * 0.5;
      final w = stackW * 0.7;
      final h = s.height * 0.22;
      final on = (pos - index).abs() < 0.5 / (shown - 1);
      final path = Path();
      for (var i = 0; i <= 64; i++) {
        final x = i / 64;
        final y = cycleAt(pos, x);
        final p = Offset(ox + x * w, oy + h - y * h * 0.9);
        i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
      }
      c.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = on ? 2.5 : 1
          ..color = on ? color : dim.withValues(alpha: 0.25 + 0.5 * (1 - pos)),
      );
    }
    // The current cycle, large.
    final box = Rect.fromLTWH(
      s.width * 0.64,
      s.height * 0.1,
      s.width * 0.34,
      s.height * 0.8,
    );
    c.drawRRect(
      RRect.fromRectAndRadius(box, const Radius.circular(6)),
      Paint()
        ..style = PaintingStyle.stroke
        ..color = line,
    );
    c.drawLine(
      Offset(box.left, box.center.dy),
      Offset(box.right, box.center.dy),
      Paint()..color = line,
    );
    final path = Path();
    for (var i = 0; i <= 128; i++) {
      final x = i / 128;
      final p = Offset(
        box.left + 8 + x * (box.width - 16),
        box.center.dy - cycleAt(index, x) * box.height * 0.42,
      );
      i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
    }
    c.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(WavetablePainter o) => true;
}

/// A DX7 operator's envelope: four rates and four levels, drawn as its shape.
class Dx7EnvPainter extends CustomPainter {
  Dx7EnvPainter(
    this.rates,
    this.levels, {
    required this.color,
    required this.line,
  });
  final List<int> rates;
  final List<int> levels;
  final Color color;
  final Color line;
  @override
  void paint(Canvas c, Size s) {
    c.drawLine(
      Offset(0, s.height - 1),
      Offset(s.width, s.height - 1),
      Paint()..color = line,
    );
    // Segment widths shrink as rates rise; a held sustain sits between segment 3 and 4.
    final w = [for (final r in rates) 0.15 + (99 - r) / 99 * 0.85];
    const hold = 0.8;
    final total = w.reduce((a, b) => a + b) + hold;
    final pts = <Offset>[Offset(0, s.height - levels[3] / 99 * s.height)];
    var x = 0.0;
    for (var k = 0; k < 4; k++) {
      x += w[k] / total * s.width;
      pts.add(Offset(x, s.height - levels[k] / 99 * (s.height - 4) - 2));
      if (k == 2) {
        x += hold / total * s.width;
        pts.add(Offset(x, pts.last.dy));
      }
    }
    final path = Path()..moveTo(pts.first.dx, s.height);
    for (final p in pts) {
      path.lineTo(p.dx, p.dy);
    }
    path.lineTo(pts.last.dx, s.height);
    c.drawPath(path, Paint()..color = color.withValues(alpha: 0.15));
    final stroke = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (final p in pts.skip(1)) {
      stroke.lineTo(p.dx, p.dy);
    }
    c.drawPath(
      stroke,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(Dx7EnvPainter o) => true;
}
