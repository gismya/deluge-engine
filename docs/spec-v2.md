# deluge-engine v2 spec: sound editing

v2 adds a sound editor to the app. It has its own preset, played live from MIDI beside the Setup, and it edits everything the Deluge's sound menu edits. It saves with the firmware's own writer to the card folder, sends the saved file to a Deluge, tries the sound in a Piece, and makes Starting sounds from built-in templates.

This spec builds on the [v1 spec](spec.md). Everything in v1 still holds unless a section here changes it, and §3 lists every v1 section that changes. Section numbers in this file refer to this file; "v1 §N" refers to `spec.md`. §20 lists every default this spec took where the decisions were silent.

Terms are in [GLOSSARY.md](../GLOSSARY.md). Generative-mode terms keep the firmware's meanings. In particular a Section is a part of a Piece; a Starting sound's parts are **areas** (§8.5).

Background:
- [edit-findings.md](edit-findings.md): the spike that edited a playing preset and saved it with the firmware's writer, spike code on branch `spike/edit-preset` (f85fce1).
- [ADR 0001](adr/0001-engine-owns-the-sound-being-edited.md): the Engine owns the sound being edited.
- `research/sound-menu-catalogue.md`, `.json` and `sound_menu_catalogue.py` on branch `research/sound-menu-catalogue` (17b70e2): what the sound menu edits, and the generator §4 moves into this repo.
- `research/deluge-file-transfer.md` on branch `research/deluge-file-transfer` (ae5e70b): the smSysex file API.
- `research/slicer-size.md` on branch `research/slicer-size` (2df5ce7): the slicer.
- `prototype/editor/` on branch `prototype/editor` (06117e0): the reference design for the Editor screen (§11); at a73e0b1, its Kits goldens are the reference for the Kits-and-samples screens (§13.0).
- The decisions: [the map](https://github.com/gismya/deluge-engine/issues/141) and its closed tickets #143 to #149, #152, #154 to #157. Each decision is in a ticket's resolution comment. The spec ticket is [#150](https://github.com/gismya/deluge-engine/issues/150).

## 1. Goals and non-goals

v2 does five things, all in the app:

1. **Edit a Synth preset** while it plays from MIDI: every setting the Deluge's sound menu edits, patch cables included.
2. **Save it** with the firmware's own writer to the card folder, so a Deluge loads it as its own file.
3. **Send a saved file to a Deluge** over MIDI.
4. **Try the sound in a Piece:** render the current Piece with the sound on a Part, against the current A.
5. **Make Starting sounds:** roll a new sound from a built-in template, within that template's ranges.

Then, last: Kits and samples in the editor (§13), and agent access through the CLI and a skill (§14).

The bar for sound stays v1's: not audibly different from the Deluge, never bit-exact. A saved file must reload to the same sound, which §12 checks.

Out of scope for v2: §16.

## 2. Standing rules

v1 §2 holds, with these changes and additions:

- **Merging in this repo** (changes v1 §2): the agent may merge its own PRs when a review pass found nothing it must fix and the local checks passed on its final head with current `main` merged in (AGENTS.md → Checks). **Changed 2026-12-10 (user):** there is no CI; the user removed the macOS runner because the tests run locally anyway. **A PR that only changes documentation** (Markdown under `docs/`, `GLOSSARY.md`, `README.md`, `AGENTS.md`, skill text) needs only `python3 tools/check.py --only guards` (it confirms the PR holds no WAV, image or build output).
- **Firmware seams** follow v1 §2 and §4. v2's seams are in §4.4.
- **The small-copy rule** (changed 2026-12-10, user; changes v1 §2's "never a copy or a rewrite"): when the firmware has no function the Engine can call, host code may repeat a small part of it, tens of lines (up to about 100 per feature, across the functions it follows), instead of a seam. It follows the firmware's calls and constants exactly, names the function and firmware commit it follows in a comment, and a text-hash guard covers each function it follows: the startup guard's pattern (v1 §3.4): a `COPIES` row in `tools/startup_guard.py`, run by `check.py`'s `guards` step with `--copy NAME` under `--firmware-dir`, with a hashes file holding `checked_at_firmware` and an `--update` mode. A pin move that changes a hashed function fails the guard, and that PR brings the copy up to date before `--update`. A bigger copy, or a firmware change worth having for itself (a bug fix, 64-bit hygiene), stays a seam. The slicer (§13.6) and the song-level read (#135, closed; its guard is #224) are cases.
- **Writing to the card folder** (new): the Engine writes there only to save a sound (§6), to bring a sample in (§13.3), and for agents (§14). It writes a new file, or overwrites an own file (§6.2). It never deletes a file in the card folder, and it never writes into a card image: images change only by the v1 §3.6 refresh.
- **Starting-sound templates are CC0 data written by hand in this repo.** Never derive one from a factory preset, a factory sample or any file on the factory card.
- **Test content** stays v1's: CI uses `pack/` and fixtures the repo generates, including the templates and sounds rolled from them.
- **No speakers, timeouts, no listening verdicts:** as v1 and `AGENTS.md`. **Agents never send to a real Deluge:** CI and agents use the fake Deluge (§7.3), and a real one is the user's (H3).

## 3. What changes in v1

| v1 section | Change | Here |
|---|---|---|
| §1 Goals | v2's goals | §1 |
| §2 Standing rules | the local-check merge gate (no CI); the small-copy rule ("never a copy or a rewrite" gives way to small guarded copies); writes to the card folder | §2 |
| §3.1 Processes | the live Engine also runs the Editor sound and a Deluge sender; render workers also roll Starting sounds | §5, §7, §8.3 |
| §3.3 Repo layout | adds `catalogue/` (the catalogue), `templates/` (the Starting-sound templates), `engine/edit/` and `engine/roll/` (C++), `skills/` (the agent skill) | §4.1, §8.2, §14.3 |
| §3.5 Platform layer | Apple-only code: the CoreMIDI backend gains an output and a Deluge source | §7.1 |
| §3.6 Storage | **the write path:** saves reach the card folder; late files; the image refreshes after a save | §6 |
| §3.8 Threads | the Deluge sender thread; edit commands and ramps on the engine thread | §5.6, §7.1 |
| §3.9 CLI | `roll`, `send`, `templates`, `get`, `set`, `save-as`; `render --metrics` | §7.4, §8.3, §14 |
| §5 Setups | the Editor sound plays beside the Setup on its own channel; Audition's channel moves | §5.2 |
| §6.1, §7.5 Pieces | a Sound pick can carry preset XML, or name the Editor sound | §9 |
| §6.6 Pieces live | the Editor sound leaves and comes back like the Setup; `PlayPiece` takes XML picks | §5.8, §9 |
| §7.2 Versions | `protocol_version` 2; new capabilities | §10.1 |
| §7.3 State | **the one exception** (ADR 0001): the Engine owns the Editor sound | §10.2 |
| §7.4 Messages | `SetSetup` gains the editor channel; `SetDevices` and `Devices` gain the Deluge port; the Catalog refreshes after a save | §10 |
| §8 GUI | a third screen, Editor; reference design `prototype/editor` | §11 |
| §9 Parity | saved files | §12 |
| §10 Host behaviour | card writes are no longer all dropped: saves, imports and agents' files reach the card folder; the Engine ignores the firmware's MIDI routing file (`GENERATIVE/MIDI OUT.XML`), so every Part plays as sound | §6, §20 |
| §11 CI | the catalogue check, the editor, roll, send and agent tests | §17 |
| §12 Packaging | the templates are built into the `deluge-engine` binary, so the bundle still holds one file | §8.2 |
| §13 Order and tickets | v2's | §18 |
| §14 Running unattended | HITL tickets, docs-only merges, v2's risks | §19 |

## 4. The settings catalogue

The catalogue is the list of every Setting the Deluge's sound menu edits, generated from the firmware source. The Engine, the GUI, the templates and the agent skill all work from it.

### 4.1 Where it lives

- The generator moves from branch `research/sound-menu-catalogue` to `tools/sound_catalogue.py`. Its hand-kept table per menu-item class (`CLASSES`) moves with it.
- It writes three files, all committed:
  - `catalogue/sound-menu.json`: the catalogue.
  - `gui/lib/catalogue/catalogue.g.dart`: the GUI's table.
  - `engine/edit/catalogue.g.inc`: the Engine's table (§5.4). A test translation unit includes it, so the build compiles it from E40 on, before any editor code uses it.
- `python3 tools/sound_catalogue.py --check` fails when any firmware input or menu-item class source changed since the last run (each is hashed), or when regenerating changes any of the three files. `tools/check.py`'s `guards` step runs it. A pin move then fails until someone re-reads the classes it names, updates `CLASSES` and regenerates.

### 4.2 What it holds

**A Setting is one value the preset file stores.** A menu item is how the Deluge edits one. Most items edit one Setting; E40 settles the rest by these rules and records each odd item in the catalogue:

- **An item that writes two stored values that mean something apart** gives two Settings that share the item. The five transposes (master, two oscillators, two modulators) are each `transpose` and `cents`.
- **An item whose stored values only mean something together** is one Setting with a text value the catalogue defines. A sync (sync type and sync level) is the known case: its value is `<syncType>:<syncLevel>` with the file's stored values. Stutter direction follows the same rule if it stores more than one value.
- **Not Settings:** the arp Preset item (a shortcut that sets `arpMode`, `noteMode` and `octaveMode`, which are Settings) and the 6 actions.
- **Cables shown as rows:** Vibrato (`lfo1 → cable.pitch`) and Sidechain > Volume ducking (`compressor → defaultParams.volume`, §5.3; the file writes the sidechain source as `compressor`) are patch cables. Their module shows them as rows, and their value is the cable's amount.
- **Cable destinations:** the catalogue lists every destination a cable can have, each with its protocol name (§5.3), its firmware param and its `<patchCable>` name, and which sources reach it.
- **The value is the stored one** even where the menu shows another. The catalogue maps it to the display. Max Voices is the known case: the file stores what the menu shows as 0 as 127.

Per Setting, as the research found (#145): its menu path and label, where it is stored (patched param, unpatched param, patch cable, field on `Sound`, `Source`, `ModControllableAudio` or `ArpeggiatorSettings`, DX7 patch, or not in the preset), its **name** (§5.3), the param ID for params, the `<patchCable>` destination name where it differs from the Setting name, the range and the Deluge's display scaling, the enum values with their stored strings, "shown when", and:

- `menu_item`: the firmware's menu-item global and its C++ class, so the Engine can reach it (§5.4);
- `route`: how the Engine sets it (§5.4), and `read_only` for a Setting no route can set yet;
- `roll_area`: the Starting-sound area it belongs to (§8.5);
- `cuts_voices`: true for the Settings whose change kills the Sound's voices (synth mode; oscillator type to or from sample, wavetable, DX7 or input);
- `pad`: its place on the shortcut grid (`paramShortcutsForSounds`, `paramShortcutsForSoundsSecondLayer`, `modSourceShortcuts`), parsed from the firmware like the tree, for the pad grid view (§11.6);
- `hidden_reason`: a short text made from "shown when", such as "FM doesn't use the oscillator type".

The **15 items that are not in the preset** stay in the catalogue, marked `not_in_preset`: the Song's reverb (9 items: all but reverb amount, which is the sound's), its reverb sidechain's attack, release and sync (3), the clip's two bend ranges and its play direction (3). The editor leaves them out (§11.4) except in the stretch goal (§15).

### 4.3 Known gaps to fix in E40

- The catalogue lacks the options for the Mod-FX type and for interpolation.
- It lists the filter modes HPF-first.
- It repeats Noise and the DX7 items.
- It has no pad grid positions.
- `reverbSidechainAttackMenu`, `reverbSidechainReleaseMenu` and `reverbSidechainSyncMenu` edit the Song's reverb sidechain (`forReverb`), but the research emits them as kind `mca` with `sidechain@…` names, which collide with the Sound's own sidechain. Classify them as kind `song`, `not_in_preset`, with names of their own.
- The compound items need the rules of §4.2.
- "Shown when" is a hand reading of each class's `isRelevant()`, not checked against the firmware. **E43 checks it:** the Engine walks the real menu items in each synth mode and oscillator type and calls `isRelevant()` (§5.5), and a test fails where the catalogue disagrees. The fix goes in `CLASSES`.

The prototype's generator (`prototype/editor/tool/gen_catalogue.py`) patched the first three. Fix them in the generator, not by hand in the JSON.

### 4.4 Firmware seams

v2 needs none for the Synth editor. The spike drove every edit and the writer with stock calls (edit-findings §5).

| # | Seam | Why | When |
|---|---|---|---|
| S9 | a public read-only accessor for `Submenu::items` | to reach a menu item the Engine can't name through `extern` (§5.4) | only if E42 or E43 finds such an item. Release unchanged (an unused inline member). |

S8 (`Slicer::sliceIntoKit`, ticket F9) is dropped: the user chose host code for the slicer on 2026-12-10 (§13.6).

**A seam found during a ticket** (S9, a `.syx` loader for §13.4, any other): if the small-copy rule (§2) covers it, the implementer writes the copy with its guard in the same ticket and names it in the handoff. Otherwise the implementer reports it in the handoff and the PR. The orchestrator cuts the F ticket. The E ticket lands without the item that needs the seam, and a follow-up ticket, blocked by the F ticket, adds it. A ticket never waits on a seam it found.

## 5. The editor in the Engine

### 5.1 The Editor sound

- The **Editor sound** is one preset the live Engine plays for the editor. There is at most one. It is a Synth in v2's core, and a Kit after §13.
- It is one more instrument in the running song, built like a Binding (v1 §5): an always-active session clip, its MIDI input set to the editor channel (§5.2). **Its clip is the firmware's current clip,** because the menu items work on the current clip (edit-findings §2.1).
- **Opening always goes through XML.** The Engine reads the preset's bytes (from the card image, a late file, or the message), writes them into its overlay at `_ENGINE/OPEN.XML`, and loads that. So the Editor sound never shares an instrument with a Binding that has the same path, and a Binding's preset opens as a copy (#146).
- It keeps the name and the source path the GUI gave. Saving sets them to the new file (§6.1).
- Opening another sound releases the old one's notes, frees it once its tail is silent (as v1 §5 frees a replaced preset), and loads the new one beside it.
- The Engine keeps nothing across a restart: the GUI opens the recovery copy again (§5.7).

### 5.2 Where it plays

- `SetSetup` gains `editor_channel` (§10.3). 0 means **Auto**: the highest channel with no Binding. A number 1 to 16 is that channel.
- The editor channel is part of the Setup's whole state. A `SetSetup` that gives the editor a channel a Binding uses is refused as a whole, as a channel given twice is (v1 §7.4). The GUI never sends one: binding the editor's channel in Setup moves the editor to Auto.
- **With an empty Setup, Auto plays from every channel.** The firmware's `midiInput` matches one channel, so the host rewrites the channel of every incoming external channel message to the editor's channel before the DIN stand-in. The rewrite runs only while the Editor sound is loaded, so it stops while a Piece plays live (§5.8). Notes the Engine sends itself (Audition, `Note`) aren't rewritten. `SetupApplied` then reports the channel the sound listens on in `editor_channel` and sets `editor_all_channels`. Fallback, if the rewrite breaks something: route the Editor sound by MIDI follow, as the CLI's single preset is (v1 §5), and record it.
- With all 16 channels bound, Auto has no channel. The Editor sound then plays only from the on-screen keyboard (`Note` on channel 0 means "the editor", §10.3), and `SetupApplied.editor_channel` is 0.
- **Audition** (v1 §5) moves to the highest channel that has neither a Binding nor the editor.

### 5.3 Names and values

- **A Setting is named by its place in the preset file:** the path below the root element, dot-separated, with attributes and child tags alike (the reader treats them the same). For example `osc1.type`, `defaultParams.lpfFrequency`, `defaultParams.envelope1.attack`, `lpfMode`, `arpeggiator.arpMode`. The catalogue holds every name. These are Deluge names (v1 §7.8), and one name per Setting avoids the firmware's two-names trap (#145).
- **A patch cable is named by its source and its destination.** The source is as the file writes it (`lfo1`, `envelope2`, `velocity`). The destination has one protocol name, from the catalogue's list of cable destinations (§4.2). **Every cable has exactly one name, and two cables never share one.** The Engine translates the name to the firmware's destination param and its `<patchCable>` name, which differs from the preset's name for 27 params.
  - **Where a single-Setting menu item makes the cable,** the destination is that item's Setting name (`defaultParams.oscAPulseWidth`), as #146 decided. The menu's own reroute counts: patching **Volume** (`defaultParams.volume`, which stores `GLOBAL_VOLUME_POST_FX`) makes a cable to `LOCAL_VOLUME` (the `velocity → volume` cable most presets carry), or to `GLOBAL_VOLUME_POST_REVERB_SEND` from the sidechain source (`compressor` in the file), which is **Sidechain > Volume ducking**. The forward reroute is in `gui/menu_item/patch_cable_strength/regular.cpp:51-62`, guided by `Sound::maySourcePatchToParam` (`sound.cpp:1355-1362, 1486-1499`); `source_selection/regular.cpp:41-56` and `patch_cables.cpp:149` map `LOCAL_VOLUME` and `GLOBAL_VOLUME_POST_REVERB_SEND` back to Volume (to reroute for a newly chosen source, and to blink the shortcut). **The volume names split by source alone:** `defaultParams.volume` is `LOCAL_VOLUME` from any source but `compressor`, and `compressor → GLOBAL_VOLUME_POST_REVERB_SEND`; `cable.localVolume` is `compressor → LOCAL_VOLUME`. A name with the wrong source (`velocity → cable.localVolume`, `compressor → cable.volumePostReverbSend`) is an unknown name and refused, never aliased. Whether the firmware allows a cable (envelopes on volume, `note` in a Kit drum, …) decides only whether an edit may make or change it (§5.4), never its name, since that changes with the sound's state.
  - **Where the destination has no single Setting,** it gets a catalogue name under `cable.`, which never collides with a Setting name:
    - **The five pitch adjusts.** The Transpose items patch to them, but each Transpose is two Settings (`transpose`, `cents`, §4.2), so none names the cable: `cable.pitch` (`LOCAL_PITCH_ADJUST`, master Transpose; also **Vibrato**'s `lfo1 → pitch` and the MPE Y and aftertouch cables to pitch; `x → pitch` is refused and dropped on read, since pitch bend is built in), `cable.oscAPitch`, `cable.oscBPitch`, `cable.modulator1Pitch`, `cable.modulator2Pitch`.
    - **Volume targets the menu never makes,** which files can still hold: `readPatchCablesFromFile` (`patch_cable_set.cpp:902-941`) doesn't drop cables `maySourcePatchToParam` disallows, and the writer saves them back. `cable.volumePostFX` (a cable straight to `GLOBAL_VOLUME_POST_FX`, from any source), `cable.volumePostReverbSend` (`GLOBAL_VOLUME_POST_REVERB_SEND` from any source but `compressor`), and `cable.localVolume` (above).
  - **A cable whose destination isn't a patched param** (an unknown name read as `GLOBAL_NONE`, an unresolved pre-3.2 `range` (`PLACEHOLDER_RANGE`), or an unpatched sound param, which `fileStringToParam(…, allowPatched=true)` can return) has no protocol name. The Engine keeps it and saves it back as the firmware does (`GLOBAL_NONE` and an unresolved range are written as `destination="none"`), leaves it out of `cables[]`, and reports it once in `SoundOpened`'s warnings. E40 checks the unpatched-param case in the firmware and records it (it may be a firmware bug for `docs/upstream-candidates.md`).
  - The Engine keeps disallowed cables as the firmware does: read, shown, saved back, never made by an edit. **An edit may delete one (amount 0); changing its amount or polarity is refused** (§5.4), and the GUI greys its amount and polarity (§11.5). E40 derives the whole list from `patch_cable_strength/regular.cpp`, `maySourcePatchToParam` and the patching code. Where the firmware differs from the cases above, the firmware wins, and E40 records it.
- A cable on another cable's amount also names the cable it controls: its `destination` is the controlled cable's destination and `depth_of` is the controlled cable's source (for a volume cable, the split above uses `depth_of`, not the depth cable's own source). **Its amount and polarity are its values.** #146 put polarity in the cable's name; this spec departs from that because the firmware keeps one cable per source and destination, so a polarity in the name would let two names point at one cable (§20).
- **A value is what the file stores:** a raw integer for a param or cable amount (exact, so it saves losslessly), and the file's string for an enum or text field (`saw`, `24dB`, a sample path). Never a menu index: option lists shift by mode (§5.5).
- The GUI shows values as the Deluge does (0 to 50, ±25 pan, cents, option names) with the catalogue's scaling. Agents' CLI does the same (§14).

### 5.4 Applying an edit

Edits run on the engine thread, through the v1 command queue (v1 §3.8), one at a time. The route per kind:

| Kind | Route |
|---|---|
| patched and unpatched params | `AutoParam::setCurrentValueInResponseToUserInput` on the Editor clip's model stack (`getPatchedAutoParamFromId`, `getUnpatchedAutoParamFromId`) |
| patch cables | `PatchCableSet::getAutoParamFromId(…, allowCreation)`, then the same setter. Amount 0 deletes the cable, in the firmware's own code. Never touch the model stack after a 0. |
| everything else | **the menu route:** the firmware's menu item through `SoundEditor::setup`, `setValue`, `selectEncoderAction(0)`, so each leaf's own `writeCurrentValue` runs with its kill rules, patching redos and knob swaps |

- **The Engine's table** (`engine/edit/catalogue.g.inc`) maps each name to its route: the param ID, or the menu-item global declared `extern` with its class. The compiler checks every ID and class, so a pin that renames one fails the build. Without RTTI, the class is how the Engine knows the item's value type.
- If an item can't be declared `extern` (a `static` or an unnamed namespace), seam S9 (§4.4).
- **When the menu route doesn't work for an item** (it needs UI state, or its value type can't be set through `setValue`), in this order:
  1. the public firmware setter the item itself calls (`Sound::setSynthMode`, `Source::setOscType`), as the spike did (edit-findings §2), with the same kill and patching calls around it. The handoff names the item and the setter.
  2. else a copy of the item's `writeCurrentValue` body under the small-copy rule (§2), with its guard. The handoff names the item.
  3. else the Setting ships `read_only`: marked in the catalogue, shown greyed in the GUI, and listed for the user in the handoff and the state file.

  Never park E43 over an item: it lands with the rest.
- **Order inside one edit:** Settings that change what shows first, then the other Settings in the order given, then cables. So an undo that restores a synth mode and the values it reset works in one step.
  - **Which Settings change what shows** is the catalogue's `changes_shown`: every Setting another Setting's "shown when" reads (synth mode, oscillator types, filter modes, Mod-FX type, arp mode, polyphony, stutter direction). E43 checks "shown when" against the firmware's `isRelevant()`, so the list follows the firmware.
  - **The first pass** tries them in the order given against what shows now, then tries the refused ones again, until a round applies none. A Setting another one shows applies whichever the edit lists first.
  - **Two Settings that can't both hold** (a Sample oscillator hides the synth mode, and ring mod offers no Sample: `{osc1.type: sample, mode: ringmod}`): the one that can apply first, in the edit's order, wins, and the other is refused. The edit's order decides, but a Setting listed first that is hidden at the start loses to one listed later that applies. A reply lists its changes in catalogue order, so an undo built from it in that order puts the synth mode before the values it reset.
  - Errors come back in the edit's order.
- **Ramps.** An edit marked `drag` applies at once: a drag is already many small steps. Any other change to a param (a typed value, an undo, an area roll) steps from the current value to the new one in 32 host steps 2 ms apart (about 64 ms of virtual time). A cable amount ramps the same way between two non-zero amounts. Making a cable and deleting one (amount 0) apply at once, since a ramp can't pass through 0 without deleting the cable. A new edit to the same param replaces its ramp. Fields and enums don't ramp. Generative's `setLiveRamp` isn't used: it doesn't move with the transport stopped.
- **Settings that kill voices** (`cuts_voices`): the Engine calls `Sound::fastReleaseAllVoices`, waits 10 ms of virtual time, then applies. Held notes stay silent until their next note-on. They aren't retriggered.
- Unison count and filter mode apply as they are. They step a sounding voice, as the Deluge's own knob does (edit-findings §2).
- **Refusals,** per item: an unknown name, a value of the wrong type, a `read_only` Setting (one already at the value asked for is no change and no error, E53), a Setting that is hidden after the first pass and whose value differs from the one asked for (a hidden Setting already at that value is no change and no error), or a cable the firmware refuses (`Sound::maySourcePatchToParam`): making one, or changing the amount or polarity of one kept from a file. Deleting one (amount 0) is allowed. The rest of the edit still applies. Out-of-range values are clamped by the firmware's own code, and the reply gives the clamped value.

### 5.5 What the Engine reports

- After each edit, the Engine reads every Setting in the catalogue and every cable, and compares with before. **A param that is ramping reads as its target.** The reply (`SoundChanged`, §10.3) lists **every value that changed with its old and new value,** side effects included: old is the value before the edit (before its ramp), new is the value it ends at (the ramp's target). The GUI builds its undo from these.
- **Visibility comes from the firmware.** The Engine calls each menu item's `isRelevant()` on the Editor sound, as the Deluge's menu does, and sends the list of hidden Settings, each with the catalogue's `hidden_reason`, whenever the list changes. The catalogue's "shown when" is only documentation and a test (§4.3).
- **Options come from the firmware too.** For each choice Setting the Engine sends the options its item's `getOptions()` offers now, as stored strings with their labels, whenever they change. Ring mod offers fewer oscillator types; the oscillator type list drops DX7 where DX7 isn't allowed. The GUI never keeps menu indices.
- A sample Setting shows only with a sample loaded, as on the Deluge.
- The Engine releases the voices for any change to a `cuts_voices` Setting, even where the firmware wouldn't; the editor builds sounds, and how a change between options sounds while a note is held doesn't matter (user, 2026-12-10).

### 5.6 Threads and rates

- The GUI sends drag edits as they come, at most 60 a second, combining the ones in between. The Engine applies each in turn.
- Reading every Setting after an edit is about 200 reads on the engine thread, well under a millisecond. If a profile shows otherwise, the ticket finds a cheaper diff and records it.
- The rates (60 a second, 64 ms, 10 ms) are guidelines. A ticket may lower them if that makes it simpler, and says so.

### 5.7 The recovery copy

- **The overlay writer** (E44) writes the Editor sound with the firmware's writer into the overlay at a path and reads it back through FatFS: the three calls of §6.1 step 2 and the read of step 3. The recovery copy, `GetSoundXml`, an `editor` pick (§9), `PlayPiece` (§5.8) and `SaveSound` all use it. **It finishes any running ramp first,** jumping each param to its target, so what it writes is what the GUI was told.
- About 1 s after the last edit, the Engine writes the Editor sound to `_ENGINE/EDITOR.XML` and sends it as `SoundXml`. It also sends one in answer to `GetSoundXml`.
- Overwriting one overlay file again and again must not grow the overlay without bound. E44 tests it: about 1000 recovery writes, and the overlay's size stays flat after the first few.
- The GUI keeps it (§11.8). After an Engine restart, the GUI sends the card, the Setup and the devices again, then `OpenSound` with the recovery copy.
- **A recovery copy that freezes the Engine** must not loop. If the Engine fails within 5 s of opening a recovery copy, the GUI opens nothing next time, keeps the file and says so in the status line.

### 5.8 Beside Setups, Auditions and live Pieces

- Setup changes don't touch the Editor sound, except a `SetSetup` that moves its channel.
- **`PlayPiece`** (v1 §6.6) unloads the Editor sound with the Setup: the Engine writes it to `_ENGINE/EDITOR.XML`, frees it, and loads it back after `StopPiece`. Its values are the same, so the GUI's undo stays valid. While a Piece plays live, `Edit`, `OpenSound` and `SaveSound` get `ErrorReply`.
- The editor never offers Play live (#149).

## 6. Saving

### 6.1 How the Engine saves

`SaveSound{path, overwrite}`:

1. **Check the path.** It is under `SYNTHS/` for a Synth (`KITS/` for a Kit), ends in `.XML`, has no `..` component, and its name has no `/ \ : * ? " < > |`, no control characters and at most 100 characters. If a file of that name exists in the card folder, compared without case as FAT does, and `overwrite` is false, the reply is the error `exists` and nothing is written.
2. **Write it with the firmware's writer:** `StorageManager::createXMLFile(path, …, mayOverwrite)`, `Output::writeToFile(clip, currentSong)` through `Instrument*` (not `Sound::writeToFile`), `closeFileAfterWriting`. The file lands in the overlay. The writer takes the arp settings from the clip, so arp edits go to the clip.
3. **Copy it out:** read the file back through FatFS (`f_open`, `f_read`), write it to the card folder as a temporary file in the same folder, named `._engine-save-<random>`, and rename it into place. The image builder and the Catalog skip names that start `._engine-`, so a temporary file left by a crash never reaches the card.
4. **Name the sound:** the Editor sound's name and path become the file's, as `performSave` does.
5. **Refresh:** reply `SoundSaved`, then refresh the card image as a same-folder `SetCard` does (the image is cloned, updated and renamed into place, and a process that opened the old image keeps it), and send `Catalog` with the new file.

E44 builds steps 2 and 3's overlay part (§5.7). E45 adds the rest: the path checks, the card-folder copy, the refresh and late files.

The first save of a file rewrites it in the writer's own form, as a Deluge does (edit-findings §4). That isn't an edit.

### 6.2 Whose files may be overwritten

- **The GUI keeps a list of the files it saved,** per card folder, in `state.json`. Those are the user's own files.
- **Save** is offered only for a sound whose file is on the list. It sends `overwrite: true`.
- **Save as** is the default action for every other sound. It never overwrites a file that isn't on the list: the GUI refuses that name and suggests the next free one. Overwriting a file that is on the list asks first.
- The Engine never overwrites a file unless `overwrite` is true. That is a second guard, not the rule: the rule is the GUI's list.
- Overwriting a file that a Binding plays doesn't change the Binding. It plays as loaded until it is loaded again, as on the Deluge.
- After a save of a sound that came from a Binding, the GUI offers to point the Binding at the new file (#146).

### 6.3 Late files

v1 §3.6 builds the card image once, before the firmware boots, and a refresh renames a new image into place that the live Engine doesn't see until it restarts.

- A **late file** is a file the card folder gained, or changed, after the image the live Engine booted on was built: a sound saved by an agent (§14), a sample brought in (§13.3), a file the user copied in.
- When a command names a card path, the Engine compares the folder's file with the manifest of **the image it booted on** (not a later refresh's). If that image lacks it or has another size or mtime, the Engine first copies the file from the folder into its overlay through FatFS. Its own saves are already there.
- A render worker or roll worker boots on the newest image: the one the last refresh made. The live Engine's own saves refresh it (§6.1), and so does the GUI's same-folder `SetCard` below.
- The GUI sends `SetCard` with the same folder when the app window becomes active, at most once every 10 s, so the Catalog shows files agents and the Finder added (G24).

## 7. Sending to a Deluge

### 7.1 The route

- **The Engine sends**, since it owns MIDI (v1 §3.1). It gains a CoreMIDI output for this. The firmware's own MIDI output stays dropped.
- The route is the smSysex JSON file API over MIDI sysex (#144). The Deluge needs community firmware 1.3.0 or later. Requests are `F0 00 21 7B 01 04 <msgId> <JSON> [00 <7-in-8 packed data>] F7`, replies use command `05` with the same `msgId`.
- **A sender thread** runs it, never the engine thread: it calls no firmware code.
- **The port.** The Engine uses the first MIDI destination whose name contains "Deluge" and ends in "Port 1", or the only one whose name contains "Deluge". `SetDevices.deluge_port` overrides it. `Devices.deluge_ports` lists the candidates. The GUI hides "Send to Deluge" when the list is empty and no port is set.
- **Replies.** The sender subscribes to the matching CoreMIDI source itself, whatever `SetDevices.midi_inputs` says. While a send runs, sysex from that source goes to the sender, not to the firmware.
- **A link interface** sits under the sender: CoreMIDI for the app, UDP for tests (`--deluge-udp LISTEN:SEND`, framed like v1's DIN-over-UDP route, v1 §3.7). **`--deluge-udp` turns the CoreMIDI link off,** and every test passes it, so a local `tools/check.py` can never reach a Deluge that happens to be plugged in.

### 7.2 A send

`SendToDeluge{id, path, on_clash}` sends the file at `path` in the card folder to the same path on the Deluge, so the two cards mirror each other.

1. Open a session (`session`, tag `deluge-engine`) and use only its message IDs. No reply in 2 s: the error is "no file API: the Deluge needs community firmware 1.3.0 or later".
2. **Check for a clash:** `open` the path for reading and `close` it. If it exists and `on_clash` is `ASK`, reply `SendClash{id, path}` and stop. The GUI asks **Replace** or **Keep both**, and sends again with that answer.
3. **Keep both** sends to the first of `<name> 2.XML`, `<name> 3.XML`, … that the Deluge doesn't have. (#152 says "renamed, as the Deluge renames". If the implementer finds the firmware's own rule for a free name, use it instead and record it.)
4. **Write it:** `open` with `write: 1` (it creates missing folders, and truncates an existing file), then `write` blocks of 512 data bytes, then `close`. One request at a time.
5. **Check every reply:** a 2 s timeout on each request, and each `write` reply's `size` equal to the bytes sent. On a failure, retry that request once. If it fails again, `close` the file and `delete` the partial file on the Deluge, then stop with the error (FatFs `FRESULT` codes named), which says the partial file was removed (or that removing it failed too). No read-back of the whole file: add one only if uploads turn out to fail silently.
6. Reply `SendProgress` as blocks go, then `SendDone{id, ok, error, deluge_path}`.

A preset already loaded on the Deluge keeps its old version until it is loaded again. The GUI says so with "Sent".

`CancelSend{id}` stops after the current request, closes the file and deletes the partial file on the Deluge. It is in the schema from the start; the GUI offers it for samples (§13.5).

### 7.3 Testing it

- **The fake Deluge in CI** is a second Engine, `deluge-engine probe --card FOLDER --din-udp LISTEN:SEND --pace 0 --audio null` (`--pace 1`, the probe's default, if running free breaks the replies), answering through the firmware's own smSysex handler (`smsysex.cpp`, already compiled in). The sender talks to it with `--deluge-udp`. The file lands in the fake's overlay, and the test reads it back with the `read` verb.
- **Fallback:** if the firmware's handler doesn't answer in the host build, a small Python fake in `tools/` answers the verbs the sender uses. Record which.
- Unit tests cover the 7-in-8 packing, a short `write`, a request with no reply, the retry, the partial file's removal, and Keep both's names.
- **H3:** the user sends a preset to a real Deluge and loads it there. The feature counts as done only after that.

### 7.4 The CLI

`deluge-engine send --card FOLDER --path CARDPATH [--port NAME | --deluge-udp LISTEN:SEND] [--on-clash replace|keep-both|fail]` does the same from the command line, for tests and by hand. Default `fail`.

## 8. Starting sounds

### 8.1 The templates

v2 ships nine built-in templates (#148). No user templates.

| ID | Name | Synth mode |
|---|---|---|
| `bass` | Bass | subtractive |
| `lead` | Lead | subtractive |
| `pad` | Pad | subtractive |
| `pluck` | Pluck | subtractive |
| `keys` | Keys | FM |
| `bell` | Bell | FM |
| `texture` | Texture/Drone | subtractive |
| `fx` | FX/Noise | ring mod |
| `blank` | Blank | the Deluge's own new synth, lightly randomised |

- They use subtractive, FM and ring mod, with the built-in waves (sine, triangle, square, saw and their analog versions). Wavetable, sample and DX7 Starting sounds come with Kits and samples (§13.7).
- The synth mode column is a default (§20). Each template rolls only its base file's mode (Blank: the new synth's), since `mode` is in every ranges table's `fixed` list (E50, PR #243); the draft offered subtractive or ring mod for Lead, Texture and FX, and subtractive or FM for Keys. H2 may widen a template again.

### 8.2 The form

- Each template is data in `templates/`: a hand-written base preset `templates/<id>.xml` (CC0, never derived from a factory preset) and a ranges table `templates/<id>.ranges.json`. `templates/LICENSES.md` says they are CC0. Blank has no base file: its base is the firmware's `setupAsBlankSynth`.
- **The build embeds them in the `deluge-engine` binary,** so the app bundle still carries one file (v1 §12) and a roll never depends on where the repo is.
- Base files have no long comments (the reader freezes with E365 on one).
- A ranges table is keyed by Setting names, with values in the Deluge's display units so a person or an agent can read it:

```json
{
  "id": "pad", "name": "Pad", "base": "pad.xml",
  "fixed": ["defaultParams.volume", "mode", "polyphonic", "maxVoices", "arpeggiator.arpMode"],
  "ranges": {
    "osc1.type": {"choices": {"saw": 3, "analogSaw": 2, "square": 1}},
    "defaultParams.envelope1.attack": {"display": [22, 38]},
    "defaultParams.lpfFrequency": {"display": [15, 35]}
  },
  "cables": {"count": [0, 3], "from": [
    {"source": "lfo1", "destination": "defaultParams.oscAPulseWidth", "display": [-10, 10]},
    {"source": "envelope2", "destination": "defaultParams.lpfFrequency", "display": [5, 25]}
  ]},
  "targets": {"rms_db": -18, "release_s": 4.0, "caps": {"defaultParams.lpfResonance": 30}}
}
```

- **Fixed and random, as a starting rule** (#148): every template fixes volume, the synth mode family, voice mode and polyphony, and leaves the arp off. It sets the arp's stored fields (`arpMode`, `noteMode`, `octaveMode`), never the arp preset. It randomises the timbre within its ranges: oscillator types and levels, detune and unison, filter cutoff, resonance and mode, the envelopes, LFO shape and rate, 0 to 3 patch cables from its list, and the sound's own FX amounts. Its character stays: Pad keeps a slow attack, Pluck a zero sustain.
- **The table is tried first on two templates.** E49 proves the format on Pad and Bell. What the table can't express (a cable that depends on the synth mode, a Setting that only makes sense with another) goes into code in `engine/roll/`, per template, and the ticket records it. E50 writes the other seven in whichever form E49 settled.
- A check in the `guards` step loads every table against the catalogue: every name exists, every range fits the Setting's range, every base file parses.

### 8.3 Rolling

A **roll** makes a Starting sound from a template. It runs in a render worker (v1 §6.4) so a freeze can't take the live Engine down. `deluge-engine roll` has two forms, and a call uses exactly one:

```
deluge-engine roll --card FOLDER --template ID [--roll N] [--area A --base FILE] --out FILE.XML [--json]
deluge-engine roll --card FOLDER --template ID [--roll N] [--area A --from CARDPATH] --name NAME [--json]
```

- **The worker form** (`--base`, `--out`) is what the live Engine runs. `--out` is a host path outside the card folder: the command refuses any path inside `--card`. E49 builds it.
- **The agent form** (`--from`, `--name`) writes only a new file `SYNTHS/AGENT/<NAME>.XML` (§14). `--name` follows §6.1's name rules. E59 adds it, with the agent verbs.

Both:

1. Boot on the card image. Load the base (the template's file, `setupAsBlankSynth` for Blank, or the current sound for an area roll).
2. Draw each random Setting from the ranges, through the same edit code as the editor (§5.4).
3. Write the sound with the overlay writer (§5.7).
4. Render the playability script (§8.4) in the worker and check the rules. If a rule fails, draw again. After 20 failed draws, fail with the rule that failed most.
5. Write the XML: to `--out`, or to the card folder as §6.1 step 3 does, then the image refresh of step 5 (the CLI has no `SoundSaved` or `Catalog`). With `--json`, print the template, the Roll number, the draws it took, the metrics and, for an area roll, the area's edit.

In the live Engine, `Roll` (§10.5) starts one roll worker. At most one roll runs at a time, outside v1's limit of two render workers.

### 8.4 The playability rules (drafts)

**The playability script** is the v1 §9.1 note script with its final release tail extended to the longer of 1.5 s and the template's `release_s` plus 1 s, so a long release can end inside the render. On its render:

- peak at or below −1 dBFS;
- RMS over the held notes within ±3 dB of the template's `rms_db`;
- sound during every held note: RMS above −40 dBFS;
- silence after the last note-off: below −60 dBFS over the last 100 ms of a window that ends `release_s` plus 1 s after the last note-off;
- resonance and FM feedback at or below the template's `caps` (checked on the values, not the render).

**These are drafts** (#148). They are revised with the user once real sounds have been tried (H2), not by the run. An implementer never changes a rule's numbers. A template whose rolls keep failing gets narrower ranges, which are template data, and the change goes in the handoff for H2.

The measurements are C++ in `engine/roll/`, shared with `render --metrics` (§14).

### 8.5 Areas

An **area roll** draws one area of the sound again and keeps the rest. The areas are `oscillators`, `filter`, `envelopes`, `modulation` (LFOs and cables) and `fx`. The catalogue gives each Setting its `roll_area`, and a ranges entry may override it. ("Area" because a Section is a part of a Piece.)

- The live Engine passes the Editor sound's current XML as the base (through the overlay writer, §5.7), and the template is the one the sound was rolled from. For a sound that wasn't rolled, the GUI asks which template; the default is the last one used, else Blank.
- The result is an edit (`RollDone.area_edit`): the area's Settings, and the cable edits that turn the current cables into the rolled ones (deleted cables at amount 0). The GUI sends it as a non-drag `Edit`, so it ramps (§5.4) and undoes like any edit.
- The playability rules apply to the whole sound.
- **How E50 built it:** an area roll draws the template's whole stream for its Roll number, as a whole roll does, and applies only the area's part to the base, so an area roll and a whole roll with the same Roll number agree on that area when both pass on their first draw. It touches only the cables the template lists (`modulation` only); others, and the template's fixed Settings, stay as the sound has them. A drawn Setting the sound hides keeps its value and is left out of `area_edit`. A value the sound refuses for another reason (a sound whose synth mode isn't the template's) fails the roll: "the sound refused a drawn value (it may not suit the template): …".

### 8.6 The Roll number

- A **Roll number** (32-bit) makes a roll again: the same template, Roll number and app version give the same Starting sound. It is never called a Seed.
- A roll without `--roll` takes a random one and reports it.
- The random draws come from a small fixed generator in this repo (SplitMix64), never from `std::` distributions, whose output differs between libraries. The redraws after a failed rule continue the same stream.
- A template change can change what a Roll number gives. That's accepted.
- **Kept only while it costs nothing extra** (#148). If it complicates a ticket, the ticket drops it, removes it from the protocol and the GUI, and records that.

## 9. Try in a Piece

- **A Sound pick can carry preset XML** instead of a path (`SoundPick.xml{name, xml}`), or name **the Editor sound** (`SoundPick.editor`). The live Engine replaces an `editor` pick with the Editor sound's XML as it is when the request comes (the overlay writer, §5.7), named by the sound's name.
- **The render worker** writes an XML pick into its own overlay at a fixed safe name, `SYNTHS/_EDITOR/PART_<index>.XML` (the Part's roster index), then sends the usual `next recipe part` line with that path. Nothing reaches the card folder, and the file goes when the worker exits. No user text ever reaches a card path; any name that does elsewhere follows §6.1's rules.
- `RenderDone.recipe` maps that path back to the pick: the pick comes back as `xml{name, xml}`, so the GUI can keep it as a working pick and render it again later without the editor.
- **`PlayPiece`** (v1 §6.6) takes `xml` picks too: the live Engine writes each into its own overlay at the same fixed name before the `next recipe` lines. An `editor` pick in `PlayPiece` gets `ErrorReply{play_piece}`, since the Editor sound leaves when the Piece plays (§5.8).
- **Only Parts that take a Synth:** the current genre's Parts with no lanes. In v2 that's the whole of it: Try in a Piece never offers the Drums and FX Parts' lanes.
- **What the user sees:** §11.10.

## 10. The protocol

### 10.1 Version and capabilities

- `protocol_version` is **2** (E41). Later additions follow v1 §7.6: a new kind of message raises it again, and the implementer writes it into this section in the same PR. **The Kits-and-samples messages of §13** (`EditKit`, `KitChanged`, `ListFolder`, `FolderListing`, `GetWaveform`, `Waveform`, `ImportSample`, `SampleImported`, `ListDx7Bank`, `Dx7Bank`, `LoadDx7Patch`, `SliceSample`, and the new fields `OpenSound.kit_from_sample`, `SoundOpened.drums[]`, `Audition.start_frame` and `end_frame`) aren't in E41: E52, E53, E54 and E58 add them, each raising `protocol_version` (§13.0 says which ticket takes which). **E52 raised it to 3** (`EditKit`, `KitChanged`, `SoundOpened.drums[]`; §10.7), **E53 to 4** (`ListFolder`, `FolderListing`, `GetWaveform`, `Waveform`, `ImportSample`, `SampleImported`, `OpenSound.kit_from_sample`; §10.8), **E54 to 5** (`ListDx7Bank`, `Dx7Bank`, `LoadDx7Patch`; §10.9), **E58 to 6** (`SliceSample`, `EditKit.set_drums`, `Audition.start_frame` and `end_frame`; §10.10).
- New capabilities: `editor`, `save`, `send_to_deluge`, `roll`, `try_in_piece`, `try_unsaved` (§15), `kits` (§13), `samples` (§13.2, §13.3: the browser's messages, `ImportSample` and `kit_from_sample`; E53), and `dx7_banks` (§13.4: `ListDx7Bank` and `LoadDx7Patch`; E54). The GUI hides what the Backend doesn't offer. E41 lands the schema of §10.3 to §10.6 and answers every new command with `ErrorReply` (unimplemented) until its ticket implements it.
- A Deluge bridge (v1 §7.8) could take the edit messages too: they name Deluge things (Setting names and stored values), never Engine internals.

### 10.2 State: the one exception

v1 §7.3 has the GUI own every document and send it whole. **The Editor sound is the only exception** ([ADR 0001](adr/0001-engine-owns-the-sound-being-edited.md)). The Setup (with its editor channel), Pieces, devices and settings stay GUI-owned and are sent whole.

- The Engine owns the Editor sound. An edit is a command that changes one or more Settings or cables. The Engine answers with every value that changed and what now hides.
- The GUI shows what the Engine reports. It keeps what survives an Engine restart: the sound's source file and name, the undo stack built from the replies, and the recovery copy (§5.7).
- Why: edits come at knob speed, too often to send the whole sound, and the firmware's side effects decide what an edit does.

### 10.3 Messages: the editor

GUI to Engine:

| Message | Fields | Effect |
|---|---|---|
| `SetSetup` | v1's, plus `editor_channel` | the editor channel (§5.2): 0 Auto, 1 to 16 a channel |
| `OpenSound` | `path` or `xml` or `kit_from_sample` (§13.3), `name`, `source_path` | open the Editor sound (§5.1). `source_path` is the file it came from, empty for a roll or a new Kit. Answer `SoundOpened` |
| `CloseSound` | | release and free the Editor sound |
| `Edit` | `seq, settings[]{name, value}, cables[]{cable, depth_of?, amount, polarity}, drag` | apply (§5.4). Answer `SoundChanged` with the same `seq` |
| `GetSoundXml` | | answer `SoundXml` now |
| `Note` | v1's | channel 0 plays the Editor sound |

A `value` is `oneof {int64 number, string text}`. A `cable` is `{source, destination}`: the source as the file writes it, the destination by its protocol name from the catalogue (§5.3). A cable's `polarity` is `bipolar` or `unipolar`. In an `Edit`, an empty `polarity` keeps the cable's own, and a cable the edit makes gets the firmware's default for its source (`PatchCable::getDefaultPolarity`), so a drag sends only the amount. Sources without a polarity (`x`, `y`) ignore it, as the Deluge's menu does (E42).

**Every `Edit` gets exactly one reply,** `SoundChanged{seq}` or `ErrorReply{edit}`, in the order the Edits came. A refusal of a whole edit (no sound open, busy with a Setup change or audition, a Piece playing live) is `ErrorReply{edit}`, decided on the engine thread in queue order. Edits are never dropped. The GUI's undo relies on it (§11.7): an undo waits until every edit before it has its reply.

**An Engine-initiated `SoundChanged` has `seq` 0 and answers no Edit** (E51): it reports what moved the sound with no Edit behind it, such as the Song's reverb going back at an FX song change (§15), sent right after that `SetupApplied`, or the values §15 lets the user try as the reload after a live Piece left them. It comes in queue order like every reply, so it never takes an Edit's place. The GUI numbers its Edits from 1. It shows a seq-0 change's values but makes no undo step of it and doesn't mark the sound Edited, even for a Setting the file holds.

Engine to GUI:

| Message | Fields |
|---|---|
| `SetupApplied` | v1's, plus `editor_channel` (the channel the sound listens on, 0 for none) and `editor_all_channels` (§5.2) |
| `SoundOpened` | `ok, error, name, source_path, kind` (synth or kit), `values[]{name, value}` (every Setting), `cables[]`, `hidden[]{name, reason}`, `options[]{name, choices[]{value, label}}`, `warnings[]` (e.g. a kept cable with no protocol name, §5.3), `engine_initiated`, and for a Kit `drums[]{name, kind, sample_path}` (§13.1) |
| `SoundChanged` | `seq, changes[]{name, old_value, new_value}, cable_changes[]{cable, depth_of?, old_amount, new_amount, old_polarity, new_polarity}`, `hidden[]` (whole list, only when it changed, with `hidden_changed`), `options[]` (only the choice Settings whose options changed), `voices_released, errors[]{name, message}` |
| `SoundXml` | `xml`, `seq` (the last edit it holds) |

**Every `OpenSound` gets exactly one reply,** `SoundOpened` with `engine_initiated` false or `ErrorReply{open_sound}`, in the order the opens came; the GUI matches replies by that order, never by name or path. **An Engine-initiated `SoundOpened` has `engine_initiated` true and answers no `OpenSound`** (E62), as seq 0 marks an Engine-initiated `SoundChanged`: it is `ok` false, and says the Engine dropped the open sound (it didn't load again after a live Piece, §5.8), with that sound's name and source path. The GUI then shows no sound; an open still waiting goes on. It comes in queue order, so after a `StopPiece` it comes before the reply to any `OpenSound` sent after it, even one of the same file. A `CloseSound` sent while opens wait comes after them in the queue, so their replies open nothing in the GUI; only an Engine restart drops the opens waiting, with no reply.

**The GUI sends no `Edit` while an `OpenSound` waits for its reply** (E62): the Engine would apply it to the sound opening, before that sound's undo stack starts. Edits, drags and area edits made then do nothing, as undo and redo do. A `SoundChanged` whose seq is from before the open sound's `SoundOpened` makes no undo step and doesn't mark the sound Edited, as seq 0 doesn't.

### 10.4 Messages: saving and sending

GUI to Engine:

| Message | Fields |
|---|---|
| `SaveSound` | `path, overwrite` (§6.1) |
| `SendToDeluge` | `id, path, on_clash` (`ASK`, `REPLACE`, `KEEP_BOTH`) |
| `CancelSend` | `id` |
| `SetDevices` | v1's, plus `deluge_port` (empty: found by name, §7.1) |

Engine to GUI:

| Message | Fields |
|---|---|
| `SoundSaved` | `path, ok, error` (`exists` when the file is there and `overwrite` was false). Then `Catalog` |
| `SendProgress` | `id, done_bytes, total_bytes` (over every file the send writes), and (E55, §13.5) `files[]{path, size}` (the samples the Deluge lacks, then the preset last), `current` (the index of the file being sent), `file_done_bytes`, `present[]` (samples there already). The first SendProgress of a send comes once the session opens, with no files and `total_bytes` 0, while the Deluge is checked ("checking the Deluge…") |
| `SendClash` | `id, path` |
| `SendDone` | `id, ok, error, deluge_path`, and (E55) `sent[]` (the files now whole on the Deluge; the preset last, only when ok), `present[]`, `size_clashes[]{path, size, deluge_size}` and `missing[]` (either stops the send before anything is written), `bytes_sent` |
| `Devices` | v1's, plus `deluge_ports[]` |

A refusal of the whole save (no card, a Piece playing live, no sound open) is `ErrorReply{save_sound}`; a save that was tried (a bad path, `exists`, a failed write) answers `SoundSaved{ok: false}` with the path as sent. A save that worked answers with the path as the card has it, so a file it replaced keeps its own case (E45).

`Catalog` keeps v1's form. It lists subfolders too (`SYNTHS/AGENT/`), as v1's already does.

### 10.5 Messages: Starting sounds

| Direction | Message | Fields |
|---|---|---|
| GUI → Engine | `Roll` | `id, template_id, roll_number?, area?` (an area roll uses the Editor sound) |
| Engine → GUI | `Templates` | `templates[]{id, name, areas[]}`, sent with `Catalog` and `Genres` |
| Engine → GUI | `RollDone` | `id, template_id, roll_number, xml, area_edit?` (an `Edit`), `draws, metrics{peak_dbfs, rms_dbfs, min_note_rms_dbfs, tail_rms_dbfs}` |
| Engine → GUI | `RollFailed` | `id, error, freeze_code` |

- A whole roll doesn't open itself: the GUI sends `OpenSound{xml}` (§11.9).
- **A second `Roll` while one runs** cancels the first, which answers `RollFailed{error: "cancelled"}`, and starts the new one. The newest request is the one the user wants, as with v1's auto-render.

**Every `Roll` gets exactly one `RollDone` or `RollFailed` with its `id`,** never `ErrorReply` (which has no id): a Roll before a card (`"no card: send SetCard first"`), for an unknown template (`"unknown template 'ID'"`), with an area that isn't one (`"unknown area 'A': oscillators, filter, envelopes, modulation or fx"`) or one the template draws nothing in (`"the template 'ID' draws nothing in the A area"`) answers `RollFailed` at once. An area roll with no Editor sound open answers `RollFailed{"no sound is open"}` (E50: when its turn comes, below). A Roll without `roll_number` gets one drawn by serve, reported in `RollDone`. `Templates` goes out right after `Genres`, every time the card's lists do (a `SetCard`, a save's refresh); its `areas` are the areas the template's ranges draw in, in §8.5's order. The worker is `deluge-engine roll --card FOLDER --template ID --roll N --frames ID`: its `RollDone` or `RollFailed` comes as a frame, with `Heartbeat` frames while it works so serve's 60 s stall limit doesn't take a long roll for a hang (they aren't passed on). It waits while the `list` helper builds the card, as renders do (E49). An area roll's worker also gets `--area A --base FILE`, the Editor sound's XML in a temporary file serve removes once the worker has gone (E50).

**An area roll (E50) waits its turn behind the editor's commands,** as Try in a Piece's render does (§9): it rolls the Editor sound as every `Edit` sent before it left it (while a Piece plays, the bytes the sound left with). Any newer `Roll` answers one still waiting `RollFailed{"cancelled"}` at once. A waiting area roll cancels a running whole roll only when its own turn comes, so a whole roll that finishes before then still gets its `RollDone`. `RollDone.area_edit` is a non-drag `Edit` with no `seq` (the GUI sets its own); applied to the Editor sound it was rolled from, `GetSoundXml` then gives `RollDone.xml`.

What the GUI can rely on (E49):

- **A Roll in flight when the Engine restarts gets no reply:** the GUI clears its "Rolling…" state on a restart.
- **`Templates` is sent only after a card lists OK** (with `CardStatus` ready, `Catalog` and `Genres`), never after a card error.
- **A running roll survives a `SetCard`:** it finishes on the card it started on. A roll still waiting for the `list` helper keeps the card folder it had when it was asked for.
- **A new `Roll` cancels the running one even when the new one is then refused** (an unknown template, an unknown area, an area roll with no sound open). The `cancelled` reply comes once the old worker has gone, so it may arrive after the new Roll's own messages: match replies by `id`.

### 10.6 Messages: Pieces

`SoundPick` gains `xml{name, xml}` and `editor` beside `path`, as a `oneof` (§9). `RenderDone.recipe` returns an XML pick as `xml{name, xml}`. `PlayPiece` takes `xml` picks and refuses `editor` ones.

An XML pick's XML comes back in `RenderDone.recipe` byte for byte as sent, so the GUI can key its working pick on it. A RenderPiece with an `editor` pick and no sound open answers `RenderFailed{id, "no sound is open"}`, not `ErrorReply` (which has no id), and a CancelRender reaches it while it waits behind earlier Edits. The worker gets an XML pick's XML on its command line (`--pick-xml part:P=XML`, at most 512 KiB in all); the name stays in serve (E47).

### 10.7 Messages: Kits (E52)

| Direction | Message | Fields |
|---|---|---|
| GUI → Engine | `EditKit` | `oneof change {add_drum{after, xml?, selected}, remove_drum{index}, move_drum{from_index, to_index}, set_drums{xml[], selected?}}` (`set_drums`: E58, §10.10) |
| Engine → GUI | `KitChanged` | `drums[]{name, kind, sample_path}, removed_xml[], values[], cables[], hidden[], options[], removed_selected[]` |
| Engine → GUI | `SoundOpened` | gains `drums[]` (a Kit's; empty for a Synth) |

§13.1 holds the rules: one reply per `EditKit` in queue order with `Edit`s, the whole refusals, the whole Kit under the new names. What E52 added:

- **`move_drum`'s fields are `from_index` and `to_index`** (§13.1's `from`, `to`): `from` is a Python keyword.
- **A drum's cable is named under the drum's prefix:** its destination is `soundSources.<i>.<name>` (`{velocity, soundSources.1.defaultParams.volume}`); `depth_of` stays a source. Kit FX has no cables (the Kit's params are unpatched), and a Kit's cable named without a drum is refused.
- **`add_drum` with no `xml` adds the firmware's own new drum**, as `InstrumentClipView::enterDrumCreator` makes one: a sample drum with no sample, named `U1`, `U2` … (unique in the Kit). An `xml` is exactly one drum element (`<sound>`, `<sample>`, `<synth>`, `<midiOutput>` or `<gateOutput>`), after an optional XML declaration; anything else is refused ("not a drum").
- **How the Engine changes the list:** it writes the Kit with the firmware's writer, changes the elements of its `<soundSources>`, and loads the result as `OpenSound` does (the name and source path stay; held notes are released). A `removed_xml` is the drum's element as the writer wrote it, so `add_drum{after: index - 1, xml}` puts the Kit back byte for byte. The Kit's selected drum (`<selectedDrumIndex>`, written after the list) moves with its drum through add, remove and move; removing the selected drum leaves none selected, as the firmware's `Kit::removeDrum` does. `KitChanged.removed_selected[]` says, beside each `removed_xml`, whether that drum was the selected one, and `add_drum{selected: true}` makes the added drum the selected one: the undo of a remove passes the flag back, so it comes back byte for byte with nothing kept in the Engine (across a Piece, a restart, and drums with the same bytes). A drum's `name` refuses another drum's name in any case, as the firmware's rename does; `add_drum` doesn't check names (an undo must re-add any element as it was), so G31's copy of a drum picks a name no other drum has.
- **A Kit keeps at least one drum:** removing the last one is refused.
- **`SoundChanged.hidden` for a Kit is the whole Kit's list** (every drum's and Kit FX's), when any of it changed.
- **A Kit offers none of §15's values** (no `song.*` or `clip.*` Setting in a drum or in Kit FX). The Kit arpeggiator's mode, sync, step repeat, note mode and randomizer lock aren't in a Kit file (`Kit::writeDataToFile` writes only its unpatched params; the clip holds the rest, as a song file does): the catalogue lists them as `clip.arpeggiator.*`, not in the preset, and the Engine doesn't offer them. Kit FX offers the Kit arpeggiator's stored params (rate, gate, rhythm, sequence length, the randomizer's). The Kit FX menu never shows the octaves, octave mode, octave spread, chord polyphony or chord probability (their isRelevant() is false under affect-entire, and the Kit's render zeroes the last three), so the catalogue doesn't list them there.
- **`SaveSound` of a Kit** takes `KITS/` only (§6.1), with the same path rules.
- **`Note` on channel 0 with all 16 channels bound** plays nothing for a Kit (a Synth's pad audition has no Kit form here).
- **Try in a Piece and an area roll take a Synth:** with a Kit open, an `editor` pick answers `RenderFailed` and an area `Roll` answers `RollFailed`, both "the open sound is a Kit: this takes a Synth".

### 10.8 Messages: samples (E53)

| Direction | Message | Fields |
|---|---|---|
| GUI → Engine | `ListFolder` | `path`: `SAMPLES` or `DX7`, or a folder under one |
| Engine → GUI | `FolderListing` | `path` (as sent), `folders[]{name, file_count}`, `files[]{name, size}` |
| GUI → Engine | `GetWaveform` | `path, start_frame?, end_frame?` (`end_frame` exclusive) |
| Engine → GUI | `Waveform` | `path, frames, sample_rate, start_frame, end_frame, peaks[]{min, max}, cycle_frames, channels` (G32 added `channels`, for the file line's mono or stereo) |
| GUI → Engine | `ImportSample` | `host_path` (absolute) |
| Engine → GUI | `SampleImported` | `card_path, ok, error, host_path` (as sent). Then `CardStatus`, `Catalog` … as after a save |
| GUI → Engine | `OpenSound` | gains `kit_from_sample` (a card path) in its `source` oneof |

§13.2 and §13.3 hold the rules. What E53 added:

- **One reply per request, in the order they came:** `ListFolder` gets `FolderListing` or `ErrorReply{list_folder}`, `GetWaveform` gets `Waveform` or `ErrorReply{get_waveform}`. Both run on a thread of their own, from the current card's folder on the computer (the Backend's, v1 §7.3; never a card image), so a long file's waveform doesn't hold the Engine's other replies; with no card, `ErrorReply` "no card: send SetCard first". A refusal of `ListFolder`: a path outside `SAMPLES` and `DX7`, through `..` or a symlink, or no such folder.
- **A listing** has the folders and the files right in the folder, each sorted by name without case; names starting with a dot, names that aren't UTF-8 and symlinks are left out. Files are the samples (`.WAV`, `.AIF`, `.AIFF`) under `SAMPLES` and the banks (`.SYX`) under `DX7`; a folder's `file_count` counts those right in it.
- **A waveform** is every channel's min and max in -1 to 1 (as `RenderDone`'s peaks; a float file's overs are 1 or -1, a NaN 0), about 2000 pairs (2000 when the range holds more frames, one per frame when fewer). `GetWaveform` reads WAVs (PCM 8 to 32 bits, float 32 and 64 bits, `WAVE_FORMAT_EXTENSIBLE`), and plain AIFF since E54 (§10.9). A range given by one end alone takes the file's start or end for the other. `cycle_frames`: §10.9.
- **`ImportSample`** takes a WAV or an AIFF (by its header) of up to 128 MB. The name is the file's own, with the characters FAT refuses (`\ : * ? " < > |`, control characters) and bytes that aren't UTF-8 as `_`, no leading dot and no trailing dot or space, and `.wav` or `.aif` (by its header) added when it has no sample extension. It has at most 100 characters (code points, as §6.1 counts them) and 255 bytes, room for " 9999" kept, cut between characters, never inside one or between a letter and its combining mark (an NFD "é"); a name taken in any case gets " 2", " 3" … before its extension. It writes through a temporary file and an exclusive rename, as a save does, so nothing is overwritten. It runs in the editor's queue (§10.3); with no card it is `ErrorReply{import_sample}`, and a file that can't be imported is `SampleImported{ok: false, error}`.
- **`OpenSound{kit_from_sample}`** answers `SoundOpened` like every `OpenSound` (§10.3). Its `name` is the sample's file name without the extension, then " Kit" (`GEN Ride 1 Kit`), the file's name cut between characters so that `KITS/<name>.XML` keeps to §6.1's 100; the request's `name` and `source_path` are ignored, and `source_path` is empty. The Kit is the firmware's new Kit with the firmware's new sample drum, selected, and the sample assigned as an `osc1.fileName` edit assigns it (so the drum takes the file's name). A sample the card image hasn't got is copied in first when the card folder has it (§6.3); one that isn't there, or doesn't load, answers `SoundOpened{ok: false}` and the sound open before stays.
- **An `Edit` that sets an `osc<n>.fileName`** copies a late sample into the overlay first (§6.3).

### 10.9 Messages: DX7 banks (E54)

| Direction | Message | Fields |
|---|---|---|
| GUI → Engine | `ListDx7Bank` | `path`: a `.syx` file under `DX7` |
| Engine → GUI | `Dx7Bank` | `path` (as sent), `names[]` |
| GUI → Engine | `LoadDx7Patch` | `seq, osc` (always 1), `path, index, drum?` (a Kit's drum; required for a Kit) |
| Engine → GUI | `SoundChanged` | for a `LoadDx7Patch`, as for an `Edit` (§10.3), with its `seq` |

§13.4 holds the rules. What E54 added:

- **`ListDx7Bank`** runs beside `ListFolder` and `GetWaveform`, on their thread and in their order, from the card folder on the computer: exactly one reply, `Dx7Bank` or `ErrorReply{list_dx7_bank}`. The firmware's `DX7Cartridge` reads the file's first 8192 bytes, as the Deluge's cartridge menu does: `names[]` has 32 names for a bank and 1 for a single voice, as the menu lists them (ten characters at most, trailing spaces cut). Refused: no card, a path not under `DX7` (found without case, never through `..` or a symlink), no such file, a file the reader refuses (any error but a bad checksum, which the Deluge loads anyway).
- **`LoadDx7Patch`** is an edit: it runs in the editor's queue (§10.3), reads the bank from the live card's folder (so a bank copied in after the image was built loads too) and answers `SoundChanged` with its `seq`, listing every DX7 Setting the voice changed, or `ErrorReply{load_dx7_patch}`, which changes nothing: no sound open, `osc` other than 1, oscillator 1 not DX7, a bad path or file, an index outside the file, a Kit's `drum` missing or not a sound drum. The undo of a load is an `Edit` of the changes' old values.
- **`Waveform.cycle_frames`** is the cycle a Wavetable oscillator would take the file with: a mono WAV's `clm ` chunk's length (`<!>` then four digits; 2048, the firmware's default, when it gives none readable), else 2048 for a mono WAV of whole 2048-frame cycles, else 0 (a stereo file, an AIFF, any other length).
- **`GetWaveform` reads AIFF** as the Deluge does: plain AIFF (an 18-byte `COMM`), PCM of 8 to 32 bits, big-endian, its 8 bits signed. AIFF-C is refused.
- Capability `dx7_banks`.

### 10.10 Messages: the slicer (E58)

| Direction | Message | Fields |
|---|---|---|
| GUI → Engine | `SliceSample` | `path`, `count` (region mode) or `points[]{start, transpose}` (manual mode): exactly one |
| GUI → Engine | `EditKit` | gains `set_drums{xml[], selected?}` (field 4) |
| Engine → GUI | `KitChanged` | answers both, as §10.7 says |
| GUI → Engine | `Audition` | gains `start_frame, end_frame` for a `.wav` |

§13.1 and §13.6 hold the rules. What E58 added:

- **`set_drums`'s undo is another `set_drums`:** its `KitChanged.removed_xml` holds every drum it replaced, in order, and `removed_selected` marks the one that was selected, so `set_drums{xml: removed_xml, selected: that index}` gives the Kit back byte for byte (its `<selectedDrumIndex>` too), with nothing kept in the Engine. `selected` absent leaves none selected; a negative or too large index is refused, as is an empty list or an XML that isn't one drum.
- **`SliceSample`'s rules:** `count` is 2 to 256, and no more than the file's frames; `points` are 1 to 64 (`MAX_MANUAL_SLICES`; the firmware's manual mode keeps at least one), each `start` below the file's length, strictly ascending (two equal points are refused), transposes clamped to ±24. Refused too: a Kit whose one drum is a MIDI or gate drum, a drum whose oscillator 1 has more than one range (a multisample, or a wavetable's ranges, which a change of type keeps: §13.2's read-only rule, which an `osc<n>.fileName` edit now applies to every type too), a drum whose oscillator 1 can't take a sample (FM, ring mod: the file selector isn't shown), a file that doesn't load as a sample. The file loads before anything changes, so a refusal changes nothing; should the slicer stop halfway, the Kit comes back as written before. A late sample is copied into the overlay first (§6.3).
- **The slicer follows the firmware** (`Slicer::doSlice` and `buttonAction`'s manual block, a host copy under §2, guarded by `tools/startup_guard.py`'s `slicer` row), with two host additions: region mode kills the drum's voices first, as manual mode does; and an oscillator 1 that isn't a Sample (a waveform, a wavetable, DX7) is made a Sample before the file is claimed, as the browser does, since the firmware's claim into a wavetable range would lose the file. The first drum keeps its other settings and its name unless the name is discardable ("1"); the others are named "2" … "N". With one manual point the Kit keeps one drum, from the point to the file's end.
- **`Audition`'s range** is in the file's own frames, the end exclusive. Both 0: the whole file; `end_frame` 0: to the file's end; `start_frame` ≥ `end_frame`, or a range past the file's end, is `ErrorReply{audition}`. `ms` still caps it (0: the whole range). The range is ignored for a preset path.
- **No new capability:** slicing is offered with `kits` and `samples`.

## 11. The GUI

### 11.1 The reference design

The Editor screen follows the prototype on branch `prototype/editor` at 06117e0, under `prototype/editor/`. Read its `README.md` and look at `test/goldens/*.png`. **The layout is C (`c-module-list-*.png`) with B's knobs and drawn shapes in the detail pane, and A's pad grid as a second view** (#147). The prototype's code is throwaway: take its tokens, sizes and layout, and write the app's own code. v1's rules hold: dark mode, 44 dp controls in 48 dp hit areas, nothing needs a hover, a right click, a drag or a keyboard. **Kits and samples** follow the same prototype at a73e0b1 (`test/goldens/kits/`, §13.0); its shell and layout C's rows there follow the shipped Editor.

### 11.2 The Editor screen

- **Top bar:** **Piece | Setup | Editor**. While a send runs, the send trigger sits beside the card item, or where it would be at narrow widths (§13.5).
- **Preset bar:** the sound's file (or "Unsaved"), its name, Edited or Saved, and the buttons Starting sound, Save, Save as, Send to Deluge and Try in a Piece. Undo and Redo sit beside them (⌘Z and ⇧⌘Z are extras).
- **Play strip:** the editor channel (Auto, or a channel with no Binding), the last note and velocity, a voice meter, and the audition keyboard. Black keys are 48 dp wide, with octave buttons (v1's known gap, fixed here).
- **With no sound open,** the screen offers Open (the picker), Starting sound and New Kit from a sample… (§13.3).
- **Open** uses v1's picker. A Setup pad gains **Edit**, which opens its preset as a copy.
- **Opening another sound or closing it** with unsaved edits asks "Discard unsaved changes to <name>?". A roll doesn't ask: the roll history keeps the sound from before it (§11.9).

### 11.3 Modules and the detail pane

- **The module list** (left) groups the sound as the prototype's C does: Sources, Filters, Modulation, Play, FX, Output. Each module has a one-line summary. The modules and their Settings come from the catalogue.
- **The detail pane** edits the selected module, one row per Setting: name, control, cable button. Values show as on the Deluge. Choices show the options the Engine sent (§5.5). A `read_only` Setting is greyed, with "Not editable in the app yet".
- **Controls:** B's knob arcs for continuous Settings (tap to select; the bar with − and + sets it, a tap on the bar sets that point; dragging works but isn't needed), chips for choices.
- **Drawn shapes:** an envelope module draws its envelope, an LFO module its wave shape and rate. The filter draws its response if that's cheap; otherwise it shows only values, and the ticket says so.
- Under 900 dp wide the detail pane goes below the list, as in the prototype's 800×1280 golden.

### 11.4 Settings the sound doesn't use

- Settings the Engine reports hidden leave their module, and the module ends with what it hides and why (the reason from `SoundChanged.hidden`). A module with nothing to show leaves the list with a one-line reason.
- **Show hidden** brings them back greyed and read-only.
- **The list of what a module hides** is a disclosure, collapsed at first: a chevron, "Hidden in <mode> · N", opened by a click, Enter or Space. One open/closed flag holds for every module for the session; edits don't reset it. Show hidden brings the Settings back as rows, so the list isn't shown then, and its flag stays as it was (G38).
- **Not in the preset:** the Song's reverb and its sidechain (all but reverb amount), the clip's bend ranges and play direction are left out of the editor (#147). The stretch goal (§15) brings the reverb and the bend ranges back, marked not saved.

### 11.5 Patch cables, both ways

- **From a Setting:** its row's cable button lists the sources that may patch to it. A pick makes the cable, and the row then sets its amount (−50.00 to +50.00) and polarity, as on the Deluge.
- **New cable** in the **Patch cables** module: a source, then a destination from every one that source can reach (§5.3).
- The Patch cables module lists every cable, cables on a cable's amount included. Each row sets amount and polarity, and deletes. An envelope or LFO module lists what it patches to. Vibrato and Sidechain ducking show as rows in their own modules too (§4.2).
- The GUI offers only what `Sound::maySourcePatchToParam` allows, from the catalogue's rules. The Engine refuses the rest anyway (§5.4). A disallowed cable kept from a file shows with its amount and polarity greyed and can only be deleted.

### 11.6 The pad grid view

- A second view over the same detail pane: **Modules | Pads** in the module list's header.
- The 16 × 8 shortcut grid at its firmware places, with the second layer on a second tap and the two mod-source columns, from the catalogue's `pad` data. Pads the sound doesn't use are greyed, and a tap says why. Making a cable: select a Setting, then tap a source, as on the Deluge.
- Settings with no pad are in the module view, so the pad view has no Full menu.
- It exists so the user learns on the app how to set the same thing on the Deluge. It comes after the core screens (§18.1).

### 11.7 Undo

- Each `SoundChanged` with changes is one undo step. A drag is one step: the GUI groups the replies from drag start to drag end and keeps the first `old` of each Setting.
- **Undo** sends the step's old values as one non-drag `Edit`, so it ramps. **Redo** sends the new values. The Engine's reply to an undo isn't a new step.
- 200 steps. Opening a sound clears the stack. A restart doesn't: the recovery copy has the same values.

### 11.8 Saving and the recovery copy

- Save, Save as and the own-files list: §6.2. Save as defaults to the sound's name in `SYNTHS/` (or the folder of its file, if that file is the user's own), with " 2", " 3" … added if the name is taken.
- After saving a sound that came from a Binding: "Use in Setup channel N?".
- **The recovery copy** (#146: "if it's simple to build"; it is). The GUI writes each `SoundXml` to `~/Library/Application Support/deluge-engine/editor/recovery.xml`, with the name, source path, saved state, template and Roll number in `state.json`. Unsaved work survives quitting the app and switching screens, with no "save changes?" prompt. At launch, once the card is ready, the GUI opens it. Closing the sound deletes it.
- If a ticket finds the recovery copy across quits isn't simple, it may keep only the restart case (which ADR 0001 needs) and say so.

### 11.9 Starting sounds

- **Starting sound** opens the template list (from `Templates`), a **Roll an area** submenu (Oscillators, Filter, Envelopes, Modulation, FX), the roll history, and a Roll number field ("Roll number…") while Roll numbers exist (§8.6).
- **A roll** shows "Rolling…", then opens the result with `OpenSound{xml}` (unsaved, named "<Template> <Roll number>"), and auditions it: C3 for 1 s on the editor.
- **The roll history** keeps 10 rolls (template, Roll number, XML) for this session: past 10 it drops the oldest entry that loses nothing (not edited, and a file or a roll its Roll number makes again); while none can go it keeps more, and the status line says so. It also keeps the sound from before the first roll as "Before rolling". A tap opens one. It isn't kept across quits.
- An area roll sends `RollDone.area_edit` as an `Edit` (§8.5). It's one undo step, not a history entry.

### 11.10 Try in a Piece

- **Try in a Piece** lists the current Piece's Synth Parts, with the genre's name (§9). It is disabled, with the reason, when there is no Piece.
- A pick renders a new B: the current Piece with the Part's pick set to `editor`, against the current A. With no A yet, A renders first with the working picks. The user stays in the editor, which shows "Rendering…" and then **Open in Piece**, a link to Compare.
- The Part's working pick becomes the XML pick from `RenderDone` ("<name> (editor, unsaved)" in the Compare table).
- **Try again** renders a new B with the sound as it is now. Later edits reach the Piece only then.

### 11.11 Send to Deluge

- Shown only when a Deluge port exists (§7.1). Enabled when the sound has a file. With unsaved edits it sends the saved file and says so.
- A clash asks **Replace** or **Keep both**.
- A short progress indicator, then "Sent", with "A preset the Deluge already has loaded keeps its old version until you load it again." Errors show in the status line. **G34 replaces the indicator with the send dock and the top bar's send trigger** for every send (§13.5).
- The app's settings gain the Deluge port (Auto, or a named port).

### 11.12 Structure and tests

- New modules: `editor` (the screen, module list, detail pane, pad grid), `catalogue` (generated). The Editor sound's GUI state lives in one `ChangeNotifier` model in `model`, as in v1.
- `FakeBackend` gains the editor: it applies edits to an in-memory sound with the catalogue's rules (hidden Settings, options per mode, a synth mode change resetting a few values), rolls from a fixed list, and fakes saves and sends. The fake data may use factory preset names, never factory audio.
- **Goldens** of the Editor at v1's four sizes, subtractive and FM, with a cable being made and with Show hidden. The prototype has three of those sizes (1440×900, 1100×720, 800×1280): the reviewer compares those with its `c-module-list-*.png`. The pad grid view at 1440×900 and 1100×720, compared with `a-pad-grid-*.png`.
- **C with B's knobs has no prototype golden.** G21's knobs and drawn shapes are a human check: the handoff lists them for the user.
- **The editor's end-to-end test** (`integration_test`, `gui-e2e`, G29): open a `pack/` preset, edit a param, a choice and a cable, undo, Save as, close, open the saved file, and find the edits; roll a Starting sound; restart the Engine and find the recovery copy open.

## 12. Parity for saved files

- **The gate: a saved file reloads the same,** held to a byte-identical re-save: load, save, load the saved file, save again, compare bytes. That is the only check here that fails CI. CI runs it for every `pack/` synth and a scripted edit session's result (E46), and for every template's rolls at Roll numbers 1 to 3 (E49, E50). Locally it runs on the factory card's synths (names and counts only in any report).
- **The edited sound against its saved file,** Engine against Engine: render the live-edited Editor sound and the saved file reloaded under the v1 §9.1 script, on scripted `pack/` synths with `retrigPhase` on. Compare with the v1 §9.1 metrics. **Never sample by sample:** onsets move by up to 10 samples between loads (edit-findings, Traps).
  - **Self-variation** is measured over at least 3 loads of the saved file at different moments, as `history.py` did (edit-findings §4). One 37 ms twin underestimates it.
  - **A metric passes** when it is within its v1 §9.1 tolerance. The tolerances are v1's, unchanged and never loosened.
  - **A metric over its tolerance but within the measured self-variation** goes to the report as "listen", as v1's calibration does.
  - **A metric above the self-variation** goes to the report and the listening list. It is never a red check: the re-save is the gate.
- **Against the Reference:** a saved file is a preset, so the v1 §9.1 preset tiers run on it unchanged in delugemu. E46 adds a saved, edited `pack/` synth to the smoke tier with a stored Reference, and E50 adds one roll per template (CC0, ours). Locally, the full tier also runs on saved files when the user asks.
- One known loss is the reader's, not the writer's: a mod knob on a range cable reloads at its default (edit-findings §4). It changes the knob, not the sound.
- v1 §9.5 holds: never claim "not audibly different", never loosen a tolerance.

## 13. Kits and samples (last)

This work comes last, after the Synth editor, Starting sounds and sending. The Engine rules are #154's. **H1 (#199) decided the screens** on 2026-12-11; this section holds its decisions, and the names and defaults it took (§20).

### 13.0 The screens

- **The reference design** is `prototype/editor/` on branch `prototype/editor` at **a73e0b1**: its `README.md` (the Kits section) and `test/goldens/kits/*.png`, the Kits goldens G31 to G35 follow. `test/goldens/kits/variants/` holds the variants the user didn't pick; G tickets don't follow them. The Editor's own rules (§11.1) hold: layout C, dark mode, 44 dp controls in 48 dp hit areas, nothing needs a hover, a right click, a drag or a keyboard.
- **The drum list is a column** left of the module list (248 dp, 216 under 1240 dp). At 800 wide it sits beside the module list, above the detail pane. Its first entry is **Kit FX**, then each drum on its note (C1, C#1 …) with its sample and a small waveform. **It collapses to a rail** (76 dp: each drum's note and name, the selected one lit, still a tap to pick a drum; + opens the column with the add choices), by its own button or ⌘⇧D. The drum bar over the editing area shows the selected drum (name, "drum n of N", note, sample) and renames, moves (up, down) and removes it. **Add** adds a drum after the selected one: from a sample (then the browser), a copy of this drum, or a synth drum.
- **The sample browser opens in the editing area** (the module list and pane's place); the drum list and the play strip stay usable. A Synth's browser takes the same place.
- **A send shows in a dock** under the preset bar (§13.5), which minimizes to a **send trigger** in the top bar.
- **Collapsed or not, the drum column and the send dock keep their state for the session** (not across quits), whatever sound is open. Their buttons are keyboard-reachable like every button (Tab, then Enter or Space); ⌘⇧D and ⌘⇧U are extras, as ⌘Z is (§11.2).
- **A Kit's play strip** shows drum pads instead of the keyboard: MIDI note 36 + i plays drum i, a page of pads at a time, at least 48 dp each.
- **Switching drums keeps the selected module,** so two drums' filters compare in one tap.
- **Which ticket takes what H1 added:** E52 the Kit arpeggiator, MIDI and gate drums, `soundSources.<i>` counting every drum, `drums[]` in `SoundOpened` and `KitChanged`, `KitChanged`'s whole-Kit `values[]`, `cables[]`, `hidden[]` and `options[]`, and the reply rule for `EditKit` (and `SliceSample`, which E58 follows); E53 the loop markers and their names, `GetWaveform`'s range, `ListFolder` over `DX7/`, multisample oscillators read-only, and `OpenSound{kit_from_sample}`; E54 `cycle_frames` and the DX7 parameter names; E58 `SliceSample`'s reply, `EditKit{set_drums}` and `Audition`'s range. G31 the drum column, its rail and the drum pads; G32 the markers and zoom, the browser in the editing area, Add sample's result, multisample read-only and New Kit from a sample; G33 the wavetable's cycles and the DX7 bank grid; G34 the send dock, the send trigger and the clash's way out; G35 the slice view and hearing a slice before slicing.

### 13.1 Kits

- **A Kit opens as the Editor sound.** Each drum is a full Sound, edited with the same modules. A **Kit FX** module group edits the Kit's own effects: the Kit FX menu's Master (volume, pan, pitch), Filters, EQ, Delay, Reverb send, Mod-FX, Distortion, Stutter, Compressor and Sidechain (unpatched `GlobalEffectable` params, no cables), and the **Kit arpeggiator** (`kitArpMenu`, with its randomizer), which isn't a `GlobalEffectable` param.
- **The catalogue grows:** E52 extends `tools/sound_catalogue.py` to the 5 Kit-row items (`arpNoteModeMenuForDrums`, `arpChordSimulatorMenuKit`, `arpIncludeInKitArpMenu`, `sidechainSendMenu`, `outputMidiNoteForDrumMenu`), the Kit FX menu and the Kit arpeggiator, which #145 only outlined. Synth-only items (`not a Kit row`) hide in a drum with the reason "not in a Kit drum".
- **Names** follow §5.3: a drum's Setting is `soundSources.<i>.<name>`, where **i counts every drum** in `<soundSources>` in file order, whatever its kind: a Kit file holds sound drums (`<sound>`, or `<sample>` and `<synth>` in older files), `<midiOutput>` and `<gateOutput>` drums in one list (`Kit::readFromFile`), and note 36 + i follows that order. Kit FX Settings are the Kit file's own names. A drum's name is the Setting `soundSources.<i>.name`.
- **MIDI and gate drums** are listed on their note (greyed, with their output, "MIDI ch 10 · note 56"), played as the firmware plays them (which makes no sound in the app's output), moved and removed like any drum, and saved back unchanged. They aren't edited: they have no Settings in `SoundOpened` and no modules ("Edit it on the Deluge"). Add makes only sound drums.
- `EditKit{add_drum{after, xml?, selected?} | remove_drum{index} | move_drum{from, to} | set_drums{xml[], selected?}}` changes the drum list. `set_drums` replaces every drum (Kit FX untouched), drum `selected` the Kit's selected drum (none when absent); it is the undo of a slice (§13.6). **Its reply `KitChanged{drums[]{name, kind, sample_path}, removed_xml[], removed_selected[], values[], cables[], hidden[], options[]}`** gives the new list (`kind` is `sound`, `midi` or `gate`; `sample_path` is osc 1's file, empty for none) and the XML of every drum it removed, so undo can put them back, with `removed_selected[]`, one per `removed_xml`: whether that drum was the Kit's selected drum, which the undo passes back as `add_drum{selected}`. `selected` replaces any current selection and is meant only for the undo of a remove: a copy, a new drum and a redo of an add never set it. `add_drum` doesn't check names: two drums may share one, so a copy picks a new name itself. **A list change renames drums** (`soundSources.<i>` shifts with i), so `KitChanged` also carries the whole Kit's `values[]`, `cables[]`, `hidden[]` and `options[]` as `SoundOpened` does, under the new names; the GUI replaces what it holds with them. `SoundOpened` for a Kit carries the same `drums[]`. Every `EditKit` answered by `KitChanged` is one undo step and marks the sound Edited, as an `Edit` does (§10.3); an `ErrorReply` makes none. `add_drum{after: -1}` puts the drum first, so undoing `remove_drum{index: 0}` can put it back. The recovery copy (§11.8) is due after a `KitChanged` as after a `SoundChanged`. Undo steps from before a list change name drums by their old index; undo is last-in, first-out, so they apply only once that change is undone and the old names hold again.
- **Every `EditKit` and `SliceSample` gets exactly one reply,** `KitChanged`, or `ErrorReply{edit_kit}` or `ErrorReply{slice_sample}`, in queue order with `Edit`s (§10.3); the GUI matches replies by that order, as it does `SoundChanged`. **Refused as a whole:** no sound open, the open sound isn't a Kit, an index out of range, an `add_drum` or `set_drums` XML that isn't a drum, a `SliceSample` on a Kit with more than one drum or on a path that isn't a loadable WAV, and points that break §13.6's rules (unsorted, two equal, a start outside the file, more than 64). A refusal changes nothing. While an `EditKit` or `SliceSample` waits for its reply, the GUI sends no `Edit`, as while an `OpenSound` waits (§10.3), since the names may shift under it.
- MIDI on the editor channel plays the Kit as v1 §5 does: note 36 the first drum, 37 the second.
- Saved Kits go under `KITS/`.

### 13.2 Samples

- **The sample browser** lists a card folder (`ListFolder{path}` → `FolderListing{path, folders[], files[]{name, size}}`, from the Backend, v1 §7.3): `SAMPLES/…` for samples and wavetables, `DX7/…` for DX7 banks (§13.4). Breadcrumbs go up; folders show their file count; files their size and a small waveform. A tap highlights a file, shows its waveform and auditions it with v1's `Audition`; **Use this sample** assigns it.
- **Assigning** a sample is an edit: `osc1.fileName` (or a drum's) set to the card path. The Engine loads it. One undo step.
- **Sample Settings** are Settings from the catalogue: start, end, loop start, loop end, reverse, repeat mode, pitch and speed. They show on a waveform under the oscillator's Type: the file (path, rate, channels, length, size) with **Browse…**, **Add sample…** and, in a Kit, **Slice…**; then the waveform with its markers.
- **The four markers** are the firmware's (`MarkerType` START, LOOP_START, LOOP_END, END): **Start** and **End** always, **Loop start** and **Loop end** when Repeat is Loop. Pick a marker, then tap the waveform to place it; − and + nudge it by 1 ms (one sample at ×64), with its time and sample number shown. **Whole | ×8 | ×64** zooms around the selected marker. Outside start to end is dimmed.
- **Marker names** are the file's `zone` attributes (§5.3): `osc<n>.zone.startSamplePos`, `osc<n>.zone.endSamplePos`, `osc<n>.zone.startLoopPos`, `osc<n>.zone.endLoopPos` (a drum's under `soundSources.<i>.`), in sample frames. They are `LoopPoint` items: the Engine sets them directly on the oscillator's `SampleHolder`, not through `setValue`. This is a fourth route in §5.4's table, named in the catalogue's `route`.
- **The waveform:** `GetWaveform{path, start_frame?, end_frame?}` → `Waveform{path, frames, sample_rate, start_frame, end_frame, peaks, cycle_frames, channels}`: about 2000 min/max pairs over the range (the whole file when no range is given), one pair per frame when the range is shorter. `start_frame` and `end_frame` echo the range given (0 and `frames` when none was); a range outside the file, or with `start_frame` ≥ `end_frame`, is refused with `ErrorReply{get_waveform}`, never clamped, so the GUI matches replies to requests in flight by path and range. Zooming asks for the range it shows, so a marker can be placed to the sample. `cycle_frames` is a wavetable's cycle length (0 for a sample).
- **Multisample oscillators** (several `sampleRanges`) are read-only here: the oscillator shows "Multisample, N zones: edit on the Deluge", and its file and markers are `read_only` Settings (§11.3).
- **What E53 added** (the Engine's side; the GUI is G32's):
  - **`osc<n>.fileName`** is a Setting (route `sample_file`), the card path as the writer writes it: set, it loads the file as the sample browser does (`SampleBrowser::claimCurrentFile`, a host copy under §2): the oscillator becomes a Sample (`cuts_voices`), the markers take the whole file, and the repeat mode, the pitch (a Synth) or the drum's name and sidechain send (a Kit) follow the browser's rules. It loads as a sample, never as a wavetable (E54 sets a Wavetable's file, and refuses here say so). An empty path takes the sample out (`Sound::deleteMultiRange`): the oscillator keeps its type with no range, as a new sample drum has none, so the undo of an assignment puts the bytes back. A path the card image hasn't got, or a file that doesn't load as a sample, is refused before anything changes; serve copies a late one into the overlay first (§6.3; a sample up to 128 MiB). It reads empty for an oscillator that holds no single sample.
  - **`osc<n>.sampleRanges`** is a `read_only` Setting: the number of a Sample or Wavetable oscillator's ranges (0 for no file, FM, or another type). More than 1 is a multisample (or a multi-wavetable): its `fileName` reads empty and its markers 0, and an edit of them is refused with "Multisample, N zones: edit on the Deluge" ("Multi-wavetable, N zones" for a Wavetable). An oscillator of any other type that still holds more than one range (a Wavetable's, kept through a change of type) refuses a `fileName` too (E58).
  - **The markers** are set as the marker editor sets them (`SampleMarkerEditor::writeValue`), clamped into the file as its encoder clamps (only the end of a time-stretched, forward sample may pass the file's end). An edit's markers of one oscillator apply together, at the first of them, and must keep their order as a whole, as the marker editor keeps it: no two in one place (start before end; a loop point 0, for none, or strictly between them and before the file's end, loop start before loop end), or none applies. They are written so that none passes another on the way.
  - **An undo can put a sample back:** when the first pass (§5.4) takes an oscillator out of Sample (its type, its file emptied, FM), that oscillator's Settings the edit also sets and the menu shows now apply before it, since afterwards the menu hides them.
  - **An undo can put a replaced sample back:** loading a file resets what the browser sets, so the reply of an edit that changes an oscillator's `fileName` either way (one that loads a file, or one whose undo does: the file emptied, or a type or FM that takes it away) also carries, changed or not, that oscillator's `loopMode`, `transpose`, `cents`, four markers and volume (`defaultParams.oscAVolume` or `oscBVolume`), and a drum's `name` and `sideChainSend` (§5.5 lists changes; these may have the same old and new value). The undo built from the reply sets the old file first (the first pass) and those values after it, and so does a redo. The gold knobs' wavetable assignments the browser takes off aren't Settings, so no undo puts them back.

### 13.3 Bringing a WAV in

- **Add sample…** picks a WAV elsewhere on the computer. `ImportSample{host_path}` copies it into the card folder under `SAMPLES/IMPORTED/` (with " 2" … on a taken name, never overwriting), copies it into the live Engine's overlay (§6.3), refreshes the card image as a save does (§6.1 step 5), and answers `SampleImported{card_path, ok, error}`. The GUI then assigns it, opens the browser at `SAMPLES/IMPORTED/` with the file highlighted and tagged **Added**, says it was copied and assigned, and offers **Done**.
- **New Kit from a sample…** is in the Starting sound menu (and on the empty screen with Open and Starting sound, §11.2). It opens the browser in its own mode ("a Kit with one drum that plays it, ready to slice", **Make a Kit**). `OpenSound{kit_from_sample: card_path}` opens an unsaved Kit, named "<sample name> Kit", with one drum on C1 playing that sample: the firmware's defaults for a new sample drum, the sample assigned as above. It answers `SoundOpened{kind: kit}` like any `OpenSound` (§10.3). The GUI opens Oscillator 1, with **Slice…** as the primary button. Opening it over unsaved edits asks first, as any open does (§11.2).

### 13.4 Wavetables and DX7

- A wavetable oscillator takes a file from the card (`osc1.fileName`) and the wave index Setting. The GUI draws the table as its cycles, the wave-index cycle lit and drawn large beside them ("cycle 24 of 64"): `cycle_frames` (§13.2) gives the cycle length, and a `GetWaveform` range of one cycle gives its shape. **Choose…** opens the browser in wavetable mode at `SAMPLES/WAVETABLES/` (or the file's folder).
- A DX7 oscillator loads a patch from a `.syx` bank in the card's `DX7/` folder (where the firmware's DX7 browser opens): `ListFolder{"DX7/…"}` lists the banks, `ListDx7Bank{path}` → `Dx7Bank{path, names[]}` gives the 32 voice names, and `LoadDx7Patch{osc, path, index}` sets the oscillator's `dx7patch`. **Load from a bank…** replaces the editing area: the banks on the left, the 32 voices as a grid. A tap loads the voice at once and plays C3, so the user can tap through a bank; each load is one undo step.
- **The DX7 Settings are named by DX7 parameter, never by byte:** `osc1.dx7patch.<param>` for the voice (`algorithm`, `feedback`, `lfoSpeed` …) and `osc1.dx7patch.op<k>.<param>` for operator k (`op3.outputLevel`, `op3.rate1` …): the DX7's own parameter names in camelCase. The firmware's menu names ("env rate1", "DX7 feedback", `gui/menu_item/dx/param.cpp`) have spaces, so they can't be name parts. E54's catalogue holds the full list, completing the DX7 subtree #145 only summarised. **Only oscillator 1 can be DX7** (`osc/type.h`, `mayUseDx()`), so the prefix is always `osc1.` (a drum's `soundSources.<i>.osc1.`), and `LoadDx7Patch`'s `osc` is always 1. The GUI shows the voice (name, bank, "voice n of 32"), algorithm and feedback, six operator tiles that select an operator, its envelope drawn from its rates and levels, its settings, and the LFO.
- Use the firmware's own `.syx` reader. If it's tied to the UI, the small-copy rule (§2) applies if the part needed is small; otherwise it's a seam found during a ticket (§4.4).
- **What E54 added** (the Engine's side; the GUI is G33's):
  - **A Wavetable oscillator's `fileName`** loads the file as a wavetable, as the browser's own call (`claimCurrentFile(1, 1, 1)`) does into a Wavetable: its wavetable branch, a host copy under §2 (`sample-file` guard row). The oscillator stays a Wavetable and keeps its gold knobs. A file that doesn't load as a wavetable (stereo, or neither a `clm ` chunk nor a length in whole 2048-frame cycles, the firmware's signs) is refused before anything changes, where the browser would load it as a sample: an edit never changes the type that way, and any other type still loads a file as a sample (§13.2). An empty path lets the file go and keeps the oscillator's one range, as choosing Wavetable leaves it (the writer writes `fileName=""`), so an undo puts the bytes back. A multi-wavetable is read-only, like a multisample. The load's reset (the oscillator's volume, raised from 0 by `audioFileIsNowSet`) is carried in the reply as §13.2's rule says, so an undo of an assignment, a replacement or a type that took the file away is byte for byte.
  - **The DX7 voice's Settings,** in the catalogue's `dx7` route: the 126 operator parameters and 18 voice parameters DxParam edits, the random detune (`osc1.dx7randomdetune`, DxParam's own), the engine mode (`osc1.dx7enginemode`), and the voice's `transpose` and `name` (ten characters, each byte its Latin-1 character, padded with spaces), which a bank load sets and the menu doesn't. Byte 155 (the operators' on/off, the keyboard's DX column) isn't a Setting. Each parameter is set by DxParam itself (its `readValueAgain` for the patch and limit, then `setValue`), held to the editor's limit, except the LFO wave, which takes up to 15 so an undo of a load puts back what the firmware's bank reader gave (§13.4's reader misreads that byte; docs/implementation-notes/editor.md); the engine mode by `DxEngineSelect`. They read the oscillator's patch whatever its type, or the init voice while it has none (a host copy, `dx7` guard row), so a type change never changes them.
  - **A bank voice** loads as the cartridge menu loads it: the firmware's `DX7Cartridge` reads the file (its first 8192 bytes; a checksum error loads anyway, as on the Deluge) and `DxCartridge::loadPatch` unpacks voice n into oscillator 1's patch and kills the voices (host copies, `dx7` guard row), after the sounding voices are fast-released as for a Setting that kills voices. The firmware's rename of a new synth after the voice is left out: the Editor sound's name is the GUI's (§10.2). The reply lists every DX7 Setting the voice changed, so its old values undo the load. Refused before anything changes: oscillator 1 not DX7, a file the reader refuses, an index outside it, a Kit's drum that isn't a sound drum.

### 13.5 Sending with samples

- `SendToDeluge` on a sound that names samples sends **only the samples the Deluge lacks,** judged by path and size (a `dir` of each folder), then the preset last, so a preset never lands without its samples.
- **A sample at the same path with another size** is a different file. The send stops before writing anything and names those samples. It never replaces a sample other presets may use. **The way out,** which the GUI says: "Add sample…" on the drum copies the file into `SAMPLES/IMPORTED/` under a free name (§13.3), then send again; or rename the sample on the Deluge.
- Progress counts bytes over everything sent. **Cancel** (§7.2) stops between requests. Uploads run at about 37 KB/s: a 5 MB sample takes over 2 minutes.
- **What E55 added** (the Engine's side; the dock is G34's):
  - **The samples a preset names** are its `fileName`s, as attributes or elements (oscillators, drums, multisample ranges, wavetables), each once by its card path (`/SAMPLES/a.wav` and `samples/A.WAV` are one file, as FAT finds them). Only a `.XML` file is read for them. They are found in the card folder before any link opens; one whose path can't go over MIDI (not ASCII, `..`) fails the send there.
  - **One session for the whole send.** Once it opens, a first `SendProgress` with no files says the Deluge is being checked. A `dir` of each sample folder, 4 entries a time: over DIN the firmware drops a reply over 1 KiB whole. A page that gets no reply is asked again one entry a time; a folder that still won't list, or whose listing has an entry without a name, isn't trusted.
  - **`open` with `write: 1` truncates** (the firmware has no create-new mode), so a sample the listing hasn't got is checked with `open` for reading, whose reply gives the size, and checked again just before it is written. One there then is never written over: the send stops, and the preset isn't sent.
  - **Judged by path and size:** a sample the Deluge has at the same size isn't sent; one at another size is a `size_clashes` entry; one neither the card folder nor the Deluge has is a `missing` entry. Either stops the send before anything is written, and the error names them. A sample only the Deluge has counts as there (the preset plays the Deluge's).
  - **Then the preset's clash** (`on_clash`: Ask, Replace or Keep both, which never apply to a sample), then the samples, then the preset. **The preset's path is checked again just before its write** when samples went first (they can take minutes, and the user may save a file at that path on the Deluge meanwhile): Ask and Fail stop with `SendClash` (a resend finds the samples there), and Keep both picks the first free name again; Replace writes as it chose. A failure or a cancel removes the partial file, keeps the samples already sent, and doesn't send the preset; the error starts as §7.2's does ("cancelled; partial file removed") and adds which sample and that the preset wasn't sent.
  - `deluge-engine send` sends the same way and prints the samples it sent and the ones the Deluge had.
- **The send dock** (G34) replaces §11.11's short indicator for every send. It sits under the preset bar: a title, a progress bar over every byte, "2.3 MB of 5.5 MB · sample 6 of 6 · about 1 min 26 s left", one line for what's done ("5 sent · 3 on the Deluge already, so not sent"), the file being sent with its percent, what waits (the preset last), **Cancel**, and **Hide files**. The editor stays usable under it: a send sends the saved file, so editing meanwhile is harmless. **Send to Deluge is disabled while a send runs.** At the end it says **Sent** (bytes and time, and §11.11's "keeps its old version" note), **Cancelled** (what stays on the Deluge and that the preset wasn't sent; a later send skips those samples), or **Nothing was sent** (the clash: each sample with both sizes, and the way out). Its **Close** ends it.
- **The send trigger:** while a send runs, and until its dock is closed, the top bar shows a send icon in a progress ring with the percentage ("Sent", "Cancelled", "Not sent" at the end), beside the card item, or where it would be when the window is too narrow to show it (§11.2, v1's top bar). The dock's minimize button, the trigger or ⌘⇧U minimizes the dock; the trigger is then the send's only presence, and a tap on it (or ⌘⇧U) brings the dock back, with Cancel. The preset's own clash (Replace or Keep both, §11.11) is unchanged.

### 13.6 The slicer

The slicer is in (the user, 2026-12-10; #156).

- The firmware's slicer cuts one WAV into the drums of a single-drum Kit: region mode makes 2 to 256 equal slices, manual mode up to 64 points with a transpose each. A sliced Kit is an ordinary Kit file, so Kit Parity and sending cover it unchanged (#156).
- **The route is host code** (changed 2026-12-10, user): no firmware seam, under the small-copy rule (§2). `Slicer::doSlice` is private and tied to the sample browser, so E58 makes the same stock calls on the Editor Kit, about 117 lines without comments or blank lines (`doSlice` 93, the manual block and its session 24; the claim is shared with the `sample_file` route), following the firmware's code exactly rather than redesigning it:
  - **Region mode:** `doSlice`'s steps 2 to 6 in `research/slicer-size.md` (on branch `research/slicer-size`, 2df5ce7; its line numbers are at pin `775637caf`): osc 1 to sample, the fades for slices of 90 ms or more, a `SoundDrum` per slice with its zone, `assignDrumsToNoteRows`. The repeat mode is ONCE under 2002 ms per slice, else the firmware's own `FlashStorage::defaultSliceMode` (read the variable; don't hard-code CUT). `SampleHolder::loadFile` replaces the browser claim. The firmware's region mode kills voices only when `doSlice` changes the osc type; the Engine may also kill the first drum's voices first, as a host addition the code marks as one.
  - **Manual mode:** the manual-points block of `Slicer::buttonAction` (the firmware's own `firstDrum->killAllVoices()`, `numClips = numManualSlice`, `doSlice()`, then each drum's start, end and transpose from the points, the last end at `lengthInSamples`). Take the 64-point limit from `MAX_MANUAL_SLICES`. Keep the firmware's quirk: the fades and the ONCE or default repeat mode come from `doSlice`'s equal division into `numManualSlice` parts, not from each point's real length. Host rules for `SliceSample`'s points (the firmware's UI doesn't enforce all of these; they keep every slice non-empty): sorted ascending, each start from 0 (the first may be above 0) to below `lengthInSamples`, transposes clamped to ±24 as `verticalEncoderAction` does; two equal points are refused. In region mode `count` may not pass the file's length in frames (a host rule too: an empty slice's end 0 reads back as the whole file).
  - The host code names the firmware commit it follows in a comment.
- **A tripwire for pin moves,** like the startup guard (v1 §3.4): a `COPIES` row in `tools/startup_guard.py` also hashes the text of `Slicer::doSlice` and `Slicer::buttonAction` in `slicer.cpp`, stored with `checked_at_firmware` in a hashes file beside the host code, and run by `check.py`'s `guards` step with `--copy NAME` under `--firmware-dir`, so a check against `generative`'s tip trips it too. A pin move that changes either function fails it; that PR brings the host code up to date, then runs `--update`.
- `SliceSample{path, count | points[]{start, transpose}}` runs on the Editor Kit, under the firmware's rule (a Kit with one drum). **Its reply is `KitChanged`** (§13.1), or `ErrorReply{slice_sample}` under §13.1's reply rule; `removed_xml[]` holds the one drum it replaced. **Undo** sends `EditKit{set_drums{xml: removed_xml}}`, which puts the one drum back; **redo is `EditKit{set_drums{xml: the undo reply's removed_xml}}`**, never a fresh `SliceSample`: each new `SoundDrum` draws a random arpeggiator note pattern (the firmware's `Arpeggiator` setup), so slicing again isn't byte for byte the Kit the undo took away. Undo needs `removed_xml`, so it waits for the slice's reply, as every undo waits until everything before it has its reply (§11.7, §10.3). **Re-slicing** (8 slices instead of 16) is undo, then slice: the slicer needs the one-drum Kit.
- **The slice view** (G35): **Slice…** on a one-drum Kit's sample replaces the editing area. **Equal slices** (− and + for 2 to 256, and 4, 8, 16, 32, 64) or **Manual points** (a tap on the waveform adds a point, up to 64; each point a row with its start, its note, a transpose from −24 to +24 by − and +, and delete). Numbered markers on the waveform, "becomes 16 drums, C1 to D#2", and the Once-under-2-s rule stated. **Slice into N** slices; the pads then read Slice 1, Slice 2 … and play each slice through its drum. On a Kit with more than one drum, Slice… explains the one-drum rule instead.
- **Hearing a slice before slicing:** a tap on a slice in the waveform (equal slices) or ▶ on a point's row (manual points) plays that slice's range of the file; a bar under the waveform has previous, **Play slice N** and next, and says what's playing ("Playing slice 6 of 16 · 1.25 s to 1.50 s"), with the slice lit and a playhead on the waveform. It is v1's `Audition` of the `.wav` with a range: **`Audition` gains `start_frame, end_frame`** (both 0, or absent: the whole file, as before; for a preset path they're ignored). A manual point's transpose is heard after slicing.

### 13.7 Starting sounds for Kits, wavetables and DX7

- **Kit templates** pick each drum's sample at random from the card's `SAMPLES` folders by name (folder names containing KICK, SNARE, HAT, CLAP, TOM, PERC, CYMBAL, RIDE or CRASH, any case), then randomise the drum's Settings. A drum whose word finds no folder is left out. If none is found, the roll fails with "no drum samples under SAMPLES/".
- **Wavetable templates** pick from the card's wavetables: WAV files under a folder whose name contains WAVETABLE. CI generates a CC0 wavetable fixture if `pack/` has none.
- **DX7 templates** randomise a small, safe set: algorithm, operator ratios, output levels and envelope rates within ranges, feedback under a cap. The base patch is written by hand (CC0).
- CI uses only `pack/` samples and generated fixtures.
- **What E56 added:**
  - Three templates after §8.1's nine: `wavetable` (a subtractive Wavetable oscillator over a sine sub), `dx7` (a
    hand-written voice, algorithm 5, key sync on, the modern engine set; it draws the algorithm among 1, 2, 5 and 6,
    the modulators' coarse ratios, the output levels and some envelope rates, feedback capped at 5) and `kit` (nine
    sample drums, one per word). The ranges table gains `kind` (`synth` or `kit`) and `samples` ({fileName Setting:
    WORD}); a Kit's ranges name its drums' Settings, `soundSources.<i>.<name>` by the base's drums.
  - **The pick:** the roll walks the card folder's `SAMPLES/` (any case; names starting with `.`, such as macOS's `._`
    files, left out) and takes the `.wav` files with a folder below `SAMPLES/` whose name holds the word, any case;
    files in a matching folder's subfolders count. They are sorted by byte, and each pick draws one, equally likely,
    from the Roll number's stream before the ranges. The picked files are set as one edit (`osc1.fileName`, as the
    browser loads them), then the ranges; a file the Engine refuses (a stereo WAV under a WAVETABLE folder) fails that
    draw with the rule `file`, which draws again.
  - **A Kit** sets every drum, then removes the drums whose word found nothing (`EditKit` remove, the last first), so
    `--json`'s `settings` name the drums as the rolled Kit numbers them, and `left_out` lists the words. It plays
    v1's Kit script, but over every kept drum (up to 9; v1's plays the first 8): each on 36 + i, held 250 ms, 500 ms apart, with §8.4's tail. A Kit has no areas: its
    roll is always whole.
  - None found: a Kit fails with "no drum samples under SAMPLES/", the Wavetable template with "no wavetables under
    SAMPLES/".

### 13.8 Kit Parity

Saved Kits go through the v1 Kit tier (v1 §9.1) and the byte-identical re-save (§12).

- **`pack/` has no Kits,** so CI runs on CC0 Kits on `pack/`'s generated drum samples (E57): E52's hand-written Kit and the Kits `tools/parity/kits.py` writes (every drum sample once; a Kit with a setting each a drum can change, a synth drum and Kit FX; sound drums with a gate and a MIDI drum between them). The gate runs on each as written and after a Kit edit session (the first drum's filter, decay, a cable and name, and Kit FX). Locally it runs on the factory card's Kits too (`python3 -m tools.parity resave --card …`, names and counts only).
- **The Kit tier:** two of those Kits, edited and saved by the Engine, are in the smoke tier with stored References (the saved card, `tests/fixtures/saved-card/KITS/SAVED/`); they play `pack/`'s samples, which both sides' cards take from `pack/`. The edited Kit against its saved file runs as §12's does for a Synth (`saved-sound --kits`), with the v1 Kit script.

## 14. Agent access (last)

The use: the user asks an agent to design sounds, then auditions them in the app (#155). The interface is `deluge-engine` CLI commands plus an agent skill in this repo. No MCP server, no chat panel. It comes after everything else, Kits and samples included (§18.1).

### 14.1 The verbs

Each is a standalone Engine process. It boots on the card image like a render worker, and like every Engine it refreshes the image from the folder first (v1 §3.6), so `get` after `set` sees the new file. Each prints JSON with `--json`. Each takes Synths and Kits.

| Command | Does |
|---|---|
| `deluge-engine templates --card FOLDER` | list the templates, their areas and ranges |
| `deluge-engine roll --card FOLDER --template ID [--roll N] [--area A --from CARDPATH] --name NAME` | roll a Starting sound into `SYNTHS/AGENT/NAME.XML` (`KITS/AGENT/` for a Kit template): the agent form of §8.3, which E59 adds |
| `deluge-engine get --card FOLDER --preset CARDPATH [NAME …]` | every Setting (or the named ones) and every cable, with raw and display values |
| `deluge-engine set --card FOLDER --preset CARDPATH --name NAME [SETTING=VALUE …] [--cable SOURCE:DEST=AMOUNT[:unipolar] …]` | apply the edits through the editor's code (§5.4) and save the result as `SYNTHS/AGENT/NAME.XML` (or `KITS/AGENT/`) |
| `deluge-engine save-as --card FOLDER --preset CARDPATH --name NAME` | save a copy, written by the firmware's writer, into the matching `AGENT/` folder |
| `deluge-engine render --card FOLDER --preset CARDPATH --metrics [--out WAV]` | render the v1 §9.1 note script and print level, spectrum (third octaves) and envelope metrics. A WAV only with `--out` |

- `set` takes display values by default (as the Deluge shows them), and raw ones as `raw:N`. `--cable`'s `DEST` is a cable destination's protocol name from the catalogue (§5.3).
- `--name` follows §6.1's name rules.

**What E59 built** (the skill, E60, relies on it; `deluge-engine --help` prints the same):

- Every verb takes `--card-cache DIR` and `--audio null` (any other device is a usage error). Exit status 0 done, 1 failed (a refused edit, a name that exists, the Engine failed), 2 a usage error, 70 a firmware freeze (the freeze handler's status; the JSON object comes first). With `--json` every verb prints exactly one JSON object on stdout, `"ok": true` with its result, or `"ok": false` with `"error"`; the firmware's own prints go to stderr.
- **Display values** are the GUI's (`gui/lib/catalogue/values.dart`): numbers as the menu shows them (`"20"`, `"+3"` where the menu shows a sign), `Off`, a choice's label; a cable amount `-50.00` to `+50.00`. `set` takes the same text, a choice by its label or its stored value in any case, a cable amount with up to two decimals (stored as the menu stores it, `PatchCableStrength::writeCurrentValue`; also a cable shown as a Setting, such as Vibrato's `lfo1->cable.pitch`), and `raw:N` (`raw:TEXT` for a text Setting). A display value outside the menu's range is refused, not clamped. **A display value that shows as the current one keeps the stored value** (the menu's steps don't hold every stored value), so `get`'s own text sets nothing and a `get` → `set` round trip is byte-identical; `raw:N` is always taken as given. The C++ table is `engine/cli/display.g.inc`, which `tools/sound_catalogue.py` generates with the catalogue.
- `--cable SOURCE:DEST[:DEPTH_OF]=AMOUNT[:unipolar|:bipolar]`: `DEPTH_OF` names the cable whose amount a depth cable controls (§5.3); without a polarity the cable keeps its own. Amount 0 deletes it.
- **`set` writes nothing unless every item applies**: an unknown name, a value it can't read, a §15 value (not in a preset), or any item the editor refuses fails the call with every reason. The edit runs as one drag (applied at once). A Setting or cable named twice is a usage error. **The editor refuses a hidden Setting** (`get`'s `hidden`) at any value but its current one (§5.4), so set what shows it first, in the same call.
- `--name` follows §6.1, and is also refused when blank or ending in a dot or a space.
- `templates --json`: `{"templates": [{id, name, kind, areas, rms_db, release_s, ranges: [{name, area, from, to} | {name, area, choices}], cables: {count, from: [{source, destination, from, to}]}, caps: [{name, max}], samples: [{name, word, area, files}]}]}`, display values as text; `files` counts the card's files the pick can take (§13.7). It doesn't boot the firmware.
- `get --json`: `{path, name, kind, drums: [{index, name, kind, sample}], settings: [{name, raw, display, hidden?, choices?: [{value, label}]}], cables: [{source, destination, depth_of?, raw, display, polarity}], warnings}`. `hidden` is the firmware's reason when the menu hides the Setting now; `choices` are the options it offers now. §15's values aren't listed.
- `set --json`: `{path, from, changes: [{name, old: {raw, display}, new: {raw, display}}], cables: [the changed cables as get lists them, or {source, destination, deleted: true}]}`. `save-as --json`: `{path, from}`. `roll --name --json`: the worker form's JSON (§8.3 step 5) with `path`.
- `render --metrics --json`: `{path, kind, seconds, metrics: {peak_dbfs, rms_dbfs, min_note_rms_dbfs, tail_rms_dbfs}, notes: [...]}`, the roll's four measures (§8.4) and one entry per held step (a Synth's three, a Kit's one per drum): `pitches`, `on_s`, `off_s`, `on_frame`, `off_frame`, `end_frame` (the next step's note-on), `level_dbfs` (RMS of the step to `end_frame`), `peak_dbfs`, `attack_s` (to the end of the first 10 ms window within 3 dB of the held part's loudest), `release_s` (to the end of the first 10 ms window 20 dB below the 50 ms before the note-off; null when the note had decayed by then, more than 40 dB under its loudest, or doesn't fall that far before `end_frame`), `bands` (30 third octaves, 25 Hz to 20 kHz, of the held part, as Parity's spectrum: `{hz, db}`, `db` null where the hold is too short for the band) and `envelope_dbfs` (RMS of each 10 ms window from the note-on). The script is v1 §9.1's (a Kit: v1's Kit script), with its 1.5 s tail; the silence measure is the last 100 ms of that tail.
- The verbs don't refresh the card image after writing: the next Engine's boot does (§14.2), as the app's list helper does. Refreshing in the writing process would run the image builder's FatFS beside the booted firmware's, which `buildOrRefreshCardImage` forbids.

### 14.2 Where they write

- **Only new files** under `SYNTHS/AGENT/` and `KITS/AGENT/` in the card folder. A name that exists, compared without case, is an error: never overwrite.
- Nothing else in the card folder. They never write into a card image; the image changes only by the refresh every Engine does at boot. No audio to a device (`--audio null` is forced). `render --out` writes only where it is told; the skill tells agents to use a temporary folder.
- The app's picker shows these files through the Catalog refresh (§6.3), so the user auditions them like any preset.

### 14.3 The skill

`skills/deluge-sound-design/SKILL.md` (and whatever link the agent harnesses need to find it) teaches an agent the verbs, with the catalogue (`catalogue/sound-menu.json`) and the templates as its reference: how to read a Setting's range and display, how to make a cable, how to judge a render by its metrics (an agent can't listen), and the rules in §14.2. It teaches only `roll --name`, never the worker form. Write it with the `mattpocock-skills:writing-for-agents` skill.

### 14.4 Tests

A CI script drives every verb on `pack/` content with timeouts: list, roll, get, set with a param, a choice and a cable, save-as, render with metrics, a Kit through roll, set and save-as into `KITS/AGENT/`, a `--out` inside the card that must be refused, and a second `set` to an existing name that must fail.

## 15. The stretch goal: trying with song effects and bend range

Nothing depends on it. It lets the user try the sound with the values the preset doesn't save (#147):

- The Song's reverb values (all but reverb amount, which the preset has, plus its sidechain) and the clip's two bend ranges, named `song.reverb.<name>` and `clip.<name>`, through the same `Edit`.
- They are never written to the file, nor to the recovery copy, nor to undo.
- The reverb is the Song's, so it changes for the Setup's Bindings too. It goes back to the FX song's (or the blank song's) when the sound closes, at the next FX song change, and at an Engine restart. Bend ranges go when the sound closes.
- The GUI shows them in a **Not saved** module group, collapsed, marked "For trying only: not saved". Capability `try_unsaved`.

## 16. Out of scope for v2

- Live editing on a real Deluge, and the app as a Deluge's screen (#142).
- Starting sounds from a text description in the app, and a chat panel.
- An MCP server for the Starting-sound maker. It would be a thin wrapper over §14's CLI later.
- User-made Starting-sound templates.
- Single Song FX params set from the host: Song FX stay as v1 sets them, by an FX song (except the stretch goal's reverb, §15).
- Steering a live Piece (#121), and Play live from the editor.
- Trying a sound on the Drums and FX Parts' lanes in a Piece.
- A whole-file read-back after sending (§7.2).
- Retriggering held notes after a voice-killing change (§5.4).
- v1's other non-goals (v1 §1) stand: plugins, other platforms' Engines, signing, audio input.

## 17. Tests, CI and checks

v1 §11 holds. Every test has a timeout, and `tools/check.py` runs them all. v2 adds:

| Step | Adds |
|---|---|
| `guards` | `tools/sound_catalogue.py --check` (§4.1); the template tables against the catalogue (§8.2); the generated Dart and C++ tables current |
| `asan`, `release` | the catalogue's C++ table compiled in a test (E40); the editor (edits on a playing `pack/` preset: no stuck voice, voices 0 at the end, the reported changes, hidden list and options, ramps and what they report, a voice-killing change); the catalogue's "shown when" against `isRelevant()` per synth mode and oscillator type; the recovery copy's overlay growth (§5.7); saving (byte-identical re-save, the card-folder write, `exists`, `..`, late files, the Catalog refresh); Try in a Piece (an XML pick renders the same bytes twice; `PlayPiece` with an XML pick and with an `editor` pick); sending (the fake Deluge, §7.3, always with `--deluge-udp`); rolls (each template at Roll numbers 1 to 5 passes the rules, and the same Roll number gives the same bytes twice); the agent verbs (§14.4); Kits and samples as they land |
| `asan`, `release`: the smoke tier | the saved files' stored References (§12) |
| `gui` | the Editor's widget and golden tests |
| `gui-e2e` | the editor flow (§11.12) |

- **Local only:** delugemu Parity of saved files, the factory-card re-save, and sending to a real Deluge (H3).
- CI never opens a CoreMIDI port to hardware. The CoreMIDI link is tested by H3 and by unit tests of its framing.

## 18. Order of work and tickets

### 18.1 Order

When several tickets are free, take the one earliest in this list. The dependencies in the table are the only hard limits.

1. **Foundations:** E40, E41.
2. **The Synth editor:** E42, E43, E44, E45 in the Engine; G20, G21, G22, G23, G24 in the GUI.
3. **Saved files hold:** E46.
4. **Try in a Piece:** E47, G26.
5. **Sending to a Deluge:** E48, E61, G27. Then H3 is the user's.
6. **Starting sounds:** E49, E50, G25. Then G29, the end-to-end test of the whole editor flow. Then H2 is the user's.
7. **The pad grid view:** G28.
8. **The stretch goal:** E51, G30.
9. **Kits and samples,** once H1's docs PR has merged: E52, G31, E53, G32, E54, G33, E55, G34, E56, E57. Then the slicer: E58, G35.
10. **Agent access:** E59, E60. After everything else, as the user asked: E59 waits for the Kits templates and Kit Parity (E56, E57), so **agent access waits for H1 by design.**

The GUI is a second track. It builds against `FakeBackend` from the day the v2 schema lands (E41), so it never waits for the Engine. Run one Engine ticket and one GUI ticket at a time when both are free.

H tickets are the user's (§19). They are labelled `ready-for-human` from the start, and the orchestrator never works them. H1 can be done whenever the user likes; the Kits work and agent access wait for it.

### 18.2 Tickets

F tickets are PRs to gismya/deluge-generative. E and G tickets are PRs to this repo. H tickets are human-in-the-loop sessions with the user (`ready-for-human`). All are sub-issues of the v2 epic, with blocking links that match the last column. Each E, F and G ticket is sized for one agent session. The IDs continue v1's (F1 to F8, E1 to E38, G1 to G15), so the run's handoff files don't collide. They are names, not an order: §18.1 gives the order. The Issue column was filled when the tickets were cut; the epic is #159.

| ID | Issue | Ticket | Spec | Blocked by |
|---|---|---|---|---|
| E40 | #160 | The settings catalogue: the generator in `tools/`, the Settings rules, the cable destinations and their names, its known gaps fixed (the reverb sidechain items included), pad positions, generated Dart and C++ tables (the C++ compiled in a test), `--check` in `guards` | §4 | |
| E41 | #161 | Protocol v2: the messages of §10.3 to §10.6, `protocol_version` 2, capabilities, the Python client, `ErrorReply` for what isn't built yet | §10 | |
| E42 | #162 | The Editor sound in the Engine: open through XML, beside the Setup on the editor channel (the empty-Setup rewrite included), params and cables through `AutoParam`, ramps, change reports (Engine API and test-script `edit` lines) | §5.1-§5.4, §5.5's change reports, §5.6 | E40 |
| E43 | #163 | Settings that aren't params: the menu route for every field with its fallback order, fast release before voice-killing Settings, hidden Settings from `isRelevant()`, options from `getOptions()`, the catalogue's "shown when" checked | §4.3, §5.4, §5.5 | E42 |
| E44 | #164 | The editor in `serve`: `OpenSound`, `CloseSound`, `Edit`, the editor channel in `SetSetup`, Audition's channel; the overlay writer and the test-script `save` line; the recovery copy and `GetSoundXml`; `PlayPiece` and restarts | §5.2, §5.7, §5.8, §10.3 | E41, E43 |
| E45 | #165 | Saving: `SaveSound`, the path checks, the card-folder copy, `exists`, the image refresh and Catalog, late files | §6 | E44 |
| E46 | #166 | Parity for saved files: byte-identical re-saves, the edited sound against its saved file with measured self-variation, a saved edited synth in the smoke tier | §12 | E45 |
| E47 | #167 | Try in a Piece: XML and `editor` Sound picks, the worker's overlay, `RenderDone` with the XML, `PlayPiece` with XML picks | §9, §10.6 | E44 |
| E48 | #168 | Send to a Deluge, part 1: the smSysex client, the link interface with its UDP link, `deluge-engine send`, the fake Deluge in CI | §7.2-§7.4 | |
| E61 | #169 | Send to a Deluge, part 2: the CoreMIDI output and Deluge source, port discovery, the sender thread, `SendToDeluge` and `CancelSend` in `serve`, the Deluge port in `SetDevices` and `Devices` | §7.1, §10.4 | E41, E48 |
| E49 | #170 | Starting sounds: the template format proved on Pad and Bell, templates built into the binary, `deluge-engine roll` (the worker form), the playability script and rules, the Roll number, `Roll` and `Templates` | §8.1-§8.4, §8.6, §10.5 | E45 |
| E50 | #171 | The other seven templates (Bass, Lead, Pluck, Keys, Texture/Drone, FX/Noise, Blank), area rolls, saved rolls in the smoke tier | §8.1, §8.2, §8.5, §12 | E46, E49 |
| E51 | #172 | Stretch: trying with the Song's reverb and the bend ranges (Engine) | §15 | E44 |
| E52 | #173 | Kits: the catalogue's Kit items, a Kit as the Editor sound, drum names and the drum list, per-drum Settings, Kit FX, saving Kits, `EditKit` | §13.0, §13.1 | H1, E45 |
| E53 | #174 | Samples: `ListFolder`, assigning a sample, sample Settings and the `LoopPoint` route, `GetWaveform`, `ImportSample` | §13.0, §13.2, §13.3 | E52 |
| E54 | #175 | Wavetable and DX7 oscillators: file and wave index, `.syx` banks, the DX7 Settings in the catalogue | §13.0, §13.4 | E53 |
| E55 | #176 | Sending with samples: only the missing ones, the size clash, Cancel | §13.0, §13.5 | E53, E61 |
| E56 | #177 | Kit, wavetable and DX7 templates | §13.0, §13.7 | E50, E53, E54 |
| E57 | #178 | Kit Parity for saved Kits | §13.0, §13.8 | E46, E52 |
| F9 | #179 | ~~S8: `Slicer::sliceIntoKit`~~ dropped 2026-12-10 (`wontfix`): the slicer is host code | §13.6 | |
| E58 | #180 | The slicer: `SliceSample` on the Editor Kit, `EditKit{set_drums}` for its undo, and `Audition`'s frame range for hearing a slice | §13.0, §13.6 | E53, H1 |
| E59 | #181 | Agent access: the CLI verbs for Synths and Kits, `roll`'s agent form among them, and their CI script | §14.1, §14.2, §14.4 | E45, E50, E56, E57 |
| E60 | #182 | Agent access: the skill, for Synths and Kits | §14.3 | E59 |
| G20 | #183 | GUI: the Editor screen, preset bar, play strip, module list and detail rows from the catalogue, options, hidden Settings and Show hidden, the fake editor | §11.1-§11.4, §11.12 | E40, E41 |
| G21 | #184 | GUI: knobs and drawn shapes in the detail pane (a human check: no prototype golden) | §11.3, §11.12 | G20 |
| G22 | #185 | GUI: patch cables both ways and the Patch cables module | §11.5 | G20 |
| G23 | #186 | GUI: undo, redo and the recovery copy | §11.7, §11.8 | G20 |
| G24 | #187 | GUI: Save, Save as, the own-files list, Edit on a Setup pad, pointing the Binding at the saved file, the same-folder `SetCard` when the window becomes active | §6.2, §6.3, §11.2, §11.8 | G20 |
| G25 | #188 | GUI: Starting sounds: templates, rolls, Roll number, area rolls, the roll history | §11.9 | G20 |
| G26 | #189 | GUI: Try in a Piece | §11.10 | G20 |
| G27 | #190 | GUI: Send to Deluge and the Deluge port setting | §11.11 | G20 |
| G28 | #191 | GUI: the pad grid view | §11.6 | G21, G22 |
| G29 | #192 | End-to-end test of the editor flow | §11.12, §17 | G21, G22, G23, G24, G25, E45, E49 |
| G30 | #193 | Stretch: the Not saved module (GUI) | §15 | G20 |
| G31 | #194 | GUI: Kits: the drum list and the Kit FX module | §13.0, §13.1 | H1, G20, G23, G24, E52 |
| G32 | #195 | GUI: the sample browser, sample Settings on a waveform, Add sample | §13.0, §13.2, §13.3 | G31, E53 |
| G33 | #196 | GUI: the wavetable picker and DX7 bank loading | §13.0, §13.4 | G32, E54 |
| G34 | #197 | GUI: sending with samples, progress and Cancel | §13.0, §13.5 | G27, G32, E55 |
| G35 | #198 | GUI: the slice view | §13.0, §13.6 | G32, E58 |
| H1 | #199 | HITL: the Kits-and-samples screens session (prototype on `prototype/editor`), which also decides the slicer. Closes with a docs PR updating §13 | §13 | |
| H2 | #200 | HITL: try the Starting sounds with the user, and revise the templates' ranges and the playability rules | §8.4 | G25, E50 |
| H3 | #201 | HITL: the hardware check: send a preset to a real Deluge and load it there | §7.3 | G27, E61 |

42 tickets: 22 E, 16 G, 1 F (F9, dropped 2026-12-10), 3 H. G29 waits for E49 so its roll step runs against the real Engine. If E49 is parked, the orchestrator removes that blocking link and G29 leaves the roll step out.

## 19. Running unattended

v1 §14 holds: the run never stops as a whole, no design question should need the user, the parking rules, and the Never list. The orchestrator follows [docs/agents/orchestration.md](agents/orchestration.md). v2 adds:

- **H tickets** are the user's. The orchestrator labels them `ready-for-human`, never gives them to an implementer, and lists them in the state file's top section. A ticket blocked by an H ticket waits; that isn't parking.
- **Docs-only PRs** merge after their review pass once `--only guards` passed, under §2's conditions.
- **The playability rules are drafts.** Narrow a template's ranges instead of changing a rule; note it for H2 (§8.4).
- **A menu item the menu route can't set** takes §5.4's fallback order, and at worst ships `read_only`. It never parks E43.
- **A seam found during a ticket** follows §4.4: a small copy under §2's rule lands in the ticket; otherwise the ticket lands without that item.
- **A new message** follows v1 §7.6: add it, raise `protocol_version`, write it into §10 in the same PR, name it in the handoff.

**Highest risks,** in the order the tickets meet them:
1. **Menu items driven without the UI.** `soundEditor` state left over from one item can leak into the next. Set each item up fresh, and test every item in every synth mode under the sanitizers (E43). §5.4's fallback order handles an item that won't take the menu route.
2. **The current clip.** The Editor clip must stay current while Setups change and Auditions play. A Setup change that moves the current clip breaks the menu route silently. Test it.
3. **A stale catalogue.** A pin move that changes a menu class. `--check` is the defence: never regenerate without re-reading the classes it names.
4. **Writing to the card folder.** The only place v2 can lose the user's work. Temp file and rename, the `exists` check, the own-files list, and tests that try to overwrite a file that isn't the user's.
5. **Freezes from an edit or a recovery copy.** The watchdog and the restart policy handle the Engine. The recovery copy must not loop (§5.7).
6. **Sending without hardware.** CI has only the fake Deluge. H3 is the check that counts.

**When the user is back** they read the state file's top section, as in v1, plus the H tickets waiting for them, the `read_only` Settings, and any template ranges narrowed for H2.

## 20. Defaults taken

The decisions (#143 to #157) left these open. This spec took a default for each, so no ticket stops on them. The user may change any; the ticket that builds it records what it used.

| Where | Default |
|---|---|
| §3 | v1 §10: the Engine ignores `GENERATIVE/MIDI OUT.XML` (firmware #588); every Part plays as sound |
| §4.2 | compound menu items: two Settings for a transpose, one text Setting for a sync; the arp Preset item and the actions aren't Settings |
| §4.2 | catalogue columns `menu_item`, `route`, `read_only`, `roll_area`, `cuts_voices`, `pad`, `hidden_reason`; pad places parsed from the firmware, not hand-kept |
| §4.3 | the "shown when" column is checked against `isRelevant()` by a test (E43); the app's visibility comes from the firmware at run time |
| §4.4 | a seam found during a ticket: the ticket lands without the item, a follow-up takes it |
| §5.1 | opening always goes through XML at `_ENGINE/OPEN.XML` |
| §5.2 | the editor channel is a field of `SetSetup`; a clash with a Binding refuses the Setup; with all 16 bound the sound plays only from `Note` channel 0; Audition moves below the editor |
| §5.2 | an empty Setup: the host rewrites incoming channels to the editor's (fallback MIDI follow) |
| §5.3 | **a deviation from #146:** a cable's polarity is a value, not part of its name, since the firmware keeps one cable per source and destination |
| §5.3 | a cable's destination is a Setting name where a single-Setting menu item makes it, else a `cable.` name (the five pitch adjusts, and volume targets only files hold); the Engine translates both |
| §5.4 | the menu route's fallback order, ending in `read_only` |
| §5.4 | Settings that change what shows apply first inside one edit; a hidden Setting already at the value isn't refused |
| §5.4 | cable amounts ramp between non-zero values; making and deleting a cable don't ramp |
| §5.4 | fast release only before Settings that kill voices; unison count and filter mode apply as they are; held notes aren't retriggered |
| §5.5 | `SoundChanged` reports a ramp's target as new; options per choice Setting come from `getOptions()` |
| §5.7 | the recovery copy about 1 s after the last edit, at `_ENGINE/EDITOR.XML`; the 5 s freeze-loop guard |
| §5.8 | `PlayPiece` unloads and reloads the Editor sound; edits are refused while a Piece plays live |
| §6.1 | `SaveSound.overwrite` as the Engine's second guard; the name rules (no `..`, no `/ \ : * ? " < > |`, at most 100 characters); `exists` compared without case; temporary files named `._engine-…` |
| §6.1 | the card image refreshes after every save, as a same-folder `SetCard` |
| §6.3 | late files copied into the overlay when first named, judged against the booted image's manifest |
| §6.3 | the GUI's same-folder `SetCard` when the window becomes active, at most once every 10 s |
| §7.1 | the Deluge port: contains "Deluge" and ends "Port 1", or the only "Deluge" port; the sender subscribes to its source itself |
| §7.2 | the clash check by `open` for reading; Keep both names `<name> 2.XML`, …; 512-byte blocks; session tag `deluge-engine`; a failed write deletes the partial file |
| §7.3 | the fake Deluge is `deluge-engine probe` over DIN-over-UDP; `--deluge-udp` turns CoreMIDI off |
| §7.4 | `deluge-engine send`, `--on-clash fail` by default |
| §8.1 | each template's synth mode: one per template, its base file's |
| §8.2 | templates in `templates/` as base XML plus a ranges JSON in display units; built into the binary; Blank has no base file |
| §8.3 | the roll's two forms; one roll at a time, outside the two render workers |
| §8.4 | the playability script's tail (the longer of 1.5 s and `release_s` plus 1 s); silence means below −60 dBFS over the last 100 ms of a window that ends `release_s` plus 1 s after the last note-off; measured in C++ |
| §8.5 | an area roll's template: the one the sound was rolled from, else the GUI asks (last used, else Blank) |
| §8.6 | SplitMix64 for the Roll number |
| §9 | XML picks at `SYNTHS/_EDITOR/PART_<index>.XML`; Synth Parts are the Parts with no lanes; with no A, A renders first |
| §10.5 | a second `Roll` cancels the first |
| §11.2 | "Discard unsaved changes?" on opening another sound or closing one, not on a roll |
| §11.4 | the hidden list starts collapsed; one flag for every module, kept for the session; Show hidden leaves the flag alone (G38) |
| §11.7 | 200 undo steps; a drag is one step; opening a sound clears the stack |
| §11.8 | the recovery copy across quits (judged simple) in Application Support; Save as names with " 2", " 3" … in `SYNTHS/` |
| §11.9 | the roll history lasts the session, plus "Before rolling"; a roll is named "<Template> <Roll number>" and auditions C3 for 1 s; past 10 it keeps more only while no entry can be dropped without losing something |
| §13 | Kit Setting names `soundSources.<i>.…`, i counting every drum of any kind; `EditKit` (with `set_drums`) and its undo; `KitChanged` (§13.1); the §13 messages |
| §13.0 | (H1) the drum column, collapsible to a rail; the browser in the editing area; the send dock, minimizable to the top bar's send trigger; both states kept for the session; ⌘⇧D and ⌘⇧U; drum pads in a Kit's play strip; switching drums keeps the module. **The dock shows for every send, not only long ones** (the user chose the dock for a long send; one indicator for all is this spec's choice) |
| §13.1 | MIDI and gate drums listed, played, moved, removed and saved, never edited; the Kit arpeggiator is part of Kit FX (E52); `EditKit` and `SliceSample` replies in queue order with `Edit`s; `KitChanged` carries the whole Kit's values, cables, hidden and options; `add_drum{after: -1}` adds first |
| §10.7 | (E52) `add_drum` without XML is the firmware's new drum (`enterDrumCreator`'s); a list change rewrites and reloads the Kit; a Kit keeps one drum; a drum's cable is named under its prefix; `move_drum{from_index, to_index}`; the selected drum follows its drum, and removing it leaves none selected; `removed_selected[]` and `add_drum{selected}` carry the selection through undo, so nothing is kept in the Engine; `add_drum` doesn't check names; the Kit arpeggiator's ArpeggiatorSettings, which a Kit file doesn't store, aren't offered |
| §13.2 | the four markers, named after the file's `zone` attributes; `GetWaveform` takes a frame range and gives `cycle_frames`; multisample oscillators read-only |
| §13.3 | New Kit from a sample as `OpenSound{kit_from_sample}`, named "<sample name> Kit", from the firmware's new-drum defaults |
| §13.4 | DX7 banks listed from `DX7/` with `ListFolder`; DX7 Settings `osc1.dx7patch.<param>` and `osc1.dx7patch.op<k>.<param>`, the DX7's own parameter names in camelCase, the full list in E54's catalogue |
| §13.4 | (E54) a Wavetable's `fileName` loads as a wavetable and refuses a file that won't, never loading it as a sample; an emptied Wavetable keeps its range; the DX7 voice's Settings add the random detune, the engine mode, `transpose` and `name` (Latin-1, padded), not the operators' on/off; the LFO wave takes up to 15; a non-DX7 oscillator's DX7 Settings read its patch or the init voice; a load fast-releases first and doesn't rename the sound |
| §10.9 | (E54) `ListDx7Bank` runs with the browser's reads; `LoadDx7Patch` answers `SoundChanged` in the editor's queue and reads the bank from the card folder; `LoadDx7Patch.drum` names a Kit's drum; `cycle_frames` follows the firmware's wavetable signs (clm chunk, whole 2048-frame cycles, mono WAV); `GetWaveform` reads plain AIFF, not AIFF-C; capability `dx7_banks` |
| §10.8 | (E53) `FolderListing.folders[]` carry a file count; a listing is sorted by name without case; `GetWaveform` reads WAVs only; an imported name's FAT-refused characters become `_`; `kit_from_sample`'s Kit is named "<file name> Kit"; capability `samples` |
| §10.10 | (E58) `set_drums` takes an optional `selected` (absent: none), and its undo is another `set_drums`; `SliceSample` names `count` or `points` as two fields, exactly one set; one manual point is allowed; a MIDI or gate drum, an oscillator 1 with more than one range of any type, an oscillator 1 in FM or ring mod, and more slices than frames are refused; a slice's redo is `set_drums`; region mode kills voices first and a non-Sample oscillator 1 becomes a Sample before the claim (host additions); `Audition`'s `end_frame` 0 is the file's end and `ms` still caps a range; no new capability |
| §13.2 | (E53) a file set by an edit loads as a sample, never a wavetable; an empty file takes the oscillator's range away; `osc<n>.sampleRanges` says how many ranges; an oscillator's markers in one edit apply together and keep their order |
| §13.3 | imports go to `SAMPLES/IMPORTED/` with " 2" … on a taken name |
| §13.5 | a sample at the same path with another size stops the send; the way out is a copy under a free name (Add sample…); Send is disabled while a send runs |
| §13.6 | `SliceSample` answers `KitChanged`; undo is `EditKit{set_drums}`; re-slicing is undo then slice; slice audition is `Audition` with `start_frame, end_frame`, without the point's transpose |
| §13.7 | the drum folder words; wavetables are WAVs under a folder whose name contains WAVETABLE |
| §13.8 | (E57) the CI Kits: E52's and three generated ones on `pack/`'s CC0 drum samples; the Kit edit session touches only the first drum (a sound drum in each) and Kit FX; two saved, edited Kits in the smoke tier, their samples from `pack/`; `resave --card` takes the card's Kits after its synths |
| §14 | the verb names; `set` takes display values, raw as `raw:N`; the skill at `skills/deluge-sound-design/` |
| §15 | stretch values named `song.reverb.…` and `clip.…`; the reverb goes back when the sound closes |
| §18 | IDs continue v1's; H1 to H3 for the human sessions; E48 split into E48 and E61 |
