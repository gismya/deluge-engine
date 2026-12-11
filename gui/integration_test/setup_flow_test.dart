// The Setup flow, end to end (G7, spec §8 "Tests", §7.7): the built app with the real Engine inside its bundle, on
// `--audio null` and `--no-midi`, and a card folder of the firmware pack's CC0 files.
//
//   python3 tools/check.py --only gui-e2e        builds the Engine's card folder and runs this (and piece_flow_test)
//
// or by hand, from gui/, after `python3 tools/cc0_card.py --out ../build/e2e/card` and an Engine build:
//
//   flutter test integration_test/setup_flow_test.dart -d macos --dart-define=DELUGE_E2E_CARD=$PWD/../build/e2e/card
//
// It binds two pack presets on the Setup screen, sets the CC0 FX song fixture as the Setup's FX song (G15, spec §5.1;
// check.py adds tests/fixtures/fx-song to the card), plays a note from the audition keyboard (MIDI activity on the pad
// and a voice count), auditions a preset from the picker, changes the card folder (serve exits 75 and the app
// restarts it with no error shown, decision #13), then kills the Engine and sees the app restart it and restore the
// Setup. Nothing reaches a real output: `--audio null` (AGENTS.md).
import 'dart:io';

import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/backend/engine_backend.dart';
import 'package:deluge_engine_gui/main.dart';
import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/model/render_files.dart';
import 'package:deluge_engine_gui/model/state_store.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:deluge_engine_gui/setup/audition_keyboard.dart';
import 'package:deluge_engine_gui/shell/chrome.dart';
import 'package:deluge_engine_gui/shell/folder_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

/// The card folder: the pack's CC0 files (tools/cc0_card.py).
const _card = String.fromEnvironment('DELUGE_E2E_CARD');

/// Two CC0 synths of pack/ (firmware/pack/LICENSES.md "Generated files").
const _sine = 'SYNTHS/GENERATIVE/GEN Sine Sub.XML';
const _drone = 'SYNTHS/GENERATIVE/GEN Ambient Drone 1.XML';

/// The CC0 FX song fixture (tests/fixtures/fx-song, E36), which tools/check.py puts on the card.
const _fxSong = 'SONGS/FX SONG.XML';

/// The folder picker hands out [folder]; the test changes it to change the card.
class _CardPicker implements FolderPicker {
  _CardPicker(this.folder);
  String folder;
  @override
  Future<String?> pickFolder({String? prompt}) async => folder;
}

bool _alive(int pid) => Process.runSync('kill', ['-0', '$pid']).exitCode == 0;

