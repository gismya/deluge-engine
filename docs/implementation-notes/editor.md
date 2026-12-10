# The sound editor (v2, Engine side)

Part of the [implementation notes](../implementation-notes.md): the settings catalogue (`tools/sound_catalogue.py`,
`catalogue/`, spec-v2 §4), the Editor sound (`engine/edit/editor.cpp`, spec-v2 §5) and the menu route
(`engine/edit/menu_route.cpp`, spec-v2 §5.4, §5.5). The Editor screen is in [gui.md](gui.md); the spike's findings in
[edit-findings.md](../edit-findings.md).

## Params and the firmware's model

- **`volume` names two params.** A sound file's `<volume>` is `GLOBAL_VOLUME_POST_FX` (`sound.cpp:816`, `volumePostFX`
  in `fileStringToParam`); `volume` resolves to `LOCAL_VOLUME`, the cable destination. Address params by ID. (spike
  #143)
- **A patch cable set to 0 deletes itself**, and the `AutoParam` the model stack points at, inside
  `setCurrentValueInResponseToUserInput` (`PatchCableSet::notifyParamModifiedInSomeWay`). Don't touch the stack
  afterwards. A cable ramp must not step through 0: a ramp from a negative amount to a positive one can land exactly on
  0 (step 16 of 32 for a symmetric pair), so a step that computes 0 takes 1 or -1, the target's sign. Making and
  deleting a cable never ramp. (spike #143, E42)
- **The preset writer is `Output::writeToFile(clip, song)`.** A `SoundInstrument` also has `Sound::writeToFile`; call
  it through `Instrument*`, as `performSave` does. Arp settings come from `clip->arpSettings`. (spike #143)
- **Generative's `AutoParam::setLiveRamp` doesn't move a value with the transport stopped.** Step from the host
  instead. (spike #143)
- **Moving `lpfFrequency` off fully open, or patching a cable to it, starts the low-pass from a cold state mid-note**
  (`sound.cpp:2532` skips it at ≥ `0x7FFFFFD2`): a step in the signal whatever the size of the move. (spike #143)
- **The firmware smooths a volume step over about 15 ms.** A `defaultParams.volume` (`GLOBAL_VOLUME_POST_FX`) change
  reaches its new level 15 to 20 ms after the edit. A test that tells a drag from a 64 ms ramp by level compares 15 to
  25 ms after the edit (`tests/edit/test_editor.py`). (E42)

## The Editor sound (`engine/edit/editor.cpp`)

- **The editor channel is reserved whether or not a sound is open.** Auto is the highest channel no binding names, so
  with an empty Setup Audition moves from 16 to 15 before the editor opens anything. The "all 16 channels" error reads
  "all 16 channels are bound or the editor's". (E42)
- **Opening the editor enters Setup mode**, as an Audition does: MIDI follow goes off and the blank song's clip is
  freed. In `render --script` an `edit open` line drops a preset a `load synth` line loaded; a script uses one or the
  other. (E42)
- **The Editor clip is the current clip from its open on** (`Song::setCurrentClip`). Setup changes, Auditions and frees
  don't move it: `freeLinked` clears the current clip only when it frees that clip, so after `closeSound` the released
  clip stays current until it is freed. (E42)
- **Hex in an `edit` line is the file's 32-bit form.** `0x80000000` is `INT32_MIN`, as the preset file means it;
  longer hex is a plain 64-bit number. (E42)
- **`SoundState` and `EditResult` are values: don't keep pointers into a temporary.**
  `cableOf(engine.soundState().cables, …)` held past the statement points into a freed vector. (E42)
- **Pick ramp targets in tests away from the ramp's own steps.** A second edit whose target equals the value the first
  ramp has reached is no change: the Engine drops the ramp and starts none, which reads like a ramp that ended early.
  (E42)
- **A loaded preset's arp `notePattern` is random.** A clip's `ArpeggiatorSettings` constructor draws a random
  `notePattern`, and a preset's load reaches the clip through `ArpeggiatorSettings::cloneFrom`, which doesn't copy it
  (nor the locked spread arrays). So the writer writes another `notePattern` after every load: write → open → write
  isn't byte-identical (edit-findings §4's byte-identical re-save predates it), and a preset whose arp uses the note
  pattern plays another one after each load, on a Deluge too. No catalogue Setting holds it, so the values stay the
  same. Tests compare XML with `notePattern` masked (`tests/protocol/test_editor_serve.py`). A firmware fix candidate:
  copy the pattern in `cloneFrom`, or read the file's into the clip. (E44)

## The menu route (`engine/edit/menu_route.cpp`)

- **`SoundEditor::setup` edits the song, not the clip, under the session view.** It takes the clip's Sound only when
  `editingClip()` holds: the root UI is a clip view (`rootUIIsClipMinderScreen()`) or Generative Perform with a current
  clip. Setup mode puts the session view at the root, so `currentSound` would be null and every Sound item would
  crash. `ClipRootUi` swaps the instrument clip view in with `swapOutRootUILowLevel` (no `opened()`, no redraw) around
  each item and swaps the session view back. Nothing inside may yield: the fast release's 10 ms wait runs outside it.
  (E43)
- **How each item kind is set.** `Toggle::selectEncoderAction(0)` writes Off (it sets `offset > 0` as the value), so a
  toggle turns with `selectEncoderAction(+1)` or `(-1)`. Selections, syncs and numbers take `setValue(v)` then
  `selectEncoderAction(0)`. `Decimal::selectEncoderAction(0)` clamps only the top (an offset of 0 counts as turned up),
  so the codecs clamp the transposes (±9600 cents) and the phases (-1 to 360) before `setValue`. (E43)
- **`StutterDirection` hides `setValue` and `getValue`** (private, shifted by Use Song Settings). Set every item through
  its `Value<int32_t>&` or `Value<bool>&` base. (E43)
- **Several `isRelevant()`s read `soundEditor`, not their argument** (`stutter::QuantizedStutter` reads
  `soundEditor.currentModControllable`; the arp items read `editingKitRow()`), so `menuRelevance()` sets the editor up
  on an item that always shows (Volume) before asking any. (E43)
- **A Selection's index isn't always the enum's value.** The second oscillator's type menu has no DX7 (options past it
  sit one lower); the LPF menu lists Off after SVF notch, the HPF menu starts at SVF band; Interpolation's Linear is
  option 0 but stored 1. Each codec maps stored values to the item's own index and refuses a value the item doesn't
  offer now (Sample in ring mod), rather than letting `Enumeration::selectEncoderAction` clamp it to another option.
  (E43)
- **The DX7 items are always relevant.** `DxGlobalParams` and `DxEngineSelect` have no `isRelevant()`: the menu reaches
  them only through the oscillator type's select press (`osc::Type::selectButtonPress` opens `dxMenu` for a DX7
  oscillator). The catalogue records that as `entered_through`, and the Engine asks that item's `selectButtonPress()`
  too. (E43)
- **Voices are released for any change to a `cuts_voices` Setting**, even saw → square, where the oscillator type item
  wouldn't kill them (it kills only to or from Sample, Wavetable, DX7 or Input), and even if the Setting is then
  refused as hidden. The user's call (spec-v2 §5.5). G20's fake reports `voicesReleased` by the same rule. (E43)
- **The firmware kills voices on more than the `cuts_voices` set.** Sample reverse (`sample/reverse.h`) and repeat mode
  to or from Stretch (`sample/repeat.h`) call `killAllVoices()` themselves; arp mode does it for Kit drums.
  `cuts_voices` stays spec-v2 §4.2's set: the menu route runs those items' own `writeCurrentValue`, so their kills
  happen anyway, without the Engine's fast release first. (E40)
- **Firmware bugs the route works around** (upstream candidates, listed in the firmware fork's
  `docs/upstream-candidates.md`): (E43)
  - **#217: sync labels longer than a bar are UB.** `getNoteLengthNameFromMagnitude` (`util/functions.cpp:1762`)
    computes `1 << (0 - magnitude)` before it checks the sign, so a level longer than a bar shifts by a negative
    amount, and UBSan stops the run. The Engine leaves those options' labels empty (their stored value names them); 1
    bar keeps its label. The fix: compute `division` inside the `magnitude < 0` branch.
  - **#218: Stutter Quantize hides after every load.** `useSongStutter` isn't in the preset: the writer never writes it
    and the reader forces it on at load, so a preset's own stutter settings are ignored in playback; only choosing a
    stutter direction in the menu clears it (`stutter/direction.h`). An edit to `stutter.direction` at the value the
    sound already holds runs no item, so it doesn't clear it: choose another direction first.

## The settings catalogue (`tools/sound_catalogue.py`)

- **Regenerate, never edit.** `python3 tools/sound_catalogue.py` writes `catalogue/sound-menu.json`,
  `gui/lib/catalogue/catalogue.g.dart` and `engine/edit/catalogue.g.inc`. `--check` (in `guards`) fails when a
  firmware file it read or a menu-item class changed (each is hashed; `class_hashes` follows `: public Base` through
  `gui/menu_item` to `MenuItem`, so a change to `Integer`, `Selection` or `Decimal` fails too),
  or when one of the three differs from a fresh run. The firmware commit isn't in the
  tables: a pin move that touches nothing the generator reads leaves them as they are. After a pin move that fails
  `--check`: re-read the classes it names, fix `CLASSES` (and `CABLE_RULE_TEXT` if `maySourcePatchToParam` changed),
  regenerate, read the diff. (E40)
- **Read the menu headers once.** `Firmware.menu_headers()` reads the ~260 `gui/menu_item` headers once, and
  `menu_headers_matching()` runs a regex only where the class name occurs (a glob per class took ~12 s a run; now
  ~0.7 s). (T1)
- **The firmware's menu headers aren't self-contained.** `lfo/type.h`, `osc/pulse_width.h` and others use `OLED` and
  `oled_canvas` unqualified and compile only after what `menus.cpp` includes before them. The `.inc`'s declarations
  include `menus.cpp`'s own header list in its order (`menus_includes` in the JSON), then any class header it lacks.
  (E40)
- **An `extern` with the wrong class still links.** The menu items are globals in `menus.cpp` and `g_menus.inc`, most
  with no header, and a variable's symbol doesn't carry its type. `tests/edit/test_catalogue.cpp` checks each class
  name exists and is a `MenuItem`, and the firmware's own `extern`s (`menus.h`, `voice/polyphony.h`,
  `unison/stereoSpread.h`, the DX7 headers) clash with a wrong one. Elsewhere the generator reads the class from the
  item's definition, and `--check` catches a change. (E40)
- **The mod-source pads are columns 14 and 15 of the main grid** (`modSourceX = x - 14`, `sound_editor.cpp`), the same
  pads as the param columns there, not the sidebar. `paramShortcutsForSounds[x][y]` has y from the bottom. (E40)
- **Where options come from.** Mod-FX type's options come from `modfx::getModNames()` (`global_effectable.cpp`), not
  the class; interpolation's from its base class `AudioInterpolation`. The filter-mode items map menu index to
  `FilterMode` through `FilterInfo` (`filter/info.h`): the LPF list is 0..`SVF_NOTCH` then Off, the HPF list starts at
  `kFirstHPFMode`. `linearInterpolation` is written only for Linear: Sinc is the attribute left out, so the option
  values are 1 (Linear) and 0 (Sinc, absent). (E40)
- **A Setting's `range` is the stored value, not the menu's.** The compressor knobs store the knob position << 24 (the
  menu's 128 is written as 127 << 24, Blend's as `ONE_Q31`); retrigger phase stores degrees × 11930464 in a `uint32_t`
  with `0xFFFFFFFF` for off, but `writeAttribute` takes an `int32_t` and the reader uses
  `readTagOrAttributeValueInt()`, so the file holds it signed (off is -1, 270° is -1073742016, and its `range` is
  int32's); the MIDI output channel stores 0..15 with 255 for off; the sidechain's attack and release store a
  rate-table entry shifted left (2 and 3), whose table the catalogue carries (`display_table`, `displayTable`).
  `display` names the conversion and `display_map` the special values (the docstring lists them). (E40, G20)
- **A cable to an unpatched param can be made from a file.** `fileStringToParam(UNPATCHED_SOUND, name,
  allowPatched=true)` searches unpatched params too, so `<patchCable destination="portamento">` reads as a cable to
  `UNPATCHED_START + UNPATCHED_PORTAMENTO`, and `readPatchCablesFromFile` keeps it. `patchCableIsUsable` asks
  `maySourcePatchToParam`, which refuses a local source but allows a global one (`lfo1`, `lfo3`, `compressor`); the
  patcher would then write past the patched set, the out-of-bounds write the `PLACEHOLDER_RANGE` guard describes
  ([#205](https://github.com/gismya/deluge-engine/issues/205)). The catalogue records it in
  `cable_rules.unpatched_destinations`, and such a cable has no protocol name (spec-v2 §5.3). (E40)
