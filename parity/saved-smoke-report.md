# Parity report: saved, edited pack/ synths (E46)

Written 2026-12-10 by `python3 -m tools.parity`. Firmware: `775637cafdebbbea68a042b4aff3d2824a5390ba`.

Status: 0 pass, 0 fail, 1 listen, 0 not run.

Tolerances (spec §9.1's starting ones; never loosened to pass, spec §9.5): level (dB) 0.5, envelope (dB) 1.5, f0 (cents) 3, 1/3 oct (dB) 1.5, balance (dB) 0.5, release (ratio) 0.1.
Each metric cell is the Engine's worst note against the Reference; **bold** is over the tolerance, and any bold cell fails the preset. *Self-var.* lists the metrics whose self-variation (the Reference against itself started 37 ms later) is above half the tolerance: they put the preset on the listening list too, and under the tolerance they make it listen rather than pass; they never turn a fail into a listen (spec §9.5). *Window* is the worst ratio to tolerance between the Engine's two host window sizes.

| Preset | Status | level (dB) | envelope (dB) | f0 (cents) | 1/3 oct (dB) | balance (dB) | release (ratio) | Self-var. | Window |
|---|---|---|---|---|---|---|---|---|---|
| SYNTHS/SAVED/GEN House Stab Edited.XML | listen | 0.006 | 0.981 | 0.00264 | 1.28 | 0.001 | 0 | envelope | 0.841 |

## Known failures (parity/saved-known-failures.json: failures that stay failed; the gate fails only if one gets worse)

- none

## Not passed, worst first

- **SYNTHS/SAVED/GEN House Stab Edited.XML** (listen): self-variation envelope_db 1.38 > 0.75

## Notes and questions for the user

- A Reference repeats to the byte for the same job: the same card clone (it holds every file of the job's presets, so a preset rendered in another job boots from another card) and the same script; each preset has a boot of its own. Twelve renders of one preset in one job, four alone and eight with four delugemu instances running, gave the same WAV (script v9). The same preset in another job can start on another sample (243118 against 243103 in E7's check), so a free-running LFO meets the notes elsewhere. Each test-port request is in the firmware's receive ring before the emulator runs on, each reply is read in the link step it went out in, and every exchange's steps are counted: a Reference where one took more than it should is refused and rendered again. Since script v10 the session holds the test port's sample clock (seam S8): the play lines run at the start of a render window, each wait lasts exactly its ms * 44.1 samples on both sides, and the "report sample" line after the lead-in stamps the sample the first note starts on, so the start sample (the stamp less the lead-in) is exact. A Reference with a clocked line late, or play lines still going in at the stamp, is refused. Numbers stored before v10 aren't comparable with these.
- The saved card (tests/fixtures/saved-card, E46, spec-v2 §12) holds a CC0 pack/ synth opened in the Engine's Editor, edited by the scripted session (tools/parity/saved.py SESSION) and saved by the Engine's writer: a saved file is a preset, so the §9.1 preset tier runs on it unchanged, against delugemu. Same tolerances as the preset tier, never loosened (spec §9.5).
- Sample clock stamps (the sample each side's first note starts on), Engine at its default window less the Reference: 0 of 1 presets exact; range 10 to 10 samples, median 10. The Engine starts its lead-in on the first render window boundary at or after the Reference's start sample.
