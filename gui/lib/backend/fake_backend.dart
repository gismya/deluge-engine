import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/backend/fake_data.dart';
import 'package:deluge_engine_gui/backend/fake_deluge.dart';
import 'package:deluge_engine_gui/backend/fake_editor.dart';
import 'package:deluge_engine_gui/backend/fake_samples.dart';
import 'package:deluge_engine_gui/backend/restart_policy.dart';
import 'package:deluge_engine_gui/model/own_files.dart';
import 'package:deluge_engine_gui/model/sound_paths.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;

/// In-memory [Backend] for widget tests and developing GUI screens without the
/// native Engine binary (spec §8).
class FakeBackend extends Backend {
  FakeBackend({
    this.protocolVersionOverride,
    List<String>? capabilities,
    this.stepDelay = const Duration(milliseconds: 10),
    this.restartDelay = const Duration(milliseconds: 40),
    this.cardBuildSteps = 4,
    this.holdCardBuild = false,
    this.heartbeatInterval,
    this.writeRenderFiles = false,
    this.restartOnCardChange = false,
    RestartPolicy? restartPolicy,
    DateTime Function()? now,
    List<String> delugePorts = const ['Deluge Port 1'],
    pb.Genres? genres,
  })  : delugePorts = List<String>.of(delugePorts),
        _capabilities = capabilities ??
            const [
              Capabilities.setups,
              Capabilities.audition,
              Capabilities.pieces,
              Capabilities.render,
            ],
        _now = now ?? DateTime.now,
        _restartPolicy = restartPolicy ?? RestartPolicy(now: now),
        _catalog = buildFakeCatalog(),
        _genres = genres ?? buildFakeGenres();

  /// Override the `Hello.protocol_version` to simulate a version mismatch.
  final int? protocolVersionOverride;
  final List<String> _capabilities;
  final Duration stepDelay;
  final Duration restartDelay;
  final int cardBuildSteps;

  /// When `true`, `SetCard` emits an initial `CardProgress` and waits for
  /// [advanceCardProgress], [completeCardBuild], or [failCardBuild].
  bool holdCardBuild;

  /// Optional periodic heartbeat timer (omitted by default in tests to avoid
  /// dangling timers).
  final Duration? heartbeatInterval;

  /// When `true`, a finished render writes a short silent WAV to its
  /// `wav_path`, as the Engine writes the real one (spec §6.4).
  final bool writeRenderFiles;

  /// When `true`, a `SetCard` naming another card than this session's first
  /// does what serve does (spec §7.7): `ErrorReply{set_card}`, then a planned
  /// restart (exit 75) into a session that has no card yet.
  final bool restartOnCardChange;

  /// The first card this session was sent (serve boots its firmware on it).
  String? _sessionCard;

  /// When set, the next `RenderPiece` answers with this `RenderFailed` (its
  /// id replaced by the request's) instead of `RenderDone`.
  pb.RenderFailed? nextRenderFailure;

  /// When `true`, a render waits after its progress until [releaseRender]
  /// names it, so a test can finish renders in any order.
  bool holdRenders = false;
  final Map<String, Completer<void>> _heldRenders = <String, Completer<void>>{};

  /// Ids of the renders [holdRenders] holds, oldest first.
  List<String> get heldRenderIds => List<String>.unmodifiable(_heldRenders.keys);

  /// Lets held render [id] finish.
  void releaseRender(String id) => _heldRenders.remove(id)?.complete();

  /// When `true`, a `Roll` waits until [releaseRoll], so a test can send
  /// another while it runs (spec-v2 §10.5).
  bool holdRolls = false;
  pb.Roll? _heldRoll;

  /// The id of the roll [holdRolls] holds, or null.
  String? get heldRollId => _heldRoll?.id;

  /// Lets the held roll finish.
  void releaseRoll() {
    final roll = _heldRoll;
    _heldRoll = null;
    if (roll != null) _emit(_rollReply(roll));
  }

  /// When `true`, the `SoundXml` the Engine sends about 1 s after an edit
  /// doesn't come (it is still due): only `GetSoundXml` gets one. When
  /// `false`, the fake sends it right after the edit's reply.
  bool delaySoundXml = false;

  /// When `true`, `GetSoundXml`'s reply (the sound as it was when asked)
  /// waits until [releaseSoundXml], as behind a slow job in serve's queue.
  bool holdGetSoundXml = false;
  final List<pb.FromEngine> _heldSoundXml = [];

  /// How many `GetSoundXml` replies wait.
  int get heldSoundXmlCount => _heldSoundXml.length;

  /// Sends the oldest held `GetSoundXml` reply.
  void releaseSoundXml() {
    if (_heldSoundXml.isNotEmpty) _emit(_heldSoundXml.removeAt(0));
  }

  /// When `true`, `Edit`s, `SliceSample`s and the `GetSoundXml`s after them
  /// wait, in order,
  /// until [releaseEdits], as behind a slow job in serve's queue.
  bool holdEdits = false;
  final List<pb.ToEngine> _heldEditorQueue = [];

  /// Applies the held `Edit`s and `GetSoundXml`s in order, and stops holding.
  Future<void> releaseEdits() async {
    holdEdits = false;
    final queue = List.of(_heldEditorQueue);
    _heldEditorQueue.clear();
    _releasing = true;
    try {
      for (final m in queue) {
        await send(m);
      }
    } finally {
      _releasing = false;
    }
  }

