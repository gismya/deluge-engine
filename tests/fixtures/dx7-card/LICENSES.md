# DX7 test card: origin and licence

Every file here is written by `tools/dx7_card.py` from settings in that script, made for this repo (E20): no
third-party DX7 patch data and nothing from Synthstrom Audible's factory card. They are released under
[CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/). Re-run the script after changing a preset;
`python3 tools/dx7_card.py --check` reports a file that differs.

| File | What it is |
|---|---|
| `SYNTHS/DX7/DX7 Stack Bass.XML` | Algorithm 1: two carriers, a three-deep stack with feedback |
| `SYNTHS/DX7/DX7 Tine Keys.XML` | Algorithm 5: three two-operator pairs, a bright ratio-9 attack |
| `SYNTHS/DX7/DX7 Drawbar.XML` | Algorithm 32: six sine carriers (0.5, 1, 2, 3, 4 and 8), no feedback |
| `SYNTHS/DX7/DX7 Feedback Lead.XML` | Algorithm 7: full feedback on operator 6, a delayed sine LFO on pitch, a short pitch-envelope dip |
| `SYNTHS/DX7/DX7 Vintage Bell.XML` | Algorithm 4 with feedback on the vintage engine (EngineMkI, the only one that runs algorithm 4's feedback loop), inharmonic ratios, long decays |
| `SYNTHS/DX7/DX7 Fixed Pluck.XML` | Algorithm 2 on the modern engine, set explicitly: a fixed-frequency modulator, keyboard rate and level scaling, free-running operator phases (no key sync) |
