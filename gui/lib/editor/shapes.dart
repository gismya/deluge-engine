import 'dart:math' as math;

import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:deluge_engine_gui/editor/modules.dart';
import 'package:deluge_engine_gui/model/editor_model.dart';
import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';

/// The detail pane's drawn shapes (spec-v2 §11.3, B's): an envelope module
/// draws its envelope, an LFO module its wave and rate, the Filters module
/// the two filters' response. They are pictures of the knobs' values, not
/// of the sound: the x axes have no time or Hz scale.

/// The shape above [module]'s rows, or null for a module without one.
Widget? moduleShape(EditorModel e, EditorModule module) {
  final env = RegExp(r'^Envelope (\d)$').firstMatch(module.key);
  if (env != null) {
    String p(String stage) => 'defaultParams.envelope${env.group(1)}.$stage';
    return _ShapeBox(
      child: EnvelopeShape(
        key: const ValueKey('shape-envelope'),
        attack: _fraction(e, p('attack')),
        decay: _fraction(e, p('decay')),
        sustain: _fraction(e, p('sustain')),
        release: _fraction(e, p('release')),
      ),
    );
  }
  final lfo = RegExp(r'^LFO (\d)$').firstMatch(module.key);
  if (lfo != null) {
    final n = lfo.group(1);
    final type = e.value('lfo$n.type')?.text ?? 'sine';
    final sync = lfoSyncLevel(e.value('lfo$n.sync')?.text ?? '');
    return _ShapeBox(
      caption: _lfoCaption(e, n!, synced: sync > 0),
      child: LfoShape(
        key: const ValueKey('shape-lfo'),
        type: type,
        cycles: sync > 0
            ? lfoSyncCycles(sync)
            : lfoCycles(_fraction(e, 'defaultParams.lfo${n}Rate')),
      ),
    );
  }
  if (module.key == 'Filters') {
    FilterState filter(String f) => FilterState(
      mode: e.value('${f}Mode')?.text ?? 'Off',
      cutoff: _fraction(e, 'defaultParams.${f}Frequency'),
      resonance: _fraction(e, 'defaultParams.${f}Resonance'),
    );
    return _ShapeBox(
      child: FilterShape(
        key: const ValueKey('shape-filter'),
        lpf: filter('lpf'),
        hpf: filter('hpf'),
        route: e.value('filterRoute')?.text ?? 'H2L',
      ),
    );
  }
  return null;
}

/// Where Setting [name]'s value sits in its range, 0..1 (0 when unknown).
double _fraction(EditorModel e, String name) {
  final s = settingNamed(name);
  final v = e.value(name);
  if (s == null || v == null || !v.hasNumber()) return 0;
  return fractionOf(s, v.number.toInt());
}

/// "Sine  ·  Rate 25", or "Sine  ·  synced to 16th" when [synced] (a
/// synced LFO doesn't use its rate).
String _lfoCaption(EditorModel e, String n, {required bool synced}) {
  String shown(String name) {
    final s = settingNamed(name);
    return s == null ? '—' : formatValue(s, e.value(name), e.optionsFor(name));
  }

  return [
    shown('lfo$n.type'),
    synced
        ? 'synced to ${shown('lfo$n.sync')}'
        : 'Rate ${shown('defaultParams.lfo${n}Rate')}',
  ].join('  ·  ');
}

/// The shape's panel: the drawing, 96 dp high, and an optional caption.
class _ShapeBox extends StatelessWidget {
  const _ShapeBox({required this.child, this.caption});