  /// [releaseEdits] sends what [sentMessages] already holds.
  bool _releasing = false;

  /// When set, `GetSoundXml` answers `ErrorReply{get_sound_xml}` with it.
  String? failGetSoundXml;

  /// When set, the next `Roll` answers with this `RollFailed` (its id
  /// replaced by the request's) instead of `RollDone`.
  pb.RollFailed? nextRollFailure;

  /// Warnings every `RenderDone` carries, as `gen_sound_missing` gives them.
  final List<String> renderWarnings = <String>[];

  /// When `false`, `RenderDone` carries no notes, as a Render whose notes
  /// couldn't be read (spec §6.2, source 3).
  bool renderNotes = true;

  /// Peak voice counts for the next Renders, first one first. When it is
  /// empty a Render peaks at `8 + seed % 10`.
  final List<int> nextPeakVoices = <int>[];

  /// Optional per-channel errors returned by `SetSetup`.
  final Map<int, String> setupErrors = <int, String>{};

  /// Optional errors for FX songs, by path, returned in `SetupApplied`'s
  /// `fx_song_result`. A song not in the catalog fails as serve's does.
  final Map<String, String> fxSongErrors = <String, String>{};

  /// The Editor sound (spec-v2 §11.12), answering editor commands when the
  /// fake offers [Capabilities.editor].
  late final FakeEditor editor = FakeEditor(samples: samples)
    ..tryUnsaved = _capabilities.contains(Capabilities.tryUnsaved);

  /// The card's `SAMPLES` (spec-v2 §13.2), offered with
  /// [Capabilities.samples]: generated waveforms, no audio.
  final FakeSamples samples = FakeSamples();

  /// `GetWaveform` replies wait until [releaseWaveforms] while set, as
  /// behind a long file on serve's sample thread.
  bool holdWaveforms = false;
  final List<pb.FromEngine> _heldWaveforms = [];

  /// How many `GetWaveform` replies wait.
  int get heldWaveformCount => _heldWaveforms.length;

  /// Sends the held `GetWaveform` replies, in order.
  void releaseWaveforms() {
    final held = List.of(_heldWaveforms);
    _heldWaveforms.clear();
    held.forEach(_emit);
  }

  /// The Deluge that `SendToDeluge` reaches when the fake offers
  /// [Capabilities.sendToDeluge] (spec-v2 §11.12).
  late final FakeDeluge deluge = FakeDeluge(_emit);

  /// The Deluge ports `Devices` lists (spec-v2 §7.1). [emitDevices] changes
  /// them.
  List<String> delugePorts;

  /// The port the last `SetDevices` named ('' for Auto).
  String delugePortSet = '';

  /// When set, `SetSetup` answers with this editor channel instead of the one
  /// the Setup's bindings give (spec-v2 §5.2).
  int? editorChannelOverride;

  /// Log of every `ToEngine` frame sent to this fake, for test assertions.
  final List<pb.ToEngine> sentMessages = <pb.ToEngine>[];

  final DateTime Function() _now;
  final RestartPolicy _restartPolicy;
  final pb.Catalog _catalog;
  final pb.Genres _genres;

  final StreamController<pb.FromEngine> _events =
      StreamController<pb.FromEngine>.broadcast();
  final StreamController<BackendLifecycleEvent> _lifecycle =
      StreamController<BackendLifecycleEvent>.broadcast(sync: true);

  final Set<String> _cancelledRenders = <String>{};
  final Map<int, String> _activeSetup = <int, String>{};

  BackendStatus _status = BackendStatus.stopped;
  pb.Hello? _hello;
  FreezeInfo? _lastFreeze;
  String? _versionMismatchMessage;
  String? _errorMessage;

  Timer? _heartbeatTimer;
  Timer? _restartTimer;
  bool _disposed = false;
  int _voices = 0;

  /// A Piece plays live (`PlayPiece` until `StopPiece`): editor saves are
  /// refused (spec-v2 §5.8).
  bool _pieceLive = false;

  /// When set, the Editor sound kept across a live Piece doesn't load again
  /// when the Piece stops (E44), with this error. For tests.
  String? reloadFailsAfterPiece;
  String? _playingWavPath;
  double _playingPositionS = 0.0;

  @override
  Stream<pb.FromEngine> get events => _events.stream;

  @override
  Stream<BackendLifecycleEvent> get lifecycle => _lifecycle.stream;

  @override
  BackendStatus get status => _status;

  @override
  pb.Hello? get hello => _hello;

  @override
  FreezeInfo? get lastFreeze => _lastFreeze;

  @override
  String? get versionMismatchMessage => _versionMismatchMessage;

  @override
  String? get errorMessage => _errorMessage;

  pb.Catalog get catalog => _catalog;
  pb.Genres get genres => _genres;

  @override
  Future<void> start() async {
    if (_disposed) return;
    if (_status == BackendStatus.running ||
        _status == BackendStatus.starting ||
        _status == BackendStatus.restarting) {
      return;
    }
    await _connect(isRestart: false);
  }

