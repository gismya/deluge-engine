import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/backend/commands.dart';
import 'package:deluge_engine_gui/model/editor_model.dart';
import 'package:deluge_engine_gui/model/recovery_copy.dart';
import 'package:deluge_engine_gui/model/piece_slots.dart';
import 'package:deluge_engine_gui/model/render_files.dart';
import 'package:deluge_engine_gui/model/save_flow.dart';
import 'package:deluge_engine_gui/model/send_flow.dart';
import 'package:deluge_engine_gui/model/sound_paths.dart';
import 'package:deluge_engine_gui/model/starting_sounds.dart';
import 'package:deluge_engine_gui/model/state_store.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:flutter/foundation.dart';

/// Top-level screen switch in the top bar (spec §8).
enum AppMode { piece, setup, editor }

/// The two views of one Piece (spec §8). Both share all view state in [AppModel].
enum PieceTab { compare, timeline }

/// State of the active card folder and its FAT32 card image (spec §3.6, §8).
enum CardState { unselected, building, ready, error }

/// How long an [AppModel.auditionSound] plays, in milliseconds.
const int kAuditionMs = 600;

/// A Position this close to a Render's length is its end (spec §6.5).
const double _kEndToleranceS = 1e-3;

/// The note an Audition plays when none is given: the first drum of a Kit
/// (note 36, spec §5), middle C otherwise.
int defaultAuditionNote(String path) =>
    path.toUpperCase().startsWith('KITS/') ? 36 : 60;

/// Central application model: owns persistent documents, view state, and
/// synchronization with the [Backend] (spec §7.3, §7.7, §8).
///
/// Plain [ChangeNotifier] with no external state-management package (spec §8).
class AppModel extends ChangeNotifier {
  AppModel({
    required this.backend,
    required this.store,
    RenderFiles? renderFiles,
    RecoveryFiles? recoveryFiles,
    Random? random,
    DateTime Function()? now,
  })  : renderFiles = renderFiles ?? MemoryRenderFiles(),
        recoveryFiles = recoveryFiles ?? MemoryRecoveryFiles(),
        _random = random ?? Random(),
        _now = now ?? DateTime.now {
    // The sample browser plays a file with v1's Audition (spec-v2 §13.2).
    editor.samples.onAudition =
        (path, ms) => unawaited(auditionSound(path, ms: ms));
    editor.slicer.onAudition = (path, ms, start, end) => unawaited(
      auditionSound(path, ms: ms, startFrame: start, endFrame: end),
    );
  }

  final Backend backend;
  final StateStore store;

  /// The Editor sound's state (spec-v2 §11.12). This model hands it the
  /// editor's messages and shows its status lines.
  late final EditorModel editor = EditorModel(
    backend: backend,
    onStatus: _editorStatus,
    recoveryFiles: recoveryFiles,
    onRecoveryChanged: _saveDocumentStateInBackground,
    now: _now,
  );

  /// Where the Editor sound's recovery copy lives (spec-v2 §11.8). In memory
  /// unless given.
  final RecoveryFiles recoveryFiles;
  final DateTime Function() _now;

  /// Save, Save as and the own-files list (spec-v2 §6.2, §11.8).
  late final SaveFlow saving = SaveFlow(this);

  /// The least time between two same-folder `SetCard`s sent when the window
  /// becomes active (spec-v2 §6.3).
  static const Duration cardRefreshInterval = Duration(seconds: 10);
  DateTime? _lastCardRefresh;

  /// A same-folder `SetCard` is under way: its `CardStatus` isn't a card
  /// change, so the card stays ready and the Setup isn't sent again.
  bool _cardRefreshing = false;

  /// A CardStatus now is a refresh, not a card change.
  bool get _cardRefreshQuiet =>
      _cardRefreshing || _cardState == CardState.ready;

  /// Send to Deluge (spec-v2 §7, §11.11).
  late final SendFlow delugeSend = SendFlow(
    backend: backend,
    editor: editor,
    onStatus: _editorStatus,
    now: _now,
  );

  /// Starting sounds: templates, rolls and the roll history (spec-v2 §8,
  /// §11.9).
  late final StartingSounds starting = StartingSounds(
    backend: backend,
    editor: editor,
    onStatus: _editorStatus,
  );

  /// Where the Render files live (spec §6.5). In memory unless given.
  final RenderFiles renderFiles;
  final Random _random;

  StreamSubscription<pb.FromEngine>? _eventsSub;
  StreamSubscription<BackendLifecycleEvent>? _lifecycleSub;
  bool _initialized = false;
  bool _disposed = false;

  // ---- Backend & Engine status ----
  BackendStatus _backendStatus = BackendStatus.stopped;
  pb.Hello? _hello;
  int _voices = 0;
  double _cpuLoad = 0.0;
  int _underruns = 0;
  FreezeInfo? _lastFreeze;
  String? _versionMismatchMessage;
  String? _lastError;
  String _statusMessage = 'Starting Engine…';

  /// A restart the Engine asked for (exit 75, spec §7.7) is under way.
  bool _restartPlanned = false;

  // ---- Card & Backend-supplied lists (spec §7.3, §7.4) ----
  String? _cardFolder;
  CardState _cardState = CardState.unselected;
  int _cardProgressDone = 0;
  int _cardProgressTotal = 0;
  String? _cardError;
  pb.Catalog _catalog = pb.Catalog();
  List<pb.GenreInfo> _genres = const [];

  // ---- Devices ----
  List<String> _audioOutputs = const [];
  List<String> _midiInputs = const [];
  String _selectedAudioOutput = '';
  List<String> _selectedMidiInputs = const [];

  /// The Deluge ports `Devices` lists, and the one Send uses ('' for Auto,
  /// spec-v2 §7.1).
  List<String> _delugePorts = const [];
  String _selectedDelugePort = '';

  // ---- Setup document & view state ----
  final Map<int, String> _setupBindings = <int, String>{};
  final Map<int, String> _channelErrors = <int, String>{};

  /// The Setup's FX song (spec §5.1): a card path, or '' for None.
  String _fxSong = '';

  /// Why the Engine couldn't apply [_fxSong], from the last `SetupApplied`.
  String? _fxSongError;
  final Map<int, DateTime> _channelActivity = <int, DateTime>{};
  int _selectedChannel = 1;

  /// The editor channel the Setup asks for (spec-v2 §5.2): 0 Auto.
  int _editorChannel = 0;

  /// The channel the Editor sound listens on, from the last `SetupApplied`
  /// (0: none), and whether it takes every channel.
  int _editorChannelApplied = 0;
  bool _editorAllChannels = false;

  /// Whether a `SetupApplied` has said where the editor plays since the
  /// Engine started.
  bool _editorChannelKnown = false;

  // ---- Piece document & shared view state (Compare + Timeline) ----
  AppMode _mode = AppMode.piece;
  PieceTab _pieceTab = PieceTab.compare;
  bool _pickerOpen = true;
  String? _genreId;
  int _seed = 12345;
  int _lengthSeconds = 60;
  final Map<String, String> _picks = <String, String>{};

  /// The XML of every XML pick the app knows, by its token (spec-v2 §9):
  /// the working picks' and those of the Renders' Recipes.
  final Map<String, pb.SoundPickXml> _xmlPicks = <String, pb.SoundPickXml>{};
  TryInPiece? _try;
  bool _autoRender = true;
  String? _selectedSlotKey;
  String _ab = 'A';
  double _playheadPositionS = 0.0;
  String? _playingWavPath;
  bool _livePlaying = false;
  String? _auditioningPath;
  Timer? _auditionTimer;

  // ---- Renders & settings ----
  int? _voiceWarningThreshold;
  final List<RenderRecord> _renders = <RenderRecord>[];
  final Map<String, pb.RenderDone> _renderDetails = <String, pb.RenderDone>{};
  final Map<String, pb.RenderProgress> _activeRenders =
      <String, pb.RenderProgress>{};
  String? _slotAId;
  String? _slotBId;
  int _nextRenderNumber = 1;
  final Map<String, _RenderRequest> _pendingRenders = <String, _RenderRequest>{};
  pb.RenderFailed? _lastRenderFailure;
  String? _lastRenderFailureSlot;

  // ---- Getters ----
  BackendStatus get backendStatus => _backendStatus;
  pb.Hello? get hello => _hello;
  int get voices => _voices;
  double get cpuLoad => _cpuLoad;
  int get underruns => _underruns;
  FreezeInfo? get lastFreeze => _lastFreeze;
  String? get versionMismatchMessage => _versionMismatchMessage;
  String? get lastError => _lastError;
  String get statusMessage => _statusMessage;

  /// The Engine is restarting because it asked to (a card change once its
  /// firmware booted), not because it failed: no freeze to show (spec §7.7).
  bool get restartPlanned => _restartPlanned;

  bool hasCapability(String cap) =>
      _hello?.capabilities.contains(cap) ?? false;

  String? get cardFolder => _cardFolder;
  CardState get cardState => _cardState;
  int get cardProgressDone => _cardProgressDone;
  int get cardProgressTotal => _cardProgressTotal;
  String? get cardError => _cardError;
  pb.Catalog get catalog => _catalog;
  List<pb.GenreInfo> get genres => _genres;

  List<String> get audioOutputs => _audioOutputs;
  List<String> get midiInputs => _midiInputs;
  String get selectedAudioOutput => _selectedAudioOutput;
  List<String> get selectedMidiInputs => _selectedMidiInputs;
  List<String> get delugePorts => _delugePorts;
  String get selectedDelugePort => _selectedDelugePort;

