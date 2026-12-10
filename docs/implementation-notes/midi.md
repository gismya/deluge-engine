# MIDI input

Part of the [implementation notes](../implementation-notes.md): CoreMIDI input (`engine/pump/coremidi_*.cpp`), the
pump's MIDI queues, and MIDI in Setup mode. Sending to a Deluge is in [send.md](send.md); MIDI test flakes in
[checks.md](checks.md).

## CoreMIDI

- **CoreMIDI's notifications run on the run loop that was current at the process's *first* `MIDIClientCreate`.** The
  process has one client (the hub, `coremidi_hub.cpp`) on its own run-loop thread; anything that creates a client
  before the hub (a test's sender) steals the notifications. (E9, E61)
- **A cold CoreMIDI server can take more than the hub's 5 s** to answer the first `MIDIClientCreate`;
  `test_deluge_midi --loopback` then prints SKIP. (E61)
- **Only `coremidi_*.cpp` may include `<CoreMIDI/...>`** (the Apple-code guard), so `coremidi_hub.h` passes refs as
  `uint32_t`. (E61)
- **Ports opened for `kMIDIProtocol_1_0` get UMP words, not bytes,** SysEx7 in pieces of 6; `umpToMidi1` turns them
  back into the bytes the firmware's DIN parser wants. (E9)
- **While a Deluge link is open, MIDI input drops the Deluge source's SysEx** (`divertedSysexSource()`), so replies
  reach only the sender. The link sets it before it connects its own port. (E61)
- **CoreMIDI may call a receive block once more after a port is disposed:** `MidiReceiver::close()` waits until no call
  is inside the sink. (E9)
- **`--midi-in all` takes every source on the Mac,** including another worktree's test sources and a running
  DelugEmu's ports, so a byte-counting `pump` test can fail for reasons outside the change. (E24, #123, T1)

## The pump's MIDI queues

- **Each queue has one producer.** That CoreMIDI calls one client's blocks from one thread isn't documented:
  `MidiReceiver` drops a message from a second thread (`bytesDropped`), and `play` refuses `--midi-in` with
  `--midi-file`/`--notes`. (E9)
- **The GUI's notes don't go through `pump.post`,** which waits behind a preset load: they go through
  `Pump::postMidi`'s own queue. Each queue drains to empty on a message boundary before the other is read. (E12)
- **A SysEx hold must have a limit** (`sysexHoldLimit`, 50 ms): an F7 can be lost, and an unlimited hold kept every
  Note back. A Note's status byte ends the cut SysEx but leaves running status, so the rest of the SysEx would play as
  Note Ons: drop the input's data bytes until its next status byte. (E12)
- **Cut a stream on the producer side, at the drop** (`Pump::pushMidi`'s `pushCut_`). A drain-side cut came too late:
  a message queued before the drop gave running status to the dropped SysEx's rest. (E32, E33)
- **Drain MIDI each time `deliver()` wakes with the FIFO full,** not only between chunks, or every note gains up to a
  backend period. (E8)

## MIDI in Setup mode

- **External MIDI on the audition's channel is dropped in `Engine::midi`,** since the audition instrument is bound to
  any input. The filter follows running status across calls, even if the audition has gone in between. (E12)
- **serve's `Note` must reach `Engine::midi` with `external=false`** (the pump's `postMidi` queue does this), or an
  empty Setup's Editor sound rewrites it to the editor's channel (spec-v2 §5.2). (E44)
- **Tests use a virtual input name of their own** (`--midi-virtual-name`): virtual inputs are visible to every app on
  the Mac, and two runs with the same name hear each other. (E9)
