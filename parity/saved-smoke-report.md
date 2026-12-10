# Parity report: saved, edited pack/ synths (E46) and one roll per template (E50)

Written 2026-12-10 by `python3 -m tools.parity`. Firmware: `775637cafdebbbea68a042b4aff3d2824a5390ba`.

Status: 1 pass, 7 fail, 2 listen, 0 not run.

Tolerances (spec §9.1's starting ones; never loosened to pass, spec §9.5): level (dB) 0.5, envelope (dB) 1.5, f0 (cents) 3, 1/3 oct (dB) 1.5, balance (dB) 0.5, release (ratio) 0.1.
Each metric cell is the Engine's worst note against the Reference; **bold** is over the tolerance, and any bold cell fails the preset. *Self-var.* lists the metrics whose self-variation (the Reference against itself started 37 ms later) is above half the tolerance: they put the preset on the listening list too, and under the tolerance they make it listen rather than pass; they never turn a fail into a listen (spec §9.5). *Window* is the worst ratio to tolerance between the Engine's two host window sizes.

| Preset | Status | level (dB) | envelope (dB) | f0 (cents) | 1/3 oct (dB) | balance (dB) | release (ratio) | Self-var. | Window |
|---|---|---|---|---|---|---|---|---|---|
| SYNTHS/ROLLED/BASS 1.XML | fail | 0.006 | **1.95** | 0.00795 | 0.038 | 0 | 0.0531 | envelope | 1.3 |
| SYNTHS/ROLLED/BELL 1.XML | listen | 0.006 | 0.305 | 0.00304 | 0.653 | 0 | 0 | envelope, 1/3 | 0.213 |
| SYNTHS/ROLLED/BLANK 1.XML | fail | 0.004 | **1.89** | 0.000662 | 0.226 | 0 | 0.00498 | envelope | 1.93 |
| SYNTHS/ROLLED/FX 1.XML | fail | 0.129 | **3.73** | **inf** | **18.6** | **0.548** | 0 | envelope, f0, 1/3, balance | inf |
| SYNTHS/ROLLED/KEYS 1.XML | pass | 0.001 | 0.052 | 0.000662 | 0.002 | 0 | 0.000276 | - | 0.0633 |
| SYNTHS/ROLLED/LEAD 1.XML | fail | **2.53** | **11.3** | **5.32** | **10.4** | 0.066 | **1.46** | level, envelope, 1/3, release | 8.43 |
| SYNTHS/ROLLED/PAD 1.XML | fail | **0.599** | **10.5** | **3.05** | **2.55** | 0.09 | **0.347** | level, envelope, f0, 1/3, release | 7.68 |
| SYNTHS/ROLLED/PLUCK 1.XML | fail | **1.74** | **4** | 0.00662 | **14** | 0.025 | 0.067 | level, envelope, 1/3, release | 3.73 |
| SYNTHS/ROLLED/TEXTURE 1.XML | fail | 0.249 | **10.8** | **7.44** | **9.26** | **0.668** | **0.513** | envelope, f0, 1/3, balance, release | 8.17 |
| SYNTHS/SAVED/GEN House Stab Edited.XML | listen | 0.012 | 0.962 | 0.00132 | 0.624 | 0.001 | 0 | envelope | 0.647 |

## Known failures (parity/saved-known-failures.json: failures that stay failed; the gate fails only if one gets worse)

- **SYNTHS/ROLLED/BASS 1.XML**: envelope (dB) 1.95; self-varies: envelope (dB)
- **SYNTHS/ROLLED/BLANK 1.XML**: envelope (dB) 1.89; self-varies: envelope (dB)
- **SYNTHS/ROLLED/FX 1.XML**: balance (dB) 0.548, envelope (dB) 3.73, f0 (cents) inf, 1/3 oct (dB) 18.6; self-varies: envelope (dB), f0 (cents), 1/3 oct (dB), balance (dB)
- **SYNTHS/ROLLED/LEAD 1.XML**: envelope (dB) 11.2, f0 (cents) 5.32, level (dB) 2.52, release (ratio) 1.46, 1/3 oct (dB) 10.4; self-varies: level (dB), envelope (dB), 1/3 oct (dB), release (ratio)
- **SYNTHS/ROLLED/PAD 1.XML**: envelope (dB) 10.5, f0 (cents) 3.05, level (dB) 0.599, release (ratio) 0.347, 1/3 oct (dB) 2.55; self-varies: level (dB), envelope (dB), f0 (cents), 1/3 oct (dB), release (ratio)
- **SYNTHS/ROLLED/PLUCK 1.XML**: envelope (dB) 4, level (dB) 1.74, 1/3 oct (dB) 14; self-varies: level (dB), envelope (dB), 1/3 oct (dB), release (ratio)
- **SYNTHS/ROLLED/TEXTURE 1.XML**: balance (dB) 0.668, envelope (dB) 10.8, f0 (cents) 7.44, release (ratio) 0.513, 1/3 oct (dB) 9.26; self-varies: envelope (dB), f0 (cents), 1/3 oct (dB), balance (dB), release (ratio)

## Not passed, worst first

- **SYNTHS/ROLLED/FX 1.XML** (fail): envelope_db 3.73 > 1.5 (fail; self-variation 4.61 > 0.75: listen too); f0_cents inf > 3 (fail; self-variation inf > 1.5: listen too); spectrum_db 18.6 > 1.5 (fail; self-variation 22.5 > 0.75: listen too); balance_db 0.548 > 0.5 (fail; self-variation 0.312 > 0.25: listen too)
- **SYNTHS/ROLLED/LEAD 1.XML** (fail): level_db 2.53 > 0.5 (fail; self-variation 4.42 > 0.25: listen too); envelope_db 11.3 > 1.5 (fail; self-variation 13.8 > 0.75: listen too); f0_cents 5.32 > 3; spectrum_db 10.4 > 1.5 (fail; self-variation 10.6 > 0.75: listen too); release_ratio 1.46 > 0.1 (fail; self-variation 0.173 > 0.05: listen too); render window: f0_cents 5.88 > 3
- **SYNTHS/ROLLED/PLUCK 1.XML** (fail): level_db 1.74 > 0.5 (fail; self-variation 2.31 > 0.25: listen too); envelope_db 4 > 1.5 (fail; self-variation 4.86 > 0.75: listen too); spectrum_db 14 > 1.5 (fail; self-variation 13.3 > 0.75: listen too); self-variation release_ratio 0.119 > 0.05
- **SYNTHS/ROLLED/TEXTURE 1.XML** (fail): envelope_db 10.8 > 1.5 (fail; self-variation 12.4 > 0.75: listen too); f0_cents 7.44 > 3 (fail; self-variation 5.84 > 1.5: listen too); spectrum_db 9.26 > 1.5 (fail; self-variation 9.33 > 0.75: listen too); balance_db 0.668 > 0.5 (fail; self-variation 1.57 > 0.25: listen too); release_ratio 0.513 > 0.1 (fail; self-variation 1.02 > 0.05: listen too)
- **SYNTHS/ROLLED/PAD 1.XML** (fail): level_db 0.599 > 0.5 (fail; self-variation 0.87 > 0.25: listen too); envelope_db 10.5 > 1.5 (fail; self-variation 13.2 > 0.75: listen too); f0_cents 3.05 > 3 (fail; self-variation 3.31 > 1.5: listen too); spectrum_db 2.55 > 1.5 (fail; self-variation 3.59 > 0.75: listen too); release_ratio 0.347 > 0.1 (fail; self-variation 0.447 > 0.05: listen too)
- **SYNTHS/ROLLED/BASS 1.XML** (fail): envelope_db 1.95 > 1.5 (fail; self-variation 2.68 > 0.75: listen too)
- **SYNTHS/ROLLED/BLANK 1.XML** (fail): envelope_db 1.89 > 1.5 (fail; self-variation 2.05 > 0.75: listen too); render window: release_ratio 0.102 > 0.1
- **SYNTHS/SAVED/GEN House Stab Edited.XML** (listen): self-variation envelope_db 1.38 > 0.75
- **SYNTHS/ROLLED/BELL 1.XML** (listen): self-variation envelope_db 0.89 > 0.75; self-variation spectrum_db 0.828 > 0.75

## Render window

The Engine at its two host window sizes (spec §9.1) differs beyond a tolerance on these presets, on metrics that don't vary by themselves: for them window size matters. The verdict above is the default window's, the one compared with the Reference.

- **SYNTHS/ROLLED/BLANK 1.XML**: release (ratio) 0.102
- **SYNTHS/ROLLED/LEAD 1.XML**: f0 (cents) 5.88

## Notes and questions for the user

- A Reference repeats to the byte for the same job: the same card clone (it holds every file of the job's presets, so a preset rendered in another job boots from another card) and the same script; each preset has a boot of its own. Twelve renders of one preset in one job, four alone and eight with four delugemu instances running, gave the same WAV (script v9). The same preset in another job can start on another sample (243118 against 243103 in E7's check), so a free-running LFO meets the notes elsewhere. Each test-port request is in the firmware's receive ring before the emulator runs on, each reply is read in the link step it went out in, and every exchange's steps are counted: a Reference where one took more than it should is refused and rendered again. Since script v10 the session holds the test port's sample clock (seam S8): the play lines run at the start of a render window, each wait lasts exactly its ms * 44.1 samples on both sides, and the "report sample" line after the lead-in stamps the sample the first note starts on, so the start sample (the stamp less the lead-in) is exact. A Reference with a clocked line late, or play lines still going in at the stamp, is refused. Numbers stored before v10 aren't comparable with these.
- The saved card (tests/fixtures/saved-card, E46, spec-v2 §12) holds a CC0 pack/ synth opened in the Engine's Editor, edited by the scripted session (tools/parity/saved.py SESSION) and saved by the Engine's writer, and one roll of each Starting-sound template (E50: Roll number 1, written by `deluge-engine roll`; the templates are CC0, templates/LICENSES.md): a saved file is a preset, so the §9.1 preset tier runs on it unchanged, against delugemu. Same tolerances as the preset tier, never loosened (spec §9.5).
- Sample clock stamps (the sample each side's first note starts on), Engine at its default window less the Reference: 0 of 10 presets exact; range 1 to 9 samples, median 7. The Engine starts its lead-in on the first render window boundary at or after the Reference's start sample.
- envelope (dB): 9 of 10 presets vary by themselves by more than half the 1.5 tolerance, so it puts them on the listening list (and those over it stay failed). Is the tolerance, or the way it is measured (spec §9.1), what you want for these sounds?
- 1/3 oct (dB): 6 of 10 presets vary by themselves by more than half the 1.5 tolerance, so it puts them on the listening list (and those over it stay failed). Is the tolerance, or the way it is measured (spec §9.1), what you want for these sounds?
- Render window: 2 of 10 presets differ between the Engine's two host window sizes beyond a tolerance on a metric that doesn't vary by itself. The largest: LEAD 1, f0 (cents) 5.88. The second size is `--ticks-per-read 330` (about 59 samples a window against 8.5). Is that render sound, or does running the virtual clock that much faster per timer read change more than the window size? The verdicts use the default window only.
