import 'dart:async';

import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:deluge_engine_gui/editor/controls.dart';
import 'package:deluge_engine_gui/editor/editor_screen.dart';
import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/model/samples.dart';
import 'package:deluge_engine_gui/model/starting_sounds.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

/// The largest Roll number: it is 32-bit (spec-v2 §8.6).
const int kMaxRollNumber = 0xFFFFFFFF;

/// Starting sound (spec-v2 §11.9): a menu of the templates, Roll an area,
/// Roll number… and the roll history. While a roll runs it says
/// "Rolling…"; a tap then still opens the menu, and a new roll cancels it.
class StartingSoundButton extends StatelessWidget {
  const StartingSoundButton({
    super.key,
    required this.model,
    this.short = false,
  });

  final AppModel model;

  /// "Starting sound" instead of "Starting sound…", for a narrow bar.
  final bool short;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([model.starting, model.editor]),
    builder: (context, _) {
      final s = model.starting;
      if (s.templates.isEmpty) {
        return AppButton(
          short ? 'Starting sound' : 'Starting sound…',
          key: const ValueKey('starting-sound'),
          icon: Icons.casino_outlined,
          tooltip: 'The templates come once the card is ready',
        );
      }
      return Builder(
        builder: (button) => AppButton(
          s.rolling
              ? 'Rolling…'
              : short
              ? 'Starting sound'
              : 'Starting sound…',
          key: const ValueKey('starting-sound'),
          icon: s.rolling ? Icons.hourglass_top_rounded : Icons.casino_outlined,
          kind: s.rolling ? BtnKind.primary : BtnKind.secondary,
          tooltip: s.rolling
              ? 'Rolling ${_rollingWhat(s)}: another roll replaces it'
              : 'Roll a new sound from a template, within the ranges it allows',
          onTap: () => unawaited(openStartingSoundMenu(button, model)),
        ),
      );
    },
  );

  static String _rollingWhat(StartingSounds s) {
    final p = s.pending!;
    final name = s.templateName(p.templateId) ?? p.templateId;
    final area = p.area;
    return area == null ? 'a $name' : 'the ${kRollAreas[area]} from $name';
  }
}

/// Opens Starting sound's menu under [button] and does what it picks.
Future<void> openStartingSoundMenu(BuildContext button, AppModel model) async {
  final s = model.starting;
  final position = _under(button);
  final pick = await showMenu<String>(
    context: button,
    position: position,
    items: _mainItems(button, model),
  );
  if (pick == null || !button.mounted) return;
  if (pick.startsWith('template:')) {
    await s.roll(pick.substring('template:'.length));
  } else if (pick == 'areas') {
    final area = await showMenu<String>(
      context: button,
      position: position,
      items: _areaItems(button, model),
    );
    if (area != null && button.mounted) await rollArea(button, model, area);
  } else if (pick == 'history') {
    final entry = await showMenu<RollEntry>(
      context: button,
      position: position,
      items: _historyItems(button, model),
    );
    if (entry != null && button.mounted) {
      await openRollEntry(button, model, entry);
    }
  } else if (pick == 'new-kit') {
    // New Kit from a sample (spec-v2 §13.3): the browser in its own mode.
    model.editor.setPickerOpen(false);
    model.editor.samples.openBrowser(
      mode: BrowserMode.newKit,
      folder: kSamplesFolder,
    );
  } else if (pick == 'number') {
    final out = await showDialog<(String, int)>(
      context: button,
      builder: (_) => RollNumberDialog(model: model),
    );
    if (out != null) await s.roll(out.$1, rollNumber: out.$2);
  }
}

/// Rolls [area] of the open sound: from the template it was rolled from,
/// else from the one the user picks (spec-v2 §8.5).
Future<void> rollArea(BuildContext context, AppModel model, String area) async {
  final s = model.starting;
  var template = s.areaTemplate;
  if (template == null) {
    template = await showDialog<String>(
      context: context,
      builder: (_) => AreaTemplateDialog(model: model, area: area),
    );
    if (template == null) return;
  }
  await s.rollArea(area, templateId: template);
}

