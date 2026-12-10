# Pieces, offline and live

Part of the [implementation notes](../implementation-notes.md): `render --piece`, the render workers' Piece side, the
card's genres and Palettes, and the live Piece (`PlayPiece`, `StopPiece`, `engine/core/live_piece.cpp`). Piece Parity
is in [piece-parity.md](piece-parity.md); serve's worker handling in [protocol-serve.md](protocol-serve.md).

## Offline renders (`render --piece`)

- **Test events carry the scheduler's timestamp, and a burst arrives late.** Each event line is `S.SSSS: text`,
  stamped with `getSystemTime()` when the firmware wrote it. The test port sends one queued event per buttons-task turn
  (about 5 ms), so the 40-odd events of a Perform entry arrive up to 250 ms after they were written. `renderPiece`
  times `gen_start` and `gen_section` from the stamp: `Engine::schedulerClockOffset()` (read once at boot) turns a
  stamp into virtual time, and the DMA plays 44,100 frames a virtual second, so the frame is exact to 0.1 ms. The audio
  from PLAY is kept until `gen_start` arrives, then cut at its frame. Check: GROOVE at bar 16 lands at 30.72 s at 125
  BPM. (E14)
- **The entry doesn't depend on the genre.** `engine/cli/piece_entry.txt` always picks ACID TECHNO in the menu, as
  `gen_emu.py capture` and `perform_next_recipe.txt` do; Perform enters on the `next recipe genre` line's Recipe
  whatever row was picked. Following the requested genre in the menu would make the entry vary (a genre with no parent
  row needs one SELECT fewer). (E14)
- **Rolled picks on the pack card fall back.** The firmware rolls unset picks from the Palette, which names factory
  presets (`SYNTHS/002 Basic Square Bass.XML`); on `firmware/pack` they load the default synth or nothing, and the
  result lists them as warnings. The test Piece sets every Part and lane to pack content, and the test checks its
  picks cover the whole roster, so a roster change in the firmware fails it rather than passing with a rolled pick.
  (E14)
- **`kMaxParts` is 7 in the firmware**, not the spec's 6 (`next recipe part P` takes 0 to 6). The CLI passes the index
  through and the test port refuses one out of range (`render` exits 1, "the test port refused ..."). (E14)
- **DIN over UDP leaves offline runs unchanged.** `openDinUdp()` moves a whole datagram into the DIN ring only when it
  fits (never split), and only with the link open do `uartGetTxBufferFullnessByItem`/`uartGetTxBufferSpace` report
  the TX buffer and `uartFlushIfNotSending` send it; without it the DIN port drops what it sends at once. (E14)
- **Notes come from Perform's own log, replayed as Capture replays it** (spec §6.2's source 1). After the audio,
  `renderPiece` presses PLAY again to stop the Piece, and `Engine::pieceNotes()` (`engine/core/piece_notes.cpp`) calls
  `cardLog.finish()` (every byte to the card overlay, files closed), loads the piece's image with `cardLog.load()`,
  and runs `compose::ComposeDriver::beginReplay()` into a `SongWriter` that records only notes and the tempo map (no
  split budget, so one song). Ticks are 96 a beat from step 0, which is `gen_start`; seconds come from the tempo map,
  without swing. The replay's `sampleMicros()` is 0, so a Riser in a Build starts where the Generator drew it, not
  shifted to end on the Drop as Capture's song does. `cardLog.finish()` stops Perform's logging: call it only at the end
  of a render. (E14)
- **The probe route runs at pace 1, with the virtual clock held to the wall clock** (`deluge-engine probe`, `--pace 1`
  by default). `tools/probe_run.py` sets `port.on_hardware = False`, as `test_port_emu.py` does for delugemu, so
  hardware-only expects are skipped. `tests/piece` runs only `test_port_smoke.txt` through it: Perform scripts at pace 1
  take 40 s or more each, and an ASan Engine may not hold real time. (E14)
- **`render --piece` steps 0.5 s of virtual time past the length** before reading the result, so a `gen_section`
  stamped inside the length but sent in the last few ms is kept. Nothing more reaches the WAV. (E15)
- **`dma_overruns` and `peak_voices` both count from `gen_start`.** (E15)
- **The worker's command line has one writer and one reader, both in `engine_server`** (`render_messages.{h,cpp}`):
  `validatePieceRequest` (every range), `encodePieceArgs` (what `workerArgs` writes) and `parsePieceArgs` (what
  `render --piece` reads), so `test_protocol_unit` round-trips them without the firmware. `piece_cmd.cpp` reads only
  its own flags (`--result`, `--recipe-file`, `--events`, `--card-image`, `--test-*`) from `parsePieceArgs`'s `rest`;
  a new valued flag of its own goes in `kOwnValued`, or the codec takes its value for an unknown flag. (E34)
- **`--length` is written with `%.17g`, not `%.6f`.** `%.6f` printed a length under 5e-7 s as `0.000000`, which the
  worker refused. The validator refuses a length the renderer would round to no sample (`llround(seconds * 44100) <
  1`), so `workerArgs` never writes a line the worker refuses. (E34)
