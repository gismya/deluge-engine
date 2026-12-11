"""Kits in the editor (E52, spec-v2 §13.1) through the Engine API: tests/edit/test_kit.cpp.

    DELUGE_ENGINE_BUILD=build/release python3 -m unittest tests/edit/test_kit.py

On CC0 content only: the card tools/cc0_card.py makes from pack/'s generated files, with the hand-written CC0 Kit of
tests/fixtures/cc0-kit. Every Engine run has a timeout and plays to no speaker.
"""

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


class KitXmlHelpers(unittest.TestCase):
    def test_split_join_and_drum_elements(self):
        r = subprocess.run([str(build_dir() / "test_kit"), "--unit-pure"], capture_output=True, text=True, timeout=60)
        self.assertEqual(r.returncode, 0, r.stderr)


class KitThroughTheEngineApi(unittest.TestCase):
    def test_open_edit_edit_kit_notes_and_rewrite(self):
        with tempfile.TemporaryDirectory() as tmp:
            card = Path(tmp) / "card"
            cc0_card.make_card(PACK, card, extras=[KIT_FIXTURE])
            r = subprocess.run([str(build_dir() / "test_kit"), "--engine", str(card), tmp], capture_output=True,
                               text=True, timeout=TEST_TIMEOUT_S)
            self.assertEqual(r.returncode, 0, r.stdout + r.stderr[-6000:])
            self.assertIn("kit tests: 0 failure(s)", r.stderr)


if __name__ == "__main__":
    unittest.main()
