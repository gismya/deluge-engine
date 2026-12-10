import 'dart:async';

import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/catalogue/catalogue.g.dart';
import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:deluge_engine_gui/model/sound_paths.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:fixnum/fixnum.dart';
import 'package:flutter/foundation.dart';

/// The shortest time between two drag edits: at most 60 a second (spec-v2
/// §5.6).
const Duration kDragInterval = Duration(microseconds: 16667);

/// The Editor sound's GUI state (spec-v2 §11.12). The Engine owns the sound
/// (ADR 0001): this model shows what `SoundOpened` and `SoundChanged` report,
/// and sends `OpenSound`, `Edit`, `CloseSound` and the keyboard's notes.
///
/// [AppModel] owns it and hands it the editor's messages ([handleEvent]).
class EditorModel extends ChangeNotifier {
  EditorModel({
    required this.backend,
    this.onStatus,
    this.dragInterval = kDragInterval,
  });

  final Backend backend;

  /// Shows a line in the status bar (the app's, through [AppModel]).
  final void Function(String message, {bool error})? onStatus;

  final Duration dragInterval;

  bool _disposed = false;

  // ---- The sound ----
  bool _open = false;
  bool _opening = false;
  String _name = '';
  String _sourcePath = '';
  String _kind = '';
  bool _edited = false;

  /// The Setup Binding the sound was opened from (Edit on a Setup pad), and
  /// the one asked for by the open waiting for its `SoundOpened`.
  BindingOrigin? _fromBinding;
  BindingOrigin? _pendingFromBinding;
  final Map<String, pb.Value> _values = {};
  final List<pb.PatchCable> _cables = [];
  final Map<String, String> _hidden = {};
  final Map<String, List<pb.OptionChoice>> _options = {};
  List<String> _warnings = const [];

  /// Values sent and not answered yet, so a control follows the finger.
  final Map<String, pb.Value> _local = {};

  /// The seq of the newest edit that set each name in [_local].
  final Map<String, int> _localSeq = {};
  int _seq = 0;

  // ---- Drags ----
  Timer? _dragTimer;
  final Map<String, pb.Value> _dragPending = {};
  final Map<String, pb.PatchCable> _dragCables = {};

  // ---- View ----
  bool _pickerOpen = false;
  bool _showHidden = false;
  String _module = 'Synth mode';
  int? _lastNote;
  int? _lastVelocity;

  bool get isOpen => _open;
  bool get opening => _opening;
  String get name => _name;

  /// The card path the sound came from, empty for an unsaved sound.
  String get sourcePath => _sourcePath;
  String get kind => _kind;

  /// Whether the sound has edits since it was opened (or saved).
  bool get edited => _edited;

  /// The Setup Binding the sound came from (Edit on a Setup pad, spec-v2
  /// §11.2), or null: after a save the app offers to point it at the file.
  BindingOrigin? get fromBinding => _fromBinding;
  List<String> get warnings => _warnings;

  /// Hidden Settings and why, as the Engine reported them (spec-v2 §5.5).
  Map<String, String> get hidden => Map.unmodifiable(_hidden);

  List<pb.PatchCable> get cables => List.unmodifiable(_cables);
  bool get showHidden => _showHidden;

  /// Whether the Open picker shows.
  bool get pickerOpen => _pickerOpen;

  /// The module the detail pane shows.
  String get module => _module;
  int? get lastNote => _lastNote;
  int? get lastVelocity => _lastVelocity;

  /// Setting [name]'s value now: one being sent wins over the last reply.
  pb.Value? value(String name) {
    final local = _local[name] ?? _values[name];
    if (local != null) return local;
    final s = settingNamed(name);
    if (s != null && s.storedIn == 'cable') {
      final c = _cableFor(s);
      return numberValue(c?.amount.toInt() ?? 0);
    }
    return null;
  }

  /// The options the Engine sent for choice Setting [name], or null.
  List<pb.OptionChoice>? optionsFor(String name) => _options[name];

  /// The cable a cable-row Setting ([CatalogueSetting.storedIn] `cable`)
  /// stands for.
  pb.PatchCable? _cableFor(CatalogueSetting s) {
    for (final c in _cables) {
      if (c.cable.source == s.cableSource &&
          c.cable.destination == s.cableDestination &&
          !c.hasDepthOf()) {
        return c;
      }
    }
    return null;
  }

  /// The cables into Setting [name] (its cable destination's).
  List<pb.PatchCable> cablesInto(String name) => [
    for (final c in _cables)
      if (c.cable.destination == name && !c.hasDepthOf()) c,
  ];

  // ---- View actions ----

  void setPickerOpen(bool open) {
    if (_pickerOpen == open) return;
    _pickerOpen = open;
    _notify();
  }

  void setShowHidden(bool show) {
    if (_showHidden == show) return;
    _showHidden = show;
    _notify();
  }

  void selectModule(String key) {
    if (_module == key) return;
    _module = key;
    _notify();
  }

  // ---- Commands ----

