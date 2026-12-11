import 'dart:async';
import 'dart:math' as math;

import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:deluge_engine_gui/editor/waveform.dart';
import 'package:deluge_engine_gui/model/editor_model.dart';
import 'package:deluge_engine_gui/model/samples.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

/// The waveform's height in the sample panel.
const double kSampleWaveHeight = 148;

/// The repeat mode that shows the loop markers (`osc<n>.loopMode`: Loop).
const int _kLoop = 2;

/// Each marker's label and flag (spec-v2 §13.2).
const Map<String, (String, String)> _markerLabels = {
  'startSamplePos': ('Start', 'S'),
  'startLoopPos': ('Loop start', 'L'),
  'endLoopPos': ('Loop end', 'L'),
  'endSamplePos': ('End', 'E'),
};

/// The zooms around the selected marker: Whole, ×8, ×64.
const Map<int, String> _zooms = {1: 'Whole', 8: '×8', 64: '×64'};

/// A Sample oscillator's file and markers, under its Type (spec-v2 §13.2):
/// the file (path, rate, channels, length, size) with Browse…, Add sample…
/// and, in a Kit, Slice…; then the waveform with its markers. Pick a marker,
/// then tap the waveform to place it; − and + nudge it by 1 ms (one sample
/// at ×64); Whole, ×8 and ×64 zoom around it. A multisample is read-only.
class SamplePanel extends StatelessWidget {
  const SamplePanel({
    super.key,
    required this.editor,
    required this.osc,
    this.compact = false,
  });

  final EditorModel editor;

  /// The oscillator, 1 or 2.
  final int osc;
  final bool compact;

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
        key: ValueKey('sample-multisample-$osc'),
        children: [
          Icon(Icons.lock_outline_rounded, size: 20, color: t.text3),
          const SizedBox(width: 10),
          Flexible(
            child: Text(
              'Multisample, $ranges zones: edit on the Deluge',
              style: t.bodyM.copyWith(color: t.text3),
            ),
          ),
        ],
      );
    } else {
      final wave = path.isEmpty ? null : s.waveform(path);
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _fileRow(context, path, wave),
          if (path.isNotEmpty) ...[
            const SizedBox(height: 10),
            _MarkerEditor(editor: e, osc: osc, path: path, compact: compact),
          ],
        ],
      );
    }
    return Container(
      key: ValueKey('sample-panel-$osc'),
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
    final e = editor;
    final s = e.samples;
    final samples = e.backend.capabilities.contains('samples');
    final error = path.isEmpty ? null : s.waveformError(path);
    final facts = path.isEmpty
        ? 'Browse the card, or add a WAV from this computer'
        : error != null
        ? 'No waveform: $error'
        : sampleFacts(wave, s.sizeOf(path));
    final buttons = [
      AppButton(
        'Browse…',
        key: ValueKey('sample-browse-$osc'),
        icon: Icons.folder_outlined,
        onTap: samples ? () => s.openBrowser(osc: osc) : null,
      ),
      AppButton(
        'Add sample…',
        key: ValueKey('sample-add-$osc'),
        icon: Icons.upload_file_outlined,
        tooltip: 'Copy a WAV from this computer into the card and use it',
        onTap: samples && !s.importing
            ? () => unawaited(s.addSample(osc: osc))
            : null,
      ),
      // The slicer cuts oscillator 1's file (spec-v2 §13.6); on a Kit with
      // more than one drum the view says why it can't.
      if (e.isKit && osc == 1)
        AppButton(
          'Slice…',
          key: ValueKey('sample-slice-$osc'),
          icon: Icons.content_cut_rounded,
          kind: e.drumCount == 1 ? BtnKind.primary : BtnKind.secondary,
          tooltip: e.drumCount == 1
              ? 'Cut this sample into a drum per slice'
              : 'Slicing needs a Kit with one drum',
          onTap: samples && path.isNotEmpty && error == null
              ? () => e.slicer.open(path)
              : null,
        ),
    ];
    final file = Row(
      children: [
        Icon(Icons.audio_file_outlined, size: 22, color: t.text3),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                path.isEmpty ? 'No sample yet' : path,
                key: ValueKey('sample-path-$osc'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.bodyM,
              ),
              Text(
                facts,
                key: ValueKey('sample-facts-$osc'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.cap,
              ),
            ],
          ),
        ),
      ],
    );
    return LayoutBuilder(
      builder: (context, box) {
        // Beside the file where they fit, else under it.
        if (box.maxWidth >= 720) {
          return Row(
            children: [
              Expanded(child: file),
              const SizedBox(width: 8),
              for (final b in buttons) ...[b, const SizedBox(width: 2)],
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            file,
            const SizedBox(height: 6),
            Wrap(spacing: 4, runSpacing: 0, children: buttons),
          ],
        );
      },
    );
  }
}

