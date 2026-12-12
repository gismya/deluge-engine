import 'dart:async';

import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/backend/commands.dart';
import 'package:deluge_engine_gui/catalogue/cables.dart' as cables_rules;
import 'package:deluge_engine_gui/catalogue/catalogue.g.dart';
import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:deluge_engine_gui/model/kit_xml.dart';
import 'package:deluge_engine_gui/model/recovery_copy.dart';
import 'package:deluge_engine_gui/model/dx7.dart';
import 'package:deluge_engine_gui/model/samples.dart';
import 'package:deluge_engine_gui/model/slicer.dart';
import 'package:deluge_engine_gui/model/sound_paths.dart';
import 'package:deluge_engine_gui/model/undo_stack.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:fixnum/fixnum.dart';
import 'package:flutter/foundation.dart';

/// The shortest time between two drag edits: at most 60 a second (spec-v2
/// §5.6).
const Duration kDragInterval = Duration(microseconds: 16667);

/// [EditorModel.selectDrum]'s Kit FX, before the drums.
const int kKitFx = -1;

/// The MIDI note drum 0 plays on; drum i plays on this + i (spec-v2 §13.1).
const int kFirstDrumNote = 36;

/// The oscillator type a synth drum starts with: the firmware's default
/// source type, which a new drum's oscillator 2 already has (G31).
const String kSynthDrumOscType = 'square';

/// The Editor sound's GUI state (spec-v2 §11.12). The Engine owns the sound
/// (ADR 0001): this model shows what `SoundOpened` and `SoundChanged` report,
/// and sends `OpenSound`, `Edit`, `CloseSound` and the keyboard's notes.
///
/// It keeps what survives an Engine restart (spec-v2 §10.2): the undo stack
/// and the recovery copy, which it opens again ([reopenRecovery]).
///
/// [AppModel] owns it and hands it the editor's messages ([handleEvent]).
class EditorModel extends ChangeNotifier {
  EditorModel({
    required this.backend,
    this.onStatus,
    this.dragInterval = kDragInterval,
    RecoveryFiles? recoveryFiles,
    this.onRecoveryChanged,
    DateTime Function()? now,
  }) : recoveryFiles = recoveryFiles ?? MemoryRecoveryFiles(),
       _now = now ?? DateTime.now;

  final Backend backend;

  /// Shows a line in the status bar (the app's, through [AppModel]).
  final void Function(String message, {bool error})? onStatus;

  final Duration dragInterval;

  /// The recovery copy's file (spec-v2 §11.8).
  final RecoveryFiles recoveryFiles;

  /// Called when [recovery] changes, so `state.json` keeps it.
  final void Function()? onRecoveryChanged;

  final DateTime Function() _now;

  bool _disposed = false;

  /// The card's samples, the sample browser and Add sample… (spec-v2
  /// §13.2, §13.3).
  late final SamplesModel samples = SamplesModel(this);

  /// The DX7 voice's banks, the bank picker and the operator shown
  /// (spec-v2 §13.4).
  late final Dx7Model dx7 = Dx7Model(this);

  /// The slice view (spec-v2 §13.6).
  late final SlicerModel slicer = SlicerModel(this);

  /// Closes what chooses for the shown sound: the sample browser (not New
  /// Kit's) and the DX7 bank picker.
  void _closeChoosers() {
    samples.closeAssigning();
    dx7.closePicker();
    slicer.close();
  }

  // ---- The sound ----
  bool _open = false;
  String _name = '';
  String _sourcePath = '';
  String _kind = '';
  bool _edited = false;

  /// The Setup Binding the sound was opened from (Edit on a Setup pad).
  BindingOrigin? _fromBinding;
  final Map<String, pb.Value> _values = {};
  final List<pb.PatchCable> _cables = [];
  final Map<String, String> _hidden = {};
  final Map<String, List<pb.OptionChoice>> _options = {};
  List<String> _warnings = const [];

  // ---- A Kit (spec-v2 §13.1) ----
  List<pb.Drum> _drums = const [];

  /// What the editor shows in a Kit: Kit FX ([kKitFx]) or drum i.
  int _target = 0;

  /// Goes up with every `KitChanged`: drum indexes from before it are stale.
  int _kitGeneration = 0;

  /// The seqs of edits that belong to the list change before them (a synth
  /// drum's oscillator type): their replies aren't undo steps.
  final Set<int> _kitFollowSeqs = {};

  /// Values sent and not answered yet, so a control follows the finger.
  final Map<String, pb.Value> _local = {};

  /// The seq of the newest edit that set each name in [_local].
  final Map<String, int> _localSeq = {};
  int _seq = 0;

  /// [_seq] when the open sound opened: a `SoundChanged` with a seq up to it
  /// answers an edit made before, so it is no undo step of this sound's.
  int _openedAtSeq = 0;

  // ---- The recovery copy (spec-v2 §5.7, §11.8) ----
  EditorRecovery? _recovery;

  /// The opens waiting for their `SoundOpened` (or `ErrorReply{open_sound}`),
  /// oldest first: the Engine answers them in order (spec-v2 §10.3). Only a
  /// restart ([reset]) empties it; [close] cancels what waits.
  final List<_Opening> _pendingOpens = [];
  bool get _opening => _pendingOpens.any((o) => !o.cancelled);

  /// When the app last sent the recovery copy to the Engine.
  DateTime? _recoveryOpenedAt;

  // ---- Drags ----
  Timer? _dragTimer;
  final Map<String, pb.Value> _dragPending = {};
  final Map<String, pb.PatchCable> _dragCables = {};

  /// The drag in progress, from its first step to [endDrag].
  _DragGroup? _drag;

  /// The drag the values in [_dragPending] and [_dragCables] belong to.
  _DragGroup? _pendingGroup;

  // ---- Undo (spec-v2 §11.7) ----
  final UndoStack _undo = UndoStack();

  /// The drag each drag edit's seq belongs to, until its reply comes.
  final Map<int, _DragGroup> _seqGroup = {};

  /// The seqs of undo and redo edits: their replies aren't steps.
  final Set<int> _replaySeqs = {};

  /// The edits sent and not answered yet, oldest first. The Engine answers
  /// edits in order, with `SoundChanged` or `ErrorReply{edit}`.
  final List<_Sent> _inFlight = [];

  /// Undos and redos waiting for every edit before them to be answered, so
  /// each takes back the step the user saw last (spec-v2 §11.7).
  final List<_QueuedReplay> _queuedReplays = [];

  // ---- View ----
  bool _pickerOpen = false;
  bool _showHidden = false;
  String _module = 'Synth mode';

  /// The module Kit FX shows (spec-v2 §13.0: a drum's stays when another
  /// drum is picked).
  String _fxModule = 'Master';
  int? _lastNote;
  int? _lastVelocity;

  bool get isOpen => _open;

  /// Whether the Backend offers the stretch goal's Not saved values
  /// (`try_unsaved`, spec-v2 §15). A Kit offers none of them (§10.7).
  bool get tryUnsaved =>
      !isKit && backend.hasCapability(Capabilities.tryUnsaved);

  // ---- A Kit (spec-v2 §13.0, §13.1) ----

  /// Whether the open sound is a Kit.
  bool get isKit => _open && _kind == 'kit';

  /// The Kit's drums in file order (every kind; drum i plays on note 36 + i),
  /// each with its name now (a rename's reply comes as a `SoundChanged`).
  /// Built once per change.
  List<pb.Drum> get drums => _drumsView ??= List.unmodifiable([
    for (var i = 0; i < _drums.length; i++)
      _drums[i].kind == 'sound'
          ? (_drums[i].deepCopy()
              ..name = drumName(i)
              ..samplePath =
                  _values['soundSources.$i.osc1.fileName']?.text ??
                  _drums[i].samplePath)
          : _drums[i],
  ]);
  List<pb.Drum>? _drumsView;

  /// How many drums the Kit has (0 for a Synth).
  int get drumCount => _drums.length;

  /// Drum [i] as [drums] has it.
  pb.Drum drumAt(int i) => drums[i];

  /// What MIDI or gate drum [i] sends, `MIDI ch 10 · note 56` or `Gate 3`
  /// (spec-v2 §13.1), read from the Kit's XML; null for a sound drum, or
  /// before that XML has come.
  String? drumOutput(int i) {
    final o = _drumOutputs[i];
    return o == null ? null : drumOutputLabel(o);
  }

