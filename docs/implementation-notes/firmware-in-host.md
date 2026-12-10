# The firmware in the host: presets, Setups, Kits, the FX song, DX7

Part of the [implementation notes](../implementation-notes.md): how `engine/core/` drives the firmware (boot, preset
loads, Setup mode, the FX song) and firmware behaviour that surprises a host. Pieces are in [pieces.md](pieces.md),
the sound editor in [editor.md](editor.md).

## Boot and presets

- **A card's DIN MPE zones silence every preset.** A `SETTINGS/MIDIDevices.XML` with MPE zones on the DIN input (the
  user's card: a lower zone of 1 member and an upper zone of 13, so every channel is a master or member) turned the
  Engine's channels into zones (`MIDIPort::channelToZone`). The Engine feeds every input through the DIN ring
  (CoreMIDI, the GUI's `Note`, the audition's notes, the test port's notes, which single-preset mode folds onto channel
  16 for MIDI follow), so no Setup binding (`midiInput.channelOrZone` = the plain channel) and no MIDI follow channel
  matched: presets loaded and played nothing, with no error. `Engine::boot` turns the DIN input's zones off right after
  `bootFirmware()` (`plainDinChannels`, in memory; nothing writes the file back). It isn't in `bootFirmware` itself,
  which is a hash-guarded copy of the firmware's init list. An MCM from a controller can't turn a zone on again
  (`MIDICable::dataEntryMessageReceived` only resizes a zone that is already on). Tests: `test_engine`'s
  `test_card_din_mpe_zones_dont_silence_a_single_preset` and `test_live`'s
  `test_card_mpe_zones_on_din_dont_take_setup_channels`, on a copy of `pack/` from `make_din_mpe_card`. (G12)
- **Preset swapping must clear `old->editedByUser` before `Song::replaceInstrument()`.**
  `Song::deleteOrAddToHibernationListOutput()` (`song.cpp:3585`) hibernates an `Instrument` with `editedByUser` set
  instead of deleting it. Clear the flag, call `midiFollow.removeClip(clip)` and `actionLogger.deleteAllLogs()`, and
  sweep unreferenced `AudioFile`s (`numReasonsToBeLoaded == 0`) after `replaceInstrument()`. (E4)
- **The test port's replies come through a host cable.** A `HostTestCable` (a `MIDICable` subclass) on
  `Debug::midiDebugCable`, passed to `TestPort::injectReceived()`, captures the status replies (`02 50 <seq>
  <status>`) and `TestPort::event()` lines (`03 40 01 <ascii>`) without using the DIN TX buffer. (E4)
- **A sample's lookahead clusters load inside the render call that queued them** when a voice starts (the loader's
  read waits run the audio routine), so a test that renders a few frames after a note-on never sees
  `audioFileManager.loadingQueue` non-empty. They stay queued for a moment only when a playing voice crosses into a new
  cluster (every 8192 frames of 16-bit stereo). `Engine::clusterLoadQueueDepth()` exposes the queue;
  `--test-f7-cluster` steps 8 frames at a time until it holds clusters and swaps then. Even so the swap never reaches
  `removeReasonFromCluster()`'s `loadingQueue.erase(&cluster)` (F7's second site): the new preset's load runs
  `routineWithClusterLoading()` first. That F7 site has no host test. (E5)
- **A free-running LFO's phase at a new Sound's first note follows the time since boot.** A Sound starts with
  `skippingRendering = true` and `timeStartedSkippingRenderingLFO{0}` (`sound.h`), so at its first note
  `Sound::stopSkippingRendering()` ticks LFO1 and LFO3 forward by every sample since boot
  (`AudioEngine::audioSampleTimer`). Two renders that reach their first note at different times (delugemu ~6 s after
  boot, the Engine well under 1 s; or two Setups with different load times) differ by up to 12 dB and 13 cents on an
  unsynced LFO. Compare renders started at the same sample: `render --start-sample N` (and `render --setup
  --start-sample`) renders silently until `Engine::audioSampleTimer()` reaches N. (E6, E11)
