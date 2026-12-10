# MIDI input

Part of the [implementation notes](../implementation-notes.md): CoreMIDI input (`engine/pump/coremidi_*.cpp`), the
pump's MIDI queues, and MIDI in Setup mode. Sending to a Deluge is in [send.md](send.md); MIDI test flakes in
[checks.md](checks.md).

## CoreMIDI

- **CoreMIDI's notifications need a run loop.** A client's notify block runs on the run loop that was current when the
  process *first* called `MIDIClientCreate`. The CLI and serve run none on their main thread, so the process has one
  client (the hub, `coremidi_hub.cpp`) on a thread of its own that runs `CFRunLoopRun` with a never-firing timer (a run
  loop with no source returns at once). Anything that calls `MIDIClientCreate` before the hub (a test's sender) steals
  the notifications: `test_midi_in --loopback` opens the backend first. Input and the Deluge link share the hub. (E9,
  E61)
- **A cold CoreMIDI server can take more than the hub's 5 s** to answer the first `MIDIClientCreate`.
  `test_deluge_midi --loopback` then prints SKIP. (E61)
- **`coremidi_hub.h` passes CoreMIDI refs as `uint32_t`** (`MIDIObjectRef` is a `UInt32`, checked by a
  `static_assert`): a header can't include `<CoreMIDI/...>` under the Apple-code guard; only `coremidi_*.cpp` may. (E61)
- **Ports opened for `kMIDIProtocol_1_0` get UMP words, not bytes.** CoreMIDI converts every source to MIDI 1.0 UMP
  (type 2 voice, type 1 system, type 3 SysEx7 in pieces of 6 bytes). `umpToMidi1` turns each message back into the
  bytes the firmware's DIN parser wants; F0 goes on a SysEx's first piece and F7 on its last. The legacy byte API
  (`MIDIInputPortCreateWithBlock`, `MIDIPacketList`) is deprecated. (E9)
- **Which source an event came from.** The input connects each source with its own ref as the connection refCon, and
  the receive block reads it back as `srcConnRefCon`. While a Deluge link is open, `divertedSysexSource()` holds the
  Deluge's source and the input drops that source's SysEx7 messages (`MidiReceiver::receive`'s `dropSysex`), so the
  replies reach only the sender. The link sets it before it connects its own port. (E61)
- **Disposing a port vs. a late callback.** The receive block holds a `shared_ptr<MidiReceiver>`, and
  `MidiReceiver::close()` waits until no call is inside the sink, so the pump can go once the `MidiInput` is destroyed
  even if CoreMIDI delivers once more. (E9)
- **`--midi-in all` takes every source on the Mac**, including another worktree's test sources and a running
  DelugEmu's `Deluge Port 1-3` (clock `F8` and Deluge SysEx `F0 00 21 7B …`). A `pump` test that counts bytes then
  fails for reasons outside the change; `tools/check.py` runs `pump` alone, but a DelugEmu or a run outside the shared
  lock can still reach it. (E24, #123, T1)

## The pump's MIDI queues

- **One producer per queue.** CoreMIDI calls one client's receive blocks from its receive thread, but that isn't
  documented: `MidiReceiver` counts threads in, and a second one that arrives while one is inside drops its message
  (counted in `bytesDropped`). `play` refuses `--midi-in` with `--midi-file`/`--notes` for the same reason. (E9)
- **The GUI's notes go through a second queue.** The pump's MIDI queue is single-producer (the CoreMIDI callback);
  the GUI's `Note` messages come from the protocol thread through `Pump::postMidi`, a queue whose producers take a
  mutex. `pump.post` (the command queue) would wait behind a preset load, and notes must not. The engine thread drains
  each queue to empty before it reads the other, and a pop that empties a queue ends on a message boundary, so neither
  stream is cut inside a message. (E12)
- **A SysEx from CoreMIDI comes in pieces,** so the posted queue waits while one is open, but at most 50 ms
  (`PumpOptions::sysexHoldLimit`) of silence from the input, and not at all once a push was dropped: an F7 can be lost
  (a full queue, an input unplugged mid-dump), and a hold without a limit kept every Note back. A posted Note's status
  byte ends the open SysEx in the firmware's parser, but the parser keeps the Note's running status, so the rest of the
  cut SysEx would play as Note Ons. Once the input's stream is cut (the hold ended without its F7), the pump drops the
  input's data bytes until its next status byte (`midiBytesDropped`); real-time bytes still go through. (E12)
- **A dropped push cuts the stream at the drop, on the producer side.** `Pump::pushMidi` keeps `pushCut_` after a push
  the queue refused, and strips the data bytes of later pushes until a status byte (real-time bytes pass). A drain-side
  cut alone came too late: a message queued before the drop ended it with its status byte, and the rest of the dropped
  SysEx followed as running-status Note Ons (`test_pump`'s `testPumpCutStartsAtTheDrop`). `pushMidi` returns false
  when the cut lets a real-time byte through and the queue refuses it; stripped data bytes alone still return true
  (`pump.h`). (E32, E33)
- **MIDI goes in while the engine thread waits.** `deliver()` drains the MIDI queues each time it wakes with the FIFO
  full, and the engine loop drains them before each 128-frame chunk: draining only between chunks would add up to a
  backend period to every note. Bytes the firmware's DIN input ring refuses count in `midi_dropped`. (E8)

## MIDI in Setup mode

- **External MIDI on the audition's channel is dropped in `Engine::midi`.** The audition instrument is bound with no
  cable (any input), so a keyboard on its channel would play it. Its own notes go straight into the DIN ring
  (`injectDinMidi`), so Setup mode's `Engine::midi` drops channel messages on the audition's channel. It follows running
  status across calls: data bytes after a dropped status byte are dropped too, even if the audition has gone in
  between. (E12)
- **serve's `Note` is the Engine's own MIDI, never rewritten to the editor's channel.** The pump hands `postMidi`'s
  bytes to `PumpEngine::midi(…, external=false)`, and `Engine::midi` rewrites only external bytes while an empty Setup's
  Editor sound takes every channel (spec-v2 §5.2). A `Note` on channel 0 is the editor's: `Engine::editorNote`, posted
  to the engine thread (it reads the editor's channel there). (E44)
- **Tests use a virtual input name of their own** (`--midi-virtual-name`, the test's pid or a uuid): the virtual input
  is visible to every app on the Mac, and two runs with the same name would hear each other. (E9)
