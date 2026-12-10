# Piece Parity (`tools/parity/piece.py`, `piece_reference.py`)

Part of the [implementation notes](../implementation-notes.md): Piece References from `gen_emu.py capture`, checks 1
to 3, the pack Piece in `tools/check.py`, Song FX Pieces, and delugemu's lost dump frames. The preset tiers and the
shared machinery are in [parity.md](parity.md).

## The Reference

- **The Reference is `gen_emu.py capture`'s own steps, run from this repo.** `piece_reference.py` calls gen_emu's
  `boot`, `send_recipe`, `settle`, `enter_perform`, `check_recipe_taken` and `check_perform_plays` in `capture_one()`'s
  order, because check 1 needs what `capture` throws away (the entry's events, the Recipe as it played) and the twin
  needs an entry 0.5 s later. For one factory Piece its WAV was byte for byte `gen_emu.py capture`'s. Give `capture`
  `--entropy`: its default is 0, while `render --piece` uses the Seed. (E17)
- **The Recipe as it played comes from Perform's quick save.** No test-port line reports the Current Recipe, so the
  worker taps SAVE while the Piece plays (spec §16.4) and reads `RECIPES/<name>.XML` off the card clone, which must be
  booted without `-snapshot` (`boot(card=..., snapshot=False)`). The Engine writes the same file with the firmware's
  `writeRecipeFile()` (`render --piece --recipe-file`), in its own layout, so check 1 compares the two parsed.
  `fat_image.FatImage` opens its image `r+b`: never open the master image with it (`master_recipe_names()` reads a
  throwaway clone). (E17)
- **delugemu's UDP bridge fuses test-port event messages now and then** (the end of one SysEx cut off and the next
  glued on). Match an event by searching the line, not by its start (`piece_reference.SAVED`; `event_text()` takes the
  text after the last stamp of a garbled line). (E17)
- **Dense Pieces run delugemu dire.** The worker reads `AudioEngine::cpuDireness` from RAM after every 100 ms `run_to()`
  step (HMP `xp`, VM stopped; a rise holds at least 125 ms, so none is missed). Spec §9.5 refuses a dire Reference, so
  such Pieces are "not run" (or "listen" without a twin); the local report
  (`~/.cache/deluge-engine/parity/pieces/report.md`) says which, when, and what would make each runnable. The Engine
  never culls (spec §10), so this is delugemu's CPU budget. (E17)
- **delugemu runs dire at section starts.** Of 15 Song FX candidate Pieces, 14 References ran dire at a first Groove,
  a Break, a Build or a Drop. A capture is deterministic, so a shorter Piece runs dire at the same place: cutting it
  helps only if the dire comes after the window you need. Per-Seed times:
  `~/.cache/deluge-engine/parity/songfx-pieces/e26-investigation.md`. (E26)
- **Don't step delugemu finely in play-head mode.** 0.5 ms `run_until` steps made the play-head dump balloon (700 MB
  for 30 s); 100 ms steps don't, nor do 0.5 ms steps in render-head mode. Read RAM after the 100 ms steps (as
  `piece_reference.DirenessWatch` does). (E28)

## delugemu's lost dump frames

- **delugemu's capture loses audio at phrase boundaries; the Engine holds the Recipe's tempo.** The firmware's
  `audioSampleTimer` grows with virtual time (±27 frames over 147 s), but the SSIF dump grows 500 to 1,030 frames less
  in one or two 100 ms steps at each phrase boundary (every 8 or 16 bars): about whole 128-frame rings. In delugemu's
  `rza1l_ssif.c`, `rza1l_ssif_copy_to()` drops a copy of a ring or more ("lapped: resync"), so when no pump copies a
  ring's worth of output those frames never reach the dump (render-head mode,
  `-global rza1l-ssif.tx-render-head=<AudioEngine::i2sTXBufferPos>`, loses about as much). Why the pump falls
  behind there wasn't chased. The Engine's DMA hands every frame to the sink, so there is nothing to fix on its side.
  E26's "150-700 ppm drift" on long Pieces was these losses. (E26, E28)
- **The worker records each loss** (`dump_lost`: [Piece seconds, frames], and `dump_lost_frames`) at the end of the
  short step, rounded to 0.1 s; a run of short steps is one loss at the first. (E28)
