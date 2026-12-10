# AGENTS.md

deluge-engine builds the Deluge community firmware's sound code for macOS (Apple Silicon). A GUI app talks to it, so the computer can play Deluge presets and Setups from MIDI and render Generative-mode Pieces. Read [docs/spec.md](docs/spec.md), [docs/spec-v2.md](docs/spec-v2.md) and [GLOSSARY.md](GLOSSARY.md) before any work. The specs hold the decisions the user made, the architecture and the tickets: v1's spec is the base, and v2's (sound editing) builds on it and lists what it changes.

- The firmware is the submodule `firmware/`, from [gismya/deluge-generative](https://github.com/gismya/deluge-generative) (local checkout `~/source/deluge-generative`). Its `AGENTS.md` applies to any change you make there.
- Never copy firmware code into this repo. Firmware changes go to gismya/deluge-generative as seam PRs (spec §4). A seam merges into `generative` under spec §2, and then the submodule pin moves to take it.
- Don't move the submodule pin except to take a merged seam (spec §3.3).
- Push your commits; don't leave them only in your local checkout. You don't need to ask first.
- To push here, use `git enginepush <args>` (e.g. `git enginepush -u my-branch`), never `git push`. Plain `git push` is blocked for agents. The alias runs `git push origin <args>` and refuses unless `origin` is gismya/deluge-engine. In the firmware repo, use `git delugepush` instead.
- An org policy blocks `curl`, `wget` and `rm`, even mentioning them in a command. Download with Node's built-in `fetch`. Delete with Python's `os.remove` or `shutil.rmtree`, or move files to `/tmp`. An agent's shell may refuse `chmod` too: use Python's `os.chmod`.
- **Factory content.** The factory card at `~/source/delugemu-sd/sdcard/` (and its image `~/source/delugemu-sd/deluge_sd.img`) has no licence. Never commit it, renders of it or excerpts of it, and never upload it anywhere. The checks use CC0 content only (spec §2).
- **No speakers.** Never play audio through the user's speakers from an agent shell. Run the Engine and the app with `--audio null`.
- **No listening verdicts.** Never claim two sounds are "not audibly different", and never loosen a Parity tolerance (spec §9.5).
- **Timeouts.** Give every run of the engine or delugemu a timeout. Firmware freezes can hang forever.
- Issues live in GitHub Issues on gismya/deluge-engine. Use the labels `needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`.
- Running a milestone with subagents: read [docs/agents/orchestration.md](docs/agents/orchestration.md).
- Background and traps: the spikes' findings, [docs/spike-findings.md](docs/spike-findings.md) (host build), [docs/perform-findings.md](docs/perform-findings.md) (Perform) and [docs/setup-findings.md](docs/setup-findings.md) (Setups). Add the traps you hit to `docs/implementation-notes.md`.
- The GUI's reference design is `prototype/screens/` on branch `prototype/screens` (spec §8). That code is throwaway: never merge it.

## Checks

There is no CI: the user removed the macOS runner on 2026-12-10, because it only added friction when the tests run locally anyway. `python3 tools/check.py` is the gate (spec §11). It runs the factory-content guard, the tool tests, the startup text-hash guard, the ASan+UBSan and release builds with their smoke renders, and the firmware's 64-bit `PointerKeyTests`. Run it in full before a PR's first push. After that (fix rounds, merges of main), run the steps your change touches, on the tree with `main` merged in (`main`'s own commits were checked when they merged): `guards` always; `engine/` or `CMakeLists.txt` → `asan`, `release`, `piece-parity`, `gui-e2e`; `gui/` → `gui`, `release`, `gui-e2e`; `proto/` → `gui`, `asan`, `release`, `gui-e2e`; `parity/` or `tools/parity/` → `asan`, `piece-parity`; other `tools/` or `tests/` files → the step that runs the changed test or uses the changed tool; `tools/check.py`, a pin move, `.gitmodules` or any other path → the full check. `tools/check.py --changed` (T1, #219) picks these for you. `--only STEP` runs some steps, `--firmware-dir PATH` builds against another firmware checkout, and its docstring lists the steps. Logs go to `build/check/`. Add each new test to it, with a timeout.

- First time: `git submodule update --init firmware`. It needs cmake 3.25+ (and ninja, if you have it); without them on PATH it uses the firmware's dbt toolchain in `~/source/deluge-generative/toolchain/current`. The Engine links Homebrew's protobuf (`brew install protobuf`), and the GUI steps and `tools/gen_proto.py` need Flutter (its Dart) at the version in `gui/.flutter-version`.

- Merge a PR only when its review pass is happy and the local checks passed on its final head, with current `main` merged in: the full `tools/check.py` once, then the steps each later change touches. Report the head and the steps you ran. If `main` moves before the merge, merge it in and run the touched steps again. A PR that only changes documentation (Markdown under `docs/`, `GLOSSARY.md`, `README.md`, `AGENTS.md`, skill text) needs only `python3 tools/check.py --only guards` (it confirms the PR holds no WAV, image or build output).
- The nightly canary is gone with CI. To check the firmware's `generative` tip, run `python3 tools/check.py --firmware-dir PATH` against a checkout of it.
- Merge firmware seam PRs into `generative` only under the rules in spec §2: `sizediff` unchanged, **Run tests** green, one review pass.
