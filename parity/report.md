# Parity report: pack

Written 2026-11-30 by `python3 -m tools.parity`. Firmware: `1d4f3a544efe2eb3528f64595b8e32f62ca7f7cc`.

Status: 8 pass, 2 fail, 12 listen, 0 not run, 4 not judged here.

Tolerances (spec §9.1's starting ones; never loosened to pass, spec §9.5): level (dB) 0.5, envelope (dB) 1.5, f0 (cents) 3, 1/3 oct (dB) 1.5, balance (dB) 0.5, release (ratio) 0.1.
Each metric cell is the Engine's worst note against the Reference; **bold** is over the tolerance. *Self-var.* lists the metrics whose self-variation (the Reference against itself started 37 ms later) is above half the tolerance: those are judged by listening, not by numbers. *Window* is the worst ratio to tolerance between the Engine's two host window sizes.

| Preset | Status | level (dB) | envelope (dB) | f0 (cents) | 1/3 oct (dB) | balance (dB) | release (ratio) | Self-var. | Window |
|---|---|---|---|---|---|---|---|---|---|
| SYNTHS/GENERATIVE/FX/GEN Dub Impact Crack.XML | not run | - | - | - | - | - | - | ? | - |
| SYNTHS/GENERATIVE/FX/GEN Fall.XML | fail | 0.011 | **3.74** | **9.54** | **2.28** | 0.006 | 0.00399 | envelope, 1/3 | 4.53 |
| SYNTHS/GENERATIVE/FX/GEN Impact Boom Acid.XML | not run | - | - | - | - | - | - | ? | - |
| SYNTHS/GENERATIVE/FX/GEN Impact Boom.XML | not run | - | - | - | - | - | - | ? | - |
| SYNTHS/GENERATIVE/FX/GEN Impact KickCrash Dub.XML | not run | - | - | - | - | - | - | ? | - |
| SYNTHS/GENERATIVE/FX/GEN Impact Wash.XML | listen | 0.106 | **1.85** | **inf** | **8.55** | 0.097 | 0 | envelope, f0, 1/3 | 5.59 |
| SYNTHS/GENERATIVE/FX/GEN Impact.XML | listen | 0.078 | **6.61** | **36.2** | **3.77** | 0.009 | 0.00571 | envelope, f0, 1/3 | inf |
| SYNTHS/GENERATIVE/FX/GEN Riser.XML | listen | 0.078 | **19.5** | 0.725 | **5.29** | 0.01 | **0.187** | envelope, f0, 1/3, release | 12.5 |
| SYNTHS/GENERATIVE/FX/GEN Siren.XML | listen | 0.132 | **4.01** | **inf** | **1.85** | 0.021 | 0.0496 | envelope, f0, 1/3 | inf |
| SYNTHS/GENERATIVE/GEN Ambient Bass 2.XML | pass | 0.01 | 0.561 | 0.00132 | 0.028 | 0.001 | 0.00616 | - | 1.93 |
| SYNTHS/GENERATIVE/GEN Ambient Bass 3.XML | pass | 0.003 | 1.14 | 0.00529 | 0.229 | 0 | 0.00119 | - | 2.64 |
| SYNTHS/GENERATIVE/GEN Ambient Bass 4.XML | listen | 0.008 | 1.32 | 0.134 | 0.338 | 0.001 | 0.0167 | 1/3 | 1.64 |
| SYNTHS/GENERATIVE/GEN Ambient Drone 1.XML | listen | 0.066 | **1.77** | 0.657 | 0.432 | 0.062 | 0 | envelope, 1/3 | 2.57 |
| SYNTHS/GENERATIVE/GEN Ambient Drone 2.XML | listen | 0.051 | 0.926 | 0.101 | 0.494 | 0.099 | 0 | envelope, 1/3 | 0.705 |
| SYNTHS/GENERATIVE/GEN Ambient Drone 3.XML | pass | 0.002 | 0.233 | 0.0422 | 0.121 | 0.003 | 0 | - | 0.253 |
| SYNTHS/GENERATIVE/GEN Dark FM Pad High.XML | listen | 0.048 | **2.82** | 2.37 | 0.943 | 0 | 0.0385 | envelope, f0 | 2.19 |
| SYNTHS/GENERATIVE/GEN Dub Sub.XML | pass | 0.007 | 0.211 | 0.00331 | 0.008 | 0 | 0.0044 | - | 1.52 |
| SYNTHS/GENERATIVE/GEN Echo Chord Dry.XML | fail | **0.545** | **6.16** | 0.00265 | **5.18** | 0 | 0.0789 | envelope, 1/3 | 3.91 |
| SYNTHS/GENERATIVE/GEN FM Lead Soft.XML | listen | 0.003 | 0.415 | **18.8** | 0.804 | 0 | 0.0166 | f0, 1/3 | 6.23 |
| SYNTHS/GENERATIVE/GEN House Stab.XML | pass | 0.002 | 0.576 | 0.0252 | 0.492 | 0.003 | 0 | - | 0.315 |
| SYNTHS/GENERATIVE/GEN Kyoto Phono Dry.XML | pass | 0.006 | 0.877 | 0.0371 | 0.022 | 0.002 | 0.0015 | - | 1.84 |
| SYNTHS/GENERATIVE/GEN Melodica.XML | listen | 0.004 | 0.261 | 0.00132 | 0.044 | 0.001 | 0.00138 | envelope | 0.891 |
| SYNTHS/GENERATIVE/GEN Psy Bass.XML | listen | 0.014 | 0.653 | 0.0782 | **2.25** | 0 | 0.0143 | 1/3 | 0.427 |
| SYNTHS/GENERATIVE/GEN Psy Roll Bass.XML | pass | 0.003 | 0.481 | 0.107 | 0.043 | 0 | 0.0222 | - | 0.848 |
| SYNTHS/GENERATIVE/GEN Short Sharp Dry.XML | listen | **0.724** | **11.9** | 0.76 | **8.1** | 0 | - | level, envelope, 1/3 | inf |
| SYNTHS/GENERATIVE/GEN Sine Sub.XML | pass | 0.005 | 0.549 | 0 | 0 | 0 | 0.00133 | - | 4.02 |

## Not passed, worst first

- **SYNTHS/GENERATIVE/FX/GEN Impact Wash.XML** (listen): self-variation envelope_db 2.3 > 0.75; self-variation f0_cents inf > 1.5; self-variation spectrum_db 3.95 > 0.75
- **SYNTHS/GENERATIVE/FX/GEN Siren.XML** (listen): self-variation envelope_db 7.13 > 0.75; self-variation f0_cents 16.9 > 1.5; self-variation spectrum_db 3.08 > 0.75; render window: level_db 0.9 > 0.5
- **SYNTHS/GENERATIVE/FX/GEN Riser.XML** (listen): self-variation envelope_db 18.5 > 0.75; self-variation f0_cents 2.33 > 1.5; self-variation spectrum_db 4.06 > 0.75; self-variation release_ratio 0.0697 > 0.05
- **SYNTHS/GENERATIVE/FX/GEN Impact.XML** (listen): self-variation envelope_db 6.66 > 0.75; self-variation f0_cents 5.28 > 1.5; self-variation spectrum_db 2.79 > 0.75
- **SYNTHS/GENERATIVE/GEN Short Sharp Dry.XML** (listen): self-variation level_db 1.9 > 0.25; self-variation envelope_db 5.92 > 0.75; self-variation spectrum_db 8.86 > 0.75; render window: f0_cents inf > 3
- **SYNTHS/GENERATIVE/GEN FM Lead Soft.XML** (listen): self-variation f0_cents 19 > 1.5; self-variation spectrum_db 1.68 > 0.75
- **SYNTHS/GENERATIVE/GEN Echo Chord Dry.XML** (fail): level_db 0.545 > 0.5; self-variation envelope_db 3.22 > 0.75; self-variation spectrum_db 1.46 > 0.75
- **SYNTHS/GENERATIVE/FX/GEN Fall.XML** (fail): f0_cents 9.54 > 3; self-variation envelope_db 0.84 > 0.75; self-variation spectrum_db 2.44 > 0.75; render window: f0_cents 7.18 > 3
- **SYNTHS/GENERATIVE/GEN Dark FM Pad High.XML** (listen): self-variation envelope_db 2 > 0.75; self-variation f0_cents 2.46 > 1.5
- **SYNTHS/GENERATIVE/GEN Psy Bass.XML** (listen): self-variation spectrum_db 2.54 > 0.75
- **SYNTHS/GENERATIVE/GEN Ambient Drone 1.XML** (listen): self-variation envelope_db 2.61 > 0.75; self-variation spectrum_db 1.15 > 0.75
- **SYNTHS/GENERATIVE/GEN Ambient Bass 4.XML** (listen): self-variation spectrum_db 1.02 > 0.75; render window: envelope_db 2.46 > 1.5
- **SYNTHS/GENERATIVE/GEN Ambient Drone 2.XML** (listen): self-variation envelope_db 2.34 > 0.75; self-variation spectrum_db 0.775 > 0.75
- **SYNTHS/GENERATIVE/GEN Melodica.XML** (listen): self-variation envelope_db 0.817 > 0.75

## Render window

The Engine at its two host window sizes (spec §9.1) differs beyond a tolerance on these presets, on metrics that don't vary by themselves: for them window size matters. The verdict above is the default window's, the one compared with the Reference.

- **SYNTHS/GENERATIVE/FX/GEN Fall.XML**: f0 (cents) 7.18
- **SYNTHS/GENERATIVE/FX/GEN Siren.XML**: level (dB) 0.9
- **SYNTHS/GENERATIVE/GEN Ambient Bass 2.XML**: envelope (dB) 2.9
- **SYNTHS/GENERATIVE/GEN Ambient Bass 3.XML**: envelope (dB) 3.97
- **SYNTHS/GENERATIVE/GEN Ambient Bass 4.XML**: envelope (dB) 2.46
- **SYNTHS/GENERATIVE/GEN Dub Sub.XML**: envelope (dB) 2.28
- **SYNTHS/GENERATIVE/GEN Kyoto Phono Dry.XML**: envelope (dB) 2.76
- **SYNTHS/GENERATIVE/GEN Short Sharp Dry.XML**: f0 (cents) inf
- **SYNTHS/GENERATIVE/GEN Sine Sub.XML**: envelope (dB) 6.03

## Not judged in this tier

- **SYNTHS/GENERATIVE/FX/GEN Dub Impact Crack.XML**: names 1 sample(s) its card folder lacks (SAMPLES/DRUMS/Rim/808 Rim.wav): the Engine would play without them, and the Reference would take them from delugemu's card image
- **SYNTHS/GENERATIVE/FX/GEN Impact Boom Acid.XML**: names 1 sample(s) its card folder lacks (SAMPLES/DRUMS/Kick/808 Kick sustained.wav): the Engine would play without them, and the Reference would take them from delugemu's card image
- **SYNTHS/GENERATIVE/FX/GEN Impact Boom.XML**: names 1 sample(s) its card folder lacks (SAMPLES/DRUMS/Kick/808 Kick sustained.wav): the Engine would play without them, and the Reference would take them from delugemu's card image
- **SYNTHS/GENERATIVE/FX/GEN Impact KickCrash Dub.XML**: names 2 sample(s) its card folder lacks (SAMPLES/DRUMS/Kick/808 Kick.wav, SAMPLES/DRUMS/Crash/808 Cymbal.wav): the Engine would play without them, and the Reference would take them from delugemu's card image

## Notes and questions for the user

- 1/3 oct (dB): 12 of 22 presets vary by themselves by more than half the 1.5 tolerance, so this metric sends them to listening. Is the tolerance, or the way it is measured (spec §9.1), what you want for these sounds?
