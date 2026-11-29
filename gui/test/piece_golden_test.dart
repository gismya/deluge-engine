import 'package:deluge_engine_gui/backend/fake_backend.dart';
import 'package:deluge_engine_gui/main.dart';
import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/model/state_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'golden_helper.dart';

/// The Piece screen in the prototype's state: A has Acid Arp and Detuned Saw
/// Pad, B has Dark FM Pad, the working picks also Sweet Mono Bass (so B is
/// out of date), DRONE selected, A playing at 0:37.
Future<void> _pumpPiece(
  WidgetTester tester,
  Size size, {
  required PieceTab tab,
  required bool pickerOpen,
  int? voiceThreshold,
  List<int> peakVoices = const [],
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final backend = FakeBackend(
    stepDelay: Duration.zero,
    capabilities: const ['setups', 'audition', 'pieces', 'render', 'play_live'],
  )..nextPeakVoices.addAll(peakVoices);
  final model = AppModel(
    backend: backend,
    store: MemoryStateStore(
      initial: AppDocumentState(
        cardFolder: '~/Music/Deluge card',
        genreId: 'techno-acid',
        seed: 12345,
        autoRender: true,
        voiceWarningThreshold: voiceThreshold,
        picks: const {
          'part:0': 'SYNTHS/165 Acid Arp.XML',
          'part:1': 'SYNTHS/139 Detuned Saw Pad.XML',
        },
      ),
    ),
  );

  Future<void> settle() async {
    for (var i = 0; i < 6; i++) {
      await tester.pump();
    }
  }

  await tester.pumpWidget(DelugeEngineApp(model: model, ownsModel: true));
  await settle();
  await model.renderB(); // A
  await settle();
  model.setPick('part:1', 'SYNTHS/126 Dark FM Pad.XML'); // auto-renders B
  await settle();
  model.setAutoRender(false);
  model.setPick('part:0', 'SYNTHS/005 Sweet Mono Bass.XML');
  model.setAutoRender(true);
  model.selectSlot('part:1');
  model.setAB('A');
  await model.seekTo(37);
  await model.togglePlay();
  model.setPickerOpen(pickerOpen);
  model.setPieceTab(tab);
  // The audition timer of the picks has run out.
  await tester.pump(const Duration(seconds: 1));
  await settle();
}

void main() {
  setUpAll(() async {
    installTolerantGoldenComparator('test/piece_golden_test.dart');
    await loadTestFonts();
  });

  for (final size in const [
    Size(1440, 900),
    Size(1100, 720),
    Size(1280, 800),
    Size(800, 1280),
  ]) {
    final tag = '${size.width.toInt()}x${size.height.toInt()}';
    for (final tab in PieceTab.values) {
      for (final open in [false, true]) {
        final name = '${tab.name}${open ? '-picker' : ''}-$tag';
        testWidgets(name, (tester) async {
          await _pumpPiece(tester, size, tab: tab, pickerOpen: open);
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('goldens/$name.png'),
          );
        });
      }
    }
  }

  // A over a threshold of 12, B under it.
  for (final size in const [Size(1440, 900), Size(800, 1280)]) {
    final tag = '${size.width.toInt()}x${size.height.toInt()}';
    testWidgets('compare-voices-$tag', (tester) async {
      await _pumpPiece(
        tester,
        size,
        tab: PieceTab.compare,
        pickerOpen: false,
        voiceThreshold: 12,
        peakVoices: [16, 9],
      );
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/compare-voices-$tag.png'),
      );
    });

    testWidgets('settings-$tag', (tester) async {
      await _pumpPiece(
        tester,
        size,
        tab: PieceTab.compare,
        pickerOpen: false,
        voiceThreshold: 12,
      );
      await tester.tap(find.byKey(const ValueKey('open-settings')));
      await tester.pump();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/settings-$tag.png'),
      );
    });
  }
}
