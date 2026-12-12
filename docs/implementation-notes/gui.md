# The GUI (Flutter)

Part of the [implementation notes](../implementation-notes.md): `gui/` (the app, `AppModel`, `EngineBackend`,
`FakeBackend`, the screens, the editor GUI), its widget and golden tests, the macOS app bundle and the integration
test. The protocol's generated Dart names are in [protocol-serve.md](protocol-serve.md).

## Setup and conventions

- **Don't run `dart format` over all of `gui/`:** it rewrites about a third of the files. Format only the files you
  add or change. Some files you'd change aren't formatted yet (`fake_backend.dart`, `main.dart`,
  `small_window_test.dart`): formatting one rewrites the whole file, so keep your edit's own lines formatted and leave
  the file alone. (G2, G30)
- **Unix socket paths are short.** macOS limits `sun_path` to 104 bytes and agent `$TMPDIR`s can pass 70, so Dart
  Unix-socket tests bind under `/tmp`, not `Directory.systemTemp`. (G1)
- **The app keeps no Engine log** (only the last 50 stderr lines in memory). To see it, run serve by hand (`--audio
  null`, `DELUGE_ENGINE_NO_DELUGE_MIDI=1`) on the same card. (G12)

## Fonts, goldens and layout tests

- **Goldens need `installTolerantGoldenComparator(...)` and `await loadTestFonts()` in `setUpAll`**
  (`gui/test/golden_helper.dart`). (G1)
- **Widget tests without `loadTestFonts()` lay text out in Ahem** (every glyph a square), so text that fits in a golden
  can overflow. Give every one-line `Text` in a `Row` a `Flexible` and `TextOverflow.ellipsis`. `setup_test` runs in
  Ahem and its top bar must fit at 1100 px, so a new top-bar control must fit there too. (G2, G3, G6, G8)
- **`Flexible(flex: 0)` isn't flexible:** it lays the child out unbounded and still overflows. (G6)
- **A column in `FillOrScroll` must answer its intrinsic height.** A `LayoutBuilder` or `ListView` inside it asserts
  ("LayoutBuilder does not support returning intrinsic dimensions") and fails every golden. Put a list in
  `FillOrScroll.minHeight(h, list)`, and take widths from a `LayoutBuilder` outside it. (G8, G20)
- **`FillOrScroll` uses `primary: false`:** two are on screen at once, and on the tests' default mobile platform a
  scroll view without a controller takes the shared `PrimaryScrollController`. (G8)
- **Flutter reports an overflow once per render object,** so checking `takeException` after each of several states
  misses a box that already overflowed; collect them all (`small_window_test`). (G8)
- **`NSWindow.minSize` counts the title bar:** set `contentMinSize` (`MainFlutterWindow.swift`). (G9)
- **The top bar's tabs go compact only when the Backend offers `editor`,** so v1's goldens don't move. (G20)
- **At the window's 640 dp minimum the top bar has about 70 dp free** once the card item gives way (it does when a send
  shows), so the send trigger is its ring alone under 720 dp; anything else added there needs the same check at
  640 × 560. (G34)
- **The goldens' 0.5% tolerance passes a small change,** such as a caption that clips a word later, so a passing
  `flutter test` doesn't mean no golden moved. Run `--update-goldens` and commit the PNGs `git status` shows changed.
  (#238)
- **An enabled preset bar button moves the Editor's goldens at every size.** After a merge of main, regenerate the
  Editor goldens rather than merging the PNGs. (G27)
- **The preset bar fits all its buttons only from 800 dp wide:** in one row from `PresetBar.oneRowFrom` (1080) and in
  two below it, and its scrolling row hides the last buttons in narrower windows. A button added to the bar needs
  `oneRowFrom` checked again; `editor_test.dart`'s "every preset bar button shows whole" (in the Sent, sending and
  rolling states too) fails when they no longer fit. A button's temporary label must stay no wider than its usual
  one, and status goes outside the button row: in its own row under the bar, as `TryStrip`, or beside the file, as
  `SentTag`. (G26, G36)

## Widget-test traps

- **A timer in `AppModel` fails a test unless the model is disposed with the tree:** pump `DelugeEngineApp(model:
  model, ownsModel: true)`. (G2)
- **A popup menu needs about 400 ms to open and to close** (`PieceEnv.tapMenu`); one that opens over the bottom of the
  window needs `pumpAndSettle`. (G3, G20)
- **`tester.ensureVisible` can scroll a lazy list so far that the target rows aren't built;** a missing lazy row isn't
  proof it isn't shown. (G3, G4)
