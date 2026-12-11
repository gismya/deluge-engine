// PROTOTYPE — throwaway. The design system of the v1 screens (prototype/screens, round 3), reused:
// its colour tokens for the one dark theme, its type scale on Inter and its components, with the
// Piece-only widgets dropped. The editor's own shared controls are in controls.dart.
//
// Rules (unchanged from v1): dark only, and sized for a finger on every platform, macOS included,
// because the app is used live. Every target is at least 48 dp and no action hides behind a hover.
// One accent colour; surfaces differ by a step of grey and a hairline border, never a shadow or a
// heavy card; spacing on a 4/8 grid; numbers in tabular figures.


import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';


// ---------------------------------------------------------------------------------------------
// Tokens

class Tk extends ThemeExtension<Tk> {
  const Tk({
    required this.bg0,
    required this.bg1,
    required this.bg2,
    required this.bg3,
    required this.line,
    required this.lineStrong,
    required this.text,
    required this.text2,
    required this.text3,
    required this.accent,
    required this.onAccent,
    required this.ok,
    required this.warn,
    required this.err,
  });

  final Color bg0; // the window
  final Color bg1; // panels
  final Color bg2; // hover, inset controls
  final Color bg3; // pressed, selected neutral
  final Color line;
  final Color lineStrong;
  final Color text;
  final Color text2;
  final Color text3;
  final Color accent;
  final Color onAccent;
  final Color ok;
  final Color warn;
  final Color err;

  static const night = Tk(
    bg0: Color(0xFF0D0E10),
    bg1: Color(0xFF131417),
    bg2: Color(0xFF1B1D21),
    bg3: Color(0xFF25282D),
    line: Color(0xFF23262B),
    lineStrong: Color(0xFF33373E),
    text: Color(0xFFEDEEF0),
    text2: Color(0xFFA3A7AF),
    text3: Color(0xFF6C717A),
    accent: Color(0xFF8E8CFF),
    onAccent: Color(0xFF0D0E10),
    ok: Color(0xFF4CC38A),
    warn: Color(0xFFE5A53A),
    err: Color(0xFFF2635F),
  );

  static Tk of(BuildContext context) => Theme.of(context).extension<Tk>()!;

  // Sizes. Nothing you can press is smaller than 48 dp, see [hitBox].
  double get top => 56; // the top bar
  double get bar => 72; // a toolbar under it
  double get row => 48; // a row in a list or a table
  double get ctl => 44; // a button as drawn; its hit area is 48

  /// The accent as a tint for selected rows.
  Color get accentSoft => accent.withValues(alpha: 0.14);
  Color get accentLine => accent.withValues(alpha: 0.55);

  static const _tab = [FontFeature.tabularFigures()];

  TextStyle get body => TextStyle(fontSize: 14, height: 20 / 14, fontWeight: FontWeight.w400, color: text);
  TextStyle get bodyM => body.copyWith(fontWeight: FontWeight.w500);
  TextStyle get small => TextStyle(fontSize: 13, height: 17 / 13, fontWeight: FontWeight.w400, color: text2);
  TextStyle get cap => TextStyle(fontSize: 12, height: 16 / 12, fontWeight: FontWeight.w500, color: text3);
  TextStyle get label => TextStyle(fontSize: 11, height: 14 / 11, fontWeight: FontWeight.w600, letterSpacing: 0.7, color: text3);
  TextStyle get title => TextStyle(fontSize: 16, height: 22 / 16, fontWeight: FontWeight.w600, color: text);
  TextStyle get display => TextStyle(fontSize: 22, height: 28 / 22, fontWeight: FontWeight.w600, letterSpacing: -0.3, color: text);
  TextStyle get num => body.copyWith(fontFeatures: _tab);
  TextStyle get numSmall => small.copyWith(fontFeatures: _tab);

  @override
  Tk copyWith() => this;
  @override
  Tk lerp(Tk? other, double t) => this;
}

