# Parity report: saved, edited pack/ synths (E46) and one roll per template (E50)

Written 2026-12-10 by `python3 -m tools.parity`. Firmware: `775637cafdebbbea68a042b4aff3d2824a5390ba`.

Status: 4 pass, 1 fail, 5 listen, 0 not run.

Tolerances (spec §9.1's starting ones; never loosened to pass, spec §9.5): level (dB) 0.5, envelope (dB) 1.5, f0 (cents) 3, 1/3 oct (dB) 1.5, balance (dB) 0.5, release (ratio) 0.1.
Each metric cell is the Engine's worst note against the Reference; **bold** is over the tolerance, and any bold cell fails the preset. *Self-var.* lists the metrics whose self-variation (the Reference against itself started 37 ms later) is above half the tolerance: they put the preset on the listening list too, and under the tolerance they make it listen rather than pass; they never turn a fail into a listen (spec §9.5). *Window* is the worst ratio to tolerance between the Engine's two host window sizes.

| Preset | Status | level (dB) | envelope (dB) | f0 (cents) | 1/3 oct (dB) | balance (dB) | release (ratio) | Self-var. | Window |
|---|---|---|---|---|---|---|---|---|---|
| SYNTHS/ROLLED/BASS 1.XML | pass | 0.003 | 0.052 | 0.0053 | 0.038 | 0 | 0.000666 | - | 0.106 |
| SYNTHS/ROLLED/BELL 1.XML | listen | 0.004 | 0.32 | 0.00409 | 0.258 | 0 | 0 | envelope | 0.212 |
| SYNTHS/ROLLED/BLANK 1.XML | pass | 0.001 | 0.224 | 0.00132 | 0.018 | 0 | 0.00905 | - | 0.714 |
| SYNTHS/ROLLED/FX 1.XML | fail | 0.123 | **4.04** | **inf** | **16.3** | 0.115 | 0 | envelope, f0, 1/3, balance | inf |
| SYNTHS/ROLLED/KEYS 1.XML | pass | 0 | 0.033 | 0.000166 | 0.004 | 0 | 0.000179 | - | 0.052 |
| SYNTHS/ROLLED/LEAD 1.XML | listen | 0.006 | 0.12 | 0.00331 | 0.048 | 0 | 0.000811 | level, envelope, f0, 1/3, release | 0.829 |
| SYNTHS/ROLLED/PAD 1.XML | listen | 0.001 | 0.542 | 0.00595 | 0.076 | 0.001 | 9.42e-05 | envelope | 0.322 |
| SYNTHS/ROLLED/PLUCK 1.XML | listen | 0.001 | 0.101 | 0.00596 | 0.019 | 0 | 0.00214 | 1/3 | 0.147 |
| SYNTHS/ROLLED/TEXTURE 1.XML | pass | 0.003 | 0.42 | 0.00997 | 0.325 | 0.005 | 0.00286 | - | 0.536 |
| SYNTHS/SAVED/GEN House Stab Edited.XML | listen | 0.012 | 0.962 | 0.00132 | 0.624 | 0.001 | 0 | envelope | 0.647 |

## Known failures (parity/saved-known-failures.json: failures that stay failed; the gate fails only if one gets worse)

- **SYNTHS/ROLLED/FX 1.XML**: envelope (dB) 4.04, f0 (cents) inf, 1/3 oct (dB) 16.3; self-varies: envelope (dB), f0 (cents), 1/3 oct (dB), balance (dB)

## Not passed, worst first

- **SYNTHS/ROLLED/FX 1.XML** (fail): envelope_db 4.04 > 1.5 (fail; self-variation 4.77 > 0.75: listen too); f0_cents inf > 3 (fail; self-variation inf > 1.5: listen too); spectrum_db 16.3 > 1.5 (fail; self-variation 22.7 > 0.75: listen too); self-variation balance_db 0.349 > 0.25; render window: release_ratio 0.351 > 0.1
- **SYNTHS/SAVED/GEN House Stab Edited.XML** (listen): self-variation envelope_db 1.38 > 0.75
- **SYNTHS/ROLLED/PAD 1.XML** (listen): self-variation envelope_db 3.12 > 0.75
- **SYNTHS/ROLLED/BELL 1.XML** (listen): self-variation envelope_db 0.924 > 0.75
- **SYNTHS/ROLLED/LEAD 1.XML** (listen): self-variation level_db 1.07 > 0.25; self-variation envelope_db 8.26 > 0.75; self-variation f0_cents 6.9 > 1.5; self-variation spectrum_db 2.88 > 0.75; self-variation release_ratio 0.206 > 0.05
- **SYNTHS/ROLLED/PLUCK 1.XML** (listen): self-variation spectrum_db 0.946 > 0.75

## Render window

The Engine at its two host window sizes (spec §9.1) differs beyond a tolerance on these presets, on metrics that don't vary by themselves: for them window size matters. The verdict above is the default window's, the one compared with the Reference.

- **SYNTHS/ROLLED/FX 1.XML**: release (ratio) 0.351

## Notes and questions for the user

- A Reference repeats to the byte for the same job: the same card clone (it holds every file of the job's presets, so a preset rendered in another job boots from another card) and the same script; each preset has a boot of its own. Twelve renders of one preset in one job, four alone and eight with four delugemu instances running, gave the same WAV (script v9). The same preset in another job can start on another sample (243118 against 243103 in E7's check), so a free-running LFO meets the notes elsewhere. Each test-port request is in the firmware's receive ring before the emulator runs on, each reply is read in the link step it went out in, and every exchange's steps are counted: a Reference where one took more than it should is refused and rendered again. Since script v10 the session holds the test port's sample clock (seam S8): the play lines run at the start of a render window, each wait lasts exactly its ms * 44.1 samples on both sides, and the "report sample" line after the lead-in stamps the sample the first note starts on, so the start sample (the stamp less the lead-in) is exact. A Reference with a clocked line late, or play lines still going in at the stamp, is refused. Numbers stored before v10 aren't comparable with these.
- The saved card (tests/fixtures/saved-card, E46, spec-v2 §12) holds a CC0 pack/ synth opened in the Engine's Editor, edited by the scripted session (tools/parity/saved.py SESSION) and saved by the Engine's writer, and one roll of each Starting-sound template (E50: Roll number 1, written by `deluge-engine roll`, then saved with both oscillators' retrigPhase 0 so the Reference and the Engine start them alike; the templates are CC0, templates/LICENSES.md): a saved file is a preset, so the §9.1 preset tier runs on it unchanged, against delugemu. Same tolerances as the preset tier, never loosened (spec §9.5).
- Sample clock stamps (the sample each side's first note starts on), Engine at its default window less the Reference: 0 of 10 presets exact; range 1 to 11 samples, median 6. The Engine starts its lead-in on the first render window boundary at or after the Reference's start sample.
- Render window: 1 of 10 presets differ between the Engine's two host window sizes beyond a tolerance on a metric that doesn't vary by itself. The largest: FX 1, release (ratio) 0.351. The second size is `--ticks-per-read 330` (about 59 samples a window against 8.5). Is that render sound, or does running the virtual clock that much faster per timer read change more than the window size? The verdicts use the default window only.

## Stored alone

<!-- store --only: begin -->

Written 2026-12-11 by `python3 -m tools.parity`. Firmware: `b48f327017dfd1076546687d8cee1eed45b2fc64`.

Status: 1 pass, 1 fail, 0 listen, 0 not run.

Tolerances (spec §9.1's starting ones; never loosened to pass, spec §9.5): level (dB) 0.5, envelope (dB) 1.5, f0 (cents) 3, 1/3 oct (dB) 1.5, balance (dB) 0.5, release (ratio) 0.1.
Each metric cell is the Engine's worst note against the Reference; **bold** is over the tolerance, and any bold cell fails the preset. *Self-var.* lists the metrics whose self-variation (the Reference against itself started 37 ms later) is above half the tolerance: they put the preset on the listening list too, and under the tolerance they make it listen rather than pass; they never turn a fail into a listen (spec §9.5). *Window* is the worst ratio to tolerance between the Engine's two host window sizes.

| Preset | Status | level (dB) | envelope (dB) | f0 (cents) | 1/3 oct (dB) | balance (dB) | release (ratio) | Self-var. | Window |
|---|---|---|---|---|---|---|---|---|---|
| KITS/SAVED/CC0 EVERY DRUM EDITED.XML | pass | 0.003 | 0.058 | 0.159 | 0.068 | 0.001 | 0.000867 | - | 0.0873 |
| KITS/SAVED/CC0 SHAPED EDITED.XML | fail | 0.028 | 0.475 | 2.98 | **1.99** | 0.044 | 0.00123 | level, envelope, f0, 1/3 | 3.53 |

### Not passed, worst first

- **KITS/SAVED/CC0 SHAPED EDITED.XML** (fail): spectrum_db 1.99 > 1.5 (fail; self-variation 5.26 > 0.75: listen too); self-variation level_db 0.396 > 0.25; self-variation envelope_db 3.06 > 0.75; self-variation f0_cents 31.7 > 1.5

### Notes and questions for the user

- A Reference repeats to the byte for the same job: the same card clone (it holds every file of the job's presets, so a preset rendered in another job boots from another card) and the same script; each preset has a boot of its own. Twelve renders of one preset in one job, four alone and eight with four delugemu instances running, gave the same WAV (script v9). The same preset in another job can start on another sample (243118 against 243103 in E7's check), so a free-running LFO meets the notes elsewhere. Each test-port request is in the firmware's receive ring before the emulator runs on, each reply is read in the link step it went out in, and every exchange's steps are counted: a Reference where one took more than it should is refused and rendered again. Since script v10 the session holds the test port's sample clock (seam S8): the play lines run at the start of a render window, each wait lasts exactly its ms * 44.1 samples on both sides, and the "report sample" line after the lead-in stamps the sample the first note starts on, so the start sample (the stamp less the lead-in) is exact. A Reference with a clocked line late, or play lines still going in at the stamp, is refused. Numbers stored before v10 aren't comparable with these.
- Sample clock stamps (the sample each side's first note starts on), Engine at its default window less the Reference: 0 of 2 presets exact; range 5 to 10 samples, median 10. The Engine starts its lead-in on the first render window boundary at or after the Reference's start sample.

<!-- store --only: end -->
