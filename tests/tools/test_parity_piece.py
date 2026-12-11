"""Piece Parity's tools (E17, spec §9.3, tools/parity/piece.py) on synthetic signals and made-up Recipe files: no
delugemu, no Engine, nothing from the factory card."""

import array
import copy
import functools
import json
import math
import random
import sys
import tempfile
import unittest
import wave
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))  # run as a script too: `tests` and `tools` import from the repo root
from tools.parity import piece, piece_reference  # noqa: E402

RATE = piece.RATE


def tone(seconds, freq=220.0, amp=0.25, right_gain=1.0, gain_db=0.0, delay_s=0.0, beats=True, seed=1):
    """A stereo test signal with an envelope worth aligning: a tone gated on every beat (120 BPM) plus a little
    noise, `delay_s` later, `gain_db` louder. Each call gets its own copy (the same signal is made once)."""
    made = _tone(seconds, freq, amp, right_gain, gain_db, delay_s, beats, seed)
    out = copy.copy(made)
    out.left, out.right, out.pl, out.pr = (array.array("d", x) for x in (made.left, made.right, made.pl, made.pr))
    return out


@functools.lru_cache(maxsize=None)
def _tone(seconds, freq, amp, right_gain, gain_db, delay_s, beats, seed):
    rng = random.Random(seed)
    g = 10 ** (gain_db / 20)
    n = int(seconds * RATE)
    left, right = array.array("d"), array.array("d")
    lead = int(delay_s * RATE)
    for i in range(n):
        t = (i - lead) / RATE
        if t < 0:
            v = 0.0
        else:
            env = math.exp(-((t % 0.5) * 8)) if beats else 1.0
            v = amp * env * math.sin(2 * math.pi * freq * t) + 0.002 * (rng.random() - 0.5)
        left.append(v * g)
        right.append(v * g * right_gain)
    return piece.Audio(left, right)


class AlignTest(unittest.TestCase):
    def test_finds_a_delay_within_50_ms(self):
        ref = tone(3.0)
        later = tone(3.0, delay_s=0.023)
        lag, corr = piece.align(piece.envelope(ref), piece.envelope(later))
        self.assertEqual(lag, 23)  # the other's time = the Reference's + 23 ms
        self.assertGreater(corr, 0.99)
        lag, _ = piece.align(piece.envelope(later), piece.envelope(ref))
        self.assertEqual(lag, -23)

    def test_identical_renders_align_at_zero(self):
        ref = tone(2.0)
        self.assertEqual(piece.align(piece.envelope(ref), piece.envelope(ref))[0], 0)

    def test_overlap_is_the_stretch_both_hold(self):
        a, b = tone(1.0), tone(1.0)
        self.assertEqual(piece.overlap(a, b, 441), (0, 441, a.n - 441))
        self.assertEqual(piece.overlap(a, b, -441), (441, 0, a.n - 441))


class LevelsTest(unittest.TestCase):
    def test_the_same_render_compares_at_zero(self):
        ref = tone(9.0)
        metrics, details = piece.level_check(ref, ref)
        self.assertEqual(metrics, {"rms": 0.0, "window": 0.0, "band": 0.0, "balance": 0.0, "tail": None})
        self.assertEqual(details["lag_ms"], 0)
        self.assertEqual(len(details["reference"]["windows"]), 2, "two whole 4 s windows; the last 1 s isn't judged")
        self.assertEqual(len(details["reference"]["bands"]), 9, "octave bands 40 Hz to 20 kHz")

    def test_a_gain_shows_on_every_level_metric_but_balance(self):
        ref = tone(9.0)
        metrics, _ = piece.level_check(ref, tone(9.0, gain_db=1.2))
        self.assertAlmostEqual(metrics["rms"], 1.2, places=3)
        self.assertAlmostEqual(metrics["window"], 1.2, places=3)
        self.assertAlmostEqual(metrics["band"], 1.2, places=2)
        self.assertAlmostEqual(metrics["balance"], 0.0, places=3)

    def test_a_delayed_render_is_aligned_before_it_is_measured(self):
        ref = tone(9.0)
        metrics, details = piece.level_check(ref, tone(9.0, delay_s=0.031, gain_db=0.5))
        self.assertEqual(details["lag_ms"], 31)
        self.assertAlmostEqual(metrics["rms"], 0.5, places=2)
        self.assertLess(metrics["window"], 0.55)

    def test_balance_is_left_over_right(self):
        ref = tone(5.0)
        metrics, details = piece.level_check(ref, tone(5.0, right_gain=10 ** (-1.5 / 20)))
        self.assertAlmostEqual(metrics["balance"], 1.5, places=3)
        self.assertAlmostEqual(details["other"]["balance"], 1.5, places=3)

    def test_quiet_bands_are_not_judged(self):
        # Values 40 dB under the loudest on both sides are noise floor: a big difference there doesn't count.
        self.assertEqual(piece._judged_max([-10.0, -60.0], [-10.5, -90.0]), 0.5)
        self.assertEqual(piece._judged_max([-10.0, -60.0], [-10.5, -45.0]), 15.0)
        self.assertIsNone(piece._judged_max([-120.0], [-130.0]))

    def test_values_under_the_floor_over_tolerance_are_listed_not_judged(self):
        # Spec §9.3's table has no 40 dB floor: what it hides goes in the report's reasons, the verdict unchanged.
        ref = {"windows": [-20.0, -20.0], "bands": [-70.0, -20.0, -30.0]}
        other = {"windows": [-20.5, -20.0], "bands": [-75.0, -20.2, -30.1]}
        self.assertEqual(piece._judged_max(ref["bands"], other["bands"]), 0.2)
        self.assertEqual(piece.unjudged_over(ref["bands"], other["bands"], 1.5), [(0, 5.0)])
        self.assertEqual(piece.unjudged_reasons({"reference": ref, "other": other}), [
            "not judged, under the 40 dB floor: band 40-80 Hz differs 5 dB (> 1.5; Reference -70, other -75 dBFS)"])

    def test_band_edges_are_octaves_from_40_hz_to_20_khz(self):
        self.assertEqual(piece.BAND_EDGES[0], 40.0)
        self.assertEqual(piece.BAND_EDGES[-1], 20000.0)
        for lo, hi in zip(piece.BAND_EDGES[:-2], piece.BAND_EDGES[1:-1]):
            self.assertEqual(hi, 2 * lo)


