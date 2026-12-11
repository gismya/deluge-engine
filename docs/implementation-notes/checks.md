# Tests and checks (`tools/check.py`, flakes and their causes)

Part of the [implementation notes](../implementation-notes.md): the gate (`tools/check.py`), how test folders run, and
the test flakes found so far with their causes. AGENTS.md's "Checks" has the rules; this file has the traps.

## `tools/check.py`

- **A test folder without `__init__.py` is refused,** because `unittest discover -t .` can't import it and its tests
  would silently never run. (T1, E61)
- **Folders that assert real-time playback run `alone`, and heavy phases take the build lock.** Beside three other ASan
  folders on a loaded Mac, `test_live` heard a silent second. If a strict real-time test still fails late, find what
  ran beside it and put that under the lock; never loosen the test. `alone` also keeps asan's and release's `pump`
  apart, which would take each other's CoreMIDI notes. (T1)
- **A thread that raises must fail the run,** not only `StepFailed`: a missing log folder once made `--only guards`
  "pass" in 2 s with no tool tests run. (T1)
- **`--changed` counts a tool as used only by real use** (an import, `-m tools.x`, or a quoted `"tools/x"` path), not
  a docstring mention. A tool check.py's own steps use needs a `STEP_TOOLS` row, or `test_check_steps` fails. (T1)
- **No test reads `CI` or `GITHUB_ACTIONS`;** `test_check_steps` fails on one. Use `DELUGE_ENGINE_STRICT_REALTIME`.
  (T1)
- **A test file that imports `tests.` or `tools.` puts `ROOT` on `sys.path` before that import.** unittest's runs from
  the repo root have it already, but `python3 tests/<area>/test_x.py` starts with only the file's folder, so its
  `__main__` block dies on `No module named 'tests'`. (E65)

## Real-time tests

- **No test asserts a rate or a speed from wall time.** macOS wakes threads late (a VM up to ~30 ms with the CPU
  idle, longer than a 512-frame FIFO lasts; `taskpolicy -b` ~100 ms) and ASan runs slower. Timeouts are limits, not
  speeds; test rates with made-up times. (E8, E12)
- **Wait on audio time in player and pump tests, not a fixed `sleep`.** Under load the null backend falls behind the
  wall clock; `test_player.py` plays a silent WAV as a clock and waits for its Position. (E16)
- **A real-time test at the 512-frame FIFO must skip only with evidence of a late wake** (late backend wakes or a long
  `max_wait_ms`) and fail otherwise; serve's exit line tells a late wake from load. (E8, E12, T1)
- **A real-time test maps sound to the event that was pushed, not to its schedule.** `play --test-log-midi` prints
  each event's backend frame; an onset belongs to the last note-on pushed before it. A run whose every event went in
  late fails under `DELUGE_ENGINE_STRICT_REALTIME=1`. (E25, T1)

## MIDI test flakes

- **A test's MIDI sender stays open until the receiver has the bytes.** A sender that disposed its port right after
  `MIDISendEventList` lost a note-on (CoreMIDI gives no delivery receipt). Use `tests/pump/midi_sender.py`, which
  exits only when the test closes its stdin, and wait for `play: MIDI in: N bytes received`. (E24)
- **No fixed waits in `test_midi_in`:** accept whole late copies of earlier sends instead. (E24)
- **The fake Deluge can die before its suite:** see `probe --seconds` in [send.md](send.md). (T1)

## Writing sound tests

- **Pick test sounds that keep out of each other's band.** The CC0 Kit's broadband clap and ride, shifted ~1 ms by a
  command, moved a held A6's level by 1.6 dB with no Setup effect at all. Measure hit levels as RMS, not peak. (E11)
- **Compare FX renders on a plain preset.** A detuned-unison preset with a free LFO (GEN Short Sharp Dry) differed by
  up to 9 dB between two renders with the same Song FX and different histories; GEN Sine Sub agrees within 0.1 dB.
  (E36)
- **A render's silence isn't a peak of 0** (1 LSB, -138.5 dBFS): check against a level (-60 dBFS) or `peak_voices`.
  (G12)
- **A note that starts in a 0.1 s window's last ~6 ms leaves that window half loud;** allow one partial window when
  finding onsets by window peaks. (E27)
- **Finding a nondeterminism:** `tools/piece_stress.py` renders a Piece many times under load and keeps differing
  pairs; then compare per-10 ms state (`jcong`, voice count, an output hash), then per `Sound::render`. (E22)
