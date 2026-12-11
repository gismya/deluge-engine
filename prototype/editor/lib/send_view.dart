// PROTOTYPE — throwaway. Sending a sound with its samples (spec-v2 §13.5, G34). The Engine sends
// only the samples the Deluge lacks (by path and size), then the preset last. Progress counts
// bytes over everything sent, at about 37 KB/s; Cancel stops between requests. A sample at the
// same path with another size stops the send before anything is written.
// Two ways to show it (a variant): a dock under the preset bar that leaves the editor usable,
// or a dialog over it.

import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'kit_actions.dart';
import 'kit_model.dart';
import 'model.dart';
import 'ui.dart';

class SendPanel extends StatefulWidget {
  const SendPanel({super.key, required this.model, this.dialog = false});
  final EditorModel model;
  final bool dialog;
  @override
  State<SendPanel> createState() => _SendPanelState();
}

class _SendPanelState extends State<SendPanel> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    // The running app moves the fake progress along; tests keep it still.
    if (!Platform.environment.containsKey('FLUTTER_TEST')) {
      _tick = Timer.periodic(const Duration(milliseconds: 250), (_) {
        final s = widget.model.sending;
        if (s == null || s.phase != SendPhase.sending) return;
        widget.model.setSendProgress(((s.done + 37000 * 4) / s.total).clamp(0.0, 1.0));
      });
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    final m = widget.model;
    final s = m.sending!;
    final send = s.toSend;
    final samples = send.length - 1;
    final already = s.files.where((f) => f.onDeluge).length;
    final current = send.indexWhere((f) => f.sent < f.bytes);
    final (icon, color, title) = switch (s.phase) {
      SendPhase.checking => (Icons.sync_rounded, t.accent, 'Checking what the Deluge has'),
      SendPhase.sending => (Icons.send_to_mobile_outlined, t.accent, 'Sending ${s.what} to the Deluge'),
      SendPhase.done => (Icons.check_circle_outline_rounded, t.ok, 'Sent ${s.what}'),
      SendPhase.cancelled => (Icons.cancel_outlined, t.warn, 'Send cancelled'),
      SendPhase.clash => (Icons.error_outline_rounded, t.err, 'Nothing was sent'),
    };
    final narrow = MediaQuery.sizeOf(context).width < 900;
    final buttons = <Widget>[
      if (s.phase == SendPhase.sending) ...[
        Btn(s.showFiles ? 'Hide files' : 'Files', icon: Icons.list_rounded, kind: BtnKind.ghost, onTap: m.toggleSendFiles),
        const SizedBox(width: 6),
        Btn('Cancel', icon: Icons.stop_rounded, onTap: m.cancelSend),
      ] else
        Btn('Close', kind: s.phase == SendPhase.clash ? BtnKind.primary : BtnKind.secondary, onTap: m.closeSend),
      if (!widget.dialog) ...[
        const SizedBox(width: 4),
        IconBtn(Icons.minimize_rounded, tooltip: 'Minimize to the send trigger in the top bar (⌘⇧U)', onTap: m.toggleDock),
      ],
    ];
    final head = Row(children: [
      Icon(icon, color: color, size: 22),
      const SizedBox(width: 10),
      Expanded(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.title)),
      ...buttons,
    ]);
    final body = <Widget>[];
    if (s.phase == SendPhase.clash) {
      final clashes = s.files.where((f) => f.clash).toList();
      body.addAll([
        Text('${clashes.length} samples on the Deluge have the same path as this Kit\'s but another size. They may be other presets\' samples, so the app never replaces them, and nothing was written:', style: t.body.copyWith(color: t.text2)),
        const SizedBox(height: 8),
        for (final f in clashes)
          Container(
            height: 48,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            margin: const EdgeInsets.only(bottom: 2),
            decoration: BoxDecoration(color: t.err.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(8)),
            child: Row(children: [
              Icon(Icons.audio_file_outlined, size: 18, color: t.err),
              const SizedBox(width: 10),
              Expanded(child: Text(f.path, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.body)),
              Text('here ${fmtBytes(f.bytes)}', style: t.numSmall),
              const SizedBox(width: 16),
              Text('on the Deluge ${fmtBytes(f.delugeBytes!)}', style: t.numSmall.copyWith(color: t.err)),
            ]),
          ),
        const SizedBox(height: 8),
        Text('To send this Kit, give those samples new names: "Add sample…" on the drum copies the file into SAMPLES/IMPORTED/ under a free name. Or rename them on the Deluge.', style: t.small),
      ]);
    } else {
      final frac = s.total == 0 ? 1.0 : s.done / s.total;
      final line = switch (s.phase) {
        SendPhase.sending => '${fmtBytes(s.done)} of ${fmtBytes(s.total)}  ·  ${current < samples ? 'sample ${current + 1} of $samples' : 'the Kit, last'}  ·  about ${timeLeft(s.secondsLeft)} left',
        SendPhase.done => '$samples samples and the Kit, ${fmtBytes(s.total)} in ${timeLeft(s.elapsed)}${already > 0 ? '. $already samples were on the Deluge already.' : '.'}',
        SendPhase.cancelled => '${send.where((f) => f.sent == f.bytes).length} of $samples samples were sent and stay on the Deluge; a later send skips them. ${s.what}.XML wasn\'t sent, so the Deluge never has the Kit without its samples.',
        _ => '',
      };
      body.addAll([
        Container(
          height: 8,
          decoration: BoxDecoration(color: t.bg3, borderRadius: BorderRadius.circular(4)),
          alignment: Alignment.centerLeft,
          child: FractionallySizedBox(widthFactor: frac.clamp(0.0, 1.0), child: Container(decoration: BoxDecoration(color: s.phase == SendPhase.cancelled ? t.warn : (s.phase == SendPhase.done ? t.ok : t.accent), borderRadius: BorderRadius.circular(4)))),
        ),
        const SizedBox(height: 6),
        Text(line, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.numSmall),
        if (s.phase == SendPhase.done) Text('A Kit the Deluge already has loaded keeps its old version until you load it again.', style: t.cap),
      ]);
      if (s.showFiles && s.phase == SendPhase.sending) {
        body.add(const SizedBox(height: 8));
        // What's done folds into one line; the file being sent and those waiting are listed.
        final sentWhole = send.where((f) => f.sent == f.bytes).length;
        Widget row(IconData fi, Color fc, String path, String size, String state, {bool dim = false}) => SizedBox(
              height: 32,
              child: Row(children: [
                Icon(fi, size: 16, color: fc),
                const SizedBox(width: 10),
                Expanded(child: Text(path, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.small.copyWith(color: dim ? t.text3 : t.text2))),
                const SizedBox(width: 12),
                SizedBox(width: 64, child: Text(size, textAlign: TextAlign.right, style: t.numSmall.copyWith(color: t.text3))),
                const SizedBox(width: 12),
                SizedBox(width: narrow ? 104 : 150, child: Text(state, textAlign: TextAlign.right, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.small.copyWith(color: fc))),
              ]),
            );
        final rows = <Widget>[
          row(Icons.check_rounded, t.ok, '$sentWhole sent  ·  $already on the Deluge already, so not sent', '', '', dim: true),
          for (final f in send)
            if (f.sent < f.bytes)
              f.sent > 0
                  ? row(Icons.upload_rounded, t.accent, f.path, fmtBytes(f.bytes), '${(f.sent / f.bytes * 100).round()}%')
                  : row(Icons.schedule_rounded, t.text3, f.path, fmtBytes(f.bytes), f.path.endsWith('.XML') ? 'last' : 'waiting'),
        ];
        body.add(Column(children: rows));
      }
    }
    final content = Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [head, const SizedBox(height: 8), ...body]);
    if (widget.dialog) {
      return Container(
        width: 600,
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(color: t.bg1, borderRadius: BorderRadius.circular(12), border: Border.all(color: t.lineStrong)),
        child: content,
      );
    }
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      decoration: BoxDecoration(
        color: Color.alphaBlend(color.withValues(alpha: 0.05), t.bg1),
        border: Border(bottom: BorderSide(color: color.withValues(alpha: 0.4))),
      ),
      child: content,
    );
  }
}