- **Refusals keep their two wordings.** `PieceNames::Recipe` gives the protocol's ("the Recipe needs a genre", "a
  pick's part takes a roster index, 0 to 6"), checked by `test_live_unit` and `test_protocol.py`; `PieceNames::Flags`
  gives `render --piece`'s ("--pick takes ..."), checked by `test_piece.py`. `server::pieceRequestFromRecipe()` checks a
  `Recipe` for both `RenderPiece` and `PlayPiece`. (E19, E34)

## Genres and Palettes (`list --card`, `Engine::genres()`)

- **A lane's Palette is counted, not read.** No table lists a lane's files: the firmware rolls a Drums lane through
  the genre's drum kits (a machine by weight, swaps in and out), the lane's tags by weight, then a random matching file
  in its folders, and an FX lane falls back to presets. Copying that logic would drift, so `Engine::genres()` runs the
  firmware's own `rollSounds()` 1000 times over fixed entropies on the card and weights each file by how often it was
  picked (a lane's weights sum to 1000, minus rolls that found nothing). Synth Parts' Palettes are the table's entries
  and weights. Card folders are listed once each through the firmware's `CardFolders` and cached (`CachedFolders`).
  (E15)
- **The card's Palette overrides count.** `genres()` stages each genre's override through
  `currentRecipe.stagePalette()` (the firmware's own reader) and reads `stagedPalette()`, which is why `list` must run
  outside Perform. On `pack/` the Drums lanes have empty Palettes: their folders (`SAMPLES/DRUMS/Kick` ...) hold only
  subfolders. (E15)

## The live Piece (`core::LivePiece`)

- **The live Piece moves on at each turn of the firmware's host task, not inside a command.** A posted command runs to
  its end inside one host-task turn, and Perform's entry needs the firmware to run for seconds between lines. So
  `LivePiece` is a state machine: `start()` and `leave()` run as posted commands, and `poll()` runs after the command
  queue's turn (`pump::LiveEngine`'s `onTurn`). It sends the lines the test port's queue has room for, waits for
  `gen_recipe_reset`, `gen_perform_entered`, `gen_start`, `gen_leave_menu open` and `gen_left` (from
  `callbacks.onTestEvent`), and holds the render's virtual-time limits. The host task never re-enters, so `poll()`
  never runs inside a command or a Setup load. (E19)
- **`LivePiece` takes a `LivePiece::Firmware`** (unloadSetup, testLine, virtualSeconds, contextMenuOpen): the Engine's
  calls by default, a scripted one in `test_engine --unit-pure` (`testLivePieceFailures`), which drives events and the
  virtual clock by hand. (E27)
- **Free the Setup before Perform's entry swaps the song.** DISCARD SONG?'s OK deletes the song with the Setup's
  instruments in it, and `setup.cpp`'s bookkeeping would point at freed memory. `Engine::unloadSetup()` frees every
  binding, the audition and the retiring presets first (no release tails) and forgets Setup mode; the next
  `setSetup()` enters it again, frees the blank song's clips the leave left, and puts session view back. (E19)
- **The live entry starts in Song view.** Offline renders start from boot's clip view, where the first SHIFT+SONG goes
  to Song view. Setup mode and a left Perform are in Song view already, where a second SHIFT+SONG lands in GENERATIVE's
  menu. So `piece_entry.txt` has a `#@ song-view` marker, and the live entry sends the lines from it on
  (`pieceEntryLinesFromSongView`). (E19)
- **`reset recipe` before each live entry,** as `deluge_probe.py`'s start_state does, so each Piece starts from boot's
  Current Recipe. Right after a leave it can answer `refused why=busy`: it is asked again every 0.3 s for up to 10 s.
  (E19)
- **The leave is event-driven.** BACK is held until `gen_leave_menu open` comes, then the rest of the leave lines go.
  LEAVE stops the transport itself. 0.5 s after `gen_left` the Setup loads. (E19)
- **A failed leave must let go of BACK.** Perform opens its leave menu from a BACK *hold* (`PerformView::exitUI()`). If
  a leave fails with BACK still down, the next leave's `button BACK down` is no new press and the menu never opens.
  `LivePiece` tracks which BACK line reached the test port last (`backHeld_`) and sends `button BACK up` when a leave
  fails. (E27)
- **Close the leave menu only when it is open.** In Perform itself a BACK *tap* cancels the newest queued action (the
  firmware spec's §13.5), so a failed leave presses BACK only if `Engine::contextMenuOpen()` says a context menu is
  the current UI. `contextMenuOpen()` is the firmware's UI now, not after the lines still waiting in the test port.
  (E27, E31)
- **A `leave()` that finds the Piece already out of Perform drops queued lines.** `fail()` queues its tidying up (BACK
  up, a BACK press for an open menu) for the next `poll()`; if `gen_left` came meanwhile, those lines would press BACK
  in Song view (an undo). (E31)
- **A PlayPiece can follow a StopPiece whose leave fails.** Stop live, then Play live within the 10-15 s a failed leave
  takes: both leaves fail and the old Piece plays on. `runPlayPiece` sends `ErrorReply{stop_piece}` after its
  `play_piece` one, so the GUI ends on "Stop live". (E31)
