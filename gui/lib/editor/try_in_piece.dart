import 'dart:async';

import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

/// The preset bar's Try in a Piece (spec-v2 §11.10): a menu of the current
/// Piece's Synth Parts under the genre's name. Disabled, with the reason,
/// when there is no Piece. What a try does next shows in [TryStrip].
class TryInPieceButton extends StatelessWidget {
  const TryInPieceButton({super.key, required this.model, required this.short});

  final AppModel model;

  /// "Try in Piece" instead of "Try in a Piece", for a narrow bar.
  final bool short;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    builder: (context, _) {
      final text = short ? 'Try in Piece' : 'Try in a Piece';
      final reason = model.tryUnavailableReason;
      if (reason == null) return _TryMenu(model: model, text: text);
      return AppButton(
        text,
        key: const ValueKey('editor-try'),
        icon: Icons.queue_music_rounded,
        tooltip: reason,
      );
    },
  );
}

/// The newest try, under the preset bar (spec-v2 §11.10): which Part plays
/// the sound, "Rendering…", then Open in Piece (a link to Compare) and Try
/// again. Nothing while the editor's sound has no try.
class TryStrip extends StatelessWidget {
  const TryStrip({super.key, required this.model});

  final AppModel model;

  /// Its height, without the line under it.
  static const double height = 60;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    builder: (context, _) {
      final t = model.tryState;
      if (t == null) return const SizedBox.shrink();
      final tk = AppTokens.of(context);
      final part = model.slotName(t.partKey);
      final name = model.editor.name;
      final what = t.rendering && t.waitsForPiece
          ? 'The Piece first, then $part plays $name in B'
          : t.late
          ? '$part plays $name, but a newer render took B'
          : '$part plays $name in B';
      final actions = <Widget>[
        if (t.rendering)
          _Rendering(progress: model.tryProgress)
        else ...[
          if (t.failure != null)
            Tag(
              'Render failed',
              key: const ValueKey('try-failed'),
              color: tk.err,
            )
          else if (t.late)
            Tag('Not in B', key: const ValueKey('try-late'), color: tk.warn)
          else
            AppButton(
              'Open in Piece',
              key: const ValueKey('try-open-piece'),
              icon: Icons.arrow_outward_rounded,
              kind: BtnKind.primary,
              tooltip: 'Compare A with B on the Piece screen',
              onTap: model.openTryInPiece,
            ),
          const SizedBox(width: 8),
          AppButton(
            'Try again',
            key: const ValueKey('try-again'),
            icon: Icons.refresh_rounded,
            tooltip: 'Render B again with the sound as it is now',
            onTap: model.tryUnavailableReason == null
                ? () => unawaited(model.tryAgain())
                : null,
          ),
        ],
      ];
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            key: const ValueKey('try-strip'),
            height: height,
            color: tk.bg1,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Icon(Icons.queue_music_rounded, size: 20, color: tk.accent),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    'Try in a Piece  ·  $what',
                    key: const ValueKey('try-what'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: tk.bodyM,
                  ),
                ),
                const SizedBox(width: 12),
                ...actions,
              ],
            ),
          ),
          const Hr(),
        ],
      );
    },
  );
}

/// The button and its menu: the genre's name, then a row per Synth Part
/// with its working pick.
class _TryMenu extends StatelessWidget {
  const _TryMenu({required this.model, required this.text});

  final AppModel model;
  final String text;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final genre = model.activeGenre?.name ?? '';
    return PopupMenuButton<String>(
      key: const ValueKey('editor-try'),
      tooltip: "Play this sound as a Part's pick in the Piece",
      position: PopupMenuPosition.under,
      onSelected: (key) => unawaited(model.tryInPiece(key)),
      itemBuilder: (_) => [
        PopupMenuItem<String>(
          key: const ValueKey('try-header'),
          enabled: false,
          height: 52,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                genre,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.bodyM.copyWith(color: t.text),
              ),
              const SizedBox(height: 2),
              Text(
                'Play this sound as the pick for',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.cap,
              ),
            ],
          ),
        ),
        for (final s in model.tryParts)
          PopupMenuItem<String>(
            key: ValueKey('try-part-${s.key}'),
            value: s.key,
            height: 48,
            child: Row(
              children: [
                SizedBox(
                  width: 96,
                  child: Text(
                    s.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.bodyM,
                  ),
                ),
                Flexible(
                  child: Text(
                    _pickText(model.picks[s.key]),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.body.copyWith(color: t.text2),
                  ),
                ),
              ],
            ),
          ),
      ],
      // The menu takes the tap; the button only shows.
      child: IgnorePointer(
        child: AppButton(text, icon: Icons.queue_music_rounded, onTap: () {}),
      ),
    );
  }

  static String _pickText(String? pick) =>
      pick == null ? 'Rolls from its Palette' : shortSoundName(pick);
}

/// A try's render under way: a small ring that fills, and "Rendering…".
class _Rendering extends StatelessWidget {
  const _Rendering({required this.progress});

  final double? progress;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return Container(
      key: const ValueKey('try-rendering'),
      height: t.ctl,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: t.bg2,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(
              value: progress,
              strokeWidth: 2,
              color: t.accent,
              backgroundColor: t.bg3,
            ),
          ),
          const SizedBox(width: 8),
          Text('Rendering…', style: t.bodyM),
        ],
      ),
    );
  }
}