/// Opens history entry [entry], asking first when the open sound has
/// unsaved edits the history doesn't keep (spec-v2 §11.2).
Future<void> openRollEntry(
  BuildContext context,
  AppModel model,
  RollEntry entry,
) async {
  final s = model.starting;
  if (s.openingEntryLosesEdits &&
      !await confirmDiscard(context, model.editor)) {
    return;
  }
  model.editor.setPickerOpen(false);
  await s.openEntry(entry);
}

/// The menu's place: under [button], as `PopupMenuPosition.under`.
RelativeRect _under(BuildContext button) {
  final box = button.findRenderObject()! as RenderBox;
  final overlay =
      Navigator.of(button).overlay!.context.findRenderObject()! as RenderBox;
  final rect = Rect.fromPoints(
    box.localToGlobal(Offset(0, box.size.height), ancestor: overlay),
    box.localToGlobal(box.size.bottomRight(Offset.zero), ancestor: overlay),
  );
  return RelativeRect.fromRect(rect, Offset.zero & overlay.size);
}

PopupMenuItem<T> _header<T>(BuildContext context, String title, String? cap) {
  final t = AppTokens.of(context);
  return PopupMenuItem<T>(
    enabled: false,
    height: cap == null ? 40 : 52,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: t.bodyM.copyWith(color: t.text),
        ),
        if (cap != null) ...[
          const SizedBox(height: 2),
          Text(cap, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.cap),
        ],
      ],
    ),
  );
}

PopupMenuItem<T> _item<T>(
  BuildContext context, {
  required Key key,
  required T value,
  required IconData icon,
  required String text,
  String? note,
  bool enabled = true,
  bool selected = false,
}) {
  final t = AppTokens.of(context);
  final color = enabled ? t.text : t.text3;
  return PopupMenuItem<T>(
    key: key,
    value: value,
    enabled: enabled,
    height: 48,
    child: Row(
      children: [
        SizedBox(
          width: 30,
          child: Icon(
            selected ? Icons.check : icon,
            size: 18,
            color: selected ? t.accent : (enabled ? t.text2 : t.text3),
          ),
        ),
        Flexible(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.body.copyWith(color: color),
          ),
        ),
        if (note != null) ...[
          const SizedBox(width: 12),
          Flexible(
            child: Text(
              note,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.cap,
            ),
          ),
        ],
      ],
    ),
  );
}

List<PopupMenuEntry<String>> _mainItems(BuildContext context, AppModel model) {
  final s = model.starting;
  final e = model.editor;
  final kept = s.history.length + (s.beforeRolling == null ? 0 : 1);
  return [
    _header<String>(context, 'Roll from a template', null),
    for (final t in s.templates)
      _item(
        context,
        key: ValueKey('roll-template-${t.id}'),
        value: 'template:${t.id}',
        icon: Icons.casino_outlined,
        text: t.name,
        note: t.id == s.soundTemplate ? 'again' : null,
      ),
    const PopupMenuDivider(),
    _item(
      context,
      key: const ValueKey('roll-areas'),
      value: 'areas',
      icon: Icons.tune_rounded,
      text: 'Roll an area…',
      note: e.isOpen ? null : 'Open a sound first',
      enabled: e.isOpen,
    ),
    _item(
      context,
      key: const ValueKey('roll-number'),
      value: 'number',
      icon: Icons.tag_rounded,
      text: 'Roll number…',
    ),
    if (model.hasCapability(Capabilities.samples) &&
        model.hasCapability(Capabilities.kits))
      _item(
        context,
        key: const ValueKey('new-kit-from-sample'),
        value: 'new-kit',
        icon: Icons.grid_view_rounded,
        text: 'New Kit from a sample…',
      ),
    _item(
      context,
      key: const ValueKey('roll-history'),
      value: 'history',
      icon: Icons.history_rounded,
      text: 'Roll history…',
      note: kept == 0 ? 'Nothing rolled yet' : '$kept this session',
      enabled: kept > 0,
    ),
  ];
}

