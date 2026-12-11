# CC0 Kit fixture: origin and licence

`KITS/E52 CC0 KIT.XML` was written by hand for this repo (E52, #173): no part of it comes from Synthstrom Audible's
factory card or any other Kit. It is released under [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/).

It plays `pack/`'s generated (CC0) drum samples (`SAMPLES/DRUMS/Clap/GEN Clap 1.wav`, `Ride/GEN Ride 1.wav`,
`Block/GEN Wood 1.wav`), so a card made with `tools/cc0_card.py --extra tests/fixtures/cc0-kit` holds everything it
names. Its drums, in file order: CLAP, RIDE, a MIDI drum (channel 10, note 56) and WOOD, so the drum after the MIDI
drum is `soundSources.3` and plays on note 39 (spec-v2 §13.1: i counts every drum). RIDE has a velocity -> volume
cable, so a drum's cable has a name to test.
