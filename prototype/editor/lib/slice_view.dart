// PROTOTYPE — throwaway. The slice view (spec-v2 §13.6, G35): cut the one drum's sample into a
// drum per slice. Equal slices (the firmware's region mode, 2 to 256) or manual points (up to 64,
// each with a transpose), placed by a tap on the waveform. Slicing sends SliceSample; one undo
// puts the one drum back. After it, the play strip's pads audition each slice through its drum.

import 'package:material_ui/material_ui.dart';

import 'fake_audio.dart';
import 'kit_actions.dart';
import 'kit_model.dart';
import 'model.dart';
import 'sample_views.dart';
import 'ui.dart';

class SliceView extends StatelessWidget {
  const SliceView({super.key, required this.model});
  final EditorModel model;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    final m = model;
    final s = m.slicing!;
    final k = m.kit!;
    final f = s.file;
    if (k.drums.length != 1) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          PickerHeader(icon: Icons.content_cut_rounded, title: 'Slice ${f.name}', actions: [Btn('Back', kind: BtnKind.primary, onTap: m.closeSlicer)]),
          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(color: t.bg1, borderRadius: BorderRadius.circular(10), border: Border.all(color: t.warn.withValues(alpha: 0.5))),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [Icon(Icons.info_outline_rounded, color: t.warn, size: 20), const SizedBox(width: 10), Expanded(child: Text('Slicing needs a Kit with one drum', style: t.title))]),
              const SizedBox(height: 8),
              Text('The slicer turns a Kit\'s only drum into one drum per slice, as the Deluge\'s does. This Kit has ${k.drums.length} drums.', style: t.body.copyWith(color: t.text2)),
              const SizedBox(height: 4),
              Text('Remove the other drums first, or open a Kit with one drum.', style: t.body.copyWith(color: t.text2)),
            ]),
          ),
        ]),
      );
    }
    final starts = s.manual ? [for (final p in s.points) p.$1] : [for (var i = 0; i < s.count; i++) i / s.count];
    final n = starts.length;
    final per = f.seconds / n;
    final label = s.manual ? n <= 64 : n <= 32;
    final waveH = MediaQuery.sizeOf(context).height < 800 ? 130.0 : 190.0;
    final playing = s.auditioned != null && s.auditioned! < n ? s.auditioned : null;
    final waveform = LayoutBuilder(
      builder: (context, box) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (d) => m.auditionAt(d.localPosition.dx / box.maxWidth),
        child: Container(
          height: waveH,
          decoration: BoxDecoration(color: t.bg0, borderRadius: BorderRadius.circular(8), border: Border.all(color: s.manual ? t.accentLine : t.line)),
          clipBehavior: Clip.antiAlias,
          child: CustomPaint(
            size: Size(box.maxWidth, waveH),
            painter: WaveformPainter(f,
                color: t.accent,
                line: t.line,
                text: t.cap,
                slices: starts,
                sliceOn: s.auditioned ?? s.selPoint,
                marks: [
                  // The playhead in the slice being auditioned.
                  if (playing != null) WaveMark(starts[playing] + ((playing + 1 < n ? starts[playing + 1] : 1.0) - starts[playing]) * 0.4, t.ok, ''),
                  for (var i = 0; i < n; i++)
                    WaveMark(starts[i], s.manual && i == s.selPoint ? t.warn : t.text2.withValues(alpha: 0.8), label && (n <= 16 || i % 2 == 0) ? '${i + 1}' : '', on: s.manual && i == s.selPoint),
                ]),
          ),
        ),
      ),
    );
    // Hear a slice before slicing: Audition plays its range of the file (no transpose yet).
    final cur = playing ?? (s.manual ? (s.selPoint ?? 0) : 0);
    final hear = Container(
      padding: const EdgeInsets.fromLTRB(4, 0, 12, 0),
      decoration: BoxDecoration(color: t.bg1, borderRadius: BorderRadius.circular(10), border: Border.all(color: playing != null ? t.ok.withValues(alpha: 0.5) : t.line)),
      child: Row(children: [
        IconBtn(Icons.skip_previous_rounded, tooltip: 'Play the slice before', onTap: cur > 0 ? () => m.auditionSlice(cur - 1) : null),
        Btn('Play slice ${cur + 1}', icon: Icons.play_arrow_rounded, kind: BtnKind.ghost, onTap: () => m.auditionSlice(cur)),
        IconBtn(Icons.skip_next_rounded, tooltip: 'Play the next slice', onTap: cur < n - 1 ? () => m.auditionSlice(cur + 1) : null),
        const SizedBox(width: 8),
        Icon(playing != null ? Icons.volume_up_rounded : Icons.volume_off_outlined, size: 18, color: playing != null ? t.ok : t.text3),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            playing != null
                ? 'Playing slice ${playing + 1} of $n  ·  ${secs(starts[playing] * f.seconds)} to ${secs((playing + 1 < n ? starts[playing + 1] : 1.0) * f.seconds)}'
                : (s.manual ? 'Hear a slice before slicing: ▶ on a point, or the buttons here' : 'Hear a slice before slicing: tap it on the waveform, or the buttons here'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.small.copyWith(color: playing != null ? t.text : t.text2),
          ),
        ),
      ]),
    );
    final equal = Wrap(spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
      Row(mainAxisSize: MainAxisSize.min, children: [
        IconBtn(Icons.remove_rounded, filled: true, tooltip: 'Fewer slices', onTap: s.count > 2 ? () => m.setSliceCount(s.count - 1) : null),
        SizedBox(width: 72, child: Column(mainAxisSize: MainAxisSize.min, children: [Text('${s.count}', style: t.display), Text('slices', style: t.cap)])),
        IconBtn(Icons.add_rounded, filled: true, tooltip: 'More slices', onTap: s.count < 256 ? () => m.setSliceCount(s.count + 1) : null),
      ]),
      Seg<int>(items: const {4: '4', 8: '8', 16: '16', 32: '32', 64: '64'}, value: s.count, onChanged: m.setSliceCount),
    ]);
    final points = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Label('${s.points.length} points  ·  at most 64'),
        const Spacer(),
        Text('Tap the waveform to add a point', style: t.cap),
      ]),
      const SizedBox(height: 4),
      for (var i = 0; i < s.points.length; i++)
        Hover(
          onTap: () => m.selectPoint(i),
          builder: (_, h) {
            final on = i == s.selPoint;
            final p = s.points[i];
            return Container(
              height: 52,
              margin: const EdgeInsets.only(bottom: 2),
              padding: const EdgeInsets.only(left: 12, right: 4),
              decoration: BoxDecoration(color: on ? t.accentSoft : (h ? t.bg2 : Colors.transparent), borderRadius: BorderRadius.circular(8), border: Border.all(color: on ? t.accentLine : Colors.transparent)),
              child: Row(children: [
                SizedBox(width: 32, child: Text('${i + 1}', style: t.numSmall.copyWith(color: on ? t.text : t.text3))),
                SizedBox(width: 96, child: Text(secs(p.$1 * f.seconds), style: t.num)),
                Expanded(child: Text(EditorModel.noteName(36 + i), style: t.cap)),
                IconBtn(s.auditioned == i ? Icons.volume_up_rounded : Icons.play_arrow_rounded, tooltip: 'Play this slice', color: s.auditioned == i ? t.ok : null, onTap: () => m.auditionSlice(i)),
                const SizedBox(width: 8),
                Text('Transpose', style: t.cap),
                const SizedBox(width: 6),
                IconBtn(Icons.remove_rounded, tooltip: 'Down a semitone', onTap: () => m.transposePoint(i, -1)),
                SizedBox(width: 40, child: Text(p.$2 == 0 ? '0' : (p.$2 > 0 ? '+${p.$2}' : '−${-p.$2}'), textAlign: TextAlign.center, style: t.num.copyWith(fontWeight: FontWeight.w600))),
                IconBtn(Icons.add_rounded, tooltip: 'Up a semitone', onTap: () => m.transposePoint(i, 1)),
                IconBtn(Icons.delete_outline_rounded, tooltip: 'Remove this point', onTap: s.points.length > 1 ? () => m.removePoint(i) : null),
              ]),
            );
          },
        ),
    ]);
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
      children: [
        PickerHeader(
          icon: Icons.content_cut_rounded,
          title: 'Slice ${f.name}',
          sub: '${secs(f.seconds)}  ·  becomes $n drums, ${EditorModel.noteName(36)} to ${EditorModel.noteName(36 + n - 1)}',
          actions: [
            Btn('Cancel', kind: BtnKind.ghost, onTap: m.closeSlicer),
            Btn('Slice into $n', icon: Icons.content_cut_rounded, kind: BtnKind.primary, onTap: m.doSlice),
          ],
        ),
        const SizedBox(height: 12),
        Seg<bool>(items: const {false: 'Equal slices', true: 'Manual points'}, value: s.manual, onChanged: m.setSliceManual),
        const SizedBox(height: 12),
        waveform,
        const SizedBox(height: 4),
        Text(
          s.manual
              ? 'Each point starts a slice, which ends at the next point. A point\'s transpose shifts its drum.'
              : '$n slices of ${secs(per)}. Slices under 2 s play Once; longer ones take the default slice mode.',
          maxLines: 2,
          style: t.cap,
        ),
        const SizedBox(height: 8),
        hear,
        const SizedBox(height: 12),
        s.manual ? points : equal,
        const SizedBox(height: 12),
        Text('Slicing replaces this Kit\'s drum with one drum per slice. One undo puts it back. Then the pads below play each slice.', maxLines: 2, style: t.cap),
        const SizedBox(height: 16),
      ],
    );
  }
}