/// The send trigger in the top bar, next to the card: a send icon in a progress ring and the
/// percentage, while a send runs and until its dock is closed. A tap (or ⌘⇧U) shows or
/// minimizes the dock; minimized, it's the send's only presence, and Cancel is in the dock.
class SendTrigger extends StatelessWidget {
  const SendTrigger({super.key, required this.model});
  final EditorModel model;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    final m = model;
    final s = m.sending!;
    final frac = s.total == 0 ? 1.0 : s.done / s.total;
    final (icon, color, text) = switch (s.phase) {
      SendPhase.checking || SendPhase.sending => (Icons.send_to_mobile_outlined, t.accent, '${(frac * 100).round()}%'),
      SendPhase.done => (Icons.check_rounded, t.ok, 'Sent'),
      SendPhase.cancelled => (Icons.close_rounded, t.warn, 'Cancelled'),
      SendPhase.clash => (Icons.priority_high_rounded, t.err, 'Not sent'),
    };
    final open = !m.dockCollapsed;
    return Hover(
      tooltip: open ? 'Minimize the send (⌘⇧U)' : 'Show the send (⌘⇧U)',
      onTap: m.toggleDock,
      builder: (_, h) => hitBox(Container(
        height: 40,
        padding: const EdgeInsets.only(left: 6, right: 10),
        decoration: BoxDecoration(
          color: open ? t.bg3 : (h ? t.bg2 : Colors.transparent),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: open ? t.lineStrong : Colors.transparent),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          SizedBox(
            width: 30,
            height: 30,
            child: CustomPaint(
              painter: _Ring(s.phase == SendPhase.sending ? frac : 1, color, t.bg3),
              child: Center(child: Icon(icon, size: 16, color: color)),
            ),
          ),
          const SizedBox(width: 6),
          Text(text, style: t.numSmall.copyWith(color: t.text, fontWeight: FontWeight.w600)),
        ]),
      )),
    );
  }
}

class _Ring extends CustomPainter {
  _Ring(this.frac, this.color, this.track);
  final double frac;
  final Color color;
  final Color track;
  @override
  void paint(Canvas c, Size s) {
    final r = Rect.fromCircle(center: s.center(Offset.zero), radius: s.width / 2 - 2);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    c.drawArc(r, 0, 6.2832, false, p..color = track);
    c.drawArc(r, -1.5708, 6.2832 * frac, false, p..color = color);
  }

  @override
  bool shouldRepaint(_Ring o) => o.frac != frac || o.color != color;
}
