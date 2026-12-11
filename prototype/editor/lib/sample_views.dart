// PROTOTYPE — throwaway. What an oscillator shows under its Type when it plays a file
// (spec-v2 §13.2 to §13.4), and the pickers that choose the file:
// - SamplePanel: the file, its waveform, and the markers (start, end; loop start and end when
//   Repeat is Loop), placed by a tap on the waveform and nudged with − and +. Zoom for fine work.
// - WavetablePanel: the table drawn as its cycles, the wave index lit.
// - Dx7Panel: the loaded voice, its operators, the selected operator's envelope and settings.
// - SampleBrowser: SAMPLES folder by folder (ListFolder), a tap auditions, "Use this sample"
//   assigns, "Add sample…" imports a WAV from elsewhere on the computer.
// - Dx7BankPicker: the DX7 folder's banks and a bank's 32 voices; a tap loads one.

import 'package:material_ui/material_ui.dart';

import 'catalogue.dart';
import 'controls.dart';
import 'fake_audio.dart';
import 'kit_actions.dart';
import 'kit_catalogue.dart';
import 'kit_model.dart';
import 'layout_modules.dart';
import 'model.dart';
import 'ui.dart';

/// The panel under an oscillator's Type, or null when its type plays no file.
Widget? oscPanel(EditorModel m, int osc) => switch (m.oscType(osc)) {
      'Sample' => SamplePanel(model: m, osc: osc),
      'Wavetable' => WavetablePanel(model: m, osc: osc),
      'Dx7' => Dx7Panel(model: m, osc: osc),
      _ => null,
    };

BoxDecoration _card(Tk t) => BoxDecoration(color: t.bg1, borderRadius: BorderRadius.circular(10), border: Border.all(color: t.line));

String fileInfo(SampleFile f) => '${(f.rate / 1000).toStringAsFixed(1)} kHz  ·  ${f.stereo ? 'stereo' : 'mono'}  ·  ${secs(f.seconds)}  ·  ${f.size}';

/// The file row: what plays, and the ways to change it.
class _FileRow extends StatelessWidget {
  const _FileRow({required this.icon, required this.title, required this.info, required this.actions});
  final IconData icon;
  final String title;
  final String info;
  final List<Widget> actions;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    final text = Row(children: [
      Icon(icon, size: 22, color: t.text3),
      const SizedBox(width: 10),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodyM),
          Text(info, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.cap),
        ]),
      ),
    ]);
    return LayoutBuilder(builder: (context, box) {
      if (box.maxWidth < 640) {
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [text, const SizedBox(height: 4), Wrap(spacing: 6, children: actions)]);
      }
      return Row(children: [Expanded(child: text), const SizedBox(width: 8), ...[for (final a in actions) Padding(padding: const EdgeInsets.only(left: 6), child: a)]]);
    });
  }
}

