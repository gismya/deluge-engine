# PROTOTYPE: the sound editor screen, three layouts (throwaway)

> **Round 2 (H1, gismya/deluge-engine#199): Kits and samples.** See [Kits and samples](#kits-and-samples-round-2-h1) below. It extends layout C, which the user chose and the shipped Editor follows. Round 1's text follows unchanged; its goldens in `test/goldens/*.png` are as round 1 left them (06117e0).

Answers the wayfinder ticket "What does the sound editor screen look like?" (gismya/deluge-engine#147) on the v2 map (#141). It has three rough, clickable layouts of the editor, on fake state with no Engine and no protocol. Flip between them with the white bar at the bottom. Never merge this branch.

It reuses the v1 prototype's shell, tokens, sizes and components (`prototype/screens`, round 3; `lib/ui.dart` is its design system, trimmed). The settings are the real ones. `data/sound-menu-catalogue.json` is the #145 catalogue (branch `research/sound-menu-catalogue`), and `tool/gen_catalogue.py` turns it into `lib/catalogue.g.dart`. That gives 173 Synth items with their ranges, options and "shown when" rules. `EditorModel.shows` turns each rule into a test on the fake sound, so every layout hides the same things the Deluge's menu hides.

## What all three share

Only the middle of the window changes. Around it:

- **Top bar.** v1's bar, with a third screen, **Editor**, beside Piece and Setup.
- **Preset bar.** The editor's own preset: its file (`SYNTHS/Night Bass 2.XML`), its name, Edited or Saved, and a rename button. Then the five buttons:
  - **Starting sound** opens a list of templates. A pick rolls a new sound within that template's ranges and names it "Untitled …", not saved. The templates (Bass, Lead, Pad, Pluck, Keys, FM bell) are made up, because the map hasn't defined any.
  - **Save** overwrites the file only when you made it and it has changes. Otherwise it's disabled and its tooltip says why.
  - **Save as** is the primary button, because the map says "Save as by default".
  - **Send to Deluge** sends the saved file over MIDI sysex (#144). It's disabled until the sound has a file.
  - **Try in a Piece** lists the open Piece's Parts. A pick makes this sound that Part's working pick.
- **Play strip.** The MIDI input and channel the editor plays from (Any, or 1 to 16), the last note and velocity, a voice meter, and the audition keyboard. Black keys are 48 dp wide here too (v1's known gap), so the keyboard shows fewer octaves and has octave buttons.
- **Status line.** What just happened.

One control works in every layout. A setting is a bar with **−** and **+** around it, and a tap on the bar sets the value at that point. Dragging works too but isn't needed. A choice is a row of 48 dp chips. A cable's amount is the same bar, centred, from −50.00 to +50.00, with Bipolar and Unipolar.

## The three layouts

### A · Pad grid

The Deluge's own shortcut grid is the way in. The 16 × 8 pads are the firmware's `paramShortcutsForSounds` at the pin, in the same places, with the Deluge's shortcut colours muted to a stripe. The two mod-source columns (`modSourceShortcuts`) sit on the right. A pad shows its short name and value. A screen beside the grid, the Deluge's OLED grown up, shows the selected setting, sets it, and lists the cables into it.

- **Second layer.** Tap a selected pad again to get its second layer, as on the Deluge: Env 3 and 4, LFO 3 and 4, voice count, unison spread, compressor ratio, stutter direction.
- **Making a cable.** Select a setting, then tap a source pad. The screen switches to that cable's amount and polarity. Source pads that already feed the setting light up and show their amount. Tap LFO or Env again to get 3 or 4.
- **Hidden settings.** Pads the synth mode doesn't use are greyed, as the Deluge greys them. A tap still selects one and says why it's greyed.
- **The rest.** Anything without a pad goes in **Full menu**, the Deluge's menu as one list with a dot on each item that has no pad. That covers the arp pattern, most of the randomizer, the compressor, DX7, the mod matrix and MIDI out.
- **Sizes.** Under 1240 dp the source columns move into the screen as chips. Under 900 dp the screen goes below the grid.

### B · Synth panel

A front panel, in signal order, scrolling down. Synth mode, Osc 1, Osc 2, FM mod 1 and 2 (in FM only), Mixer and Master come first. Then LPF, HPF, Route, Envelopes 1 to 4 (tabs, with the shape drawn) and LFOs 1 to 4 (tabs). Then Voice, Unison, Arp and Randomizer. Then the FX rack, then the Mod matrix and MIDI out, and last the things that aren't in the preset. Knobs are drawn and never dragged. Tap one to select it, and the edit strip on top sets it, like a hardware synth's one data-entry knob.

- **Making a cable.** Select a knob, tap **Patch a cable**, then tap a source. The strip's second line then sets that cable. A knob shows a coloured dot for each cable into it, and the Mod matrix section lists them all.
- **Hidden settings.** They leave the panel and the sections reflow. Each section header says "N hidden". In FM the oscillator sections become Carrier 1 and 2 and the two FM modulator sections appear.
- **The rest.** It's all on the panel, below the fold.

### C · Module list

The left column lists the sound as modules in collapsible groups: Sources, Filters, Modulation, Play, FX, Output, and Not in the preset (collapsed). Each module has a one-line summary, and the selected one opens to show its main values. The detail pane edits the selected module with one row per setting: name, control, and a cable button.

- **Making a cable.** There are two ways. A row's cable button opens the sources under the row, and the row then sets the new cable's amount and polarity. Or the **Patch cables** module's **New cable** works in two steps: a source, then a destination from every setting that can take it. That module is also the whole mod matrix. An envelope or LFO module lists what it patches to.
- **Hidden settings.** Each module ends with a list of what it hides in this synth mode and why. Modules with nothing to show, such as FM mod 1 and 2 outside FM, leave the list with a one-line reason. **Show hidden** brings them back, greyed.
- **The rest.** Every module is in the list, so nothing needs another place.

## Trade-offs I saw

- **A** is the fastest for someone who knows the Deluge. Every pad is where their fingers expect it, and making a cable is two taps, exactly as on the hardware. It's also the hardest for anyone else. "Freq" in a column headed "Env 1 · LPF" means nothing until you learn the grid, and 50 greyed pads in Subtractive make the grid look half broken. The source columns cost two columns, which is why they move into the screen under 1240 dp. At 1100 × 720 the pads only just clear 48 dp.
- **B** gives the best overview. You see the oscillators, mixer and filters at once, and the knob arcs read like a synth. It runs out of room first, though. At 1440 × 900 only Sound and half of Filters fit above the fold, and at 1100 × 720 only Sound fits. Envelopes, LFOs and FX need a scroll, so it's the layout that looks most like a synth and needs the most scrolling. The single edit strip also means the value you're changing sits away from its knob.
- **C** explains the most. Each module says what it hides and why, cables have a dedicated place, and settings come with names you can read. It's also the least like an instrument. Everything is a row, the shape of the sound (envelope, filter) is never drawn, and it takes a tap to change module before you can edit. It fits every size, and the portrait layout works best here.
- **All three.** The preset bar fits at 800 dp only by shortening labels ("Send", "Try in Piece") and scrolling sideways. The Song's reverb and the clip's bend range sit in every layout, greyed, marked "not in the preset". Whether they belong in the editor at all is an open question.

## Kits and samples (round 2, H1)

The screens G31 to G35 need (spec-v2 §13), on fake state: no Engine, no protocol, no audio. Every name, path and DX7 voice is invented, and every waveform is generated in code (`lib/fake_audio.dart`: synthetic drum hits, a two-bar break, a slow pad, a morphing wavetable). Layout C's rows now look like the shipped Editor's (a knob and its value; the selected row gets the bar with − and +; more than 12 choices is a menu), and so do the preset bar (Open, Close, Undo, Redo) and the play strip's channel menu.

### The screens

- **Kit (G31).** A Kit opens with its drum list beside the module list and the detail pane. The list's first entry is **Kit FX**; then each drum on its note (C1, C#1 …), with its sample and a small waveform. Each drum is a full sound edited with the same modules (the 5 Kit-row items appear in Arpeggiator, Sidechain and MIDI out; Synth-only items hide with "not in a Kit drum"). The **drum bar** over the editing area shows the selected drum (name, drum n of N, note, sample) and renames, moves up or down a note, and removes it. **Add** in the drum list adds a drum after the selected one: from a sample (then the browser), a copy of this drum, or a synth drum. Every list change is one undo step; removing says "Undo puts it back". A **MIDI or gate drum** stays in the list, greyed, on its note: it plays and saves, but isn't edited ("Edit it on the Deluge"). The play strip's keyboard becomes **drum pads** (note 36 + i), a page at a time.
- **Kit FX (G31).** The Kit FX menu as modules: Master (volume, pan, pitch), Kit arpeggiator, Filters, EQ, Delay, Reverb send, Mod-FX, Distortion, Stutter, Compressor, Sidechain. No cables (unpatched).
- **Sample on a waveform (G32).** Under an oscillator's Type, when it plays a sample: the file (path, rate, channels, length, size) with **Browse…**, **Add sample…** and, in a Kit, **Slice…**; then the waveform with its markers. **Start** and **End**, and **Loop start** and **Loop end** when Repeat is Loop. Pick a marker (segmented), then tap the waveform to place it; − and + nudge it by 1 ms (1 sample at ×64), with the time and sample number shown. **Whole | ×8 | ×64** zooms around the selected marker. Outside start to end is dimmed. Reverse, Repeat, Speed, Pitch/Speed and Interpolation stay ordinary rows below. Works the same in a Synth (`sample-loop`) and a drum (`kit-drum`).
- **Sample browser (G32).** Replaces the module list and pane (the drum list and pads stay). Breadcrumbs (SAMPLES › Tape Snares; tap a crumb to go up), folders with their file count, files with a small waveform and size. A tap highlights a file, shows its waveform and auditions it (v1's `Audition`); **Use this sample** assigns it (`osc1.fileName` as an edit, one undo step).
- **Add sample… (G32).** The macOS picker, then `ImportSample`; the browser opens at `SAMPLES/IMPORTED/` with the new file highlighted and tagged **Added**, says it's copied and assigned ("Field Clap 2.wav" because "Field Clap.wav" was taken), and offers **Done**.
- **Wavetable (G33).** The table drawn as its cycles in perspective with the wave-index cycle lit, and that cycle large beside it; "cycle 24 of 64"; **Choose…** opens the same browser in wavetable mode at `SAMPLES/WAVETABLES/`. Wave index stays an ordinary row (with its cables).
- **DX7 (G33).** The loaded voice (name, bank, voice n of 32) and **Load from a bank…**; Algorithm and Feedback; six operator tiles (level arc, ratio) that select an operator; its envelope drawn from rates and levels; its settings as rows; the LFO. **Load from a bank** replaces the editing area: the `DX7/` folder's banks on the left, the bank's 32 voices as a grid. A tap loads the voice at once and plays C3, so you can tap through a bank; each load is one undo step.
- **New Kit from a sample (G32).** In the Starting sound menu: it opens the browser in its own mode ("New Kit from a sample · a Kit with one drum that plays it, ready to slice", **Make a Kit**). The result is an unsaved Kit named after the sample, one drum on C1 playing it, Oscillator 1 open with **Slice…** as the primary button.
- **Collapsing the drum column (G31).** The column's « button, or ⌘⇧D, makes it a 76 dp rail: Kit FX and each drum as its note and name, the selected one lit, still a tap to pick a drum (and + to add one, which opens the column). The drum bar beside it keeps the selected drum's name and actions. At 800 wide the rail sits beside the module list. » or ⌘⇧D opens it again. The choice lasts the session, whatever sound is open.
- **Sending with samples (G34).** A dock under the preset bar: title, a progress bar over every byte, "2.3 MB of 5.5 MB · sample 6 of 6 · about 1 min 26 s left" (37 KB/s), then one line for what's done ("5 sent · 3 on the Deluge already, so not sent"), the file being sent with its percent, and what waits (the Kit file last). **Cancel**; **Hide files** shrinks it. The editor stays usable underneath. While a send runs (and until its dock is closed), a **send trigger** sits in the top bar beside the card item: a send icon in a progress ring and the percentage ("Sent", "Cancelled", "Not sent" when it ends). The dock's – button, ⌘⇧U or the trigger minimizes the dock; then the trigger is the send's only presence, and a tap on it (or ⌘⇧U) brings the dock back, with Cancel. The choice lasts the session. **Cancelled** says what stays on the Deluge and that the Kit wasn't sent. **Done** gives bytes and time and v1's "keeps its old version" note. **The clash** ("Nothing was sent") lists each sample with both sizes, says why nothing was replaced, and says the way out (Add sample… on the drum copies it under a free name, or rename it on the Deluge). The preset's own Replace / Keep both is G27's, unchanged.
- **Slice (G35).** **Slice…** on a one-drum Kit's sample replaces the editing area with the slice view: **Equal slices** (− and + for 2 to 256, and 4 / 8 / 16 / 32 / 64) or **Manual points** (tap the waveform to add a point, up to 64; each point a row with its start, its note, a transpose −/+ from −24 to +24, and delete). Numbered markers on the waveform; "becomes 16 drums, C1 to D#2"; the Once-under-2-s rule stated. **Hear a slice before slicing:** a tap on a slice in the waveform (equal slices) or ▶ on a point's row (manual points) plays that slice's range of the file (`Audition` with a frame range), and the bar under the waveform has ◀ Play slice N ▶ and says what's playing ("Playing slice 6 of 16 · 1.25 s to 1.50 s"); the slice is lit on the waveform with a playhead. A point's transpose is heard after slicing. **Slice into N** replaces the drum with N drums (one undo step); the pads then read Slice 1 … and play each slice through its drum. On a Kit with more than one drum, Slice… explains the one-drum rule instead.

### Decisions (the user, 2026-12-11)

- **The drum list is the drum column**, collapsible to a rail (above).
- **The sample browser opens in the pane.**
- **A long send is the dock**, minimizable to the top bar's send trigger (above).
- **New Kit from a sample** and **hearing a slice before slicing** are in.
- Every button is keyboard-reachable (Tab, then Enter or Space), with a focus ring; ⌘⇧D and ⌘⇧U are the two collapse shortcuts.

The variants the user didn't pick (the drum strip, drill-down, the browser dialog, the send dialog) are still in the code, hidden: `--dart-define=VARIANTS=true` brings back the switcher's variant chip. Their goldens are in `test/goldens/kits/variants/`, for the record. What round 2 said about them: the strip keeps the pane's width but shows 8 to 11 drums with names cut short and scrolls sideways for a sliced Kit; drill-down costs no space but hides the drums while you edit; the browser dialog hides the Kit while you choose; the send dialog blocks the editor for the whole send.

Choices the spec left open that I made without variants: Kit FX is the drum list's first entry; switching drums keeps the selected module (compare two drums' filters); moving a drum is ↑ and ↓ in the drum bar (no drag); add-drum offers three starts; MIDI and gate drums are read-only; the play strip shows drum pads for a Kit; markers are placed by a tap after picking which; a DX7 voice loads on tap.

### Names in §13 I'd change

- **`soundSources.<i>`: count every drum, not every `<sound>`.** `<soundSources>` holds `<sound>`, `<midiOutput>` and `<gateOutput>` drums in one order (`Kit::readFromFile`, `kit.cpp`), and note 36 + i follows that order. With a MIDI drum in the middle, "the i-th `<sound>`" names a different drum than the i-th row and pad.
- **Sample markers:** `osc<n>.zone.startSamplePos`, `osc<n>.zone.endSamplePos`, `osc<n>.zone.startLoopPos`, `osc<n>.zone.endLoopPos` (the XML's `zone` attributes, §5.3's path style), for the four LoopPoint items.
- **DX7:** if `osc<n>.dx7patch.<byte>` means a byte offset, use the DX7's own names instead: `osc<n>.dx7patch.algorithm`, `osc<n>.dx7patch.op3.outputLevel`, `osc<n>.dx7patch.op3.rate1` … Undo labels, status lines and §14's `set` read them.
- **`KitChanged`** should say what the list holds: `drums[]{name, kind (sound, midi, gate), sample_path}`, plus the removed drum's XML.
- GUI words only: the slicer's region and manual modes show as **Equal slices** and **Manual points**. **Kit FX** stays (the Deluge's own menu name).

### What the prototype found missing or wrong in §13 and the G tickets

- **Loop points (§13.2, G32).** The Deluge's marker editor has four markers (`MarkerType` START, LOOP_START, LOOP_END, END) and the XML has `startLoopPos` and `endLoopPos`. §13.2 lists only start and end. The prototype shows the loop pair when Repeat is Loop.
- **Zoom needs a range (§13.2).** `GetWaveform{path}` gives about 2000 pairs for the whole file: at ×64 on an 8 s file that's 30 pairs, too coarse to place a marker by the sample. It needs `GetWaveform{path, from, to}` (`sample-zoom` draws what that would give).
- **MIDI and gate drums (§13.1).** A Kit file can hold them; §13.1 says each drum is a full Sound. Say what the editor does with them (here: listed, played, saved unchanged, not edited) and fix the index (above).
- **Kit FX has a Kit arpeggiator (§13.1, E52).** The Kit FX menu's `kitArpMenu` (and its randomizer) isn't "unpatched GlobalEffectable params", and each drum has "Include in Kit Arp".
- **DX7 banks live in `DX7/` (§13.2, §13.4).** The firmware's DX7 browser opens `DX7` (`dx_browser.cpp`), but `ListFolder` is described over `SAMPLES` only. It must list `DX7/` (`.SYX`) too, or `ListDx7Bank` has nothing to pick from.
- **`SliceSample` has no reply or undo (§13.6).** Say it answers `KitChanged` with the replaced one-drum Kit's XML, so one undo restores it. Because the slicer needs a one-drum Kit, "slice again with 8 instead of 16" is undo, then slice.
- **No way to make a one-drum Kit.** The app opens Kits and rolls Kit templates (§13.7), but has no "New Kit" and no "New Kit from a sample…". To slice a WAV you'd remove drums one by one. Suggest **New Kit from a sample…** (a fixed one-drum Kit template) in Starting sound and on the empty screen.
- **Slices are silent until sliced.** v1's `Audition` plays whole files, so manual points can't be heard before **Slice** (the Deluge places them while the sample plays). Optional: `Audition{path, from, to}`.
- **The clash is a dead end (§13.5, G34).** The spec stops the send; the GUI can only explain. The way out (Add sample… copies the file under a free name, then send again) should be in G34's text.
- **"A short progress indicator" (§11.11) doesn't fit sending with samples.** With samples it's minutes; G34 should say the progress doesn't block the editor, and that Send is disabled while a send runs.
- **Multisample oscillators.** A Synth oscillator can hold several sample ranges (`sampleRanges`); §13.2 covers one `fileName`. Say what the GUI shows (suggest: "Multisample, N zones: edit on the Deluge", read-only).
- **Wavetable cycles.** Peaks can't draw one cycle at the wave index. The GUI needs the cycle length (2048 frames for the Deluge's wavetables); suggest `Waveform.cycle_frames`.
- **§13.6's heading** still says "(if H1 keeps it)"; the slicer is in (2026-12-10).

### Goldens

`test/goldens/kits/<scene>-<size>.png`, from `flutter test --update-goldens test/kits_test.dart`. The reference set (what G31 to G35 follow) at 1440×900, 1280×800, 1100×720 and 800×1280: `kit-drum`, `kit-drums-collapsed`, `kit-fx`, `kit-add-drum`, `browser`, `add-sample`, `new-kit-browse`, `new-kit`, `sample-loop`, `wavetable`, `dx7-edit`, `dx7-bank`, `send-progress` (the dock, the trigger lit), `send-collapsed` (only the trigger), `send-clash`, `slice`, `slice-audition`, `slice-manual`, `sliced`. More states at 1440×900: `kit-removed`, `kit-midi-drum`, `sample-zoom`, `wavetable-browse`, `send-cancelled`, `send-done`, `slice-audition-manual`, `slice-refused`. The variants not picked, at 1440×900, in `variants/`: `kit-drum-strip`, `kit-drum-drill` (also at 800×1280), `kit-fx-strip`, `kit-fx-drill`, `sliced-strip`, `sliced-drill`, `browser-dialog`, `send-progress-dialog`, `send-clash-dialog`. `test/editor_test.dart` (round 1) is skipped: the shell and layout C's rows have changed since.

### Files (round 2)

- `lib/kit_model.dart`: the fake card (SAMPLES, DX7 banks), sounds, drums, Kits, the browser, send and slicer state.
- `lib/kit_actions.dart`: what the screens do, each with the message the real GUI would send.
- `lib/kit_catalogue.dart`: the Kit-row items, the Kit FX menu and a DX7 subtree, by hand.
- `lib/kit_layout.dart`: the Kit layout and its three drum-list variants, the drum bar, add-drum, drum pads.
- `lib/sample_views.dart`: the sample, wavetable and DX7 panels, the sample browser, the DX7 bank picker.
- `lib/slice_view.dart`, `lib/send_view.dart`: the slicer and the send dock or dialog.
- `lib/fake_audio.dart`: generated waveforms and the painters.
- `lib/scenes.dart`: the switcher's scenes (also the goldens').

## Run

    flutter run -d macos

Use the Flutter in `gui/.flutter-version` (3.50.1). It opens on the Kit. ⌘⇧D collapses the drum column, ⌘⇧U the send dock. `--dart-define=SCENE=slice` (any id in `lib/scenes.dart`) opens on another scene; `--dart-define=LAYOUT=b` opens on a round-1 layout. The white bar at the bottom, or ← and →, switches scene (round 1's three layouts are the last scenes), and (with `VARIANTS=true`) its second chip cycles the scene's variant. The Open button in the preset bar lists the fake sounds. It belongs to the prototype, not the design. The `{}` button at the end of the top bar shows the in-memory state as JSON.

## Screenshots without running

    FLUTTER_ROOT=$(dirname $(dirname $(readlink -f $(which flutter)))) flutter test --update-goldens test/editor_test.dart

This writes `test/goldens/<layout>-<size>.png` for each layout at 1440x900, 1100x720 and 800x1280, plus `<layout>-patching-1440x900.png` (LFO 1 being patched to Osc 2 pulse width) and `<layout>-fm-1440x900.png` (FM, what it hides and what it adds).

## Regenerating the data

    python3 tool/gen_catalogue.py

It reads `data/sound-menu-catalogue.json` and writes `lib/catalogue.g.dart`. The grid's pad positions and colours in `lib/layout_grid.dart` were written by hand from `paramShortcutsForSounds`, `paramShortcutsForSoundsSecondLayer` and `modSourceShortcuts` at the pin.

## Files

- `lib/main.dart`: the app, the layout switch, the state panel, and the design intent.
- `lib/shell.dart`: the window. Top bar, preset bar, play strip, status line, layout switcher.
- `lib/layout_grid.dart`, `lib/layout_panel.dart`, `lib/layout_modules.dart`: layouts A, B and C.
- `lib/controls.dart`: controls all three share (value bar, chips, sources, cable bar, keyboard, knob arc).
- `lib/model.dart`: fake state, the "shown when" rules, cables, and the five buttons' fake effects.
- `lib/catalogue.dart`, `lib/catalogue.g.dart`: the #145 items.
- `lib/ui.dart`: v1's design system.
- `assets/fonts/`: Inter 4.1 (SIL Open Font License).

## Not in the prototype

Rename, the file browser, the sample editor and the DX7 editor are buttons that say so. Cable rules are only part of `Sound::maySourcePatchToParam`: global and local scope, X to pitch, an LFO to its own rate. Depth cables (a cable on a cable's amount) aren't shown. Values show as the Deluge's 0 to 50, not in Hz or ms.