- **Check 3 puts the losses back as silence** (decision #17). `piece.restore_dump_lost()` inserts each loss as that
  many frames of silence in the Reference and its twin, before alignment and every metric, at the step's middle
  (`piece_reference.lost_gaps()`, earlier losses already back), so up to ~0.1 s around a loss sits its frames off. The
  file keeps its length. Check 2 reads the WAVs as captured. The reasons name each window holding put-back silence; the
  tolerances and ±50 ms are unchanged. `pieces --stored` names the stored Reference's windows the same way. The pack
  Piece's 516 frames are recorded at 16.5 s and go back at 16.45 s. (E29)
- **The silence's edges add broadband energy.** A lowest octave band that sat just under the 40 dB floor rose above
  it with one 520-frame gap. It makes a metric worse, never better, so nothing was changed; a fade would change the
  Reference beyond decision #17, a question for the user if it matters. (E29)
- **References captured before E28 are captured again.** `piece.cached()` refuses a Reference whose metadata has no
  `dump_lost` key. A metadata with `dump_lost: null` (an ELF without `AudioEngine::audioSampleTimer`) stays cached, and
  its reason says nothing was put back. (E29)
- **Measuring a render's tempo:** `python3 -m tools.parity.tempo_grid --result ENGINE_RESULT.json ENGINE.wav
  REFERENCE.wav TWIN.wav` (or `--bpm`; `--restore` puts the losses back from the JSON beside each WAV). It folds each 8
  s span's low band onto one beat at the Recipe's tempo. Fold on one beat: a bar aliases whole beats when a kick plays
  on every beat. Each Section is measured against its own first span; 4 s spans in an Intro can read ±5 ms from pattern
  changes. With `--restore`, the pack Piece's Engine, Reference and twin read 0 in every 8 s span. `tests/piece` checks
  the 60 s pack Piece this way. (E28, E29)

## The checks

- **Check 2 runs `gen_emu.py check` unchanged** on a 32-bit copy of the Engine's 24-bit WAV (each sample's 3 bytes over
  a zero byte; it reads only its own S32 stereo format), deleted after. It logs to stdout, not stderr. (E17)
- **Check 3's alignment** is the best Pearson correlation of the two 10 ms energy envelopes (one every 1 ms, in dB,
  floored at -100) over ±50 ms. Windows and bands are judged within 40 dB of the loudest (either side). That floor is
  not in spec §9.3's table: values over tolerance it leaves out are listed as "not judged, under the 40 dB floor", and
  the floor is a question for the user. One factory Piece fails on a sub-bass octave band its twin doesn't vary
  on: unexplained, it stays failed (local report). (E17)
- **Long Pieces:** one lag can't fit both sides of a loss, so before E29 Pieces past ~90 s sat at the alignment's edge.
  With the losses put back they align within 1 ms of 0. (E26, E28, E29)
- **`piece.stored_check` flags a known failure that stops being measured** (`tail no longer measured (was 2.5)`), as
  `tier.worse()` does for presets. (E35)

## The pack Piece in `tools/check.py`

- **`tools/check.py --only piece-parity`** (after asan, release and pointer-keys): techno-dub Seed 7 with every Part and
  lane on pack/ (tests/piece's picks), 30 s, its Reference stored as numbers in
  `parity/references/pieces/pack-techno-dub-s7.json` (`pieces --store-pack`; its Recipe file and sound events name
  pack/ files only, which a test checks). 30 s because at 60 s that Reference ran dire around 32.5 s. The step builds
  `generator_render_cli` beside PointerKeyTests so check 2 runs too. (E17)
- **`piece.RENDER` defaults to `build/firmware-tests/spec/generator/generator_render`,** what the piece-parity step
  builds. (E18)
- **The pack Piece has no Break or Drop,** so the checks gate no tail window. (E18)

## Song FX Pieces (`tools/parity/songfx.py`)

- **A Drop is a Groove after a Build.** Tail windows (`piece.level_check(..., events=)`) sit at each Break start and
  each Drop, taken from the Engine's `render --piece --result` sections (`time_s` from gen_start) and moved to the
  Reference's time by the alignment lag. The Reference worker keeps only the entry's events, so the Engine's sections
  serve both sides: check 1 holds the Recipe equal, and the Generator is deterministic. (E18)
- **60 s Pieces reach no Break or Drop** (every genre's Intro ends at bar 8-32 and its Groove lasts phrases more), so
  the Song FX Pieces are longer (`songfx.PIECE_SECONDS`). One genre's Drops stay unjudged (its References ran dire); its
  Pieces stop before the Drop. (E18, E26)
- **A sidechain is heard only through a pick with a sidechain → volume cable.** Every generated Kit's Kick sends to the
  sidechain at full (`perform_song.cpp`), but a sound ducks only through its own `compressor` → `volume…` cable, and the
  song reverb's AUTO ducking copies the cable of the sound sending the most reverb. psytrance-classic's Bass (GEN Psy
  Roll Bass) leans on it, so the set has a psytrance-classic Piece (`songfx.PIECE_SEEDS`). (E26)
