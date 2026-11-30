import 'dart:async';
import 'dart:math';

import 'package:deluge_engine_gui/compare/waveform.dart';
import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/model/piece_slots.dart';
import 'package:deluge_engine_gui/model/state_store.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:deluge_engine_gui/timeline/note_lane.dart';
import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

const _rulerH = 48.0;
const _stripH = 52.0;
const _renderRowH = 60.0;
const _rendersGap = 6.0;

/// What sits under the rows: a line, the Renders strip, the two Render rows
/// and the gap under them.
const _belowRowsH = 1 + _stripH + 2 * _renderRowH + _rendersGap;

/// The Timeline tab (spec §8): a row per Part and lane with its Sound pick
/// and its notes across the Sections, then the two Renders as rows of the
/// same time axis, with one playhead through everything.
///
/// The notes are the Render's that A/B chooses (the one play plays). Like
/// the Compare tab it keeps no Piece state: the selection, A/B, the playhead
/// and the picker live in [AppModel]. It keeps only its scroll position,
/// and scrolls the selected row into view when the selection or the list's
/// height changes.
class TimelineTab extends StatefulWidget {
  const TimelineTab({super.key, required this.model});

  final AppModel model;

  @override
  State<TimelineTab> createState() => _TimelineTabState();
}

class _TimelineTabState extends State<TimelineTab> {
  final _scroll = ScrollController();

  /// The selection and list height last revealed, so the list scrolls only
  /// when one of them changes.
  (String?, double)? _revealed;

  /// [notesBySlot] of the Render last drawn, kept while it is the same.
  pb.RenderDone? _notesOf;
  Map<String, List<pb.TimelineNote>> _notes = const {};

  AppModel get model => widget.model;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Map<String, List<pb.TimelineNote>> _notesFor(pb.RenderDone? done) {
    if (!identical(done, _notesOf)) {
      _notesOf = done;
      _notes = done == null ? const {} : notesBySlot(done.notes);
    }
    return _notes;
  }

