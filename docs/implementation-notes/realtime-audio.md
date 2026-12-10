# The real-time pump and audio output

Part of the [implementation notes](../implementation-notes.md): `engine/pump/` (the pump, the mixer, the backends,
the Render player) and `play`. MIDI into the pump is in [midi.md](midi.md).

## The mixer and the backends

- **`Mixer::removeSource` waits on an epoch, not a lock,** so the audio thread never blocks. Every atomic is seq_cst on
  purpose. (E21, E16)
- **`FifoSource` counts no underrun before the first frame arrives:** read `underruns()`, don't count silent pulls.
  (E21)
- **`AudioObjectRemovePropertyListenerBlock` doesn't stop a queued notification,** so `~CoreAudioWatch` runs an empty
  `dispatch_sync` on the queue before freeing the callback. CoreAudio also sends several notifications per change.
  (E21)
- **`--audio null` and `--audio default` are keywords;** a device with either name is reached by its UID. (E21)
- **`--audio null` pins the null backend in serve,** since the GUI sends SetDevices with the system default as soon as
  it connects; without the pin a test would open the speakers. (E16)
- **No test opens a device:** `--audio NAME` with an unknown name fails before any AudioUnit exists, which is how tests
  reach that path. (E21)
- **The null backend moves its schedule to now after a late wake.** Catching up on missed periods back to back (a
  burst no device makes) underran the FIFO however fast the engine was. (E8)
- **The FIFO target must be at least the device's buffer** (null takes 256 frames, CoreAudio defaults to 512), or
  every pull underruns. The Engine doesn't report the device's buffer size. (E8)

## The pump (`deluge-engine play`, the live engine)

- **Pace inside the DMA sink, not between `render()` calls:** a preset load plays audio for as long as it takes, all
  inside one `render()`. (E8)
- **With a frame sink, `render()` keeps no leftover frames;** everything past its target goes only to the sink. (E8)
- **An offline render never registers the host task,** so the goldens' scheduling doesn't change; the scheduler has
  room for 25 tasks. Commands are never re-entered: a preset load yields and the scheduler runs the host task again.
  (E8)
- **Wait on a semaphore, never a timed poll, wherever a thread follows the audio.** Apple's libc++ implements
  `try_acquire_for` as a poll with sleeps, and macOS coalesces a busy or low-priority thread's timers: a 0.5 ms poll
  woke tens of ms late and the 512-frame FIFO ran dry. (E8, E16, E25)
- **The engine thread takes the real-time class after the boot,** so the boot doesn't get it demoted. (E8)
- **Read `play`'s stats before blaming the firmware for underruns:** `engine_load` near 1 means it can't keep up,
  `max_wait_ms` far over a period means the OS woke it late. serve prints the same at exit. (E8, E12)
- **`Pump::stop()` must not hang on a stuck engine thread:** it reports HANG after the watchdog's 2 s, then joins. (E8)
- **The watchdog's HANG backtrace is the watchdog's own thread,** not the stuck one's; `loaded:` is right. (E8)

## The Render player (`engine/pump/player.h`)

- **The player's position is one atomic word** (`(cue serial << 48) | frame`), so a new cue's serial is never paired
  with the old cue's frame. (E16)
- **Position runs on the audio clock, not a timer:** a `wait_until(now + 100 ms)` drifted and was coalesced. (E16)
- **The player plays from memory, so a deleted file plays on unless someone looks:** its thread `stat`s the file on
  every Position tick. (E16)
- **Decode on the player's thread, never the protocol thread:** a 20-minute Render is 423 MB decoded and would hold
  Heartbeat back. (E16)