- **`scrollUntilVisible` with a scrollable found from a row loses it once that row scrolls away:** hold the Scrollable
  by its widget (`find.byWidget(tester.widget(...))`). (G9)
- **File IO in widget tests must be synchronous.** `testWidgets` runs in fake async, where `File.writeAsBytes` never
  completes: use the `*Sync` calls. (G3, G23)
- **`find.textContaining(..., findRichText: true)` finds a `Text` as its `RichText`;** read a colour by walking the
  span (a `Text`'s style is on the root span, a `Text.rich`'s on a child). (G14)
- **`tester.enterText` alone doesn't reach the picker's search field once the picker moved to another channel:** tap
  the field first. (G7)
- **A send clash's title is also the status line,** so `find.text` of it finds two: look under the `send-clash`
  dialog. (G27)
- **The sample browser's list is lazy and short:** at 1440 × 900 `SAMPLES` shows about seven of the fake's ten
  folders, so `ensureVisible` a row before tapping it (`tester.tap` on an offstage row misses without failing at
  once). (G32)
- **The editor's module list is lazy too,** so select a module below the fold through the model or scroll first;
  `SectionLabel` upper-cases its text, so a finder needs `'3 CABLES'`. (G22)
- **The slice view is a lazy `ListView` too:** after scrolling down to a point's row the header (Slice into N) is
  unbuilt, so `ensureVisible` on it throws "No element"; drag the list back first. A playhead's
  `TweenAnimationBuilder` doesn't move under `EditorEnv.settle()` (zero-length pumps): pump a real `Duration` before
  a golden that should show it. (G35)

## The fake Backend

- **The fake Sections and the fake tempo disagree** (the goldens show a Break on bar 26 of "34 bars"); the real
  Engine's agree. (G4)
- **`FakeBackend` delivers lifecycle events synchronously and messages a microtask later;** the real Backend delivers
  the reply before the socket close. Code that reacts to both must accept either order. (G7)
- **So a test of what happens while a reply is pending can't `await` in between:** `await editor.setValue(…)`
  after an unawaited `open(…)` lets the `SoundOpened` land first. Call the steps back to back, collect their futures,
  and await them after the checks. (E62)
- **The fake editor is a hand reading:** `FakeEditor._hidden` approximates the firmware's `isRelevant()`, and its
  `SoundXml` isn't the firmware's file format. Don't test the Engine against it. (G20, G23)