  /// Whether Send to Deluge shows (spec-v2 §7.1, §11.11): the Backend can
  /// send, and a Deluge port exists or one is set.
  bool get delugeSendShown =>
      hasCapability(Capabilities.sendToDeluge) &&
      (_delugePorts.isNotEmpty || _selectedDelugePort.isNotEmpty);

  Map<int, String> get setupBindings => Map.unmodifiable(_setupBindings);
  Map<int, String> get channelErrors => Map.unmodifiable(_channelErrors);
  Map<int, DateTime> get channelActivity => Map.unmodifiable(_channelActivity);

  /// The Setup's FX song, a card path such as `SONGS/MY SONG.XML`, or null
  /// for None: the blank song's Song FX (spec §5.1).
  String? get fxSong => _fxSong.isEmpty ? null : _fxSong;

  /// The Engine's error for [fxSong] from the last `SetupApplied`: the Setup
  /// plays under the blank song's Song FX instead (spec §5.1).
  String? get fxSongError => _fxSongError;
  int get selectedChannel => _selectedChannel;

  /// The editor channel the Setup asks for: 0 Auto, 1..16 a channel.
  int get editorChannel => _editorChannel;

  /// The channel the Editor sound listens on (0: none), as the Engine said.
  int get editorChannelApplied => _editorChannelApplied;

  /// Auto with an empty Setup: the Editor sound plays from every channel.
  bool get editorAllChannels => _editorAllChannels;

  /// The editor plays only from the on-screen keyboard (spec-v2 §5.2): the
  /// last `SetupApplied` gave it no channel (`editor_channel` 0). Before one
  /// arrives, all 16 channels being bound says the same.
  bool get editorKeyboardOnly => _editorChannelKnown
      ? _editorChannelApplied == 0 && !_editorAllChannels
      : _setupBindings.length >= 16;

  /// What the editor channel menu offers: Auto, and every channel with no
  /// Binding (the GUI never sends a clash).
  List<int> get editorChannelChoices => [
    0,
    for (var c = 1; c <= 16; c++)
      if (!_setupBindings.containsKey(c)) c,
  ];

  AppMode get mode => _mode;
  PieceTab get pieceTab => _pieceTab;
  bool get pickerOpen => _pickerOpen;
  String? get genreId => _genreId;
  int get seed => _seed;
  int get lengthSeconds => _lengthSeconds;
  Map<String, String> get picks => Map.unmodifiable(_picks);
  bool get autoRender => _autoRender;
  String? get selectedSlotKey => _selectedSlotKey;
  String get ab => _ab;
  double get playheadPositionS => _playheadPositionS;
  String? get playingWavPath => _playingWavPath;
  bool get livePlaying => _livePlaying;
  String? get auditioningPath => _auditioningPath;

  int? get voiceWarningThreshold => _voiceWarningThreshold;

  /// Whether a Render that needed [peakVoices] at its peak passes the
  /// voice threshold, and so may cull voices on the Deluge (spec §10).
  /// Never true until the user sets one.
  bool voicesOver(int peakVoices) {
    final limit = _voiceWarningThreshold;
    return limit != null && peakVoices > limit;
  }

  /// The line that says Renders over the threshold may cull voices on the
  /// Deluge, for [over] (each Render's id and peak), or null for none.
  String? voiceWarningText(List<(String, int)> over) {
    final limit = _voiceWarningThreshold;
    if (limit == null || over.isEmpty) return null;
    final names = over.map((r) => renderLabel(r.$1)).join(' and ');
    final peaks = over.map((r) => '${r.$2}').join(' and ');
    return over.length == 1
        ? '$names peaks at $peaks voices, over your threshold of $limit: '
              'it may cull voices on the Deluge.'
        : '$names peak at $peaks voices, over your threshold of $limit: '
              'they may cull voices on the Deluge.';
  }
  List<RenderRecord> get renders => List.unmodifiable(_renders);
  Map<String, pb.RenderDone> get renderDetails =>
      Map.unmodifiable(_renderDetails);
  Map<String, pb.RenderProgress> get activeRenders =>
      Map.unmodifiable(_activeRenders);
  String? get slotAId => _slotAId;
  String? get slotBId => _slotBId;

  /// The last render that failed, until the next render starts.
  pb.RenderFailed? get lastRenderFailure => _lastRenderFailure;

  /// The slot ('A' or 'B') [lastRenderFailure] was meant for.
  String? get lastRenderFailureSlot => _lastRenderFailureSlot;

  /// The rows of the Piece's genre.
  List<PieceSlot> get slots => slotsOf(activeGenre);

  /// The selected row: the one the picker fills. The first row when none is.
  PieceSlot? get selectedSlot {
    final all = slots;
    if (all.isEmpty) return null;
    for (final s in all) {
      if (s.key == _selectedSlotKey) return s;
    }
    return all.first;
  }

  RenderRecord? _record(String? id) {
    if (id == null) return null;
    for (final r in _renders) {
      if (r.id == id) return r;
    }
    return null;
  }

  RenderRecord? get slotA => _record(_slotAId);
  RenderRecord? get slotB => _record(_slotBId);
  pb.RenderDone? get slotADone => _renderDetails[_slotAId];
  pb.RenderDone? get slotBDone => _renderDetails[_slotBId];

  /// The Render A/B chooses: the one play plays.
  pb.RenderDone? get activeRender => _ab == 'A' ? slotADone : slotBDone;

  /// Whether A plays the working Piece's genre. Right after a genre change,
  /// until the new genre's first Render lands, it doesn't.
  bool get slotAMatchesGenre => slotADone?.recipe.genre == _genreId;

  /// A's Sound picks by row key, or null without A or when A is another
  /// genre: then its `part:N`/`lane:N` keys name other rows.
  Map<String, String>? get slotAPicks {
    final done = slotADone;
    if (done == null || !slotAMatchesGenre) return null;
    return picksOf(done.recipe);
  }

  /// The rows whose working pick differs from A's.
  List<String> get differingSlotKeys => [
        for (final s in differingSlots(slots, slotAPicks, _picks)) s.key,
      ];

  /// Whether a render of the working Piece is under way.
  bool get rendering => _pendingRenders.isNotEmpty;

  /// The slot the newest pending render will fill when it lands, as
  /// [_onRenderDone] chooses: A when there's no A of its genre and no older
  /// pending render of that genre (which is meant for A), else B. Null when
  /// none runs.
  String? get renderingInto {
    if (_pendingRenders.isEmpty) return null;
    return _slotFor(_pendingRenders.keys.last);
  }

  /// The slot pending render [id] fills when it lands, as [_onRenderDone]
  /// chooses.
  String _slotFor(String id) {
    final genre = _pendingRenders[id]!.genre;
    if (slotADone?.recipe.genre == genre) return 'B';
    final older = _pendingRenders.entries.takeWhile((e) => e.key != id);
    return older.any((e) => e.value.genre == genre) ? 'B' : 'A';
  }

  /// What Render slot [ab] ('A' or 'B') shows besides its Render: the
  /// newest render under way when it fills [ab], else the last failed render
  /// when it was meant for [ab]. Compare and Timeline both read it.
  SlotStatus slotStatus(String ab) {
    final progress = renderProgress;
    if (progress != null && renderingInto == ab) {
      return SlotStatus._(progress: progress);
    }
    final failed = _lastRenderFailure;
    if (failed != null && _lastRenderFailureSlot == ab) {
      return SlotStatus._(failure: failed);
    }
    return SlotStatus.idle;
  }

  /// The newest pending render's progress, 0 to 1, or null when none runs.
  double? get renderProgress {
    if (_pendingRenders.isEmpty) return null;
    final p = _activeRenders[_pendingRenders.keys.last];
    if (p == null || p.totalS <= 0) return 0;
    return (p.doneS / p.totalS).clamp(0.0, 1.0);
  }

  /// Whether B doesn't play the working Piece: no B, or other picks.
  bool get bOutOfDate {
    final b = slotBDone;
    if (b == null) return true;
    if (b.recipe.genre != _genreId || b.recipe.seed != _seed) return true;
    final played = picksOf(b.recipe);
    return _picks.entries.any((e) => played[e.key] != e.value);
  }

  /// The Recipe as played by the newest Render of the working Piece, for the
  /// tempo and key in the Piece bar.
  pb.Recipe? get playedRecipe {
    for (final done in [slotBDone, slotADone]) {
      if (done != null &&
          done.recipe.genre == _genreId &&
          done.recipe.seed == _seed) {
        return done.recipe;
      }
    }
    return null;
  }

  pb.GenreInfo? get activeGenre {
    if (_genres.isEmpty) return null;
    if (_genreId != null) {
      for (final g in _genres) {
        if (g.id == _genreId) return g;
      }
    }
    return _genres.first;
  }

