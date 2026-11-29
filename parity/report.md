# Parity report: pack

Written 2026-11-30 by `python3 -m tools.parity`. Firmware: `1d4f3a544efe2eb3528f64595b8e32f62ca7f7cc`.

Status: 2 pass, 7 fail, 13 listen, 0 not run, 4 not judged here.

Tolerances (spec §9.1's starting ones; never loosened to pass, spec §9.5): level (dB) 0.5, envelope (dB) 1.5, f0 (cents) 3, 1/3 oct (dB) 1.5, balance (dB) 0.5, release (ratio) 0.1.
Each metric cell is the Engine's worst note against the Reference; **bold** is over the tolerance. *Self-var.* lists the metrics whose self-variation (the Reference against itself started 37 ms later) is above half the tolerance: those are judged by listening, not by numbers. *Window* is the worst ratio to tolerance between the Engine's two host window sizes.

| Preset | Status | level (dB) | envelope (dB) | f0 (cents) | 1/3 oct (dB) | balance (dB) | release (ratio) | Self-var. | Window |
|---|---|---|---|---|---|---|---|---|---|
| SYNTHS/GENERATIVE/FX/GEN Dub Impact Crack.XML | not run | - | - | - | - | - | - | ? | - |
| SYNTHS/GENERATIVE/FX/GEN Fall.XML | listen | 0.038 | **3.38** | **34.6** | **1.81** | 0.008 | 0.0464 | envelope, f0, 1/3 | 14.2 |
| SYNTHS/GENERATIVE/FX/GEN Impact Boom Acid.XML | not run | - | - | - | - | - | - | ? | - |
| SYNTHS/GENERATIVE/FX/GEN Impact Boom.XML | not run | - | - | - | - | - | - | ? | - |
| SYNTHS/GENERATIVE/FX/GEN Impact KickCrash Dub.XML | not run | - | - | - | - | - | - | ? | - |
| SYNTHS/GENERATIVE/FX/GEN Impact Wash.XML | listen | 0.25 | **2.42** | 0.33 | **7.55** | 0.153 | 0 | envelope, 1/3 | 3.23 |
| SYNTHS/GENERATIVE/FX/GEN Impact.XML | listen | 0.104 | **4.49** | **30.2** | **3.6** | 0.014 | **0.143** | envelope, f0, 1/3, release | 11.4 |
| SYNTHS/GENERATIVE/FX/GEN Riser.XML | listen | 0.106 | **14.4** | 1.25 | **5.74** | 0.032 | **0.132** | envelope, f0, 1/3, release | 7.13 |
| SYNTHS/GENERATIVE/FX/GEN Siren.XML | listen | 0.18 | **5.36** | **inf** | **22.1** | 0.059 | 0.0888 | envelope, f0, 1/3, release | inf |
| SYNTHS/GENERATIVE/GEN Ambient Bass 2.XML | listen | 0.02 | 1.23 | 0.0278 | 0.025 | 0.006 | 0.0218 | envelope | 2.73 |
| SYNTHS/GENERATIVE/GEN Ambient Bass 3.XML | fail | 0.003 | **1.54** | 0.00529 | 0.386 | 0 | 0.0143 | - | 4.13 |
| SYNTHS/GENERATIVE/GEN Ambient Bass 4.XML | listen | 0.014 | **2.52** | **3.13** | **1.6** | 0.012 | 0.0206 | envelope, f0, 1/3 | 2.28 |
| SYNTHS/GENERATIVE/GEN Ambient Drone 1.XML | listen | **1.02** | **8.47** | **12.5** | **3.22** | 0.469 | 0 | level, envelope, f0, 1/3, balance | 1.87 |
| SYNTHS/GENERATIVE/GEN Ambient Drone 2.XML | fail | **12.3** | **18.8** | 1.62 | **45.3** | **2.18** | 0 | level, envelope, 1/3 | 1.53 |
| SYNTHS/GENERATIVE/GEN Ambient Drone 3.XML | fail | **1.13** | **7.97** | 0.853 | **11** | 0.364 | 0 | 1/3 | 1.09 |
| SYNTHS/GENERATIVE/GEN Dark FM Pad High.XML | listen | 0.073 | **2.82** | 2.31 | 0.935 | 0 | 0.0396 | envelope | 2.38 |
| SYNTHS/GENERATIVE/GEN Dub Sub.XML | pass | 0.011 | 0.171 | 0.00132 | 0.005 | 0 | 0.00454 | - | 0.798 |
| SYNTHS/GENERATIVE/GEN Echo Chord Dry.XML | listen | 0.338 | **5.56** | 0.00529 | **3.41** | 0 | 0.0226 | envelope, 1/3, release | 4.38 |
| SYNTHS/GENERATIVE/GEN FM Lead Soft.XML | fail | 0.003 | 0.755 | 0.17 | **2.62** | 0 | 0.021 | envelope | 0.9 |
| SYNTHS/GENERATIVE/GEN House Stab.XML | fail | 0.018 | **3.01** | 0.297 | 0.971 | 0.118 | 0 | - | 0.29 |
| SYNTHS/GENERATIVE/GEN Kyoto Phono Dry.XML | fail | 0.024 | **2.61** | 0.0724 | 0.059 | 0.021 | 0.0441 | - | 1.45 |
| SYNTHS/GENERATIVE/GEN Melodica.XML | fail | 0.383 | **8.23** | 0.0675 | 1.07 | **0.633** | **0.157** | - | 0.125 |
| SYNTHS/GENERATIVE/GEN Psy Bass.XML | listen | 0.001 | 0.371 | 0.093 | **4.55** | 0 | 0.00915 | 1/3 | 1.79 |
| SYNTHS/GENERATIVE/GEN Psy Roll Bass.XML | listen | 0.004 | 0.378 | 0.00232 | 0.038 | 0 | 0.0178 | envelope, release | 0.555 |
| SYNTHS/GENERATIVE/GEN Short Sharp Dry.XML | listen | **3.18** | **26.2** | 2.49 | **15.8** | 0 | - | level, envelope, 1/3 | 7.74 |
| SYNTHS/GENERATIVE/GEN Sine Sub.XML | pass | 0.005 | 0.638 | 0 | 0 | 0 | 0.00173 | - | 4.16 |

## Not passed, worst first

- **SYNTHS/GENERATIVE/FX/GEN Siren.XML** (listen): self-variation envelope_db 5.27 > 0.75; self-variation f0_cents inf > 1.5; self-variation spectrum_db 10 > 0.75; self-variation release_ratio 0.051 > 0.05; render window: level_db 0.607 > 0.5
- **SYNTHS/GENERATIVE/GEN Ambient Drone 2.XML** (fail): balance_db 2.18 > 0.5; self-variation level_db 1.52 > 0.25; self-variation envelope_db 2.26 > 0.75; self-variation spectrum_db 3.26 > 0.75
- **SYNTHS/GENERATIVE/GEN Short Sharp Dry.XML** (listen): self-variation level_db 4.1 > 0.25; self-variation envelope_db 11.8 > 0.75; self-variation spectrum_db 10.4 > 0.75
- **SYNTHS/GENERATIVE/FX/GEN Fall.XML** (listen): self-variation envelope_db 0.811 > 0.75; self-variation f0_cents 8.17 > 1.5; self-variation spectrum_db 2.71 > 0.75
- **SYNTHS/GENERATIVE/FX/GEN Impact.XML** (listen): self-variation envelope_db 6.21 > 0.75; self-variation f0_cents 30.4 > 1.5; self-variation spectrum_db 2.83 > 0.75; self-variation release_ratio 0.813 > 0.05
- **SYNTHS/GENERATIVE/FX/GEN Riser.XML** (listen): self-variation envelope_db 15.1 > 0.75; self-variation f0_cents 5.7 > 1.5; self-variation spectrum_db 5.62 > 0.75; self-variation release_ratio 0.109 > 0.05
- **SYNTHS/GENERATIVE/GEN Ambient Drone 3.XML** (fail): level_db 1.13 > 0.5; envelope_db 7.97 > 1.5; self-variation spectrum_db 1.41 > 0.75
- **SYNTHS/GENERATIVE/GEN Ambient Drone 1.XML** (listen): self-variation level_db 0.364 > 0.25; self-variation envelope_db 5.76 > 0.75; self-variation f0_cents 8.08 > 1.5; self-variation spectrum_db 5.99 > 0.75; self-variation balance_db 0.596 > 0.25
- **SYNTHS/GENERATIVE/GEN Melodica.XML** (fail): envelope_db 8.23 > 1.5; balance_db 0.633 > 0.5; release_ratio 0.157 > 0.1
- **SYNTHS/GENERATIVE/FX/GEN Impact Wash.XML** (listen): self-variation envelope_db 2.02 > 0.75; self-variation spectrum_db 5.36 > 0.75
- **SYNTHS/GENERATIVE/GEN Echo Chord Dry.XML** (listen): self-variation envelope_db 8.84 > 0.75; self-variation spectrum_db 1.87 > 0.75; self-variation release_ratio 0.0577 > 0.05
- **SYNTHS/GENERATIVE/GEN Psy Bass.XML** (listen): self-variation spectrum_db 5.06 > 0.75
- **SYNTHS/GENERATIVE/GEN House Stab.XML** (fail): envelope_db 3.01 > 1.5
- **SYNTHS/GENERATIVE/GEN Dark FM Pad High.XML** (listen): self-variation envelope_db 2.32 > 0.75
- **SYNTHS/GENERATIVE/GEN FM Lead Soft.XML** (fail): spectrum_db 2.62 > 1.5; self-variation envelope_db 0.941 > 0.75
- **SYNTHS/GENERATIVE/GEN Kyoto Phono Dry.XML** (fail): envelope_db 2.61 > 1.5; render window: envelope_db 2.17 > 1.5
- **SYNTHS/GENERATIVE/GEN Ambient Bass 4.XML** (listen): self-variation envelope_db 2.62 > 0.75; self-variation f0_cents 2.26 > 1.5; self-variation spectrum_db 1.4 > 0.75
- **SYNTHS/GENERATIVE/GEN Ambient Bass 3.XML** (fail): envelope_db 1.54 > 1.5; render window: envelope_db 6.2 > 1.5
- **SYNTHS/GENERATIVE/GEN Ambient Bass 2.XML** (listen): self-variation envelope_db 0.888 > 0.75
- **SYNTHS/GENERATIVE/GEN Psy Roll Bass.XML** (listen): self-variation envelope_db 2.19 > 0.75; self-variation release_ratio 0.0983 > 0.05

## Render window

The Engine at its two host window sizes (spec §9.1) differs beyond a tolerance on these presets, on metrics that don't vary by themselves: for them window size matters. The verdict above is the default window's, the one compared with the Reference.

- **SYNTHS/GENERATIVE/FX/GEN Siren.XML**: level (dB) 0.607
- **SYNTHS/GENERATIVE/GEN Ambient Bass 3.XML**: envelope (dB) 6.2
- **SYNTHS/GENERATIVE/GEN Kyoto Phono Dry.XML**: envelope (dB) 2.17
- **SYNTHS/GENERATIVE/GEN Sine Sub.XML**: envelope (dB) 6.24

## Not judged in this tier

- **SYNTHS/GENERATIVE/FX/GEN Dub Impact Crack.XML**: names 1 sample(s) its card folder lacks (SAMPLES/DRUMS/Rim/808 Rim.wav): the Engine would play without them, and the Reference would take them from delugemu's card image
- **SYNTHS/GENERATIVE/FX/GEN Impact Boom Acid.XML**: names 1 sample(s) its card folder lacks (SAMPLES/DRUMS/Kick/808 Kick sustained.wav): the Engine would play without them, and the Reference would take them from delugemu's card image
- **SYNTHS/GENERATIVE/FX/GEN Impact Boom.XML**: names 1 sample(s) its card folder lacks (SAMPLES/DRUMS/Kick/808 Kick sustained.wav): the Engine would play without them, and the Reference would take them from delugemu's card image
- **SYNTHS/GENERATIVE/FX/GEN Impact KickCrash Dub.XML**: names 2 sample(s) its card folder lacks (SAMPLES/DRUMS/Kick/808 Kick.wav, SAMPLES/DRUMS/Crash/808 Cymbal.wav): the Engine would play without them, and the Reference would take them from delugemu's card image

## Notes and questions for the user

- envelope (dB): 14 of 22 presets vary by themselves by more than half the 1.5 tolerance, so this metric sends them to listening. Is the tolerance, or the way it is measured (spec §9.1), what you want for these sounds?
- 1/3 oct (dB): 12 of 22 presets vary by themselves by more than half the 1.5 tolerance, so this metric sends them to listening. Is the tolerance, or the way it is measured (spec §9.1), what you want for these sounds?
