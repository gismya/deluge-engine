# Parity report: pack

Written 2026-11-30 by `python3 -m tools.parity`. Firmware: `1d4f3a544efe2eb3528f64595b8e32f62ca7f7cc`.

Status: 6 pass, 5 fail, 11 listen, 0 not run, 4 not judged here.

Tolerances (spec §9.1's starting ones; never loosened to pass, spec §9.5): level (dB) 0.5, envelope (dB) 1.5, f0 (cents) 3, 1/3 oct (dB) 1.5, balance (dB) 0.5, release (ratio) 0.1.
Each metric cell is the Engine's worst note against the Reference; **bold** is over the tolerance. *Self-var.* lists the metrics whose self-variation (the Reference against itself started 37 ms later) is above half the tolerance: those are judged by listening, not by numbers. *Window* is the worst ratio to tolerance between the Engine's two host window sizes.

| Preset | Status | level (dB) | envelope (dB) | f0 (cents) | 1/3 oct (dB) | balance (dB) | release (ratio) | Self-var. | Window |
|---|---|---|---|---|---|---|---|---|---|
| SYNTHS/GENERATIVE/FX/GEN Dub Impact Crack.XML | not run | - | - | - | - | - | - | ? | - |
| SYNTHS/GENERATIVE/FX/GEN Fall.XML | listen | 0.048 | **3.46** | **27.1** | **2.49** | 0.007 | 0.0464 | envelope, f0, 1/3 | 14.2 |
| SYNTHS/GENERATIVE/FX/GEN Impact Boom Acid.XML | not run | - | - | - | - | - | - | ? | - |
| SYNTHS/GENERATIVE/FX/GEN Impact Boom.XML | not run | - | - | - | - | - | - | ? | - |
| SYNTHS/GENERATIVE/FX/GEN Impact KickCrash Dub.XML | not run | - | - | - | - | - | - | ? | - |
| SYNTHS/GENERATIVE/FX/GEN Impact Wash.XML | listen | 0.072 | **2.41** | 0.552 | **10.7** | 0.084 | 0 | envelope, 1/3 | 3.26 |
| SYNTHS/GENERATIVE/FX/GEN Impact.XML | listen | 0.073 | **4.71** | 2.16 | **4.08** | 0.009 | 0.00859 | envelope, f0, 1/3, release | 11.3 |
| SYNTHS/GENERATIVE/FX/GEN Riser.XML | listen | 0.146 | **18.1** | 0.826 | **5.9** | 0.009 | 0.0311 | envelope, f0, 1/3 | 8.74 |
| SYNTHS/GENERATIVE/FX/GEN Siren.XML | listen | 0.145 | **5.38** | **inf** | **20.6** | 0.039 | 0.0327 | envelope, f0, 1/3, release | inf |
| SYNTHS/GENERATIVE/GEN Ambient Bass 2.XML | pass | 0.008 | 1.01 | 0.00529 | 0.015 | 0 | 0.0138 | - | 1.84 |
| SYNTHS/GENERATIVE/GEN Ambient Bass 3.XML | pass | 0.008 | 1.35 | 0.00298 | 0.372 | 0 | 0.00159 | - | 4.14 |
| SYNTHS/GENERATIVE/GEN Ambient Bass 4.XML | fail | 0.01 | **2.19** | **4.22** | **1.54** | 0.028 | 0.0221 | 1/3 | 4.07 |
| SYNTHS/GENERATIVE/GEN Ambient Drone 1.XML | fail | **0.98** | **7.56** | **13** | **3.95** | **0.731** | 0 | envelope, 1/3 | 1.87 |
| SYNTHS/GENERATIVE/GEN Ambient Drone 2.XML | fail | **1.82** | **5** | 0.296 | **21.1** | 0.278 | 0 | - | 1.56 |
| SYNTHS/GENERATIVE/GEN Ambient Drone 3.XML | fail | **0.7** | **2.19** | 0.0102 | **8.89** | 0.182 | 0 | - | 1.09 |
| SYNTHS/GENERATIVE/GEN Dark FM Pad High.XML | listen | 0.049 | **3.13** | 0.442 | 0.708 | 0 | 0.0345 | envelope, f0, 1/3 | 2.38 |
| SYNTHS/GENERATIVE/GEN Dub Sub.XML | pass | 0.008 | 0.215 | 0.00331 | 0.002 | 0 | 0.00601 | - | 0.798 |
| SYNTHS/GENERATIVE/GEN Echo Chord Dry.XML | listen | 0.218 | **5.08** | 0.00265 | **1.74** | 0 | 0.00741 | envelope, 1/3 | 4.49 |
| SYNTHS/GENERATIVE/GEN FM Lead Soft.XML | fail | 0.009 | 0.754 | **19.4** | 0.459 | 0 | 0.0162 | 1/3 | 0.937 |
| SYNTHS/GENERATIVE/GEN House Stab.XML | pass | 0.004 | 0.383 | 0.0192 | 0.432 | 0.002 | 0 | - | 0.477 |
| SYNTHS/GENERATIVE/GEN Kyoto Phono Dry.XML | listen | 0.014 | 0.419 | 0.00265 | 0.017 | 0.002 | 0.00087 | envelope, release | 1.96 |
| SYNTHS/GENERATIVE/GEN Melodica.XML | pass | 0.005 | 0.224 | 0.00265 | 0.026 | 0.001 | 0.000771 | - | 0.132 |
| SYNTHS/GENERATIVE/GEN Psy Bass.XML | listen | 0.005 | 0.602 | 0.0352 | **2.41** | 0 | 0.0222 | envelope, 1/3 | 3.05 |
| SYNTHS/GENERATIVE/GEN Psy Roll Bass.XML | pass | 0.009 | 0.379 | 0.00331 | 0.034 | 0 | 0.00983 | - | 0.555 |
| SYNTHS/GENERATIVE/GEN Short Sharp Dry.XML | listen | **2.17** | **27.9** | **5.14** | **32.4** | 0 | - | level, envelope, f0, 1/3, release | 6.46 |
| SYNTHS/GENERATIVE/GEN Sine Sub.XML | listen | 0.005 | **1.71** | 0 | 0 | 0 | 0.0144 | envelope | 4.11 |

## Not passed, worst first

- **SYNTHS/GENERATIVE/FX/GEN Siren.XML** (listen): self-variation envelope_db 5.91 > 0.75; self-variation f0_cents 8.93 > 1.5; self-variation spectrum_db 1.95 > 0.75; self-variation release_ratio 0.119 > 0.05; render window: level_db 0.607 > 0.5
- **SYNTHS/GENERATIVE/GEN Short Sharp Dry.XML** (listen): self-variation level_db 6.51 > 0.25; self-variation envelope_db 28.3 > 0.75; self-variation f0_cents 5.15 > 1.5; self-variation spectrum_db 14.2 > 0.75; self-variation release_ratio 0.0717 > 0.05
- **SYNTHS/GENERATIVE/GEN Ambient Drone 2.XML** (fail): level_db 1.82 > 0.5; envelope_db 5 > 1.5; spectrum_db 21.1 > 1.5; render window: envelope_db 2.34 > 1.5
- **SYNTHS/GENERATIVE/FX/GEN Riser.XML** (listen): self-variation envelope_db 20 > 0.75; self-variation f0_cents 3.88 > 1.5; self-variation spectrum_db 5.65 > 0.75; render window: release_ratio 0.192 > 0.1
- **SYNTHS/GENERATIVE/FX/GEN Fall.XML** (listen): self-variation envelope_db 3.15 > 0.75; self-variation f0_cents 1.98 > 1.5; self-variation spectrum_db 2.4 > 0.75
- **SYNTHS/GENERATIVE/FX/GEN Impact Wash.XML** (listen): self-variation envelope_db 2.12 > 0.75; self-variation spectrum_db 9.07 > 0.75
- **SYNTHS/GENERATIVE/GEN FM Lead Soft.XML** (fail): f0_cents 19.4 > 3; self-variation spectrum_db 2.51 > 0.75
- **SYNTHS/GENERATIVE/GEN Ambient Drone 3.XML** (fail): level_db 0.7 > 0.5; envelope_db 2.19 > 1.5; spectrum_db 8.89 > 1.5; render window: spectrum_db 1.64 > 1.5
- **SYNTHS/GENERATIVE/GEN Ambient Drone 1.XML** (fail): level_db 0.98 > 0.5; f0_cents 13 > 3; balance_db 0.731 > 0.5; self-variation envelope_db 3.38 > 0.75; self-variation spectrum_db 1.56 > 0.75; render window: f0_cents 5.61 > 3
- **SYNTHS/GENERATIVE/GEN Echo Chord Dry.XML** (listen): self-variation envelope_db 4.58 > 0.75; self-variation spectrum_db 2.31 > 0.75
- **SYNTHS/GENERATIVE/FX/GEN Impact.XML** (listen): self-variation envelope_db 4.57 > 0.75; self-variation f0_cents 2.7 > 1.5; self-variation spectrum_db 3.09 > 0.75; self-variation release_ratio 0.0778 > 0.05
- **SYNTHS/GENERATIVE/GEN Dark FM Pad High.XML** (listen): self-variation envelope_db 2.38 > 0.75; self-variation f0_cents 4.84 > 1.5; self-variation spectrum_db 0.918 > 0.75
- **SYNTHS/GENERATIVE/GEN Psy Bass.XML** (listen): self-variation envelope_db 0.816 > 0.75; self-variation spectrum_db 2.72 > 0.75
- **SYNTHS/GENERATIVE/GEN Ambient Bass 4.XML** (fail): envelope_db 2.19 > 1.5; f0_cents 4.22 > 3; self-variation spectrum_db 1.3 > 0.75; render window: envelope_db 6.1 > 1.5
- **SYNTHS/GENERATIVE/GEN Sine Sub.XML** (listen): self-variation envelope_db 1.67 > 0.75
- **SYNTHS/GENERATIVE/GEN Kyoto Phono Dry.XML** (listen): self-variation envelope_db 1.81 > 0.75; self-variation release_ratio 0.113 > 0.05

## Render window

The Engine at its two host window sizes (spec §9.1) differs beyond a tolerance on these presets, on metrics that don't vary by themselves: for them window size matters. The verdict above is the default window's, the one compared with the Reference.

- **SYNTHS/GENERATIVE/FX/GEN Riser.XML**: release (ratio) 0.192
- **SYNTHS/GENERATIVE/FX/GEN Siren.XML**: level (dB) 0.607
- **SYNTHS/GENERATIVE/GEN Ambient Bass 2.XML**: envelope (dB) 2.75
- **SYNTHS/GENERATIVE/GEN Ambient Bass 3.XML**: envelope (dB) 6.21
- **SYNTHS/GENERATIVE/GEN Ambient Bass 4.XML**: envelope (dB) 6.1
- **SYNTHS/GENERATIVE/GEN Ambient Drone 1.XML**: f0 (cents) 5.61
- **SYNTHS/GENERATIVE/GEN Ambient Drone 2.XML**: envelope (dB) 2.34
- **SYNTHS/GENERATIVE/GEN Ambient Drone 3.XML**: 1/3 oct (dB) 1.64

## Not judged in this tier

- **SYNTHS/GENERATIVE/FX/GEN Dub Impact Crack.XML**: names 1 sample(s) its card folder lacks (SAMPLES/DRUMS/Rim/808 Rim.wav): the Engine would play without them, and the Reference would take them from delugemu's card image
- **SYNTHS/GENERATIVE/FX/GEN Impact Boom Acid.XML**: names 1 sample(s) its card folder lacks (SAMPLES/DRUMS/Kick/808 Kick sustained.wav): the Engine would play without them, and the Reference would take them from delugemu's card image
- **SYNTHS/GENERATIVE/FX/GEN Impact Boom.XML**: names 1 sample(s) its card folder lacks (SAMPLES/DRUMS/Kick/808 Kick sustained.wav): the Engine would play without them, and the Reference would take them from delugemu's card image
- **SYNTHS/GENERATIVE/FX/GEN Impact KickCrash Dub.XML**: names 2 sample(s) its card folder lacks (SAMPLES/DRUMS/Kick/808 Kick.wav, SAMPLES/DRUMS/Crash/808 Cymbal.wav): the Engine would play without them, and the Reference would take them from delugemu's card image

## Notes and questions for the user

- envelope (dB): 12 of 22 presets vary by themselves by more than half the 1.5 tolerance, so this metric sends them to listening. Is the tolerance, or the way it is measured (spec §9.1), what you want for these sounds?
- 1/3 oct (dB): 12 of 22 presets vary by themselves by more than half the 1.5 tolerance, so this metric sends them to listening. Is the tolerance, or the way it is measured (spec §9.1), what you want for these sounds?