  @override
  Future<void> restart() async {
    if (_disposed) return;
    _restartTimer?.cancel();
    _restartTimer = null;
    _restartPolicy.reset();
    _voices = 0;
    _playingWavPath = null;
    _playingPositionS = 0.0;
    _activeSetup.clear();
    _cancelledRenders.clear();
    // The Engine keeps nothing across a restart (spec-v2 §5.1).
    editor.reset();
    _pieceLive = false;
    _versionMismatchMessage = null;
    _errorMessage = null;
    await _connect(isRestart: true);
  }

  Future<void> _connect({required bool isRestart, bool planned = false}) async {
    _sessionCard = null;
    // A roll in flight gets no reply across a restart (spec-v2 §10.5).
    _heldRoll = null;
    _heldSoundXml.clear();
    _heldEditorQueue.clear();
    _setStatus(
      isRestart ? BackendStatus.restarting : BackendStatus.starting,
      isRestart: isRestart,
      planned: planned,
    );

    final version = protocolVersionOverride ??
        pb.ProtocolVersion.PROTOCOL_VERSION_CURRENT.value;
    final expected = pb.ProtocolVersion.PROTOCOL_VERSION_CURRENT.value;
    if (version != expected) {
      _versionMismatchMessage =
          'Protocol version mismatch: Engine reports v$version, '
          'GUI expects v$expected.';
      _setStatus(
        BackendStatus.versionMismatch,
        errorMessage: _versionMismatchMessage,
      );
      return;
    }

    _hello = pb.Hello(
      protocolVersion: version,
      engineVersion: '0.1.0-fake',
      firmwareCommit: 'fake000000',
      capabilities: _capabilities,
    );
    _setStatus(BackendStatus.running, isRestart: isRestart, planned: planned);
    _emit(pb.FromEngine(hello: _hello));
    _emit(
      pb.FromEngine(
        devices: pb.Devices(
          audioOutputs: ['MacBook Pro Speakers', 'External Headphones'],
          midiInputs: ['KeyStep 37', 'Launchkey Mini', 'IAC Bus 1'],
          delugePorts: delugePorts,
        ),
      ),
    );
    _emitHeartbeat();
    _startHeartbeatTimer();
    await Future<void>.microtask(() {});
  }

  void _startHeartbeatTimer() {
    _heartbeatTimer?.cancel();
    final interval = heartbeatInterval;
    if (interval == null) return;
    _heartbeatTimer = Timer.periodic(interval, (_) {
      if (_status == BackendStatus.running && !_disposed) {
        _emitHeartbeat();
      }
    });
  }

  void _emitHeartbeat() {
    _emit(
      pb.FromEngine(
        heartbeat: pb.Heartbeat(
          voices: _voices,
          cpuLoad: _voices * 0.02,
        ),
      ),
    );
  }

  /// Directly sets the reported voice count and emits a `Heartbeat` (for tests
  /// and goldens).
  void setVoices(int voices) {
    _voices = voices;
    if (_status == BackendStatus.running) {
      _emitHeartbeat();
    }
  }

  /// Emits a `MidiActivity` frame for [channel], as MIDI input on it would.
  /// Sends a `Position` of [wavPath], as the player does while it plays and
  /// once more at the end of a Render (spec §6.5).
  void emitPosition(String wavPath, double timeS) {
    _emit(pb.FromEngine(position: pb.Position(wavPath: wavPath, timeS: timeS)));
  }

  /// Emits any message, as the Engine would send it.
  void emitEvent(pb.FromEngine msg) => _emit(msg);

  void emitMidiActivity(int channel) {
    if (_status != BackendStatus.running) return;
    _emit(pb.FromEngine(midiActivity: pb.MidiActivity(channel: channel)));
  }

  /// Emits a new `Devices` list, as a device being plugged in or out would.
  void emitDevices({
    required List<String> audioOutputs,
    required List<String> midiInputs,
    List<String>? delugePorts,
  }) {
    if (delugePorts != null) this.delugePorts = List<String>.of(delugePorts);
    if (_status != BackendStatus.running) return;
    _emit(
      pb.FromEngine(
        devices: pb.Devices(
          audioOutputs: audioOutputs,
          midiInputs: midiInputs,
          delugePorts: this.delugePorts,
        ),
      ),
    );
  }

  /// Puts Synth [path] in the card folder, as an agent or the Finder would:
  /// the app's Catalog lists it after the next `SetCard` (spec-v2 §6.3), and
  /// a save to it without `overwrite` gets `exists`.
  void addCardFile(String path) {
    final key = path.toUpperCase();
    if (_catalog.synths.any((s) => s.path.toUpperCase() == key)) return;
    _catalog.synths.add(pb.PresetEntry(path: path, name: shortSoundName(path)));
  }

  /// Advances a held `SetCard` build progress (when [holdCardBuild] is `true`).
  void advanceCardProgress(int done, int total) {
    _emit(
      pb.FromEngine(
        cardStatus: pb.CardStatus(
          progress: pb.CardProgress(done: done, total: total),
        ),
      ),
    );
  }

