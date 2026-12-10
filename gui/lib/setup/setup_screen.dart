import 'dart:async';

import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/editor/editor_screen.dart';
import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/picker/picker.dart';
import 'package:deluge_engine_gui/setup/audition_keyboard.dart';
import 'package:deluge_engine_gui/setup/device_menus.dart';
import 'package:deluge_engine_gui/setup/song_fx_menu.dart';
import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

/// The Setup screen (spec §5, §8): the 16 MIDI channels as a 4 × 4 grid of
/// pads with the audition keyboard under them, and the picker, which fills
/// the selected channel, beside them (under them below 900 dp).
class SetupScreen extends StatelessWidget {
  const SetupScreen({super.key, required this.model});

  final AppModel model;

  @override
  Widget build(BuildContext context) {
    if (!model.hasCapability('setups')) {
      final t = AppTokens.of(context);
      return Center(
        child: Text("This Backend doesn't offer Setups.", style: t.small),
      );
    }
    final channel = model.selectedChannel;
    final current = model.setupBindings[channel];
    return PickerSplit(
      mainFlex: 3,
      pickerFlex: 2,
      main: SetupPads(model: model),
      picker: SoundPicker(
        model: model,
        target: channel,
        heading: 'Channel $channel  ·  ${soundKind(current)}',
        current: current,
        onPick: (path) => unawaited(model.setBinding(channel, path)),
        // With every other channel bound, the pick binds the 16th and an
        // audition would find no channel free (spec §5).
        auditionOnPick:
            model.setupBindings.keys.where((c) => c != channel).length < 15,
        actions: [
          AppIconButton(
            Icons.backspace_outlined,
            key: const ValueKey('picker-clear'),
            tooltip: 'Clear the channel',
            onTap: current == null
                ? null
                : () => unawaited(model.setBinding(channel, null)),
          ),
        ],
      ),
    );
  }
}

const double _menuMaxWidth = 240;

/// The header width (less its padding) from which the device menus show
/// their labels.
const double _menuLabelWidth = 860;

/// The header width (less its padding) from which the Song FX control shows
/// its label. It names a song, which says less than a device does what the
/// control is for, so it keeps its label longer.
const double _fxLabelWidth = 700;

/// The header, the 4 × 4 grid of channel pads and the audition keyboard.
class SetupPads extends StatelessWidget {
  const SetupPads({super.key, required this.model});

  final AppModel model;

