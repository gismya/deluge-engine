/// Names and kinds of card sound paths (spec §5, §6.3).
library;

/// Strips directory prefix and `.XML`/`.wav` suffix from a card sound path.
/// An XML pick ([xmlPickToken]) is "`<name>` (editor, unsaved)".
String shortSoundName(String path) => isXmlPick(path)
    ? '${xmlPickName(path)} (editor, unsaved)'
    : path.split('/').last.replaceAll(RegExp(r'\.(XML|xml|wav|WAV)$'), '');

const _xmlPickPrefix = 'xml:';

/// How the working picks hold an XML pick (`SoundPick.xml{name, xml}`, spec-v2
/// §9): `xml:<hash>:<name>`, which no card path can be. Two picks with the
/// same name and XML get the same token, so picks compare as strings; the
/// XML itself is kept beside them (`AppModel`, `state.json`'s `xmlPicks`).
String xmlPickToken(String name, String xml) {
  // FNV-1a, 64-bit.
  var h = 0xcbf29ce484222325;
  for (final unit in '$name\u0000$xml'.codeUnits) {
    h ^= unit;
    h *= 0x100000001b3;
  }
  return '$_xmlPickPrefix${h.toUnsigned(64).toRadixString(16)}:$name';
}

/// Whether working pick [pick] is an XML pick ([xmlPickToken]).
bool isXmlPick(String pick) => pick.startsWith(_xmlPickPrefix);

/// The name in XML pick [token].
String xmlPickName(String token) =>
    token.substring(token.indexOf(':', _xmlPickPrefix.length) + 1);

/// What the app calls [path], a song on the card (the Setup's FX song, spec
/// §5.1): its path under `SONGS/` without `.XML`, so songs of the same name in
/// two folders stay apart.
String songLabel(String path) => path
    .replaceFirst(RegExp(r'^SONGS/', caseSensitive: false), '')
    .replaceFirst(RegExp(r'\.xml$', caseSensitive: false), '');

/// Splits a preset path into its optional 3-digit number and display title.
(String?, String) splitSoundName(String path) {
  final name = shortSoundName(path);
  final upper = path.toUpperCase();
  final isPreset = (upper.startsWith('SYNTHS/') || upper.startsWith('KITS/')) &&
      RegExp(r'^\d{3} ').hasMatch(name);
  return isPreset ? (name.substring(0, 3), name.substring(4)) : (null, name);
}

String soundKind(String? path) {
  if (path == null) return 'Empty';
  final upper = path.toUpperCase();
  if (upper.startsWith('KITS/')) return 'Kit';
  if (upper.startsWith('SAMPLES/') || upper.endsWith('.WAV')) return 'Sample';
  return 'Synth';
}
