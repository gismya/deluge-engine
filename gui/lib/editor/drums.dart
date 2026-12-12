import 'dart:async';

import 'package:deluge_engine_gui/editor/waveform.dart';
import 'package:deluge_engine_gui/model/editor_model.dart';
import 'package:deluge_engine_gui/model/samples.dart';
import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

/// The drum column's width (spec-v2 §13.0): 248 dp, 216 under 1240 dp.
double drumColumnWidth(double screenWidth) => screenWidth < 1240 ? 216 : 248;

/// The drum column as a rail (spec-v2 §13.0).
const double kDrumRailWidth = 76;

/// The drum bar's height over the editing area.
const double kDrumBarHeight = 60;

/// The drum list's header height.
const double _headerHeight = 52;

/// A drum's sample as the list shows it: the file's name.

/// What drum [i] of [e] says under its name: its sample, or what it sends.
/// A MIDI or gate drum says its output, `MIDI ch 10 · note 56` (spec-v2
/// §13.1), once the Kit's XML has come.
String drumDetail(EditorModel e, int i) {
  final d = e.drumAt(i);
  return switch (d.kind) {
    'midi' => e.drumOutput(i) ?? 'MIDI drum',
    'gate' => e.drumOutput(i) ?? 'Gate drum',
    _ => d.samplePath.isEmpty ? 'No sample' : sampleFileName(d.samplePath),
  };
}

/// The drum column (spec-v2 §13.0): Kit FX, then each drum on its note with
/// its sample; Add and its three choices; « makes it a rail.
class DrumColumn extends StatelessWidget {
  const DrumColumn({
    super.key,
    required this.editor,
    required this.width,
    this.waves = true,
  });

  final EditorModel editor;
  final double width;

  /// Whether rows show their sample's small waveform: not at 800 wide,
  /// where it would cut the sample names (the prototype drops it there).
  final bool waves;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final e = editor;
    final count = e.drumCount;
    final open = e.addDrumOpen;
    final shown = e.drum;
    // Add's choices sit under the drum they add after.
    final addAfter = shown ?? count - 1;
    return Container(
      key: const ValueKey('drum-column'),
      width: width,
      color: t.bg1,
      child: Column(
        children: [
          SizedBox(
            height: _headerHeight,
            child: Padding(
              padding: const EdgeInsets.only(left: 16, right: 4),
              child: Row(
                children: [
                  Expanded(
                    child: SectionLabel(
                      count == 1 ? 'Drum  ·  1' : 'Drums  ·  $count',
                    ),
                  ),
                  if (width >= 240)
                    AppButton(
                      'Add',
                      key: const ValueKey('drum-add'),
                      icon: open ? Icons.close_rounded : Icons.add_rounded,
                      kind: BtnKind.ghost,
                      tooltip: 'Add a drum after the one shown',
                      onTap: e.canEditKit
                          ? () => e.setAddDrumOpen(!open)
                          : null,
                    )
                  else
                    AppIconButton(
                      open ? Icons.close_rounded : Icons.add_rounded,
                      key: const ValueKey('drum-add'),
                      tooltip: 'Add a drum after the one shown',
                      onTap: e.canEditKit
                          ? () => e.setAddDrumOpen(!open)
                          : null,
                    ),
                  AppIconButton(
                    Icons.keyboard_double_arrow_left_rounded,
                    key: const ValueKey('drum-collapse'),
                    tooltip: 'Make the drum list a rail (⇧⌘D)',
                    onTap: () => e.setDrumsCollapsed(true),
                  ),
                ],
              ),
            ),
          ),
          const Hr(),
          Expanded(
            child: ListView(
              primary: false,
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 16),
              children: [
                _KitFxRow(editor: e),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Container(height: 1, color: t.line),
                ),
                for (var i = 0; i < count; i++) ...[
                  _DrumRow(editor: e, index: i, wave: waves),
                  if (open && i == addAfter) AddDrumChoices(editor: e),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _KitFxRow extends StatelessWidget {
  const _KitFxRow({required this.editor});

  final EditorModel editor;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final on = editor.kitFx;
    return _Selectable(
      key: const ValueKey('drum-kit-fx'),
      on: on,
      onTap: () => editor.selectDrum(kKitFx),
      child: Row(
        children: [
          SizedBox(
            width: 34,
            child: Icon(
              Icons.tune_rounded,
              size: 18,
              color: on ? t.accent : t.text3,
            ),
          ),
          Expanded(
            child: _TwoLines(
              'Kit FX',
              'Filters, delay, reverb, comp',
              dim: false,
            ),
          ),
        ],
      ),
    );
  }
}

class _DrumRow extends StatelessWidget {
  const _DrumRow({
    required this.editor,
    required this.index,
    required this.wave,
  });

  final EditorModel editor;
  final int index;
  final bool wave;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final e = editor;
    final on = e.drum == index;
    final output = e.isOutputDrum(index);
    return _Selectable(
      key: ValueKey('drum-$index'),
      on: on,
      onTap: () => e.selectDrum(index),
      child: Row(
        children: [
          SizedBox(
            width: 34,
            child: Text(
              drumNoteName(index),
              maxLines: 1,
              style: t.cap.copyWith(
                color: on ? t.accent : t.text3,
                fontWeight: on ? FontWeight.w600 : null,
              ),
            ),
          ),
          Expanded(
            child: _TwoLines(
              e.drumName(index),
              drumDetail(e, index),
              dim: output,
            ),
          ),
          if (output) ...[
            const SizedBox(width: 6),
            Icon(Icons.settings_input_svideo_rounded, size: 16, color: t.text3),
          ] else if (e.drumAt(index).samplePath case final path
              when wave && path.isNotEmpty) ...[
            const SizedBox(width: 6),
            MiniWaveform(
              key: ValueKey('drum-wave-$index'),
              samples: e.samples,
              path: path,
              width: 46,
              height: 24,
              on: on,
            ),
          ],
        ],
      ),
    );
  }
}

/// A list row that lights when [on], as the module list's do.
class _Selectable extends StatelessWidget {
  const _Selectable({
    super.key,
    required this.on,
    required this.onTap,
    required this.child,
  });

  final bool on;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return HoverBox(
      onTap: onTap,
      builder: (_, hovered) => Container(
        margin: const EdgeInsets.only(bottom: 2),
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
        constraints: const BoxConstraints(minHeight: 52),
        decoration: BoxDecoration(
          color: on ? t.accentSoft : (hovered ? t.bg2 : Colors.transparent),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: on ? t.accentLine : Colors.transparent),
        ),
        child: child,
      ),
    );
  }
}

class _TwoLines extends StatelessWidget {
  const _TwoLines(this.title, this.detail, {required this.dim});

  final String title;
  final String detail;
  final bool dim;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: t.bodyM.copyWith(color: dim ? t.text3 : null),
        ),
        Text(
          detail,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: t.cap.copyWith(fontSize: 11, color: dim ? t.text3 : null),
        ),
      ],
    );
  }
}

