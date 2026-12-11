"""The Deluge's MIDI port (E61, spec-v2 §7.1): port picking by name, SysEx <-> UMP SysEx7, the reply inbox, and the
CoreMIDI link through a loopback of virtual endpoints the test makes (never a hardware port, never a real Deluge).

    DELUGE_ENGINE_BUILD=build/release python3 -m unittest tests/pump/test_deluge_midi.py

The loopback skips, saying why, where CoreMIDI can't be reached (a CI runner without a MIDI server). Every run has a
timeout.
"""

import subprocess
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))  # run as a script too: `tests` and `tools` import from the repo root
from tests.helpers import build_dir  # noqa: E402

TIMEOUT_S = 60


def binary():
    return build_dir() / "test_deluge_midi"


class DelugeMidiTests(unittest.TestCase):
    def run_mode(self, mode):
        if not binary().exists():
            self.skipTest(f"no {binary()}")
        r = subprocess.run([str(binary()), mode], capture_output=True, text=True, timeout=TIMEOUT_S)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        if r.stdout.startswith("SKIP:"):
            self.skipTest(r.stdout.strip())
        return r.stdout

    def test_unit(self):
        self.assertIn("all passed", self.run_mode("--unit"))

    def test_coremidi_loopback(self):
        self.assertIn("loopback passed", self.run_mode("--loopback"))


if __name__ == "__main__":
    unittest.main()
