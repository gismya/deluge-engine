import 'dart:async';
import 'dart:math' as math;

import 'package:deluge_engine_gui/editor/waveform.dart' show sampleSize;
import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/model/send_flow.dart';
import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

/// The send dock (spec-v2 §13.5): under the preset bar, every send from its
/// start until its Close. Progress over every byte, the file being sent and
/// what waits, Cancel; at the end Sent, Cancelled or Nothing was sent. The
/// editor stays usable under it. Its minimize button (or ⌘⇧U) leaves only
/// the top bar's [SendTrigger].
class SendDock extends StatelessWidget {
  const SendDock({super.key, required this.model});

  final AppModel model;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model.delugeSend,
    builder: (context, _) {
      final s = model.delugeSend;
      final phase = s.phase;
      if (phase == null || !s.dockOpen) return const SizedBox.shrink();
      return _Dock(send: s, phase: phase);
    },
  );
}

class _Dock extends StatelessWidget {
  const _Dock({required this.send, required this.phase});

  final SendFlow send;
  final SendPhase phase;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final s = send;
    final color = _phaseColor(t, phase);
    final name = _stem(s.path);
    final (icon, title) = switch (phase) {
      SendPhase.checking => (
        Icons.sync_rounded,
        'Checking what the Deluge has',
      ),
      SendPhase.sending => (
        Icons.send_to_mobile_outlined,
        'Sending $name to the Deluge',
      ),
      SendPhase.sent => (Icons.check_circle_outline_rounded, 'Sent $name'),
      SendPhase.cancelled => (Icons.cancel_outlined, 'Send cancelled'),
      SendPhase.asking => (Icons.help_outline_rounded, 'Replace or keep both?'),
      SendPhase.notSent => (
        Icons.error_outline_rounded,
        s.sentFiles.isEmpty ? 'Nothing was sent' : "$name wasn't sent",
      ),
      SendPhase.failed => (Icons.error_outline_rounded, 'Send failed'),
    };
    final buttons = <Widget>[
      if (s.busy) ...[
        if (phase == SendPhase.sending)
          AppButton(
            s.showFiles ? 'Hide files' : 'Files',
            key: const ValueKey('send-dock-files'),
            icon: Icons.list_rounded,
            kind: BtnKind.ghost,
            onTap: s.toggleFiles,
          ),
        const SizedBox(width: 6),
        AppButton(
          s.cancelling ? 'Cancelling…' : 'Cancel',
          key: const ValueKey('send-dock-cancel'),
          icon: Icons.stop_rounded,
          tooltip:
              'Stop after the current request; the partial file is '
              'removed from the Deluge',
          onTap: s.cancelling ? null : () => unawaited(s.cancel()),
        ),
      ] else
        AppButton(
          'Close',
          key: const ValueKey('send-dock-close'),
          kind: phase == SendPhase.notSent || phase == SendPhase.failed
              ? BtnKind.primary
              : BtnKind.secondary,
          onTap: s.closeDock,
        ),
      const SizedBox(width: 4),
      AppIconButton(
        Icons.minimize_rounded,
        key: const ValueKey('send-dock-minimize'),
        tooltip: 'Minimize to the send in the top bar (⌘⇧U)',
        color: t.text3,
        onTap: s.toggleDock,
      ),
    ];
    final head = Row(
      children: [
        Icon(icon, color: color, size: 22),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            title,
            key: const ValueKey('send-dock-title'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.title,
          ),
        ),
        ...buttons,
      ],
    );
    final body = switch (phase) {
      SendPhase.asking || SendPhase.notSent => _notSent(context, t),
      SendPhase.failed => [
        Text(
          "Couldn't send ${s.path}: ${s.error}",
          key: const ValueKey('send-dock-line'),
          style: t.body.copyWith(color: t.err),
        ),
      ],
      _ => _progress(context, t, color),
    };
    return Container(
      key: const ValueKey('send-dock'),
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
      decoration: BoxDecoration(
        color: Color.alphaBlend(color.withValues(alpha: 0.05), t.bg1),
        border: Border(bottom: BorderSide(color: color.withValues(alpha: 0.4))),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [head, const SizedBox(height: 6), ...body],
      ),
    );
  }

  /// The bar, its line and (while it goes) the files.
  List<Widget> _progress(BuildContext context, AppTokens t, Color color) {
    final s = send;
    final samples = s.sampleCount;
    final frac = switch (phase) {
      SendPhase.sent => 1.0,
      _ => s.totalBytes <= 0 ? 0.0 : s.doneBytes / s.totalBytes,
    };
    final String line;
    switch (phase) {
      case SendPhase.checking:
        line = 'Looking for the samples on the Deluge; nothing is written yet';
      case SendPhase.sending:
        final left = s.timeLeft;
        line = [
          '${sampleSize(s.doneBytes)} of ${sampleSize(s.totalBytes)}',
          if (samples > 0)
            s.current < samples
                ? 'sample ${s.current + 1} of $samples'
                : 'the preset, last',
          if (left != null) 'about ${durationText(left)} left',
        ].join('  ·  ');
      case SendPhase.sent:
        final what = samples > 0
            ? '$samples ${_plural(samples, 'sample')} and the preset, '
            : '';
        final there = s.present.isEmpty
            ? '.'
            : '. ${s.present.length} ${_plural(s.present.length, 'sample')} '
                  '${s.present.length == 1 ? 'was' : 'were'} on the Deluge '
                  'already, so not sent.';
        final landed =
            s.sentTo.isNotEmpty &&
                s.sentTo.toLowerCase() != s.path.toLowerCase()
            ? ' It landed as ${s.sentTo}.'
            : '';
        line =
            '$what${sampleSize(s.bytesSent)} in ${durationText(s.elapsed)}'
            '$there$landed';
      case SendPhase.cancelled:
        final kept = s.sentFiles.length;
        line = samples > 0
            ? '$kept of $samples ${_plural(samples, 'sample')} '
                  '${kept == 1 ? 'was' : 'were'} sent and stay on the Deluge; '
                  "a later send skips them. ${s.path} wasn't sent, so the "
                  'Deluge never has it without its samples.'
            : s.files.isEmpty
            ? 'Nothing was written: the send stopped while the Deluge was '
                  'checked.'
            : "${s.path} wasn't sent; its partial file was removed from the "
                  'Deluge.';
      case SendPhase.asking || SendPhase.notSent || SendPhase.failed:
        line = '';
    }
    return [
      _Bar(frac: frac, color: color),
      const SizedBox(height: 6),
      Text(
        line,
        key: const ValueKey('send-dock-line'),
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        style: t.numSmall,
      ),
      if (phase == SendPhase.sent) ...[
        if (s.withoutEdits)
          Text('The saved file went, without the unsaved edits.', style: t.cap),
        Text(kSentNote, style: t.cap),
      ],
      if (phase == SendPhase.sending && s.showFiles) ...[
        const SizedBox(height: 6),
        ..._fileRows(context, t),
      ],
    ];
  }

  /// What's done in one line, the file being sent, and what waits: two
  /// samples, how many more, and the preset, last.
  List<Widget> _fileRows(BuildContext context, AppTokens t) {
    final s = send;
    final files = s.files;
    final narrow = MediaQuery.sizeOf(context).width < 900;
    Widget row(
      IconData icon,
      Color color,
      String path,
      String size,
      String state, {
      bool dim = false,
      Key? key,
    }) => SizedBox(
      key: key,
      height: 32,
      child: Row(
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              path,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.small.copyWith(color: dim ? t.text3 : t.text2),
            ),
          ),
          const SizedBox(width: 12),
          SizedBox(
            width: 72,
            child: Text(
              size,
              textAlign: TextAlign.right,
              maxLines: 1,
              style: t.numSmall.copyWith(color: t.text3),
            ),
          ),
          const SizedBox(width: 12),
          SizedBox(
            width: narrow ? 64 : 120,
            child: Text(
              state,
              textAlign: TextAlign.right,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.numSmall.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
    final rows = <Widget>[];
    if (s.current > 0 || s.present.isNotEmpty) {
      rows.add(
        row(
          Icons.check_rounded,
          t.ok,
          '${s.current} sent  ·  ${s.present.length} on the Deluge already, '
              'so not sent',
          '',
          '',
          dim: true,
          key: const ValueKey('send-dock-done'),
        ),
      );
    }
    if (s.current < files.length) {
      final f = files[s.current];
      final size = f.size.toInt();
      rows.add(
        row(
          Icons.upload_rounded,
          t.accent,
          f.path,
          sampleSize(size),
          '${size <= 0 ? 0 : (s.fileDone * 100 / size).round()}%',
          key: const ValueKey('send-dock-current'),
        ),
      );
    }
    final last = files.length - 1;
    final waiting = [for (var i = s.current + 1; i < last; i++) files[i]];
    for (final f in waiting.take(2)) {
      rows.add(
        row(
          Icons.schedule_rounded,
          t.text3,
          f.path,
          sampleSize(f.size.toInt()),
          'waiting',
        ),
      );
    }
    if (waiting.length > 2) {
      final more = waiting.length - 2;
      rows.add(
        row(
          Icons.more_horiz_rounded,
          t.text3,
          '$more more ${_plural(more, 'sample')}',
          sampleSize(waiting.skip(2).fold(0, (sum, f) => sum + f.size.toInt())),
          'waiting',
          dim: true,
        ),
      );
    }
    if (s.current < last) {
      rows.add(
        row(
          Icons.schedule_rounded,
          t.text3,
          files[last].path,
          sampleSize(files[last].size.toInt()),
          'last',
        ),
      );
    }
    return rows;
  }

  /// Nothing was sent: the samples with both sizes and the way out, the
  /// samples nobody has, or the preset's clash left unanswered.
  List<Widget> _notSent(BuildContext context, AppTokens t) {
    final s = send;
    final presetClash = s.presetClash;
    if (presetClash != null) {
      // The samples sent before the preset's clash stay (E55's second check).
      final kept = s.sentFiles.length;
      final stay = kept == 0
          ? ''
          : '$kept ${_plural(kept, 'sample')} ${kept == 1 ? 'was' : 'were'} '
                'sent and stay on the Deluge; a later send skips them. ';
      final line = phase == SendPhase.asking
          ? '$stay$presetClash is already on the Deluge: replace it, or keep '
                'both under a new name?'
          : kept == 0
          ? "$presetClash is already on the Deluge, and it wasn't replaced."
          : "$stay$presetClash is already on the Deluge, so the preset wasn't "
                'sent.';
      return [
        Text(
          line,
          key: const ValueKey('send-dock-line'),
          style: t.body.copyWith(color: t.text2),
        ),
      ];
    }
    Widget sampleRow(String path, List<Widget> trailing, {Key? key}) =>
        Container(
          key: key,
          height: 48,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          margin: const EdgeInsets.only(bottom: 2),
          decoration: BoxDecoration(
            color: t.err.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              Icon(Icons.audio_file_outlined, size: 18, color: t.err),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  path,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.body,
                ),
              ),
              ...trailing,
            ],
          ),
        );
    final clashes = s.sizeClashes;
    final n = clashes.length;
    return [
      if (n > 0) ...[
        Text(
          '$n ${_plural(n, 'sample')} on the Deluge '
          '${n == 1 ? 'has' : 'have'} the same path as this sound\'s but '
          "another size. ${n == 1 ? 'It' : 'They'} may be other presets' "
          'samples, so the app never replaces them, and nothing was written:',
          key: const ValueKey('send-dock-line'),
          style: t.body.copyWith(color: t.text2),
        ),
        const SizedBox(height: 8),
        for (final c in clashes)
          sampleRow(c.path, key: ValueKey('send-dock-clash-${c.path}'), [
            const SizedBox(width: 12),
            Text('here ${sampleSize(c.size.toInt())}', style: t.numSmall),
            const SizedBox(width: 16),
            Text(
              'on the Deluge ${sampleSize(c.delugeSize.toInt())}',
              style: t.numSmall.copyWith(color: t.err),
            ),
          ]),
        const SizedBox(height: 6),
        Text(
          'To send this sound, give ${n == 1 ? 'that sample a new name' : 'those samples new names'}: '
          '"Add sample…" on the drum or oscillator copies the file into '
          'SAMPLES/IMPORTED/ under a free name. Or rename '
          '${n == 1 ? 'it' : 'them'} on the Deluge.',
          key: const ValueKey('send-dock-way-out'),
          style: t.small,
        ),
      ],
      if (s.missing.isNotEmpty) ...[
        if (n > 0) const SizedBox(height: 10),
        Text(
          'Neither the card folder nor the Deluge has '
          '${s.missing.length == 1 ? 'this sample' : 'these samples'}, so '
          'nothing was sent:',
          key: n > 0 ? null : const ValueKey('send-dock-line'),
          style: t.body.copyWith(color: t.text2),
        ),
        const SizedBox(height: 8),
        for (final m in s.missing)
          sampleRow(m, key: ValueKey('send-dock-missing-$m'), [
            const SizedBox(width: 12),
            Text('not found', style: t.numSmall.copyWith(color: t.err)),
          ]),
      ],
    ];
  }
}

