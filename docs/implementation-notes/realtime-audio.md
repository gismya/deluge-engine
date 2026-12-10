# The real-time pump and audio output

Part of the [implementation notes](../implementation-notes.md): `engine/pump/` (the pump, the mixer, the backends,
the Render player) and `play`. MIDI into the pump is in [midi.md](midi.md).

## The mixer and the backends

- **The mixer works in int32, not float.** Frames are the SSI ring's interleaved stereo int32, and a WAV's 24-bit
  samples shift into the same word exactly. With one source the mixer copies its frames untouched, so a null-backend
  capture is bit for bit what the source gave. Only the CoreAudio callback converts to float. (E21)
- **`Mixer::removeSource` waits on an epoch, not a lock.** `pull()` bumps an epoch to odd on entry and to even on
  exit; `removeSource` clears the slot and, if the epoch is odd, waits for it to change. Every atomic is seq_cst on
  purpose. The audio thread never blocks. `Mixer::waitForPull()` is the same wait. (E21, E16)
- **`FifoSource` counts no underrun until the pull after the first frame arrives.** Before that the engine is still
  starting. Read `underruns()`; don't count silent pulls. (E21)
- **The output watch uses listener blocks on a private serial queue.** `AudioObjectRemovePropertyListenerBlock`
  doesn't promise that a queued notification won't run, so `~CoreAudioWatch` runs an empty `dispatch_sync` on the
  queue before it frees the callback. CoreAudio sends several notifications for one change, so `OutputListTracker`
  passes on only real changes. (E21)
- **`--audio null` and `--audio default` are keywords.** A device named `null` or `default` is reached by its UID
  (`deluge-engine outputs` prints it). A NAME matches an output's name first, then its UID; with two outputs of one
  name, the first CoreAudio lists wins. (E21)
- **`--audio null` pins the null backend in serve.** SetDevices then changes nothing ("keeping the null output"). The
  GUI sends SetDevices with an empty output (the system default) as soon as it connects, so without the pin a test
  against `serve --audio null` would open the speakers. serve's own default is `--audio default`, for the app: every
  test and agent run passes `--audio null`. (E16)
- **No test opens a device.** The checks build `coreaudio_output.cpp`, list outputs, and install and remove the watch.
  `--audio NAME` with a name that matches nothing fails at the lookup, before any AudioUnit exists, which is how the
  tests reach that path safely. `tests/tools/test_apple_code_guard.py` keeps Apple headers in the backends (spec
  §3.5). (E21)
- **A named output that goes away falls back to the default.** `OutputSwitch::outputsChanged` (fed by
  `watchOutputs`) plays to the system default and sends `ErrorReply{set_devices}` when the chosen output leaves the
  list, and goes back when it returns. The switch always stops the old backend before it starts the new (one puller
  per Mixer). (E16)
- **The null backend starts its schedule again after a late wake.** Its timer thread pulls one period, then sleeps
  until that period has "played", with deadlines from a fixed start. Catching up on missed periods back to back (a
  burst no device makes) underran the FIFO however fast the engine was. It moves its schedule to now and counts a late
  wake (`backend_late_wakes`); it never runs faster than real time. (E8)
- **The FIFO target must be at least the device's buffer.** A backend that takes more frames per pull than the FIFO
  holds underruns on every pull. The null backend takes 256, CoreAudio's default buffer is 512; `play --fifo FRAMES`
  raises it. The Engine doesn't report the device's buffer size. (E8)

## The pump (`deluge-engine play`, the live engine)

- **The pump paces inside the DMA sink, not between `render()` calls.** `Engine::setFrameSink` hands every frame the
  simulated DMA plays to `Pump::deliver()`, which waits while the FIFO holds its target; the virtual clock moves only
  as the firmware reads it, so virtual time stands still meanwhile. Pacing between `render()` calls isn't enough: a
  preset load yields to the scheduler and plays audio for as long as it takes, all inside one `render()`. (E8)
- **A frame sink means `render()` keeps no leftover frames.** Frames past `render()`'s target go only to the sink;
  `pendingFrames` stays empty. The pump calls `render(nullptr, 128)` in a loop. (E8)
- **The command queue's host task is registered only by `setHostTask`.** Priority 30 (a gap deluge.cpp leaves),
  `RESOURCE_SD | RESOURCE_SD_ROUTINE`, so the scheduler never starts it while `sdRoutineLock` is set or a card read
  runs. An offline render never registers it, so the goldens' scheduling doesn't change. The firmware has room for 25
  tasks. (E8)
- **Commands are never re-entered.** A preset load yields to the scheduler, which runs the host task again;
  `CommandQueue::runOne` (and the trampoline) return at once while a command runs (spec §3.8). (E8)