  /// Finishes a held `SetCard` build and sends `CardReady`, `Catalog`, `Genres`.
  void completeCardBuild() {
    _emit(pb.FromEngine(cardStatus: pb.CardStatus(ready: pb.CardReady())));
    // A copy, as the Engine's goes over the wire: the app's Catalog changes
    // only when a new one comes.
    _emit(pb.FromEngine(catalog: _catalog.deepCopy()));
    _emit(pb.FromEngine(genres: _genres));
    if (hasCapability(Capabilities.roll)) {
      _emit(
        pb.FromEngine(
          templates: pb.Templates(templates: FakeEditor.templates),
        ),
      );
    }
  }

  /// Fails a held `SetCard` build with [text].
  void failCardBuild(String text) {
    _emit(
      pb.FromEngine(
        cardStatus: pb.CardStatus(error: pb.CardError(text: text)),
      ),
    );
  }

  /// Simulates serve exiting with status 75 ([kPlannedRestartExitStatus]): a
  /// restart the Engine asked for, which the restart policy doesn't count and
  /// which carries no freeze (spec §7.7).
  Future<void> simulatePlannedRestart() async {
    if (_disposed || _status != BackendStatus.running) return;
    _heartbeatTimer?.cancel();
    _voices = 0;
    _playingWavPath = null;
    _activeSetup.clear();
    _cancelledRenders.clear();
    // The Engine keeps nothing across a restart (spec-v2 §5.1).
    editor.reset();
    _pieceLive = false;
    _setStatus(BackendStatus.restarting, planned: true);
    if (restartDelay == Duration.zero) {
      await _connect(isRestart: true, planned: true);
      return;
    }
    _restartTimer?.cancel();
    _restartTimer = Timer(restartDelay, () {
      if (_disposed) return;
      unawaited(_connect(isRestart: true, planned: true));
    });
  }

  /// Simulates an Engine freeze (`Freeze` frame + restart policy of spec §7.7).
  Future<void> simulateFreeze({
    String code = 'E380',
    String message = 'Simulated firmware freeze',
    String loaded = 'SYNTHS/165 Acid Arp.XML',
  }) async {
    if (_disposed || _status != BackendStatus.running) return;
    _heartbeatTimer?.cancel();
    _voices = 0;
    _playingWavPath = null;
    _activeSetup.clear();
    _cancelledRenders.clear();
    // The Engine keeps nothing across a restart (spec-v2 §5.1).
    editor.reset();
    _pieceLive = false;

    final info = FreezeInfo(
      code: code,
      message: message,
      loaded: loaded,
      timestamp: _now(),
    );
    _emit(
      pb.FromEngine(
        freeze_9: pb.Freeze(code: code, message: message, loaded: loaded),
      ),
    );

    final shouldRestart = _restartPolicy.recordFailureAndShouldRestart();
    if (!shouldRestart) {
      _setStatus(BackendStatus.crashed, freeze: info);
      return;
    }

    _setStatus(BackendStatus.restarting, freeze: info);
    if (restartDelay == Duration.zero) {
      await _connect(isRestart: true);
      return;
    }
    _restartTimer?.cancel();
    _restartTimer = Timer(restartDelay, () {
      if (_disposed) return;
      unawaited(_connect(isRestart: true));
    });
  }