- **The firmware XML reader freezes with E365 on a long comment** (4000 characters before `<sound>`). Pad test files
  with whitespace. (spike #143)

## Setup mode (`engine/core/setup.cpp`)

- **Dropping the blank song's clip crashes the clip view.** After `setupBlankSong` the root UI is
  `instrumentClipView`, whose render (`performActualRender`, `instrument_clip_view.cpp:7628`) calls a member on the
  current clip; with the default clip freed that is null. `enterSetupMode` switches the root UI to `sessionView`, where
  the firmware puts a song with no current clip (`setUIForLoadedSong`). The sound editor then needs the clip view
  swapped back in: see [editor.md](editor.md). (E11)
- **A missing sample doesn't fail the load.** `Source::loadAllSamples` ignores `AudioFileHolder::loadFile()`'s result,
  so `loadAllAudioFiles()` returns `NONE`. `setup.cpp` walks each Sound's sources (a Kit's `SoundDrum`s too) and
  reports every holder with a `filePath` and no `audioFile`. The binding stays loaded and plays what it has, with the
  error text set. (E11)
- **Released presets are freed once silent, not after a fixed 2 s** (spec §5 says 2 s). `GEN Sine Sub`'s 1.5 s release
  took 2.8 s to reach silence. The Engine waits for every Sound of the preset to have `skippingRendering` set (no
  voice, no delay repeats, no mod FX tail) and frees it after `kRetireMaxSeconds` (30 s) at the latest. The audition
  goes the same way after its last note-off. (E11)
