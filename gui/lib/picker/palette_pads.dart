import 'package:deluge_engine_gui/model/piece_slots.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

/// A Part's or lane's Palette as pads, each with its share of re-rolls, and
/// a Re-roll button that picks by weight (spec §6.3, §8). A tap on a pad
/// picks it ([onPick]), and the caller auditions it.
class PalettePads extends StatelessWidget {
  const PalettePads({
    super.key,
    required this.slot,
    required this.current,
    required this.onPick,
    required this.onReroll,
    this.auditioning,
    this.perRow = 2,
  });

  final PieceSlot slot;
  final String? current;
  final void Function(String path) onPick;
  final VoidCallback onReroll;

  /// The sound being auditioned, which shows a speaker.
  final String? auditioning;

  /// Pads in a row: 2 beside the screen, 4 under it.
  final int perRow;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final palette = slot.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const SectionLabel('Palette'),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'share of re-rolls',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.cap,
                ),
              ),
              AppButton(
                'Re-roll',
                key: const ValueKey('palette-reroll'),
                icon: Icons.casino_outlined,
                tooltip: 'Re-roll from the Palette  (R)',
                onTap: palette.isEmpty ? null : onReroll,
              ),
            ],
          ),
          const SizedBox(height: 4),
          if (palette.isEmpty) Text('This row has no Palette.', style: t.small),
          for (var i = 0; i < palette.length; i += perRow)
            Padding(
              padding: EdgeInsets.only(top: i == 0 ? 0 : 8),
              child: Row(
                children: [
                  for (var j = i; j < i + perRow; j++) ...[
                    if (j > i) const SizedBox(width: 8),
                    Expanded(
                      child: j < palette.length
                          ? _Pad(
                              key: ValueKey('palette-pad-${palette[j].path}'),
                              entry: palette[j],
                              total: slot.totalWeight,
                              on: palette[j].path == current,
                              playing: palette[j].path == auditioning,
                              onTap: () => onPick(palette[j].path),
                            )
                          : const SizedBox.shrink(),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _Pad extends StatelessWidget {
  const _Pad({
    super.key,
    required this.entry,
    required this.total,
    required this.on,
    required this.playing,
    required this.onTap,
  });

  final pb.PaletteEntry entry;
  final int total;
  final bool on;
  final bool playing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final (number, title) = splitSoundName(entry.path);
    final share = total > 0 ? entry.weight / total : 0.0;
    return HoverBox(
      onTap: onTap,
      builder: (_, hovered) => Container(
        height: 84,
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        decoration: BoxDecoration(
          color: on ? t.accentSoft : (hovered ? t.bg3 : t.bg2),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: on ? t.accent : (hovered ? t.lineStrong : t.line),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.bodyM,
                  ),
                ),
                if (playing)
                  Icon(Icons.volume_up_rounded, size: 16, color: t.accent)
                else if (on)
                  Icon(Icons.check_rounded, size: 16, color: t.accent),
              ],
            ),
            Text(
              number ?? soundKind(entry.path),
              maxLines: 1,
              style: t.numSmall.copyWith(fontSize: 12, color: t.text3),
            ),
            const Spacer(),
            Row(
              children: [
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: LinearProgressIndicator(
                      value: share,
                      minHeight: 4,
                      backgroundColor: t.lineStrong,
                      color: on ? t.accent : t.text3,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${(100 * share).round()}%',
                  style: t.numSmall.copyWith(
                    fontSize: 12,
                    color: on ? t.text : t.text3,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The picker, closed (spec §8): the whole strip opens it. A 64 dp rail on
/// the right of a wide screen, a 64 dp bar along the bottom of a narrow one.
/// It still names the selected row and its sound.
class PickerClosed extends StatelessWidget {
  const PickerClosed({
    super.key,
    required this.rowName,
    required this.sound,
    required this.onOpen,
    this.narrow = false,
  });

  final String? rowName;
  final String? sound;
  final VoidCallback onOpen;
  final bool narrow;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final part = SectionLabel(rowName ?? 'Nothing selected', color: t.text2);
    final s = sound;
    final name = s == null
        ? const SizedBox.shrink()
        : SoundName(s, showNumber: false, style: t.bodyM);
    return HoverBox(
      key: const ValueKey('picker-closed'),
      tooltip: 'Open the picker  (↵)',
      onTap: onOpen,
      builder: (_, hovered) => Container(
        width: narrow ? null : 64,
        height: narrow ? 64 : null,
        color: hovered ? t.bg2 : t.bg1,
        child: narrow
            ? Padding(
                padding: const EdgeInsets.only(left: 16, right: 8),
                child: Row(
                  children: [
                    part,
                    const SizedBox(width: 10),
                    Expanded(child: name),
                    const SizedBox(width: 12),
                    AppButton(
                      'Change sound',
                      icon: Icons.keyboard_arrow_up_rounded,
                      onTap: onOpen,
                    ),
                    const SizedBox(width: 8),
                  ],
                ),
              )
            : Column(
                children: [
                  const SizedBox(height: 8),
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: t.bg2,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: t.lineStrong.withValues(alpha: 0.7),
                      ),
                    ),
                    child: Icon(
                      Icons.library_music_outlined,
                      size: 22,
                      color: t.text,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Expanded(
                    child: RotatedBox(
                      quarterTurns: 1,
                      child: Row(
                        children: [
                          Text(
                            'Change sound',
                            style: t.bodyM.copyWith(color: t.text2),
                          ),
                          const SizedBox(width: 16),
                          part,
                          const SizedBox(width: 10),
                          Flexible(child: name),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
              ),
      ),
    );
  }
}
