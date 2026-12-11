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

`SYNTHS/ROLLED/<TEMPLATE> 1.XML` (E50) are the Starting-sound templates' rolls at Roll number 1, one per template,
written by `deluge-engine roll`, then opened in the Engine's Editor, given retrigger phase 0 on both oscillators
and saved by the Engine's writer (`python3 -m tools.parity roll-fixtures`). The templates are this repo's own CC0 files
(`templates/LICENSES.md`, written by hand, never derived from factory content); Blank's base is the firmware's own new
synth. The rolls are released under [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/). They are in the
smoke tier with the edited synth (`store --saved`) and in the re-save gate. Rewrite them only with `roll-fixtures`,
then store their References again.

`KITS/SAVED/CC0 EVERY DRUM EDITED.XML` and `KITS/SAVED/CC0 SHAPED EDITED.XML` (E57, spec-v2 §13.8) are Kits that
`tools/parity/kits.py` writes from scratch for this repo (never from a factory Kit), opened in the Engine's Editor,
edited by its Kit session (`kits.SESSION`: the first drum's low-pass, decay, a velocity cable and name, and Kit FX) and
saved by the Engine's writer (`python3 -m tools.parity kit-fixtures`). They play only `pack/`'s generated drum samples
(CC0 1.0, "Generated files" in `pack/LICENSES.md`), which this card doesn't hold: the smoke tier takes them from
`pack/`, and a card for the Engine is made with `tools/cc0_card.py --extra tests/fixtures/saved-card`. They are released
under [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/). They are in the smoke tier's Kit tier
(`store --saved`) and in the re-save gate. Rewrite them only with `kit-fixtures`, then store their References again.
