# deluge-engine v2 spec: sound editing

v2 adds a sound editor to the app. It has its own preset, played live from MIDI beside the Setup, and it edits everything the Deluge's sound menu edits. It saves with the firmware's own writer to the card folder, sends the saved file to a Deluge, tries the sound in a Piece, and makes Starting sounds from built-in templates.

This spec builds on the [v1 spec](spec.md). Everything in v1 still holds unless a section here changes it, and §3 lists every v1 section that changes. Section numbers in this file refer to this file; "v1 §N" refers to `spec.md`.

Terms are in [GLOSSARY.md](../GLOSSARY.md). Generative-mode terms keep the firmware's meanings.

Background:
- [edit-findings.md](edit-findings.md): the spike that edited a playing preset and saved it with the firmware's writer, spike code on branch `spike/edit-preset` (f85fce1).
- [ADR 0001](adr/0001-engine-owns-the-sound-being-edited.md): the Engine owns the sound being edited.
- `research/sound-menu-catalogue.md`, `.json` and `sound_menu_catalogue.py` on branch `research/sound-menu-catalogue` (17b70e2): what the sound menu edits, and the generator §4 moves into this repo.
- `research/deluge-file-transfer.md` on branch `research/deluge-file-transfer` (ae5e70b): the smSysex file API.
- `research/slicer-size.md` on branch `research/slicer-size` (2df5ce7): the slicer.
- `prototype/editor/` on branch `prototype/editor` (06117e0): the reference design for the Editor screen (§11).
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

- **Merging in this repo** (changes v1 §2): the agent may merge its own PRs when CI is green and a review pass found nothing it must fix. **A PR that only changes documentation** (Markdown under `docs/`, `GLOSSARY.md`, `README.md`, `AGENTS.md`, skill text) may merge after its review pass without waiting for CI. Everything else needs green CI.
- **Firmware seams** follow v1 §2 and §4 unchanged. v2's seams are in §4.4. Never copy firmware code into this repo, not even to avoid a seam: the slicer (§13.6) is the known case.
- **Writing to the card folder** (new): the Engine writes there only to save a sound (§6), to bring a sample in (§13.3), and for agents (§14). It writes a new file, or overwrites a file on the user's own list (§6.2). It never deletes a file in the card folder and never writes the card image.
- **Starting-sound templates are CC0 data written by hand in this repo.** Never derive one from a factory preset, a factory sample or any file on the factory card.
- **Test content** stays v1's: CI uses `pack/` and fixtures the repo generates, including the templates and sounds rolled from them.
- **No speakers, timeouts, no listening verdicts:** as v1 and `AGENTS.md`. **Agents never send to a real Deluge:** CI and agents use the fake Deluge (§7.3), and a real one is the user's (H3).

## 3. What changes in v1

| v1 section | Change | Here |
|---|---|---|
| §1 Goals | v2's goals | §1 |
| §2 Standing rules | docs-only PRs merge without CI; writes to the card folder | §2 |
| §3.1 Processes | the live Engine also runs the Editor sound and a Deluge sender; render workers also roll Starting sounds | §5, §7, §8.3 |
| §3.3 Repo layout | adds `catalogue/` (the catalogue), `templates/` (the Starting-sound templates), `engine/edit/` and `engine/roll/` (C++), `skills/` (the agent skill) | §4.1, §8.2, §14.3 |
| §3.5 Platform layer | Apple-only code: the CoreMIDI backend gains an output | §7.1 |
| §3.6 Storage | **the write path:** saves reach the card folder; late files; the image refreshes after a save | §6 |
| §3.8 Threads | the Deluge sender thread; edit commands and ramps on the engine thread | §5.6, §7.1 |
| §3.9 CLI | `roll`, `send`, `templates`, `get`, `set`, `save-as`; `render --metrics` | §7.5, §8.3, §14 |
| §5 Setups | the Editor sound plays beside the Setup on its own channel; Audition's channel moves | §5.2 |
| §6.1, §7.5 Pieces | a Sound pick can carry preset XML, or name the Editor sound | §9 |
| §6.6 Pieces live | the Editor sound leaves and comes back like the Setup | §5.8 |
| §7.2 Versions | `protocol_version` 2; new capabilities | §10.1 |
| §7.3 State | **the one exception** (ADR 0001): the Engine owns the Editor sound | §10.2 |
| §7.4 Messages | `SetSetup` gains the editor channel; `SetDevices` and `Devices` gain the Deluge port; the Catalog refreshes after a save | §10 |
| §8 GUI | a third screen, Editor; reference design `prototype/editor` | §11 |
| §9 Parity | saved files | §12 |
| §11 CI | the catalogue check, the editor, roll, send and agent tests | §17 |
| §13 Order and tickets | v2's | §18 |
| §14 Running unattended | HITL tickets, docs-only merges, v2's risks | §19 |

## 4. The settings catalogue

The catalogue is the list of every setting the Deluge's sound menu edits, generated from the firmware source. The Engine, the GUI, the templates and the agent skill all work from it.

### 4.1 Where it lives

- The generator moves from branch `research/sound-menu-catalogue` to `tools/sound_catalogue.py`. Its hand-kept table per menu-item class (`CLASSES`) moves with it.
- It writes three files, all committed:
  - `catalogue/sound-menu.json`: the catalogue.
  - `gui/lib/catalogue/catalogue.g.dart`: the GUI's table.
  - `engine/edit/catalogue.g.inc`: the Engine's table (§5.4).
- `python3 tools/sound_catalogue.py --check` fails when any firmware input or menu-item class source changed since the last run (each is hashed), or when regenerating changes any of the three files. `tools/check.py`'s `guards` step runs it. A pin move then fails until someone re-reads the classes it names, updates `CLASSES` and regenerates.

### 4.2 What it holds

