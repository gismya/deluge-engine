import 'dart:async';

import 'package:deluge_engine_gui/catalogue/cables.dart';
import 'package:deluge_engine_gui/catalogue/catalogue.g.dart';
import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:deluge_engine_gui/editor/controls.dart';
import 'package:deluge_engine_gui/editor/module_list.dart';
import 'package:deluge_engine_gui/editor/modules.dart';
import 'package:deluge_engine_gui/editor/pads.dart';
import 'package:deluge_engine_gui/editor/sources.dart';
import 'package:deluge_engine_gui/model/editor_model.dart';
import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

/// The column heads' height.
const double _headHeight = 20;

/// The gaps between pads (inside each pad's hit area).
const double _gapX = 4;
const double _gapY = 2;

/// A pad's least hit area, its gap included (spec-v2 §11.1).
const double _minPitch = 48;

/// The gap before the two mod-source columns.
const double _sourceGap = 12;

/// Room under a grid that scrolls sideways, for its scrollbar.
const double _scrollbarRoom = 10;

/// The grid's least height (its heads and eight 48 dp rows, with room for a
/// sideways scrollbar); under it the screen scrolls.
const double kPadGridHeight =
    4 + _headHeight + 8 * _minPitch + 2 + _scrollbarRoom;

/// The pad view's least height under 900 dp, where the grid sits between
/// the header and the detail pane: its header, note and grid, and a pane
/// of [pane].
double padViewNarrowHeight(double pane) =>
    kEditorHeaderHeight + _noteHeight + 1 + kPadGridHeight + 1 + pane;

/// The note line's height: two lines.
const double _noteHeight = 40;

/// The pad grid view (spec-v2 §11.6): the Deluge's 16 × 8 shortcut grid at
/// its firmware places, beside the same detail pane as the module list
/// ([pane]). A pad selects its Setting; a second tap on the selected pad
/// shows its second layer. With [sources], the two mod-source columns
/// follow: select a Setting, then tap a source to patch a cable into it, as
/// on the Deluge. Pads the sound doesn't use are greyed, and a tap says why.
///
/// Beside the pane ([paneWidth] wide), the header (Modules | Pads, Show
/// hidden) and the note sit over the pane, so the grid's rows keep 48 dp;
/// when [narrow], the header, the grid and the pane stack.
class PadView extends StatefulWidget {
  const PadView({
    super.key,
    required this.editor,
    required this.pane,
    this.sources = true,
    this.narrow = false,
    this.paneWidth = 300,
  });

  final EditorModel editor;
  final Widget pane;
  final bool sources;
  final bool narrow;
  final double paneWidth;

  @override
  State<PadView> createState() => _PadViewState();
}

class _PadViewState extends State<PadView> {
  /// The columns showing their second layer.
  final Set<int> _layer2 = {};

  /// The source pads (x, y) showing their second layer.
  final Set<(int, int)> _sourceLayer2 = {};

  /// What the last tap said, or null for the summary.
  String? _note;

  /// The sound, selection and open cable [_note] was said about: any
  /// other makes it stale.
  (int, String?, String?)? _noteAbout;

  /// The cable the last source tap made, the sound it was made in and the
  /// edit seq that made it: a second tap takes it back only while nothing
  /// else was sent and the editor stayed as the make left it.
  (String, int, int)? _made;

  /// The editor as the make left it ([_now]); any change forgets [_made] (a
  /// recovery reopen keeps the sound's generation and the seq, but clears
  /// the open cable).
  (int, String?, String?)? _madeAbout;

  final ScrollController _sideways = ScrollController();

  EditorModel get _e => widget.editor;

  (int, String?, String?) get _now =>
      (_e.soundGeneration, _e.selected, _e.editingCable);

  @override
  void initState() {
    super.initState();
    widget.editor.addListener(_onEditor);
  }

  @override
  void didUpdateWidget(PadView old) {
    super.didUpdateWidget(old);
    if (old.editor != widget.editor) {
      old.editor.removeListener(_onEditor);
      widget.editor.addListener(_onEditor);
      _made = null;
    }
  }

  @override
  void dispose() {
    widget.editor.removeListener(_onEditor);
    _sideways.dispose();
    super.dispose();
  }

  void _onEditor() {
    if (_made != null && _madeAbout != _now) _made = null;
  }

  CatalogueSetting? get _selected {
    final name = _e.selected;
    return name == null ? null : settingNamed(name);
  }

  /// Column [x]'s layer: the selected Setting's, if it is on that column's
  /// layered pads, else the last one tapped.
  int _layerOf(int x) {
    final p = _selected?.pad;
    if (p != null && p.x == x && hasSecondLayer(x, p.y)) return p.layer;
    return _layer2.contains(x) ? 2 : 1;
  }

