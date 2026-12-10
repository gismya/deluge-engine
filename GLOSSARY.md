# Deluge Engine

The Deluge firmware's own code, running on a computer so it can play Deluge sounds from MIDI or render them to audio files. Generative-mode terms (Generator, Piece, Part, Sound pick, Palette, Driver) keep the meanings that gismya/deluge-generative's `GLOSSARY.md` gives them.

## Language

**Engine**:
This program: the firmware's code built for the computer, with the Deluge's hardware swapped for stand-ins. It is not the Generator, which is one part of the firmware the Engine runs.
_Avoid_: Host build, port, simulator, emulator, plugin

**Hardware stand-in**:
What the Engine puts where the firmware talks to the Deluge's chips: audio out, MIDI in, the SD card, timers, the display, pads and buttons.
_Avoid_: Driver, stub, mock, HAL

**Card folder**:
A folder on the computer laid out like a Deluge SD card (SYNTHS, KITS, SAMPLES, SONGS), which the Engine reads sounds from.
_Avoid_: SD folder, content folder, library

**Card image**:
A FAT32 disk image the Engine builds from a card folder and reads the way the Deluge reads its SD card.
_Avoid_: SD image, disk file

**Setup**:
A set of Synth and Kit presets, each bound to a MIDI channel, that the Engine plays at once from MIDI input.
_Avoid_: Rack, song, layout, patch, multi

**Binding**:
One entry of a Setup: a MIDI channel and the preset that plays on it.
_Avoid_: Slot, track, assignment, mapping

**Reference**:
A render of the same sounds and notes made by the real ARM firmware in delugemu, used to judge whether the Engine sounds the same.
_Avoid_: Golden, ground truth, original

**Parity**:
The Engine's output being within the agreed tolerances of the Reference, for a sound or for a Piece. It never means bit-exact.
_Avoid_: Equivalence, accuracy, fidelity

**Backend**:
What the GUI talks to through its protocol: the Engine, or later a real Deluge.
_Avoid_: Server, host, device

**Live Engine**:
The Engine process the GUI talks to. It plays in real time from MIDI and plays Renders back.
_Avoid_: Server, daemon, main Engine

**Render worker**:
An Engine process that makes one Render and then exits.
_Avoid_: Job, renderer, helper, child

**Render**:
An audio file the Engine makes of a Piece or of notes played to a Setup, kept so it can be played and compared. Not the firmware's Capture, which is a recording made in delugemu.
_Avoid_: Capture, take, bounce

**Audition**:
Playing a sound briefly, from the picker or the on-screen keyboard, before choosing it.
_Avoid_: Preview, test, try

**Song FX**:
The effects that belong to a song rather than to a sound: its reverb, delay, mod FX, EQ, filters, lo-fi, stutter, pan, master compressor and volume. Everything the song plays goes through them, so every Binding in a Setup shares one set. A Setup plays under the blank song's defaults, or under the Song FX of its FX song. Generative mode's Perform also plays under the blank song's defaults.
_Avoid_: Master FX, global FX, send FX

**FX song**:
The song file on the card that a Setup takes its Song FX and tempo from. Nothing else in the file plays: not its clips, its instruments, its swing or its key.
_Avoid_: Template song, base song, song preset

**Starting sound**:
A Synth or Kit preset made to be a place to begin designing a sound from, not a finished sound.
_Avoid_: Init patch, seed sound

**Setting**:
One value a Synth or Kit preset stores that the Deluge's sound menu edits, such as an oscillator's type or the low-pass cutoff. It is named by its place in the preset file, and its value is what the file stores.
_Avoid_: Param, parameter, control, knob

**Patch cable**:
A modulation route in a sound, from a source (an LFO, an envelope, velocity, …) to a destination, with an amount and a polarity. The destination is most often a Setting, sometimes a level or pitch the preset stores only as a cable's target, or another patch cable's amount. It is named by its source and its destination, and no two cables share a name.
_Avoid_: Mod route, modulation slot, connection

**Settings catalogue**:
The list of every Setting and patch cable destination, with its name, range, display and when the Deluge shows it, generated from the firmware's own source.
_Avoid_: Param list, menu dump, schema

**Editor sound**:
The one sound open in the app's editor. It plays from MIDI beside the Setup, on its own channel, and the Engine holds it while it is open. A Binding's preset opens in the editor as a copy.
_Avoid_: Working copy, current preset, patch

**Own file**:
A preset file the app saved for the user. Only own files are ever overwritten; any other file is saved under a new name.
_Avoid_: User preset, my preset

**Recovery copy**:
The Editor sound's preset file as the app last received it, kept so unsaved edits survive an Engine restart or quitting the app. It is not a save.
_Avoid_: Autosave, backup, draft

**Template**:
A built-in starting point for Starting sounds: a base sound, the Settings it keeps fixed, and the ranges each roll draws the rest from. The user never opens or edits one.
_Avoid_: Preset, archetype, init patch

**Roll**:
Making a Starting sound from a Template by drawing its Settings at random within the Template's ranges, or drawing one area of the Editor sound again (its oscillators, filter, envelopes, modulation or FX) and keeping the rest. Not the firmware's drum Roll, which is a kind of Fill, and an area is not a Piece's Section.
_Avoid_: Randomise, generate, shuffle, section

**Roll number**:
The number a Roll was drawn from. The same Template and Roll number give the same Starting sound in the same version of the app.
_Avoid_: Seed (a Piece has a Seed), ID
