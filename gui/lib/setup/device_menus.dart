import 'dart:async';

import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

/// Menu items for a device choice: [none] first (the empty string), then
/// every device on offer, then a chosen device that is no longer there,
/// marked so it can be seen and changed.
Map<String, String> _deviceItems({
  required String none,
  required List<String> offered,
  required String chosen,
}) => {
  '': none,
  for (final d in offered) d: d,
  if (chosen.isNotEmpty && !offered.contains(chosen))
    chosen: '$chosen (not connected)',
};

/// The MIDI input the Setup listens to: every input, or one (spec §7.4).
class MidiInputMenu extends StatelessWidget {
  const MidiInputMenu({super.key, required this.model, this.showLabel = true});
  final AppModel model;

  /// Whether "MIDI in" precedes the choice. The icon says it too.
  final bool showLabel;

  @override
  Widget build(BuildContext context) {
    final chosen = model.selectedMidiInputs.join(', ');
    return AppMenu<String>(
      value: chosen,
      items: _deviceItems(
        none: 'Every input',
        offered: model.midiInputs,
        chosen: chosen,
      ),
      onChanged: (v) {
        if (v == chosen) return;
        unawaited(model.setDevices(midiInputs: v.isEmpty ? const [] : [v]));
      },
      label: showLabel ? 'MIDI in' : null,
      icon: Icons.settings_input_svideo_rounded,
    );
  }
}

/// The audio output the Engine plays through (spec §7.4).
class AudioOutputMenu extends StatelessWidget {
  const AudioOutputMenu({super.key, required this.model, this.showLabel = true});
  final AppModel model;

  /// Whether "Out" precedes the choice. The icon says it too.
  final bool showLabel;

  @override
  Widget build(BuildContext context) {
    final chosen = model.selectedAudioOutput;
    return AppMenu<String>(
      value: chosen,
      items: _deviceItems(
        none: 'System default',
        offered: model.audioOutputs,
        chosen: chosen,
      ),
      onChanged: (v) {
        if (v == chosen) return;
        unawaited(model.setDevices(audioOutput: v));
      },
      label: showLabel ? 'Out' : null,
      icon: Icons.volume_up_outlined,
    );
  }
}