  /// The Setting pad ([x], [y]) shows now.
  CatalogueSetting? _settingAt(int x, int y) {
    final layer = hasSecondLayer(x, y) ? _layerOf(x) : 1;
    return padSettingAt(x, y, layer);
  }

  int _sourceLayerOf(int x, int y) {
    if (!sourceHasSecondLayer(x, y)) return 1;
    final editing = _e.editingCable;
    if (editing != null) {
      final (source, _, _) = parseCableKey(editing);
      if (source == padSourceAt(x, y, 2)) return 2;
      if (source == padSourceAt(x, y, 1)) return 1;
    }
    return _sourceLayer2.contains((x, y)) ? 2 : 1;
  }

  String _path(CatalogueSetting s) => s.menuPath.join(' › ');

  /// Says [note] about the editor as it is now.
  void _say(String note) => setState(() {
    _note = note;
    _noteAbout = _now;
  });

  void _tapAction(PadAction a) {
    _made = null;
    _say(a.note);
  }

  void _tapSetting(int x, int y) {
    var s = _settingAt(x, y);
    if (s == null) return;
    final layered = hasSecondLayer(x, y);
    if (layered && _e.selected == s.name) {
      final layer = 3 - _layerOf(x);
      layer == 2 ? _layer2.add(x) : _layer2.remove(x);
      s = padSettingAt(x, y, layer)!;
    } else if (layered) {
      _layerOf(x) == 2 ? _layer2.add(x) : _layer2.remove(x);
    }
    _made = null;
    if (s.notInPreset) {
      final whose = s.name.startsWith('song.')
          ? "the Song's reverb, not this sound's"
          : "the clip's, not this sound's";
      _say(
        _e.tryUnsaved && isNotSaved(s)
            ? '${_path(s)}: $whose. It isn\'t in the preset: try it in Not '
                  'saved, in the module list.'
            : '${_path(s)}: $whose. It isn\'t in the preset, so the editor '
                  'leaves it out.',
      );
      return;
    }
    _e.selectSetting(s.name, module: moduleFor(s.name)?.key);
    final why = _e.hidden[s.name];
    if (why != null) {
      _say(
        '${_path(s)}: greyed. $why. The Deluge greys this pad too; it keeps '
        'its value.',
      );
    } else if (s.readOnly) {
      _say('${_path(s)}: Not editable in the app yet.');
    } else if (layered) {
      final other = padSettingAt(x, y, 3 - _layerOf(x))!;
      _say('${_path(s)}  ·  Tap it again for ${_path(other)}');
    } else {
      _say(_path(s));
    }
  }

  void _tapSource(int x, int y) {
    final s = _selected;
    if (s == null) {
      _say(
        'Select a Setting first: tap its pad, then a source to patch a cable '
        'into it.',
      );
      return;
    }
    final target = patchTargetOf(s);
    if (target == null) {
      _say("${_path(s)} can't take a cable.");
      return;
    }
    // As the module view: a greyed row has no cable button.
    final greyed = s.readOnly
        ? 'Not editable in the app yet'
        : _e.hidden[s.name];
    if (greyed != null) {
      _say('${_path(s)} is greyed ($greyed): it takes no cable.');
      return;
    }
    var layer = _sourceLayerOf(x, y);
    var source = padSourceAt(x, y, layer)!;
    if (sourceHasSecondLayer(x, y) &&
        _e.editingCable == cableKey(source, target)) {
      // A second tap: the pad's other layer, as on the Deluge. The cable the
      // first tap made goes again if nothing was sent since (no other
      // sound, no amount, polarity, undo or other edit).
      final made = _made;
      if (made != null &&
          made.$1 == cableKey(source, target) &&
          made.$2 == _e.soundGeneration &&
          made.$3 == _e.editSeq &&
          // Counts a make the Engine hasn't answered yet.
          _e.cableAmount(made.$1) != 0) {
        unawaited(_e.deleteCable(made.$1));
      }
      layer = 3 - layer;
      layer == 2 ? _sourceLayer2.add((x, y)) : _sourceLayer2.remove((x, y));
      source = padSourceAt(x, y, layer)!;
    }
    _made = null;
    final key = cableKey(source, target);
    // A cable whose delete is still unanswered is gone: make it again.
    if (_e.cableNamed(key) != null && _e.cableAmount(key) != 0) {
      // A cable the firmware refuses, kept from a file, opens too: the pane
      // greys it and offers Delete (§11.5).
      if (_e.editingCable != key) _e.editCable(key);
      _say('${SourceLook.of(source).label} → ${_path(s)}');
    } else if (!_e.sourcesInto(target).contains(source)) {
      final why = _e.cableRefusal(key) ?? "the Deluge doesn't allow it";
      _say("Can't patch ${SourceLook.of(source).label} to ${_path(s)}: $why.");
    } else {
      unawaited(_e.makeCable(source, target));
      _made = (key, _e.soundGeneration, _e.editSeq);
      _madeAbout = _now;
      _say(
        '${SourceLook.of(source).label} → ${_path(s)}: a new cable. Set its amount '
        'in the pane.',
      );
    }
  }

