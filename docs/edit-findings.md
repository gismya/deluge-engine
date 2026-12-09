# Editing a playing preset and saving it: findings (issue #143)

Firmware: the submodule pin, gismya/deluge-generative `generative` at 775637caf, **not edited**. Spike code: branch
`spike/edit-preset`, from `main` at c91b5b5. Paths under `spike/` and `engine/core/edit_spike.*` are on that branch;
firmware paths are under `src/deluge/` of the firmware. Results (pack content only) are in
[spike/edit/results/](https://github.com/gismya/deluge-engine/tree/spike/edit-preset/spike/edit/results).

## Answer: yes, all four, with no firmware change

Host code edits any setting of a loaded Synth preset while it plays, and saves it with the firmware's own writer, with
no UI, no display and no help from `soundEditor`. Every call the spike makes is a stock firmware call; `./dbt sizediff`
has nothing to compare. What it costs:

| Ticket point | Result |
|---|---|
| Patched param, unpatched param, patch cable (create, change depth, delete) through `AutoParam` | **Works, no seam.** No stuck voice in any scenario. A step in a level or pitch param, a cable created to the cutoff, or the cutoff moved off fully open makes a step in the signal, exactly as the same `setCurrentValueInResponseToUserInput` call from a knob does. Host-paced small steps (a dragged slider) don't. |
| Non-param settings on a playing preset | **Works, no seam.** Oscillator type to or from sample, wavetable, DX7 or input, and every synth mode change, kill the Sound's voices (the firmware does it itself). Unison count and filter mode don't kill, but step the signal mid-note. LFO type, other oscillator types and filter mode on an idle filter are clean. Calling `Sound::fastReleaseAllVoices` 10 ms before a killing change replaces the cut with a few-ms release. |
| Writing with `performSave`'s path without the UI, current Clip or display; getting the file out of the overlay | **Works, no seam.** `StorageManager::createXMLFile`, `Output::writeToFile(clip, song)`, `closeFileAfterWriting` (the three calls `performSave` makes) write into the write overlay, creating folders as needed. Host code reads the file back through FatFS (`f_open`/`f_read`), which sees the overlay, and writes it to the card folder. The next Engine start loads it from there. |
| Round trip: load, save unchanged, diff, load the saved file, render both under §9.1 | **Works.** The first save rewrites the file in the writer's own form (every field, legacy tags renamed, MPE cables added: the same as the Deluge). Saving the saved file again gives **byte-identical** files for all 17 pack synths and all 171 factory synths (see §4). Rendered under §9.1, original and saved file differ by about as much as the same file loaded at a different moment. |

The firmware's own menu items can also be driven from host code (`SoundEditor::setup` on the item, `setValue`,
`selectEncoderAction(0)`), which runs each menu leaf's own `writeCurrentValue` (§2.1). That is the cheapest way to cover
the menu's ~675 leaves; enumerating them from host code needs a small seam (§5).

## How the spike drives it

`deluge-engine render --script FILE` (the Parity inject route, spec §9.1) takes extra lines `edit ...` on the spike
branch: setup-part edit lines run as soon as the loads are done, play-part edit lines run on the host between two render
calls at the sample their preceding `wait` lines add up to (`engine/cli/render_cmd.cpp`). `engine/core/edit_spike.cpp`
runs them on the engine thread against the current Clip's `SoundInstrument` (the preset `load synth` loaded):

