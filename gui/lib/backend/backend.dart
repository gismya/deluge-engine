import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:fixnum/fixnum.dart' show Int64;

/// Capability names advertised in `Hello.capabilities` (v1 spec §7.2, v2 spec-v2 §10.1).
abstract final class Capabilities {
  static const String setups = 'setups';
  static const String audition = 'audition';
  static const String pieces = 'pieces';
  static const String render = 'render';
  static const String playLive = 'play_live';

  static const String editor = 'editor';
  static const String save = 'save';
  static const String sendToDeluge = 'send_to_deluge';
  static const String roll = 'roll';
  static const String tryInPiece = 'try_in_piece';
  static const String tryUnsaved = 'try_unsaved';
  static const String kits = 'kits';
  static const String samples = 'samples';
  static const String dx7Banks = 'dx7_banks';
}

/// Lifecycle state of a [Backend] connection (spec §7.2, §7.7).
enum BackendStatus {
  /// Not started or cleanly shut down.
  stopped,

  /// Starting the Engine process and waiting for the initial `Hello`.
  starting,

  /// Connected, `Hello` verified, receiving heartbeats.
  running,

  /// Froze, hung, or exited unexpectedly; automatically restarting.
  restarting,

  /// Reached the restart limit (3 failures within 1 minute); waiting for manual Restart.
  crashed,

  /// `Hello.protocol_version` did not match `PROTOCOL_VERSION_CURRENT` (spec §7.2).
  versionMismatch,

  /// Unrecoverable startup error (for example, Engine binary missing).
  error,
}

/// Details of the most recent Engine freeze or hang (spec §7.7).
class FreezeInfo {
  const FreezeInfo({
    required this.code,
    required this.message,
    required this.loaded,
    required this.timestamp,
  });

  final String code;
  final String message;
  final String loaded;
  final DateTime timestamp;

  /// Compact summary suitable for the status bar (spec §7.7).
  String get summary => loaded.isEmpty ? code : '$code ($loaded)';

  Map<String, dynamic> toJson() => {
        'code': code,
        'message': message,
        'loaded': loaded,
        'timestamp': timestamp.toIso8601String(),
      };
}

/// Emitted whenever a [Backend] changes lifecycle state.
class BackendLifecycleEvent {
  const BackendLifecycleEvent({
    required this.status,
    this.freeze,
    this.errorMessage,
    this.isRestart = false,
    this.planned = false,
  });

  final BackendStatus status;
  final FreezeInfo? freeze;
  final String? errorMessage;
  final bool isRestart;

  /// A restart the Engine asked for, not a failure: it exited with
  /// [kPlannedRestartExitStatus] because its firmware can't boot again in the
  /// same process (spec §7.7). Set on the `restarting` events and on the
  /// `running` event that ends that restart; [freeze] is null on them.
  final bool planned;
}

/// The exit status (EX_TEMPFAIL) with which `serve` asks to be restarted: a
/// `SetCard` naming another card once its firmware booted, or a boot that
/// failed after the firmware started (spec §7.7).
const int kPlannedRestartExitStatus = 75;

/// Protocol-level interface between the GUI and a Backend (`EngineBackend` or
/// `FakeBackend`, spec §8).
abstract class Backend {
  /// Stream of incoming `FromEngine` protobuf frames.
  Stream<pb.FromEngine> get events;

  /// Stream of lifecycle transitions (starting, running, restarting, crashed, etc.).
  Stream<BackendLifecycleEvent> get lifecycle;

  /// Current lifecycle state.
  BackendStatus get status;

  /// Latest verified `Hello` received from the Backend, or null before handshake.
  pb.Hello? get hello;

  /// Last recorded freeze/hang info, if any.
  FreezeInfo? get lastFreeze;

  /// Human-readable version mismatch error when [status] is [BackendStatus.versionMismatch].
  String? get versionMismatchMessage;

  /// Human-readable startup/transport error when [status] is [BackendStatus.error].
  String? get errorMessage;

  /// Capabilities advertised in `Hello.capabilities` (spec §7.2).
  Set<String> get capabilities => Set<String>.unmodifiable(
        hello?.capabilities ?? const <String>[],
      );

  /// Whether the connected Backend advertised [capability].
  bool hasCapability(String capability) =>
      hello?.capabilities.contains(capability) ?? false;

