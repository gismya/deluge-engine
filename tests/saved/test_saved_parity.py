"""Parity for saved files through the Engine (E46, spec-v2 §12, tools/parity/saved.py): the re-save gate on every CC0
pack/ synth, on the scripted edit session's results and on the saved card, its failure on a changed byte, and the
edited sound against its saved file (a report, never a failure on a verdict). CC0 content only: a card folder of
pack/'s Generated files (tools/cc0_card.py) and tests/fixtures/saved-card. Every Engine run is `--audio null` with a
timeout (saved.RUN_TIMEOUT_S, saved.RENDER_TIMEOUT_S) and DELUGE_ENGINE_NO_DELUGE_MIDI=1.

    DELUGE_ENGINE_BUILD=build/release python3 -m unittest tests/saved/test_saved_parity.py
"""

import os
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))  # run as a script too: `tests` and `tools` import from the repo root
from tests.helpers import build_dir  # noqa: E402
from tools.parity import kits, metrics, saved, tier  # noqa: E402

FIRMWARE = Path(os.environ.get("DELUGE_FIRMWARE_DIR", ROOT / "firmware"))  # tools/check.py --firmware-dir
CLI_TIMEOUT_S = 600  # the whole CC0 gate through `python3 -m tools.parity resave`: under a second on release
SOUND_PRESETS = ["SYNTHS/GENERATIVE/GEN Sine Sub.XML", "SYNTHS/GENERATIVE/GEN House Stab.XML"]


def engine():
    return build_dir() / "deluge-engine"


class ResaveGateTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory(prefix="deluge-e46-")
        cls.dir = Path(cls.tmp.name)
        cls.card = saved.make_cc0_card(cls.dir / "card", FIRMWARE / "pack")
        cls.cache = cls.dir / "cards"
        cls.synths = saved.cc0_synths(FIRMWARE / "pack")

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def gate(self, card, presets, session=()):
        return saved.resave(engine(), card, presets, session=session, card_cache=self.cache, scratch=self.dir,
                            log=lambda *_: None)

    def assert_passes(self, results, count):
        self.assertEqual(len(results), count)
        self.assertFalse([(r.preset, r.status, r.detail, r.edit_errors) for r in results if not r.ok])

    def test_every_cc0_pack_synth_reloads_the_same(self):
        self.assertGreaterEqual(len(self.synths), 17)
        self.assert_passes(self.gate(self.card, self.synths), len(self.synths))

    def test_the_scripted_edit_sessions_results_reload_the_same(self):
        results = self.gate(self.card, self.synths, saved.SESSION)
        self.assert_passes(results, len(self.synths))
        for r in results:  # the session ran: its values are in the save
            with self.subTest(r.preset):
                if b'type="sample"' not in r.first:  # the writer leaves retrigPhase out for a sample oscillator
                    self.assertEqual(len(re.findall(rb'retrigPhase="0"', r.first)), 2)
                self.assertIn(b'lpfFrequency="0x30000000"', r.first)
                self.assertIn(b'lpfResonance="0x20000000"', r.first)
                self.assertRegex(r.first, rb'<envelope1\b[^>]*\brelease="0x10000000"')
                self.assertRegex(r.first, rb'<patchCable\s+source="velocity"\s+destination="lpfFrequency"[^>]*'
                                          rb'\bamount="0x20000000"')

    def test_the_saved_card_reloads_the_same(self):
        fixture = saved.card_synths(tier.SAVED_CARD)
        self.assertEqual(fixture, saved.fixture_paths())  # the edited synth and one roll per template (E50)
        self.assert_passes(self.gate(tier.SAVED_CARD, fixture), len(fixture))

    def test_a_changed_byte_in_a_real_save_fails(self):
        r = self.gate(self.card, [SOUND_PRESETS[0]])[0]
        self.assertTrue(r.ok)
        at = r.second.index(b'firmwareVersion="') + len(b'firmwareVersion="')
        changed = bytearray(r.second)
        changed[at] ^= 0x01
        status, detail = saved.compare_saves(r.first, bytes(changed))
        self.assertEqual(status, "differs")
        self.assertRegex(detail, r"^first difference on line \d+$")

    def test_an_edit_the_engine_refuses_fails_the_session_gate(self):
        r = self.gate(self.card, [SOUND_PRESETS[0]], ("no.such=1",))[0]
        self.assertEqual(r.edit_errors, ["edit error no.such: unknown Setting"])
        self.assertFalse(r.ok)

    def test_a_preset_that_wont_open_fails_alone(self):
        results = self.gate(self.card, [SOUND_PRESETS[0], "SYNTHS/GENERATIVE/NO SUCH SYNTH.XML", SOUND_PRESETS[1]])
        self.assertEqual([r.ok for r in results], [True, False, True])
        self.assertEqual(results[1].status, "failed")
        self.assertRegex(results[1].detail, r"^Engine exit 1: ")

    def test_the_command_exits_0_on_the_cc0_set(self):
        env = dict(os.environ, DELUGE_ENGINE_NO_DELUGE_MIDI="1")
        r = subprocess.run([sys.executable, "-m", "tools.parity", "resave", "--engine", str(engine()),
                            "--card-cache", str(self.cache), "--out", str(self.dir / "report")],
                           cwd=ROOT, capture_output=True, text=True, timeout=CLI_TIMEOUT_S, env=env)
        self.assertEqual(r.returncode, 0, r.stdout[-3000:] + r.stderr[-3000:])
        self.assertRegex(r.stdout, rf"every CC0 pack/ synth: {len(self.synths)} of {len(self.synths)} pass")
        n = len(saved.fixture_paths()) + len(saved.kit_fixture_paths())  # its synths and Kits (E57)
        self.assertIn(f"the saved card (tests/fixtures/saved-card): {n} of {n} pass", r.stdout)
        k = len(kits.cc0_kits(FIRMWARE / "pack"))
        self.assertIn(f"Re-save, every CC0 Kit: {k} of {k} pass", r.stdout)
        self.assertIn(f"Re-save after the Kit edit session, every CC0 Kit: {k} of {k} pass", r.stdout)
        self.assertNotIn("| Preset |", (self.dir / "report" / "report.md").read_text(),
                         "every save byte-identical, with no mask (F10, #237)")


