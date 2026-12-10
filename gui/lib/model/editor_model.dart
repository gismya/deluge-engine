import 'dart:async';

import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/catalogue/cables.dart' as cables_rules;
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
    if (cables_rules.isCableKey(name)) return numberValue(cableAmount(name));
    return null;
  }

  /// The options the Engine sent for choice Setting [name], or null.
  List<pb.OptionChoice>? optionsFor(String name) => _options[name];

  /// The cable [key] names ([cables_rules.cableKey]; a cable-row Setting such as
  /// Vibrato goes by its cable's key), or null.
  pb.PatchCable? cableNamed(String key) {
    for (final c in _cables) {
      if (cables_rules.keyOf(c) == key) return c;
    }
    return null;
  }

  /// Cable [key]'s amount now: one being sent wins over the last reply; 0
  /// for no cable.
  int cableAmount(String key) =>
      _local[key]?.number.toInt() ?? cableNamed(key)?.amount.toInt() ?? 0;

  /// Why the firmware refuses cable [key] in the sound as it is now, or
  /// null (spec-v2 §5.4). A refused cable kept from a file can only be
  /// deleted (§11.5).
  String? cableRefusal(String key) {
    final (source, destination, depthOf) = cables_rules.parseCableKey(key);
    return cables_rules.cableRefusal(
      source,
      destination,
      depthOf: depthOf,
      valueOf: value,
    );
  }

  /// The destinations [source] may patch to now.
  List<CableDestination> destinationsFrom(String source) =>
      cables_rules.destinationsFor(source, valueOf: value);

  /// The sources that may patch to cable destination [destination] now.
  List<String> sourcesInto(String destination) =>
      cables_rules.sourcesFor(destination, valueOf: value);

  /// The cables into Setting [name]: into the cable destination its row
  /// patches to ([cables_rules.patchTargetOf]).
  List<pb.PatchCable> cablesInto(String name) {
    final s = settingNamed(name);
    final target = s == null ? name : cables_rules.patchTargetOf(s);
    return [
      for (final c in _cables)
        if (c.cable.destination == target && !c.hasDepthOf()) c,
    ];
  }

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
  Future<void> open({
    String? path,
    String? xml,
    String? name,
    String? sourcePath,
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
    if (cables_rules.isCableKey(name)) {
      // A drag never sends a cable 0, which would delete it (spec-v2 §5.4):
      // passing 0 it takes ±1, as E42's ramps do.
      var amount = v.number.toInt();
      if (amount == 0) amount = cableAmount(name) < 0 ? -1 : 1;
      v = numberValue(amount);
      _dragCables[name] = _cableEdit(name, amount);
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
    if (cables_rules.isCableKey(name)) {
      edit.cables.add(_cableEdit(name, v.number.toInt()));
    } else {
      edit.settings.add(pb.SettingValue(name: name, value: v));
    }
    _local[name] = v;
    _localSeq[name] = edit.seq.toInt();
  }

  /// An amount edit of cable [key]. An empty polarity keeps the cable's
  /// own (spec-v2 §10.3), and gives a cable the edit makes its source's
  /// default.
  pb.PatchCable _cableEdit(String key, int amount, {String polarity = ''}) {
    final (source, destination, depthOf) = cables_rules.parseCableKey(key);
    final c = pb.PatchCable(
      cable: pb.Cable(source: source, destination: destination),
      amount: Int64(amount),
      polarity: polarity,
    );
    if (depthOf != null) c.depthOf = depthOf;
    return c;
  }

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

  // ---- Cables (spec-v2 §11.5) ----

  /// The Setting whose cable button lists its sources now, or null.
  String? get patchingInto => _patchingInto;
  String? _patchingInto;

  /// The cable whose amount, polarity and delete show open, or null.
  String? get editingCable => _editingCable;
  String? _editingCable;

  /// New cable's step in the Patch cables module: null when it isn't open,
  /// '' while it asks for a source, else the source picked.
  String? get newCableSource => _newCableSource;
  String? _newCableSource;

  /// Opens (or, for [name] already open, closes) the sources of Setting
  /// [name]'s cable button.
  void openSources(String name) {
    _patchingInto = _patchingInto == name ? null : name;
    _editingCable = null;
    _notify();
  }

  /// Opens cable [key]'s amount, polarity and delete (null closes them).
  void editCable(String? key) {
    _editingCable = _editingCable == key ? null : key;
    _patchingInto = null;
    _notify();
  }

  /// Starts New cable ([source] null cancels it).
  void startNewCable([String? source = '']) {
    _newCableSource = source;
    _editingCable = null;
    _notify();
  }

  /// Makes the cable from [source] to [destination] (with [depthOf], on the
  /// amount of `depthOf -> destination`) at +25.00, in one non-drag `Edit`
  /// with no polarity, so it gets its source's default; then opens it.
  Future<void> makeCable(
    String source,
    String destination, {
    String? depthOf,
  }) async {
    final key = cables_rules.cableKey(source, destination, depthOf);
    _patchingInto = null;
    _newCableSource = null;
    _editingCable = key;
    await setValue(key, numberValue(cables_rules.kNewCableAmount));
  }

  /// Sets cable [key]'s polarity, keeping its amount.
  Future<void> setCablePolarity(String key, String polarity) async {
    _flushDrag();
    final edit = _newEdit(drag: false);
    edit.cables.add(_cableEdit(key, cableAmount(key), polarity: polarity));
    _localSeq[key] = edit.seq.toInt();
    _local[key] = numberValue(cableAmount(key));
    _notify();
    await _sendEdit(edit);
  }

  /// Deletes cable [key]: amount 0 (spec-v2 §5.4).
  Future<void> deleteCable(String key) async {
    if (_editingCable == key) _editingCable = null;
    await setValue(key, numberValue(0));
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
    _values.clear();
    _cables.clear();
    _hidden.clear();
    _options.clear();
    _local.clear();
    _localSeq.clear();
    _warnings = const [];
    _patchingInto = null;
    _editingCable = null;
    _newCableSource = null;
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
