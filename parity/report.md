# Parity report: pack

Written 2026-11-30 by `python3 -m tools.parity`. Firmware: `775637cafdebbbea68a042b4aff3d2824a5390ba`.

Status: 9 pass, 10 fail, 3 listen, 0 not run, 4 not judged here.

Tolerances (spec §9.1's starting ones; never loosened to pass, spec §9.5): level (dB) 0.5, envelope (dB) 1.5, f0 (cents) 3, 1/3 oct (dB) 1.5, balance (dB) 0.5, release (ratio) 0.1.
Each metric cell is the Engine's worst note against the Reference; **bold** is over the tolerance, and any bold cell fails the preset. *Self-var.* lists the metrics whose self-variation (the Reference against itself started 37 ms later) is above half the tolerance: they put the preset on the listening list too, and under the tolerance they make it listen rather than pass; they never turn a fail into a listen (spec §9.5). *Window* is the worst ratio to tolerance between the Engine's two host window sizes.

| Preset | Status | level (dB) | envelope (dB) | f0 (cents) | 1/3 oct (dB) | balance (dB) | release (ratio) | Self-var. | Window |
|---|---|---|---|---|---|---|---|---|---|
| SYNTHS/GENERATIVE/FX/GEN Dub Impact Crack.XML | not judged here | - | - | - | - | - | - | ? | - |
| SYNTHS/GENERATIVE/FX/GEN Fall.XML | fail | 0.183 | **3.06** | **20.2** | **3** | 0.001 | 0.00213 | envelope, 1/3 | 4.62 |
| SYNTHS/GENERATIVE/FX/GEN Impact Boom Acid.XML | not judged here | - | - | - | - | - | - | ? | - |
| SYNTHS/GENERATIVE/FX/GEN Impact Boom.XML | not judged here | - | - | - | - | - | - | ? | - |
| SYNTHS/GENERATIVE/FX/GEN Impact KickCrash Dub.XML | not judged here | - | - | - | - | - | - | ? | - |
| SYNTHS/GENERATIVE/FX/GEN Impact Wash.XML | fail | 0.173 | **2.23** | 0.215 | **5.98** | 0.075 | 0 | envelope, 1/3 | 4.46 |
| SYNTHS/GENERATIVE/FX/GEN Impact.XML | fail | 0.047 | **6.33** | **inf** | **3.21** | 0.008 | **0.373** | envelope, f0, 1/3 | inf |
| SYNTHS/GENERATIVE/FX/GEN Riser.XML | fail | 0.117 | **15.9** | 0.624 | **4.79** | 0.005 | **0.107** | envelope, f0, 1/3, release | 10.8 |
| SYNTHS/GENERATIVE/FX/GEN Siren.XML | fail | 0.069 | 0.499 | **inf** | 0.263 | 0.002 | 8.01e-05 | envelope, f0, 1/3 | 4.87 |
| SYNTHS/GENERATIVE/GEN Ambient Bass 2.XML | fail | 0.001 | **1.99** | 0.00265 | 0.02 | 0 | 0.00171 | - | 2.75 |
| SYNTHS/GENERATIVE/GEN Ambient Bass 3.XML | pass | 0.002 | 0.956 | 0.0132 | 0.635 | 0 | 0.000434 | - | 2.71 |
| SYNTHS/GENERATIVE/GEN Ambient Bass 4.XML | listen | 0.002 | 0.472 | 0.00331 | 0.251 | 0.001 | 0.00154 | envelope | 3.54 |
| SYNTHS/GENERATIVE/GEN Ambient Drone 1.XML | listen | 0.027 | 1.3 | 0.213 | 0.513 | 0.041 | 0 | envelope, 1/3 | 1.57 |
| SYNTHS/GENERATIVE/GEN Ambient Drone 2.XML | pass | 0.012 | 0.369 | 0.00695 | 0.174 | 0.004 | 0 | - | 0.969 |
| SYNTHS/GENERATIVE/GEN Ambient Drone 3.XML | pass | 0.001 | 0.105 | 0.00264 | 0.021 | 0.001 | 0 | - | 0.993 |
| SYNTHS/GENERATIVE/GEN Dark FM Pad High.XML | fail | 0.039 | **1.6** | **7.14** | 1.28 | 0 | 0.0282 | envelope, f0, 1/3 | 2.39 |
| SYNTHS/GENERATIVE/GEN Dub Sub.XML | pass | 0.007 | 0.081 | 0.00529 | 0.007 | 0 | 0.000643 | - | 1.04 |
| SYNTHS/GENERATIVE/GEN Echo Chord Dry.XML | fail | 0.232 | **5.73** | 0.00265 | **3.05** | 0 | 0.0284 | envelope, 1/3 | 6.74 |
| SYNTHS/GENERATIVE/GEN FM Lead Soft.XML | listen | 0.001 | 0.162 | 0.00264 | 0.034 | 0 | 0.0271 | f0, 1/3 | 0.726 |
| SYNTHS/GENERATIVE/GEN House Stab.XML | pass | 0.002 | 0.291 | 0.0139 | 0.097 | 0.001 | 0 | - | 0.183 |
| SYNTHS/GENERATIVE/GEN Kyoto Phono Dry.XML | pass | 0.006 | 0.037 | 0.00265 | 0.016 | 0 | 0.00157 | - | 0.241 |
| SYNTHS/GENERATIVE/GEN Melodica.XML | pass | 0.001 | 0.097 | 0.00265 | 0.054 | 0 | 0.00308 | - | 0.266 |
| SYNTHS/GENERATIVE/GEN Psy Bass.XML | fail | 0.012 | 0.376 | 0.0344 | **1.6** | 0 | 0.00504 | 1/3 | 5.34 |
| SYNTHS/GENERATIVE/GEN Psy Roll Bass.XML | pass | 0.001 | 0.155 | 0.00199 | 0.034 | 0 | 0.00861 | - | 0.534 |
| SYNTHS/GENERATIVE/GEN Short Sharp Dry.XML | fail | **2.86** | **30.2** | 2.32 | **6.58** | 0 | - | level, envelope, f0, 1/3, release | 3.54 |
| SYNTHS/GENERATIVE/GEN Sine Sub.XML | pass | 0.001 | 0.001 | 0 | 0 | 0 | 0 | - | 0.805 |

## Known failures (parity/known-failures.json: failures that stay failed; the gate fails only if one gets worse)

- **SYNTHS/GENERATIVE/FX/GEN Fall.XML**: envelope (dB) 3.06, f0 (cents) 20.2, 1/3 oct (dB) 3; self-varies: envelope (dB), 1/3 oct (dB)
- **SYNTHS/GENERATIVE/FX/GEN Impact Wash.XML**: envelope (dB) 2.23, 1/3 oct (dB) 5.98; self-varies: envelope (dB), 1/3 oct (dB)
- **SYNTHS/GENERATIVE/FX/GEN Impact.XML**: envelope (dB) 6.33, f0 (cents) inf, release (ratio) 0.373, 1/3 oct (dB) 3.21; self-varies: envelope (dB), f0 (cents), 1/3 oct (dB)
- **SYNTHS/GENERATIVE/FX/GEN Riser.XML**: envelope (dB) 15.9, release (ratio) 0.107, 1/3 oct (dB) 4.79; self-varies: envelope (dB), f0 (cents), 1/3 oct (dB), release (ratio)
- **SYNTHS/GENERATIVE/FX/GEN Siren.XML**: f0 (cents) inf; self-varies: envelope (dB), f0 (cents), 1/3 oct (dB)
- **SYNTHS/GENERATIVE/GEN Ambient Bass 2.XML**: envelope (dB) 1.99
- **SYNTHS/GENERATIVE/GEN Dark FM Pad High.XML**: envelope (dB) 1.6, f0 (cents) 7.14; self-varies: envelope (dB), f0 (cents), 1/3 oct (dB)
- **SYNTHS/GENERATIVE/GEN Echo Chord Dry.XML**: envelope (dB) 5.73, 1/3 oct (dB) 3.05; self-varies: envelope (dB), 1/3 oct (dB)
- **SYNTHS/GENERATIVE/GEN Psy Bass.XML**: 1/3 oct (dB) 1.6; self-varies: 1/3 oct (dB)
- **SYNTHS/GENERATIVE/GEN Short Sharp Dry.XML**: envelope (dB) 30.1, level (dB) 2.86, 1/3 oct (dB) 6.58; self-varies: level (dB), envelope (dB), f0 (cents), 1/3 oct (dB), release (ratio)

## Not passed, worst first

- **SYNTHS/GENERATIVE/FX/GEN Impact.XML** (fail): envelope_db 6.33 > 1.5 (fail; self-variation 6.99 > 0.75: listen too); f0_cents inf > 3 (fail; self-variation 20.9 > 1.5: listen too); spectrum_db 3.21 > 1.5 (fail; self-variation 3.33 > 0.75: listen too); release_ratio 0.373 > 0.1
- **SYNTHS/GENERATIVE/FX/GEN Siren.XML** (fail): f0_cents inf > 3 (fail; self-variation 41.1 > 1.5: listen too); self-variation envelope_db 5.08 > 0.75; self-variation spectrum_db 3.87 > 0.75
- **SYNTHS/GENERATIVE/GEN Short Sharp Dry.XML** (fail): level_db 2.86 > 0.5 (fail; self-variation 3.32 > 0.25: listen too); envelope_db 30.2 > 1.5 (fail; self-variation 8.59 > 0.75: listen too); spectrum_db 6.58 > 1.5 (fail; self-variation 15.1 > 0.75: listen too); self-variation f0_cents 9.65 > 1.5; self-variation release_ratio 0.0974 > 0.05
- **SYNTHS/GENERATIVE/FX/GEN Riser.XML** (fail): envelope_db 15.9 > 1.5 (fail; self-variation 13.8 > 0.75: listen too); spectrum_db 4.79 > 1.5 (fail; self-variation 4.96 > 0.75: listen too); release_ratio 0.107 > 0.1 (fail; self-variation 0.16 > 0.05: listen too); self-variation f0_cents 4.5 > 1.5
- **SYNTHS/GENERATIVE/FX/GEN Fall.XML** (fail): envelope_db 3.06 > 1.5 (fail; self-variation 2.22 > 0.75: listen too); f0_cents 20.2 > 3; spectrum_db 3 > 1.5 (fail; self-variation 3.72 > 0.75: listen too); render window: f0_cents 12.6 > 3
- **SYNTHS/GENERATIVE/FX/GEN Impact Wash.XML** (fail): envelope_db 2.23 > 1.5 (fail; self-variation 2.25 > 0.75: listen too); spectrum_db 5.98 > 1.5 (fail; self-variation 4.29 > 0.75: listen too)
- **SYNTHS/GENERATIVE/GEN Echo Chord Dry.XML** (fail): envelope_db 5.73 > 1.5 (fail; self-variation 3.26 > 0.75: listen too); spectrum_db 3.05 > 1.5 (fail; self-variation 1.56 > 0.75: listen too)
- **SYNTHS/GENERATIVE/GEN Dark FM Pad High.XML** (fail): envelope_db 1.6 > 1.5 (fail; self-variation 1.08 > 0.75: listen too); f0_cents 7.14 > 3 (fail; self-variation 4.83 > 1.5: listen too); self-variation spectrum_db 0.918 > 0.75
- **SYNTHS/GENERATIVE/GEN Ambient Bass 2.XML** (fail): envelope_db 1.99 > 1.5; render window: envelope_db 4.13 > 1.5
- **SYNTHS/GENERATIVE/GEN Psy Bass.XML** (fail): spectrum_db 1.6 > 1.5 (fail; self-variation 1.89 > 0.75: listen too)
- **SYNTHS/GENERATIVE/GEN Ambient Drone 1.XML** (listen): self-variation envelope_db 3.14 > 0.75; self-variation spectrum_db 1.79 > 0.75
- **SYNTHS/GENERATIVE/GEN Ambient Bass 4.XML** (listen): self-variation envelope_db 0.758 > 0.75
- **SYNTHS/GENERATIVE/GEN FM Lead Soft.XML** (listen): self-variation f0_cents 19.1 > 1.5; self-variation spectrum_db 0.887 > 0.75

## Render window

The Engine at its two host window sizes (spec §9.1) differs beyond a tolerance on these presets, on metrics that don't vary by themselves: for them window size matters. The verdict above is the default window's, the one compared with the Reference.

- **SYNTHS/GENERATIVE/FX/GEN Fall.XML**: f0 (cents) 12.6
- **SYNTHS/GENERATIVE/GEN Ambient Bass 2.XML**: envelope (dB) 4.13
- **SYNTHS/GENERATIVE/GEN Ambient Bass 3.XML**: envelope (dB) 4.06
- **SYNTHS/GENERATIVE/GEN Dub Sub.XML**: envelope (dB) 1.56

## Not judged in this tier

- **SYNTHS/GENERATIVE/FX/GEN Dub Impact Crack.XML**: names 1 sample(s) its card folder lacks (SAMPLES/DRUMS/Rim/808 Rim.wav): the Engine would play without them, and the Reference would take them from delugemu's card image
- **SYNTHS/GENERATIVE/FX/GEN Impact Boom Acid.XML**: names 1 sample(s) its card folder lacks (SAMPLES/DRUMS/Kick/808 Kick sustained.wav): the Engine would play without them, and the Reference would take them from delugemu's card image
- **SYNTHS/GENERATIVE/FX/GEN Impact Boom.XML**: names 1 sample(s) its card folder lacks (SAMPLES/DRUMS/Kick/808 Kick sustained.wav): the Engine would play without them, and the Reference would take them from delugemu's card image
- **SYNTHS/GENERATIVE/FX/GEN Impact KickCrash Dub.XML**: names 2 sample(s) its card folder lacks (SAMPLES/DRUMS/Kick/808 Kick.wav, SAMPLES/DRUMS/Crash/808 Cymbal.wav): the Engine would play without them, and the Reference would take them from delugemu's card image

## Notes and questions for the user

- A Reference repeats to the byte for the same job: the same card clone (it holds every file of the job's presets, so a preset rendered in another job boots from another card) and the same script; each preset has a boot of its own. Twelve renders of one preset in one job, four alone and eight with four delugemu instances running, gave the same WAV (script v9). The same preset in another job can start on another sample (243118 against 243103 in E7's check), so a free-running LFO meets the notes elsewhere. Each test-port request is in the firmware's receive ring before the emulator runs on, each reply is read in the link step it went out in, and every exchange's steps are counted: a Reference where one took more than it should is refused and rendered again. Since script v10 the session holds the test port's sample clock (seam S8): the play lines run at the start of a render window, each wait lasts exactly its ms * 44.1 samples on both sides, and the "report sample" line after the lead-in stamps the sample the first note starts on, so the start sample (the stamp less the lead-in) is exact. A Reference with a clocked line late, or play lines still going in at the stamp, is refused. Numbers stored before v10 aren't comparable with these.
- What was tried on the known failures, and why they stay failed: the notes tagged (E7) and (E23) in docs/implementation-notes/.
- Factory synth tier, run locally (its report stays out of the repo): 171 synths: 23 pass, 130 fail, 18 listen, 0 not run, firmware 775637caf.
- Factory kit tier, run locally (its report stays out of the repo): 43 kits: 16 pass, 16 fail, 10 listen, 0 not run, 1 not judged here, firmware 775637caf.
- Sample clock stamps (the sample each side's first note starts on), Engine at its default window less the Reference: 4 of 22 presets exact; range 0 to 15 samples, median 3. The Engine starts its lead-in on the first render window boundary at or after the Reference's start sample.
- Render window: 4 of 22 presets differ between the Engine's two host window sizes beyond a tolerance on a metric that doesn't vary by itself. The largest on a preset that varies by itself on no metric: GEN Ambient Bass 2, envelope (dB) 4.13. The second size is `--ticks-per-read 330` (about 59 samples a window against 8.5). Is that render sound, or does running the virtual clock that much faster per timer read change more than the window size? The verdicts use the default window only.

## Pieces

<!-- pieces: written by python3 -m tools.parity pieces -->

- Piece tier (spec §9.3), run locally on the factory card (its report stays out of the repo): 18 Pieces (9 genres x 2 Seeds, 60 s): 7 pass, 1 fail, 3 listen, 7 not run; check 1 (Recipe) 11 pass, 0 fail, 0 listen, 7 not run; check 2 (notes) 11 pass, 0 fail, 0 listen, 7 not run; check 3 (levels) 7 pass, 1 fail, 3 listen, 7 not run; firmware fc5aa8f67.

<!-- /pieces -->

## Song FX

<!-- songfx: written by python3 -m tools.parity songfx -->

- pack/ synths with a clear send (reverb or delay at least 14 of 50), 4 s tail after the last note, the blank song's defaults on both sides: 7 stored in parity/references/songfx and gated in CI with the smoke tier (4 pass, 2 fail, 1 listen, 0 not run; metrics in parity/songfx-report.md):
  - GEN Impact Wash: fail
  - GEN Siren: fail
  - GEN Ambient Drone 1: listen
  - GEN Ambient Drone 2: pass
  - GEN Ambient Drone 3: pass
  - GEN House Stab: pass
  - GEN Melodica: pass
  - GEN Dub Impact Crack: not judged here (names 1 sample(s) its card folder lacks (SAMPLES/DRUMS/Rim/808 Rim.wav): the Engine would play without them, and the Reference would take them from delugemu's card image)
  - GEN Impact KickCrash Dub: not judged here (names 2 sample(s) its card folder lacks (SAMPLES/DRUMS/Kick/808 Kick.wav, SAMPLES/DRUMS/Crash/808 Cymbal.wav): the Engine would play without them, and the Reference would take them from delugemu's card image)
- pack/ synths with a clear send under the fixture FX song (tests/fixtures/fx-song/SONGS/FX SONG.XML), 4 s tail: 7 stored in parity/references/songfx-fx and gated in CI with the smoke tier (1 pass, 4 fail, 2 listen, 0 not run; metrics in parity/songfx-report.md):
  - GEN Impact Wash: fail
  - GEN Siren: fail
  - GEN Ambient Drone 1: fail
  - GEN Ambient Drone 2: listen
  - GEN Ambient Drone 3: fail
  - GEN House Stab: listen
  - GEN Melodica: pass
- Factory synths with a send (the 3 largest reverb sends and the 3 largest delay sends among the card's numbered synths, the same script and tail), run locally (the report stays out of the repo): 6 factory synths: 1 pass, 4 fail, 1 listen, 0 not run; firmware 775637caf.
- Pieces with tail windows (techno-dub, dub and psytrance-classic, the genres that lean on delay Throws or the sidechain; Seeds 7 and 12345 for techno-dub and dub, Seed 5 for psytrance-classic, 128/144/240 s, rolled picks, the factory card; run locally, the report stays out of the repo): 5 Pieces: 2 pass, 1 fail, 1 listen, 1 not run; 6 Drops or Breaks with 12 tail windows (4 s each, the 8 s after each starts; tolerance 1.5 dB); 0 over tolerance on the tail metric; firmware fc5aa8f67.
- The CC0 pack Piece (techno-dub Seed 7, 30 s, the CI Piece gate) ends before its first Groove: it has no Drop or Break, so it has no tail window to gate.

<!-- /songfx -->
