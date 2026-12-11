# Sending to a Deluge

Part of the [implementation notes](../implementation-notes.md): `engine/send/`, `deluge-engine send`, the
`SendToDeluge` route in serve (`engine/server/send_handler.cpp`) and the CoreMIDI link
(`engine/pump/coremidi_deluge.cpp`). It talks the firmware's smSysex file API
(`firmware/src/deluge/storage/smsysex.cpp`).

## Keeping agents off a real Deluge

- **The `DELUGE_ENGINE_NO_DELUGE_MIDI` check is in `main.cpp` and `send_cmd.cpp`, not in `openDelugeMidiLink`,** so
  `test_deluge_midi --loopback` can still open its virtual endpoints. Tests that send use `--deluge-udp`. (E61)
- **The Engine's own virtual input is named "Deluge Engine",** so "the port whose name contains Deluge" would pick the
  Engine itself: `delugePortCandidates` leaves it and `--midi-virtual-name` out. (E61)

## smSysex quirks

- **`assignSession` replies with command `0x04` and `msgId = 0`, not `0x05`** (`startDirect()`): match `^session` on
  `"tag"`, or `session` times out with "no file API". (E48)
- **Request JSON must end with `}` directly before the `0x00`** (`writeBlock()` matches `}` twice), and wire paths must
  start with `/`. Over DIN, replies share a 1024-byte TX buffer, so `read` requests stay at 512 data bytes. (E48)
- **A `dir` reply over 1 KiB never comes over DIN** (`MIDICableDINPorts::sendSysex` drops a frame that won't fit the
  TX buffer whole), and the fake Deluge is DIN-over-UDP: 12 entries with 50-character names already time out. Ask
  for a few entries a time. (E55)
- **`dir` writes names raw** (CP437 with `FF_LFN_UNICODE 0`, no JSON escaping) and sizes through an `int32_t`
  attribute: a folder holding a non-ASCII name puts bytes of 0x80 or more in the SysEx reply. Untested on hardware;
  the sender falls back to `open` per sample when a folder won't list. (E55)
- **`open` with `write: 1` always truncates:** `openFile` reads `write` into a `bool`, so `openFIL`'s
  `forWrite == 1` test never sees another value and there is no create-new mode. Check a path with `open` for
  reading before writing a file that must not replace one, and check again right before the write when other files
  went first: a sample upload takes minutes. (E55)
- **`dir` keeps one cursor for every client** (`activeDirName`, `dirOffsetCounter`): always pass `offset`; the
  firmware reopens and skips ahead when it isn't where its last listing stopped. (E55)

## Retries and late replies

- **A timed-out request may still have run,** and its late reply arrives before the retry's: a retry passes the
  timed-out msgId (`retryOf`) so its wait takes that reply. Throwing a late reply away is not safe: (E48)
  - **`close`:** a retry's `FR_INVALID_OBJECT` after a timeout counts as closed.
  - **`open` with `write: 1`:** both tries open a handle, and a stray handle, when its slot is recycled, `f_sync`s a
    stale directory entry over the sent file. `SmSysexClient` takes any late `^open` as a stray fid and closes strays
    (after a `ping`) before writing a block or deleting a partial file.
  - **`delete`** returning `FR_NO_FILE` after a timeout counts as done.
  - **Still open:** if a write `open`'s reply never arrives, the sender can't learn the fid, and doesn't close one
    blind (it could be another client's).

## The fake Deluge and the routes

- **`probe --din-udp LISTEN:SEND` binds `SEND`,** the reverse of `send --deluge-udp`, so both take the same argument.
  (E48)
- **`probe --seconds` is virtual time;** at `--pace 0` it runs ~36× real time, so a suite slowed by load outlived a
  fake given 1200 s. Give it a large bound. (T1)
- **`serve --deluge-udp` binds `LISTEN` only while a send runs,** so a test can bind it between sends to read the file
  back. (E61)
- **Sends aren't paced, and no test reaches a real USB MIDI driver.** If a large file fails on hardware, pace the event
  lists first. (E61)
