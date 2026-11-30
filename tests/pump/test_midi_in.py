"""MIDI input (E9, spec §3.8): the CoreMIDI backend, the input list, and `deluge-engine play --midi-in`.

    DELUGE_ENGINE_BUILD=build/release python3 -m unittest tests/pump/test_midi_in.py

The CoreMIDI tests skip, saying why, where CoreMIDI can't be reached (a CI runner without a MIDI server). Every test
uses a virtual input name of its own, so runs on one Mac (asan and release, other worktrees) don't hear each other.
Never a real device: `--audio null` (AGENTS.md). CC0 content only: the firmware's pack/ (spec §2). Every run has a
timeout.
"""

import os
import subprocess
import tempfile
import time
import unittest
import uuid
import wave
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
FIRMWARE = Path(os.environ.get("DELUGE_FIRMWARE_DIR", ROOT / "firmware"))
PACK = FIRMWARE / "pack"
PRESET = "SYNTHS/GENERATIVE/GEN Sine Sub.XML"  # CC0 (firmware/pack/LICENSES.md)
TIMEOUT_S = 60
SILENCE_24 = 16


def build_dir():
    return Path(os.environ.get("DELUGE_ENGINE_BUILD", ROOT / "build/release"))


def run(binary, *args, timeout=TIMEOUT_S):
    return subprocess.run([str(build_dir() / binary), *map(str, args)], capture_output=True, text=True,
                          timeout=timeout)


def skip_if_no_coremidi(output):
    for line in output.splitlines():
        if line.startswith("SKIP"):
            raise unittest.SkipTest(line)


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
        """Another app sends a note to `play --midi-in all`'s virtual input: the preset sounds in the null capture."""
        tmp = Path(self.tmp.name)
        name = f"deluge-engine test play {uuid.uuid4().hex[:8]}"
        out, err_path = tmp / "midi-in.wav", tmp / "midi-in.err"
        with open(err_path, "w") as err:
            proc = subprocess.Popen([str(build_dir() / "deluge-engine"), "play", "--card", str(PACK), "--card-cache",
                                     str(self.cache), "--audio", "null", "--preset", PRESET, "--midi-in", "all",
                                     "--midi-virtual-name", name, "--capture", str(out), "--fifo", "2048",
                                     "--seconds", "3"], stdout=subprocess.DEVNULL, stderr=err)
        try:
            deadline = time.monotonic() + 30
            while "ready;" not in err_path.read_text() and proc.poll() is None and time.monotonic() < deadline:
                time.sleep(0.05)
            text = err_path.read_text()
            if "play: MIDI input:" in text:
                raise unittest.SkipTest(f"CoreMIDI can't be reached here: {text.strip()}")
            self.assertIn(f"virtual input '{name}' ready", text)
            on = run("test_midi_in", "--send", name, "90", "3C", "64")
            self.assertEqual(on.returncode, 0, on.stdout + on.stderr)
            time.sleep(0.8)
            off = run("test_midi_in", "--send", name, "80", "3C", "00")
            self.assertEqual(off.returncode, 0, off.stdout + off.stderr)
            rc = proc.wait(timeout=TIMEOUT_S)
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.wait()
        text = err_path.read_text()
        self.assertEqual(rc, 0, text)
        self.assertIn("midi_in received=6 dropped=0", text)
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
        t0 = time.monotonic()
        r = self.play("--preset", PRESET, "--midi-in", "deluge-engine test: no such input", "--seconds", "1")
        if "play: MIDI input:" in r.stderr:
            raise unittest.SkipTest(f"CoreMIDI can't be reached here: {r.stderr.strip()}")
        self.assertEqual(r.returncode, 1, r.stderr)
        self.assertIn("no MIDI input named 'deluge-engine test: no such input'; the inputs are:", r.stderr)
        self.assertLess(time.monotonic() - t0, 10)


if __name__ == "__main__":
    unittest.main()