/// The one theme. Its density is pinned, so macOS gets the same finger-sized controls as a tablet.
ThemeData buildTheme() {
  const t = Tk.night;
  final scheme = ColorScheme.fromSeed(seedColor: t.accent, brightness: Brightness.dark).copyWith(
    primary: t.accent,
    onPrimary: t.onAccent,
    surface: t.bg1,
    onSurface: t.text,
    outline: t.lineStrong,
    outlineVariant: t.line,
    error: t.err,
  );
  return ThemeData(
    brightness: Brightness.dark,
    colorScheme: scheme,
    fontFamily: 'Inter',
    visualDensity: VisualDensity.standard,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    scaffoldBackgroundColor: t.bg0,
    canvasColor: t.bg1,
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    hoverColor: t.bg2,
    dividerColor: t.line,
    extensions: const [t],
    textTheme: Typography.englishLike2021.apply(fontFamily: 'Inter', bodyColor: t.text, displayColor: t.text),
    textSelectionTheme: TextSelectionThemeData(cursorColor: t.accent, selectionColor: t.accent.withValues(alpha: 0.3)),
    tooltipTheme: TooltipThemeData(
      waitDuration: const Duration(milliseconds: 500),
      decoration: BoxDecoration(color: t.bg3, borderRadius: BorderRadius.circular(6)),
      textStyle: TextStyle(fontSize: 13, color: t.text, fontFamily: 'Inter'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: t.bg2,
      elevation: 6,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8), side: BorderSide(color: t.lineStrong)),
      textStyle: t.body,
      menuPadding: const EdgeInsets.symmetric(vertical: 4),
    ),
    scrollbarTheme: ScrollbarThemeData(
      thickness: const WidgetStatePropertyAll(6),
      radius: const Radius.circular(3),
      thumbColor: WidgetStatePropertyAll(t.text3.withValues(alpha: 0.35)),
    ),
  );
}

// ---------------------------------------------------------------------------------------------
// Primitives

/// A tap target. [builder] gets whether a mouse pointer is over it, which may only change a shade:
/// nothing may appear on hover alone, because a finger never hovers.
class Hover extends StatefulWidget {
  const Hover({super.key, required this.builder, this.onTap, this.tooltip});
  final Widget Function(BuildContext context, bool hovered) builder;
  final VoidCallback? onTap;
  final String? tooltip;
  @override
  State<Hover> createState() => _HoverState();
}

class _HoverState extends State<Hover> {
  bool over = false;
  bool focused = false;
  @override
  Widget build(BuildContext context) {
    // Every target is keyboard-reachable too: Tab moves to it, Enter or Space activates it.
    Widget w = FocusableActionDetector(
      enabled: widget.onTap != null,
      onShowFocusHighlight: (v) => setState(() => focused = v),
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
          widget.onTap?.call();
          return null;
        }),
      },
      child: MouseRegion(
        cursor: widget.onTap != null ? SystemMouseCursors.click : MouseCursor.defer,
        onEnter: (_) => setState(() => over = true),
        onExit: (_) => setState(() => over = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Container(
            foregroundDecoration: focused ? BoxDecoration(borderRadius: BorderRadius.circular(8), border: Border.all(color: Tk.of(context).accent, width: 2)) : null,
            child: widget.builder(context, (over || focused) && widget.onTap != null),
          ),
        ),
      ),
    );
    if (widget.tooltip != null) w = Tooltip(message: widget.tooltip!, child: w);
    return w;
  }
}

/// Gives [child] a hit area of at least 48 x 48 dp without drawing it any bigger.
Widget hitBox(Widget child) => ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
      child: Center(widthFactor: 1, heightFactor: 1, child: child),
    );

/// A 1 px line.
class Hr extends StatelessWidget {
  const Hr({super.key});
  @override
  Widget build(BuildContext context) => Container(height: 1, color: Tk.of(context).line);
}

class Vr extends StatelessWidget {
  const Vr({super.key, this.height});
  final double? height;
  @override
  Widget build(BuildContext context) => Container(width: 1, height: height, color: Tk.of(context).line);
}

/// An upper-case section label.
class Label extends StatelessWidget {
  const Label(this.text, {super.key, this.color});
  final String text;
  final Color? color;
  @override
  Widget build(BuildContext context) =>
      Text(text.toUpperCase(), maxLines: 1, overflow: TextOverflow.ellipsis, style: Tk.of(context).label.copyWith(color: color));
}

/// A small tag. [accent] tints it.
class Tag extends StatelessWidget {
  const Tag(this.text, {super.key, this.accent = false, this.color});
  final String text;
  final bool accent;
  final Color? color;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    final c = color ?? (accent ? t.accent : t.text2);
    return Container(
      height: 22,
      padding: const EdgeInsets.symmetric(horizontal: 7),
      decoration: BoxDecoration(
        color: accent || color != null ? c.withValues(alpha: 0.14) : t.bg2,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Center(
        widthFactor: 1,
        child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, height: 1.2, fontWeight: FontWeight.w500, color: c)),
      ),
    );
  }
}

