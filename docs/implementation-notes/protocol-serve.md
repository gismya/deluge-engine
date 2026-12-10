# The protocol and serve

Part of the [implementation notes](../implementation-notes.md): `proto/engine.proto`, code generation, and
`deluge-engine serve` (`engine/server/`): its handlers, render workers, the live firmware and shutdown.

## The protocol and code generation

- **Pinned codegen and Python protobuf (`proto/versions.json`).** Homebrew's `protobuf` rolls forward, so
  `tools/gen_proto.py` pins `protoc` (verified by SHA-256, downloaded if PATH's differs) and `protoc_plugin` (installed
  into an isolated `PUB_CACHE` under `~/.cache/deluge-engine/proto/`). Homebrew Python is PEP 668 externally managed,
  so `tools/proto_env.py` uses `sys.executable` when it already has the pinned `protobuf`, and otherwise bootstraps a
  cached, lockfile-guarded venv under `~/.cache/deluge-engine/proto/`. Test folders that talk protobuf run under it
  (`check.py`'s `SPECIAL_FOLDERS`: `"python": "proto"`). (E10, E61)
- **Generated Python lives in `tools/proto_gen/`, not `tools/proto/`.** `unittest discover -t .` puts the repo root on
  `sys.path`, where a `tools/proto/` package collides with the top-level `proto/` folder as a namespace package. Dart
  bindings live in `gui/lib/proto/`. (E10)
- **Keep generated names clear of the target languages.** A message named `Error` shadows `dart:core.Error` in every
  file that imports `engine.pb.dart` (the reply is `ErrorReply`, oneof field `error`). Field names `old`/`new`/
  `template` become `new_()` / `template_()` in C++ and `new_3` in Dart (`SettingChange` uses `old_value`/`new_value`,
  `Roll` uses `template_id`). `package:protobuf`'s `GeneratedMessage` has a `freeze()` method, so v1's
  `FromEngine.freeze` is `FromEngine_Kind.freeze_9` / `msg.freeze_9` in Dart (its tag). After `tools/gen_proto.py`,
  grep `gui/lib/proto/engine.pb.dart` for `_[0-9]+\b`: only `freeze_9` may have a tag suffix. (E10, G1, E41)
- **Refuse unimplemented `SoundPick` oneof arms explicitly.** Moving `SoundPick.path` (tag 3) into `oneof sound` with
  `xml` (4) and `editor` (5) is wire-compatible, and `pick.path()` returns `""` when another arm is set.
  `render_messages.cpp` refuses `pick.has_xml() || pick.has_editor()` until E47 implements them, so they aren't taken
  as empty paths. (E41)

## Render workers and the `list` helper (`PiecesHandler`, `engine/server/pieces_handler.cpp`)

- **serve runs no firmware for SetCard's catalog or RenderPiece.** Both are child processes of the same binary:
  `deluge-engine list --card F` and `deluge-engine render --piece --frames ID ...` per render, so a freeze or hang ends
  only that child. Children get stdin from `/dev/null`, inherit serve's stderr (the log), and get SIGPIPE, SIGINT and
  SIGTERM back at their defaults (an ignored signal survives exec). A render worker then ignores SIGPIPE itself: when
  serve dies, its next frame write fails with EPIPE, and it removes its `.part` (and a finished WAV whose RenderDone
  can't be delivered) and exits 1. Dying of SIGPIPE left the `.part` behind. Spawning: see
  [storage.md](storage.md). (E15, E16)
- **Frames on stdout need fd 1 out of the firmware's way.** `claimStdoutForFrames()` dups the old stdout for the frames
  and points fd 1 at stderr, so a `printf` in the firmware can't corrupt a frame. (E15)
- **A worker's pid stays reserved until serve has decided.** Its reader thread waits with `waitid(WNOWAIT)`, then
  reaps under the handler's mutex, so a CancelRender racing the exit can never `kill()` a reused pid. (E15)
- **RenderDone waits for the worker to exit.** Progress goes on as it comes; the terminal frame is held until the
  process is gone. A WAV is a Render only once its RenderDone is sent: when serve doesn't pass one on (cancelled, hung,
  shut down, failed, or crashed after the rename) it deletes the WAV, and it removes `<wav_path>.part` after every
  worker. A CancelRender for an id serve doesn't know gets no reply (the GUI cancels what it thinks is pending on every
  new Seed, and a RenderDone may be on its way). (E15)
- **Renders wait while the `list` helper runs.** A worker on the card the helper is building waits on the image's
  build lock and sends nothing, so a long build got it killed as HANG. The queue starts again when the helper exits.
  (E15)