| Line | Firmware calls |
|---|---|
| `param NAME VALUE` | model stack from the Clip (`setupModelStackWithSong`→`addTimelineCounter`→`addOtherTwoThingsButNoNoteRow`), `getPatchedAutoParamFromId` or `getUnpatchedAutoParamFromId`, `AutoParam::setCurrentValueInResponseToUserInput` (what a knob or menu calls) |
| `cable SOURCE NAME VALUE` | `PatchCableSet::getAutoParamFromId(…, allowCreation)` (what `PatchCableStrength::getModelStack` does), then `setCurrentValueInResponseToUserInput`; at 0 the firmware's own `notifyParamModifiedInSomeWay` deletes the cable |
| `osc N TYPE` | `gui/menu_item/osc/type.h`'s body: `killAllVoices` for sample, input, DX7 and wavetable, `Source::setOscType`, `setupPatchingForAllParamManagers` for square |
| `synthmode`, `unison`, `lfotype` | `Sound::setSynthMode`, `Sound::setNumUnison` (with a `ModelStackWithSoundFlags`), `lfoConfig[n].waveType` + `resyncGlobalLFOs` |
| `lpfmode`, `hpfmode` | the field write `FilterInfo::setModeForModControllable` does |
| `menu X Y SOURCE VALUE` | the firmware's menu item `paramShortcutsForSounds[X][Y]` through `SoundEditor::setup` (§2.1) |
| `fastrelease`, `killvoices` | `Sound::fastReleaseAllVoices`, `Sound::killAllVoices` |
| `ramp NAME VALUE TICKS` | Generative's `AutoParam::setLiveRamp` (as `SoundControls::armRamp`) |
| `save PATH`, `export PATH => HOSTFILE` | the writer (§3); FatFS read of the overlay to a host file |

Three scripts drive it: `spike/edit/live.py` (§1, §2), `spike/edit/roundtrip.py` (§4), `spike/edit/history.py` (§4).

## 1. Params and cables on a playing preset

Each scenario holds C3 from 0.5 to 3.0 s with the edits at 1.5 s, plays C3 again from 3.5 to 4.5 s (a voice made after
the edit), and saves the preset at the end. A baseline does the same with no edit. Two pack presets:
`GEN Sine Sub` (one sine, filter fully open: any step shows) and `GEN Ambient Drone 2` (square and saw, unison 2, a
resonant 12 dB low-pass two LFOs move). The Drone's renders run to 20 s so its long release ends.

- **Click**: the peak second difference in the 6 ms after the edit, in dB over the larger of the 50 ms before and the
  50-100 ms after. A smooth change stays near the baseline (−0.1 dB on the sine, −7.0 dB on the Drone, whose saw and
  square have steps of their own); a step in the signal reads +6 dB and more. **Level step**: RMS 10 ms after against
  10 ms before. These are measurements, not listening verdicts.

| Scenario (at 1.5 s) | Voices | Sine Sub: click / level step (dB) | Drone 2: click / level step (dB) |
|---|---|---|---|
| patched `lpfFrequency` fully open → 0xC0000000 | 1→1 | +31.9 / −1.4 | −2.0 / +0.9 (not fully open before) |
| patched `lpfFrequency`, one knob step (1/64) off fully open | 1→1 | +31.9 / −0.8 | −17.5 / −0.9 |
| patched `lpfFrequency` 0x40000000 → 0xC0000000 in one jump | 1→1 | +8.7 / −0.7 | −0.9 / +0.2 |
| the same jump in 32 host steps over 64 ms | 1→1 | −0.1 / +0.2 | −1.0 / −0.4 |
| one knob step at 0x40000000 | 1→1 | −0.1 / +0.2 | −2.6 / −0.2 |
| patched `volumePostFX` → 0x10000000 in one jump | 1→1 | +16.6 / −1.0 | +5.5 / −0.7 |
| the same in 32 host steps over 64 ms | 1→1 | −2.2 / +0.1 (worst step +3.4) | −2.1 / −0.1 |
| patched `oscAVolume` → 0x20000000 | 1→1 | +6.4 / −1.6 | −2.0 / −0.9 |
| unpatched `bass`, `bitcrushAmount`, `portamento` | 1→1 | −0.2 to −0.0 / up to +7.9 | −6.8 to −0.0 / up to +4.1 |
| cable `lfo1 → pitch` created at 0x08000000 | 1→1 | +0.1 / +0.1 | −7.7 / −0.2 |
| … its depth to 0x20000000 at 2.0 s, deleted (0) at 2.5 s | 1→1 | worst +9.5 (the delete: pitch jumps back) | worst +2.7 |
| cable `envelope2 → lpfFrequency` created, kept | 1→1 | +27.7 / −0.7 (switches the filter on) | −0.6 / −1.1 |
| cable `velocity → volume` deleted | 1→1 | +8.3 / −2.7 | +10.9 / −2.0 |
| Generative's live ramp, `lpfFrequency` over 384 ticks | 1→1 | no change: the value never moved | no change |

