import 'package:deluge_engine_gui/catalogue/catalogue.g.dart';
import 'package:deluge_engine_gui/editor/editor.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('every patch source has a look, and only they do', () {
    expect(sourceLooks.keys.toSet(), {for (final s in patchSources) s.name});
  });

  test(
    'a source reads the same in the cable lists, on its pad and its dot',
    () {
      final sidechain = SourceLook.of('compressor');
      expect(sidechain.label, 'Sidechain');
      expect(sidechain.short, 'Sidech');
      expect(sidechain.color, const Color(0xFFE5A53A));
      final env = SourceLook.of('envelope3');
      expect((env.label, env.short), ('Env 3', 'Env 3'));
      expect(env.color, SourceLook.of('envelope1').color);
      expect(SourceLook.of('lfo4').label, 'LFO 4');
      expect(SourceLook.of('aftertouch').short, 'AftTch');
    },
  );

  test('a name the table lacks shows as itself, in grey', () {
    final other = SourceLook.of('mystery');
    expect((other.label, other.short), ('mystery', 'mystery'));
    expect(other.color, const Color(0xFFA3A7AF));
  });
}