  final Widget child;
  final String? caption;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          decoration: BoxDecoration(
            color: t.bg1,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: t.line),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(height: 96, child: child),
              if (caption != null) ...[
                const SizedBox(height: 6),
                Text(
                  caption!,
                  key: const ValueKey('shape-caption'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.small,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// An envelope's corners, x and y in 0..1 (y up): the start, the attack's
/// peak, the decay's end, the release's start and its end. Each stage's
/// width grows with its knob; the sustain fills what's left.
List<Offset> envelopePoints({
  required double attack,
  required double decay,
  required double sustain,
  required double release,
}) {
  const stage = 0.3;
  const hold = 0.1;
  final a = attack * stage;
  final d = a + decay * stage;
  final r = math.max(d + hold, 1 - release * stage);
  return [
    Offset.zero,
    Offset(a, 1),
    Offset(d, sustain),
    Offset(r, sustain),
    Offset(r + release * stage, 0),
  ];
}

/// An envelope module's drawing (the fractions of its four knobs).
class EnvelopeShape extends StatelessWidget {
  const EnvelopeShape({
    super.key,
    required this.attack,
    required this.decay,
    required this.sustain,
    required this.release,
  });

  final double attack;
  final double decay;
  final double sustain;
  final double release;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return CustomPaint(
      size: Size.infinite,
      painter: _LinePainter(
        points: envelopePoints(
          attack: attack,
          decay: decay,
          sustain: sustain,
          release: release,
        ),
        color: t.accent,
        grid: t.line,
      ),
    );
  }
}

/// How many cycles the LFO drawing shows at rate fraction [rate].
double lfoCycles(double rate) => 1 + 5 * rate.clamp(0.0, 1.0);

/// A sync value's level (`<type>:<level>`, as the file stores `syncType`
/// and `syncLevel`): 1 (4 bars) to 9 (64th); 0, or anything unreadable,
/// is off.
int lfoSyncLevel(String sync) {
  final colon = sync.indexOf(':');
  if (colon < 0) return 0;
  final level = int.tryParse(sync.substring(colon + 1)) ?? 0;
  return level < 0 ? 0 : level;
}

/// How many cycles the LFO drawing shows synced at [level]: the same
/// range as the rate's, more for a shorter note.
double lfoSyncCycles(int level) => lfoCycles((level.clamp(1, 9) - 1) / 8);

/// An LFO of [type] (the file's `sine`, `triangle`, …) at [phase] cycles,
/// -1..1. The random shapes are a fixed pattern, so the drawing doesn't
/// change between frames.
double lfoSample(String type, double phase) {
  double frac(double x) => x - x.floorToDouble();
  final p = frac(phase);
  switch (type) {
    case 'triangle':
      return 4 * (frac(phase - 0.25) - 0.5).abs() - 1;
    case 'square':
      return p < 0.5 ? 1 : -1;
    case 'saw':
      return 2 * frac(phase + 0.5) - 1;
    case 'sah':
      return _random(phase.floor());
    case 'rwalk':
      final n = phase.floor();
      final a = _walk(n), b = _walk(n + 1);
      return a + (b - a) * p;
    case 'warbler':
      return 0.6 * math.sin(2 * math.pi * phase) +
          0.3 * math.sin(2 * math.pi * 2.7 * phase + 1) +
          0.1 * math.sin(2 * math.pi * 6.1 * phase + 2);
    default:
      return math.sin(2 * math.pi * phase);
  }
}

/// A fixed pseudo-random value in -1..1 for step [n].
double _random(int n) {
  var x = (n * 0x9E3779B1 + 0x7F4A7C15) & 0xFFFFFFFF;
  x = ((x ^ (x >> 15)) * 0x2C1B3C6D) & 0xFFFFFFFF;
  x = ((x ^ (x >> 12)) * 0x297A2D39) & 0xFFFFFFFF;
  x ^= x >> 15;
  return x / 0xFFFFFFFF * 2 - 1;
}

/// A random walk's value at step [n], from 0 at step 0.
double _walk(int n) {
  var v = 0.0;
  for (var k = 1; k <= n.abs(); k++) {
    v = (v + 0.6 * _random(k)).clamp(-1.0, 1.0);
  }
  return v;
}

/// An LFO module's drawing: [cycles] cycles of [type].
class LfoShape extends StatelessWidget {
  const LfoShape({super.key, required this.type, required this.cycles});

  final String type;
  final double cycles;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    const steps = 240;
    return CustomPaint(
      size: Size.infinite,
      painter: _LinePainter(
        points: [
          for (var i = 0; i <= steps; i++)
            Offset(i / steps, (lfoSample(type, cycles * i / steps) + 1) / 2),
        ],
        color: t.accent,
        grid: t.line,
        midline: true,
        fill: false,
      ),
    );
  }
}

/// One filter: its mode (the file's `24dB`, `SVF_Band`, `Off`, …) and its
/// frequency and resonance knobs as fractions.
class FilterState {
  const FilterState({
    required this.mode,
    required this.cutoff,
    required this.resonance,
  });

  final String mode;
  final double cutoff;
  final double resonance;

  bool get on => mode != 'Off' && mode.isNotEmpty;
}

typedef _Complex = (double re, double im);

_Complex _mul(_Complex a, _Complex b) =>
    (a.$1 * b.$1 - a.$2 * b.$2, a.$1 * b.$2 + a.$2 * b.$1);

_Complex _div(_Complex a, _Complex b) {
  final d = b.$1 * b.$1 + b.$2 * b.$2;
  return ((a.$1 * b.$1 + a.$2 * b.$2) / d, (a.$2 * b.$1 - a.$1 * b.$2) / d);
}

/// A two-pole section at w (the frequency over the cutoff) with [q]:
/// `top` over s² + s/q + 1 at s = jw.
_Complex _section(String kind, double w, double q) {
  final den = (1 - w * w, w / q);
  final _Complex top = switch (kind) {
    'hp' => (-w * w, 0),
    'bp' => (0, w / q),
    'notch' => (1 - w * w, 0),
    _ => (1, 0),
  };
  return _div(top, den);
}

/// [f]'s response at x [u] of the drawing (0..1, three decades), as a
/// textbook filter of its kind with the cutoff at x [FilterState.cutoff].
_Complex _response(FilterState f, double u, {required bool high}) {
  final w = math.pow(10, 3 * (u - f.cutoff)).toDouble();
  final q = 0.707 + 7 * f.resonance * f.resonance;
  return switch (f.mode) {
    'SVF_Band' => _section('bp', w, q),
    'SVF_Notch' => _section('notch', w, q),
    '12dB' => _section('lp', w, q),
    'HPLadder' => _section('hp', w, q),
    _ when high => _section('hp', w, q),
    // The 24 dB ladders (and Drive): four poles.
    _ => _mul(_section('lp', w, q), _section('lp', w, 0.54)),
  };
}

/// The two filters' gain in dB at x [u], in series ([route] `H2L`, `L2H`)
/// or summed (`PARA`). An Off filter passes all in series and adds nothing
/// in parallel; with both off, 0 dB.
double filterDb(
  double u, {
  required FilterState lpf,
  required FilterState hpf,
  required String route,
}) {
  final on = [
    if (lpf.on) _response(lpf, u, high: false),
    if (hpf.on) _response(hpf, u, high: true),
  ];
  if (on.isEmpty) return 0;
  final _Complex h = route == 'PARA'
      ? on.reduce((a, b) => (a.$1 + b.$1, a.$2 + b.$2))
      : on.reduce(_mul);
  final mag = math.sqrt(h.$1 * h.$1 + h.$2 * h.$2);
  return math.max(-120, 20 * math.log(math.max(mag, 1e-12)) / math.ln10);
}

/// The Filters module's drawing: the response from -36 to +18 dB.
class FilterShape extends StatelessWidget {
  const FilterShape({
    super.key,
    required this.lpf,
    required this.hpf,
    required this.route,
  });

  final FilterState lpf;
  final FilterState hpf;
  final String route;

  static const double _top = 18;
  static const double _bottom = -36;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    const steps = 200;
    double y(double db) => ((db - _bottom) / (_top - _bottom)).clamp(0.0, 1.0);
    return CustomPaint(
      size: Size.infinite,
      painter: _LinePainter(
        points: [
          for (var i = 0; i <= steps; i++)
            Offset(
              i / steps,
              y(filterDb(i / steps, lpf: lpf, hpf: hpf, route: route)),
            ),
        ],
        color: t.accent,
        grid: t.line,
        level: y(0),
      ),
    );
  }
}

/// A line through [points] (x and y in 0..1, y up), filled below unless
/// [fill] is false, over a faint line at the middle ([midline]) or at
/// [level].
class _LinePainter extends CustomPainter {
  _LinePainter({
    required this.points,
    required this.color,
    required this.grid,
    this.midline = false,
    this.fill = true,
    this.level,
  });