class SamplePanel extends StatelessWidget {
  const SamplePanel({super.key, required this.model, required this.osc});
  final EditorModel model;
  final int osc;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    final m = model;
    final s = m.cur.samples[osc];
    final actions = [
      Btn('Browse…', icon: Icons.folder_open_outlined, onTap: () => m.openBrowser(Browse.sample, osc)),
      Btn('Add sample…', icon: Icons.upload_file_outlined, tooltip: 'Copy a WAV from elsewhere on this computer into SAMPLES/IMPORTED/', onTap: () => m.openBrowser(Browse.sample, osc)),
      if (m.kit != null && osc == 0) Btn('Slice…', icon: Icons.content_cut_rounded, tooltip: 'Cut this sample into a drum per slice', kind: m.kit!.drums.length == 1 ? BtnKind.primary : BtnKind.secondary, onTap: m.openSlicer),
    ];
    if (s == null) {
      return Container(
        padding: const EdgeInsets.all(12),
        decoration: _card(t),
        child: _FileRow(icon: Icons.audio_file_outlined, title: 'No sample yet', info: 'Browse the card\'s SAMPLES, or add a WAV from this computer', actions: actions),
      );
    }
    final loop = m.v['sample${osc}RepeatMenu'] == 2;
    final markers = [Marker.start, if (loop) Marker.loopStart, if (loop) Marker.loopEnd, Marker.end];
    final mk = markers.contains(m.marker) ? m.marker : Marker.start;
    double at(Marker x) => switch (x) {
          Marker.start => s.start,
          Marker.end => s.end,
          Marker.loopStart => s.loopStart ?? s.start,
          Marker.loopEnd => s.loopEnd ?? s.end,
        };
    final z = m.zoom.toDouble();
    final centre = at(mk);
    final from = z == 1 ? 0.0 : (centre - 0.5 / z).clamp(0.0, 1 - 1 / z);
    final to = z == 1 ? 1.0 : from + 1 / z;
    final colors = {Marker.start: t.ok, Marker.end: t.err, Marker.loopStart: t.warn, Marker.loopEnd: t.warn};
    final short = {Marker.start: 'S', Marker.end: 'E', Marker.loopStart: 'L', Marker.loopEnd: 'L'};
    final f = s.file;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: _card(t),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _FileRow(icon: Icons.audio_file_outlined, title: s.path, info: fileInfo(f), actions: actions),
        const SizedBox(height: 10),
        LayoutBuilder(
          builder: (context, box) => GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) => m.placeMarker(osc, from + d.localPosition.dx / box.maxWidth * (to - from)),
            child: Container(
              height: 150,
              decoration: BoxDecoration(color: t.bg0, borderRadius: BorderRadius.circular(8), border: Border.all(color: t.line)),
              clipBehavior: Clip.antiAlias,
              child: CustomPaint(
                size: Size(box.maxWidth, 150),
                painter: WaveformPainter(f,
                    color: t.accent,
                    line: t.line,
                    from: from,
                    to: to,
                    keep: (s.start, s.end),
                    text: t.cap,
                    marks: [for (final x in markers) WaveMark(at(x), colors[x]!, short[x]!, on: x == mk)]),
              ),
            ),
          ),
        ),
        const SizedBox(height: 4),
        Row(children: [
          Text(z == 1 ? '0 s' : secs(from * f.seconds), style: t.cap),
          const Spacer(),
          Text(z == 1 ? 'Tap the waveform to place ${markerNames[mk]}' : 'Zoomed ×${m.zoom} around ${markerNames[mk]}', style: t.cap),
          const Spacer(),
          Text(secs(to * f.seconds), style: t.cap),
        ]),
        const SizedBox(height: 8),
        Wrap(spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Seg<Marker>(items: {for (final x in markers) x: markerNames[x]!}, value: mk, onChanged: m.setMarker),
          Row(mainAxisSize: MainAxisSize.min, children: [
            IconBtn(Icons.remove_rounded, filled: true, tooltip: 'Earlier', onTap: () => m.nudgeMarker(osc, -1)),
            const SizedBox(width: 4),
            SizedBox(
              width: 132,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(secs(at(mk) * f.seconds), style: t.num.copyWith(fontWeight: FontWeight.w600)),
                Text('sample ${(at(mk) * f.frames).round()}', style: t.cap),
              ]),
            ),
            const SizedBox(width: 4),
            IconBtn(Icons.add_rounded, filled: true, tooltip: 'Later', onTap: () => m.nudgeMarker(osc, 1)),
          ]),
          Seg<int>(items: const {1: 'Whole', 8: '×8', 64: '×64'}, value: m.zoom, onChanged: m.setZoom),
        ]),
      ]),
    );
  }
}

