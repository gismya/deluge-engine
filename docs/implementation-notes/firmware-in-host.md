# The firmware in the host: presets, Setups, Kits, the FX song, DX7

Part of the [implementation notes](../implementation-notes.md): how `engine/core/` drives the firmware (boot, preset
loads, Setup mode, the FX song) and firmware behaviour that surprises a host. Pieces are in [pieces.md](pieces.md),
the sound editor in [editor.md](editor.md).

## Boot and presets

- **A card's DIN MPE zones silence every preset, with no error.** Every Engine input goes through the DIN ring, so
  with zones on the DIN input no Setup binding or MIDI follow channel matched. `Engine::boot` turns the DIN zones off
  in memory right after `bootFirmware()` (not inside it: that is a hash-guarded copy of the firmware's init list).
  (G12)
- **Clear `old->editedByUser` before `Song::replaceInstrument()`,** or the old instrument is hibernated instead of
  deleted. Also call `midiFollow.removeClip(clip)` and `actionLogger.deleteAllLogs()`, and sweep unreferenced
  `AudioFile`s after. (E4)
- **A sample's lookahead clusters load inside the render call that queued them,** so a test that wants
  `audioFileManager.loadingQueue` non-empty must step until a playing voice crosses into a new cluster
  (`--test-f7-cluster`). F7's `removeReasonFromCluster()` site still has no host test. (E5)
- **A free-running LFO's phase at a new Sound's first note follows the time since boot** (`stopSkippingRendering()`
  ticks LFO1 and LFO3 by every sample since boot). Renders that reach their first note at different times differ by up
  to 12 dB: compare renders started at the same sample (`render --start-sample N`). (E6, E11)
- **The firmware XML reader freezes with E365 on a long comment** (4000 characters before `<sound>`): pad test files
  with whitespace. (spike #143)

## Setup mode (`engine/core/setup.cpp`)

- **Dropping the blank song's clip crashes the clip view,** whose render reads the current clip. `enterSetupMode`
  switches the root UI to `sessionView`; the sound editor then needs the clip view swapped back in (see
  [editor.md](editor.md)). (E11)
- **A missing sample doesn't fail the load** (`Source::loadAllSamples` ignores `loadFile()`'s result), so `setup.cpp`
  reports every holder with a `filePath` and no `audioFile`. (E11)
- **Free a released preset once every Sound has `skippingRendering` set, not after a fixed 2 s** (spec §5's figure):
  `GEN Sine Sub`'s 1.5 s release took 2.8 s to reach silence. (E11)
- **Commands at a time in an offline render need a frame sink:** frames played while a command runs outside `render()`
  are dropped otherwise. (E11)

## Kits

- **A Kit row's `<loopMode>1</loopMode>` is ONCE:** it ignores the note-off (0 CUT, 1 ONCE, 2 LOOP, 3 STRETCH). A test
  that wants a drum to end at its note-off needs CUT. (E13)
- **Kit notes start at 36** (row `note - 36`); notes outside the rows play nothing. (E13)
- **A zone in milliseconds is ignored in a file from 2.1 on:** `SampleHolderForVoice` converts `startMilliseconds`
  and `endMilliseconds` only when the file's firmware version is older, so a hand-written Kit with
  `<firmwareVersion>c1.3.0</firmwareVersion>` needs `startSamplePos`/`endSamplePos`. (E57)
- **The firmware plays a sample half a frame in,** so a render matches `(s[i] + s[i+1]) / 2` of the file, not its
  frames (correlation 0.99999 against 0.40). (E13)

## The FX song (`engine/core/fx_song.cpp`, spec §5.1)

- **The live reverb is the AudioEngine's, not the Song's,** and `Reverb::setModel()` emplaces a fresh reverb (cutting
  the tail) even for the same model. `fx_song.cpp` pushes the params itself and calls `setModel` only when the model
  changes. (E36)
- **Read into a scratch song, then copy settings over without yielding.** Reading yields on card reads, and reading
  into the live song let the audio routine play half-read FX, cutting every tail. Copy settings only:
  `ModControllableAudio::cloneFrom` would copy the `Delay`'s buffers and learned MIDI knobs. (E36)
- **A song file's sync levels and tempo count from its own `inputTickMagnitude`** (the fixture's is 1, the Engine's
  2). Convert sync levels through the live song and set the tempo as BPM; taking the file's magnitude would rescale
  every clip the Setup's presets are linked to. (E36)
- **`reverb` and `songCompressor` are copied branches of `Song::readFromFile`** with no text-hash guard yet, so a pin
  move that changes the firmware's reader there fails no check: compare them by hand. (E36)
- **`midiKnobs` must not be read** (a song's learned CCs would let any input move the Setup's Song FX), but
  **`modFXCurrentParam` must:** it looks like UI state, yet the mod FX plays dry while the param it names is at its
  minimum. (E36)
- **Params are read without their automation** (`readAutomationUpToPos` 0): the Setup's song never plays its
  timeline. (E36)
- **`tryReadingFirmwareTagFromFile` closes the file on a too-new song,** and reading on reports success. Any community
  version compares above every official one, so a test song needs `c99.0.0`. (E36)
- **A song without `timePerTimerTick` keeps the blank tempo** (`readFromFile` would give 27,562 BPM). (E36)
- **Freeing the scratch song runs the audio routine,** so notes after an FX song start at another sample-timer value
  and a free LFO or detuned unison shapes them differently. (E36)
- **The fixture** (`tests/fixtures/fx-song/`): a delay amount of 0x10000000 self-oscillated to 0 dBFS (it uses
  0xC0000000), and its one empty `<instrumentClip>` lets delugemu's `load song` land in clip view (see
  [parity.md](parity.md)). (E36, E37)

## The DX7 kernel (`engine/platform/host_fm_kernel.c`, `tools/dx7_card.py`)

- **The port follows the NEON assembly, not the firmware's C kernel,** where they differ: the gain ramp starts at
  `gain1` (the C kernel adds `dgain` first), and the negative half-cycle is ones' complement (`-gain - 1`). (E20)
- **For a count of 4 the assembly writes 12 samples;** the port writes only `count`. (E20)
- **Keep `#pragma clang fp contract(off)`:** one `fmaf` put a sample 1 LSB off; ARMv7's `vmla.f32` rounds the product
  first. (E20)
- **`tests/platform/test_fm_kernel.py` re-implements the assembly instruction by instruction:** change both if the
  kernel changes. (E20)
- **Operators with key sync off start at random phases** from `getNoise()`, whose state differs between delugemu and
  the Engine, so such presets fail Parity (`parity/dx7-known-failures.json`); `dx7randomdetune` draws from it too, key
  sync or not. (E20)
- **Auto engine mode is decided before the patch loads,** so an auto-mode preset of algorithm 4 or 6 with feedback
  plays on the modern engine; set `dx7enginemode="2"` to reach EngineMkI. (E20)
