# The sound editor (v2, Engine side)

Part of the [implementation notes](../implementation-notes.md): the settings catalogue (`tools/sound_catalogue.py`,
`catalogue/`, spec-v2 §4), the Editor sound (`engine/edit/editor.cpp`, spec-v2 §5) and the menu route
(`engine/edit/menu_route.cpp`, spec-v2 §5.4, §5.5). The Editor screen is in [gui.md](gui.md); the spike's findings in
[edit-findings.md](../edit-findings.md).

## Params and the firmware's model

- **`volume` names two params.** A sound file's `<volume>` is `GLOBAL_VOLUME_POST_FX`; the name `volume` resolves to
  `LOCAL_VOLUME`, the cable destination. Address params by ID. (spike #143)
- **A patch cable set to 0 deletes itself and the `AutoParam` the model stack points at,** inside
  `setCurrentValueInResponseToUserInput`: don't touch the stack afterwards. A cable ramp must never step through 0
  (a symmetric ramp lands on it at step 16 of 32), so a step that computes 0 takes ±1 with the target's sign. (spike
  #143, E42)
- **Write a preset with `Output::writeToFile(clip, song)` through `Instrument*`,** as `performSave` does, not
  `Sound::writeToFile`; arp settings come from `clip->arpSettings`. (spike #143)
- **`AutoParam::setLiveRamp` doesn't move a value with the transport stopped:** step from the host. (spike #143)
- **Moving `lpfFrequency` off fully open, or patching a cable to it, starts the low-pass cold mid-note** (`sound.cpp`
  skips it at ≥ `0x7FFFFFD2`): a step in the signal whatever the size of the move. (spike #143)
- **The firmware smooths a volume step over about 15 ms,** so a test that measures an edit's level reads 15 to 25 ms
  after it. (E42)

## The Editor sound (`engine/edit/editor.cpp`)

- **The editor channel is reserved whether or not a sound is open,** so with an empty Setup Audition moves from 16 to
  15 before anything opens. (E42)
- **Opening the editor enters Setup mode:** MIDI follow goes off and the blank song's clip is freed, so in `render
  --script` an `edit open` drops a preset a `load synth` loaded. (E42)
- **After `closeSound` the released clip stays current until it is freed** (`freeLinked` clears the current clip only
  when it frees that clip). (E42)
- **Hex in an `edit` line is the file's 32-bit form:** `0x80000000` is `INT32_MIN`. (E42)
- **`SoundState` and `EditResult` are values: don't keep pointers into a temporary** (`cableOf(engine.soundState()
  .cables, …)` held past the statement dangles). (E42)
- **Pick ramp targets in tests away from the ramp's own steps.** A second edit to the value the first ramp has reached
  is no change, so no ramp starts, which reads like a ramp that ended early. (E42)

- **With the reverb's ducking at Auto, the AudioEngine's reverb sidechain attack, release and sync follow the sound
  sending the most reverb** (`AudioEngine::updateReverbParams` copies them at each reverb update), so loading a preset
  moves them, and the next render undoes a push of the Song's. Compare Song FX summaries without those three while the
  volume is Auto. (E51)
- **`test_editor --engine` leaves GEN Sine Sub silent in its overlay:** testSaveAndLateFiles saves it with the volume
  at its minimum, so a later test in that process that needs sound opens another one. (E51)

- **`SoundEditor::setup` on a Kit edits `kit->selectedDrum`, or the Kit itself when `setupKitGlobalFXMenu` is set**,
  and the Kit items' `isRelevant()`s read the same two (`editingKitRow()`, `editingKitAffectEntire()`): the menu route
  sets both around every item (`KitSelection`) and puts them back. (E52)
- **Kit FX has no patch cable set** (the clip's ParamManager holds the Kit's unpatched GlobalEffectable params, whose
  IDs aren't a Sound's): `getPatchCableSet()` is null there, so never read cables for Kit FX. (E52)
- **A drum with no `<patchCables>` reads with none**, unlike a Synth, which gets the default aftertouch and y cables.
  (E52)
- **A drum's arp settings are its own** (`Drum::arpSettings`); a Synth's, and Kit FX's, are the clip's. (E52)
- **A Kit file's `<selectedDrumIndex>` comes after `</soundSources>`**, and `Kit::getDrumFromIndex` reads an index past
  the end as the first drum: a drum-list rewrite must move the index with its drum, or undo isn't byte-exact.
  (E52)

- **`Source::setOscType` re-points `soundEditor.currentMultiRange` from `currentMultiRangeIndex`**, which only the
  range menu sets, after its ranges' storage may have moved: code that changes the type in a session points
  `currentMultiRange` at the range itself afterwards. (E53)
- **A new sample drum has no sample range, and a loaded one has one:** the writer writes neither a file nor a `zone`
  for none, so taking a sample out must delete the range (`Sound::deleteMultiRange`) for an undo to give the bytes
  back. (E53)
- **An undo of a sample's assignment sets the type back first (§5.4's first pass), which hides the sample Settings
  it must also restore:** the editor applies an oscillator's shown Settings before a first pass that takes it out of
  Sample. A test that undoes an edit must compare every value, not only the file. (E53)
- **A sample load resets Settings the edit didn't change** (repeat mode, pitch, markers, a drum's name and sidechain
  send), and the undo of a replacement, of an emptied file, or of a type or mode that took the sample away loads the
  old file, which resets them again: a reply listing only what changed can't undo it. Any change of a `fileName`
  reading carries them unchanged, and the GUI's `UndoStep` keeps a change whose old and new values match instead of
  dropping it. (E53)
- **A DX7 oscillator's patch outlives its type:** `Source::setOscType` never frees `dxPatch`, and `ensureDxPatch`
  makes the init voice only when there is none, so the DX7 Settings read the patch, or the init voice without one,
  whatever the type; reading 0 for a non-DX7 oscillator would make every type change list 150 changes its undo
  can't set (they hide). (E54)
- **`DX7Cartridge::unpackProgram` misreads two fields of a bank voice:** its first loop stops before byte 10 (an
  operator's right depth keeps the old patch's value), and it unpacks byte 116 as 1+4+2 bits where the DX7 packs
  1+3+3 (an odd pitch-mod sensitivity lands in the LFO wave, up to 15). The Engine follows the firmware: a test
  mustn't expect a bank voice's right depth, LFO wave or sensitivity, and the route takes an LFO wave up to 15 so an
  undo of a load puts one back. (E54)
- **A voice from a bank that fails its checksum can hold values over DxParam's limits** (the Deluge loads it anyway):
  the DX7 Settings read them as they are, but a later edit of one goes through DxParam and clamps it, so an undo of
  that edit sets the clamped value, not the bank's. (E54)
- **The firmware can't read back a multi-wavetable as it writes one:** reading `type="wavetable"` runs
  `Source::setOscType`, which makes a first range (top note 32767), and the writer gives the last
  `wavetableRange` no `rangeTopNote`, so it duplicates that range and the load fails with FILE_CORRUPTED. A test's
  multi-wavetable names every top note and gets one range more. (E54)
- **Each open of a preset that stores no arpeggiator note pattern draws a new one** (`notePattern`): a test that
  compares written bytes compares writes of the same open. (E54)

## Starting sounds (`engine/roll/`, `templates/`)

- **A preset with no `<patchCables>` element reads with the firmware's default cables** (aftertouch → volume, y →
  lpfFrequency): a template's base file lists its own cables, or every roll carries those two. (E49)
- **A roll's bytes repeat only from a fresh process:** the templates have no arp `notePattern`, so each load draws a
  new random one (and the save keeps it), and a second roll in the same Engine differs there. `deluge-engine roll` and
  serve's roll worker each roll in a process of their own, and the same-bytes test compares two processes. (E49)
- **Tune a template on its level spread, not its mean:** the RMS rule is ±3 dB, so a range that moves the level a lot
  (Pad's filter cutoff below display 22, a square oscillator) fails most draws whatever `rms_db` says. The `roll: draw
  N` lines on stderr give each draw's values and metrics; narrow what moves the level, then set `rms_db` to the mean.
  (E49)
- **Measure a template with `roll --test-fail-rule peak`:** every draw then fails, so each Roll number gives all 20 draws
  of its stream and a dozen rolls give 240 draws to fit the level against the drawn values; unforced rolls stop at the
  first pass and hide the spread. A least-squares fit of the RMS on the values still leaves about 2 dB of noise (LFO
  phase, random sources), so aim the narrowing at a spread near 2 dB. (E50)
- **A Kit's level is the card's, not the template's:** its RMS follows the picked samples, which no range moves, so
  `kit`'s `rms_db` (-29.5) sits between the CC0 card's draws (about -32) and a real card's (the factory card's, about
  -25.5, measured locally); a card whose drums sit far outside that fails 'rms' on every draw. H2 decides the Kit's
  rule. (E56)
- **The writer leaves a sample oscillator's `transpose` and `cents` out when they are 0** (`Sound::writeSourceToFile`),
  so a test reading a rolled Kit's drawn values takes a missing one as 0. (E56)

## The menu route (`engine/edit/menu_route.cpp`)

- **`SoundEditor::setup` edits the song, not the clip, under the session view,** and Setup mode puts the session view
  at the root, so every Sound item would crash on a null `currentSound`. `ClipRootUi` swaps the instrument clip view in
  with `swapOutRootUILowLevel` around each item; nothing inside may yield. (E43)
- **`Toggle::selectEncoderAction(0)` writes Off;** turn a toggle with `(+1)` or `(-1)`. Others take `setValue(v)` then
  `selectEncoderAction(0)`, but `Decimal`'s clamps only the top, so the codecs clamp transposes and phases first. (E43)
- **`StutterDirection` hides `setValue` and `getValue`:** set every item through its `Value<int32_t>&` or
  `Value<bool>&` base. (E43)
- **Several `isRelevant()`s read `soundEditor`, not their argument,** so `menuRelevance()` sets the editor up on an
  always-shown item (Volume) before asking any. (E43)
- **A Selection's index isn't always the enum's value** (osc 2 has no DX7, the LPF lists Off after SVF notch,
  Interpolation's Linear is index 0 but stored 1). Map stored values to the item's index and refuse a value it doesn't
  offer now, rather than letting `Enumeration::selectEncoderAction` clamp it to another option. (E43)
- **The DX7 items are reached only through the oscillator type's `selectButtonPress()`** (they have no
  `isRelevant()`); the catalogue records it as `entered_through`. (E43)
- **The firmware kills voices on more than the `cuts_voices` set** (sample reverse, repeat to or from Stretch, arp mode
  on Kit drums). The route runs those items' own `writeCurrentValue`, so the kill happens without the Engine's fast
  release first. (E40)
- **Firmware bugs the route works around** (listed in the fork's `docs/upstream-candidates.md`): (E43)
  - **#217:** `getNoteLengthNameFromMagnitude` shifts by a negative amount for syncs longer than a bar (UB): those
    labels are left empty.
  - **#218:** the reader forces `useSongStutter` on at every load, and only choosing a stutter direction clears it; an
    edit to the direction the sound already holds runs no item, so choose another direction first.

## The settings catalogue (`tools/sound_catalogue.py`)

- **Regenerate, never edit** `catalogue/sound-menu.json`, `catalogue.g.dart` or `catalogue.g.inc`. After a pin move
  fails `--check`: re-read the classes it names, fix `CLASSES` (and `CABLE_RULE_TEXT` if `maySourcePatchToParam`
  changed), regenerate, read the diff. (E40)
- **The firmware's menu headers aren't self-contained** (`OLED` used unqualified): include `menus.cpp`'s own header
  list in its order before any other. (E40)
- **An `extern` with the wrong class still links** (a variable's symbol doesn't carry its type); `test_catalogue.cpp`
  and the firmware's own `extern`s are what catch it. (E40)
- **The mod-source pads are columns 14 and 15 of the main grid,** not the sidebar; `paramShortcutsForSounds[x][y]`
  counts y from the bottom. (E40)
- **Some options don't come from the item's class:** Mod-FX type's from `modfx::getModNames()`, interpolation's from
  its base class; `linearInterpolation` is written only for Linear (Sinc is the absent attribute). (E40)
- **A Setting's `range` is the stored value, not the menu's.** Compressor knobs store position << 24; retrigger phase
  is a `uint32_t` written signed (off is -1); the MIDI channel's off is 255. `display` and `display_map` carry the
  conversions. (E40, G20)
- **A Kit file doesn't store the Kit arpeggiator's mode, sync, step repeat or note mode:** `Kit::writeDataToFile`
  writes only its unpatched params (rate, gate, rhythm, the randomizer's); the clip holds the rest, as a song file
  does. The catalogue lists them as `clip.arpeggiator.*`, not in the preset, so a Kit FX "shown when" that reads the
  arp mode reads `clip.arpeggiator.arpMode` (`KIT_FX_SHOWN_IF_STATE`), not the Synth's name. (E52)
- **The Kit FX menu also lists items it never shows:** the drum-only ones (`editingKitRow()`), octaves and octave mode
  (not `editingKitAffectEntire()`), and the randomizer's octave spread and chord items, which
  `Kit::renderGlobalEffectableForClip` zeroes on every render anyway. The "shown when" test walks a Synth, where every
  Kit term is false, so the generator reads each isRelevant()'s Kit terms itself and fails on a CLASSES row that
  disagrees. (E52)
- **`g_menus.inc` declares its items fully qualified** (`FileSelector deluge::gui::menu_item::file0SelectorMenu{…}`):
  take the declaration's namespace from the name, without repeating `deluge::gui::menu_item`. (E53)
- **Match a class's folder exactly:** `sidechain::Shape` and `reverb::sidechain::Shape` both end in `sidechain/`.
  (E53)
- **A file can make a cable to an unpatched param** (`<patchCable destination="portamento">`), which the patcher then
  writes past the patched set ([#205](https://github.com/gismya/deluge-engine/issues/205)). It is in
  `cable_rules.unpatched_destinations` and has no protocol name. (E40)
- **A drum's synth mode is hidden while either oscillator is a Sample** (a new sample drum has both), so an Edit to
  `mode` alone is refused; set both `osc<n>.type` away from Sample in the same Edit and the first pass applies them
  before `mode`. (E58)
- **The Kit writer puts each attribute on a line of its own** (`\n\t\t\tname="…"`), so a test that looks for
  `" name=\""` finds nothing; match the name after any whitespace. (E58)
- **Display values live in two places:** `gui/lib/catalogue/values.dart` and its C++ port `engine/cli/agent_values.cpp`
  (the agent CLI's `get`/`set`), both reading the catalogue's display kinds. A new display kind or a change to the
  scaling must go into both, or the CLI and the GUI show one value differently. (E59)