  int _greyedCount() {
    var n = 0;
    for (var x = 0; x < 16; x++) {
      for (var y = 0; y < 8; y++) {
        final s = _settingAt(x, y);
        if (s != null && _greyed(s)) n++;
      }
    }
    return n;
  }

  bool _greyed(CatalogueSetting s) =>
      s.notInPreset || s.readOnly || _e.hidden.containsKey(s.name);

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    if (_noteAbout != _now) _note = null;
    final header = SizedBox(
      height: kEditorHeaderHeight,
      child: Padding(
        padding: const EdgeInsets.only(left: 8, right: 4),
        child: Row(
          children: [
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: ShowHiddenButton(editor: _e),
              ),
            ),
            // At the right end, where the module view's pane title has it.
            EditorViewToggle(editor: _e),
          ],
        ),
      ),
    );
    final note = SizedBox(
      height: _noteHeight,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
        child: Align(
          alignment: Alignment.topLeft,
          child: Text(
            _note ?? '${modeName(_e)}  ·  ${_greyedCount()} pads greyed',
            key: const ValueKey('pad-note'),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: t.cap,
          ),
        ),
      ),
    );
    final grid = ColoredBox(color: t.bg1, child: _grid(context));
    if (widget.narrow) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ColoredBox(
            color: t.bg1,
            child: Column(children: [header, note]),
          ),
          const Hr(),
          SizedBox(height: kPadGridHeight, child: grid),
          const Hr(),
          Expanded(child: widget.pane),
        ],
      );
    }
    return Row(
      children: [
        Expanded(child: grid),
        const Vr(),
        SizedBox(
          width: widget.paneWidth,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ColoredBox(
                color: t.bg1,
                child: Column(children: [header, note]),
              ),
              const Hr(),
              Expanded(child: widget.pane),
            ],
          ),
        ),
      ],
    );
  }

  Widget _grid(BuildContext context) {
    final cols = widget.sources ? 18 : 16;
    Widget row(Widget Function(int x) cell) => Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var x = 0; x < cols; x++) ...[
          if (x == 16) const SizedBox(width: _sourceGap),
          Expanded(child: cell(x)),
        ],
      ],
    );
    return LayoutBuilder(
      builder: (context, box) {
        Widget grid({double bottom = 2}) => Padding(
          padding: EdgeInsets.fromLTRB(12, 4, 8, bottom),
          child: Column(
            children: [
              SizedBox(height: _headHeight, child: row(_head)),
              for (var y = 7; y >= 0; y--)
                Expanded(
                  child: row(
                    (x) => x < 16 ? _pad(context, x, y) : _source(x, y),
                  ),
                ),
            ],
          ),
        );
        // Pads keep 48 dp: a grid that can't fit scrolls sideways, with its
        // scrollbar always shown (nothing needs a hover).
        final least = 20 + cols * _minPitch + (widget.sources ? _sourceGap : 0);
        if (box.maxWidth >= least) return grid();
        return Scrollbar(
          controller: _sideways,
          thumbVisibility: true,
          child: SingleChildScrollView(
            key: const ValueKey('pad-grid-scroll'),
            controller: _sideways,
            primary: false,
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: least,
              height: box.maxHeight,
              child: grid(bottom: 2 + _scrollbarRoom),
            ),
          ),
        );
      },
    );
  }

  Widget _head(int x) {
    final t = AppTokens.of(context);
    final fm = _e.value('mode')?.text == 'fm';
    final text = x >= 16
        ? (x == 16 ? 'Mod' : 'sources')
        : padColumnHead(x, layer: _layerOf(x), fm: fm);
    return Padding(
      padding: const EdgeInsets.only(right: _gapX),
      child: Text(
        text,
        maxLines: 2,
        overflow: TextOverflow.clip,
        style: t.label.copyWith(
          fontSize: 9,
          letterSpacing: 0.2,
          height: 1.15,
          color: x >= 16 ? t.accent : t.text3,
        ),
      ),
    );
  }

  Widget _pad(BuildContext context, int x, int y) {
    final t = AppTokens.of(context);
    final s = _settingAt(x, y);
    if (s == null) {
      final action = padActionAt(x, y, kind: _e.kind);
      if (action == null) return const _EmptyPad();
      // Unlit: no shortcut colour, as the Deluge leaves an action's pad.
      return _PadBox(
        key: ValueKey('pad-$x-$y'),
        dimKey: ValueKey('pad-dim-$x-$y'),
        hue: t.bg3,
        label: action.label,
        labelKey: ValueKey('pad-label-$x-$y'),
        value: '',
        on: false,
        dim: !action.used,
        unlit: true,
        onTap: () => _tapAction(action),
      );
    }
    final e = _e;
    final hue = padHue(x, y) ?? t.text3;
    final selected = e.selected;
    final on =
        selected != null &&
        padSettingsAt(x, y, s.pad!.layer).any((p) => p.name == selected);
    final layered = hasSecondLayer(x, y);
    return _PadBox(
      key: ValueKey('pad-$x-$y'),
      dimKey: ValueKey('pad-dim-$x-$y'),
      hue: hue,
      label: padLabel(s),
      labelKey: ValueKey('pad-label-$x-$y'),
      value: shownValue(e, s),
      on: on,
      dim: _greyed(s),
      layer: layered ? _layerOf(x) : null,
      dots: [
        for (final c in e.cablesInto(s.name))
          SourceLook.of(c.cable.source).color,
      ],
      onTap: () => _tapSetting(x, y),
    );
  }

  Widget _source(int col, int y) {
    final x = col - 16 + kSourceColumn;
    final source = padSourceAt(x, y, _sourceLayerOf(x, y));
    if (source == null) return const _EmptyPad();
    final e = _e;
    final s = _selected;
    final target = s == null ? null : patchTargetOf(s);
    final key = target == null ? null : cableKey(source, target);
    final feeds = key != null && e.cableNamed(key) != null;
    final can = target != null && e.sourcesInto(target).contains(source);
    return _PadBox(
      key: ValueKey('pad-source-$x-$y'),
      dimKey: ValueKey('pad-source-dim-$x-$y'),
      hue: SourceLook.of(source).color,
      label: SourceLook.of(source).short,
      value: feeds ? formatCableAmount(e.cableAmount(key)) : '',
      on: key != null && e.editingCable == key,
      lit: feeds,
      dim: !can && !feeds,
      layer: sourceHasSecondLayer(x, y) ? _sourceLayerOf(x, y) : null,
      onTap: () => _tapSource(x, y),
    );
  }
}