  /// Loads `state.json`, subscribes to [backend], and starts the Backend.
  Future<void> init() async {
    if (_initialized || _disposed) return;
    _initialized = true;

    final saved = await store.load();
    if (saved != null) {
      _cardFolder = saved.cardFolder;
      _setupBindings
        ..clear()
        ..addAll(saved.setupBindings);
      _fxSong = saved.fxSong ?? '';
      _editorChannel = _setupBindings.containsKey(saved.editorChannel)
          ? 0
          : saved.editorChannel;
      _genreId = saved.genreId;
      _seed = saved.seed;
      _lengthSeconds = saved.lengthSeconds;
      _picks
        ..clear()
        ..addAll(saved.picks);
      _xmlPicks.addAll(saved.xmlPicks);
      _autoRender = saved.autoRender;
      _selectedAudioOutput = saved.audioOutput;
      _selectedMidiInputs = List<String>.of(saved.midiInputs);
      _selectedDelugePort = saved.delugePort;
      _voiceWarningThreshold = saved.voiceWarningThreshold;
      _renders
        ..clear()
        ..addAll(saved.renders);
      _slotAId = saved.slotAId;
      _slotBId = saved.slotBId;
      saving.own = saved.ownFiles;
      editor.loadRecovery(saved.editorRecovery);
      _loadRenderDetails();
    }

    _eventsSub = backend.events.listen(_onBackendEvent);
    _lifecycleSub = backend.lifecycle.listen(_onLifecycleEvent);
    _backendStatus = backend.status;
    notifyListeners();

    await backend.start();
  }

  void _onLifecycleEvent(BackendLifecycleEvent event) {
    if (_disposed) return;
    _backendStatus = event.status;
    if (event.freeze != null) {
      _lastFreeze = event.freeze;
    }
    _restartPlanned = event.planned && event.status == BackendStatus.restarting;

    switch (event.status) {
      case BackendStatus.starting:
        _statusMessage = 'Starting Engine…';
      case BackendStatus.running:
        _hello = backend.hello;
        _versionMismatchMessage = null;
        if (event.planned) {
          _statusMessage = 'Engine restarted. Loading the card…';
        } else if (event.isRestart) {
          _statusMessage = 'Engine restarted. Restoring card and Setup…';
        } else {
          _statusMessage =
              _cardFolder == null ? 'Choose a card folder' : 'Engine ready';
        }
        unawaited(_syncSessionToBackend());
      case BackendStatus.restarting:
        _dropEngineSession(failed: !event.planned);
        if (event.planned) {
          // serve exited 75 to boot again on another card: not a failure.
          _statusMessage = 'Restarting the Engine to load the card…';
        } else {
          final code = _lastFreeze?.code ?? 'unknown';
          _lastError = 'Engine froze: ${_lastFreeze?.summary ?? code}';
          _statusMessage =
              'Engine froze ($code). Restarting and reloading your Setup…';
        }
      case BackendStatus.crashed:
        _dropEngineSession(failed: true);
        final code = _lastFreeze?.code ?? 'unknown';
        _lastError = 'Engine froze: ${_lastFreeze?.summary ?? code}';
        _statusMessage =
            'Engine stopped after repeated freezes ($code). Tap Restart to try again.';
      case BackendStatus.versionMismatch:
        _versionMismatchMessage =
            event.errorMessage ?? backend.versionMismatchMessage;
        _lastError = _versionMismatchMessage;
        _statusMessage = _versionMismatchMessage ?? 'Protocol version mismatch';
      case BackendStatus.error:
        _lastError = event.errorMessage ?? backend.errorMessage;
        _statusMessage = _lastError ?? 'Engine error';
      case BackendStatus.stopped:
        _dropEngineSession(failed: false, dropRenders: false);
        _statusMessage = 'Engine stopped';
    }
    notifyListeners();
  }

  /// The Engine went away (a restart, a crash, a stop): it keeps nothing
  /// (spec-v2 §5.1), so whatever waits on a reply from it ends and what it
  /// played stops. [failed]: it froze, crashed or exited, not a planned
  /// restart or a stop, so a recovery copy opened just before is blamed. A
  /// stop keeps the renders ([dropRenders] false).
  void _dropEngineSession({required bool failed, bool dropRenders = true}) {
    _endAudition();
    saving.abandon();
    _cardRefreshing = false;
    if (failed) editor.engineFailed();
    // The editor opens its recovery copy again once the card is ready.
    editor.reset();
    delugeSend.abandon();
    // A roll in flight gets no reply across a restart (spec-v2 §10.5).
    starting.abandon();
    _editorChannelKnown = false;
    _voices = 0;
    _playingWavPath = null;
    _livePlaying = false;
    if (dropRenders) {
      _activeRenders.clear();
      _dropPendingRenders();
    }
  }

  Future<void> _syncSessionToBackend() async {
    if (_disposed || _backendStatus != BackendStatus.running) return;
    try {
      await backend.setDevices(
        audioOutput: _selectedAudioOutput,
        midiInputs: _selectedMidiInputs,
        delugePort: _selectedDelugePort,
      );
      final folder = _cardFolder;
      if (folder != null && folder.isNotEmpty) {
        _cardState = CardState.building;
        _cardProgressDone = 0;
        _cardProgressTotal = 0;
        _cardError = null;
        notifyListeners();
        await backend.setCard(folder);
      }
    } catch (e) {
      if (_disposed) return;
      _lastError = 'Failed to sync with Engine: $e';
      notifyListeners();
    }
  }

