import 'dart:math';

import 'package:deluge_engine_gui/model/sound_paths.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;

/// The key of a Part's Sound pick in the working picks and `state.json`.
String partKey(int index) => 'part:$index';

/// The key of a lane's Sound pick in the working picks and `state.json`.
String laneKey(int index) => 'lane:$index';

/// One row of the Piece: a Part with its own sound, or a lane of a Drums or
/// FX Part (spec §6.1, §6.3).
class PieceSlot {
  const PieceSlot({
    required this.key,
    required this.name,
    required this.group,
    required this.role,
    required this.palette,
    required this.isLane,
  });

  /// `part:N` or `lane:N`.
  final String key;

  /// The Part's name (`ACID`) or the lane's (`Kick`).
  final String name;

  /// `PARTS` for a Part, its Part's name (`DRUMS`) for a lane.
  final String group;

  /// The Part's role (`Pad`), or the lane's Part's role (`Drums`).
  final String role;

  final List<pb.PaletteEntry> palette;
  final bool isLane;

  int get totalWeight => palette.fold<int>(0, (a, e) => a + e.weight);

  /// The Palette entry for [path], or null when the pick is off the Palette.
  pb.PaletteEntry? entry(String? path) {
    if (path == null) return null;
    for (final e in palette) {
      if (e.path == path) return e;
    }
    return null;
  }

  /// The share of re-rolls that pick [path], 0 to 1, or null off the Palette.
  double? share(String? path) {
    final e = entry(path);
    final total = totalWeight;
    if (e == null || total <= 0) return null;
    return e.weight / total;
  }

  /// Whether the row takes a Synth preset. A Drums lane takes a sample, which
  /// the catalogue doesn't list.
  bool get takesSynth =>
      palette.isEmpty ||
      palette.every((e) => e.path.toUpperCase().startsWith('SYNTHS/'));

  /// The `SoundPick` that sends [path] for this row.
  pb.SoundPick pick(String path) => _target()..path = path;

  /// The `SoundPick` that sends preset XML [xml] for this row (spec-v2 §9).
  pb.SoundPick pickXml(pb.SoundPickXml xml) => _target()..xml = xml;

  /// The `SoundPick` that sends the Editor sound for this row (spec-v2 §9).
  pb.SoundPick pickEditor() => _target()..editor = pb.SoundPickEditor();

  pb.SoundPick _target() {
    final index = int.parse(key.substring(key.indexOf(':') + 1));
    return isLane ? pb.SoundPick(lane: index) : pb.SoundPick(part: index);
  }
}

/// Every row of [genre] in roster order: Parts first, then the lanes of each
/// Drums and FX Part.
List<PieceSlot> slotsOf(pb.GenreInfo? genre) {
  if (genre == null) return const [];
  final parts = <PieceSlot>[];
  final lanes = <PieceSlot>[];
  for (final part in genre.parts) {
    if (part.lanes.isEmpty) {
      parts.add(
        PieceSlot(
          key: partKey(part.index),
          name: part.name,
          group: 'PARTS',
          role: part.role,
          palette: part.palette,
          isLane: false,
        ),
      );
    } else {
      for (final lane in part.lanes) {
        lanes.add(
          PieceSlot(
            key: laneKey(lane.index),
            name: lane.name,
            group: part.name,
            role: part.role,
            palette: lane.palette,
            isLane: true,
          ),
        );
      }
    }
  }
  return [...parts, ...lanes];
}

/// The Sound picks of [recipe] by row key: a path, or an XML pick's token
/// ([xmlPickToken]). An `editor` pick, which only a request holds, is left
/// out.
Map<String, String> picksOf(pb.Recipe recipe) => {
  for (final p in recipe.picks)
    if (!p.hasEditor())
      if (p.whichTarget() == pb.SoundPick_Target.part)
        partKey(p.part): pickValue(p)
      else if (p.whichTarget() == pb.SoundPick_Target.lane)
        laneKey(p.lane): pickValue(p),
};

/// What the working picks hold for [p]: its path, or its XML's token.
String pickValue(pb.SoundPick p) =>
    p.hasXml() ? xmlPickToken(p.xml.name, p.xml.xml) : p.path;

/// [notes] by the key of the row that plays them (`part:N` / `lane:N`), in
/// their order. A note with no Part or lane is dropped.
Map<String, List<pb.TimelineNote>> notesBySlot(
  Iterable<pb.TimelineNote> notes,
) {
  final out = <String, List<pb.TimelineNote>>{};
  for (final n in notes) {
    final key = switch (n.whichTarget()) {
      pb.TimelineNote_Target.part => partKey(n.part),
      pb.TimelineNote_Target.lane => laneKey(n.lane),
      pb.TimelineNote_Target.notSet => null,
    };
    if (key != null) (out[key] ??= []).add(n);
  }
  return out;
}

/// A Palette sound picked by weight, as a re-roll does (spec §6.3). Null for
/// an empty Palette.
String? rollByWeight(List<pb.PaletteEntry> palette, Random random) {
  if (palette.isEmpty) return null;
  final total = palette.fold<int>(0, (a, e) => a + e.weight);
  if (total <= 0) return palette[random.nextInt(palette.length)].path;
  var r = random.nextInt(total);
  for (final e in palette) {
    r -= e.weight;
    if (r < 0) return e.path;
  }
  return palette.last.path;
}

/// The rows whose pick differs between [a] and [b]. A row missing from
/// either side doesn't count.
List<PieceSlot> differingSlots(
  List<PieceSlot> slots,
  Map<String, String>? a,
  Map<String, String>? b,
) {
  if (a == null || b == null) return const [];
  return [
    for (final s in slots)
      if (a[s.key] != null && b[s.key] != null && a[s.key] != b[s.key]) s,
  ];
}

const _noteNames = [
  'C', 'C#', 'D', 'D#', 'E', 'F', 'F#', 'G', 'G#', 'A', 'A#', 'B', //
];

/// The key as played, such as `F min`, from a Recipe's key and scale name.
String keyName(pb.Recipe recipe) {
  if (!recipe.hasKey()) return '';
  final note = _noteNames[recipe.key % 12];
  final scale = switch (recipe.scaleName.toLowerCase()) {
    'minor' => 'min',
    'major' => 'maj',
    '' => '',
    _ => recipe.scaleName,
  };
  return scale.isEmpty ? note : '$note $scale';
}
