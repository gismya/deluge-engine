import 'dart:async';

import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/model/own_files.dart';
import 'package:deluge_engine_gui/model/save_flow.dart';
import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

/// Save: overwrites the sound's own file (spec-v2 §6.2), then offers to point
/// the Binding it came from at it.
Future<void> saveSound(BuildContext context, AppModel model) async {
  final out = await model.saving.save();
  if (context.mounted) await offerBinding(context, model, out);
}

/// Save as (spec-v2 §6.2, §11.8): asks for a folder and a name, refusing a
/// file the app didn't save and asking before it replaces an own file, then
/// saves and offers to point the Binding the sound came from at the file.
Future<void> saveSoundAs(BuildContext context, AppModel model) async {
  final pick = await showDialog<SaveAsPick>(
    context: context,
    builder: (_) => SaveAsDialog(model: model),
  );
  if (pick == null || !context.mounted) return;
  final out = await model.saving.saveAs(
    pick.folder,
    pick.name,
    replace: pick.replace,
  );
  if (context.mounted) await offerBinding(context, model, out);
}

/// After a save of a sound that came from a Binding: "Use in Setup channel
/// N?" (spec-v2 §6.2, §11.8). Yes points the Binding at the saved file.
Future<void> offerBinding(
  BuildContext context,
  AppModel model,
  SaveOutcome out,
) async {
  final offer = out.offer;
  if (!out.ok || offer == null) return;
  final t = AppTokens.of(context);
  final yes = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: t.bg1,
      shape: _shape(t),
      title: Text('Use in Setup channel ${offer.channel}?', style: t.title),
      content: Text(
        'Channel ${offer.channel} plays ${shortSoundName(offer.path)}. '
        'It can play ${out.path} instead.',
        style: t.small,
      ),
      actions: [
        AppButton(
          'Not now',
          key: const ValueKey('setup-offer-no'),
          kind: BtnKind.ghost,
          onTap: () => Navigator.of(context).pop(false),
        ),
        AppButton(
          'Use in channel ${offer.channel}',
          key: const ValueKey('setup-offer-yes'),
          kind: BtnKind.primary,
          onTap: () => Navigator.of(context).pop(true),
        ),
      ],
    ),
  );
  if (yes == true) {
    await model.saving.useInSetup(offer, out.path);
  } else {
    model.saving.declineSetup();
  }
}

RoundedRectangleBorder _shape(AppTokens t) => RoundedRectangleBorder(
  borderRadius: BorderRadius.circular(12),
  side: BorderSide(color: t.lineStrong),
);

/// What the Save as dialog asks for: [replace] when the user said yes to
/// replacing their own file.
class SaveAsPick {
  const SaveAsPick(this.folder, this.name, {this.replace = false});

  final String folder;
  final String name;
  final bool replace;
}

/// The Save as dialog: a folder (`SYNTHS` or a folder in it) and a name,
/// checked as they change (spec-v2 §6.2). A file the app didn't save is
/// refused, with the next free name to take; the user's own file asks first.
class SaveAsDialog extends StatefulWidget {
  const SaveAsDialog({super.key, required this.model});

  final AppModel model;

  @override
  State<SaveAsDialog> createState() => _SaveAsDialogState();
}

class _SaveAsDialogState extends State<SaveAsDialog> {
  late String _folder;
  late final TextEditingController _name;

  SoundSaving get _saving => widget.model.saving;

  @override
  void initState() {
    super.initState();
    final d = _saving.defaultSaveAs();
    _folder = d.folder;
    _name = TextEditingController(text: d.name);
    // A new Catalog (a refresh, an agent's file) changes what is taken.
    widget.model.addListener(_onModel);
  }

