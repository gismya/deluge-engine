# The GUI (Flutter)

Part of the [implementation notes](../implementation-notes.md): `gui/` (the app, `AppModel`, `EngineBackend`,
`FakeBackend`, the screens, the editor GUI), its widget and golden tests, the macOS app bundle and the integration
test. The protocol's generated Dart names are in [protocol-serve.md](protocol-serve.md).

## Setup and conventions

- **Flutter is pinned.** `gui/.flutter-version` pins 3.50.1, and `tools/check.py` refuses another (a `brew upgrade`
  would move the goldens). Flutter 3.50's template depends on `material_ui` and imports
  `package:material_ui/material_ui.dart`. (G1, T1)
- **Don't run `dart format` over all of `gui/`.** Much of the tree isn't in its current style, so formatting it
  rewrites about a third of the files. Format only the files you add or change. (G2)
- **App Sandbox is off (spec §12).** `com.apple.security.app-sandbox` is removed from both `DebugProfile.entitlements`
  and `Release.entitlements`, so the app can read any card folder, launch `deluge-engine`, and run `osascript` for the
  folder picker. (G1)
- **Unix socket paths are short.** macOS limits `sun_path` to 104 bytes, and agent and worktree `$TMPDIR`s can pass 70.
  `EngineBackend.createSocketPath()` checks `< 100` UTF-8 bytes and falls back to `/tmp/de-*/e.sock` (spec §7.1); Dart
  Unix-socket tests bind under `/tmp`, not `Directory.systemTemp`. (G1)
- **The app keeps no Engine log.** `EngineBackend` keeps the last 50 stderr lines in memory (`stderrTail`), and nothing
  shows or saves them. To see the Engine's log, run serve by hand (`--audio null`, `DELUGE_ENGINE_NO_DELUGE_MIDI=1`) on
  the same card. (G12)

## Fonts, goldens and layout tests

- **Goldens load real fonts and compare with 0.5% tolerance** (`gui/test/golden_helper.dart`): call
  `installTolerantGoldenComparator('test/<file>.dart')` and `await loadTestFonts()` in `setUpAll`. `loadTestFonts()`
  loads the bundled Inter and finds `MaterialIcons-Regular.otf` from `FLUTTER_ROOT` or `Platform.resolvedExecutable`.
  (G1)
- **Widget tests without `loadTestFonts()` lay text out in Ahem**, where every glyph is a square as wide as the font
  size, so text that fits in a golden can overflow. Give every one-line `Text` in a `Row` a `Flexible` and
  `TextOverflow.ellipsis` (real names are long too). Tests that pump the Piece screen (`piece_test.dart`) and
  `small_window_test` load Inter, since the app ships it; `setup_test` runs in Ahem, and its top bar must fit at 1100 px
  there (the card folder pill sits in an `Expanded` and ellipsizes first, so a new top-bar control must fit too). (G2,
  G3, G6, G8)
- **`Flexible(flex: 0)` isn't flexible.** It lays the child out unbounded, so it still overflows. `PeakVoices` makes its
  chip `Flexible` only when no note follows it. (G6)
- **A screen that can't fit scrolls, through `FillOrScroll`** (`gui/lib/ui/primitives.dart`). The picker, the Compare
  and Timeline tabs and the Editor are columns with one list in an `Expanded`; `FillOrScroll` gives such a column the
  height it is offered, or its intrinsic height when that is more, and scrolls it (a `CustomScrollView` with one
  `SliverFillRemaining(hasScrollBody: false)`). Where the column fits it lays out exactly as before. (G8)
