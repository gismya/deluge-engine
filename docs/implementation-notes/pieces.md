# Pieces, offline and live

Part of the [implementation notes](../implementation-notes.md): `render --piece`, the render workers' Piece side, the
card's genres and Palettes, and the live Piece (`PlayPiece`, `StopPiece`, `engine/core/live_piece.cpp`). Piece Parity
is in [piece-parity.md](piece-parity.md); serve's worker handling in [protocol-serve.md](protocol-serve.md).

## Offline renders (`render --piece`)

- **Test events arrive up to 250 ms after they were written** (one per ~5 ms buttons-task turn), so time
  `gen_start` and `gen_section` from the event's stamp (`Engine::schedulerClockOffset()`), not from its arrival. (E14)
- **The entry always picks ACID TECHNO in the menu,** whatever the genre: Perform enters on the `next recipe genre`
  line's Recipe, and following the genre in the menu would make the entry vary. (E14)
- **Rolled picks on the pack card fall back silently,** since Palettes name factory presets. The test Piece sets every
  Part and lane, and checks its picks cover the whole roster, so a roster change fails it. (E14)
- **`kMaxParts` is 7 in the firmware,** not the spec's 6. (E14)
- **`cardLog.finish()` stops Perform's logging:** call it (through `Engine::pieceNotes()`) only at the end of a
  render. The replayed notes have no swing, and a Riser starts where the Generator drew it, not shifted to the Drop as
  in Capture's song. (E14)
- **`tests/piece` runs only `test_port_smoke.txt` through `probe`:** Perform scripts at pace 1 take 40 s or more each,
  and an ASan Engine may not hold real time. (E14)
- **`render --piece` steps 0.5 s past the length before reading the result,** so a `gen_section` stamped inside the
  length but sent late is kept. (E15)
- **A new valued flag of `piece_cmd.cpp`'s own goes in `kOwnValued`,** or the codec takes its value for an unknown
  flag. (E34)
- **Write `--length` with `%.17g`, not `%.6f`:** `%.6f` printed a tiny length as `0.000000`, which the worker refused.
  (E34)
- **Refusals have two wordings,** the protocol's (`PieceNames::Recipe`) and `render --piece`'s (`PieceNames::Flags`),
  each checked by its own tests. (E19, E34)

## Genres and Palettes (`list --card`, `Engine::genres()`)

- **A Drums or FX lane's Palette is counted, not read:** no table lists its files, so `Engine::genres()` runs the
  firmware's own `rollSounds()` 1000 times and weights each file by its picks. Don't copy the roll logic; it would
  drift. (E15)
- **`list` must run outside Perform,** since `genres()` stages each genre's Palette override through `currentRecipe`.
  On `pack/` the Drums lanes have empty Palettes. (E15)

## The live Piece (`core::LivePiece`)

- **The live Piece is a state machine polled each host-task turn,** because a posted command runs to its end in one
  turn and Perform's entry needs the firmware to run for seconds between lines. (E19)
- **Free the Setup before Perform's entry swaps the song** (`Engine::unloadSetup()`): DISCARD SONG?'s OK deletes the
  Setup's instruments, and `setup.cpp`'s bookkeeping would point at freed memory. (E19)
- **The live entry starts in Song view,** where a second SHIFT+SONG lands in GENERATIVE's menu, so it sends
  `piece_entry.txt` from its `#@ song-view` marker on. (E19)
- **Perform's entry reads the card's `GENERATIVE/MIDI OUT.XML` once and `reset settings` re-arms that read,** so a
  routed Part turns into a silent MIDI track unless `midi_out clear` comes after any `reset settings` and before the
  entry. A card's `GENERATIVE/` folder alone moves a Piece's start by a few samples. (pin-F10)
- **`reset recipe` right after a leave can answer `refused why=busy`:** ask again (every 0.3 s, up to 10 s). (E19)
- **A failed leave must let go of BACK.** Perform opens its leave menu from a BACK *hold*, so a held BACK makes the
  next leave's press no new press (`backHeld_`). (E27)
- **Close the leave menu only when it is open:** in Perform a BACK *tap* cancels the newest queued action, so check
  `Engine::contextMenuOpen()` first. It reports the firmware's UI now, not after the lines still queued in the test
  port. (E27, E31)
- **A `leave()` that finds the Piece already out of Perform drops queued lines,** or they would press BACK in Song view
  (an undo). (E31)
- **A PlayPiece right after a StopPiece whose leave fails leaves the old Piece playing,** so `runPlayPiece` sends
  `ErrorReply{stop_piece}` after its own error and the GUI ends on "Stop live". (E31)