/// Add's three choices (spec-v2 §13.0), under the drum they add after:
/// from a sample, a copy of the shown drum, or a synth drum.
class AddDrumChoices extends StatelessWidget {
  const AddDrumChoices({super.key, required this.editor});

  final EditorModel editor;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final e = editor;
    final i = e.drum;
    final after = i ?? e.drumCount - 1;
    final canCopy = i != null && !e.isOutputDrum(i);
    void run(Future<void> Function() action) {
      e.setAddDrumOpen(false);
      unawaited(action());
    }

    return Container(
      key: const ValueKey('drum-add-choices'),
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 4),
      decoration: BoxDecoration(
        color: t.bg0,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: t.accentLine),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 12, bottom: 4),
            child: Text(
              'Add a drum after ${e.drumName(after)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.cap,
            ),
          ),
          _Choice(
            key: const ValueKey('drum-add-sample'),
            icon: Icons.library_music_outlined,
            title: 'From a sample…',
            detail: 'No sample yet',
            onTap: () => run(e.addSampleDrum),
          ),
          if (canCopy)
            _Choice(
              key: const ValueKey('drum-add-copy'),
              icon: Icons.copy_rounded,
              title: 'Copy of ${e.drumName(i)}',
              detail: 'Same sample and settings',
              onTap: () => run(e.copyDrum),
            ),
          _Choice(
            key: const ValueKey('drum-add-synth'),
            icon: Icons.graphic_eq_rounded,
            title: 'Synth drum',
            detail: 'Oscillators, no sample',
            onTap: () => run(e.addSynthDrum),
          ),
        ],
      ),
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({
    super.key,
    required this.icon,
    required this.title,
    required this.detail,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return HoverBox(
      onTap: onTap,
      builder: (_, hovered) => Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        decoration: BoxDecoration(
          color: hovered ? t.bg2 : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          children: [
            Icon(icon, size: 18, color: t.accent),
            const SizedBox(width: 10),
            Expanded(child: _TwoLines(title, detail, dim: false)),
          ],
        ),
      ),
    );
  }
}