  String _hint(String? sound) {
    if (sound == null) return 'Pick a preset to play it';
    final inputs = model.selectedMidiInputs;
    return inputs.length == 1
        ? 'Tap a key, or play ${inputs.single}'
        : 'Tap a key, or play MIDI';
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final channel = model.selectedChannel;
    final sound = model.setupBindings[channel];
    final isKit = presetKindOf(sound) == PresetKind.kit;

    return Column(
      children: [
        Container(
          height: t.bar,
          color: t.bg1,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          // The Song FX control sits by the title: it is part of the Setup.
          // The devices the Setup plays on keep to the right. Below
          // [_menuLabelWidth] the device menus drop their labels (their icons
          // stay) and the summary goes (the pads say it), so the song's name
          // has room.
          child: LayoutBuilder(
            builder: (context, box) {
              final labels = box.maxWidth >= _menuLabelWidth;
              // In a narrow window the device menus share what the title
              // and the Song FX control leave.
              final menuMax = ((box.maxWidth - 140) / 3).clamp(
                48.0,
                _menuMaxWidth,
              );
              final songFx = ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: _menuMaxWidth),
                child: SongFxMenu(
                  key: const ValueKey('setup-fx-song'),
                  model: model,
                  showLabel: box.maxWidth >= _fxLabelWidth,
                ),
              );
              return Row(
                children: [
                  Text('Setup', style: t.title),
                  const SizedBox(width: 12),
                  if (labels) ...[
                    songFx,
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        '${model.setupBindings.length} of 16 MIDI channels play a preset',
                        key: const ValueKey('setup-summary'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.small,
                      ),
                    ),
                  ] else
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: songFx,
                      ),
                    ),
                  const SizedBox(width: 12),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: menuMax),
                    child: AudioOutputMenu(
                      key: const ValueKey('setup-audio-output'),
                      model: model,
                      showLabel: labels,
                    ),
                  ),
                  const SizedBox(width: 8),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: menuMax),
                    child: MidiInputMenu(
                      key: const ValueKey('setup-midi-input'),
                      model: model,
                      showLabel: labels,
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        const Hr(),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                for (var r = 0; r < 4; r++) ...[
                  if (r > 0) const SizedBox(height: 8),
                  Expanded(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var c = 0; c < 4; c++) ...[
                          if (c > 0) const SizedBox(width: 8),
                          Expanded(
                            child: ChannelPad(
                              key: ValueKey('setup-pad-${r * 4 + c + 1}'),
                              model: model,
                              channel: r * 4 + c + 1,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const Hr(),
        Container(
          height: 128,
          color: t.bg1,
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: 184,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SectionLabel('Audition  ·  channel $channel'),
                    const SizedBox(height: 6),
                    if (sound == null)
                      Text('Empty', style: t.title.copyWith(color: t.text3))
                    else
                      Row(
                        children: [
                          Flexible(
                            child: SoundName(
                              sound,
                              style: t.title,
                              showNumber: false,
                            ),
                          ),
                          // Edit (spec-v2 §11.2), here too: a small pad has
                          // no room for its own Edit button.
                          if (padEditable(model, channel))
                            AppIconButton(
                              Icons.tune_rounded,
                              key: const ValueKey('setup-audition-edit'),
                              tooltip: 'Edit a copy in the editor',
                              onTap: () => unawaited(
                                editSetupPad(context, model, channel),
                              ),
                            ),
                        ],
                      ),
                    const Spacer(),
                    Text(
                      _hint(sound),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.cap,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: AuditionKeyboard(
                  channel: channel,
                  // A Kit's first drum is note 36 (spec §5).
                  lowNote: isKit ? 36 : 48,
                  enabled:
                      sound != null &&
                      model.backendStatus == BackendStatus.running,
                  onNote: (ch, note, on) => unawaited(
                    model.sendKeyboardNote(channel: ch, note: note, on: on),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// One MIDI channel: its number, its preset's name and kind, MIDI activity,
/// the error from the last `SetupApplied`, and a clear button. A tap selects
/// it.
class ChannelPad extends StatelessWidget {
  const ChannelPad({super.key, required this.model, required this.channel});

  final AppModel model;
  final int channel;

  /// Pads at least this tall show the number and kind, the name, and the
  /// activity light (or the error) on a line of its own.
  static const double _fullHeight = 92;

  /// Below this the pad shows its header line only (number, activity light,
  /// error icon, tag); between this and [_fullHeight], the header and the
  /// name, with the activity light in the header.
  static const double _nameHeight = 58;

  static const double _border = 1;

  /// Pads narrower than this drop the Synth/Kit tag.
  static const double _tagWidth = 132;

  /// Pads narrower than this have no Edit button of their own; the Audition
  /// panel's Edit takes the selected channel's (spec-v2 §11.2). A full-height
  /// pad's buttons share their line with the activity light only; a shorter
  /// pad's share it with the header.
  static const double _editWidthFull = 150;
  static const double _editWidth = 180;

  Widget _content(
    AppTokens t,
    BoxConstraints box,
    bool selected,
    String? path,
    String? error,
    bool editable,
  ) {
    final full = box.maxHeight >= _fullHeight;
    final showName = box.maxHeight >= _nameHeight;
    final light = path == null || error != null
        ? null
        : ActivityLight(
            key: ValueKey('setup-pad-activity-$channel'),
            lastActivity: model.channelActivity[channel],
          );
    final header = Row(
      children: [
        Text(
          channel.toString().padLeft(2, '0'),
          style: t.num.copyWith(
            fontWeight: FontWeight.w600,
            color: selected ? t.accent : (path == null ? t.text3 : t.text2),
          ),
        ),
        if (!full && light != null) ...[const SizedBox(width: 8), light],
        // The error and the tag keep to the right, and the tag shrinks first.
        Expanded(
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (error != null) ...[
                Icon(Icons.error_outline, size: 18, color: t.err),
                const SizedBox(width: 6),
              ],
              if (path != null && box.maxWidth >= _tagWidth)
                Flexible(child: Tag(soundKind(path))),
            ],
          ),
        ),
      ],
    );
    final name = path == null
        ? Text(
            selected ? 'Pick a preset' : 'Empty',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.body.copyWith(color: t.text3),
          )
        : Text(
            splitSoundName(path).$2,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.title.copyWith(fontWeight: FontWeight.w500),
          );
    // The clear button (and Edit) sit in the bottom right corner.
    // With Edit, its button sits left of the clear button.
    final clearRoom = EdgeInsets.only(
      right: path == null ? 0 : (editable ? 78 : 34),
    );
    if (!showName) {
      // Just the header line, centred: it fits down to the tag's height.
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10).add(clearRoom),
        child: Align(alignment: Alignment.centerLeft, child: header),
      );
    }
    if (!full) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            header,
            const Spacer(),
            Padding(padding: clearRoom, child: name),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          header,
          const Spacer(),
          name,
          const Spacer(),
          // The error takes the activity light's place: a preset that failed
          // to load plays nothing.
          Padding(
            padding: clearRoom,
            child: SizedBox(
              height: 16,
              child: error != null
                  ? Text(
                      error,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.cap.copyWith(color: t.err),
                    )
                  : light == null
                  ? null
                  : Align(alignment: Alignment.centerLeft, child: light),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final selected = model.selectedChannel == channel;
    final path = model.setupBindings[channel];
    final error = model.channelErrors[channel];
    Widget pad(BoxConstraints content) {
      // Edit beside the clear button when the header keeps its room.
      final editable =
          padEditable(model, channel) &&
          content.maxWidth >=
              (content.maxHeight >= _fullHeight ? _editWidthFull : _editWidth);
      return HoverBox(
        onTap: () => model.selectChannel(channel),
        builder: (_, hovered) => Container(
          decoration: BoxDecoration(
            color: selected
                ? t.accentSoft
                : path == null
                ? (hovered ? t.bg1 : Colors.transparent)
                : (hovered ? t.bg2 : t.bg1),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: error != null ? t.err : (selected ? t.accent : t.line),
              width: _border,
            ),
          ),
          child: Stack(
            children: [
              Positioned.fill(
                child: _content(t, content, selected, path, error, editable),
              ),
              if (path != null)
                Positioned(
                  right: 2,
                  bottom: 2,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (editable)
                        AppIconButton(
                          Icons.tune_rounded,
                          key: ValueKey('setup-pad-edit-$channel'),
                          tooltip: 'Edit a copy in the editor',
                          onTap: () =>
                              unawaited(editSetupPad(context, model, channel)),
                        ),
                      AppIconButton(
                        Icons.backspace_outlined,
                        key: ValueKey('setup-pad-clear-$channel'),
                        tooltip: 'Clear channel $channel',
                        onTap: () => unawaited(model.setBinding(channel, null)),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, box) {
        // The content sits inside the pad's border.
        final content = box.deflate(const EdgeInsets.all(_border));
        // A pad too short for its name names its preset in the tooltip.
        final message = [
          if (path != null && content.maxHeight < _nameHeight)
            splitSoundName(path).$2,
          ?error,
        ].join('\n');
        return message.isEmpty
            ? pad(content)
            : Tooltip(message: message, child: pad(content));
      },
    );
  }
}

/// A meter that lights up when [lastActivity] changes, then fades.
class ActivityLight extends StatefulWidget {
  const ActivityLight({super.key, required this.lastActivity});

  final DateTime? lastActivity;

  static const Duration fade = Duration(milliseconds: 400);

  @override
  State<ActivityLight> createState() => _ActivityLightState();
}

class _ActivityLightState extends State<ActivityLight>
    with SingleTickerProviderStateMixin {
  // Starts faded out: 1 is dark.
  late final _fade = AnimationController(
    vsync: this,
    duration: ActivityLight.fade,
    value: 1,
  );

  @override
  void didUpdateWidget(ActivityLight old) {
    super.didUpdateWidget(old);
    if (widget.lastActivity != null &&
        widget.lastActivity != old.lastActivity) {
      _fade.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _fade,
    builder: (_, _) => Meter(
      // Six of eight segments: the top two are the warning colour.
      value: ((1 - _fade.value) * 6).ceil(),
      max: 8,
      segments: 8,
      height: 10,
    ),
  );
}

/// Whether channel [channel]'s preset can be opened in the editor with Edit
/// (spec-v2 §11.2): a Synth, with the editor. Kits come with §13.
bool padEditable(AppModel model, int channel) {
  final path = model.setupBindings[channel];
  return path != null &&
      soundKind(path) == 'Synth' &&
      model.hasCapability(Capabilities.editor);
}
