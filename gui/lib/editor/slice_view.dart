import 'dart:async';

import 'package:deluge_engine_gui/editor/waveform.dart';
import 'package:deluge_engine_gui/model/editor_model.dart';
import 'package:deluge_engine_gui/model/samples.dart';
import 'package:deluge_engine_gui/model/slicer.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

/// The slice view (spec-v2 §13.6, G35), in the editing area as the sample
/// browser is: Equal slices or Manual points on the file's waveform,
/// numbered markers, a slice heard before slicing, and Slice into N. On a
/// Kit with more than one drum it explains the one-drum rule instead.
class SliceView extends StatelessWidget {
  const SliceView({super.key, required this.editor});

  final EditorModel editor;

  @override
  Widget build(BuildContext context) {
    final e = editor;
    final s = e.slicer;
    final path = s.path;
    if (path == null) return const SizedBox.shrink();
    if (e.drumCount != 1) return _Refused(editor: e, path: path);
    final t = AppTokens.of(context);
    final wave = e.samples.waveform(path);
    final frames = s.frames;
    final rate = s.sampleRate;
    final n = s.sliceCount;
    final waveHeight = MediaQuery.sizeOf(context).height < 800 ? 130.0 : 190.0;
    final header = _Header(
      icon: Icons.content_cut_rounded,
      title: 'Slice ${sampleFileName(path)}',
      sub: frames == null
          ? (e.samples.waveformError(path) ?? 'Reading the file…')
          : '${sampleLength(frames, rate)}  ·  becomes ${_becomes(n)}',
      actions: [
        AppButton(
          'Cancel',
          key: const ValueKey('slice-cancel'),
          kind: BtnKind.ghost,
          onTap: s.close,
        ),
        AppButton(
          'Slice into $n',
          key: const ValueKey('slice-go'),
          icon: Icons.content_cut_rounded,
          kind: BtnKind.primary,
          onTap: s.canSlice ? () => unawaited(s.slice()) : null,
        ),
      ],
    );
    final mode = Row(
      children: [
        SegmentedControl<bool>(
          key: const ValueKey('slice-mode'),
          items: const {false: 'Equal slices', true: 'Manual points'},
          value: s.manual,
          onChanged: s.setManual,
        ),
      ],
    );
    return ListView(
      key: const ValueKey('slice-view'),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
      children: [
        header,
        const SizedBox(height: 12),
        mode,
        const SizedBox(height: 12),
        if (frames == null || wave == null)
          Container(
            height: waveHeight,
            alignment: Alignment.center,
            decoration: _waveBox(t, manual: false),
            child: Text(
              e.samples.waveformError(path) ?? 'Reading the waveform…',
              style: t.small,
            ),
          )
        else ...[
          _SliceWave(editor: e, wave: wave, frames: frames, height: waveHeight),
          const SizedBox(height: 4),
          Text(
            s.manual
                ? 'Each point starts a slice, which ends at the next point. '
                      "A point's transpose shifts its drum."
                : '$n slices of ${sampleLength(frames ~/ n, rate)}. Slices '
                      'under 2 s play Once; longer ones take the default '
                      'slice mode.',
            key: const ValueKey('slice-rule'),
            maxLines: 2,
            style: t.cap,
          ),
          const SizedBox(height: 8),
          _HearBar(editor: e, frames: frames),
          const SizedBox(height: 12),
          if (s.manual) _Points(editor: e, rate: rate) else _Count(slicer: s),
        ],
        const SizedBox(height: 12),
        Text(
          "Slicing replaces this Kit's drum with one drum per slice. One "
          'undo puts it back. Then the pads below play each slice.',
          maxLines: 3,
          style: t.cap,
        ),
        const SizedBox(height: 16),
      ],
    );
  }
}

/// What Slice into [n] makes: "16 drums, C1 to D#2". Drums past MIDI's
/// last note (127, G8 as the Deluge names it; the 92nd drum) can't be
/// played from MIDI: it says how many.
String _becomes(int n) {
  if (n == 1) return '1 drum, ${drumNoteName(0)}';
  const playable = 128 - kFirstDrumNote;
  final last = n > playable ? playable - 1 : n - 1;
  return '$n drums, ${drumNoteName(0)} to ${drumNoteName(last)}'
      '${n > playable ? ', ${n - playable} past MIDI\'s last note' : ''}';
}

BoxDecoration _waveBox(AppTokens t, {required bool manual}) => BoxDecoration(
  color: t.bg0,
  borderRadius: BorderRadius.circular(8),
  border: Border.all(color: manual ? t.accentLine : t.line),
);

/// The view's title row: an icon, the title and a line under it, and the
/// actions at the end.
class _Header extends StatelessWidget {
  const _Header({
    required this.icon,
    required this.title,
    this.sub,
    required this.actions,
  });