/// The top bar's send trigger (spec-v2 §13.5): while a send runs, and until
/// its dock is closed, a send icon in a progress ring and the percentage
/// ("Sent", "Cancelled", "Not sent" at the end). A tap (or ⌘⇧U) minimizes
/// the dock or brings it back; from another screen it opens the Editor
/// with the dock.
class SendTrigger extends StatelessWidget {
  const SendTrigger({super.key, required this.model, this.onShowEditor});

  final AppModel model;

  /// Switches to the Editor, where the dock is.
  final VoidCallback? onShowEditor;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model.delugeSend,
    builder: (context, _) {
      final s = model.delugeSend;
      final phase = s.phase;
      if (phase == null) return const SizedBox.shrink();
      final t = AppTokens.of(context);
      final color = _phaseColor(t, phase);
      final frac = s.totalBytes <= 0 ? 0.0 : s.doneBytes / s.totalBytes;
      final (icon, text, ring) = switch (phase) {
        SendPhase.checking || SendPhase.sending => (
          Icons.send_to_mobile_outlined,
          '${(frac * 100).floor()}%',
          frac,
        ),
        SendPhase.sent => (Icons.check_rounded, 'Sent', 1.0),
        SendPhase.asking => (Icons.priority_high_rounded, 'Asking', 1.0),
        SendPhase.cancelled => (Icons.close_rounded, 'Cancelled', 1.0),
        SendPhase.notSent ||
        SendPhase.failed => (Icons.priority_high_rounded, 'Not sent', 1.0),
      };
      final inEditor = model.mode == AppMode.editor;
      final open = s.dockOpen && inEditor;
      // The top bar at the window's least widths has room for the ring
      // only: its icon and colour say the end, the tooltip the words.
      final ringOnly = MediaQuery.sizeOf(context).width < kTriggerRingOnly;
      final action = open ? 'Minimize the send (⌘⇧U)' : 'Show the send (⌘⇧U)';
      return HoverBox(
        key: const ValueKey('send-trigger'),
        tooltip: ringOnly ? '$text · $action' : action,
        onTap: () {
          if (!inEditor) {
            onShowEditor?.call();
            s.showDock();
          } else {
            s.toggleDock();
          }
        },
        builder: (_, hovered) => hitBox(
          Container(
            height: 40,
            padding: EdgeInsets.only(left: 6, right: ringOnly ? 6 : 10),
            decoration: BoxDecoration(
              color: open ? t.bg3 : (hovered ? t.bg2 : Colors.transparent),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: open ? t.lineStrong : Colors.transparent,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 30,
                  height: 30,
                  child: CustomPaint(
                    painter: _Ring(ring, color, t.bg3),
                    child: Center(child: Icon(icon, size: 16, color: color)),
                  ),
                ),
                if (!ringOnly) ...[
                  const SizedBox(width: 6),
                  Text(
                    text,
                    key: const ValueKey('send-trigger-text'),
                    style: t.numSmall.copyWith(
                      color: t.text,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// Under this window width the send trigger is its ring alone.
const double kTriggerRingOnly = 720;

/// "1 min 26 s", "12 s".
String durationText(Duration d) {
  final secs = math.max(0, d.inSeconds);
  if (secs < 60) return '$secs s';
  final m = secs ~/ 60;
  final s = secs % 60;
  return s == 0 ? '$m min' : '$m min $s s';
}

Color _phaseColor(AppTokens t, SendPhase phase) => switch (phase) {
  SendPhase.checking || SendPhase.sending => t.accent,
  SendPhase.sent => t.ok,
  SendPhase.cancelled || SendPhase.asking => t.warn,
  SendPhase.notSent || SendPhase.failed => t.err,
};

String _plural(int n, String word) => n == 1 ? word : '${word}s';

/// A card path's file name without its extension: the sound's name.
String _stem(String path) {
  final name = path.substring(path.lastIndexOf('/') + 1);
  final dot = name.lastIndexOf('.');
  return dot <= 0 ? name : name.substring(0, dot);
}

/// The dock's progress bar, over every byte.
class _Bar extends StatelessWidget {
  const _Bar({required this.frac, required this.color});

  final double frac;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return Container(
      key: const ValueKey('send-dock-bar'),
      height: 8,
      decoration: BoxDecoration(
        color: t.bg3,
        borderRadius: BorderRadius.circular(4),
      ),
      alignment: Alignment.centerLeft,
      child: FractionallySizedBox(
        widthFactor: frac.clamp(0.0, 1.0),
        child: Container(
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
      ),
    );
  }
}

class _Ring extends CustomPainter {
  _Ring(this.frac, this.color, this.track);

  final double frac;
  final Color color;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    final r = Rect.fromCircle(
      center: size.center(Offset.zero),
      radius: size.width / 2 - 2,
    );
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(r, 0, 2 * math.pi, false, p..color = track);
    canvas.drawArc(
      r,
      -math.pi / 2,
      2 * math.pi * frac.clamp(0.0, 1.0),
      false,
      p..color = color,
    );
  }

  @override
  bool shouldRepaint(_Ring o) =>
      o.frac != frac || o.color != color || o.track != track;
}