  void _onBackendEvent(pb.FromEngine msg) {
    if (_disposed) return;
    switch (msg.whichKind()) {
      case pb.FromEngine_Kind.hello:
        _hello = msg.hello;
      case pb.FromEngine_Kind.heartbeat:
        _voices = msg.heartbeat.voices;
        _cpuLoad = msg.heartbeat.cpuLoad;
        _underruns = msg.heartbeat.underruns.toInt();
      case pb.FromEngine_Kind.cardStatus:
        final cs = msg.cardStatus;
        switch (cs.whichState()) {
          // While the card is ready, a CardStatus is a refresh of the same
          // folder (the window-active SetCard, or the Engine's own after a
          // save, spec-v2 §6.1 step 5): no card change. A new card sets the
          // card to building before its SetCard goes out.
          case pb.CardStatus_State.progress when _cardRefreshQuiet:
            break;
          case pb.CardStatus_State.ready when _cardRefreshQuiet:
            _cardRefreshing = false;
            // A save or an import may have added files.
            editor.samples.cardChanged(newCard: false);
          case pb.CardStatus_State.error when _cardRefreshQuiet:
            // The live Engine plays on with the image it booted on.
            _cardRefreshing = false;
            _lastError = "Couldn't refresh the card: ${cs.error.text}";
            _statusMessage = _lastError!;
          case pb.CardStatus_State.progress:
            _cardState = CardState.building;
            _cardProgressDone = cs.progress.done;
            _cardProgressTotal = cs.progress.total;
            _cardError = null;
            _statusMessage = cs.progress.total > 0
                ? 'Building card image (${cs.progress.done}/${cs.progress.total})…'
                : 'Building card image…';
          case pb.CardStatus_State.ready:
            _cardState = CardState.ready;
            editor.samples.cardChanged(newCard: true);
            editor.dx7.cardChanged();
            // The card's Catalog is new: the window-active SetCard waits
            // its interval from here.
            _lastCardRefresh = _now();
            _cardError = null;
            _statusMessage = 'Engine ready';
            // With the editor, always: SetupApplied says where it plays.
            // Then the editor's recovery copy, if it has one (spec-v2 §5.7).
            if (hasCapability(Capabilities.editor)) {
              unawaited(_sendCurrentSetup().then((_) => editor.reopenRecovery()));
            } else if (_setupBindings.isNotEmpty ||
                _fxSong.isNotEmpty ||
                _editorChannel != 0) {
              unawaited(_sendCurrentSetup());
            }
          case pb.CardStatus_State.error:
            _cardState = CardState.error;
            _cardError = cs.error.text;
            _lastError = cs.error.text;
            _statusMessage = 'Card error: ${cs.error.text}';
          case pb.CardStatus_State.notSet:
            break;
        }
      case pb.FromEngine_Kind.catalog:
        _catalog = msg.catalog;
        // A refresh ends with its Catalog, even one a newer refresh cut
        // short (its ready never came).
        _cardRefreshing = false;
      case pb.FromEngine_Kind.genres:
        _genres = List<pb.GenreInfo>.unmodifiable(msg.genres.genres);
        if (_genreId == null && _genres.isNotEmpty) {
          _genreId = _genres.first.id;
        }
      case pb.FromEngine_Kind.setupApplied:
        _channelErrors.clear();
        for (final r in msg.setupApplied.results) {
          if (!r.ok) {
            _channelErrors[r.channel] = r.error.isNotEmpty
                ? r.error
                : 'The preset failed to load';
          }
        }
        _editorChannelApplied = msg.setupApplied.editorChannel;
        _editorAllChannels = msg.setupApplied.editorAllChannels;
        _editorChannelKnown = true;
        final fx = msg.setupApplied.fxSongResult;
        _fxSongError = !msg.setupApplied.hasFxSongResult() || fx.ok
            ? null
            : (fx.error.isNotEmpty ? fx.error : "The song couldn't be read");
      case pb.FromEngine_Kind.midiActivity:
        _channelActivity[msg.midiActivity.channel] = DateTime.now();
      case pb.FromEngine_Kind.devices:
        _audioOutputs =
            List<String>.unmodifiable(msg.devices.audioOutputs);
        _midiInputs = List<String>.unmodifiable(msg.devices.midiInputs);
        _delugePorts = List<String>.unmodifiable(msg.devices.delugePorts);
      case pb.FromEngine_Kind.freeze_9:
        final f = msg.freeze_9;
        _lastFreeze = FreezeInfo(
          code: f.code.isEmpty ? 'FREEZE' : f.code,
          message: f.message,
          loaded: f.loaded,
          timestamp: DateTime.now(),
        );
      case pb.FromEngine_Kind.renderProgress:
        if (_pendingRenders.containsKey(msg.renderProgress.id)) {
          _activeRenders[msg.renderProgress.id] = msg.renderProgress;
        }
      case pb.FromEngine_Kind.renderDone:
        _onRenderDone(msg.renderDone);
      case pb.FromEngine_Kind.renderFailed:
        final rf = msg.renderFailed;
        _activeRenders.remove(rf.id);
        if (_pendingRenders.containsKey(rf.id)) {
          _lastRenderFailureSlot = _slotFor(rf.id);
          _pendingRenders.remove(rf.id);
          _promoteLoneB();
          _lastRenderFailure = rf;
          final code = rf.freezeCode.isNotEmpty ? ' (${rf.freezeCode})' : '';
          _lastError = 'Render failed$code: ${rf.error}';
          _statusMessage = _lastError!;
          _tryEnded(rf.id, failure: _lastError);
        }
      case pb.FromEngine_Kind.position:
        // Only the file asked for: a late Position of the last one, or one
        // after Stop, doesn't move the playhead.
        if (_playingWavPath != null &&
            msg.position.wavPath == _playingWavPath) {
          _playheadPositionS = msg.position.timeS;
          // The player sends one last Position at the length and then stays
          // quiet (spec §6.5): play has ended.
          final length = _durationOf(_playingWavPath!);
          if (length != null && msg.position.timeS >= length - _kEndToleranceS) {
            _playingWavPath = null;
            _statusMessage = 'Stopped at the end';
            unawaited(backend.stopPlayback().catchError((Object _) {}));
          }
        }
      case pb.FromEngine_Kind.error:
        final answers = msg.error.answers;
        if (answers == pb.ToEngine_Kind.listFolder ||
            answers == pb.ToEngine_Kind.getWaveform ||
            answers == pb.ToEngine_Kind.listDx7Bank) {
          // The browser and the sample panel say so where they show it.
          editor.handleEvent(msg);
          break;
        }
        if (answers == pb.ToEngine_Kind.setCard &&
            (_restartPlanned ||
                msg.error.reason == pb.ErrorReply_Reason.REASON_CARD_RESTART)) {
          // serve exits 75 to play the card this app sent it (spec §7.7):
          // expected. Any other set_card error shows. A CARD_RESTART reply
          // is swallowed even when no restart was planned: serve sends it
          // only in answer to SetCard, and only this app sends SetCard.
          _statusMessage = 'Restarting the Engine to load the card…';
          break;
        }
        _lastError = '${msg.error.command}: ${msg.error.message}';
        _statusMessage = _lastError!;
        switch (answers) {
          case pb.ToEngine_Kind.audition:
            _endAudition();
            editor.slicer.auditionFailed();
          case pb.ToEngine_Kind.saveSound:
            saving.failed(msg.error.message);
          case pb.ToEngine_Kind.sendToDeluge:
            delugeSend.failed(msg.error.message);
          case pb.ToEngine_Kind.play:
            _playingWavPath = null;
          case pb.ToEngine_Kind.playPiece:
            _livePlaying = false;
          case pb.ToEngine_Kind.stopPiece:
            // The Piece couldn't leave Perform and plays on (spec §6.6): Stop
            // live again, so the user can try once more.
            _livePlaying = true;
          default:
            break;
        }
        editor.handleEvent(msg);
      case pb.FromEngine_Kind.soundOpened:
      case pb.FromEngine_Kind.soundChanged:
      case pb.FromEngine_Kind.soundXml:
      case pb.FromEngine_Kind.kitChanged:
        editor.handleEvent(msg);
      case pb.FromEngine_Kind.soundSaved:
        saving.handleSaved(msg.soundSaved);
      case pb.FromEngine_Kind.sendProgress:
      case pb.FromEngine_Kind.sendClash:
      case pb.FromEngine_Kind.sendDone:
        delugeSend.handleEvent(msg);
      case pb.FromEngine_Kind.templates:
      case pb.FromEngine_Kind.rollDone:
      case pb.FromEngine_Kind.rollFailed:
        starting.handleEvent(msg);
      // Samples (spec-v2 §13.2, §13.3): the editor's sample browser.
      case pb.FromEngine_Kind.folderListing:
      case pb.FromEngine_Kind.waveform:
      case pb.FromEngine_Kind.sampleImported:
        editor.handleEvent(msg);
      // DX7 banks (spec-v2 §13.4): the editor's bank picker.
      case pb.FromEngine_Kind.dx7Bank:
        editor.handleEvent(msg);
      case pb.FromEngine_Kind.notSet:
        break;
    }
    notifyListeners();
  }

  // ---- Document & View Actions ----

  /// Selects a new card folder, persists it to `state.json`, and sends `SetCard`.
  Future<void> setCardFolder(String folder) async {
    final trimmed = folder.trim();
    if (trimmed.isEmpty) return;
    _cardFolder = trimmed;
    _cardState = CardState.building;
    _cardProgressDone = 0;
    _cardProgressTotal = 0;
    _cardError = null;
    _statusMessage = 'Building card image from $trimmed…';
    notifyListeners();

    await saveDocumentState();
    if (_backendStatus == BackendStatus.running) {
      try {
        await backend.setCard(trimmed);
      } catch (e) {
        if (_disposed) return;
        _lastError = 'Failed to send card folder: $e';
        notifyListeners();
      }
    }
  }

  /// Triggers a manual Backend restart (after 3 freezes in 1 minute or error).
  Future<void> restartBackend() async {
    _statusMessage = 'Restarting Engine…';
    notifyListeners();
    await backend.restart();
  }

  void setMode(AppMode mode) {
    if (_mode == mode) return;
    _mode = mode;
    notifyListeners();
  }

  void setPieceTab(PieceTab tab) {
    if (_pieceTab == tab) return;
    _pieceTab = tab;
    notifyListeners();
  }

  void setPickerOpen(bool open) {
    if (_pickerOpen == open) return;
    _pickerOpen = open;
    notifyListeners();
  }

  void selectChannel(int channel) {
    if (channel < 1 || channel > 16 || _selectedChannel == channel) return;
    _selectedChannel = channel;
    notifyListeners();
  }

  /// Binds [path] to [channel] (or clears it when [path] is null), saves the
  /// document and sends the whole Setup (spec §5, §7.3).
  Future<void> setBinding(int channel, String? path) async {
    if (channel < 1 || channel > 16) return;
    // The old error belonged to the old binding; SetupApplied reports anew.
    _channelErrors.remove(channel);
    if (path == null || path.isEmpty) {
      _setupBindings.remove(channel);
      _statusMessage = 'Channel $channel cleared';
    } else {
      _setupBindings[channel] = path;
      _statusMessage = 'Channel $channel ← ${shortSoundName(path)}';
      // Binding the editor's channel moves the editor to Auto (spec-v2 §5.2).
      if (_editorChannel == channel) {
        _editorChannel = 0;
        _statusMessage += '; the editor moves to Auto';
      }
    }
    notifyListeners();
    await saveDocumentState();
    await _sendCurrentSetup();
  }

  /// Sets the editor channel (0 Auto, or a channel with no Binding), saves the
  /// document and sends the whole Setup (spec-v2 §5.2). A bound channel is
  /// ignored: the GUI never sends a clash.
  Future<void> setEditorChannel(int channel) async {
    if (channel < 0 || channel > 16) return;
    if (channel != 0 && _setupBindings.containsKey(channel)) return;
    _editorChannel = channel;
    _statusMessage =
        channel == 0 ? 'The editor plays on Auto' : 'The editor plays on channel $channel';
    notifyListeners();
    await saveDocumentState();
    await _sendCurrentSetup();
  }

  /// Shows [message] in the status line ([error]: also as the last error).
  void showStatus(String message, {bool error = false}) =>
      _editorStatus(message, error: error);

  /// The app window became active (spec-v2 §6.3): sends `SetCard` with the
  /// same folder, at most once every [cardRefreshInterval], so the Catalog
  /// shows files agents and the Finder added. It isn't a card change: the
  /// card stays ready and the Engine doesn't restart.
  Future<void> windowBecameActive() async {
    final folder = _cardFolder;
    if (_disposed ||
        folder == null ||
        _cardState != CardState.ready ||
        _cardRefreshing ||
        _backendStatus != BackendStatus.running) {
      return;
    }
    final now = _now();
    final last = _lastCardRefresh;
    if (last != null && now.difference(last) < cardRefreshInterval) return;
    _lastCardRefresh = now;
    _cardRefreshing = true;
    try {
      await backend.setCard(folder);
    } catch (_) {
      // The Engine went away; its restart sends the card again.
      _cardRefreshing = false;
    }
  }

  void _editorStatus(String message, {bool error = false}) {
    if (_disposed) return;
    _statusMessage = message;
    if (error) _lastError = message;
    notifyListeners();
  }

  /// Makes [path] the Setup's FX song (null or empty: None), saves the
  /// document and sends the whole Setup, bindings unchanged (spec §5.1).
  Future<void> setFxSong(String? path) async {
    final song = path ?? '';
    if (song == _fxSong) return;
    _fxSong = song;
    // The old error was the old song's; SetupApplied reports anew.
    _fxSongError = null;
    _statusMessage = song.isEmpty
        ? 'Song FX: None'
        : 'Song FX ← ${songLabel(song)}';
    notifyListeners();
    await saveDocumentState();
    await _sendCurrentSetup();
  }

