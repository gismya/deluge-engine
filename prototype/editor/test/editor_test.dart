// PROTOTYPE — renders each layout to PNG (with the real fonts) so they can be looked at without
// running the app: flutter test --update-goldens test/editor_test.dart
// Round 1's record (#147, at 06117e0). Skipped since the Kits round (H1) changed the shell and
// layout C's rows to the shipped Editor's look: its goldens stay as round 1 left them.
import 'dart:io';

import 'package:editor_prototype/main.dart';
import 'package:editor_prototype/model.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _font(String family, List<String> files) async {
  final loader = FontLoader(family);
  for (final f in files) {
    loader.addFont(Future.value(ByteData.view(File(f).readAsBytesSync().buffer)));
  }
  await loader.load();
}

/// The everyday state: LPF frequency selected, with the two cables already into it.
void _base(EditorModel m, Layout l) {
  m.setLayout(l);
  m.select('lpfFreqMenu');
  m.status = 'LPF Frequency: 18  ·  Env 2 and Velocity patched into it';
}

/// Making a cable: LFO 1 patched to Osc 2 pulse width, its amount being set.
void _patching(EditorModel m, Layout l) {
  m.setLayout(l);
  if (l == Layout.modules) m.setModule('Oscillator 2');
  m.select('osc1PulseWidthMenu');
  m.patch('lfo1');
  m.setAmount(m.editing!, 14);
}

/// FM: the subtractive-only settings hidden, the FM modulators shown.
void _fm(EditorModel m, Layout l) {
  m.setLayout(l);
  m.setSynthMode(1);
  if (l == Layout.modules) m.setModule('Oscillator 1');
  m.select('source0FeedbackMenu');
}

final shots = <String, (void Function(EditorModel m, Layout l), List<Size>)>{
  '': (_base, const [Size(1440, 900), Size(1100, 720), Size(800, 1280)]),
  '-patching': (_patching, const [Size(1440, 900)]),
  '-fm': (_fm, const [Size(1440, 900)]),
};

void main() {
  setUpAll(() async {
    final material = '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
    await _font('Inter', ['assets/fonts/Inter-Regular.ttf', 'assets/fonts/Inter-Medium.ttf', 'assets/fonts/Inter-SemiBold.ttf']);
    await _font('MaterialIcons', ['$material/MaterialIcons-Regular.otf']);
  });

  for (final l in Layout.values) {
    final key = String.fromCharCode(97 + l.index);
    for (final shot in shots.entries) {
      for (final size in shot.value.$2) {
        final file = '$key-${layoutNames[l]!.toLowerCase().replaceAll(' ', '-')}${shot.key}-${size.width.toInt()}x${size.height.toInt()}';
        testWidgets(file, skip: true, (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          await tester.pumpWidget(const PrototypeApp());
          shot.value.$1(tester.state<PrototypeAppState>(find.byType(PrototypeApp)).model, l);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));
          await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/$file.png'));
        });
      }
    }
  }
}