- **A hang in a worker is serve's to see.** An offline worker has no watchdog. serve kills a worker that sends no
  frame for 60 s (`--worker-stall-s`) and reports `RenderFailed{freeze_code: HANG}`. A worker sends progress at most
  every 0.1 s of wall time, and on each file of a card image build. The `list` helper gets three times as long: it
  sends nothing while it boots and rolls. (E15)

## The live firmware in serve (`LiveHandler`, `ServeLive`)

- **The firmware boots once per process, so serve can't change cards under it.** `Engine::boot` refuses a second boot
  (the firmware is all globals). serve boots on the first `SetCard`; a `SetCard` naming another folder gets
  `ErrorReply{set_card, reason: REASON_CARD_RESTART}`, and serve stops and exits 75 (EX_TEMPFAIL). The GUI starts a
  new Engine and sends the card again (spec §7.7). The same folder again is fine (compared as real paths, so a
  trailing slash or a symlink is the same card; a copy is another). A boot that fails before the firmware starts (a
  missing folder) leaves nothing behind: `ServeLive` drops its `Pump` and `LiveEngine` when `Pump::start` fails, or
  every later boot would be refused. A failure after the firmware started restarts serve the same way, with
  `REASON_UNSPECIFIED`. (E12, G7, G10)
- **Live commands never block the protocol thread.** `SetSetup` and preset `Audition` run on the LiveHandler's live
  thread, one at a time: each is posted to the engine thread and waited for there, so Heartbeat goes on during a long
  load. With no audio output running nothing pulls the FIFO and a posted command never runs; the live thread checks
  every 50 ms whether serve is shutting down. (E12)
- **Every protocol test that sends `SetCard` boots a live firmware,** playing in real time on the null output until
  Shutdown. serve also opens MIDI in (every input, plus a virtual input) at connect: `tests/protocol/test_live.py`
  passes `--no-midi` where MIDI doesn't matter, and its MIDI test uses a virtual input name of its own. Where CoreMIDI
  can't be reached, serve logs it and runs without MIDI. (E12)
- **`serve --test-boot-gate FILE` holds the first boot until FILE exists** (test_live). (E24)
- **Every Edit has exactly one reply, in order** (spec-v2 §10.3). OpenSound, CloseSound, Edit and GetSoundXml are
  live-thread jobs in the same unbounded queue as the boot, SetSetup, Audition, PlayPiece and StopPiece, so a reply
  never overtakes an earlier Edit's and no Edit is dropped. Whole-edit refusals (no card, a Piece playing live, no sound
  open, busy) are ErrorReply{edit}, decided when the job's turn comes. Never answer an Edit from the protocol thread: an
  early ErrorReply{edit} would overtake the SoundChanged of Edits still queued. (E44)
- **The recovery copy is the live thread's timer.** `runJobs` waits for a job or for `recoveryDue_` (1 s after the last
  Edit that changed something), and a due copy runs before the next job. GetSoundXml, PlayPiece and the copy all write
  `_ENGINE/EDITOR.XML` through the overlay writer (`Engine::writeSound`), which finishes running ramps first. (E44)
- **PlayPiece keeps the Editor sound in the LiveHandler, not the Engine.** `unloadSetup` frees it (E42); the live thread
  writes it first and opens the bytes again after StopPiece's SetupApplied, with no SoundOpened (the GUI's undo stays
  valid). A sound that can't be written keeps the Piece from playing. (E44)

## Devices

- **Devices goes out right after Hello** (`RequestHandler::onConnect`). A test that reads "the next message after
  Hello" must skip it, as it skips Heartbeat. (E16)
- **Devices carries both lists every time.** The GUI replaces its outputs and its MIDI inputs on each `Devices`. The
  audio side (PlayerHandler) and the MIDI side (LiveHandler) report through one `DevicesReporter`, which sends both
  whenever either changes. CoreMIDI's change callback runs with its locks held, so the LiveHandler hands the list to
  its report thread, which also sends `MidiActivity`. (E12)
- **Each handler applies its own part of SetDevices and passes it on.** The chain is SendHandler (`deluge_port`) →
  LiveHandler (`midi_inputs`) → PlayerHandler (`audio_output`, the last to take it). A new field goes to the handler
  that owns it, and every handler in front of that one must pass the message on. (E16, E12, E61)

## Shutdown

- **serve sends Heartbeats until the socket closes.** `serveClientFd`'s `handler.onShutdown()` can wait a long time
  (LiveHandler waits
  for a first boot in progress, card image build included, which can't be cancelled). It runs on a thread of its own
  while the protocol thread sends a Heartbeat every interval, repeating the last stats (`heartbeatStats` isn't called
  while the handler comes apart). The socket closes only when `onShutdown` returns, and the app gets the exit status
  within its 1 s grace (see [gui.md](gui.md)). Without this a card change during the first card build looked like a
  HANG to the app. (E24)