  /// The output drums' outputs by drum index, from the last Kit XML whose
  /// drums match [_drums].
  Map<int, DrumOutput> _drumOutputs = const {};

  /// Drum [i]'s name now.
  String drumName(int i) {
    if (i < 0 || i >= _drums.length) return '';
    return _values['soundSources.$i.name']?.text ?? _drums[i].name;
  }

  /// Whether drum [i] is a MIDI or gate drum: listed, played, moved and
  /// removed, never edited (spec-v2 §13.1).
  bool isOutputDrum(int i) =>
      i >= 0 && i < _drums.length && _drums[i].kind != 'sound';

  /// The drum the editor shows, or null (Kit FX, or a Synth).
  int? get drum => isKit && _target >= 0 ? _target : null;

  /// Whether the editor shows Kit FX.
  bool get kitFx => isKit && _target == kKitFx;

  /// Whether an `EditKit` waits for its reply: no `Edit` goes until it
  /// comes, since the names may shift (spec-v2 §13.1).
  bool get kitPending => _inFlight.any((x) => x.kit != null);

  /// Whether the drum column is a rail (spec-v2 §13.0): kept for the
  /// session, whatever sound is open.
  bool get drumsCollapsed => _drumsCollapsed;
  bool _drumsCollapsed = false;

  void setDrumsCollapsed(bool collapsed) {
    if (_drumsCollapsed == collapsed) return;
    _drumsCollapsed = collapsed;
    _notify();
  }

  /// Whether the drum column shows Add's three choices (spec-v2 §13.0).
  bool get addDrumOpen => _addDrumOpen && isKit;
  bool _addDrumOpen = false;

  void setAddDrumOpen(bool open) {
    if (_addDrumOpen == open) return;
    _addDrumOpen = open;
    _notify();
  }

  /// Shows drum [i] (or Kit FX, [kKitFx]). The drum's module stays, so two
  /// drums' filters compare in one tap (spec-v2 §13.0).
  void selectDrum(int i) {
    if (!isKit || i < kKitFx || i >= _drums.length || i == _target) return;
    _flushDrag();
    _target = i;
    _clearSelection();
    // The browser follows the shown drum; Kit FX and an output drum have
    // no sample to choose.
    if (i == kKitFx || isOutputDrum(i)) _closeChoosers();
    _notify();
  }

  /// The prefix of the shown target's names (spec-v2 §13.1).
  String get _prefix => drum == null ? '' : 'soundSources.$drum.';

  /// [name] (a Setting's, or a cable key) under the shown target's prefix.
  String _full(String name) {
    final p = _prefix;
    if (p.isEmpty) return name;
    if (cables_rules.isCableKey(name)) {
      final (source, destination, depthOf) = cables_rules.parseCableKey(name);
      return cables_rules.cableKey(source, '$p$destination', depthOf);
    }
    return '$p$name';
  }

  /// Whether [name], a full name, is Kit FX's (no drum prefix).
  static bool _isFxName(String name) => !name.startsWith('soundSources.');

  /// Goes up when another sound opens or the sound closes, not when a
  /// restart reopens the same sound from its recovery copy.
  int get soundGeneration => _soundGeneration;

  /// The last edit's seq: it moves with every edit, undo and redo sent.
  int get editSeq => _seq;
  int _soundGeneration = 0;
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

  /// Hidden Settings and why, as the Engine reported them (spec-v2 §5.5):
  /// in a Kit, the shown target's, under its own names.
  Map<String, String> get hidden => _hiddenView ??= Map.unmodifiable(
    !isKit
        ? _hidden
        : {
            for (final e in _hidden.entries)
              if (_inView(e.key)) _relative(e.key): e.value,
          },
  );
  Map<String, String>? _hiddenView;

  /// The sound's cables: in a Kit, the shown drum's, named as a Synth's.
  List<pb.PatchCable> get cables => _cablesView ??= List.unmodifiable(
    !isKit
        ? _cables
        : [
            for (final c in _cables)
              if (drum != null && c.cable.destination.startsWith(_prefix))
                c.deepCopy()
                  ..cable.destination = c.cable.destination.substring(
                    _prefix.length,
                  ),
          ],
  );
  List<pb.PatchCable>? _cablesView;

  /// Whether full name [name] belongs to the shown target.
  bool _inView(String name) {
    final p = _prefix;
    return p.isEmpty ? _isFxName(name) : name.startsWith(p);
  }

  String _relative(String name) => name.substring(_prefix.length);
  bool get showHidden => _showHidden;

  /// Whether the Open picker shows.
  bool get pickerOpen => _pickerOpen;

  /// The module the detail pane shows (Kit FX keeps its own).
  String get module => kitFx ? _fxModule : _module;
  int? get lastNote => _lastNote;

  /// What `state.json` keeps beside the recovery copy, or null with no sound.
  EditorRecovery? get recovery => _recovery;

  /// Whether [undo] has a step to take back (spec-v2 §11.7).
  bool get canUndo => _open && _undo.canUndo;

  /// Whether [redo] has an undone step to apply again.
  bool get canRedo => _open && _undo.canRedo;
  int? get lastVelocity => _lastVelocity;

  /// Setting [name]'s value now: one being sent wins over the last reply.
  pb.Value? value(String name) {
    final full = _full(name);
    final local = _local[full] ?? _values[full];
    if (local != null) return local;
    if (cables_rules.isCableKey(name)) return numberValue(cableAmount(name));
    return null;
  }

  /// The options the Engine sent for choice Setting [name], or null.
  List<pb.OptionChoice>? optionsFor(String name) => _options[_full(name)];

  /// The cable [key] names ([cables_rules.cableKey]; a cable-row Setting such as
  /// Vibrato goes by its cable's key), or null.
  pb.PatchCable? cableNamed(String key) {
    for (final c in cables) {
      if (cables_rules.keyOf(c) == key) return c;
    }
    return null;
  }