Voices at the end: 0 in every scenario on both presets (the Drone at 20 s; at 8 s it still had its baseline's 1
releasing voice). 0 DMA overruns everywhere. The second note sounds with the edit applied, and every edit is in the
saved file (each scenario's save diffed against the baseline's: `lpfFrequency`, `volume`, `oscAVolume`,
`equalizer/bass`, `bitCrush`, `portamento`, the created cable's four fields, the deleted cable gone; the
create-depth-delete scenario's file equals the baseline's).

What the numbers say:
- **No edit leaves a stuck voice**, and cables are created and deleted live by the firmware's own code, including the
  deletion at 0 that `PatchCableSet::notifyParamModifiedInSomeWay` does (and which may delete the `AutoParam` that
  called it: never touch the model stack after a 0).
- **Steps come from the size of the change, not from the route.** A param is applied at the next render window with no
  smoothing for amplitude or pitch, so a big jump steps the signal. 32 host steps over 64 ms remove it. This is what the
  Deluge's encoder gets by turning in detents; a GUI slider sends many small values in the same way.
- **The low-pass switching on is a step whatever its size.** `Sound` skips the low-pass while cutoff is at least
  `0x7FFFFFD2`, nothing is patched to it and morph is down (`processing/sound/sound.cpp:2532`). One knob step off the
  top, or a cable to the cutoff, starts the filter from a cold state mid-note: +31.9 and +27.7 dB on the sine. The knob
  runs the same code, so the Deluge should do the same (not checked in delugemu).
- **Generative's live ramp didn't move the value** with the transport stopped (`get lpfFrequency` 1 s after the ramp:
  unchanged). Not investigated further: host-paced steps do the job without it.

## 2. Settings that aren't params

| Setting | What changing it on a playing preset takes | What it costs (both presets) |
|---|---|---|
| Oscillator type, among sine, triangle, square, analog square, saw, analog saw | `Source::setOscType`; to or from square also `setupPatchingForAllParamManagers` (the pulse-width cables) | nothing: the held voice changes waveform in place (click −0.7 / −4.2 dB) |
| Oscillator type to or from sample, wavetable, DX7 or audio input | `killAllVoices` first (the menu does: their voices hold sample or DX state), then `setOscType`. Sample and wavetable then need a file (not tried here: Kits and samples come last on the map). DX7 gets a fresh `dxPatch` (`ensureDxPatch`). | **every voice of the Sound cut dead**: +33.8 / +30.3 dB, −5 dB in 10 ms, and the held key stays silent until its next note-on |
| Synth mode (subtractive, FM, ring mod) | `Sound::setSynthMode`, which kills voices itself, swaps the mod knobs, turns the filters off for FM (and back on leaving it) and redoes patching | the same cut |
| Unison count | `Sound::setNumUnison` with a `ModelStackWithSoundFlags`: new unison parts join the sounding voices | no kill, but a step when parts are added to a voice: +27.8 dB on the sine (1→4); −2.0 on the Drone (2→4) |
| LPF / HPF mode | a field write (`lpfMode`, `hpfMode`), as the menu does. Patching isn't redone, so cables to a filter just turned off stay set up until the next `setupPatching` (inaudible: the filter is off) | none while the filter is skipped (the sine, cutoff fully open); on the Drone's running resonant filter **a step**: +30.3 dB to 24 dB, +23.9 dB to SVF band, +1.3 dB to off |
| LFO type | `lfoConfig[n].waveType`, then `resyncGlobalLFOs()` | none measured (−3.3 / −5.0 dB on the Drone) |

