// The Kit editor's end-to-end flow (G31, spec-v2 §13.0, §13.1): the app with its embedded Engine (`--audio null`,
// `--no-midi`) on a copy of the CC0 card, with the CC0 Kit fixture (tests/fixtures/cc0-kit) on it.
//
//   python3 tools/check.py --only gui-e2e        builds the card folder and runs this with the other flows
//
// or by hand, from gui/, after `python3 tools/cc0_card.py --out ../build/e2e/card --extra tests/fixtures/cc0-kit`
// and an Engine build:
//
//   DELUGE_ENGINE_NO_DELUGE_MIDI=1 flutter test integration_test/kit_flow_test.dart -d macos --dart-define=DELUGE_E2E_CARD=$PWD/../build/e2e/card
//
// It opens the Kit, edits a drum after a MIDI drum (its names count every drum), removes a drum and undoes it, adds a
// copy of a drum (from the Engine's own XML, under a free name), renames it, saves the Kit under KITS/ and reopens
// the saved file. It saves into a copy of the card folder, and the state goes to a temp folder (G5).

import 'dart:io';

import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/backend/engine_backend.dart';
import 'package:deluge_engine_gui/main.dart';
import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/model/recovery_copy.dart';
import 'package:deluge_engine_gui/model/render_files.dart';
import 'package:deluge_engine_gui/model/samples.dart';
import 'package:deluge_engine_gui/model/state_store.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:deluge_engine_gui/shell/chrome.dart';
import 'package:deluge_engine_gui/shell/folder_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

/// The card folder: the pack's CC0 files and the CC0 Kit (tools/cc0_card.py).
const _card = String.fromEnvironment('DELUGE_E2E_CARD');

/// The CC0 Kit fixture: CLAP, RIDE, a MIDI drum and WOOD (tests/fixtures/cc0-kit/LICENSES.md).
const _kit = 'KITS/E52 CC0 KIT.XML';
const _kitName = 'E52 CC0 KIT';

const _savedName = 'G31 KIT';
const _saved = 'KITS/$_savedName.XML';

class _CardPicker implements FolderPicker {
  _CardPicker(this.folder);
  final String folder;
  @override
  Future<String?> pickFolder({String? prompt}) async => folder;
}

