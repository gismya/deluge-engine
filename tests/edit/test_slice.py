"""The slicer (E58, spec-v2 §13.6) through the Engine API: tests/edit/test_slice.cpp.

SliceSample in region and manual mode on a one-drum Kit, EditKit{set_drums} as its undo (byte for byte, the selected
drum too), and the refusals.

    DELUGE_ENGINE_BUILD=build/release python3 -m unittest tests/edit/test_slice.py

On CC0 content only: the card tools/cc0_card.py makes from pack/'s generated files, with the hand-written CC0 Kit of
tests/fixtures/cc0-kit. Every Engine run has a timeout and plays to no speaker.
"""

import struct
import subprocess
import sys
import tempfile
import unittest
import wave
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))  # run as a script too: `tests` and `tools` import from the repo root
sys.path.insert(0, str(ROOT / "tools"))
import cc0_card  # noqa: E402
from tests.helpers import build_dir  # noqa: E402

PACK = ROOT / "firmware" / "pack"
KIT_FIXTURE = ROOT / "tests" / "fixtures" / "cc0-kit"
TEST_TIMEOUT_S = 300


def write_mono(path, samples):
    with wave.open(str(path), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(44100)
        w.writeframes(b"".join(struct.pack("<h", s) for s in samples))


class SliceThroughTheEngineApi(unittest.TestCase):
    def test_region_manual_undo_and_refusals(self):
        with tempfile.TemporaryDirectory() as tmp:
            card = Path(tmp) / "card"
            cc0_card.make_card(PACK, card, extras=[KIT_FIXTURE])
            # Generated files: 100 frames, for the count rule; two wavetables (mono, 8 cycles of 2048 frames: the
            # firmware takes a length that's a multiple of 2048 as a wavetable), for a drum with two ranges.
            folder = card / "SAMPLES" / "E58"
            folder.mkdir(parents=True)
            write_mono(folder / "Tiny.wav", [n * 100 for n in range(100)])
            for name, step in (("Table A.wav", 16), ("Table B.wav", 8)):
                write_mono(folder / name, [((n * step) % 32768) - 16384 for n in range(8 * 2048)])
            r = subprocess.run([str(build_dir() / "test_slice"), "--engine", str(card), tmp], capture_output=True,
                               text=True, timeout=TEST_TIMEOUT_S)
            self.assertEqual(r.returncode, 0, r.stdout + r.stderr[-6000:])
            self.assertIn("slice tests: 0 failure(s)", r.stderr)


if __name__ == "__main__":
    unittest.main()
