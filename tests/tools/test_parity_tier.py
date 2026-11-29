"""The Parity tier tools (spec §9.1, §9.4) without delugemu or an Engine: the verdict from four renders, the report,
the blind level-matched listening pack, stored References and the guard that keeps factory content out of the
repo."""

import json
import math
import os
import tempfile
import unittest
from pathlib import Path

from tests.tools.test_parity_metrics import SYNTH, synth
from tools.parity import driver, metrics, tier

ROOT = Path(__file__).resolve().parents[2]
FIRMWARE = Path(os.environ.get("DELUGE_FIRMWARE_DIR", ROOT / "firmware"))
SINE = FIRMWARE / "pack" / "SYNTHS" / "GENERATIVE" / "GEN Sine Sub.XML"
CLEAN = {m: 0.0 for m in metrics.METRICS}


def write(path, signal, gain=1.0):
    tier.write_scaled(path, signal[0], signal[1], gain)
    return str(path)


def rms_db(path):
    left, right = metrics.samples_of(path)
    return 10 * math.log10((sum(v * v for v in left) + sum(v * v for v in right)) / (2 * len(left)))


class FinishTest(unittest.TestCase):
    """tier.finish() on four synthetic renders: Reference, calibration twin, Engine at two window sizes."""

    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        tmp = Path(cls.tmp.name)
        cls.ref = metrics.analyse(synth(SYNTH), SYNTH)
        cls.same = write(tmp / "same.wav", synth(SYNTH))
        cls.loud = write(tmp / "loud.wav", synth(SYNTH, gain_db=1.0))

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def result(self):
        return tier.Result("SYNTHS/X.XML", "synth", "card", lines=SYNTH)

    def test_identical_renders_pass(self):
        r = tier.finish(self.result(), self.ref, [self.same, self.same], CLEAN, log=lambda _: None)
        self.assertEqual(r.status, "pass", r.reasons)

    def test_engine_off_by_a_db_fails(self):
        r = tier.finish(self.result(), self.ref, [self.loud, self.loud], CLEAN, log=lambda _: None)
        self.assertEqual(r.status, "fail")
        self.assertIn("level_db", r.reasons[0])

    def test_window_sizes_that_disagree_are_reported(self):
        r = tier.finish(self.result(), self.ref, [self.same, self.loud], CLEAN, log=lambda _: None)
        self.assertEqual(r.status, "pass")
        self.assertTrue(any("render window" in x for x in r.reasons), r.reasons)

    def test_unknown_self_variation_never_passes(self):
        r = tier.finish(self.result(), self.ref, [self.same, self.same], None, log=lambda _: None)
        self.assertEqual(r.status, "listen")
        r = tier.finish(self.result(), self.ref, [self.same, None], CLEAN, log=lambda _: None)
        self.assertEqual(r.status, "listen")

    def test_no_engine_render_is_not_run(self):
        r = self.result()
        r.engine_error = "Engine exit 1: boom"
        r = tier.finish(r, self.ref, [None, None], CLEAN, log=lambda _: None)
        self.assertEqual((r.status, r.reasons), ("not run", ["Engine exit 1: boom"]))


class ReportTest(unittest.TestCase):
    def results(self):
        bad = dict(CLEAN, level_db=0.9)
        return [
            tier.Result("SYNTHS/A.XML", "synth", "c", status="pass", engine=CLEAN, calibration=CLEAN, window=CLEAN),
            tier.Result("SYNTHS/B.XML", "synth", "c", status="fail", reasons=["level_db 0.9 > 0.5"], engine=bad,
                        calibration=CLEAN, window=CLEAN),
            tier.Result("SYNTHS/C.XML", "synth", "c", status="listen", reasons=["self-variation"], engine=CLEAN,
                        calibration=dict(CLEAN, envelope_db=1.0), window=CLEAN),
            tier.Result("SYNTHS/D.XML", "synth", "c", reasons=["no Reference: load failed"]),
        ]

    def test_report_lists_each_preset_and_marks_what_is_over(self):
        pack = driver.make_preset(SINE)
        with tempfile.TemporaryDirectory() as tmp:
            path = tier.report(self.results(), title="t", path=Path(tmp) / "report.md", presets=[pack],
                               meta={"firmware": "abc", "written": "2026-01-01"})
            text = path.read_text()
        self.assertIn("Status: 1 pass, 1 fail, 1 listen, 1 not run.", text)
        self.assertIn("| SYNTHS/B.XML | fail | **0.9** |", text)
        self.assertIn("| SYNTHS/C.XML | listen |", text)
        self.assertIn("envelope", text.split("| SYNTHS/C.XML |")[1].splitlines()[0])
        worst = text.split("## Not passed, worst first")[1]
        self.assertLess(worst.index("SYNTHS/B.XML"), worst.index("SYNTHS/D.XML"), "not run comes last")
        self.assertNotIn(".wav", text, "no audio, not even its path")

    def test_a_metric_most_presets_vary_on_by_themselves_is_a_question(self):
        noisy = [tier.Result(f"SYNTHS/{n}.XML", "synth", "c", status="listen", engine=CLEAN,
                             calibration=dict(CLEAN, envelope_db=1.0)) for n in range(5)]
        questions = tier.tolerance_questions(noisy)
        self.assertEqual(len(questions), 1)
        self.assertIn("envelope", questions[0])

    def test_factory_results_never_go_in_the_repo(self):
        factory = driver.Preset(Path("/somewhere/sdcard"), "SYNTHS/000 X.XML", "synth", [], [], "h", "s")
        with self.assertRaisesRegex(RuntimeError, "inside the repo"):
            tier.guard_repo_paths([ROOT / "parity" / "report.md"], [factory])
        tier.guard_repo_paths([Path(tempfile.gettempdir()) / "r.md"], [factory])  # outside: fine
        tier.guard_repo_paths([ROOT / "parity" / "report.md"], [driver.make_preset(SINE)])  # pack/: fine


