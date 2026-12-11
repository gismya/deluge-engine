/// The own-files list and Save as's names (spec-v2 §6.1, §6.2, §11.8).
library;

/// The card folder a Synth saves under (spec-v2 §6.1).
const String kSynthsFolder = 'SYNTHS';

/// The card folder a Kit saves under (spec-v2 §13.1).
const String kKitsFolder = 'KITS';

/// The longest file name the Engine takes, `.XML` included (spec-v2 §6.1).
const int kMaxFileNameLength = 100;

const String _ext = '.XML';
final RegExp _refused = RegExp(r'[/\\:*?"<>|\x00-\x1f\x7f]');

/// The files the GUI saved, per card folder (spec-v2 §6.2): the user's own
/// files, the only ones Save may overwrite. `state.json` keeps it. Paths are
/// compared without case, as FAT does.
class OwnFiles {
  OwnFiles();

  final Map<String, List<String>> _byCard = {};

  bool get isEmpty => _byCard.values.every((l) => l.isEmpty);

  /// Whether the app saved card [path] in card folder [card].
  bool contains(String? card, String path) {
    if (card == null || path.isEmpty) return false;
    final key = path.toUpperCase();
    return _byCard[card]?.any((p) => p.toUpperCase() == key) ?? false;
  }

  /// Notes that the app saved [path] in card folder [card].
  void add(String card, String path) {
    if (contains(card, path)) return;
    (_byCard[card] ??= []).add(path);
  }

  Map<String, dynamic> toJson() => {
    for (final e in _byCard.entries)
      if (e.value.isNotEmpty) e.key: List<String>.of(e.value),
  };

  static OwnFiles fromJson(Object? raw) {
    final own = OwnFiles();
    if (raw is! Map) return own;
    for (final e in raw.entries) {
      final card = e.key;
      final paths = e.value;
      if (card is! String || paths is! List) continue;
      for (final p in paths) {
        if (p is String && p.isNotEmpty) own.add(card, p);
      }
    }
    return own;
  }
}

/// Why [name] can't be a file name, or null when it can (spec-v2 §6.1): no
/// `/ \ : * ? " < > |`, no control characters, no `..`, at most
/// [kMaxFileNameLength] characters with `.XML`. A leading dot is refused too:
/// the Finder hides such files, and the Catalog skips `._engine-` names.
String? saveNameError(String name) {
  if (name.trim().isEmpty) return 'Give the sound a name';
  if (_refused.hasMatch(name)) {
    return r'A name can’t hold / \ : * ? " < > | or control characters';
  }
  if (name.startsWith('.')) return 'A name can’t start with a dot';
  if (name != name.trim()) return 'A name can’t start or end with a space';
  if (name.length + _ext.length > kMaxFileNameLength) {
    return 'A name has at most ${kMaxFileNameLength - _ext.length} characters';
  }
  return null;
}

/// The card path of sound [name] in [folder].
String savePathOf(String folder, String name) => '$folder/$name$_ext';

/// The folder of card [path], `SYNTHS/MINE` for `SYNTHS/MINE/A.XML`.
String folderOfPath(String path) {
  final i = path.lastIndexOf('/');
  return i < 0 ? '' : path.substring(0, i);
}

/// Whether [folder] is `SYNTHS` or under it, with no `..` (spec-v2 §6.1) and
/// no part ending in a dot or a space, which FAT would drop.
bool isSynthFolder(String folder) => isPresetFolder(folder, kSynthsFolder);

/// Whether [folder] is [root] (`SYNTHS` or `KITS`) or under it, as
/// [isSynthFolder].
bool isPresetFolder(String folder, String root) {
  final parts = folder.split('/');
  if (parts.first.toUpperCase() != root) return false;
  return parts
      .skip(1)
      .every(
        (p) =>
            p.trim().isNotEmpty &&
            // `..`, `.` and FAT's dropped trailing dots and spaces.
            !p.endsWith('.') &&
            !p.endsWith(' ') &&
            !_refused.hasMatch(p),
      );
}