class JudgeTest(unittest.TestCase):
    def test_tolerances_are_the_specs(self):
        # Spec §9.3's starting tolerances. Never loosen one to pass (spec §9.5). "tail" (E18) is the 4 s windows
        # after a Drop or Break, at the 4 s window's tolerance.
        self.assertEqual(piece.TOLERANCES, {"rms": 1.0, "window": 1.5, "band": 1.5, "balance": 1.0, "tail": 1.5})

    def test_over_a_tolerance_fails(self):
        status, reasons = piece.judge({"rms": 1.1, "window": 0.2, "band": 0.1, "balance": 0.0},
                                      {"rms": 0.1, "window": 0.1, "band": 0.1, "balance": 0.0})
        self.assertEqual(status, "fail")
        self.assertEqual(reasons, ["rms 1.1 > 1"])

    def test_noise_above_half_a_tolerance_listens(self):
        status, reasons = piece.judge({"rms": 0.2, "window": 0.9, "band": 0.1, "balance": 0.0},
                                      {"rms": 0.1, "window": 0.8, "band": 0.1, "balance": 0.0})
        self.assertEqual(status, "listen")
        self.assertEqual(reasons, ["self-variation window 0.8 > 0.75"])

    def test_noise_never_turns_a_fail_into_a_listen(self):
        # Decision #10: over a tolerance stays fail, the noise only adds a reason to listen.
        status, reasons = piece.judge({"rms": 0.2, "window": 2.0, "band": 0.1, "balance": 0.0},
                                      {"rms": 0.1, "window": 1.9, "band": 0.1, "balance": 0.0})
        self.assertEqual(status, "fail")
        self.assertIn("listen too", reasons[0])

    def test_no_calibration_never_passes(self):
        self.assertEqual(piece.judge({"rms": 0.0, "window": 0.0, "band": 0.0, "balance": 0.0}, None)[0], "listen")

    def test_a_piece_is_its_worst_check(self):
        r = piece.PieceResult("dub", 7, checks={"recipe": {"status": "pass"}, "notes": {"status": "fail"},
                                                "levels": {"status": "listen"}})
        self.assertEqual(r.status, "fail")
        self.assertEqual(r.badness(), math.inf, "a check-1 or check-2 failure is the worst kind")
        self.assertEqual(piece.PieceResult("dub", 7).status, "not run")

    def test_a_check_that_failed_outranks_one_that_didnt_run(self):
        r = piece.PieceResult("dub", 7, checks={"recipe": {"status": "fail"}, "notes": {"status": "not run"},
                                                "levels": {"status": "pass"}})
        self.assertEqual(r.status, "fail")


# A Recipe file as the firmware's serializer writes it (tags and attributes on lines of their own) and the same
# Recipe as the Engine's writer (engine/core/perform_state.cpp) writes it. Pack/ paths only.
FIRMWARE_RECIPE = """<?xml version="1.0" encoding="UTF-8"?>
<generativeRecipe
\tgenre="techno-dub"
\tgenreVersion="7"
\ttempo="11700"
\tswing="0"
\tswingInterval="0"
\tkey="5"
\tscale="minor"
\tseed="7">
\t<macros
\t\tenergy="1600"
\t\tdensity="1600"
\t\tcomplexity="1600"
\t\tmotion="1600" />
\t<part
\t\tname="SUB"
\t\ttake="0"
\t\toctave="0"
\t\tenergyBias="0"
\t\tsound="SYNTHS/GENERATIVE/GEN Dub Sub.XML" />
\t<lane
\t\tname="kick"
\t\tsound="SAMPLES/DRUMS/Block/GEN Wood 1.wav" />
\t<variant
\t\tset="build"
\t\tpick="noroll" />
</generativeRecipe>
"""
ENGINE_RECIPE = ('<?xml version="1.0" encoding="UTF-8"?>\n<generativeRecipe\n\tgenre="techno-dub"\n\tgenreVersion="7"'
                 '\n\ttempo="11700"\n\tswing="0"\n\tswingInterval="0"\n\tkey="5"\n\tscale="minor"\n\tseed="7">\n'
                 '<macros\n\tenergy="1600"\n\tdensity="1600"\n\tcomplexity="1600"\n\tmotion="1600" />\n<part\n\t'
                 'name="SUB"\n\ttake="0"\n\toctave="0"\n\tenergyBias="0"\n\tsound="SYNTHS/GENERATIVE/GEN Dub Sub.XML" '
                 '/>\n<lane\n\tname="kick"\n\tsound="SAMPLES/DRUMS/Block/GEN Wood 1.wav" />\n<variant\n\tset="build"'
                 '\n\tpick="noroll" />\n</generativeRecipe>\n')