  /// Plays [path] briefly through the Backend's audition instrument (spec §5,
  /// §7.4). [auditioningPath] names it until [ms] have passed. Does nothing
  /// when the Backend doesn't offer `audition`. [startFrame] and [endFrame]
  /// pick a `.wav`'s range (spec-v2 §13.6: hearing a slice).
  Future<void> auditionSound(
    String path, {
    int? note,
    int velocity = 100,
    int ms = kAuditionMs,
    int startFrame = 0,
    int endFrame = 0,
  }) async {
    if (_disposed ||
        _backendStatus != BackendStatus.running ||
        !hasCapability('audition')) {
      return;
    }
    // An XML pick has no file to audition.
    if (isXmlPick(path)) return;
    _auditionTimer?.cancel();
    _auditioningPath = path;
    _auditionTimer = Timer(Duration(milliseconds: ms), () {
      _auditionTimer = null;
      if (_disposed || _auditioningPath != path) return;
      _auditioningPath = null;
      notifyListeners();
    });
    notifyListeners();
    try {
      await backend.audition(
        path: path,
        note: note ?? defaultAuditionNote(path),
        velocity: velocity,
        ms: ms,
        startFrame: startFrame,
        endFrame: endFrame,
      );
    } catch (e) {
      if (_disposed) return;
      _endAudition();
      _lastError = 'Failed to audition ${shortSoundName(path)}: $e';
      _statusMessage = _lastError!;
      notifyListeners();
    }
  }

  void _endAudition() {
    _auditionTimer?.cancel();
    _auditionTimer = null;
    _auditioningPath = null;
  }

  /// Sends a note from the on-screen keyboard as MIDI on [channel] (spec §7.4).
  Future<void> sendKeyboardNote({
    required int channel,
    required int note,
    int velocity = 100,
    required bool on,
  }) async {
    if (_disposed || _backendStatus != BackendStatus.running) return;
    if (channel < 1 || channel > 16) return;
    try {
      await backend.sendNote(
        channel: channel,
        note: note,
        velocity: velocity,
        on: on,
      );
    } catch (e) {
      if (_disposed) return;
      _lastError = 'Failed to send a note: $e';
      _statusMessage = _lastError!;
      notifyListeners();
    }
  }

  Future<void> _sendCurrentSetup() async {
    if (_disposed || _backendStatus != BackendStatus.running) return;
    try {
      await backend.setSetup(
        _setupBindings,
        fxSong: _fxSong,
        editorChannel: _editorChannel,
      );
    } catch (e) {
      if (_disposed) return;
      _lastError = 'Failed to send Setup: $e';
      notifyListeners();
    }
  }

  /// Sets the devices and sends `SetDevices` whole (E16, E12): the audio
  /// output, the MIDI inputs and the Deluge port ('' for Auto, spec-v2 §7.1).
  Future<void> setDevices({
    String? audioOutput,
    List<String>? midiInputs,
    String? delugePort,
  }) async {
    if (audioOutput != null) {
      _selectedAudioOutput = audioOutput;
      _statusMessage = audioOutput.isEmpty
          ? 'Audio output: system default'
          : 'Audio output: $audioOutput';
    }
    if (midiInputs != null) {
      _selectedMidiInputs = List<String>.of(midiInputs);
      _statusMessage = _selectedMidiInputs.isEmpty
          ? 'MIDI input: every input'
          : 'MIDI input: ${_selectedMidiInputs.join(', ')}';
    }
    if (delugePort != null) {
      _selectedDelugePort = delugePort;
      _statusMessage = delugePort.isEmpty
          ? 'Deluge port: Auto'
          : 'Deluge port: $delugePort';
    }
    notifyListeners();
    await saveDocumentState();
    if (_backendStatus == BackendStatus.running) {
      try {
        await backend.setDevices(
          audioOutput: _selectedAudioOutput,
          midiInputs: _selectedMidiInputs,
          delugePort: _selectedDelugePort,
        );
      } catch (e) {
        if (_disposed) return;
        _lastError = 'Failed to set devices: $e';
        notifyListeners();
      }
    }
  }

  void selectSlot(String? slotKey) {
    if (_selectedSlotKey == slotKey) return;
    _selectedSlotKey = slotKey;
    notifyListeners();
  }

  /// Chooses which Render play plays. While one plays, the other takes
  /// over at the same position (spec §6.5).
  void setAB(String ab) {
    if (ab != 'A' && ab != 'B') return;
    _ab = ab;
    final next = activeRender;
    if (_playingWavPath != null && next != null) {
      unawaited(_play(next.wavPath, _playheadPositionS));
    }
    notifyListeners();
  }

  void setPlayheadPosition(double seconds) {
    _playheadPositionS = seconds < 0 ? 0 : seconds;
    notifyListeners();
  }

  void setAutoRender(bool value) {
    if (_autoRender == value) return;
    _autoRender = value;
    notifyListeners();
    _saveDocumentStateInBackground();
  }

  /// The voice threshold (spec §8, §10): a Render whose peak passes it is
  /// highlighted. Null clears it; it has no default.
  void setVoiceWarningThreshold(int? threshold) {
    if (threshold != null && threshold < 1) return;
    if (threshold == _voiceWarningThreshold) return;
    _voiceWarningThreshold = threshold;
    notifyListeners();
    _saveDocumentStateInBackground();
  }


  // ---- The Piece (spec §6.1, §8) ----

  /// Changes the genre: the working picks are cleared and the Piece renders
  /// with none, so the Recipe as played gives them (spec §8).
  Future<void> setGenre(String id) async {
    if (id == _genreId && _picks.isNotEmpty) return;
    _genreId = id;
    _selectedSlotKey = null;
    await _newPiece('Genre: ${activeGenre?.name ?? id}');
  }

  /// Changes the Seed, as [setGenre] changes the genre.
  Future<void> setSeed(int seed) async {
    final s = seed.clamp(0, 0xFFFFFFFF);
    if (s == _seed && _picks.isNotEmpty) return;
    _seed = s;
    await _newPiece('Seed $s');
  }

  /// A new random Seed, rendered.
  Future<void> rollSeed() => setSeed(_random.nextInt(100000));

  Future<void> _newPiece(String status) async {
    _picks.clear();
    _try = null;
    // Renders of the old Piece are no use now.
    for (final id in _pendingRenders.keys.toList()) {
      _cancelRender(id);
    }
    _statusMessage = status;
    notifyListeners();
    _saveDocumentStateInBackground();
    if (hasCapability('render')) await renderB();
  }

  /// Puts [path] on row [key] of the working picks. With Auto-render on, B
  /// renders again (spec §8). The picker auditions a pick itself.
  void setPick(String key, String path) {
    _picks[key] = path;
    _selectedSlotKey = key;
    _statusMessage = '${_slotName(key)} ← ${shortSoundName(path)}';
    notifyListeners();
    _saveDocumentStateInBackground();
    if (_autoRender && hasCapability('render')) {
      unawaited(renderB(auto: true));
    }
  }

  String _slotName(String key) {
    for (final s in slots) {
      if (s.key == key) return s.name;
    }
    return key;
  }

  /// Re-rolls row [key] from its Palette by weight, and returns the pick.
  String? reroll(String key) {
    PieceSlot? slot;
    for (final s in slots) {
      if (s.key == key) slot = s;
    }
    final path = slot == null ? null : rollByWeight(slot.palette, _random);
    if (path != null) setPick(key, path);
    return path;
  }

  /// Puts A's pick for row [key] in the working picks.
  void copyFromA(String key) {
    final path = slotAPicks?[key];
    if (path != null) setPick(key, path);
  }

  /// Puts the working Piece back to A's: its Seed and every Sound pick.
  /// Does nothing when A is another genre (see [slotAPicks]).
  void revertToA() {
    final a = slotADone;
    if (a == null || !slotAMatchesGenre) return;
    _seed = a.recipe.seed;
    _picks
      ..clear()
      ..addAll(picksOf(a.recipe));
    _statusMessage = 'Sound picks back to A';
    notifyListeners();
    _saveDocumentStateInBackground();
    if (_autoRender && hasCapability('render')) {
      unawaited(renderB(auto: true));
    }
  }

  /// Makes B the new reference.
  void keepBAsA() {
    final b = _slotBId;
    if (b == null) return;
    _slotAId = b;
    _ab = 'A';
    _statusMessage = 'A is now ${renderLabel(b)}';
    // A plays the Render B played, so a player on the old A follows it.
    final next = slotADone;
    if (_playingWavPath != null &&
        next != null &&
        next.wavPath != _playingWavPath) {
      unawaited(_play(next.wavPath, _playheadPositionS));
    }
    _applyKeepRule();
    notifyListeners();
    _saveDocumentStateInBackground();
  }

  /// Renders the working Piece. Its result becomes B, or A when there is no
  /// A of this genre and no older render of it pending ([_slotFor]). An
  /// [auto] render cancels the older auto-renders that
  /// haven't finished (spec §8).
  Future<void> renderB({bool auto = false}) async {
    if (_disposed || _backendStatus != BackendStatus.running) return;
    final genre = activeGenre;
    if (genre == null) return;
    if (auto) {
      for (final e in _pendingRenders.entries.toList()) {
        if (e.value.auto) _cancelRender(e.key);
      }
    }
    await _startRender(
      genre,
      auto: auto,
      status: 'Rendering $_lengthSeconds s of ${genre.name}, seed $_seed…',
    );
  }