  void _onModel() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.model.removeListener(_onModel);
    _name.dispose();
    super.dispose();
  }

  SaveAsCheck get _check => _saving.check(_folder, _name.text.trim());

  Future<void> _save() async {
    final c = _check;
    final name = _name.text.trim();
    switch (c.verdict) {
      case SaveAsVerdict.free:
        Navigator.of(context).pop(SaveAsPick(_folder, name));
      case SaveAsVerdict.replaceOwn:
        if (await _confirmReplace(c.path) && mounted) {
          Navigator.of(context).pop(SaveAsPick(_folder, name, replace: true));
        }
      case SaveAsVerdict.notOwn:
      case SaveAsVerdict.invalid:
        return;
    }
  }

  /// "Replace `<name>`?" for a file the user saved with the app.
  Future<bool> _confirmReplace(String path) async {
    final t = AppTokens.of(context);
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: t.bg1,
        shape: _shape(t),
        title: Text('Replace ${shortSoundName(path)}?', style: t.title),
        content: Text(
          '$path is a file you saved with the app. Its old version is lost.',
          style: t.small,
        ),
        actions: [
          AppButton(
            'Cancel',
            key: const ValueKey('save-as-replace-cancel'),
            kind: BtnKind.ghost,
            onTap: () => Navigator.of(context).pop(false),
          ),
          AppButton(
            'Replace',
            key: const ValueKey('save-as-replace-ok'),
            kind: BtnKind.primary,
            onTap: () => Navigator.of(context).pop(true),
          ),
        ],
      ),
    );
    return yes ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final c = _check;
    final ok =
        c.verdict == SaveAsVerdict.free ||
        c.verdict == SaveAsVerdict.replaceOwn;
    final folders = _saving.folders;
    if (!folders.contains(_folder)) folders.add(_folder);

    final Widget note = switch (c.verdict) {
      SaveAsVerdict.free => _Note('Saves a new file: ${c.path}', icon: null),
      SaveAsVerdict.replaceOwn => _Note(
        'Replaces ${c.path}, a file you saved with the app',
        icon: Icons.info_outline,
        color: t.warn,
      ),
      SaveAsVerdict.invalid => _Note(
        c.message,
        icon: Icons.error_outline,
        color: t.err,
      ),
      SaveAsVerdict.notOwn => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Note(c.message, icon: Icons.block, color: t.err),
          const SizedBox(height: 8),
          AppButton(
            'Use ${c.suggestion}',
            key: const ValueKey('save-as-suggestion'),
            icon: Icons.auto_fix_high_outlined,
            onTap: () => setState(() => _name.text = c.suggestion),
          ),
        ],
      ),
    };

    return AlertDialog(
      backgroundColor: t.bg1,
      shape: _shape(t),
      title: Text('Save as', style: t.title),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SectionLabel('Folder'),
              const SizedBox(height: 6),
              Row(
                children: [
                  Flexible(
                    child: AppMenu<String>(
                      key: const ValueKey('save-as-folder'),
                      value: _folder,
                      icon: Icons.folder_outlined,
                      items: {for (final f in folders) f: '$f/'},
                      itemKey: (f) => ValueKey('save-as-folder-$f'),
                      onChanged: (f) => setState(() => _folder = f),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              const SectionLabel('Name'),
              const SizedBox(height: 6),
              SearchField(
                key: const ValueKey('save-as-name'),
                controller: _name,
                hint: 'Name',
                icon: null,
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => unawaited(_save()),
              ),
              const SizedBox(height: 10),
              note,
            ],
          ),
        ),
      ),
      actions: [
        AppButton(
          'Cancel',
          key: const ValueKey('save-as-cancel'),
          kind: BtnKind.ghost,
          onTap: () => Navigator.of(context).pop(),
        ),
        AppButton(
          c.verdict == SaveAsVerdict.replaceOwn ? 'Replace…' : 'Save',
          key: const ValueKey('save-as-ok'),
          icon: Icons.save_as_outlined,
          kind: BtnKind.primary,
          onTap: ok ? () => unawaited(_save()) : null,
        ),
      ],
    );
  }
}

/// A line under the name: what Save does, or why it can't.
class _Note extends StatelessWidget {
  const _Note(this.text, {required this.icon, this.color});

  final String text;
  final IconData? icon;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return Row(
      key: const ValueKey('save-as-note'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (icon != null) ...[
          Icon(icon, size: 16, color: color ?? t.text3),
          const SizedBox(width: 6),
        ],
        Flexible(
          child: Text(text, style: t.small.copyWith(color: color)),
        ),
      ],
    );
  }
}
