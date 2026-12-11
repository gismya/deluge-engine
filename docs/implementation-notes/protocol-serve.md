# The protocol and serve

Part of the [implementation notes](../implementation-notes.md): `proto/engine.proto`, code generation, and
`deluge-engine serve` (`engine/server/`): its handlers, render workers, the live firmware and shutdown.

## The protocol and code generation

- **Don't use Homebrew's `protoc` or pip-install protobuf:** Homebrew rolls forward and its Python is externally
  managed (PEP 668). `tools/gen_proto.py` and `tools/proto_env.py` use the versions pinned in `proto/versions.json`.
  (E10, E61)
- **Generated Python lives in `tools/proto_gen/`, not `tools/proto/`:** under `unittest discover -t .` a `tools/proto/`
  package collides with the top-level `proto/` folder. (E10)
- **Keep generated names clear of the target languages.** A message named `Error` shadows `dart:core.Error`; fields
  `old`/`new`/`template` become `new_()` and `new_3`; `GeneratedMessage.freeze()` turns `FromEngine.freeze` into
  `freeze_9` in Dart. After `tools/gen_proto.py`, grep `engine.pb.dart` for `_[0-9]+\b`: only `freeze_9` may have a
  tag suffix. (E10, G1, E41)
- **Refuse unimplemented `SoundPick` oneof arms explicitly:** `pick.path()` returns `""` when another arm is set, so an
  unchecked `xml` or `editor` pick reads as an empty path. (E41)

## Render workers and the `list` helper (`PiecesHandler`, `engine/server/pieces_handler.cpp`)

- **Reset SIGPIPE, SIGINT and SIGTERM to their defaults in a child:** an ignored signal survives exec. A render worker
  then ignores SIGPIPE itself, so it can remove its `.part` on EPIPE instead of dying and leaving it. (E15, E16)
- **Frames on stdout need fd 1 out of the firmware's way:** `claimStdoutForFrames()` dups stdout for the frames and
  points fd 1 at stderr, so a firmware `printf` can't corrupt a frame. (E15)
- **A worker's pid stays reserved until serve has decided** (`waitid(WNOWAIT)`, then reap under the mutex), so a
  CancelRender racing the exit never `kill()`s a reused pid. (E15)
- **A CancelRender for an unknown id gets no reply:** the GUI cancels what it thinks is pending on every new Seed, and
  a RenderDone may be on its way. (E15)
- **A CancelRender can come while a RenderPiece with an `editor` pick still waits in the live queue,** where the
  PiecesHandler doesn't know its id yet and stays silent. The LiveEditor keeps those ids and hands each render on with
  `editorRendersMutex_` held, so a cancel finds it in one place or the other. (E47)
- **Two renders started together finish in either order:** a test waiting for each in turn must look at what it has
  already received, or it waits out its timeout for a RenderDone it read while waiting for the other. (E47)
- **`Templates` follows `Genres` whenever the card's lists go out** (a SetCard, a save's refresh), so a test helper that
  stops at Genres leaves a Templates frame behind for the next "the next message" read; wait for `templates` instead.
  (E49)
- **Renders wait while the `list` helper runs:** a worker on the card being built waits on the image's lock and sends
  nothing, and was killed as HANG. (E15)

## The live firmware in serve (`LiveHandler`, `LiveEditor`, `ServeLive`)

- **The firmware boots once per process,** so a `SetCard` naming another folder makes serve exit 75 for a restart.
  A boot that fails before the firmware starts must leave nothing behind (`ServeLive` drops its `Pump` and
  `LiveEngine`), or every later boot is refused. (E12, G7, G10)
- **With no audio output running nothing pulls the FIFO, so a posted command never runs;** the live thread checks every
  50 ms whether serve is shutting down. (E12)
- **Every protocol test that sends `SetCard` boots a live firmware and opens MIDI in:** pass `--no-midi` where MIDI
  doesn't matter. (E12)
- **Never answer an `Edit` from the protocol thread:** every Edit gets one reply in order (spec-v2 §10.3), so its
  refusals are decided in the live thread's job queue, and an early ErrorReply{edit} would overtake queued Edits'
  replies. `unloadSetup` frees the Editor sound, so `runPlayPiece` writes it out first and reopens it after StopPiece.
  (E44)
- **A save's card refresh is a `SetCard` the live thread hands straight to `next`,** past the LiveHandler's own boot
  and card-change logic, after `SoundSaved` has gone out: the GUI takes the refresh's `CardStatus` frames as a
  same-folder refresh only once the save is answered, and ends it at the `Catalog`. (E45, G24)

## Devices

- **Devices goes out right after Hello,** so a test reading "the next message after Hello" must skip it. (E16)
- **CoreMIDI's change callback runs with its locks held:** hand the list to another thread before sending. (E12)
- **SetDevices passes along a handler chain** (SendHandler → LiveHandler → PlayerHandler). A new field goes to the
  handler that owns it, and every handler in front must pass the message on. (E16, E12, E61)

## Shutdown

- **serve must send Heartbeats until the socket closes,** because `onShutdown()` can wait a long time (a first boot's
  card build can't be cancelled). Without it a card change during the first build looked like a HANG to the app.
  (E24)
- **Hello's capabilities come in the handler chain's order** (each handler appends its own after its `next`'s), and
  `test_protocol` checks the exact list: a handler added to the chain moves it. (E53)
- **A name cut by bytes can split a UTF-8 character:** APFS refuses the file (EILSEQ), and a proto string field
  holding the broken text makes the client fail on the whole frame ("String field had bad UTF-8"). Cut with
  `utf8_text::cut` (code points, as card_folder counts them, never off a combining mark) and pass text that may hold a
  disk's bytes through `utf8_text::valid`; APFS also caps a name at 255 bytes, which 100 four-byte characters pass. (E53)
- **A new editor message needs three switches:** `LiveEditor::takes` and `LiveEditor::handle`, and also the case list in
  `LiveHandler::handle` that passes editor kinds on to the LiveEditor. Missing the last, the message falls through and
  gets no reply at all, so a queue-order test only times out. (E58)
