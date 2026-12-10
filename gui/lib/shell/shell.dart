import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/compare/compare.dart';
import 'package:deluge_engine_gui/editor/editor.dart';
import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/setup/setup.dart';
import 'package:deluge_engine_gui/shell/chrome.dart';
import 'package:deluge_engine_gui/shell/first_launch.dart';
import 'package:deluge_engine_gui/shell/folder_picker.dart';
import 'package:deluge_engine_gui/shell/settings_screen.dart';
import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

typedef ScreenBuilder = Widget Function(BuildContext context, AppModel model);

/// Root application shell: top bar, active screen (first launch, Piece,
/// Setup or Editor), freeze/restart veil, bottom status bar, and `{}` debug drawer
/// (spec §8).
///
/// The Setup screen is [SetupScreen] unless [setupBuilder] replaces it, and
/// the Piece screen [PieceScreen] unless [pieceBuilder] does.
class Shell extends StatefulWidget {
  const Shell({
    super.key,
    required this.model,
    this.folderPicker = const PlatformFolderPicker(),
    this.savePicker = const PlatformSaveFilePicker(),
    this.pieceBuilder,
    this.setupBuilder,
  });

  final AppModel model;
  final FolderPicker folderPicker;
  final SaveFilePicker savePicker;
  final ScreenBuilder? pieceBuilder;
  final ScreenBuilder? setupBuilder;

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  bool _showState = false;
  bool _showSettings = false;

  Future<void> _pickCardFolder() async {
    final chosen = await widget.folderPicker.pickFolder(
      prompt: 'Choose a Deluge card folder',
    );
    if (chosen != null && chosen.isNotEmpty) {
      await widget.model.setCardFolder(chosen);
    }
  }

  Widget _buildBody(BuildContext context) {
    final model = widget.model;
    final status = model.backendStatus;

    if (status == BackendStatus.versionMismatch) {
      return VersionMismatchScreen(
        message: model.versionMismatchMessage ??
            'Engine protocol version does not match this GUI.',
      );
    }

    if (status == BackendStatus.error) {
      return EngineErrorScreen(
        message: model.lastError ?? 'Failed to start the Engine process.',
        onRetry: model.restartBackend,
      );
    }

    if (model.cardState != CardState.ready) {
      return FirstLaunchCardScreen(
        model: model,
        onPickFolder: _pickCardFolder,
      );
    }

    if (_showSettings) {
      return SettingsScreen(
        model: model,
        onClose: () => setState(() => _showSettings = false),
      );
    }

    if (model.mode == AppMode.editor) {
      return EditorScreen(model: model);
    }

    if (model.mode == AppMode.setup) {
      return widget.setupBuilder?.call(context, model) ??
          SetupScreen(model: model);
    }

    return widget.pieceBuilder?.call(context, model) ??
        PieceScreen(model: model, savePicker: widget.savePicker);
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final model = widget.model;
    final showMode = model.cardState == CardState.ready &&
        model.backendStatus != BackendStatus.versionMismatch &&
        model.backendStatus != BackendStatus.error;

    return Stack(
      children: [
        Positioned.fill(
          child: Material(
            color: t.bg0,
            child: Column(
              children: [
                TopBar(
                  model: model,
                  showState: _showState,
                  onToggleState: () => setState(() => _showState = !_showState),
                  onPickCardFolder: _pickCardFolder,
                  showModeSwitch: showMode,
                  showSettings: _showSettings,
                  onToggleSettings: showMode
                      ? () => setState(() => _showSettings = !_showSettings)
                      : null,
                  onModeChanged: (_) => setState(() => _showSettings = false),
                ),
                Expanded(
                  child: RestartVeil(
                    model: model,
                    child: _buildBody(context),
                  ),
                ),
                StatusBar(model: model),
              ],
            ),
          ),
        ),
        if (_showState)
          Positioned(
            right: 12,
            top: t.top + 8,
            bottom: 40,
            width: 340,
            child: StateInspectorPanel(model: model),
          ),
      ],
    );
  }
}
