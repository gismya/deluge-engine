import 'package:deluge_engine_gui/backend/fake_backend.dart';
import 'package:deluge_engine_gui/main.dart';
import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/model/state_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'golden_helper.dart';

/// The Setup screen at the prototype's sizes (spec §8), with the prototype's
/// bindings: Acid Arp on 1 (selected), Warm 5th Pad on 2, TR-909 on 10, under
/// the FX song Night Drive (a made-up song of the FakeBackend's card).
Future<void> _pumpSetup(
  WidgetTester tester,
  Size size, {
  Map<int, String> setupErrors = const {},
  Map<String, String> fxSongErrors = const {},
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final backend = FakeBackend(stepDelay: Duration.zero)
    ..setupErrors.addAll(setupErrors)
    ..fxSongErrors.addAll(fxSongErrors);
  final model = AppModel(
    backend: backend,
    store: MemoryStateStore(
      initial: const AppDocumentState(
        cardFolder: '~/Music/Deluge card',
        setupBindings: {
          1: 'SYNTHS/165 Acid Arp.XML',
          2: 'SYNTHS/148 Warm 5th Pad.XML',
          10: 'KITS/003 TR-909.XML',
        },
        fxSong: _nightDrive,
        midiInputs: ['KeyStep 37'],
      ),
    ),
  )..setMode(AppMode.setup);

  await tester.pumpWidget(DelugeEngineApp(model: model, ownsModel: true));
  for (var i = 0; i < 4; i++) {
    await tester.pump();
  }
}

const _nightDrive = 'SONGS/Night Drive.XML';

void main() {
  setUpAll(() async {
    installTolerantGoldenComparator('test/setup_golden_test.dart');
    await loadTestFonts();
  });

  for (final size in const [
    Size(1440, 900),
    Size(1100, 720),
    Size(1280, 800),
    Size(800, 1280),
  ]) {
    final tag = '${size.width.toInt()}x${size.height.toInt()}';
    testWidgets('setup-$tag', (tester) async {
      await _pumpSetup(tester, size);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/setup-$tag.png'),
      );
    });
  }

  // The Song FX list open over the screen.
  testWidgets('setup-fx-songs-1440x900', (tester) async {
    await _pumpSetup(tester, const Size(1440, 900));
    await tester.tap(find.byKey(const ValueKey('setup-fx-song')));
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/setup-fx-songs-1440x900.png'),
    );
  });

  // The smallest pads, with a per-channel error on one of them and an error
  // on the FX song.
  testWidgets('setup-error-1100x720', (tester) async {
    await _pumpSetup(
      tester,
      const Size(1100, 720),
      setupErrors: {2: 'Missing sample SAMPLES/PADS/Warm 5th.wav'},
      fxSongErrors: {_nightDrive: "couldn't open as a song file: $_nightDrive"},
    );
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/setup-error-1100x720.png'),
    );
  });
}