  /// The working picks of [genre]'s rows as `SoundPick`s. Row [editorKey],
  /// if given, sends the Editor sound instead (spec-v2 §9).
  List<pb.SoundPick> _workingPicks(pb.GenreInfo genre, {String? editorKey}) {
    final out = <pb.SoundPick>[];
    for (final s in slotsOf(genre)) {
      final value = _picks[s.key];
      if (s.key == editorKey) {
        out.add(s.pickEditor());
      } else if (value == null) {
        continue;
      } else if (isXmlPick(value)) {
        final xml = _xmlPicks[value];
        // Without its XML, or with an Engine that takes no XML picks, the
        // row rolls from its Palette.
        if (xml != null && hasCapability(Capabilities.tryInPiece)) {
          out.add(s.pickXml(xml));
        }
      } else {
        out.add(s.pick(value));
      }
    }
    return out;
  }

  /// Sends a `RenderPiece` of [genre] with the working picks ([tryKey]'s row
  /// sends the Editor sound) and waits for it to be sent.
  Future<void> _startRender(
    pb.GenreInfo genre, {
    required String status,
    bool auto = false,
    String? tryKey,
  }) async {
    final id = 'r${_nextRenderNumber++}';
    final wavPath = renderFiles.wavPathFor(id);
    final picks = _workingPicks(genre, editorKey: tryKey);
    _pendingRenders[id] = _RenderRequest(
      auto: auto,
      genre: genre.id,
      tryKey: tryKey,
    );
    _activeRenders[id] = pb.RenderProgress(id: id, totalS: _lengthSeconds.toDouble());
    _lastRenderFailure = null;
    _lastRenderFailureSlot = null;
    if (tryKey != null) {
      _try = TryInPiece._(
        partKey: tryKey,
        renderId: id,
        soundGeneration: editor.soundGeneration,
      );
    }
    _statusMessage = status;
    notifyListeners();
    try {
      await backend.renderPiece(
        pb.RenderPiece(
          id: id,
          recipe: pb.Recipe(genre: genre.id, seed: _seed, picks: picks),
          lengthS: _lengthSeconds.toDouble(),
          wavPath: wavPath,
        ),
      );
    } catch (e) {
      if (_disposed) return;
      _pendingRenders.remove(id);
      _promoteLoneB();
      _activeRenders.remove(id);
      _lastError = 'Failed to start a render: $e';
      _statusMessage = _lastError!;
      _tryEnded(id, failure: _lastError);
      notifyListeners();
    }
  }

  // ---- Try in a Piece (spec-v2 §9, §11.10) ----

  /// The rows Try in a Piece offers: the genre's Parts with no lanes, which
  /// take a Synth.
  List<PieceSlot> get tryParts => [
    for (final s in slots)
      if (!s.isLane) s,
  ];

  /// Why Try in a Piece can't run now, or null when it can.
  String? get tryUnavailableReason {
    if (!hasCapability(Capabilities.render)) {
      return "No Piece: this Engine doesn't render Pieces";
    }
    final genre = activeGenre;
    if (genre == null) {
      return _cardState == CardState.ready
          ? 'No Piece: the card has no genres'
          : "No Piece: the card isn't ready";
    }
    if (tryParts.isEmpty) return 'No Part of ${genre.name} takes a Synth';
    if (editor.opening) return 'Opening the sound…';
    if (!editor.isOpen) return 'Open a sound first';
    // The Engine refuses a Kit here (spec-v2 §10.7).
    if (editor.isKit) return 'A Kit: a Piece tries a Synth';
    if (_backendStatus != BackendStatus.running) {
      return "The Engine isn't running";
    }
    return null;
  }

  /// The newest Try in a Piece, while the editor still has the sound it
  /// tried; null otherwise.
  TryInPiece? get tryState {
    final t = _try;
    if (t == null || t.soundGeneration != editor.soundGeneration) return null;
    return t;
  }

  /// The progress of the newest try's render, 0 to 1, or null when it isn't
  /// under way.
  double? get tryProgress {
    final t = tryState;
    if (t == null || !t.rendering) return null;
    final p = _activeRenders[t.renderId];
    if (p == null || p.totalS <= 0) return 0;
    return (p.doneS / p.totalS).clamp(0.0, 1.0);
  }

  /// The name of row [key] in the current genre.
  String slotName(String key) => _slotName(key);

  /// Renders a new B: the working Piece with Part [key] playing the Editor
  /// sound, against the current A. With no A yet, A renders first with the
  /// working picks (spec-v2 §9, §11.10). The Part's working pick becomes
  /// the XML pick the render played.
  Future<void> tryInPiece(String key) async {
    if (!hasCapability(Capabilities.tryInPiece) ||
        tryUnavailableReason != null) {
      return;
    }
    final genre = activeGenre!;
    if (!tryParts.any((s) => s.key == key)) return;
    // A newer try replaces one still under way. A render it waits on is
    // an ordinary render of the Piece, so it goes on.
    final old = _try;
    if (old != null && old.rendering && !old.waitsForPiece) {
      _cancelRender(old.renderId);
    }
    _try = null;
    await _advanceTry(genre, key, editor.soundGeneration);
  }

  /// Starts Part [key]'s try. B goes now when there is an A of [genre] and
  /// every row has a working pick. Otherwise the try waits for a render of
  /// the Piece (started when none is under way): with no A it lands as A
  /// (spec-v2 §9), and it fills the working picks, so B differs from it
  /// only in Part [key].
  Future<void> _advanceTry(
    pb.GenreInfo genre,
    String key,
    int soundGeneration,
  ) async {
    final hasA = slotADone?.recipe.genre == genre.id;
    final picked = slotsOf(genre).every((s) => _picks.containsKey(s.key));
    if (hasA && picked) {
      await _startTry(genre, key);
      return;
    }
    var started = Future<void>.value();
    if (!_pendingRenders.values.any((r) => r.genre == genre.id)) {
      started = renderB();
    }
    final first = _pendingRenders.entries
        .where((e) => e.value.genre == genre.id)
        .firstOrNull;
    if (first == null) return;
    _try = TryInPiece._(
      partKey: key,
      renderId: first.key,
      soundGeneration: soundGeneration,
      waitsForPiece: true,
    );
    _statusMessage =
        'Rendering the Piece, then ${editor.name} as ${_slotName(key)} '
        'in B…';
    notifyListeners();
    await started;
  }

  /// After the render try [t] waited on was cancelled (an auto-render
  /// replaced it): waits on the next render of the Piece instead.
  void _retryAfterCancel(TryInPiece t) {
    if (_disposed || !identical(_try, t)) return;
    _try = null;
    final genre = activeGenre;
    if (genre == null || !_editorStillHas(t)) {
      notifyListeners();
      return;
    }
    unawaited(_advanceTry(genre, t.partKey, t.soundGeneration));
  }

  /// Whether the editor still holds the sound try [t] tried, and isn't
  /// opening another: an `editor` pick sent now would play another sound.
  bool _editorStillHas(TryInPiece t) =>
      editor.isOpen &&
      !editor.opening &&
      editor.soundGeneration == t.soundGeneration &&
      _backendStatus == BackendStatus.running;

  /// Renders B with Part [key] playing the Editor sound.
  Future<void> _startTry(pb.GenreInfo genre, String key) => _startRender(
    genre,
    tryKey: key,
    status: 'Trying ${editor.name} as ${_slotName(key)} in ${genre.name}…',
  );

  /// Try again (spec-v2 §11.10): renders a new B with the sound as it is
  /// now, on the Part of the last try.
  Future<void> tryAgain() async {
    final t = tryState;
    if (t != null) await tryInPiece(t.partKey);
  }

  /// Open in Piece: the Piece screen's Compare tab, with the tried Part
  /// selected.
  void openTryInPiece() {
    final t = tryState;
    if (t != null) _selectedSlotKey = t.partKey;
    _pieceTab = PieceTab.compare;
    _mode = AppMode.piece;
    notifyListeners();
  }

  /// Ends the try whose render was [id], if it is the newest.
  void _tryEnded(String id, {String? failure}) {
    if (_try?.renderId == id) _try = _try!._ended(failure: failure);
  }

  /// Keeps the XML of [recipe]'s XML picks, so they can be sent again.
  void _keepXmlPicks(pb.Recipe recipe) {
    for (final p in recipe.picks) {
      if (p.hasXml()) _xmlPicks[pickValue(p)] = p.xml;
    }
  }

  void _cancelRender(String id) {
    final t = _try;
    if (t != null && t.renderId == id) {
      if (t.waitsForPiece && t.rendering) {
        // The render that replaces it (an auto-render) starts right after
        // this; the try waits on that one.
        scheduleMicrotask(() => _retryAfterCancel(t));
      } else {
        _try = null;
      }
    }
    _pendingRenders.remove(id);
    _promoteLoneB();
    _activeRenders.remove(id);
    unawaited(backend.cancelRender(id).catchError((Object _) {}));
    // The Engine removes its `.part` file; a WAV that got finished anyway
    // goes too.
    renderFiles.delete(renderFiles.wavPathFor(id));
  }

  void _dropPendingRenders() {
    for (final id in _pendingRenders.keys) {
      if (_try?.renderId == id) _try = null;
      renderFiles.delete(renderFiles.wavPathFor(id));
    }
    _pendingRenders.clear();
    _promoteLoneB();
  }