  final IconData icon;
  final String title;
  final String? sub;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return Row(
      children: [
        Icon(icon, size: 24, color: t.text3),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                key: const ValueKey('slice-title'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.title.copyWith(fontSize: 20),
              ),
              if (sub != null)
                Text(
                  sub!,
                  key: const ValueKey('slice-sub'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.cap,
                ),
            ],
          ),
        ),
        for (final a in actions) ...[const SizedBox(width: 8), a],
      ],
    );
  }
}

/// Slice… on a Kit with more than one drum: why it can't slice.
class _Refused extends StatelessWidget {
  const _Refused({required this.editor, required this.path});

  final EditorModel editor;
  final String path;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return ListView(
      key: const ValueKey('slice-refused'),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
      children: [
        _Header(
          icon: Icons.content_cut_rounded,
          title: 'Slice ${sampleFileName(path)}',
          actions: [
            AppButton(
              'Back',
              key: const ValueKey('slice-back'),
              kind: BtnKind.primary,
              onTap: editor.slicer.close,
            ),
          ],
        ),
        const SizedBox(height: 20),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: t.bg1,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: t.warn.withValues(alpha: 0.5)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.info_outline_rounded, color: t.warn, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Slicing needs a Kit with one drum',
                      maxLines: 2,
                      style: t.title,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                "The slicer turns a Kit's only drum into one drum per slice, "
                "as the Deluge's does. This Kit has ${editor.drumCount} "
                'drums.',
                key: const ValueKey('slice-refused-why'),
                style: t.body.copyWith(color: t.text2),
              ),
              const SizedBox(height: 4),
              Text(
                'Remove the other drums first, or open a Kit with one drum.',
                style: t.body.copyWith(color: t.text2),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The file's waveform with a numbered marker at each slice's start, the
/// slice playing lit with a playhead (or the selected point lit). A tap
/// plays the slice under it (equal slices) or adds a point (manual).
class _SliceWave extends StatelessWidget {
  const _SliceWave({
    required this.editor,
    required this.wave,
    required this.frames,
    required this.height,
  });

  final EditorModel editor;
  final pb.Waveform wave;
  final int frames;
  final double height;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final s = editor.slicer;
    final starts = s.startsOf(frames);
    final playing = s.playing;
    final lit = playing ?? (s.manual ? s.selectedPoint : null);
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth;
        return GestureDetector(
          key: const ValueKey('slice-wave'),
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) {
            final x = d.localPosition.dx.clamp(0, width);
            final frame = (x / width * frames).floor().clamp(0, frames - 1);
            if (s.manual) {
              final why = s.addPointAt(frame);
              if (why != null) editor.onStatus?.call(why);
            } else {
              s.audition(s.sliceAt(frame, frames));
            }
          },
          child: Container(
            height: height,
            decoration: _waveBox(t, manual: s.manual),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              children: [
                Positioned.fill(
                  child: CustomPaint(
                    painter: WaveformPainter(
                      wave: wave,
                      from: 0,
                      to: frames,
                      color: t.accent,
                      centreLine: t.line,
                    ),
                  ),
                ),
                Positioned.fill(
                  child: _PlayheadPainterBox(
                    key: ValueKey('slice-playhead-${s.plays}'),
                    starts: starts,
                    frames: frames,
                    lit: lit,
                    playing: playing,
                    ms: playing == null
                        ? 0
                        : (() {
                            final (a, b) = s.rangeOf(playing, frames);
                            return ((b - a) * 1000 / s.sampleRate).round();
                          })(),
                    manual: s.manual,
                    selected: s.selectedPoint,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// The markers, the lit slice and the playhead, which runs across the
/// playing slice for its length.
class _PlayheadPainterBox extends StatelessWidget {
  const _PlayheadPainterBox({
    super.key,
    required this.starts,
    required this.frames,
    required this.lit,
    required this.playing,
    required this.ms,
    required this.manual,
    required this.selected,
  });

  final List<int> starts;
  final int frames;
  final int? lit;
  final int? playing;
  final int ms;
  final bool manual;
  final int? selected;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    Widget paint(double at) => CustomPaint(
      painter: _SlicePainter(
        starts: starts,
        frames: frames,
        lit: lit,
        playhead: playing == null ? null : at,
        manual: manual,
        selected: selected,
        line: t.text2.withValues(alpha: 0.8),
        flag: t.text3,
        selectedColor: t.warn,
        litColor: t.accentSoft,
        playheadColor: t.ok,
        flagText: t.bg0,
      ),
    );
    if (playing == null || ms <= 0) return paint(0);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: ms),
      builder: (context, at, _) => paint(at),
    );
  }
}

class _SlicePainter extends CustomPainter {
  _SlicePainter({
    required this.starts,
    required this.frames,
    required this.lit,
    required this.playhead,
    required this.manual,
    required this.selected,
    required this.line,
    required this.flag,
    required this.selectedColor,
    required this.litColor,
    required this.playheadColor,
    required this.flagText,
  });

  final List<int> starts;
  final int frames;
  final int? lit;

  /// How far through the playing slice the playhead is, 0 to 1.
  final double? playhead;
  final bool manual;
  final int? selected;
  final Color line;
  final Color flag;
  final Color selectedColor;
  final Color litColor;
  final Color playheadColor;
  final Color flagText;

  @override
  void paint(Canvas canvas, Size size) {
    final n = starts.length;
    double xOf(int f) => f / frames * size.width;
    double endOf(int i) => xOf(i + 1 < n ? starts[i + 1] : frames);
    final l = lit;
    if (l != null && l < n) {
      canvas.drawRect(
        Rect.fromLTRB(xOf(starts[l]), 0, endOf(l), size.height),
        Paint()..color = litColor,
      );
      final p = playhead;
      if (p != null) {
        final x = xOf(starts[l]) + (endOf(l) - xOf(starts[l])) * p;
        canvas.drawRect(
          Rect.fromLTWH(x - 1, 0, 2, size.height),
          Paint()..color = playheadColor,
        );
      }
    }
    // Numbers on every marker while they fit; every other one up to 64.
    final every = n <= 16 ? 1 : (n <= 64 ? 2 : 0);
    for (var i = 0; i < n; i++) {
      final x = xOf(starts[i]);
      final on = manual && i == selected;
      final c = on ? selectedColor : line;
      canvas.drawRect(
        Rect.fromLTWH(x, 0, on ? 2 : 1.5, size.height),
        Paint()..color = c,
      );
      if (every == 0 || i % every != 0) continue;
      final tp = TextPainter(
        text: TextSpan(
          text: '${i + 1}',
          style: TextStyle(
            fontFamily: 'Inter',
            fontSize: 10,
            height: 1,
            fontWeight: FontWeight.w700,
            color: flagText,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final w = tp.width + 6;
      final r = RRect.fromRectAndRadius(
        Rect.fromLTWH(x, 2, w, 14),
        const Radius.circular(3),
      );
      canvas.drawRRect(r, Paint()..color = on ? selectedColor : flag);
      tp.paint(canvas, Offset(x + 3, 2 + (14 - tp.height) / 2));
    }
  }

  @override
  bool shouldRepaint(_SlicePainter old) =>
      old.starts != starts ||
      old.lit != lit ||
      old.playhead != playhead ||
      old.selected != selected ||
      old.manual != manual;
}

/// Hearing a slice before slicing: previous, Play slice N, next, and what
/// is playing.
class _HearBar extends StatelessWidget {
  const _HearBar({required this.editor, required this.frames});

  final EditorModel editor;
  final int frames;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final s = editor.slicer;
    final n = s.sliceCount;
    final playing = s.playing;
    final cur = s.current;
    final rate = s.sampleRate;
    String what;
    if (playing != null) {
      final (a, b) = s.rangeOf(playing, frames);
      what =
          'Playing slice ${playing + 1} of $n  ·  '
          '${_seconds(a, rate)} to ${_seconds(b, rate)}';
    } else {
      what = s.manual
          ? 'Hear a slice before slicing: ▶ on a point, or the buttons here'
          : 'Hear a slice before slicing: tap it on the waveform, or the '
                'buttons here';
    }
    return Container(
      key: const ValueKey('slice-hear'),
      padding: const EdgeInsets.fromLTRB(4, 0, 12, 0),
      decoration: BoxDecoration(
        color: t.bg1,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: playing != null ? t.ok.withValues(alpha: 0.5) : t.line,
        ),
      ),
      child: Row(
        children: [
          AppIconButton(
            Icons.skip_previous_rounded,
            key: const ValueKey('slice-prev'),
            tooltip: 'Play the slice before',
            onTap: cur > 0 ? () => s.audition(cur - 1) : null,
          ),
          AppButton(
            'Play slice ${cur + 1}',
            key: const ValueKey('slice-play'),
            icon: Icons.play_arrow_rounded,
            kind: BtnKind.ghost,
            onTap: () => s.audition(cur),
          ),
          AppIconButton(
            Icons.skip_next_rounded,
            key: const ValueKey('slice-next'),
            tooltip: 'Play the next slice',
            onTap: cur < n - 1 ? () => s.audition(cur + 1) : null,
          ),
          const SizedBox(width: 8),
          Icon(
            playing != null
                ? Icons.volume_up_rounded
                : Icons.volume_off_outlined,
            size: 18,
            color: playing != null ? t.ok : t.text3,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              what,
              key: const ValueKey('slice-playing'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.small.copyWith(
                color: playing != null ? t.text : t.text2,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A position as the hear bar says it, in seconds: `1.25 s`.
String _seconds(int frame, int rate) =>
    '${(frame / rate).toStringAsFixed(2)} s';

/// Equal slices' count: − and + (2 to 256) and the usual counts.
class _Count extends StatelessWidget {
  const _Count({required this.slicer});

  final SlicerModel slicer;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final s = slicer;
    return Wrap(
      spacing: 12,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppIconButton(
              Icons.remove_rounded,
              key: const ValueKey('slice-fewer'),
              filled: true,
              tooltip: 'Fewer slices',
              onTap: s.count > kMinSlices
                  ? () => s.setCount(s.count - 1)
                  : null,
            ),
            SizedBox(
              width: 72,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${s.count}',
                    key: const ValueKey('slice-count'),
                    style: t.display,
                  ),
                  Text('slices', style: t.cap),
                ],
              ),
            ),
            AppIconButton(
              Icons.add_rounded,
              key: const ValueKey('slice-more'),
              filled: true,
              tooltip: 'More slices',
              onTap: s.count < s.maxCount
                  ? () => s.setCount(s.count + 1)
                  : null,
            ),
          ],
        ),
        SegmentedControl<int>(
          key: const ValueKey('slice-counts'),
          items: {for (final c in kSliceCounts) c: '$c'},
          value: s.count,
          onChanged: s.setCount,
        ),
      ],
    );
  }
}

/// Manual points: a row each with its start, its note, ▶, its transpose
/// (− and +) and delete.
class _Points extends StatelessWidget {
  const _Points({required this.editor, required this.rate});

  final EditorModel editor;
  final int rate;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final s = editor.slicer;
    final points = s.points;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            SectionLabel(
              '${points.length} ${points.length == 1 ? 'point' : 'points'}'
              '  ·  at most $kMaxSlicePoints',
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Tap the waveform to add a point',
                textAlign: TextAlign.end,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.cap,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        for (var i = 0; i < points.length; i++)
          _PointRow(editor: editor, index: i, rate: rate),
      ],
    );
  }
}

class _PointRow extends StatelessWidget {
  const _PointRow({
    required this.editor,
    required this.index,
    required this.rate,
  });

  final EditorModel editor;
  final int index;
  final int rate;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final s = editor.slicer;
    final i = index;
    final p = s.points[i];
    final on = i == s.selectedPoint;
    final playing = s.playing == i;
    final tr = p.transpose;
    return HoverBox(
      key: ValueKey('slice-point-$i'),
      onTap: () => s.selectPoint(i),
      builder: (_, hovered) => Container(
        height: 52,
        margin: const EdgeInsets.only(bottom: 2),
        padding: const EdgeInsets.only(left: 12, right: 4),
        decoration: BoxDecoration(
          color: on ? t.accentSoft : (hovered ? t.bg2 : Colors.transparent),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: on ? t.accentLine : Colors.transparent),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 32,
              child: Text(
                '${i + 1}',
                style: t.numSmall.copyWith(color: on ? t.text : t.text3),
              ),
            ),
            SizedBox(
              width: 96,
              child: Text(
                samplePosition(p.start, rate),
                key: ValueKey('slice-point-start-$i'),
                maxLines: 1,
                style: t.num,
              ),
            ),
            Expanded(
              child: Text(
                drumNoteName(i),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.cap,
              ),
            ),
            AppIconButton(
              playing ? Icons.volume_up_rounded : Icons.play_arrow_rounded,
              key: ValueKey('slice-point-play-$i'),
              tooltip: 'Play this slice',
              color: playing ? t.ok : null,
              onTap: () => s.audition(i),
            ),
            const SizedBox(width: 8),
            Text('Transpose', style: t.cap),
            const SizedBox(width: 6),
            AppIconButton(
              Icons.remove_rounded,
              key: ValueKey('slice-point-down-$i'),
              tooltip: 'Down a semitone',
              onTap: tr > -kMaxSliceTranspose
                  ? () => s.transposePoint(i, -1)
                  : null,
            ),
            SizedBox(
              width: 40,
              child: Text(
                tr == 0 ? '0' : (tr > 0 ? '+$tr' : '−${-tr}'),
                key: ValueKey('slice-point-transpose-$i'),
                textAlign: TextAlign.center,
                style: t.num.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
            AppIconButton(
              Icons.add_rounded,
              key: ValueKey('slice-point-up-$i'),
              tooltip: 'Up a semitone',
              onTap: tr < kMaxSliceTranspose
                  ? () => s.transposePoint(i, 1)
                  : null,
            ),
            AppIconButton(
              Icons.delete_outline_rounded,
              key: ValueKey('slice-point-remove-$i'),
              tooltip: 'Remove this point',
              onTap: s.points.length > 1 ? () => s.removePoint(i) : null,
            ),
          ],
        ),
      ),
    );
  }
}
