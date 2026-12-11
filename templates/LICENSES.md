# Starting-sound templates: licence

Every file in this folder is dedicated to the public domain under
[CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/).

They were written by hand for deluge-engine (spec-v2 §2, §8.2). None is derived from a factory preset, a factory
sample or any other file on the Deluge's factory card.

| File | What it is |
|---|---|
| `bass.xml`, `bass.ranges.json` | Bass: a mono subtractive bass, its filter opened by envelope 2 |
| `lead.xml`, `lead.ranges.json` | Lead: a mono subtractive lead of two detuned oscillators |
| `pad.xml`, `pad.ranges.json` | Pad: a subtractive pad with a slow attack |
| `pluck.xml`, `pluck.ranges.json` | Pluck: a subtractive pluck with a zero sustain |
| `keys.xml`, `keys.ranges.json` | Keys: an FM electric piano (two carriers, a tine-like second modulator) |
| `bell.xml`, `bell.ranges.json` | Bell: a two-operator FM bell |
| `texture.xml`, `texture.ranges.json` | Texture/Drone: a slow subtractive drone with noise, unison and slow LFOs |
| `fx.xml`, `fx.ranges.json` | FX/Noise: a ring-mod sound with LFO-swept pitch and a crushed, filtered edge |
| `blank.ranges.json` | Blank: no base file; its base is the firmware's own new synth (`Sound::setupAsBlankSynth`), lightly randomised |
| `wavetable.xml`, `wavetable.ranges.json` | Wavetable: a subtractive Wavetable oscillator over a sine sub; its file is picked from the card's wavetables when it rolls |
| `dx7.xml`, `dx7.ranges.json` | DX7: a hand-written six-operator voice (algorithm 5, key sync on, the modern engine set) |
| `kit.xml`, `kit.ranges.json` | Kit: nine sample drums (kick, snare, hat, clap, tom, perc, cymbal, ride, crash) with no file; each picks a sample from the card's folders named like it when it rolls |

The base files were written in the firmware writer's layout with values chosen by hand in the Deluge's display
units; each ranges table's ranges were then narrowed by measuring rolls against the draft playability rules (spec-v2
§8.4). No value was looked up in, or compared with, any factory preset. The DX7 voice's operator values were chosen
for this repo (E56), as tools/dx7_card.py's were; no third-party DX7 patch data. The Wavetable and Kit templates hold
no sample: a roll picks the card's own files (spec-v2 §13.7).
