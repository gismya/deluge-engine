# Piece Parity (`tools/parity/piece.py`, `piece_reference.py`)

Part of the [implementation notes](../implementation-notes.md): Piece References from `gen_emu.py capture`, checks 1
to 3, the pack Piece in `tools/check.py`, Song FX Pieces, and delugemu's lost dump frames. The preset tiers and the
shared machinery are in [parity.md](parity.md).

## The Reference

- **Give `gen_emu.py capture` `--entropy`:** its default is 0, while `render --piece` uses the Seed. (E17)
- **The card clone must boot without `-snapshot`** for the quick-saved Recipe to reach it, and `fat_image.FatImage`
  opens its image `r+b`: never open the master image with it. (E17)
- **delugemu's UDP bridge sometimes fuses test-port event messages:** match an event by searching the line, not by
  its start. (E17)
- **Dense Pieces run delugemu dire, mostly at section starts** (a first Groove, a Break, a Build or a Drop), and spec
  §9.5 refuses a dire Reference. A capture is deterministic, so cutting a Piece shorter helps only if the dire comes
  after the window you need. This is delugemu's CPU budget: the Engine never culls. (E17, E26)
- **Don't step delugemu finely in play-head mode:** 0.5 ms `run_until` steps ballooned the dump (700 MB for 30 s).
  Read RAM after 100 ms steps. (E28)

## delugemu's lost dump frames

- **delugemu's SSIF dump loses whole 128-frame rings at phrase boundaries** (500 to 1,030 frames; `rza1l_ssif.c`'s
  "lapped: resync"), while the firmware's sample timer and the Engine hold the tempo. Apparent tempo drift on long
  Pieces is these losses, not the Engine. (E26, E28)
- **Check 3 puts each loss back as silence** (decision #17) before alignment and every metric; check 2 reads the WAVs
  as captured. The tolerances and ±50 ms are unchanged. (E29)
- **The put-back silence's edges add broadband energy,** which can push a low band over the 40 dB floor. It makes a
  metric worse, never better; a fade would change the Reference beyond decision #17 (the user's call). (E29)
- **A Reference whose metadata has no `dump_lost` key is captured again** (`piece.cached()`). (E29)
- **When measuring a render's tempo, fold on one beat, not a bar:** a bar aliases whole beats when a kick plays on
  every beat (`tools.parity.tempo_grid`). (E28, E29)

## The checks

- **Check 3's 40 dB floor isn't in spec §9.3's table:** values over tolerance under it are listed as "not judged",
  and the floor is a question for the user. (E17)

## The pack Piece in `tools/check.py`

- **The pack Piece is 30 s because at 60 s its Reference ran dire around 32.5 s,** and it has no Break or Drop, so
  the checks gate no tail window. (E17, E18)

## Song FX Pieces (`tools/parity/songfx.py`)

- **60 s Pieces reach no Break or Drop,** so the Song FX Pieces are longer (`songfx.PIECE_SECONDS`). Dub techno's Drop
  stays unjudged: every capture of it ran dire and no Seed or length avoided it. (E18, E26)
- **A sidechain is heard only through a pick with a sidechain → volume cable;** the song reverb's AUTO ducking copies
  the cable of the sound sending the most reverb. psytrance-classic's Bass leans on it, so the set has a
  psytrance-classic Piece, the one Seed tried that reaches a Break with a Reference (`songfx.PIECE_SEEDS`). (E26)
