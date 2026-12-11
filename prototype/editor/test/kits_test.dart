// PROTOTYPE — renders the Kits round's scenes to PNG with the real fonts, so they can be looked at
// without running the app: flutter test --update-goldens test/kits_test.dart
// The variants the user picked (H1) at v1's four sizes in goldens/kits/; the others, kept for the
// record, at 1440x900 (drum placements at 800x1280 too) in goldens/kits/variants/.
import 'dart:io';

import 'package:editor_prototype/kit_model.dart';
import 'package:editor_prototype/main.dart';
import 'package:editor_prototype/model.dart';
import 'package:editor_prototype/scenes.dart';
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

const all = [Size(1440, 900), Size(1280, 800), Size(1100, 720), Size(800, 1280)];
const wide = [Size(1440, 900)];

/// Scene id → sizes, for the recommended variants.
const recommended = {
  'kit-drum': all,
  'kit-fx': all,
  'kit-drums-collapsed': all,
  'new-kit-browse': all,
  'new-kit': all,
  'send-collapsed': all,
  'slice-audition': all,
  'slice-audition-manual': wide,
  'kit-add-drum': all,
  'browser': all,
  'add-sample': all,
  'sample-loop': all,
  'wavetable': all,
  'dx7-edit': all,
  'dx7-bank': all,
  'send-progress': all,
  'send-clash': all,
  'slice': all,
  'slice-manual': all,
  'sliced': all,
  'kit-removed': wide,
  'kit-midi-drum': wide,
  'sample-zoom': wide,
  'wavetable-browse': wide,
  'send-cancelled': wide,
  'send-done': wide,
  'slice-refused': wide,
};

/// The other variants: (scene, file suffix, how to set the variant, sizes).
final others = <(String, String, void Function(EditorModel), List<Size>)>[
  for (final p in [DrumPlacement.strip, DrumPlacement.drill]) ...[
    ('kit-drum', p.name, (m) => m.drumPlacement = p, const [Size(1440, 900), Size(800, 1280)]),
    ('kit-fx', p.name, (m) => m.drumPlacement = p, wide),
    ('sliced', p.name, (m) => m.drumPlacement = p, wide),
  ],
  ('browser', 'dialog', (m) => m.browserStyle = BrowserStyle.dialog, wide),
  ('send-progress', 'dialog', (m) => m.sendStyle = SendStyle.dialog, wide),
  ('send-clash', 'dialog', (m) => m.sendStyle = SendStyle.dialog, wide),
];

String _px(Size s) => '${s.width.toInt()}x${s.height.toInt()}';

void _shot(String file, String scene, Size size, [void Function(EditorModel)? variant, String dir = 'kits']) {
  testWidgets(file, (tester) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const PrototypeApp(showSwitcher: false));
    final m = tester.state<PrototypeAppState>(find.byType(PrototypeApp)).model;
    variant?.call(m);
    applyScene(m, scenes.indexWhere((s) => s.id == scene));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/$dir/$file.png'));
  });
}

void main() {
  setUpAll(() async {
    final material = '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
    await _font('Inter', ['assets/fonts/Inter-Regular.ttf', 'assets/fonts/Inter-Medium.ttf', 'assets/fonts/Inter-SemiBold.ttf']);
    await _font('MaterialIcons', ['$material/MaterialIcons-Regular.otf']);
  });

  for (final e in recommended.entries) {
    for (final size in e.value) {
      _shot('${e.key}-${_px(size)}', e.key, size);
    }
  }
  for (final (scene, name, set, sizes) in others) {
    for (final size in sizes) {
      _shot('$scene-$name-${_px(size)}', scene, size, set, 'kits/variants');
    }
  }
}
