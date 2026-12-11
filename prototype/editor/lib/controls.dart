// PROTOTYPE — throwaway. The editor's shared controls, used by all three layouts:
// - ValueBar: − and + buttons around a bar you tap to set a value. Nothing needs a drag (a drag
//   on the bar works too, as an extra).
// - Options: an enum's choices as 48 dp chips.
// - ValueControl: the right one of those for an item.
// - SourceChips: the 15 patch sources, the ones that can't patch to the item dimmed with why.
// - CableBar: a cable's amount (−50…+50) and polarity, with a remove button.
// - AuditionKeys: a keyboard whose black keys are 48 dp wide too, with octave buttons.

import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'catalogue.dart';
import 'catalogue.g.dart';
import 'model.dart';
import 'ui.dart';

/// A bar with − and + around it. A tap on the bar sets the value at that point.
class ValueBar extends StatelessWidget {
  const ValueBar({super.key, required this.frac, required this.text, required this.onFrac, required this.onStep, this.centred = false, this.dim = false, this.color});
  final double frac;
  final String text;
  final void Function(double) onFrac;
  final void Function(int) onStep;
  final bool centred;
  final bool dim;
  final Color? color;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    return Row(children: [
      IconBtn(Icons.remove_rounded, tooltip: 'Down one', filled: true, onTap: () => onStep(-1)),
      const SizedBox(width: 4),
      Expanded(
        child: LayoutBuilder(
          builder: (context, box) => GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) => onFrac(d.localPosition.dx / box.maxWidth),
            onHorizontalDragUpdate: (d) => onFrac(d.localPosition.dx / box.maxWidth),
            child: Container(
              height: 44,
              margin: const EdgeInsets.symmetric(vertical: 2),
              decoration: BoxDecoration(color: t.bg0, borderRadius: BorderRadius.circular(8), border: Border.all(color: t.line)),
              child: Stack(children: [
                Positioned.fill(child: CustomPaint(painter: _FillPainter(frac, centred, (color ?? t.accent).withValues(alpha: dim ? 0.25 : 0.35), color ?? t.accent))),
                Center(child: Text(text, maxLines: 1, style: t.num.copyWith(fontWeight: FontWeight.w600, color: dim ? t.text3 : t.text))),
              ]),
            ),
          ),
        ),
      ),
      const SizedBox(width: 4),
      IconBtn(Icons.add_rounded, tooltip: 'Up one', filled: true, onTap: () => onStep(1)),
    ]);
  }
}

class _FillPainter extends CustomPainter {
  _FillPainter(this.f, this.centred, this.fill, this.edge);
  final double f;
  final bool centred;
  final Color fill;
  final Color edge;
  @override
  void paint(Canvas c, Size s) {
    final from = centred ? 0.5 : 0.0;
    final a = min(from, f) * s.width;
    final b = max(from, f) * s.width;
    final r = RRect.fromRectAndRadius(Rect.fromLTRB(a, 0, b, s.height), const Radius.circular(7));
    c.drawRRect(r, Paint()..color = fill);
    c.drawRect(Rect.fromLTWH((f * s.width - 1).clamp(0, s.width - 2), 6, 2, s.height - 12), Paint()..color = edge);
    if (centred) c.drawRect(Rect.fromLTWH(s.width / 2, 0, 1, s.height), Paint()..color = edge.withValues(alpha: 0.3));
  }

  @override
  bool shouldRepaint(_FillPainter o) => o.f != f || o.fill != fill;
}

/// An enum's options as chips, the current one lit.
class Options extends StatelessWidget {
  const Options({super.key, required this.options, required this.value, required this.onPick, this.dense = false});
  final List<String> options;
  final int value;
  final void Function(int) onPick;
  final bool dense;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    return Wrap(spacing: 4, runSpacing: 0, children: [
      for (var k = 0; k < options.length; k++)
        Hover(
          onTap: () => onPick(k),
          builder: (_, h) => hitBox(Container(
            height: 44,
            padding: EdgeInsets.symmetric(horizontal: dense ? 10 : 14),
            decoration: BoxDecoration(
              color: k == value ? t.accentSoft : (h ? t.bg3 : t.bg2),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: k == value ? t.accentLine : t.line),
            ),
            child: Center(widthFactor: 1, child: Text(options[k], style: t.bodyM.copyWith(color: k == value ? t.text : t.text2))),
          )),
        ),
    ]);
  }
}

