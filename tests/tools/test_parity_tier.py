"""The Parity tier tools (spec §9.1, §9.4) without delugemu or an Engine: the verdict from four renders, the report,
the blind level-matched listening pack, stored References and the guard that keeps factory content out of the
repo."""

import json
import math
import os
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))  # run as a script too: `tests` and `tools` import from the repo root
from tests.tools.test_parity_metrics import SYNTH, synth  # noqa: E402
from tools.parity import driver, metrics, tier  # noqa: E402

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

    def test_unknown_self_variation_keeps_the_render_window_reasons(self):
        r = tier.finish(self.result(), self.ref, [self.same, self.loud], None, log=lambda _: None)
        self.assertEqual(r.status, "listen")
        self.assertTrue(any(x.startswith("render window: level_db") for x in r.reasons), r.reasons)
        self.assertEqual(r.reasons.count("no calibration Reference: self-variation unknown"), 1, r.reasons)

    def test_no_engine_render_is_not_run(self):
        r = self.result()
        r.engine_error = "Engine exit 1: boom"
        r = tier.finish(r, self.ref, [None, None], CLEAN, log=lambda _: None)
        self.assertEqual((r.status, r.reasons), ("not run", ["Engine exit 1: boom"]))


class SampleClockTest(unittest.TestCase):
    """Seam S8: the Engine's render --script prints its play lines' events; its stamps go in the result, and a
    render with a line late on the sample clock is refused."""

    def run_renders(self, stderr):
        def fake(preset, engine, dst, scratch, card_cache, ticks_per_read=None, start_sample=None):
            return 0, stderr, 0.1

        stamps, windows = [], []
        with mock.patch.object(driver, "run_engine", side_effect=fake):
            wavs, error = tier.engine_renders(driver.make_preset(SINE), engine="x", out="/tmp", scratch="/tmp",
                                              card_cache=None, start_sample=1000, windows=windows, stamps=stamps)
        return wavs, error, stamps

    def test_the_engines_stamps_are_read_from_its_play_events(self):
        err = ("preset_loaded type=synth\nrender windows: 10 renders, mean 8.5 samples\n"
               "play event: sample_timer sample=23050\nwrote x: 1 frames (24-bit), overruns 0\n")
        self.assertEqual(driver.play_events(err), ["sample_timer sample=23050"])
        wavs, error, stamps = self.run_renders(err)
        self.assertEqual(stamps, [23050, 23050])
        self.assertEqual(error, "")
        self.assertTrue(all(wavs))

    def test_a_line_late_on_the_sample_clock_refuses_the_render(self):
        err = "play event: sample_timer sample=23050\nplay event: sample_late due=67150 at=67158\n"
        wavs, error, _ = self.run_renders(err)
        self.assertEqual(wavs, [None, None])
        self.assertIn("sample_late due=67150 at=67158", error)

    def test_a_missing_engine_stamp_refuses_the_render(self):
        wavs, error, stamps = self.run_renders("render windows: 10 renders, mean 8.5 samples\n")
        self.assertEqual((wavs, stamps), ([None, None], [None, None]))
        self.assertIn("no sample_timer stamp", error)

    def test_an_engine_stamp_before_the_references_or_past_a_window_refuses_the_render(self):
        # start_sample 1000 + the 500 ms lead-in's 22050 samples: the Reference's stamp is 23050.
        for sample, ok in ((23050, True), (23050 + driver.STAMP_GAP_MAX, True), (23049, False),
                           (23050 + driver.STAMP_GAP_MAX + 1, False)):
            wavs, error, _ = self.run_renders(f"play event: sample_timer sample={sample}\n")
            self.assertEqual(all(wavs), ok, (sample, error))
            if not ok:
                self.assertEqual(wavs, [None, None])
                self.assertIn(f"from the Reference's 23050", error)

    def test_the_report_says_how_far_the_engines_stamps_are(self):
        results = [tier.Result(f"SYNTHS/{n}.XML", "synth", "c", stamps={"reference": 23050, "engine": [e, e + 40]})
                   for n, e in (("A", 23050), ("B", 23058), ("C", 23062))]
        note = tier.stamp_note(results)
        self.assertEqual(len(note), 1)
        self.assertIn("1 of 3 presets exact; range 0 to 12 samples, median 8", note[0])
        self.assertEqual(tier.stamp_note([tier.Result("SYNTHS/A.XML", "synth", "c")]), [])


