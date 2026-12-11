"""Samples in the editor (E53, spec-v2 §13.2) through the Engine API: tests/edit/test_sample.cpp.

An oscillator's file (`osc<n>.fileName`, loaded as the sample browser loads one) and its four markers (the LoopPoint
route), in a Synth and a Kit drum; undo from the replies; the re-save byte for byte; a multisample read-only.

    DELUGE_ENGINE_BUILD=build/release python3 -m unittest tests/edit/test_sample.py

On CC0 content only: the card tools/cc0_card.py makes from pack/'s generated files, with the hand-written CC0 Kit of
tests/fixtures/cc0-kit, and one of those drums copied as SAMPLES/TEST/GEN Kick 1.wav (the browser sends a "kick" to the
sidechain). Every Engine run has a timeout and plays to no speaker.
"""

import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))  # run as a script too: `tests` and `tools` import from the repo root
sys.path.insert(0, str(ROOT / "tools"))
import cc0_card  # noqa: E402
from tests.helpers import build_dir  # noqa: E402

PACK = ROOT / "firmware" / "pack"
KIT_FIXTURE = ROOT / "tests" / "fixtures" / "cc0-kit"
TEST_TIMEOUT_S = 300


def make_card(card: Path):
    cc0_card.make_card(PACK, card, extras=[KIT_FIXTURE])
    kick = card / "SAMPLES" / "TEST" / "GEN Kick 1.wav"
    kick.parent.mkdir(parents=True)
    shutil.copyfile(card / "SAMPLES" / "DRUMS" / "Block" / "GEN Wood 1.wav", kick)


class SamplesThroughTheEngineApi(unittest.TestCase):
    def test_files_markers_undo_and_resave(self):
        with tempfile.TemporaryDirectory() as tmp:
            card = Path(tmp) / "card"
            make_card(card)
            r = subprocess.run([str(build_dir() / "test_sample"), "--engine", str(card), tmp], capture_output=True,
                               text=True, timeout=TEST_TIMEOUT_S)
            self.assertEqual(r.returncode, 0, r.stdout + r.stderr[-6000:])
            self.assertIn("sample tests: 0 failure(s)", r.stderr)


if __name__ == "__main__":
    unittest.main()
