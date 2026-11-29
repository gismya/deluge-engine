import 'package:deluge_engine_gui/ui/tokens.dart';
import 'package:material_ui/material_ui.dart';

/// A Render's peak voice count (spec §8, §10): "16 voices". When it is
/// [over] the user's threshold it is highlighted, and [note] (if given)
/// follows it in the same colour, cut to fit.
class PeakVoices extends StatelessWidget {
  const PeakVoices({
    super.key,
    required this.count,
    this.over = false,
    this.note,
    this.tooltip,
    this.compact = false,
  });

  final int count;
  final bool over;
  final String? note;
  final String? tooltip;

  /// Without the icon, for a narrow card.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final fg = over ? t.warn : t.text3;
    final style = t.cap.copyWith(
      color: fg,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final chip = Container(
      height: 18,
      padding: EdgeInsets.symmetric(horizontal: over ? 4 : 0),
      decoration: over
          ? BoxDecoration(
              color: t.warn.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(4),
            )
          : null,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!compact) ...[
            Icon(
              over ? Icons.warning_amber_rounded : Icons.layers_outlined,
              size: 13,
              color: fg,
            ),
            const SizedBox(width: 3),
          ],
          Flexible(
            child: Text(
              '$count voices',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
        ],
      ),
    );
    final row = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Alone it gives way to a narrow card; with a note the note does.
        if (note == null) Flexible(child: chip) else chip,
        if (note != null) ...[
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              note!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
        ],
      ],
    );
    return tooltip == null ? row : Tooltip(message: tooltip, child: row);
  }
}