/// The right control for an item: chips for a choice, a bar for a number, a button for a sub-editor.
class ValueControl extends StatelessWidget {
  const ValueControl({super.key, required this.model, required this.item, this.dense = false});
  final EditorModel model;
  final Item item;
  final bool dense;
  @override
  Widget build(BuildContext context) {
    final m = model;
    final i = item;
    if (i.id == 'synthModeMenu') return Options(options: const ['Subtractive', 'FM', 'Ringmod'], value: m.synthMode(), onPick: m.setSynthMode, dense: dense);
    if (i.disp == Disp.enum_ && i.options.length <= 8 || i.disp == Disp.toggle) {
      final opts = i.disp == Disp.toggle ? const ['Off', 'On'] : (i.id.startsWith('osc') && i.id.endsWith('TypeMenu') && m.ring ? i.options.sublist(0, 7) : i.options);
      return Options(options: opts, value: m.v[i.id]!, onPick: (k) => m.set(i.id, k), dense: dense);
    }
    if (i.disp == Disp.enum_) {
      final opts = i.id.startsWith('osc') && i.id.endsWith('TypeMenu') && m.ring ? i.options.sublist(0, 7) : i.options;
      // As the shipped Editor: more than 12 choices is a menu, not chips.
      if (opts.length > 12) return Menu<int>(value: m.v[i.id]!, items: {for (var k = 0; k < opts.length; k++) k: opts[k]}, onChanged: (k) => m.set(i.id, k));
      return Options(options: opts, value: m.v[i.id]!, onPick: (k) => m.set(i.id, k), dense: true);
    }
    if (i.isAction) {
      return Align(
        alignment: Alignment.centerLeft,
        child: Btn(i.kind == Kind.dx7 ? 'Open the DX7 editor' : 'Open ${i.name.toLowerCase()}', icon: Icons.open_in_new_rounded, onTap: () {
          m.status = '${i.name}: its own sub-editor, not in this prototype';
          m.select(i.id);
        }),
      );
    }
    return ValueBar(
      frac: m.frac(i),
      text: m.fmt(i),
      centred: m.centred(i),
      dim: i.notInPreset,
      onFrac: (f) => m.setFrac(i.id, f),
      onStep: (d) => m.nudge(i.id, d),
    );
  }
}

/// The patch sources as chips. A tap patches the source to [item]; sources already patched to it
/// are lit, and those that can't patch to it are dimmed.
class SourceChips extends StatelessWidget {
  const SourceChips({super.key, required this.model, required this.item, required this.onPick, this.sources});
  final EditorModel model;
  final Item item;
  final void Function(String) onPick;
  final List<String>? sources;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    final list = sources ?? [for (final s in patchSources) s.$1];
    return Wrap(spacing: 4, children: [
      for (final s in list)
        () {
          final why = item.dest == null ? null : model.cantPatch(s, item);
          final on = item.dest != null && model.cableFor(s, item.dest!) != null;
          return Opacity(
            opacity: why == null ? 1 : 0.35,
            child: Hover(
              tooltip: why,
              onTap: () => onPick(s),
              builder: (_, h) => hitBox(Container(
                height: 44,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: on ? t.accentSoft : (h ? t.bg3 : t.bg2),
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(color: on ? t.accentLine : t.line),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Container(width: 8, height: 8, decoration: BoxDecoration(color: sourceColor(s), shape: BoxShape.circle)),
                  const SizedBox(width: 8),
                  Text(sourceLabel(s), style: t.bodyM.copyWith(color: on ? t.text : t.text2)),
                ]),
              )),
            ),
          );
        }(),
    ]);
  }
}

/// One colour per kind of source, muted so the accent stays the one loud colour.
Color sourceColor(String s) => switch (s) {
      String x when x.startsWith('envelope') => const Color(0xFF6FBF8E),
      String x when x.startsWith('lfo') => const Color(0xFF7FB7D9),
      'compressor' => const Color(0xFFD9B26F),
      _ => const Color(0xFFB59AD9),
    };