List<PopupMenuEntry<String>> _areaItems(BuildContext context, AppModel model) {
  final s = model.starting;
  final template = s.areaTemplate;
  final name = template == null ? null : s.templateName(template);
  final areas = template == null
      ? null
      : s.templates.firstWhere((t) => t.id == template).areas;
  return [
    _header<String>(
      context,
      'Roll an area of ${model.editor.name}',
      name != null
          ? 'From $name: the rest of the sound stays'
          : 'Not rolled from a template: it asks which',
    ),
    for (final a in kRollAreas.entries)
      _item(
        context,
        key: ValueKey('roll-area-${a.key}'),
        value: a.key,
        icon: _areaIcon(a.key),
        text: a.value,
        note: areas == null
            ? (s.templatesFor(a.key).isEmpty ? 'No template rolls it' : null)
            : (areas.contains(a.key) ? null : "$name doesn't roll it"),
        enabled: areas == null
            ? s.templatesFor(a.key).isNotEmpty
            : areas.contains(a.key),
      ),
  ];
}

IconData _areaIcon(String area) => switch (area) {
  'oscillators' => Icons.graphic_eq_rounded,
  'filter' => Icons.filter_alt_outlined,
  'envelopes' => Icons.show_chart_rounded,
  'modulation' => Icons.waves_rounded,
  _ => Icons.auto_awesome_outlined,
};

List<PopupMenuEntry<RollEntry>> _historyItems(
  BuildContext context,
  AppModel model,
) {
  final s = model.starting;
  final current = s.current;
  final before = s.beforeRolling;
  return [
    _header<RollEntry>(context, 'Roll history', 'This session, newest first'),
    for (final (i, r) in s.history.indexed)
      _item(
        context,
        key: ValueKey('roll-entry-$i'),
        value: r,
        icon: Icons.casino_outlined,
        text: r.label,
        note: r.edited ? 'Edited' : null,
        selected: identical(r, current),
      ),
    if (before != null) ...[
      const PopupMenuDivider(),
      _item(
        context,
        key: const ValueKey('roll-before'),
        value: before,
        icon: Icons.undo_rounded,
        text: before.label,
        note: before.edited ? '${before.name}  ·  Edited' : before.name,
        selected: identical(before, current),
      ),
    ],
  ];
}

/// Template chips, for the two questions.
class _TemplateChips extends StatelessWidget {
  const _TemplateChips({
    required this.templates,
    required this.selected,
    required this.onPick,
    required this.keyPrefix,
  });

  final List<pb.TemplateInfo> templates;
  final String? selected;
  final void Function(String id) onPick;
  final String keyPrefix;

  @override
  Widget build(BuildContext context) => ChoiceChips(
    choices: [for (final t in templates) Choice(t.id, t.name)],
    selected: (c) => c.value == selected,
    onPick: (c) => onPick(c.value),
    keyPrefix: keyPrefix,
  );
}

RoundedRectangleBorder _shape(AppTokens t) => RoundedRectangleBorder(
  borderRadius: BorderRadius.circular(12),
  side: BorderSide(color: t.lineStrong),
);

/// Roll number… (spec-v2 §8.6): a template and a Roll number, which make
/// the same Starting sound again. Pops `(template id, Roll number)`.
class RollNumberDialog extends StatefulWidget {
  const RollNumberDialog({super.key, required this.model});

  final AppModel model;

  @override
  State<RollNumberDialog> createState() => _RollNumberDialogState();
}

class _RollNumberDialogState extends State<RollNumberDialog> {
  late String? _template = widget.model.starting.defaultRollNumberTemplate;
  final TextEditingController _number = TextEditingController();

  @override
  void dispose() {
    _number.dispose();
    super.dispose();
  }

