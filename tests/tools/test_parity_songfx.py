"""The song FX Parity tier (E18, tools/parity/songfx.py): presets with a reverb or delay send rendered with a 4 s tail,
and the tail-window metric of Piece Parity. Synthetic signals and made-up preset files: no delugemu, no Engine, nothing
from the factory card."""

import array
import json
import math
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))  # run as a script too: `tests` and `tools` import from the repo root
from tools.parity import driver, piece, script, songfx, tier  # noqa: E402

RATE = piece.RATE


def preset_xml(reverb=None, delay=None, attribute=False):
    """A synth file with the song FX sends as the firmware writes them (hex on the full int32 range)."""
    def hexed(v):  # Deluge display 0..50 -> the stored int32 (50 is 0x7FFFFFFF, the top)
        return f"0x{(min(round(v / 50 * 2 ** 32), 2 ** 32 - 1) - 2 ** 31) & 0xFFFFFFFF:08X}"
    params = ""
    for name, v in (("reverbAmount", reverb), ("delayFeedback", delay)):
        if v is not None:
            params += f' {name}="{hexed(v)}"' if attribute else f"\n\t\t<{name}>{hexed(v)}</{name}>"
    body = f"<defaultParams{params} />" if attribute else f"<defaultParams>{params}\n\t</defaultParams>"
    return f'<?xml version="1.0" encoding="UTF-8"?>\n<sound>\n\t{body}\n</sound>\n'.encode()