  @override
  Future<void> send(pb.ToEngine message) async {
    if (holdEdits &&
        (message.hasEdit() ||
            message.hasGetSoundXml() ||
            message.hasSliceSample()) &&
        status == BackendStatus.running) {
      sentMessages.add(message);
      _heldEditorQueue.add(message);
      return;
    }
    if (_disposed) return;
    if (_status != BackendStatus.running) {
      throw StateError('FakeBackend is not running (status: $_status)');
    }
    if (!_releasing) sentMessages.add(message);

    switch (message.whichKind()) {
      case pb.ToEngine_Kind.setCard:
        final folder = message.setCard.folder;
        final booted = _sessionCard;
        if (restartOnCardChange && booted != null && booted != folder) {
          _emit(
            pb.FromEngine(
              error: pb.ErrorReply(
                command: 'set_card',
                message: 'the live Engine plays the card it started on '
                    '($booted); it restarts to play $folder',
                reason: pb.ErrorReply_Reason.REASON_CARD_RESTART,
              ),
            ),
          );
          unawaited(simulatePlannedRestart());
          return;
        }
        _sessionCard ??= folder;
        await _handleSetCard();
      case pb.ToEngine_Kind.setSetup:
        _handleSetSetup(message.setSetup);
      case pb.ToEngine_Kind.audition:
        final isSample =
            message.audition.path.toLowerCase().endsWith('.wav');
        if (!isSample && _activeSetup.length >= 16) {
          _emit(
            pb.FromEngine(
              error: pb.ErrorReply(
                command: 'audition',
                message: 'All 16 MIDI channels are bound; no channel free to audition preset',
              ),
            ),
          );
        } else {
          _voices = max(_voices, 2);
          _emitHeartbeat();
        }
      case pb.ToEngine_Kind.note:
        final n = message.note;
        if (n.channel == 0 && n.on && !editor.isOpen) {
          // Channel 0 is the Editor sound (spec-v2 §10.3).
          _emit(
            pb.FromEngine(
              error: pb.ErrorReply(command: 'note', message: 'no sound is open'),
            ),
          );
        } else if (n.on) {
          _voices = min(32, _voices + 1);
          if (n.channel != 0) {
            _emit(
              pb.FromEngine(midiActivity: pb.MidiActivity(channel: n.channel)),
            );
          }
        } else {
          _voices = max(0, _voices - 1);
        }
        _emitHeartbeat();
      case pb.ToEngine_Kind.setDevices:
        // The Devices list was already emitted on connect. Only the Deluge
        // port changes what the fake does.
        delugePortSet = message.setDevices.delugePort;
      case pb.ToEngine_Kind.renderPiece:
        unawaited(_handleRenderPiece(message.renderPiece));
      case pb.ToEngine_Kind.cancelRender:
        _cancelledRenders.add(message.cancelRender.id);
      case pb.ToEngine_Kind.play:
        _playingWavPath = message.play.wavPath;
        _playingPositionS = message.play.positionS;
        _emit(
          pb.FromEngine(
            position: pb.Position(
              wavPath: _playingWavPath!,
              timeS: _playingPositionS,
            ),
          ),
        );
      case pb.ToEngine_Kind.seek:
        _playingPositionS = message.seek.positionS;
        if (_playingWavPath != null) {
          _emit(
            pb.FromEngine(
              position: pb.Position(
                wavPath: _playingWavPath!,
                timeS: _playingPositionS,
              ),
            ),
          );
        }
      case pb.ToEngine_Kind.stop:
        _playingWavPath = null;
      case pb.ToEngine_Kind.playPiece:
        if (!hasCapability('play_live')) {
          _emit(
            pb.FromEngine(
              error: pb.ErrorReply(
                command: 'play_piece',
                message: "Capability 'play_live' is not supported",
              ),
            ),
          );
        } else {
          _pieceLive = true;
          _voices = 9;
          _emitHeartbeat();
        }
      case pb.ToEngine_Kind.stopPiece:
        final reloadError = reloadFailsAfterPiece;
        if (_pieceLive && reloadError != null) {
          final dropped = editor.dropAfterPiece(reloadError);
          if (dropped != null) _emit(pb.FromEngine(soundOpened: dropped));
        }
        _pieceLive = false;
        _voices = 0;
        _emitHeartbeat();
      case pb.ToEngine_Kind.shutdown:
        await shutdown();
      case pb.ToEngine_Kind.openSound:
        _editorCommand(message, 'open_sound', Capabilities.editor);
      case pb.ToEngine_Kind.closeSound:
        _editorCommand(message, 'close_sound', Capabilities.editor);
        if (hasCapability(Capabilities.editor)) {
          _voices = 0;
          _emitHeartbeat();
        }
      case pb.ToEngine_Kind.edit:
        _editorCommand(message, 'edit', Capabilities.editor);
      case pb.ToEngine_Kind.getSoundXml:
        final failure = failGetSoundXml;
        if (failure != null && hasCapability(Capabilities.editor)) {
          _emit(
            pb.FromEngine(
              error: pb.ErrorReply(command: 'get_sound_xml', message: failure),
            ),
          );
        } else if (holdGetSoundXml && hasCapability(Capabilities.editor)) {
          _heldSoundXml.addAll(editor.handle(message));
        } else {
          _editorCommand(message, 'get_sound_xml', Capabilities.editor);
        }
      case pb.ToEngine_Kind.saveSound:
        if (!hasCapability(Capabilities.save)) {
          _emitUnimplemented('save_sound');
        } else {
          _saveSound(message.saveSound);
        }
      case pb.ToEngine_Kind.sendToDeluge:
        if (!hasCapability(Capabilities.sendToDeluge)) {
          _emitUnimplemented('send_to_deluge');
        } else {
          deluge.send(
            message.sendToDeluge,
            port: delugePortSet,
            ports: delugePorts,
          );
        }
      case pb.ToEngine_Kind.cancelSend:
        if (!hasCapability(Capabilities.sendToDeluge)) {
          _emitUnimplemented('cancel_send');
        } else {
          deluge.cancel(message.cancelSend.id);
        }
      case pb.ToEngine_Kind.roll:
        if (!hasCapability(Capabilities.roll)) {
          _emitUnimplemented('roll');
        } else {
          _roll(message.roll);
        }
      // Kits (spec-v2 §13.1): offered with `kits`.
      case pb.ToEngine_Kind.editKit:
        _editorCommand(message, 'edit_kit', Capabilities.kits);
      // Samples (spec-v2 §13.2, §13.3): offered with `samples`.
      case pb.ToEngine_Kind.listFolder:
        if (!hasCapability(Capabilities.samples)) {
          _emitUnimplemented('list_folder');
        } else {
          _emit(samples.list(message.listFolder));
        }
      case pb.ToEngine_Kind.getWaveform:
        if (!hasCapability(Capabilities.samples)) {
          _emitUnimplemented('get_waveform');
        } else if (holdWaveforms) {
          _heldWaveforms.add(samples.waveform(message.getWaveform));
        } else {
          _emit(samples.waveform(message.getWaveform));
        }
      case pb.ToEngine_Kind.importSample:
        if (!hasCapability(Capabilities.samples)) {
          _emitUnimplemented('import_sample');
        } else {
          _emit(samples.import(message.importSample));
        }
      // The slicer (E58, spec-v2 §13.6): offered with `kits` and `samples`.
      case pb.ToEngine_Kind.sliceSample:
        if (!hasCapability(Capabilities.samples)) {
          _emitUnimplemented('slice_sample');
        } else {
          _editorCommand(message, 'slice_sample', Capabilities.kits);
        }
      // DX7 banks (spec-v2 §13.4): offered with `dx7_banks`.
      case pb.ToEngine_Kind.listDx7Bank:
        if (!hasCapability(Capabilities.dx7Banks)) {
          _emitUnimplemented('list_dx7_bank');
        } else {
          _emit(samples.listDx7Bank(message.listDx7Bank));
        }
      case pb.ToEngine_Kind.loadDx7Patch:
        _editorCommand(message, 'load_dx7_patch', Capabilities.dx7Banks);
      case pb.ToEngine_Kind.notSet:
        _emit(
          pb.FromEngine(
            error: pb.ErrorReply(
              command: 'unknown',
              message: 'Empty ToEngine message',
            ),
          ),
        );
    }
  }

