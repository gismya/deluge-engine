import 'dart:async';

import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

/// What the Song FX control and its list call [path], a song on the card:
/// its path under `SONGS/` without `.XML`, so songs of the same name in two
/// folders stay apart.
String songLabel(String path) => path
    .replaceFirst(RegExp(r'^SONGS/', caseSensitive: false), '')
    .replaceFirst(RegExp(r'\.xml$', caseSensitive: false), '');

/// The Setup's FX song (spec §5.1, §8): the song's name or "None", and a tap
/// opens the card's songs (`Catalog.songs`) with "None (blank song)" first. It
/// is not the picker: the picker changes sounds, this the Song FX they play
/// under.
class SongFxMenu extends StatelessWidget {
  const SongFxMenu({super.key, required this.model, this.showLabel = true});

  final AppModel model;

  /// Whether "Song FX" precedes the choice. The icon says it too.
  final bool showLabel;

  @override
  Widget build(BuildContext context) {
    final chosen = model.fxSong ?? '';
    final songs = [for (final s in model.catalog.songs) s.path];
    return AppMenu<String>(
      value: chosen,
      items: {
        '': 'None (blank song)',
        for (final path in songs) path: songLabel(path),
        // A song no longer on the card stays chosen and named (with the
        // Engine's error on the control): it is never dropped silently.
        if (chosen.isNotEmpty && !songs.contains(chosen))
          chosen: '${songLabel(chosen)} (not on the card)',
      },
      text: chosen.isEmpty ? 'None' : songLabel(chosen),
      error: model.fxSongError,
      onChanged: (v) => unawaited(model.setFxSong(v)),
      label: showLabel ? 'Song FX' : null,
      icon: Icons.waves_rounded,
      itemKey: (path) => ValueKey('fx-song-item-$path'),
    );
  }
}
