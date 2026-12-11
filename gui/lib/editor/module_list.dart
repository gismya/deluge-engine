import 'package:deluge_engine_gui/catalogue/catalogue.g.dart';
import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:deluge_engine_gui/editor/controls.dart';
import 'package:deluge_engine_gui/editor/modules.dart';
import 'package:deluge_engine_gui/model/editor_model.dart';
import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

/// The modules the editor shows now: a Synth's, a Kit drum's or Kit FX's
/// (spec-v2 §13.1).
List<EditorModule> modulesOf(EditorModel e) => e.kitFx
    ? kitFxModules
    : e.isKit
    ? drumModules
    : editorModules;

/// The module list's groups now.
List<String> groupsOf(EditorModel e) => e.kitFx ? kitFxGroups : editorGroups;

/// The module called [key] in what the editor shows, or null; a Synth's
/// Not saved modules too.
EditorModule? moduleIn(EditorModel e, String key) {
  if (!e.isKit) return moduleNamed(key);
  for (final m in modulesOf(e)) {
    if (m.key == key) return m;
  }
  return null;
}

/// [s]'s value as the Deluge shows it.
String shownValue(EditorModel e, CatalogueSetting s) =>
    formatValue(s, e.value(s.name), e.optionsFor(s.name));

/// The synth mode's name (`Subtractive`).
String modeName(EditorModel e) {
  final mode = settingNamed('mode')!;
  final text = shownValue(e, mode);
  return text == 'Fm' ? 'FM' : text;
}

/// [m]'s Settings the sound uses (all of them with Show hidden).
List<CatalogueSetting> visibleSettings(EditorModel e, EditorModule m) => [
  for (final s in m.settings)
    if (e.showHidden || !e.hidden.containsKey(s.name)) s,
];

/// [m]'s Settings the sound doesn't use.
List<CatalogueSetting> hiddenSettings(EditorModel e, EditorModule m) => [
  for (final s in m.settings)
    if (e.hidden.containsKey(s.name)) s,
];

/// Whether every Setting of [m] is hidden. Patch cables has none, and
/// always shows.
bool moduleHidden(EditorModel e, EditorModule m) =>
    m.settings.isNotEmpty &&
    m.settings.every((s) => e.hidden.containsKey(s.name));

/// How many hidden Settings the modules hold.
int hiddenCount(EditorModel e) => [
  for (final m in modulesOf(e))
    for (final s in m.settings)
      if (e.hidden.containsKey(s.name)) s,
].length;

/// [m]'s one-line summary in the list.
String moduleSummary(EditorModel e, EditorModule m) {
  if (e.kitFx) return _kitFxSummary(e, m);
  String v(String name) => shownValue(e, settingNamed(name)!);
  final fm = e.value('mode')?.text == 'fm';
  switch (m.key) {
    case 'Synth mode':
      return modeName(e);
    case 'Oscillator 1':
    case 'Oscillator 2':
      final n = m.key.substring(11);
      return fm
          ? 'Carrier  ·  ${v('osc$n.transpose')} st'
          : '${v('osc$n.type')}  ·  ${v('osc$n.transpose')} st';
    case 'Patch cables':
      final n = e.cables.length;
      return n == 1 ? '1 cable' : '$n cables';
    case 'Filters':
      final lpf = e.value('lpfMode')?.text == 'Off'
          ? 'Off'
          : '${v('lpfMode')}  ·  ${v('defaultParams.lpfFrequency')}';
      return 'LPF $lpf  ·  HPF ${v('hpfMode')}';
  }
  if (m.key.startsWith('Envelope ')) {
    final n = m.key.substring(9);
    String p(String x) => v('defaultParams.envelope$n.$x');
    return 'A ${p('attack')}  D ${p('decay')}  S ${p('sustain')}  R ${p('release')}';
  }
  final shown = [
    for (final s in m.settings)
      if (!e.hidden.containsKey(s.name)) s,
  ];
  if (shown.isEmpty) return '—';
  return shown.take(3).map((s) => shownValue(e, s)).join('  ·  ');
}

