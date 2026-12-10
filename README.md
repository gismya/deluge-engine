# deluge-engine

The Deluge community firmware's sound code, built for macOS, with an app to drive it. It uses the firmware's own code, so a preset sounds as it does on the Deluge.

The app, Deluge Engine, does two things:

- **Pieces.** Pick a Generative-mode genre and a Seed, and the app renders the Piece to a WAV. Change the sound on one Part or drum lane and render again, then play the two Renders, A and B, and switch between them at the same point to hear what the change did. The Timeline tab shows each Part's notes across the Piece's Sections. Each Render shows its peak voice count, so you can see when a Piece would cull voices on the Deluge.
- **Setups.** Bind Synth and Kit presets to MIDI channels and play them from a MIDI keyboard or a DAW, several at once, as a rack of Deluges would.

It is work in progress: [docs/spec.md](docs/spec.md) is the plan, and the GitHub issues track what's left.

## Build and run

On an Apple Silicon Mac with:

- Xcode 26.6 or newer (the firmware needs Apple clang 21),
- [Homebrew](https://brew.sh) `cmake` (3.25+), `ninja` and `protobuf`: `brew install cmake ninja protobuf`,
- [Flutter](https://docs.flutter.dev/get-started/install/macos) 3.50.1 (the version in `gui/.flutter-version`),

run:

```
git submodule update --init firmware
python3 tools/run_app.py
```

That builds the Engine (`build/release/deluge-engine`), builds the app with the Engine inside it, and starts it. The first build takes a few minutes. The app is `gui/build/macos/Build/Products/Release/Deluge Engine.app`: open it from Finder next time, or run `python3 tools/run_app.py --no-build`.

Options:

- `--audio null`: the Engine plays into a null output, so you hear nothing. Use it to try the app without sound, and always in scripts and agents.
- `--fake`: the app runs on fake data with no Engine (fake preset names, silent Renders).
- `--timeout S`: quit the app after S seconds.

Without `--audio null` the Engine plays on the system's default output. The app's Setup screen picks another output and the MIDI inputs.

## Playing a Setup

1. Choose **Setup** in the top bar. The 16 pads are the 16 MIDI channels.
2. Tap a pad, then pick a preset in the picker beside the pads: the pad shows it, and the Engine loads it on that channel. The picker plays each preset you pick; a row's ▶ plays it without binding it. A pad whose preset didn't load turns red and says why. Its × clears it.
3. Play the selected pad's channel on the audition keyboard under the pads, or from a MIDI keyboard or DAW on that channel. The pad lights when MIDI reaches it, and the top bar shows the voice count.
4. The menus above the pads choose the audio output and the MIDI input (every input, or one). The Engine also offers a virtual MIDI input, "Deluge Engine", for a DAW on this Mac.
5. **Song FX**, beside the Setup's title, chooses the Setup's FX song: one of the card's songs (`SONGS/`), whose Song FX (reverb, delay, EQ, master compressor and the rest) and tempo every channel plays under. Nothing else of the song plays. "None" is the blank song's. A song that can't be read turns the control red and says why; the channels play on under the blank song's Song FX.

The app saves the Setup. If the Engine freezes or quits, the app restarts it and loads the card and the Setup again; after 3 freezes in a minute it stops and offers a Restart button. Choosing another card folder restarts the Engine too, because the firmware starts once per process: the app does that by itself and loads the new card and your Setup.

## The card folder

On first start the app asks for a **card folder**: a folder laid out like a Deluge SD card, with `SYNTHS`, `KITS` and `SAMPLES` in it. A copy of your Deluge's card is the usual choice. The Engine reads presets and samples from it and lists the genres' Sound Palettes from what it finds there. It doesn't change the folder: it builds a disk image of it (FAT32, as the Deluge reads its card) under `~/Library/Caches/deluge-engine/cards/`, about 2 GB on paper and much less on disk, and refreshes the image when the folder changes.

The firmware's `firmware/pack/` folder is a small card folder too: the Generative pack's sounds. On it, a Part whose sound only the factory card has plays nothing, and the Render lists the missing sounds as warnings.

The app keeps its documents (card folder, Setup, Pieces, settings) in `~/Library/Application Support/deluge-engine/state.json`, and its Renders in `~/Library/Caches/deluge-engine/renders/`. Renders you don't keep or export are deleted when you quit.

## Unsigned and local

The app is built on your Mac, for your Mac. It isn't distributed, so it has no Developer ID signature and isn't notarised. The build signs it ad hoc (`codesign -s -`), which Apple Silicon needs to run it, and macOS runs an app you built yourself without asking. Copied to another Mac it would need Gatekeeper's "Open Anyway", and the Engine links Homebrew's protobuf and abseil libraries, which that Mac would need too. App Sandbox is off, so the app can read any card folder and start the Engine.

## For developers

- `python3 tools/check.py` runs every check (the guards, the GUI's tests, the ASan and release builds with their tests, the GUI's integration test against the real Engine) and is the merge gate; there is no CI. `--only STEP` runs some steps; its docstring lists them.
- `build/release/deluge-engine render` renders notes or a MIDI file on a preset to a 24-bit WAV, for example `build/release/deluge-engine render --card firmware/pack --preset "SYNTHS/GENERATIVE/GEN Sine Sub.XML" --notes "C4:1.0" --out out.wav --audio null`. `deluge-engine outputs` lists the audio outputs.
- `deluge-engine roll --card FOLDER --template pad --roll 7 --out pad.xml --json` makes a Starting sound from a built-in template (`templates/`, spec-v2 §8). After editing a template, `python3 tools/templates.py` checks it and regenerates the Engine's table.
- The GUI is Flutter, in `gui/`; `flutter run -d macos --dart-entrypoint-args=--fake` runs it on fake data. The protocol between the app and the Engine is `proto/engine.proto` (spec §7).
- [AGENTS.md](AGENTS.md) holds the rules for agents working here, [docs/implementation-notes.md](docs/implementation-notes.md) the traps found so far.

The firmware comes from [gismya/deluge-generative](https://github.com/gismya/deluge-generative), a fork of the [Deluge community firmware](https://github.com/SynthstromAudible/DelugeFirmware). GPL-3.0.
