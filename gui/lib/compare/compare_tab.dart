import 'dart:async';
import 'dart:math';

import 'package:deluge_engine_gui/compare/waveform.dart';
import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/model/piece_slots.dart';
import 'package:deluge_engine_gui/model/state_store.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

/// The Compare tab (spec §8): A and B on one time axis with the Sections
/// between them, then the Piece as a table of A's Sound picks beside the
/// working picks. It keeps no state: everything lives in [AppModel].
class CompareTab extends StatelessWidget {
  const CompareTab({super.key, required this.model, required this.onExport});

  final AppModel model;

  /// Asks where to export Render [id] and exports it.
  final void Function(String id) onExport;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final warnings = model.activeRender?.warnings ?? const <String>[];
      final voices = model.voiceWarningText([
        for (final r in [model.slotA, model.slotB])
          if (r != null && model.voicesOver(r.peakVoices)) (r.id, r.peakVoices),
      ]);
      final t = AppTokens.of(context);
      // In a short window the tab scrolls, keeping the table's head and two
      // rows.
      return FillOrScroll(
        child: Column(
          children: [
            _Hero(model: model, narrow: box.maxWidth < 900, onExport: onExport),
            const Hr(),
            if (voices != null) ...[
              _Strip(
                key: const ValueKey('compare-voice-warning'),
                text: voices,
              ),
              const Hr(),
            ],
            if (warnings.isNotEmpty) ...[
              _Warnings(warnings: warnings),
              const Hr(),
            ],
            Expanded(
              child: FillOrScroll.minHeight(
                _DiffTable.headHeight + 1 + 2 * t.row,
                _DiffTable(model: model, width: box.maxWidth),
              ),
            ),
          ],
        ),
      );
    },
  );
}

// ---------------------------------------------------------------------------
// The two Renders on one time axis

class _Hero extends StatelessWidget {
  const _Hero({
    required this.model,
    required this.narrow,
    required this.onExport,
  });