class RecipeTest(unittest.TestCase):
    def test_the_two_writers_layouts_read_the_same(self):
        self.assertEqual(piece.recipe_fields(ENGINE_RECIPE), piece.recipe_fields(FIRMWARE_RECIPE))
        self.assertEqual(piece.recipe_diff(ENGINE_RECIPE, FIRMWARE_RECIPE), [])
        fields = piece.recipe_fields(FIRMWARE_RECIPE)
        self.assertEqual(fields["recipe.tempo"], "11700")
        self.assertEqual(fields["part[SUB].sound"], "SYNTHS/GENERATIVE/GEN Dub Sub.XML")
        self.assertEqual(fields["lane[kick].sound"], "SAMPLES/DRUMS/Block/GEN Wood 1.wav")
        self.assertEqual(fields["variant[build].pick"], "noroll")
        self.assertEqual(fields["macros.energy"], "1600")

    def test_every_differing_field_is_named(self):
        other = (ENGINE_RECIPE.replace('tempo="11700"', 'tempo="11800"')
                 .replace("GEN Wood 1.wav", "GEN Wood 2.wav").replace('\n<variant\n\tset="build"\n\tpick="noroll" />',
                                                                       ""))
        self.assertEqual(piece.recipe_diff(other, FIRMWARE_RECIPE), [
            "lane[kick].sound: Engine SAMPLES/DRUMS/Block/GEN Wood 2.wav, Reference SAMPLES/DRUMS/Block/GEN Wood 1.wav",
            "recipe.tempo: Engine 11800, Reference 11700",
            "variant[build].pick: Engine -, Reference noroll",
            "variant[build].present: Engine -, Reference 1",
        ])

    def test_sound_events_compare_as_lines_without_stamps(self):
        ref = ["1.2345: gen_next_recipe taken", "1.3000: gen_sound SUB - pick mode=3 prio=2 arp=0 X porta=1 vol=2",
               "1.3100: gen_row_level DRUMS KICK volume=76 played=1", "gen_sound_missing sounds=2"]
        eng = ["gen_sound SUB - pick mode=3 prio=2 arp=0 X porta=1 vol=2", "gen_row_level DRUMS KICK volume=76 played=1",
               "gen_sound_missing sounds=2", "gen_status STOPPED|"]
        self.assertEqual(piece.sounds_diff(eng, ref), [])
        eng[0] = eng[0].replace("pick", "fallback")
        self.assertEqual(piece.sounds_diff(eng, ref), [
            "Engine only: gen_sound SUB - fallback mode=3 prio=2 arp=0 X porta=1 vol=2",
            "Reference only: gen_sound SUB - pick mode=3 prio=2 arp=0 X porta=1 vol=2"])

    def test_check_1_needs_both_files_and_the_references_events(self):
        meta = {"recipe_file": FIRMWARE_RECIPE, "events": ["gen_sound SUB - pick X"]}
        self.assertEqual(piece.check_recipe(ENGINE_RECIPE, ["gen_sound SUB - pick X"], meta), ("pass", []))
        self.assertEqual(piece.check_recipe("", [], meta)[0], "not run")
        status, reasons = piece.check_recipe(ENGINE_RECIPE, ["gen_sound SUB - pick X"], dict(meta, events=[]))
        self.assertEqual(status, "fail")
        self.assertIn("the Reference sent no sound events at its entry", reasons)

    def test_engine_events_are_read_from_its_stderr(self):
        err = "render: gen_start at 5.3 s\nevent 5.331 gen_sound SUB - pick X\nevent 6.000 1.0000: gen_status A|\n"
        self.assertEqual(piece.engine_events(err), ["gen_sound SUB - pick X", "1.0000: gen_status A|"])
        self.assertEqual(piece_reference.event_text("12.3456: gen_sound a"), "gen_sound a")
        self.assertEqual(piece_reference.event_text("gen_sound a: b"), "gen_sound a: b")
        fused = "gen_page_leds song=1 keyboa\ufffd\x00!{\x01\x03@\x0178.6580: gen_recipe_save quick saved name=X 7"
        self.assertEqual(piece_reference.event_text(fused), "gen_recipe_save quick saved name=X 7")
        self.assertEqual(piece_reference.SAVED.search(fused).group(1), "X 7")
        self.assertTrue(piece_reference.garbled(fused))
        self.assertFalse(piece_reference.garbled("gen_sound DRUMS KICK pick mode=0 prio=2 SAMPLES/x 1.5: y.wav"))
        self.assertEqual(piece_reference.event_text("gen_sound DRUMS KICK pick SAMPLES/x 1.5: y.wav"),
                         "gen_sound DRUMS KICK pick SAMPLES/x 1.5: y.wav", "a clean line keeps a stamp-like text")


