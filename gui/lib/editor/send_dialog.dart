import 'dart:async';

import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/model/send_flow.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

/// Sends the Editor sound's saved file to the Deluge (spec-v2 §11.11). A
/// clash asks Replace or Keep both, then sends again with the answer.
/// Progress, "Sent" and errors show in the preset bar and the status line.
Future<void> sendToDeluge(BuildContext context, AppModel model) async {
  final send = model.delugeSend;
  final first = await send.send();
  if (first.end != FlowEnd.clash || !context.mounted) return;
  final answer = await showDialog<pb.SendToDeluge_OnClash>(
    context: context,
    builder: (context) => SendClashDialog(path: first.path),
  );
  if (answer == null) {
    send.notSent(first.path);
    return;
  }
  await send.send(resend: first, onClash: answer);
}

/// "`<path>` is already on the Deluge": Replace, Keep both or Cancel
/// (spec-v2 §7.2 step 2). Pops the answer, or null for Cancel.
class SendClashDialog extends StatelessWidget {
  const SendClashDialog({super.key, required this.path});

  /// The card path the Deluge already has.
  final String path;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return AlertDialog(
      key: const ValueKey('send-clash'),
      backgroundColor: t.bg1,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: t.lineStrong),
      ),
      title: Text('$path is already on the Deluge', style: t.title),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Text(
          "Replace overwrites the Deluge's file. Keep both sends this one "
          'under a new name, with " 2", " 3" … added.',
          style: t.small,
        ),
      ),
      actions: [
        AppButton(
          'Cancel',
          key: const ValueKey('send-clash-cancel'),
          kind: BtnKind.ghost,
          onTap: () => Navigator.of(context).pop(),
        ),
        AppButton(
          'Keep both',
          key: const ValueKey('send-clash-keep-both'),
          onTap: () =>
              Navigator.of(context).pop(pb.SendToDeluge_OnClash.KEEP_BOTH),
        ),
        AppButton(
          'Replace',
          key: const ValueKey('send-clash-replace'),
          kind: BtnKind.primary,
          onTap: () =>
              Navigator.of(context).pop(pb.SendToDeluge_OnClash.REPLACE),
        ),
      ],
    );
  }
}

/// The preset bar's Send to Deluge (spec-v2 §11.11): the button, and a
/// short progress indicator in its place while a send runs. "Sent" is
/// [SentTag], beside the file.
class SendButton extends StatelessWidget {
  const SendButton({super.key, required this.model, required this.short});

  final AppModel model;

  /// "Send" instead of "Send to Deluge", for a narrow bar.
  final bool short;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model.delugeSend,
    builder: (context, _) {
      final send = model.delugeSend;
      final e = model.editor;
      if (send.busy) return _Sending(progress: send.progress, short: short);
      final String tooltip;
      if (e.sourcePath.isEmpty) {
        tooltip = 'Save the sound first: Send sends its file';
      } else if (e.edited) {
        tooltip = 'Send the saved file, without the unsaved edits';
      } else {
        tooltip = 'Send ${e.sourcePath} to the Deluge over MIDI';
      }
      return AppButton(
        short ? 'Send' : 'Send to Deluge',
        key: const ValueKey('editor-send'),
        icon: Icons.send_to_mobile_outlined,
        tooltip: tooltip,
        onTap: send.canSend
            ? () => unawaited(sendToDeluge(context, model))
            : null,
      );
    },
  );
}

/// "Sent" beside the sound's file once it reached the Deluge, until another
/// sound opens. A status of the file, so not in the bar's button row, where
/// it pushed Redo out of sight (G36).
class SentTag extends StatelessWidget {
  const SentTag({super.key, required this.model});

  final AppModel model;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model.delugeSend,
    builder: (context, _) {
      if (!model.delugeSend.sent) return const SizedBox.shrink();
      final t = AppTokens.of(context);
      // No taller than the file's line, so the name doesn't move.
      return Padding(
        padding: const EdgeInsets.only(left: 6),
        child: SizedBox(
          height: t.cap.fontSize! * t.cap.height!,
          child: Tag('Sent', key: const ValueKey('editor-sent'), color: t.ok),
        ),
      );
    },
  );
}

/// A send under way: a small ring that fills, and the share sent.
class _Sending extends StatelessWidget {
  const _Sending({required this.progress, required this.short});

  final double progress;

  /// Only the share, no wider than Send, for a narrow bar (G36).
  final bool short;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return Container(
      key: const ValueKey('editor-send-progress'),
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
          Text(
            short
                ? '${(progress * 100).round()}%'
                : 'Sending ${(progress * 100).round()}%',
            style: t.bodyM,
          ),
        ],
      ),
    );
  }
}