  /// Scrolls the list after this frame so that row [index] of [heights]
  /// shows, when the selection or the list's [viewport] height changed.
  void _reveal(String? key, int index, List<double> heights, double viewport) {
    final now = (key, viewport);
    if (now == _revealed) return;
    final first = _revealed == null;
    _revealed = now;
    if (index < 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final pos = _scroll.position;
      var top = 0.0;
      for (var i = 0; i < index; i++) {
        top += heights[i];
      }
      final bottom = top + heights[index];
      double? to;
      if (top < pos.pixels) {
        to = top;
      } else if (bottom > pos.pixels + pos.viewportDimension) {
        to = bottom - pos.viewportDimension;
      }
      if (to == null) return;
      to = to.clamp(pos.minScrollExtent, pos.maxScrollExtent);
      if (first) {
        _scroll.jumpTo(to);
      } else {
        unawaited(
          _scroll.animateTo(
            to,
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOut,
          ),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return LayoutBuilder(
      builder: (context, box) {
        final narrow = box.maxWidth < 900;
        // With the picker closed each row has a button, so the head is wider.
        final headW = narrow ? (model.pickerOpen ? 264.0 : 304.0) : 344.0;
        final nameW = narrow ? 88.0 : 100.0;
        final laneW = max(0.0, box.maxWidth - headW - 1);
        final axis = _Axis.of(model);
        final progress = axis.durationS > 0
            ? (model.playheadPositionS / axis.durationS).clamp(0.0, 1.0)
            : 0.0;
        final playheadX = headW + 1 + progress * laneW - 1;
        // In a short window the tab scrolls, keeping two rows.
        return FillOrScroll(
          child: Stack(
            children: [
              Column(
                children: [
                  _ruler(t, axis, headW, nameW, laneW),
                  const Hr(),
                  Expanded(
                    child: FillOrScroll.minHeight(
                      2 * t.row,
                      _rows(t, axis, headW, nameW),
                    ),
                  ),
                  const Hr(),
                  _RendersStrip(model: model),
                  for (final ab in const ['A', 'B'])
                    SizedBox(
                      height: _renderRowH,
                      child: _RenderRow(
                        model: model,
                        ab: ab,
                        axisS: axis.durationS,
                        headW: headW,
                        laneW: laneW,
                      ),
                    ),
                  const SizedBox(height: _rendersGap),
                ],
              ),
              // One playhead through the ruler, the rows and the Renders. It
              // skips the strip between them.
              if (axis.durationS > 0) ...[
                Positioned(
                  key: const ValueKey('timeline-playhead'),
                  left: playheadX,
                  top: 0,
                  bottom: _belowRowsH,
                  child: _playhead(t),
                ),
                Positioned(
                  left: playheadX,
                  bottom: _rendersGap,
                  height: 2 * _renderRowH,
                  child: _playhead(t),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _playhead(AppTokens t) => IgnorePointer(
    child: Container(width: 2, color: t.text.withValues(alpha: 0.9)),
  );

  Widget _ruler(
    AppTokens t,
    _Axis axis,
    double headW,
    double nameW,
    double laneW,
  ) {
    final shown = axis.notes;
    // The shown Render's length, from its own tempo, even when it is
    // another genre and draws no notes.
    final String extent;
    if (axis.durationS <= 0) {
      extent = '';
    } else if (axis.tempo != null) {
      extent = '${(axis.durationS * axis.tempo! / 240).round()} bars';
    } else {
      extent = formatClock(axis.durationS);
    }
    return Container(
      height: _rulerH,
      color: t.bg1,
      child: Row(
        children: [
          SizedBox(
            width: headW,
            child: Padding(
              padding: const EdgeInsets.only(left: 16, right: 12),
              child: Row(
                children: [
                  SizedBox(width: nameW, child: const SectionLabel('Part')),
                  const Expanded(child: SectionLabel('Sound pick')),
                  if (shown != null && shown.notes.isEmpty)
                    Text(
                      'No notes',
                      key: const ValueKey('timeline-no-notes'),
                      style: t.cap.copyWith(color: t.warn),
                    )
                  else
                    Text(extent, style: t.cap),
                ],
              ),
            ),
          ),
          const Vr(),
          Expanded(
            child: GestureDetector(
              key: const ValueKey('timeline-ruler'),
              behavior: HitTestBehavior.opaque,
              onTapDown: axis.durationS <= 0 || laneW <= 0
                  ? null
                  : (d) => unawaited(
                      model.seekTo(
                        (d.localPosition.dx / laneW).clamp(0.0, 1.0) *
                            axis.durationS,
                      ),
                    ),
              child: SectionRuler(
                sections: axis.sections,
                durationS: axis.durationS,
                tempo: axis.tempo,
                height: _rulerH,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _rows(AppTokens t, _Axis axis, double headW, double nameW) {
    final slots = model.slots;
    if (slots.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Align(
          alignment: Alignment.topLeft,
          child: Text('No genre yet.', style: t.small),
        ),
      );
    }
    final notes = _notesFor(axis.notes);
    return LayoutBuilder(
      builder: (context, list) {
        // Rows grow to use a tall window (up to 1.5 rows), and scroll in a
        // short one. A Part's row is 1.4 times a lane's.
        final parts = slots.where((s) => !s.isLane).length;
        final lanes = slots.length - parts;
        final unit = ((list.maxHeight - 8) / (lanes + 1.4 * parts)).clamp(
          t.row,
          t.row * 1.5,
        );
        final heights = [for (final s in slots) s.isLane ? unit : unit * 1.4];
        final selected = model.selectedSlot?.key;
        _reveal(
          selected,
          slots.indexWhere((s) => s.key == selected),
          heights,
          list.maxHeight,
        );
        return ListView(
          key: const ValueKey('timeline-rows'),
          controller: _scroll,
          padding: EdgeInsets.zero,
          children: [
            for (var i = 0; i < slots.length; i++)
              _SlotRow(
                model: model,
                slot: slots[i],
                // A line above each Part, and above the first lane of each.
                first:
                    i == 0 ||
                    !slots[i].isLane ||
                    slots[i - 1].group != slots[i].group,
                height: heights[i],
                headW: headW,
                nameW: nameW,
                notes: notes[slots[i].key] ?? const [],
                axis: axis,
              ),
          ],
        );
      },
    );
  }
}

/// The time axis the Timeline draws on: as long as the longer Render, with
/// the Sections of the Render A/B chooses (or the one there is), and the
/// Render whose notes the rows show: that same one, while it plays the
/// working genre.
class _Axis {
  const _Axis({
    required this.durationS,
    required this.sections,
    required this.tempo,
    required this.notes,
  });

  factory _Axis.of(AppModel model) {
    final a = model.slotADone;
    final b = model.slotBDone;
    final shown = model.activeRender ?? a ?? b;
    return _Axis(
      durationS: max(a?.durationS ?? 0, b?.durationS ?? 0),
      sections: shown?.sections ?? const [],
      tempo: shown != null && shown.recipe.hasTempo()
          ? shown.recipe.tempo
          : null,
      // A Render of another genre has other rows: its `part:N` notes would
      // land on the wrong ones.
      notes: shown != null && shown.recipe.genre == model.activeGenre?.id
          ? shown
          : null,
    );
  }

  final double durationS;
  final List<pb.SectionMarker> sections;
  final double? tempo;
  final pb.RenderDone? notes;
}

/// One Part or lane: its name, its Sound pick and the button that opens the
/// picker on it, then its notes. A tap selects it and plays its sound.
class _SlotRow extends StatelessWidget {
  const _SlotRow({
    required this.model,
    required this.slot,
    required this.first,
    required this.height,
    required this.headW,
    required this.nameW,
    required this.notes,
    required this.axis,
  });

  final AppModel model;
  final PieceSlot slot;
  final bool first;
  final double height;
  final double headW;
  final double nameW;
  final List<pb.TimelineNote> notes;
  final _Axis axis;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final s = slot;
    final sel = model.selectedSlot?.key == s.key;
    final sound = model.picks[s.key];
    final isPart = !s.isLane;
    return HoverBox(
      key: ValueKey('timeline-row-${s.key}'),
      onTap: () {
        model.selectSlot(s.key);
        if (sound != null) unawaited(model.auditionSound(sound));
      },
      builder: (_, h) => Container(
        height: height,
        decoration: BoxDecoration(
          color: sel ? t.accentSoft : (h ? t.bg1 : null),
          border: Border(
            top: BorderSide(color: first ? t.line : Colors.transparent),
          ),
        ),
        child: Row(
          children: [
            Container(width: 3, color: sel ? t.accent : Colors.transparent),
            SizedBox(
              width: headW - 3,
              child: Padding(
                padding: EdgeInsets.only(
                  left: 13,
                  right: model.pickerOpen ? 12 : 4,
                ),
                child: Row(
                  children: [
                    SizedBox(
                      width: nameW,
                      child: Text(
                        s.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: isPart
                            ? t.bodyM
                            : t.body.copyWith(color: t.text2),
                      ),
                    ),
                    Expanded(
                      child: sound == null
                          ? Text('—', style: t.body.copyWith(color: t.text3))
                          : SoundName(
                              sound,
                              showNumber: false,
                              style: sel || isPart ? t.bodyM : t.body,
                            ),
                    ),
                    if (sound != null && s.entry(sound) == null) ...[
                      const SizedBox(width: 4),
                      const Tag('off palette'),
                    ],
                    // With the picker open a tap on the row already
                    // retargets it.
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
            const Vr(),
            Expanded(
              child: Padding(
                padding: EdgeInsets.symmetric(
                  vertical: (height * 0.18).clamp(6.0, 12.0),
                ),
                child: NoteLane(
                  notes: notes,
                  sections: axis.sections,
                  durationS: axis.durationS,
                  tempo: axis.tempo,
                  pitched: isPart,
                  color: sel ? t.accent : t.text2,
                  selected: sel,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The strip above the Render rows: what differs between A and B, the
/// clock and "Keep B as A".
class _RendersStrip extends StatelessWidget {
  const _RendersStrip({required this.model});

  final AppModel model;

  String _diff() {
    final a = model.slotAPicks;
    final b = model.slotBDone;
    if (model.slotA == null) return 'Nothing rendered yet';
    if (a == null) return 'A is another genre';
    if (b == null) return 'Render B to compare';
    // B of another genre can't get here: a Render of a new genre lands in A
    // and clears B, so A would be the other genre and return above.
    final bPicks = picksOf(b.recipe);
    final diff = differingSlots(model.slots, a, bPicks);
    if (diff.isEmpty) return 'A and B use the same Sound picks';
    final s = diff.first;
    final more = diff.length > 1 ? ', +${diff.length - 1} more' : '';
    return '${s.name}: ${splitSoundName(a[s.key]!).$2} in A, '
        '${splitSoundName(bPicks[s.key]!).$2} in B$more';
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final active = model.activeRender;
    return Container(
      color: t.bg1,
      height: _stripH,
      padding: const EdgeInsets.only(left: 16, right: 8),
      child: Row(
        children: [
          const SectionLabel('Renders'),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              _diff(),
              key: const ValueKey('timeline-diff'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.small,
            ),
          ),
          const SizedBox(width: 12),
          Text(
            formatClock(model.playheadPositionS),
            key: const ValueKey('timeline-time'),
            style: t.title.copyWith(
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          Text(
            ' / ${formatClock(active?.durationS ?? model.lengthSeconds.toDouble())}',
            style: t.numSmall.copyWith(color: t.text3),
          ),
          const SizedBox(width: 8),
          AppButton(
            'Keep B as A',
            key: const ValueKey('timeline-keep-b'),
            icon: Icons.arrow_upward_rounded,
            kind: BtnKind.ghost,
            tooltip: 'Make B the new reference',
            onTap: model.slotB == null ? null : model.keepBAsA,
          ),
        ],
      ),
    );
  }
}

/// A or B as a row of the timeline: its badge, name and Seed, a play
/// button, and its waveform. A tap on the row chooses it; a tap on the
/// waveform also moves the playhead there.
class _RenderRow extends StatelessWidget {
  const _RenderRow({
    required this.model,
    required this.ab,
    required this.axisS,
    required this.headW,
    required this.laneW,
  });

  final AppModel model;
  final String ab;
  final double axisS;
  final double headW;
  final double laneW;

  void _play() {
    final on = model.ab == ab;
    if (on && model.playingWavPath != null) {
      unawaited(model.togglePlay());
      return;
    }
    // While the other one plays, A/B hands the player over at the same
    // position.
    if (!on) model.setAB(ab);
    if (model.playingWavPath == null) unawaited(model.togglePlay());
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final RenderRecord? r = ab == 'A' ? model.slotA : model.slotB;
    final done = ab == 'A' ? model.slotADone : model.slotBDone;
    final on = model.ab == ab && r != null;
    final playing = on && model.playingWavPath != null;
    final progress = model.renderProgress;
    final String? note = progress != null && model.renderingInto == ab
        ? 'Rendering… ${(100 * progress).round()}%'
        : null;
    final over = r != null && model.voicesOver(r.peakVoices);
    return HoverBox(
      key: ValueKey('timeline-render-$ab'),
      onTap: r == null ? null : () => model.setAB(ab),
      tooltip: r == null ? null : 'Hear $ab  (Tab switches)',
      builder: (_, h) => Container(
        color: on ? t.accentSoft : (h ? t.bg1 : null),
        child: Row(
          children: [
            Container(width: 3, color: on ? t.accent : Colors.transparent),
            SizedBox(
              width: headW - 3,
              child: Padding(
                padding: const EdgeInsets.only(left: 13, right: 4),
                child: Row(
                  children: [
                    AbBadge(ab, on: on, size: 32),
                    const SizedBox(width: 12),
                    Expanded(
                      child: r == null
                          ? Text(
                              note ?? 'Empty. Render to fill',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: t.small.copyWith(
                                color: note == null ? t.text3 : t.accent,
                              ),
                            )
                          : Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text.rich(
                                  TextSpan(
                                    children: [
                                      TextSpan(
                                        text: renderLabel(r.id),
                                        style: t.bodyM.copyWith(
                                          color: on ? t.text : t.text2,
                                        ),
                                      ),
                                      TextSpan(
                                        text: note == null
                                            ? '   seed ${r.seed}'
                                            : '   $note',
                                        style: t.numSmall.copyWith(
                                          color: note == null
                                              ? t.text3
                                              : t.accent,
                                        ),
                                      ),
                                    ],
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: 3),
                                PeakVoices(
                                  key: ValueKey('timeline-voices-$ab'),
                                  count: r.peakVoices,
                                  over: over,
                                  note: over
                                      ? 'may cull voices on the Deluge'
                                      : null,
                                  tooltip: over
                                      ? model.voiceWarningText([
                                          (r.id, r.peakVoices),
                                        ])
                                      : 'Voices at its peak',
                                ),
                              ],
                            ),
                    ),
                    if (r != null)
                      AppIconButton(
                        playing
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        key: ValueKey('timeline-play-$ab'),
                        filled: true,
                        active: on,
                        tooltip: playing ? 'Stop  (Space)' : 'Play $ab',
                        onTap: _play,
                      ),
                  ],
                ),
              ),
            ),
            const Vr(),
            Expanded(
              child: done == null || axisS <= 0
                  ? const SizedBox.shrink()
                  : Align(
                      alignment: Alignment.centerLeft,
                      // A shorter Render ends where its time ends.
                      child: FractionallySizedBox(
                        widthFactor: (done.durationS / axisS).clamp(0.0, 1.0),
                        child: GestureDetector(
                          key: ValueKey('timeline-wave-$ab'),
                          behavior: HitTestBehavior.opaque,
                          // A tap moves the playhead and lights this Render.
                          onTapDown: (d) {
                            final at = (d.localPosition.dx / laneW).clamp(
                              0.0,
                              1.0,
                            );
                            unawaited(model.seekTo(at * axisS));
                            if (model.ab != ab) model.setAB(ab);
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 7),
                            child: PeakWave(
                              peaks: done.peaks,
                              align: WaveAlign.center,
                              progress: on && done.durationS > 0
                                  ? (model.playheadPositionS / done.durationS)
                                        .clamp(0.0, 1.0)
                                  : null,
                              color: on
                                  ? t.accent
                                  : t.text3.withValues(alpha: 0.5),
                              rest: t.accent.withValues(alpha: 0.35),
                            ),
                          ),
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