  final AppModel model;
  final bool narrow;
  final void Function(String id) onExport;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final tall = MediaQuery.sizeOf(context).height >= 800;
    final playing = model.playingWavPath != null;
    final active = model.activeRender;
    return Container(
      height: tall ? 216 : 176,
      color: t.bg1,
      padding: const EdgeInsets.all(16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: narrow ? 168 : 192,
            child: Column(
              children: [
                Expanded(child: _key(context, 'A', model.slotA)),
                const SizedBox(height: 8),
                Expanded(child: _key(context, 'B', model.slotB)),
              ],
            ),
          ),
          const SizedBox(width: 16),
          Expanded(child: _waves(t)),
          const SizedBox(width: 16),
          SizedBox(
            width: 96,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Opacity(
                  opacity: active == null ? 0.4 : 1,
                  child: HoverBox(
                    key: const ValueKey('compare-play'),
                    onTap: active == null
                        ? null
                        : () => unawaited(model.togglePlay()),
                    tooltip: 'Play or stop  (Space)',
                    builder: (_, h) => Container(
                      width: 64,
                      height: 64,
                      decoration: BoxDecoration(
                        color: h
                            ? Color.lerp(t.accent, Colors.white, 0.12)
                            : t.accent,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        playing
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        size: 36,
                        color: t.onAccent,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  formatClock(model.playheadPositionS),
                  key: const ValueKey('compare-time'),
                  style: t.display.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                Text(
                  'of ${formatClock(active?.durationS ?? model.lengthSeconds.toDouble())}',
                  style: t.cap,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _role(AppTokens t, String ab, RenderRecord? r) {
    final progress = model.renderProgress;
    if (progress != null && model.renderingInto == ab) {
      return 'Rendering… ${(100 * progress).round()}%';
    }
    final failed = model.lastRenderFailure;
    if (failed != null && model.lastRenderFailureSlot == ab) {
      return failed.freezeCode.isEmpty
          ? 'Render failed'
          : 'Failed (${failed.freezeCode})';
    }
    if (ab == 'A') return r == null ? 'Nothing rendered' : 'Reference';
    if (r == null) return 'Nothing rendered';
    return model.bOutOfDate ? 'Out of date' : 'Candidate';
  }

  Widget _key(BuildContext context, String ab, RenderRecord? r) {
    final t = AppTokens.of(context);
    final on = model.ab == ab;
    final role = _role(t, ab, r);
    final roleColor = model.lastRenderFailure != null &&
            model.lastRenderFailureSlot == ab
        ? t.err
        : (model.renderingInto == ab ||
                  (ab == 'B' && r != null && model.bOutOfDate)
              ? t.accent
              : t.text3);
    return HoverBox(
      key: ValueKey('compare-key-$ab'),
      onTap: r == null ? null : () => model.setAB(ab),
      tooltip: 'Hear $ab  (Tab switches)',
      builder: (_, h) => Container(
        padding: const EdgeInsets.only(left: 12, right: 2),
        decoration: BoxDecoration(
          color: on && r != null ? t.accentSoft : (h ? t.bg2 : t.bg0),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: on && r != null ? t.accentLine : t.line),
        ),
        child: Row(
          children: [
            AbBadge(ab, on: on && r != null, size: narrow ? 28 : 36),
            SizedBox(width: narrow ? 8 : 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    r == null ? 'Empty' : renderLabel(r.id),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.bodyM.copyWith(color: on ? t.text : t.text2),
                  ),
                  Text(
                    role,
                    key: ValueKey('compare-role-$ab'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.cap.copyWith(color: roleColor),
                  ),
                  if (r != null) ...[
                    const SizedBox(height: 3),
                    PeakVoices(
                      key: ValueKey('compare-voices-$ab'),
                      count: r.peakVoices,
                      over: model.voicesOver(r.peakVoices),
                      tooltip: 'Voices at its peak',
                      compact: narrow,
                    ),
                  ],
                ],
              ),
            ),
            if (r != null)
              _RenderMenu(model: model, record: r, ab: ab, onExport: onExport)
            else
              const SizedBox(width: 10),
          ],
        ),
      ),
    );
  }

  Widget _waves(AppTokens t) => LayoutBuilder(
    builder: (context, box) {
      final a = model.slotADone;
      final b = model.slotBDone;
      final active = model.activeRender;
      final axis = max(a?.durationS ?? 0, b?.durationS ?? 0);
      final ruler = active ?? a ?? b;
      final progress = axis > 0
          ? (model.playheadPositionS / axis).clamp(0.0, 1.0)
          : 0.0;

      Widget wave(String ab, pb.RenderDone? r, WaveAlign align) {
        final on = model.ab == ab;
        if (r == null) {
          return Center(
            child: Text(
              'No render in $ab yet',
              style: t.small.copyWith(color: t.text3),
            ),
          );
        }
        return PeakWave(
          peaks: r.peaks,
          align: align,
          progress: on ? progress : null,
          color: on ? t.accent : t.text3.withValues(alpha: 0.45),
          rest: t.accent.withValues(alpha: 0.38),
        );
      }

      // A tap moves the playhead and switches to the Render under it.
      return GestureDetector(
        key: const ValueKey('compare-waves'),
        behavior: HitTestBehavior.opaque,
        onTapDown: axis <= 0
            ? null
            : (d) {
                final at = (d.localPosition.dx / box.maxWidth).clamp(0.0, 1.0);
                unawaited(model.seekTo(at * axis));
                final ab = d.localPosition.dy < box.maxHeight / 2 ? 'A' : 'B';
                if ((ab == 'A' ? a : b) != null && ab != model.ab) {
                  model.setAB(ab);
                }
              },
        child: Stack(
          children: [
            Column(
              children: [
                Expanded(child: wave('A', a, WaveAlign.up)),
                const SizedBox(height: 3),
                SectionRuler(
                  sections: ruler?.sections ?? const [],
                  durationS: axis,
                  tempo: ruler != null && ruler.recipe.hasTempo()
                      ? ruler.recipe.tempo
                      : null,
                ),
                const SizedBox(height: 3),
                Expanded(child: wave('B', b, WaveAlign.down)),
              ],
            ),
            if (axis > 0)
              Positioned(
                left: progress * box.maxWidth - 1,
                top: 0,
                bottom: 0,
                child: Container(width: 2, color: t.text),
              ),
          ],
        ),
      );
    },
  );
}

/// Keep and "Export WAV…" for one Render (spec §6.5). The mark is filled
/// when the Render is kept.
class _RenderMenu extends StatelessWidget {
  const _RenderMenu({
    required this.model,
    required this.record,
    required this.ab,
    required this.onExport,
  });

  final AppModel model;
  final RenderRecord record;
  final String ab;
  final void Function(String id) onExport;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return PopupMenuButton<String>(
      key: ValueKey('render-menu-$ab'),
      tooltip: 'Keep or export ${renderLabel(record.id)}',
      position: PopupMenuPosition.under,
      onSelected: (v) {
        if (v == 'keep') model.setKept(record.id, !record.kept);
        if (v == 'export') onExport(record.id);
      },
      itemBuilder: (_) => [
        PopupMenuItem<String>(
          key: ValueKey('render-keep-$ab'),
          value: 'keep',
          height: 48,
          child: Text(
            record.kept ? "Don't keep" : 'Keep this Render',
            style: t.body,
          ),
        ),
        PopupMenuItem<String>(
          key: ValueKey('render-export-$ab'),
          value: 'export',
          height: 48,
          child: Text('Export WAV…', style: t.body),
        ),
      ],
      child: SizedBox(
        width: 44,
        height: 48,
        child: Icon(
          record.kept ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
          size: 20,
          color: record.kept ? t.accent : t.text3,
        ),
      ),
    );
  }
}

class _Warnings extends StatelessWidget {
  const _Warnings({required this.warnings});
  final List<String> warnings;

  @override
  Widget build(BuildContext context) {
    final n = warnings.length;
    return _Strip(
      key: const ValueKey('compare-warnings'),
      text: '$n warning${n == 1 ? '' : 's'}: ${warnings.join(' · ')}',
    );
  }
}

/// A warning line across the tab, under the hero.
class _Strip extends StatelessWidget {
  const _Strip({super.key, required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return Container(
      color: t.warn.withValues(alpha: 0.10),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          Icon(Icons.warning_amber_rounded, size: 18, color: t.warn),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: t.small.copyWith(color: t.text2),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// The Piece: A's picks beside the working picks

class _DiffTable extends StatelessWidget {
  const _DiffTable({required this.model, required this.width});

  final AppModel model;
  final double width;

  bool get narrow => width < 900;
  double get _nameW => narrow ? 104 : 136;

  /// The height of the column heads over the rows.
  static const double headHeight = 56;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final a = model.slotA;
    final aPicks = model.slotAPicks;
    final diff = model.differingSlotKeys;
    final rows = <Widget>[];
    String? group;
    for (final s in model.slots) {
      if (s.group != group) {
        group = s.group;
        rows.add(
          Container(
            height: 32,
            padding: const EdgeInsets.only(left: 16, top: 10),
            alignment: Alignment.centerLeft,
            child: Row(
              children: [
                SectionLabel(s.group),
                const SizedBox(width: 8),
                Text(s.isLane ? 'Kit lanes' : 'Synths', style: t.cap),
              ],
            ),
          ),
        );
      }
      rows.add(_row(context, s, aPicks?[s.key], diff.contains(s.key)));
    }
    final wide = width >= 1000;
    return Column(
      children: [
        Container(
          height: headHeight,
          padding: const EdgeInsets.only(left: 16, right: 8),
          child: Row(
            children: [
              SizedBox(width: _nameW, child: const SectionLabel('Part')),
              Expanded(
                child: _colHead(
                  t,
                  'A',
                  a == null ? 'Empty' : renderLabel(a.id),
                  a == null
                      ? ''
                      : (model.slotAMatchesGenre
                            ? 'reference'
                            : 'another genre'),
                ),
              ),
              Expanded(
                child: Row(
                  children: [
                    Expanded(
                      child: _colHead(
                        t,
                        'B',
                        'Working',
                        aPicks == null
                            ? ''
                            : diff.isEmpty
                            ? 'same as A'
                            : (diff.length == 1
                                  ? '1 differs'
                                  : '${diff.length} differ'),
                        on: diff.isNotEmpty,
                      ),
                    ),
                    if (wide)
                      AppButton(
                        'Revert to A',
                        key: const ValueKey('compare-revert'),
                        kind: BtnKind.ghost,
                        tooltip: "Put the working picks back to A's",
                        onTap: diff.isEmpty ? null : model.revertToA,
                      ),
                    AppButton(
                      wide ? 'Keep B as A' : 'Keep B',
                      key: const ValueKey('compare-keep-b'),
                      icon: Icons.arrow_back_rounded,
                      kind: BtnKind.ghost,
                      tooltip: 'Make B the new reference',
                      onTap: model.slotB == null ? null : model.keepBAsA,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const Hr(),
        Expanded(
          child: rows.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text('No genre yet.', style: t.small),
                )
              : ListView(
                  padding: const EdgeInsets.only(bottom: 12),
                  children: rows,
                ),
        ),
      ],
    );
  }

  Widget _colHead(
    AppTokens t,
    String ab,
    String title,
    String note, {
    bool on = false,
  }) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      AbBadge(ab, on: model.ab == ab, size: 22),
      const SizedBox(width: 8),
      Flexible(
        child: Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: t.bodyM,
        ),
      ),
      const SizedBox(width: 8),
      Flexible(
        child: Text(
          note,
          key: ValueKey('compare-note-$ab'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: t.cap.copyWith(color: on ? t.accent : t.text3),
        ),
      ),
    ],
  );

  Widget _row(BuildContext context, PieceSlot s, String? theirs, bool differs) {
    final t = AppTokens.of(context);
    final sel = model.selectedSlot?.key == s.key;
    final mine = model.picks[s.key];
    return HoverBox(
      key: ValueKey('slot-row-${s.key}'),
      // A tap selects the row and plays its sound.
      onTap: () {
        model.selectSlot(s.key);
        if (mine != null) unawaited(model.auditionSound(mine));
      },
      builder: (_, h) => Container(
        height: t.row,
        margin: const EdgeInsets.symmetric(horizontal: 8),
        padding: const EdgeInsets.only(left: 8),
        decoration: BoxDecoration(
          color: sel ? t.bg2 : (h ? t.bg1 : null),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: _nameW,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  s.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: s.isLane ? t.body.copyWith(color: t.text2) : t.bodyM,
                ),
              ),
            ),
            Expanded(
              child: theirs == null
                  ? Align(
                      alignment: Alignment.centerLeft,
                      child: Text('—', style: t.body.copyWith(color: t.text3)),
                    )
                  // The whole cell is the target; the arrow says what a tap
                  // does.
                  : HoverBox(
                      key: differs ? ValueKey('copy-from-a-${s.key}') : null,
                      onTap: differs ? () => _copyFromA(s.key) : null,
                      tooltip: differs ? "Use A's pick in B" : null,
                      builder: (_, h2) => Row(
                        children: [
                          Flexible(
                            child: SoundName(
                              theirs,
                              showNumber: !narrow,
                              style: t.body.copyWith(
                                color: differs ? t.text : t.text2,
                              ),
                            ),
                          ),
                          if (differs) ...[
                            const SizedBox(width: 8),
                            Container(
                              width: 32,
                              height: 32,
                              decoration: BoxDecoration(
                                color: h2 ? t.bg3 : t.bg0,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: t.lineStrong.withValues(alpha: 0.7),
                                ),
                              ),
                              child: Icon(
                                Icons.arrow_forward_rounded,
                                size: 18,
                                color: t.text,
                              ),
                            ),
                          ],
                          const SizedBox(width: 12),
                        ],
                      ),
                    ),
            ),
            Expanded(
              child: Container(
                padding: const EdgeInsets.only(left: 10),
                margin: const EdgeInsets.only(top: 2, bottom: 2, right: 2),
                decoration: BoxDecoration(
                  color: differs ? t.accentSoft : null,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: sel ? t.accentLine : Colors.transparent,
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: mine == null
                          ? Text('—', style: t.body.copyWith(color: t.text3))
                          : SoundName(
                              mine,
                              showNumber: !narrow,
                              style: (differs || sel ? t.bodyM : t.body)
                                  .copyWith(
                                    color: differs
                                        ? t.accent
                                        : (sel ? t.text : t.text2),
                                  ),
                            ),
                    ),
                    _share(s, mine, sel),
                    AppIconButton(
                      Icons.casino_outlined,
                      key: ValueKey('reroll-${s.key}'),
                      tooltip: 'Re-roll from the Palette  (R)',
                      onTap: s.palette.isEmpty ? null : () => _reroll(s.key),
                    ),
                    if (!model.pickerOpen)
                      AppIconButton(
                        Icons.unfold_more_rounded,
                        key: ValueKey('change-sound-${s.key}'),
                        tooltip: 'Change the sound  (↵)',
                        onTap: () {
                          model.selectSlot(s.key);
                          model.setPickerOpen(true);
                        },
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _share(PieceSlot s, String? mine, bool on) {
    if (mine == null) return const SizedBox.shrink();
    final e = s.entry(mine);
    if (e == null) return const Tag('off palette');
    return WeightBar(weight: e.weight, total: s.totalWeight, on: on, width: 0);
  }

  void _copyFromA(String key) {
    model.copyFromA(key);
    final p = model.picks[key];
    if (p != null) unawaited(model.auditionSound(p));
  }

  void _reroll(String key) {
    final p = model.reroll(key);
    if (p != null) unawaited(model.auditionSound(p));
  }
}
