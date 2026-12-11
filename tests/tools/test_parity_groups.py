"""The failure groups of a Parity run (tools/parity/groups.py) on synthetic results: each failed preset in exactly
one group, by E7's rule, so a run's counts can be rebuilt."""

import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))  # run as a script too: `tests` and `tools` import from the repo root
from tools.parity import groups, metrics, script  # noqa: E402

CLEAN = {m: 0.0 for m in metrics.METRICS}
LINES = script.build("synth", "SYNTHS/X.XML")


def entry(engine, calibration=None, window=None, status="fail"):
    return {"status": status, "preset": "SYNTHS/X.XML", "card": "/nowhere", "engine": dict(CLEAN, **engine),
            "calibration": dict(CLEAN, **(calibration or {})), "window": dict(CLEAN, **(window or {}))}


class GroupsTest(unittest.TestCase):
    def test_within_twice_self_variation_is_group_a(self):
        self.assertEqual(groups.classify(entry({"envelope_db": 3.9}, {"envelope_db": 2.0}))[0], "A")
        self.assertEqual(groups.classify(entry({"level_db": 0.9}, {"level_db": 0.45}))[0], "A")
        self.assertEqual(groups.classify(entry({"level_db": 0.9}))[0], "C2")
        self.assertEqual(groups.classify(entry({"f0_cents": "inf"}, {"f0_cents": "inf"}))[0], "A")

    def test_release_only_is_note_edge_timing(self):
        self.assertEqual(groups.classify(entry({"release_ratio": 0.4}, {"release_ratio": 0.01})),
                         ("B", ["release_ratio"]))

    def test_an_envelope_without_its_scripts_wavs_counts_as_beyond(self):
        got = groups.classify(entry({"envelope_db": 40.0}, {"envelope_db": 1.0}, {"envelope_db": 1.0}), LINES)
        self.assertEqual(got, ("C2", ["envelope_db"]))

    def test_timing_chaotic_when_the_engine_moves_as_much_against_itself(self):
        got = groups.classify(entry({"level_db": 2.0, "spectrum_db": 6.0}, window={"level_db": 1.0,
                                                                                    "spectrum_db": 3.5}))
        self.assertEqual(got, ("C1", ["level_db", "spectrum_db"]))
        got = groups.classify(entry({"level_db": 2.0, "spectrum_db": 6.0}, window={"level_db": 1.0,
                                                                                    "spectrum_db": 2.0}))
        self.assertEqual(got[0], "C2", "every metric left must move that much")

    def test_dx7_goes_first(self):
        self.assertEqual(groups.classify(entry({"level_db": 9.0}), preset_text="<osc1><type>dx7</type>")[0], "dx7")

    def test_edges_are_left_out_of_the_envelope(self):
        notes = metrics.notes_of(LINES)
        ref = {"notes": [{"envelope_db": [-20.0] * ((n.end_ms - n.on_ms) // 10)} for n in notes]}
        eng = {"notes": [{"envelope_db": list(r["envelope_db"])} for r in ref["notes"]]}
        off = (notes[0].off_ms - notes[0].on_ms) // 10
        eng["notes"][0]["envelope_db"][off + 1] = -80.0  # one window after the note-off: an edge
        eng["notes"][0]["envelope_db"][1] = -60.0  # just after the onset: an edge
        self.assertEqual(groups.envelope_without_edges(ref, eng, LINES), 0.0)
        eng["notes"][1]["envelope_db"][20] = -25.0  # mid-note
        self.assertEqual(groups.envelope_without_edges(ref, eng, LINES), 5.0)

    def test_only_failures_are_grouped_each_once(self):
        results = [entry({"level_db": 0.9}, {"level_db": 0.45}), entry({"release_ratio": 0.4}), entry({}, status="pass"),
                   entry({"level_db": 2.0}, window={"level_db": 2.0})]
        got = groups.group(results, log=lambda _: None)
        self.assertEqual({k: len(v) for k, v in got.items()}, {"A": 1, "B": 1, "C1": 1})


if __name__ == "__main__":
    unittest.main()