/// The drum column as a rail (spec-v2 §13.0): Kit FX and each drum as its
/// note and name, the shown one lit, still a tap to pick a drum; » opens the
/// column again, + opens it with Add's choices.
class DrumRail extends StatelessWidget {
  const DrumRail({super.key, required this.editor});

  final EditorModel editor;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final e = editor;
    Widget entry({
      required Key key,
      required bool on,
      required VoidCallback onTap,
      required Widget top,
      required String name,
      bool dim = false,
    }) => HoverBox(
      key: key,
      onTap: onTap,
      builder: (_, hovered) => Container(
        margin: const EdgeInsets.only(bottom: 2),
        constraints: const BoxConstraints(minHeight: 52),
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
        decoration: BoxDecoration(
          color: on ? t.accentSoft : (hovered ? t.bg2 : Colors.transparent),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: on ? t.accentLine : Colors.transparent),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            top,
            const SizedBox(height: 2),
            Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: t.cap.copyWith(
                fontSize: 11,
                color: dim ? t.text3 : t.text,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
    return Container(
      key: const ValueKey('drum-rail'),
      width: kDrumRailWidth,
      color: t.bg1,
      child: Column(
        children: [
          SizedBox(
            height: _headerHeight,
            child: Center(
              child: AppIconButton(
                Icons.keyboard_double_arrow_right_rounded,
                key: const ValueKey('drum-expand'),
                tooltip: 'Open the drum list (⇧⌘D)',
                onTap: () => e.setDrumsCollapsed(false),
              ),
            ),
          ),
          const Hr(),
          Expanded(
            child: ListView(
              primary: false,
              padding: const EdgeInsets.fromLTRB(6, 6, 6, 16),
              children: [
                entry(
                  key: const ValueKey('drum-kit-fx'),
                  on: e.kitFx,
                  onTap: () => e.selectDrum(kKitFx),
                  top: Icon(
                    Icons.tune_rounded,
                    size: 18,
                    color: e.kitFx ? t.accent : t.text3,
                  ),
                  name: 'Kit FX',
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Container(height: 1, color: t.line),
                ),
                for (var i = 0; i < e.drumCount; i++)
                  entry(
                    key: ValueKey('drum-$i'),
                    on: e.drum == i,
                    onTap: () => e.selectDrum(i),
                    top: Text(
                      drumNoteName(i),
                      style: t.cap.copyWith(
                        color: e.drum == i ? t.accent : t.text3,
                      ),
                    ),
                    name: e.drumName(i),
                    dim: e.isOutputDrum(i),
                  ),
                Center(
                  child: AppIconButton(
                    Icons.add_rounded,
                    key: const ValueKey('drum-rail-add'),
                    tooltip: 'Add a drum',
                    onTap: e.canEditKit
                        ? () {
                            e.setDrumsCollapsed(false);
                            e.setAddDrumOpen(true);
                          }
                        : null,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The drum bar over the editing area (spec-v2 §13.0): the shown drum's
/// note, name, "drum n of N", note and sample; rename, move up or down a
/// note, remove. For Kit FX, what it is.
class DrumBar extends StatelessWidget {
  const DrumBar({super.key, required this.editor, this.compact = false});

  final EditorModel editor;

  /// Remove as an icon only (narrow screens).
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final e = editor;
    final i = e.drum;
    if (i == null) {
      return Container(
        key: const ValueKey('drum-bar'),
        color: t.bg1,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            Icon(Icons.tune_rounded, size: 22, color: t.accent),
            const SizedBox(width: 12),
            Text('Kit FX', style: t.title),
            const SizedBox(width: 12),
            Flexible(
              child: Text(
                "The Kit's own effects, on every drum together. Saved in the "
                'Kit file.',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.cap,
              ),
            ),
          ],
        ),
      );
    }
    final n = e.drumCount;
    final d = e.drumAt(i);
    final sample = d.kind == 'sound'
        ? (d.samplePath.isEmpty ? 'no sample' : sampleFileName(d.samplePath))
        : drumDetail(e, i);
    final can = e.canEditKit;
    return Container(
      key: const ValueKey('drum-bar'),
      color: t.bg1,
      padding: const EdgeInsets.only(left: 16, right: 8),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: t.bg2,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: t.line),
            ),
            child: Text(
              drumNoteName(i),
              style: t.cap.copyWith(
                color: t.accent,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  e.drumName(i),
                  key: const ValueKey('drum-bar-name'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.title,
                ),
                Text(
                  'drum ${i + 1} of $n  ·  note ${drumNoteName(i)}  ·  $sample',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.cap,
                ),
              ],
            ),
          ),
          if (!e.isOutputDrum(i))
            AppIconButton(
              Icons.edit_outlined,
              key: const ValueKey('drum-rename'),
              tooltip: 'Rename the drum',
              onTap: can ? () => unawaited(renameDrumDialog(context, e)) : null,
            ),
          const Spacer(),
          AppIconButton(
            Icons.arrow_upward_rounded,
            key: const ValueKey('drum-up'),
            tooltip: 'Move it up a note',
            onTap: can && i > 0 ? () => unawaited(e.moveDrum(-1)) : null,
          ),
          AppIconButton(
            Icons.arrow_downward_rounded,
            key: const ValueKey('drum-down'),
            tooltip: 'Move it down a note',
            onTap: can && i < n - 1 ? () => unawaited(e.moveDrum(1)) : null,
          ),
          const SizedBox(width: 4),
          if (compact)
            AppIconButton(
              Icons.delete_outline_rounded,
              key: const ValueKey('drum-remove'),
              tooltip: n > 1 ? 'Remove the drum' : 'A Kit keeps one drum',
              onTap: can && n > 1 ? () => unawaited(e.removeDrum()) : null,
            )
          else
            AppButton(
              'Remove',
              key: const ValueKey('drum-remove'),
              icon: Icons.delete_outline_rounded,
              kind: BtnKind.ghost,
              tooltip: n > 1 ? 'Remove the drum' : 'A Kit keeps one drum',
              onTap: can && n > 1 ? () => unawaited(e.removeDrum()) : null,
            ),
        ],
      ),
    );
  }
}

/// Asks for drum's new name (spec-v2 §13.1: the Setting
/// `soundSources.<i>.name`), refusing another drum's in any case.
Future<void> renameDrumDialog(BuildContext context, EditorModel e) async {
  final i = e.drum;
  if (i == null) return;
  final name = await showDialog<String>(
    context: context,
    builder: (_) => _RenameDialog(editor: e, index: i),
  );
  if (name != null && e.drum == i) await e.renameDrum(name);
}

class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.editor, required this.index});

  final EditorModel editor;
  final int index;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final TextEditingController _name = TextEditingController(
    text: widget.editor.drumName(widget.index),
  );

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  String? get _error => widget.editor.drumNameError(widget.index, _name.text);

  void _ok() {
    if (_error == null) Navigator.of(context).pop(_name.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final error = _error;
    return AlertDialog(
      backgroundColor: t.bg1,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: t.lineStrong),
      ),
      title: Text(
        'Rename ${widget.editor.drumName(widget.index)}',
        style: t.title,
      ),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SearchField(
              key: const ValueKey('drum-rename-name'),
              controller: _name,
              hint: 'Name',
              icon: null,
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _ok(),
            ),
            const SizedBox(height: 8),
            Text(
              error ?? 'Saved in the Kit file with the drum',
              key: const ValueKey('drum-rename-note'),
              style: t.small.copyWith(color: error != null ? t.err : null),
            ),
          ],
        ),
      ),
      actions: [
        AppButton(
          'Cancel',
          key: const ValueKey('drum-rename-cancel'),
          kind: BtnKind.ghost,
          onTap: () => Navigator.of(context).pop(),
        ),
        AppButton(
          'Rename',
          key: const ValueKey('drum-rename-ok'),
          kind: BtnKind.primary,
          onTap: error == null ? _ok : null,
        ),
      ],
    );
  }
}

