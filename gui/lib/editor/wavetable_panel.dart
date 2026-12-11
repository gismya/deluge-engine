import 'dart:math' as math;

import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:deluge_engine_gui/editor/waveform.dart';
import 'package:deluge_engine_gui/model/editor_model.dart';
import 'package:deluge_engine_gui/model/samples.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

/// The cycles drawing's height in the wavetable panel.
const double kWavetableHeight = 168;

/// The most cycles the perspective drawing draws; a longer table shows
/// every n-th, and always the lit one.
const int _kCyclesDrawn = 24;

/// The wave index Setting of oscillator [osc] (spec-v2 §13.4).
String waveIndexName(int osc) =>
    'defaultParams.osc${osc == 1 ? 'A' : 'B'}WavetablePosition';

/// How many cycles of [cycleFrames] [w] holds, or 0 when it isn't a
/// wavetable.
int cyclesOf(pb.Waveform? w) {
  if (w == null || w.cycleFrames == 0) return 0;
  return w.frames.toInt() ~/ w.cycleFrames;
}

/// The cycle a wave index at [fraction] of its range plays, 0-based, in a
/// table of [cycles]: the firmware scales the index over the cycles'
/// transitions (`WaveTable::render`).
int cycleAt(double fraction, int cycles) =>
    cycles <= 1 ? 0 : (fraction.clamp(0.0, 1.0) * (cycles - 1)).round();

/// A wavetable's file line: `64 cycles of 2048 samples  ·  262 KB`.
String wavetableFacts(pb.Waveform? w, int? size) {
  final n = cyclesOf(w);
  if (w != null && n == 0) return sampleFacts(w, size);
  return [
    if (w != null) '$n cycles of ${w.cycleFrames} samples',
    if (size != null) sampleSize(size),
  ].join('  ·  ');
}

/// Oscillator [osc]'s wave index as a fraction of its range, 0..1.
double waveIndexFraction(EditorModel e, int osc) {
  final s = settingNamed(waveIndexName(osc));
  final v = e.value(waveIndexName(osc));
  if (s == null || v == null) return 0;
  return fractionOf(s, v.number.toInt());
}

/// A Wavetable oscillator's file and cycles, under its Type (spec-v2
/// §13.4): the file with **Choose…**, the table drawn as its cycles with
/// the wave index's cycle lit and drawn large beside them, and "cycle 24 of
/// 64". The wave index stays an ordinary row below (with its cables). A
/// multi-wavetable is read-only (E54).
class WavetablePanel extends StatelessWidget {
  const WavetablePanel({super.key, required this.editor, required this.osc});

  final EditorModel editor;