enum BtnKind { primary, secondary, ghost }

class Btn extends StatelessWidget {
  const Btn(this.text, {super.key, this.icon, this.kind = BtnKind.secondary, this.onTap, this.tooltip});
  final String text;
  final IconData? icon;
  final BtnKind kind;
  final VoidCallback? onTap;
  final String? tooltip;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    final primary = kind == BtnKind.primary;
    return Opacity(
      opacity: onTap == null ? 0.4 : 1,
      child: Hover(
        onTap: onTap,
        tooltip: tooltip,
        builder: (_, h) {
          final bg = switch (kind) {
            BtnKind.primary => h ? Color.lerp(t.accent, Colors.white, 0.12)! : t.accent,
            BtnKind.secondary => h ? t.bg3 : t.bg2,
            BtnKind.ghost => h ? t.bg2 : Colors.transparent,
          };
          final fg = primary ? t.onAccent : (kind == BtnKind.ghost && !h ? t.text2 : t.text);
          return hitBox(Container(
            height: t.ctl,
            padding: EdgeInsets.only(left: icon != null ? 12 : 16, right: 16),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(8),
              border: kind == BtnKind.secondary ? Border.all(color: t.lineStrong.withValues(alpha: 0.7)) : null,
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (icon != null) ...[Icon(icon, size: 20, color: fg), const SizedBox(width: 8)],
              Text(text, maxLines: 1, style: t.bodyM.copyWith(color: fg, fontWeight: primary ? FontWeight.w600 : FontWeight.w500)),
            ]),
          ));
        },
      ),
    );
  }
}

/// An icon button: drawn 44 dp, hit at 48. [filled] gives it the secondary button's surface.
class IconBtn extends StatelessWidget {
  const IconBtn(this.icon, {super.key, this.onTap, this.tooltip, this.active = false, this.color, this.filled = false});
  final IconData icon;
  final VoidCallback? onTap;
  final String? tooltip;
  final bool active;
  final Color? color;
  final bool filled;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    return Opacity(
      opacity: onTap == null ? 0.35 : 1,
      child: Hover(
        onTap: onTap,
        tooltip: tooltip,
        builder: (_, h) => hitBox(Container(
          width: t.ctl,
          height: t.ctl,
          decoration: BoxDecoration(
            color: filled ? (h ? t.bg3 : t.bg2) : (h ? t.bg3 : Colors.transparent),
            borderRadius: BorderRadius.circular(8),
            border: filled ? Border.all(color: t.lineStrong.withValues(alpha: 0.7)) : null,
          ),
          child: Icon(icon, size: 22, color: color ?? (active ? t.accent : (h ? t.text : t.text2))),
        )),
      ),
    );
  }
}

/// A segmented control, 52 dp high so each segment is a 48 dp target.
class Seg<T> extends StatelessWidget {
  const Seg({super.key, required this.items, required this.value, required this.onChanged, this.expand = false});
  final Map<T, String> items;
  final T value;
  final void Function(T) onChanged;
  final bool expand;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    final cells = [
      for (final e in items.entries)
        Hover(
          onTap: () => onChanged(e.key),
          builder: (_, h) {
            final on = e.key == value;
            return Container(
              constraints: const BoxConstraints(minWidth: 72),
              padding: const EdgeInsets.symmetric(horizontal: 18),
              decoration: BoxDecoration(
                color: on ? t.bg3 : Colors.transparent,
                borderRadius: BorderRadius.circular(7),
                border: Border.all(color: on ? t.lineStrong.withValues(alpha: 0.6) : Colors.transparent),
              ),
              child: Center(
                widthFactor: 1,
                child: Text(e.value, maxLines: 1, style: t.bodyM.copyWith(color: on || h ? t.text : t.text2)),
              ),
            );
          },
        ),
    ];
    return Container(
      height: 52,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(color: t.bg0, borderRadius: BorderRadius.circular(9), border: Border.all(color: t.line)),
      child: Row(
        mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [for (final c in cells) expand ? Expanded(child: c) : c],
      ),
    );
  }
}

