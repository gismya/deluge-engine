import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/backend/engine_backend.dart';
import 'package:deluge_engine_gui/backend/fake_backend.dart';
import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/model/recovery_copy.dart';
import 'package:deluge_engine_gui/model/render_files.dart';
import 'package:deluge_engine_gui/model/state_store.dart';
import 'package:deluge_engine_gui/shell/folder_picker.dart';
import 'package:deluge_engine_gui/shell/shell.dart';
import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

void main(List<String> args) {
  WidgetsFlutterBinding.ensureInitialized();

  final useFake = args.contains('--fake') ||
      Platform.environment['DELUGE_GUI_FAKE'] == '1';
  final audioIndex = args.indexOf('--audio');
  final audio = (audioIndex >= 0 && audioIndex + 1 < args.length)
      ? args[audioIndex + 1]
      : 'default';

  final backend = useFake
      ? FakeBackend(
          // The fake app offers the editor, so the GUI can be tried
          // without the Engine (spec-v2 §11.12).
          capabilities: const [
            Capabilities.setups,
            Capabilities.audition,
            Capabilities.pieces,
            Capabilities.render,
            Capabilities.editor,
            Capabilities.save,
            Capabilities.sendToDeluge,
            Capabilities.roll,
            Capabilities.tryInPiece,
            Capabilities.tryUnsaved,
          ],
          heartbeatInterval: const Duration(milliseconds: 250),
          writeRenderFiles: true,
        )
      : EngineBackend(
          audioBackend: audio,
          trace: args.contains('--trace'),
        );
  final store = useFake ? MemoryStateStore() : FileStateStore();
  // The fake app keeps its Renders apart from the real ones: it deletes
  // every Render it doesn't keep on quit, and knows only its own.
  final renderFiles = FileRenderFiles(
    useFake ? FileRenderFiles.defaultDirectory(name: 'renders-fake') : null,
  );
  // The Editor sound's recovery copy (spec-v2 §11.8); the fake app keeps
  // its own in memory, as it does its state.
  final recoveryFiles = useFake ? MemoryRecoveryFiles() : FileRecoveryFiles();
  final model = AppModel(
    backend: backend,
    store: store,
    renderFiles: renderFiles,
    recoveryFiles: recoveryFiles,
  );

  runApp(DelugeEngineApp(model: model, ownsModel: true));
}

/// Top-level Flutter application widget for Deluge Engine.
class DelugeEngineApp extends StatefulWidget {
  const DelugeEngineApp({
    super.key,
    required this.model,
    this.ownsModel = false,
    this.folderPicker = const PlatformFolderPicker(),
    this.savePicker = const PlatformSaveFilePicker(),
    this.pieceBuilder,
    this.setupBuilder,
  });

  final AppModel model;
  final bool ownsModel;
  final FolderPicker folderPicker;
  final SaveFilePicker savePicker;
  final ScreenBuilder? pieceBuilder;
  final ScreenBuilder? setupBuilder;

  @override
  State<DelugeEngineApp> createState() => _DelugeEngineAppState();
}

class _DelugeEngineAppState extends State<DelugeEngineApp> {
  AppLifecycleListener? _lifecycleListener;

  @override
  void initState() {
    super.initState();
    unawaited(widget.model.init());
    _lifecycleListener = AppLifecycleListener(
      // The window became active: the Catalog picks up files agents and the
      // Finder added (spec-v2 §6.3), at most once every 10 s.
      onResume: () => unawaited(widget.model.windowBecameActive()),
      onExitRequested: () async {
        // Renders that aren't kept go on quit (spec §6.5).
        await widget.model.quit();
        await widget.model.backend.shutdown();
        return AppExitResponse.exit;
      },
    );
  }

  @override
  void dispose() {
    _lifecycleListener?.dispose();
    if (widget.ownsModel) {
      widget.model.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'Deluge Engine',
        theme: buildAppTheme(),
        home: ListenableBuilder(
          listenable: widget.model,
          builder: (context, _) => Shell(
            model: widget.model,
            folderPicker: widget.folderPicker,
            savePicker: widget.savePicker,
            pieceBuilder: widget.pieceBuilder,
            setupBuilder: widget.setupBuilder,
          ),
        ),
      );
}