/// A copy of [from] at [to]: another card folder with the same files (a symlink would be the same card to serve).
void _copyTree(Directory from, Directory to) {
  for (final e in from.listSync(recursive: true, followLinks: false)) {
    final rel = p.relative(e.path, from: from.path);
    if (e is Directory) {
      Directory(p.join(to.path, rel)).createSync(recursive: true);
    } else if (e is File) {
      File(p.join(to.path, rel)).parent.createSync(recursive: true);
      e.copySync(p.join(to.path, rel));
    }
  }
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets(
    'bind two presets, set an FX song, play a note, audition, change the card (exit 75), survive an Engine kill',
    (tester) async {
      expect(
        _card,
        isNotEmpty,
        reason: 'pass --dart-define=DELUGE_E2E_CARD=FOLDER (tools/check.py --only gui-e2e does)',
      );
      expect(Directory(_card).existsSync(), isTrue, reason: 'no card folder at $_card');

      final work = Directory.systemTemp.createTempSync('deluge-e2e-setup-');
      final card2 = Directory(p.join(work.path, 'card2'))..createSync();
      _copyTree(Directory(_card), card2);

      final backend = EngineBackend(
        audioBackend: 'null', // never a real output (AGENTS.md)
        // No CoreMIDI inputs: a controller on this Mac would light pads the test doesn't play.
        extraArgs: ['--card-cache', p.join(work.path, 'cards'), '--no-midi'],
      );
      final pids = <int>{};
      final applied = <pb.SetupApplied>[];
      final lifecycle = <BackendLifecycleEvent>[];
      final eventsSub = backend.events.listen((m) {
        if (m.whichKind() == pb.FromEngine_Kind.setupApplied) applied.add(m.setupApplied);
      });
      final lifecycleSub = backend.lifecycle.listen(lifecycle.add);
      addTearDown(() async {
        await eventsSub.cancel();
        await lifecycleSub.cancel();
        await backend.shutdown();
        for (final pid in pids) {
          if (_alive(pid)) Process.killPid(pid, ProcessSignal.sigkill);
        }
        await backend.dispose();
        work.deleteSync(recursive: true);
      });

      final exe = backend.resolveExecutablePath();
      expect(
        File(exe).existsSync(),
        isTrue,
        reason: 'no Engine at $exe: build it first (build/release, see gui/macos/embed_engine.sh)',
      );

      final store = FileStateStore(p.join(work.path, 'state.json'));
      await store.save(const AppDocumentState(autoRender: false));
      final model = AppModel(
        backend: backend,
        store: store,
        renderFiles: FileRenderFiles(p.join(work.path, 'renders')),
      );
      final picker = _CardPicker(_card);

      Future<void> waitFor(String what, bool Function() done, {int seconds = 120}) async {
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

      /// A SetupApplied after [from] with channels 1 and 2 loaded, no channel failed and the FX song applied (None is
      /// always ok).
      bool setupLoaded(int from) => applied.skip(from).any((a) {
            final ok = {for (final r in a.results) r.channel: r.ok};
            return ok[1] == true &&
                ok[2] == true &&
                !ok.values.contains(false) &&
                a.hasFxSongResult() &&
                a.fxSongResult.ok;
          });

      /// Holds the keyboard's lowest key (how many keys it shows depends on its width) until the selected channel's
      /// pad shows activity and the Heartbeat counts a voice, then lets go.
      Future<void> playKeyboardNote(String when) async {
        final activityBefore = model.channelActivity[model.selectedChannel];
        // Only the keyboard's own `key-NOTE` keys: another widget's `key-…` key can't be taken for a note.
        final notes = find
            .descendant(
              of: find.byType(AuditionKeyboard),
              matching: find.byWidgetPredicate(
                (w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('key-'),
              ),
            )
            .evaluate()
            .map((e) => int.tryParse((e.widget.key! as ValueKey<String>).value.substring(4)))
            .whereType<int>()
            .toList();
        expect(notes, isNotEmpty, reason: 'no audition keyboard $when');
        final key = find.descendant(
          of: find.byType(AuditionKeyboard),
          matching: byKey('key-${notes.reduce((a, b) => a <= b ? a : b)}'),
        );
        final gesture = await tester.startGesture(tester.getCenter(key));
        await waitFor(
          'MIDI activity on channel ${model.selectedChannel} $when',
          () => model.channelActivity[model.selectedChannel] != activityBefore,
          seconds: 15,
        );
        await waitFor('a voice in the Heartbeat $when', () => model.voices > 0, seconds: 15);
        await gesture.up();
        await tester.pump(const Duration(milliseconds: 300));
      }

      /// No error, freeze or EXIT code on screen or in the model.
      void expectNoErrorShown(String when) {
        expect(model.lastError, isNull, reason: when);
        expect(model.lastFreeze, isNull, reason: when);
        for (final text in ['EXIT', 'froze', 'Last error', 'Last freeze', 'set_card']) {
          expect(find.textContaining(text), findsNothing, reason: '"$text" shown $when');
        }
      }

      // The layout is the same on every screen: a CI runner's window is smaller than a desktop's, and pads and keys
      // move with it. 1024 × 640 is near the runner's and well above the window's minimum.
      await binding.setSurfaceSize(const Size(1024, 640));
      addTearDown(() => binding.setSurfaceSize(null));
      await tester.pumpWidget(
        DelugeEngineApp(model: model, ownsModel: true, folderPicker: picker),
      );
      await waitFor('the Engine', () => model.backendStatus == BackendStatus.running, seconds: 30);
      pids.add(backend.activeProcessPid!);
      expect(model.hasCapability('setups'), isTrue);
      expect(model.hasCapability('audition'), isTrue);

      // First launch: choose the card folder.
      await waitFor(
        'the first-launch screen',
        () => byKey('first-launch-choose').evaluate().isNotEmpty,
      );
      await tap(byKey('first-launch-choose'));
      await waitFor('the card', () => model.cardState == CardState.ready && model.catalog.synths.isNotEmpty);
      final synths = model.catalog.synths.map((e) => e.path).toList();
      expect(synths, containsAll([_sine, _drone]));

      // The Setup screen: bind the Sine Sub on channel 1 and the Drone on channel 2 from the picker.
      await tap(find.text('Setup').first);
      await waitFor('the Setup screen', () => byKey('setup-pad-1').evaluate().isNotEmpty);
      final search = find.descendant(of: byKey('picker-search'), matching: find.byType(EditableText));

      /// Types [text] into the picker's search. The field is tapped first: once the picker has moved to another
      /// channel, enterText alone doesn't reach the new field. The picker can rebuild its field just after the tap,
      /// so the text can land in the old one: it types again until the field holds it.
      Future<void> searchFor(String text) async {
        for (var attempt = 0; attempt < 5; attempt++) {
          await tester.tap(search);
          await tester.pump(const Duration(milliseconds: 100));
          await tester.enterText(search, text);
          await tester.pump(const Duration(milliseconds: 300));
          if (tester.widget<EditableText>(search).controller.text == text) break;
        }
        expect(tester.widget<EditableText>(search).controller.text, text);
      }

      /// Narrows the picker to [path]'s preset by its catalogue name.
      Future<void> findPreset(String path) =>
          searchFor(model.catalog.synths.firstWhere((e) => e.path == path).name);

      Future<void> bind(int channel, String path) async {
        await tap(byKey('setup-pad-$channel'));
        expect(model.selectedChannel, channel);
        await findPreset(path);
        await tap(byKey('preset-row-$path'));
        expect(model.setupBindings[channel], path);
      }

      var appliedFrom = applied.length;
      await bind(1, _sine);
      await bind(2, _drone);
      await waitFor('the Setup to load', () => setupLoaded(appliedFrom), seconds: 60);
      expect(model.channelErrors, isEmpty);
      await searchFor('');

      // The Song FX control: choose the fixture song from the card's songs. The Engine reads it (a missing or
      // unreadable song fails) and the bindings stay loaded.
      expect(model.catalog.songs.map((e) => e.path), contains(_fxSong));
      appliedFrom = applied.length;
      await tap(byKey('setup-fx-song'));
      await waitFor('the Song FX list', () => byKey('fx-song-item-$_fxSong').evaluate().isNotEmpty, seconds: 5);
      await tap(byKey('fx-song-item-$_fxSong'));
      expect(model.fxSong, _fxSong);
      await waitFor('the FX song applied', () => setupLoaded(appliedFrom), seconds: 30);
      expect(model.fxSongError, isNull);
      expect(find.descendant(of: byKey('setup-fx-song'), matching: find.text('FX SONG')), findsOneWidget);

      // Play channel 1 from the audition keyboard: the pad lights and the Heartbeat counts a voice.
      await tap(byKey('setup-pad-1'));
      await playKeyboardNote('from the keyboard');
      expect(byKey('setup-pad-activity-1'), findsOneWidget);

      // Audition a preset from the picker (its row's play button): the Engine plays it (a voice).
      await waitFor('the voices to end', () => model.voices == 0, seconds: 20);
      await findPreset(_drone);
      await tap(byKey('preset-audition-$_drone'));
      expect(model.lastError, isNull);
      await waitFor('the audition in the Heartbeat', () => model.voices > 0, seconds: 15);
      await searchFor('');
      expectNoErrorShown('after the audition');

      // Change the card folder from the top bar: serve can't boot twice, so it exits 75 and the app restarts it,
      // sends the new card and the Setup again, and shows no error (decision #13, spec §7.7).
      final beforeChange = backend.activeProcessPid!;
      final lifecycleFrom = lifecycle.length;
      picker.folder = card2.path;
      appliedFrom = applied.length;
      await tap(find.byType(CardPill));
      await waitFor(
        'the Engine restarted for the new card',
        () =>
            model.backendStatus == BackendStatus.running &&
            backend.activeProcessPid != null &&
            backend.activeProcessPid != beforeChange,
        seconds: 60,
      );
      pids.add(backend.activeProcessPid!);
      final restartEvents =
          lifecycle.skip(lifecycleFrom).where((e) => e.status == BackendStatus.restarting).toList();
      expect(restartEvents, isNotEmpty);
      expect(restartEvents.every((e) => e.planned && e.freeze == null), isTrue);
      await waitFor('the new card', () => model.cardState == CardState.ready && model.catalog.synths.isNotEmpty);
      expect(model.cardFolder, card2.path);
      await waitFor('the Setup on the new card', () => setupLoaded(appliedFrom), seconds: 60);
      expect(model.setupBindings, {1: _sine, 2: _drone});
      expect(model.fxSong, _fxSong);
      expectNoErrorShown('after the card change');
      await playKeyboardNote('on the new card');

      // Kill the Engine: the app restarts it, sends the card and the Setup again, and channel 1 plays again.
      await waitFor('the voices to end', () => model.voices == 0, seconds: 20);
      final killed = backend.activeProcessPid!;
      appliedFrom = applied.length;
      Process.killPid(killed, ProcessSignal.sigkill);
      await waitFor(
        'the restarted Engine',
        () =>
            model.backendStatus == BackendStatus.running &&
            backend.activeProcessPid != null &&
            backend.activeProcessPid != killed,
        seconds: 30,
      );
      pids.add(backend.activeProcessPid!);
      expect(_alive(killed), isFalse);
      expect(model.lastFreeze, isNotNull, reason: 'a kill is a failure, shown as one');
      await waitFor('the card again', () => model.cardState == CardState.ready && model.catalog.synths.isNotEmpty);
      expect(model.cardFolder, card2.path);
      await waitFor('the Setup restored', () => setupLoaded(appliedFrom), seconds: 60);
      expect(model.setupBindings, {1: _sine, 2: _drone});
      expect(model.fxSong, _fxSong);
      expect(model.fxSongError, isNull);
      expect(model.channelErrors, isEmpty);
      await playKeyboardNote('after the restart');

      final last = backend.activeProcessPid!;
      await model.quit();
      await backend.shutdown();
      await waitFor('the Engine to exit', () => !_alive(last), seconds: 10);
    },
    timeout: const Timeout(Duration(minutes: 10)),
  );
}