/// A search field.
class SearchField extends StatelessWidget {
  const SearchField({super.key, this.controller, this.focusNode, required this.hint, this.onChanged});
  final TextEditingController? controller;
  final FocusNode? focusNode;
  final String hint;
  final void Function(String)? onChanged;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(color: t.bg0, borderRadius: BorderRadius.circular(8), border: Border.all(color: t.line)),
      child: Row(children: [
        Icon(Icons.search, size: 20, color: t.text3),
        const SizedBox(width: 8),
        Expanded(
          child: TextField(
            controller: controller,
            focusNode: focusNode,
            onChanged: onChanged,
            style: t.body,
            cursorWidth: 1.2,
            decoration: InputDecoration.collapsed(hintText: hint, hintStyle: t.body.copyWith(color: t.text3)),
          ),
        ),
      ]),
    );
  }
}

/// A dropdown that looks like a secondary button.
class Menu<T> extends StatelessWidget {
  const Menu({super.key, required this.value, required this.items, required this.onChanged, this.label, this.icon});
  final T value;
  final Map<T, String> items;
  final void Function(T) onChanged;
  final String? label;
  final IconData? icon;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    return PopupMenuButton<T>(
      tooltip: '',
      position: PopupMenuPosition.under,
      onSelected: onChanged,
      itemBuilder: (_) => [
        for (final e in items.entries)
          PopupMenuItem<T>(
            value: e.key,
            height: 48,
            child: Row(children: [
              SizedBox(width: 28, child: e.key == value ? Icon(Icons.check, size: 18, color: t.accent) : null),
              Text(e.value, style: t.body),
            ]),
          ),
      ],
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: hitBox(Container(
          height: 48,
          padding: const EdgeInsets.only(left: 14, right: 10),
          decoration: BoxDecoration(
            color: t.bg2,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: t.lineStrong.withValues(alpha: 0.7)),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (icon != null) ...[Icon(icon, size: 18, color: t.text2), const SizedBox(width: 8)],
            if (label != null) ...[Text(label!, style: t.small.copyWith(color: t.text3)), const SizedBox(width: 8)],
            Text(items[value] ?? '$value', maxLines: 1, style: t.bodyM),
            const SizedBox(width: 4),
            Icon(Icons.unfold_more, size: 18, color: t.text3),
          ]),
        )),
      ),
    );
  }
}

/// Global key bindings. Plain keys are ignored while a text field has the focus.
class Keys extends StatefulWidget {
  const Keys({super.key, required this.bindings, required this.child});
  final Map<SingleActivator, VoidCallback> bindings;
  final Widget child;
  @override
  State<Keys> createState() => _KeysState();
}

class _KeysState extends State<Keys> {
  bool _onKey(KeyEvent e) {
    if (e is! KeyDownEvent) return false;
    final typing = FocusManager.instance.primaryFocus?.context?.widget is EditableText;
    final kb = HardwareKeyboard.instance;
    for (final b in widget.bindings.entries) {
      final a = b.key;
      if (a.trigger != e.logicalKey || a.meta != kb.isMetaPressed || a.shift != kb.isShiftPressed) continue;
      // While typing, only the keys a text field doesn't use get through.
      const free = [LogicalKeyboardKey.escape, LogicalKeyboardKey.arrowUp, LogicalKeyboardKey.arrowDown, LogicalKeyboardKey.enter];
      if (typing && !a.meta && !free.contains(a.trigger)) continue;
      b.value();
      return true;
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

// ---------------------------------------------------------------------------------------------
// Meters and keys

/// A level meter of small segments: voices sounding on a channel, or the Engine's total.
class Meter extends StatelessWidget {
  const Meter({super.key, required this.value, this.segments = 8, this.max = 8, this.height = 10});
  final int value;
  final int segments;
  final int max;
  final double height;
  @override
  Widget build(BuildContext context) {
    final t = Tk.of(context);
    final lit = (value / max * segments).ceil().clamp(0, segments);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      for (var i = 0; i < segments; i++)
        Container(
          width: 3,
          height: height,
          margin: const EdgeInsets.only(right: 2),
          decoration: BoxDecoration(
            color: i < lit ? (i >= segments - 2 ? t.warn : t.accent) : t.bg3,
            borderRadius: BorderRadius.circular(1),
          ),
        ),
    ]);
  }
}
