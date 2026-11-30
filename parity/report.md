# Parity report: pack

Written 2026-11-30 by `python3 -m tools.parity`. Firmware: `1d4f3a544efe2eb3528f64595b8e32f62ca7f7cc`.

Status: 9 pass, 12 fail, 1 listen, 0 not run, 4 not judged here.

Tolerances (spec §9.1's starting ones; never loosened to pass, spec §9.5): level (dB) 0.5, envelope (dB) 1.5, f0 (cents) 3, 1/3 oct (dB) 1.5, balance (dB) 0.5, release (ratio) 0.1.
Each metric cell is the Engine's worst note against the Reference; **bold** is over the tolerance, and any bold cell fails the preset. *Self-var.* lists the metrics whose self-variation (the Reference against itself started 37 ms later) is above half the tolerance: they put the preset on the listening list too, and under the tolerance they make it listen rather than pass; they never turn a fail into a listen (spec §9.5). *Window* is the worst ratio to tolerance between the Engine's two host window sizes.

| Preset | Status | level (dB) | envelope (dB) | f0 (cents) | 1/3 oct (dB) | balance (dB) | release (ratio) | Self-var. | Window |
|---|---|---|---|---|---|---|---|---|---|
| SYNTHS/GENERATIVE/FX/GEN Dub Impact Crack.XML | not judged here | - | - | - | - | - | - | ? | - |
| SYNTHS/GENERATIVE/FX/GEN Fall.XML | fail | 0.004 | **3.56** | **23.2** | **2.83** | 0.009 | 0.005 | envelope, f0, 1/3 | 3.03 |
| SYNTHS/GENERATIVE/FX/GEN Impact Boom Acid.XML | not judged here | - | - | - | - | - | - | ? | - |
| SYNTHS/GENERATIVE/FX/GEN Impact Boom.XML | not judged here | - | - | - | - | - | - | ? | - |
| SYNTHS/GENERATIVE/FX/GEN Impact KickCrash Dub.XML | not judged here | - | - | - | - | - | - | ? | - |
| SYNTHS/GENERATIVE/FX/GEN Impact Wash.XML | fail | 0.04 | **1.95** | 0.276 | **6.36** | 0.064 | 0 | envelope, 1/3 | 5.58 |
| SYNTHS/GENERATIVE/FX/GEN Impact.XML | fail | 0.13 | **4.75** | **inf** | **3.16** | 0.011 | 0.00409 | envelope, f0, 1/3, release | inf |
| SYNTHS/GENERATIVE/FX/GEN Riser.XML | fail | 0.073 | **19.4** | **5.4** | **3.72** | 0.003 | 0.0939 | envelope, f0, 1/3, release | 10.8 |
| SYNTHS/GENERATIVE/FX/GEN Siren.XML | fail | 0.079 | **4.05** | **inf** | 1.43 | 0.022 | 0.0504 | envelope, f0, 1/3 | inf |
| SYNTHS/GENERATIVE/GEN Ambient Bass 2.XML | pass | 0.01 | 0.461 | 0.00265 | 0.018 | 0.001 | 0.006 | - | 1.93 |
| SYNTHS/GENERATIVE/GEN Ambient Bass 3.XML | pass | 0.004 | 1.21 | 0.00529 | 0.224 | 0 | 0.000742 | - | 2.66 |
| SYNTHS/GENERATIVE/GEN Ambient Bass 4.XML | fail | 0.012 | **1.56** | 0.0757 | 0.038 | 0.001 | 0.0153 | - | 2.55 |
| SYNTHS/GENERATIVE/GEN Ambient Drone 1.XML | fail | 0.045 | **2.2** | 0.306 | 0.596 | 0.046 | 0 | envelope, 1/3 | 1.59 |
| SYNTHS/GENERATIVE/GEN Ambient Drone 2.XML | listen | 0.021 | 1.49 | 0.0229 | 0.189 | 0.032 | 0 | envelope | 0.704 |
| SYNTHS/GENERATIVE/GEN Ambient Drone 3.XML | pass | 0.002 | 0.175 | 0.0422 | 0.158 | 0.003 | 0 | - | 1.1 |
| SYNTHS/GENERATIVE/GEN Dark FM Pad High.XML | fail | 0.048 | **3.34** | **4.83** | 1.43 | 0 | 0.0448 | envelope, f0, 1/3 | 1.2 |
| SYNTHS/GENERATIVE/GEN Dub Sub.XML | pass | 0.007 | 0.631 | 0.00265 | 0.005 | 0 | 0.0107 | - | 2.12 |
| SYNTHS/GENERATIVE/GEN Echo Chord Dry.XML | fail | 0.134 | **6.03** | 0.00132 | **3.21** | 0 | 0.0244 | envelope, 1/3, release | 3.91 |
| SYNTHS/GENERATIVE/GEN FM Lead Soft.XML | fail | 0.004 | 0.463 | **18.8** | 0.297 | 0 | 0.0184 | envelope, f0, 1/3, release | 0.458 |
| SYNTHS/GENERATIVE/GEN House Stab.XML | pass | 0.001 | 0.261 | 0.0245 | 0.493 | 0.003 | 0 | - | 0.315 |
| SYNTHS/GENERATIVE/GEN Kyoto Phono Dry.XML | pass | 0.006 | 0.154 | 0.0371 | 0.014 | 0.002 | 0.000331 | - | 1.92 |
| SYNTHS/GENERATIVE/GEN Melodica.XML | pass | 0.004 | 0.134 | 0.00132 | 0.043 | 0.001 | 0.00148 | - | 0.362 |
| SYNTHS/GENERATIVE/GEN Psy Bass.XML | fail | 0.006 | 0.794 | 0.0146 | **3.16** | 0 | 0.0442 | 1/3 | 1.26 |
| SYNTHS/GENERATIVE/GEN Psy Roll Bass.XML | pass | 0.003 | 0.406 | 0.106 | 0.065 | 0 | 0.0205 | - | 0.339 |
| SYNTHS/GENERATIVE/GEN Short Sharp Dry.XML | fail | **4.44** | **28.5** | **5.73** | **5.17** | 0 | - | level, envelope, 1/3 | inf |
| SYNTHS/GENERATIVE/GEN Sine Sub.XML | pass | 0.006 | 0.105 | 0 | 0 | 0 | 0.00141 | - | 2.89 |

## Known failures (parity/known-failures.json, listed for E7)

- **SYNTHS/GENERATIVE/FX/GEN Fall.XML**: envelope (dB) 3.56, f0 (cents) 23.2, 1/3 oct (dB) 2.83; self-varies: envelope (dB), f0 (cents), 1/3 oct (dB)
- **SYNTHS/GENERATIVE/FX/GEN Impact Wash.XML**: envelope (dB) 1.95, 1/3 oct (dB) 6.36; self-varies: envelope (dB), 1/3 oct (dB)
- **SYNTHS/GENERATIVE/FX/GEN Impact.XML**: envelope (dB) 4.75, f0 (cents) inf, 1/3 oct (dB) 3.16; self-varies: envelope (dB), f0 (cents), 1/3 oct (dB), release (ratio)
- **SYNTHS/GENERATIVE/FX/GEN Riser.XML**: envelope (dB) 19.4, f0 (cents) 5.4, 1/3 oct (dB) 3.72; self-varies: envelope (dB), f0 (cents), 1/3 oct (dB), release (ratio)
- **SYNTHS/GENERATIVE/FX/GEN Siren.XML**: envelope (dB) 4.05, f0 (cents) inf; self-varies: envelope (dB), f0 (cents), 1/3 oct (dB)
- **SYNTHS/GENERATIVE/GEN Ambient Bass 4.XML**: envelope (dB) 1.56
- **SYNTHS/GENERATIVE/GEN Ambient Drone 1.XML**: envelope (dB) 2.2; self-varies: envelope (dB), 1/3 oct (dB)
- **SYNTHS/GENERATIVE/GEN Dark FM Pad High.XML**: envelope (dB) 3.34, f0 (cents) 4.83; self-varies: envelope (dB), f0 (cents), 1/3 oct (dB)
- **SYNTHS/GENERATIVE/GEN Echo Chord Dry.XML**: envelope (dB) 6.03, 1/3 oct (dB) 3.21; self-varies: envelope (dB), 1/3 oct (dB), release (ratio)
- **SYNTHS/GENERATIVE/GEN FM Lead Soft.XML**: f0 (cents) 18.8; self-varies: envelope (dB), f0 (cents), 1/3 oct (dB), release (ratio)
- **SYNTHS/GENERATIVE/GEN Psy Bass.XML**: 1/3 oct (dB) 3.16; self-varies: 1/3 oct (dB)
- **SYNTHS/GENERATIVE/GEN Short Sharp Dry.XML**: envelope (dB) 28.5, f0 (cents) 5.73, level (dB) 4.44, 1/3 oct (dB) 5.17; self-varies: level (dB), envelope (dB), 1/3 oct (dB)

## Not passed, worst first

- **SYNTHS/GENERATIVE/FX/GEN Impact.XML** (fail): envelope_db 4.75 > 1.5 (fail; self-variation 5.37 > 0.75: listen too); f0_cents inf > 3 (fail; self-variation inf > 1.5: listen too); spectrum_db 3.16 > 1.5 (fail; self-variation 4.82 > 0.75: listen too); self-variation release_ratio 0.0706 > 0.05
- **SYNTHS/GENERATIVE/FX/GEN Siren.XML** (fail): envelope_db 4.05 > 1.5 (fail; self-variation 6.85 > 0.75: listen too); f0_cents inf > 3 (fail; self-variation 9.16 > 1.5: listen too); self-variation spectrum_db 3.07 > 0.75; render window: level_db 0.901 > 0.5
- **SYNTHS/GENERATIVE/GEN Short Sharp Dry.XML** (fail): level_db 4.44 > 0.5 (fail; self-variation 4.45 > 0.25: listen too); envelope_db 28.5 > 1.5 (fail; self-variation 11.2 > 0.75: listen too); f0_cents 5.73 > 3; spectrum_db 5.17 > 1.5 (fail; self-variation 8.71 > 0.75: listen too); render window: f0_cents inf > 3
- **SYNTHS/GENERATIVE/FX/GEN Riser.XML** (fail): envelope_db 19.4 > 1.5 (fail; self-variation 15.3 > 0.75: listen too); f0_cents 5.4 > 3 (fail; self-variation 3.2 > 1.5: listen too); spectrum_db 3.72 > 1.5 (fail; self-variation 3.48 > 0.75: listen too); self-variation release_ratio 0.135 > 0.05
- **SYNTHS/GENERATIVE/FX/GEN Fall.XML** (fail): envelope_db 3.56 > 1.5 (fail; self-variation 4.4 > 0.75: listen too); f0_cents 23.2 > 3 (fail; self-variation 12.9 > 1.5: listen too); spectrum_db 2.83 > 1.5 (fail; self-variation 2.3 > 0.75: listen too)
- **SYNTHS/GENERATIVE/GEN FM Lead Soft.XML** (fail): f0_cents 18.8 > 3 (fail; self-variation 18.9 > 1.5: listen too); self-variation envelope_db 1.9 > 0.75; self-variation spectrum_db 2.49 > 0.75; self-variation release_ratio 0.0501 > 0.05
- **SYNTHS/GENERATIVE/FX/GEN Impact Wash.XML** (fail): envelope_db 1.95 > 1.5 (fail; self-variation 2.18 > 0.75: listen too); spectrum_db 6.36 > 1.5 (fail; self-variation 8.1 > 0.75: listen too)
- **SYNTHS/GENERATIVE/GEN Echo Chord Dry.XML** (fail): envelope_db 6.03 > 1.5 (fail; self-variation 8.3 > 0.75: listen too); spectrum_db 3.21 > 1.5 (fail; self-variation 2.86 > 0.75: listen too); self-variation release_ratio 0.062 > 0.05
- **SYNTHS/GENERATIVE/GEN Dark FM Pad High.XML** (fail): envelope_db 3.34 > 1.5 (fail; self-variation 2.86 > 0.75: listen too); f0_cents 4.83 > 3 (fail; self-variation 2.46 > 1.5: listen too); self-variation spectrum_db 0.963 > 0.75
- **SYNTHS/GENERATIVE/GEN Psy Bass.XML** (fail): spectrum_db 3.16 > 1.5 (fail; self-variation 1.75 > 0.75: listen too)
- **SYNTHS/GENERATIVE/GEN Ambient Drone 1.XML** (fail): envelope_db 2.2 > 1.5 (fail; self-variation 3.8 > 0.75: listen too); self-variation spectrum_db 1.53 > 0.75
- **SYNTHS/GENERATIVE/GEN Ambient Bass 4.XML** (fail): envelope_db 1.56 > 1.5; render window: envelope_db 3.83 > 1.5
- **SYNTHS/GENERATIVE/GEN Ambient Drone 2.XML** (listen): self-variation envelope_db 1.87 > 0.75

## Render window

The Engine at its two host window sizes (spec §9.1) differs beyond a tolerance on these presets, on metrics that don't vary by themselves: for them window size matters. The verdict above is the default window's, the one compared with the Reference.

- **SYNTHS/GENERATIVE/FX/GEN Siren.XML**: level (dB) 0.901
- **SYNTHS/GENERATIVE/GEN Ambient Bass 2.XML**: envelope (dB) 2.9
- **SYNTHS/GENERATIVE/GEN Ambient Bass 3.XML**: envelope (dB) 3.99
- **SYNTHS/GENERATIVE/GEN Ambient Bass 4.XML**: envelope (dB) 3.83
- **SYNTHS/GENERATIVE/GEN Ambient Drone 3.XML**: 1/3 oct (dB) 1.65
- **SYNTHS/GENERATIVE/GEN Dub Sub.XML**: envelope (dB) 3.18
- **SYNTHS/GENERATIVE/GEN Kyoto Phono Dry.XML**: envelope (dB) 2.88
- **SYNTHS/GENERATIVE/GEN Short Sharp Dry.XML**: f0 (cents) inf
- **SYNTHS/GENERATIVE/GEN Sine Sub.XML**: envelope (dB) 4.34

## Not judged in this tier

- **SYNTHS/GENERATIVE/FX/GEN Dub Impact Crack.XML**: names 1 sample(s) its card folder lacks (SAMPLES/DRUMS/Rim/808 Rim.wav): the Engine would play without them, and the Reference would take them from delugemu's card image
- **SYNTHS/GENERATIVE/FX/GEN Impact Boom Acid.XML**: names 1 sample(s) its card folder lacks (SAMPLES/DRUMS/Kick/808 Kick sustained.wav): the Engine would play without them, and the Reference would take them from delugemu's card image
- **SYNTHS/GENERATIVE/FX/GEN Impact Boom.XML**: names 1 sample(s) its card folder lacks (SAMPLES/DRUMS/Kick/808 Kick sustained.wav): the Engine would play without them, and the Reference would take them from delugemu's card image
- **SYNTHS/GENERATIVE/FX/GEN Impact KickCrash Dub.XML**: names 2 sample(s) its card folder lacks (SAMPLES/DRUMS/Kick/808 Kick.wav, SAMPLES/DRUMS/Crash/808 Cymbal.wav): the Engine would play without them, and the Reference would take them from delugemu's card image

## Notes and questions for the user

- Render window: 9 of 22 presets differ between the Engine's two host window sizes beyond a tolerance on a metric that doesn't vary by itself. The largest on a preset that varies by itself on no metric: GEN Sine Sub, envelope (dB) 4.34. The second size is `--ticks-per-read 330` (about 59 samples a window against 8.5). Is that render sound, or does running the virtual clock that much faster per timer read change more than the window size? The verdicts use the default window only.