  /// The oscillator, 1 or 2.
  final int osc;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: editor.samples,
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) {
    final t = AppTokens.of(context);
    final e = editor;
    final s = e.samples;
    final path = e.value('osc$osc.fileName')?.text ?? '';
    final ranges = e.value('osc$osc.sampleRanges')?.number.toInt() ?? 0;
    final Widget body;
    if (ranges > 1) {
      body = Row(
        key: ValueKey('wavetable-multi-$osc'),
        children: [
          Icon(Icons.lock_outline_rounded, size: 20, color: t.text3),
          const SizedBox(width: 10),
          Flexible(
            child: Text(
              'Multi-wavetable, $ranges ranges: edit on the Deluge',
              style: t.bodyM.copyWith(color: t.text3),
            ),
          ),
        ],
      );
    } else {
      final wave = path.isEmpty ? null : s.waveform(path);
      final cycles = cyclesOf(wave);
      final lit = cycleAt(waveIndexFraction(e, osc), cycles);
      final shown = settingNamed(waveIndexName(osc));
      final index = e.value(waveIndexName(osc));
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _fileRow(context, path, wave),
          if (path.isNotEmpty) ...[
            const SizedBox(height: 10),
            SizedBox(
              height: kWavetableHeight,
              child: WavetableView(
                key: ValueKey('wavetable-view-$osc'),
                samples: s,
                path: path,
                fraction: waveIndexFraction(e, osc),
              ),
            ),
            if (cycles > 0) ...[
              const SizedBox(height: 6),
              Text(
                'Wave index '
                '${shown == null || index == null ? 0 : shownNumber(shown, index.number.toInt())}'
                ': cycle ${lit + 1} of $cycles. Set it below; a cable can '
                'move it.',
                key: ValueKey('wavetable-caption-$osc'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: t.cap,
              ),
            ],
          ],
        ],
      );
    }
    return Container(
      key: ValueKey('wavetable-panel-$osc'),
      margin: const EdgeInsets.only(top: 4, bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: t.bg1,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: t.line),
      ),
      child: body,
    );
  }

  Widget _fileRow(BuildContext context, String path, pb.Waveform? wave) {
    final t = AppTokens.of(context);
    final s = editor.samples;
    final samples = editor.backend.capabilities.contains('samples');
    final error = path.isEmpty ? null : s.waveformError(path);
    final facts = path.isEmpty
        ? 'Choose a wavetable from the card'
        : error != null
        ? 'No waveform: $error'
        : wavetableFacts(wave, s.sizeOf(path));
    return Row(
      children: [
        Icon(Icons.view_in_ar_outlined, size: 22, color: t.text3),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                path.isEmpty ? 'No wavetable yet' : path,
                key: ValueKey('wavetable-path-$osc'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.bodyM,
              ),
              Text(
                facts,
                key: ValueKey('wavetable-facts-$osc'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.cap,
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        AppButton(
          'Choose…',
          key: ValueKey('wavetable-choose-$osc'),
          icon: Icons.folder_outlined,
          tooltip: 'Choose a wavetable from the card',
          onTap: samples
              ? () => s.openBrowser(mode: BrowserMode.wavetable, osc: osc)
              : null,
        ),
      ],
    );
  }
}

/// Wavetable [path] drawn as its cycles in perspective, cycle [fraction]'s
/// lit, and that cycle large beside them. The large cycle asks for a
/// one-cycle `GetWaveform` range; the whole file's peaks stand in until it
/// comes. A file that isn't a wavetable says so.
class WavetableView extends StatelessWidget {
  const WavetableView({
    super.key,
    required this.samples,
    required this.path,
    required this.fraction,
  });

  final SamplesModel samples;
  final String path;
  final double fraction;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final whole = samples.waveform(path);
    final box = BoxDecoration(
      color: t.bg0,
      borderRadius: BorderRadius.circular(6),
      border: Border.all(color: t.line),
    );
    final cycles = cyclesOf(whole);
    if (whole == null || cycles == 0) {
      final error = samples.waveformError(path);
      return Container(
        alignment: Alignment.center,
        decoration: box,
        child: Text(
          error != null
              ? 'No waveform: $error'
              : whole == null
              ? 'Reading the wavetable…'
              : 'Not a wavetable: no whole cycles to draw',
          style: t.small,
        ),
      );
    }
    final cf = whole.cycleFrames;
    final lit = cycleAt(fraction, cycles);
    final one =
        samples.waveform(path, start: lit * cf, end: (lit + 1) * cf) ?? whole;
    return Container(
      decoration: box,
      clipBehavior: Clip.antiAlias,
      padding: const EdgeInsets.all(8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            flex: 3,
            child: CustomPaint(
              key: const ValueKey('wavetable-cycles'),
              painter: WavetableCyclesPainter(
                wave: whole,
                lit: lit,
                color: t.text3.withValues(alpha: 0.7),
                litColor: t.accent,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            flex: 2,
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: t.line),
              ),
              child: CustomPaint(
                key: const ValueKey('wavetable-cycle'),
                painter: CyclePainter(
                  wave: one,
                  from: lit * cf,
                  to: (lit + 1) * cf,
                  color: t.accent,
                  centreLine: t.line,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The mid point of each of [w]'s peaks over frames [from] to [to], one
/// value per peak: a cycle's shape from min/max pairs.
List<double> cycleShape(pb.Waveform w, int from, int to) {
  final n = w.peaks.length;
  final peaksFrom = w.startFrame.toInt();
  final span = w.endFrame.toInt() - peaksFrom;
  if (n == 0 || span <= 0 || to <= from) return const [];
  final perPeak = span / n;
  final i0 = ((from - peaksFrom) / perPeak).floor().clamp(0, n - 1);
  final i1 = ((to - peaksFrom) / perPeak).ceil().clamp(i0 + 1, n);
  return [for (var i = i0; i < i1; i++) (w.peaks[i].min + w.peaks[i].max) / 2];
}

/// A wavetable's cycles, back to front, each shifted up and right with
/// its place in the table; the lit cycle in the accent.
class WavetableCyclesPainter extends CustomPainter {
  WavetableCyclesPainter({
    required this.wave,
    required this.lit,
    required this.color,
    required this.litColor,
  });

  final pb.Waveform wave;
  final int lit;
  final Color color;
  final Color litColor;

  @override
  void paint(Canvas canvas, Size size) {
    final cf = wave.cycleFrames;
    final n = cf == 0 ? 0 : wave.frames.toInt() ~/ cf;
    if (n == 0) return;
    final every = math.max(1, (n / _kCyclesDrawn).ceil());
    final drawn = <int>{
      for (var c = 0; c < n; c += every) c,
      n - 1,
      lit,
    }.toList()..sort();
    final w = size.width * 0.62;
    final amp = size.height * 0.22;
    final dx = size.width - w;
    final dy = size.height - 2 * amp - 4;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round;
    // Back (the last cycle) to front (the first).
    for (final c in drawn.reversed) {
      final depth = n == 1 ? 0.0 : c / (n - 1);
      final shape = cycleShape(wave, c * cf, (c + 1) * cf);
      if (shape.length < 2) continue;
      final x0 = depth * dx;
      final mid = size.height - amp - 2 - depth * dy;
      final path = Path();
      for (var i = 0; i < shape.length; i++) {
        final x = x0 + i / (shape.length - 1) * w;
        final y = mid - shape[i].clamp(-1.0, 1.0) * amp;
        i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
      }
      final on = c == lit;
      paint
        ..color = on ? litColor : color
        ..strokeWidth = on ? 2.5 : 0.8;
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(WavetableCyclesPainter old) =>
      old.wave != wave ||
      old.lit != lit ||
      old.color != color ||
      old.litColor != litColor;
}

/// One cycle, frames [from] to [to] of [wave], drawn as a line.
class CyclePainter extends CustomPainter {
  CyclePainter({
    required this.wave,
    required this.from,
    required this.to,
    required this.color,
    this.centreLine,
  });

  final pb.Waveform wave;
  final int from;
  final int to;
  final Color color;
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
    final shape = cycleShape(wave, from, to);
    if (shape.length < 2) return;
    final pad = 6.0;
    final w = size.width - 2 * pad;
    final amp = mid - pad;
    final path = Path();
    for (var i = 0; i < shape.length; i++) {
      final x = pad + i / (shape.length - 1) * w;
      final y = mid - shape[i].clamp(-1.0, 1.0) * amp;
      i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
    }
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeJoin = StrokeJoin.round
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(CyclePainter old) =>
      old.wave != wave ||
      old.from != from ||
      old.to != to ||
      old.color != color;
}
