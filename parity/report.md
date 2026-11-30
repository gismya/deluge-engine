# Parity report: pack

Written 2026-11-30 by `python3 -m tools.parity`. Firmware: `1d4f3a544efe2eb3528f64595b8e32f62ca7f7cc`.

Status: 6 pass, 12 fail, 4 listen, 0 not run, 4 not judged here.

Tolerances (spec §9.1's starting ones; never loosened to pass, spec §9.5): level (dB) 0.5, envelope (dB) 1.5, f0 (cents) 3, 1/3 oct (dB) 1.5, balance (dB) 0.5, release (ratio) 0.1.
Each metric cell is the Engine's worst note against the Reference; **bold** is over the tolerance, and any bold cell fails the preset. *Self-var.* lists the metrics whose self-variation (the Reference against itself started 37 ms later) is above half the tolerance: they put the preset on the listening list too, and under the tolerance they make it listen rather than pass; they never turn a fail into a listen (spec §9.5). *Window* is the worst ratio to tolerance between the Engine's two host window sizes.

| Preset | Status | level (dB) | envelope (dB) | f0 (cents) | 1/3 oct (dB) | balance (dB) | release (ratio) | Self-var. | Window |
|---|---|---|---|---|---|---|---|---|---|
| SYNTHS/GENERATIVE/FX/GEN Dub Impact Crack.XML | not judged here | - | - | - | - | - | - | ? | - |
| SYNTHS/GENERATIVE/FX/GEN Fall.XML | fail | 0.012 | **3.52** | **4.19** | **3.34** | 0.007 | 0.00341 | envelope, f0, 1/3 | inf |
| SYNTHS/GENERATIVE/FX/GEN Impact Boom Acid.XML | not judged here | - | - | - | - | - | - | ? | - |
| SYNTHS/GENERATIVE/FX/GEN Impact Boom.XML | not judged here | - | - | - | - | - | - | ? | - |
| SYNTHS/GENERATIVE/FX/GEN Impact KickCrash Dub.XML | not judged here | - | - | - | - | - | - | ? | - |
| SYNTHS/GENERATIVE/FX/GEN Impact Wash.XML | fail | 0.252 | **2.24** | 0.0802 | **5.86** | 0.171 | 0 | envelope, 1/3 | 4.11 |
| SYNTHS/GENERATIVE/FX/GEN Impact.XML | fail | 0.04 | **6.35** | **6.23** | **2.97** | 0.007 | **0.322** | envelope, 1/3 | inf |
| SYNTHS/GENERATIVE/FX/GEN Riser.XML | fail | 0.136 | **12.1** | **8.35** | **2.9** | 0.003 | 0.0565 | envelope, f0, 1/3, release | 10.7 |
| SYNTHS/GENERATIVE/FX/GEN Siren.XML | fail | 0.007 | **3.69** | **inf** | 1.34 | 0.023 | 0.00176 | envelope, f0, 1/3 | 4.79 |
| SYNTHS/GENERATIVE/GEN Ambient Bass 2.XML | pass | 0.009 | 1.33 | 0.00794 | 0.011 | 0 | 0.00613 | - | 1.65 |
| SYNTHS/GENERATIVE/GEN Ambient Bass 3.XML | fail | 0.006 | **2.02** | 0.00397 | 0.233 | 0 | 0.0138 | - | 1.87 |
| SYNTHS/GENERATIVE/GEN Ambient Bass 4.XML | listen | 0.007 | 1.11 | 0.0364 | 0.689 | 0.001 | 0.00546 | envelope, 1/3 | 2.43 |
| SYNTHS/GENERATIVE/GEN Ambient Drone 1.XML | fail | 0.048 | **1.54** | 0.411 | 0.392 | 0.065 | 0 | envelope, 1/3 | 1.49 |
| SYNTHS/GENERATIVE/GEN Ambient Drone 2.XML | listen | 0.039 | 0.744 | 0.0321 | 0.27 | 0.005 | 0 | envelope | 1.64 |
| SYNTHS/GENERATIVE/GEN Ambient Drone 3.XML | pass | 0.001 | 0.146 | 0.0449 | 0.094 | 0.003 | 0 | - | 0.615 |
| SYNTHS/GENERATIVE/GEN Dark FM Pad High.XML | fail | 0.121 | **3.21** | 2.31 | 0.973 | 0 | 0.0435 | envelope, f0 | 2.47 |
| SYNTHS/GENERATIVE/GEN Dub Sub.XML | listen | 0.011 | 0.147 | 0.00529 | 0.004 | 0 | 0.00482 | envelope | 5.36 |
| SYNTHS/GENERATIVE/GEN Echo Chord Dry.XML | fail | 0.24 | **4.51** | 0.00331 | 1.49 | 0 | 0.0158 | level, envelope, 1/3, release | 3.97 |
| SYNTHS/GENERATIVE/GEN FM Lead Soft.XML | fail | 0.007 | 0.353 | **18.9** | 0.181 | 0 | 0.015 | f0, 1/3 | 6.28 |
| SYNTHS/GENERATIVE/GEN House Stab.XML | pass | 0.006 | 0.464 | 0.0106 | 0.43 | 0.003 | 0 | - | 0.253 |
| SYNTHS/GENERATIVE/GEN Kyoto Phono Dry.XML | pass | 0.007 | 0.339 | 0.0344 | 0.025 | 0.002 | 0.00127 | - | 3.42 |
| SYNTHS/GENERATIVE/GEN Melodica.XML | pass | 0.007 | 0.483 | 0.00132 | 0.046 | 0.002 | 0.00379 | - | 0.496 |
| SYNTHS/GENERATIVE/GEN Psy Bass.XML | listen | 0.027 | 0.601 | 0.0452 | 0.808 | 0 | 0.00799 | envelope, 1/3 | 0.532 |
| SYNTHS/GENERATIVE/GEN Psy Roll Bass.XML | pass | 0.006 | 0.478 | 0.00529 | 0.059 | 0 | 0.0245 | - | 0.276 |
| SYNTHS/GENERATIVE/GEN Short Sharp Dry.XML | fail | **4.33** | **27.6** | **4.55** | **7.9** | 0 | 0.0448 | level, envelope, f0, 1/3 | 8.8 |
| SYNTHS/GENERATIVE/GEN Sine Sub.XML | fail | 0.006 | **2.05** | 0 | 0 | 0 | 0.000931 | - | 4.4 |

## Known failures (parity/known-failures.json, listed for E7)

- **SYNTHS/GENERATIVE/FX/GEN Fall.XML**: envelope (dB) 3.52, f0 (cents) 4.19, 1/3 oct (dB) 3.34; self-varies: envelope (dB), f0 (cents), 1/3 oct (dB)
- **SYNTHS/GENERATIVE/FX/GEN Impact Wash.XML**: envelope (dB) 2.24, 1/3 oct (dB) 5.86; self-varies: envelope (dB), 1/3 oct (dB)
- **SYNTHS/GENERATIVE/FX/GEN Impact.XML**: envelope (dB) 6.35, f0 (cents) 6.23, release (ratio) 0.322, 1/3 oct (dB) 2.97; self-varies: envelope (dB), 1/3 oct (dB)
- **SYNTHS/GENERATIVE/FX/GEN Riser.XML**: envelope (dB) 12.1, f0 (cents) 8.35, 1/3 oct (dB) 2.9; self-varies: envelope (dB), f0 (cents), 1/3 oct (dB), release (ratio)
- **SYNTHS/GENERATIVE/FX/GEN Siren.XML**: envelope (dB) 3.69, f0 (cents) inf; self-varies: envelope (dB), f0 (cents), 1/3 oct (dB)
- **SYNTHS/GENERATIVE/GEN Ambient Bass 3.XML**: envelope (dB) 2.02
- **SYNTHS/GENERATIVE/GEN Ambient Drone 1.XML**: envelope (dB) 1.54; self-varies: envelope (dB), 1/3 oct (dB)
- **SYNTHS/GENERATIVE/GEN Dark FM Pad High.XML**: envelope (dB) 3.21; self-varies: envelope (dB), f0 (cents)
- **SYNTHS/GENERATIVE/GEN Echo Chord Dry.XML**: envelope (dB) 4.51; self-varies: level (dB), envelope (dB), 1/3 oct (dB), release (ratio)
- **SYNTHS/GENERATIVE/GEN FM Lead Soft.XML**: f0 (cents) 18.9; self-varies: f0 (cents), 1/3 oct (dB)
- **SYNTHS/GENERATIVE/GEN Short Sharp Dry.XML**: envelope (dB) 27.6, f0 (cents) 4.55, level (dB) 4.33, 1/3 oct (dB) 7.9; self-varies: level (dB), envelope (dB), f0 (cents), 1/3 oct (dB)
- **SYNTHS/GENERATIVE/GEN Sine Sub.XML**: envelope (dB) 2.05

## Not passed, worst first

- **SYNTHS/GENERATIVE/FX/GEN Siren.XML** (fail): envelope_db 3.69 > 1.5 (fail; self-variation 4.87 > 0.75: listen too); f0_cents inf > 3 (fail; self-variation 37.5 > 1.5: listen too); self-variation spectrum_db 4.88 > 0.75; render window: level_db 0.816 > 0.5
- **SYNTHS/GENERATIVE/GEN Short Sharp Dry.XML** (fail): level_db 4.33 > 0.5 (fail; self-variation 2.98 > 0.25: listen too); envelope_db 27.6 > 1.5 (fail; self-variation 24 > 0.75: listen too); f0_cents 4.55 > 3 (fail; self-variation 15.2 > 1.5: listen too); spectrum_db 7.9 > 1.5 (fail; self-variation 10.4 > 0.75: listen too); render window: release_ratio 0.117 > 0.1
- **SYNTHS/GENERATIVE/FX/GEN Riser.XML** (fail): envelope_db 12.1 > 1.5 (fail; self-variation 18.2 > 0.75: listen too); f0_cents 8.35 > 3 (fail; self-variation 5.44 > 1.5: listen too); spectrum_db 2.9 > 1.5 (fail; self-variation 3.85 > 0.75: listen too); self-variation release_ratio 0.158 > 0.05
- **SYNTHS/GENERATIVE/GEN FM Lead Soft.XML** (fail): f0_cents 18.9 > 3 (fail; self-variation 19.1 > 1.5: listen too); self-variation spectrum_db 1.57 > 0.75
- **SYNTHS/GENERATIVE/FX/GEN Impact.XML** (fail): envelope_db 6.35 > 1.5 (fail; self-variation 5.18 > 0.75: listen too); f0_cents 6.23 > 3; spectrum_db 2.97 > 1.5 (fail; self-variation 2.85 > 0.75: listen too); release_ratio 0.322 > 0.1; render window: f0_cents inf > 3; render window: release_ratio 0.45 > 0.1
- **SYNTHS/GENERATIVE/FX/GEN Impact Wash.XML** (fail): envelope_db 2.24 > 1.5 (fail; self-variation 2.15 > 0.75: listen too); spectrum_db 5.86 > 1.5 (fail; self-variation 7.65 > 0.75: listen too)
- **SYNTHS/GENERATIVE/GEN Echo Chord Dry.XML** (fail): envelope_db 4.51 > 1.5 (fail; self-variation 7.67 > 0.75: listen too); self-variation level_db 0.547 > 0.25; self-variation spectrum_db 4.81 > 0.75; self-variation release_ratio 0.0584 > 0.05
- **SYNTHS/GENERATIVE/FX/GEN Fall.XML** (fail): envelope_db 3.52 > 1.5 (fail; self-variation 0.907 > 0.75: listen too); f0_cents 4.19 > 3 (fail; self-variation 10.1 > 1.5: listen too); spectrum_db 3.34 > 1.5 (fail; self-variation 2.5 > 0.75: listen too)
- **SYNTHS/GENERATIVE/GEN Dark FM Pad High.XML** (fail): envelope_db 3.21 > 1.5 (fail; self-variation 2.27 > 0.75: listen too); self-variation f0_cents 2.38 > 1.5; render window: spectrum_db 1.57 > 1.5
- **SYNTHS/GENERATIVE/GEN Sine Sub.XML** (fail): envelope_db 2.05 > 1.5; render window: envelope_db 6.61 > 1.5
- **SYNTHS/GENERATIVE/GEN Ambient Bass 3.XML** (fail): envelope_db 2.02 > 1.5; render window: envelope_db 2.8 > 1.5
- **SYNTHS/GENERATIVE/GEN Ambient Drone 1.XML** (fail): envelope_db 1.54 > 1.5 (fail; self-variation 3.41 > 0.75: listen too); self-variation spectrum_db 1.8 > 0.75
- **SYNTHS/GENERATIVE/GEN Ambient Bass 4.XML** (listen): self-variation envelope_db 1.1 > 0.75; self-variation spectrum_db 0.836 > 0.75
- **SYNTHS/GENERATIVE/GEN Psy Bass.XML** (listen): self-variation envelope_db 0.791 > 0.75; self-variation spectrum_db 1.57 > 0.75
- **SYNTHS/GENERATIVE/GEN Ambient Drone 2.XML** (listen): self-variation envelope_db 1.24 > 0.75
- **SYNTHS/GENERATIVE/GEN Dub Sub.XML** (listen): self-variation envelope_db 0.803 > 0.75

## Render window

The Engine at its two host window sizes (spec §9.1) differs beyond a tolerance on these presets, on metrics that don't vary by themselves: for them window size matters. The verdict above is the default window's, the one compared with the Reference.

- **SYNTHS/GENERATIVE/FX/GEN Impact.XML**: f0 (cents) inf, release (ratio) 0.45
- **SYNTHS/GENERATIVE/FX/GEN Siren.XML**: level (dB) 0.816
- **SYNTHS/GENERATIVE/GEN Ambient Bass 2.XML**: envelope (dB) 2.48
- **SYNTHS/GENERATIVE/GEN Ambient Bass 3.XML**: envelope (dB) 2.8
- **SYNTHS/GENERATIVE/GEN Dark FM Pad High.XML**: 1/3 oct (dB) 1.57
- **SYNTHS/GENERATIVE/GEN Kyoto Phono Dry.XML**: envelope (dB) 5.12
- **SYNTHS/GENERATIVE/GEN Short Sharp Dry.XML**: release (ratio) 0.117
- **SYNTHS/GENERATIVE/GEN Sine Sub.XML**: envelope (dB) 6.61

## Not judged in this tier

- **SYNTHS/GENERATIVE/FX/GEN Dub Impact Crack.XML**: names 1 sample(s) its card folder lacks (SAMPLES/DRUMS/Rim/808 Rim.wav): the Engine would play without them, and the Reference would take them from delugemu's card image
- **SYNTHS/GENERATIVE/FX/GEN Impact Boom Acid.XML**: names 1 sample(s) its card folder lacks (SAMPLES/DRUMS/Kick/808 Kick sustained.wav): the Engine would play without them, and the Reference would take them from delugemu's card image
- **SYNTHS/GENERATIVE/FX/GEN Impact Boom.XML**: names 1 sample(s) its card folder lacks (SAMPLES/DRUMS/Kick/808 Kick sustained.wav): the Engine would play without them, and the Reference would take them from delugemu's card image
- **SYNTHS/GENERATIVE/FX/GEN Impact KickCrash Dub.XML**: names 2 sample(s) its card folder lacks (SAMPLES/DRUMS/Kick/808 Kick.wav, SAMPLES/DRUMS/Crash/808 Cymbal.wav): the Engine would play without them, and the Reference would take them from delugemu's card image

## Notes and questions for the user

- References repeat to the byte since script v9: twelve renders of one preset, four alone and eight with four delugemu instances running, gave the same WAV. Each test-port request is in the firmware's receive ring before the emulator runs on, each reply is read in the link step it went out in, and every exchange's steps are counted: a Reference where one took more than it should is refused and rendered again. Until script v8 a Reference was one draw of several (its start sample moved by up to 21 ms from run to run, which moved some presets' numbers by several dB or cents), so numbers stored before v9 aren't comparable with these. The start sample is read as the first play line is queued; it can be early by the time the firmware takes to start the line, until a firmware seam stamps that moment.
- Factory synth tier, run locally (its report stays out of the repo): 171 synths: 13 pass, 143 fail, 15 listen, 0 not run, firmware 1d4f3a544.
- envelope (dB): 13 of 22 presets vary by themselves by more than half the 1.5 tolerance, so it puts them on the listening list (and those over it stay failed). Is the tolerance, or the way it is measured (spec §9.1), what you want for these sounds?
- Render window: 8 of 22 presets differ between the Engine's two host window sizes beyond a tolerance on a metric that doesn't vary by itself. The largest on a preset that varies by itself on no metric: GEN Sine Sub, envelope (dB) 6.61. The second size is `--ticks-per-read 330` (about 59 samples a window against 8.5). Is that render sound, or does running the virtual clock that much faster per timer read change more than the window size? The verdicts use the default window only.
