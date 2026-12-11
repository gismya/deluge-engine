// The editor flow, end to end (G29, spec-v2 §11.12, §17): the built app with the real Engine inside its bundle, on
// `--audio null` and `--no-midi`, and a copy of the firmware pack's CC0 files as the card.
//
//   python3 tools/check.py --only gui-e2e        builds the Engine's card folder and runs this (and the v1 flows)
//
// or by hand, from gui/, after `python3 tools/cc0_card.py --out ../build/e2e/card` and an Engine build:
//
//   DELUGE_ENGINE_NO_DELUGE_MIDI=1 flutter test integration_test/editor_flow_test.dart -d macos --dart-define=DELUGE_E2E_CARD=$PWD/../build/e2e/card
//
// It opens a pack/ preset in the Editor, edits a param, a choice and a cable, undoes one more edit, saves the sound
// with Save as, closes it, opens the saved file and finds the edits; then rolls a Starting sound, edits it, kills the
// Engine and finds the app has reopened its recovery copy with the edit. It saves into a copy of the card folder, never
// pack/ or the shared card, and the recovery copy, state and Renders go to a temp folder, never the user's (G5).
import 'dart:io';

import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/backend/engine_backend.dart';
import 'package:deluge_engine_gui/catalogue/cables.dart';
import 'package:deluge_engine_gui/main.dart';
import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/model/recovery_copy.dart';
import 'package:deluge_engine_gui/model/render_files.dart';
import 'package:deluge_engine_gui/model/state_store.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:deluge_engine_gui/shell/chrome.dart';
import 'package:deluge_engine_gui/shell/folder_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

/// The card folder: the pack's CC0 files (tools/cc0_card.py).
const _card = String.fromEnvironment('DELUGE_E2E_CARD');

/// A CC0 synth of pack/ (firmware/pack/LICENSES.md "Generated files"): subtractive, its LPF on (so the resonance is
/// shown), one cable (velocity to volume).
const _sine = 'SYNTHS/GENERATIVE/GEN Sine Sub.XML';

/// Where Save as writes it: SYNTHS/ is Save as's folder for a file the app didn't save (spec-v2 §11.8).
const _savedName = 'G29 Sine Sub';
const _saved = 'SYNTHS/$_savedName.XML';

const _resonance = 'defaultParams.lpfResonance';
const _oscType = 'osc1.type';
const _volume = 'defaultParams.volume';

/// The cable the flow makes from the volume row's cable button.
final _lfoToVolume = cableKey('lfo1', _volume);

/// The template the flow rolls: second in the menu, so the 1024 × 640 window shows it.
const _template = 'bass';

class _CardPicker implements FolderPicker {
  _CardPicker(this.folder);
  final String folder;
  @override
  Future<String?> pickFolder({String? prompt}) async => folder;
}

/// The recovery copy's files in the test's temp folder, counting writes: the test kills the Engine only once the copy
/// with its edit is on disk.
class _CountedRecoveryFiles extends FileRecoveryFiles {
  _CountedRecoveryFiles(super.directory);
  int writes = 0;
  @override
  void write(String xml) {
    writes++;
    super.write(xml);
  }
}

bool _alive(int pid) => Process.runSync('kill', ['-0', '$pid']).exitCode == 0;

