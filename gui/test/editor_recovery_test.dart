import 'dart:convert';
import 'dart:io';

import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/backend/fake_backend.dart';
import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/model/editor_model.dart';
import 'package:deluge_engine_gui/model/recovery_copy.dart';
import 'package:deluge_engine_gui/model/state_store.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

const _capabilities = [
  Capabilities.setups,
  Capabilities.audition,
  Capabilities.pieces,
  Capabilities.render,
  Capabilities.editor,
];

const _nightBass = 'SYNTHS/Night Bass 2.XML';
const _res = 'defaultParams.lpfResonance';

/// The app with a FakeBackend, a state store and recovery files in memory,
/// and a clock the test moves.
class _Env {
  _Env({
    AppDocumentState? initial,
    MemoryRecoveryFiles? recovery,
    MemoryStateStore? store,
  }) : backend = FakeBackend(
         capabilities: _capabilities,
         stepDelay: Duration.zero,
         restartDelay: Duration.zero,
       ),
       recovery = recovery ?? MemoryRecoveryFiles(),
       store =
           store ??
           MemoryStateStore(
             initial:
                 initial ??
                 const AppDocumentState(
                   cardFolder: '/cards/test',
                   setupBindings: {1: 'SYNTHS/165 Acid Arp.XML'},
                 ),
           ) {
    model = AppModel(
      backend: backend,
      store: this.store,
      recoveryFiles: this.recovery,
      now: () => clock,
    );
  }

  final FakeBackend backend;
  final MemoryRecoveryFiles recovery;
  final MemoryStateStore store;
  late final AppModel model;
  DateTime clock = DateTime.utc(2026, 12, 10, 12);
  EditorModel get editor => model.editor;

  Future<void> start() async {
    await model.init();
    await pumpEventQueue();
  }

  Future<void> set(String name, int shown) async {
    final s = settingNamed(name)!;
    await editor.setValue(name, numberValue(storedNumber(s, shown)));
    await pumpEventQueue();
  }

  int shown(String name) =>
      shownNumber(settingNamed(name)!, editor.value(name)!.number.toInt());

  /// Freezes the Engine [after] the clock's now; the fake restarts it.
  Future<void> freeze({Duration after = const Duration(seconds: 30)}) async {
    clock = clock.add(after);
    backend.sentMessages.clear();
    await backend.simulateFreeze();
    await pumpEventQueue();
  }

  List<pb.ToEngine_Kind> get sentKinds => [
    for (final m in backend.sentMessages) m.whichKind(),
  ];

  List<pb.OpenSound> get opens => [
    for (final m in backend.sentMessages)
      if (m.hasOpenSound()) m.openSound,
  ];

  EditorRecovery? get savedRecord => store.saved?.editorRecovery;
}

/// Recovery files that never keep a write: the Engine failed before its
/// first `SoundXml`.
class _DroppingRecoveryFiles extends MemoryRecoveryFiles {
  @override
  void write(String xml) {}
}

