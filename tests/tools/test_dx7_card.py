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

    def test_the_cc0_bank_is_a_32_voice_bulk_dump(self):
        # E54: the DX7's bulk dump layout, as the firmware's DX7Cartridge::load checks it.
        bank = dx7_card.bank_syx()
        self.assertEqual(len(bank), 4104)
        self.assertEqual(bank[:6], bytes([0xF0, 0x43, 0x00, 0x09, 0x20, 0x00]))
        self.assertEqual(bank[-1], 0xF7)
        self.assertEqual((sum(bank[6:4102]) + bank[4102]) & 0x7F, 0)  # sysexChecksum
        self.assertTrue(all(b < 0x80 for b in bank[1:-1]))
        names = [bank[6 + 128 * k + 118:6 + 128 * k + 128].decode().rstrip() for k in range(32)]
        self.assertEqual(names[:2], ["STACK BASS", "TINE KEYS"])
        self.assertEqual(names[31], "CC0 V32")
        self.assertEqual(len(set(names)), 32)
        tine = dx7_card.bulk_voice(dx7_card.PATCHES[1])
        self.assertEqual(tine[110], 4)  # algorithm 5, stored from 0
        self.assertEqual(tine[111] & 0x07, 4)  # feedback
        self.assertEqual(tine[4 * 17 + 14], 62)  # operator 2's output level (operator 6 first)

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
