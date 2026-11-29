import 'package:deluge_engine_gui/backend/fake_backend.dart';
import 'package:deluge_engine_gui/compare/compare.dart';
import 'package:deluge_engine_gui/main.dart';
import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/model/render_files.dart';
import 'package:deluge_engine_gui/model/state_store.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:deluge_engine_gui/shell/folder_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// The Piece screen's test harness, shared by the Compare and Timeline
/// tests: the app on a [FakeBackend], a card that is ready, Acid techno.
class PieceEnv {
  PieceEnv(this.tester, this.backend, this.model);
  final WidgetTester tester;
  final FakeBackend backend;
  final AppModel model;

  Iterable<pb.ToEngine> sent(pb.ToEngine_Kind kind) =>
      backend.sentMessages.where((m) => m.whichKind() == kind);

  Future<void> settle() async {
    for (var i = 0; i < 6; i++) {
      await tester.pump();
    }
  }

  Future<void> tap(Finder f) async {
    await tester.tap(f);
    await settle();
  }

  /// Taps [f] and waits for a popup menu to open or close.
  Future<void> tapMenu(Finder f) async {
    await tap(f);
    await tester.pump(const Duration(milliseconds: 400));
    await settle();
  }
}

class StubSavePicker implements SaveFilePicker {
  StubSavePicker(this.path);
  final String path;
  @override
  Future<String?> pickSavePath({String? prompt, String? defaultName}) async =>
      path;
}

Future<PieceEnv> pumpPiece(
  WidgetTester tester, {
  Size size = const Size(1440, 900),
  List<String>? capabilities,
  Duration stepDelay = Duration.zero,
  bool autoRender = true,
  bool writeFiles = false,
  RenderFiles? files,
  SaveFilePicker? savePicker,
  int? voiceThreshold,
  List<int> peakVoices = const [],
  MemoryStateStore? store,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final backend = FakeBackend(
    stepDelay: stepDelay,
    cardBuildSteps: 1,
    capabilities: capabilities,
    writeRenderFiles: writeFiles,
  )..nextPeakVoices.addAll(peakVoices);
  final model = AppModel(
    backend: backend,
    store:
        store ??
        MemoryStateStore(
          initial: AppDocumentState(
            cardFolder: '~/Music/Deluge card',
            genreId: 'techno-acid',
            autoRender: autoRender,
            voiceWarningThreshold: voiceThreshold,
          ),
        ),
    renderFiles: files,
  );
  await tester.pumpWidget(
    DelugeEngineApp(
      model: model,
      ownsModel: true,
      savePicker: savePicker ?? StubSavePicker('/dev/null'),
    ),
  );
  final env = PieceEnv(tester, backend, model);
  for (var i = 0; i < 10 && model.cardState != CardState.ready; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
  await env.settle();
  expect(find.byType(PieceScreen), findsOneWidget);
  return env;
}

Finder byKey(String k) => find.byKey(ValueKey(k));

/// Renders A by tapping Render B, then waits out the audition timer.
Future<void> renderA(PieceEnv env) async {
  await env.tap(byKey('piece-render'));
  await env.tester.pump(const Duration(milliseconds: 700));
  await env.settle();
  expect(env.model.slotAId, isNotNull);
}