bool _alive(int pid) => Process.runSync('kill', ['-0', '$pid']).exitCode == 0;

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

  testWidgets('open a Kit, edit a drum, remove and undo, copy and rename a drum, Save as under KITS/ and reopen it',
      (tester) async {
    expect(Platform.environment['DELUGE_ENGINE_NO_DELUGE_MIDI'], '1',
        reason: 'run through tools/check.py, or set DELUGE_ENGINE_NO_DELUGE_MIDI=1');
    expect(_card, isNotEmpty, reason: 'pass --dart-define=DELUGE_E2E_CARD=FOLDER (tools/check.py --only gui-e2e does)');
    expect(File(p.join(_card, _kit)).existsSync(), isTrue,
        reason: 'no $_kit on the card: make it with tools/cc0_card.py --extra tests/fixtures/cc0-kit');

    final work = Directory.systemTemp.createTempSync('deluge-e2e-kit-');
    final card = Directory(p.join(work.path, 'card'))..createSync();
    _copyTree(Directory(_card), card);

    final backend = EngineBackend(
      audioBackend: 'null', // never a real output (AGENTS.md)
      extraArgs: ['--card-cache', p.join(work.path, 'cards'), '--no-midi'],
    );
    final pids = <int>{};
    var lastReply = 0;
    var kitReplies = 0;
    final eventsSub = backend.events.listen((m) {
      if (m.whichKind() == pb.FromEngine_Kind.soundChanged) {
        final seq = m.soundChanged.seq.toInt();
        if (seq > lastReply) lastReply = seq;
      } else if (m.whichKind() == pb.FromEngine_Kind.kitChanged) {
        kitReplies++;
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

    final store = FileStateStore(p.join(work.path, 'state.json'));
    await store.save(const AppDocumentState(autoRender: false));
    final model = AppModel(
      backend: backend,
      store: store,
      renderFiles: FileRenderFiles(p.join(work.path, 'renders')),
      recoveryFiles: FileRecoveryFiles(p.join(work.path, 'editor')),
    );
    final e = model.editor;

    Future<void> waitFor(String what, bool Function() done, {int seconds = 60}) async {
      final end = DateTime.now().add(Duration(seconds: seconds));
      while (!done()) {
        if (DateTime.now().isAfter(end)) {
          fail('timed out after $seconds s waiting for $what. Status: "${model.statusMessage}", '
              'last error: "${model.lastError}", editor: open ${e.isOpen}, kit ${e.isKit}, '
              'drums ${[for (var i = 0; i < e.drums.length; i++) e.drumName(i)]}, sent seq ${e.editSeq}, '
              'replied $lastReply, kit replies $kitReplies. Engine log: ${backend.stderrTail.join(' | ')}');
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

    Future<void> replied(String what) =>
        waitFor('the Engine to apply $what', () => lastReply >= e.editSeq, seconds: 15);

    /// Taps [action] and waits for the list change's KitChanged.
    Future<void> listChange(String what, Finder action) async {
      final before = kitReplies;
      await tap(action);
      await waitFor(what, () => kitReplies > before && !e.kitPending, seconds: 30);
    }

    List<String> names() => [for (var i = 0; i < e.drums.length; i++) e.drumName(i)];

    await binding.setSurfaceSize(const Size(1024, 640));
    addTearDown(() => binding.setSurfaceSize(null));
    await tester.pumpWidget(DelugeEngineApp(model: model, ownsModel: true, folderPicker: _CardPicker(card.path)));
    await waitFor('the Engine', () => model.backendStatus == BackendStatus.running, seconds: 30);
    pids.add(backend.activeProcessPid!);
    expect(model.hasCapability(Capabilities.kits), isTrue);

    await waitFor('the first-launch screen', () => byKey('first-launch-choose').evaluate().isNotEmpty);
    await tap(byKey('first-launch-choose'));
    await waitFor('the card', () => model.cardState == CardState.ready && model.catalog.kits.isNotEmpty, seconds: 120);
    expect(model.catalog.kits.map((k) => k.path), contains(_kit));

    await tap(find.descendant(of: find.byType(TopBar), matching: find.text('Editor')));
    await e.open(path: _kit);
    await waitFor('the Kit open', () => e.isOpen && !e.opening && e.name == _kitName, seconds: 30);
    expect(e.isKit, isTrue);
    expect(names(), ['CLAP', 'RIDE', 'MIDI', 'WOOD']);
    expect(e.drums[2].kind, 'midi');
    expect(byKey('drum-column'), findsOneWidget);

    // The MIDI drum isn't edited.
    await tap(byKey('drum-2'));
    expect(byKey('drum-output-panel'), findsOneWidget);
    // Its output, read from the Engine's XML of the Kit (its file stores channel 9, 0-based).
    await waitFor('the MIDI drum\'s output', () => e.drumOutput(2) == 'MIDI ch 10 · note 56');
    expect(find.text('MIDI ch 10 · note 56'), findsWidgets);

    // Edit WOOD, after the MIDI drum: its Settings are soundSources.3.
    await tap(byKey('drum-3'));
    e.selectModule('Filters');
    await tester.pump(const Duration(milliseconds: 300));
    final lpfOff = find.descendant(of: byKey('setting-lpfMode'), matching: find.text('Off'));
    await tap(lpfOff);
    await replied('WOOD\'s LPF off');
    expect(e.value('lpfMode')!.text, 'Off');
    expect(e.edited, isTrue);

    // Remove CLAP, then undo: it comes back first.
    await tap(byKey('drum-0'));
    await listChange('CLAP removed', byKey('drum-remove'));
    expect(names(), ['RIDE', 'MIDI', 'WOOD']);
    await listChange('CLAP back', byKey('editor-undo'));
    expect(names(), ['CLAP', 'RIDE', 'MIDI', 'WOOD']);

    // A copy of RIDE, from the Engine's own XML, under a free name.
    await tap(byKey('drum-1'));
    await tap(byKey('drum-add'));
    await listChange('a copy of RIDE', byKey('drum-add-copy'));
    expect(names(), ['CLAP', 'RIDE', 'RIDE 2', 'MIDI', 'WOOD']);
    expect(e.drum, 2);
    expect(e.drums[2].samplePath, e.drums[1].samplePath);
    // The MIDI drum moved down a note; its output follows it.
    await waitFor('the MIDI drum\'s output after the copy', () => e.drumOutput(3) == 'MIDI ch 10 · note 56');

    // Rename the copy.
    await e.renameDrum('RIDE B');
    await replied('the rename');
    expect(e.drumName(2), 'RIDE B');

    // Save as under KITS/.
    await tap(byKey('editor-save-as'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('KITS/'), findsOneWidget);
    final nameField = find.descendant(of: byKey('save-as-name'), matching: find.byType(EditableText));
    await tester.enterText(nameField, _savedName);
    await tester.pump(const Duration(milliseconds: 300));
    await tap(byKey('save-as-ok'));
    await waitFor('the Kit saved', () => e.sourcePath == _saved && !e.edited, seconds: 30);
    expect(File(p.join(card.path, _saved)).existsSync(), isTrue);

    // Reopen the saved file: the edits are in it.
    await e.close();
    await waitFor('the Kit closed', () => !e.isOpen, seconds: 10);
    await e.open(path: _saved);
    await waitFor('the saved Kit open', () => e.isOpen && !e.opening && e.name == _savedName, seconds: 30);
    expect(names(), ['CLAP', 'RIDE', 'RIDE B', 'MIDI', 'WOOD']);
    e.selectDrum(4);
    await tester.pump(const Duration(milliseconds: 300));
    expect(e.value('lpfMode')!.text, 'Off');

    // Samples (G32, spec-v2 §13.2): CLAP's file on its waveform, the browser on its folder, another clap assigned
    // and undone, a marker placed by a tap, then New Kit from a sample.
    const clap1 = 'SAMPLES/DRUMS/Clap/GEN Clap 1.wav';
    const clap2 = 'SAMPLES/DRUMS/Clap/GEN Clap 2.wav';
    expect(model.hasCapability(Capabilities.samples), isTrue);
    e.selectDrum(0);
    e.selectModule('Oscillator 1');
    await tester.pump(const Duration(milliseconds: 300));
    expect(e.value('osc1.fileName')!.text, clap1);
    await waitFor('CLAP\'s waveform', () => e.samples.waveform(clap1) != null, seconds: 15);
    final frames = e.samples.waveform(clap1)!.frames.toInt();
    expect(e.value('osc1.zone.endSamplePos')!.number.toInt(), frames);
    // The panel sits below the pane's fold at 1024 × 640: find it offstage too (G29).
    Finder offstage(String k) => find.byKey(ValueKey(k), skipOffstage: false);
    await tap(offstage('sample-browse-1'));
    await waitFor('the Clap folder', () => byKey('browser-file-GEN Clap 2.wav').evaluate().isNotEmpty, seconds: 15);
    await tap(byKey('browser-file-GEN Clap 2.wav'));
    await waitFor('GEN Clap 2\'s waveform', () => e.samples.waveform(clap2) != null, seconds: 15);
    await tap(byKey('browser-use'));
    await replied('GEN Clap 2 assigned');
    expect(e.value('osc1.fileName')!.text, clap2);
    expect(e.drumName(0), 'GEN Clap 2');
    await tap(byKey('editor-undo'));
    await replied('the assignment undone');
    expect(e.value('osc1.fileName')!.text, clap1);
    expect(e.drumName(0), 'CLAP');
    expect(e.value('osc1.zone.endSamplePos')!.number.toInt(), frames);
    final wave = offstage('sample-wave-1');
    await tester.ensureVisible(wave);
    await tester.pump(const Duration(milliseconds: 300));
    final box = tester.getRect(wave);
    await tester.tapAt(Offset(box.left + box.width / 4, box.center.dy));
    await tester.pump(const Duration(milliseconds: 300));
    await replied('the start marker');
    expect(e.value('osc1.zone.startSamplePos')!.number.toInt(), closeTo(frames / 4, frames / 50));

    e.samples.openBrowser(mode: BrowserMode.newKit, folder: 'SAMPLES/DRUMS/Clap');
    e.samples.highlight(clap2);
    await e.samples.makeKit();
    await waitFor('the new Kit', () => e.isOpen && !e.opening && e.name == 'GEN Clap 2 Kit', seconds: 30);
    expect(e.isKit, isTrue);
    expect(e.sourcePath, '');
    expect(names(), ['GEN Clap 2']);
    expect(e.value('osc1.fileName')!.text, clap2);
    expect(offstage('sample-panel-1'), findsOneWidget);
    expect(model.lastError, isNull);

    // The slicer (G35, spec-v2 §13.6): Slice… on the one-drum Kit, a slice heard (Audition with a range), 4 equal
    // slices, then undo (set_drums of the one drum) and redo (set_drums of the slices, never a fresh slice).
    await waitFor('GEN Clap 2\'s waveform', () => e.samples.waveform(clap2) != null, seconds: 15);
    await tap(offstage('sample-slice-1'));
    expect(byKey('slice-view'), findsOneWidget);
    e.slicer.setCount(4);
    await tester.pump(const Duration(milliseconds: 300));
    // At 1024 × 640 the view's lazy list hasn't built the hear bar: play through the model (the widget tests tap).
    e.slicer.audition(1);
    await tester.pump(const Duration(milliseconds: 500));
    expect(model.lastError, isNull);
    await listChange('4 slices', byKey('slice-go'));
    expect(names(), ['GEN Clap 2', '2', '3', '4']);
    expect(byKey('slice-view'), findsNothing);
    e.selectDrum(3);
    await tester.pump(const Duration(milliseconds: 300));
    final clapFrames = e.samples.waveform(clap2)!.frames.toInt();
    expect(e.value('osc1.zone.endSamplePos')!.number.toInt(), clapFrames);
    expect(e.value('osc1.zone.startSamplePos')!.number.toInt(), clapFrames * 3 ~/ 4);
    final sliced = await e.currentXml();
    expect(sliced, isNotNull);
    await listChange('the slice undone', byKey('editor-undo'));
    expect(names(), ['GEN Clap 2']);
    await listChange('the slice redone', byKey('editor-redo'));
    expect(names(), ['GEN Clap 2', '2', '3', '4']);
    // Byte for byte: a fresh slice would draw new arpeggiator patterns.
    expect(await e.currentXml(), sliced);
    expect(model.lastError, isNull);
  });
}