**`Source::setOscType` and `soundEditor`.** It touches `soundEditor` only when the range type changes (to or from sample
and wavetable): it reads `currentMultiRangeIndex` as a bound and points `currentMultiRange` at the Source's first range
(`processing/source.cpp:275-288`). With the sound editor closed that is a dangling-free write to a global the editor
resets in `SoundEditor::setup`. No seam is needed.

**Avoiding the cut.** `Sound::fastReleaseAllVoices` (the soft cull, `SOFT_CULL_INCREMENT`) ends the voices in a few ms.
Called 10 ms before the change, synth mode, oscillator to wavetable and unison all measured +6.7 dB on the sine (from
+33.8 and +27.8) and −1.9 dB on the Drone (from +30.3): what's left is the fast release itself (the fast release alone:
+3.7 / −2.0 dB). The held key still stays silent until its next note-on. A 5-step fade of `volumePostFX` before the
kill was worse (+24 dB on its first step: volume isn't smoothed).

### 2.1 The menu route

The firmware's menu items can be driven without the UI, which runs each leaf's own `writeCurrentValue` instead of a
host copy of it. `paramShortcutsForSounds[X][Y]` (`gui/ui/menus.h:115`, the shortcut-pad grid) reaches 114 distinct items by
position, and `paramShortcutsForSoundsSecondLayer` 18 more. For each:
`soundEditor.setup(clip, item, sourceIndex)`, `item->readCurrentValue()`, `static_cast<Value<int32_t>*>(item)->setValue(v)`,
`item->selectEncoderAction(0)` (clamps and writes: `writeCurrentValue` itself is protected).

On `GEN Ambient Drone 2` while C3 sounded: oscillator 1 type square → saw, unison 2 → 4, LPF mode 12 → 24 dB, LFO 1
shape → square, LPF frequency to menu value 20 (`lpfFrequency` −429496748), synth mode → FM (voices killed, filters off,
3 of the 4 cables made unusable by FM, as on the Deluge). All took, and the saved file had them. Conditions:
- `SoundEditor::getCurrentModelStack` builds its stack from the **current** Clip (`getCurrentInstrumentClip()`), so the
  edited preset's Clip must be the current Clip. In the editor, its own preset can be; a Setup binding isn't.
- Only items whose C++ type is known can be set: without RTTI, host code can't ask an item what it is. The spike casts
  to `Value<int32_t>` (Enumeration, Selection, Integer, the patched and unpatched param items).
- `Submenu::items` is protected, so walking `soundEditorRootMenu` to list every leaf needs a seam (§5) or a host table.
- Patch cable strength items are made per source and destination; the direct `cable` route is simpler for those.

## 3. Saving without the UI, and out of the overlay

`SaveInstrumentPresetUI::performSave` (`gui/ui/save/save_instrument_preset_ui.cpp:149-243`) is UI around three calls:

```
StorageManager::createXMLFile(path, smSerializer, mayOverwrite, /*displayErrors*/ false);
instrument->writeToFile(clip, song);            // Output::writeToFile; cast to Instrument*: Sound has its own writeToFile
GetSerializer().closeFileAfterWriting(path, "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n", "\n</sound>\n");
```

- The rest of `performSave` is display calls, the overwrite context menu, a check that no other Instrument in the song
  uses the slot, and giving the Instrument its new `name`/`dirPath`. The editor does the slot check itself (the editor's
  preset isn't in a Setup) and names the file.
- `writeToFile` takes the Clip as an argument: the params come from `clip->paramManager` and the **arpeggiator settings
  from `clip->arpSettings`**, so arp edits must go to the Clip. Nothing on the write path reads the current Clip, the
  UI or the display (checked by reading `Sound::writeToFile`, `ModControllableAudio::writeAttributesToFile`,
  `PatchCableSet`, `ParamSet` and the melodic instrument writer). It does read `currentSong`: sync levels are written
  relative to its tick magnitude (`writeAbsoluteSyncLevelToFile(currentSong, …)`), as on the Deluge.
- `createFile` makes missing folders (`SYNTHS/EDIT/` here). `closeFileAfterWriting` reads the file back and checks its
  size and both ends; it passed every time.
- **Out of the overlay:** `f_open(path, FA_READ)` and `f_read` from host code on the engine thread see the overlay's
  sectors, so the spike copies the file to the card folder (`export`). Every save in the spike went out this way, about 500 files (342 factory, 68 pack
  round-trip, the live-edit scenarios), with no failure. The next Engine start's incremental image refresh picks the file up (`roundtrip.py` loads every saved file
  in a second process). In the live Engine the overlay already has it, so it can load the saved file at once; other
  processes (render workers) see it only after their image refresh.
- `FileWriter` also has a memory-based mode (`setMemoryBased`, 32 KiB, used by `smsysex.cpp`), not needed here, but a
  route to send a preset to a Deluge without the card.

## 4. Round trip

`spike/edit/roundtrip.py`, per preset: load and save unchanged (save 1), export; load save 1 in a new process and save
it again (save 2); diff the original with save 1 field by field (attributes and child tags are the same thing to the
reader, cables keyed by source and destination); byte-compare save 1 with save 2; render the original and save 1 under
the §9.1 script at the same start sample, each also 37 ms later for self-variation, and compare with `tools/parity`'s
metrics.

**Saving the saved file again is byte-identical** for all 17 pack synths in `SYNTHS/GENERATIVE/`, and for **171 of
171** factory synths (run locally; only names and counts here). So whatever the writer writes, loading it gives the
same state back.

**Original against save 1:** nothing of the sound changes; the form does.
- Added: every field at its value (LFO 3 and 4, envelopes 3 and 4, the arpeggiator, compressor, `filterRoute`, …), and
  for files older than the MPE cables, the default `aftertouch → volume` and `y → lpfFrequency` cables the reader adds.
- Renamed: `<compressor>` (old files) → `<sidechain>` with the same attack, release and sync; `oscillatorReset` →
  `retrigPhase` per oscillator; `polyphonic 1` → `poly`; `firmwareVersion` → `c1.3.0` and
  `earliestCompatibleFirmware` → `4.1.0-alpha`.
- Dropped: zero `transpose`, `clippingAmount` 0, empty `midiKnobs`, and oscillator types in FM mode.
- Changed on load, as the reader always does: `GEN Short Sharp Dry` (no `firmwareVersion`, so read as an old file) gets
  `volume` 0x2E147AC2 → 0x4E5FF080; FM presets get `lpfMode` → `Off` (`setSynthMode(FM)`).

Rendered under §9.1 (pack, original vs save 1; in brackets the larger of the two 37 ms self-variations):

| Preset | Over a §9.1 tolerance (value, self-variation) |
|---|---|
| GEN Ambient Bass 2, 3; Ambient Drone 1, 2, 3; Dub Sub; FM Lead Soft; House Stab; Kyoto Phono Dry; Melodica; Psy Roll Bass | none |
| GEN Ambient Bass 4 | spectrum 1.68 dB (1.70) |
| GEN Dark FM Pad High | envelope 1.96 dB (3.15), **f0 4.83 cents (1.16)** |
| GEN Echo Chord Dry | envelope 6.60 dB (8.03), spectrum 2.91 dB (3.02) |
| GEN Psy Bass | spectrum 2.78 dB (5.95) |
| GEN Short Sharp Dry | level 5.35 (5.40), envelope 10.04 (11.93), f0 5.94 (5.37), spectrum 12.59 (13.01) |
| GEN Sine Sub | **envelope 1.59 dB (0.81)** |

Three values sit above their preset's measured self-variation. `history.py` shows why: the **same original file**,
padded with 4000 newlines so it loads at another moment, against itself gives `GEN Dark FM Pad High` f0 2.46 cents and
envelope 1.61 dB, `GEN Sine Sub` envelope 0.78 dB, `GEN Short Sharp Dry` level 5.36 dB and envelope 29.4 dB. Load
history alone moves these metrics by the same order, and one 37 ms twin underestimates how much a preset varies by
itself. With both oscillators' phase reset at note-on (`--retrig` variants), the f0 and Sine Sub differences go away
and `GEN Ambient Drone 2` shows envelope 1.84 dB (1.37) instead. Together with the byte-identical re-save, the spike
finds no sign that saving changes the sound; it doesn't claim the two sound the same.

**Factory card (local, 171 synths; names and numbers only):**
- Re-save byte-identical: **171 of 171**.
- What the first save changes, beyond the pack's list above: 116 files get the new `firmwareVersion`; 54 FM presets
  `lpfMode` → `Off`; 16 old files their `volume` (as `GEN Short Sharp Dry`); 15 arp presets `arpeggiator/mode up|both`
  → `arp` plus a note mode (the new arp format); one LFO `syncLevel` 1 → 2 (`146 Atmospheric Squares Pad`: an old
  file's sync level converted to the absolute form). Cables to another cable's depth, written in old files as
  `destination range` plus `rangeAdjustable`, come out as a nested `depthControlledBy` cable: re-encoded, not lost.
- **One real loss, in the reader:** `059 Distorted Lead Guitar`'s 15th mod knob controls `range` with
  `patchAmountFromSource lfo2` (a gold knob on a range cable). After loading, that knob is back at its default
  (`bitcrushAmount`), so the save writes that. Loading and saving on a Deluge goes through the same reader. It changes
  the knob, not the sound.
- §9.1 renders, original vs save 1: 169 rendered (the two sample presets `169 Double Bass` and `170 Sitar` load in
  287 ms, past the fixed start sample the spike uses: a limit of the spike). 47 within every tolerance, 52 over a
  tolerance but within their measured self-variation, 70 with at least one metric above it (spectrum 29, envelope 28,
  release 18, level 16, f0 14, balance 1), mostly by a fraction of the self-variation itself (for example
  `087 Define Leader` f0 39.64 cents against 39.55). As on the pack, one 37 ms twin underestimates the spread, and the
  byte-identical re-save is the check that holds.

## 5. Firmware seams the editor would need

None for anything in this ticket. Possible ones, by what the editor chooses:

| Possible seam | Why | Size | Release build (`./dbt sizediff`) |
|---|---|---|---|
| A public read-only accessor for `Submenu::items` | to walk `soundEditorRootMenu` and list every leaf for the menu route (§2.1) instead of keeping a host table of ~675 leaves | ~3 lines, inline, unused on the Deluge | **unchanged** (an unused inline member emits no code); estimate, not run |
| A typed value interface on `MenuItem` (kind, min, max, get, set) | so host code can set any leaf without knowing its C++ type (no RTTI) | ~40 lines of virtuals plus an override per value class | **changes Release** if compiled in (bigger vtables). Under `#if DELUGE_HOST` or `ENABLE_SYSEX_TEST` (as S6) it doesn't; estimate, not run |
| `SoundEditor::getCurrentModelStack` for a given Clip rather than the current one | the menu route on a preset that isn't the current Clip (a Setup binding) | ~10 lines | changes Release (a parameter on a used function); not needed if the editor's preset is the current Clip |
| Release-then-change helpers in `Sound` (fast-release, then apply) | none: host code calls `fastReleaseAllVoices` and waits | — | — |

## Traps

- **`volume` is two params.** The `<volume>` tag in a sound's `defaultParams` is read into `GLOBAL_VOLUME_POST_FX`
  (`sound.cpp:816`), whose file name for `fileStringToParam` is `volumePostFX`; the name `volume` resolves to
  `LOCAL_VOLUME`, the cable destination. Setting `LOCAL_VOLUME` through its `AutoParam` did nothing to it in the spike
  (0 stayed 0). Address params by ID, not by file name.
- **A cable set to 0 deletes itself** inside `setCurrentValueInResponseToUserInput`, and with it the `AutoParam` the
  model stack points at. Don't use the stack afterwards.
- **`Sound::writeToFile` vs `Output::writeToFile`.** A `SoundInstrument` has both; the preset writer is the `Output`
  one (cast to `Instrument*`, as `performSave` holds it). The `Sound` one writes only the sound's body.
- **The firmware XML reader freezes (E365) on a long comment** (a 4000-character `<!-- -->` before `<sound>`). Files
  the writer makes have none; hand-made test presets must not either.
- **Renders don't line up sample for sample across loads**, even with every phase reset at note-on: the note onset
  moved up to 10 samples between two loads at the same start sample. Compare with the §9.1 metrics, as
  setup-findings.md found for Setups.
- **The live ramp didn't move with the transport stopped** (§1); steps from the host did.
- **`edit` line paths have spaces** (`GEN Sine Sub.XML`): the spike's `save` takes the rest of the line, `export`
  splits at ` => `.

## Recommendation for the editor

- **Edits:** run them on the engine thread through the command queue (spec §3.8), on the editor's own preset made the
  current Clip, through the firmware's own setters: `AutoParam::setCurrentValueInResponseToUserInput` for params and
  cables, and the menu items' `writeCurrentValue` for the rest. Prefer the menu route (§2.1) for the menu's leaves: it
  keeps the kill rules, patching redos and knob swaps the menus carry, without a host copy. Decide between a host table
  of leaves (no seam) and the `Submenu::items` accessor (no Release change) when the leaf list is specced.
- **Params:** send GUI values as they come (a drag is many small steps). For a jump the user didn't drag (typed value,
  Starting-sound randomise, undo), step it from the host over about 64 ms, 2 ms apart, rather than one write. Generative's
  live ramp isn't a substitute with the transport stopped.
- **Settings that kill voices** (oscillator to or from sample/wavetable/DX7/input, synth mode) and **those that step a
  sounding voice** (unison count, filter mode on a running filter): call `Sound::fastReleaseAllVoices`, apply after
  about 10 ms. The GUI should show that the held note stops; whether to retrigger held notes is a product choice.
- **Save:** the three writer calls with the editor's Clip and `currentSong`, into the overlay, then read the file back
  through FatFS and write it into the card folder from host code (atomically: temp file and rename). "Save as" by
  default; `mayOverwrite` only for files the user made, as the map says.
- **Parity for edits:** render the saved file with the §9.1 tools. Hold "saved file reloads the same" to the
  byte-identical re-save, not to a sample comparison of renders.

## Running it

```
cmake -S . -B build/release -G Ninja -DCMAKE_BUILD_TYPE=Release -DDELUGE_SANITIZE=OFF && cmake --build build/release
python3 spike/edit/live.py [--preset CARDPATH] [--end S] [--only "NAME;NAME"]     # §1, §2
python3 spike/edit/roundtrip.py [--retrig] [--card FOLDER --name NAME] [PRESET ...]  # §4 (default: pack's GENERATIVE synths)
python3 spike/edit/history.py PRESET ...                                         # §4, load history alone
python3 spike/edit/summarize.py live|rt RESULTS.json
```

Each Engine run has a 120 s timeout. Scratch (card copies, WAVs, logs) goes to `$EDIT_SCRATCH`, default
`build/edit-spike/`; renders of factory presets stay there and out of git. Each `live.py` scenario takes about 1 s, a
round-trip preset about 2 s on pack content.