/// What a MIDI or gate drum shows instead of modules (spec-v2 §13.1): it
/// plays and saves, but isn't edited.
class OutputDrumPanel extends StatelessWidget {
  const OutputDrumPanel({super.key, required this.editor, required this.index});

  final EditorModel editor;
  final int index;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final gate = editor.drumAt(index).kind == 'gate';
    final name = editor.drumName(index);
    final output = editor.drumOutput(index);
    return Container(
      key: const ValueKey('drum-output-panel'),
      color: t.bg0,
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
      alignment: Alignment.topLeft,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(
                Icons.settings_input_svideo_rounded,
                size: 22,
                color: t.text3,
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  '$name is a ${gate ? 'gate' : 'MIDI'} drum',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.title,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            // The output in the sentence once the Kit's XML has given it.
            'It sends ${output ?? (gate ? 'a gate' : 'MIDI')} instead of '
            'making a sound. The app keeps it in the Kit, on its note, and '
            'saves it as it was. Edit it on the Deluge.',
            key: const ValueKey('drum-output'),
            style: t.small,
          ),
        ],
      ),
    );
  }
}

/// A Kit's play strip pads (spec-v2 §13.0): drum i on MIDI note 36 + i, a
/// page of pads at a time, each at least 48 dp. A pad plays its drum and
/// shows it.
/// Drum [i]'s pad name. After a slice the pads read Slice 1 … Slice N
/// (spec-v2 §13.6): the slicer names drum i (from the second) `i + 1`, and
/// the first keeps its name, so a drum reads Slice i + 1 when it has the
/// slicer's number (the first: when the second is named 2). A drum named
/// 1 or 808 in any other Kit keeps its name.
String padName(EditorModel e, int i) {
  bool numbered(int j) => j < e.drumCount && e.drumName(j) == '${j + 1}';
  return (i == 0 ? numbered(1) : numbered(i))
      ? 'Slice ${i + 1}'
      : e.drumName(i);
}