  /// Starts the Backend and waits for the `Hello` handshake to settle.
  Future<void> start();

  /// Sends one `ToEngine` frame to the Backend.
  Future<void> send(pb.ToEngine message);

  /// Clears any restart limit and starts a fresh Backend session.
  Future<void> restart();

  /// Requests a clean shutdown (`ToEngine.shutdown`) and closes transport.
  Future<void> shutdown();

  /// Releases all resources (sockets, timers, streams, child processes).
  Future<void> dispose();
}

/// Typed convenience methods built purely on top of [Backend.send].
extension BackendCommands on Backend {
  Future<void> setCard(String folder) =>
      send(pb.ToEngine(setCard: pb.SetCard(folder: folder)));

  /// Sends the whole Setup: every binding, the FX song ([fxSong] empty:
  /// None, the blank song's Song FX), and the editor channel ([editorChannel]
  /// 0: Auto, 1..16: channel) (spec §5, §5.1, §7.3, spec-v2 §10.3).
  Future<void> setSetup(
    Map<int, String> bindings, {
    String fxSong = '',
    int editorChannel = 0,
  }) {
    final entries = bindings.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    return send(
      pb.ToEngine(
        setSetup: pb.SetSetup(
          bindings: [
            for (final e in entries)
              pb.SetupBinding(channel: e.key, path: e.value),
          ],
          fxSong: fxSong,
          editorChannel: editorChannel,
        ),
      ),
    );
  }

  /// Audition (spec §7.4). For a .wav, [startFrame] and [endFrame] pick a
  /// range in the file's own frames (spec-v2 §13.6: hearing a slice); both
  /// 0 is the whole file, [endFrame] 0 its end.
  Future<void> audition({
    required String path,
    int note = 60,
    int velocity = 100,
    int ms = 600,
    int startFrame = 0,
    int endFrame = 0,
  }) =>
      send(
        pb.ToEngine(
          audition: pb.Audition(
            path: path,
            note: note,
            velocity: velocity,
            ms: ms,
            startFrame: startFrame,
            endFrame: endFrame,
          ),
        ),
      );

  Future<void> sendNote({
    required int channel,
    required int note,
    int velocity = 100,
    required bool on,
  }) =>
      send(
        pb.ToEngine(
          note: pb.Note(
            channel: channel,
            note: note,
            velocity: velocity,
            on: on,
          ),
        ),
      );

  Future<void> setDevices({
    String audioOutput = '',
    List<String> midiInputs = const [],
    String delugePort = '',
  }) =>
      send(
        pb.ToEngine(
          setDevices: pb.SetDevices(
            audioOutput: audioOutput,
            midiInputs: midiInputs,
            delugePort: delugePort,
          ),
        ),
      );

  Future<void> renderPiece(pb.RenderPiece request) =>
      send(pb.ToEngine(renderPiece: request));

  Future<void> cancelRender(String id) =>
      send(pb.ToEngine(cancelRender: pb.CancelRender(id: id)));

  Future<void> play(String wavPath, double positionS) => send(
        pb.ToEngine(play: pb.Play(wavPath: wavPath, positionS: positionS)),
      );

  Future<void> seek(double positionS) =>
      send(pb.ToEngine(seek: pb.Seek(positionS: positionS)));

  Future<void> stopPlayback() => send(pb.ToEngine(stop: pb.Stop()));

  Future<void> playPiece(pb.Recipe recipe) =>
      send(pb.ToEngine(playPiece: pb.PlayPiece(recipe: recipe)));

  Future<void> stopPiece() => send(pb.ToEngine(stopPiece: pb.StopPiece()));

  Future<void> openSound(pb.OpenSound request) =>
      send(pb.ToEngine(openSound: request));

  Future<void> closeSound() =>
      send(pb.ToEngine(closeSound: pb.CloseSound()));

  Future<void> editSound(pb.Edit edit) => send(pb.ToEngine(edit: edit));

  Future<void> listFolder(String path) =>
      send(pb.ToEngine(listFolder: pb.ListFolder(path: path)));

  Future<void> getWaveform(String path, {int? start, int? end}) {
    final req = pb.GetWaveform(path: path);
    if (start != null) req.startFrame = Int64(start);
    if (end != null) req.endFrame = Int64(end);
    return send(pb.ToEngine(getWaveform: req));
  }

