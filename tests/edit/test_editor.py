"""The Editor sound (E42, spec-v2 §5) through the Engine API and through `render --script`'s `edit` lines.

    DELUGE_ENGINE_BUILD=build/release python3 -m unittest tests/edit/test_editor.py

On CC0 content only: a copy of firmware/pack/ and presets the tests write. Every Engine run has a timeout and plays to
no speaker (`render` writes a WAV).
"""

import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))  # run as a script too: `tests` and `tools` import from the repo root
from tests.helpers import build_dir  # noqa: E402
from tests.setup.test_setup import db, read_wav24, rms, seg  # noqa: E402

PACK = ROOT / "firmware" / "pack"
TEST_TIMEOUT_S = 300


class EditLineGrammar(unittest.TestCase):
    def test_edit_lines_and_the_script_setup(self):
        r = subprocess.run([str(build_dir() / "test_editor"), "--unit-pure"], capture_output=True, text=True,
                           timeout=60)
        self.assertEqual(r.returncode, 0, r.stderr)


class EditorThroughTheEngineApi(unittest.TestCase):
    def test_open_edit_ramps_refusals_reports_and_channels(self):
        with tempfile.TemporaryDirectory() as tmp:
            card = Path(tmp) / "card"
            shutil.copytree(PACK, card)
            shutil.copytree(ROOT / "tests" / "fixtures" / "fx-song" / "SONGS", card / "SONGS")  # CC0 (E51)
            r = subprocess.run([str(build_dir() / "test_editor"), "--engine", str(card), tmp], capture_output=True,
                               text=True, timeout=TEST_TIMEOUT_S)
            self.assertEqual(r.returncode, 0, r.stdout + r.stderr[-6000:])
            self.assertIn("editor tests: 0 failure(s)", r.stderr)


SINE = "SYNTHS/GENERATIVE/GEN Sine Sub.XML"
LPF_OPEN = 0x7FFFFFFF
SINE_VOLUME = 0x3851EB64
NOTE_ON, NOTE_OFF = "midi 9f 3c 64", "midi 8f 3c 40"  # C3 on channel 16: Auto, with no Setup


def level_db(audio, t0, t1):
    return db(rms(seg(audio, t0, t1)))


