# Tests and checks (`tools/check.py`, flakes and their causes)

Part of the [implementation notes](../implementation-notes.md): the gate (`tools/check.py`), how test folders run, and
the test flakes found so far with their causes. AGENTS.md's "Checks" has the rules; this file has the traps.

## `tools/check.py`

- **Test folders are found, not listed.** `check.test_folders()` takes every `tests/<area>/` holding a `test_*.py`
  and refuses one without `__init__.py` (`unittest discover -t .` can't import it, so its tests would silently never
  run). `SPECIAL_FOLDERS` is the one table of exceptions: `tools` runs in guards under the protobuf Python, split by
  module; `protocol` and `send` need the protobuf Python; `pump`, `protocol` and `setup` run `alone`. (T1, E61)
- **Folders that assert real-time playback run alone.** Beside three other ASan folders on a loaded Mac, `test_live`
  heard a silent second, so the pool runs an `alone` folder with nothing beside it, from either suite; once one is next,
  nothing else starts until it has run. It also holds the build lock, which every heavy phase outside the pool takes:
  the configures and builds (Engine, firmware tests, `flutter build macos`), `flutter analyze`, `flutter test`, gui-e2e
  and the piece-parity render. Only light work (pub get, version checks, the include check, PointerKeyTests' run) runs
  beside one. It also keeps asan's and release's `pump` apart, which would take each other's CoreMIDI notes. If a
  strict real-time test still fails late, find what ran beside it and put that under the lock; never loosen the test.
  (T1)
- **A thread that raises must fail the run.** Steps and test folders run in threads; any exception, not only
  `StepFailed`, is a failure. A missing log folder once made `--only guards` "pass" in 2 s with no tool tests run
  (`test_check_steps.UnexpectedErrorTests`). (T1)
- **`--changed` follows AGENTS.md's map** and always runs guards. A path the map doesn't name (the catalogue,
  `.gitignore`) runs everything. A tool counts as used by an Engine suite when a suite file imports it (`import x`,
  `from tools.x`, `from tools import x`), runs it (`-m tools.x`) or names it in a quoted `"tools/x"` path, directly or
  through another tool (`check.tools_used_in`); a docstring mention doesn't count. A tools/ file that isn't Python runs
  both suites. A tool check.py's own steps use runs those steps (`STEP_TOOLS`: `cc0_card` → gui-e2e, `proto_env` → both
  suites); `test_check_steps` fails when check.py uses a tool with no row. A rename counts as both paths (`git diff
  --no-renames`). check.py itself, the firmware pin and `--firmware-dir` run everything. (T1)
- **check.py checks what is committed.** It prints HEAD and refuses a dirty checkout or a firmware off its pin
  (`checkout_problems`; `--allow-dirty` to iterate). Edits inside `firmware/` make the checkout dirty
  (`--ignore-submodules=untracked`); its untracked build leftovers don't. (T1)
- **check.py looks for cmake only in the steps that need it** (`Checker.require_cmake()`), so `--only gui` runs
  without it. (G1, T1)
- **No test reads `CI` or `GITHUB_ACTIONS`.** CI is gone (#220); check.py sets `DELUGE_ENGINE_STRICT_REALTIME=1`
  instead, and `test_check_steps` fails on any test that reads either variable. (T1)

## Real-time tests

- **No test asserts a rate or a speed from nominal wall time.** Machines wake threads late (GitHub's macOS VM: up to
  ~30 ms; `taskpolicy -b`: ~100 ms) and ASan runs slower. Timeouts are limits (10-30 s), not speeds. Rates are tested
  with made-up times (`ActivityThrottle`, exact counts); the threaded MidiActivity test checks at least one, and at most
  one per 100 ms over the time it measures. A test of the SysEx hold uses a 10 s limit, checked from a time taken
  before the push. Under `taskpolicy -b` only `test_pump`'s older pull test fails (22050 frames of
  2.9 ms sleeps take over 10 s). (E12)
- **Wait on audio time in player and pump tests.** A fixed `sleep` assumes the null backend keeps up with the wall
  clock; under load it doesn't. `test_player.py` plays a silent WAV as a clock and waits for its Position; Position
  tests count per second of the file, not per wall second. (E16)
