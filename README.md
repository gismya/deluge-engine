# deluge-engine

The Deluge community firmware's sound code, built for macOS, with an app to drive it. It uses the firmware's own code, so a preset sounds as it does on the Deluge.

The app, Deluge Engine, does two things:

- **Pieces.** Pick a Generative-mode genre and a Seed, and the app renders the Piece to a WAV. Change the sound on one Part or drum lane and render again, then play the two Renders, A and B, and switch between them at the same point to hear what the change did. The Timeline tab shows each Part's notes across the Piece's Sections. Each Render shows its peak voice count, so you can see when a Piece would cull voices on the Deluge.
- **Setups.** Bind Synth and Kit presets to MIDI channels and play them from a MIDI keyboard or a DAW, several at once, as a rack of Deluges would. The Setup screen is built, but the Engine doesn't play Setups yet: that's ticket E12 (#28).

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

## The card folder

On first start the app asks for a **card folder**: a folder laid out like a Deluge SD card, with `SYNTHS`, `KITS` and `SAMPLES` in it. A copy of your Deluge's card is the usual choice. The Engine reads presets and samples from it and lists the genres' Sound Palettes from what it finds there. It doesn't change the folder: it builds a disk image of it (FAT32, as the Deluge reads its card) under `~/Library/Caches/deluge-engine/cards/`, about 2 GB on paper and much less on disk, and refreshes the image when the folder changes.

The firmware's `firmware/pack/` folder is a small card folder too: the Generative pack's sounds. On it, a Part whose sound only the factory card has plays nothing, and the Render lists the missing sounds as warnings.

The app keeps its documents (card folder, Setup, Pieces, settings) in `~/Library/Application Support/deluge-engine/state.json`, and its Renders in `~/Library/Caches/deluge-engine/renders/`. Renders you don't keep or export are deleted when you quit.

## Unsigned and local

The app is built on your Mac, for your Mac. It isn't distributed, so it has no Developer ID signature and isn't notarised. The build signs it ad hoc (`codesign -s -`), which Apple Silicon needs to run it, and macOS runs an app you built yourself without asking. Copied to another Mac it would need Gatekeeper's "Open Anyway", and the Engine links Homebrew's protobuf libraries, which that Mac would need too. App Sandbox is off, so the app can read any card folder and start the Engine.

## For developers

- `python3 tools/check.py` runs every check CI runs (the guards, the GUI's tests, the ASan and release builds with their tests, the GUI's integration test against the real Engine). `--only STEP` runs some steps; its docstring lists them.
- `build/release/deluge-engine render` renders notes or a MIDI file on a preset to a 24-bit WAV, for example `build/release/deluge-engine render --card firmware/pack --preset "SYNTHS/GENERATIVE/GEN Sine Sub.XML" --notes "C4:1.0" --out out.wav --audio null`. `deluge-engine outputs` lists the audio outputs.
- The GUI is Flutter, in `gui/`; `flutter run -d macos --dart-entrypoint-args=--fake` runs it on fake data. The protocol between the app and the Engine is `proto/engine.proto` (spec §7).
- [AGENTS.md](AGENTS.md) holds the rules for agents working here, [docs/implementation-notes.md](docs/implementation-notes.md) the traps found so far.

The firmware comes from [gismya/deluge-generative](https://github.com/gismya/deluge-generative), a fork of the [Deluge community firmware](https://github.com/SynthstromAudible/DelugeFirmware). GPL-3.0.
