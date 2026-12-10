// The Piece flow, end to end (G5, spec §8 "Tests"): the built app with the real Engine inside its bundle, on
// `--audio null`, and a card folder of the firmware pack's CC0 files.
//
//   python3 tools/check.py --only gui-e2e        builds the Engine's card folder and runs this
//
// or by hand, from gui/, after `python3 tools/cc0_card.py --out ../build/e2e/card` and an Engine build:
//
//   DELUGE_ENGINE_NO_DELUGE_MIDI=1 flutter test integration_test -d macos \
//       --dart-define=DELUGE_E2E_CARD=$PWD/../build/e2e/card
//
// DELUGE_ENGINE_NO_DELUGE_MIDI (tools/check.py sets it) keeps the Engine away from a real Deluge (spec-v2 §7.1); the
// test checks it reached the app, so the Engines the app starts have it too.
//
// It chooses the folder, picks a genre (that renders A), changes one pick and renders B, plays and switches A/B, plays
// the Piece live and then a Render over it (E19), then kills the Engine and sees the app restart it and play again.
// The Engine never opens a real output: the Backend passes `--audio null`, which also pins the null output against
// SetDevices (E16).
import 'dart:io';

import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/backend/engine_backend.dart';
import 'package:deluge_engine_gui/main.dart';
import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/model/render_files.dart';
import 'package:deluge_engine_gui/model/state_store.dart';
import 'package:deluge_engine_gui/shell/folder_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

/// The card folder: the pack's CC0 files (tools/cc0_card.py).
const _card = String.fromEnvironment('DELUGE_E2E_CARD');

/// AMBIENT's Bass Palette is all CC0 pack presets, so both Renders load every Bass they name.
const _genre = 'ambient';
const _genreName = 'AMBIENT';
const _row = 'part:1';

/// Short Renders keep the test quick; the flow is the same at 60 s.
const _lengthS = 20;

class _CardPicker implements FolderPicker {
  const _CardPicker(this.folder);
  final String folder;
  @override
  Future<String?> pickFolder({String? prompt}) async => folder;
}