  /// Moves B to A when B has no A of its genre and no older render of its
  /// genre is still to land in A: the render meant for A failed or was
  /// cancelled after B finished. A then holds a good Render, so it no
  /// longer reads as failed (the failure stays on the status line).
  void _promoteLoneB() {
    final b = slotBDone;
    if (b == null) return;
    if (slotADone?.recipe.genre == b.recipe.genre) return;
    final bNumber = _renderNumber(b.id);
    final aStillToCome = _pendingRenders.entries.any(
      (e) =>
          e.value.genre == b.recipe.genre && _renderNumber(e.key) < bNumber,
    );
    if (aStillToCome) return;
    _slotAId = _slotBId;
    _slotBId = null;
    _ab = 'A';
    if (_lastRenderFailureSlot == 'A') _lastRenderFailureSlot = null;
    _saveDocumentStateInBackground();
  }

  void _onRenderDone(pb.RenderDone done) {
    _activeRenders.remove(done.id);
    if (!_pendingRenders.containsKey(done.id)) {
      // Cancelled, or from before a restart: not wanted.
      renderFiles.delete(done.wavPath);
      return;
    }
    // The slot it was started for, so a B that finishes before its A
    // doesn't take A's place.
    final slot = _slotFor(done.id);
    final request = _pendingRenders.remove(done.id)!;
    _keepXmlPicks(done.recipe);
    try {
      renderFiles.saveDone(done);
    } catch (e) {
      _lastError = 'Failed to store the Render: $e';
    }
    _renderDetails[done.id] = done;
    _renders.insert(
      0,
      RenderRecord(
        id: done.id,
        wavPath: done.wavPath,
        genreId: done.recipe.genre,
        seed: done.recipe.seed,
        durationS: done.durationS,
        peakVoices: done.peakVoices,
        kept: false,
        createdAt: DateTime.now().toUtc(),
      ),
    );

    final tryKey = request.tryKey;
    if (done.recipe.genre == _genreId && done.recipe.seed == _seed) {
      // Try in a Piece: the row keeps the sound as played, an XML pick
      // (spec-v2 §11.10).
      final played = tryKey == null ? null : picksOf(done.recipe)[tryKey];
      if (played != null && isXmlPick(played)) _picks[tryKey!] = played;
      // The Recipe as played gives every pick the working Piece lacks.
      for (final e in picksOf(done.recipe).entries) {
        _picks.putIfAbsent(e.key, () => e.value);
      }
    }

    final b = slotBDone;
    var landed = true;
    String? filled = slot;
    if (slot == 'A') {
      _slotAId = done.id;
      if (b != null &&
          b.recipe.genre == done.recipe.genre &&
          _renderNumber(b.id) > _renderNumber(done.id)) {
        // A newer render landed in B first: it stays B, and this one fills
        // A quietly while B is the selected slot. With A selected (empty,
        // so B played on), A takes over playback.
        landed = _ab == 'A';
      } else {
        _slotBId = null;
        _ab = 'A';
      }
    } else if (b != null &&
        b.recipe.genre == done.recipe.genre &&
        _renderNumber(b.id) > _renderNumber(done.id)) {
      // A newer render of this Piece is B already: this one lands late (a
      // manual render that a later auto-render overtook). It stays in the
      // list.
      landed = false;
      filled = null;
    } else {
      _slotBId = done.id;
      _ab = 'B';
    }
    // A good Render fills the slot, so it no longer reads as failed (the
    // render meant for A failed, then B's landed in A). The failure stays on
    // the status line.
    if (filled != null && _lastRenderFailureSlot == filled) {
      _lastRenderFailureSlot = null;
    }
    if (landed && _playingWavPath != null) {
      unawaited(_play(done.wavPath, _playheadPositionS));
    }

    final warnings = done.warnings.length;
    _statusMessage = '${renderLabel(done.id)} done '
        '(${done.durationS.toStringAsFixed(0)} s)'
        '${warnings == 0 ? '' : ' · $warnings warning${warnings == 1 ? '' : 's'}'
            ': ${done.warnings.first}'}';
    final t = _try;
    if (t != null && t.renderId == done.id) {
      if (t.waitsForPiece) {
        // The Piece has landed: B follows, unless the editor no longer has
        // the sound (another one, none, or one opening).
        _try = null;
        final genre = activeGenre;
        if (!_editorStillHas(t)) {
          _statusMessage = '$_statusMessage · Try in a Piece stopped: the '
              'editor no longer has that sound';
        } else if (genre != null && genre.id == done.recipe.genre) {
          unawaited(_startTry(genre, t.partKey));
        }
      } else if (filled == null) {
        // A newer render is in B already: this one lands late.
        _try = t._ended(late: true);
        _statusMessage = '${renderLabel(done.id)} done, but a newer render '
            'is in B';
      } else {
        _try = t._ended();
        final played = _picks[tryKey];
        if (played != null && isXmlPick(played)) {
          _statusMessage = '${renderLabel(done.id)} done: '
              '${_slotName(tryKey!)} plays ${shortSoundName(played)}';
        }
      }
    }
    _applyKeepRule();
    _saveDocumentStateInBackground();
  }

  /// Applies the keep rule (spec §6.5): deletes every Render that is none of
  /// A, B, the 10 newest or kept. Stops the player first if it plays one.
  void _applyKeepRule() {
    final doomed = rendersOutsideKeepRule(
      _renders,
      slotA: _slotAId,
      slotB: _slotBId,
    );
    if (doomed.isEmpty) return;
    _deleteRenders(doomed);
  }

  void _deleteRenders(Set<String> ids) {
    for (final r in _renders.where((r) => ids.contains(r.id)).toList()) {
      if (r.wavPath == _playingWavPath) {
        _playingWavPath = null;
        unawaited(backend.stopPlayback().catchError((Object _) {}));
      }
      renderFiles.delete(r.wavPath);
      _renders.remove(r);
      _renderDetails.remove(r.id);
      if (_slotAId == r.id) _slotAId = null;
      if (_slotBId == r.id) _slotBId = null;
    }
    // XML no working pick and no Render's Recipe names any more.
    final used = {
      ..._picks.values,
      for (final d in _renderDetails.values) ...picksOf(d.recipe).values,
    };
    _xmlPicks.removeWhere((token, _) => !used.contains(token));
  }

  static int _renderNumber(String id) =>
      int.tryParse(id.startsWith('r') ? id.substring(1) : '') ?? 0;

  /// The length of the Render whose WAV is [wavPath], if it is known.
  double? _durationOf(String wavPath) {
    for (final r in _renders) {
      if (r.wavPath == wavPath) return r.durationS;
    }
    return null;
  }

  void _loadRenderDetails() {
    var highest = 0;
    for (final r in _renders) {
      final done = renderFiles.loadDone(r.wavPath);
      if (done != null) {
        _renderDetails[r.id] = done;
        _keepXmlPicks(done.recipe);
      }
      final n = int.tryParse(r.id.startsWith('r') ? r.id.substring(1) : '');
      if (n != null && n > highest) highest = n;
    }
    _nextRenderNumber = highest + 1;
    _applyKeepRule();
  }

  /// Marks Render [id] kept, or not (spec §6.5).
  void setKept(String id, bool kept) {
    final i = _renders.indexWhere((r) => r.id == id);
    if (i < 0) return;
    _renders[i] = _renders[i].copyWith(kept: kept);
    _statusMessage =
        kept ? '${renderLabel(id)} is kept' : '${renderLabel(id)} is no longer kept';
    if (!kept) _applyKeepRule();
    notifyListeners();
    _saveDocumentStateInBackground();
  }

  /// Copies Render [id]'s WAV to [destination] and keeps it (spec §6.5).
  Future<void> exportRender(String id, String destination) async {
    final r = _record(id);
    if (r == null) return;
    try {
      await renderFiles.export(r.wavPath, destination);
    } catch (e) {
      _lastError = 'Failed to export ${renderLabel(id)}: $e';
      _statusMessage = _lastError!;
      notifyListeners();
      return;
    }
    setKept(id, true);
    _statusMessage = '${renderLabel(id)} exported to $destination';
    notifyListeners();
  }

  /// Plays the active Render from the playhead, or stops.
  Future<void> togglePlay() async {
    if (_playingWavPath != null) {
      _playingWavPath = null;
      _statusMessage = 'Stopped';
      notifyListeners();
      try {
        await backend.stopPlayback();
      } catch (_) {}
      return;
    }
    final r = activeRender;
    if (r == null) return;
    var at = _playheadPositionS;
    if (at >= r.durationS - _kEndToleranceS) at = 0; // ended: from the top
    if (_livePlaying) {
      // The live Piece and a Render would both sound: the Piece stops, and the
      // Engine loads the Setup again (spec §6.6).
      _livePlaying = false;
      try {
        await backend.stopPiece();
      } catch (_) {}
    }
    await _play(r.wavPath, at);
  }

  /// The play button of Render slot [ab]: stops [ab] when it plays, else
  /// plays it from the playhead. While the other slot plays, [ab] takes over
  /// at the same position (spec §6.5). An empty slot plays nothing.
  Future<void> playSlot(String ab) async {
    if ((ab == 'A' ? slotADone : slotBDone) == null) return;
    if (_ab == ab && _playingWavPath != null) {
      await togglePlay();
      return;
    }
    if (_ab != ab) setAB(ab);
    if (_playingWavPath == null) await togglePlay();
  }

  Future<void> _play(String wavPath, double at) async {
    _playingWavPath = wavPath;
    _playheadPositionS = at;
    final id = _renders.where((r) => r.wavPath == wavPath).firstOrNull?.id;
    _statusMessage =
        'Playing ${id == null ? 'a Render' : renderLabel(id)} · '
        '${activeGenre?.name ?? ''} · seed $_seed';
    notifyListeners();
    try {
      await backend.play(wavPath, at);
    } catch (e) {
      if (_disposed) return;
      _playingWavPath = null;
      _lastError = 'Failed to play: $e';
      notifyListeners();
    }
  }

  /// Moves the playhead to [seconds]; the player follows when it plays.
  Future<void> seekTo(double seconds) async {
    _playheadPositionS = seconds < 0 ? 0 : seconds;
    notifyListeners();
    if (_playingWavPath == null) return;
    try {
      await backend.seek(_playheadPositionS);
    } catch (_) {}
  }

  /// Plays the working Piece live, or stops it (spec §6.6).
  Future<void> toggleLive() async {
    if (!hasCapability('play_live')) return;
    try {
      if (_livePlaying) {
        _livePlaying = false;
        notifyListeners();
        await backend.stopPiece();
      } else {
        final genre = activeGenre;
        if (genre == null) return;
        if (_playingWavPath != null) await togglePlay();
        _livePlaying = true;
        notifyListeners();
        await backend.playPiece(
          pb.Recipe(
            genre: genre.id,
            seed: _seed,
            picks: _workingPicks(genre),
          ),
        );
      }
    } catch (e) {
      if (_disposed) return;
      _livePlaying = false;
      _lastError = 'Failed to play live: $e';
      notifyListeners();
    }
  }

  /// Before the app quits: cancels renders, stops the player, and deletes
  /// every Render that isn't kept (spec §6.5).
  Future<void> quit() async {
    _try = null;
    for (final id in _pendingRenders.keys.toList()) {
      _cancelRender(id);
    }
    if (_playingWavPath != null) {
      _playingWavPath = null;
      try {
        await backend.stopPlayback();
      } catch (_) {}
    }
    _deleteRenders({
      for (final r in _renders)
        if (!r.kept) r.id,
    });
    notifyListeners();
    await saveDocumentState();
  }

  AppDocumentState toDocumentState() => AppDocumentState(
        cardFolder: _cardFolder,
        setupBindings: Map<int, String>.of(_setupBindings),
        fxSong: fxSong,
        editorChannel: _editorChannel,
        genreId: _genreId,
        seed: _seed,
        lengthSeconds: _lengthSeconds,
        picks: Map<String, String>.of(_picks),
        xmlPicks: {
          for (final v in _picks.values)
            if (_xmlPicks[v] != null) v: _xmlPicks[v]!,
        },
        autoRender: _autoRender,
        audioOutput: _selectedAudioOutput,
        midiInputs: List<String>.of(_selectedMidiInputs),
        delugePort: _selectedDelugePort,
        voiceWarningThreshold: _voiceWarningThreshold,
        renders: List<RenderRecord>.of(_renders),
        slotAId: _slotAId,
        slotBId: _slotBId,
        ownFiles: saving.own,
        editorRecovery: editor.recovery,
      );

  Future<void> saveDocumentState() => store.save(toDocumentState());

  void _saveDocumentStateInBackground() {
    unawaited(
      saveDocumentState().catchError((Object e) {
        if (_disposed) return;
        _lastError = 'Failed to save state: $e';
        notifyListeners();
      }),
    );
  }

  /// Full state snapshot as pretty-printed JSON for the `{}` debug panel (spec §8).
  String toDebugJson() => const JsonEncoder.withIndent('  ').convert({
        'backendStatus': _backendStatus.name,
        'hello': _hello == null
            ? null
            : {
                'protocolVersion': _hello!.protocolVersion,
                'engineVersion': _hello!.engineVersion,
                'firmwareCommit': _hello!.firmwareCommit,
                'capabilities': _hello!.capabilities,
              },
        'voices': _voices,
        'cpuLoad': _cpuLoad,
        'underruns': _underruns,
        'lastFreeze': _lastFreeze?.toJson(),
        'lastError': _lastError,
        'restartPlanned': _restartPlanned,
        'statusMessage': _statusMessage,
        'cardFolder': _cardFolder,
        'cardState': _cardState.name,
        'cardProgress': {
          'done': _cardProgressDone,
          'total': _cardProgressTotal,
        },
        'catalogCounts': {
          'synths': _catalog.synths.length,
          'kits': _catalog.kits.length,
          'songs': _catalog.songs.length,
        },
        'genres': [for (final g in _genres) g.id],
        'mode': _mode.name,
        'pieceTab': _pieceTab.name,
        'pickerOpen': _pickerOpen,
        'selectedChannel': _selectedChannel,
        'channelErrors': {
          for (final e in _channelErrors.entries) '${e.key}': e.value,
        },
        'fxSong': fxSong,
        'fxSongError': _fxSongError,
        'editorChannel': _editorChannel,
        'editorChannelApplied': _editorChannelApplied,
        'editorAllChannels': _editorAllChannels,
        'editor': {
          'open': editor.isOpen,
          'name': editor.name,
          'sourcePath': editor.sourcePath,
          'edited': editor.edited,
          'module': editor.module,
          'showHidden': editor.showHidden,
          'hidden': editor.hidden.length,
        },
        'auditioningPath': _auditioningPath,
        'selectedSlotKey': _selectedSlotKey,
        'ab': _ab,
        'playheadPositionS': _playheadPositionS,
        'playingWavPath': _playingWavPath,
        'livePlaying': _livePlaying,
        'pendingRenders': _pendingRenders.keys.toList(),
        'lastRenderFailure': _lastRenderFailure == null
            ? null
            : {
                'id': _lastRenderFailure!.id,
                'error': _lastRenderFailure!.error,
                'freezeCode': _lastRenderFailure!.freezeCode,
              },
        'document': toDocumentState().toJson(),
      });

  /// Cleanly shuts down subscriptions and the Backend.
  Future<void> disposeAsync() async {
    if (_disposed) return;
    _disposed = true;
    _endAudition();
    editor.dispose();
    delugeSend.dispose();
    starting.dispose();
    await _eventsSub?.cancel();
    await _lifecycleSub?.cancel();
    await backend.dispose();
    super.dispose();
  }

  @override
  void dispose() {
    if (!_disposed) {
      _disposed = true;
      _endAudition();
      editor.dispose();
      saving.dispose();
      delugeSend.dispose();
      starting.dispose();
      unawaited(_eventsSub?.cancel());
      unawaited(_lifecycleSub?.cancel());
      unawaited(backend.dispose());
      super.dispose();
    }
  }
}

