# Parity report: pack

Written 2026-11-30 by `python3 -m tools.parity`. Firmware: `1d4f3a544efe2eb3528f64595b8e32f62ca7f7cc`.

Status: 1 pass, 11 fail, 14 listen, 0 not run.

Tolerances (spec §9.1's starting ones; never loosened to pass, spec §9.5): level (dB) 0.5, envelope (dB) 1.5, f0 (cents) 3, 1/3 oct (dB) 1.5, balance (dB) 0.5, release (ratio) 0.1.
Each metric cell is the Engine's worst note against the Reference; **bold** is over the tolerance. *Self-var.* lists the metrics whose self-variation (the Reference against itself started 37 ms later) is above half the tolerance: those are judged by listening, not by numbers. *Window* is the worst ratio to tolerance between the Engine's two host window sizes.

| Preset | Status | level (dB) | envelope (dB) | f0 (cents) | 1/3 oct (dB) | balance (dB) | release (ratio) | Self-var. | Window |
|---|---|---|---|---|---|---|---|---|---|
| SYNTHS/GENERATIVE/FX/GEN Dub Impact Crack.XML | fail | **0.618** | **3.18** | 0.465 | **8.76** | 0.033 | 0 | envelope, f0, 1/3 | 3.82 |
| SYNTHS/GENERATIVE/FX/GEN Fall.XML | fail | 0.07 | **48** | **inf** | **7.08** | 0.005 | **0.145** | envelope, 1/3 | 5.37 |
| SYNTHS/GENERATIVE/FX/GEN Impact Boom Acid.XML | fail | **128** | **138** | **inf** | **140** | 0.027 | - | envelope, f0, 1/3 | 0 |
| SYNTHS/GENERATIVE/FX/GEN Impact Boom.XML | fail | **129** | **140** | **inf** | **141** | 0.027 | - | - | 0 |
| SYNTHS/GENERATIVE/FX/GEN Impact KickCrash Dub.XML | fail | **117** | **133** | **inf** | **120** | 0.115 | - | envelope, f0 | 0 |
| SYNTHS/GENERATIVE/FX/GEN Impact Wash.XML | listen | 0.304 | **52.8** | 1.15 | **5.83** | 0.255 | 0 | level, envelope, 1/3, balance | 3.32 |
| SYNTHS/GENERATIVE/FX/GEN Impact.XML | fail | 0.423 | **40.8** | **inf** | **36.4** | 0.16 | **0.75** | envelope, f0, 1/3 | inf |
| SYNTHS/GENERATIVE/FX/GEN Riser.XML | listen | 0.126 | **23.6** | **11.4** | **12** | 0.007 | **0.334** | envelope, f0, 1/3, release | 8.26 |
| SYNTHS/GENERATIVE/FX/GEN Siren.XML | fail | 0.406 | **48.1** | **inf** | **21.6** | 0.054 | **0.104** | envelope, f0, 1/3, release | inf |
| SYNTHS/GENERATIVE/GEN Ambient Bass 2.XML | listen | 0.022 | **40.7** | 0.242 | 0.887 | 0.067 | 0.0388 | envelope | 1.86 |
| SYNTHS/GENERATIVE/GEN Ambient Bass 3.XML | listen | 0.033 | **56.3** | 0.00728 | 0.337 | 0.001 | 0.0589 | envelope | 4.83 |
| SYNTHS/GENERATIVE/GEN Ambient Bass 4.XML | listen | 0.01 | **2.78** | 1.26 | 0.92 | 0.017 | 0.00683 | envelope, f0, 1/3 | 2.57 |
| SYNTHS/GENERATIVE/GEN Ambient Drone 1.XML | listen | **1.24** | **44.8** | **14.8** | **5.68** | **0.851** | 0 | level, envelope, f0, 1/3, balance | 2.03 |
| SYNTHS/GENERATIVE/GEN Ambient Drone 2.XML | listen | **1.7** | **4.84** | 0.262 | **21** | 0.277 | 0 | level, envelope, f0, 1/3, balance | 1.51 |
| SYNTHS/GENERATIVE/GEN Ambient Drone 3.XML | listen | 0.492 | **12.1** | 1.87 | **59.4** | **0.885** | 0 | level, envelope, f0, 1/3, balance | 1.06 |
| SYNTHS/GENERATIVE/GEN Dark FM Pad High.XML | listen | 0.045 | **3.05** | 0.47 | 0.954 | 0 | 0.0403 | envelope, f0, 1/3 | 2.33 |
| SYNTHS/GENERATIVE/GEN Dub Sub.XML | listen | 0.056 | **94.6** | 0.00529 | **44.8** | 0.013 | **0.175** | envelope, 1/3, release | 6.05 |
| SYNTHS/GENERATIVE/GEN Echo Chord Dry.XML | listen | 0.119 | **6.87** | 0.0053 | **1.53** | 0 | 0.016 | envelope, 1/3 | 4.46 |
| SYNTHS/GENERATIVE/GEN FM Lead Soft.XML | listen | 0.017 | **2.17** | 0.0977 | **2.22** | 0 | 0.0799 | envelope, f0, 1/3, release | 0.877 |
| SYNTHS/GENERATIVE/GEN House Stab.XML | listen | 0.002 | **5.75** | 0.53 | 1.22 | 0.193 | 0 | envelope, 1/3 | 0.363 |
| SYNTHS/GENERATIVE/GEN Kyoto Phono Dry.XML | fail | 0.038 | **71** | 0.116 | **18.8** | 0.03 | **0.111** | envelope | 21.5 |
| SYNTHS/GENERATIVE/GEN Melodica.XML | fail | 0.046 | **49.2** | 0.16 | **4.3** | 0.237 | **0.157** | level, envelope, release | 7.99 |
| SYNTHS/GENERATIVE/GEN Psy Bass.XML | fail | 0.484 | **80.1** | 2.74 | **31.3** | 0.013 | **0.637** | - | 14.6 |
| SYNTHS/GENERATIVE/GEN Psy Roll Bass.XML | pass | 0.008 | 0.453 | 0.00132 | 0.038 | 0 | 0.0124 | - | 0.555 |
| SYNTHS/GENERATIVE/GEN Short Sharp Dry.XML | listen | **6.52** | **23.7** | 1.51 | **32.5** | 0 | - | level, envelope, f0, 1/3 | 6.45 |
| SYNTHS/GENERATIVE/GEN Sine Sub.XML | fail | 0.004 | 0.496 | 0 | 0 | 0 | 0.000669 | - | 4.29 |

## Not passed, worst first

- **SYNTHS/GENERATIVE/FX/GEN Fall.XML** (fail): f0_cents inf > 3; release_ratio 0.145 > 0.1; render window: f0_cents 8.46 > 3; self-variation envelope_db 6.11 > 0.75; self-variation spectrum_db 1.83 > 0.75
- **SYNTHS/GENERATIVE/FX/GEN Impact Boom Acid.XML** (fail): level_db 128 > 0.5; self-variation envelope_db 97.4 > 0.75; self-variation f0_cents inf > 1.5; self-variation spectrum_db 20.8 > 0.75
- **SYNTHS/GENERATIVE/FX/GEN Impact Boom.XML** (fail): level_db 129 > 0.5; envelope_db 140 > 1.5; f0_cents inf > 3; spectrum_db 141 > 1.5
- **SYNTHS/GENERATIVE/FX/GEN Impact KickCrash Dub.XML** (fail): level_db 117 > 0.5; spectrum_db 120 > 1.5; self-variation envelope_db 4.2 > 0.75; self-variation f0_cents 8.43 > 1.5
- **SYNTHS/GENERATIVE/FX/GEN Impact.XML** (fail): release_ratio 0.75 > 0.1; render window: release_ratio 0.111 > 0.1; self-variation envelope_db 5.94 > 0.75; self-variation f0_cents 15.7 > 1.5; self-variation spectrum_db 3.64 > 0.75
- **SYNTHS/GENERATIVE/FX/GEN Siren.XML** (fail): render window: level_db 0.602 > 0.5; self-variation envelope_db 5.7 > 0.75; self-variation f0_cents inf > 1.5; self-variation spectrum_db 3.21 > 0.75; self-variation release_ratio 0.0911 > 0.05
- **SYNTHS/GENERATIVE/GEN Dub Sub.XML** (listen): self-variation envelope_db 94.6 > 0.75; self-variation spectrum_db 43.3 > 0.75; self-variation release_ratio 0.171 > 0.05
- **SYNTHS/GENERATIVE/GEN Psy Bass.XML** (fail): envelope_db 80.1 > 1.5; spectrum_db 31.3 > 1.5; release_ratio 0.637 > 0.1; render window: envelope_db 21.9 > 1.5; render window: spectrum_db 3.09 > 1.5
- **SYNTHS/GENERATIVE/GEN Kyoto Phono Dry.XML** (fail): spectrum_db 18.8 > 1.5; release_ratio 0.111 > 0.1; self-variation envelope_db 2.85 > 0.75
- **SYNTHS/GENERATIVE/GEN Ambient Drone 3.XML** (listen): self-variation level_db 0.3 > 0.25; self-variation envelope_db 8.52 > 0.75; self-variation f0_cents 3.08 > 1.5; self-variation spectrum_db 20.8 > 0.75; self-variation balance_db 1.12 > 0.25
- **SYNTHS/GENERATIVE/GEN Ambient Bass 3.XML** (listen): self-variation envelope_db 0.925 > 0.75
- **SYNTHS/GENERATIVE/FX/GEN Impact Wash.XML** (listen): self-variation level_db 0.559 > 0.25; self-variation envelope_db 3.09 > 0.75; self-variation spectrum_db 9.62 > 0.75; self-variation balance_db 0.555 > 0.25
- **SYNTHS/GENERATIVE/GEN Melodica.XML** (fail): spectrum_db 4.3 > 1.5; self-variation level_db 0.315 > 0.25; self-variation envelope_db 10.5 > 0.75; self-variation release_ratio 0.295 > 0.05
- **SYNTHS/GENERATIVE/GEN Ambient Drone 1.XML** (listen): self-variation level_db 1.27 > 0.25; self-variation envelope_db 6.21 > 0.75; self-variation f0_cents 15.3 > 1.5; self-variation spectrum_db 7.9 > 0.75; self-variation balance_db 1.27 > 0.25
- **SYNTHS/GENERATIVE/GEN Ambient Bass 2.XML** (listen): self-variation envelope_db 5.6 > 0.75
- **SYNTHS/GENERATIVE/GEN Short Sharp Dry.XML** (listen): self-variation level_db 3 > 0.25; self-variation envelope_db 27.7 > 0.75; self-variation f0_cents 5.52 > 1.5; self-variation spectrum_db 17.4 > 0.75
- **SYNTHS/GENERATIVE/FX/GEN Riser.XML** (listen): self-variation envelope_db 13.7 > 0.75; self-variation f0_cents 14.9 > 1.5; self-variation spectrum_db 5.11 > 0.75; self-variation release_ratio 0.0882 > 0.05
- **SYNTHS/GENERATIVE/GEN Ambient Drone 2.XML** (listen): self-variation level_db 3.78 > 0.25; self-variation envelope_db 11.7 > 0.75; self-variation f0_cents 1.79 > 1.5; self-variation spectrum_db 44.1 > 0.75; self-variation balance_db 2.96 > 0.25
- **SYNTHS/GENERATIVE/FX/GEN Dub Impact Crack.XML** (fail): level_db 0.618 > 0.5; self-variation envelope_db 4.45 > 0.75; self-variation f0_cents 11.8 > 1.5; self-variation spectrum_db 0.941 > 0.75
- **SYNTHS/GENERATIVE/GEN Echo Chord Dry.XML** (listen): self-variation envelope_db 3.39 > 0.75; self-variation spectrum_db 1.56 > 0.75
- **SYNTHS/GENERATIVE/GEN House Stab.XML** (listen): self-variation envelope_db 3.68 > 0.75; self-variation spectrum_db 2.2 > 0.75
- **SYNTHS/GENERATIVE/GEN Dark FM Pad High.XML** (listen): self-variation envelope_db 2.83 > 0.75; self-variation f0_cents 2.31 > 1.5; self-variation spectrum_db 0.954 > 0.75
- **SYNTHS/GENERATIVE/GEN Ambient Bass 4.XML** (listen): self-variation envelope_db 3.88 > 0.75; self-variation f0_cents 8.89 > 1.5; self-variation spectrum_db 0.963 > 0.75
- **SYNTHS/GENERATIVE/GEN FM Lead Soft.XML** (listen): self-variation envelope_db 1.87 > 0.75; self-variation f0_cents 19.4 > 1.5; self-variation spectrum_db 2.4 > 0.75; self-variation release_ratio 0.065 > 0.05
- **SYNTHS/GENERATIVE/GEN Sine Sub.XML** (fail): render window: envelope_db 6.43 > 1.5

## Notes and questions for the user

- envelope (dB): 22 of 26 presets vary by themselves by more than half the 1.5 tolerance, so this metric sends them to listening. Is the tolerance, or the way it is measured (spec §9.1), what you want for these sounds?
- 1/3 oct (dB): 17 of 26 presets vary by themselves by more than half the 1.5 tolerance, so this metric sends them to listening. Is the tolerance, or the way it is measured (spec §9.1), what you want for these sounds?