class ScriptTailTest(unittest.TestCase):
    def test_the_tail_is_the_wait_after_the_last_note_off(self):
        plain = script.build("synth", "SYNTHS/X.XML")
        tailed = script.build("synth", "SYNTHS/X.XML", tail_ms=script.SONGFX_TAIL_MS)
        self.assertEqual(script.SONGFX_TAIL_MS, 4000, "the ticket: 4 s after the last note")
        self.assertEqual(tailed[:-1], plain[:-1], "only the last wait changes: the notes and the other releases stay")
        self.assertEqual(tailed[-1], "wait 4000")
        self.assertEqual(script.played_ms(tailed), script.played_ms(plain) - script.RELEASE_MS + 4000)
        self.assertNotEqual(script.script_hash(tailed), script.script_hash(plain), "its own Reference cache entry")

    def test_a_kit_gets_the_tail_too(self):
        tailed = script.build("kit", "KITS/X.XML", tail_ms=4000)
        self.assertEqual(tailed[-1], "wait 4000")
        self.assertEqual(tailed[:-1], script.build("kit", "KITS/X.XML")[:-1])

    def test_the_twin_keeps_the_tail(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "SYNTHS" / "A.XML"
            path.parent.mkdir()
            path.write_bytes(preset_xml(reverb=30))
            p = driver.make_preset(path, tail_ms=4000)
            t = driver.twin(p)
            self.assertTrue(t.calibration)
            self.assertEqual(t.tail_ms, 4000)
            self.assertEqual(t.lines[-1], "wait 4000")
            self.assertEqual(script.played_ms(t.lines), script.played_ms(p.lines) + script.CALIBRATION_SHIFT_MS)
            self.assertIsNone(driver.twin(driver.make_preset(path)).tail_ms)


class SendTest(unittest.TestCase):
    def test_sends_read_on_the_deluges_0_to_50_scale(self):
        self.assertEqual(songfx.send_levels(preset_xml(reverb=44, delay=24)), {"reverb": 44.0, "delay": 24.0})
        self.assertEqual(songfx.send_levels(preset_xml(reverb=12.0, attribute=True)), {"reverb": 12.0, "delay": 0.0})
        self.assertEqual(songfx.send_levels(preset_xml()), {"reverb": 0.0, "delay": 0.0})
        # 0x80000000 is the bottom of the range: no send.
        self.assertEqual(songfx.send_levels(b"<reverbAmount>0x80000000</reverbAmount>")["reverb"], 0.0)

    def test_a_clear_send_is_either_at_or_above_the_threshold(self):
        self.assertTrue(songfx.clear_send(preset_xml(reverb=songfx.CLEAR_SEND)))
        self.assertTrue(songfx.clear_send(preset_xml(delay=songfx.CLEAR_SEND + 1)))
        self.assertFalse(songfx.clear_send(preset_xml(reverb=songfx.CLEAR_SEND - 1, delay=songfx.CLEAR_SEND - 1)))

    def test_factory_picks_are_the_largest_reverb_sends_then_the_largest_delay_sends(self):
        with tempfile.TemporaryDirectory() as tmp:
            synths = Path(tmp) / "SYNTHS"
            (synths / "SUB").mkdir(parents=True)
            sends = {"001 A": (50, 19), "002 B": (38, 22), "003 C": (35, 0), "004 D": (5, 25), "005 E": (3, 23),
                     "006 F": (6, 21), "007 G": (30, 0), "008 H": (0, 20), "009 I": (0, 0)}
            for name, (rev, dly) in sends.items():
                (synths / f"{name}.XML").write_bytes(preset_xml(reverb=rev, delay=dly))
            (synths / "SUB" / "010 J.XML").write_bytes(preset_xml(reverb=49, delay=49))  # not the factory numbering
            picks = songfx.factory_picks(tmp)
        self.assertEqual(picks, ["SYNTHS/001 A.XML", "SYNTHS/002 B.XML", "SYNTHS/003 C.XML",
                                 "SYNTHS/004 D.XML", "SYNTHS/005 E.XML", "SYNTHS/006 F.XML"])

    def test_the_pack_set_is_every_pack_synth_with_a_clear_send_and_the_tail(self):
        presets = songfx.pack_presets()
        self.assertTrue(presets, "pack/ has synths with a send")
        for p in presets:
            self.assertTrue(songfx.clear_send((Path(p.card_root) / p.card_path).read_bytes()), p.card_path)
            self.assertEqual(p.tail_ms, script.SONGFX_TAIL_MS)
            self.assertEqual(p.lines[-1], f"wait {script.SONGFX_TAIL_MS}")
        names = {Path(p.card_path).stem for p in presets}
        self.assertIn("GEN Impact Wash", names)
        self.assertNotIn("GEN Sine Sub", names, "no send")

    def test_the_fx_pack_set_pairs_the_pack_send_synths_with_the_fixture_song(self):
        plain = songfx.pack_presets()
        fx = songfx.fx_pack_presets()
        self.assertEqual([p.card_path for p in fx], [p.card_path for p in plain])
        for p, q in zip(plain, fx):
            self.assertEqual(q.tail_ms, script.SONGFX_TAIL_MS)
            self.assertEqual(q.fx_song, songfx.FX_SONG)
            self.assertEqual(q.lines[0], f"load song {tier.FX_SONG_CARD_PATH}")
            self.assertNotEqual(q.preset_hash, p.preset_hash)
            self.assertNotEqual(q.script_hash, p.script_hash)

    def test_ci_gates_the_pack_set_beside_pack_and_dx7(self):
        from tools.parity import __main__ as cli

        sets = {name: (presets, folder, known) for name, presets, folder, known, _ in cli.stored_sets()}
        self.assertEqual(set(sets), {"pack", "dx7", "saved", "songfx", "songfx-fx"})
        presets, folder, known = sets["songfx"]
        self.assertEqual((folder, known), (tier.SONGFX_REFS, tier.SONGFX_KNOWN))
        self.assertEqual([p.card_path for p in presets], [p.card_path for p in songfx.pack_presets()])
        fx_presets, fx_folder, fx_known = sets["songfx-fx"]
        self.assertEqual((fx_folder, fx_known), (tier.SONGFX_FX_REFS, tier.SONGFX_FX_KNOWN))
        self.assertEqual([p.card_path for p in fx_presets], [p.card_path for p in songfx.fx_pack_presets()])


class CommittedSongFxTest(unittest.TestCase):
    """The committed song FX References: pack/ only, and the known-failures list agrees with them."""

    def test_known_failures_match_the_stored_references(self):
        for folder, known_path, presets in ((tier.SONGFX_REFS, tier.SONGFX_KNOWN, songfx.pack_presets()),
                                            (tier.SONGFX_FX_REFS, tier.SONGFX_FX_KNOWN, songfx.fx_pack_presets())):
            with self.subTest(folder.name):
                stored = {d["preset"]: d for d in (json.loads(p.read_text()) for p in sorted(folder.glob("*.json")))}
                self.assertTrue(stored, "python3 -m tools.parity songfx --store writes them")
                pack = (songfx.firmware.firmware_dir() / "pack").resolve()
                by_path = {p.card_path: p for p in presets}
                for preset, data in stored.items():
                    self.assertTrue((pack / preset).exists(), f"{preset}: not on pack/")
                    self.assertEqual(data["preset_hash"], by_path[preset].preset_hash, f"{preset}: preset_hash")
                    self.assertEqual(data["script_hash"], by_path[preset].script_hash, f"{preset}: script_hash")
                    if folder == tier.SONGFX_FX_REFS:
                        self.assertEqual(data.get("fx_song"), tier.FX_SONG_CARD_PATH, preset)
                        self.assertIsNotNone(data.get("fx_song_sample"), preset)
                known = tier.load_known(known_path)
                self.assertEqual(sorted(p for p, d in stored.items() if d["status"] == "fail"), sorted(known))
                for preset, entry in known.items():
                    engine = tier._unfinite(stored[preset]["engine"])
                    self.assertEqual(entry["over"], {m: tier.rounded(engine[m]) for m in songfx.metrics.over(engine)})


class RepoSectionTest(unittest.TestCase):
    """parity/report.md's Song FX section: pack/ names and counts; factory names and numbers never (decision #11)."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = Path(self.tmp.name)

    def tearDown(self):
        self.tmp.cleanup()

    def local(self):
        presets = self.dir / "presets.json"
        presets.write_text(json.dumps({"meta": {"firmware_commit": "abcdef0123"}, "presets": [
            {"preset": "SYNTHS/901 Secret Strings.XML", "status": "fail", "excluded": "", "label": "factory",
             "engine": {"level_db": 9.87}},
            {"preset": "SYNTHS/902 Secret Pad.XML", "status": "pass", "excluded": "", "label": "factory"},
            {"preset": "SYNTHS/GENERATIVE/GEN Melodica.XML", "status": "pass", "excluded": "", "label": "pack"}]}))
        pieces = self.dir / "pieces.json"
        pieces.write_text(json.dumps({"meta": {"firmware_commit": "abcdef0123", "genres": 2, "seeds": [7, 12345],
                                               "seconds": 240.0}, "pieces": [
            {"genre": "techno-dub", "seed": 7, "status": "fail", "error": "",
             "checks": {"recipe": {"status": "pass"}, "notes": {"status": "pass"},
                        "levels": {"status": "fail", "reasons": ["tail 2.5 > 1.5"]}},
             "engine": {"tail": 2.5}, "details": {"engine": {"tail": [
                 {"kind": "break", "seconds": 114.9, "reference": [-20.0, -21.0], "other": [-20.1, -23.5]}]}}},
            {"genre": "dub", "seed": 7, "status": "pass", "error": "",
             "checks": {k: {"status": "pass"} for k in ("recipe", "notes", "levels")},
             "engine": {"tail": 0.3}, "details": {"engine": {"tail": [
                 {"kind": "break", "seconds": 160.0, "reference": [-20.0, -21.0], "other": [-20.1, -21.2]},
                 {"kind": "drop", "seconds": 213.3, "reference": [-15.0, -14.0], "other": [-15.1, -14.2]}]}}}]}))
        return presets, pieces

    def test_counts_and_pack_names_only(self):
        presets, pieces = self.local()
        stored = [{"preset": "SYNTHS/GENERATIVE/GEN Melodica.XML", "status": "pass"},
                  {"preset": "SYNTHS/GENERATIVE/FX/GEN Impact Wash.XML", "status": "fail"}]
        lines = songfx.summary_lines(stored=stored, presets_path=presets, pieces_path=pieces)
        text = "\n".join(lines)
        for secret in ("Secret", "901", "902", "9.87", "seed 7:", "dub seed", "2.5", "114.9", "213"):
            self.assertNotIn(secret, text, "factory names, genre verdicts and numbers stay local (decision #11)")
        self.assertIn("GEN Melodica: pass", text)
        self.assertIn("GEN Impact Wash: fail", text)
        self.assertIn("2 factory synths", text)
        self.assertIn("1 pass, 1 fail", text)
        self.assertIn("2 Pieces", text)
        self.assertIn("3 Drops or Breaks", text)
        self.assertIn("6 tail windows", text)
        self.assertIn("1 over tolerance", text)

    def test_a_missing_local_run_keeps_the_previous_lines(self):
        presets, pieces = self.local()
        report = self.dir / "report.md"
        report.write_text("# Parity report: pack\n\nbody\n")
        stored = [{"preset": "SYNTHS/GENERATIVE/GEN Melodica.XML", "status": "pass"}]
        songfx.update_repo_report(report, stored=stored, presets_path=presets, pieces_path=pieces)
        first = report.read_text()
        self.assertIn("## Song FX", first)
        self.assertIn(songfx.REPORT_BEGIN, first)
        old = first
        report.write_text("# Parity report: pack\n\nrewritten by store\n")
        songfx.update_repo_report(report, stored=stored, presets_path=self.dir / "none.json",
                                  pieces_path=self.dir / "none.json", previous=old)
        second = report.read_text()
        self.assertIn("rewritten by store", second)
        self.assertEqual(first.split(songfx.REPORT_BEGIN)[1], second.split(songfx.REPORT_BEGIN)[1])

    def test_the_pieces_line_names_the_genres_of_the_set(self):
        # E26: the genre text follows PIECE_GENRES (stable names, no per-genre verdict: decision #11).
        _, pieces = self.local()
        self.assertIn("(techno-dub, dub and psytrance-classic,", songfx._pieces_line(pieces))
        with mock.patch.object(songfx, "PIECE_GENRES", ("dub", "house")):
            self.assertIn("(dub and house,", songfx._pieces_line(pieces))

    def test_the_pieces_line_gives_each_genres_seeds(self):
        # E26 review: one Seed list for every genre read as if each genre played them all. Group the genres by the
        # Seeds they played (the set, not a verdict: decision #11).
        _, pieces = self.local()
        data = json.loads(pieces.read_text())
        data["pieces"].append({"genre": "psytrance-classic", "seed": 5, "status": "pass", "error": "",
                               "checks": {k: {"status": "pass"} for k in ("recipe", "notes", "levels")}})
        data["meta"]["seeds"] = [5, 7]
        pieces.write_text(json.dumps(data))
        line = songfx._pieces_line(pieces)
        self.assertIn("Seed 7 for techno-dub and dub, Seed 5 for psytrance-classic,", line)
        self.assertNotIn("Seeds 5, 7", line)

    def test_the_pieces_seeds_come_from_the_config_without_rows(self):
        pieces = self.dir / "empty.json"
        pieces.write_text(json.dumps({"meta": {}, "pieces": []}))
        self.assertIn("Seeds 7 and 12345 for techno-dub and dub, Seed 5 for psytrance-classic,",
                      songfx._pieces_line(pieces))

    def test_fx_section_appends_under_songfx_report(self):
        report = self.dir / "songfx-report.md"
        report.write_text("# Parity report: song FX\n\nblank body\n")
        pack = songfx.fx_pack_presets()[:1]
        res = [tier.Result(pack[0].card_path, "synth", str(pack[0].card_root), status="pass",
                           engine={m: 0.0 for m in songfx.metrics.METRICS},
                           calibration={m: 0.0 for m in songfx.metrics.METRICS},
                           window={m: 0.0 for m in songfx.metrics.METRICS})]
        songfx.write_fx_section(report, res, pack, meta={"firmware": "abc", "written": "2026-01-01"}, known={})
        text = report.read_text()
        self.assertIn("blank body", text)
        self.assertIn("## Under the fixture FX song (SONGS/FX SONG.XML)", text)
        self.assertIn(songfx.FX_SECTION_BEGIN, text)
        self.assertIn(f"| {pack[0].card_path} | pass |", text)
        self.assertIn("### Known failures (parity/songfx-fx-known-failures.json", text)

    def test_summary_lines_include_fx_song_set(self):
        presets, pieces = self.local()
        stored = [{"preset": "SYNTHS/GENERATIVE/GEN Melodica.XML", "status": "pass"}]
        fx_stored = [{"preset": "SYNTHS/GENERATIVE/GEN Melodica.XML", "status": "pass"},
                     {"preset": "SYNTHS/GENERATIVE/GEN House Stab.XML", "status": "listen"}]
        lines = songfx.summary_lines(stored=stored, fx_stored=fx_stored, presets_path=presets, pieces_path=pieces)
        text = "\n".join(lines)
        self.assertIn("parity/references/songfx-fx", text)
        self.assertIn("GEN House Stab: listen", text)

    def test_the_not_judged_lines_are_written_by_default(self):
        # E26 lost them once when a caller left `excluded` out: the default is the pack/ synths that lack samples.
        report = self.dir / "report.md"
        report.write_text("# Parity report: pack\n\nbody\n")
        excluded = songfx.pack_excluded()
        self.assertTrue(excluded, "pack/ has synths with a send that lack samples")
        songfx.update_repo_report(report)
        self.assertEqual(report.read_text().split(songfx.REPORT_BEGIN)[1].count("not judged here"), len(excluded))
        songfx.update_repo_report(report, excluded=())
        self.assertNotIn("not judged here", report.read_text(), "an explicit () still writes none")

    def test_a_pack_restore_keeps_the_not_judged_lines(self):
        # E26: `store` (the pack/ tier) rewrites parity/report.md and then the Song FX section: the pack/ synths with a
        # send that lack samples keep their "not judged here" lines, as `songfx` writes them.
        from tools.parity import __main__ as cli

        report = self.dir / "report.md"
        report.write_text("# Parity report: pack\n\nbody\n")
        excluded = songfx.pack_excluded()
        self.assertTrue(excluded, "pack/ has synths with a send that lack samples")
        songfx.update_repo_report(report, excluded=excluded)
        before = report.read_text().split(songfx.REPORT_BEGIN)[1]
        self.assertEqual(before.count("not judged here"), len(excluded))

        def rewrite(*args, path, **kwargs):
            Path(path).write_text("# Parity report: pack\n\nrewritten by store\n")

        with mock.patch.object(tier, "PACK_REPORT", report), \
                mock.patch.object(cli, "store_set", return_value=([], {"firmware_commit": "x"}, [])), \
                mock.patch.object(tier, "report", side_effect=rewrite), \
                mock.patch.object(piece, "summary_lines", return_value=[]), \
                mock.patch.object(piece, "previous_lines", return_value=[]):
            self.assertEqual(cli.main(["store"]), 0)
        after = report.read_text()
        self.assertIn("rewritten by store", after)
        self.assertEqual(after.split(songfx.REPORT_BEGIN)[1], before)


class TailEventsTest(unittest.TestCase):
    SECTIONS = [{"name": "INTRO", "bar": 0, "time_s": 0.0}, {"name": "GROOVE", "bar": 16, "time_s": 32.0},
                {"name": "BREAK", "bar": 56, "time_s": 112.0}, {"name": "BUILD", "bar": 64, "time_s": 128.0},
                {"name": "GROOVE", "bar": 72, "time_s": 144.0}, {"name": "BUILD", "bar": 80, "time_s": 160.0},
                {"name": "GROOVE", "bar": 88, "time_s": 176.0}]

    def test_a_drop_is_a_groove_after_a_build_and_a_break_is_a_break(self):
        self.assertEqual(piece.tail_events(self.SECTIONS),
                         [("break", 112.0), ("drop", 144.0), ("drop", 176.0)])
        self.assertEqual(piece.tail_events(self.SECTIONS[:2]), [], "the first Groove after the Intro is no Drop")

    def test_events_come_from_the_engines_result_file(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "r.json"
            path.write_text(json.dumps({"sections": self.SECTIONS}))
            self.assertEqual(piece.result_tail_events(path)[0], ("break", 112.0))
            self.assertEqual(piece.result_tail_events(Path(tmp) / "none.json"), [])


def stepped(seconds, levels_db, step_s=1.0, freq=330.0):
    """A stereo tone whose level is levels_db[i] dBFS (RMS) for second i: a Piece with a known level per second."""
    step = int(step_s * RATE)  # freq * step_s whole cycles: the steps join without a jump in phase
    cycle = [math.sin(2 * math.pi * freq * i / RATE) for i in range(step)]
    left = array.array("d")
    for i in range(int(seconds / step_s)):
        amp = math.sqrt(2) * 10 ** (levels_db[min(i, len(levels_db) - 1)] / 20)
        left.extend(amp * v for v in cycle)
    return piece.Audio(left, array.array("d", left))


class TailMetricTest(unittest.TestCase):
    def test_tolerance_is_the_4_s_windows(self):
        # Spec §9.3's "RMS per 4 s window ≤ 1.5 dB": the tail windows are 4 s windows. Never loosened (spec §9.5).
        self.assertEqual(piece.TOLERANCES["tail"], piece.TOLERANCES["window"])
        self.assertEqual(piece.TAIL_S, 8.0)

    def test_the_two_4_s_windows_after_each_event(self):
        ref = stepped(20, [-20.0] * 20)
        other = stepped(20, [-20.0] * 9 + [-22.0] * 4 + [-20.0] * 7)  # 2 dB down from 9 s to 13 s
        m, details = piece.level_check(ref, other, events=[("break", 5.0)])
        tail = details["tail"]
        self.assertEqual([t["kind"] for t in tail], ["break"])
        self.assertEqual(len(tail[0]["reference"]), 2)
        self.assertAlmostEqual(tail[0]["reference"][0], -20.0, places=1)
        self.assertAlmostEqual(tail[0]["other"][0], -20.0, places=1, msg="5-9 s: the same")
        self.assertAlmostEqual(tail[0]["other"][1], -22.0, places=1, msg="9-13 s: 2 dB down")
        self.assertAlmostEqual(m["tail"], 2.0, places=1)
        m, _ = piece.level_check(ref, other, events=[("drop", 13.0)])
        self.assertAlmostEqual(m["tail"], 0.0, places=2)

    def test_no_event_judges_no_tail(self):
        ref = stepped(10, [-20.0] * 10)
        m, details = piece.level_check(ref, ref)
        self.assertIsNone(m["tail"])
        self.assertEqual(details["tail"], [])

    def test_a_window_cut_short_by_the_end_is_judged_only_if_long_enough(self):
        ref = stepped(20, [-20.0] * 20)
        _, details = piece.level_check(ref, ref, events=[("break", 13.0)])  # 13-17 whole, 17-20 = 3 s >= 2 s
        self.assertEqual(len(details["tail"][0]["reference"]), 2)
        _, details = piece.level_check(ref, ref, events=[("break", 15.0)])  # 15-19, then 1 s: not judged
        self.assertEqual(len(details["tail"][0]["reference"]), 1)
        _, details = piece.level_check(ref, ref, events=[("break", 25.0)])  # past the end
        self.assertEqual(details["tail"], [])

    def test_events_on_the_engines_time_follow_its_alignment(self):
        # The Engine's sections are in its own time; its render 31 ms later than the Reference's puts the Reference's
        # window 31 ms earlier.
        ref = stepped(20, [-20.0] * 5 + [-30.0] * 15)
        lead = int(0.031 * RATE)
        other = piece.Audio(array.array("d", [0.0] * lead) + ref.left, array.array("d", [0.0] * lead) + ref.right)
        m, details = piece.level_check(ref, other, events=[("break", 5.031)], on="other")
        self.assertEqual(details["lag_ms"], 31)
        self.assertAlmostEqual(details["tail"][0]["seconds"], 5.0, places=3, msg="reported in the Reference's time")
        self.assertAlmostEqual(m["tail"], 0.0, places=2)
        m, details = piece.level_check(ref, other, events=[("break", 5.0)], on="reference")
        self.assertAlmostEqual(m["tail"], 0.0, places=2)

    def test_tail_windows_under_the_floor_are_listed_not_judged(self):
        details = {"reference": {"windows": [-10.0], "bands": []}, "other": {"windows": [-10.0], "bands": []},
                   "tail": [{"kind": "break", "seconds": 5.0, "reference": [-10.0, -60.0], "other": [-10.0, -70.0]}]}
        self.assertEqual(piece.tail_metric(details["tail"], details), 0.0)
        self.assertEqual(piece.unjudged_reasons(details), [
            "not judged, under the 40 dB floor: tail window 2 after the break at 5 s differs 10 dB (> 1.5)"])

    def test_the_stored_pack_piece_without_a_tail_still_compares(self):
        ref = {"rms": -20.0, "balance": 0.0, "windows": [-20.0], "bands": [-30.0]}
        self.assertIsNone(piece.compare(ref, dict(ref))["tail"])


class PieceSetTest(unittest.TestCase):
    def test_two_genres_that_lean_on_delay_long_enough_for_a_break_and_a_drop(self):
        pieces = [p for p in songfx.pieces() if p.genre in ("dub", "techno-dub")]
        self.assertEqual(sorted({p.genre for p in pieces}), ["dub", "techno-dub"])
        self.assertEqual(sorted({p.seed for p in pieces}), list(piece.SEEDS))
        self.assertTrue(all(p.seconds == songfx.PIECE_SECONDS[p.genre] and not p.picks for p in pieces))

    def test_a_sidechain_genre_long_enough_for_its_first_break(self):
        # E26: psytrance-classic's Bass ducks under the Kick (its pick's sidechain -> volume cable). Seed 5's first
        # Break comes before its first Drop; 144 s hold that Break and its 8 s of tail windows.
        pieces = [p for p in songfx.pieces() if p.genre == "psytrance-classic"]
        self.assertEqual([(p.seed, p.seconds, p.picks) for p in pieces], [(5, 144.0, ())])
        self.assertEqual(songfx.PIECE_GENRES, ("techno-dub", "dub", "psytrance-classic"))

    def test_the_sidechain_genres_bass_has_a_sidechain_cable(self):
        # Its palette's Bass pick while pack/ is there (CC0): the sidechain must reach the volume, or this Piece
        # doesn't test it.
        xml = (piece.firmware.firmware_dir() / "pack" / "SYNTHS" / "GENERATIVE" / "GEN Psy Roll Bass.XML").read_text()
        self.assertRegex(xml, r"<source>compressor</source>\s*<destination>volume\w*</destination>")
        palette = (piece.firmware.firmware_dir() / "src/deluge/generative/core/genres/psytrance_palette.cpp").read_text()
        self.assertIn('{"SYNTHS/GENERATIVE/GEN Psy Roll Bass.XML", 3}', palette)

    def test_the_pack_piece_has_no_drop_or_break_to_gate(self):
        # Its 30 s end before the first Groove (bar 16 at 117 BPM, 32.8 s): nothing for the tail metric in CI.
        stored = json.loads(piece.PACK_STORED.read_text())
        self.assertLess(stored["seconds"], 16 * 4 * 60 / 117.0)


if __name__ == "__main__":
    unittest.main()