class RefusalTest(unittest.TestCase):
    def test_a_dire_reference_says_when_in_piece_time_and_what_would_run_it(self):
        late = {"cpu_direness_max": 10, "direness_reads": 608, "dire_reads": [[48.2, 10], [49.0, 3], [49.5, 1]]}
        text = piece.dire_summary(late)
        self.assertIn("from about 47.6 s to 48.9 s of the Piece", text)
        self.assertIn("Runnable as a Piece of about 46 s", text)
        early = {"cpu_direness_max": 14, "direness_reads": 608, "dire_reads": [[14.6, 8], [59.5, 2]]}
        self.assertIn("Dire from early on", piece.dire_summary(early))
        self.assertIsNone(piece.dire_summary({"cpu_direness_max": 0, "dire_reads": []}))

    def test_refusal_reads_the_metadata(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "m.json"
            self.assertEqual(piece.refusal(path), "not captured")
            path.write_text(json.dumps({"ok": False, "error": "boot failed"}))
            self.assertEqual(piece.refusal(path), "boot failed")


class NotesTest(unittest.TestCase):
    def test_no_render_is_not_run(self):
        with tempfile.TemporaryDirectory() as tmp:
            status, reasons = piece.check_notes(Path(tmp) / "x.wav", piece.Piece("dub", 7), Path(tmp) / "none", tmp)
        self.assertEqual(status, "not run")

    def test_the_32_bit_copy_keeps_every_sample(self):
        with tempfile.TemporaryDirectory() as tmp:
            src, dst = Path(tmp) / "a.wav", Path(tmp) / "b.wav"
            samples = [0, 1, -1, 2 ** 23 - 1, -2 ** 23, 12345]
            with wave.open(str(src), "wb") as w:
                w.setnchannels(2)
                w.setsampwidth(3)
                w.setframerate(RATE)
                w.writeframes(b"".join((s & 0xFFFFFF).to_bytes(3, "little") for s in samples))
            piece.s32_copy(src, dst)
            with wave.open(str(dst), "rb") as w:
                self.assertEqual((w.getsampwidth(), w.getnchannels()), (4, 2))
                raw = w.readframes(w.getnframes())
            self.assertEqual([int.from_bytes(raw[i:i + 4], "little", signed=True) >> 8 for i in range(0, len(raw), 4)],
                             samples)


class ReportTest(unittest.TestCase):
    def results(self):
        a = piece.PieceResult("dub", 7, checks={k: {"status": "pass", "reasons": []}
                                                for k in ("recipe", "notes", "levels")})
        b = piece.PieceResult("dub", 12345, checks={"recipe": {"status": "pass", "reasons": []},
                                                    "notes": {"status": "pass", "reasons": []},
                                                    "levels": {"status": "fail", "reasons": ["rms 1.2 > 1"]}},
                              engine={"rms": 1.2, "window": 0.3, "band": 0.2, "balance": 0.1})
        c = piece.PieceResult("house", 7, error="no Reference: boom")
        return [a, b, c]

    def test_counts_per_verdict_and_per_check(self):
        c = piece.counts(self.results())
        self.assertEqual(c["pieces"], {"pass": 1, "fail": 1, "not run": 1})
        self.assertEqual(c["levels"], {"pass": 1, "fail": 1, "not run": 1})

    def test_the_report_never_goes_inside_the_repo(self):
        with self.assertRaises(RuntimeError):
            piece.report(self.results(), piece.driver.ROOT / "parity" / "pieces.md", {})

    def test_the_repo_gets_counts_only(self):
        with tempfile.TemporaryDirectory() as tmp:
            results_path = Path(tmp) / "results.json"
            piece.write_results(self.results(), results_path, {"firmware_commit": "abcdef1234", "genres": 2,
                                                               "seeds": [7, 12345], "seconds": 60.0})
            lines = piece.summary_lines(results_path)
            self.assertEqual(len(lines), 1)
            self.assertIn("3 Pieces", lines[0])
            self.assertIn("1 pass, 1 fail, 0 listen, 1 not run", lines[0])
            for leak in ("dub", "house", "boom", "rms 1.2"):
                self.assertNotIn(leak, lines[0])
            report_path = Path(tmp) / "report.md"
            report_path.write_text("# Parity report: pack\n\nStatus: x.\n")
            piece.update_repo_report(report_path, lines)
            piece.update_repo_report(report_path, ["second"])
            text = report_path.read_text()
            self.assertTrue(text.startswith("# Parity report: pack\n\nStatus: x.\n\n## Pieces\n"))
            self.assertEqual(text.count(piece.REPORT_BEGIN), 1)
            self.assertIn("- second\n", text)
            self.assertNotIn("3 Pieces", text)
            self.assertEqual(piece.summary_lines(Path(tmp) / "none.json"), [])

    def test_a_passing_pieces_unjudged_lines_are_listed(self):
        # The floor changes a verdict only in a passing Piece: its "not judged" lines must reach the report too.
        a = piece.PieceResult("dub", 7, checks={"recipe": {"status": "pass", "reasons": []},
                                                "notes": {"status": "pass", "reasons": []},
                                                "levels": {"status": "pass", "reasons": [
                                                    "not judged, under the 40 dB floor: band 40-80 Hz differs 4 dB"]}})
        quiet = piece.PieceResult("dub", 12345, checks={k: {"status": "pass", "reasons": []}
                                                        for k in ("recipe", "notes", "levels")})
        with tempfile.TemporaryDirectory() as tmp:
            text = piece.report([a, quiet], Path(tmp) / "report.md", {}).read_text()
        reasons = text.split("## Reasons, worst first")[1]
        self.assertIn("- **dub seed 7** (pass)", reasons)
        self.assertIn("check 3: not judged, under the 40 dB floor: band 40-80 Hz differs 4 dB", reasons)
        self.assertNotIn("dub seed 12345", reasons)

    def test_the_repo_counts_keep_the_blank_line_before_the_next_section(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "report.md"
            path.write_text(f"# R\n\n## Pieces\n\n{piece.REPORT_BEGIN}\n\n- old\n\n{piece.REPORT_END}\n\n## Song FX\n\nx\n")
            piece.update_repo_report(path, ["new"])
            piece.update_repo_report(path, ["new"])
            self.assertEqual(path.read_text(), f"# R\n\n## Pieces\n\n{piece.REPORT_BEGIN}\n\n- new\n\n"
                                               f"{piece.REPORT_END}\n\n## Song FX\n\nx\n")

    def test_the_results_round_trip_as_json(self):
        data = json.loads(json.dumps([r.summary() for r in self.results()]))
        self.assertEqual([d["status"] for d in data], ["pass", "fail", "not run"])


def write_wav24(path, audio):
    """24-bit stereo: each sample rounded and clamped, its two's complement's low 3 bytes, little-endian."""
    samples = array.array("i", (max(-2 ** 23, min(2 ** 23 - 1, int(round(v * 2 ** 23))))
                                for pair in zip(audio.left, audio.right) for v in pair))
    if sys.byteorder != "little":
        samples.byteswap()
    four = samples.tobytes()
    frames = bytearray(len(samples) * 3)
    for i in range(3):  # drop each sample's top byte (the sign extension)
        frames[i::3] = four[i::4]
    with wave.open(str(path), "wb") as w:
        w.setnchannels(2)
        w.setsampwidth(3)
        w.setframerate(RATE)
        w.writeframes(bytes(frames))


class StoredCheckTest(unittest.TestCase):
    """The pack Piece's CI check (no delugemu): the Engine against the stored Reference, with a fake Engine."""

    @classmethod
    def setUpClass(cls):
        ref = tone(9.0)
        cls.ref_details = piece.level_check(ref, ref)[1]  # the same for every test: measured once

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = Path(self.tmp.name)
        details = copy.deepcopy(self.ref_details)
        self.stored = {"format": 1, "firmware_commit": "x", "genre": "techno-dub", "seed": 7, "entropy": 7,
                       "seconds": 9.0, "picks": [["part", 1, "SYNTHS/GENERATIVE/GEN Dub Sub.XML"]],
                       "checks": {"recipe": "pass", "notes": "pass", "levels": "pass"},
                       "recipe_file": FIRMWARE_RECIPE, "sound_lines": ["gen_sound SUB - pick X"],
                       "lag_ms": 0, "seconds_judged": details["seconds"], "reference": details["reference"],
                       "calibration": {"rms": 0.01, "window": 0.1, "band": 0.1, "balance": 0.0},
                       "engine": {"rms": 0.0, "window": 0.0, "band": 0.0, "balance": 0.0}}
        self.path = self.dir / "stored.json"

    def tearDown(self):
        self.tmp.cleanup()

    def check(self, gain_db=0.0, recipe=ENGINE_RECIPE, events="event 1.0 gen_sound SUB - pick X\n", code=0,
              notes=("pass", ["ok"]), render="generator_render", audio=None):
        self.path.write_text(json.dumps(self.stored))
        audio = tone(9.0, gain_db=gain_db) if audio is None else audio

        def fake(p, engine, card, out_dir, card_cache=None):
            self.assertEqual(p.picks, (("part", 1, "SYNTHS/GENERATIVE/GEN Dub Sub.XML"),))
            self.assertEqual(card.name, "pack", "the pack Piece renders on pack/")
            wav, rec = out_dir / "e.wav", out_dir / "e.xml"
            write_wav24(wav, audio)
            rec.write_text(recipe)
            return code, events, wav, out_dir / "e.json", rec

        with mock.patch.object(piece, "run_engine", side_effect=fake), \
                mock.patch.object(piece, "check_notes", return_value=notes):
            return piece.stored_check("engine", self.dir, self.path, render=render)

    def test_the_same_render_passes(self):
        r, regressions = self.check()
        self.assertEqual(regressions, [])
        self.assertEqual(r.status, "pass")
        self.assertEqual(r.checks["notes"]["status"], "pass")

    def test_the_stored_references_dump_losses_are_a_reason_not_a_regression(self):
        # The stored levels are the Reference's with the silence put back (E29); the windows holding it are named.
        self.stored["dump_lost"] = [[5.05, 516]]
        r, regressions = self.check()
        self.assertEqual(regressions, [])
        self.assertEqual(r.checks["levels"]["status"], "pass")
        reasons = r.checks["levels"]["reasons"]
        self.assertTrue(any("lost 516 frames" in reason for reason in reasons))
        self.assertIn("silence put back (E29): the Reference's 516 frames at 5 s (in 4 s window 2)", reasons)
        self.assertEqual(r.status, "pass")

    def test_a_check_that_stops_running_is_a_regression(self):
        # gen_emu.py check timing out or killed reads as "not run": CI must not stay green on it.
        _, regressions = self.check(notes=("not run", ["gen_emu.py check exit timeout"]))
        self.assertEqual(regressions, ["check 2 is not run, stored pass: gen_emu.py check exit timeout"])
        _, regressions = self.check(render=None)
        self.assertEqual(regressions, ["check 2 is not run, stored pass: no generator_render given"])
        _, regressions = self.check(notes=("fail", ["BAD e.wav: silent in 2 bar(s)"]))
        self.assertEqual(regressions, ["check 2 is fail, stored pass: BAD e.wav: silent in 2 bar(s)"])

    def test_stored_without_a_render_refuses_to_run(self):
        from tools.parity import __main__ as cli

        with mock.patch.object(piece, "stored_check") as stored_check:
            code = cli.main(["pieces", "--stored", "--render", str(self.dir / "none")])
        self.assertEqual(code, 1)
        stored_check.assert_not_called()

    def test_a_level_change_over_tolerance_is_a_regression(self):
        r, regressions = self.check(gain_db=1.6)
        self.assertEqual(r.checks["levels"]["status"], "fail")
        self.assertTrue(any(line.startswith("check 3 is fail") for line in regressions), regressions)
        self.assertTrue(any(line.startswith("rms 1.6 > 1") for line in regressions), regressions)

    def test_a_different_recipe_or_sound_is_a_regression(self):
        _, regressions = self.check(recipe=ENGINE_RECIPE.replace('key="5"', 'key="6"'))
        self.assertEqual(len(regressions), 1)
        self.assertIn("recipe.key: Engine 6, Reference 5", regressions[0])
        _, regressions = self.check(events="event 1.0 gen_sound SUB - fallback X\n")
        self.assertIn("Engine only: gen_sound SUB - fallback X", regressions[0])

    def test_an_engine_that_fails_is_a_regression(self):
        r, regressions = self.check(code=1)
        self.assertEqual(r.status, "not run")
        self.assertEqual(len(regressions), 1)

    def test_a_check_1_or_2_fail_is_always_a_regression(self):
        # Stored as fail or not: a different Recipe or different notes is never a known failure to keep.
        self.stored["checks"].update(recipe="fail", notes="fail")
        _, regressions = self.check(recipe=ENGINE_RECIPE.replace('key="5"', 'key="6"'),
                                    notes=("fail", ["BAD e.wav: silent in 1 bar(s)"]))
        self.assertEqual(len(regressions), 2, regressions)
        self.assertTrue(regressions[0].startswith("check 1 is fail, stored fail"), regressions)
        self.assertEqual(regressions[1], "check 2 is fail, stored fail: BAD e.wav: silent in 1 bar(s)")

    def test_store_pack_refuses_a_check_1_or_2_fail(self):
        from tools.parity import __main__ as cli

        for check in ("recipe", "notes"):
            checks = {k: {"status": "pass", "reasons": []} for k in ("recipe", "notes", "levels")}
            checks[check] = {"status": "fail", "reasons": ["differs"]}
            r = piece.PieceResult("techno-dub", 7, checks=checks, engine={"rms": 0.0})
            with mock.patch.object(piece, "run", return_value=[r]), \
                    mock.patch.object(piece, "write_stored") as write_stored, \
                    mock.patch.object(piece, "cached") as cached:
                code = cli.main(["pieces", "--store-pack", "--render", str(self.dir / "none")])
            self.assertEqual(code, 1, check)
            write_stored.assert_not_called()
            cached.assert_not_called()

    def tail_case(self, lag_s):
        """A stored pack Piece with a made-up Break at 5 s (Reference time) and a stored lag: the Reference and the
        Engine's render are the same signal, 10 dB quieter from the Break on, the Engine's `lag_s` later (earlier if
        negative). Returns the live level_check's details for the same pair, the tail values stored_check must
        reproduce."""
        def stepped(delay_s):
            audio = tone(14.0, delay_s=delay_s)
            at = int(round((5.0 + delay_s) * RATE))
            g = 10 ** (-10 / 20)
            for ch in (audio.left, audio.right):
                for i in range(at, len(ch)):
                    ch[i] *= g
            return piece.Audio(audio.left, audio.right)  # Audio keeps running sums: build it after the change

        ref, engine = stepped(max(0.0, -lag_s)), stepped(max(0.0, lag_s))
        _, details = piece.level_check(ref, engine, events=[("break", 5.0 + max(0.0, -lag_s))])
        self.assertEqual(details["lag_ms"], round(lag_s * 1000))
        self.assertEqual(len(details["tail"]), 1)
        self.stored.update(seconds=14.0, lag_ms=details["lag_ms"], seconds_judged=details["seconds"],
                           reference=details["reference"],
                           tail=[{k: e[k] for k in ("kind", "seconds", "reference")} for e in details["tail"]])
        self.stored["engine"]["tail"] = 0.0
        return engine, details

    def test_the_stored_tail_windows_follow_the_stored_lag(self):
        # E26: stored_check finds the Engine's tail windows at the stored Reference's Drop/Break times moved by the
        # stored alignment: the same windows the live level_check measures, for a lag either way.
        for lag_s in (0.031, -0.024):
            with self.subTest(lag_s=lag_s):
                engine, details = self.tail_case(lag_s)
                r, regressions = self.check(audio=engine)
                self.assertEqual(regressions, [])
                self.assertEqual(r.details["engine"]["tail"], details["tail"])
                self.assertEqual(len(r.details["engine"]["tail"][0]["other"]), 2, "two 4 s windows in the 8 s")
                self.assertEqual(r.engine["tail"], 0.0)

    def test_a_tail_change_over_tolerance_is_a_regression(self):
        engine, _ = self.tail_case(0.031)
        at = int(round(5.031 * RATE))
        g = 10 ** (2.0 / 20)
        for ch in (engine.left, engine.right):
            for i in range(at, at + int(piece.TAIL_S * RATE)):
                ch[i] *= g
        r, regressions = self.check(audio=piece.Audio(engine.left, engine.right))
        self.assertGreater(r.engine["tail"], piece.TOLERANCES["tail"])
        self.assertTrue(any(line.startswith("tail ") for line in regressions), regressions)

    def test_a_stored_metric_over_tolerance_no_longer_measured_is_a_regression(self):
        # As tier.worse(): a known failure that stops being measured can't stay green unseen. This Piece has no tail
        # windows, so its tail metric is None now.
        self.stored["checks"]["levels"] = "fail"
        self.stored["engine"]["tail"] = 2.5
        r, regressions = self.check()
        self.assertIsNone(r.engine["tail"])
        self.assertEqual(regressions, ["tail no longer measured (was 2.5)"])

    def test_a_known_failure_may_stay_but_not_grow(self):
        self.stored["checks"]["levels"] = "fail"
        self.stored["engine"].update(rms=1.6, window=1.6, band=1.6)
        self.assertEqual(self.check(gain_db=1.6)[1], [])
        self.assertTrue(any(line.startswith("rms") for line in self.check(gain_db=1.8)[1]))


class DumpLossTest(unittest.TestCase):
    """delugemu's dump against the firmware's sample timer (E28, piece_reference.dump_losses and DirenessWatch)."""

    @staticmethod
    def rows(shorts, start_timer=1000, jitter=(16, -16)):
        """100 ms steps: the sample timer grows 4410 frames a step, the dump by 4410 less `shorts[k]` (plus jitter)."""
        rows, t, dump, timer = [(0.0, 0, start_timer)], 0.0, 0, start_timer
        for k, short in enumerate(shorts):
            t += 0.1
            timer = (timer + 4410) & 0xFFFFFFFF
            dump += (4410 - short + jitter[k % len(jitter)]) * 8
            rows.append((t, dump, timer))
        return rows

    def test_steps_within_the_edge_jitter_lose_nothing(self):
        self.assertEqual(piece_reference.dump_losses(self.rows([0] * 50)), [])

    def test_a_short_step_is_a_loss_and_a_run_of_them_one_loss(self):
        shorts = [0] * 10 + [512] + [0] * 10 + [256, 640, 128] + [0] * 5
        losses = piece_reference.dump_losses(self.rows(shorts, jitter=(0,)))
        self.assertEqual(losses, [[1.1, 512], [2.2, 1024]])

    def test_the_sample_timer_may_wrap(self):
        losses = piece_reference.dump_losses(self.rows([0, 0, 512, 0], start_timer=0xFFFFFFFF - 6000, jitter=(0,)))
        self.assertEqual(losses, [[0.3, 512]])

    def test_the_watch_reads_dump_and_timer_after_every_step_in_piece_time(self):
        rows = self.rows([0] * 12 + [516] + [0] * 7, jitter=(0,))

        class Emu:
            t = 5_000_000_000
            k = 0

            def __init__(self):
                self.s = mock.Mock()
                self.s.q.hmp.side_effect = self.hmp

            def hmp(self, command):
                address = int(command.split()[-1], 16)
                value = rows[self.k][2] if address == 0x2000 else 0  # 0x1000: cpuDireness
                return f"{address:#010x}: {value:#010x}"

            def dump_size(self):
                return rows[self.k][1]

            def run_to(self, ns, each_step=None):
                while self.t < ns:
                    self.t += 100_000_000
                    self.k += 1
                    if each_step:
                        each_step(self.t)

        emu = Emu()
        watch = piece_reference.DirenessWatch(emu, 0x1000, 0x2000)
        emu.run_to(emu.t + 2_000_000_000)
        self.assertEqual(watch.reads, 20)
        self.assertEqual(watch.highest, 0)
        self.assertEqual(watch.dump_lost(), [[0.7, 516]])  # 1.3 s after the watch began, PLAY 0.6 s in

    def test_the_reason_says_how_much_and_where(self):
        self.assertIsNone(piece.dump_lost_reason({"dump_lost": []}))
        text = piece.dump_lost_reason({"dump_lost": [[26.8, 1024], [53.7, 924]]})
        self.assertIn("lost 1948 frames (44.2 ms)", text)
        self.assertIn("1024 at 26.8 s, 924 at 53.7 s", text)
        self.assertIn("put back as silence", text)

    def test_a_reference_captured_before_the_measurement_says_nothing_was_put_back(self):
        for meta in ({}, None, {"dump_lost": None}):
            self.assertIn("not measured", piece.dump_lost_reason(meta))


def cut(audio, places):
    """`audio` as delugemu's dump would hand it over: [(seconds, frames)] cut out, the file topped up at the end (the
    capture runs on until it has its length) with the same signal's continuation."""
    left, right = array.array("d", audio.left), array.array("d", audio.right)
    for seconds, frames in sorted(places, reverse=True):
        a = int(round(seconds * RATE))
        del left[a:a + frames], right[a:a + frames]
    return piece.Audio(left, right)


class SilenceTest(unittest.TestCase):
    """E29 (decision #17): delugemu's lost frames go back in as silence where they were lost, before alignment."""

    def test_each_loss_goes_back_as_silence_mid_step_and_the_file_keeps_its_length(self):
        # A loss is recorded at the end of the 100 ms step that lost it: it goes back in the middle of that step.
        ramp = list(range(1, 44101 * 2))
        out = piece_reference.put_back(array.array("d", ramp), piece_reference.lost_gaps([[1.05, 3], [0.15, 2]]))
        self.assertEqual(piece_reference.lost_gaps([[1.05, 3], [0.15, 2]]), [(4410, 2), (44100, 3)])
        self.assertEqual(len(out), len(ramp))
        self.assertEqual(list(out[4408:4414]), [4409.0, 4410.0, 0.0, 0.0, 4411.0, 4412.0])
        self.assertEqual(list(out[44098:44106]), [44097.0, 44098.0, 0.0, 0.0, 0.0, 44099.0, 44100.0, 44101.0])
        self.assertEqual(out[-1], ramp[-6], "the frames pushed past the end are dropped")
        self.assertEqual(piece_reference.lost_gaps([[0.1, 512]]), [(2205, 512)])
        # A step ending at or before PLAY (Piece time 0, where the WAV starts) lost frames before the file: nothing.
        self.assertEqual(piece_reference.lost_gaps([[0.0, 512], [-0.3, 128], [1.05, 3]]), [(44100, 3)])

    def test_nothing_lost_or_not_measured_leaves_the_audio_as_it_is(self):
        a = tone(1.0)
        for meta in ({"dump_lost": []}, {}, None):
            back, gaps = piece.restore_dump_lost(a, meta)
            self.assertIs(back, a)
            self.assertEqual(gaps, [])

    def test_a_reference_that_lost_frames_aligns_after_they_go_back_and_not_before(self):
        engine = tone(16.0)
        places = [(5.0, 1500), (10.0, 1500)]  # 34 ms each: 68 ms in all, past the ±50 ms alignment
        reference = cut(engine, places)
        meta = {"dump_lost": [[5.05, 1500], [10.05, 1500]]}  # as the worker records them: the lossy step's end
        _, before = piece.level_check(reference, engine)
        self.assertEqual(before["lag_ms"], 34, "one lag fits only the stretch between the losses")
        restored, gaps = piece.restore_dump_lost(reference, meta)
        self.assertEqual(restored.n, reference.n)
        self.assertEqual(gaps, [(int(5.0 * RATE), 1500), (int(10.0 * RATE), 1500)])
        silent = {i for start, frames in gaps for i in range(start, start + frames)}
        self.assertTrue(all(restored.left[i] == 0.0 if i in silent else restored.left[i] == engine.left[i]
                            for i in range(restored.n)), "the Engine's timeline, but for the silence")
        _, after = piece.level_check(restored, engine, gaps=gaps)
        self.assertEqual(after["lag_ms"], 0)
        self.assertGreater(after["correlation"], before["correlation"] + 0.1)

    def test_the_windows_holding_silence_are_named(self):
        ref = tone(16.0)
        gaps = [(int(5.0 * RATE), 1500), (int(11.99 * RATE), 1500)]  # the second straddles windows 3 and 4
        _, details = piece.level_check(ref, ref, events=[("break", 8.0)], gaps=gaps,
                                       other_gaps=[(int(1.0 * RATE), 600)])
        self.assertEqual([(g["side"], g["windows"]) for g in details["gaps"]],
                         [("reference", [2]), ("reference", [3, 4]), ("other", [1])])
        self.assertEqual(details["gaps"][1]["tail"], [["break", 8.0, 1], ["break", 8.0, 2]])
        lines = piece.gap_reasons(details)
        self.assertEqual(lines, ["silence put back (E29): the Reference's 1500 frames at 5 s (in 4 s window 2); "
                                 "1500 frames at 11.99 s (in 4 s windows 3, 4 and tail windows 1, 2 after the break "
                                 "at 8 s)",
                                 "silence put back (E29): the other's 600 frames at 1 s (in 4 s window 1)"])

    def test_a_gap_in_the_other_is_named_in_the_references_time(self):
        ref = tone(10.0)
        lead = int(0.031 * RATE)
        other = piece.Audio(array.array("d", [0.0] * lead) + ref.left, array.array("d", [0.0] * lead) + ref.right)
        _, details = piece.level_check(ref, other, other_gaps=[(int(4.01 * RATE), 300)])
        self.assertEqual(details["lag_ms"], 31)
        self.assertEqual(details["gaps"][0]["seconds"], 3.979)
        self.assertEqual(details["gaps"][0]["windows"], [1])

    def test_analyse_puts_back_the_references_and_the_twins_losses(self):
        engine = tone(14.0)
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            paths = {k: tmp / f"{k}.wav" for k in ("ref", "twin", "engine")}
            write_wav24(paths["ref"], cut(engine, [(5.0, 1500), (10.0, 1500)]))
            write_wav24(paths["twin"], cut(engine, [(5.5, 1400), (10.5, 1600)]))
            write_wav24(paths["engine"], engine)
            ref_meta = {"recipe_file": FIRMWARE_RECIPE, "events": [], "dump_lost": [[5.05, 1500], [10.05, 1500]]}
            twin_meta = {"dump_lost": [[5.55, 1400], [10.55, 1600]]}
            with mock.patch.object(piece, "check_notes", return_value=("pass", [])):
                r = piece.analyse(piece.PACK_PIECE, paths["ref"], ref_meta, paths["twin"], paths["engine"],
                                  ENGINE_RECIPE, [], "render", str(tmp), twin_meta=twin_meta)
        self.assertEqual(r.details["engine"]["lag_ms"], 0)
        self.assertEqual(r.details["calibration"]["lag_ms"], 0)
        self.assertEqual(r.checks["levels"]["status"], "pass", r.checks["levels"]["reasons"])
        reasons = r.checks["levels"]["reasons"]
        self.assertIn("silence put back (E29): the Reference's 1500 frames at 5 s (in 4 s window 2); 1500 frames at "
                      "10 s (in 4 s window 3)", reasons)
        self.assertIn("twin vs Reference: silence put back (E29): the twin's 1400 frames at 5.5 s (in 4 s window 2); "
                      "1600 frames at 10.5 s (in 4 s window 3)", reasons)
        self.assertFalse(any("edge" in reason for reason in reasons))

    def test_a_twin_or_reference_that_lost_nothing_is_judged(self):
        # dump_lost [] (a clean capture): no reason line, and never "not run" from the analysis.
        engine = tone(9.0)
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            paths = {k: tmp / f"{k}.wav" for k in ("ref", "twin", "engine")}
            for k in paths:
                write_wav24(paths[k], engine)
            for ref_lost, twin_lost in (([[5.05, 500]], []), ([], [[5.05, 500]]), ([], [])):
                ref_meta = {"recipe_file": FIRMWARE_RECIPE, "events": [], "dump_lost": ref_lost}
                with mock.patch.object(piece, "check_notes", return_value=("pass", [])):
                    r = piece._analyse_job((piece.PACK_PIECE, paths["ref"], ref_meta, paths["twin"], paths["engine"],
                                            ENGINE_RECIPE, [], "render", str(tmp), None, None,
                                            {"dump_lost": twin_lost}))
                self.assertFalse(r.error, (ref_lost, twin_lost))
                self.assertIn("levels", r.checks)
                reasons = r.checks["levels"]["reasons"]
                self.assertEqual(any(x.startswith("twin: delugemu") for x in reasons), bool(twin_lost), reasons)
                self.assertEqual(any(x.startswith("delugemu") for x in reasons), bool(ref_lost), reasons)

    def test_a_reference_captured_before_the_measurement_is_captured_again(self):
        p = piece.Piece("techno-dub", 7)
        with tempfile.TemporaryDirectory() as tmp:
            wav, meta = p.ref_paths(tmp, "c", 0)
            wav.parent.mkdir(parents=True)
            wav.write_bytes(b"x")
            info = {"ok": True, "key": p.key("c", "card", 0), "cpu_direness_max": 0, "recipe_file": "<r/>"}
            meta.write_text(json.dumps(info))
            self.assertIsNone(piece.cached(p, tmp, "c", "card", 0), "no dump_lost: captured before E28")
            meta.write_text(json.dumps(dict(info, dump_lost=[])))
            self.assertIsNotNone(piece.cached(p, tmp, "c", "card", 0))
            meta.write_text(json.dumps(dict(info, dump_lost=None)))  # an ELF without the sample timer: as it is
            self.assertIsNotNone(piece.cached(p, tmp, "c", "card", 0))


class StoredFileTest(unittest.TestCase):
    """The committed pack Piece Reference: CC0 pack/ content only, every check passing when stored."""

    def test_it_names_only_pack_files(self):
        data = json.loads(piece.PACK_STORED.read_text())
        pack = piece.firmware.firmware_dir() / "pack"
        named = piece.card_paths(data["recipe_file"]) | piece.card_paths("\n".join(data["sound_lines"]))
        self.assertTrue(named)
        for path in named:
            self.assertTrue((pack / path).exists(), f"{path} is not on pack/: factory content can't be committed")
        self.assertEqual([tuple(p) for p in data["picks"]], [tuple(p) for p in piece.PACK_PICKS])
        self.assertEqual((data["genre"], data["seed"], data["seconds"]),
                         (piece.PACK_GENRE, piece.PACK_SEED, piece.PACK_SECONDS))

    def test_the_stored_entry_refuses_factory_paths(self):
        result = piece.PieceResult("techno-dub", 7, checks={"levels": {"status": "pass"}},
                                   details={"engine": {"lag_ms": 0, "seconds": 1.0, "reference": {}}})
        meta = {"recipe_file": FIRMWARE_RECIPE.replace("GEN Dub Sub.XML", "002 Basic Square Bass.XML"),
                "events": []}
        with self.assertRaises(RuntimeError):
            piece.stored_entry(result, piece.PACK_PIECE, meta, "c")


class SetTest(unittest.TestCase):
    def test_the_set_is_seeds_7_and_12345_for_60_s_with_entropy_the_seed(self):
        self.assertEqual(piece.SEEDS, (7, 12345))
        self.assertEqual(piece.SECONDS, 60.0)
        self.assertEqual(piece.TWIN_DELAY_MS, 500)
        p = piece.Piece("techno-dub", 12345)
        self.assertEqual(p.entropy, 12345)

    def test_the_cache_key_covers_what_a_reference_is_made_of(self):
        p = piece.Piece("techno-dub", 7)
        base = p.key("c1", "card", 0)
        self.assertNotEqual(base, p.key("c2", "card", 0))
        self.assertNotEqual(base, p.key("c1", "card2", 0))
        self.assertNotEqual(base, p.key("c1", "card", 500))
        self.assertNotEqual(base, piece.Piece("techno-dub", 7, 30.0).key("c1", "card", 0))
        self.assertNotEqual(p.ref_paths("/x", "c1", 0), p.ref_paths("/x", "c1", 500))


class ScaleNamesTest(unittest.TestCase):
    def test_the_firmware_s_own_names_in_enum_order(self):
        # gen_emu.scale_names(), imported from the firmware (never copied): the pin has 12, generative 13 or more.
        names = piece.scale_names()
        self.assertEqual(names[:3], ["major", "minor", "dorian"])
        self.assertIn("harmonic-minor", names)
        self.assertGreaterEqual(len(names), 12)
        self.assertEqual(len(names), len(set(names)))


if __name__ == "__main__":
    unittest.main()