class DrumPads extends StatefulWidget {
  const DrumPads({
    super.key,
    required this.editor,
    required this.enabled,
    this.height = 96,
    this.pageButtons = true,
  });

  final EditorModel editor;
  final bool enabled;
  final double height;

  /// Whether the page buttons sit at the pads' left (the play strip's
  /// octave place).
  final bool pageButtons;

  /// A pad's width and the gap after it.
  static const double padWidth = 80;
  static const double gap = 4;

  @override
  State<DrumPads> createState() => _DrumPadsState();
}

class _DrumPadsState extends State<DrumPads> {
  int _page = 0;

  /// Held drums by pointer.
  final Map<int, int> _held = {};

  void _down(int pointer, int i) {
    if (!widget.enabled) return;
    _up(pointer);
    _held[pointer] = i;
    final e = widget.editor;
    e.selectDrum(i);
    unawaited(e.playNote(kFirstDrumNote + i, on: true));
    setState(() {});
  }

  void _up(int pointer) {
    final i = _held.remove(pointer);
    if (i == null) return;
    unawaited(widget.editor.playNote(kFirstDrumNote + i, on: false));
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    for (final p in _held.keys.toList()) {
      _up(p);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final e = widget.editor;
    final count = e.drumCount;
    return LayoutBuilder(
      builder: (context, box) {
        const step = DrumPads.padWidth + DrumPads.gap;
        final buttons = widget.pageButtons ? 56.0 : 0.0;
        var perPage = ((box.maxWidth + DrumPads.gap) / step).floor();
        final pages = perPage >= count ? 1 : null;
        if (pages == null) {
          perPage = ((box.maxWidth - buttons + DrumPads.gap) / step).floor();
        }
        perPage = perPage.clamp(1, count < 1 ? 1 : count);
        final last = count == 0 ? 0 : (count - 1) ~/ perPage;
        final page = _page.clamp(0, last);
        final first = page * perPage;
        final shown = [
          for (var i = first; i < count && i < first + perPage; i++) i,
        ];
        return SizedBox(
          height: widget.height,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (pages == null && widget.pageButtons) ...[
                Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    AppIconButton(
                      Icons.keyboard_arrow_up_rounded,
                      key: const ValueKey('drum-pads-up'),
                      tooltip: 'The drums before',
                      onTap: page > 0
                          ? () => setState(() => _page = page - 1)
                          : null,
                    ),
                    AppIconButton(
                      Icons.keyboard_arrow_down_rounded,
                      key: const ValueKey('drum-pads-down'),
                      tooltip: 'The drums after',
                      onTap: page < last
                          ? () => setState(() => _page = page + 1)
                          : null,
                    ),
                  ],
                ),
                const SizedBox(width: 8),
              ],
              for (final i in shown) ...[
                _pad(t, e, i),
                const SizedBox(width: DrumPads.gap),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _pad(AppTokens t, EditorModel e, int i) {
    final on = e.drum == i;
    final held = _held.containsValue(i);
    final dim = e.isOutputDrum(i);
    return Listener(
      key: ValueKey('drum-pad-$i'),
      onPointerDown: (ev) => _down(ev.pointer, i),
      onPointerUp: (ev) => _up(ev.pointer),
      onPointerCancel: (ev) => _up(ev.pointer),
      child: Opacity(
        opacity: widget.enabled ? 1 : 0.5,
        child: Container(
          width: DrumPads.padWidth,
          padding: const EdgeInsets.fromLTRB(8, 8, 6, 8),
          decoration: BoxDecoration(
            color: held ? t.accentSoft : t.bg2,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: on ? t.accentLine : t.line),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                drumNoteName(i),
                style: t.cap.copyWith(fontSize: 11, color: t.text3),
              ),
              const Spacer(),
              Text(
                padName(e, i),
                key: ValueKey('drum-pad-name-$i'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: t.small.copyWith(
                  fontWeight: FontWeight.w600,
                  color: dim ? t.text3 : t.text,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