void main() {
  group('the recovery copy (spec-v2 §11.8)', () {
    test('each SoundXml goes to the recovery file, with the name, source '
        'path and saved state in state.json', () async {
      final env = _Env();
      await env.start();
      await env.editor.open(path: _nightBass);
      await pumpEventQueue();
      expect(env.recovery.xml, isNull);
      expect(env.savedRecord!.name, 'Night Bass 2');
      expect(env.savedRecord!.sourcePath, _nightBass);
      expect(env.savedRecord!.edited, isFalse);

      await env.set(_res, 31);
      final xml = env.recovery.xml;
      expect(xml, isNotNull);
      expect(xml, contains('$_res="${storedNumber(settingNamed(_res)!, 31)}"'));
      expect(env.savedRecord!.edited, isTrue);
    });

    test('a SoundXml after the sound closed is not kept', () async {
      final env = _Env();
      await env.start();
      await env.editor.open(path: _nightBass);
      await pumpEventQueue();
      await env.editor.close();
      env.backend.emitEvent(
        pb.FromEngine(soundXml: pb.SoundXml(xml: '<sound/>')),
      );
      await pumpEventQueue();
      expect(env.recovery.xml, isNull);
    });

    test('a sound opened from XML is its own recovery copy at once', () async {
      final env = _Env();
      await env.start();
      const xml = '<?xml version="1.0"?>\n<sound mode="fm"/>\n';
      await env.editor.open(
        xml: xml,
        name: 'Bass 4120',
        template: 'bass',
        rollNumber: 4120,
      );
      await pumpEventQueue();
      expect(env.recovery.xml, xml);
      expect(env.savedRecord!.sourcePath, '');
      expect(env.savedRecord!.template, 'bass');
      expect(env.savedRecord!.rollNumber, 4120);
    });

    test('closing the sound deletes it', () async {
      final env = _Env();
      await env.start();
      await env.editor.open(path: _nightBass);
      await pumpEventQueue();
      await env.set(_res, 31);
      expect(env.recovery.xml, isNotNull);
      await env.editor.close();
      await pumpEventQueue();
      expect(env.recovery.xml, isNull);
      expect(env.savedRecord, isNull);
    });

    test('at launch, once the card is ready, the app opens it', () async {
      final store = MemoryStateStore(
        initial: const AppDocumentState(
          cardFolder: '/cards/test',
          editorRecovery: EditorRecovery(
            name: 'Night Bass 2',
            sourcePath: _nightBass,
            edited: true,
          ),
        ),
      );
      final recovery = MemoryRecoveryFiles(
        xml:
            '<sound mode="subtractive" $_res="${storedNumber(settingNamed(_res)!, 44)}"/>',
      );
      final env = _Env(store: store, recovery: recovery);
      await env.start();

      final kinds = env.sentKinds;
      expect(
        kinds.indexOf(pb.ToEngine_Kind.setCard),
        lessThan(kinds.indexOf(pb.ToEngine_Kind.openSound)),
      );
      final open = env.opens.single;
      expect(open.hasXml(), isTrue);
      expect(open.name, 'Night Bass 2');
      expect(open.sourcePath, _nightBass);
      expect(env.editor.isOpen, isTrue);
      expect(env.editor.name, 'Night Bass 2');
      expect(env.editor.sourcePath, _nightBass);
      expect(env.editor.edited, isTrue);
      expect(env.shown(_res), 44);
    });

    test(
      'an unedited sound with no SoundXml yet reopens from its file',
      () async {
        final env = _Env();
        await env.start();
        await env.editor.open(path: _nightBass);
        await pumpEventQueue();
        await env.freeze();
        final open = env.opens.single;
        expect(open.path, _nightBass);
        expect(env.editor.isOpen, isTrue);
        expect(env.editor.edited, isFalse);
      },
    );

    test('an edited sound whose first SoundXml never came reopens from its '
        'file; the status line says the edits were lost', () async {
      final env = _Env(recovery: _DroppingRecoveryFiles());
      await env.start();
      await env.editor.open(path: _nightBass);
      await pumpEventQueue();
      await env.set(_res, 31);
      expect(env.recovery.xml, isNull);
      expect(env.savedRecord!.edited, isTrue);

      await env.freeze();
      final open = env.opens.single;
      expect(open.path, _nightBass);
      expect(env.editor.isOpen, isTrue);
      expect(env.savedRecord, isNotNull);
      expect(env.model.statusMessage, contains('lost'));
    });

    test('state.json and the file keep it across a quit', () {
      final r = EditorRecovery(
        name: 'Bass 4120',
        sourcePath: '',
        edited: true,
        template: 'bass',
        rollNumber: 4120,
        froze: true,
      );
      final json = jsonDecode(
        jsonEncode(AppDocumentState(editorRecovery: r).toJson()),
      );
      final back = AppDocumentState.fromJson(json)!.editorRecovery!;
      expect(back.name, 'Bass 4120');
      expect(back.sourcePath, '');
      expect(back.edited, isTrue);
      expect(back.template, 'bass');
      expect(back.rollNumber, 4120);
      expect(back.froze, isTrue);
      expect(
        AppDocumentState.fromJson(
          jsonDecode(jsonEncode(const AppDocumentState().toJson())),
        )!.editorRecovery,
        isNull,
      );
    });

    test('FileRecoveryFiles writes, reads and deletes recovery.xml', () {
      final dir = Directory.systemTemp.createTempSync('recovery_test');
      addTearDown(() => dir.deleteSync(recursive: true));
      final files = FileRecoveryFiles(p.join(dir.path, 'editor'));
      expect(files.path, p.join(dir.path, 'editor', 'recovery.xml'));
      expect(files.read(), isNull);
      files.write('<sound/>');
      expect(File(files.path).readAsStringSync(), '<sound/>');
      expect(files.read(), '<sound/>');
      files.delete();
      expect(File(files.path).existsSync(), isFalse);
      files.delete();
    });

    test('the default folder is Application Support/deluge-engine/editor', () {
      expect(
        FileRecoveryFiles.defaultDirectory(),
        endsWith(p.join('deluge-engine', 'editor')),
      );
    });
  });

  group('after an Engine restart (spec-v2 §5.7)', () {
    test('the card, the Setup and the devices go again, then OpenSound with '
        'the recovery copy', () async {
      final env = _Env();
      await env.start();
      await env.editor.open(path: _nightBass);
      await pumpEventQueue();
      await env.set(_res, 31);
      await env.set(_res, 37);

      await env.freeze();
      final kinds = env.sentKinds;
      final card = kinds.indexOf(pb.ToEngine_Kind.setCard);
      final setup = kinds.indexOf(pb.ToEngine_Kind.setSetup);
      final devices = kinds.indexOf(pb.ToEngine_Kind.setDevices);
      final open = kinds.indexOf(pb.ToEngine_Kind.openSound);
      expect(card, greaterThanOrEqualTo(0));
      expect(setup, greaterThan(card));
      expect(devices, greaterThanOrEqualTo(0));
      expect(open, greaterThan(setup));
      expect(open, greaterThan(devices));
      expect(kinds.where((k) => k == pb.ToEngine_Kind.openSound), hasLength(1));
      expect(env.opens.single.xml, env.recovery.xml);
      expect(env.opens.single.sourcePath, _nightBass);

      expect(env.editor.isOpen, isTrue);
      expect(env.editor.edited, isTrue);
      expect(env.shown(_res), 37);
    });

    test("a restart doesn't clear the undo stack", () async {
      final env = _Env();
      await env.start();
      await env.editor.open(path: _nightBass);
      await pumpEventQueue();
      await env.set(_res, 31);
      await env.set(_res, 37);
      await env.freeze();
      expect(env.editor.canUndo, isTrue);
      await env.editor.undo();
      await pumpEventQueue();
      expect(env.shown(_res), 31);
    });

    test('with no sound open, nothing opens', () async {
      final env = _Env();
      await env.start();
      await env.freeze();
      expect(env.opens, isEmpty);
    });
  });

  group('the freeze-loop guard (spec-v2 §5.7)', () {
    test('an Engine failure within 5 s of opening the recovery copy: nothing '
        'opens next time, the file stays, the status line says so', () async {
      final env = _Env();
      await env.start();
      await env.editor.open(path: _nightBass);
      await pumpEventQueue();
      await env.set(_res, 31);
      final xml = env.recovery.xml;

      await env.freeze(); // reopens the recovery copy
      expect(env.opens, hasLength(1));
      await env.freeze(after: const Duration(seconds: 4));
      expect(env.opens, isEmpty);
      expect(env.editor.isOpen, isFalse);
      expect(env.recovery.xml, xml);
      expect(env.savedRecord!.froze, isTrue);
      expect(env.model.statusMessage, contains('recovery copy'));
      expect(env.model.statusMessage, contains(env.recovery.path));
    });

    test('nothing opens at the next launch either', () async {
      final store = MemoryStateStore(
        initial: const AppDocumentState(
          cardFolder: '/cards/test',
          editorRecovery: EditorRecovery(
            name: 'Night Bass 2',
            sourcePath: _nightBass,
            edited: true,
            froze: true,
          ),
        ),
      );
      final env = _Env(
        store: store,
        recovery: MemoryRecoveryFiles(xml: '<sound/>'),
      );
      await env.start();
      expect(env.opens, isEmpty);
      expect(env.recovery.xml, '<sound/>');
      expect(env.model.statusMessage, contains('recovery copy'));
    });

    test('a failure after 5 s reopens it again', () async {
      final env = _Env();
      await env.start();
      await env.editor.open(path: _nightBass);
      await pumpEventQueue();
      await env.set(_res, 31);
      await env.freeze();
      await env.freeze(after: const Duration(seconds: 6));
      expect(env.opens, hasLength(1));
      expect(env.editor.isOpen, isTrue);
    });

    test("a planned restart (exit 75) isn't a failure", () async {
      final env = _Env();
      await env.start();
      await env.editor.open(path: _nightBass);
      await pumpEventQueue();
      await env.set(_res, 31);
      await env.freeze();
      env.backend.sentMessages.clear();
      await env.backend.simulatePlannedRestart();
      await pumpEventQueue();
      expect(env.opens, hasLength(1));
      expect(env.savedRecord!.froze, isFalse);
    });

    test('opening another sound ends the guard', () async {
      final env = _Env();
      await env.start();
      await env.editor.open(path: _nightBass);
      await pumpEventQueue();
      await env.set(_res, 31);
      await env.freeze();
      await env.freeze(after: const Duration(seconds: 1));
      expect(env.savedRecord!.froze, isTrue);
      await env.editor.open(path: 'SYNTHS/001 Sync Bass.XML');
      await pumpEventQueue();
      expect(env.savedRecord!.froze, isFalse);
      expect(env.savedRecord!.name, '001 Sync Bass');
    });
  });
}