  Future<void> importSample(String hostPath) =>
      send(pb.ToEngine(importSample: pb.ImportSample(hostPath: hostPath)));

  /// ListDx7Bank (spec-v2 §13.4): a `.syx` file under `DX7/`. One reply:
  /// Dx7Bank or ErrorReply{list_dx7_bank}.
  Future<void> listDx7Bank(String path) =>
      send(pb.ToEngine(listDx7Bank: pb.ListDx7Bank(path: path)));

  /// LoadDx7Patch (spec-v2 §13.4): an edit, answered in the editor's queue
  /// by SoundChanged (with [load]'s seq) or ErrorReply{load_dx7_patch}.
  Future<void> loadDx7Patch(pb.LoadDx7Patch load) =>
      send(pb.ToEngine(loadDx7Patch: load));

  Future<void> getSoundXml() =>
      send(pb.ToEngine(getSoundXml: pb.GetSoundXml()));

  /// EditKit (spec-v2 §13.1): a drum after drum [after] (-1: first), from
  /// [xml] (one drum element, such as a `KitChanged.removed_xml`) or, without,
  /// the firmware's new drum; [selected] makes it the Kit's selected drum (the
  /// undo of a remove passes back its `removed_selected`). One reply:
  /// KitChanged or ErrorReply{edit_kit}.
  Future<void> addDrum({int after = -1, String? xml, bool selected = false}) =>
      send(
        pb.ToEngine(
          editKit: pb.EditKit(
            addDrum: xml == null
                ? pb.AddDrum(after: after, selected: selected)
                : pb.AddDrum(after: after, xml: xml, selected: selected),
          ),
        ),
      );

  Future<void> removeDrum(int index) => send(
        pb.ToEngine(
          editKit: pb.EditKit(removeDrum: pb.RemoveDrum(index: index)),
        ),
      );

  Future<void> moveDrum({required int from, required int to}) => send(
        pb.ToEngine(
          editKit: pb.EditKit(
            moveDrum: pb.MoveDrum(fromIndex: from, toIndex: to),
          ),
        ),
      );

  /// EditKit{set_drums} (spec-v2 §13.1, §13.6): every drum replaced by [xml]
  /// (drum elements, in order), drum [selected] the Kit's selected drum or
  /// none for null. The undo of a slice passes back its `removed_xml` and
  /// the index its `removed_selected` marks. One reply: KitChanged or
  /// ErrorReply{edit_kit}.
  Future<void> setDrums(List<String> xml, {int? selected}) => send(
        pb.ToEngine(
          editKit: pb.EditKit(
            setDrums: selected == null
                ? pb.SetDrums(xml: xml)
                : pb.SetDrums(xml: xml, selected: selected),
          ),
        ),
      );

  /// SliceSample (spec-v2 §13.6): the card WAV [path] sliced into the
  /// one-drum Editor Kit's drums, [count] equal slices or the manual
  /// [points] as (start frame, transpose) pairs. One reply: KitChanged
  /// (`removed_xml`: the drum it replaced) or ErrorReply{slice_sample}.
  Future<void> sliceSample(
    String path, {
    int count = 0,
    List<(int, int)> points = const [],
  }) =>
      send(
        pb.ToEngine(
          sliceSample: pb.SliceSample(
            path: path,
            count: count,
            points: [
              for (final (start, transpose) in points)
                pb.SlicePoint(start: start, transpose: transpose),
            ],
          ),
        ),
      );

  Future<void> saveSound({required String path, bool overwrite = false}) =>
      send(
        pb.ToEngine(
          saveSound: pb.SaveSound(path: path, overwrite: overwrite),
        ),
      );

  Future<void> sendToDeluge({
    required String id,
    required String path,
    pb.SendToDeluge_OnClash onClash = pb.SendToDeluge_OnClash.ASK,
  }) =>
      send(
        pb.ToEngine(
          sendToDeluge: pb.SendToDeluge(
            id: id,
            path: path,
            onClash: onClash,
          ),
        ),
      );

  Future<void> cancelSend(String id) =>
      send(pb.ToEngine(cancelSend: pb.CancelSend(id: id)));

  Future<void> roll(pb.Roll request) => send(pb.ToEngine(roll: request));

  static pb.Value numberValue(int number) => pb.Value(number: Int64(number));
  static pb.Value textValue(String text) => pb.Value(text: text);
}