/// Where each marker is and which it may move to, in frames.
class _Markers {
  _Markers(EditorModel e, int osc, this.frames, {required this.loop})
    : values = {
        for (final m in kSampleMarkers)
          m: e.value('osc$osc.zone.$m')?.number.toInt() ?? 0,
      };

  final Map<String, int> values;
  final int frames;
  final bool loop;

  int get start => values['startSamplePos']!;
  int get end {
    final v = values['endSamplePos']!;
    return v <= 0 ? frames : v;
  }

  int get loopStart => values['startLoopPos']!;
  int get loopEnd => values['endLoopPos']!;

  /// The markers shown: the loop pair only when Repeat is Loop.
  List<String> get shown => [
    'startSamplePos',
    if (loop) ...['startLoopPos', 'endLoopPos'],
    'endSamplePos',
  ];

  /// Where [m] is: a loop point that is 0 (none) is at the start or end.
  int at(String m) => switch (m) {
    'startSamplePos' => start,
    'startLoopPos' => loopStart > 0 ? loopStart : start,
    'endLoopPos' => loopEnd > 0 ? loopEnd : end,
    _ => end,
  };

  /// Whether the markers keep E53's order (start < end, a loop point 0 or
  /// between them, loop start before loop end). A file's own may not:
  /// then an edit that leaves them out of order is refused.
  bool get inOrder {
    bool inside(int p) => p == 0 || (p > start && p < end);
    return start < end &&
        inside(loopStart) &&
        inside(loopEnd) &&
        (loopStart == 0 || loopEnd == 0 || loopStart < loopEnd);
  }

  /// Whether [m] is set (a loop point of 0 is none).
  bool isSet(String m) =>
      m == 'startSamplePos' || m == 'endSamplePos' || values[m]! > 0;

  /// Where [m] may go, keeping the order E53 keeps (start < loop start <
  /// loop end < end; an unset loop point takes no room), or null.
  (int, int)? range(String m) {
    final ls = loopStart > 0 ? loopStart : null;
    final le = loopEnd > 0 ? loopEnd : null;
    final (lo, hi) = switch (m) {
      'startSamplePos' => (0, (ls ?? le ?? end) - 1),
      // A loop point stays inside the file, even when a stretched end
      // passes it (the Engine refuses one at its length).
      'startLoopPos' => (start + 1, math.min((le ?? end) - 1, frames - 1)),
      'endLoopPos' => ((ls ?? start) + 1, math.min(end - 1, frames - 1)),
      _ => ((le ?? ls ?? start) + 1, frames),
    };
    return lo <= hi ? (lo, hi) : null;
  }
}

class _MarkerEditor extends StatelessWidget {
  const _MarkerEditor({
    required this.editor,
    required this.osc,
    required this.path,
    required this.compact,
  });

  final EditorModel editor;
  final int osc;
  final String path;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final e = editor;
    final s = e.samples;
    final whole = s.waveform(path);
    if (whole == null || whole.frames == 0) {
      // An empty file has no markers to place: x8 and x64 would divide by
      // its zero frames.
      return Container(
        key: ValueKey('sample-no-wave-$osc'),
        height: kSampleWaveHeight,
        alignment: Alignment.center,
        decoration: _waveBox(t),
        child: Text(
          whole != null
              ? 'No waveform: the file holds no audio'
              : s.waveformError(path) ?? 'Reading the waveform…',
          style: t.small,
        ),
      );
    }
    final frames = whole.frames.toInt();
    final rate = whole.sampleRate;
    final loop = (e.value('osc$osc.loopMode')?.number.toInt() ?? 0) == _kLoop;
    final m = _Markers(e, osc, frames, loop: loop);
    final selected = m.shown.contains(s.marker) ? s.marker : 'startSamplePos';
    final zoom = s.zoom;
    // The window: the whole file, or 1/zoom of it around the marker, moved
    // in quarter steps so a nudge doesn't ask for a new waveform each time.
    final len = math.max(1, frames ~/ zoom);
    final quantum = math.max(1, len ~/ 4);
    final pos = m.at(selected);
    final from = zoom == 1
        ? 0
        : (((pos - len / 2) / quantum).round() * quantum).clamp(
            0,
            frames - len,
          );
    final to = zoom == 1 ? frames : from + len;
    final wave = zoom == 1
        ? whole
        : (s.waveform(path, start: from, end: to) ?? whole);
    final label = _markerLabels[selected]!.$1;

    Future<void> place(int frame) async {
      final r = m.range(selected);
      if (r == null) return;
      final v = frame.clamp(r.$1, r.$2);
      await e.setValue('osc$osc.zone.$selected', numberValue(v));
    }