  /// Answers an editor command through [editor] when the fake offers
  /// [capability], else as an unimplemented command (spec-v2 §10.1).
  void _editorCommand(pb.ToEngine message, String command, String capability) {
    if (!hasCapability(capability)) {
      _emitUnimplemented(command);
      return;
    }
    for (final reply in editor.handle(message)) {
      _emit(reply);
      final changed = reply.soundChanged;
      if (!delaySoundXml &&
          (reply.hasKitChanged() ||
              (reply.hasSoundChanged() &&
                  (changed.changes.isNotEmpty ||
                      changed.cableChanges.isNotEmpty)))) {
        // The Engine sends the recovery copy about 1 s after the last edit
        // (spec-v2 §5.7); the fake sends it at once.
        for (final xml in editor.handle(
          pb.ToEngine(getSoundXml: pb.GetSoundXml()),
        )) {
          _emit(xml);
        }
      }
    }
  }

  /// Rolls as serve does (spec-v2 §10.5): every Roll gets one `RollDone` or
  /// `RollFailed` with its id. A new Roll cancels the one running, whose
  /// "cancelled" comes once the old worker has gone: after the new Roll's
  /// own reply, as it may from serve.
  void _roll(pb.Roll roll) {
    final cancelled = _heldRoll;
    _heldRoll = null;
    if (_sessionCard == null) {
      _emit(
        pb.FromEngine(
          rollFailed: pb.RollFailed(
            id: roll.id,
            error: 'no card: send SetCard first',
          ),
        ),
      );
    } else if (holdRolls) {
      _heldRoll = roll;
    } else {
      _emit(_rollReply(roll));
    }
    if (cancelled != null) {
      _emit(
        pb.FromEngine(
          rollFailed: pb.RollFailed(id: cancelled.id, error: 'cancelled'),
        ),
      );
    }
  }

  pb.FromEngine _rollReply(pb.Roll roll) {
    final failure = nextRollFailure;
    if (failure != null) {
      nextRollFailure = null;
      return pb.FromEngine(rollFailed: failure.deepCopy()..id = roll.id);
    }
    return editor.roll(roll);
  }

  /// Saves as the Engine does (spec-v2 §6.1, E45): checks the path, refuses
  /// an existing file without `overwrite` (`exists`, compared without case),
  /// then answers `SoundSaved` and a `Catalog` that lists the file. The fake
  /// writes nothing to disk.
  void _saveSound(pb.SaveSound save) {
    final path = save.path;
    pb.FromEngine reply(String error) => pb.FromEngine(
      soundSaved: pb.SoundSaved(path: path, ok: error.isEmpty, error: error),
    );
    // Refused outright, as the Engine's: no `SoundSaved` (spec-v2 §5.8).
    final refused = _pieceLive
        ? 'a Piece plays live: stop it to save'
        : (!editor.isOpen ? 'no sound is open' : null);
    if (refused != null) {
      _emit(
        pb.FromEngine(
          error: pb.ErrorReply(command: 'save_sound', message: refused),
        ),
      );
      return;
    }
    final folder = folderOfPath(path);
    final file = path.substring(path.lastIndexOf('/') + 1);
    final kit = editor.isKit;
    if (!isPresetFolder(folder, kit ? kKitsFolder : kSynthsFolder) ||
        !file.toUpperCase().endsWith('.XML') ||
        saveNameError(file.substring(0, file.length - 4)) != null) {
      _emit(reply('bad path: $path'));
      return;
    }
    final key = path.toUpperCase();
    final list = kit ? _catalog.kits : _catalog.synths;
    final exists = list.any((s) => s.path.toUpperCase() == key);
    if (exists && !save.overwrite) {
      _emit(reply('exists'));
      return;
    }
    if (!exists) {
      list.add(pb.PresetEntry(path: path, name: shortSoundName(path)));
    }
    editor.saved(path);
    _emit(reply(''));
    _emit(pb.FromEngine(catalog: _catalog.deepCopy()));
  }

  void _emitUnimplemented(String command) {
    _emit(
      pb.FromEngine(
        error: pb.ErrorReply(
          command: command,
          message: "command '$command' is not implemented",
        ),
      ),
    );
  }

  Future<void> _handleSetCard() async {
    if (holdCardBuild) {
      advanceCardProgress(0, cardBuildSteps);
      return;
    }
    for (var i = 0; i <= cardBuildSteps; i++) {
      if (_disposed || _status != BackendStatus.running) return;
      advanceCardProgress(i, cardBuildSteps);
      if (stepDelay > Duration.zero && i < cardBuildSteps) {
        await Future<void>.delayed(stepDelay);
      }
    }
    if (_disposed || _status != BackendStatus.running) return;
    completeCardBuild();
  }