- **The host task can't start inside a load, but the guards stay.** It is registered with `RESOURCE_SD |
  RESOURCE_SD_ROUTINE`, and a preset load yields only inside card reads, so the scheduler already holds it off. The
  guards stay as a defence: `CommandQueue`'s `running_`, the trampoline's `hostTaskRunning` and `setupBusy()`, and
  `setSetup`/`audition` refusing while busy. `test_setup --engine` calls `queue.runOne()`, `setSetup` and `audition`
  from the frame sink, inside a load: nothing may start. (E11)
- **Commands at a time in an offline render need a frame sink.** Frames played while a command runs outside
  `render()` are dropped. `render --setup` collects every frame through `setFrameSink` and runs
  `--setup-at`/`--audition-at` between `render()` calls, so a load's frames land in the WAV in order. (E11)
- **The audition's notes go through the DIN ring on its channel.** A keyboard on that channel would play the audition
  instrument too, so Setup mode's `Engine::midi` drops channel messages on the audition's channel (see
  [midi.md](midi.md)). The note-off and the removal are timed by `serviceSetup()` in `render()`'s loop, so a long
  Setup load at the same moment delays them. (E11, E12)

## Kits

- **A Kit row's `<loopMode>1</loopMode>` is ONCE: it plays the whole sample and ignores the note-off** (0 CUT, 1 ONCE,
  2 LOOP, 3 STRETCH). `CC0_TEST_KIT_XML`'s rows are ONCE. A test that wants a drum to end at its note-off needs CUT
  (`tests/setup/test_kit_notes.py` sets 0). (E13)
- **Kit notes start at 36.** `bindInput` sets the Kit's `midiInput.noteOrCC` to 36, and `Kit::offerReceivedNote` plays
  row `note - 36` (`getDrumFromNoteCode`: the clip's NoteRow index, in drum order). Notes outside the rows play nothing.
  Nothing in the Engine maps notes itself. (E13)
- **The firmware plays a sample half a frame in, linearly interpolated.** A Kit row with open filters, no attack and
  full sustain renders `(s[i] + s[i+1]) / 2` up to a gain (correlation 0.99999 on pack/'s Ride 1, against 0.40 with the
  file's own frames). It matters only to a test that compares a render with a sample file; `test_kit_notes.py` takes
  the better of the two. (E13)

## The FX song (`engine/core/fx_song.cpp`, spec §5.1)

- **The live reverb is the AudioEngine's, not the Song's.** `Song::reverbRoomSize` and the rest are copies;
  `AudioEngine::reverb`, `reverbPan` and `reverbSidechain*` render. After reading,
  `AudioEngine::getReverbParamsFromSong()` pushes them and `mustUpdateReverbParamsBeforeNextRender` is set (it
  recomputes the AUTO ducking: a reverb sidechain volume below 0 follows the sound with the most reverb). `test_setup
  --fx-song` checks the AudioEngine's values. (E36)
- **`Reverb::setModel()` emplaces a fresh reverb even for the same model,** and `getReverbParamsFromSong()` always
  calls it. `fx_song.cpp` pushes the reverb itself and calls `setModel` only when the model changes. (E36)
- **Read into a scratch song, then copy over in one step.** Reading yields on card reads, and reading straight into the
  live song let the audio routine play half-read FX (a delay amount of 0 dropped the delay's buffer; the reset's reverb
  push emplaced a fresh reverb), so every change cut the tails. `makeScratchSong()` builds a blank `Song` as
  `setupBlankSong()` does (the live song's tick magnitude), the file is read into it, and `copySongFx()` copies the
  settings, every unpatched param but the tempo, and the tempo (`setBPM`) onto the live song without yielding. Settings
  only: `ModControllableAudio::cloneFrom` would copy the `Delay` with its buffers and the learned MIDI knobs, and
  `RMSFeedbackCompressor`'s assignment its envelope. "None" is the same path without a file (tempo 120).
  `test_setup --fx-song` compares the whole Song FX summary after None, a failed song and `unloadSetup` with the one at
  boot. (E36)
- **A song file's sync levels and tempo count from its own `inputTickMagnitude`.** The Engine's song runs at magnitude
  2 (`FlashStorage::defaultMagnitude`); the fixture is saved at 1. Convert the file's `delay`, `sidechain` and reverb
  `syncLevel` through the live song (`convertSyncLevelFromFileValueToInternalValue`) and set the tempo as BPM
  (`Song::calculateBPM` at the file's magnitude, then `setBPM`). Taking the file's magnitude into the live song would
  rescale every clip the Setup's presets are linked to. `test_fx_song` measures an 8th-note delay at 100 BPM. (E36)
- **Two of `Song::readFromFile`'s branches have no function to call:** `reverb` and `songCompressor`. `fx_song.cpp`
  reads them tag by tag as `readFromFile` does (the width fix for V2.1.0-beta files, the sidechain sync level capped at
  9, `model` set to Freeverb before reading). If the firmware's reader changes there, change `fx_song.cpp` with it.
  No text-hash guard covers those branches yet (AGENTS.md's small-copy rule asks for one, like
  `tools/startup_guard.py`), so a pin move that changes them fails no check.
  (E36)
- **The Song's master compressor threshold is a field.** `audioCompressor`'s `thresh` goes to
  `globalEffectable.compressor.setThreshold()`; `songParams`' `compressorThreshold` is read but unused by the Song. The
  legacy `songCompressor` block (files before c1.1) goes to the same field. (E36)
- **What `GlobalEffectable::readTagFromFile` reads that isn't Song FX:** `midiKnobs` (a song's learned CCs would let
  any input move the Setup's Song FX) and `currentFilterType` (only the knob handlers read it); `fx_song.cpp` skips
  them. `activeModFunction` is `readFromFile`'s own branch, never read. (E36)
- **`modFXCurrentParam` looks like UI state but switches the mod FX.** `GlobalEffectable::getActiveModFXType()` plays
  no mod FX while the param it names (DEPTH, FEEDBACK or OFFSET) is at its minimum. A blank song points at FEEDBACK at
  its minimum, and a chorus may not use FEEDBACK (`ensureModFXParamIsValid`), so a song chorus skipped this field
  played dry. It is read and copied; `test_fx_song` hears a song chorus on a held sine. The other gold-knob fields
  (`currentFilterType`, `modKnobMode`, `editingComp`, `currentCompParam`) are only read by the knob and button
  handlers. (E36)
- **Params come without their automation** (`readAutomationUpToPos` 0: `AutoParam::readFromFile` keeps the saved
  current value). The Setup's song never plays its timeline, and "None" (`GlobalEffectable::initParams`, values only)
  couldn't clear automation. (E36)
- **A song for a newer firmware is refused.** `tryReadingFirmwareTagFromFile` closes the file and returns
  `FILE_FIRMWARE_VERSION_TOO_NEW` for a too-new `earliestCompatibleFirmware`; reading on would read a closed file and
  report success. Any community version (`c1.3.0`) compares above every official one, so a test song needs
  `c99.0.0`. (E36)
- **A song file without `timePerTimerTick` keeps the blank tempo** (`readFromFile` would start from 1 << 32: 27,562 BPM
  at magnitude 2). A file without `firmwareVersion` counts as older than 1.2, so its LPF/HPF resonance fix-up
  (`compensateVolumeForResonance`) runs, as on the Deluge. (E36)
- **What still cuts a tail:** a song with another reverb model (the new reverb starts empty) and a song with its delay
  off (a delay amount under the firmware's threshold drops its buffer). Spec §5.1 says so. (E36)
- **Freeing the scratch song runs the audio routine** (`~Song` calls `routineWithClusterLoading()`), so notes after an
  FX song start at another sample-timer value. A preset with detuned unison or a free LFO then shapes its envelope
  differently. (E36)
- **The freeze context while an FX song reads** is "fx song PATH", and the previous context comes back after it, so a
  later HANG names the preset (`test_fx_song`). (E36)
- **The fixture** (`tests/fixtures/fx-song/SONGS/FX SONG.XML`): the song delay's amount (`feedback` in `songParams`'
  `delay`) at 0x10000000 self-oscillated to 0 dBFS; 0xC0000000 falls to about -60 dB in 3 s. It carries one empty
  `<instrumentClip>` so delugemu's `load song` lands in clip view (see [parity.md](parity.md)); the Engine's reader
  stops at `<instruments>`. (E36, E37)

## The DX7 kernel (`engine/platform/host_fm_kernel.c`, `tools/dx7_card.py`)

- **The kernel's gain ramp starts at `gain1`, not `gain1 + dgain`.** The assembly gives lane j of the first four
  samples `gain1 + j*dgain` and adds `4*dgain` (as a float, `dgain / 2^22`) per group of four. The firmware's C kernel
  (the non-NEON path in `fm_op_kernel.cpp`) adds `dgain` before its first sample. The port follows the assembly;
  `test_fm_kernel --unit` pins it. (E20)
- **The negative half-cycle is ones' complement.** Bit 23 of the phase set means `q24(y) ^ -1`, so a peak of `gain`
  reads `-gain - 1`. (E20)
- **For a count of 4 the assembly writes 12 samples.** It needs n ≥ 12 and doesn't check: `FmCore::render` passes
  `simd_n` = 4 for a window of 1 to 4 samples. Every buffer is `DX_MAX_N` (132) long and nothing reads past `n`, so the
  port writes only `count` samples. (E20)
- **Keep `#pragma clang fp contract(off)`.** One `fmaf` in the polynomial put the modulated dump case 1 LSB off on one
  sample in 24; ARMv7's `vmla.f32` rounds the product before the add. (E20)
