# Sending to a Deluge

Part of the [implementation notes](../implementation-notes.md): `engine/send/`, `deluge-engine send`, the
`SendToDeluge` route in serve (`engine/server/send_handler.cpp`) and the CoreMIDI link
(`engine/pump/coremidi_deluge.cpp`). It talks the firmware's smSysex file API
(`firmware/src/deluge/storage/smsysex.cpp`).

## Keeping agents off a real Deluge

- **`DELUGE_ENGINE_NO_DELUGE_MIDI=1` is the guard.** A serve with MIDI picks the Deluge's port by name for
  `SendToDeluge`, and DelugEmu's `Deluge Port 1` (or the user's Deluge) matches. With the variable set, serve has no
  CoreMIDI route (no `send_to_deluge`; `SendToDeluge` answers ErrorReply) and `send` without `--deluge-udp` exits 2.
  `tools/check.py` sets it in every step's environment (the gui-e2e app inherits it, and `piece_flow_test.dart`
  checks it), and `tools/engine_client.py` for every Engine it starts. The check is in `main.cpp` and `send_cmd.cpp`,
  not in `openDelugeMidiLink`, so `test_deluge_midi --loopback` still opens its virtual endpoints. Tests that send use
  `--deluge-udp` (`tests/send/test_send_serve.py`). (E61)
- **The Engine's own virtual input has "Deluge" in its name** ("Deluge Engine"), so "the only port whose name contains
  Deluge" would pick the Engine itself, or another Engine. `delugePortCandidates` leaves out `--midi-virtual-name` and
  "Deluge Engine" (its `own`). (E61)

## smSysex quirks

- **`assignSession` replies with command `0x04` and `msgId = 0`, not `0x05`.** Every other verb calls `startReply()`
  (`0x05 <reqMsgId>`), but `assignSession()` (`smsysex.cpp:745`) calls `startDirect()` (`0x04 0x00`) and echoes
  `"tag"`. Match `^session` on `"tag"` with command `0x04` (and tolerate `0x05`), or `session` times out with "no file
  API". (E48)
- **Wire format:** `writeBlock()` (`:626-635`) calls `match('}')` twice and then reads the `0x00` separator, so the
  request JSON must end without whitespace before `0x00`. `createPathDirectories()` (`:194`) skips index 0 assuming a
  leading `/`, so wire paths always start with `/` (`/SYNTHS/...`). Over DIN (`MIDICableDINPorts::sendSysex`) replies
  share `MIDI_TX_BUFFER_SIZE = 1024`, so `read` requests stay at 512 data bytes or fewer (586 packed). (E48)

## Retries and late replies

- **A timed-out request may still have run.** On a real Deluge `handleNextSysEx` waits while `currentlyAccessingCard`
  is set, so a reply can come after the sender's 2 s. The firmware answers in order, so the late reply arrives before
  the retry's own. Each retry passes the timed-out try's msgId (`retryOf`), and its wait takes that reply into
  `EarlierReply`. Throwing a late reply away is not safe: (E48)
  - **`close`:** the retry finds the handle closed and gets `FR_INVALID_OBJECT` (`closeFIL` keeps the fid on a closed
    slot). The first try's answer counts; if it is lost for good, `FR_INVALID_OBJECT` on a retry after a timeout still
    counts as closed.
  - **`open` with `write: 1`:** both tries open a handle (`FA_CREATE_ALWAYS`, `FF_FS_LOCK` is 0). A handle left open is
    closed when `findEmptyFIL()` recycles its slot (the least recently used of 4), and its `f_sync` then writes its
    stale directory entry (size 0, start cluster 0) over the sent file, or into a deleted file's slot. A late `^open`
    can come during any later request, so `SmSysexClient` remembers every write open that returned without its own
    reply and takes any `^open` reply for one of them, whichever request is waiting, as a stray fid. Before writing a
    block, and before deleting a partial file, the sender sends a `ping` if a write open is still waiting (a no-op on
    the Deluge since the file API came in, #2853), then closes every stray handle but the one in use. A cancel doesn't
    split a write open from its retry.
  - **`write`** at the same offset with the same bytes is harmless to repeat, so either try's success counts.
    **`delete`** returns `FR_NO_FILE` when a try already ran, and that counts. `session` and `read` are not retried. The
    clash check's read handles are all closed (a read handle writes nothing on close).
  - **Still open: a reply that never arrives.** If the link drops a write `open`'s reply (or the Deluge stops answering,
    so the `ping` fails too), the sender can't learn that handle's fid, and the handle can later empty the file or write
    into a deleted file's slot. `FIDcounter` is sequential, so the lost fid is probably the next one opened minus 1, but
    closing it blind could close another client's handle, so the sender doesn't.
- **Testing late replies:** `tests/send/test_send.py`'s `InOrderDelayProxy` holds chosen replies (and every reply after
  them, in order) against the firmware. (E48)

## The fake Deluge and the routes

- **The fake Deluge is the firmware itself:** `deluge-engine probe --card FOLDER --din-udp LISTEN:SEND --pace 0
  --audio null` runs `smSysex::handleNextSysEx()` in the host build. Like `deluge_probe.py`, `probe --din-udp
  LISTEN:SEND` binds `SEND` and sends to `LISTEN`, so `deluge-engine send --deluge-udp LISTEN:SEND` (binding `LISTEN`,
  sending to `SEND`) takes the same argument. (E48)
- **`probe --seconds` is virtual time.** At `--pace 0` it runs about 36 times real time, so `--seconds 1200` exited
  after ~33 s of wall time and a suite slowed by load outlived its fake. `tests/send`'s fake gets 60,000 virtual seconds
  (~28 min; bounded, so an orphan still stops), and `setUp` fails a test whose fake has exited, naming it. (T1)
- **The UDP route opens per send.** `serve --deluge-udp LISTEN:SEND` binds `LISTEN` only while a send runs, so a test's
  smSysex reader can bind the same port between sends to read the file back. (E61)
- **Sends aren't paced (for H3).** `CoreMidiDelugeLink::send` hands CoreMIDI the whole request at once, in
  `MIDIEventList`s of up to 4 KiB (about 1.5 KiB of SysEx each), and the sender waits for each reply before the next
  request (512-byte blocks). No test reaches a real USB MIDI driver. If a large file fails on hardware (timeouts, short
  writes, a Deluge that stops answering), pace the event lists first. (E61)