/// What a Render slot shows besides its Render ([AppModel.slotStatus]).
@immutable
class SlotStatus {
  const SlotStatus._({this.progress, this.failure});

  /// No render under way into the slot, and none failed that was meant for it.
  static const idle = SlotStatus._();

  /// The render under way into the slot, 0 to 1; null when none is.
  final double? progress;

  /// The failed render that was meant for the slot.
  final pb.RenderFailed? failure;

  bool get failed => failure != null;

  /// The slot's note ("Rendering… 40%", "Render failed", "Failed (E380)"),
  /// or null when idle.
  String? get label {
    final p = progress;
    if (p != null) return 'Rendering… ${(100 * p).round()}%';
    final f = failure;
    if (f == null) return null;
    return f.freezeCode.isEmpty ? 'Render failed' : 'Failed (${f.freezeCode})';
  }
}

/// A render the GUI asked for and still waits on.
class _RenderRequest {
  const _RenderRequest({required this.auto, required this.genre, this.tryKey});
  final bool auto;

  /// The genre it renders, which decides the slot it lands in.
  final String genre;

  /// For Try in a Piece, the row that sends the Editor sound.
  final String? tryKey;
}

/// The newest Try in a Piece (spec-v2 §11.10): the Part it put the Editor
/// sound on, and its render.
class TryInPiece {
  const TryInPiece._({
    required this.partKey,
    required this.renderId,
    required this.soundGeneration,
    this.waitsForPiece = false,
    this.rendering = true,
    this.failure,
    this.late = false,
  });

  /// The Part's row key, `part:N`.
  final String partKey;

  /// The render it waits on: A's while [waitsForPiece], then the one that
  /// plays it as B.
  final String renderId;

  /// Whether A renders first, with no A yet (spec-v2 §9).
  final bool waitsForPiece;

  /// The editor's [EditorModel.soundGeneration] when it was asked for: the
  /// editor shows the try only for that sound.
  final int soundGeneration;

  /// Whether its render is under way.
  final bool rendering;

  /// Why its render failed, or null.
  final String? failure;

  /// Whether its render finished after a newer one took B, so B doesn't
  /// play it.
  final bool late;

  TryInPiece _ended({String? failure, bool late = false}) => TryInPiece._(
    partKey: partKey,
    renderId: renderId,
    soundGeneration: soundGeneration,
    waitsForPiece: waitsForPiece,
    rendering: false,
    failure: failure,
    late: late,
  );
}

/// How a Render is named on screen: `Render 3` for `r3`.
String renderLabel(String id) =>
    RegExp(r'^r\d+$').hasMatch(id) ? 'Render ${id.substring(1)}' : 'Render $id';