bool _alive(int pid) => Process.runSync('kill', ['-0', '$pid']).exitCode == 0;

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets(
    'choose the card, render A, change a pick, render B, play A/B, survive an Engine kill',
    (tester) async {
      // First: the guard variable reached this app, so the Engines it starts have no route to a real Deluge (E61).
      expect(
        Platform.environment['DELUGE_ENGINE_NO_DELUGE_MIDI'],
        '1',
        reason: 'run through tools/check.py, or set DELUGE_ENGINE_NO_DELUGE_MIDI=1',
      );
      expect(
        _card,
        isNotEmpty,
        reason: 'pass --dart-define=DELUGE_E2E_CARD=FOLDER (tools/check.py --only gui-e2e does)',
      );
      expect(
        Directory(_card).existsSync(),
        isTrue,
        reason: 'no card folder at $_card',
      );

      final work = Directory.systemTemp.createTempSync('deluge-e2e-');
      final backend = EngineBackend(
        audioBackend: 'null', // never a real output (AGENTS.md)
        extraArgs: ['--card-cache', p.join(work.path, 'cards'), '--no-midi'],
      );
      final pids = <int>{};
      addTearDown(() async {
        await backend.shutdown();
        for (final pid in pids) {
          if (_alive(pid)) Process.killPid(pid, ProcessSignal.sigkill);
        }
        await backend.dispose();
        work.deleteSync(recursive: true);
      });

      // The Engine is the one in this app's bundle, unless DELUGE_ENGINE_BIN says otherwise.
      final exe = backend.resolveExecutablePath();
      if ((Platform.environment['DELUGE_ENGINE_BIN'] ?? '').isEmpty) {
        expect(
          exe,
          p.join(p.dirname(Platform.resolvedExecutable), 'deluge-engine'),
        );
      }
      expect(
        File(exe).existsSync(),
        isTrue,
        reason:
            'no Engine at $exe: build it first (build/release, see gui/macos/embed_engine.sh)',
      );

      final store = FileStateStore(p.join(work.path, 'state.json'));
      await store.save(
        const AppDocumentState(lengthSeconds: _lengthS, autoRender: false),
      );
      final model = AppModel(
        backend: backend,
        store: store,
        renderFiles: FileRenderFiles(p.join(work.path, 'renders')),
      );

      Future<void> waitFor(
        String what,
        bool Function() done, {
        int seconds = 120,
      }) async {
        final end = DateTime.now().add(Duration(seconds: seconds));
        while (!done()) {
          if (DateTime.now().isAfter(end)) {
            fail(
              'timed out after $seconds s waiting for $what. Status: "${model.statusMessage}", '
              'last error: "${model.lastError}", Engine log: ${backend.stderrTail.join(' | ')}',
            );
          }
          await tester.pump(const Duration(milliseconds: 100));
        }
        await tester.pump();
      }

      Future<void> tap(Finder f) async {
        await tester.tap(f);
        await tester.pump(const Duration(milliseconds: 300));
      }

      Finder byKey(String k) => find.byKey(ValueKey(k));

      await tester.pumpWidget(
        DelugeEngineApp(
          model: model,
          ownsModel: true,
          folderPicker: const _CardPicker(_card),
        ),
      );
      await waitFor(
        'the Engine',
        () => model.backendStatus == BackendStatus.running,
        seconds: 30,
      );
      pids.add(backend.activeProcessPid!);

      // First launch: choose the card folder.
      await waitFor(
        'the first-launch screen',
        () => byKey('first-launch-choose').evaluate().isNotEmpty,
      );
      await tap(byKey('first-launch-choose'));
      await waitFor(
        'the card',
        () => model.cardState == CardState.ready && model.genres.isNotEmpty,
      );
      expect(model.cardFolder, _card);
      expect(model.genres.map((g) => g.id), contains(_genre));

      // Pick a genre: it renders with no picks, and that Render is A.
      await waitFor(
        'the Piece screen',
        () => byKey('piece-genre').evaluate().isNotEmpty,
      );
      await tap(byKey('piece-genre'));
      await tap(find.text(_genreName).last);
      expect(model.activeGenre?.id, _genre);
      await waitFor(
        'Render A',
        () => model.slotAId != null && !model.rendering,
        seconds: 240,
      );
      final a = model.slotADone!;
      expect(a.recipe.genre, _genre);
      expect(a.durationS, closeTo(_lengthS, 1));
      expect(File(a.wavPath).existsSync(), isTrue);
      expect(
        model.picks[_row],
        isNotNull,
        reason: 'the Recipe as played gives the working picks',
      );

      // Change one pick, in the picker, to another sound of the row's Palette.
      await tap(byKey('slot-row-$_row'));
      final palette = model.slots.firstWhere((s) => s.key == _row).palette;
      final other = palette
          .map((e) => e.path)
          .firstWhere((path) => path != model.picks[_row]);
      await tap(byKey('palette-pad-$other'));
      expect(model.picks[_row], other);
      expect(model.differingSlotKeys, [_row]);

      // Render B.
      await tap(byKey('piece-render'));
      await waitFor(
        'Render B',
        () => model.slotBId != null && !model.rendering,
        seconds: 240,
      );
      final b = model.slotBDone!;
      expect(model.slotAId, a.id);
      expect(b.recipe.seed, a.recipe.seed);
      expect(b.recipe.picks.firstWhere((s) => s.part == 1).path, other);
      expect(File(b.wavPath).existsSync(), isTrue);
      expect(model.bOutOfDate, isFalse);

      // Play B, then switch to A at the same place: the playhead follows the Engine's Position of each file.
      expect(model.ab, 'B');
      await tap(byKey('compare-play'));
      expect(model.playingWavPath, b.wavPath);
      await waitFor(
        'B to play',
        () => model.playheadPositionS > 1.0,
        seconds: 20,
      );
      await tap(byKey('compare-key-A'));
      expect(model.ab, 'A');
      expect(model.playingWavPath, a.wavPath);
      final switchedAt = model.playheadPositionS;
      await waitFor(
        'A to play on from the switch',
        () => model.playheadPositionS > switchedAt + 1.0,
        seconds: 20,
      );
      await tap(byKey('compare-key-B'));
      expect(model.playingWavPath, b.wavPath);
      await tap(byKey('compare-play'));
      expect(model.playingWavPath, isNull);

      // Play the Piece live (E19): the Engine unloads the Setup and plays it in Perform, so its voices rise. Playing
      // a Render stops it (StopPiece first), and the Engine loads the Setup again.
      expect(model.hasCapability('play_live'), isTrue);
      // No route to a Deluge (E61): checked at the top that the guard variable reached this app.
      expect(model.hasCapability('send_to_deluge'), isFalse);
      expect(model.voices, 0);
      await tap(byKey('piece-live'));
      expect(model.livePlaying, isTrue);
      await waitFor('the live Piece to play', () => model.voices > 0, seconds: 60);
      final beforeRender = model.playheadPositionS;
      await tap(byKey('compare-play'));
      expect(model.livePlaying, isFalse);
      expect(model.playingWavPath, b.wavPath);
      await waitFor(
        'B to play after the live Piece',
        () => model.playheadPositionS > beforeRender + 1.0,
        seconds: 20,
      );
      await waitFor('the live Piece to stop', () => model.voices == 0, seconds: 30);
      await tap(byKey('compare-play'));
      expect(model.livePlaying, isFalse);
      for (final command in ['play_piece', 'stop_piece']) {
        expect(model.lastError ?? '', isNot(startsWith(command)));
      }

      // Kill the Engine: the app restarts it, sends the card again and plays again.
      final first = backend.activeProcessPid!;
      Process.killPid(first, ProcessSignal.sigkill);
      await waitFor(
        'the restarted Engine',
        () =>
            model.backendStatus == BackendStatus.running &&
            backend.activeProcessPid != null &&
            backend.activeProcessPid != first,
        seconds: 30,
      );
      pids.add(backend.activeProcessPid!);
      expect(_alive(first), isFalse);
      await waitFor(
        'the card again',
        () => model.cardState == CardState.ready && model.genres.isNotEmpty,
      );
      expect(model.slotAId, a.id);
      expect(model.slotBId, b.id);
      final before = model.playheadPositionS;
      await tap(byKey('compare-play'));
      await waitFor(
        'play after the restart',
        () => model.playheadPositionS > before + 1.0,
        seconds: 20,
      );
      await tap(byKey('compare-play'));

      // Quit as the app does: Renders that aren't kept go, and the Engine exits.
      final last = backend.activeProcessPid!;
      await model.quit();
      await backend.shutdown();
      await waitFor('the Engine to exit', () => !_alive(last), seconds: 10);
      expect(File(a.wavPath).existsSync(), isFalse);
      expect(File(b.wavPath).existsSync(), isFalse);
    },
    timeout: const Timeout(Duration(minutes: 12)),
  );
}