class WavetablePanel extends StatelessWidget {
  const WavetablePanel({super.key, required this.model, required this.osc});
  final EditorModel model;
  final int osc;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    final m = model;
    final s = m.cur.samples[osc];
    final idx = m.v['source${osc}WaveIndexMenu'] ?? 0;
    final cycles = s == null ? 0 : (s.file.bytes ~/ 4096);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: _card(t),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _FileRow(
          icon: Icons.view_in_ar_outlined,
          title: s?.path ?? 'No wavetable yet',
          info: s == null ? 'Choose a WAV from the card' : '$cycles cycles of 2048 samples  ·  ${s.file.size}',
          actions: [Btn('Choose…', icon: Icons.folder_open_outlined, onTap: () => m.openBrowser(Browse.wavetable, osc))],
        ),
        if (s != null) ...[
          const SizedBox(height: 10),
          Container(
            height: 170,
            decoration: BoxDecoration(color: t.bg0, borderRadius: BorderRadius.circular(8), border: Border.all(color: t.line)),
            padding: const EdgeInsets.all(8),
            child: CustomPaint(painter: WavetablePainter(index: idx / 50, color: t.accent, dim: t.text3, line: t.line), size: Size.infinite),
          ),
          const SizedBox(height: 4),
          Text('Wave index ${m.fmt(m.itemOf('source${osc}WaveIndexMenu'))}: cycle ${(idx / 50 * (cycles - 1)).round() + 1} of $cycles. Set it below; a cable can move it.', style: t.cap),
        ],
      ]),
    );
  }
}

class Dx7Panel extends StatelessWidget {
  const Dx7Panel({super.key, required this.model, required this.osc});
  final EditorModel model;
  final int osc;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    final m = model;
    final r = m.cur.dx7[osc];
    final k = m.dx7Op;
    Widget rows(List<String> ids) => Column(children: [for (final id in ids) SettingRow(model: m, item: m.itemOf(id))]);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: _card(t),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _FileRow(
          icon: Icons.library_music_outlined,
          title: r == null ? 'No DX7 voice yet' : r.name,
          info: r == null ? 'Load one from a .syx bank in the card\'s DX7 folder' : 'DX7/${r.bank}  ·  voice ${r.index + 1} of 32',
          actions: [Btn('Load from a bank…', icon: Icons.folder_open_outlined, onTap: m.openDx7Bank)],
        ),
        if (r != null) ...[
          const SizedBox(height: 8),
          rows(['dx7.algorithm', 'dx7.feedback']),
          const SizedBox(height: 8),
          Label('Operators'),
          const SizedBox(height: 6),
          Row(children: [
            for (var o = 1; o <= 6; o++)
              Expanded(
                child: Padding(
                  padding: EdgeInsets.only(right: o == 6 ? 0 : 6),
                  child: Hover(
                    onTap: () => m.setDx7Op(o),
                    builder: (_, h) => Container(
                      height: 76,
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      decoration: BoxDecoration(
                        color: o == k ? t.accentSoft : (h ? t.bg3 : t.bg2),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: o == k ? t.accentLine : t.line),
                      ),
                      child: Column(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                        Text('Op $o', style: t.bodyM.copyWith(color: o == k ? t.text : t.text2)),
                        KnobArc(frac: (m.v['dx7.op$o.level'] ?? 0) / 99, size: 26, on: o == k),
                        Text(m.v['dx7.op$o.mode'] == 1 ? 'fixed' : '×${m.v['dx7.op$o.coarse'] == 0 ? '0.50' : m.v['dx7.op$o.coarse']}', maxLines: 1, style: t.cap),
                      ]),
                    ),
                  ),
                ),
              ),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            Label('Operator $k  ·  envelope'),
            const Spacer(),
            Text('R ${[for (var x = 1; x <= 4; x++) m.v['dx7.op$k.r$x']].join(' ')}   L ${[for (var x = 1; x <= 4; x++) m.v['dx7.op$k.l$x']].join(' ')}', style: t.cap),
          ]),
          const SizedBox(height: 6),
          Container(
            height: 84,
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(color: t.bg0, borderRadius: BorderRadius.circular(8), border: Border.all(color: t.line)),
            child: CustomPaint(
              size: Size.infinite,
              painter: Dx7EnvPainter([for (var x = 1; x <= 4; x++) m.v['dx7.op$k.r$x'] ?? 50], [for (var x = 1; x <= 4; x++) m.v['dx7.op$k.l$x'] ?? 50], color: t.accent, line: t.line),
            ),
          ),
          const SizedBox(height: 6),
          rows(['dx7.op$k.level', 'dx7.op$k.mode', 'dx7.op$k.coarse', 'dx7.op$k.fine', 'dx7.op$k.detune', for (var x = 1; x <= 4; x++) 'dx7.op$k.r$x', for (var x = 1; x <= 4; x++) 'dx7.op$k.l$x', 'dx7.op$k.velSens', 'dx7.op$k.rateScale']),
          const SizedBox(height: 8),
          Label('LFO'),
          rows(['dx7.lfoWave', 'dx7.lfoSpeed', 'dx7.lfoDelay', 'dx7.lfoPmd', 'dx7.lfoAmd']),
        ],
      ]),
    );
  }
}

