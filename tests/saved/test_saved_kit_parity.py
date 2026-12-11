"""Kit Parity through the Engine (E57, spec-v2 §13.8, §12): the byte-identical re-save on every CC0 Kit (the E52
fixture and tools/parity/kits.py's generated Kits on pack/'s CC0 drum samples), plain and after the Kit edit session,
on the saved card's saved, edited Kits, and the edited Kit against its saved file (a report, never a failure on a
verdict). CC0 content only: the card tools/cc0_card.py makes from pack/'s Generated files. Every Engine run is
`--audio null` with a timeout (saved.RUN_TIMEOUT_S, saved.RENDER_TIMEOUT_S) and DELUGE_ENGINE_NO_DELUGE_MIDI=1.

    DELUGE_ENGINE_BUILD=build/release python3 -m unittest tests/saved/test_saved_kit_parity.py
"""

import os
import re
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))  # run as a script too: `tests` and `tools` import from the repo root
from tests.helpers import build_dir  # noqa: E402
from tools.parity import kits, metrics, saved, script, tier  # noqa: E402

FIRMWARE = Path(os.environ.get("DELUGE_FIRMWARE_DIR", ROOT / "firmware"))  # tools/check.py --firmware-dir
PACK = FIRMWARE / "pack"


def engine():
    return build_dir() / "deluge-engine"


class KitResaveGateTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory(prefix="deluge-e57-")
        cls.dir = Path(cls.tmp.name)
        cls.card = kits.make_card(cls.dir / "card", PACK)
        cls.cache = cls.dir / "cards"
        cls.kits = kits.cc0_kits(PACK)

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def gate(self, card, presets, session=()):
        return saved.resave(engine(), card, presets, session=session, card_cache=self.cache, scratch=self.dir,
                            log=lambda *_: None)

    def assert_passes(self, results, count):
        self.assertEqual(len(results), count)
        self.assertFalse([(r.preset, r.status, r.detail, r.edit_errors) for r in results if not r.ok])

    def test_every_cc0_kit_reloads_the_same_and_keeps_what_it_sets(self):
        results = self.gate(self.card, self.kits)
        self.assert_passes(results, len(self.kits))
        expected = kits.expected_in_first_save()
        for r in results:
            with self.subTest(r.preset):
                self.assertTrue(r.first.rstrip().endswith(b"</kit>"))
                self.assertFalse([e for e in expected.get(r.preset, ()) if not re.search(e, r.first)],
                                 "a setting the generated Kit sets is missing from the Engine's save")

    def test_the_kit_edit_sessions_results_reload_the_same(self):
        results = self.gate(self.card, self.kits, kits.SESSION)
        self.assert_passes(results, len(self.kits))
        for r in results:
            with self.subTest(r.preset):
                self.assertFalse([m for m in kits.SESSION_MARKS if not re.search(m, r.first)], "the session ran")

    def test_the_saved_cards_kits_reload_the_same(self):
        card = saved.make_saved_card(self.dir / "saved", PACK)
        fixture = saved.card_kits(tier.SAVED_CARD)
        self.assertEqual(fixture, saved.kit_fixture_paths())
        self.assert_passes(self.gate(card, fixture), len(fixture))

    def test_the_engine_writes_drums_in_file_order(self):
        """Kit drum order once followed the allocator's addresses (E22): two Kits with the same drums in two orders
        save them in each file's order, and each re-saves the same."""
        samples = kits.drum_samples(PACK)
        drums = [kits.sound_drum(kits.drum_name(p), kits.sample_osc(p, ("loopMode", 1))) for p in samples[:3]]
        paths = ["KITS/CC0/ORDER A.XML", "KITS/CC0/ORDER B.XML"]
        for path, order in zip(paths, (drums, drums[::-1])):
            (self.card / path).write_bytes(kits.kit_xml(order))
        a, b = self.gate(self.card, paths)
        self.assertTrue(a.ok and b.ok, (a.detail, b.detail))
        names = [kits.drum_name(p).encode() for p in samples[:3]]
        found = [[r.first.index(b'name="' + n + b'"') for n in names] for r in (a, b)]
        self.assertEqual(found[0], sorted(found[0]))
        self.assertEqual(found[1], sorted(found[1], reverse=True))


class EditedKitAgainstItsSavedFileTest(unittest.TestCase):
    def test_a_report_with_self_variation_over_four_loads_at_different_moments(self):
        presets = [kits.SHAPED]
        with tempfile.TemporaryDirectory(prefix="deluge-e57-sound-") as tmp:
            card = kits.make_card(Path(tmp) / "card", PACK)
            results = saved.sound_check(engine(), card, presets, Path(tmp) / "out", card_cache=Path(tmp) / "cards",
                                        log=lambda *_: None)
            self.assertEqual([r.preset for r in results], presets)
            r = results[0]
            self.assertIn(r.status, saved.VERDICTS, r.reasons)
            self.assertEqual(len(r.loads), len(saved.PADDINGS))
            starts = [r.start_samples[f"load{n}"] for n in (0,) + saved.PADDINGS]
            self.assertEqual(starts, sorted(set(starts)), "each load at a later moment")
            for m in metrics.METRICS:
                self.assertEqual(r.self_variation[m], max((l[m] for l in r.loads if l[m] is not None), default=None))
            self.assertEqual(r.status, saved.judge_saved(r.edited, r.self_variation)[0])
            saved_xml = (Path(tmp) / "out" / "edit-out" / "KITS" / "SAVED" / Path(kits.SHAPED).name).read_bytes()
            self.assertFalse([m for m in kits.SESSION_MARKS if not re.search(m, saved_xml)], "the Kit session ran")
            self.assertEqual(script.kit_drum_count(saved_xml), script.KIT_DRUMS)
            report = saved.write_sound_report(results, Path(tmp) / "report.md", session=kits.SESSION).read_text()
            self.assertIn(f"| {kits.SHAPED} |", report)
            self.assertIn(kits.SESSION[0], report)


if __name__ == "__main__":
    unittest.main()
