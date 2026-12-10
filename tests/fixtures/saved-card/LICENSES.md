# Saved card fixture: origin and licence

`SYNTHS/SAVED/GEN House Stab Edited.XML` was written by the Engine's own writer for this repo (E46, spec-v2 §12):
`python3 -m tools.parity saved-fixture` opens the firmware's `pack/SYNTHS/GENERATIVE/GEN House Stab.XML` (CC0 1.0,
listed under "Generated files" in `pack/LICENSES.md`) in the Editor, makes the scripted edit session's edits
(`tools/parity/saved.py` `SESSION`: retrigger phase 0 on both oscillators, the low-pass frequency and resonance, the
envelope's release and a velocity cable to the low-pass) and saves it. No part of it comes from Synthstrom Audible's
factory card. It is released under [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/).

It is the smoke Parity tier's saved, edited `pack/` synth: its Reference is stored in `parity/references/saved/`
(`python3 -m tools.parity store --saved`), and the re-save gate (`python3 -m tools.parity resave`) runs on it.
Rewrite it only with `saved-fixture`, then store its Reference again.
