# How can the app send a preset file to a real Deluge?

Research for [#144](https://github.com/gismya/deluge-engine/issues/144), part of the map [#141](https://github.com/gismya/deluge-engine/issues/141). Researched 2026-12-09. Firmware facts are from the submodule pin `775637caf` of gismya/deluge-generative (`generative`, "generative-beta-1-943"), cross-checked against upstream SynthstromAudible/DelugeFirmware. Client facts are from the source of the community tools. This file states facts and does not pick a route.

## Answer

- **One route works over a cable: the "smSysex" JSON file API.** It is MIDI sysex over USB (or DIN) with JSON requests (`open`, `write`, `close`, `mkdir`, `rename`, `delete`, `copy`, `move`, `dir`, `read`, `utime`, `session`, `ping`) and 7-in-8 packed binary blocks. The pinned firmware has it. Upstream added it in Nov 2024 ([#2853][pr2853]), and **v1.3.0 (2026-11-04) is the first stable community release with it**. It is not in 1.2.x or older.
- **USB mass storage does not exist.** The firmware's USB stack has only the MIDI classes; the Deluge never shows up as a disk.
- **The other route is the card itself:** take the SD card out and copy the file in a card reader (FAT16/FAT32, macOS mounts it natively). It needs no firmware support.
- **Main constraints of the sysex route:**
  - Each inbound sysex message must fit in 1024 bytes, so the data per `write` is at most about 800 bytes. Community clients use 128–512.
  - The client sends one request, waits for its reply, then sends the next. Replies to pipelined requests could be corrupted, and the fix for that was reverted.
  - Uploads are slow: a 5 MB WAV took about 135 s (~37 KB/s) on 1.3-era firmware. A ~20 KB preset is about half a second at that rate (extrapolated, not measured).
  - Errors come back as FatFs `FRESULT` numbers in `err`. Some failures get no reply at all, so the client needs a timeout.
  - A short `write` is committed and still answered `err: 0`. Only the reply's `size` shows it.
  - The Deluge needs no special mode. Requests wait while the firmware is using the card.
- **Overwriting a file the Deluge is using does not change what it plays.** A preset already in the song stays as loaded, and browsing to that name uses the copy in memory. A streamed sample keeps reading the sectors it mapped at load time, and overwriting the file frees those sectors.

## The routes

| Route | In pinned firmware | In upstream releases | How macOS reaches it |
|---|---|---|---|
| smSysex JSON file API | yes | v1.3.0 and later, plus nightly/beta; not 1.2.x | CoreMIDI sysex to a "Deluge Port n" endpoint (USB class-compliant MIDI) or a DIN interface |
| USB mass storage | no | no | n/a |
| Card in a card reader | n/a | any | Finder / file APIs on the mounted FAT volume |
| Wi-Fi SD card (FlashAir + the old "Downrush" web tools) | n/a (no firmware part) | any | over Wi-Fi to the card; not researched further, the cards are discontinued hardware |

### USB mass storage: absent

- `r_usb_basic_config.h` enables only `USB_CFG_PMIDI_USE` and `USB_CFG_HMIDI_USE`; the mass-storage class `USB_CFG_PMSC_USE` is listed in a comment only ([r_usb_basic_config.h:46-57][fw-usbcfg]).
- The peripheral descriptor has one Audio-class (MIDI streaming) interface with 3 embedded MIDI IN and 3 MIDI OUT jacks, i.e. three USB MIDI cables ([r_usb_pmidi_descriptor.c:126, 217, 235][fw-desc]). The `USB_PMSC` type in `USBConnection.c` is left over from Renesas sample code (its header says "Peripheral Mass-Storage Sample Code") and only passes a type to `R_USB_Open` ([USBConnection.c:20-23, 95][fw-usbconn]).
- The link is USB full speed (`USB_FS`, 12 Mbit/s) ([USBConnection.c:96][fw-usbconn]).
- A search of upstream issues for "mass storage" finds nothing that asks for or adds it.

## The smSysex file API

### Where it lives and which versions have it

- Firmware: `src/deluge/storage/smsysex.cpp` ([smsysex.cpp][fw-smsysex]), dispatched from `MidiEngine::midiSysexReceived` on command byte `0x04` (`SysexCommands::Json`) after the Deluge header `F0 00 21 7B 01` ([midi_engine.cpp:801-870][fw-midiengine], [sysex.h][fw-sysexh]).
- History (`git log` on the file in the submodule):
  - 2024-11-11: added by jamiefaye for the "vuefinder" web file browser ([#2853][pr2853]).
  - 2024-12-05: sessions added so several clients can share the link ([#3013][pr3013]).
  - 2025-06-03: `copy` and `move` added, for DEx ([#3775][pr3775]).
- Release branches: `release/1.2` has no `smsysex.cpp` (its tree has only `hid_sysex` and `io/midi/sysex`); `v1.3.0` has it. Upstream releases: `v1.2.0` 2024-12-26 and `release_1_2_1` 2025-05-12 come from `release/1.2`; `v1.3.0` is from 2026-11-04 ([releases][rel]).
- `v1.3.0`'s `smsysex.cpp` differs from the pinned one by one line, the `(uintptr_t)` cast from the host build's 64-bit pointer seam (S1/S2).
- The community tools agree: DEx's file browser "requires Deluge Community Firmware ≥ 1.3.0" ([DEx README][dex-readme]); Deluge-Synth-Editor's direct transfer "requires Community Firmware 1.3+" ([DSE README][dse-readme]).
- The same README also says "or Official Firmware 4.0+". That conflicts with the source history: the API was written in 2024 on the community branch, which itself started from official 4.1.x. Not verified on hardware.

### Wire format

From the protocol notes as committed in [#2853][notes] (since moved to delugecommunity.com) and the code:

- Request: `F0 00 21 7B 01 04 <msgId> <JSON> [00 <7-in-8 packed binary>] F7`. The JSON is one object with one key, the verb: `{"open":{"path":"/SYNTHS/X.XML","write":1}}`.
- Reply: `F0 00 21 7B 01 05 <same msgId> {"^open":{"fid":2,"size":0,"err":0}} F7`. A `read` reply carries `00` and packed data after the JSON ([smsysex.cpp:116-128, 507-599][fw-smsysex]).
- Packing: every 7 data bytes go as 8 bytes, the first holding the 7 high bits ([notes][notes]; packer at [smsysex.cpp:580-597][fw-smsysex]).
- Sessions: `{"session":{"tag":"…"}}` returns `sid` and a message-ID range (`midMin`…`midMax`, 7 IDs per session, 15 sessions, least recently used reassigned). A client uses only its own IDs so that two clients on the bus can tell their replies apart ([smsysex.cpp:64-80, 716-754][fw-smsysex], [#3013][pr3013]). The older vuefinder client ignores sessions and cycles IDs 1–127 ([JsonReplyHandler.js][vf-json]).
- Paths are absolute; `FF_FS_RPATH 0`, long file names up to 255, code page 437, `FF_LFN_UNICODE 0`, exFAT off ([ffconf.h:87, 116-136, 156, 234][fw-ffconf]). vuefinder strips non-ASCII from paths before sending (`zonkUnicode`, [FileRoutines.js][vf-files]).
- Detection: the firmware answers the universal Identity Request (`F0 7E 7F 06 01 F7`) with its version ([midi_engine.cpp:806-824][fw-midiengine]). A firmware without the API sends no reply to a JSON request; DEx detects support by trying to open a session with a 10 s timeout ([DEx smsysex.ts][dex-sms], [checkFirmwareSupport.ts][dex-check]).

### Writing a file

The sequence the community clients use ([vuefinder FileRoutines.js][vf-files], [DEx uploadFile.ts][dex-upload]):

1. `open` with `path` and `write: 1`. `write:1` opens with `FA_WRITE | FA_CREATE_ALWAYS`: an existing file is **truncated and replaced in place**. `write` set to another non-zero value opens with `FA_WRITE` alone, so the file must already exist ([smsysex.cpp:138-159][fw-smsysex]). If the folder is missing, `open` creates the missing folders and retries ([smsysex.cpp:263-267, 175-223][fw-smsysex]). The reply gives `fid`.
2. `write` with `fid`, `addr`, `size`, then `00` and the packed block. The firmware seeks if `addr` isn't the current position, writes, and replies with `size` = bytes actually written ([smsysex.cpp:601-670][fw-smsysex]).
3. `close` with `fid` ([smsysex.cpp:280-304][fw-smsysex]). vuefinder then sends `utime` to set the timestamp.

Limits:

- **1024 bytes per inbound sysex message.** The per-cable reassembly buffer is `uint8_t incomingSysexBuffer[1024]` ([midi_device.h:161][fw-mididevh]). On overflow the USB path resets and drops the whole message with no reply ([midi_engine.cpp:783-786][fw-midiengine]). With the 7-byte header, ~45 bytes of `write` JSON, the separator and `F7`, packed data can be at most ~970 bytes, i.e. **about 840 data bytes per `write`**. The firmware's own cap is `blockBufferMax = 1024` ([smsysex.cpp:31][fw-smsysex]), more than the buffer can carry. Clients use 512 (vuefinder), 256 (DEx upload) and 128 (DEx `fsWrite`).
- **Four open files**, shared by all clients. Opening a fifth closes the least recently used, even if another client is still writing it ([smsysex.cpp:35, 96-114][fw-smsysex]).
- **No rename-over.** `rename`/`move` onto an existing name fails with `FR_EXIST` (8) (FatFs `f_rename`, [ff.c:5208-5210][fw-ff]). Replacing a file is either `open write:1` on its name (truncate), or `delete` and then `rename`.
- **No file locking.** `FF_FS_LOCK 0` ([ffconf.h:266][fw-ffconf]): nothing stops the API from opening a file the firmware is reading.

### Reliability history, and what the pinned firmware has

- **Inbound packets dropped (fixed, in pin).** Upstream [#4762][iss4762] (2026-08) found that inbound sysex over 48 bytes (one 64-byte USB transfer) was dropped often over USB, because the receive pipe was re-armed only by a poll that skipped while the card was busy. A 2455-byte preset written in 128-byte chunks came out with 84 NUL bytes in every chunk and froze the Deluge (`E365`) when loaded. [#4633][pr4633] (merged 2026-08-11) fixed the USB receive path: NAK and drain, buffer 64 → 192 bytes. It is in the pinned firmware (`b93a9cf` is an ancestor of the pin; `receiveData[192]` at [midi_device_manager.h:84][fw-mdmh]) and in v1.3.0. DIN never had the problem ([#4762 comments][iss4762]).
- **Silent failures (not fixed, in pin).** The other half of #4762 is not fixed:
  - A request that matches no verb or doesn't parse is popped with no reply ([smsysex.cpp:781-853][fw-smsysex]). A fix that replies `{"^error":{"err":19}}` exists only in a fork commit ([cyface e7a40c1][cyface-fix]).
  - `delete`, `mkdir` and `rename` with an empty path, and `copy`/`move` with bad parameters, also send no reply ([smsysex.cpp:325, 363, 406, 960-962, 978-980][fw-smsysex]).
  - A `write` whose packed data arrives short still writes the short block and replies `err: 0` with `size` set to the short length ([smsysex.cpp:635-666][fw-smsysex]). The clients advance by the returned `size` ([vuefinder][vf-files], [DEx uploadFile.ts][dex-upload]), so a client that compares `size` with what it sent can catch it.
- **Pipelining (reverted, not in pin).** [#4886][pr4886] found that pipelined requests (more than one outstanding) corrupted replies because of an off-by-one in the USB send ring. It added backpressure and a `pipe` depth in the session reply. It was merged on 2026-09-04 and reverted the same day ([#4900][pr4900]: crashes under heavy logging). The re-land [#4901][pr4901] was closed unmerged on 2026-11-13. The pinned firmware has the revert, so **one outstanding request at a time** is what the firmware supports.

### Speed

| What | Figure | Source |
|---|---|---|
| Download (`read`), 2024 USB driver | "around 200K bytes/second" | jamiefaye, [#2853][pr2853] |
| Upload (`write`) of a 5 MB WAV, serial | ~135 s (~37 KB/s) | cyface, [#4886][pr4886] |
| Same, with the reverted #4886 send-ring fix | ~100 s; ~163 KB/s pipelined 3–4 deep | [#4886][pr4886] (not in pin) |
| Request round trip | replies in 21–29 ms | [#4762][iss4762] |
| DIN MIDI | 31 250 baud = 3 125 bytes/s raw, before 8/7 packing and JSON | MIDI 1.0; CoreMIDI's `kMIDIPropertyMaxSysExSpeed` default is 3125 bytes/s (MIDIServices.h) |

Extrapolations from those rows (not measured): a ~20 KB preset at ~37 KB/s takes about 0.5 s, a few MB of samples about 1–2 minutes per 3–5 MB. Over DIN, a 20 KB preset is at least ~8 s.

### Errors

- `err` is a FatFs `FRESULT` ([ff.h:279-298][fw-ffh]): 0 OK, 1 disk error, 3 not ready (no card), 4 no file, 5 no path, 6 invalid name, 7 denied / directory full, 8 exists, 9 invalid object, 10 write protected, 12 not enabled (the API uses it for an unknown `fid`), 17 not enough core (no block buffer), 19 invalid parameter.
- Silent cases (above) need a client-side timeout and retry. DEx uses a 10 s session timeout and resets its session on a write error or timeout ([DEx smsysex.ts][dex-sms], [uploadFile.ts:150-160][dex-upload]).

### Mode and concurrency on the Deluge

- No mode, menu or setting gates the API. `midiSysexReceived` routes command `0x04` from any cable, USB or DIN, and the reply goes back on the cable the request came in on ([midi_engine.cpp:801-870][fw-midiengine], [smsysex.cpp:122-136][fw-smsysex]). The `DevSysexAllowed` community setting only gates the debug firmware loader ([sysex.cpp:150-153][fw-sysexcpp]).
- USB cable 3 ("Deluge Port 3") is never used for the Deluge's normal MIDI output ([midi_engine.cpp:596-598][fw-midiengine]). The #4762 reproduction used Port 3; vuefinder defaults to Port 1.
- Requests are queued and handled one per run of a scheduler task that holds `RESOURCE_SD` ([deluge.cpp:616-618][fw-deluge]). The handler skips while `currentlyAccessingCard` is set ([smsysex.cpp:785][fw-smsysex]), so transfers yield to the firmware's own card use, sample streaming included.
- jamiefaye's PR: "We have not tested transferring while a Song is playing much" ([#2853][pr2853]).

### macOS / CoreMIDI

From the macOS 27.2 SDK's `CoreMIDI/MIDIServices.h`:

- `MIDISendSysex(MIDISysexSendRequest*)` sends one sysex asynchronously and calls a completion proc. `kMIDIPropertyMaxSysExSpeed` is "the maximum rate, in bytes/second, at which sysex messages may be sent reliably to this object (default 3125)". The header doesn't say whether `MIDISendSysex` paces itself to it; not measured with a Deluge.
- `MIDISend` with a `MIDIPacketList`: "The maximum size of a packet list is 65536 bytes. Large sysex messages must be sent in smaller packet lists." A ≤1 KB smSysex request fits in one list.
- UMP alternatives: `MIDISendEventList` (MIDI 1.0 protocol) and `MIDISendUMPSysex` (macOS 14+).
- The Engine already has a CoreMIDI client, input only ([engine/pump/coremidi_input.cpp][eng-coremidi]). Web clients reach the same endpoints through WebMIDI with `sysex: true` ([#4762][iss4762] repro).
- `smsysex.cpp` is compiled into the Engine (the CMake glob of `src/deluge/*.cpp`, [CMakeLists.txt:132][eng-cmake]). Whether its task runs in the Engine, and whether the DIN-over-UDP stand-in ([perform-findings.md §2][perform]) reaches it, was not checked.

## What the Deluge does when a file it uses is overwritten

### Presets (XML)

- A song file holds every instrument in full: `Song::writeToFile` writes each output's whole definition under `<instruments>` ([song.cpp:1310-1314][fw-song]). `presetName` and `presetFolder` are only labels ([instrument.cpp:73-81][fw-instr]). Nothing re-reads a preset file while a song plays.
- When the user browses presets, a name that matches an instrument already in the song, or one hibernating, uses that in-memory instrument and doesn't read the card ([load_instrument_preset_ui.cpp:1599-1660, 896-922][fw-loadui]; `Song::getInstrumentFromPresetSlot`, [song.cpp:3756-3779][fw-song]). So a new version sent under the name of a preset in the current song is not heard until the song is reloaded or that instrument leaves the song.
- If the Deluge reads a preset file while it is being written (open/truncated, partial), it sees a partial XML. #4762 shows a damaged preset freezing the Deluge with `E365` on load ([#4762][iss4762]).

### Samples (WAV)

- At load, the firmware walks the FAT chain once and stores the sector address of every cluster in `Sample::clusters` ([audio_file_manager.cpp:827-845][fw-afm]). It then streams with raw `disk_read` from those addresses, not through the file ([audio_file_manager.cpp:1002-1003][fw-afm]).
- `open write:1` on that path truncates the file and frees its cluster chain (FatFs `FA_CREATE_ALWAYS`), so the playing sample keeps reading sectors that are free or already hold the new data.
- The only check that a loaded sample's file changed runs when a card is re-inserted. It compares the first sector and marks the sample unloadable if it differs ([audio_file_manager.cpp:98-195][fw-afm]). An overwrite over sysex doesn't trigger it.
- Loading by path returns the `Sample` already in memory if there is one ([audio_file_manager.cpp:489-500][fw-afm]), so a re-loaded preset can still get the old sample's cluster map.
- The last three points are read from the code and were not reproduced on hardware.

## Community tools

| Tool | What it does with the API | Source |
|---|---|---|
| vuefinder (jamiefaye) | the first client: browse, upload, download, rename, delete; 512-byte blocks; IDs 1–127, no sessions | [jamiefaye/vuefinder][vf], hosted at fentonia.com/deluge/vuefinder |
| DEx (silicakes) | file browser with copy/move, sessions, 10 s timeouts; 128/256-byte blocks; hardware tests | [silicakes/deluge-extensions][dex], dex.silicak.es |
| Deluge-Synth-Editor (solaris76) | web synth-preset editor that saves the XML to the card over sysex, default `/SYNTHS/` | [solaris76/Deluge-Synth-Editor][dse] |
| cyface's librarian (unreleased) | upload of WAV/XML; source of the #4762, #4886 measurements | [#4886][pr4886] |

## Open questions (not answered here)

- Measured upload time for a 20 KB preset and for a few MB of samples, from macOS, against the pinned firmware.
- Whether `MIDISendSysex` paces to `kMIDIPropertyMaxSysExSpeed` for the Deluge's USB endpoint.
- Behaviour of a transfer while the Deluge is playing a song that streams samples.
- Whether the Engine can stand in for a Deluge in tests (smSysex task and sysex path in the host build).

[fw-smsysex]: https://github.com/gismya/deluge-generative/blob/775637cafdebbbea68a042b4aff3d2824a5390ba/src/deluge/storage/smsysex.cpp
[fw-midiengine]: https://github.com/gismya/deluge-generative/blob/775637cafdebbbea68a042b4aff3d2824a5390ba/src/deluge/io/midi/midi_engine.cpp
[fw-sysexh]: https://github.com/gismya/deluge-generative/blob/775637cafdebbbea68a042b4aff3d2824a5390ba/src/deluge/io/midi/sysex.h
[fw-sysexcpp]: https://github.com/gismya/deluge-generative/blob/775637cafdebbbea68a042b4aff3d2824a5390ba/src/deluge/io/midi/sysex.cpp
[fw-mididevh]: https://github.com/gismya/deluge-generative/blob/775637cafdebbbea68a042b4aff3d2824a5390ba/src/deluge/io/midi/midi_device.h
[fw-mdmh]: https://github.com/gismya/deluge-generative/blob/775637cafdebbbea68a042b4aff3d2824a5390ba/src/deluge/io/midi/midi_device_manager.h
[fw-deluge]: https://github.com/gismya/deluge-generative/blob/775637cafdebbbea68a042b4aff3d2824a5390ba/src/deluge/deluge.cpp
[fw-usbcfg]: https://github.com/gismya/deluge-generative/blob/775637cafdebbbea68a042b4aff3d2824a5390ba/src/RZA1/usb/userdef/r_usb_basic_config.h
[fw-usbconn]: https://github.com/gismya/deluge-generative/blob/775637cafdebbbea68a042b4aff3d2824a5390ba/src/RZA1/usb/USBConnection.c
[fw-desc]: https://github.com/gismya/deluge-generative/blob/775637cafdebbbea68a042b4aff3d2824a5390ba/src/deluge/io/midi/r_usb_pmidi_descriptor.c
[fw-ffconf]: https://github.com/gismya/deluge-generative/blob/775637cafdebbbea68a042b4aff3d2824a5390ba/src/fatfs/ffconf.h
[fw-ffh]: https://github.com/gismya/deluge-generative/blob/775637cafdebbbea68a042b4aff3d2824a5390ba/src/fatfs/ff.h
[fw-ff]: https://github.com/gismya/deluge-generative/blob/775637cafdebbbea68a042b4aff3d2824a5390ba/src/fatfs/ff.c
[fw-song]: https://github.com/gismya/deluge-generative/blob/775637cafdebbbea68a042b4aff3d2824a5390ba/src/deluge/model/song/song.cpp
[fw-instr]: https://github.com/gismya/deluge-generative/blob/775637cafdebbbea68a042b4aff3d2824a5390ba/src/deluge/model/instrument/instrument.cpp
[fw-loadui]: https://github.com/gismya/deluge-generative/blob/775637cafdebbbea68a042b4aff3d2824a5390ba/src/deluge/gui/ui/load/load_instrument_preset_ui.cpp
[fw-afm]: https://github.com/gismya/deluge-generative/blob/775637cafdebbbea68a042b4aff3d2824a5390ba/src/deluge/storage/audio/audio_file_manager.cpp
[notes]: https://github.com/SynthstromAudible/DelugeFirmware/blob/45cdc3e8181fa603fc83db9de0fab20df66d024c/docs/dev/SysExProtocolNotes.md
[rel]: https://github.com/SynthstromAudible/DelugeFirmware/releases
[pr2853]: https://github.com/SynthstromAudible/DelugeFirmware/pull/2853
[pr3013]: https://github.com/SynthstromAudible/DelugeFirmware/pull/3013
[pr3775]: https://github.com/SynthstromAudible/DelugeFirmware/pull/3775
[pr4633]: https://github.com/SynthstromAudible/DelugeFirmware/pull/4633
[pr4886]: https://github.com/SynthstromAudible/DelugeFirmware/pull/4886
[pr4900]: https://github.com/SynthstromAudible/DelugeFirmware/pull/4900
[pr4901]: https://github.com/SynthstromAudible/DelugeFirmware/pull/4901
[iss4762]: https://github.com/SynthstromAudible/DelugeFirmware/issues/4762
[cyface-fix]: https://github.com/cyface/DelugeFirmware/commit/e7a40c107075e47d7b9a8068112b4c9b1a1a6bab
[vf]: https://github.com/jamiefaye/vuefinder
[vf-files]: https://github.com/jamiefaye/vuefinder/blob/master/src/utils/FileRoutines.js
[vf-json]: https://github.com/jamiefaye/vuefinder/blob/master/src/utils/JsonReplyHandler.js
[dex]: https://github.com/silicakes/deluge-extensions
[dex-readme]: https://github.com/silicakes/deluge-extensions/blob/HEAD/README.md
[dex-sms]: https://github.com/silicakes/deluge-extensions/blob/HEAD/src/lib/smsysex.ts
[dex-check]: https://github.com/silicakes/deluge-extensions/blob/HEAD/src/lib/checkFirmwareSupport.ts
[dex-upload]: https://github.com/silicakes/deluge-extensions/blob/HEAD/src/commands/fileSystem/uploadFile/uploadFile.ts
[dse]: https://github.com/solaris76/Deluge-Synth-Editor
[dse-readme]: https://github.com/solaris76/Deluge-Synth-Editor/blob/HEAD/README.md
[eng-coremidi]: ../engine/pump/coremidi_input.cpp
[eng-cmake]: ../CMakeLists.txt
[perform]: ../docs/perform-findings.md
