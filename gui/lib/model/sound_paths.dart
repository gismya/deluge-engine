/// Names and kinds of card sound paths (spec §5, §6.3).
library;

/// Strips directory prefix and `.XML`/`.wav` suffix from a card sound path.
String shortSoundName(String path) =>
    path.split('/').last.replaceAll(RegExp(r'\.(XML|xml|wav|WAV)$'), '');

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