  /// Opens the preset at card [path] (spec-v2 §5.1), or preset [xml] with
  /// [name]. [sourcePath] is the file it came from (empty for a roll).
  /// [fromBinding] is the Setup Binding it was opened from (Edit on a pad).
  Future<void> open({
    String? path,
    String? xml,
    String? name,
    String? sourcePath,
    BindingOrigin? fromBinding,
  }) async {
    // A drag value still waiting goes to the sound it was made on, before
    // the new one replaces it.
    _flushDrag();
    final request = pb.OpenSound(
      name: name ?? (path != null ? shortSoundName(path) : 'Unsaved'),
      sourcePath: sourcePath ?? path ?? '',
    );
    if (path != null) {
      request.path = path;
    } else {
      request.xml = xml ?? '';
    }
    _pendingFromBinding = fromBinding;
    _opening = true;
    _notify();
    await _send(() => backend.openSound(request), 'open the sound');
  }

  /// Releases and frees the sound.
  Future<void> close() async {
    _clear();
    _notify();
    await _send(backend.closeSound, 'close the sound');
  }

  /// Sets Setting [name] to [v] in one non-drag `Edit`.
  Future<void> setValue(String name, pb.Value v) async {
    _flushDrag();
    final edit = _newEdit(drag: false);
    _addTo(edit, name, v);
    _notify();
    await _sendEdit(edit);
  }

  /// A drag step of Setting [name] to [v]: sent at once when no drag edit
  /// went out in the last [dragInterval], else combined with the next steps
  /// and sent when it ends (spec-v2 §5.6).
  void dragValue(String name, pb.Value v) {
    final s = settingNamed(name);
    if (s != null && s.storedIn == 'cable') {
      _dragCables[name] = _cableEdit(s, v.number.toInt());
    } else {
      _dragPending[name] = v;
    }
    _local[name] = v;
    _notify();
    if (_dragTimer == null) _sendDragNow();
  }

  /// Ends a drag. What's still waiting goes out when the drag timer fires,
  /// so drag edits stay [dragInterval] apart; if no drag edit went out in the
  /// last [dragInterval], nothing is waiting.
  void endDrag() {
    if (_dragTimer == null) _flushDrag();
  }

  void _flushDrag() {
    _dragTimer?.cancel();
    _dragTimer = null;
    if (_dragPending.isNotEmpty || _dragCables.isNotEmpty) _sendDrag();
  }

  void _sendDragNow() {
    _sendDrag();
    _dragTimer = Timer(dragInterval, _onDragTimer);
  }

  void _onDragTimer() {
    _dragTimer = null;
    if (_disposed) return;
    if (_dragPending.isNotEmpty || _dragCables.isNotEmpty) _sendDragNow();
  }

  void _sendDrag() {
    final edit = _newEdit(drag: true);
    for (final e in _dragPending.entries) {
      edit.settings.add(pb.SettingValue(name: e.key, value: e.value));
      _localSeq[e.key] = edit.seq.toInt();
    }
    for (final e in _dragCables.entries) {
      edit.cables.add(e.value);
      _localSeq[e.key] = edit.seq.toInt();
    }
    _dragPending.clear();
    _dragCables.clear();
    unawaited(_sendEdit(edit));
  }

  pb.Edit _newEdit({required bool drag}) =>
      pb.Edit(seq: Int64(++_seq), drag: drag);

  void _addTo(pb.Edit edit, String name, pb.Value v) {
    final s = settingNamed(name);
    if (s != null && s.storedIn == 'cable') {
      edit.cables.add(_cableEdit(s, v.number.toInt()));
    } else {
      edit.settings.add(pb.SettingValue(name: name, value: v));
    }
    _local[name] = v;
    _localSeq[name] = edit.seq.toInt();
  }

  pb.PatchCable _cableEdit(CatalogueSetting s, int amount) => pb.PatchCable(
    cable: pb.Cable(source: s.cableSource, destination: s.cableDestination),
    amount: Int64(amount),
    polarity: _cableFor(s)?.polarity ?? '',
  );

  Future<void> _sendEdit(pb.Edit edit) =>
      _send(() => backend.editSound(edit), 'send the edit');

  /// Plays [note] on the Editor sound from the on-screen keyboard: `Note` on
  /// channel 0, "the editor", which plays even with all 16 channels bound
  /// (spec-v2 §5.2, §10.3).
  Future<void> playNote(
    int note, {
    required bool on,
    int velocity = 100,
  }) async {
    if (on) {
      _lastNote = note;
      _lastVelocity = velocity;
      _notify();
    }
    await _send(
      () =>
          backend.sendNote(channel: 0, note: note, velocity: velocity, on: on),
      'send a note',
    );
  }

  Future<void> _send(Future<void> Function() send, String what) async {
    if (_disposed || backend.status != BackendStatus.running) return;
    try {
      await send();
    } catch (e) {
      if (_disposed) return;
      onStatus?.call('Failed to $what: $e', error: true);
    }
  }

  // ---- Replies ----