class FactorySummaryTest(unittest.TestCase):
    """The committed report carries the factory tier as counts per verdict only: no preset names, no numbers (the
    orchestrator's decision #11; AGENTS.md: nothing from the factory card in the repo)."""

    def test_counts_only(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "results.json"
            kits = Path(tmp) / "kits.json"
            self.assertEqual(tier.factory_summary(path, kits), [])
            presets = [{"preset": f"SYNTHS/{n:03d} Secret Name.XML", "status": s, "engine": {"level_db": 9.87}}
                       for n, s in enumerate(["pass", "fail", "fail", "listen", "not run"])]
            path.write_text(json.dumps({"meta": {"firmware_commit": "abcdef0123"}, "presets": presets}))
            (line,) = tier.factory_summary(path, kits)
            self.assertIn("5 synths: 1 pass, 2 fail, 1 listen, 1 not run", line)
            self.assertIn("abcdef012", line)
            self.assertNotIn("Secret", line)
            self.assertNotIn("9.87", line)
            kit = [{"preset": "KITS/000 Secret Kit.XML", "status": "fail"},
                   {"preset": "KITS/001 Secret Kit.XML", "status": "not run", "excluded": "names 2 sample(s)"}]
            kits.write_text(json.dumps({"meta": {"firmware_commit": "abcdef0123"}, "presets": kit}))
            synth_line, kit_line = tier.factory_summary(path, kits)
            self.assertIn("Factory kit tier", kit_line)
            self.assertIn("2 kits: 0 pass, 1 fail, 0 listen, 0 not run, 1 not judged here", kit_line)
            self.assertNotIn("Secret", kit_line)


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

    def test_the_dx7_test_card_may_be_stored_in_the_repo(self):
        dx7 = driver.make_preset(tier.DX7_CARD / "SYNTHS" / "DX7" / "DX7 Drawbar.XML")
        tier.guard_repo_paths([tier.DX7_REPORT, tier.DX7_REFS], [dx7])  # CC0, made here (tools/dx7_card.py): fine

    def test_fx_song_guard_allows_cc0_fixture_and_refuses_foreign_song(self):
        ok = driver.make_preset(SINE, tail_ms=4000, fx_song=(tier.FX_SONG_CARD_PATH, tier.FX_SONG_FILE))
        tier.guard_repo_paths([tier.SONGFX_REPORT, tier.SONGFX_FX_REFS], [ok])
        with tempfile.TemporaryDirectory() as tmp:
            foreign_song = Path(tmp) / "SECRET.XML"
            foreign_song.write_text("<song />")
            bad = driver.make_preset(SINE, tail_ms=4000, fx_song=("SONGS/SECRET.XML", foreign_song))
            with self.assertRaisesRegex(RuntimeError, "inside the repo"):
                tier.guard_repo_paths([tier.SONGFX_REPORT, tier.SONGFX_FX_REFS], [bad])

    def test_report_lines_supports_section_level(self):
        pack = driver.make_preset(SINE)
        lines = tier.report_lines(self.results(), title="Under the fixture FX song", presets=[pack],
                                  meta={"firmware": "abc", "written": "2026-01-01"}, known={},
                                  known_path=tier.SONGFX_FX_KNOWN, level=2)
        text = "\n".join(lines)
        self.assertTrue(text.startswith("## Under the fixture FX song"))
        self.assertIn("### Known failures (parity/songfx-fx-known-failures.json", text)
        self.assertIn("### Not passed, worst first", text)

    def test_the_report_names_the_known_failures_list_it_was_given(self):
        dx7 = driver.make_preset(tier.DX7_CARD / "SYNTHS" / "DX7" / "DX7 Drawbar.XML")
        with tempfile.TemporaryDirectory() as tmp:
            text = tier.report([], title="t", path=Path(tmp) / "r.md", presets=[dx7], known={},
                               known_path=tier.DX7_KNOWN).read_text()
        self.assertIn("## Known failures (parity/dx7-known-failures.json", text)

    def test_excluded_presets_read_not_judged_here(self):
        excluded = tier.Result("SYNTHS/E.XML", "synth", "c", excluded="names a sample pack/ lacks")
        with tempfile.TemporaryDirectory() as tmp:
            text = tier.report([excluded], title="t", path=Path(tmp) / "r.md", presets=[driver.make_preset(SINE)],
                               known={}).read_text()
        self.assertIn("| SYNTHS/E.XML | not judged here |", text)
        self.assertIn("Status: 0 pass, 0 fail, 0 listen, 0 not run, 1 not judged here.", text)
        self.assertIn("## Known failures", text)

    def test_window_sizes_that_disagree_put_the_second_size_in_question(self):
        r = tier.Result("SYNTHS/W.XML", "synth", "c", status="pass", engine=CLEAN, calibration=CLEAN,
                        window=dict(CLEAN, envelope_db=6.03))
        noisy = tier.Result("SYNTHS/N.XML", "synth", "c", status="listen", engine=CLEAN,
                            calibration=dict(CLEAN, level_db=0.3), window=dict(CLEAN, envelope_db=30.0, f0_cents=math.inf))
        questions = tier.window_questions([r, noisy])
        self.assertEqual(len(questions), 1)
        self.assertIn("2 of 2 presets", questions[0])
        self.assertIn("varies by itself on no metric: W, envelope (dB) 6.03.", questions[0])
        self.assertIn("--ticks-per-read 330", questions[0])


class CommittedTest(unittest.TestCase):
    """The committed stored References and parity/known-failures.json agree: the gate reads the list, so a failing
    preset missing from it, or a value that differs, would be a regression nobody wrote down."""

    def test_known_failures_match_the_stored_references(self):
        known = tier.load_known()
        stored = {d["preset"]: d for d in (json.loads(p.read_text()) for p in sorted(tier.PACK_REFS.glob("*.json")))}
        self.assertTrue(stored)
        self.assertEqual(sorted(p for p, d in stored.items() if d["status"] == "fail"), sorted(known))
        for preset, entry in known.items():
            engine = tier._unfinite(stored[preset]["engine"])
            self.assertEqual(entry["over"], {m: tier.rounded(engine[m]) for m in metrics.over(engine)}, preset)
            self.assertEqual(stored[preset]["format"], tier.STORED_FORMAT)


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


class KnownFailuresTest(unittest.TestCase):
    def test_each_stored_set_has_its_known_failures_file(self):
        self.assertEqual(tier.known_beside(tier.PACK_REFS), tier.KNOWN_FAILURES)
        self.assertEqual(tier.known_beside(tier.DX7_REFS), tier.DX7_KNOWN)
        self.assertEqual(tier.known_beside(tier.SONGFX_REFS), tier.SONGFX_KNOWN)
        self.assertEqual(tier.known_beside(tier.SONGFX_FX_REFS), tier.SONGFX_FX_KNOWN)
        self.assertEqual(tier.known_beside("/tmp/refs"), Path("/tmp/refs") / "known-failures.json")

    def test_each_list_says_which_set_it_is(self):
        for known, which in ((tier.KNOWN_FAILURES, "The pack/ synths"), (tier.DX7_KNOWN, "The DX7 test card's"),
                             (tier.SONGFX_KNOWN, "The pack/ synths with a reverb or delay send"),
                             (tier.SONGFX_FX_KNOWN, "The pack/ synths with a reverb or delay send under the fixture")):
            self.assertTrue(tier.known_about(known).startswith(which), known)
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "known-failures.json"
            tier.write_known([], path, commit="abc")
            self.assertEqual(json.loads(path.read_text())["about"], tier.known_about(path))


class UpdateSectionTest(unittest.TestCase):
    """tier.update_section(): one marked section of parity/report.md, the Pieces' and the Song FX's."""

    def test_it_adds_the_section_at_the_end_with_its_heading(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "report.md"
            path.write_text("# R\n\nbody\n")
            tier.update_section(path, "<!-- a -->", "<!-- /a -->", "A", ["- one", "  - two"])
            self.assertEqual(path.read_text(), "# R\n\nbody\n\n## A\n\n<!-- a -->\n\n- one\n  - two\n\n"
                                               "<!-- /a -->\n")

    def test_it_replaces_the_section_and_keeps_the_blank_line_before_the_next(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "report.md"
            path.write_text("# R\n\n## A\n\n<!-- a -->\n\n- old\n\n<!-- /a -->\n\n## B\n\nx\n")
            for _ in range(2):
                tier.update_section(path, "<!-- a -->", "<!-- /a -->", "A", ["- new"])
            self.assertEqual(path.read_text(), "# R\n\n## A\n\n<!-- a -->\n\n- new\n\n<!-- /a -->\n\n## B\n\nx\n")


class StoredTest(unittest.TestCase):
    def test_missing_or_stale_stored_reference_is_not_run(self):
        preset = driver.make_preset(SINE)
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp) / "refs"
            results = tier.stored_check([preset], engine="/nonexistent", out=Path(tmp) / "out", folder=folder,
                                        log=lambda _: None)
            self.assertEqual(results[0].status, "not run")
            self.assertIn("no stored Reference", results[0].reasons[0])
            result = tier.Result(preset.card_path, "synth", "c", status="pass", features={"notes": []},
                                 calibration=CLEAN, engine=CLEAN)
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
        def r(status, stored, engine=CLEAN, known=None):
            return tier.Result("x", "synth", "c", status=status, stored_status=stored, engine=engine, known=known)
        fall = {"status": "fail", "over": {"f0_cents": 9.54}, "self_varies": []}
        same = [r("pass", "pass"), r("listen", "listen"), r("pass", "listen"),
                r("fail", "fail", dict(CLEAN, f0_cents=9.54), fall),
                r("fail", "fail", dict(CLEAN, f0_cents=9.5401), fall),  # rounding only
                r("pass", "fail", CLEAN, fall)]
        self.assertEqual(tier.gate(same), [], [x.regression for x in same])
        worse = [r("listen", "pass"), r("not run", "fail", None, fall), r("fail", None, dict(CLEAN, level_db=0.6)),
                 r("fail", "fail", dict(CLEAN, f0_cents=9.56), fall),  # a known failure got worse
                 r("fail", "fail", dict(CLEAN, f0_cents=9.54, level_db=0.6), fall),  # a second metric fails
                 r("fail", "fail", dict(CLEAN, level_db=0.6)),  # stored failing, but not in known-failures.json
                 r("listen", "listen", dict(CLEAN, envelope_db=1.6))]  # noisy metrics are gated too
        self.assertEqual(tier.gate(worse), worse)
        self.assertIn("f0_cents 9.56: was 9.54, larger now", worse[3].regression)
        self.assertEqual(worse[4].regression, ["level_db 0.6 > 0.5: was under tolerance"])

    def stored(self, folder, status, engine, accept=(), calibration=CLEAN):
        preset = driver.make_preset(SINE)
        result = tier.Result(preset.card_path, "synth", "c", status=status, features={"notes": []},
                             calibration=calibration, engine=engine)
        return tier.store([result], [preset], "abc", folder, accept=accept, log=lambda _: None), preset

    def test_store_refuses_to_write_anything_worse_unless_accepted(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp) / "refs"
            fail = dict(CLEAN, f0_cents=9.54)
            self.stored(folder, "pass", CLEAN)
            before = tier.stored_path(driver.make_preset(SINE), folder).read_text()
            with self.assertRaises(tier.StoreRefused) as refused:
                self.stored(folder, "fail", fail)
            self.assertIn("pass when stored, fail now", str(refused.exception))
            self.assertEqual(tier.stored_path(driver.make_preset(SINE), folder).read_text(), before, "nothing written")
            self.assertEqual(tier.load_known(folder / "known-failures.json"), {})
            self.stored(folder, "fail", fail, accept=["GEN Sine Sub"])
            known = tier.load_known(folder / "known-failures.json")
            self.assertEqual(known, {SINE.relative_to(FIRMWARE / "pack").as_posix():
                                     {"status": "fail", "over": {"f0_cents": 9.54}, "self_varies": []}})
            self.stored(folder, "fail", fail)  # the same again: no acceptance needed
            self.stored(folder, "fail", dict(CLEAN, f0_cents=5.0))  # better
            with self.assertRaisesRegex(tier.StoreRefused, "level_db 0.6 > 0.5: was under tolerance"):
                self.stored(folder, "fail", dict(CLEAN, f0_cents=5.0, level_db=0.6))
            with self.assertRaisesRegex(tier.StoreRefused, "would be dropped"):
                preset = driver.make_preset(SINE)
                tier.store([tier.Result(preset.card_path, "synth", "c", status="not run")], [preset], "abc", folder,
                           log=lambda _: None)

    def test_store_logs_a_stored_preset_now_excluded(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp) / "refs"
            _, preset = self.stored(folder, "pass", CLEAN)
            lines = []
            excluded = tier.Result(preset.card_path, "synth", "c", status="not run",
                                   excluded="names 1 sample(s) its card folder lacks (x.wav)")
            tier.store([excluded], [preset], "abc", folder, log=lines.append)
            self.assertFalse(tier.stored_path(preset, folder).exists(), "dropped")
            self.assertEqual(len(lines), 1, lines)
            self.assertIn(f"DROPPED {preset.card_path}", lines[0])
            self.assertIn("x.wav", lines[0])

    def test_stored_files_are_readable(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp) / "refs"
            _, preset = self.stored(folder, "fail", dict(CLEAN, f0_cents=9.541234), accept=["GEN Sine Sub"])
            text = tier.stored_path(preset, folder).read_text()
            self.assertGreater(len(text.splitlines()), 10, "one key a line, not one long line")
            data = json.loads(text)
            self.assertEqual(data["engine"]["f0_cents"], 9.541, "stored at SIGNIFICANT digits")
            self.assertIn('\n "presets": {\n', (folder / "known-failures.json").read_text())

    def test_store_takes_pack_presets_only(self):
        factory = driver.Preset(Path("/somewhere/sdcard"), "SYNTHS/000 X.XML", "synth", [], [], "h", "s")
        with self.assertRaisesRegex(RuntimeError, "inside the repo"):
            tier.store([tier.Result("x", "synth", "c")], [factory], "abc", ROOT / "parity" / "references" / "x")


if __name__ == "__main__":
    unittest.main()