class EditedSoundAgainstItsSavedFileTest(unittest.TestCase):
    def test_a_report_with_self_variation_over_four_loads_at_different_moments(self):
        with tempfile.TemporaryDirectory(prefix="deluge-e46-sound-") as tmp:
            card = saved.make_cc0_card(Path(tmp) / "card", FIRMWARE / "pack")
            results = saved.sound_check(engine(), card, SOUND_PRESETS, Path(tmp) / "out",
                                        card_cache=Path(tmp) / "cards", log=lambda *_: None)
            self.assertEqual([r.preset for r in results], SOUND_PRESETS)
            for r in results:
                with self.subTest(r.preset):
                    self.assertIn(r.status, saved.VERDICTS, r.reasons)
                    self.assertEqual(len(r.loads), len(saved.PADDINGS))
                    starts = [r.start_samples[f"load{n}"] for n in (0,) + saved.PADDINGS]
                    self.assertEqual(starts, sorted(set(starts)), "each load at a later moment")
                    for m in metrics.METRICS:
                        self.assertEqual(r.self_variation[m],
                                         max((l[m] for l in r.loads if l[m] is not None), default=None))
                    self.assertEqual(r.status, saved.judge_saved(r.edited, r.self_variation)[0])
                    saved_xml = (Path(tmp) / "out" / "edit-out" / "SYNTHS" / "SAVED"
                                 / Path(r.preset).name).read_bytes()
                    self.assertEqual(len(re.findall(rb'retrigPhase="0"', saved_xml)), 2, "retrigPhase on")
            report = saved.write_sound_report(results, Path(tmp) / "report.md").read_text()
            self.assertIn("| SYNTHS/GENERATIVE/GEN Sine Sub.XML |", report)
            self.assertIn("Not a gate", report)


if __name__ == "__main__":
    unittest.main()