extension ItemOf on EditorModel {
  Item itemOf(String id) => allItems.firstWhere((i) => i.id == id);
}

/// A header for a picker that replaces the editing area: an icon, a title, then actions.
class PickerHeader extends StatelessWidget {
  const PickerHeader({super.key, required this.icon, required this.title, this.sub, this.actions = const []});
  final IconData icon;
  final String title;
  final String? sub;
  final List<Widget> actions;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    return Row(children: [
      Icon(icon, size: 22, color: t.text3),
      const SizedBox(width: 10),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.display.copyWith(fontSize: 20)),
          if (sub != null) Text(sub!, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.cap),
        ]),
      ),
      for (final a in actions) Padding(padding: const EdgeInsets.only(left: 6), child: a),
    ]);
  }
}

class SampleBrowser extends StatelessWidget {
  const SampleBrowser({super.key, required this.model});
  final EditorModel model;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    final m = model;
    final b = m.browser!;
    final wt = b.purpose == Browse.wavetable;
    final nk = b.purpose == Browse.newKit;
    final (folders, files) = card[b.folder] ?? (const <String>[], const <SampleFile>[]);
    final parts = b.folder.split('/');
    final hi = b.highlight == null ? null : fileAt('${b.folder}/${b.highlight}');
    final forWhat = m.drum != null ? '${m.drum!.name}  ·  Oscillator ${b.osc + 1}' : '${m.name}  ·  Oscillator ${b.osc + 1}';
    final crumbs = Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
      for (var i = 0; i < parts.length; i++) ...[
        if (i > 0) Icon(Icons.chevron_right_rounded, size: 18, color: t.text3),
        Hover(
          onTap: i == parts.length - 1 ? null : () => m.browseTo(parts.take(i + 1).join('/')),
          builder: (_, h) => hitBox(Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(color: h ? t.bg3 : (i == parts.length - 1 ? Colors.transparent : t.bg2), borderRadius: BorderRadius.circular(6)),
            child: Center(widthFactor: 1, child: Text(parts[i], style: t.bodyM.copyWith(color: i == parts.length - 1 ? t.text : t.text2))),
          )),
        ),
      ],
    ]);
    final list = ListView(padding: EdgeInsets.zero, children: [
      for (final f in folders)
        Hover(
          onTap: () => m.browseTo('${b.folder}/$f'),
          builder: (_, h) => Container(
            height: 48,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(color: h ? t.bg2 : Colors.transparent, borderRadius: BorderRadius.circular(8)),
            child: Row(children: [
              Icon(Icons.folder_outlined, size: 20, color: t.text3),
              const SizedBox(width: 12),
              Expanded(child: Text(f, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.body)),
              Text('${(card['${b.folder}/$f']?.$2.length ?? 0)} files', style: t.cap),
              const SizedBox(width: 4),
              Icon(Icons.chevron_right_rounded, size: 20, color: t.text3),
            ]),
          ),
        ),
      for (final f in files)
        Hover(
          onTap: () => m.highlightFile(f.name),
          builder: (_, h) {
            final on = f.name == b.highlight;
            return Container(
              height: 52,
              margin: const EdgeInsets.only(bottom: 2),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(color: on ? t.accentSoft : (h ? t.bg2 : Colors.transparent), borderRadius: BorderRadius.circular(8), border: Border.all(color: on ? t.accentLine : Colors.transparent)),
              child: Row(children: [
                Icon(on && b.playing ? Icons.volume_up_rounded : Icons.audio_file_outlined, size: 20, color: on ? t.accent : t.text3),
                const SizedBox(width: 12),
                Expanded(child: Text(f.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.body.copyWith(color: on ? t.text : t.text2))),
                if (f.name == b.justAdded) ...[Tag('Added', color: t.ok), const SizedBox(width: 8)],
                if (!wt) ...[MiniWave(f, width: 64, height: 24, color: on ? t.accent : t.text3), const SizedBox(width: 12)],
                SizedBox(width: 64, child: Text(f.size, textAlign: TextAlign.right, style: t.numSmall)),
              ]),
            );
          },
        ),
      if (folders.isEmpty && files.isEmpty) Padding(padding: const EdgeInsets.all(12), child: Text('No WAV files here', style: t.small)),
    ]);
    final preview = Container(
      padding: const EdgeInsets.all(12),
      decoration: _card(t),
      child: hi == null
          ? Center(child: Text(wt ? 'Tap a file to see its cycles' : 'Tap a file to hear it', style: t.small))
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(hi.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.title),
              Text(wt ? '${hi.bytes ~/ 4096} cycles of 2048 samples  ·  ${hi.size}' : fileInfo(hi), maxLines: 1, overflow: TextOverflow.ellipsis, style: t.cap),
              const SizedBox(height: 10),
              Expanded(
                child: Container(
                  decoration: BoxDecoration(color: t.bg0, borderRadius: BorderRadius.circular(8), border: Border.all(color: t.line)),
                  padding: wt ? const EdgeInsets.all(8) : EdgeInsets.zero,
                  clipBehavior: Clip.antiAlias,
                  child: CustomPaint(size: Size.infinite, painter: wt ? WavetablePainter(index: 0.5, color: t.accent, dim: t.text3, line: t.line) : WaveformPainter(hi, color: t.accent, line: t.line)),
                ),
              ),
              const SizedBox(height: 10),
              Row(children: [
                if (!wt) Btn('Play again', icon: Icons.play_arrow_rounded, kind: BtnKind.ghost, onTap: () => m.highlightFile(hi.name)),
                const Spacer(),
                if (b.justAdded != null && b.justAdded == b.highlight)
                  Btn('Done', icon: Icons.check_rounded, kind: BtnKind.primary, onTap: m.closeBrowser)
                else
                  Btn(nk ? 'Make a Kit' : (wt ? 'Use this wavetable' : 'Use this sample'), icon: nk ? Icons.grid_view_rounded : Icons.check_rounded, kind: BtnKind.primary, onTap: m.assignHighlighted),
              ]),
            ]),
    );
    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth >= 760;
      final body = wide
          ? Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Expanded(child: list), const SizedBox(width: 16), SizedBox(width: box.maxWidth * 0.42, child: preview)])
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Expanded(child: list), const SizedBox(height: 12), SizedBox(height: 250, child: preview)]);
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          PickerHeader(
            icon: wt ? Icons.view_in_ar_outlined : Icons.library_music_outlined,
            title: nk ? 'New Kit from a sample' : (wt ? 'Choose a wavetable' : 'Choose a sample'),
            sub: nk ? 'a Kit with one drum that plays it, ready to slice' : 'for $forWhat',
            actions: [
              if (!wt && !nk) Btn(wide ? 'Add sample…' : 'Add…', icon: Icons.upload_file_outlined, tooltip: 'Copy a WAV from elsewhere on this computer into SAMPLES/IMPORTED/', onTap: m.importSample),
              IconBtn(Icons.close_rounded, tooltip: 'Close', filled: true, onTap: m.closeBrowser),
            ],
          ),
          const SizedBox(height: 8),
          crumbs,
          if (b.justAdded != null)
            Padding(
              padding: const EdgeInsets.only(top: 6, bottom: 2),
              child: Text('Copied into the card folder, and ${m.drum?.name ?? 'the oscillator'} plays it now. The original stays where it was.', maxLines: 2, style: t.small.copyWith(color: t.ok)),
            ),
          const SizedBox(height: 8),
          Expanded(child: body),
        ]),
      );
    });
  }
}

