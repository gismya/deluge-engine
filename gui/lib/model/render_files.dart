import 'dart:io';

import 'package:deluge_engine_gui/model/state_store.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:path/path.dart' as p;

/// How many of the newest Renders the keep rule keeps (spec §6.5).
const int kRecentRendersKept = 10;

/// The ids of the Renders the keep rule deletes (spec §6.5): every Render
/// that is none of A, B, one of the [recent] newest, or kept.
/// [newestFirst] lists the Renders from the newest.
Set<String> rendersOutsideKeepRule(
  List<RenderRecord> newestFirst, {
  String? slotA,
  String? slotB,
  int recent = kRecentRendersKept,
}) => {
  for (var i = 0; i < newestFirst.length; i++)
    if (i >= recent &&
        !newestFirst[i].kept &&
        newestFirst[i].id != slotA &&
        newestFirst[i].id != slotB)
      newestFirst[i].id,
};

/// The Render files, which the GUI owns (spec §6.5): each Render's WAV, and
/// its `RenderDone` beside it.
abstract class RenderFiles {
  /// Where the Engine writes the WAV of Render [id].
  String wavPathFor(String id);

  /// Stores [done] beside its WAV.
  void saveDone(pb.RenderDone done);

  /// The `RenderDone` stored beside [wavPath], or null.
  pb.RenderDone? loadDone(String wavPath);

  /// Deletes the WAV at [wavPath], its `RenderDone` and any `.part` file.
  void delete(String wavPath);

  /// Copies the WAV at [wavPath] to [destination].
  Future<void> export(String wavPath, String destination);
}

/// [RenderFiles] in a folder, by default
/// `~/Library/Caches/deluge-engine/renders/` (spec §6.5).
class FileRenderFiles implements RenderFiles {
  FileRenderFiles([String? directory])
    : directory = directory ?? defaultDirectory();

  final String directory;

  static String defaultDirectory({String name = 'renders'}) {
    final home =
        Platform.environment['HOME'] ??
        Platform.environment['USERPROFILE'] ??
        Directory.current.path;
    if (Platform.isMacOS) {
      return p.join(home, 'Library', 'Caches', 'deluge-engine', name);
    }
    final xdg =
        Platform.environment['XDG_CACHE_HOME'] ?? p.join(home, '.cache');
    return p.join(xdg, 'deluge-engine', name);
  }

  static String donePathFor(String wavPath) =>
      p.setExtension(wavPath, '.done.pb');

  @override
  String wavPathFor(String id) {
    Directory(directory).createSync(recursive: true);
    return p.join(directory, '$id.wav');
  }

  @override
  void saveDone(pb.RenderDone done) {
    final file = File(donePathFor(done.wavPath));
    file.parent.createSync(recursive: true);
    final tmp = File('${file.path}.tmp');
    tmp.writeAsBytesSync(done.writeToBuffer(), flush: true);
    tmp.renameSync(file.path);
  }

  @override
  pb.RenderDone? loadDone(String wavPath) {
    final file = File(donePathFor(wavPath));
    if (!file.existsSync()) return null;
    try {
      return pb.RenderDone.fromBuffer(file.readAsBytesSync());
    } catch (_) {
      return null;
    }
  }

  @override
  void delete(String wavPath) {
    for (final path in [wavPath, '$wavPath.part', donePathFor(wavPath)]) {
      final file = File(path);
      try {
        if (file.existsSync()) file.deleteSync();
      } on FileSystemException {
        // Gone already, or not ours to delete: the next pass tries again.
      }
    }
  }

  @override
  Future<void> export(String wavPath, String destination) async {
    // A 20-minute Render is about 300 MB: copy without blocking the UI.
    await File(wavPath).copy(destination);
  }
}

/// [RenderFiles] in memory, for tests that don't look at the disk.
class MemoryRenderFiles implements RenderFiles {
  final Map<String, pb.RenderDone> done = <String, pb.RenderDone>{};
  final List<String> deleted = <String>[];
  final Map<String, String> exported = <String, String>{};

  @override
  String wavPathFor(String id) => '/renders/$id.wav';

  @override
  void saveDone(pb.RenderDone d) => done[d.wavPath] = d;

  @override
  pb.RenderDone? loadDone(String wavPath) => done[wavPath];

  @override
  void delete(String wavPath) {
    done.remove(wavPath);
    deleted.add(wavPath);
  }

  @override
  Future<void> export(String wavPath, String destination) async =>
      exported[wavPath] = destination;
}
