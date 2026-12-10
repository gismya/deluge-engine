import 'dart:async';

import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// The app's settings (spec §8), opened from the top bar: the voice
/// threshold and, when the Backend can send to a Deluge, the Deluge port
/// (spec-v2 §11.11). Both are saved in `state.json`.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, required this.model, required this.onClose});

  final AppModel model;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return ColoredBox(
      color: t.bg0,
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: Text('Settings', style: t.display)),
                    AppButton(
                      'Done',
                      key: const ValueKey('settings-close'),
                      kind: BtnKind.primary,
                      onTap: onClose,
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                const SectionLabel('Renders'),
                const SizedBox(height: 8),
                _VoiceThreshold(model: model),
                if (model.hasCapability(Capabilities.sendToDeluge)) ...[
                  const SizedBox(height: 24),
                  const SectionLabel('Deluge'),
                  const SizedBox(height: 8),
                  _DelugePort(model: model),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The voice threshold: a field, − and + to step it without a keyboard,
/// and Clear. It has no default; + or − on an unset one starts at
/// [_start].
class _VoiceThreshold extends StatefulWidget {
  const _VoiceThreshold({required this.model});

  final AppModel model;

  @override
  State<_VoiceThreshold> createState() => _VoiceThresholdState();
}

class _VoiceThresholdState extends State<_VoiceThreshold> {
  static const _start = 16;
  static const _max = 999;

  late final _controller = TextEditingController(text: _shown);
  final _focus = FocusNode();

  AppModel get model => widget.model;
  String get _shown => model.voiceWarningThreshold?.toString() ?? '';

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) _commit();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Takes the field's number. Empty clears the threshold; anything under 1
  /// puts the old value back.
  void _commit() {
    final text = _controller.text.trim();
    final n = int.tryParse(text);
    if (text.isEmpty) {
      model.setVoiceWarningThreshold(null);
    } else if (n != null && n >= 1) {
      model.setVoiceWarningThreshold(n);
    }
    _sync();
  }

  void _step(int by) {
    final now = model.voiceWarningThreshold;
    model.setVoiceWarningThreshold(
      now == null ? _start : (now + by).clamp(1, _max),
    );
    _sync();
  }

  void _clear() {
    model.setVoiceWarningThreshold(null);
    _sync();
  }

  void _sync() {
    if (!mounted) return;
    setState(() => _controller.text = _shown);
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final limit = model.voiceWarningThreshold;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: t.bg1,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: t.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Voice threshold', style: t.title),
          const SizedBox(height: 6),
          Text(
            'A Render that needs more voices than this at its peak is '
            'highlighted: it may cull voices on the Deluge. There is no '
            'default. Find the number on your Deluge, then set it here.',
            style: t.small,
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              AppIconButton(
                Icons.remove_rounded,
                key: const ValueKey('settings-voice-minus'),
                filled: true,
                tooltip: 'One voice fewer',
                onTap: limit == 1 ? null : () => _step(-1),
              ),
              Container(
                width: 96,
                height: 48,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: t.bg0,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: t.line),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: const ValueKey('settings-voice-threshold'),
                        controller: _controller,
                        focusNode: _focus,
                        textAlign: TextAlign.center,
                        style: t.num.copyWith(fontWeight: FontWeight.w500),
                        cursorWidth: 1.2,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                          LengthLimitingTextInputFormatter(3),
                        ],
                        decoration: InputDecoration.collapsed(
                          hintText: '—',
                          hintStyle: t.num.copyWith(color: t.text3),
                        ),
                        // A whole number takes effect as it is typed, and
                        // an emptied field clears it, so Done keeps what
                        // the field shows without Enter.
                        onChanged: (v) {
                          final n = int.tryParse(v);
                          if (v.trim().isEmpty) {
                            model.setVoiceWarningThreshold(null);
                          } else if (n != null && n >= 1) {
                            model.setVoiceWarningThreshold(n);
                          }
                        },
                        onSubmitted: (_) => _commit(),
                      ),
                    ),
                  ],
                ),
              ),
              AppIconButton(
                Icons.add_rounded,
                key: const ValueKey('settings-voice-plus'),
                filled: true,
                tooltip: 'One voice more',
                onTap: limit == _max ? null : () => _step(1),
              ),
              Text('voices', style: t.body.copyWith(color: t.text2)),
              const SizedBox(width: 8),
              AppButton(
                'Clear',
                key: const ValueKey('settings-voice-clear'),
                kind: BtnKind.ghost,
                tooltip: 'Highlight nothing',
                onTap: limit == null ? null : _clear,
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              if (limit == null) ...[
                const Tag('Not set'),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Text(
                  limit == null
                      ? 'No Render is highlighted.'
                      : 'A Render that peaks above $limit voices is '
                            'highlighted.',
                  key: const ValueKey('settings-voice-status'),
                  style: t.small.copyWith(color: t.text3),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The MIDI port Send to Deluge uses (spec-v2 §7.1): Auto, or a named port,
/// sent as `SetDevices.deluge_port`. A chosen port that isn't there now stays
/// in the menu, marked, so it can be seen and changed.
class _DelugePort extends StatelessWidget {
  const _DelugePort({required this.model});

  final AppModel model;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final chosen = model.selectedDelugePort;
    final ports = model.delugePorts;
    final items = <String, String>{
      '': 'Auto',
      for (final p in ports) p: p,
      if (chosen.isNotEmpty && !ports.contains(chosen))
        chosen: '$chosen (not connected)',
    };
    final String status;
    if (chosen.isNotEmpty) {
      status = ports.contains(chosen)
          ? 'Send to Deluge uses $chosen.'
          : '$chosen isn\'t connected. Send to Deluge fails until it is, '
                'or until you pick Auto.';
    } else if (ports.isEmpty) {
      status =
          'No Deluge on MIDI. Connect one by USB, and Send to Deluge '
          'shows in the editor.';
    } else {
      final auto = _autoPort(ports);
      status = auto != null
          ? 'Send to Deluge uses $auto.'
          : 'Several ports have "Deluge" in their name and none ends in '
                '"Port 1": choose one.';
    }
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: t.bg1,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: t.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Deluge port', style: t.title),
          const SizedBox(height: 6),
          Text(
            'The MIDI port Send to Deluge sends presets through. Auto picks '
            'the port with "Deluge" in its name: the one ending in "Port 1" '
            'if there are several. The Deluge needs community firmware 1.3.0 '
            'or later.',
            style: t.small,
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Flexible(
                child: AppMenu<String>(
                  key: const ValueKey('settings-deluge-port'),
                  value: chosen,
                  items: items,
                  itemKey: (p) => ValueKey('settings-deluge-port-$p'),
                  icon: Icons.send_to_mobile_outlined,
                  onChanged: (p) {
                    if (p == chosen) return;
                    unawaited(model.setDevices(delugePort: p));
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            status,
            key: const ValueKey('settings-deluge-port-status'),
            style: t.small.copyWith(color: t.text3),
          ),
        ],
      ),
    );
  }

  /// The port Auto takes, as the Engine picks it from [ports] (spec-v2
  /// §7.1): the first that ends in "Port 1", or the only one. Null when
  /// Auto can't choose.
  static String? _autoPort(List<String> ports) {
    for (final p in ports) {
      if (p.endsWith('Port 1')) return p;
    }
    return ports.length == 1 ? ports.single : null;
  }
}