- **The Editor's goldens show Send because `FakeBackend` lists a Deluge port by default;** pass `delugePorts: const
  []` to hide it. The gui-e2e app never shows it (no `send_to_deluge` under `DELUGE_ENGINE_NO_DELUGE_MIDI=1`). (G27)
- **The fake sends a copy of its `Catalog`,** so a file `FakeBackend.addCardFile` adds reaches the app only with the
  next `Catalog` (a `SetCard` or a save). An edit to the value a Setting already has is no change, so a test that edits
  twice to bring Save back must change the value each time. (G24)

## The model (`AppModel`)

- **A render lands in the slot it was started for,** not the slot free when it finishes: `_onRenderDone` asks
  `_slotFor` before it drops the render from `_pendingRenders`. (G9)
- **A new slot state goes in `AppModel.slotStatus(ab)`, not in a tab:** Compare and the Timeline both read it. (G14)
- **A working pick isn't always a card path:** an XML pick from Try in a Piece is a token, `xml:<hash>:<name>`, with its
  XML in `AppModel._xmlPicks`. Build `SoundPick`s through `_workingPicks` and check `isXmlPick` before using a pick as
  a file (auditions skip them). (G26)
- **A try's B waits for a render of the Piece unless A exists and every row has a working pick** (no A, or a new
  Seed). Sent beside it, B rolls its unpicked rows on its own and they differ, so Compare would show more than the
  tried Part changing. An auto-render that cancels the render a try waits on must hand the try to its replacement.
  (G26)
- **`notesBySlot` makes new lists,** so painters would repaint on every `Position`; keep the result while the
  `RenderDone` is the same object. (G4)
- **A focus-loss commit doesn't run when Done unmounts a field,** so the Settings field commits as it is typed. (G6)
- **An empty `case` falls through in `_onBackendEvent`'s `switch`:** a new message's `case` placed above another's
  body runs that body (a `soundXml` case once ran the save handler). (G24)
- **While the card is ready, any `CardStatus` is a same-folder refresh** (the window-active `SetCard`, or the Engine's
  after a save): it mustn't set the card to building or resend the Setup. A new card sets building before its
  `SetCard`, and a refresh ends at its `Catalog`, not its ready. (G24)
- **A save ends only on `SoundSaved`, `ErrorReply{save_sound}` or an Engine restart** (`SaveFlow.handleSaved`,
  `failed`, `abandon`); a refusal that reaches none of them leaves Save and Save as off. (G24)

## Engine restarts (`EngineBackend`)

- **serve closes its socket before it exits, so the GUI sees the close first** and waits up to 1 s for the exit
  status: 75 is a planned restart, anything else `EXIT(n)`, none `DISCONNECT`. (G7)
- **Swallow the `ErrorReply{set_card}` before a planned restart by `reason: REASON_CARD_RESTART` alone, never by its
  text.** A boot that failed after the firmware started keeps `REASON_UNSPECIFIED`: it is a real error. (G7, G10)

## The editor GUI (`gui/lib/editor/`, `editor_model.dart`, `undo_stack.dart`, `recovery_copy.dart`)

- **`SoundChanged` is applied whatever its `seq`:** a sent value shows until a reply with that seq or later arrives,
  then the reply's value shows, even when the Engine clamped or refused it. (G20)
- **A drag's undo step is found by the seq of each drag edit, not by `endDrag`.** The drag timer sends the last value
  up to 1/60 s after `endDrag`, so its reply can come after the next drag started. (G23)
- **An undo waits for every edit before it to be answered;** a bar removed mid-drag must end its drag from `dispose`,
  or `_drag` stays set and every undo is ignored. (G23)
- **The Engine forgets the sound on a restart:** `AppModel` reopens it on `CardStatus ready`, after `SetSetup`. (G23)
- **The freeze-loop guard counts only failures,** not a planned restart (exit 75). (G23)
- **A cable rule the GUI doesn't know fails `editor_cables_test.dart` after a pin move:** `catalogue/cables.dart`
  evaluates the catalogue's state rules by their firmware text. The LFO rate rules' text is the condition that
  *allows* the cable, so the refusal is its negation. (G22)
- **A drag never sends a cable amount of 0, which deletes the cable:** `dragValue` sends ±1 with the previous sign, as
  E42's ramps do; only Delete sends 0. (G22)
- **Deleting a disallowed cable kept from a file can't be undone:** the undo would make it again, and the Engine
  refuses to make a cable the firmware disallows. (G22)
- **A row whose widget tree changes shape when it's selected kills the drag that selected it:** `Container` going from
  no decoration to a `BoxDecoration` inserts a `DecoratedBox`, the knob's `GestureDetector` is rebuilt, and the drag
  stops after one edit. Keep the shape constant (`SettingRow`'s highlight is an always-present `Positioned` box). (G21)
- **`markSaved` deletes the recovery copy's XML:** the last `SoundXml` comes about 1 s after an edit, so it can be older
  than the save; a reopen then opens the saved file itself. `fromBinding` survives `_clear()` (a reopen calls it); only
  `close()` and a user open change it. (G24)
- **A save the Engine wrote but never answered isn't an own file** (it restarted before `SoundSaved`), so a later Save
  as to that name is refused. Known limit. (G24)
- **A save ends Send to Deluge's "Sent"** (`SendFlow.fileSaved`), including a send under way when it lands: the Deluge
  holds the version before the save. (G24)
- **Small Setup pads have no room for Edit** beside the clear button (the header overflowed at 640 × 560): a pad shows
  it only from 150 wide (full height) or 180 (shorter), and the Audition panel's Edit covers the selected channel.
  (G24)
- **A failed `SoundOpened` can be the Engine's own** (the sound didn't load again after a live Piece) and can arrive
  while a user's open waits (StopPiece, then OpenSound), naming the same file. `_onOpened` tells them apart by
  `engine_initiated`, not by the echoed name and source path or by whether an open is pending. (#228, E62)
- **The Not saved modules (`notSavedModules`) aren't in `editorModules`,** so the hidden count and the cable lists skip
  them; `moduleFor` and `moduleNamed` find both. Code that must reach a stretch Setting can't loop over `editorModules`.
  (G30)
- **`Scrollable.ensureVisible` scrolls every scrollable above the target,** `FillOrScroll` included: when the pad
  view's least height passed the 1100 × 720 window, revealing the pad-selected row scrolled the whole screen. Keep a
  view's `FillOrScroll.minHeight` under the space the goldens' sizes give it. (G28)
- **The recovery copy is no way to keep a sound as it is now:** the Engine sends `SoundXml` about 1 s after an edit,
  and `markSaved` deletes the copy. Use `EditorModel.currentXml`. The fake sends the copy at once, so a test needs
  `FakeBackend.delaySoundXml` (and `holdGetSoundXml` for a slow reply) to see the gap. (G25)
- **A `SoundXml`'s seq is 0 until the sound's first edit:** the Engine resets it on every OpenSound and restart, while
  the GUI's `editSeq` never resets, so a reopened edited sound's copy never reaches `editSeq`. `currentXml` takes the
  first `SoundXml` once every edit before it has its reply instead. (G25)
- **A `SoundXml` the Engine sends by itself (its recovery copy) looks like a `GetSoundXml` reply,** so
  `EditorModel` matches its asks oldest-first (`_xmlAsks`): an `ErrorReply{get_sound_xml}` ends only the waiter whose
  ask it answers, none for the output drums' ask; an unsolicited copy shifts the match by one until the queue
  empties. (G32)
- **`ListFolder` and `GetWaveform` are matched to their asks by order, not by the reply's fields:** a whole-file
  `Waveform` echoes `start_frame` 0 and `end_frame` = frames, not the absent range it was asked with, and an
  `ErrorReply{get_waveform}` names no path. `SamplesModel` keeps a queue of each. (G32)
- **A sample Setting shows only with a file loaded:** the fake hides an oscillator's markers, repeat mode and
  transpose until `osc<n>.fileName` is set, so a test that needs one sets the file (the fake loads it), not just
  `osc<n>.type = sample`. (G32)
- **`setValue` returns once the Edit is sent, not answered:** a status that says the Engine took a value (Use this
  sample's "plays …") goes in `setValue(…, then:)`, which runs with the `SoundChanged` and never for an Edit refused as
  a whole or not sent. A refused file comes back in that reply's `errors`, under its full name. (G33)
- **The DX7 view puts about 40 rows under Oscillator 1's Type,** so the module's later rows (the engine version, the
  transpose) lie past the detail pane's 4000 px build cache: a test scrolls to them (`scrollUntilVisible`) before
  finding them. (G33)
- **`KitChanged` has no seq:** the model matches it to the oldest `EditKit` in `_inFlight`, and gives each `EditKit`
  a GUI-only seq (`++_seq`, never sent) so `currentXml`'s waiters and the undo queue wait for it too. The next `Edit`'s
  seq then skips one; serve doesn't mind gaps. (G31)
- **`currentXml()` returns the recovery copy for an unedited sound, which is null for a file:** a drum copy passes
  `fresh: true` to ask `GetSoundXml` anyway. (G31)
- **Kit FX's names are a Synth's with other meanings** (`defaultParams.volume` is patched in a Synth, unpatched in Kit
  FX), so `settingNamed` returns the wrong entry for them: take Kit FX's Settings from `kitFxModules` (`sectionOf`'s
  `inModule`), and draw no shape for them. (G31)
- **Drum notes are named as the Deluge names them (note 36 is C1, `delugeNoteName`),** the keyboard's as 60 is C4
  (`noteName`): in a Kit the play strip's last note follows the drums. (G31)
- **A slice's undo step has a placeholder forward way** (`EditKit()` with no change): its redo comes from the undo's
  `KitChanged.removed_xml` (`_updateKitStep`), since a fresh `SliceSample` would draw new arpeggiator patterns. An
  `ErrorReply{slice_sample}` matches the oldest list change waiting, as `edit_kit`'s does. (G35)
- **The fake's rolls draw inside its own small ranges,** so a test that edits a rolled Setting to make the sound Edited
  must pick a value outside them (the filter's 12–40, `FakeEditor._rollDraws`). (G25)

## The app bundle and the integration test

- **The Engine is signed with an identifier before Xcode seals the bundle** (`gui/macos/embed_engine.sh`); the linker's
  signature carries only a hash-named one. Without an Engine build the phase only warns ("Engine binary not found"),
  which check.py's gui step relies on. (G5, T1)
- **`open` drops the environment,** so `tools/run_app.py` runs the app's executable directly; the macOS embedder passes
  its arguments to `main()`. (G5)
- **"Failed to foreground app; open returned 1" in the integration test's log is harmless.** (G5, G15)
- **The integration test pins its layout and its inputs:** a 1024 × 640 surface, `--no-midi` (a controller on the Mac
  would light pads), and a copy of the CC0 card to change cards (a symlink is the same card). (G7)
- **A finder skips the detail pane's rows outside its viewport,** though the pane builds them all, and the module view
  neither scrolls to a selected Setting (only the pad view does) nor back to the top on a module change. Scroll with
  `ensureVisible(find.byKey(..., skipOffstage: false))` before tapping a row's control. (G29)