  void _handleSetSetup(pb.SetSetup setup) {
    _activeSetup.clear();
    final results = <pb.BindingResult>[];
    for (final b in setup.bindings) {
      final err = setupErrors[b.channel];
      if (err != null) {
        results.add(
          pb.BindingResult(channel: b.channel, ok: false, error: err),
        );
      } else {
        _activeSetup[b.channel] = b.path;
        results.add(pb.BindingResult(channel: b.channel, ok: true));
      }
    }
    final (editorChannel, allChannels) = _editorChannelFor(setup);
    _emit(
      pb.FromEngine(
        setupApplied: pb.SetupApplied(
          results: results,
          fxSongResult: _fxSongResult(setup.fxSong),
          editorChannel: editorChannel,
          editorAllChannels: allChannels,
        ),
      ),
    );
  }

  /// The channel the Editor sound listens on under [setup], and whether it
  /// takes every channel (spec-v2 §5.2): Auto is the highest channel with no
  /// Binding, every channel with an empty Setup, none with all 16 bound.
  (int, bool) _editorChannelFor(pb.SetSetup setup) {
    final forced = editorChannelOverride;
    if (forced != null) return (forced, false);
    final bound = {for (final b in setup.bindings) b.channel};
    if (setup.editorChannel != 0) return (setup.editorChannel, false);
    if (bound.isEmpty) return (16, true);
    for (var c = 16; c >= 1; c--) {
      if (!bound.contains(c)) return (c, false);
    }
    return (0, false);
  }

  /// serve's answer for the FX song [path] (spec §5.1): None is always ok.
  pb.FxSongResult _fxSongResult(String path) {
    if (path.isEmpty) return pb.FxSongResult(ok: true);
    final error =
        fxSongErrors[path] ??
        (_catalog.songs.any((s) => s.path == path)
            ? null
            : 'song not found on card image: $path');
    return error == null
        ? pb.FxSongResult(ok: true)
        : pb.FxSongResult(ok: false, error: error);
  }

  Future<void> _handleRenderPiece(pb.RenderPiece input) async {
    _cancelledRenders.remove(input.id);
    // An `editor` pick plays the Editor sound as it is when the request
    // comes (spec-v2 §9).
    final req = input.deepCopy();
    for (final p in req.recipe.picks) {
      if (!p.hasEditor()) continue;
      final xml = editor.asPick;
      if (!hasCapability(Capabilities.tryInPiece) || xml == null) {
        _emit(
          pb.FromEngine(
            renderFailed: pb.RenderFailed(
              id: req.id,
              error: editor.isKit
                  ? FakeEditor.kitRefusal
                  : xml == null
                  ? 'no sound is open'
                  : 'unimplemented: try_in_piece',
            ),
          ),
        );
        return;
      }
      p.xml = xml;
    }
    final duration = req.lengthS > 0 ? req.lengthS : 60.0;
    final genre = _genres.genres.firstWhere(
      (g) => g.id == req.recipe.genre,
      orElse: () => _genres.genres.first,
    );

    const steps = 4;
    for (var i = 1; i <= steps; i++) {
      if (_disposed ||
          _status != BackendStatus.running ||
          _cancelledRenders.contains(req.id)) {
        return;
      }
      _emit(
        pb.FromEngine(
          renderProgress: pb.RenderProgress(
            id: req.id,
            doneS: duration * (i / steps),
            totalS: duration,
          ),
        ),
      );
      if (stepDelay > Duration.zero) {
        await Future<void>.delayed(stepDelay);
      }
    }

    if (holdRenders) {
      final gate = Completer<void>();
      _heldRenders[req.id] = gate;
      await gate.future;
    }

    if (_disposed ||
        _status != BackendStatus.running ||
        _cancelledRenders.contains(req.id)) {
      return;
    }

    final failure = nextRenderFailure;
    if (failure != null) {
      nextRenderFailure = null;
      _emit(
        pb.FromEngine(
          renderFailed: pb.RenderFailed(
            id: req.id,
            error: failure.error,
            freezeCode: failure.freezeCode,
          ),
        ),
      );
      return;
    }

    if (writeRenderFiles && req.wavPath.isNotEmpty) {
      final file = File(req.wavPath);
      file.parent.createSync(recursive: true);
      file.writeAsBytesSync(silentWavHeader());
    }

    final rolledRecipe = _fillRecipe(genre, req.recipe);
    final waveSeed = _deterministicWaveSeed(rolledRecipe);

    _emit(
      pb.FromEngine(
        renderDone: pb.RenderDone(
          id: req.id,
          wavPath: req.wavPath,
          durationS: duration,
          recipe: rolledRecipe,
          sections: buildFakeSections(duration),
          peaks: buildFakePeaks(waveSeed),
          notes: renderNotes
              ? buildFakeNotes(genre, rolledRecipe.seed, duration)
              : const <pb.TimelineNote>[],
          peakVoices: nextPeakVoices.isNotEmpty
              ? nextPeakVoices.removeAt(0)
              : 8 + (rolledRecipe.seed % 10),
          warnings: renderWarnings,
        ),
      ),
    );
  }

