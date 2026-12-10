import 'dart:io';

import 'package:path/path.dart' as p;

/// How soon after the app opens the recovery copy an Engine failure blames
/// it (spec-v2 §5.7): the app then opens nothing next time.
const Duration kRecoveryFreezeWindow = Duration(seconds: 5);

/// What `state.json` keeps about the Editor sound beside its recovery copy
/// (spec-v2 §11.8): enough to open it again after an Engine restart or a
/// quit.
class EditorRecovery {
  const EditorRecovery({
    required this.name,
    required this.sourcePath,
    this.edited = false,
    this.template = '',
    this.rollNumber,
    this.froze = false,
  });

  final String name;

  /// The card path the sound came from, empty for an unsaved sound.
  final String sourcePath;

  /// Whether it has edits since it was opened or saved.
  final bool edited;

  /// The template of a rolled Starting sound (spec-v2 §11.9), else empty.
  final String template;

  /// A rolled sound's Roll number, else null.
  final int? rollNumber;

  /// The Engine failed within [kRecoveryFreezeWindow] of the app opening the
  /// recovery copy: the app opens nothing and keeps the file (spec-v2 §5.7).
  final bool froze;

  EditorRecovery copyWith({
    String? name,
    String? sourcePath,
    bool? edited,
    bool? froze,
  }) => EditorRecovery(
    name: name ?? this.name,
    sourcePath: sourcePath ?? this.sourcePath,
    edited: edited ?? this.edited,
    template: template,
    rollNumber: rollNumber,
    froze: froze ?? this.froze,
  );

  Map<String, dynamic> toJson() => {
    'name': name,
    'sourcePath': sourcePath,
    'edited': edited,
    'template': template,
    'rollNumber': rollNumber,
    'froze': froze,
  };

  static EditorRecovery? fromJson(Object? raw) {
    if (raw is! Map<String, dynamic>) return null;
    final name = raw['name'];
    final sourcePath = raw['sourcePath'];
    if (name is! String || sourcePath is! String) return null;
    final template = raw['template'];
    final rollNumber = raw['rollNumber'];
    return EditorRecovery(
      name: name,
      sourcePath: sourcePath,
      edited: raw['edited'] == true,
      template: template is String ? template : '',
      rollNumber: rollNumber is num ? rollNumber.toInt() : null,
      froze: raw['froze'] == true,
    );
  }
}

/// The recovery copy's file (spec-v2 §11.8): the last `SoundXml`. Synchronous,
/// so widget tests can use it (implementation-notes G3).
abstract class RecoveryFiles {
  /// Where the copy lives, for the status line.
  String get path;

  /// The copy, or null when there is none.
  String? read();

  void write(String xml);

  /// Deletes the copy; no copy is fine.
  void delete();
}

/// [RecoveryFiles] in a folder, by default
/// `~/Library/Application Support/deluge-engine/editor/`.
class FileRecoveryFiles implements RecoveryFiles {
  FileRecoveryFiles([String? directory])
    : directory = directory ?? defaultDirectory();

  final String directory;

  static String defaultDirectory() {
    final home =
        Platform.environment['HOME'] ??
        Platform.environment['USERPROFILE'] ??
        Directory.current.path;
    if (Platform.isMacOS) {
      return p.join(
        home,
        'Library',
        'Application Support',
        'deluge-engine',
        'editor',
      );
    }
    final xdg =
        Platform.environment['XDG_DATA_HOME'] ??
        p.join(home, '.local', 'share');
    return p.join(xdg, 'deluge-engine', 'editor');
  }

  @override
  String get path => p.join(directory, 'recovery.xml');

  @override
  String? read() {
    final file = File(path);
    if (!file.existsSync()) return null;
    try {
      return file.readAsStringSync();
    } on FileSystemException {
      return null;
    }
  }

  @override
  void write(String xml) {
    final file = File(path);
    file.parent.createSync(recursive: true);
    final tmp = File('$path.tmp');
    tmp.writeAsStringSync(xml, flush: true);
    tmp.renameSync(path);
  }

  @override
  void delete() {
    final file = File(path);
    if (file.existsSync()) file.deleteSync();
  }
}

/// [RecoveryFiles] in memory: tests and the fake app.
class MemoryRecoveryFiles implements RecoveryFiles {
  MemoryRecoveryFiles({this.xml});

  String? xml;

  @override
  String get path => '(memory)/editor/recovery.xml';

  @override
  String? read() => xml;

  @override
  void write(String xml) => this.xml = xml;

  @override
  void delete() => xml = null;
}