Per setting, as the research found (#145): its menu path and label, where it is stored (patched param, unpatched param, patch cable, field on `Sound`, `Source`, `ModControllableAudio` or `ArpeggiatorSettings`, DX7 patch, action, or not in the preset), its **name** (§5.3), the param ID for params, the cable name where it differs from the file name, the range and the Deluge's display scaling, the enum values with their stored strings, "shown when", and:

- `menu_item`: the firmware's menu-item global and its C++ class, so the Engine can reach it (§5.4);
- `section`: the Starting-sound section it belongs to (§8.5);
- `cuts_voices`: true for the settings whose change kills the Sound's voices (synth mode; oscillator type to or from sample, wavetable, DX7 or input);
- `pad`: its place on the shortcut grid (`paramShortcutsForSounds`, `paramShortcutsForSoundsSecondLayer`, `modSourceShortcuts`), parsed from the firmware like the tree, for the pad grid view (§11.6);
- `hidden_reason`: a short text made from "shown when", such as "FM doesn't use the oscillator type".

The 12 items that are not in the preset (the Song's reverb but for reverb amount, the clip's two bend ranges and play direction) stay in the catalogue, marked `not_in_preset`. The editor leaves them out (§11.4) except in the stretch goal (§15).

### 4.3 Known gaps to fix in E40

- The catalogue lacks the options for the Mod-FX type and for interpolation.
- It lists the filter modes HPF-first.
- It repeats Noise and the DX7 items.
- It has no pad grid positions.
- "Shown when" is a hand reading of each class's `isRelevant()`, not checked against the firmware. **E43 checks it:** the Engine walks the real menu items in each synth mode and oscillator type and calls `isRelevant()` (§5.5), and a test fails where the catalogue disagrees. The fix goes in `CLASSES`.

The prototype's generator (`prototype/editor/tool/gen_catalogue.py`) patched the first three. Fix them in the generator, not by hand in the JSON.

### 4.4 Firmware seams

v2 needs none for the Synth editor. The spike drove every edit and the writer with stock calls (edit-findings §5).

| # | Seam | Why | When |
|---|---|---|---|
| S8 | `Slicer::sliceIntoKit`: the UI-free part of `doSlice` as a public function that `doSlice` calls | the slicer without copying `doSlice` (§13.6) | only if H1 keeps the slicer. Likely changes the Release build, so the user merges it (v1 §2). Ticket F9. |
| S9 | a public read-only accessor for `Submenu::items` | to reach a menu item the Engine can't name through `extern` (§5.4) | only if E42 or E43 finds such an item. Release unchanged (an unused inline member). The implementer cuts it as an F ticket. |

A DX7 `.syx` bank loader tied to the UI may need a seam too (§13.4). E54 finds out and cuts one if so.

## 5. The editor in the Engine

### 5.1 The Editor sound

- The **Editor sound** is one preset the live Engine plays for the editor. There is at most one. It is a Synth in v2's core, and a Kit after §13.
- It is one more instrument in the running song, built like a Binding (v1 §5): an always-active session clip, its MIDI input set to the editor channel (§5.2). **Its clip is the firmware's current clip,** because the menu items work on the current clip (edit-findings §2.1).
- **Opening always goes through XML.** The Engine reads the preset's bytes (from the card image, a late file, or the message), writes them into its overlay at `_ENGINE/OPEN.XML`, and loads that. So the Editor sound never shares an instrument with a Binding that has the same path, and a Binding's preset opens as a copy (#146).
- It keeps the name and the source path the GUI gave. Saving sets them to the new file (§6.1).
- Opening another sound releases the old one's notes, frees it once its tail is silent (as v1 §5 frees a replaced preset), and loads the new one beside it.
- The Engine keeps nothing across a restart: the GUI opens the recovery copy again (§5.7).

### 5.2 Where it plays

- `SetSetup` gains `editor_channel` (§10.3). 0 means **Auto**: the highest channel with no Binding. With an empty Setup, Auto plays from every channel. A number 1 to 16 is that channel.
- The editor channel is part of the Setup's whole state. A `SetSetup` that gives the editor a channel a Binding uses is refused as a whole, as a channel given twice is (v1 §7.4). The GUI never sends one: binding the editor's channel in Setup moves the editor to Auto.
- With all 16 channels bound, Auto has no channel. The Editor sound then plays only from the on-screen keyboard (`Note` on channel 0 means "the editor", §10.3), and `SetupApplied.editor_channel` is 0.
- **Audition** (v1 §5) moves to the highest channel that has neither a Binding nor the editor.

### 5.3 Names and values

- **A setting is named by its place in the preset file:** the path below the root element, dot-separated, with attributes and child tags alike (the reader treats them the same). For example `osc1.type`, `defaultParams.lpfFrequency`, `defaultParams.envelope1.attack`, `lpfMode`, `arpeggiator.arpMode`. The catalogue holds every name. This keeps them Deluge names (v1 §7.8) and avoids the firmware's two-names trap (#145: `volume` vs `volumePostFX`, 27 cable names).
- **A patch cable is named by its source and its destination,** both as the file writes them in `<patchCable>` (`lfo1`, `oscAPhaseWidth`). A cable on another cable's amount also names the cable it controls. Its amount and polarity are its values. (#146's resolution lists polarity with the name; a cable is unique per source and destination in the firmware, so polarity is a value here.)
- **A value is what the file stores:** a raw integer for a param or cable amount (exact, so it saves losslessly), and the file's string for an enum or text field (`saw`, `24dB`, a sample path). Never a menu index: option lists shift (#145).
- The GUI shows values as the Deluge does (0 to 50, ±25 pan, cents, option names) with the catalogue's scaling. Agents' CLI does the same (§14).

### 5.4 Applying an edit

Edits run on the engine thread, through the v1 command queue (v1 §3.8), one at a time. The route per kind:

| Kind | Route |
|---|---|
| patched and unpatched params | `AutoParam::setCurrentValueInResponseToUserInput` on the Editor clip's model stack (`getPatchedAutoParamFromId`, `getUnpatchedAutoParamFromId`) |
| patch cables | `PatchCableSet::getAutoParamFromId(…, allowCreation)`, then the same setter. Amount 0 deletes the cable, in the firmware's own code. Never touch the model stack after a 0. |
| everything else | **the menu route:** the firmware's menu item through `SoundEditor::setup`, `setValue`, `selectEncoderAction(0)`, so each leaf's own `writeCurrentValue` runs with its kill rules, patching redos and knob swaps |

- **The Engine's table** (`engine/edit/catalogue.g.inc`) maps each name to its route: the param ID, or the menu-item global declared `extern` with its class. The compiler checks every ID and class, so a pin that renames one fails the build. Without RTTI, the class is how the Engine knows the item's value type.
- If an item can't be declared `extern` (a `static` or an unnamed namespace), take seam S9 (§4.4).
- **Order inside one edit:** settings that change what shows (synth mode, oscillator types, filter modes) first, then the other settings in the order given, then cables. So an undo that restores a synth mode and the values it reset works in one step.
- **Ramps.** An edit marked `drag` applies at once: a drag is already many small steps. Any other change to a param (a typed value, an undo, a section roll) steps from the current value to the new one in 32 host steps 2 ms apart (about 64 ms of virtual time). A new edit to the same param replaces its ramp. Fields and enums don't ramp. Generative's `setLiveRamp` isn't used: it doesn't move with the transport stopped.
- **Settings that kill voices** (`cuts_voices`): the Engine calls `Sound::fastReleaseAllVoices`, waits 10 ms of virtual time, then applies. Held notes stay silent until their next note-on. They aren't retriggered.
- Unison count and filter mode apply as they are. They step a sounding voice, as the Deluge's own knob does (edit-findings §2).
- **Refusals,** per item: an unknown name, a value of the wrong type, a setting that is hidden after the first pass, or a cable the firmware refuses (`Sound::maySourcePatchToParam`). The rest of the edit still applies. Out-of-range values are clamped by the firmware's own code, and the reply gives the clamped value.

### 5.5 What the Engine reports

- After each edit, the Engine reads every setting in the catalogue and every cable, and compares with before. The reply (`SoundChanged`, §10.3) lists **every value that changed with its old and new value,** side effects included. The GUI builds its undo from these.
- **Visibility comes from the firmware.** The Engine calls each menu item's `isRelevant()` on the Editor sound, as the Deluge's menu does, and sends the list of hidden settings, each with the catalogue's `hidden_reason`, whenever the list changes. The catalogue's "shown when" is only documentation and a test (§4.3).
- A sample setting shows only with a sample loaded, as on the Deluge.

### 5.6 Threads and rates

- The GUI sends drag edits as they come, at most 60 a second, combining the ones in between. The Engine applies each in turn.
- Reading every setting after an edit is about 200 reads on the engine thread, well under a millisecond. If a profile shows otherwise, the ticket finds a cheaper diff and records it.
- The rates (60 a second, 64 ms, 10 ms) are guidelines. A ticket may lower them if that makes it simpler, and says so.

### 5.7 The recovery copy

- About 1 s after the last edit, the Engine writes the Editor sound with the firmware's writer (§6.1) into its overlay at `_ENGINE/EDITOR.XML`, reads it back through FatFS, and sends it as `SoundXml`. It also sends one in answer to `GetSoundXml`.
- The GUI keeps it (§11.8). After an Engine restart, the GUI sends the card, the Setup and the devices again, then `OpenSound` with the recovery copy.
- **A recovery copy that freezes the Engine** must not loop. If the Engine fails within 5 s of opening a recovery copy, the GUI opens nothing next time, keeps the file and says so in the status line.

### 5.8 Beside Setups, Auditions and live Pieces

- Setup changes don't touch the Editor sound, except a `SetSetup` that moves its channel.
- **`PlayPiece`** (v1 §6.6) unloads the Editor sound with the Setup: the Engine writes it to `_ENGINE/EDITOR.XML`, frees it, and loads it back after `StopPiece`. Its values are the same, so the GUI's undo stays valid. While a Piece plays live, `Edit`, `OpenSound` and `SaveSound` get `ErrorReply`.
- The editor never offers Play live (#149).

## 6. Saving

### 6.1 How the Engine saves

`SaveSound{path, overwrite}`:

1. **Check the path.** It is under `SYNTHS/` for a Synth (`KITS/` for a Kit), ends in `.XML`, and has no `/ \ : * ? " < > |`, no control characters and at most 100 characters in its name. If the file exists in the card folder and `overwrite` is false, the reply is the error `exists` and nothing is written.
2. **Write it with the firmware's writer:** `StorageManager::createXMLFile(path, …, mayOverwrite)`, `Output::writeToFile(clip, currentSong)` through `Instrument*` (not `Sound::writeToFile`), `closeFileAfterWriting`. The file lands in the overlay. The writer takes the arp settings from the clip, so arp edits go to the clip.
3. **Copy it out:** read the file back through FatFS (`f_open`, `f_read`), write it to the card folder as a temporary file in the same folder, and rename it into place.
4. **Name the sound:** the Editor sound's name and path become the file's, as `performSave` does.
5. **Refresh:** reply `SoundSaved`, then refresh the card image as a same-folder `SetCard` does (the image is cloned, updated and renamed into place, and a process that opened the old image keeps it), and send `Catalog` with the new file.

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

- A **late file** is a file the card folder gained, or changed, after the live Engine's image was built: a sound saved by an agent (§14), a sample brought in (§13.3), a file the user copied in.
- When a command names a card path the live Engine's image lacks, or has with another size or mtime than the folder, the Engine first copies the file from the folder into its overlay through FatFS. Its own saves are already there.
- A render worker or roll worker boots on the newest image: the one the last refresh made. The live Engine's own saves refresh it (§6.1), and so does the GUI's same-folder `SetCard` below.
- The GUI sends `SetCard` with the same folder when the app window becomes active, at most once every 10 s, so the Catalog shows files agents and the Finder added.

## 7. Sending to a Deluge

### 7.1 The route

- **The Engine sends**, since it owns MIDI (v1 §3.1). It gains a CoreMIDI output for this. The firmware's own MIDI output stays dropped.
- The route is the smSysex JSON file API over MIDI sysex (#144). The Deluge needs community firmware 1.3.0 or later. Requests are `F0 00 21 7B 01 04 <msgId> <JSON> [00 <7-in-8 packed data>] F7`, replies use command `05` with the same `msgId`.
- **A sender thread** runs it, never the engine thread: it calls no firmware code. Sysex from the Deluge's port goes to the sender, not to the firmware, while a send runs.
- **The port.** The Engine uses the first MIDI destination whose name contains "Deluge" and ends in "Port 1", or the only one whose name contains "Deluge". `SetDevices.deluge_port` overrides it. `Devices.deluge_ports` lists the candidates. The GUI hides "Send to Deluge" when the list is empty and no port is set.
- **A link interface** sits under the sender: CoreMIDI for the app, UDP for tests (`--deluge-udp LISTEN:SEND`, framed like v1's DIN-over-UDP route, v1 §3.7).

### 7.2 A send

`SendToDeluge{id, path, on_clash}` sends the file at `path` in the card folder to the same path on the Deluge, so the two cards mirror each other.

1. Open a session (`session`, tag `deluge-engine`) and use only its message IDs. No reply in 2 s: the error is "no file API: the Deluge needs community firmware 1.3.0 or later".
2. **Check for a clash:** `open` the path for reading and `close` it. If it exists and `on_clash` is `ASK`, reply `SendClash{id, path}` and stop. The GUI asks **Replace** or **Keep both**, and sends again with that answer.
3. **Keep both** sends to the first of `<name> 2.XML`, `<name> 3.XML`, … that the Deluge doesn't have. (#152 says "renamed, as the Deluge renames". If the implementer finds the firmware's own rule for a free name, use it instead and record it.)
4. **Write it:** `open` with `write: 1` (it creates missing folders, and truncates an existing file), then `write` blocks of 512 data bytes, then `close`. One request at a time.
5. **Check every reply:** a 2 s timeout on each request, and each `write` reply's `size` equal to the bytes sent. On a failure, retry that request once, then stop with the error (FatFs `FRESULT` codes named). No read-back of the whole file: add one only if uploads turn out to fail silently.
6. Reply `SendProgress` as blocks go, then `SendDone{id, ok, error, deluge_path}`.

A preset already loaded on the Deluge keeps its old version until it is loaded again. The GUI says so with "Sent".

`CancelSend{id}` stops after the current request, closes the file and deletes the partial file on the Deluge. It is in the schema from the start; the GUI offers it for samples (§13.5).

### 7.3 Testing it

- **The fake Deluge in CI** is a second Engine, `deluge-engine play --card FOLDER --din-udp LISTEN:SEND --audio null`, answering through the firmware's own smSysex handler (`smsysex.cpp`, already compiled in). The sender talks to it over UDP. The file lands in the fake's overlay, and the test reads it back with the `read` verb.
- **Fallback:** if the firmware's handler doesn't answer in the host build, a small Python fake in `tools/` answers the verbs the sender uses. Record which.
- Unit tests cover the 7-in-8 packing, a short `write`, a request with no reply, the retry, and Keep both's names.
- **H3:** the user sends a preset to a real Deluge and loads it there. The feature counts as done only after that.

### 7.4 The CLI

`deluge-engine send --card FOLDER --path CARDPATH [--port NAME | --deluge-udp LISTEN:SEND] [--on-clash replace|keep-both|fail]` does the same from the command line, for tests and by hand. Default `fail`.

## 8. Starting sounds

### 8.1 The templates

v2 ships nine built-in templates (#148). No user templates.

| ID | Name | Synth mode |
|---|---|---|
| `bass` | Bass | subtractive |
| `lead` | Lead | subtractive or ring mod |
| `pad` | Pad | subtractive |
| `pluck` | Pluck | subtractive |
| `keys` | Keys | subtractive or FM |
| `bell` | Bell | FM |
| `texture` | Texture/Drone | subtractive or ring mod |
| `fx` | FX/Noise | subtractive or ring mod |
| `blank` | Blank | the Deluge's own new synth, lightly randomised |

- They use subtractive, FM and ring mod, with the built-in waves (sine, triangle, square, saw and their analog versions). Wavetable, sample and DX7 Starting sounds come with Kits and samples (§13.7).
- The synth mode column is a starting rule. A template may narrow it.

### 8.2 The form

- Each template is data in `templates/`: a hand-written base preset `templates/<id>.xml` (CC0, never derived from a factory preset) and a ranges table `templates/<id>.ranges.json`. `templates/LICENSES.md` says they are CC0. Blank has no base file: its base is the firmware's `setupAsBlankSynth`.
- Base files have no long comments (the reader freezes with E365 on one).
- A ranges table is keyed by catalogue names, with values in the Deluge's display units so a person or an agent can read it:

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
    {"source": "lfo1", "destination": "pitch", "display": [-3, 3]},
    {"source": "envelope2", "destination": "lpfFrequency", "display": [5, 25]}
  ]},
  "targets": {"rms_db": -18, "release_s": 4.0, "caps": {"defaultParams.lpfResonance": 30}}
}
```

- **Fixed and random, as a starting rule** (#148): every template fixes volume, the synth mode family, voice mode and polyphony, and leaves the arp off. It sets the arp's stored fields (`arpMode`, `noteMode`, `octaveMode`), never the arp preset. It randomises the timbre within its ranges: oscillator types and levels, detune and unison, filter cutoff, resonance and mode, the envelopes, LFO shape and rate, 0 to 3 patch cables from its list, and the sound's own FX amounts. Its character stays: Pad keeps a slow attack, Pluck a zero sustain.
- **The table is tried first on two templates.** E49 proves the format on Pad and Bell. What the table can't express (a cable that depends on the synth mode, a setting that only makes sense with another) goes into code in `engine/roll/`, per template, and the ticket records it. E50 writes the other seven in whichever form E49 settled.
- A check in the `guards` step loads every table against the catalogue: every name exists, every range fits the setting's range, every base file parses.

### 8.3 Rolling

A **roll** makes a Starting sound from a template. It runs in a render worker (v1 §6.4) so a freeze can't take the live Engine down:

```
deluge-engine roll --card FOLDER --template ID [--roll N] [--section S --base FILE] --out FILE.XML [--json]
```

1. Boot on the card image. Load the base (the template's file, `setupAsBlankSynth` for Blank, or `--base` for a section roll).
2. Draw each random setting from the ranges, through the same edit code as the editor (§5.4).
3. Write the sound with the firmware's writer (§6.1, steps 2 and 3, into the overlay and out).
4. Render the v1 §9.1 note script in the worker and check the playability rules (§8.4). If a rule fails, draw again. After 20 failed draws, fail with the rule that failed most.
5. Write the XML to `--out`. With `--json`, print the template, the Roll number, the draws it took, the metrics and, for a section roll, the section's edit.

In the live Engine, `Roll` (§10.5) starts one roll worker. At most one roll runs at a time, outside v1's limit of two render workers.

### 8.4 The playability rules (drafts)

On the §9.1 note script's render:

- peak at or below −1 dBFS;
- RMS over the held notes within ±3 dB of the template's `rms_db`;
- sound during every held note: RMS above −40 dBFS;
- silence after the last note-off: below −60 dBFS within the template's `release_s` plus 1 s;
- resonance and FM feedback at or below the template's `caps` (checked on the values, not the render).

**These are drafts** (#148). They are revised with the user once real sounds have been tried (H2), not by the run. An implementer never changes a rule's numbers. A template whose rolls keep failing gets narrower ranges, which are template data, and the change goes in the handoff for H2.

The measurements are C++ in `engine/roll/`, shared with `render --metrics` (§14).

### 8.5 Sections

A **section roll** draws one section again and keeps the rest of the sound. The sections are `oscillators`, `filter`, `envelopes`, `modulation` (LFOs and cables) and `fx`. The catalogue gives each setting its section, and a ranges entry may override it.

- The live Engine passes the Editor sound's current XML as the base, and the template is the one the sound was rolled from. For a sound that wasn't rolled, the GUI asks which template; the default is the last one used, else Blank.
- The result is an edit (`RollDone.section_edit`): the section's settings, and the cable edits that turn the current cables into the rolled ones (deleted cables at amount 0). The GUI sends it as a non-drag `Edit`, so it ramps (§5.4) and undoes like any edit.
- The playability rules apply to the whole sound.

### 8.6 The Roll number

- A **Roll number** (32-bit) makes a roll again: the same template, Roll number and app version give the same Starting sound. It is never called a Seed.
- A roll without `--roll` takes a random one and reports it.
- The random draws come from a small fixed generator in this repo (SplitMix64), never from `std::` distributions, whose output differs between libraries. The redraws after a failed rule continue the same stream.
- A template change can change what a Roll number gives. That's accepted.
- **Kept only while it costs nothing extra** (#148). If it complicates a ticket, the ticket drops it, removes it from the protocol and the GUI, and records that.

## 9. Try in a Piece

- **A Sound pick can carry preset XML** instead of a path (`SoundPick.xml`), or name **the Editor sound** (`SoundPick.editor`). The live Engine replaces an `editor` pick with the Editor sound's XML as it is when the request comes, written as in §5.7.
- The render worker writes an XML pick into its own overlay at `SYNTHS/_EDITOR/<name>.XML`, then sends the usual `next recipe part` line with that path. Nothing reaches the card folder, and the file goes when the worker exits.
- `RenderDone.recipe` gives that pick with its XML, so the GUI can keep it as a working pick and render it again later without the editor.
- **Only Parts that take a Synth:** the current genre's Parts with no lanes. The Drums and FX Parts take samples, and wait for §13.
- **What the user sees:** §11.10.

## 10. The protocol

### 10.1 Version and capabilities

- `protocol_version` is **2** (E41). Later additions follow v1 §7.6: a new kind of message raises it again, and the implementer writes it into this section in the same PR.
- New capabilities: `editor`, `save`, `send_to_deluge`, `roll`, `try_in_piece`, `try_unsaved` (§15), and `kits` (§13). The GUI hides what the Backend doesn't offer. E41 lands the schema and answers every new command with `ErrorReply` (unimplemented) until its ticket implements it.
- A Deluge bridge (v1 §7.8) could take the edit messages too: they name Deluge things (preset-file names and values), never Engine internals.

### 10.2 State: the one exception

v1 §7.3 has the GUI own every document and send it whole. **The Editor sound is the only exception** ([ADR 0001](adr/0001-engine-owns-the-sound-being-edited.md)). The Setup (with its editor channel), Pieces, devices and settings stay GUI-owned and are sent whole.

- The Engine owns the Editor sound. An edit is a command that changes one or more settings or cables. The Engine answers with every value that changed and what now hides.
- The GUI shows what the Engine reports. It keeps what survives an Engine restart: the sound's source file and name, the undo stack built from the replies, and the recovery copy (§5.7).
- Why: edits come at knob speed, too often to send the whole sound, and the firmware's side effects decide what an edit does.

### 10.3 Messages: the editor

GUI to Engine:

| Message | Fields | Effect |
|---|---|---|
| `SetSetup` | v1's, plus `editor_channel` | the editor channel (§5.2): 0 Auto, 1 to 16 a channel |
| `OpenSound` | `path` or `xml`, `name`, `source_path` | open the Editor sound (§5.1). `source_path` is the file it came from, empty for a roll. Answer `SoundOpened` |
| `CloseSound` | | release and free the Editor sound |
| `Edit` | `seq, settings[]{name, value}, cables[]{cable, depth_of?, amount, polarity}, drag` | apply (§5.4). Answer `SoundChanged` with the same `seq` |
| `GetSoundXml` | | answer `SoundXml` now |
| `Note` | v1's | channel 0 plays the Editor sound |

A `value` is `oneof {int64 number, string text}`. A `cable` is `{source, destination}`.

Engine to GUI:

| Message | Fields |
|---|---|
| `SetupApplied` | v1's, plus `editor_channel` (the channel in use, 0 for none) |
| `SoundOpened` | `ok, error, name, source_path, kind` (synth or kit), `values[]{name, value}` (every setting), `cables[]`, `hidden[]{name, reason}` |
| `SoundChanged` | `seq, changes[]{name, old, new}, cable_changes[]{cable, depth_of?, old_amount, new_amount, old_polarity, new_polarity}, hidden[]` (whole list, only when it changed, with `hidden_changed`), `voices_released, errors[]{name, message}` |
| `SoundXml` | `xml`, `seq` (the last edit it holds) |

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
| `SendProgress` | `id, done_bytes, total_bytes` |
| `SendClash` | `id, path` |
| `SendDone` | `id, ok, error, deluge_path` |
| `Devices` | v1's, plus `deluge_ports[]` |

`Catalog` keeps v1's form. It lists subfolders too (`SYNTHS/AGENT/`), as v1's already does.

### 10.5 Messages: Starting sounds

| Direction | Message | Fields |
|---|---|---|
| GUI → Engine | `Roll` | `id, template, roll_number?, section?` (a section roll uses the Editor sound) |
| Engine → GUI | `Templates` | `templates[]{id, name, sections[]}`, sent with `Catalog` and `Genres` |
| Engine → GUI | `RollDone` | `id, template, roll_number, xml, section_edit?` (an `Edit`), `draws, metrics` |
| Engine → GUI | `RollFailed` | `id, error, freeze_code` |

A whole roll doesn't open itself: the GUI sends `OpenSound{xml}` (§11.9).

### 10.6 Messages: Pieces

`SoundPick` gains `xml` and `editor` beside `path`, as a `oneof` (§9). `RenderDone.recipe` returns an XML pick with its XML.

## 11. The GUI

### 11.1 The reference design

The Editor screen follows the prototype on branch `prototype/editor` at 06117e0, under `prototype/editor/`. Read its `README.md` and look at `test/goldens/*.png`. **The layout is C (`c-module-list-*.png`) with B's knobs and drawn shapes in the detail pane, and A's pad grid as a second view** (#147). The prototype's code is throwaway: take its tokens, sizes and layout, and write the app's own code. v1's rules hold: dark mode, 44 dp controls in 48 dp hit areas, nothing needs a hover, a right click, a drag or a keyboard.

### 11.2 The Editor screen

- **Top bar:** **Piece | Setup | Editor**.
- **Preset bar:** the sound's file (or "Unsaved"), its name, Edited or Saved, and the buttons Starting sound, Save, Save as, Send to Deluge and Try in a Piece. Undo and Redo sit beside them (⌘Z and ⇧⌘Z are extras).
- **Play strip:** the editor channel (Auto, or a channel with no Binding), the last note and velocity, a voice meter, and the audition keyboard. Black keys are 48 dp wide, with octave buttons (v1's known gap, fixed here).
- **With no sound open,** the screen offers Open (the picker) and Starting sound.
- **Open** uses v1's picker. A Setup pad gains **Edit**, which opens its preset as a copy.
- **Opening another sound or closing it** with unsaved edits asks "Discard unsaved changes to <name>?". A roll doesn't ask: the roll history keeps the sound from before it (§11.9).

### 11.3 Modules and the detail pane

- **The module list** (left) groups the sound as the prototype's C does: Sources, Filters, Modulation, Play, FX, Output. Each module has a one-line summary. The modules and their settings come from the catalogue.
- **The detail pane** edits the selected module, one row per setting: name, control, cable button. Values show as on the Deluge.
- **Controls:** B's knob arcs for continuous settings (tap to select; the bar with − and + sets it, a tap on the bar sets that point; dragging works but isn't needed), chips for choices.
- **Drawn shapes:** an envelope module draws its envelope, an LFO module its wave shape and rate. The filter draws its response if that's cheap; otherwise it shows only values, and the ticket says so.
- Under 900 dp wide the detail pane goes below the list, as in the prototype's 800×1280 golden.

### 11.4 Settings the sound doesn't use

- Settings the Engine reports hidden leave their module, and the module ends with what it hides and why (the reason from `SoundChanged.hidden`). A module with nothing to show leaves the list with a one-line reason.
- **Show hidden** brings them back greyed and read-only.
- **Not in the preset:** the Song's reverb (all but reverb amount), the clip's bend ranges and play direction are left out of the editor (#147). The stretch goal (§15) brings the first two back, marked not saved.

### 11.5 Patch cables, both ways

- **From a setting:** its row's cable button lists the sources that may patch to it. A pick makes the cable, and the row then sets its amount (−50.00 to +50.00) and polarity, as on the Deluge.
- **New cable** in the **Patch cables** module: a source, then a destination from every setting that can take it.
- The Patch cables module lists every cable, cables on a cable's amount included. Each row sets amount and polarity, and deletes. An envelope or LFO module lists what it patches to.
- The GUI offers only what `Sound::maySourcePatchToParam` allows, from the catalogue's rules. The Engine refuses the rest anyway (§5.4).

### 11.6 The pad grid view

- A second view over the same detail pane: **Modules | Pads** in the module list's header.
- The 16 × 8 shortcut grid at its firmware places, with the second layer on a second tap and the two mod-source columns, from the catalogue's `pad` data. Pads the sound doesn't use are greyed, and a tap says why. Making a cable: select a setting, then tap a source, as on the Deluge.
- Settings with no pad are in the module view, so the pad view has no Full menu.
- It exists so the user learns on the app how to set the same thing on the Deluge. It comes after the core screens (§18.1).

### 11.7 Undo

- Each `SoundChanged` with changes is one undo step. A drag is one step: the GUI groups the replies from drag start to drag end and keeps the first `old` of each setting.
- **Undo** sends the step's old values as one non-drag `Edit`, so it ramps. **Redo** sends the new values. The Engine's reply to an undo isn't a new step.
- 200 steps. Opening a sound clears the stack. A restart doesn't: the recovery copy has the same values.

### 11.8 Saving and the recovery copy

- Save, Save as and the own-files list: §6.2. Save as defaults to the sound's name in `SYNTHS/` (or the folder of its file, if that file is the user's own), with " 2", " 3" … added if the name is taken.
- After saving a sound that came from a Binding: "Use in Setup channel N?".
- **The recovery copy** (#146: "if it's simple to build"; it is). The GUI writes each `SoundXml` to `~/Library/Application Support/deluge-engine/editor/recovery.xml`, with the name, source path, saved state, template and Roll number in `state.json`. Unsaved work survives quitting the app and switching screens, with no "save changes?" prompt. At launch, once the card is ready, the GUI opens it. Closing the sound deletes it.
- If a ticket finds the recovery copy across quits isn't simple, it may keep only the restart case (which ADR 0001 needs) and say so.

### 11.9 Starting sounds

- **Starting sound** opens the template list (from `Templates`), a **Roll section** submenu (Oscillators, Filter, Envelopes, Modulation, FX), the roll history, and a Roll number field ("Roll number…") while Roll numbers exist (§8.6).
- **A roll** shows "Rolling…", then opens the result with `OpenSound{xml}` (unsaved, named "<Template> <Roll number>"), and auditions it: C3 for 1 s on the editor.
- **The roll history** keeps the last 10 rolls (template, Roll number, XML) for this session, plus the sound from before the first roll as "Before rolling". A tap opens one. It isn't kept across quits.
- A section roll sends `RollDone.section_edit` as an `Edit` (§8.5). It's one undo step, not a history entry.

### 11.10 Try in a Piece

- **Try in a Piece** lists the current Piece's Synth Parts, with the genre's name (§9). It is disabled, with the reason, when there is no Piece.
- A pick renders a new B: the current Piece with the Part's pick set to `editor`, against the current A. With no A yet, A renders first with the working picks. The user stays in the editor, which shows "Rendering…" and then **Open in Piece**, a link to Compare.
- The Part's working pick becomes the XML pick from `RenderDone` ("<name> (editor, unsaved)" in the Compare table).
- **Try again** renders a new B with the sound as it is now. Later edits reach the Piece only then.

### 11.11 Send to Deluge

- Shown only when a Deluge port exists (§7.1). Enabled when the sound has a file. With unsaved edits it sends the saved file and says so.
- A clash asks **Replace** or **Keep both**.
- A short progress indicator, then "Sent", with "A preset the Deluge already has loaded keeps its old version until you load it again." Errors show in the status line.
- The app's settings gain the Deluge port (Auto, or a named port).

### 11.12 Structure and tests

- New modules: `editor` (the screen, module list, detail pane, pad grid), `catalogue` (generated). The Editor sound's GUI state lives in one `ChangeNotifier` model in `model`, as in v1.
- `FakeBackend` gains the editor: it applies edits to an in-memory sound with the catalogue's rules (hidden settings, a synth mode change resetting a few values), rolls from a fixed list, and fakes saves and sends. The fake data may use factory preset names, never factory audio.
- **Goldens** of the Editor at v1's four sizes, subtractive and FM, with a cable being made and with Show hidden, compared by the reviewer with the prototype's `c-module-list-*.png`. The pad grid view at 1440×900 and 1100×720, compared with `a-pad-grid-*.png`.
- **The editor's end-to-end test** (`integration_test`, `gui-e2e`): open a `pack/` preset, edit a param, a choice and a cable, undo, Save as, close, open the saved file, and find the edits; roll a Starting sound; restart the Engine and find the recovery copy open.

## 12. Parity for saved files

- **A saved file reloads the same,** held to a byte-identical re-save: load, save, load the saved file, save again, compare bytes. CI does it for every `pack/` synth and a scripted edit session's result (E46), and for every template's rolls at Roll numbers 1 to 3 (E49, E50). Locally it runs on the factory card's synths (names and counts only in any report).
- **The edited sound against its saved file:** render the live-edited Editor sound and the saved file reloaded under the §9.1 script, and compare with the §9.1 metrics within their self-variation. **Never sample by sample:** onsets move by up to 10 samples between loads (edit-findings, Traps). This is Engine against Engine.
- **Against the Reference:** a saved file is a preset, so the v1 §9.1 preset tiers run on it unchanged in delugemu. E46 adds a saved, edited `pack/` synth to the smoke tier with a stored Reference, and E50 adds one roll per template (CC0, ours). Locally, the full tier also runs on saved files when the user asks.
- One known loss is the reader's, not the writer's: a mod knob on a range cable reloads at its default (edit-findings §4). It changes the knob, not the sound.
- v1 §9.5 holds: never claim "not audibly different", never loosen a tolerance.

## 13. Kits and samples (last)

This work comes last, after the Synth editor, Starting sounds and sending. **It waits for H1,** a `ready-for-human` prototype session for the Kits-and-samples screens on branch `prototype/editor` (#157). H1 decides the screens and whether the slicer is in. The Engine rules below are decided (#154). The message and setting names here are the default: H1 may change them, and the ticket that builds them records what it used.

### 13.1 Kits

- **A Kit opens as the Editor sound.** A drum list sits beside the editor. Each drum is a full Sound, edited with the same modules. A **Kit FX** module edits the kit-level effects (unpatched `GlobalEffectable` params).
- **Names** follow §5.3: a drum's setting is `soundSources.<i>.<name>`, the i-th `<sound>` under `<soundSources>`, and Kit FX settings are the Kit file's own names. A drum's name is the setting `soundSources.<i>.name`.
- `EditKit{add_drum{after, xml?} | remove_drum{index} | move_drum{from, to}}` changes the drum list. Its reply `KitChanged` gives the new list and, for a removed drum, its XML, so undo can put it back.
- MIDI on the editor channel plays the Kit as v1 §5 does: note 36 the first drum, 37 the second.
- Saved Kits go under `KITS/`.

### 13.2 Samples

- **The sample browser** lists the card folder's `SAMPLES` (`ListFolder{path}` → `FolderListing{path, folders[], files[]{name, size}}`, from the Backend, v1 §7.3) and auditions a file with v1's `Audition`.
- **Assigning** a sample is an edit: `osc1.fileName` (or a drum's) set to the card path. The Engine loads it.
- **Sample settings** are settings from the catalogue: start, end, reverse, repeat mode, pitch and speed. They show on a waveform: `GetWaveform{path}` → `Waveform{path, frames, sample_rate, peaks}` (about 2000 min/max pairs, as `RenderDone`).

### 13.3 Bringing a WAV in

"Add sample…" picks a WAV elsewhere on the computer. `ImportSample{host_path}` copies it into the card folder under `SAMPLES/IMPORTED/` (with " 2" … on a taken name: never overwrite), copies it into the live Engine's overlay (§6.3), and answers `SampleImported{card_path, ok, error}`. The GUI then assigns it.

### 13.4 Wavetables and DX7

- A wavetable oscillator takes a file from the card (`osc1.fileName`) and the wave index setting.
- A DX7 oscillator loads a patch from a `.syx` bank: `ListDx7Bank{path}` → the 32 voice names, `LoadDx7Patch{osc, path, index}` sets the oscillator's `dx7patch`. Then the editor edits what the Deluge's DX7 menu edits, named `osc<n>.dx7patch.<byte>` with the catalogue's DX7 names (E54 completes the catalogue's DX7 subtree, which #145 only summarised).
- Use the firmware's own `.syx` reader. If it's tied to the UI, cut a seam (§4.4); never copy it.

### 13.5 Sending with samples

- `SendToDeluge` on a sound that names samples sends **only the samples the Deluge lacks,** judged by path and size (a `dir` of each folder), then the preset last, so a preset never lands without its samples.
- **A sample at the same path with another size** is a different file. The send stops before writing anything and names those samples. It never replaces a sample other presets may use.
- Progress counts bytes over everything sent. **Cancel** (§7.2) stops between requests. Uploads run at about 37 KB/s: a 5 MB sample takes over 2 minutes.

### 13.6 The slicer (if H1 keeps it)

- The firmware's slicer cuts one WAV into the drums of a single-drum Kit: region mode makes 2 to 256 equal slices, manual mode up to 64 points with a transpose each. A sliced Kit is an ordinary Kit file, so Kit Parity and sending cover it unchanged (#156).
- **The route is seam S8** (F9): `doSlice`'s UI-free part as a public function. Host code that repeats `doSlice` is forbidden (`AGENTS.md`, v1 §2), so it isn't a fallback. S8 likely changes the Release build, so the user merges it, and E58 waits for the pin to take it.
- `SliceSample{path, count | points[]{start, transpose}}` runs on the Editor Kit, under the firmware's rule (a Kit with one drum). The GUI's slice view shows the markers on the waveform, the count, the points' transposes, and auditions each slice through its drum.
- If H1 rules the slicer out, F9, E58 and G35 close as `wontfix`.

### 13.7 Starting sounds for Kits, wavetables and DX7

- **Kit templates** pick each drum's sample at random from the card's `SAMPLES` folders by name (folder names containing KICK, SNARE, HAT, CLAP, TOM, PERC, CYMBAL, RIDE or CRASH, any case), then randomise the drum's settings. A drum whose word finds no folder is left out. If none is found, the roll fails with "no drum samples under SAMPLES/".
- **Wavetable templates** pick from the card's wavetables: WAV files under a folder whose name contains WAVETABLE. CI generates a CC0 wavetable fixture if `pack/` has none.
- **DX7 templates** randomise a small, safe set: algorithm, operator ratios, output levels and envelope rates within ranges, feedback under a cap. The base patch is written by hand (CC0).
- CI uses only `pack/` samples and generated fixtures.

### 13.8 Kit Parity

Saved Kits go through the v1 Kit tier (v1 §9.1) and the byte-identical re-save (§12).

## 14. Agent access (last)

The use: the user asks an agent to design sounds, then auditions them in the app (#155). The interface is `deluge-engine` CLI commands plus an agent skill in this repo. No MCP server, no chat panel.

### 14.1 The verbs

Each is a standalone Engine process that boots on the card image, like a render worker. Each prints JSON with `--json`.

| Command | Does |
|---|---|
| `deluge-engine templates --card FOLDER` | list the templates, their sections and ranges |
| `deluge-engine roll --card FOLDER --template ID [--roll N] [--section S --from CARDPATH] --name NAME` | roll a Starting sound into `SYNTHS/AGENT/NAME.XML` |
| `deluge-engine get --card FOLDER --preset CARDPATH [NAME …]` | every setting (or the named ones) and every cable, with raw and display values |
| `deluge-engine set --card FOLDER --preset CARDPATH --name NAME [SETTING=VALUE …] [--cable SOURCE:DEST=AMOUNT[:unipolar] …]` | apply the edits through the editor's code (§5.4) and save the result as `SYNTHS/AGENT/NAME.XML` |
| `deluge-engine save-as --card FOLDER --preset CARDPATH --name NAME` | save a copy, written by the firmware's writer, as `SYNTHS/AGENT/NAME.XML` |
| `deluge-engine render --card FOLDER --preset CARDPATH --metrics [--out WAV]` | render the §9.1 note script and print level, spectrum (third octaves) and envelope metrics. A WAV only with `--out` |

- `set` takes display values by default (as the Deluge shows them), and raw ones as `raw:N`.
- Kits use `KITS/AGENT/` once §13 has landed.

### 14.2 Where they write

- **Only new files** under `SYNTHS/AGENT/` and `KITS/AGENT/` in the card folder. A name that exists is an error: never overwrite.
- Never anything else in the card folder, never the card image, never audio to a device (`--audio null` is forced). `render --out` writes only where it is told; the skill tells agents to use a temporary folder.
- The app's picker shows these files through the Catalog refresh (§6.3), so the user auditions them like any preset.

### 14.3 The skill

`skills/deluge-sound-design/SKILL.md` (and whatever link the agent harnesses need to find it) teaches an agent the verbs, with the catalogue (`catalogue/sound-menu.json`) and the templates as its reference: how to read a setting's range and display, how to make a cable, how to judge a render by its metrics (an agent can't listen), and the rules in §14.2. Write it with the `mattpocock-skills:writing-for-agents` skill.

### 14.4 Tests

A CI script drives every verb on `pack/` content with timeouts: list, roll, get, set with a param, a choice and a cable, save-as, render with metrics, and a second `set` to an existing name that must fail.

## 15. The stretch goal: trying with song effects and bend range

Nothing depends on it. It lets the user try the sound with the settings the preset doesn't save (#147):

- The Song's reverb settings (all but reverb amount, which the preset has) and the clip's two bend ranges, as settings named `song.reverb.<name>` and `clip.<name>`, through the same `Edit`.
- They are never written to the file, nor to the recovery copy, nor to undo.
- The reverb is the Song's, so it changes for the Setup's Bindings too. It goes back to the FX song's (or the blank song's) at the next FX song change or Engine restart. Bend ranges go when the sound closes.
- The GUI shows them in a **Not saved** module group, collapsed, marked "For trying only: not saved". Capability `try_unsaved`.

## 16. Out of scope for v2

- Live editing on a real Deluge, and the app as a Deluge's screen (#142).
- Starting sounds from a text description in the app, and a chat panel.
- An MCP server for the Starting-sound maker. It would be a thin wrapper over §14's CLI later.
- User-made Starting-sound templates.
- Single Song FX params set from the host: Song FX stay as v1 sets them, by an FX song (except the stretch goal's reverb, §15).
- Steering a live Piece (#121), and Play live from the editor.
- Drums and FX lanes in Try in a Piece before §13.
- A whole-file read-back after sending (§7.2).
- Retriggering held notes after a voice-killing change (§5.4).
- v1's other non-goals (v1 §1) stand: plugins, other platforms' Engines, signing, audio input.

## 17. Tests, CI and checks

v1 §11 holds. Every test has a timeout, and `tools/check.py` runs them all. v2 adds:

| Step | Adds |
|---|---|
| `guards` | `tools/sound_catalogue.py --check` (§4.1); the template tables against the catalogue (§8.2); the generated Dart and C++ tables current |
| `asan`, `release` | the editor (edits on a playing `pack/` preset: no stuck voice, voices 0 at the end, the reported changes and hidden list, ramps, a voice-killing change); the catalogue's "shown when" against `isRelevant()` per synth mode and oscillator type; saving (byte-identical re-save, the card-folder write, `exists`, late files, the Catalog refresh); Try in a Piece (an XML pick renders the same bytes twice); sending (the fake Deluge, §7.3); rolls (each template at Roll numbers 1 to 5 passes the rules, and the same Roll number gives the same bytes twice); the agent verbs (§14.4); Kits and samples as they land |
| `gui` | the Editor's widget and golden tests |
| `gui-e2e` | the editor flow (§11.12) |
| `asan`, `release`: the smoke tier | the saved files' stored References (§12) |

- **Local only:** delugemu Parity of saved files, the factory-card re-save, and sending to a real Deluge (H3).
- CI never opens a CoreMIDI port to hardware. The CoreMIDI link is tested by H3 and by unit tests of its framing.

## 18. Order of work and tickets

### 18.1 Order

When several tickets are free, take the one earliest in this list. The dependencies in the table are the only hard limits.

1. **Foundations:** E40, E41.
2. **The Synth editor:** E42, E43, E44, E45 in the Engine; G20, G21, G22, G23, G24 in the GUI.
3. **Saved files hold:** E46.
4. **Try in a Piece:** E47, G26.
5. **Sending to a Deluge:** E48, G27. Then H3 is the user's.
6. **Starting sounds:** E49, E50, G25. Then G29, the end-to-end test of the whole editor flow. Then H2 is the user's.
7. **The pad grid view:** G28.
8. **The stretch goal:** E51, G30.
9. **Kits and samples,** once H1 is done: E52, G31, E53, G32, E54, G33, E55, G34, E56, E57. Then the slicer if H1 keeps it: F9, E58, G35.
10. **Agent access:** E59, E60. After everything else.

The GUI is a second track. It builds against `FakeBackend` from the day the v2 schema lands (E41), so it never waits for the Engine. Run one Engine ticket and one GUI ticket at a time when both are free.

H tickets are the user's (§19). They are labelled `ready-for-human` from the start, and the orchestrator never works them. H1 can be done whenever the user likes; the Kits work waits for it.

### 18.2 Tickets

F tickets are PRs to gismya/deluge-generative. E and G tickets are PRs to this repo. H tickets are human-in-the-loop sessions with the user (`ready-for-human`). All are sub-issues of the v2 epic, with blocking links that match the last column. Each E, F and G ticket is sized for one agent session. The IDs continue v1's (F1 to F8, E1 to E38, G1 to G15), so the run's handoff files don't collide. They are names, not an order: §18.1 gives the order. The Issue column is filled when the tickets are cut.

| ID | Issue | Ticket | Spec | Blocked by |
|---|---|---|---|---|
| E40 | | The settings catalogue: the generator in `tools/`, its known gaps fixed, pad positions, generated Dart and C++ tables, `--check` in `guards` | §4 | |
| E41 | | Protocol v2: every message in §10, `protocol_version` 2, capabilities, the Python client, `ErrorReply` for what isn't built yet | §10 | |
| E42 | | The Editor sound in the Engine: open through XML, beside the Setup on the editor channel, params and cables through `AutoParam`, ramps, change reports (Engine API and test-script `edit` lines) | §5.1-§5.4, §5.6 | E40 |
| E43 | | Settings that aren't params: the menu route for every field, fast release before voice-killing settings, hidden settings from `isRelevant()`, the catalogue's "shown when" checked | §4.3, §5.4, §5.5 | E42 |
| E44 | | The editor in `serve`: `OpenSound`, `CloseSound`, `Edit`, the editor channel in `SetSetup`, Audition's channel, the recovery copy, `PlayPiece` and restarts | §5.2, §5.7, §5.8, §10.3 | E41, E43 |
| E45 | | Saving: `SaveSound`, the writer and the card-folder write, `exists`, the image refresh and Catalog, late files | §6 | E44 |
| E46 | | Parity for saved files: byte-identical re-saves, the edited sound against its saved file, a saved edited synth in the smoke tier | §12 | E45 |
| E47 | | Try in a Piece: XML and `editor` Sound picks, the worker's overlay, `RenderDone` with the XML | §9, §10.6 | E45 |
| E48 | | Send to a Deluge: the CoreMIDI output, the smSysex sender, `SendToDeluge`, the port, `deluge-engine send`, the fake Deluge in CI | §7, §10.4 | E41 |
| E49 | | Starting sounds: the template format proved on Pad and Bell, `deluge-engine roll`, the playability rules, the Roll number, `Roll` and `Templates` | §8.1-§8.4, §8.6, §10.5 | E43, E45 |
| E50 | | The other seven templates (Bass, Lead, Pluck, Keys, Texture/Drone, FX/Noise, Blank), section rolls, saved rolls in the smoke tier | §8.1, §8.2, §8.5, §12 | E46, E49 |
| E51 | | Stretch: trying with the Song's reverb and the bend ranges (Engine) | §15 | E44 |
| E52 | | Kits: a Kit as the Editor sound, drum names and the drum list, per-drum settings, Kit FX, saving Kits | §13.1 | H1, E45 |
| E53 | | Samples: `ListFolder`, assigning a sample, sample settings, `GetWaveform`, `ImportSample` | §13.2, §13.3 | E52 |
| E54 | | Wavetable and DX7 oscillators: file and wave index, `.syx` banks, the DX7 settings in the catalogue | §13.4 | E53 |
| E55 | | Sending with samples: only the missing ones, the size clash, Cancel | §13.5 | E48, E53 |
| E56 | | Kit, wavetable and DX7 templates | §13.7 | E50, E54 |
| E57 | | Kit Parity for saved Kits | §13.8 | E46, E52 |
| F9 | | S8: `Slicer::sliceIntoKit`, UI-free (likely changes Release: the user merges it) | §4.4, §13.6 | H1 |
| E58 | | The slicer: `SliceSample` on the Editor Kit | §13.6 | F9, E53 |
| E59 | | Agent access: the CLI verbs and their CI script | §14.1, §14.2, §14.4 | E45, E50 |
| E60 | | Agent access: the skill | §14.3 | E59 |
| G20 | | GUI: the Editor screen, preset bar, play strip, module list and detail rows from the catalogue, hidden settings and Show hidden, the fake editor | §11.1-§11.4, §11.12 | E40, E41 |
| G21 | | GUI: knobs and drawn shapes in the detail pane | §11.3 | G20 |
| G22 | | GUI: patch cables both ways and the Patch cables module | §11.5 | G20 |
| G23 | | GUI: undo, redo and the recovery copy | §11.7, §11.8 | G20 |
| G24 | | GUI: Save, Save as, the own-files list, Edit on a Setup pad, pointing the Binding at the saved file | §6.2, §11.2, §11.8 | G20 |
| G25 | | GUI: Starting sounds: templates, rolls, Roll number, section rolls, the roll history | §11.9 | G20 |
| G26 | | GUI: Try in a Piece | §11.10 | G20 |
| G27 | | GUI: Send to Deluge and the Deluge port setting | §11.11 | G20 |
| G28 | | GUI: the pad grid view | §11.6 | G21 |
| G29 | | End-to-end test of the editor flow | §11.12, §17 | G23, G24, G25, E45, E49 |
| G30 | | Stretch: the Not saved module (GUI) | §15 | G20 |
| G31 | | GUI: Kits: the drum list and the Kit FX module | §13.1 | H1, G20, E52 |
| G32 | | GUI: the sample browser, sample settings on a waveform, Add sample | §13.2, §13.3 | G31, E53 |
| G33 | | GUI: the wavetable picker and DX7 bank loading | §13.4 | G32, E54 |
| G34 | | GUI: sending with samples, progress and Cancel | §13.5 | G27, G32, E55 |
| G35 | | GUI: the slice view | §13.6 | G32, E58 |
| H1 | | HITL: the Kits-and-samples screens session (prototype on `prototype/editor`), which also decides the slicer | §13 | |
| H2 | | HITL: try the Starting sounds with the user, and revise the templates' ranges and the playability rules | §8.4 | G25, E50 |
| H3 | | HITL: the hardware check: send a preset to a real Deluge and load it there | §7.3 | G27, E48 |

41 tickets: 21 E, 16 G, 1 F, 3 H. G29 waits for E49 so its roll step runs against the real Engine. If E49 is parked, the orchestrator removes that blocking link and G29 leaves the roll step out.

## 19. Running unattended

v1 §14 holds: the run never stops as a whole, no design question should need the user, the parking rules, and the Never list. The orchestrator follows [docs/agents/orchestration.md](agents/orchestration.md). v2 adds:

- **H tickets** are the user's. The orchestrator labels them `ready-for-human`, never gives them to an implementer, and lists them in the state file's top section. A ticket blocked by an H ticket waits; that isn't parking.
- **Docs-only PRs** merge after their review pass without waiting for CI (§2).
- **The playability rules are drafts.** Narrow a template's ranges instead of changing a rule; note it for H2 (§8.4).
- **A new message** follows v1 §7.6: add it, raise `protocol_version`, write it into §10 in the same PR, name it in the handoff.
- **Park a ticket** also when the slicer's seam (F9) shows a `sizediff` change: it waits for the user with `ready-for-human`, and E58 and G35 wait behind it.

**Highest risks,** in the order the tickets meet them:
1. **Menu items driven without the UI.** `soundEditor` state left over from one item can leak into the next. Set each item up fresh, test every item in every synth mode under the sanitizers (E43).
2. **The current clip.** The Editor clip must stay current while Setups change and Auditions play. A Setup change that moves the current clip breaks the menu route silently. Test it.
3. **A stale catalogue.** A pin move that changes a menu class. `--check` is the defence: never regenerate without re-reading the classes it names.
4. **Writing to the card folder.** The only place v2 can lose the user's work. Temp file and rename, the `exists` check, the own-files list, and tests that try to overwrite a file that isn't the user's.
5. **Freezes from an edit or a recovery copy.** The watchdog and the restart policy handle the Engine. The recovery copy must not loop (§5.7).
6. **Sending without hardware.** CI has only the fake Deluge. H3 is the check that counts.

**When the user is back** they read the state file's top section, as in v1, plus the H tickets waiting for them and any template ranges narrowed for H2.