class ListeningPackTest(unittest.TestCase):
    def test_blind_level_matched_pairs_worst_first(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            ref = write(tmp / "ref.wav", synth(SYNTH))
            results = []
            for name, status, gain, worst in (("pass1", "pass", 0.0, 0.1), ("fail", "fail", 6.0, 3.0),
                                              ("listen", "listen", 0.0, 0.2), ("pass2", "pass", 0.0, 0.1),
                                              ("failworse", "fail", -6.0, 9.0)):
                eng = write(tmp / f"{name}.wav", synth(SYNTH), 10 ** (gain / 20))
                results.append(tier.Result(f"SYNTHS/{name}.XML", "synth", "c", status=status,
                                           engine=dict(CLEAN, level_db=worst), wavs={"reference": ref,
                                                                                     "engine": eng}))
            dest = tmp / "listen"
            pairs = tier.listening_pack(results, dest, seed=7, extra=1)
            key = json.loads((dest / "key.json").read_text())["pairs"]
            self.assertEqual(pairs, 4)
            self.assertEqual([key[t]["preset"] for t in ("01", "02", "03")],
                             ["SYNTHS/failworse.XML", "SYNTHS/fail.XML", "SYNTHS/listen.XML"])
            self.assertEqual(key["04"]["picked"], "random")
            self.assertIn(key["04"]["preset"], ("SYNTHS/pass1.XML", "SYNTHS/pass2.XML"))
            for tag, pair in key.items():
                self.assertEqual({pair["A"], pair["B"]}, {"reference", "engine"})
                a, b = rms_db(dest / f"{tag}-A.wav"), rms_db(dest / f"{tag}-B.wav")
                self.assertAlmostEqual(a, b, delta=0.05, msg="level matched")
                self.assertAlmostEqual(a, tier.LISTEN_RMS_DB, delta=0.05)
            self.assertNotIn("reference", " ".join(p.name for p in dest.iterdir()), "file names don't tell")
            sides = {pair["A"] for pair in key.values()}
            self.assertEqual(sides, {"reference", "engine"}, "A is sometimes the Reference, sometimes the Engine")

    def test_the_pack_never_goes_in_the_repo(self):
        with self.assertRaisesRegex(RuntimeError, "never inside the repo"):
            tier.listening_pack([], ROOT / "build" / "listen")


class StoredTest(unittest.TestCase):
    def test_missing_or_stale_stored_reference_is_not_run(self):
        preset = driver.make_preset(SINE)
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp) / "refs"
            results = tier.stored_check([preset], engine="/nonexistent", out=Path(tmp) / "out", folder=folder,
                                        log=lambda _: None)
            self.assertEqual(results[0].status, "not run")
            self.assertIn("no stored Reference", results[0].reasons[0])
            result = tier.Result(preset.card_path, "synth", "c", features={"notes": []}, calibration=CLEAN)
            tier.store([result], [preset], "abc", folder)
            data = json.loads(tier.stored_path(preset, folder).read_text())
            self.assertEqual(data["script_hash"], preset.script_hash)
            data["script_hash"] = "old"
            tier.stored_path(preset, folder).write_text(json.dumps(data))
            results = tier.stored_check([preset], engine="/nonexistent", out=Path(tmp) / "out", folder=folder,
                                        log=lambda _: None)
            self.assertIn("stale (script_hash changed)", results[0].reasons[0])

    def test_a_preset_naming_samples_its_card_lacks_is_not_judged(self):
        boom = driver.make_preset(FIRMWARE / "pack" / "SYNTHS" / "GENERATIVE" / "FX" / "GEN Impact Boom.XML")
        self.assertEqual(tier.missing_samples(boom), ["SAMPLES/DRUMS/Kick/808 Kick sustained.wav"])
        self.assertEqual(tier.missing_samples(driver.make_preset(SINE)), [])
        with tempfile.TemporaryDirectory() as tmp:
            r = tier.stored_check([boom], engine="/nonexistent", out=Path(tmp), folder=Path(tmp) / "refs",
                                  log=lambda _: None)[0]
        self.assertEqual(r.status, "not run")
        self.assertIn("808 Kick sustained", r.excluded)

    def test_ci_fails_on_a_change_for_the_worse_only(self):
        def r(status, stored):
            return tier.Result("x", "synth", "c", status=status, stored_status=stored)
        self.assertEqual(tier.regressions([r("pass", "pass"), r("listen", "listen"), r("fail", "fail"),
                                           r("pass", "fail")]), [])
        worse = [r("listen", "pass"), r("fail", "listen"), r("not run", "fail"), r("fail", None)]
        self.assertEqual(tier.regressions(worse), worse)

    def test_store_takes_pack_presets_only(self):
        factory = driver.Preset(Path("/somewhere/sdcard"), "SYNTHS/000 X.XML", "synth", [], [], "h", "s")
        with self.assertRaisesRegex(RuntimeError, "inside the repo"):
            tier.store([tier.Result("x", "synth", "c")], [factory], "abc", ROOT / "parity" / "references" / "x")


if __name__ == "__main__":
    unittest.main()
