"""tools/dx7_card.py and the CC0 DX7 test card it writes (E20)."""

import re
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))  # run as a script too: `tests` and `tools` import from the repo root
from tools import dx7_card  # noqa: E402


class Dx7CardTests(unittest.TestCase):
    def test_the_committed_card_is_what_the_script_writes(self):
        self.assertEqual(dx7_card.check(), [], "run python3 tools/dx7_card.py and commit what changed")

    def test_check_finds_a_changed_and_a_stray_file(self):
        with tempfile.TemporaryDirectory() as d:
            card = Path(d)
            for path, text in dx7_card.files().items():
                (card / path).parent.mkdir(parents=True, exist_ok=True)
                (card / path).write_text(text)
            self.assertEqual(dx7_card.check(card), [])
            first = f"{dx7_card.FOLDER}/{dx7_card.PATCHES[0].name}.XML"
            (card / first).write_text("changed")
            (card / "SYNTHS/stray.XML").write_text("x")
            problems = dx7_card.check(card)
            self.assertEqual(len(problems), 2, problems)

    def test_each_preset_holds_a_156_byte_dx7_patch(self):
        for patch in dx7_card.PATCHES:
            text = dx7_card.xml(patch)
            m = re.search(r'<osc1 type="dx7" dx7patch="([0-9A-F]+)"', text)
            self.assertIsNotNone(m, patch.name)
            data = bytes.fromhex(m.group(1))
            self.assertEqual(len(data), 156, patch.name)
            self.assertEqual(data[134], patch.algorithm - 1, patch.name)  # the firmware reads params[134]
            self.assertEqual(data[135], patch.feedback, patch.name)
            self.assertEqual(data[155], 0b111111, patch.name)  # every operator on

    def test_operator_6_comes_first(self):
        patch = dx7_card.PATCHES[0]
        data = patch.params()
        self.assertEqual(data[16], patch.ops[5].level)  # operator 6's output level
        self.assertEqual(data[5 * 21 + 16], patch.ops[0].level)  # operator 1's

    def test_the_card_covers_feedback_and_every_engine_mode(self):
        self.assertEqual({p.engine_mode for p in dx7_card.PATCHES}, {0, 1, 2})
        self.assertTrue(any(p.feedback == 7 for p in dx7_card.PATCHES))
        self.assertTrue(any(p.algorithm == 32 and p.feedback == 0 for p in dx7_card.PATCHES))


if __name__ == "__main__":
    unittest.main()