class Dx7BankPicker extends StatelessWidget {
  const Dx7BankPicker({super.key, required this.model});
  final EditorModel model;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    final m = model;
    final r = m.cur.dx7[0];
    final names = dx7Banks[m.dx7BankFile]!;
    Widget bank(String f) => Hover(
          onTap: () => m.pickBank(f),
          builder: (_, h) {
            final on = f == m.dx7BankFile;
            return Container(
              height: 48,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(color: on ? t.bg3 : (h ? t.bg2 : Colors.transparent), borderRadius: BorderRadius.circular(8), border: Border.all(color: on ? t.lineStrong : Colors.transparent)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.inventory_2_outlined, size: 18, color: on ? t.text : t.text3),
                const SizedBox(width: 10),
                Flexible(child: Text(f, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.body.copyWith(color: on ? t.text : t.text2))),
              ]),
            );
          },
        );
    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth >= 760;
      final cols = ((box.maxWidth - (wide ? 260 : 0)) / 170).floor().clamp(2, 4);
      final grid = GridView.count(
        crossAxisCount: cols,
        mainAxisSpacing: 4,
        crossAxisSpacing: 4,
        childAspectRatio: ((box.maxWidth - (wide ? 260 : 40)) / cols) / 52,
        padding: EdgeInsets.zero,
        children: [
          for (var i = 0; i < names.length; i++)
            Hover(
              onTap: () => m.loadDx7(i),
              builder: (_, h) {
                final on = r != null && r.bank == m.dx7BankFile && r.index == i;
                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(color: on ? t.accentSoft : (h ? t.bg3 : t.bg2), borderRadius: BorderRadius.circular(8), border: Border.all(color: on ? t.accentLine : t.line)),
                  child: Row(children: [
                    SizedBox(width: 26, child: Text('${i + 1}', style: t.numSmall.copyWith(color: t.text3))),
                    Expanded(child: Text(names[i], maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodyM.copyWith(color: on ? t.text : t.text2, fontSize: 13, letterSpacing: 0.4))),
                    if (on) Icon(Icons.volume_up_rounded, size: 16, color: t.accent),
                  ]),
                );
              },
            ),
        ],
      );
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          PickerHeader(
            icon: Icons.library_music_outlined,
            title: 'Load a DX7 voice',
            sub: 'into ${m.drum?.name ?? m.name}  ·  Oscillator 1  ·  from the card\'s DX7 folder',
            actions: [Btn('Done', kind: BtnKind.primary, onTap: m.closeDx7Bank)],
          ),
          const SizedBox(height: 12),
          if (!wide) ...[
            SizedBox(height: 48, child: ListView(scrollDirection: Axis.horizontal, children: [for (final f in dx7Banks.keys) Padding(padding: const EdgeInsets.only(right: 6), child: bank(f))])),
            const SizedBox(height: 12),
          ],
          Expanded(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (wide) ...[
                SizedBox(
                  width: 240,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Label('DX7  ·  ${dx7Banks.length} banks'),
                    const SizedBox(height: 6),
                    for (final f in dx7Banks.keys) Padding(padding: const EdgeInsets.only(bottom: 2), child: bank(f)),
                  ]),
                ),
                const SizedBox(width: 20),
              ],
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Label('${m.dx7BankFile}  ·  32 voices'),
                  const SizedBox(height: 6),
                  Expanded(child: grid),
                ]),
              ),
            ]),
          ),
          const SizedBox(height: 8),
          Text('A tap loads the voice into the oscillator and plays C3, so you can tap through a bank. Each load is one undo step.', maxLines: 2, style: t.cap),
        ]),
      );
    });
  }
}
