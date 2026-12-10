import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/backend/fake_backend.dart';
import 'package:deluge_engine_gui/main.dart';
import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/model/own_files.dart';
import 'package:deluge_engine_gui/model/state_store.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Every v2 capability the Editor screen shows (spec-v2 §10.1).
const editorScreenCapabilities = [
  Capabilities.setups,
  Capabilities.audition,
  Capabilities.pieces,
  Capabilities.render,
  Capabilities.editor,
  Capabilities.save,
  Capabilities.sendToDeluge,
  Capabilities.roll,
  Capabilities.tryInPiece,
];

/// The Setup golden's bindings: the editor plays on Auto, channel 16.
const editorTestBindings = {
  1: 'SYNTHS/165 Acid Arp.XML',
  2: 'SYNTHS/148 Warm 5th Pad.XML',
  10: 'KITS/003 TR-909.XML',
};

/// The card folder of [pumpEditor]'s app.
const editorTestCard = '~/Music/Deluge card';

/// The app on the Editor screen with a [FakeBackend] (spec-v2 §11.12).
class EditorEnv {
  EditorEnv(this.tester, this.backend, this.model);

  final WidgetTester tester;
  final FakeBackend backend;
  final AppModel model;

  /// Every `ToEngine` of [kind] sent so far.
  List<pb.ToEngine> sent(pb.ToEngine_Kind kind) => [
    for (final m in backend.sentMessages)
      if (m.whichKind() == kind) m,
  ];

  Future<void> settle() async {
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }
  }

  Future<void> tap(Finder f) async {
    await tester.tap(f);
    await settle();
  }

  /// Opens [path] straight through the model, as the picker would.
  Future<void> open(String path) async {
    await model.editor.open(path: path);
    await settle();
  }
}

/// Pumps the app at [size] on the Editor screen.
Future<EditorEnv> pumpEditor(
  WidgetTester tester, {
  Size size = const Size(1440, 900),
  List<String> capabilities = editorScreenCapabilities,
  Map<int, String> bindings = editorTestBindings,
  String? open,
  List<String> ownFiles = const [],
  AppMode mode = AppMode.editor,
  DateTime Function()? now,
  pb.Genres? genres,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final backend = FakeBackend(
    capabilities: capabilities,
    stepDelay: Duration.zero,
    restartDelay: Duration.zero,
    genres: genres,
  );
  final model = AppModel(
    backend: backend,
    store: MemoryStateStore(
      initial: AppDocumentState(
        cardFolder: editorTestCard,
        setupBindings: bindings,
        midiInputs: const ['KeyStep 37'],
        ownFiles: OwnFiles.fromJson({editorTestCard: ownFiles}),
      ),
    ),
    now: now,
  )..setMode(mode);
  await tester.pumpWidget(DelugeEngineApp(model: model, ownsModel: true));
  final env = EditorEnv(tester, backend, model);
  await env.settle();
  if (open != null) await env.open(open);
  return env;
}
