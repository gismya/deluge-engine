import 'dart:async';

import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// The two lists of presets on the card.
enum PresetKind { synth, kit }

/// The kind of preset [path] names, or null for anything else (a sample).
PresetKind? presetKindOf(String? path) => switch (soundKind(path)) {
  'Synth' => PresetKind.synth,
  'Kit' => PresetKind.kit,
  _ => null,
};

/// The picker: the one way to change a sound (spec §8). A header names the
/// target and its sound, then tabs for [kinds], a search, and every preset of
/// the chosen kind. A tap on a row picks it and auditions it; a row's play
/// button only auditions.
///
/// Setup passes the selected channel. The Piece screen passes the selected
/// Part or lane, a single kind, and its Palette as [top].
class SoundPicker extends StatefulWidget {
  const SoundPicker({
    super.key,
    required this.model,
    required this.target,
    required this.heading,
    required this.current,
    required this.onPick,
    this.kinds = PresetKind.values,
    this.actions = const [],
    this.top,
    this.auditionOnPick = true,
    this.noListText,
  });

  final AppModel model;

  /// What the picker picks for. When it changes, the tabs follow [current].
  final Object target;

  /// The label over the current sound, such as `Channel 1  ·  Synth`.
  final String heading;

  /// The target's sound now, or null.
  final String? current;

  final void Function(String path) onPick;

  /// The lists offered, one tab each when there are several.
  final List<PresetKind> kinds;

  /// Buttons after the header's play button, such as clear or close.
  final List<Widget> actions;

  /// Shown between the header and the lists, such as a Palette.
  final Widget? top;

  /// Whether a pick also auditions. Setup turns it off when every other
  /// channel is bound, because the audition would find no channel free.
  final bool auditionOnPick;

  /// Shown instead of the search and the list when [kinds] is empty, such as
  /// for a Kit lane, which takes a sample.
  final String? noListText;

  @override
  State<SoundPicker> createState() => _SoundPickerState();
}

class _SoundPickerState extends State<SoundPicker> {
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  late PresetKind? _kind = _kindFor(widget.current);

  PresetKind? _kindFor(String? path) {
    if (widget.kinds.isEmpty) return null;
    final k = presetKindOf(path);
    return k != null && widget.kinds.contains(k) ? k : widget.kinds.first;
  }

  @override
  void didUpdateWidget(SoundPicker old) {
    super.didUpdateWidget(old);
    if (old.target != widget.target || !widget.kinds.contains(_kind)) {
      _kind = _kindFor(widget.current);
    }
  }

  @override
  void dispose() {
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  List<pb.PresetEntry> _entries(PresetKind kind) => kind == PresetKind.kit
      ? widget.model.catalog.kits
      : widget.model.catalog.synths;

  void _audition(String path) => unawaited(widget.model.auditionSound(path));

  void _pick(String path) {
    widget.onPick(path);
    if (widget.auditionOnPick) _audition(path);
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final m = widget.model;
    final canAudition = m.hasCapability('audition');
    final current = widget.current;
    final kind = _kind;
    final all = kind == null ? const <pb.PresetEntry>[] : _entries(kind);
    final q = _search.text.trim().toLowerCase();
    final shown = q.isEmpty
        ? all
        : [
            for (final e in all)
              if (e.name.toLowerCase().contains(q)) e,
          ];
    final noun = kind == PresetKind.kit ? 'kits' : 'synths';

    return KeyBindings(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.slash):
            _searchFocus.requestFocus,
      },
      child: Container(
        color: t.bg1,
        // In a short window (under the Setup pads or the Piece at 640 × 560)
        // the picker scrolls, keeping two rows of the list.
        child: FillOrScroll(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: t.bar,
                child: Padding(
                  padding: const EdgeInsets.only(left: 16, right: 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SectionLabel(widget.heading),
                            const SizedBox(height: 4),
                            if (current == null)
                              Text(
                                'Empty',
                                style: t.title.copyWith(color: t.text3),
                              )
                            else
                              SoundName(current, style: t.title),
                          ],
                        ),
                      ),
                      if (canAudition)
                        AppIconButton(
                          Icons.play_arrow_rounded,
                          key: const ValueKey('picker-audition'),
                          filled: true,
                          tooltip: 'Audition',
                          onTap: current == null
                              ? null
                              : () => _audition(current),
                        ),
                      ...widget.actions,
                    ],
                  ),
                ),
              ),
              const Hr(),
              if (widget.top != null) ...[widget.top!, const Hr()],
              if (kind == null)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(widget.noListText ?? '', style: t.small),
                  ),
                )
              else ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (widget.kinds.length > 1) ...[
                        SegmentedControl<PresetKind>(
                          items: {
                            for (final k in widget.kinds)
                              k: k == PresetKind.kit
                                  ? 'Kits  ${_entries(k).length}'
                                  : 'Synths  ${_entries(k).length}',
                          },
                          value: kind,
                          expand: true,
                          onChanged: (k) => setState(() => _kind = k),
                        ),
                        const SizedBox(height: 8),
                      ],
                      SearchField(
                        key: const ValueKey('picker-search'),
                        controller: _search,
                        focusNode: _searchFocus,
                        hint: 'Any of ${all.length} $noun',
                        onChanged: (_) => setState(() {}),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: FillOrScroll.minHeight(
                    2 * t.row,
                    shown.isEmpty
                        ? Padding(
                            padding: const EdgeInsets.all(16),
                            child: Text(
                              q.isEmpty
                                  ? 'No $noun on the card.'
                                  : 'Nothing matches "${_search.text.trim()}".',
                              style: t.small,
                            ),
                          )
                        : ListView.builder(
                            padding: const EdgeInsets.only(bottom: 8),
                            itemCount: shown.length,
                            itemBuilder: (_, i) {
                              final path = shown[i].path;
                              return PresetRow(
                                key: ValueKey('preset-row-$path'),
                                path: path,
                                current: path == current,
                                playing: m.auditioningPath == path,
                                onTap: () => _pick(path),
                                onAudition: canAudition
                                    ? () => _audition(path)
                                    : null,
                              );
                            },
                          ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// One preset in a list: its number and name, a check when it is the current
/// sound, and a play button that auditions it ([onAudition]; none when null).
class PresetRow extends StatelessWidget {
  const PresetRow({
    super.key,
    required this.path,
    this.current = false,
    this.playing = false,
    this.onTap,
    this.onAudition,
  });

  final String path;
  final bool current;
  final bool playing;
  final VoidCallback? onTap;
  final VoidCallback? onAudition;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return HoverBox(
      onTap: onTap,
      builder: (_, hovered) => Container(
        height: t.row,
        margin: const EdgeInsets.symmetric(horizontal: 6),
        padding: EdgeInsets.only(left: 10, right: onAudition == null ? 10 : 0),
        decoration: BoxDecoration(
          color: current
              ? t.accentSoft
              : (hovered ? t.bg2 : Colors.transparent),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          children: [
            Expanded(child: SoundName(path, style: current ? t.bodyM : t.body)),
            if (current) Icon(Icons.check, size: 18, color: t.accent),
            if (onAudition != null)
              SizedBox(
                width: 48,
                child: playing
                    ? Icon(Icons.volume_up_rounded, size: 20, color: t.accent)
                    : AppIconButton(
                        Icons.play_arrow_rounded,
                        key: ValueKey('preset-audition-$path'),
                        tooltip: 'Audition',
                        onTap: onAudition,
                      ),
              ),
          ],
        ),
      ),
    );
  }
}