/// A cable's amount, polarity and a remove button.
class CableBar extends StatelessWidget {
  const CableBar({super.key, required this.model, required this.cable, this.compact = false});
  final EditorModel model;
  final Cable cable;
  final bool compact;
  @override
  Widget build(BuildContext context) {
    final c = cable;
    final bar = ValueBar(
      frac: (c.amount + 50) / 100,
      text: EditorModel.amount(c.amount),
      centred: true,
      color: sourceColor(c.source),
      onFrac: (f) => model.setAmount(c, (f * 100 - 50).round()),
      onStep: (d) => model.setAmount(c, c.amount + d),
    );
    final polarity = c.source == 'x' || c.source == 'y'
        ? const SizedBox()
        : Options(options: const ['Bipolar', 'Unipolar'], value: c.bipolar ? 0 : 1, onPick: (k) => model.setPolarity(c, k == 0), dense: true);
    final remove = IconBtn(Icons.delete_outline_rounded, tooltip: 'Remove the cable', onTap: () => model.removeCable(c));
    if (compact) return Row(children: [Expanded(child: bar), const SizedBox(width: 4), remove]);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      bar,
      const SizedBox(height: 8),
      Row(children: [Expanded(child: polarity), remove]),
    ]);
  }
}

/// "Env 2 → LPF Frequency   +18.00", a mini bar, tap to edit.
class CableRow extends StatelessWidget {
  const CableRow({super.key, required this.model, required this.cable, this.showDest = true, this.showSource = true});
  final EditorModel model;
  final Cable cable;
  final bool showDest;
  final bool showSource;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    final c = cable;
    final on = model.cableSource == c.source && model.item0?.dest == c.dest;
    return Hover(
      onTap: () => model.editCable(c),
      builder: (_, h) => Container(
        height: 48,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(color: on ? t.accentSoft : (h ? t.bg2 : Colors.transparent), borderRadius: BorderRadius.circular(6)),
        child: Row(children: [
          Container(width: 8, height: 8, decoration: BoxDecoration(color: sourceColor(c.source), shape: BoxShape.circle)),
          const SizedBox(width: 8),
          Expanded(
            child: Text.rich(
              TextSpan(children: [
                if (showSource) TextSpan(text: sourceLabel(c.source), style: t.bodyM),
                if (showSource && showDest) TextSpan(text: '  →  ', style: t.body.copyWith(color: t.text3)),
                if (showDest) TextSpan(text: model.destLabel(c.dest), style: t.body),
                if (!c.bipolar) TextSpan(text: '  unipolar', style: t.cap),
              ]),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          SizedBox(width: 48, height: 4, child: CustomPaint(painter: _FillPainter((c.amount + 50) / 100, true, sourceColor(c.source).withValues(alpha: 0.6), sourceColor(c.source)))),
          SizedBox(width: 64, child: Text(EditorModel.amount(c.amount), textAlign: TextAlign.right, style: t.numSmall.copyWith(color: t.text))),
        ]),
      ),
    );
  }
}

extension SelectedItem on EditorModel {
  Item? get item0 => itemsById[selected];
}

/// The audition keyboard. White and black keys are both at least 48 dp wide, so it shows as many
/// octaves as fit at that size, with buttons to move up and down.
class AuditionKeys extends StatefulWidget {
  const AuditionKeys({super.key, required this.model, this.height = 88});
  final EditorModel model;
  final double height;
  @override
  State<AuditionKeys> createState() => _AuditionKeysState();
}

class _AuditionKeysState extends State<AuditionKeys> {
  int base = 36; // C1, a bass's range
  static const _black = {1: 0, 3: 1, 6: 3, 8: 4, 10: 5};
  static const _whites = [0, 2, 4, 5, 7, 9, 11];
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    const whiteC = Color(0xFFD6D8DD);
    const blackC = Color(0xFF0D0E10);
    final lit = widget.model.lastNote;
    return Row(children: [
      Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        IconBtn(Icons.keyboard_arrow_up_rounded, tooltip: 'Octave up', onTap: base < 96 ? () => setState(() => base += 12) : null),
        IconBtn(Icons.keyboard_arrow_down_rounded, tooltip: 'Octave down', onTap: base > 0 ? () => setState(() => base -= 12) : null),
      ]),
      const SizedBox(width: 4),
      Expanded(
        child: LayoutBuilder(builder: (context, box) {
          // A black key is 0.6 of a white one: 80 dp white keys give 48 dp black ones.
          final octaves = (box.maxWidth / (7 * 80)).floor().clamp(1, 4);
          final count = octaves * 7 + 1;
          final w = box.maxWidth / count;
          final h = widget.height;
          return SizedBox(
            height: h,
            child: Stack(children: [
              Row(children: [
                for (var i = 0; i < count; i++)
                  () {
                    final note = base + (i ~/ 7) * 12 + _whites[i % 7];
                    return Expanded(
                      child: Hover(
                        onTap: () => widget.model.play(note),
                        builder: (_, hv) => Container(
                          margin: EdgeInsets.only(right: i == count - 1 ? 0 : 1),
                          alignment: Alignment.bottomCenter,
                          padding: const EdgeInsets.only(bottom: 4),
                          decoration: BoxDecoration(
                            color: lit == note ? t.accent : (hv ? Color.lerp(whiteC, t.accent, 0.35) : whiteC),
                            borderRadius: const BorderRadius.vertical(bottom: Radius.circular(4)),
                          ),
                          child: i % 7 == 0 ? Text(EditorModel.noteName(note), style: TextStyle(fontSize: 10, fontWeight: FontWeight.w500, color: Colors.black.withValues(alpha: 0.45))) : null,
                        ),
                      ),
                    );
                  }(),
              ]),
              for (var o = 0; o < octaves; o++)
                for (final e in _black.entries)
                  Positioned(
                    left: (o * 7 + e.value + 1) * w - w * 0.3,
                    width: w * 0.6,
                    top: 0,
                    height: h * 0.58,
                    child: Hover(
                      onTap: () => widget.model.play(base + o * 12 + e.key),
                      builder: (_, hv) => Container(
                        decoration: BoxDecoration(
                          color: lit == base + o * 12 + e.key ? t.accent : (hv ? Color.lerp(blackC, t.accent, 0.5) : blackC),
                          borderRadius: const BorderRadius.vertical(bottom: Radius.circular(3)),
                        ),
                      ),
                    ),
                  ),
            ]),
          );
        }),
      ),
    ]);
  }
}