bool _isTaken(String folder, String name, Iterable<String> taken) {
  final key = savePathOf(folder, name).toUpperCase();
  return taken.any((p) => p.toUpperCase() == key);
}

/// [name] if no file in [taken] has it in [folder], else the first free of
/// `name 2`, `name 3` … (spec-v2 §11.8). A long name is cut so the number
/// fits.
String nextFreeName(String folder, String name, Iterable<String> taken) {
  if (!_isTaken(folder, name, taken)) return name;
  for (var n = 2; ; n++) {
    final suffix = ' $n';
    final room = kMaxFileNameLength - _ext.length - suffix.length;
    final base = name.length > room
        ? name.substring(0, room).trimRight()
        : name;
    final next = '$base$suffix';
    if (!_isTaken(folder, next, taken)) return next;
  }
}

/// Save as's folder and name (spec-v2 §11.8): the sound's name in `SYNTHS/`,
/// or in the folder of its file when that file is the user's own, numbered
/// when taken. Characters a file name can't hold leave the name.
({String folder, String name}) saveAsDefault({
  required String name,
  required String sourcePath,
  required bool sourceIsOwn,
  required Iterable<String> taken,
  String root = kSynthsFolder,
}) {
  final own = sourceIsOwn ? folderOfPath(sourcePath) : '';
  final folder = own.isNotEmpty && isPresetFolder(own, root) ? own : root;
  var clean = name
      .replaceAll(_refused, ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .replaceFirst(RegExp(r'^\.+'), '')
      .trim();
  final room = kMaxFileNameLength - _ext.length;
  if (clean.length > room) clean = clean.substring(0, room).trimRight();
  if (clean.isEmpty) clean = 'Untitled';
  return (folder: folder, name: nextFreeName(folder, clean, taken));
}

/// What Save as may do with a name (spec-v2 §6.2).
enum SaveAsVerdict {
  /// No file has the name: save, `overwrite: false`.
  free,

  /// The user's own file has it: ask, then save with `overwrite: true`.
  replaceOwn,

  /// A file the app didn't save has it: refused, [SaveAsCheck.suggestion]
  /// is the next free name.
  notOwn,

  /// Not a name or folder the Engine takes ([SaveAsCheck.message]).
  invalid,
}

class SaveAsCheck {
  const SaveAsCheck(
    this.verdict, {
    this.path = '',
    this.message = '',
    this.suggestion = '',
  });

  final SaveAsVerdict verdict;

  /// The card path it saves to.
  final String path;

  /// What the user reads, for [SaveAsVerdict.notOwn] and
  /// [SaveAsVerdict.invalid].
  final String message;

  /// The next free name, for [SaveAsVerdict.notOwn].
  final String suggestion;
}

/// Checks Save as's [folder] and [name] against the files [taken] on the
/// card and the own-files list ([isOwn]): it never overwrites a file that
/// isn't the user's own (spec-v2 §6.2).
SaveAsCheck checkSaveAs({
  required String folder,
  required String name,
  required Iterable<String> taken,
  required bool Function(String path) isOwn,
  String root = kSynthsFolder,
}) {
  if (!isPresetFolder(folder, root)) {
    return SaveAsCheck(
      SaveAsVerdict.invalid,
      message:
          'A ${root == kKitsFolder ? 'Kit' : 'Synth'} saves in $root/ or a '
          'folder in it',
    );
  }
  final error = saveNameError(name);
  if (error != null) return SaveAsCheck(SaveAsVerdict.invalid, message: error);
  final path = savePathOf(folder, name);
  if (!_isTaken(folder, name, taken)) {
    return SaveAsCheck(SaveAsVerdict.free, path: path);
  }
  if (isOwn(path)) return SaveAsCheck(SaveAsVerdict.replaceOwn, path: path);
  final next = nextFreeName(folder, name, taken);
  return SaveAsCheck(
    SaveAsVerdict.notOwn,
    path: path,
    suggestion: next,
    message:
        '$name is a file the app didn’t save, so it isn’t overwritten. '
        '$next is free.',
  );
}