- **The engine thread waits on a signal, not a timer.** `deliver()` waits on a semaphore that the mixer's source
  releases after every pull (`pushMidi` and `stop()` release it too), with no timeout. Apple's libc++ implements
  `try_acquire_for` as a poll with sleeps, while `acquire()` blocks in the kernel. A fixed 0.5 ms poll woke tens of ms
  late on a loaded machine (or under `taskpolicy -b`), and the 512-frame FIFO ran dry. `counting_semaphore::release`
  is an atomic and a wake, safe on the audio thread. Wait the same way wherever a thread follows the audio: macOS
  coalesces a busy or low-priority thread's timers. (E8, E16, E25)
- **The engine thread and the null backend's timer run in the real-time class.** `makeThreadRealtime` (in
  `coreaudio_output.cpp`, the one place Apple code may go) sets Mach's time-constraint policy: period two run chunks
  (256 frames), half of it to compute. The engine thread takes it after the boot, so the boot doesn't get it demoted.
  `play` prints `realtime=1` when granted. Under `taskpolicy -b` it changes nothing. (E8)
- **Read `play`'s stats before blaming the firmware for underruns:** `engine_load` (share of wall time not waiting for
  room; near 1 means it can't keep up), `max_wait_ms` (far over a backend period means the OS woke it late) and
  `backend_late_wakes`. serve prints the same at exit (`serve: live: engine_load=… max_wait_ms=… underruns=…
  realtime=… fifo=… backend_late_wakes=…`). (E8, E12)
- **`play`'s latency** (`tests/pump/test_play.py` prints it): from the backend frame a note-on is pushed at to the
  first sounding frame, 438 or 657 frames (9.9 or 14.9 ms) with the 512-frame FIFO, before the device buffer. The two
  values are what the FIFO holds when the byte goes in (256 or 512: the null backend takes 256 per pull). Add the
  firmware rendering up to 128 frames ahead, and on a device its buffer (CoreAudio's default 512 frames: 11.6 ms). (E8)
- **Stopping can't hang on a stuck engine thread.** `Pump::stop()` waits up to the watchdog's 2 s for the engine
  thread, then reports HANG (onHang, once, whoever sees it first) and only then joins; the watchdog stays on until the
  join. `play`'s SIGINT/SIGTERM handler puts the default back, so a second Ctrl-C ends it. (E8)
- **The watchdog's HANG backtrace is the watchdog's own thread** (no portable way to take another thread's).
  `loaded:` is right. `handleFreeze` reads the loaded name from a ring of four snapshots that `setFreezeLoadedContext`
  publishes atomically; the virtual time it prints is a plain read of the stuck thread's 64-bit clock (whole on arm64,
  at worst stale). (E8)
- **`play`'s MIDI-file feed waits on the mixer, not a timer.** `--midi-file`/`--notes` events go in from a feeder
  thread that waits on `Mixer::setPullSignal()`'s semaphore, released after every pull. A 1 ms poll on the main thread
  woke up to ~0.3 s late on a loaded machine and merged two notes into one onset. `play --test-log-midi` prints
  `play: pushed … at backend frame N (due M)` per event. (E25)

## The Render player (`engine/pump/player.h`)

- **The A/B switch swaps a cue, not a source.** `PlayerSource` reads one immutable `Cue` (track, start, end) through
  an atomic pointer; `play()`/`seek()`/`stop()` store a new one and the audio thread moves to it between two blocks.
  The old cue (and its track, if no cache holds it) is freed on the control thread after `Mixer::waitForPull()`. (E16)
- **The player's position is one atomic word**, `(cue serial << 48) | frame`, so the control thread never pairs a new
  cue's serial with the old cue's frame. Until the audio thread has run the new cue, `status()` reports its start.
  (E16)
- **Position runs on the audio clock, not a timer.** The audio thread releases a semaphore every 4410 frames of a cue
  (and at its end); the player's thread waits on it untimed and sends Position when the frame has moved. A
  `wait_until(now + 100 ms)` drifted and was coalesced (8-12 Positions in 2 s under load). (E16)
- **A deleted file keeps playing unless someone looks.** The player plays from memory, so the player's thread `stat`s
  the file on every Position tick and stops with `ErrorReply{command: "play"}` when it's gone. (E16)
- **Decoding happens on the player's thread, not the protocol thread.** A 20-minute Render is 106 MB of 24-bit WAV and
  423 MB decoded, which would hold Heartbeat back. The last 3 decoded files stay cached (keyed by path, checked against
  size, mtime and inode), so switching A and B decodes nothing after the first time. (E16)
