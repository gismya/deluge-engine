import 'dart:math' as math;

import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

/// Whether MIDI [note] is a black key.
bool isBlackKey(int note) => const {1, 3, 6, 8, 10}.contains(note % 12);

/// Note name with octave, where 60 is C4.
String noteName(int note) {
  const names = [
    'C',
    'C#',
    'D',
    'D#',
    'E',
    'F',
    'F#',
    'G',
    'G#',
    'A',
    'A#',
    'B',
  ];
  return '${names[note % 12]}${note ~/ 12 - 1}';
}

/// A piano that plays on a MIDI channel: a key sends a note on when touched
/// and a note off when let go, through [onNote] (spec §7.4).
///
/// It shows as many white keys from [lowNote] as fit at [minWhiteWidth] each.
/// Black keys are at least 48 dp wide and tall, so every key is a 48 dp
/// target (spec §8).
class AuditionKeyboard extends StatefulWidget {
  const AuditionKeyboard({
    super.key,
    required this.channel,
    required this.onNote,
    this.lowNote = 48,
    this.enabled = true,
    this.height = 96,
    this.minWhiteWidth = 72,
  });

  final int channel;
  final void Function(int channel, int note, bool on) onNote;

  /// The lowest key, a white one.
  final int lowNote;
  final bool enabled;
  final double height;
  final double minWhiteWidth;

  static const double minBlackWidth = 48;

  /// The height of a white key's own strip below the black keys: a 48 dp
  /// hit area (spec §8).
  static const double whiteStripHeight = 48;

  @override
  State<AuditionKeyboard> createState() => _AuditionKeyboardState();
}

class _AuditionKeyboardState extends State<AuditionKeyboard> {
  /// Held notes by pointer, with the channel each went out on.
  final Map<int, (int, int)> _held = {};

  void _down(int pointer, int note) {
    if (!widget.enabled) return;
    _up(pointer);
    setState(() => _held[pointer] = (widget.channel, note));
    widget.onNote(widget.channel, note, true);
  }

  void _up(int pointer) {
    final held = _held.remove(pointer);
    if (held == null) return;
    if (mounted) setState(() {});
    widget.onNote(held.$1, held.$2, false);
  }

  void _releaseAll() {
    for (final p in _held.keys.toList()) {
      _up(p);
    }
  }

  @override
  void didUpdateWidget(AuditionKeyboard old) {
    super.didUpdateWidget(old);
    // A note never hangs on a channel the keyboard no longer plays.
    if (old.channel != widget.channel ||
        old.lowNote != widget.lowNote ||
        !widget.enabled) {
      _releaseAll();
    }
  }

  @override
  void dispose() {
    for (final held in _held.values) {
      widget.onNote(held.$1, held.$2, false);
    }
    _held.clear();
    super.dispose();
  }

  Widget _key(int note, Widget child) => Listener(
    key: ValueKey('key-$note'),
    behavior: HitTestBehavior.opaque,
    onPointerDown: (e) => _down(e.pointer, note),
    onPointerUp: (e) => _up(e.pointer),
    onPointerCancel: (e) => _up(e.pointer),
    child: child,
  );

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    const whiteC = Color(0xFFD6D8DD);
    const blackC = Color(0xFF0D0E10);
    final lit = {for (final h in _held.values) h.$2};
    final low = isBlackKey(widget.lowNote)
        ? widget.lowNote - 1
        : widget.lowNote;

    return LayoutBuilder(
      builder: (context, box) {
        final fit = (box.maxWidth / widget.minWhiteWidth).floor().clamp(1, 52);
        // No key above MIDI's top note, 127 (a white key, G9): the keys
        // widen instead.
        final whites = <int>[];
        for (var n = low; whites.length < fit && n <= 127; n++) {
          if (!isBlackKey(n)) whites.add(n);
        }
        final count = whites.length;
        final w = box.maxWidth / count;
        const minBlack = AuditionKeyboard.minBlackWidth;
        final bw = math.max(minBlack, math.min(w * 0.6, w - 8));
        final bh = math.max(
          minBlack,
          widget.height - AuditionKeyboard.whiteStripHeight,
        );
        return Opacity(
          opacity: widget.enabled ? 1 : 0.4,
          child: IgnorePointer(
            ignoring: !widget.enabled,
            child: SizedBox(
              height: widget.height,
              child: Stack(
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < count; i++)
                        Expanded(
                          child: _key(
                            whites[i],
                            Container(
                              margin: EdgeInsets.only(
                                right: i == count - 1 ? 0 : 1,
                              ),
                              alignment: Alignment.bottomCenter,
                              padding: const EdgeInsets.only(bottom: 4),
                              decoration: BoxDecoration(
                                color: lit.contains(whites[i])
                                    ? t.accent
                                    : whiteC,
                                borderRadius: const BorderRadius.vertical(
                                  bottom: Radius.circular(4),
                                ),
                              ),
                              child: whites[i] % 12 == 0
                                  ? Text(
                                      noteName(whites[i]),
                                      style: TextStyle(
                                        fontFamily: 'Inter',
                                        fontSize: 10,
                                        fontWeight: FontWeight.w500,
                                        color: Colors.black.withValues(
                                          alpha: 0.45,
                                        ),
                                      ),
                                    )
                                  : null,
                            ),
                          ),
                        ),
                    ],
                  ),
                  for (var i = 0; i < count - 1; i++)
                    if (isBlackKey(whites[i] + 1))
                      Positioned(
                        left: (i + 1) * w - bw / 2,
                        width: bw,
                        top: 0,
                        height: bh,
                        child: _key(
                          whites[i] + 1,
                          Container(
                            decoration: BoxDecoration(
                              color: lit.contains(whites[i] + 1)
                                  ? Color.lerp(blackC, t.accent, 0.6)
                                  : blackC,
                              borderRadius: const BorderRadius.vertical(
                                bottom: Radius.circular(3),
                              ),
                            ),
                          ),
                        ),
                      ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