/// A copy of [from] at [to]: the card the flow saves into.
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

  testWidgets('open a pack preset, edit a param, a choice and a cable, undo, Save as, close, reopen it; roll a Starting sound, '
      'kill the Engine and find the recovery copy open', (tester) async {
    // First: the guard variable reached this app, so the Engines it starts have no route to a real Deluge (E61).
    expect(
      Platform.environment['DELUGE_ENGINE_NO_DELUGE_MIDI'],
      '1',
      reason:
          'run through tools/check.py, or set DELUGE_ENGINE_NO_DELUGE_MIDI=1',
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

    final work = Directory.systemTemp.createTempSync('deluge-e2e-editor-');
    final card = Directory(p.join(work.path, 'card'))..createSync();
    _copyTree(Directory(_card), card);

    final backend = EngineBackend(
      audioBackend: 'null', // never a real output (AGENTS.md)
      // No CoreMIDI inputs: a controller on this Mac would play into the sound under test.
      extraArgs: ['--card-cache', p.join(work.path, 'cards'), '--no-midi'],
    );
    final pids = <int>{};
    // The seq of every SoundChanged: an edit has its reply once one with its seq or later came.
    var lastReply = 0;
    final eventsSub = backend.events.listen((m) {
      if (m.whichKind() == pb.FromEngine_Kind.soundChanged) {
        final seq = m.soundChanged.seq.toInt();
        if (seq > lastReply) lastReply = seq;
      }
    });
    addTearDown(() async {
      await eventsSub.cancel();
      await backend.shutdown();
      for (final pid in pids) {
        if (_alive(pid)) Process.killPid(pid, ProcessSignal.sigkill);
      }
      await backend.dispose();
      work.deleteSync(recursive: true);
    });

    // The Engine is the one in this app's bundle, unless DELUGE_ENGINE_BIN says otherwise (G5).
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
    await store.save(const AppDocumentState(autoRender: false));
    final recovery = _CountedRecoveryFiles(p.join(work.path, 'editor'));
    final model = AppModel(
      backend: backend,
      store: store,
      renderFiles: FileRenderFiles(p.join(work.path, 'renders')),
      recoveryFiles: recovery,
    );
    final e = model.editor;

    Future<void> waitFor(
      String what,
      bool Function() done, {
      int seconds = 60,
    }) async {
      final end = DateTime.now().add(Duration(seconds: seconds));
      while (!done()) {
        if (DateTime.now().isAfter(end)) {
          fail(
            'timed out after $seconds s waiting for $what. Status: "${model.statusMessage}", '
            'last error: "${model.lastError}", editor: open ${e.isOpen}, "${e.name}" at "${e.sourcePath}", '
            'edited ${e.edited}, sent seq ${e.editSeq}, replied $lastReply. '
            'Engine log: ${backend.stderrTail.join(' | ')}',
          );
        }
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pump();
    }

    Finder byKey(String k) => find.byKey(ValueKey(k));

    Future<void> tap(Finder f) async {
      await tester.ensureVisible(f);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(f);
      await tester.pump(const Duration(milliseconds: 300));
    }

    /// Every edit sent so far has its SoundChanged.
    Future<void> replied(String what) => waitFor(
      'the Engine to apply $what',
      () => lastReply >= e.editSeq,
      seconds: 15,
    );

    /// The sound open, no open waiting and the sound named [name].
    Future<void> opened(String name) => waitFor(
      '"$name" open in the editor',
      () => e.isOpen && !e.opening && e.name == name,
      seconds: 30,
    );

    /// The module list is lazy (implementation notes G22): select the module through the model.
    Future<void> module(String key) async {
      e.selectModule(key);
      await tester.pump(const Duration(milliseconds: 300));
      expect(e.module, key);
    }

    /// Selects Setting [name] in the open module and scrolls its row into view. The detail pane builds every row,
    /// but finders skip the rows outside its viewport, and the module view doesn't scroll to a selected Setting (only
    /// the pad view does), nor back to the top when the module changes.
    Future<void> reveal(String name) async {
      e.selectSetting(name);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.ensureVisible(
        find.byKey(ValueKey('setting-$name'), skipOffstage: false),
      );
      await tester.pump(const Duration(milliseconds: 300));
    }

    /// Selects knob [name] and taps its bar's [tip] ("Up one" or "Down one"), then waits for the reply.
    Future<void> step(String name, String tip) async {
      await reveal(name);
      await tap(
        find.descendant(of: byKey('bar-$name'), matching: find.byTooltip(tip)),
      );
      await replied('$name $tip');
    }

    int number(String name) => e.value(name)!.number.toInt();

    // The layout is the same on every screen (G7): 1024 × 640 is near a small laptop's window and well above the
    // window's minimum.
    await binding.setSurfaceSize(const Size(1024, 640));
    addTearDown(() => binding.setSurfaceSize(null));
    await tester.pumpWidget(
      DelugeEngineApp(
        model: model,
        ownsModel: true,
        folderPicker: _CardPicker(card.path),
      ),
    );
    await waitFor(
      'the Engine',
      () => model.backendStatus == BackendStatus.running,
      seconds: 30,
    );
    pids.add(backend.activeProcessPid!);
    for (final c in [
      Capabilities.editor,
      Capabilities.save,
      Capabilities.roll,
    ]) {
      expect(model.hasCapability(c), isTrue, reason: 'the Engine lacks $c');
    }

    await waitFor(
      'the first-launch screen',
      () => byKey('first-launch-choose').evaluate().isNotEmpty,
    );
    await tap(byKey('first-launch-choose'));
    await waitFor(
      'the card',
      () =>
          model.cardState == CardState.ready && model.catalog.synths.isNotEmpty,
      seconds: 120,
    );
    expect(model.catalog.synths.map((s) => s.path), contains(_sine));

    // Open the preset from the Editor's picker.
    await tap(
      find.descendant(of: find.byType(TopBar), matching: find.text('Editor')),
    );
    await waitFor(
      'the Editor screen',
      () => byKey('editor-open').evaluate().isNotEmpty,
      seconds: 5,
    );
    await tap(byKey('editor-open'));
    final search = find.descendant(
      of: byKey('picker-search'),
      matching: find.byType(EditableText),
    );

    /// Types [path]'s catalogue name into the picker's search, then taps its row. The field is tapped first (G7).
    Future<void> pick(String path) async {
      await waitFor(
        'the picker',
        () => search.evaluate().isNotEmpty,
        seconds: 5,
      );
      await tester.tap(search);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.enterText(
        search,
        model.catalog.synths.firstWhere((s) => s.path == path).name,
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tap(byKey('preset-row-$path'));
    }

    await pick(_sine);
    await opened('GEN Sine Sub');
    expect(e.sourcePath, _sine);
    expect(e.edited, isFalse);
    final resonanceBefore = number(_resonance);
    expect(e.value(_oscType)!.text, 'sine');
    expect(e.cableNamed(_lfoToVolume), isNull);

    // A param: the LPF's resonance, two steps up.
    await module('Filters');
    await step(_resonance, 'Up one');
    await step(_resonance, 'Up one');
    final resonance = number(_resonance);
    expect(resonance, greaterThan(resonanceBefore));
    expect(byKey('editor-edited'), findsOneWidget);

    // A choice: oscillator 1's type.
    await module('Oscillator 1');
    await reveal(_oscType);
    await tap(byKey('choice-$_oscType:saw'));
    await replied('the oscillator type');
    expect(e.value(_oscType)!.text, 'saw');

    // A cable, from the volume row's cable button: LFO 1 to volume, at the new cable's amount.
    await module('Master');
    await reveal(_volume);
    await tap(byKey('cable-button-$_volume'));
    await tap(byKey('cable-source-$_volume:lfo1'));
    await replied('the new cable');
    expect(
      e.cableNamed(_lfoToVolume),
      isNotNull,
      reason: 'the Engine made no LFO 1 cable',
    );
    final cableAmount = e.cableAmount(_lfoToVolume);
    expect(cableAmount, kNewCableAmount);

    // One more resonance step, then Undo: the Engine takes the value back, and the three edits stay.
    await module('Filters');
    await step(_resonance, 'Up one');
    expect(number(_resonance), greaterThan(resonance));
    expect(e.canUndo, isTrue);
    await tap(byKey('editor-undo'));
    await replied('the undo');
    await waitFor(
      'the undo to land',
      () => number(_resonance) == resonance,
      seconds: 15,
    );
    expect(e.value(_oscType)!.text, 'saw');
    expect(e.cableNamed(_lfoToVolume), isNotNull);
    expect(e.canRedo, isTrue);

    // Save as, under a new name in SYNTHS/: the Engine writes the file and the sound is Saved at its path.
    await tap(byKey('editor-save-as'));
    final nameField = find.descendant(
      of: byKey('save-as-name'),
      matching: find.byType(TextField),
    );
    await waitFor(
      'the Save as dialog',
      () => nameField.evaluate().isNotEmpty,
      seconds: 5,
    );
    await tester.tap(nameField);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.enterText(nameField, _savedName);
    await tester.pump(const Duration(milliseconds: 300));
    await tap(byKey('save-as-ok'));
    await waitFor(
      'the save',
      () => e.sourcePath.toLowerCase() == _saved.toLowerCase() && !e.edited,
      seconds: 30,
    );
    expect(byKey('editor-saved'), findsOneWidget);
    final file = File(p.join(card.path, _saved));
    expect(file.existsSync(), isTrue, reason: 'no saved file at ${file.path}');
    // Saved into the copy: the shared card folder is never written.
    expect(File(p.join(_card, _saved)).existsSync(), isFalse);
    await waitFor(
      'the saved file in the Catalog',
      () => model.catalog.synths.any(
        (s) => s.path.toLowerCase() == _saved.toLowerCase(),
      ),
      seconds: 30,
    );
    final savedPath = model.catalog.synths
        .firstWhere((s) => s.path.toLowerCase() == _saved.toLowerCase())
        .path;

    // Close: a saved sound closes without asking.
    await tap(byKey('editor-close'));
    await waitFor('the sound to close', () => !e.isOpen, seconds: 10);
    expect(byKey('discard-ok'), findsNothing);
    expect(
      recovery.read(),
      isNull,
      reason: 'closing deletes the recovery copy',
    );

    // Open the saved file: the Engine reads the edits back from it.
    await tap(byKey('editor-open'));
    await pick(savedPath);
    await opened(_savedName);
    expect(e.edited, isFalse);
    expect(number(_resonance), resonance);
    expect(e.value(_oscType)!.text, 'saw');
    expect(
      e.cableNamed(_lfoToVolume),
      isNotNull,
      reason: 'the saved file lost the LFO 1 cable',
    );
    expect(e.cableAmount(_lfoToVolume), cableAmount);
    expect(
      e.cablesInto(_volume).map((c) => c.cable.source),
      contains('velocity'),
      reason: "the preset's own cable",
    );
    expect(model.lastError, isNull);

    // Roll a Starting sound from the preset bar's menu: it opens unsaved, named "<Template> <Roll number>".
    await tap(byKey('starting-sound'));
    await waitFor(
      'the Starting sound menu',
      () => byKey('roll-template-$_template').evaluate().isNotEmpty,
      seconds: 5,
    );
    await tap(byKey('roll-template-$_template'));
    await waitFor(
      'the roll',
      () =>
          model.starting.history.isNotEmpty &&
          e.isOpen &&
          !e.opening &&
          e.sourcePath.isEmpty,
      seconds: 60,
    );
    final rolled = model.starting.history.first;
    expect(rolled.templateId, _template);
    expect(e.name, rolled.name);
    expect(e.name, startsWith('Bass '));
    expect(rolled.rollNumber, isNotNull);
    expect(e.name, 'Bass ${rolled.rollNumber}');
    expect(e.edited, isFalse);
    expect(model.starting.beforeRolling?.name, _savedName);

    // Edit the rolled sound, and wait for the Engine's recovery copy of it (about 1 s after the edit, spec-v2 §5.7).
    await module('Master');
    final volumeBefore = number(_volume);
    final writesBefore = recovery.writes;
    await step(_volume, 'Down one');
    // Already at its least: up instead. The Engine writes the copy about 1 s after the last edit, so the SoundXml
    // the test waits for below holds the final value either way.
    if (number(_volume) == volumeBefore) await step(_volume, 'Up one');
    final volume = number(_volume);
    expect(volume, isNot(volumeBefore));
    expect(e.edited, isTrue);
    await waitFor(
      'the recovery copy with the edit',
      () => recovery.writes > writesBefore,
      seconds: 15,
    );

    // Kill the Engine: the app restarts it, sends the card and the Setup again, and opens the recovery copy.
    final killed = backend.activeProcessPid!;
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
    await waitFor(
      'the card again',
      () =>
          model.cardState == CardState.ready && model.catalog.synths.isNotEmpty,
      seconds: 120,
    );
    await opened(rolled.name);
    expect(e.sourcePath, isEmpty);
    expect(e.edited, isTrue, reason: 'the recovery copy holds an edit');
    expect(number(_volume), volume, reason: 'the recovery copy lost the edit');
    expect(e.recovery?.template, _template);
    expect(e.recovery?.froze, isFalse);

    final last = backend.activeProcessPid!;
    await model.quit();
    await backend.shutdown();
    await waitFor('the Engine to exit', () => !_alive(last), seconds: 10);
  }, timeout: const Timeout(Duration(minutes: 10)));
}