class _EmptyPad extends StatelessWidget {
  const _EmptyPad();

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return Padding(
      padding: const EdgeInsets.only(right: _gapX, bottom: _gapY),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: t.line.withValues(alpha: 0.5)),
        ),
      ),
    );
  }
}

/// One pad: its colour stripe, short name, layer, value and cable dots.
class _PadBox extends StatelessWidget {
  const _PadBox({
    super.key,
    required this.dimKey,
    required this.hue,
    required this.label,
    required this.value,
    required this.on,
    required this.dim,
    required this.onTap,
    this.labelKey,
    this.layer,
    this.dots = const [],
    this.lit = false,
    this.unlit = false,
  });

  final Key dimKey;

  /// No shortcut colour: an action's pad.
  final bool unlit;
  final Color hue;
  final String label;
  final Key? labelKey;
  final String value;
  final bool on;
  final bool dim;
  final bool lit;
  final int? layer;
  final List<Color> dots;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return Opacity(
      key: dimKey,
      opacity: dim ? 0.3 : 1,
      child: HoverBox(
        onTap: onTap,
        builder: (_, hovered) => Padding(
          padding: const EdgeInsets.only(right: _gapX, bottom: _gapY),
          child: Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: on
                  ? t.accentSoft
                  : (lit
                        ? hue.withValues(alpha: 0.16)
                        : (hovered ? t.bg2 : t.bg1)),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: on
                    ? t.accent
                    : (lit ? hue.withValues(alpha: 0.6) : t.line),
              ),
            ),
            child: Stack(
              children: [
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: 3,
                  child: ColoredBox(
                    color: dim || unlit ? t.bg3 : hue.withValues(alpha: 0.8),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(7, 4, 4, 3),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                label,
                                key: labelKey,
                                maxLines: 1,
                                style: t.cap.copyWith(
                                  fontSize: 11,
                                  color: on
                                      ? t.text
                                      : (unlit ? t.text3 : t.text2),
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                          if (layer != null)
                            Text(
                              '$layer',
                              style: t.label.copyWith(
                                fontSize: 9,
                                color: layer == 2
                                    ? t.warn
                                    : t.text3.withValues(alpha: 0.7),
                              ),
                            ),
                        ],
                      ),
                      const Spacer(),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              value,
                              maxLines: 1,
                              overflow: TextOverflow.clip,
                              softWrap: false,
                              style: t.numSmall.copyWith(
                                fontSize: 11,
                                color: t.text3,
                              ),
                            ),
                          ),
                          for (final c in dots.take(3))
                            Container(
                              width: 5,
                              height: 5,
                              margin: const EdgeInsets.only(left: 2),
                              decoration: BoxDecoration(
                                color: c,
                                shape: BoxShape.circle,
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