class EditLinesInRenderScript(unittest.TestCase):
    """`edit` lines in `render --script` (core/test_script.h) drive the Editor sound in an offline render."""

    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        cls.dir = Path(cls.tmp.name)

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def render(self, name, lines, extra=()):
        script = self.dir / f"{name}.txt"
        script.write_text("\n".join(lines) + "\n", encoding="utf-8")
        out = self.dir / f"{name}.wav"
        r = subprocess.run([str(build_dir() / "deluge-engine"), "render", "--card", str(PACK), "--card-cache",
                            str(self.dir / "cache"), "--script", str(script), "--out", str(out), *extra],
                           capture_output=True, text=True, timeout=TEST_TIMEOUT_S)
        self.assertEqual(r.returncode, 0, r.stderr[-4000:])
        return r.stderr, read_wav24(out)

    def test_reports_ramps_cables_and_voices(self):
        log, _ = self.render("report", [
            f"edit open {SINE}",
            NOTE_ON, "wait 300",
            "edit seq=3 defaultParams.lpfFrequency=0x40000000",
            "edit get defaultParams.lpfFrequency",
            "wait 30", "edit get defaultParams.lpfFrequency",
            "wait 50", "edit get defaultParams.lpfFrequency",
            "edit drag defaultParams.equalizer.bass=0x20000000 cable:lfo1:defaultParams.lpfFrequency=0x10000000",
            "wait 20", "edit cable:lfo1:defaultParams.lpfFrequency=0",
            "edit no.such=1 defaultParams.pan=\"left\"",
            "edit drag defaultParams.envelope1.release=0x80000000",  # its release is longer than the render
            "wait 100", NOTE_OFF, "wait 500",
        ])
        self.assertIn("edit open: GEN Sine Sub", log)
        self.assertIn(f"edit opened cable velocity->defaultParams.volume {0x26666658}/bipolar", log)
        self.assertRegex(log, r"edit at 0\.30\d\d s seq=3 \(voices 1 -> 1\): 1 change\(s\)")
        self.assertIn(f"edit change defaultParams.lpfFrequency {LPF_OPEN} -> {0x40000000}", log)
        gets = re.findall(r"edit get at (\S+) s: defaultParams.lpfFrequency live=(-?\d+) reported=(-?\d+)", log)
        self.assertEqual(len(gets), 3, log)
        (_, live0, rep0), (_, live30, rep30), (_, live80, rep80) = [(float(t), int(a), int(b)) for t, a, b in gets]
        self.assertEqual({rep0, rep30, rep80}, {0x40000000})  # a ramping param reports its target
        self.assertTrue(LPF_OPEN > live0 > live30 > 0x40000000, gets)  # 32 steps over ~64 ms
        self.assertEqual(live80, 0x40000000)
        self.assertIn(f"edit change defaultParams.equalizer.bass 0 -> {0x20000000}", log)
        self.assertIn(f"edit cable lfo1->defaultParams.lpfFrequency 0/ -> {0x10000000}/", log)
        self.assertRegex(log, r"edit cable lfo1->defaultParams.lpfFrequency 268435456/\w+ -> 0/\n")
        self.assertIn("edit error no.such: unknown Setting", log)
        self.assertIn("edit error defaultParams.pan: wrong value type", log)
        self.assertNotIn("edit change defaultParams.pan", log)
        self.assertIn("voices at end: 0", log)

    def test_save_line_writes_with_the_firmware_writer(self):
        """E44: `edit save PATH` runs the overlay writer (spec-v2 §5.7): the firmware's writer into the overlay, read
        back through FatFS, a running ramp finished first. `render --edit-out DIR` keeps the bytes at DIR/PATH, and
        opening the written file gives the edited values back."""
        saves = self.dir / "saves"
        log, _ = self.render("save", [
            f"edit open {SINE}",
            "edit seq=1 defaultParams.lpfFrequency=0x40000000 osc1.type=saw",
            "edit save _ENGINE/SAVED.XML",
            "edit open _ENGINE/SAVED.XML",
            "edit get defaultParams.lpfFrequency",
            "wait 20",
        ], extra=["--edit-out", str(saves)])
        saved = saves / "_ENGINE" / "SAVED.XML"
        self.assertTrue(saved.is_file(), log[-3000:])
        xml = saved.read_text(encoding="utf-8")
        self.assertTrue(xml.startswith('<?xml version="1.0" encoding="UTF-8"?>'), xml[:200])
        self.assertTrue(xml.rstrip().endswith("</sound>"), xml[-200:])
        self.assertIn('lpfFrequency="0x40000000"', xml)  # the ramp's target, though it was still ramping
        self.assertRegex(xml, r'<osc1\s[^>]*type="saw"')
        self.assertIn(f"edit save _ENGINE/SAVED.XML: {len(saved.read_bytes())} bytes", log)
        self.assertIn("edit open: SAVED (", log)
        self.assertRegex(log, rf"edit get at \S+ s: defaultParams.lpfFrequency live={0x40000000} reported={0x40000000}")

    def test_edit_out_refuses_a_path_with_dot_dot(self):
        script = self.dir / "dotdot.txt"
        script.write_text(f"edit open {SINE}\nedit save ../ESCAPE.XML\nwait 10\n", encoding="utf-8")
        r = subprocess.run([str(build_dir() / "deluge-engine"), "render", "--card", str(PACK), "--card-cache",
                            str(self.dir / "cache"), "--script", str(script), "--out", str(self.dir / "dotdot.wav"),
                            "--edit-out", str(self.dir / "saves-dotdot")],
                           capture_output=True, text=True, timeout=TEST_TIMEOUT_S)
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("--edit-out takes no path with '..'", r.stderr)
        self.assertFalse((self.dir / "ESCAPE.XML").exists())

    def test_a_typed_change_ramps_and_a_drag_steps(self):
        """The level 15 to 25 ms after a volume change: still nearer the old level while it ramps over ~64 ms, already
        at the new one after a drag (the firmware's own volume smoothing takes about 15 ms). Measured levels, not a
        listening verdict."""
        def levels(drag):
            _, audio = self.render("drag" if drag else "typed", [
                f"edit open {SINE}", NOTE_ON, "wait 500",
                f"edit {'drag ' if drag else ''}defaultParams.volume=0x10000000",
                "wait 300", NOTE_OFF, "wait 1000",
            ])
            return (level_db(audio, 0.47, 0.49), level_db(audio, 0.515, 0.525), level_db(audio, 0.65, 0.67))

        before, early, after = levels(drag=False)
        self.assertLess(after, before - 3.0)
        self.assertLess(abs(early - before), abs(early - after), (before, early, after))
        before, early, after = levels(drag=True)
        self.assertLess(after, before - 3.0)
        self.assertLess(abs(early - after), 1.5, (before, early, after))

    def test_script_errors(self):
        script = self.dir / "bad.txt"
        out = self.dir / "bad.wav"
        for lines, why in ((["edit open SYNTHS/NO SUCH.XML", "wait 10"], "not found"),
                           ([f"edit open {SINE}", "edit cable:lfo1=5", "wait 10"], "cable"),
                           ([f"edit open {SINE}", "edit", "wait 10"], "edit")):
            script.write_text("\n".join(lines) + "\n", encoding="utf-8")
            r = subprocess.run([str(build_dir() / "deluge-engine"), "render", "--card", str(PACK), "--card-cache",
                                str(self.dir / "cache"), "--script", str(script), "--out", str(out)],
                               capture_output=True, text=True, timeout=TEST_TIMEOUT_S)
            self.assertNotEqual(r.returncode, 0, lines)
            self.assertIn(why, r.stderr, lines)


if __name__ == "__main__":
    unittest.main()
