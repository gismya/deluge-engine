import 'package:material_ui/material_ui.dart';

/// How a patch-cable source shows on screen: its name in the cable lists
/// ([label]), on its pad ([short]), and its colour dot.
class SourceLook {
  const SourceLook(this.label, this.short, this.color);

  final String label;
  final String short;
  final Color color;

  /// [source]'s look. A name the table lacks shows as itself, in grey.
  static SourceLook of(String source) =>
      sourceLooks[source] ?? SourceLook(source, source, _plain);
}

const Color _envelope = Color(0xFF4CC38A);
const Color _lfo = Color(0xFF56B6F2);
const Color _velocity = Color(0xFFB98CFF);
const Color _sidechain = Color(0xFFE5A53A);
const Color _plain = Color(0xFFA3A7AF);

/// Every patch source's look, by its file name (the catalogue's
/// `patchSources`).
const Map<String, SourceLook> sourceLooks = {
  'envelope1': SourceLook('Env 1', 'Env 1', _envelope),
  'envelope2': SourceLook('Env 2', 'Env 2', _envelope),
  'envelope3': SourceLook('Env 3', 'Env 3', _envelope),
  'envelope4': SourceLook('Env 4', 'Env 4', _envelope),
  'lfo1': SourceLook('LFO 1', 'LFO 1', _lfo),
  'lfo2': SourceLook('LFO 2', 'LFO 2', _lfo),
  'lfo3': SourceLook('LFO 3', 'LFO 3', _lfo),
  'lfo4': SourceLook('LFO 4', 'LFO 4', _lfo),
  'compressor': SourceLook('Sidechain', 'Sidech', _sidechain),
  'velocity': SourceLook('Velocity', 'Veloc', _velocity),
  'aftertouch': SourceLook('Aftertouch', 'AftTch', _plain),
  'note': SourceLook('Note', 'Note', _plain),
  'random': SourceLook('Random', 'Rand', _plain),
  'x': SourceLook('MPE X', 'MPE X', _plain),
  'y': SourceLook('MPE Y', 'MPE Y', _plain),
};
