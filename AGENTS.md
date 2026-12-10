# AGENTS.md

deluge-engine builds the Deluge community firmware's sound code for macOS (Apple Silicon). A GUI app talks to it, so the computer can play Deluge presets and Setups from MIDI and render Generative-mode Pieces. Read [docs/spec.md](docs/spec.md), [docs/spec-v2.md](docs/spec-v2.md) and [GLOSSARY.md](GLOSSARY.md) before any work. The specs hold the decisions the user made, the architecture and the tickets: v1's spec is the base, and v2's (sound editing) builds on it and lists what it changes.

- The firmware is the submodule `firmware/`, from [gismya/deluge-generative](https://github.com/gismya/deluge-generative) (local checkout `~/source/deluge-generative`). Its `AGENTS.md` applies to any change you make there.
- Use the firmware's own code. **A small host copy is allowed** (the user, 2026-12-10; spec-v2 §2): when the firmware has no function the Engine can call, host code may repeat tens of lines of firmware code (up to about 100 per feature), following its calls and constants exactly, if a text-hash guard like `tools/startup_guard.py` covers each function it follows, so a pin move that changes one fails the check. Name the function and the firmware commit in a comment. Anything bigger, or a change the firmware should have for itself (a bug fix, 64-bit hygiene), is a seam. Firmware changes go to gismya/deluge-generative as seam PRs (spec §4). A seam merges into `generative` under spec §2, and then the submodule pin moves to take it.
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
- Background and traps: the spikes' findings, [docs/spike-findings.md](docs/spike-findings.md) (host build), [docs/perform-findings.md](docs/perform-findings.md) (Perform) and [docs/setup-findings.md](docs/setup-findings.md) (Setups). Before working in an area, read its file under `docs/implementation-notes/` ([the index](docs/implementation-notes.md) lists them by topic). Add each trap you hit under its topic, in the matching file, with the ticket in brackets at the end (e.g. "(E22)"); don't add a section per ticket.
- The GUI's reference design is `prototype/screens/` on branch `prototype/screens` (spec §8). That code is throwaway: never merge it.

## Checks

There is no CI: the user removed the macOS runner on 2026-12-10, because it only added friction when the tests run locally anyway. `python3 tools/check.py` is the gate (spec §11). It runs the factory-content guard, the tool tests, the startup text-hash guard, the GUI's tests and build, the ASan+UBSan and release builds with their test folders, the GUI's integration test, Piece Parity, and the firmware's 64-bit `PointerKeyTests`. Its docstring lists the steps. Logs go to `build/check/`, one per test folder, with a summary at the end.

- Run it in full before a PR's first push, under the shared lock.
- After that (fix rounds, merges of main), run `python3 tools/check.py --changed` on the tree with current `main` merged in. It runs the steps your branch's own changes touch (`git diff origin/main...HEAD`; `main`'s own commits were checked when they merged), and prints which and why. Its map:
  - `guards`: always. Docs (`docs/`, `*.md`) need nothing more;
  - `engine/` or `CMakeLists.txt` → `asan`, `release`, `piece-parity`, `gui-e2e`;
  - `gui/` → `gui`, `release`, `gui-e2e`;
  - `proto/` → `gui`, `asan`, `release`, `gui-e2e`;
  - `parity/` or `tools/parity/` → `asan`, `piece-parity`;
  - other `tools/` or `tests/` files → the step that runs the changed test or uses the changed tool (a tool check.py's own steps use has a row in its `STEP_TOOLS` table; add one when check.py starts using a tool);
  - `tools/check.py`, a pin move, `.gitmodules`, `--firmware-dir`, or any other path → everything.
- check.py prints HEAD (report it with the steps you ran) and checks what is committed: it refuses modified or untracked files, or the firmware off its pin. `--allow-dirty` lets you iterate on uncommitted changes; a gate run must not use it. The gui steps refuse a Flutter other than `gui/.flutter-version`'s (`brew upgrade` would move the goldens), and asan and release log the compiler's version (`build/check/<suite>-compiler.log`).
- `--only STEP` runs the steps you name. Its docstring lists the steps. `--firmware-dir PATH` builds against another firmware checkout. `--serial` runs one step and one test folder at a time, as before T1.
- Steps and test folders run side by side, at most 4 test folders at once (`--test-jobs`).
- `check.py` finds the test folders itself. A new `tests/<area>/` folder with an `__init__.py` and `test_*.py` files runs in the asan and release steps with no edit to `check.py`. The `SPECIAL_FOLDERS` table in `check.py` lists the few folders that run another way. A folder whose tests assert realtime playback (no underrun, notes on time) needs an `alone` row there, so that no other folder and no build runs beside it. Give each new test a timeout. check.py sets `DELUGE_ENGINE_STRICT_REALTIME=1`: a real-time test whose every run went in late must fail under it, not skip.

- **`DELUGE_ENGINE_NO_DELUGE_MIDI=1` keeps the Engine away from a real Deluge.** With it set, `serve` has no CoreMIDI route to a Deluge (no `send_to_deluge`; only `--deluge-udp` gives one), and `deluge-engine send` without `--deluge-udp` exits 2. `tools/check.py` sets it for every step (the gui-e2e app inherits it), and `tools/engine_client.py` sets it for every Engine it starts. Set it yourself whenever an agent starts an Engine by hand: from a test or an agent shell, and also when it launches the GUI app (the run skill, a preview, `flutter run`, `open`), since the app's Engine inherits the app's environment. (`open` passes no environment to the app: use `open --env DELUGE_ENGINE_NO_DELUGE_MIDI=1`, or run the app's binary directly with the variable set.)
- First time: `git submodule update --init firmware`. It needs cmake 3.25+ (and ninja, if you have it); without them on PATH it uses the firmware's dbt toolchain in `~/source/deluge-generative/toolchain/current`. The Engine links Homebrew's protobuf (`brew install protobuf`), and the GUI steps and `tools/gen_proto.py` need Flutter (its Dart) at the version in `gui/.flutter-version`.

- Merge a PR only when its review pass is happy and the local checks passed on its final head, with current `main` merged in: the full `tools/check.py` once, then the steps each later change touches. Report the head and the steps you ran. If `main` moves before the merge, merge it in and run the touched steps again. A PR that only changes documentation (Markdown under `docs/`, `GLOSSARY.md`, `README.md`, `AGENTS.md`, skill text) needs only `python3 tools/check.py --only guards` (it confirms the PR holds no WAV, image or build output).
- The nightly canary is gone with CI. To check the firmware's `generative` tip, run `python3 tools/check.py --firmware-dir PATH` against a checkout of it.
- Merge firmware seam PRs into `generative` only under the rules in spec §2: `sizediff` unchanged, **Run tests** green, one review pass.