/// A small arc gauge, drawn only: the synth panel's knob. Its value is set by tapping the tile and
/// using the edit strip, never by dragging the knob.
class KnobArc extends StatelessWidget {
  const KnobArc({super.key, required this.frac, this.centred = false, this.size = 30, this.on = false, this.mods = const []});
  final double frac;
  final bool centred;
  final double size;
  final bool on;
  final List<Color> mods; // a dot per cable into it
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    return SizedBox(width: size, height: size, child: CustomPaint(painter: _ArcPainter(frac, centred, on ? t.accent : t.text2, t.bg3, mods)));
  }
}

class _ArcPainter extends CustomPainter {
  _ArcPainter(this.f, this.centred, this.fg, this.bg, this.mods);
  final double f;
  final bool centred;
  final Color fg;
  final Color bg;
  final List<Color> mods;
  @override
  void paint(Canvas c, Size s) {
    final r = Rect.fromCircle(center: s.center(Offset.zero), radius: s.width / 2 - 3);
    const start = pi * 0.75;
    const sweep = pi * 1.5;
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    c.drawArc(r, start, sweep, false, p..color = bg);
    final from = centred ? 0.5 : 0.0;
    c.drawArc(r, start + sweep * min(from, f), sweep * (f - from).abs(), false, p..color = fg);
    for (var k = 0; k < mods.length; k++) {
      c.drawCircle(Offset(s.width / 2 - (mods.length - 1) * 3 + k * 6, s.height / 2), 2.4, Paint()..color = mods[k]);
    }
  }

  @override
  bool shouldRepaint(_ArcPainter o) => true;
}
