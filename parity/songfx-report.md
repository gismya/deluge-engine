# Parity report: song FX, pack/ synths with a send (4 s tail)

Written 2026-11-30 by `python3 -m tools.parity`. Firmware: `775637cafdebbbea68a042b4aff3d2824a5390ba`.

Status: 4 pass, 2 fail, 1 listen, 0 not run, 2 not judged here.

Tolerances (spec §9.1's starting ones; never loosened to pass, spec §9.5): level (dB) 0.5, envelope (dB) 1.5, f0 (cents) 3, 1/3 oct (dB) 1.5, balance (dB) 0.5, release (ratio) 0.1.
Each metric cell is the Engine's worst note against the Reference; **bold** is over the tolerance, and any bold cell fails the preset. *Self-var.* lists the metrics whose self-variation (the Reference against itself started 37 ms later) is above half the tolerance: they put the preset on the listening list too, and under the tolerance they make it listen rather than pass; they never turn a fail into a listen (spec §9.5). *Window* is the worst ratio to tolerance between the Engine's two host window sizes.

| Preset | Status | level (dB) | envelope (dB) | f0 (cents) | 1/3 oct (dB) | balance (dB) | release (ratio) | Self-var. | Window |
|---|---|---|---|---|---|---|---|---|---|
| SYNTHS/GENERATIVE/FX/GEN Dub Impact Crack.XML | not judged here | - | - | - | - | - | - | ? | - |
| SYNTHS/GENERATIVE/FX/GEN Impact KickCrash Dub.XML | not judged here | - | - | - | - | - | - | ? | - |
| SYNTHS/GENERATIVE/FX/GEN Impact Wash.XML | fail | 0.08 | **2.03** | 0.254 | **5.77** | 0.193 | 0 | envelope, 1/3 | 3.75 |
| SYNTHS/GENERATIVE/FX/GEN Siren.XML | fail | 0.077 | 0.517 | **4.03** | 0.359 | 0.002 | 0.000219 | envelope, f0, 1/3 | 3.9 |
| SYNTHS/GENERATIVE/GEN Ambient Drone 1.XML | listen | 0.029 | 0.783 | 0.215 | 0.329 | 0.041 | 7.89e-06 | envelope, 1/3 | 1.57 |
| SYNTHS/GENERATIVE/GEN Ambient Drone 2.XML | pass | 0.016 | 0.405 | 0.00629 | 0.173 | 0.009 | 0.000239 | - | 1.04 |
| SYNTHS/GENERATIVE/GEN Ambient Drone 3.XML | pass | 0.001 | 0.087 | 0.00199 | 0.122 | 0.001 | 2.29e-05 | - | 0.923 |
| SYNTHS/GENERATIVE/GEN House Stab.XML | pass | 0.001 | 0.245 | 0.0186 | 0.086 | 0.001 | 0.0144 | - | 0.423 |
| SYNTHS/GENERATIVE/GEN Melodica.XML | pass | 0.001 | 0.074 | 0.00529 | 0.053 | 0.001 | 0.00397 | - | 0.291 |

## Known failures (parity/songfx-known-failures.json: failures that stay failed; the gate fails only if one gets worse)

- **SYNTHS/GENERATIVE/FX/GEN Impact Wash.XML**: envelope (dB) 2.03, 1/3 oct (dB) 5.77; self-varies: envelope (dB), 1/3 oct (dB)
- **SYNTHS/GENERATIVE/FX/GEN Siren.XML**: f0 (cents) 4.03; self-varies: envelope (dB), f0 (cents), 1/3 oct (dB)

## Not passed, worst first

- **SYNTHS/GENERATIVE/FX/GEN Impact Wash.XML** (fail): envelope_db 2.03 > 1.5 (fail; self-variation 2.07 > 0.75: listen too); spectrum_db 5.77 > 1.5 (fail; self-variation 4.85 > 0.75: listen too)
- **SYNTHS/GENERATIVE/FX/GEN Siren.XML** (fail): f0_cents 4.03 > 3 (fail; self-variation 44.1 > 1.5: listen too); self-variation envelope_db 4.94 > 0.75; self-variation spectrum_db 3.86 > 0.75
- **SYNTHS/GENERATIVE/GEN Ambient Drone 1.XML** (listen): self-variation envelope_db 3.03 > 0.75; self-variation spectrum_db 1.81 > 0.75

## Render window

The Engine at its two host window sizes (spec §9.1) differs beyond a tolerance on these presets, on metrics that don't vary by themselves: for them window size matters. The verdict above is the default window's, the one compared with the Reference.

- **SYNTHS/GENERATIVE/GEN Ambient Drone 2.XML**: envelope (dB) 1.56

## Not judged in this tier

- **SYNTHS/GENERATIVE/FX/GEN Dub Impact Crack.XML**: names 1 sample(s) its card folder lacks (SAMPLES/DRUMS/Rim/808 Rim.wav): the Engine would play without them, and the Reference would take them from delugemu's card image
- **SYNTHS/GENERATIVE/FX/GEN Impact KickCrash Dub.XML**: names 2 sample(s) its card folder lacks (SAMPLES/DRUMS/Kick/808 Kick.wav, SAMPLES/DRUMS/Crash/808 Cymbal.wav): the Engine would play without them, and the Reference would take them from delugemu's card image

## Notes and questions for the user

- Song FX (E18): pack/ synths with a reverb or delay send (reverbAmount or delayFeedback at least 14 on the Deluge's 0-50 scale), each under the blank song's defaults on both sides (spec §1), with the preset script of spec §9.1 and a 4 s tail after the last note-off instead of 1.5 s. The last note's segment runs to the end of the capture, so its level, envelope and release take in the reverb and delay tail. Same tolerances as the preset tier, never loosened (spec §9.5).
- A Reference repeats to the byte for the same job: the same card clone (it holds every file of the job's presets, so a preset rendered in another job boots from another card) and the same script; each preset has a boot of its own. Twelve renders of one preset in one job, four alone and eight with four delugemu instances running, gave the same WAV (script v9). The same preset in another job can start on another sample (243118 against 243103 in E7's check), so a free-running LFO meets the notes elsewhere. Each test-port request is in the firmware's receive ring before the emulator runs on, each reply is read in the link step it went out in, and every exchange's steps are counted: a Reference where one took more than it should is refused and rendered again. Since script v10 the session holds the test port's sample clock (seam S8): the play lines run at the start of a render window, each wait lasts exactly its ms * 44.1 samples on both sides, and the "report sample" line after the lead-in stamps the sample the first note starts on, so the start sample (the stamp less the lead-in) is exact. A Reference with a clocked line late, or play lines still going in at the stamp, is refused. Numbers stored before v10 aren't comparable with these.
- Sample clock stamps (the sample each side's first note starts on), Engine at its default window less the Reference: 1 of 7 presets exact; range 0 to 8 samples, median 2. The Engine starts its lead-in on the first render window boundary at or after the Reference's start sample.
- Render window: 1 of 7 presets differ between the Engine's two host window sizes beyond a tolerance on a metric that doesn't vary by itself. The largest on a preset that varies by itself on no metric: GEN Ambient Drone 2, envelope (dB) 1.56. The second size is `--ticks-per-read 330` (about 59 samples a window against 8.5). Is that render sound, or does running the virtual clock that much faster per timer read change more than the window size? The verdicts use the default window only.

## Under the fixture FX song (SONGS/FX SONG.XML)

<!-- songfx-fx: written by python3 -m tools.parity songfx -->

Written 2026-12-04 by `python3 -m tools.parity`. Firmware: `775637cafdebbbea68a042b4aff3d2824a5390ba`.

Status: 1 pass, 4 fail, 2 listen, 0 not run, 2 not judged here.

Tolerances (spec §9.1's starting ones; never loosened to pass, spec §9.5): level (dB) 0.5, envelope (dB) 1.5, f0 (cents) 3, 1/3 oct (dB) 1.5, balance (dB) 0.5, release (ratio) 0.1.
Each metric cell is the Engine's worst note against the Reference; **bold** is over the tolerance, and any bold cell fails the preset. *Self-var.* lists the metrics whose self-variation (the Reference against itself started 37 ms later) is above half the tolerance: they put the preset on the listening list too, and under the tolerance they make it listen rather than pass; they never turn a fail into a listen (spec §9.5). *Window* is the worst ratio to tolerance between the Engine's two host window sizes.

| Preset | Status | level (dB) | envelope (dB) | f0 (cents) | 1/3 oct (dB) | balance (dB) | release (ratio) | Self-var. | Window |
|---|---|---|---|---|---|---|---|---|---|
| SYNTHS/GENERATIVE/FX/GEN Dub Impact Crack.XML | not judged here | - | - | - | - | - | - | ? | - |
| SYNTHS/GENERATIVE/FX/GEN Impact KickCrash Dub.XML | not judged here | - | - | - | - | - | - | ? | - |
| SYNTHS/GENERATIVE/FX/GEN Impact Wash.XML | fail | 0.068 | **2.06** | **inf** | **5.65** | 0.337 | 0 | envelope, f0, 1/3 | 6.9 |
| SYNTHS/GENERATIVE/FX/GEN Siren.XML | fail | 0.035 | 0.601 | **inf** | 1.03 | 0.02 | 0.000112 | envelope, f0, 1/3 | inf |
| SYNTHS/GENERATIVE/GEN Ambient Drone 1.XML | fail | 0.055 | 0.702 | 0.0373 | **2.67** | 0.027 | 0 | envelope, f0, 1/3 | 10.7 |
| SYNTHS/GENERATIVE/GEN Ambient Drone 2.XML | listen | 0.073 | 0.368 | 0.0532 | 0.511 | 0.02 | 0.00338 | 1/3 | 10.2 |
| SYNTHS/GENERATIVE/GEN Ambient Drone 3.XML | fail | 0.087 | 0.462 | 0.0146 | **4.13** | 0.026 | 0 | - | 10.5 |
| SYNTHS/GENERATIVE/GEN House Stab.XML | listen | 0.122 | 0.51 | 0.0116 | 0.514 | 0.006 | 0.0381 | release | 3.71 |
| SYNTHS/GENERATIVE/GEN Melodica.XML | pass | 0.102 | 0.382 | 0.0053 | 0.246 | 0.023 | 0.000271 | - | 2.58 |

### Known failures (parity/songfx-fx-known-failures.json: failures that stay failed; the gate fails only if one gets worse)

- **SYNTHS/GENERATIVE/FX/GEN Impact Wash.XML**: envelope (dB) 2.06, f0 (cents) inf, 1/3 oct (dB) 5.65; self-varies: envelope (dB), f0 (cents), 1/3 oct (dB)
- **SYNTHS/GENERATIVE/FX/GEN Siren.XML**: f0 (cents) inf; self-varies: envelope (dB), f0 (cents), 1/3 oct (dB)
- **SYNTHS/GENERATIVE/GEN Ambient Drone 1.XML**: 1/3 oct (dB) 2.67; self-varies: envelope (dB), f0 (cents), 1/3 oct (dB)
- **SYNTHS/GENERATIVE/GEN Ambient Drone 3.XML**: 1/3 oct (dB) 4.13

### Not passed, worst first

- **SYNTHS/GENERATIVE/FX/GEN Impact Wash.XML** (fail): envelope_db 2.06 > 1.5 (fail; self-variation 2.21 > 0.75: listen too); f0_cents inf > 3 (fail; self-variation inf > 1.5: listen too); spectrum_db 5.65 > 1.5 (fail; self-variation 5.24 > 0.75: listen too); render window: level_db 0.558 > 0.5
- **SYNTHS/GENERATIVE/FX/GEN Siren.XML** (fail): f0_cents inf > 3 (fail; self-variation 32.6 > 1.5: listen too); self-variation envelope_db 3.78 > 0.75; self-variation spectrum_db 1.85 > 0.75
- **SYNTHS/GENERATIVE/GEN Ambient Drone 3.XML** (fail): spectrum_db 4.13 > 1.5; render window: envelope_db 2.32 > 1.5; render window: spectrum_db 15.7 > 1.5
- **SYNTHS/GENERATIVE/GEN Ambient Drone 1.XML** (fail): spectrum_db 2.67 > 1.5 (fail; self-variation 3.29 > 0.75: listen too); self-variation envelope_db 3.33 > 0.75; self-variation f0_cents 10.3 > 1.5
- **SYNTHS/GENERATIVE/GEN House Stab.XML** (listen): self-variation release_ratio 0.0601 > 0.05; render window: level_db 0.765 > 0.5; render window: envelope_db 5.57 > 1.5; render window: spectrum_db 2.11 > 1.5
- **SYNTHS/GENERATIVE/GEN Ambient Drone 2.XML** (listen): self-variation spectrum_db 1.49 > 0.75; render window: envelope_db 3.1 > 1.5

### Render window

The Engine at its two host window sizes (spec §9.1) differs beyond a tolerance on these presets, on metrics that don't vary by themselves: for them window size matters. The verdict above is the default window's, the one compared with the Reference.

- **SYNTHS/GENERATIVE/FX/GEN Impact Wash.XML**: level (dB) 0.558
- **SYNTHS/GENERATIVE/GEN Ambient Drone 2.XML**: envelope (dB) 3.1
- **SYNTHS/GENERATIVE/GEN Ambient Drone 3.XML**: envelope (dB) 2.32, 1/3 oct (dB) 15.7
- **SYNTHS/GENERATIVE/GEN House Stab.XML**: level (dB) 0.765, envelope (dB) 5.57, 1/3 oct (dB) 2.11
- **SYNTHS/GENERATIVE/GEN Melodica.XML**: envelope (dB) 3.87, 1/3 oct (dB) 3.63

### Not judged in this tier

- **SYNTHS/GENERATIVE/FX/GEN Dub Impact Crack.XML**: names 1 sample(s) its card folder lacks (SAMPLES/DRUMS/Rim/808 Rim.wav): the Engine would play without them, and the Reference would take them from delugemu's card image
- **SYNTHS/GENERATIVE/FX/GEN Impact KickCrash Dub.XML**: names 2 sample(s) its card folder lacks (SAMPLES/DRUMS/Kick/808 Kick.wav, SAMPLES/DRUMS/Crash/808 Cymbal.wav): the Engine would play without them, and the Reference would take them from delugemu's card image

### Notes and questions for the user

- Song FX under an FX song (E37, #132): the same pack/ synths with a send and 4 s tail, played under the CC0 fixture song tests/fixtures/fx-song/SONGS/FX SONG.XML (100 BPM at magnitude 1, digital reverb room 0.9, synced 8th-note analog song delay, LPF 12 dB and HPF moved, EQ, master compressor engaged). Engine: `render --script --fx-song`; Reference: delugemu `load song` then `load synth` (an empty clip in the fixture song lands delugemu in clip view so `load synth` swaps the preset in). Same tolerances as the preset tier, never loosened (spec §9.5).
- A Reference repeats to the byte for the same job: the same card clone (it holds every file of the job's presets, so a preset rendered in another job boots from another card) and the same script; each preset has a boot of its own. Twelve renders of one preset in one job, four alone and eight with four delugemu instances running, gave the same WAV (script v9). The same preset in another job can start on another sample (243118 against 243103 in E7's check), so a free-running LFO meets the notes elsewhere. Each test-port request is in the firmware's receive ring before the emulator runs on, each reply is read in the link step it went out in, and every exchange's steps are counted: a Reference where one took more than it should is refused and rendered again. Since script v10 the session holds the test port's sample clock (seam S8): the play lines run at the start of a render window, each wait lasts exactly its ms * 44.1 samples on both sides, and the "report sample" line after the lead-in stamps the sample the first note starts on, so the start sample (the stamp less the lead-in) is exact. A Reference with a clocked line late, or play lines still going in at the stamp, is refused. Numbers stored before v10 aren't comparable with these.
- Sample clock stamps (the sample each side's first note starts on), Engine at its default window less the Reference: 3 of 7 presets exact; range 0 to 6 samples, median 1. The Engine starts its lead-in on the first render window boundary at or after the Reference's start sample.
- 1/3 oct (dB): 4 of 7 presets vary by themselves by more than half the 1.5 tolerance, so it puts them on the listening list (and those over it stay failed). Is the tolerance, or the way it is measured (spec §9.1), what you want for these sounds?
- Render window: 5 of 7 presets differ between the Engine's two host window sizes beyond a tolerance on a metric that doesn't vary by itself. The largest on a preset that varies by itself on no metric: GEN Ambient Drone 3, 1/3 oct (dB) 15.7. The second size is `--ticks-per-read 330` (about 59 samples a window against 8.5). Is that render sound, or does running the virtual clock that much faster per timer read change more than the window size? The verdicts use the default window only.

<!-- /songfx-fx -->
