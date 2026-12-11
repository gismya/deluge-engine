import 'package:deluge_engine_gui/backend/fake_backend.dart';
import 'package:deluge_engine_gui/main.dart';
import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/model/state_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'editor_helper.dart';

/// The sound the send tests open.
const nightBass2 = 'SYNTHS/Night Bass 2.XML';

/// The app on the Editor screen with a fake Deluge on [delugePorts], and
/// [delugePort] as the port saved in `state.json`.
Future<EditorEnv> pumpSend(
  WidgetTester tester, {
  Size size = const Size(1440, 900),
  List<String> delugePorts = const ['Deluge Port 1'],
  String delugePort = '',
  List<String> capabilities = editorScreenCapabilities,
  String? open = nightBass2,
  DateTime Function()? now,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final backend = FakeBackend(
    capabilities: capabilities,
    stepDelay: Duration.zero,
    restartDelay: Duration.zero,
    delugePorts: delugePorts,
  );
  final model = AppModel(
    backend: backend,
    store: MemoryStateStore(
      initial: AppDocumentState(
        cardFolder: '~/Music/Deluge card',
        setupBindings: editorTestBindings,
        audioOutput: 'External Headphones',
        midiInputs: const ['KeyStep 37'],
        delugePort: delugePort,
      ),
    ),
    now: now,
  )..setMode(AppMode.editor);
  await tester.pumpWidget(DelugeEngineApp(model: model, ownsModel: true));
  final env = EditorEnv(tester, backend, model);
  await env.settle();
  if (open != null) await env.open(open);
  return env;
}