/// A Kit FX module's summary: its first shown values; the filters as a
/// Synth's read.
String _kitFxSummary(EditorModel e, EditorModule m) {
  String v(String name) => shownValue(
    e,
    m.settings.firstWhere((s) => s.name == name, orElse: () => m.settings[0]),
  );
  if (m.key == 'Filters') {
    final lpf = e.value('lpfMode')?.text == 'Off'
        ? 'Off'
        : '${v('lpfMode')}  ·  ${v('defaultParams.lpf.frequency')}';
    return 'LPF $lpf  ·  HPF ${v('hpfMode')}';
  }
  final shown = [
    for (final s in m.settings)
      if (!e.hidden.containsKey(s.name)) s,
  ];
  if (shown.isEmpty) return '—';
  return shown.take(3).map((s) => shownValue(e, s)).join('  ·  ');
}

/// How many cables go into [m]'s Settings.
int cablesInto(EditorModel e, EditorModule m) =>
    [for (final s in m.settings) ...e.cablesInto(s.name)].length;

/// **Modules | Pads** (spec-v2 §11.6): the module list or the pad grid. It
/// sits at the right end of the body's top row in both views (the detail
/// pane's title, or the header over the pane beside the grid).
class EditorViewToggle extends StatelessWidget {
  const EditorViewToggle({super.key, required this.editor});

  final EditorModel editor;

  @override
  Widget build(BuildContext context) => SegmentedControl<bool>(
    key: const ValueKey('editor-view'),
    items: const {false: 'Modules', true: 'Pads'},
    value: editor.padView,
    compact: true,
    onChanged: editor.setPadView,
  );
}

/// **Show hidden** (spec-v2 §11.4): the Settings the sound doesn't use,
/// greyed.
class ShowHiddenButton extends StatelessWidget {
  const ShowHiddenButton({super.key, required this.editor});