  /// Takes one message from the Engine; the editor's change this model.
  void handleEvent(pb.FromEngine msg) {
    if (_disposed) return;
    switch (msg.whichKind()) {
      case pb.FromEngine_Kind.soundOpened:
        _onOpened(msg.soundOpened);
      case pb.FromEngine_Kind.soundChanged:
        _onChanged(msg.soundChanged);
      case pb.FromEngine_Kind.error:
        final command = msg.error.command;
        if (command == 'open_sound') {
          _opening = false;
          _pendingFromBinding = null;
        } else if (command == 'edit') {
          _local.clear();
          _localSeq.clear();
        } else {
          return;
        }
      default:
        return;
    }
    _notify();
  }

  void _onOpened(pb.SoundOpened o) {
    _opening = false;
    if (!o.ok) {
      onStatus?.call(
        "Couldn't open ${o.name.isEmpty ? 'the sound' : o.name}: ${o.error}",
        error: true,
      );
      return;
    }
    _clear();
    _fromBinding = _pendingFromBinding;
    _pendingFromBinding = null;
    _open = true;
    _name = o.name;
    _sourcePath = o.sourcePath;
    _kind = o.kind;
    for (final v in o.values) {
      _values[v.name] = v.value;
    }
    _cables.addAll(o.cables);
    for (final h in o.hidden) {
      _hidden[h.name] = h.reason;
    }
    for (final opt in o.options) {
      _options[opt.name] = List.unmodifiable(opt.choices);
    }
    _warnings = List.unmodifiable(o.warnings);
    onStatus?.call(
      o.warnings.isEmpty
          ? 'Opened ${o.name}'
          : 'Opened ${o.name}: ${o.warnings.join('; ')}',
    );
  }

  void _onChanged(pb.SoundChanged c) {
    if (!_open) return;
    final seq = c.seq.toInt();
    for (final ch in c.changes) {
      _values[ch.name] = ch.newValue;
    }
    for (final cc in c.cableChanges) {
      _applyCableChange(cc);
    }
    if (c.changes.isNotEmpty || c.cableChanges.isNotEmpty) _edited = true;
    if (c.hiddenChanged) {
      _hidden
        ..clear()
        ..addEntries(c.hidden.map((h) => MapEntry(h.name, h.reason)));
    }
    for (final opt in c.options) {
      _options[opt.name] = List.unmodifiable(opt.choices);
    }
    // A reply answers every edit up to its seq.
    _localSeq.removeWhere((name, s) {
      if (s > seq) return false;
      _local.remove(name);
      return true;
    });
    if (c.errors.isNotEmpty) {
      onStatus?.call(
        c.errors.map((e) => '${e.name}: ${e.message}').join('; '),
        error: true,
      );
    } else if (c.voicesReleased) {
      onStatus?.call('The change released the held notes');
    }
  }

  void _applyCableChange(pb.CableChange cc) {
    final i = _cables.indexWhere(
      (x) =>
          x.cable.source == cc.cable.source &&
          x.cable.destination == cc.cable.destination &&
          x.hasDepthOf() == cc.hasDepthOf() &&
          x.depthOf == cc.depthOf,
    );
    if (cc.newAmount == 0) {
      if (i >= 0) _cables.removeAt(i);
      return;
    }
    final next = pb.PatchCable(
      cable: cc.cable,
      amount: cc.newAmount,
      polarity: cc.newPolarity,
    );
    if (cc.hasDepthOf()) next.depthOf = cc.depthOf;
    if (i >= 0) {
      _cables[i] = next;
    } else {
      _cables.add(next);
    }
  }

  /// The Engine saved the sound to card [path] (`SoundSaved`): the sound
  /// takes the file's name and path, as `performSave` does (spec-v2 §6.1),
  /// and has no unsaved edits. Edits sent after the save answer later and
  /// mark it edited again.
  void markSaved(String path) {
    if (!_open) return;
    _sourcePath = path;
    _name = shortSoundName(path);
    _edited = false;
    _notify();
  }

  /// Points the sound's [fromBinding] at [path] (the app re-pointed the
  /// Binding), or forgets it with null.
  void setFromBinding(BindingOrigin? origin) {
    _fromBinding = origin;
  }

  /// Forgets the sound, as an Engine restart does (spec-v2 §5.1).
  void reset() {
    if (!_open && !_opening) return;
    _clear();
    _notify();
  }

  void _clear() {
    _dragTimer?.cancel();
    _dragTimer = null;
    _dragPending.clear();
    _dragCables.clear();
    _open = false;
    _opening = false;
    _name = '';
    _sourcePath = '';
    _kind = '';
    _edited = false;
    _fromBinding = null;
    _values.clear();
    _cables.clear();
    _hidden.clear();
    _options.clear();
    _local.clear();
    _localSeq.clear();
    _warnings = const [];
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _dragTimer?.cancel();
    super.dispose();
  }
}

/// A Setup Binding: channel [channel] plays [path].
class BindingOrigin {
  const BindingOrigin(this.channel, this.path);

  final int channel;
  final String path;
}
