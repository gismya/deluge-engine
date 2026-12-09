# PROTOTYPE: the sound editor screen, three layouts (throwaway)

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

## Run

    flutter run -d macos

Use the Flutter in `gui/.flutter-version` (3.50.1). `--dart-define=LAYOUT=b` (or `c`) opens on another layout. The white bar at the bottom, or ← and →, switches layout. It belongs to the prototype, not the design. The `{}` button at the end of the top bar shows the in-memory state as JSON.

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