  final EditorModel editor;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final e = editor;
    return HoverBox(
      key: const ValueKey('editor-show-hidden'),
      onTap: () => e.setShowHidden(!e.showHidden),
      builder: (_, hovered) => hitBox(
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                e.showHidden
                    ? Icons.visibility_rounded
                    : Icons.visibility_off_outlined,
                size: 18,
                color: e.showHidden ? t.accent : t.text3,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  'Show hidden',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.small.copyWith(
                    color: hovered || e.showHidden ? t.text : t.text2,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The module list (spec-v2 §11.3): the groups and their modules, each with
/// a one-line summary; the selected one opens to its first values. A module
/// with nothing to show leaves the list with a one-line reason, until Show
/// hidden brings it back greyed (§11.4).
class ModuleList extends StatelessWidget {
  const ModuleList({super.key, required this.editor, this.viewToggle = false});

  final EditorModel editor;

  /// Modules | Pads at the right end of the header (under 900 dp, where the
  /// list sits over the pane).
  final bool viewToggle;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final e = editor;
    final count = hiddenCount(e);
    return Container(
      color: t.bg1,
      child: Column(
        children: [
          SizedBox(
            height: kEditorHeaderHeight,
            child: Padding(
              padding: const EdgeInsets.only(left: 16, right: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      e.kitFx
                          ? 'Kit FX  ·  $count hidden'
                          : e.isKit
                          ? '${modeName(e)}  ·  $count hidden'
                          : '${modeName(e)}  ·  $count settings hidden',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.cap,
                    ),
                  ),
                  ShowHiddenButton(editor: e),
                  if (viewToggle) ...[
                    const SizedBox(width: 12),
                    EditorViewToggle(editor: e),
                  ],
                ],
              ),
            ),
          ),
          const Hr(),
          Expanded(
            child: ListView(
              primary: false,
              padding: const EdgeInsets.only(bottom: 16),
              children: [
                for (final g in groupsOf(e)) ..._group(context, g),
                if (e.tryUnsaved) ..._notSaved(context),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _group(BuildContext context, String group) => [
    Container(
      height: 40,
      padding: const EdgeInsets.only(left: 16, right: 16, top: 8),
      alignment: Alignment.centerLeft,
      child: SectionLabel(group),
    ),
    ..._modules(context, [
      for (final m in modulesOf(editor))
        if (m.group == group) m,
    ]),
  ];

  /// The stretch goal's group (spec-v2 §15): collapsed at first, marked as
  /// values the file never holds.
  List<Widget> _notSaved(BuildContext context) {
    final t = AppTokens.of(context);
    final e = editor;
    final open = e.notSavedOpen;
    return [
      HoverBox(
        key: const ValueKey('editor-group-not-saved'),
        onTap: () => e.setNotSavedOpen(!open),
        builder: (_, hovered) => Container(
          constraints: const BoxConstraints(minHeight: 48),
          margin: const EdgeInsets.only(top: 8),
          padding: const EdgeInsets.only(left: 10, right: 16),
          color: hovered ? t.bg2 : Colors.transparent,
          child: Row(
            children: [
              Icon(
                open ? Icons.expand_more_rounded : Icons.chevron_right_rounded,
                size: 20,
                color: t.text3,
              ),
              const SizedBox(width: 4),
              const SectionLabel(notSavedGroup),
              const SizedBox(width: 10),
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Tag('For trying only: not saved', color: t.warn),
                ),
              ),
              if (!open) ...[
                const SizedBox(width: 8),
                Text('${notSavedModules.length}', style: t.cap),
              ],
            ],
          ),
        ),
      ),
      if (open) ..._modules(context, notSavedModules),
    ];
  }

  /// [modules]' rows, then a line for each with nothing to show.
  List<Widget> _modules(BuildContext context, List<EditorModule> modules) {
    final t = AppTokens.of(context);
    final e = editor;
    return [
      for (final m in modules)
        if (e.showHidden || !moduleHidden(e, m))
          _ModuleRow(editor: e, module: m),
      if (!e.showHidden)
        for (final m in modules)
          if (moduleHidden(e, m))
            Padding(
              key: ValueKey('editor-module-gone-${m.key}'),
              padding: const EdgeInsets.fromLTRB(44, 0, 16, 8),
              child: Text(
                '${m.title}: ${e.hidden[m.settings.first.name]}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: t.cap.copyWith(fontSize: 11),
              ),
            ),
    ];
  }
}

class _ModuleRow extends StatelessWidget {
  const _ModuleRow({required this.editor, required this.module});

  final EditorModel editor;
  final EditorModule module;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final e = editor;
    final m = module;
    final on = e.module == m.key;
    final cables = cablesInto(e, m);
    final shown = [
      for (final s in m.settings)
        if (!e.hidden.containsKey(s.name)) s,
    ];
    return Opacity(
      opacity: moduleHidden(e, m) ? 0.4 : 1,
      child: HoverBox(
        key: ValueKey('editor-module-${m.key}'),
        onTap: () => e.selectModule(m.key),
        builder: (_, hovered) => Container(
          margin: const EdgeInsets.fromLTRB(8, 0, 8, 2),
          padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
          constraints: const BoxConstraints(minHeight: 52),
          decoration: BoxDecoration(
            color: on ? t.accentSoft : (hovered ? t.bg2 : Colors.transparent),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: on ? t.accentLine : Colors.transparent),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(m.icon, size: 18, color: on ? t.accent : t.text3),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          m.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.bodyM,
                        ),
                        Text(
                          moduleSummary(e, m),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.cap,
                        ),
                      ],
                    ),
                  ),
                  if (cables > 0) ...[
                    const SizedBox(width: 6),
                    Tag('$cables', accent: true),
                  ],
                ],
              ),
              // The selected module opens: its first values at a glance.
              if (on && shown.isNotEmpty && m.key != 'Synth mode')
                Padding(
                  padding: const EdgeInsets.only(left: 28, top: 6),
                  child: Column(
                    children: [
                      for (final s in shown.take(4))
                        _Glance(editor: e, setting: s),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A value at a glance: name, a thin bar, the value.
class _Glance extends StatelessWidget {
  const _Glance({required this.editor, required this.setting});

  final EditorModel editor;
  final CatalogueSetting setting;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final s = setting;
    final v = editor.value(s.name);
    final frac = v != null && v.hasNumber() && !isChoice(s)
        ? fractionOf(s, v.number.toInt())
        : 0.35;
    return SizedBox(
      height: 20,
      child: Row(
        children: [
          SizedBox(
            width: 90,
            child: Text(
              rowLabel(s),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.cap.copyWith(fontSize: 11),
            ),
          ),
          Expanded(
            child: Container(
              height: 3,
              alignment: Alignment.centerLeft,
              color: t.bg3,
              child: FractionallySizedBox(
                widthFactor: frac.clamp(0.02, 1.0),
                child: Container(color: t.accent.withValues(alpha: 0.7)),
              ),
            ),
          ),
          SizedBox(
            width: 72,
            child: Text(
              shownValue(editor, s),
              textAlign: TextAlign.right,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.numSmall.copyWith(fontSize: 11),
            ),
          ),
        ],
      ),
    );
  }
}