- **A column in `FillOrScroll` must answer its intrinsic height.** `SliverFillRemaining` asks for it, and a
  `LayoutBuilder` or a `ListView` asserts when asked. Put the list in `FillOrScroll.minHeight(h, list)` inside its
  `Expanded`, and a `LayoutBuilder` (the Compare hero's waveform) in a `Container(height:)`. Anything that picks a
  layout by width gets the width from a `LayoutBuilder` outside `FillOrScroll` and sits in a box of fixed height (the
  Editor's `PresetBar.height`, `narrowHeight`). A `LayoutBuilder` inside the column fails the small-window tests and
  every golden ("LayoutBuilder does not support returning intrinsic dimensions"). (G8, G20)
- **`FillOrScroll` uses `primary: false`.** Two are on screen at once (a tab and the picker), and on a mobile target
  platform (the tests' default) a vertical scroll view without a controller takes the shared
  `PrimaryScrollController`. (G8)
- **Flutter reports an overflow once per render object.** A test that shows several states in turn and checks
  `takeException` after each misses a box that already overflowed. `small_window_test` collects them all and fails once,
  naming each state. (G8)
- **The window minimum is the content's.** `NSWindow.minSize` counts the title bar; `MainFlutterWindow.swift` sets
  `contentMinSize` (640 × 560), and `small_window_test` checks it matches its smallest size. (G9)
- **Width breakpoints.** The Piece bar needs about 920 dp in one row, 1040 with Play live, so it takes two rows below
  900 dp, or below 1040 with `play_live`; the genre menu is `Flexible` and shrinks first (not when the tempo and key
  show, from 1360 dp); under 720 dp with Play live it drops its "Genre" label and the button says "Live". The Setup
  header: below 860 dp (`_menuLabelWidth`) the summary goes and the Song FX control (capped at 240 dp) takes the room;
  it keeps its "Song FX" label down to 700 dp (`_fxLabelWidth`). The top bar's tabs go compact
  (`SegmentedControl(compact: true)`) below 900 dp, only when the Backend offers `editor`, so v1's goldens don't move.
  The Setup pads have three tiers by height (full, header + name, header only). (G7, G8, G9, G15, G20)
- **An enabled preset bar button moves the Editor's goldens.** Enabling Send changed `editor-*.png` at every size, and
  so will the other preset bar tickets. After a merge of main, regenerate the Editor goldens rather than merging the
  PNGs. (G27)

## Widget-test traps

- **A timer in `AppModel` fails a test unless the model is disposed with the tree.** Pump
  `DelugeEngineApp(model: model, ownsModel: true)` so `dispose()` cancels it before flutter_test's pending-timer check.
  (G2)
- **A popup menu needs time to open and close.** After the tap that opens a `PopupMenuButton` and the tap that picks an
  item, pump about 400 ms (`PieceEnv.tapMenu`). A menu that opens over the bottom of the window (the editor channel
  menu) needs `pumpAndSettle`: at 400 ms its items were still off screen. (G3, G20)
- **`tester.ensureVisible` can scroll a lazy list so far that the target rows aren't built.** The Piece tests tap
  without it. The Timeline's list is lazy too: rows outside it and its cache extent aren't built, so `_rowShows` treats
  a missing row as not shown. (G3, G4)
- **`scrollUntilVisible` with a scrollable found from a row loses it once that row scrolls away** (the finder
  re-evaluates on each drag): hold the Scrollable by its widget (`find.byWidget(tester.widget(...))`). (G9)
- **File IO in widget tests is synchronous.** `testWidgets` runs in fake async, where `File.writeAsBytes` never
  completes. `FileRenderFiles`, the `FakeBackend`'s `writeRenderFiles` and the recovery copy's `RecoveryFiles` use the
  `*Sync` calls. (G3, G23)
- **`find.textContaining(..., findRichText: true)` finds a `Text` as its `RichText`.** To read a match's colour, walk
  the `RichText`'s span with `visitChildren` (a `Text`'s style is on the root span, a `Text.rich`'s on a child). (G14)
- **The Piece test harness is shared.** `gui/test/piece_helper.dart` has `pumpPiece`, `PieceEnv` (`tap`, `tapMenu`,
  `sent`), `renderA` and `byKey`. It opens with the picker open, so a test of the closed picker taps `picker-close`
  first. (G4)
- **`tester.enterText` alone doesn't reach the picker's search field once the picker moved to another channel.** Tap
  the field first (the integration test's `searchFor` does, and checks the text arrived). (G7)
- **A send clash's title is also the status line.** `SendClash` puts "<path> is already on the Deluge" in the status
  line and in the dialog's title, so a `find.text` of it finds two. Look it up under the dialog (`send-clash`). (G27)

- **The editor's module list is a lazy `ListView`.** A widget test can't `ensureVisible` a module row below the fold
  (it isn't built): select the module through the model, or scroll first. `SectionLabel` upper-cases its text, so a
  finder needs `'3 CABLES'`. (G22)

## The fake Backend

- **The fake Sections and the fake tempo disagree.** `buildFakeSections` puts 32 bars in the Render (60 s, 128 BPM),
  but the fake Recipe's tempo is 126 + Seed % 12, so in the goldens the Break starts on bar 26 and the Piece reads "34
  bars". The real Engine's agree. (G4)
- **Fake peak voice counts.** `FakeBackend.nextPeakVoices` sets the next Renders' `peak_voices`; without it a Render
  peaks at `8 + seed % 10`, so A and B of one Seed peak the same. (G6)
- **`FakeBackend` delivers lifecycle events synchronously and messages a microtask later**; the real Backend delivers
  the reply before the socket close. Code that reacts to both must accept either order. (G7)
- **The fake editor is a hand reading.** `FakeEditor._hidden` follows the catalogue's "shown when" text closely enough
  for the GUI's tests; the real rules are the firmware's `isRelevant()` (see [editor.md](editor.md)). Don't test the
  Engine against it. The fake sends `SoundXml` after each edit with changes from `FakeBackend._editorCommand`, not
  `FakeEditor.handle` (its tests expect one reply per command), in a form of its own (every Setting an attribute, plus
  `patchCable` elements) that `_openSound` reads back; it isn't the firmware's file format. (G20, G23)
- **Send to Deluge shows only with a Deluge port, not just the capability.** `FakeBackend` lists `Deluge Port 1` by
  default, so the Editor's goldens show the button. Pass `delugePorts: const []` to hide it, and
  `emitDevices(delugePorts: …)` to plug a Deluge in or out. `FakeDeluge` (`fake_deluge.dart`) answers sends: `files`,
  `hold`/`release`, `nextError`, Keep both's names, and the Engine's port errors. A real Engine under
  `DELUGE_ENGINE_NO_DELUGE_MIDI=1` without `--deluge-udp` offers no `send_to_deluge`, so the gui-e2e app never shows
  the button. (G27)
- **The fake sends a copy of its `Catalog`, as the wire does.** It used to emit its own `pb.Catalog`, so the app's
  Catalog was the fake's object and every change to it showed in the app at once, with no new `Catalog`.
  `FakeBackend.addCardFile` puts a file on the fake card that the app sees only after the next `SetCard` (or a save's
  `Catalog`). (G24)
- **The fake answers an edit to the value a Setting already has with no changes.** A test that edits twice to see Save
  come back must change the value each time, or `edited` stays false. (G24)
- **The fake saves as the Engine will** (spec-v2 §6.1, E45): the path checks, `exists` without `overwrite` (compared
  without case), then `SoundSaved` and a `Catalog` that lists the file. It answers `ErrorReply{save_sound}` while a
  Piece plays live and with no sound open. (G24)

## The model (`AppModel`)

- **Render ids are `r1`, `r2`, … and name the files** (`r1.wav`, `r1.done.pb`). At start the next number is one past
  the highest in `state.json`, so a new Render never reuses a kept Render's files. (G3)
- **A render lands in the slot it was started for.** `_onRenderDone` asks `_slotFor` before it drops the render from
  `_pendingRenders`: a render with an older pending render of its genre was meant for B, so when it finishes first it
  lands in B and A stays empty until its own render lands. If the render meant for A fails or is cancelled,
  `_promoteLoneB` moves B to A and clears a failure shown on A. (G9)
- **`AppModel.slotStatus(ab)` decides a slot's note.** It returns the newest pending render's progress when it fills
  `ab`, else the last failure meant for `ab`, else idle; its `label` and `failed` drive the text and colour. Compare's
  A/B keys and the Timeline's Render rows both read it, so a new slot state goes there, not into a tab. Progress wins
  over a failure on the same slot. (G14)
- **`notesBySlot` makes new lists**, so the note painters would repaint on every `Position` (10 a second).
  `TimelineTab` keeps the result while its `RenderDone` is the same object. (G4)
- **The Settings field takes a whole number as it is typed.** A focus-loss commit doesn't run when Done unmounts the
  field. Enter or focus loss still puts back an entry under 1, and an empty field clears the threshold. (G6)
- **The card-ready resend covers an FX song with no binding.** `AppModel` sends `SetSetup` on `CardStatus ready` when a
  channel is bound or an FX song is set. (G15)
- **An empty `case` falls through in a Dart `switch`.** `case soundXml:` above `case soundSaved:
  saving.handleSaved(...)` ran the save handler for every `SoundXml`. Give a new message its own `case` with a body, or
  put it after the empty ones. (G24)
- **A same-folder `SetCard` answers with `CardStatus` progress and ready, as a card change does.** While the card is
  ready, `AppModel` takes any `CardStatus` as a refresh of the same folder: its progress doesn't set the card to
  building, its ready doesn't send the Setup again, and its error keeps the card ready (the live Engine plays on with
  the image it booted on). A new card sets the card to building before its `SetCard` goes out, so it is never taken for
  a refresh. The window-active `SetCard` waits 10 s from the card becoming ready, and a refresh ends with its `Catalog`
  (`_cardRefreshing` clears there, so a refresh a newer one cut short blocks nothing). (G24)
- **A save waits for `SoundSaved` or `ErrorReply{save_sound}`.** `SoundSaving` holds one save at a time; `AppModel`
  hands it both replies (`handleSaved`, `failed`) and an Engine restart (`abandon`). A reply that never comes would
  leave Save and Save as off until a restart. (G24)

## Engine restarts (`EngineBackend`)

- **serve closes its socket before it exits, so the GUI sees the close first.** `EngineBackend` waits up to `exitGrace`
  (1 s) after a close for the child's exit status: 75 is a planned restart (`BackendLifecycleEvent.planned`, no freeze,
  its own window of 5 a minute), any other status is `EXIT(n)`, and none in time is `DISCONNECT`. A Backend with no
  child process (`spawnProcess: false`) says `DISCONNECT` at once. (G7)
- **The `ErrorReply{set_card}` before a planned restart is expected.** serve marks it `reason: REASON_CARD_RESTART`,
  and `AppModel` swallows a set_card reply by that field alone, never by its text. A boot that failed after the firmware
  started also comes before an exit 75 but keeps `REASON_UNSPECIFIED`: it is a real error. The model also swallows any
  set_card error while a planned restart is under way; `_restartPlanned` holds only while the status is `restarting`
  and resets on `running`, before the app sends the new Engine its card. (G7, G10)

## The editor GUI (`gui/lib/editor/`, `editor_model.dart`, `undo_stack.dart`, `recovery_copy.dart`)

- **Option values are strings on the wire.** `OptionChoice.value` is the stored value as text (`"0"` for a number
  Setting such as `voicePriority`); `catalogue/values.dart` compares a `Value` with it through `valueText` and turns a
  pick back into a number with `choiceValue`. (G20)
- **`SoundChanged` is applied whatever its `seq`.** The model keeps a sent value on screen (so a dragged bar follows the
  finger) until a reply with that edit's `seq` or a later one arrives; then the reply's value shows, even when the
  Engine clamped or refused it. (G20)
- **A drag's undo step is found by the seq of each drag edit, not by `endDrag`.** The drag timer sends a drag's last
  value up to a 60th of a second after `endDrag`, so the reply that ends the step can come after the next drag started.
  `EditorModel` tags waiting values with their drag when queued, maps each drag edit's seq to it when sent, and adds the
  reply to that drag's step. A new drag that starts while the last drag's value still waits sends that value at once, on
  its own. (G23)
- **Undo sends Settings in the order that restores state:** `mode` first, then every other choice or text Setting,
  then the numbers in the catalogue's order, cables last (`UndoStep.edit`). It doesn't depend on any list of
  show-changing Settings. (G23)
- **An undo waits for every edit before it to be answered** (one reply per `Edit`, spec-v2 §10.3). The model keeps the
  edits in flight and queues undos and redos until none is left. Undo does nothing during a drag, and right after
  `endDrag` it waits for the drag's last value. A refused undo or redo (`ErrorReply{edit}`, as while a Piece plays
  live) puts its step back. Opening another sound drops the undos and redos still waiting. A bar removed mid-drag ends
  its drag from `dispose`, a microtask later; without that `_drag` stayed set and every undo was ignored. (G23)
- **The Engine forgets the sound on a restart; `EditorModel.reset` keeps the undo stack and the recovery copy.**
  `AppModel` reopens it on `CardStatus ready`, after `SetSetup` (`_sendCurrentSetup().then(editor.reopenRecovery)`).
  On the wire: devices, card, Setup, `OpenSound`. (G23)
- **A sound with no `SoundXml` yet reopens from its file** (the Engine writes one about 1 s after an edit); edits in
  the last second before a failure are lost, and undoing their step changes nothing. A sound opened from XML (a roll)
  is its own recovery copy at once. (G23)
- **The freeze-loop guard counts only failures.** A planned `restarting` (exit 75) doesn't count; an unplanned one and
  `crashed` call `EditorModel.engineFailed` before `reset`. A HANG shows only after the heartbeat timeout (2 s), so a
  hang from about 3 s after the open on isn't blamed. (G23)
- **A save rewrites the recovery record.** `EditorModel.markSaved` sets the record's name and sourcePath to the file's
  and `edited` to false, so a restart or a launch reopens the saved file unedited, and Save then writes that file.
  `fromBinding` (the Setup pad a sound came from) isn't cleared by `_clear()`, which a reopen calls: only `close()` and
  a user open set it. It isn't in the record, so a quit forgets it. (G24)
- **A save deletes the recovery copy's XML.** It is the last `SoundXml`, which comes about 1 s after an edit, so it can
  be older than the save: `markSaved` deletes it, and a restart or a launch opens the saved file itself until the next
  edit's `SoundXml` writes a new copy. (G24)
- **Known limit: a save the Engine wrote but never answered isn't an own file.** If the Engine writes the file and
  restarts before `SoundSaved`, the file doesn't join the own-files list, and a later Save as to that name is refused
  as a file the app didn't save (Save as to another name still works). (G24)
- **A save ends Send to Deluge's "Sent".** The Deluge holds the file as it was before the save, so
  `SoundSaving.handleSaved` calls `DelugeSend.fileSaved()`; a send under way when the save lands doesn't show as Sent
  either (its file changed under it). (G24)
- **A small Setup pad has no room for Edit.** At 640 × 560 the pads' header line overflowed with the Edit and clear
  buttons beside it. A pad shows Edit only when it is at least 150 wide (full height) or 180 (shorter); the Audition
  panel's Edit (`setup-audition-edit`) covers the selected channel. (G24)

- **A cable's GUI key is the Engine's error name.** `cableKey` gives `source->destination`, and
  `source->destination[depthOf]` for a cable on another cable's amount: the text E42's `cableText` puts in
  `EditError.name`, and the name the cable-row Settings already have (`lfo1->cable.pitch`,
  `compressor->defaultParams.volume`). So `EditorModel.setValue` and `dragValue` take any cable key (`isCableKey`: the
  name holds `->`) and send it as `Edit.cables[]`; there is no second edit path. (G22)
- **The firmware's cable rules reach the GUI through the catalogue.** `catalogue.g.dart` carries each target's
  `refused` sources (the rules that hold whatever the state) and `cableStateRules` (the ones that depend on the sound:
  filters off, FM, ringmod, a synced LFO 1 or 3, a Kit drum's note). `catalogue/cables.dart` evaluates a state rule by
  its firmware text (`stateConditions`); a rule the GUI doesn't know fails `editor_cables_test.dart` after a pin move.
  The LFO rate rules' firmware text is the condition that *allows* the cable (`syncLevel == SYNC_LEVEL_NONE`): the
  refusal is its negation. (G22)
- **A drag never sends a cable amount of 0**, which deletes the cable: `dragValue` sends ±1 instead (the sign of the
  amount before), as E42's ramps do. The amount bar's taps and − / + skip 0 too; only Delete sends 0. A cable-row
  Setting (Vibrato) keeps G20's rule for taps: a tap at 0.00 deletes it, as the Deluge's menu at 0 does. (G22)
- **Deleting a disallowed cable kept from a file can't be undone.** The undo step makes it again, and the Engine
  refuses to make a cable the firmware disallows (spec-v2 §5.4); the status line shows the refusal, and the cable's
  refused text says so. (G22)

## The app bundle and the integration test

- **The Engine goes in by a build phase, and is signed before the bundle.** The Runner target's last phase, "Embed
  Engine" (`gui/macos/embed_engine.sh`), copies `$DELUGE_ENGINE_BUILD/deluge-engine` (default `build/release/`) to
  `Contents/MacOS/deluge-engine` and re-signs it ad hoc with an identifier (`codesign --force --sign - --identifier
  com.gismya.delugeEngine.engine`; the linker's signature carries only a hash-named one) before Xcode seals the bundle
  (`codesign --verify --strict` on the bundle passes).
  Without an Engine build the phase warns and the app builds with none ("Engine binary not found"); `check.py`'s gui
  step builds that way on purpose, with an empty `DELUGE_ENGINE_BUILD`. (G5, T1)
- **The Engine links Homebrew's libprotobuf and abseil dylibs,** so the bundle runs on the Mac that built it (spec §12:
  not distributed). (G5)
- **The macOS embedder passes the app's arguments to `main()`.** `FlutterDartProject.dartEntrypointArguments` defaults
  to the process arguments without the binary name, so `"Deluge Engine.app/Contents/MacOS/Deluge Engine" --audio null`
  reaches `main.dart`. `open` drops the environment (use `open --env`, see AGENTS.md), so `tools/run_app.py` runs the
  executable directly. (G5)
- **Killing the app kills the Engine.** serve serves one client and exits when its socket closes. `run_app.py` still
  records the app's child pids and kills any left after it. (G5)
- **The integration test runs in the live binding.** `flutter test integration_test -d macos` builds the Debug bundle
  and starts it with the test's `main`. Waits are loops of `tester.pump(100 ms)` with a deadline and a failure message
  carrying the model's status and the Engine's stderr tail. The card comes in as `--dart-define=DELUGE_E2E_CARD=…`
  (built by `cc0_card.make_card`, with the FX song fixture); state, Renders and the card cache go to a temp folder.
  "Failed to foreground app; open returned 1" in the log is harmless. (G5, G15)
- **The test checks the Engine is the bundle's.** It expects `resolveExecutablePath()` beside
  `Platform.resolvedExecutable` unless `DELUGE_ENGINE_BIN` is set, which `check.py --only gui-e2e` unsets. gui-e2e
  builds `build/release` itself before it embeds it, so it never embeds a stale Engine; afterwards check.py kills and
  reports any Engine still running from the Debug bundle. (G5, T1)
- **The integration test pins its layout and its inputs.** It sets `binding.setSurfaceSize(1024 × 640)` and presses
  the keyboard's lowest key, so the screen size doesn't decide what's shown; it passes `--no-midi` (a controller on the
  Mac would light pads); and it copies the CC0 card to a second folder to change cards (a symlink is the same card).
  (G7)