    final step = zoom == 64 ? 1 : math.max(1, rate ~/ 1000);
    final waveBox = LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth;
        double xOf(int f) => (f - from) / (to - from) * width;
        return GestureDetector(
          key: ValueKey('sample-wave-$osc'),
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) {
            final x = d.localPosition.dx.clamp(0, width);
            unawaited(place(from + (x / width * (to - from)).round()));
          },
          child: Container(
            height: kSampleWaveHeight,
            decoration: _waveBox(t),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              children: [
                Positioned.fill(
                  child: CustomPaint(
                    painter: WaveformPainter(
                      wave: wave,
                      from: from,
                      to: to,
                      color: t.accent,
                      dimColor: t.accent.withValues(alpha: 0.22),
                      dimBefore: m.start,
                      dimAfter: m.end,
                      centreLine: t.line,
                    ),
                  ),
                ),
                for (final name in m.shown)
                  if (m.isSet(name) && m.at(name) >= from && m.at(name) <= to)
                    _MarkerLine(
                      key: ValueKey('sample-marker-$name'),
                      x: xOf(m.at(name)).clamp(0, width - 2),
                      flag: _markerLabels[name]!.$2,
                      color: _markerColor(t, name),
                      lit: name == selected,
                      flagLeft: name == 'endSamplePos' || name == 'endLoopPos',
                    ),
              ],
            ),
          ),
        );
      },
    );
    final caption = Row(
      children: [
        Text(samplePosition(from, rate), style: t.cap),
        Expanded(
          child: Text(
            !m.inOrder
                ? "The file's markers are out of order: start, loop start, "
                      'loop end, end'
                : zoom == 1
                ? 'Tap the waveform to place $label'
                : 'Zoomed ${_zooms[zoom]} around $label',
            key: ValueKey('sample-caption-$osc'),
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.cap,
          ),
        ),
        Text(samplePosition(to, rate), style: t.cap),
      ],
    );
    final value = m.isSet(selected) ? m.at(selected) : null;
    final readout = SizedBox(
      width: 112,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            value == null ? 'Off' : samplePosition(value, rate),
            key: ValueKey('sample-marker-time-$osc'),
            maxLines: 1,
            style: t.bodyM.copyWith(fontWeight: FontWeight.w600),
          ),
          Text(
            value == null ? 'not set' : 'sample $value',
            key: ValueKey('sample-marker-frame-$osc'),
            maxLines: 1,
            style: t.cap,
          ),
        ],
      ),
    );
    final markers = SegmentedControl<String>(
      key: ValueKey('sample-markers-$osc'),
      items: {for (final n in m.shown) n: _markerLabels[n]!.$1},
      value: selected,
      compact: compact,
      onChanged: s.selectMarker,
    );
    final nudge = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        AppIconButton(
          Icons.remove_rounded,
          key: ValueKey('sample-nudge-down-$osc'),
          filled: true,
          tooltip: zoom == 64 ? 'One sample earlier' : '1 ms earlier',
          onTap: () => unawaited(place(m.at(selected) - step)),
        ),
        readout,
        AppIconButton(
          Icons.add_rounded,
          key: ValueKey('sample-nudge-up-$osc'),
          filled: true,
          tooltip: zoom == 64 ? 'One sample later' : '1 ms later',
          onTap: () => unawaited(place(m.at(selected) + step)),
        ),
      ],
    );
    final zooms = SegmentedControl<int>(
      key: ValueKey('sample-zoom-$osc'),
      items: _zooms,
      value: zoom,
      compact: compact,
      onChanged: s.setZoom,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        waveBox,
        const SizedBox(height: 4),
        caption,
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [markers, nudge, zooms],
        ),
      ],
    );
  }

  static BoxDecoration _waveBox(AppTokens t) => BoxDecoration(
    color: t.bg0,
    borderRadius: BorderRadius.circular(6),
    border: Border.all(color: t.line),
  );

  static Color _markerColor(AppTokens t, String m) => switch (m) {
    'startSamplePos' => t.ok,
    'endSamplePos' => t.err,
    _ => t.warn,
  };
}

/// A marker on the waveform: a line, and its flag at the top.
class _MarkerLine extends StatelessWidget {
  const _MarkerLine({
    super.key,
    required this.x,
    required this.flag,
    required this.color,
    required this.lit,
    required this.flagLeft,
  });

  final double x;
  final String flag;
  final Color color;
  final bool lit;
  final bool flagLeft;

  @override
  Widget build(BuildContext context) {
    const flagWidth = 16.0;
    return Positioned(
      left: flagLeft ? x - flagWidth + 2 : x,
      top: 0,
      bottom: 0,
      width: flagWidth,
      child: IgnorePointer(
        child: Stack(
          children: [
            Positioned(
              left: flagLeft ? flagWidth - 2 : 0,
              top: 0,
              bottom: 0,
              width: lit ? 3 : 2,
              child: ColoredBox(color: color),
            ),
            Positioned(
              left: 0,
              top: 2,
              width: flagWidth,
              height: 16,
              child: Container(
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(3),
                ),
                child: Text(
                  flag,
                  style: const TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 10,
                    height: 1,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF111111),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
