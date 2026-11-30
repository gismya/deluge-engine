# Parity report: DX7 test card

Written 2026-11-30 by `python3 -m tools.parity`. Firmware: `775637cafdebbbea68a042b4aff3d2824a5390ba`.

Status: 5 pass, 1 fail, 0 listen, 0 not run.

Tolerances (spec §9.1's starting ones; never loosened to pass, spec §9.5): level (dB) 0.5, envelope (dB) 1.5, f0 (cents) 3, 1/3 oct (dB) 1.5, balance (dB) 0.5, release (ratio) 0.1.
Each metric cell is the Engine's worst note against the Reference; **bold** is over the tolerance, and any bold cell fails the preset. *Self-var.* lists the metrics whose self-variation (the Reference against itself started 37 ms later) is above half the tolerance: they put the preset on the listening list too, and under the tolerance they make it listen rather than pass; they never turn a fail into a listen (spec §9.5). *Window* is the worst ratio to tolerance between the Engine's two host window sizes.

| Preset | Status | level (dB) | envelope (dB) | f0 (cents) | 1/3 oct (dB) | balance (dB) | release (ratio) | Self-var. | Window |
|---|---|---|---|---|---|---|---|---|---|
| SYNTHS/DX7/DX7 Drawbar.XML | pass | 0.001 | 0.311 | 0 | 0 | 0 | 0.0127 | - | 1.41 |
| SYNTHS/DX7/DX7 Feedback Lead.XML | pass | 0.001 | 0.15 | 0.00265 | 0.014 | 0 | 0.00671 | - | 0.449 |
| SYNTHS/DX7/DX7 Fixed Pluck.XML | fail | **1.7** | **4.26** | 0.00265 | 1.21 | 0 | - | level, envelope | 3.8 |
| SYNTHS/DX7/DX7 Stack Bass.XML | pass | 0.005 | 0.224 | 0.00132 | 0.044 | 0 | 0.0113 | - | 0.619 |
| SYNTHS/DX7/DX7 Tine Keys.XML | pass | 0.004 | 0.109 | 0.00132 | 0.008 | 0 | 0.000995 | - | 0.831 |
| SYNTHS/DX7/DX7 Vintage Bell.XML | pass | 0.002 | 0.065 | 0.00132 | 0.011 | 0 | 8.44e-05 | - | 0.991 |

## Known failures (parity/dx7-known-failures.json: failures that stay failed; the gate fails only if one gets worse)

- **SYNTHS/DX7/DX7 Fixed Pluck.XML**: envelope (dB) 4.26, level (dB) 1.7; self-varies: level (dB), envelope (dB)

## Not passed, worst first

- **SYNTHS/DX7/DX7 Fixed Pluck.XML** (fail): level_db 1.7 > 0.5 (fail; self-variation 0.5 > 0.25: listen too); envelope_db 4.26 > 1.5 (fail; self-variation 0.87 > 0.75: listen too); render window: spectrum_db 2.02 > 1.5

## Render window

The Engine at its two host window sizes (spec §9.1) differs beyond a tolerance on these presets, on metrics that don't vary by themselves: for them window size matters. The verdict above is the default window's, the one compared with the Reference.

- **SYNTHS/DX7/DX7 Drawbar.XML**: envelope (dB) 2.11
- **SYNTHS/DX7/DX7 Fixed Pluck.XML**: 1/3 oct (dB) 2.02

## Notes and questions for the user

- A Reference repeats to the byte for the same job: the same card clone (it holds every file of the job's presets, so a preset rendered in another job boots from another card) and the same script; each preset has a boot of its own. Twelve renders of one preset in one job, four alone and eight with four delugemu instances running, gave the same WAV (script v9). The same preset in another job can start on another sample (243118 against 243103 in E7's check), so a free-running LFO meets the notes elsewhere. Each test-port request is in the firmware's receive ring before the emulator runs on, each reply is read in the link step it went out in, and every exchange's steps are counted: a Reference where one took more than it should is refused and rendered again. Since script v10 the session holds the test port's sample clock (seam S8): the play lines run at the start of a render window, each wait lasts exactly its ms * 44.1 samples on both sides, and the "report sample" line after the lead-in stamps the sample the first note starts on, so the start sample (the stamp less the lead-in) is exact. A Reference with a clocked line late, or play lines still going in at the stamp, is refused. Numbers stored before v10 aren't comparable with these.
- DX7 Fixed Pluck is the card's one preset with oscillator key sync off: at each note the firmware starts every operator's phase from getNoise() (DxVoice::oscUnSync), so where the modulators sit against the carrier depends on the random generator's state, which differs between delugemu and the Engine. The same preset with key sync on (otherwise identical) passed (E20, local run). getNoise() also sets every operator's per-voice detune at each DX7 note, key sync or not (DxVoice::init, dx7note.cpp:258); it moves the pitch only with the preset's dx7randomdetune above 0, which no preset on the DX7 test card sets. It stays failed at its tolerance and on the listening list (spec §9.5); its blind pairs are in ~/.cache/deluge-engine/listening/dx7/.
- Sample clock stamps (the sample each side's first note starts on), Engine at its default window less the Reference: 1 of 6 presets exact; range 0 to 12 samples, median 10. The Engine starts its lead-in on the first render window boundary at or after the Reference's start sample.
- Render window: 2 of 6 presets differ between the Engine's two host window sizes beyond a tolerance on a metric that doesn't vary by itself. The largest on a preset that varies by itself on no metric: DX7 Drawbar, envelope (dB) 2.11. The second size is `--ticks-per-read 330` (about 59 samples a window against 8.5). Is that render sound, or does running the virtual clock that much faster per timer read change more than the window size? The verdicts use the default window only.