  final List<Offset> points;
  final Color color;
  final Color grid;
  final bool midline;
  final bool fill;
  final double? level;

  @override
  void paint(Canvas canvas, Size size) {
    const inset = 2.0;
    final h = size.height - 2 * inset;
    Offset at(Offset p) => Offset(p.dx * size.width, inset + h * (1 - p.dy));
    final guide = midline ? 0.5 : level;
    if (guide != null) {
      final gy = at(Offset(0, guide)).dy;
      canvas.drawLine(
        Offset(0, gy),
        Offset(size.width, gy),
        Paint()
          ..color = grid
          ..strokeWidth = 1,
      );
    }
    if (points.isEmpty) return;
    final line = Path()..moveTo(at(points.first).dx, at(points.first).dy);
    for (final p in points.skip(1)) {
      final o = at(p);
      line.lineTo(o.dx, o.dy);
    }
    if (fill) {
      final area = Path.from(line)
        ..lineTo(at(points.last).dx, size.height)
        ..lineTo(at(points.first).dx, size.height)
        ..close();
      canvas.drawPath(area, Paint()..color = color.withValues(alpha: 0.12));
    }
    canvas.drawPath(
      line,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_LinePainter old) =>
      !listEquals(old.points, points) ||
      old.color != color ||
      old.grid != grid ||
      old.midline != midline ||
      old.fill != fill ||
      old.level != level;
}