  /// The Roll number typed, or null when it isn't one.
  int? get _value {
    final text = _number.text.trim();
    if (!RegExp(r'^\d{1,10}$').hasMatch(text)) return null;
    final n = int.parse(text);
    return n <= kMaxRollNumber ? n : null;
  }

  void _roll() {
    final n = _value;
    final template = _template;
    if (n == null || template == null) return;
    Navigator.of(context).pop((template, n));
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final s = widget.model.starting;
    final typed = _number.text.trim().isNotEmpty;
    final ok = _value != null && _template != null;
    return AlertDialog(
      key: const ValueKey('roll-number-dialog'),
      backgroundColor: t.bg1,
      shape: _shape(t),
      title: Text('Roll number', style: t.title),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'The same template and Roll number make the same Starting '
                'sound again.',
                style: t.small,
              ),
              const SizedBox(height: 14),
              const SectionLabel('Template'),
              const SizedBox(height: 6),
              _TemplateChips(
                templates: s.templates,
                selected: _template,
                onPick: (id) => setState(() => _template = id),
                keyPrefix: 'roll-number-template',
              ),
              const SizedBox(height: 14),
              const SectionLabel('Roll number'),
              const SizedBox(height: 6),
              SearchField(
                key: const ValueKey('roll-number-field'),
                controller: _number,
                hint: 'A whole number, 0 to $kMaxRollNumber',
                icon: Icons.tag_rounded,
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => _roll(),
              ),
              if (typed && _value == null) ...[
                const SizedBox(height: 8),
                Text(
                  'A Roll number is a whole number from 0 to $kMaxRollNumber',
                  key: const ValueKey('roll-number-error'),
                  style: t.small.copyWith(color: t.err),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        AppButton(
          'Cancel',
          key: const ValueKey('roll-number-cancel'),
          kind: BtnKind.ghost,
          onTap: () => Navigator.of(context).pop(),
        ),
        AppButton(
          'Roll',
          key: const ValueKey('roll-number-ok'),
          icon: Icons.casino_outlined,
          kind: BtnKind.primary,
          onTap: ok ? _roll : null,
        ),
      ],
    );
  }
}

/// The template an area roll of a sound that wasn't rolled draws from
/// (spec-v2 §8.5): the last used, else Blank, to start. Pops its id.
class AreaTemplateDialog extends StatefulWidget {
  const AreaTemplateDialog({
    super.key,
    required this.model,
    required this.area,
  });

  final AppModel model;
  final String area;

  @override
  State<AreaTemplateDialog> createState() => _AreaTemplateDialogState();
}

class _AreaTemplateDialogState extends State<AreaTemplateDialog> {
  late String? _template = widget.model.starting.defaultTemplateFor(
    widget.area,
  );

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final s = widget.model.starting;
    final area = kRollAreas[widget.area] ?? widget.area;
    return AlertDialog(
      key: const ValueKey('roll-ask'),
      backgroundColor: t.bg1,
      shape: _shape(t),
      title: Text('Roll the $area from which template?', style: t.title),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                "${widget.model.editor.name} wasn't rolled from a template. "
                'The $area takes values from the ranges of the one you pick; '
                'the rest of the sound stays.',
                style: t.small,
              ),
              const SizedBox(height: 14),
              _TemplateChips(
                templates: s.templatesFor(widget.area),
                selected: _template,
                onPick: (id) => setState(() => _template = id),
                keyPrefix: 'roll-ask-template',
              ),
            ],
          ),
        ),
      ),
      actions: [
        AppButton(
          'Cancel',
          key: const ValueKey('roll-ask-cancel'),
          kind: BtnKind.ghost,
          onTap: () => Navigator.of(context).pop(),
        ),
        AppButton(
          'Roll the $area',
          key: const ValueKey('roll-ask-ok'),
          icon: Icons.casino_outlined,
          kind: BtnKind.primary,
          onTap: _template == null
              ? null
              : () => Navigator.of(context).pop(_template),
        ),
      ],
    );
  }
}