  pb.Recipe _fillRecipe(pb.GenreInfo genre, pb.Recipe input) {
    final rng = Random(input.seed);
    final existingParts = <int, pb.SoundPick>{};
    final existingLanes = <int, pb.SoundPick>{};
    for (final pick in input.picks) {
      if (pick.whichTarget() == pb.SoundPick_Target.part) {
        existingParts[pick.part] = pick;
      } else if (pick.whichTarget() == pb.SoundPick_Target.lane) {
        existingLanes[pick.lane] = pick;
      }
    }

    String rollPalette(List<pb.PaletteEntry> palette) {
      if (palette.isEmpty) return '';
      final total = palette.fold<int>(0, (a, e) => a + e.weight);
      if (total <= 0) return palette.first.path;
      var r = rng.nextInt(total);
      for (final e in palette) {
        r -= e.weight;
        if (r < 0) return e.path;
      }
      return palette.last.path;
    }

    final picks = <pb.SoundPick>[];
    for (final part in genre.parts) {
      if (part.lanes.isEmpty) {
        final given = existingParts[part.index];
        if (given != null && given.hasXml()) {
          picks.add(pb.SoundPick(part: part.index, xml: given.xml));
        } else {
          final chosen = given != null && given.hasPath()
              ? given.path
              : rollPalette(part.palette);
          picks.add(pb.SoundPick(part: part.index, path: chosen));
        }
      } else {
        for (final lane in part.lanes) {
          final given = existingLanes[lane.index];
          final chosen = given != null && given.hasPath()
              ? given.path
              : rollPalette(lane.palette);
          picks.add(pb.SoundPick(lane: lane.index, path: chosen));
        }
      }
    }

    return pb.Recipe(
      genre: genre.id,
      seed: input.seed,
      entropy: input.hasEntropy() ? input.entropy : input.seed,
      macros: input.macros.isNotEmpty ? input.macros : [25, 25, 25, 25],
      tempo: input.hasTempo() ? input.tempo : 126.0 + (input.seed % 12),
      key: input.hasKey() ? input.key : (input.seed % 12),
      scale: input.hasScale() ? input.scale : 1,
      scaleName: input.hasScaleName() ? input.scaleName : 'Minor',
      swing: input.hasSwing() ? input.swing : 0,
      picks: picks,
    );
  }

  /// Deterministic FNV-1a 32-bit hash over recipe seed and picks so fake
  /// waveforms are identical across Dart VM invocations (spec §8 goldens).
  static int _deterministicWaveSeed(pb.Recipe recipe) {
    var hash = 0x811c9dc5 ^ (recipe.seed & 0xFFFFFFFF);
    for (final pick in recipe.picks) {
      for (final unit in (pick.hasXml() ? pick.xml.xml : pick.path).codeUnits) {
        hash ^= unit & 0xFF;
        hash = (hash * 0x01000193) & 0xFFFFFFFF;
      }
      hash ^= 0xFF;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    return hash & 0x7FFFFFFF;
  }

  @override
  Future<void> shutdown() async {
    _heartbeatTimer?.cancel();
    _restartTimer?.cancel();
    _voices = 0;
    _playingWavPath = null;
    _playingPositionS = 0.0;
    _activeSetup.clear();
    _cancelledRenders.clear();
    // The Engine keeps nothing across a restart (spec-v2 §5.1).
    editor.reset();
    _pieceLive = false;
    _setStatus(BackendStatus.stopped);
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    for (final id in _heldRenders.keys.toList()) {
      releaseRender(id);
    }
    _heartbeatTimer?.cancel();
    _restartTimer?.cancel();
    await _events.close();
    await _lifecycle.close();
  }

  void _emit(pb.FromEngine msg) {
    if (!_disposed && !_events.isClosed) {
      _events.add(msg);
    }
  }

  void _setStatus(
    BackendStatus next, {
    FreezeInfo? freeze,
    String? errorMessage,
    bool isRestart = false,
    bool planned = false,
  }) {
    _status = next;
    if (freeze != null) _lastFreeze = freeze;
    if (errorMessage != null) _errorMessage = errorMessage;
    if (!_disposed && !_lifecycle.isClosed) {
      _lifecycle.add(
        BackendLifecycleEvent(
          status: next,
          freeze: freeze,
          errorMessage: errorMessage,
          isRestart: isRestart,
          planned: planned,
        ),
      );
    }
  }
}

/// The 44-byte header of an empty WAV (44.1 kHz, stereo, 24-bit, spec §6.2).
Uint8List silentWavHeader() {
  final b = ByteData(44);
  void tag(int at, String s) {
    for (var i = 0; i < 4; i++) {
      b.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  b.setUint32(4, 36, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  b.setUint32(16, 16, Endian.little);
  b.setUint16(20, 1, Endian.little);
  b.setUint16(22, 2, Endian.little);
  b.setUint32(24, 44100, Endian.little);
  b.setUint32(28, 44100 * 2 * 3, Endian.little);
  b.setUint16(32, 2 * 3, Endian.little);
  b.setUint16(34, 24, Endian.little);
  tag(36, 'data');
  b.setUint32(40, 0, Endian.little);
  return b.buffer.asUint8List();
}
