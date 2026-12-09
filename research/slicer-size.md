# How big a job is the Deluge's slicer in the editor?

Research for [#156](https://github.com/gismya/deluge-engine/issues/156), part of the map [#141](https://github.com/gismya/deluge-engine/issues/141). Researched 2026-12-09. Firmware facts come from the submodule pin `775637caf` of gismya/deluge-generative (`generative`). Paths are under `src/deluge/` of the firmware. The experiment ran on a scratch copy of branch `spike/edit-preset` with the CC0 `pack/` samples only. Its code was not kept (see "The experiment").

## Answer

**Small: about 2 tickets, plus 1 firmware seam if the user wants the firmware's own slicing code rather than a host copy of it.** The Kits-and-samples work ([#154](https://github.com/gismya/deluge-engine/issues/154)) is about 11 tickets, and the slicer comes after most of them. It reuses the parts they build: the editor's Kit as the current Clip, the drum list, the waveform for the sample's start and end, and the per-drum sample settings.

- **What the slicer does.** It cuts one WAV into N drums of a Kit. Each drum plays the same file between its own start and end. It makes no new audio file. Region mode makes 2 to 256 equal slices. Manual mode makes up to 64 slices whose start points the user sets while the sample plays, each with its own transpose. It works only on a Kit with a single drum, and only into a Kit. The firmware has no slicing into a multisample and no transient detection.
- **Host code can't call `Slicer::doSlice` as it stands.** It is private, it reads the sample from the sample browser's file list and the Sound from `soundEditor`, and it ends by closing the sample browser. In the Engine the browser isn't open, and `closeUI` then reads `uiNavigationHierarchy[-1]`.
- **Host code can build the same Kit with stock calls, no seam.** The experiment did this. It sliced a pack WAV into 8 drums on a loaded Kit, saved it with the firmware's writer and reloaded it in a new process. Each drum played its own slice. The catch: that host code repeats about 60 lines of `doSlice` (the same calls, the same constants). AGENTS.md says never to copy firmware code into this repo, and spec §2 says the Engine runs the firmware's code, "never a copy or a rewrite".
- **The rule-abiding route is a seam.** Move the UI-free part of `doSlice` into a public function that `doSlice` calls and the Engine calls too. That is about 60 lines moved. It most likely changes the ARM Release build, so under spec §2 it waits for the user's merge. Forcing it inline might keep `./dbt sizediff` unchanged. That is an estimate, not run.
- **A saved sliced Kit is an ordinary Kit file.** It has N `<sound>` drums, each with `<osc1 type="sample" fileName="…">` and a `<zone startSamplePos endSamplePos>`, all naming the same WAV. The existing Kit Parity tier and "send only the samples the Deluge lacks" both cover it unchanged. The file is about 6 KB per drum (49,478 bytes for 8), so 64 slices come to about 390 KB, about 10 s to send at 37 KB/s.

## What the firmware's slicer does

### Getting there

In a Kit, in the sample browser, the user holds Shift and presses Select on a WAV ([sample_browser.cpp:388-401][sb-enter]). The browser opens the slicer only if `canImportWholeKit()` holds: the sound editor is on a Kit, on oscillator 1, its Sound is the drum on the Clip's first NoteRow, and the Kit has no second drum ([sample_browser.cpp:511-515][sb-canimport]). Otherwise it shows "Can only use slicer for brand-new kit". The browser's preview has already loaded the sample and set `waveformBasicNavigator.sample` to it ([sample_browser.cpp:690-702][sb-preview]).

### Region mode (the default)

- Select turns the slice count, `numClips`, from 2 to 256 and wraps around. It starts at 16 ([slicer.cpp:57-74][sl-focus], [slicer.cpp:267-276][sl-select]).
- Pressing Select runs `doSlice()` ([slicer.cpp:377-383][sl-button]).

### Manual mode ("Manual slicing / Lazy chop")

Added upstream in [SynthstromAudible/DelugeFirmware#198][pr198] (2023-07): "pressing an empty pad creates a new slice… Turning the ◀︎▶︎ knob allows you to adjust the start point of the slice… turning the ▼︎▲︎ knob transposes the slice."

- Pressing the ◀︎▶︎ knob switches modes ([slicer.cpp:307-323][sl-button]).
- Up to 64 slice points (`MAX_MANUAL_SLICES`, [slicer.h:25][sl-h]). Each has a start and a transpose (`SliceItem`, [slicer.h:27-30][sl-h]).
- Pressing an empty pad while the sample plays adds a slice at the current play position, then sorts the points ([slicer.cpp:501-548][sl-pad]). Pressing a slice's pad auditions it through the Kit's first drum, with that drum's start, end and transpose set to the slice's ([slicer.cpp:441-477][sl-preview], [slicer.cpp:485-499][sl-pad]).
- ◀︎▶︎ moves the selected start by 100 samples per detent, or 10 with Shift, kept between its neighbours ([slicer.cpp:208-242][sl-hor]). ▼︎▲︎ transposes it by a semitone, within ±24 ([slicer.cpp:244-265][sl-ver]). Turning Select left, or pad plus Save, deletes a slice ([slicer.cpp:277-289][sl-select], [slicer.cpp:343-375][sl-button]).
- Select runs `doSlice()` with `numClips = numManualSlice`, then overwrites each drum's start, end and transpose with the manual points ([slicer.cpp:384-398][sl-button]).

### `doSlice()` itself ([slicer.cpp:570-724][sl-doslice])

1. Claims the browser's current file for the sound editor's current audio file holder (`sampleBrowser.claimAudioFileForInstrument()`, [sample_browser.cpp:833-845][sb-claim]). That builds the path from the browser's `currentDir` and its selected file item ([sample_browser.cpp:517-538][sb-path]).
2. Sets the first drum's oscillator 1 to sample, sets its osc A volume to full if not automated, and names it "1" if its name is discardable.
3. Slice length is `lengthInSamples / numClips`. If a slice lasts at least 90 ms, it adds short fades: release at user value 1 on every drum but the last, attack at 1 on every drum but the first ([slicer.cpp:620-650][sl-doslice], [slicer.cpp:696-703][sl-doslice]).
4. Repeat mode is ONCE if a slice is shorter than 2002 ms, else the "Default slice mode" setting, which is CUT by default ([slicer.cpp:630-631][sl-doslice], [flash_storage.cpp:372][fs-default]). The setting offers Cut, Once, Loop and Stretch ([defaults/slice_mode.h:25-40][menu-slice]).
5. For drums 2 to N: a new `ParamManagerForTimeline` with patching, a new `SoundDrum`, `Sound::initParams`, `Kit::addDrum`, `setupAsSample`, the zone's start and end, the same file path and `loadFile`, then `currentSong->backUpParamManager` ([slicer.cpp:652-707][sl-doslice]). Names are "2" to "N".
6. `resetDrumTempValues`, then `InstrumentClip::assignDrumsToNoteRows` gives each new drum a NoteRow and its param manager ([slicer.cpp:709-714][sl-doslice]).
7. UI: `beenEdited`, `instrumentClipView.recalculateColours()`, then `sampleBrowser.exitAndNeverDeleteDrum()`, which closes the browser ([slicer.cpp:716-723][sl-doslice], [sample_browser.cpp:266-269][sb-exit]).

The first drum keeps its other settings. Slices split the whole file. Nothing looks at loop points or transients.

### Not in the firmware

- **Slicing into a multisample.** The slicer only fills a Kit. The closest feature is "import folder as multisamples" ([sample_browser.cpp:1743][sb-multi]), which takes a folder of WAVs into one Sound's note ranges by detected pitch. That is a different feature, and #154 didn't ask for it.
- **Transient detection or beat-aligned slices.** Region mode divides equally. Manual points come from the play position. An editor that finds onsets would be new work beyond the firmware.

## UI coupling, and what host code needs

| Route | Firmware change | What it takes | Verdict |
|---|---|---|---|
| A. Call `doSlice` as it stands | none | `doSlice` is private. The public way in is `slicer.buttonAction(SELECT_ENC, true, false)`. Before that: `soundEditor.setup` on the first drum, the sample browser's folder and selection pointed at the WAV (`Browser::setFileByFullPath` does that, [browser.cpp:448-487][br-setfile], but also previews the file and redraws the OLED), and the browser open as a UI. At the end, `closeUI(&sampleBrowser)` walks the UI stack. If the browser isn't on it, `u` ends at 0 and it reads `uiNavigationHierarchy[u - 1]` ([ui.cpp:197-216][ui-close]). The Engine runs with one UI open (the experiment printed `numUIsOpen=1`). Making it work means opening the sound editor, the browser and the slicer headless, the way a player does. | Not viable |
| B. Host code that makes the same calls | none, Release unchanged | About 60 lines of Engine code: the calls of `doSlice` steps 2 to 6 on the editor's Kit (the current Clip), plus `SampleHolder::loadFile` instead of the browser claim. No `soundEditor`, no browser, no UI. The experiment below works. | Works, but it copies firmware code, which AGENTS.md and spec §2 rule out. The user's call. |
| C. Seam: a UI-free slicing function | about 60 lines moved within `slicer.cpp` | For example `Error Slicer::sliceIntoKit(Kit*, InstrumentClip*, SoundDrum* firstDrum, Sample*, int32_t numSlices, const SliceItem* manualPoints)`, public. `doSlice` keeps the browser claim, the error display, the colours and the close, and calls it. The Engine calls it on the editor's Kit. | Most likely **changes the ARM Release build** (a new function, moved code), so under §2 it waits for the user. Marked `always_inline` it might not change it. Estimate only: run `./dbt sizediff` on the seam PR. |

Either way (B or C), the Engine also needs:

- the editor's Kit as the current Clip, with a single drum ([#154](https://github.com/gismya/deluge-engine/issues/154)'s Kit editing gives this). The firmware's rule is a brand-new Kit. The editor can keep it ("Slice into a new Kit") or later allow appending to a Kit.
- `killAllVoices` on the first drum first, as `doSlice` does.
- the default slice mode. The Engine has the firmware's default, CUT. A user whose Deluge is set to Loop gets CUT for slices of 2 s or more, unless the editor offers the setting.

## What the GUI must add

Most of it comes with the Kits-and-samples work. The new parts:

- **A slice view on the sample's waveform.** The waveform for start and end is already in #154's sample settings. The GUI can read the WAV from the card folder on disk and draw it itself, without an Engine message. The slice view adds the slice markers and a slice count (2 to 256, equal slices).
- **Manual adjustment.** Dragging a marker. After slicing, each slice is an ordinary drum, and a marker between two slices is drum i's end and drum i+1's start. The editor's per-drum sample settings (start, end, transpose) already edit those. "Manual mode" can then be the drum list plus the markers, rather than a separate tap-to-chop mode. Tap-to-chop while the sample plays, as the Deluge does it, is optional extra work.
- **Auditioning a slice.** After slicing, playing the drum's note is enough. Auditioning before slicing would need the firmware's preview trick (the first drum's zone set to the slice, [slicer.cpp:441-477][sl-preview]). Slicing at once and re-slicing on change avoids it.
- **One protocol command.** For example `SliceSample {sample path, count | start points + transposes}` on the editor's Kit, answered with the new drum list. The Kit's undo and recovery copy follow the editor's existing rules ([#146](https://github.com/gismya/deluge-engine/issues/146)).

## What a saved sliced Kit looks like

From the experiment: the writer's own output for "GEN Riser 3.wav" (176,400 samples) in 8 slices, on a one-drum Kit from `tests/smoke/test_render_pack.py`'s CC0 fixture.

```xml
<soundSources>
  <sound name="CLAP" …>            <!-- first drum: keeps its name, not discardable -->
    <osc1 type="sample" loopMode="1" … fileName="SAMPLES/FX/Riser/GEN Riser 3.wav">
      <zone startSamplePos="0" endSamplePos="22050" />
    </osc1>
    …
  <sound name="2" …>
    <osc1 type="sample" loopMode="1" … fileName="SAMPLES/FX/Riser/GEN Riser 3.wav">
      <zone startSamplePos="22050" endSamplePos="44100" />
    …                                <!-- up to name="8", 154350 to 176400 -->
```

- `loopMode="1"` is ONCE. A manual transpose is written as `transpose` on `osc1` ([sound.cpp:3628-3700][snd-write]).
- The writer takes the drum order and each drum's params from the Clip's NoteRows ([kit.cpp:146-160][kit-write]). That is why `assignDrumsToNoteRows` must run.
- 49,478 bytes for 8 drums. Every drum names the same WAV, so a send to a Deluge needs that one sample at most.
- Parity: the Kit tier plays the first 8 drums ([tools/parity/script.py `kit_lines`, `KIT_DRUMS = 8`](https://github.com/gismya/deluge-engine/blob/main/tools/parity/script.py)), so a sliced Kit goes through it like any Kit (spec §9.1).

## The experiment

On a scratch copy of `spike/edit-preset` (`f85fce1`), I added an `edit slice N WAVPATH` line that runs route B on the current Kit, and an `edit savekit PATH` line (the writer's three calls with `</kit>`). Run with `--audio null` and a 120 s timeout.

1. `load kit` of a one-drum CC0 Kit. `edit uistate` printed `numUIsOpen=1`.
2. `edit slice 8 SAMPLES/FX/Riser/GEN Riser 3.wav` gave `drums=8 noteRows=8 envelopes=1 mode=1` (ONCE, 500 ms slices).
3. `savekit`, then export through FatFS. The file has 8 `<sound>`s with zones 0-22050, 22050-44100, … 154350-176400.
4. A new process loaded the saved Kit and played drums 1 to 8, 0.5 s apart (the §9.1 Kit script). Sound started at 0.503 s and stopped after the 8th slice (−141 dBFS after it). Each drum's level rose with its slice of the riser:

| Drum | Render, RMS of the slice | Source slice, RMS |
|---|---|---|
| 1 | −52.0 dBFS | −38.4 dBFS |
| 2 | −40.3 | −36.2 |
| 3 | −37.0 | −32.8 |
| 4 | −33.6 | −29.2 |
| 5 | −30.0 | −25.5 |
| 6 | −26.8 | −21.8 |
| 7 | −24.4 | −18.8 |
| 8 | −22.1 | −15.4 |

Drums 2 to 8 sit 4 to 7 dB under the source and rise in the same steps. Drum 1 keeps the fixture drum's own settings (its envelope decays), as on the Deluge. These are measurements that each drum plays its own slice. They are not a listening verdict.

I did not keep the code. Route B is the copy that AGENTS.md rules out, and the ticket that builds it follows whichever route the user picks.

## Size in tickets

The Kits-and-samples work from #154, roughly, for comparison (about 11):

1. Kit as the editor's preset: load and save, drum list, per-drum editing with the same modules (NoteRow param managers)
2. Kit FX module
3. Sample browser over `SAMPLES` with audition, assigning to an oscillator or a drum
4. Sample settings (start, end, reverse, repeat, pitch and speed) on a waveform
5. "Add sample…" into `SAMPLES/IMPORTED/`
6. Wavetable oscillator and wave index
7. DX7 oscillator: `.syx` bank load and the DX7 menu's settings
8. Send to Deluge with only the missing samples, progress and Cancel
9. Kit Starting-sound templates (samples by folder name)
10. Wavetable and DX7 templates
11. Kit Parity for saved Kits

The slicer on top:

| # | Ticket | Needs | Size |
|---|---|---|---|
| S | (route C only) firmware seam: `Slicer::sliceIntoKit`, UI-free, `doSlice` calls it | a seam PR to gismya/deluge-generative. If `sizediff` changes, the user merges it, and the pin then moves to take it | small: ~60 lines moved |
| 1 | Engine: the `SliceSample` command on the editor's Kit (region and manual points). Test: slice a CC0 pack WAV, save, byte-identical re-save, Kit tier on the result | 1, 4 above (and S for route C) | small to medium |
| 2 | GUI: slice view on the sample waveform: count, markers, drag to adjust, per-slice transpose, audition through the drums | 1 above, 4 above's waveform, and the screens session [#157](https://github.com/gismya/deluge-engine/issues/157) | medium |

Tap-to-chop while the sample plays, the Deluge's way, would be a third ticket if wanted. So would transient detection, which goes beyond the firmware.

The risk sits in the route, not the size. Route B needs the user to accept a host copy of `doSlice`. Route C blocks ticket 1 on the user's merge of a Release-changing seam, unless the `always_inline` variant turns out unchanged under `sizediff`.

[pr198]: https://github.com/SynthstromAudible/DelugeFirmware/pull/198
[sl-h]: https://github.com/gismya/deluge-generative/blob/775637cafdebbbea68a042b4aff3d2824a5390ba/src/deluge/gui/ui/slicer.h#L23-L68
[sl-focus]: https://github.com/gismya/deluge-generative/blob/775637cafdebbbea68a042b4aff3d2824a5390ba/src/deluge/gui/ui/slicer.cpp#L57-L74
[sl-hor]: https://github.com/gismya/deluge-generative/blob/775637cafdebbbea68a042b4aff3d2824a5390ba/src/deluge/gui/ui/slicer.cpp#L208-L242
[sl-ver]: https://github.com/gismya/deluge-generative/blob/775637cafdebbbea68a042b4aff3d2824a5390ba/src/deluge/gui/ui/slicer.cpp#L244-L265
[sl-select]: https://github.com/gismya/deluge-generative/blob/775637cafdebbbea68a042b4aff3d2824a5390ba/src/deluge/gui/ui/slicer.cpp#L267-L298
[sl-button]: https://github.com/gismya/deluge-generative/blob/775637cafdebbbea68a042b4aff3d2824a5390ba/src/deluge/gui/ui/slicer.cpp#L300-L430
[sl-preview]: https://github.com/gismya/deluge-generative/blob/775637cafdebbbea68a042b4aff3d2824a5390ba/src/deluge/gui/ui/slicer.cpp#L441-L477
[sl-pad]: https://github.com/gismya/deluge-generative/blob/775637cafdebbbea68a042b4aff3d2824a5390ba/src/deluge/gui/ui/slicer.cpp#L479-L568
[sl-doslice]: https://github.com/gismya/deluge-generative/blob/775637cafdebbbea68a042b4aff3d2824a5390ba/src/deluge/gui/ui/slicer.cpp#L570-L724
[sb-exit]: https://github.com/gismya/deluge-generative/blob/775637cafdebbbea68a042b4aff3d2824a5390ba/src/deluge/gui/ui/browser/sample_browser.cpp#L266-L269
[sb-enter]: https://github.com/gismya/deluge-generative/blob/775637cafdebbbea68a042b4aff3d2824a5390ba/src/deluge/gui/ui/browser/sample_browser.cpp#L388-L401
[sb-canimport]: https://github.com/gismya/deluge-generative/blob/775637cafdebbbea68a042b4aff3d2824a5390ba/src/deluge/gui/ui/browser/sample_browser.cpp#L511-L515
[sb-path]: https://github.com/gismya/deluge-generative/blob/775637cafdebbbea68a042b4aff3d2824a5390ba/src/deluge/gui/ui/browser/sample_browser.cpp#L517-L538
[sb-preview]: https://github.com/gismya/deluge-generative/blob/775637cafdebbbea68a042b4aff3d2824a5390ba/src/deluge/gui/ui/browser/sample_browser.cpp#L690-L702
[sb-claim]: https://github.com/gismya/deluge-generative/blob/775637cafdebbbea68a042b4aff3d2824a5390ba/src/deluge/gui/ui/browser/sample_browser.cpp#L833-L845
[sb-multi]: https://github.com/gismya/deluge-generative/blob/775637cafdebbbea68a042b4aff3d2824a5390ba/src/deluge/gui/ui/browser/sample_browser.cpp#L1743
[br-setfile]: https://github.com/gismya/deluge-generative/blob/775637cafdebbbea68a042b4aff3d2824a5390ba/src/deluge/gui/ui/browser/browser.cpp#L448-L487
[ui-close]: https://github.com/gismya/deluge-generative/blob/775637cafdebbbea68a042b4aff3d2824a5390ba/src/deluge/gui/ui/ui.cpp#L197-L216
[kit-write]: https://github.com/gismya/deluge-generative/blob/775637cafdebbbea68a042b4aff3d2824a5390ba/src/deluge/model/instrument/kit.cpp#L146-L160
[snd-write]: https://github.com/gismya/deluge-generative/blob/775637cafdebbbea68a042b4aff3d2824a5390ba/src/deluge/processing/sound/sound.cpp#L3628-L3700
[fs-default]: https://github.com/gismya/deluge-generative/blob/775637cafdebbbea68a042b4aff3d2824a5390ba/src/deluge/storage/flash_storage.cpp#L372
[menu-slice]: https://github.com/gismya/deluge-generative/blob/775637cafdebbbea68a042b4aff3d2824a5390ba/src/deluge/gui/menu_item/defaults/slice_mode.h#L25-L40
