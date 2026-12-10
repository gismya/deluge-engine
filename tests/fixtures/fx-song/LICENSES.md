# FX song fixture: origin and licence

`SONGS/FX SONG.XML` was written by hand for this repo (E36, #131): no part of it comes from Synthstrom Audible's
factory card or any other song. It is released under [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/).

It is the FX song the tests play `pack/`'s presets under (spec §5, "The FX song"), and Song FX Parity (E37) reuses it.
Its Song FX are clearly not the blank song's:

| What | The file | The blank song |
|---|---|---|
| Tempo | 100 BPM, written at `inputTickMagnitude` 1 (`timePerTimerTick` 551 + 1/4) | 120 BPM, magnitude 2 |
| Reverb | model 2 (digital), room size 0.9, damping 0.3, HPF 0.1, LPF 0.8; song send `reverbAmount` 0x40000000 | model 1 (mutable), room size 0.6, damping 0.72, no send |
| Song delay | an 8th note (file sync level 6), not ping-pong, analog, amount (`feedback`) 0xC0000000 | 16th, ping-pong, digital, off |
| Filters | LPF 12 dB at 0x40000000, HPF at 0xA0000000 | LPF 24 dB fully open, HPF closed |
| EQ | bass 0x10000000, treble 0xF0000000 | flat |
| Master compressor | threshold 0x60000000 (engaged), ratio 0x40000000 | threshold 0 (off) |

Because the tick magnitude is 1 and the Engine's song runs at 2, the file's sync levels only land on the right note
length when they are converted through the song the Setup plays in and the tempo is set as BPM (see
`docs/implementation-notes/firmware-in-host.md`, E36). Its key (F, minor), swing, instrument and empty clip (no notes:
it makes no sound, and lets delugemu's `load song` land in clip view so `load synth` can swap the preset in) are there
to show that none of them is taken by the Engine.