  /// Cable [key]'s amount now: one being sent wins over the last reply; 0
  /// for no cable.
  int cableAmount(String key) =>
      _local[_full(key)]?.number.toInt() ??
      cableNamed(key)?.amount.toInt() ??
      0;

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
      for (final c in cables)
        if (c.cable.destination == target && !c.hasDepthOf()) c,
    ];
  }

  // ---- View actions ----

  void setPickerOpen(bool open) {
    if (_pickerOpen == open) return;
    _pickerOpen = open;
    _notify();
  }

  /// Whether the module list's Not saved group is open (spec-v2 §15). It
  /// starts collapsed.
  bool get notSavedOpen => _notSavedOpen;
  bool _notSavedOpen = false;

  void setNotSavedOpen(bool open) {
    if (_notSavedOpen == open) return;
    _notSavedOpen = open;
    _notify();
  }

  /// Whether the detail pane's "Hidden in …" list is open (spec-v2
  /// §11.4). It starts collapsed, and one flag holds for every module and
  /// the whole session.
  bool get hiddenListOpen => _hiddenListOpen;
  bool _hiddenListOpen = false;

  void setHiddenListOpen(bool open) {
    if (_hiddenListOpen == open) return;
    _hiddenListOpen = open;
    _notify();
  }

  void setShowHidden(bool show) {
    if (_showHidden == show) return;
    _showHidden = show;
    _notify();
  }

  /// Opens module [key]. Another module clears the selected Setting.
  void selectModule(String key) {
    if (module == key) return;
    if (kitFx) {
      _fxModule = key;
    } else {
      _module = key;
    }
    _selected = null;
    _notify();
  }

  /// The selected Setting (its knob's bar shows in the detail pane), or
  /// null. Another module or another sound clears it.
  String? get selected => _selected;
  String? _selected;

  /// Selects Setting [name] (null: none), in [module] if given (a pad's
  /// Setting opens its module).
  void selectSetting(String? name, {String? module}) {
    if (module != null) {
      if (kitFx) {
        _fxModule = module;
      } else {
        _module = module;
      }
    }
    if (_selected == name && module == null) return;
    _selected = name;
    _notify();
  }

  /// Whether the pad grid shows instead of the module list (spec-v2
  /// §11.6).
  bool get padView => _padView && !isKit;
  bool _padView = false;

  void setPadView(bool pads) {
    if (_padView == pads) return;
    _padView = pads;
    _notify();
  }

  // ---- Commands ----

  /// Opens the preset at card [path] (spec-v2 §5.1), or preset [xml] with
  /// [name]. [sourcePath] is the file it came from (empty for a roll); a
  /// rolled sound gives its [template] and [rollNumber] (spec-v2 §11.9).
  /// [fromBinding] is the Setup Binding it was opened from (Edit on a pad).
  /// [edited]: [xml] holds edits its file doesn't (a sound the roll history
  /// kept). [onOpened] runs once it has opened.
  Future<void> open({
    String? path,
    String? xml,
    String? name,
    String? sourcePath,
    BindingOrigin? fromBinding,
    String template = '',
    int? rollNumber,
    bool edited = false,
    void Function()? onOpened,
  }) async {
    // A drag value still waiting goes to the sound it was made on, before
    // the new one replaces it. An undo or redo still waiting doesn't.
    _flushDrag();
    _dropQueuedReplays();
    final request = pb.OpenSound(
      name: name ?? (path != null ? shortSoundName(path) : 'Unsaved'),
      sourcePath: sourcePath ?? path ?? '',
    );
    if (path != null) {
      request.path = path;
    } else {
      request.xml = xml ?? '';
    }
    final opening = _Opening(
      request.name,
      request.sourcePath,
      xml: path == null ? request.xml : null,
      template: template,
      rollNumber: rollNumber,
      fromBinding: fromBinding,
      edited: edited,
      onOpened: onOpened,
    );
    await _sendOpen(opening, request, 'open the sound');
  }

  /// New Kit from a sample (spec-v2 §13.3): `OpenSound{kit_from_sample}`
  /// opens an unsaved Kit, "`<sample>` Kit", with one drum on C1 playing card
  /// sample [path]; it shows that drum's Oscillator 1. The caller has asked
  /// about unsaved edits.
  Future<void> openKitFromSample(String path) async {
    _flushDrag();
    _dropQueuedReplays();
    final file = path.substring(path.lastIndexOf('/') + 1);
    late final _Opening opening;
    opening = _Opening(
      '',
      '',
      edited: true,
      onOpened: () {
        _target = 0;
        _module = 'Oscillator 1';
        onStatus?.call(
          'New Kit: one drum playing $file, on ${drumNoteName(0)}. Not saved '
          'yet. Slice it into drums, or add more.',
        );
        // Its recovery copy now: it has no file to reopen from.
        _askXml();
        _notify();
      },
    );
    await _sendOpen(
      opening,
      pb.OpenSound(kitFromSample: path),
      'make a Kit from $file',
    );
  }

  /// Releases and frees the sound, and deletes its recovery copy.
  Future<void> close() async {
    _closeChoosers();
    dx7.soundOpened();
    _soundGeneration++;
    _selected = null;
    // The Engine answers the opens still waiting before it closes: their
    // replies open nothing.
    for (final o in _pendingOpens) {
      o.cancelled = true;
    }
    _clear();
    _fromBinding = null;
    _undo.clear();
    _setRecovery(null);
    recoveryFiles.delete();
    _notify();
    await _send(backend.closeSound, 'close the sound');
  }

  /// Opens the recovery copy again (spec-v2 §5.7): after an Engine restart,
  /// and at launch, once the card is ready. The undo stack stays. If the
  /// Engine failed within [kRecoveryFreezeWindow] of the last time, it opens
  /// nothing, keeps the file and says so.
  Future<void> reopenRecovery() async {
    final r = _recovery;
    if (_disposed || r == null || _open || _opening) return;
    if (r.froze) {
      onStatus?.call(
        'The recovery copy of ${r.name} stopped the Engine, so it isn\'t '
        'opened again. It is kept at ${recoveryFiles.path}',
        error: true,
      );
      return;
    }
    final xml = recoveryFiles.read();
    final request = pb.OpenSound(name: r.name, sourcePath: r.sourcePath);
    var lostEdits = false;
    if (xml != null) {
      request.xml = xml;
    } else if (r.sourcePath.isNotEmpty) {
      // No SoundXml came yet (the Engine sends one about 1 s after an edit):
      // its file is what's left, without the edits since it opened.
      request.path = r.sourcePath;
      lostEdits = r.edited;
    } else {
      // Nothing to open it from.
      _setRecovery(null);
      return;
    }
    final opening = _Opening(
      request.name,
      request.sourcePath,
      restore: r,
      lostEdits: lostEdits,
    );
    _recoveryOpenedAt = _now();
    await _sendOpen(opening, request, 'reopen the sound');
  }

  /// Queues [opening] and sends [request]. An open that didn't go out
  /// (no Engine running, a failed send) gets no reply, so it leaves the
  /// queue at once.
  Future<void> _sendOpen(
    _Opening opening,
    pb.OpenSound request,
    String what,
  ) async {
    _pendingOpens.add(opening);
    _notify();
    if (await _send(() => backend.openSound(request), what)) return;
    if (_pendingOpens.remove(opening)) _notify();
  }

  /// The Engine failed (froze, crashed or exited; not a planned restart).
  /// Within [kRecoveryFreezeWindow] of opening the recovery copy, that copy
  /// is blamed: nothing opens next time (spec-v2 §5.7).
  ///
  /// The window ends when the app learns of the failure, not when it
  /// happened: a hang shows only after the Backend's heartbeat timeout (2 s
  /// for `EngineBackend`), so a hang from about 3 s after the open on isn't
  /// blamed. A freeze or an exit reports at once.
  void engineFailed() {
    final at = _recoveryOpenedAt;
    _recoveryOpenedAt = null;
    final r = _recovery;
    if (at == null || r == null) return;
    if (_now().difference(at) >= kRecoveryFreezeWindow) return;
    _setRecovery(r.copyWith(froze: true));
  }

  /// Sets Setting [name] to [v] in one non-drag `Edit`. [then] runs with
  /// its `SoundChanged` when that comes (never when nothing was sent, or
  /// the Edit was refused as a whole).
  Future<void> setValue(
    String name,
    pb.Value v, {
    void Function(pb.SoundChanged reply)? then,
  }) async {
    if (_opening || kitPending) return;
    _flushDrag();
    final edit = _newEdit(drag: false);
    _addTo(edit, _full(name), v);
    _notify();
    if (then != null) _afterReply[edit.seq.toInt()] = then;
    await _sendEdit(edit);
  }

  /// Sends [edit]'s Settings and cables as one non-drag `Edit` with the next
  /// seq: an area roll's `RollDone.area_edit` (spec-v2 §8.5). Its reply is
  /// one undo step.
  Future<void> applyEdit(pb.Edit edit) async {
    if (!_open || _opening || kitPending) return;
    _flushDrag();
    final out = _newEdit(drag: false);
    for (final sv in edit.settings) {
      _addTo(out, sv.name, sv.value);
    }
    for (final c in edit.cables) {
      final key = cables_rules.keyOf(c);
      out.cables.add(c);
      _local[key] = numberValue(c.amount.toInt());
      _localSeq[key] = out.seq.toInt();
    }
    _notify();
    await _sendEdit(out);
  }

  /// Loads voice [index] of DX7 bank [path] into oscillator 1 (in a Kit,
  /// the shown drum's): `LoadDx7Patch`, an edit in the editor's queue whose
  /// `SoundChanged` is one undo step (spec-v2 §13.4). [then] runs when that
  /// reply comes; a refusal says why in the status line.
  Future<void> loadDx7Patch(
    String path,
    int index, {
    void Function(pb.SoundChanged reply)? then,
  }) async {
    if (!_open || _opening || kitPending || kitFx) return;
    final d = drum;
    if (d != null && isOutputDrum(d)) return;
    _flushDrag();
    final seq = ++_seq;
    if (_disposed || backend.status != BackendStatus.running) return;
    final sent = _Sent(seq, null);
    _inFlight.add(sent);
    if (then != null) _afterReply[seq] = then;
    final load = pb.LoadDx7Patch(
      seq: Int64(seq),
      osc: 1,
      path: path,
      index: index,
    );
    if (d != null) load.drum = d;
    try {
      await backend.loadDx7Patch(load);
    } catch (e) {
      if (_disposed) return;
      _inFlight.remove(sent);
      _afterReply.remove(seq);
      onStatus?.call('Failed to load the voice: $e', error: true);
      _pumpReplays();
    }
  }

  /// What runs when the reply of an edit or a `LoadDx7Patch` comes, by
  /// its seq.
  final Map<int, void Function(pb.SoundChanged reply)> _afterReply = {};

  /// The sound's XML as the Engine holds it now, to keep it (the roll
  /// history, spec-v2 §11.9). With edits it asks for `GetSoundXml` and waits
  /// for the first `SoundXml` that comes once every edit sent before it has
  /// its reply (`SoundChanged` or `ErrorReply{edit}`): the Engine answers in
  /// order, and its own copy comes only about 1 s after an edit, so the
  /// recovery copy can be older. (The Engine echoes each `Edit`'s seq, but a
  /// `SoundXml`'s seq is 0 right after an open and doesn't move on an
  /// `ErrorReply{edit}`, so it can't be compared with [editSeq].) Edits sent
  /// while it waits are asked for again, up to 3 rounds; after that it
  /// returns the last reply and says it may miss the newest edits. Without
  /// edits it is the XML the sound opened from (null for a file, which
  /// [sourcePath] names).
  ///
  /// If the Engine can't answer (`ErrorReply{get_sound_xml}`, a failed send)
  /// it says so and returns the recovery copy. If the sound goes first (an
  /// open, a close, an Engine restart) it returns the recovery copy; the
  /// caller checks whether the sound is still open.
  ///
  /// With [fresh] it asks the Engine even without edits: a Kit's drum
  /// copy needs the writer's own elements (spec-v2 §13.0).
  Future<String?> currentXml({bool fresh = false}) async {
    String? xml;
    for (var round = 0; round < 3; round++) {
      if (!_open) return recoveryFiles.read();
      _flushDrag();
      if (!fresh && !_edited && _inFlight.isEmpty) return recoveryFiles.read();
      final target = _seq;
      final waiter = _XmlWaiter(target);
      _xmlWaiters.add(waiter);
      if (_disposed || backend.status != BackendStatus.running) {
        _xmlWaiters.remove(waiter);
        return recoveryFiles.read();
      }
      final ask = _XmlAsk(waiter);
      _xmlAsks.add(ask);
      try {
        await backend.getSoundXml();
      } catch (e) {
        _xmlWaiters.remove(waiter);
        _xmlAsks.remove(ask);
        onStatus?.call(
          "Couldn't ask for $_name as it is now ($e): kept its last copy, "
          'which can miss the edits of the last second',
          error: true,
        );
        return recoveryFiles.read();
      }
      xml = await waiter.done.future;
      // Edits sent while it waited aren't in it: ask again.
      if (!_open || _seq == target) return xml;
    }
    onStatus?.call(
      'Kept a copy of $_name that may miss the newest edits: they kept '
      'coming while it was asked for',
      error: true,
    );
    return xml;
  }

  /// [currentXml]s waiting for their `SoundXml`.
  final List<_XmlWaiter> _xmlWaiters = [];

  /// The `GetSoundXml`s sent and not answered yet, oldest first: the Engine
  /// answers them in order, with `SoundXml` or `ErrorReply{get_sound_xml}`.
  /// A `SoundXml` the Engine sends by itself (its recovery copy) can't be
  /// told from a reply, so it takes the oldest ask too: then a later
  /// refusal can end the waiter of the ask after the one it answers, which
  /// returns the recovery copy and says so.
  final List<_XmlAsk> _xmlAsks = [];

  /// A refused `GetSoundXml`: ends the waiter whose ask it answers, none
  /// for the output drums' ask ([_askDrumOutputs]). With no ask known (one
  /// taken by the Engine's own `SoundXml`) it ends every waiter.
  void _xmlRefused(String message) {
    final ask = _xmlAsks.isEmpty ? null : _xmlAsks.removeAt(0);
    if (ask != null && ask.waiter == null) return;
    final ended = ask == null
        ? List.of(_xmlWaiters)
        : [if (_xmlWaiters.contains(ask.waiter)) ask.waiter!];
    if (ended.isEmpty) return;
    onStatus?.call(
      "Couldn't get $_name as it is now ($message): kept its last copy, "
      'which can miss the edits of the last second',
      error: true,
    );
    final copy = recoveryFiles.read();
    for (final w in ended) {
      _xmlWaiters.remove(w);
      w.done.complete(copy);
    }
  }

  /// Answers the waiters whose edits all have their replies with [xml].
  void _answerXmlWaiters(String xml) {
    for (final w in List.of(_xmlWaiters)) {
      if (_inFlight.any((sent) => sent.seq <= w.target)) continue;
      _xmlWaiters.remove(w);
      w.done.complete(xml);
    }
  }

  /// Ends every waiter with the recovery copy.
  void _endXmlWaiters() {
    if (_xmlWaiters.isEmpty) return;
    final copy = recoveryFiles.read();
    for (final w in _xmlWaiters) {
      w.done.complete(copy);
    }
    _xmlWaiters.clear();
  }

  /// A drag step of Setting [name] to [v]: sent at once when no drag edit
  /// went out in the last [dragInterval], else combined with the next steps
  /// and sent when it ends (spec-v2 §5.6).
  void dragValue(String name, pb.Value v) {
    if (_opening || kitPending) return;
    final key = _full(name);
    final drag = _drag ??= _DragGroup();
    if (_pendingGroup != drag &&
        (_dragPending.isNotEmpty || _dragCables.isNotEmpty)) {
      // The last value of the drag before is still waiting: it goes out on
      // its own, so each drag edit belongs to one drag.
      _sendDrag();
    }
    _pendingGroup = drag;
    if (cables_rules.isCableKey(name)) {
      // A drag never sends a cable 0, which would delete it (spec-v2 §5.4):
      // passing 0 it takes ±1, as E42's ramps do.
      var amount = v.number.toInt();
      if (amount == 0) amount = cableAmount(name) < 0 ? -1 : 1;
      v = numberValue(amount);
      _dragCables[key] = _cableEdit(key, amount);
    } else {
      _dragPending[key] = v;
    }
    _local[key] = v;
    _notify();
    if (_dragTimer == null) _sendDragNow();
  }

  /// Ends a drag. What's still waiting goes out when the drag timer fires,
  /// so drag edits stay [dragInterval] apart; if no drag edit went out in the
  /// last [dragInterval], nothing is waiting.
  void endDrag() {
    _drag = null;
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
    final group = _pendingGroup;
    if (group != null) _seqGroup[edit.seq.toInt()] = group;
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

  /// Takes back the newest step: its old values go out as one non-drag
  /// `Edit`, so params ramp (spec-v2 §11.7). It waits until every edit sent
  /// before it is answered, so the step it takes is the newest one; during a
  /// drag it does nothing.
  Future<void> undo() => _requestReplay(back: true);

  /// Applies the newest undone step again, as [undo] waits.
  Future<void> redo() => _requestReplay(back: false);

  Future<void> _requestReplay({required bool back}) {
    if (!_open || _opening || _disposed || _drag != null) {
      return Future<void>.value();
    }
    // The drag's last value goes now; the undo waits for its reply.
    _flushDrag();
    final queued = _QueuedReplay(back);
    _queuedReplays.add(queued);
    _pumpReplays();
    return queued.done.future;
  }

  /// Sends the queued undos and redos while no edit waits for its reply.
  void _pumpReplays() {
    while (_queuedReplays.isNotEmpty && _inFlight.isEmpty) {
      final q = _queuedReplays.removeAt(0);
      q.done.complete(_sendReplay(back: q.back));
    }
  }

  /// Forgets the undos and redos waiting: their sound is going.
  void _dropQueuedReplays() {
    for (final q in _queuedReplays) {
      q.done.complete();
    }
    _queuedReplays.clear();
  }

  Future<void> _sendReplay({required bool back}) async {
    // A step moves only when its edit can go out, to the sound it was made
    // on.
    if (!_open ||
        _opening ||
        _disposed ||
        backend.status != BackendStatus.running) {
      return;
    }
    final step = back ? _undo.undo() : _undo.redo();
    if (step == null) return;
    final kit = step.kit;
    if (kit != null) {
      await _sendKit(
        back ? kit.back : kit.forward,
        replay: _Replay(step, back: back),
      );
      return;
    }
    final edit = step.edit(back: back, seq: ++_seq);
    final seq = edit.seq.toInt();
    _replaySeqs.add(seq);
    for (final sv in edit.settings) {
      _local[sv.name] = sv.value;
      _localSeq[sv.name] = seq;
    }
    _notify();
    await _sendEdit(edit, replay: _Replay(step, back: back));
  }

  /// A refused or unsent undo or redo puts its step back where it was.
  void _replayFailed(_Sent sent) {
    final replay = sent.replay;
    if (replay == null) return;
    _replaySeqs.remove(sent.seq);
    _undo.putBack(replay.step, back: replay.back);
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

  /// Sends [edit] and waits in [_inFlight] for its reply. [replay] is set
  /// for an undo or a redo. While a sound opens no edit goes: the Engine
  /// would apply it to the sound opening, and that sound's undo stack starts
  /// when it has opened.
  Future<void> _sendEdit(pb.Edit edit, {_Replay? replay}) async {
    if (_disposed || _opening || backend.status != BackendStatus.running) {
      if (replay != null) _undo.putBack(replay.step, back: replay.back);
      _afterReply.remove(edit.seq.toInt());
      return;
    }
    final sent = _Sent(edit.seq.toInt(), replay);
    _inFlight.add(sent);
    try {
      await backend.editSound(edit);
    } catch (e) {
      if (_disposed) return;
      if (_inFlight.remove(sent)) _replayFailed(sent);
      _afterReply.remove(sent.seq);
      onStatus?.call('Failed to send the edit: $e', error: true);
      _pumpReplays();
    }
  }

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

  /// Sends with [send]; whether it went out.
  Future<bool> _send(Future<void> Function() send, String what) async {
    if (_disposed || backend.status != BackendStatus.running) return false;
    try {
      await send();
      return true;
    } catch (e) {
      if (_disposed) return false;
      onStatus?.call('Failed to $what: $e', error: true);
      return false;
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
    if (_opening || kitPending) return;
    _flushDrag();
    final edit = _newEdit(drag: false);
    final full = _full(key);
    edit.cables.add(_cableEdit(full, cableAmount(key), polarity: polarity));
    _localSeq[full] = edit.seq.toInt();
    _local[full] = numberValue(cableAmount(key));
    _notify();
    await _sendEdit(edit);
  }

  /// Deletes cable [key]: amount 0 (spec-v2 §5.4).
  Future<void> deleteCable(String key) async {
    if (_editingCable == key) _editingCable = null;
    await setValue(key, numberValue(0));
  }

  // ---- The drum list (spec-v2 §13.0, §13.1) ----

  /// The drum Add puts a new one after: the shown drum, or the last with
  /// Kit FX shown.
  int get _addAfter => drum ?? _drums.length - 1;

  /// Whether the list can change now: a Kit, no list change waiting, no
  /// sound opening.
  bool get canEditKit => isKit && !_opening && !kitPending;

  /// Add, from a sample: the firmware's new drum, a sample drum with no
  /// sample yet, after the shown drum, then the sample browser on it.
  Future<void> addSampleDrum() {
    final after = _addAfter;
    return _sendKit(
      pb.EditKit(addDrum: pb.AddDrum(after: after)),
      then: (k) {
        onStatus?.call(
          'Added ${_nameIn(k, after + 1)} on ${drumNoteName(after + 1)}: '
          'choose its sample',
        );
        // The browser, on the new drum (spec-v2 §13.0).
        if (backend.capabilities.contains(Capabilities.samples)) {
          samples.openBrowser();
        }
      },
    );
  }

  /// Add, a synth drum: the firmware's new drum with its oscillators
  /// playing [kSynthDrumOscType], one undo step.
  Future<void> addSynthDrum() {
    final after = _addAfter;
    return _sendKit(
      pb.EditKit(addDrum: pb.AddDrum(after: after)),
      then: (k) {
        final i = after + 1;
        // Part of the list change: undo removes the drum, and the redo
        // adds back the element the undo removed, type and all.
        final edit = _newEdit(drag: false);
        _addTo(
          edit,
          'soundSources.$i.osc1.type',
          pb.Value(text: kSynthDrumOscType),
        );
        _kitFollowSeqs.add(edit.seq.toInt());
        unawaited(_sendEdit(edit));
        onStatus?.call(
          'Added ${_nameIn(k, i)} on ${drumNoteName(i)}: a synth drum',
        );
      },
    );
  }

  /// Add, a copy of the shown drum, after it: its element from the Kit as
  /// the Engine holds it now, under a name no other drum has (`add_drum`
  /// doesn't check names, E52).
  Future<void> copyDrum() async {
    final i = drum;
    if (i == null || isOutputDrum(i) || !canEditKit) return;
    final kitGeneration = _kitGeneration;
    final soundGeneration = _soundGeneration;
    final from = drumName(i);
    final xml = await currentXml(fresh: true);
    if (_disposed ||
        xml == null ||
        !isKit ||
        kitGeneration != _kitGeneration ||
        soundGeneration != _soundGeneration) {
      return;
    }
    final element = drumElementAt(xml, i);
    if (element == null) {
      onStatus?.call(
        "Couldn't copy $from: it isn't in the Kit's file",
        error: true,
      );
      return;
    }
    final name = freeDrumName(from, [
      for (var j = 0; j < _drums.length; j++) drumName(j),
    ]);
    await _sendKit(
      pb.EditKit(
        addDrum: pb.AddDrum(after: i, xml: withDrumName(element, name)),
      ),
      then: (_) => onStatus?.call(
        'Added $name on ${drumNoteName(i + 1)}, a copy of $from',
      ),
    );
  }

  /// Removes the shown drum. A Kit keeps at least one drum.
  Future<void> removeDrum() {
    final i = drum;
    if (i == null || _drums.length <= 1) return Future<void>.value();
    final name = drumName(i);
    return _sendKit(
      pb.EditKit(removeDrum: pb.RemoveDrum(index: i)),
      then: (_) => onStatus?.call(
        'Removed $name. Undo puts it back. The drums after it move down a '
        'note.',
      ),
    );
  }

  /// Moves the shown drum [by] places (-1 up a note, 1 down).
  Future<void> moveDrum(int by) {
    final i = drum;
    if (i == null) return Future<void>.value();
    final to = i + by;
    if (to < 0 || to >= _drums.length) return Future<void>.value();
    final name = drumName(i);
    return _sendKit(
      pb.EditKit(
        moveDrum: pb.MoveDrum(fromIndex: i, toIndex: to),
      ),
      then: (_) => onStatus?.call('Moved $name to ${drumNoteName(to)}'),
    );
  }

  /// Why [name] can't be drum [i]'s name, or null: a drum's name refuses
  /// another drum's in any case, as the firmware's rename does.
  String? drumNameError(int i, String name) {
    final n = name.trim();
    if (n.isEmpty) return 'Give the drum a name';
    for (var j = 0; j < _drums.length; j++) {
      if (j != i && drumName(j).toUpperCase() == n.toUpperCase()) {
        return 'Another drum is called ${drumName(j)}';
      }
    }
    return null;
  }

  /// Renames the shown drum: its Setting `soundSources.<i>.name`, an edit
  /// and one undo step.
  Future<void> renameDrum(String name) async {
    final i = drum;
    if (i == null || isOutputDrum(i) || drumNameError(i, name) != null) return;
    if (name.trim() == drumName(i)) return;
    await setValue('name', pb.Value(text: name.trim()));
  }

  String _nameIn(pb.KitChanged k, int i) => i >= 0 && i < k.drums.length
      ? (k.values
                .where((v) => v.name == 'soundSources.$i.name')
                .firstOrNull
                ?.value
                .text ??
            k.drums[i].name)
      : '';

  /// Slices card WAV [path] into the one-drum Kit's drums (spec-v2 §13.6):
  /// [count] equal slices, or the manual [points] (start frame,
  /// transpose). One undo step, as a list change: `KitChanged` (then
  /// [then] runs) or `ErrorReply{slice_sample}`, which changes nothing.
  Future<void> sliceSample(
    String path, {
    int count = 0,
    List<(int, int)> points = const [],
    void Function(pb.KitChanged changed)? then,
  }) async {
    if (!canEditKit || drumCount != 1) return;
    final n = count > 0 ? count : points.length;
    await _sendKit(
      // A placeholder: the step's redo comes with its undo's reply.
      pb.EditKit(),
      slice: pb.SliceSample(
        path: path,
        count: count,
        points: [
          for (final (start, transpose) in points)
            pb.SlicePoint(start: start, transpose: transpose),
        ],
      ),
      then: (k) {
        onStatus?.call(
          'Sliced into $n drums, ${drumNoteName(0)} to '
          '${drumNoteName(k.drums.length - 1)}. One undo puts the drum back.',
        );
        then?.call(k);
      },
    );
  }

  /// Sends list change [k]: one at a time, while no sound opens; the
  /// `Edit`s wait until its reply (spec-v2 §13.1). [replay] is set for an
  /// undo or a redo; [then] runs on its `KitChanged`.
  Future<void> _sendKit(
    pb.EditKit k, {
    _Replay? replay,
    void Function(pb.KitChanged changed)? then,
    pb.SliceSample? slice,
  }) async {
    if (_disposed ||
        !isKit ||
        _opening ||
        (replay == null && kitPending) ||
        backend.status != BackendStatus.running) {
      if (replay != null) _undo.putBack(replay.step, back: replay.back);
      return;
    }
    _flushDrag();
    final sent = _Sent(
      ++_seq,
      replay,
      kit: k,
      then: then,
      slice: slice != null,
    );
    if (replay != null) _replaySeqs.add(sent.seq);
    _inFlight.add(sent);
    _notify();
    try {
      await backend.send(
        slice != null
            ? pb.ToEngine(sliceSample: slice)
            : pb.ToEngine(editKit: k),
      );
    } catch (e) {
      if (_disposed) return;
      if (_inFlight.remove(sent)) _replayFailed(sent);
      onStatus?.call(
        slice != null
            ? 'Failed to slice: $e'
            : 'Failed to change the drums: $e',
        error: true,
      );
      _notify();
      _pumpReplays();
    }
  }

  /// A list change's reply (spec-v2 §13.1): the whole Kit under its new
  /// names replaces what the model holds, the sound is Edited, and the
  /// change is one undo step (an undo's or a redo's updates its step).
  /// Reads the output drums' outputs from Kit [xml] (spec-v2 §13.1), if its
  /// drums are [_drums] (the Engine answers in order, so a `SoundXml` is
  /// the Kit as the last reply left it). Returns whether they changed.
  bool _readDrumOutputs(String xml) {
    if (!isKit || !_drums.any((d) => d.kind != 'sound')) return false;
    final elements = drumElements(xml).toList();
    if (elements.length != _drums.length) return false;
    final outputs = <int, DrumOutput>{};
    for (var i = 0; i < elements.length; i++) {
      final o = drumOutputOf(elements[i]);
      final kind = o == null ? 'sound' : (o.gate ? 'gate' : 'midi');
      if (kind != _drums[i].kind) return false;
      if (o != null) outputs[i] = o;
    }
    if (mapEquals(outputs, _drumOutputs)) return false;
    _drumOutputs = Map.unmodifiable(outputs);
    return true;
  }

  /// Asks the Engine for the Kit's XML when it has an output drum, whose
  /// output the `Drum` message doesn't carry: [_readDrumOutputs] reads the
  /// `SoundXml` that answers.
  void _askDrumOutputs() {
    if (!isKit || !_drums.any((d) => d.kind != 'sound')) return;
    _askXml();
  }

  /// Sends a `GetSoundXml` no [currentXml] waits for: its `SoundXml` is the
  /// recovery copy and the output drums' outputs.
  void _askXml() {
    if (_disposed || backend.status != BackendStatus.running) return;
    final ask = _XmlAsk(null);
    _xmlAsks.add(ask);
    unawaited(
      backend.getSoundXml().catchError((Object _) {
        _xmlAsks.remove(ask);
      }),
    );
  }

  void _onKitChanged(pb.KitChanged k, _Sent? sent) {
    if (!isKit) return;
    _kitGeneration++;
    _drums = List.unmodifiable(k.drums);
    // Drum indexes moved: the outputs come again with the Kit's XML.
    _drumOutputs = const {};
    _askDrumOutputs();
    _values
      ..clear()
      ..addEntries(k.values.map((v) => MapEntry(v.name, v.value)));
    _cables
      ..clear()
      ..addAll(k.cables);
    _hidden
      ..clear()
      ..addEntries(k.hidden.map((h) => MapEntry(h.name, h.reason)));
    _options
      ..clear()
      ..addEntries(
        k.options.map((o) => MapEntry(o.name, List.unmodifiable(o.choices))),
      );
    // Every edit before it has its reply (queue order), and none went
    // after it.
    _local.clear();
    _localSeq.clear();
    _clearSelection();
    _edited = true;
    final r = _recovery;
    if (r != null && !r.edited) _setRecovery(r.copyWith(edited: true));
    final change = sent?.kit;
    if (change != null) {
      _target = _drumAfter(change, k.drums.length);
      final replay = sent!.replay;
      if (replay != null) {
        _replaySeqs.remove(sent.seq);
        _updateKitStep(replay, change, k);
      } else {
        // A slice's undo is set_drums of the drum it replaced; its redo
        // comes with that undo's reply (spec-v2 §13.6: never a fresh
        // SliceSample), so the forward way is a placeholder till then.
        _undo.push(
          UndoStep()
            ..kit = KitStep(
              forward: change,
              back: sent.slice ? _setBack(k) : _inverse(change, k),
            ),
        );
      }
    }
    if (_target >= _drums.length) _target = _drums.length - 1;
    sent?.then?.call(k);
  }

  /// The drum to show after list change [k]: the one it added or moved, or
  /// the one now in a removed drum's place.
  static int _drumAfter(pb.EditKit k, int count) => switch (k.whichChange()) {
    pb.EditKit_Change.addDrum => k.addDrum.after + 1,
    pb.EditKit_Change.removeDrum =>
      k.removeDrum.index < count ? k.removeDrum.index : count - 1,
    pb.EditKit_Change.moveDrum => k.moveDrum.toIndex,
    pb.EditKit_Change.setDrums => 0,
    pb.EditKit_Change.notSet => 0,
  };

  /// The undo of list change [k], answered by [reply]. The undo of a remove
  /// puts back the element it removed, selected as it was (E52): the Kit
  /// comes back byte for byte.
  static pb.EditKit _inverse(pb.EditKit k, pb.KitChanged reply) =>
      switch (k.whichChange()) {
        pb.EditKit_Change.addDrum => pb.EditKit(
          removeDrum: pb.RemoveDrum(index: k.addDrum.after + 1),
        ),
        pb.EditKit_Change.removeDrum => _putBack(
          k.removeDrum.index,
          reply,
          selected: true,
        ),
        pb.EditKit_Change.moveDrum => pb.EditKit(
          moveDrum: pb.MoveDrum(
            fromIndex: k.moveDrum.toIndex,
            toIndex: k.moveDrum.fromIndex,
          ),
        ),
        pb.EditKit_Change.setDrums => _setBack(reply),
        pb.EditKit_Change.notSet => k,
      };

  /// `set_drums` of every element [reply] removed, the one it marks as the
  /// selected drum selected (E58): the undo of a slice or a `set_drums`.
  static pb.EditKit _setBack(pb.KitChanged reply) {
    final selected = reply.removedSelected.indexOf(true);
    return pb.EditKit(
      setDrums: selected < 0
          ? pb.SetDrums(xml: reply.removedXml)
          : pb.SetDrums(xml: reply.removedXml, selected: selected),
    );
  }

  /// `add_drum` of the element [reply] removed from place [index]. Only the
  /// undo of a remove passes its selection back ([selected]); a redo of an
  /// add never sets it (E52).
  static pb.EditKit _putBack(
    int index,
    pb.KitChanged reply, {
    required bool selected,
  }) => pb.EditKit(
    addDrum: pb.AddDrum(
      after: index - 1,
      xml: reply.removedXml.firstOrNull ?? '',
      selected: selected && (reply.removedSelected.firstOrNull ?? false),
    ),
  );

  /// An undo or a redo of a list change came back: a remove it made gives
  /// the other way its element (the redo of an add then adds the very drum
  /// the undo removed).
  static void _updateKitStep(_Replay replay, pb.EditKit sent, pb.KitChanged k) {
    final step = replay.step.kit;
    if (step != null && sent.hasSetDrums()) {
      // Each way of a set_drums gives the other the drums it replaced.
      if (replay.back) {
        step.forward = _setBack(k);
      } else {
        step.back = _setBack(k);
      }
      return;
    }
    if (step == null || !sent.hasRemoveDrum()) return;
    final index = sent.removeDrum.index;
    if (replay.back) {
      // The undo of an add: its redo adds the removed element.
      step.forward = _putBack(index, k, selected: false);
    } else {
      // The redo of a remove: its undo puts this element back.
      step.back = _putBack(index, k, selected: true);
    }
  }

  // ---- Replies ----

  /// Takes one message from the Engine; the editor's change this model.
  void handleEvent(pb.FromEngine msg) {
    if (_disposed) return;
    _hiddenView = null;
    _cablesView = null;
    switch (msg.whichKind()) {
      case pb.FromEngine_Kind.soundOpened:
        _onOpened(msg.soundOpened);
      case pb.FromEngine_Kind.soundChanged:
        final seq = msg.soundChanged.seq.toInt();
        _inFlight.removeWhere((x) => x.seq <= seq);
        _onChanged(msg.soundChanged);
        _runAfterReply(msg.soundChanged);
        _pumpReplays();
      case pb.FromEngine_Kind.kitChanged:
        final i = _inFlight.indexWhere((x) => x.kit != null);
        final sent = i >= 0 ? _inFlight.removeAt(i) : null;
        _onKitChanged(msg.kitChanged, sent);
        _pumpReplays();
      case pb.FromEngine_Kind.folderListing:
      case pb.FromEngine_Kind.waveform:
      case pb.FromEngine_Kind.sampleImported:
        samples.handleEvent(msg);
        return;
      case pb.FromEngine_Kind.dx7Bank:
        dx7.handleEvent(msg);
        return;
      case pb.FromEngine_Kind.soundXml:
        // The recovery copy (spec-v2 §11.8); one for a sound since closed
        // isn't kept.
        if (_open && _recovery != null) recoveryFiles.write(msg.soundXml.xml);
        if (_xmlAsks.isNotEmpty) _xmlAsks.removeAt(0);
        final outputs = _readDrumOutputs(msg.soundXml.xml);
        _answerXmlWaiters(msg.soundXml.xml);
        if (outputs) _notify();
        return;
      case pb.FromEngine_Kind.error:
        switch (msg.error.answers) {
          case pb.ToEngine_Kind.openSound:
            // It answers the oldest open waiting.
            if (_pendingOpens.isNotEmpty) _pendingOpens.removeAt(0);
          case pb.ToEngine_Kind.edit:
          case pb.ToEngine_Kind.loadDx7Patch:
            _local.clear();
            _localSeq.clear();
            // It answers the oldest edit waiting (the Engine answers in
            // order); a load refused changed nothing.
            final i = _inFlight.indexWhere((x) => x.kit == null);
            if (i >= 0) {
              final sent = _inFlight.removeAt(i);
              _afterReply.remove(sent.seq);
              _replayFailed(sent);
            }
            if (msg.error.answers == pb.ToEngine_Kind.loadDx7Patch) {
              onStatus?.call(
                "Couldn't load the voice: ${msg.error.message}",
                error: true,
              );
            }
            _pumpReplays();
          case pb.ToEngine_Kind.editKit:
          case pb.ToEngine_Kind.sliceSample:
            // The oldest list change (or slice) waiting: refused, it
            // changed nothing.
            final i = _inFlight.indexWhere((x) => x.kit != null);
            if (i >= 0) _replayFailed(_inFlight.removeAt(i));
            if (msg.error.answers == pb.ToEngine_Kind.sliceSample) {
              onStatus?.call(
                "Couldn't slice: ${msg.error.message}",
                error: true,
              );
            }
            _pumpReplays();
          case pb.ToEngine_Kind.getSoundXml:
            _xmlRefused(msg.error.message);
            return;
          case pb.ToEngine_Kind.listFolder:
          case pb.ToEngine_Kind.getWaveform:
          case pb.ToEngine_Kind.importSample:
            samples.handleEvent(msg);
            return;
          case pb.ToEngine_Kind.listDx7Bank:
            dx7.handleEvent(msg);
            return;
          default:
            return;
        }
      default:
        return;
    }
    _notify();
  }

  void _onOpened(pb.SoundOpened o) {
    // The Engine dropping the open sound answers no open (spec-v2 §10.3).
    if (o.engineInitiated) {
      _onDropped(o);
      return;
    }
    final opening = _pendingOpens.firstOrNull;
    if (opening != null) _pendingOpens.removeAt(0);
    // Closed before its reply came: the Engine closes it next.
    if (opening != null && opening.cancelled) return;
    final restore = opening?.restore;
    if (!o.ok) {
      onStatus?.call(
        restore != null
            ? "Couldn't reopen the recovery copy of ${restore.name}: ${o.error}"
            : "Couldn't open ${o.name.isEmpty ? 'the sound' : o.name}: "
                  '${o.error}',
        error: true,
      );
      return;
    }
    _clear();
    _openedAtSeq = _seq;
    if (restore == null) {
      // A sound the user opened: a new stack, and a new recovery copy. A
      // reopened recovery copy keeps the Binding it came from.
      _closeChoosers();
      dx7.soundOpened();
      _fromBinding = opening?.fromBinding;
      _soundGeneration++;
      _selected = null;
      _undo.clear();
      _recoveryOpenedAt = null;
      final xml = opening?.xml;
      if (xml != null) {
        recoveryFiles.write(xml);
      } else {
        recoveryFiles.delete();
      }
      _setRecovery(
        EditorRecovery(
          name: o.name,
          sourcePath: o.sourcePath,
          edited: opening?.edited ?? false,
          template: opening?.template ?? '',
          rollNumber: opening?.rollNumber,
        ),
      );
    }
    _edited = restore?.edited ?? opening?.edited ?? false;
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
    _drums = List.unmodifiable(o.drums);
    final openedXml = opening?.xml;
    if (openedXml == null || !_readDrumOutputs(openedXml)) _askDrumOutputs();
    // A reopened Kit keeps the drum it showed; another sound shows its
    // first drum.
    if (restore == null || _target >= _drums.length) _target = 0;
    // A drum's synth mode hides behind its Sample oscillator: a Kit opens on
    // Oscillator 1, as the prototype's does.
    if (o.kind == 'kit' && _module == 'Synth mode') _module = 'Oscillator 1';
    final opened = restore == null
        ? 'Opened ${o.name}'
        : opening!.lostEdits
        ? 'Reopened ${o.name} from its file: the edits made just before the '
              'Engine stopped were lost'
        : 'Reopened ${o.name} from its recovery copy';
    final kitLine = o.kind == 'kit' && restore == null && o.warnings.isEmpty
        ? ': ${_drums.length == 1 ? '1 drum' : '${_drums.length} drums'}. '
              'MIDI note $kFirstDrumNote (${drumNoteName(0)}) plays the first.'
        : '';
    onStatus?.call(
      o.warnings.isEmpty
          ? '$opened$kitLine'
          : '$opened: ${o.warnings.join('; ')}',
    );
    opening?.onOpened?.call();
  }

  /// The Engine no longer has the sound: the editor shows none, as after
  /// [close], and nothing reopens it after a restart. The last recovery copy
  /// stays on disk (the next open replaces it), so its edits can be found.
  /// An open still waiting goes on.
  void _onDropped(pb.SoundOpened o) {
    if (!_open) {
      onStatus?.call(
        "${o.name.isEmpty ? 'The sound' : o.name} is closed: ${o.error}",
        error: true,
      );
      return;
    }
    final name = _name;
    _soundGeneration++;
    _selected = null;
    _clear();
    _fromBinding = null;
    _undo.clear();
    _recoveryOpenedAt = null;
    _setRecovery(null);
    final kept = recoveryFiles.read() != null;
    onStatus?.call(
      '$name is closed: ${o.error}'
      '${kept ? '. Its last recovery copy is at ${recoveryFiles.path}' : ''}',
      error: true,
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
    // The Not saved values (spec-v2 §15) don't make the sound Edited and are
    // no undo step: the file never holds them. Nor does a change the Engine
    // sends by itself (seq 0, spec-v2 §10.3, e.g. the reload after a Piece):
    // no edit of the user's made it, so it only updates what shows. A seq
    // from before this sound opened is treated so too: its edit was made on
    // the sound before.
    if (seq > _openedAtSeq) {
      final saved = _withoutNotSaved(c);
      final changed = saved.changes.isNotEmpty || saved.cableChanges.isNotEmpty;
      if (changed) {
        _edited = true;
        final r = _recovery;
        if (r != null && !r.edited) _setRecovery(r.copyWith(edited: true));
      }
      _recordStep(saved);
    }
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

  /// [c] without its Not saved values' changes.
  static pb.SoundChanged _withoutNotSaved(pb.SoundChanged c) {
    if (!c.changes.any((ch) => isNotSavedName(ch.name))) return c;
    return c.deepCopy()..changes.removeWhere((ch) => isNotSavedName(ch.name));
  }

  /// Runs what waits for reply [c] (and any older reply missed).
  void _runAfterReply(pb.SoundChanged c) {
    if (_afterReply.isEmpty) return;
    final seq = c.seq.toInt();
    final done = [
      for (final s in _afterReply.keys)
        if (s <= seq) s,
    ]..sort();
    for (final s in done) {
      _afterReply.remove(s)?.call(c);
    }
  }

  /// Makes [c] an undo step, or adds it to its drag's step. An undo's or a
  /// redo's reply isn't a step.
  void _recordStep(pb.SoundChanged c) {
    final seq = c.seq.toInt();
    final group = _seqGroup.remove(seq);
    if (_replaySeqs.remove(seq)) return;
    if (_kitFollowSeqs.remove(seq)) return;
    if (c.changes.isEmpty && c.cableChanges.isEmpty) return;
    final step = group?.step;
    if (step != null && _undo.holds(step)) {
      step.add(c);
      return;
    }
    final next = UndoStep()..add(c);
    group?.step = next;
    _undo.push(next);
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
    // The record is the saved file's now: a restart or a launch reopens it
    // under the file's name and path, not as unsaved edits. The copy's XML
    // goes: it is the last SoundXml, which comes about 1 s after an edit and
    // can be older than the save, so the file itself is opened instead. The
    // next edit's SoundXml writes a new copy.
    final r = _recovery;
    if (r != null) {
      recoveryFiles.delete();
      _setRecovery(r.copyWith(name: _name, sourcePath: path, edited: false));
    }
    _notify();
  }

  /// Points the sound's [fromBinding] at [path] (the app re-pointed the
  /// Binding), or forgets it with null.
  void setFromBinding(BindingOrigin? origin) {
    _fromBinding = origin;
  }

  void _setRecovery(EditorRecovery? r) {
    _recovery = r;
    onRecoveryChanged?.call();
  }

  /// Takes what `state.json` kept at launch; [reopenRecovery] opens it.
  void loadRecovery(EditorRecovery? r) {
    _recovery = r;
  }

  /// Forgets the sound, as an Engine restart does (spec-v2 §5.1). The undo
  /// stack, the recovery copy and the Binding the sound came from stay.
  void reset() {
    // The Engine that had the asks is gone.
    _xmlAsks.clear();
    samples.reset();
    dx7.reset();
    if (!_open && _pendingOpens.isEmpty) return;
    _pendingOpens.clear();
    _clear();
    _notify();
  }

  void _clear() {
    // The sound goes (a restart, another open): what is kept is the copy.
    _endXmlWaiters();
    _dragTimer?.cancel();
    _dragTimer = null;
    _dragPending.clear();
    _dragCables.clear();
    _drag = null;
    _pendingGroup = null;
    _seqGroup.clear();
    _replaySeqs.clear();
    _inFlight.clear();
    _afterReply.clear();
    _dropQueuedReplays();
    _open = false;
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
    _drums = const [];
    _drumOutputs = const {};
    _addDrumOpen = false;
    _kitFollowSeqs.clear();
    _patchingInto = null;
    _editingCable = null;
    _newCableSource = null;
  }

  /// Forgets the selected Setting and what was open under it: names that
  /// may mean another drum now.
  void _clearSelection() {
    _selected = null;
    _patchingInto = null;
    _editingCable = null;
    _newCableSource = null;
  }

  void _notify() {
    _hiddenView = null;
    _cablesView = null;
    _drumsView = null;
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _dragTimer?.cancel();
    samples.dispose();
    dx7.dispose();
    slicer.dispose();
    super.dispose();
  }
}

/// The name of MIDI [note] as the Deluge shows it, where 60 is C3 (spec-v2
/// §13.0's drum notes: note 36 is C1).
String delugeNoteName(int note) {
  const names = [
    'C',
    'C#',
    'D',
    'D#',
    'E',
    'F',
    'F#',
    'G',
    'G#',
    'A',
    'A#',
    'B',
  ];
  return '${names[note % 12]}${note ~/ 12 - 2}';
}

/// The note drum [i] plays on, as the Deluge names it (drum 0: C1).
String drumNoteName(int i) => delugeNoteName(kFirstDrumNote + i);

/// A Setup Binding: channel [channel] plays [path].
class BindingOrigin {
  const BindingOrigin(this.channel, this.path);

  final int channel;
  final String path;
}

/// One drag, from its first step to its end: its replies make one undo step
/// (spec-v2 §11.7).
class _DragGroup {
  UndoStep? step;
}

/// What an [EditorModel.open] or [EditorModel.reopenRecovery] waits for.
class _Opening {
  _Opening(
    this.name,
    this.sourcePath, {
    this.xml,
    this.template = '',
    this.rollNumber,
    this.restore,
    this.lostEdits = false,
    this.fromBinding,
    this.edited = false,
    this.onOpened,
  });

  /// The XML holds edits its file doesn't.
  final bool edited;

  /// Runs once the sound has opened.
  final void Function()? onOpened;

  /// The Setup Binding the sound is opened from (Edit on a Setup pad).
  final BindingOrigin? fromBinding;

  /// [EditorModel.close] came after it: its reply opens nothing.
  bool cancelled = false;

  /// The OpenSound's name and source path, which its `SoundOpened` echoes.
  final String name;
  final String sourcePath;

  /// A recovery reopened from its file: the edits made since have no
  /// `SoundXml` yet and are lost.
  final bool lostEdits;

  /// The XML the sound opens from, which becomes its recovery copy.
  final String? xml;
  final String template;
  final int? rollNumber;

  /// The recovery copy being opened again, or null for a new sound.
  final EditorRecovery? restore;
}

/// An undo or redo edit: its step and which way it moved.
class _Replay {
  const _Replay(this.step, {required this.back});
  final UndoStep step;
  final bool back;
}

/// An edit (or a list change) sent and not answered yet.
class _Sent {
  const _Sent(this.seq, this.replay, {this.kit, this.then, this.slice = false});
  final int seq;

  /// Set for an undo or a redo.
  final _Replay? replay;

  /// The `EditKit` sent, for a list change.
  final pb.EditKit? kit;

  /// Runs when the list change's `KitChanged` comes.
  final void Function(pb.KitChanged changed)? then;

  /// A `SliceSample` (spec-v2 §13.6), [kit] its placeholder.
  final bool slice;
}

/// A [EditorModel.currentXml] waiting for a `SoundXml` that comes once
/// every edit up to [target] (the GUI's seq) has its reply.
class _XmlWaiter {
  _XmlWaiter(this.target);
  final int target;
  final Completer<String?> done = Completer<String?>();
}

/// A `GetSoundXml` sent: for [waiter], or (null) for the output drums.
class _XmlAsk {
  _XmlAsk(this.waiter);
  final _XmlWaiter? waiter;
}

/// An undo or redo waiting for the edits before it to be answered.
class _QueuedReplay {
  _QueuedReplay(this.back);
  final bool back;
  final Completer<void> done = Completer<void>();
}