- **The Python reading is the second opinion.** `tests/platform/test_fm_kernel.py` re-implements the assembly
  instruction by instruction (float32 rounding after each step via `struct`) and checks seven `--dump` cases sample for
  sample. Change both if the kernel changes. (E20)
- **The host kernel does its phase sums as `uint32_t`;** the firmware's DX files need their UBSan exemptions and
  `-fwrapv` (see [build.md](build.md)). (E20, E25)
- **Operators with key sync off start at random phases.** `DxVoice::oscUnSync` seeds each operator's phase from
  `getNoise()` at each note, whose state differs between delugemu and the Engine (DX7 Fixed Pluck fails Parity on
  level and envelope; the same preset with key sync on passes). `getNoise()` also sets each operator's per-voice detune
  at every DX7 note (`DxVoice::init`, `dx7note.cpp:258`), scaled by `dx7randomdetune`: a preset that sets it differs
  between the two with key sync on too. (E20)
- **Auto engine mode is decided before the patch loads.** `DxPatch::updateEngineMode` runs only inside
  `setEngineMode`, which the constructor calls with the init voice, and the reader calls only for a `dx7enginemode`
  attribute (written only when not 0). So an auto-mode preset of algorithm 4 or 6 with feedback plays on the modern
  engine. The test card's algorithm-4 bell sets `dx7enginemode="2"` (vintage) to reach EngineMkI. (E20)
- **No NEON port needed.** Every DX7 test preset renders 35-41 times real time in the release Engine (the threshold
  was 20). (E20)
