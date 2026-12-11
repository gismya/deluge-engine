"""MIDI input (E9, spec §3.8): the CoreMIDI backend, the input list, and `deluge-engine play --midi-in`.

    DELUGE_ENGINE_BUILD=build/release python3 -m unittest tests/pump/test_midi_in.py

The CoreMIDI tests skip, saying why, where CoreMIDI can't be reached (a CI runner without a MIDI server). Every test
uses a virtual input name of its own, so runs on one Mac (asan and release, other worktrees) don't hear each other.
Never a real device: `--audio null` (AGENTS.md). CC0 content only: the firmware's pack/ (spec §2). Every run has a
timeout.
"""

import os
import re
import signal
import subprocess
import sys
import tempfile
import time
import unittest
import uuid
import wave
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))  # run as a script too: `tests` and `tools` import from the repo root
from tests.helpers import build_dir  # noqa: E402
from tests.pump.midi_sender import MidiSender  # noqa: E402

FIRMWARE = Path(os.environ.get("DELUGE_FIRMWARE_DIR", ROOT / "firmware"))
PACK = FIRMWARE / "pack"
PRESET = "SYNTHS/GENERATIVE/GEN Sine Sub.XML"  # CC0 (firmware/pack/LICENSES.md)
TIMEOUT_S = 60
SILENCE_24 = 16


def run(binary, *args, timeout=TIMEOUT_S):
    return subprocess.run([str(build_dir() / binary), *map(str, args)], capture_output=True, text=True,
                          timeout=timeout)


def skip_if_no_coremidi(output):
    for line in output.splitlines():
        if line.startswith("SKIP"):
            raise unittest.SkipTest(line)


def midi_in_count(text):
    """The last "play: MIDI in: N bytes received" count in play's stderr, or None before any byte."""
    counts = re.findall(r"^play: MIDI in: (\d+) bytes received$", text, re.M)
    return int(counts[-1]) if counts else None


def wait_for_text(path, proc, done, timeout=TIMEOUT_S, fail=True):
    """Reads `path` (play's stderr) until `done(text)` holds; returns the text. Past the deadline, or once play has
    exited, fails the test (or returns the text if `fail` is False)."""
    deadline = time.monotonic() + timeout
    while True:
        text = path.read_text()
        try:
            if done(text):
                return text
        except TypeError:  # a count compared before there is one
            pass
        if proc.poll() is not None or time.monotonic() >= deadline:
            if fail:
                raise AssertionError(f"play's stderr never got there in {timeout} s (exit {proc.poll()}): {text}")
            return text
        time.sleep(0.02)


def read_wav24(path):
    with wave.open(str(path), "rb") as w:
        raw = w.readframes(w.getnframes())
    samples = [int.from_bytes(raw[i:i + 3], "little", signed=True) for i in range(0, len(raw), 3)]
    return samples[0::2], samples[1::2]


class MidiInUnitTests(unittest.TestCase):
    def test_unit_suite(self):
        """`--midi-in` parsing, selection matching, the list tracker, UMP to MIDI 1.0, the receiving end."""
        r = run("test_midi_in", "--unit")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("all passed", r.stdout)


class CoreMidiTests(unittest.TestCase):
    def test_input_list(self):
        r = run("test_midi_in", "--list")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        skip_if_no_coremidi(r.stdout)
        self.assertRegex(r.stdout, r"\d+ inputs")

    def test_midi_inputs_command_lists_name_and_id(self):
        r = run("deluge-engine", "midi-inputs")
        if r.returncode == 1 and "midi-inputs:" in r.stderr:
            raise unittest.SkipTest(f"CoreMIDI can't be reached here: {r.stderr.strip()}")
        self.assertEqual(r.returncode, 0, r.stderr)
        ids = set()
        for line in filter(None, r.stdout.splitlines()):
            name, uid = line.split("\t")
            self.assertTrue(name, line)
            self.assertNotIn(uid, ids)
            ids.add(uid)
            int(uid)

    def test_loopback_through_the_virtual_input_and_a_new_source(self):
        """The ticket's loopback: a client sends to the virtual input and the bytes reach the pump's engine side; a
        source that appears is listed by the change callback, connected by `all`, and its bytes arrive; a selection
        connects and disconnects it."""
        r = run("test_midi_in", "--loopback")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        skip_if_no_coremidi(r.stdout)
        self.assertIn("loopback ok", r.stdout)


class PlayMidiInTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        cls.cache = Path(cls.tmp.name) / "cache"

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def play(self, *args, timeout=TIMEOUT_S):
        return subprocess.run([str(build_dir() / "deluge-engine"), "play", "--card", str(PACK), "--card-cache",
                               str(self.cache), "--audio", "null", *map(str, args)],
                              capture_output=True, text=True, timeout=timeout)

    def test_a_note_sent_to_the_virtual_input_plays_the_preset(self):
        """Another app sends a note to `play --midi-in all`'s virtual input: the preset sounds in the null capture.

        No step depends on how fast the runner is (E24): play runs until the test stops it, the sender stays open, and
        each wait is for play's own "N bytes received" line, with a deadline. The first message is a note-off for a note
        that isn't playing, sent again every 2 s until play has it: the path from the sender to the virtual input is up.
        Then the 6 bytes of the note-on and note-off must arrive, and nothing else but late copies of that probe."""
        tmp = Path(self.tmp.name)
        name = f"deluge-engine test play {uuid.uuid4().hex[:8]}"
        out, err_path = tmp / "midi-in.wav", tmp / "midi-in.err"
        with open(err_path, "w") as err:
            proc = subprocess.Popen([str(build_dir() / "deluge-engine"), "play", "--card", str(PACK), "--card-cache",
                                     str(self.cache), "--audio", "null", "--preset", PRESET, "--midi-in", "all",
                                     "--midi-virtual-name", name, "--capture", str(out), "--fifo", "2048"],
                                    stdout=subprocess.DEVNULL, stderr=err)
        try:
            text = wait_for_text(err_path, proc, lambda t: "ready;" in t or "play: MIDI input:" in t)
            if "play: MIDI input:" in text:
                raise unittest.SkipTest(f"CoreMIDI can't be reached here: {text.strip()}")
            self.assertIn(f"virtual input '{name}' ready", text)
            with MidiSender(build_dir(), name) as sender:
                connected, probes, connect_deadline = None, 0, time.monotonic() + TIMEOUT_S
                while connected is None:
                    self.assertLess(time.monotonic(), connect_deadline, "play never got the first message")
                    sender.send("80 3C 00")
                    probes += 1
                    text = wait_for_text(err_path, proc, lambda t: midi_in_count(t) is not None, timeout=2,
                                         fail=False)
                    if proc.poll() is not None:
                        self.fail(f"play exited ({proc.returncode}) before it got the first message: {text}")
                    connected = midi_in_count(text)
                sender.send("90 3C 64")
                wait_for_text(err_path, proc, lambda t: midi_in_count(t) >= connected + 3)
                time.sleep(0.8)  # how long the note is held, not a wait for anything
                sender.send("80 3C 00")
                wait_for_text(err_path, proc, lambda t: midi_in_count(t) >= connected + 6)
            proc.send_signal(signal.SIGINT)
            rc = proc.wait(timeout=TIMEOUT_S)
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.wait()
        text = err_path.read_text()
        self.assertEqual(rc, 0, text)
        # A probe that took over 2 s without being lost lands later: up to 3 bytes per probe sent beyond what play
        # had counted when the test went on. The note's 6 bytes come on top (peak_voices and the capture show it
        # played).
        final = re.search(r"midi_in received=(\d+) dropped=0", text)
        self.assertIsNotNone(final, text)
        probe_bytes = int(final.group(1)) - 6
        self.assertEqual(probe_bytes % 3, 0, text)
        self.assertGreaterEqual(probe_bytes, connected, text)
        self.assertLessEqual(probe_bytes, 3 * probes, text)
        self.assertRegex(text, r"midi_dropped=0 ")
        self.assertRegex(text, r"peak_voices=[1-9]")
        left, right = read_wav24(out)
        peak = max(max(map(abs, left)), max(map(abs, right)))
        self.assertGreater(peak, 1 << 16, "the capture is silent or too quiet to be the preset")

    def test_options(self):
        cases = [
            (["--preset", PRESET, "--midi-in", "all", "--notes", "60:0.1"], 2, "not both"),
            (["--preset", PRESET, "--midi-in", ""], 2, "--midi-in"),
            (["--preset", PRESET, "--midi-in", "all", "--midi-in", "x"], 2, "--midi-in all"),
            (["--preset", PRESET, "--midi-in", "x", "--midi-in", "all"], 2, "--midi-in all"),
            (["--preset", PRESET, "--midi-in"], 2, "needs a value"),
        ]
        for args, code, needle in cases:
            r = self.play(*args)
            self.assertEqual(r.returncode, code, (args, r.stderr))
            self.assertIn(needle, r.stderr, args)

    def test_an_input_that_isnt_there_fails_before_boot(self):
        """Before boot: the card image is never built (its cache folder isn't even made). No timing (E24)."""
        cache = Path(self.tmp.name) / "cache-missing-input"
        r = subprocess.run([str(build_dir() / "deluge-engine"), "play", "--card", str(PACK), "--card-cache", str(cache),
                            "--audio", "null", "--preset", PRESET, "--midi-in", "deluge-engine test: no such input",
                            "--seconds", "1"], capture_output=True, text=True, timeout=TIMEOUT_S)
        if "play: MIDI input:" in r.stderr:
            raise unittest.SkipTest(f"CoreMIDI can't be reached here: {r.stderr.strip()}")
        self.assertEqual(r.returncode, 1, r.stderr)
        self.assertIn("no MIDI input named 'deluge-engine test: no such input'; the inputs are:", r.stderr)
        self.assertFalse(cache.exists(), "play built the card image before it checked the inputs")

if __name__ == "__main__":
    unittest.main()