- **FIFO sizes in the tests.** `test_play`'s no-underrun test plays with a 2048-frame FIFO (46 ms), a cushion from
  GitHub's runner (it woke threads ~30 ms late with the CPU idle); `test_latency_at_the_default_fifo` plays at 512 and
  skips only with evidence of a late wake (late backend wakes or a long `max_wait_ms`), failing otherwise. `test_live`'s
  Render-beside-a-held-note test plays at the spec's 512 (0 underruns, `max_wait_ms` 5.7, `engine_load` 0.02-0.05
  locally with 16 busy processes on 12 cores beside the Render) and prints serve's exit line to tell a late wake from
  the Render's load. (E8, E12, T1)
- **A real-time test maps sound to the event that was pushed, not to its schedule.** `play --test-log-midi` prints
  each event's backend frame; the null capture's frame 0 is the backend's first, so an onset belongs to the last
  note-on pushed before it. `test_kit_notes.py`'s play variant reruns only a failing run with an event over 0.1 s late
  (up to 3 times); under `DELUGE_ENGINE_STRICT_REALTIME=1` (check.py) a test whose every run went in late fails, and
  otherwise skips with the evidence. A failing on-time run fails. (E25, T1)

## MIDI test flakes

- **A test's MIDI sender stays open until the receiver has the bytes.** A `play --midi-in` test once got the note-off
  but not the note-on: the sender disposed its port and exited straight after `MIDISendEventList`, and CoreMIDI gives no
  delivery receipt (the likeliest cause, not proven). One sender, `test_midi_in --send-stdin NAME`
  (`tests/pump/midi_sender.py`), sends a line of hex per send and exits only when the test closes its stdin. `play`
  prints `play: MIDI in: N bytes received`; the test waits for those lines and stops `play` with SIGINT. Its first
  message is a note-off for a note that isn't playing, sent every 2 s until `play` has it (the path is up), then it
  requires exactly 6 more bytes. test_live's virtual-input test uses the same sender. (E24)
- **No fixed waits in test_midi_in.** `sendUntilArrives` accepts whole late copies of earlier sends; the missing-input
  test checks that the card cache folder was never made; the 300 ms in loopback step 3 is a wait for nothing to arrive.
  (E24)
- **The fake Deluge outlived by its suite:** see `probe --seconds` in [send.md](send.md). (T1)

## Writing sound tests

- **Pick test sounds that keep out of each other's band.** The CC0 Kit's clap and ride are broadband, and a command
  shifts later hits by up to about 1 ms, so they moved a held A6's level by 1.6 dB with no Setup effect at all. The
  audition test uses pack/'s low mallet thuds and measures each hit's level as RMS (a peak picks up the held sine at
  whatever phase). Soft Synth Organ at note 45 sounds 220 Hz, whose 8th harmonic is A6, so the factory swap uses notes
  63→64. (E11)
- **Compare FX renders on a plain preset.** GEN Short Sharp Dry (2-voice detuned unison, a free LFO) differed by 1 to 9
  dB between two renders with different histories and the same Song FX; GEN Sine Sub agreed within 0.1 dB. The FX
  tests compare levels on GEN Sine Sub with `--start-sample`, and measure echoes on the CC0 Kit's sample hit, on a dB
  envelope less its 0.21 s running mean. (E36)
- **A render's silence isn't a peak of 0** (a silent `render --preset` peaked at 1 LSB, -138.5 dBFS). Check against a
  level (-60 dBFS) or `peak_voices`. (G12)
- **Find a note's onset in 0.1 s peak windows with its attack in mind.** A note that starts in a tenth's last ~6 ms
  leaves that tenth between quiet and loud; the live Piece test's rule allows one such partial tenth. (E27)
- **Finding a nondeterminism.** `tools/piece_stress.py` renders the test's Piece many times, several at once with
  optional busy processes, and keeps every pair that differs, with the first differing frame. Then compare per-10 ms
  state between a good and a bad run (the firmware's `jcong`, voice count, an output hash), then per `Sound::render`,
  to find the first Sound whose output differs. (E22)
