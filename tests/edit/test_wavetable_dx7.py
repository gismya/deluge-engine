"""Wavetable and DX7 oscillators in the editor (E54, spec-v2 §13.4) through the Engine API:
tests/edit/test_wavetable_dx7.cpp.

A Wavetable oscillator's file and wave index; the DX7 voice's Settings by the DX7's parameter names; a voice loaded
from a .syx bank; undo from the replies and the re-save byte for byte, in a Synth and a Kit drum.

    DELUGE_ENGINE_BUILD=build/release python3 -m unittest tests/edit/test_wavetable_dx7.py

On CC0 content only: the card tools/cc0_card.py makes from pack/'s generated files, with the CC0 Kit
(tests/fixtures/cc0-kit) and DX7 card (tests/fixtures/dx7-card), a 32-voice bank tools/dx7_card.py packs from that
card's voices, and wavetables cc0_card.wavetable_wav writes. Every Engine run has a timeout and plays to no speaker.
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
import dx7_card  # noqa: E402
from tests.helpers import build_dir  # noqa: E402

PACK = ROOT / "firmware" / "pack"
TEST_TIMEOUT_S = 300


def make_card(card: Path):
    cc0_card.make_card(PACK, card, extras=[cc0_card.KIT_FIXTURE, dx7_card.CARD])
    (card / "DX7").mkdir()
    (card / "DX7" / "E54 CC0.SYX").write_bytes(dx7_card.bank_syx())
    tables = card / "SAMPLES" / "WAVETABLES"
    tables.mkdir(parents=True)
    (tables / "E54 Table.wav").write_bytes(cc0_card.wavetable_wav(cycles=8))
    (tables / "E54 Plain.wav").write_bytes(cc0_card.wavetable_wav(cycles=4, clm=False))
    (tables / "E54 Stereo.wav").write_bytes(cc0_card.wavetable_wav(cycles=4, channels=2))


class WavetablesAndDx7ThroughTheEngineApi(unittest.TestCase):
    def test_wavetables_dx7_settings_banks_undo_and_resave(self):
        with tempfile.TemporaryDirectory() as tmp:
            card = Path(tmp) / "card"
            make_card(card)
            r = subprocess.run([str(build_dir() / "test_wavetable_dx7"), "--engine", str(card), tmp],
                               capture_output=True, text=True, timeout=TEST_TIMEOUT_S)
            self.assertEqual(r.returncode, 0, r.stdout + r.stderr[-6000:])
            self.assertIn("wavetable and DX7 tests: 0 failure(s)", r.stderr)


if __name__ == "__main__":
    unittest.main()
