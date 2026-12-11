"""tools/parity without delugemu or an Engine build: the per-preset script (spec §9.1), the cache keys, the batching
into at most 4 delugemu instances, the speed projection (spec §9.2), the refusal of a Reference rendered with
cpu_direness above 0 (spec §9.5), and the WAV format."""

import contextlib
import json
import os
import subprocess
import sys
import tempfile
import textwrap
import time
import unittest
import wave
from pathlib import Path
from types import SimpleNamespace
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))  # run as a script too: `tests` and `tools` import from the repo root
from tools.parity import driver, firmware, procs, reference, script, wavfile  # noqa: E402

FIRMWARE = Path(os.environ.get("DELUGE_FIRMWARE_DIR", ROOT / "firmware"))
SINE = FIRMWARE / "pack" / "SYNTHS" / "GENERATIVE" / "GEN Sine Sub.XML"

KIT_XML = b"""<?xml version="1.0" encoding="UTF-8"?>
<firmwareVersion>c1.3.0</firmwareVersion>
<kit>
\t<soundSources>
\t\t<sound><name>A</name><osc1><type>sample</type><fileName>SAMPLES/A.wav</fileName></osc1></sound>
\t\t<sound><name>B</name><osc1 fileName="SAMPLES/sub/b.WAV" /></sound>
\t\t<sound><name>C</name></sound>
\t</soundSources>
</kit>
"""


def notes_of(lines):
    """[(time ms, status, note)] of the midi lines, by the waits before them."""
    t, out = 0, []
    for line in lines:
        if line.startswith("wait "):
            t += int(line.split()[1])
        elif line.startswith("midi "):
            _, status, note, _vel = line.split()
            out.append((t, int(status, 16), int(note, 16)))
    return out


class ScriptTest(unittest.TestCase):
    def test_note_names_follow_the_deluge_display(self):
        self.assertEqual(script.note_number("C3"), 60)
        self.assertEqual(script.note_number("C-2"), 0)
        self.assertEqual(script.note_number("G3"), 67)
        self.assertEqual(script.note_number("E3"), 64)
        self.assertEqual(script.note_number("F#2"), 54)
        with self.assertRaises(ValueError):
            script.note_number("H3")

    def test_synth_script_is_spec_9_1(self):
        lines = script.build("synth", "SYNTHS/X.XML")
        self.assertEqual(lines[0], "load synth SYNTHS/X.XML")
        play = script.play_lines(lines)
        self.assertEqual(play, lines[1:])
        lead = script.LEAD_IN_MS
        # C2 for 1 s, C4 for 1 s, then C3, E3 and G3 together for 2 s, each followed by 1.5 s of release.
        self.assertEqual(notes_of(play), [
            (lead, 0x9F, 48), (lead + 1000, 0x8F, 48),
            (lead + 2500, 0x9F, 72), (lead + 3500, 0x8F, 72),
            (lead + 5000, 0x9F, 60), (lead + 5000, 0x9F, 64), (lead + 5000, 0x9F, 67),
            (lead + 7000, 0x8F, 60), (lead + 7000, 0x8F, 64), (lead + 7000, 0x8F, 67),
        ])
        self.assertEqual(script.played_ms(play), lead + 7000 + 1500)
        self.assertEqual(play[-1], "wait 1500")

    def test_kit_script_plays_its_first_8_drums_half_a_second_apart(self):
        lines = script.build("kit", "KITS/K.XML")
        ons = [(t, n) for t, s, n in notes_of(script.play_lines(lines)) if s == 0x9F]
        self.assertEqual(ons, [(script.LEAD_IN_MS + 500 * i, 36 + i) for i in range(8)])
        self.assertEqual(script.played_ms(lines[1:]), script.LEAD_IN_MS + 8 * 500 + 1500)

    def test_kit_with_fewer_drums_plays_only_those(self):
        self.assertEqual(script.kit_drum_count(KIT_XML), 3)
        lines = script.build("kit", "KITS/K.XML", KIT_XML)
        ons = [n for _, s, n in notes_of(lines) if s == 0x9F]
        self.assertEqual(ons, [36, 37, 38])
        self.assertIsNone(script.kit_drum_count(b"<kit"))
        self.assertEqual(len([n for _, s, n in notes_of(script.build("kit", "KITS/K.XML", b"<kit"))
                              if s == 0x9F]), 8)

    def test_the_session_holds_the_sample_clock_and_the_lead_in_reports_its_end(self):
        """Seam S8: under "hold sample_clock" the play lines run at render-window starts, waits last ms * 44.1
        samples, and "report sample" right after the lead-in stamps the sample the first note starts on."""
        self.assertIn("hold sample_clock", script.SESSION_LINES)
        for kind in ("synth", "kit"):
            for calibration in (False, True):
                play = script.play_lines(script.build(kind, f"{kind.upper()}S/X.XML", calibration=calibration))
                lead = script.LEAD_IN_MS + (script.CALIBRATION_SHIFT_MS if calibration else 0)
                self.assertEqual(play[:3], [f"wait {lead}", "report sample", play[2]])
                self.assertTrue(play[2].startswith("midi 9f "), play[2])
                self.assertEqual(script.lead_in_samples(["load synth A"] + play), script.wait_samples(lead))
        with self.assertRaises(ValueError):
            script.lead_in_samples(["load synth A", "wait 500"])

    def test_wait_samples_round_half_up_as_the_firmware_does(self):
        self.assertEqual(script.wait_samples(500), 22050)
        self.assertEqual(script.wait_samples(537), 23682)  # 23681.7
        self.assertEqual(script.wait_samples(5), 221)  # 220.5
        self.assertEqual(script.wait_samples(1), 44)  # 44.1
        self.assertEqual(script.wait_samples(0), 0)

    def test_stamps_and_late_lines_are_read_from_either_sides_events(self):
        delugemu = ["12.5000: preset_loaded type=synth ms=40", "13.1000: sample_timer sample=578815",
                    "14.0000: sample_late due=600865 at=600873"]
        engine = ["sample_timer sample=91234"]
        self.assertEqual(script.stamp(delugemu), 578815)
        self.assertEqual(script.stamp(engine), 91234)
        self.assertIsNone(script.stamp(["preset_loaded type=synth"]))
        self.assertEqual(script.late_lines(delugemu), ["sample_late due=600865 at=600873"])
        self.assertEqual(script.late_lines(engine), [])

    def test_kind_from_card_path(self):
        self.assertEqual(script.preset_kind("KITS/000 TR-808.XML"), "kit")
        self.assertEqual(script.preset_kind("/kits/x.xml"), "kit")
        self.assertEqual(script.preset_kind("SYNTHS/KITS.XML"), "synth")

    def test_fx_song_prepends_load_song_and_keeps_play_lines(self):
        plain = script.build("synth", "SYNTHS/X.XML", tail_ms=script.SONGFX_TAIL_MS)
        fx = script.build("synth", "SYNTHS/X.XML", tail_ms=script.SONGFX_TAIL_MS, fx_song="SONGS/FX SONG.XML")
        self.assertEqual(fx[0], "load song SONGS/FX SONG.XML")
        self.assertEqual(fx[1:], plain)
        self.assertEqual(script.load_lines(fx), ["load song SONGS/FX SONG.XML", "load synth SYNTHS/X.XML"])
        self.assertEqual(script.play_lines(fx), script.play_lines(plain))
        self.assertEqual(script.engine_lines(fx), plain)
        self.assertNotEqual(script.script_hash(fx), script.script_hash(plain))

    def test_script_hash_follows_the_text(self):
        a = script.build("synth", "SYNTHS/A.XML")
        self.assertEqual(script.script_hash(a), script.script_hash(list(a)))
        self.assertNotEqual(script.script_hash(a), script.script_hash(script.build("synth", "SYNTHS/B.XML")))
        self.assertNotEqual(script.script_hash(a), script.script_hash(a[:-1] + ["wait 1499"]))

    def test_referenced_samples_and_case_insensitive_lookup(self):
        self.assertEqual(script.referenced_files(KIT_XML), ["SAMPLES/A.wav", "SAMPLES/sub/b.WAV"])
        with tempfile.TemporaryDirectory() as tmp:
            card = Path(tmp)
            (card / "KITS").mkdir()
            (card / "KITS" / "K.XML").write_bytes(KIT_XML)
            (card / "Samples" / "Sub").mkdir(parents=True)
            (card / "Samples" / "a.wav").write_bytes(b"a")
            (card / "Samples" / "Sub" / "b.wav").write_bytes(b"b")
            files = script.preset_files(card, "KITS/K.XML")
            self.assertEqual([cp for cp, _ in files], ["KITS/K.XML", "SAMPLES/A.wav", "SAMPLES/sub/b.WAV"])
            h1 = script.preset_hash(files)
            (card / "Samples" / "Sub" / "b.wav").write_bytes(b"B")
            self.assertNotEqual(h1, script.preset_hash(script.preset_files(card, "KITS/K.XML")),
                                "a changed sample must change the preset's cache key")
            with self.assertRaises(FileNotFoundError):
                script.preset_files(card, "KITS/NONE.XML")


class DriverTest(unittest.TestCase):
    def test_make_preset_finds_the_card_root(self):
        p = driver.make_preset(SINE)
        self.assertEqual(p.card_root, (FIRMWARE / "pack").resolve())
        self.assertEqual(p.card_path, "SYNTHS/GENERATIVE/GEN Sine Sub.XML")
        self.assertEqual(p.kind, "synth")
        with self.assertRaises(ValueError):
            driver.card_root_of(ROOT / "README.md")

    def test_batches_never_exceed_four_instances(self):
        items = list(range(214))
        for jobs in (1, 2, 4, 9):
            batches = driver.plan_batches(items, jobs)
            self.assertLessEqual(len(batches), driver.MAX_INSTANCES)
            self.assertEqual([x for b in batches for x in b], items)
        self.assertEqual(driver.plan_batches([1, 2], 4), [[1], [2]])
        self.assertEqual(driver.plan_batches([], 4), [])

    def test_speed_projection(self):
        # 214 presets x 2 renders over 4 instances is 107 each; 10 s per render and a 30 s boot.
        self.assertEqual(driver.project([10.0] * 10, 4, 30.0), 30.0 + 107 * 10.0)
        metas = [{"ok": True, "wall_seconds": 10.0, "audio_seconds": 9.0}] * 12
        r = driver.speed_report(metas, [30.0], 4, 4)
        self.assertEqual(r["presets_timed"], driver.SPEED_SAMPLE)
        self.assertTrue(r["fits_budget"])
        self.assertIn("fits the 3 h budget", r["line"])
        slow = [{"ok": True, "wall_seconds": 120.0, "audio_seconds": 9.0}] * 10
        r = driver.speed_report(slow, [30.0], 4, 4)
        self.assertFalse(r["fits_budget"])
        self.assertIn("every 4th", r["line"])

    def test_cache_hits_only_good_references(self):
        p = driver.make_preset(SINE)
        card = "c" * 64
        with tempfile.TemporaryDirectory() as tmp:
            stem = p.ref_stem(tmp, "abc", card)
            stem.parent.mkdir(parents=True)
            self.assertIsNone(driver.cached(p, tmp, "abc", card))
            stem.with_suffix(".wav").write_bytes(b"RIFF")
            good = {"ok": True, "key": p.key("abc", card), "cpu_direness": 0}
            for meta, hit in ((good, True), (dict(good, cpu_direness=1), False), (dict(good, ok=False), False),
                              (dict(good, key="other"), False)):
                stem.with_suffix(".json").write_text(json.dumps(meta))
                self.assertEqual(driver.cached(p, tmp, "abc", card) is not None, hit, meta)
            self.assertIsNone(driver.cached(p, tmp, "def", card), "another firmware commit is another key")
            self.assertIsNone(driver.cached(p, tmp, "abc", "d" * 64), "another master card image is another key")

    def test_card_identity_follows_the_image(self):
        with tempfile.TemporaryDirectory() as tmp:
            img = Path(tmp) / "sd.img"
            img.write_bytes(b"a" * 10)
            first = driver.card_identity(img)
            self.assertEqual(first, driver.card_identity(img))
            img.write_bytes(b"a" * 11)
            self.assertNotEqual(first, driver.card_identity(img), "a changed image is another key")
            self.assertNotEqual(first, driver.card_identity(Path(tmp) / "none.img"))

    def test_engine_timeout_is_recorded_not_raised(self):
        p = driver.make_preset(SINE)
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            img = tmp / "sd.img"
            img.write_bytes(b"x")
            card = driver.card_identity(img)
            stem = p.ref_stem(tmp / "refs", "c0", card)
            stem.parent.mkdir(parents=True)
            wavfile.write_s32_as_24(stem.with_suffix(".wav"), b"\0" * 8)
            stem.with_suffix(".json").write_text(json.dumps({"ok": True, "key": p.key("c0", card),
                                                             "cpu_direness": 0}))
            slow = tmp / "slow-engine"
            slow.write_text("#!/bin/sh\nsleep 60\n")
            slow.chmod(0o755)
            with mock.patch.object(driver.firmware, "commit", return_value="c0"), \
                    mock.patch.object(driver, "ENGINE_TIMEOUT_S", 1):
                summary, failed = driver.render([p], out=tmp / "out", jobs=1, sd_image=img, delugemu=tmp,
                                                qemu=tmp, engine=slow, cache_root=tmp / "refs",
                                                elf_root=tmp / "elf", log=lambda _: None)
            self.assertEqual(len(failed), 1)
            self.assertEqual(summary["presets"][0]["engine_error"], "Engine timeout after 1 s")
            self.assertTrue((tmp / "out" / "run.json").exists(), "a timeout still writes run.json")

    def cached_render(self, stderr):
        """driver.render() of GEN Sine Sub on a cached Reference whose start sample is 1000, with a fake Engine
        writing `stderr`: (the summary's entry, the start_sample the Engine got)."""
        p = driver.make_preset(SINE)
        got = []

        def fake(preset, engine, dst, scratch, card_cache=None, ticks_per_read=None, start_sample=None):
            got.append(start_sample)
            Path(dst).write_bytes(b"")
            return 0, stderr, 0.1

        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            img = tmp / "sd.img"
            img.write_bytes(b"x")
            card = driver.card_identity(img)
            stem = p.ref_stem(tmp / "refs", "c0", card)
            stem.parent.mkdir(parents=True)
            wavfile.write_s32_as_24(stem.with_suffix(".wav"), b"\0" * 8)
            stem.with_suffix(".json").write_text(json.dumps({"ok": True, "key": p.key("c0", card),
                                                             "cpu_direness": 0, "start_sample": 1000,
                                                             "stamp": 23050}))
            with mock.patch.object(driver.firmware, "commit", return_value="c0"), \
                    mock.patch.object(driver, "run_engine", side_effect=fake):
                summary, failed = driver.render([p], out=tmp / "out", jobs=1, sd_image=img, delugemu=tmp,
                                                qemu=tmp, engine="engine", cache_root=tmp / "refs",
                                                elf_root=tmp / "elf", log=lambda _: None)
        return summary["presets"][0], got, failed

    def test_render_starts_the_engine_at_the_references_start_sample(self):
        # As `check` does (tier.engine_renders): a free-running LFO's phase at the first note follows it.
        entry, got, failed = self.cached_render("play event: sample_timer sample=23050\n")
        self.assertEqual(got, [1000])
        self.assertIn("engine_wav", entry)
        self.assertNotIn("engine_error", entry)
        self.assertEqual(failed, [])

    def test_render_refuses_an_engine_render_check_would_refuse(self):
        for stderr, why in (("play event: sample_timer sample=23050\nwrote x: 1 frames (24-bit), overruns 3\n",
                             "3 DMA overruns"),
                            ("play event: sample_timer sample=23050\nplay event: sample_late due=67150 at=67158\n",
                             "sample_late due=67150 at=67158"),
                            ("render windows: 10 renders, mean 8.5 samples\n", "no sample_timer stamp"),
                            ("play event: sample_timer sample=23049\n", "from the Reference's 23050")):
            entry, _, failed = self.cached_render(stderr)
            self.assertNotIn("engine_wav", entry, why)
            self.assertIn(why, entry["engine_error"])
            self.assertEqual(len(failed), 1, why)

    def test_engine_problem_is_the_rule_for_one_render(self):
        p = driver.make_preset(SINE)
        ok = "play event: sample_timer sample=23050\n"
        self.assertEqual(driver.engine_problem(p, 0, ok, 1000), "")
        self.assertEqual(driver.engine_problem(p, "timeout", "", 1000),
                         f"Engine timeout after {driver.ENGINE_TIMEOUT_S} s")
        self.assertEqual(driver.engine_problem(p, 2, "a\nboom\n", 1000), "Engine exit 2: boom")
        self.assertTrue(driver.engine_problem(p, 0, "", 1000, ticks_per_read=33).startswith(
            "Engine render at --ticks-per-read 33: "))

    def test_fx_song_hashes_into_cache_key_and_stages_card_for_engine(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            card = tmp / "card"
            (card / "SYNTHS").mkdir(parents=True)
            preset_path = card / "SYNTHS" / "A.XML"
            preset_path.write_text("<sound />")
            song = tmp / "FX SONG.XML"
            song.write_text("<song />")

            plain = driver.make_preset(preset_path, card, tail_ms=4000)
            fx = driver.make_preset(preset_path, card, tail_ms=4000, fx_song=("SONGS/FX SONG.XML", song))
            self.assertEqual(fx.fx_song, ("SONGS/FX SONG.XML", song.resolve()))
            self.assertIn(("SONGS/FX SONG.XML", song.resolve()), fx.files)
            self.assertNotEqual(fx.preset_hash, plain.preset_hash)
            self.assertNotEqual(fx.key("c", "id"), plain.key("c", "id"))
            t = driver.twin(fx)
            self.assertEqual(t.fx_song, fx.fx_song)
            self.assertEqual(t.lines[0], "load song SONGS/FX SONG.XML")

            song.write_text("<song timePerTimerTick=\"500\" />")
            fx2 = driver.make_preset(preset_path, card, tail_ms=4000, fx_song=("SONGS/FX SONG.XML", song))
            self.assertNotEqual(fx2.preset_hash, fx.preset_hash, "editing the FX song must move the cache key")

            # run_engine stages the FX song onto a card copy, strips `load song`, and passes --fx-song.
            seen = []

            def fake_bounded(cmd, **kwargs):
                seen.append(cmd)
                return 0, "render: fx song applied SONGS/FX SONG.XML (1.0 ms)\nplay event: sample_timer sample=23050\n"

            scratch = tmp / "scratch"
            scratch.mkdir()
            with mock.patch.object(driver.procs, "run_bounded", side_effect=fake_bounded):
                code, err, _ = driver.run_engine(fx2, "engine", tmp / "out.wav", scratch,
                                                 start_sample=250000, fx_song_sample=230000)
            self.assertEqual(code, 0)
            cmd = seen[0]
            self.assertEqual(cmd[cmd.index("--fx-song") + 1], "SONGS/FX SONG.XML")
            self.assertEqual(cmd[cmd.index("--fx-song-sample") + 1], "230000")
            staged = Path(cmd[cmd.index("--card") + 1])
            self.assertNotEqual(staged, card.resolve())
            self.assertEqual((staged / "SONGS" / "FX SONG.XML").read_text(), song.read_text())
            script_text = Path(cmd[cmd.index("--script") + 1]).read_text()
            self.assertNotIn("load song", script_text)
            self.assertIn("load synth SYNTHS/A.XML", script_text)
            self.assertEqual(driver.engine_problem(fx2, 0, err, 1000), "")
            self.assertIn("not applied", driver.engine_problem(fx2, 0, "play event: sample_timer sample=23050\n", 1000))

            # If the card already holds the exact FX song, no staging copy is needed.
            (card / "SONGS").mkdir()
            (card / "SONGS" / "FX SONG.XML").write_text(song.read_text())
            self.assertEqual(driver.stage_card(fx2, scratch), card.resolve())

    def test_concurrent_runs_get_their_own_scratch(self):
        p = driver.make_preset(SINE)
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            seen = []
            with mock.patch.object(driver.firmware, "commit", return_value="c0"), \
                    mock.patch.object(driver, "run_engine", side_effect=lambda pr, e, o, scratch, c=None:
                                      (seen.append(Path(scratch)) or (1, "x", 0.0))):
                for _ in range(2):
                    with self.assertRaises(RuntimeError):  # no cache, no delugemu: but the scratch is made first
                        driver.render([p], out=tmp / "out", jobs=1, sd_image=tmp / "no.img", delugemu=tmp / "no",
                                      qemu=tmp / "no", engine=tmp / "no", cache_root=tmp / "refs",
                                      elf_root=tmp / "elf", log=lambda _: None)
            scratches = sorted(d.name for d in (tmp / "out").iterdir() if d.name.startswith(".scratch"))
            self.assertEqual(len(scratches), 2, "each run makes its own scratch folder")


class ReferenceTest(unittest.TestCase):
    PRESET = {"card_path": "SYNTHS/A.XML", "kind": "synth", "key": "k", "script": script.build("synth", "SYNTHS/A.XML")}

    def test_direness_above_zero_is_refused(self):
        ok = reference.reference_meta(self.PRESET, "preset_loaded type=synth", 100, 0, 1, 9.0, 3.0, 0,
                                      clock={"stamp": 50000, "late": []})
        self.assertTrue(ok["ok"])
        self.assertEqual(ok["audio_seconds"], 9.0)
        bad = reference.reference_meta(self.PRESET, "preset_loaded type=synth", 100, 1, 1, 9.0, None, 1)
        self.assertFalse(bad["ok"])
        self.assertIn("cpu_direness 1", bad["error"])

    def test_failed_load_is_not_a_reference(self):
        meta = reference.reference_meta(self.PRESET, "preset_load_failed type=synth why=missing", 0, None, None,
                                        1.0, None, 0)
        self.assertFalse(meta["ok"])
        self.assertIn("why=missing", meta["error"])


class FirmwareTest(unittest.TestCase):
    def test_dirty_checkout_is_refused(self):
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp)
            git = lambda *a: subprocess.run(["git", "-C", tmp, *a], check=True, capture_output=True)  # noqa: E731
            git("init", "-q")
            (repo / "a.txt").write_text("a")
            git("add", "a.txt")
            git("-c", "user.name=t", "-c", "user.email=t@example.invalid", "commit", "-q", "-m", "a")
            self.assertEqual(len(firmware.commit(repo)), 40)
            (repo / ".gitignore").write_text("build/\n")
            git("add", ".gitignore")
            git("-c", "user.name=t", "-c", "user.email=t@example.invalid", "commit", "-q", "-m", "ignore")
            (repo / "build").mkdir()
            (repo / "build" / "x.o").write_text("o")
            self.assertEqual(len(firmware.commit(repo)), 40, "ignored files don't make a checkout dirty")
            (repo / "stray.cpp").write_text("int x;")
            with self.assertRaises(RuntimeError, msg="an untracked source would be globbed into the build"):
                firmware.commit(repo)
            os.remove(repo / "stray.cpp")
            (repo / "a.txt").write_text("b")
            with self.assertRaises(RuntimeError):
                firmware.commit(repo)


class FakeEmu:
    closed = 0

    def close(self):
        FakeEmu.closed += 1


class FakeGenEmu:
    FRAME = 8

    def __init__(self):
        self.boots = []

    def boot(self, args, elf, out, tag, card=None, test_port=False):
        self.boots.append(tag)
        return FakeEmu()

    @staticmethod
    def boot_name(tag, attempt):
        return f"{tag}-boot{attempt}"


class FakePresetEmu:
    @staticmethod
    def inject(emu, line):
        pass


class RunBootTest(unittest.TestCase):
    def test_a_preset_that_raises_fails_alone_and_ends_the_boot(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            presets = [{"card_path": f"SYNTHS/{n}.XML", "kind": "synth", "key": n, "script": script.build(
                "synth", f"SYNTHS/{n}.XML"), "wav": str(tmp / f"{n}.wav"), "meta": str(tmp / f"{n}.json")}
                for n in ("a", "b", "c")]
            gen = FakeGenEmu()
            mods = (None, None, gen, FakePresetEmu)
            job = {"scratch": str(tmp), "sd_image": "x", "delugemu": "x", "qemu": "x", "elf": "x"}

            def capture(_mods, _emu, lines, _exchanges, _timing):
                if "b.XML" in lines[0]:
                    raise TimeoutError("no reply to the test port's state request")
                return {"event": "preset_loaded type=synth", "pcm": b"\1" * 8 * 100, "direness": 0, "voices": 1,
                        "gap_ms": 60, "settle_ms": 100, "start_sample": 1000, "stamp": 23050, "late": [],
                        "queued_sample": 990, "queued_by": 1500,
                        "exchanges": {"count": 20, "max_steps": 1, "late": []}}

            FakeEmu.closed = 0
            with mock.patch.object(reference, "capture", side_effect=capture), \
                    mock.patch.object(reference, "stepped_inject"):
                left, raised = reference.run_boot(mods, job, tmp / "card.img", "t-b1", presets, lambda _: None)
            self.assertTrue(raised)
            self.assertEqual([p["card_path"] for p in left], ["SYNTHS/c.XML"], "the presets after it are left")
            self.assertEqual(FakeEmu.closed, 1, "the boot's emulator is closed")
            a, b = (json.loads((tmp / f"{n}.json").read_text()) for n in "ab")
            self.assertTrue(a["ok"])
            self.assertTrue((tmp / "a.wav").exists())
            self.assertFalse(b["ok"])
            self.assertIn("TimeoutError", b["error"])
            self.assertFalse((tmp / "b.wav").exists())

    def test_each_preset_gets_a_fresh_boot(self):
        groups = []
        left = reference.run_presets(["a", "b", "c"], lambda group, n: (groups.append((n, group)), ([], False))[1])
        self.assertEqual(left, [])
        self.assertEqual(groups, [(1, ["a"]), (2, ["b"]), (3, ["c"])])

    def test_a_broken_emulator_stops_the_job(self):
        boots = []
        left = reference.run_presets(list("abcde"), lambda group, n: (boots.append(n), ([], True))[1])
        self.assertEqual(boots, [1, 2, 3])
        self.assertEqual(left, ["d", "e"])

    def test_a_job_renders_a_late_reference_once_more_in_a_fresh_boot(self):
        """run_job(): a Reference refused for a late exchange or a late clocked line (a host hiccup) is rendered once
        more in a boot of its own; one refused for anything else is not."""
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            presets = [{"card_path": f"SYNTHS/{n}.XML", "kind": "synth", "key": n, "files": [],
                        "script": script.build("synth", f"SYNTHS/{n}.XML"), "wav": str(tmp / f"{n}.wav"),
                        "meta": str(tmp / f"{n}.json")} for n in ("late", "clock", "dire", "fine")]
            errors = {"late": {"exchanges": {"late": ["state: 2 steps"]}},
                      "clock": {"error": "sample clock: a clocked line ran after its wait's due sample: refused"},
                      "dire": {"error": "cpu_direness 1 during the capture: refused (spec 9.5)"}}
            boots = []

            def boot(_mods, _job, _card, tag, group, _log):
                boots.append((tag, [p["key"] for p in group]))
                for p in group:
                    again = tag.endswith(("-r1", "-r2", "-r3"))
                    meta = {"ok": again or p["key"] not in errors, **({} if again else errors.get(p["key"], {}))}
                    Path(p["meta"]).write_text(json.dumps(meta))
                return [], False

            job = {"firmware_dir": str(FIRMWARE), "elf": "x", "scratch": str(tmp / "s"), "sd_image": "x",
                   "tag": "t", "presets": presets}
            gen = SimpleNamespace(log=lambda _text: None)
            with mock.patch.object(reference, "_modules", return_value=(None, None, gen, None)), \
                    mock.patch.object(reference, "render_timing_address", return_value=None), \
                    mock.patch.object(reference, "prepare_card", return_value=0), \
                    mock.patch.object(reference, "run_boot", side_effect=boot), \
                    mock.patch.object(reference.signal, "signal"):
                code = reference.run_job(job)
            self.assertEqual([b for b in boots if "-r" in b[0]], [("t-r1", ["late"]), ("t-r2", ["clock"])])
            self.assertEqual(len([b for b in boots if "-b" in b[0]]), 4)
            self.assertEqual(code, 1, "the direness refusal stands")
            self.assertFalse(json.loads((tmp / "dire.json").read_text())["ok"])
            self.assertTrue(json.loads((tmp / "late.json").read_text())["ok"])

    def test_direness_is_sampled_faster_than_the_firmware_decays_it(self):
        self.assertLess(reference.STATE_EVERY_MS, reference.DIRENESS_HOLD_MS,
                        "cpuDireness drops by 1 125 ms after it last rose (kSampleRate >> 3)")
        self.assertGreaterEqual(script.SCRIPT_VERSION, 3, "References sampled off a fixed grid must not be reused")
        self.assertGreaterEqual(script.SCRIPT_VERSION, 5, "References rendered after another preset in one boot neither")


class ClockEmu:
    """A stand-in delugemu with only a virtual clock (ns), as capture() uses it."""

    def __init__(self):
        self.t = 0
        self.port = SimpleNamespace(events=[], pump=lambda seconds: None)

    def run_to(self, ns):
        self.t = max(self.t, ns)

    def wait(self, ms):
        self.t += ms * ClockGenEmu.MS

    def dump_size(self):
        return self.t // ClockGenEmu.MS * 44 * 8

    def audio(self, start, seconds):
        return b"\0" * 8 * int(seconds * 44100)


class ClockGenEmu:
    MS = 1_000_000
    LINK_STEP_MS = 10
    FRAME = 8

    @staticmethod
    def run_for_audio(emu, start, seconds):
        emu.t += 7 * ClockGenEmu.MS


class ClockPresetEmu:
    @staticmethod
    def load(emu, kind, path):
        return "preset_loaded type=synth"

    @staticmethod
    def inject(emu, line):
        pass


class TailEmu:
    """A stand-in delugemu whose output is the last preset's tail: loud until `quiet_ms` of virtual time, then the
    firmware's idle zeros. The dump grows with the virtual clock."""

    def __init__(self, quiet_ms):
        self.t = 0
        self.quiet_ms = quiet_ms

    def wait(self, ms):
        self.t += ms * ClockGenEmu.MS

    def dump_size(self):
        return self.t // ClockGenEmu.MS * 44 * 8

    def audio(self, start, seconds):
        import struct
        frames = int(seconds * 44100)
        at_ms = start // (44 * 8)
        level = 1 << 24 if at_ms < self.quiet_ms else 0
        return struct.pack(f"<{2 * frames}i", *([level] * 2 * frames))


class SettleTest(unittest.TestCase):
    """In one delugemu boot the last preset's tail (its release, the song's reverb) runs into the next capture's
    lead-in; the Engine starts every render from silence. So the Reference waits for silence before it plays."""

    def test_waits_until_the_tail_has_died(self):
        emu = TailEmu(quiet_ms=730)
        waited = reference.settle(ClockGenEmu, emu)
        self.assertGreaterEqual(waited, 730)
        self.assertLess(waited, 730 + 2 * reference.SETTLE_STEP_MS)

    def test_silence_at_once_costs_one_step(self):
        self.assertEqual(reference.settle(ClockGenEmu, TailEmu(quiet_ms=0)), reference.SETTLE_STEP_MS)

    def test_a_tail_that_never_dies_refuses_the_reference(self):
        self.assertIsNone(reference.settle(ClockGenEmu, TailEmu(quiet_ms=10 ** 9)))
        preset = {"card_path": "SYNTHS/A.XML", "kind": "synth", "key": "k",
                  "script": script.build("synth", "SYNTHS/A.XML")}
        meta = reference.reference_meta(preset, "preset_loaded type=synth", 100, 0, 1, 9.0, None, 0, gap_ms=60,
                                        settle_ms=None)
        self.assertFalse(meta["ok"])
        self.assertIn("never fell silent", meta["error"])


class DirenessSamplingTest(unittest.TestCase):
    """capture() asks for the test port's state on a fixed grid of virtual time and records the longest span a
    direness spike could hide in: from one request to the next reply."""

    def run_capture(self, reply_ms, inject_ms=0, direness=lambda n: 0):
        emu = ClockEmu()
        requests = []

        def state(_probe, _gen, e, _exchanges, *_line):
            requests.append(e.t)
            e.t += reply_ms(len(requests)) * ClockGenEmu.MS
            return {"cpu_direness": direness(len(requests)), "voices": 2,
                    "sample_timer": 44100 * e.t // 1_000_000_000}

        def inject(_probe, _gen, e, _lines, _exchanges):
            e.t += inject_ms * ClockGenEmu.MS

        mods = (None, None, ClockGenEmu, None)
        with mock.patch.object(reference, "stepped_state", side_effect=state), \
                mock.patch.object(reference, "stepped_start", side_effect=state), \
                mock.patch.object(reference, "stepped_injects", side_effect=inject), \
                mock.patch.object(reference, "load", return_value="preset_loaded type=synth ms=5"):
            got = reference.capture(mods, emu, script.build("synth", "SYNTHS/A.XML"))
        self.last = got
        return requests[1:], got["direness"], got["gap_ms"]  # the first asks for the start sample

    def test_the_start_sample_and_the_injects_are_inside_the_sampling(self):
        """The play lines' injects take a step or more per batch: no span from the start sample's request through
        them may go unmeasured, and the start sample's own reply counts."""
        lines = script.play_lines(script.build("synth", "SYNTHS/A.XML"))
        batches = -(-(len(lines) - 1) // reference.PLAY_BATCH)
        self.assertGreater(batches * 70, reference.DIRENESS_HOLD_MS, "slow injects alone outlast a spike")
        _, direness, gap = self.run_capture(lambda n: 10, inject_ms=70)
        self.assertLessEqual(gap, reference.DIRENESS_HOLD_MS)
        _, direness, _ = self.run_capture(lambda n: 10, inject_ms=70, direness=lambda n: 1 if n == 1 else 0)
        self.assertEqual(direness, 1, "the start sample's reply is a sample")

    def test_requests_sit_on_a_fixed_grid_whatever_the_reply_takes(self):
        requests, direness, gap = self.run_capture(lambda n: 30 if n % 2 else 10)
        grid = reference.STATE_EVERY_MS * ClockGenEmu.MS
        inner = requests[:-1]  # the last comes after the audio is read
        self.assertTrue(all(b - a == grid for a, b in zip(inner, inner[1:]) if b < 8_500 * ClockGenEmu.MS),
                        "a slow reply doesn't push the next request back")
        self.assertEqual(direness, 0)
        self.assertLessEqual(gap, reference.DIRENESS_HOLD_MS)

    def test_a_reply_slow_enough_to_hide_a_spike_refuses_the_reference(self):
        requests, direness, gap = self.run_capture(lambda n: 130 if n == 5 else 10)
        self.assertGreater(gap, reference.DIRENESS_HOLD_MS)
        preset = {"card_path": "SYNTHS/A.XML", "kind": "synth", "key": "k",
                  "script": script.build("synth", "SYNTHS/A.XML")}
        meta = reference.reference_meta(preset, "preset_loaded type=synth", 100, 0, 1, 9.0, None, 0, gap_ms=gap)
        self.assertFalse(meta["ok"])
        self.assertIn("sampling gap", meta["error"])


FakeProbe = SimpleNamespace(HDR=[0xF0, 0x00, 0x21, 0x7B, 0x01], INJECT=0x10, STATE=0x11, STATUS_REPLY=0x50,
                            STATE_REPLY=0x51, QUEUED=0, InjectRejected=lambda line, status: f"{line!r}: {status}",
                            LOG_ON=[0xF0, 0x00, 0x21, 0x7B, 0x01, 0x03, 0x00, 0x01, 0xF7],
                            UdpLink=SimpleNamespace(send=lambda link, msg: link.send(msg)))


class LinkGenEmu(ClockGenEmu):
    SEC = 1_000_000_000
    REPLY_LIMIT_MS = 2000

    @staticmethod
    def log(_text):
        pass


class LinkEmu(ClockEmu):
    """A stand-in delugemu with a test port under icount. A request's reply goes out `reply_ms` of virtual time after
    the request reached the firmware, and reaches the host `latency_s` of wall clock after the step it went out in
    (QEMU hands it over from its main loop); a read that gives up sooner misses it. A "load" line's event goes out
    10 + `load_ms` ms after the line and is seen `event_lag` wall-clock reads (pumps) after it went out."""

    def __init__(self, latency_s=0.0, reply_ms=lambda kind: 5, load_ms=123, event_lag=0, deliver_polls=0):
        super().__init__()
        self.latency_s, self.reply_ms, self.load_ms, self.event_lag = latency_s, reply_ms, load_ms, event_lag
        self.deliver_polls = deliver_polls  # ring reads before QEMU's main loop takes a datagram
        self.lead_in = None  # the stamp "report sample" sends: where the first wait ends
        self.crda = 0x20001000  # the MIDI receive ring's write position
        self.in_flight = []  # [ring reads left, msg]
        self.sent = []  # (virtual ns, what) as each request reached the firmware
        emu_ = self

        class Qmp:
            def hmp(self, line):
                assert line == f"xp /1wx {reference.MIDI_RX_CRDA:#x}", line
                for item in list(emu_.in_flight):
                    if item[0] == 0:
                        emu_.in_flight.remove(item)
                        emu_.crda += len(item[1])
                        emu_.receive_request(item[1])
                    else:
                        item[0] -= 1
                return f"00000000e820055c: {emu_.crda:#010x}\r\n"

        self.s = SimpleNamespace(q=Qmp())
        self.outbox = []  # (virtual ns it went out, msg)
        self.pending_events = []  # [virtual ns, pumps left, line]
        emu = self

        class Link:
            def send(self, msg):
                emu.in_flight.append([emu.deliver_polls, list(msg)])

        class Port:
            key = []
            events = []
            link = Link()
            seq = 0

            def _next_seq(self):
                Port.seq = (Port.seq + 1) & 0x7F
                return Port.seq

            def subscribe(self):
                pass

            def receive_until(self, match, timeout):
                if timeout < emu.latency_s:
                    return None
                for item in emu.outbox:
                    if item[0] <= emu.t and match(item[1]):
                        emu.outbox.remove(item)
                        return item[1]
                return None

            def pump(self, seconds):
                for item in list(emu.pending_events):
                    if item[0] <= emu.t:
                        if item[1] == 0:
                            emu.pending_events.remove(item)
                            self.events.append(item[2])
                        else:
                            item[1] -= 1

        self.port = Port()
        self.port.events = []

    def receive_request(self, msg):
        if msg == FakeProbe.LOG_ON:
            return
        command, seq = msg[6], msg[7]
        hdr = FakeProbe.HDR + [0x02]
        if command == FakeProbe.STATE:
            self.sent.append((self.t, "state"))
            out = self.t + self.reply_ms("state") * ClockGenEmu.MS
            body = json.dumps({"sample_timer": 44100 * out // 1_000_000_000 - 3, "cpu_direness": 0, "voices": 1})
            self.outbox.append((out, hdr + [FakeProbe.STATE_REPLY, seq] + list(body.encode()) + [0xF7]))
            return
        line = bytes(msg[8:-1]).decode()
        self.sent.append((self.t, line))
        if line.startswith("wait ") and self.lead_in is None:  # the sample clock takes it 7 samples after queuing
            self.lead_in = 44100 * self.t // 1_000_000_000 + 7 + script.wait_samples(int(line.split()[1]))
        elif line == "report sample":
            self.pending_events.append([self.t, 0, f"{self.t / 1e9:.4f}: sample_timer sample={self.lead_in}"])
        out = self.t + self.reply_ms("inject") * ClockGenEmu.MS
        self.outbox.append((out, hdr + [FakeProbe.STATUS_REPLY, seq, FakeProbe.QUEUED, 0xF7]))
        if line.startswith("load song "):
            at = self.t + (10 + self.load_ms) * ClockGenEmu.MS
            ev = (f"song_load_failed path=x why=load" if getattr(self, "fail_song_load", False)
                  else f"song_loaded path=x ms={self.load_ms} outputs=1 instances=0")
            self.pending_events.append([at, self.event_lag, f"{at / 1e9:.4f}: {ev}"])
        elif line.startswith("load "):
            at = self.t + (10 + self.load_ms) * ClockGenEmu.MS
            self.pending_events.append([at, self.event_lag, f"{at / 1e9:.4f}: preset_loaded type=synth "
                                                            f"ms={self.load_ms} path=x"])


class ExchangeTest(unittest.TestCase):
    """E6 found delugemu References that didn't repeat: the start sample moved by whole 5 ms steps. A reply reached the
    host a few ms after its step (8 ms alone, up to 27 ms with 4 instances) and deluge_probe's 5 ms read missed it,
    so the VM ran another 10 ms step and every later line went in later."""

    MODS = (FakeProbe, None, LinkGenEmu, None)

    def test_a_reply_that_reaches_the_host_late_is_still_read_in_its_step(self):
        emu, exchanges = LinkEmu(latency_s=0.03), reference.Exchanges()
        state = reference.stepped_state(FakeProbe, LinkGenEmu, emu, exchanges)
        self.assertEqual(state["voices"], 1)
        self.assertEqual(emu.t, LinkGenEmu.LINK_STEP_MS * LinkGenEmu.MS, "one step")
        self.assertEqual(exchanges.summary(), {"count": 1, "max_steps": 1, "late": []})
        self.assertGreaterEqual(reference.REPLY_WALL_S, 10 * 0.027, "a wide margin over the latency measured")

    def test_a_reply_that_takes_another_step_is_late(self):
        emu, exchanges = LinkEmu(reply_ms=lambda kind: 15), reference.Exchanges()
        reference.stepped_inject(FakeProbe, LinkGenEmu, emu, "midi 9f 3c 64", exchanges)
        self.assertEqual(exchanges.summary()["late"], ["'midi 9f 3c 64': 2 steps"])
        preset = {"card_path": "SYNTHS/A.XML", "kind": "synth", "key": "k",
                  "script": script.build("synth", "SYNTHS/A.XML")}
        meta = reference.reference_meta(preset, "preset_loaded type=synth", 100, 0, 1, 9.0, None, 0, gap_ms=60,
                                        exchanges=exchanges.summary())
        self.assertFalse(meta["ok"])
        self.assertIn("may not repeat", meta["error"])
        self.assertEqual(meta["exchanges"]["late"], ["'midi 9f 3c 64': 2 steps"])

    def test_a_request_goes_in_only_once_delugemu_has_taken_it(self):
        """The VM must not run on until the request's bytes are in the firmware's receive ring: a request that QEMU's
        main loop took late reached the firmware mid-step."""
        for polls in (0, 5):
            emu = LinkEmu(deliver_polls=polls)
            reference.stepped_state(FakeProbe, LinkGenEmu, emu, reference.Exchanges())
            self.assertEqual(emu.sent, [(0, "state")])

    def test_the_play_lines_go_in_where_the_load_says_not_where_its_event_was_read(self):
        ends = []
        for lag in (0, 1, 3):
            emu, exchanges = LinkEmu(event_lag=lag), reference.Exchanges()
            event = reference.load(self.MODS, emu, "synth", "SYNTHS/A.XML", exchanges)
            self.assertTrue(event.startswith("preset_loaded "), event)
            self.assertEqual(exchanges.late, [])
            ends.append(emu.t)
        self.assertEqual(len(set(ends)), 1, ends)
        self.assertGreaterEqual(ends[0], (10 + 123 + reference.LOAD_MARGIN_MS) * ClockGenEmu.MS)

    def test_a_load_event_read_past_the_margin_is_late(self):
        emu, exchanges = LinkEmu(event_lag=reference.LOAD_MARGIN_MS // reference.LOAD_STEP_MS + 2), \
            reference.Exchanges()
        reference.load(self.MODS, emu, "synth", "SYNTHS/A.XML", exchanges)
        self.assertEqual(len(exchanges.late), 1)
        self.assertIn("load", exchanges.late[0])

    def test_the_start_sample_is_read_with_the_first_play_line(self):
        emu = LinkEmu()
        sampler = reference.StateSampler(FakeProbe, LinkGenEmu, emu, reference.Exchanges())
        started = reference.start_play(sampler, "wait 500")
        self.assertEqual([t for t, _ in emu.sent], [0, 0], "the line and the request reach the firmware together")
        self.assertEqual([what for _, what in emu.sent], ["wait 500", "state"])
        self.assertEqual(started, 44100 * 5 // 1000 - 3, "the state's own sample timer")

    def test_a_capture_plays_out_the_same_however_late_the_host_reads(self):
        runs = []
        for latency_s, lag, polls in ((0.0, 0, 0), (0.03, 2, 3)):
            emu = LinkEmu(latency_s=latency_s, event_lag=lag, deliver_polls=polls)
            with mock.patch.object(reference, "settle", return_value=100):
                got = reference.capture(self.MODS, emu, script.build("synth", "SYNTHS/A.XML"))
            self.assertEqual(got["exchanges"]["late"], [])
            runs.append((emu.sent, got["start_sample"]))
        self.assertEqual(runs[0], runs[1])

    def test_play_lines_go_in_a_batch_to_an_exchange(self):
        emu, exchanges = LinkEmu(), reference.Exchanges()
        lines = [f"midi 9f {36 + i:02x} 64" for i in range(5)]
        reference.stepped_injects(FakeProbe, LinkGenEmu, emu, lines, exchanges)
        self.assertEqual(emu.sent, [(0, line) for line in lines], "all reach the firmware at one virtual time")
        self.assertEqual(exchanges.summary(), {"count": 1, "max_steps": 1, "late": []})
        emu = LinkEmu()
        with mock.patch.object(reference, "settle", return_value=100):
            got = reference.capture(self.MODS, emu, script.build("kit", "KITS/K.XML"))
        self.assertEqual(got["late"], [])
        kit_lines = script.play_lines(script.build("kit", "KITS/K.XML"))
        self.assertEqual([w for _, w in emu.sent if not w.startswith("load") and w != "state"], kit_lines)
        self.assertLess(got["queued_by"], got["stamp"] - script.wait_samples(300), "a Kit's 35 lines are in well "
                                                                                   "before the lead-in ends")

    def test_the_start_sample_is_the_stamp_less_the_lead_in(self):
        """Seam S8: the stamp is the sample the first note starts on, so the lead-in's first sample is exactly the
        stamp less the lead-in's samples; the state read as the first line was queued is early by the take."""
        emu = LinkEmu()
        lines = script.build("synth", "SYNTHS/A.XML")
        with mock.patch.object(reference, "settle", return_value=100):
            got = reference.capture(self.MODS, emu, lines)
        self.assertEqual(got["stamp"], emu.lead_in)
        self.assertEqual(got["start_sample"], emu.lead_in - script.wait_samples(script.LEAD_IN_MS))
        queued = next(t for t, what in emu.sent if what == f"wait {script.LEAD_IN_MS}")
        self.assertEqual(got["start_sample"], 44100 * queued // 1_000_000_000 + 7, "the fake takes it 7 samples late")
        self.assertLess(got["queued_by"], got["stamp"])
        self.assertEqual(got["late"], [])
        preset = {"card_path": "SYNTHS/A.XML", "kind": "synth", "key": "k", "script": lines}
        meta = reference.reference_meta(preset, got["event"], 100, 0, 1, 9.0, None, 0, gap_ms=60,
                                        start_sample=got["start_sample"], clock=got)
        self.assertTrue(meta["ok"], meta.get("error"))
        self.assertEqual(meta["stamp"], got["stamp"])

    def test_a_capture_off_the_sample_clock_is_refused(self):
        lines = script.build("synth", "SYNTHS/A.XML")
        preset = {"card_path": "SYNTHS/A.XML", "kind": "synth", "key": "k", "script": lines}
        good = {"stamp": 50000, "late": [], "queued_sample": 20000, "queued_by": 25000}
        cases = {
            "no sample_timer stamp": dict(good, stamp=None),
            "ran after its wait's due sample": dict(good, late=["sample_late due=72050 at=72058"]),
            "still going in": dict(good, queued_by=50000),
        }
        for why, clock in cases.items():
            meta = reference.reference_meta(preset, "preset_loaded type=synth", 100, 0, 1, 9.0, None, 0, gap_ms=60,
                                            clock=clock)
            self.assertFalse(meta["ok"], why)
            self.assertIn(why, meta["error"])
            self.assertTrue(meta["error"].startswith("sample clock:"), meta["error"])
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "a.json"
            path.write_text(json.dumps(meta))
            self.assertTrue(reference.late_exchange(path), "a late line is a host hiccup: rendered once more")
        meta = reference.reference_meta(preset, "preset_loaded type=synth", 100, 0, 1, 9.0, None, 0, gap_ms=60,
                                        clock=good)
        self.assertTrue(meta["ok"], meta.get("error"))
        old = {"card_path": "SYNTHS/A.XML", "kind": "synth", "key": "k", "script": ["load synth A", "wait 500"]}
        self.assertTrue(reference.reference_meta(old, "preset_loaded type=synth", 100, 0, 1, 9.0, None, 0,
                                                 gap_ms=60)["ok"], "a script without the clock needs no stamp")

    def test_the_firmware_render_window_is_read_from_its_ram(self):
        """delugemu's render window (E6 left it unknown): TestPort::renderTiming's samples and render-time histogram,
        read over QMP before and after the capture."""
        dumps = iter(["20240508: 0x0092af10 0x0003b540 0x00000228 0x00000000\r\n"
                      "20240518: 0x00000000 0x00007b13 0x00000000 0x00000000\r\n"
                      "20240528: 0x00000000 0x00000000 0x00000000 0x00000000\r\n",
                      "20240508: 0x0374f539 0x0009e986 0x0000093d 0x00000000\r\n"
                      "20240518: 0x00000000 0x00011997 0x00000002 0x00000000\r\n"
                      "20240528: 0x00000000 0x00000000 0x00000000 0x00000000\r\n"])
        emu = SimpleNamespace(s=SimpleNamespace(q=SimpleNamespace(hmp=lambda line: next(dumps))))
        before, after = reference.read_windows(emu, 0x20240508), reference.read_windows(emu, 0x20240508)
        self.assertEqual(before, (0x3B540, 0x7B13))
        self.assertEqual(reference.window_mean(before, after), round((0x9E986 - 0x3B540) / (0x11997 + 2 - 0x7B13), 2))
        self.assertIsNone(reference.read_windows(emu, None))
        self.assertIsNone(reference.window_mean(None, after))

    def test_the_engine_render_window_is_read_from_its_stderr(self):
        self.assertEqual(driver.window_mean("x\nrender windows: 4800 renders, mean 8.5 samples\n"), 8.5)
        self.assertIsNone(driver.window_mean("no such line"))

    def test_capture_loads_fx_song_before_preset_and_refuses_failed_song(self):
        emu = LinkEmu()
        lines = script.build("synth", "SYNTHS/A.XML", tail_ms=script.SONGFX_TAIL_MS, fx_song="SONGS/FX SONG.XML")
        with mock.patch.object(reference, "settle", return_value=100):
            got = reference.capture(self.MODS, emu, lines)
        self.assertTrue(got["event"].startswith("preset_loaded "), got["event"])
        self.assertEqual(got["exchanges"]["late"], [])
        loads = [w for _, w in emu.sent if w.startswith("load ")]
        self.assertEqual(loads, ["load song SONGS/FX SONG.XML", "load synth SYNTHS/A.XML"])
        self.assertEqual(got["stamp"], emu.lead_in)
        self.assertIsNotNone(got["fx_song_sample"])
        self.assertLess(got["fx_song_sample"], got["start_sample"])
        meta = reference.reference_meta(
            {"card_path": "SYNTHS/A.XML", "kind": "synth", "key": "k", "script": lines},
            got["event"], 100, 0, 1, 9.0, None, 0, gap_ms=60, start_sample=got["start_sample"],
            fx_song_sample=got["fx_song_sample"], clock=got,
        )
        self.assertTrue(meta["ok"], meta.get("error"))
        self.assertEqual(meta["fx_song_sample"], got["fx_song_sample"])

        bad = LinkEmu()
        bad.fail_song_load = True
        with mock.patch.object(reference, "settle", return_value=100):
            got_bad = reference.capture(self.MODS, bad, lines)
        self.assertTrue(got_bad["event"].startswith("song_load_failed "), got_bad["event"])
        self.assertEqual(got_bad["pcm"], b"")
        self.assertEqual([w for _, w in bad.sent if w.startswith("load ")], ["load song SONGS/FX SONG.XML"])

    def test_a_late_reference_is_rendered_once_more(self):
        with tempfile.TemporaryDirectory() as tmp:
            meta = Path(tmp) / "a.json"
            meta.write_text(json.dumps({"ok": False, "exchanges": {"late": ["state: 2 steps"]}}))
            self.assertTrue(reference.late_exchange(meta))
            meta.write_text(json.dumps({"ok": False, "error": "cpu_direness 1", "exchanges": {"late": []}}))
            self.assertFalse(reference.late_exchange(meta))


# A stand-in worker: it starts a child in a session of its own, as gen_emu.launch_with_midi() starts run.sh and qemu,
# with the job folder in the child's command line, then waits for ever. With HONOUR_TERM it turns SIGTERM into an
# exception, as reference.run_job() does, so its `finally` runs.
STUB_WORKER = textwrap.dedent("""
    import os, signal, subprocess, sys, time
    job_dir, honour = sys.argv[1], sys.argv[2] == "1"
    child = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(600)", job_dir + "/card.img"],
                             start_new_session=True)
    open(os.path.join(job_dir, "child.pid"), "w").write(str(child.pid))
    class Abort(BaseException): pass
    def abort(*_): raise Abort()
    signal.signal(signal.SIGTERM, abort if honour else signal.SIG_IGN)
    try:
        while True:
            time.sleep(0.1)
    finally:
        open(os.path.join(job_dir, "finally"), "w").write("ran")
""")


def alive(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    out = subprocess.run(["ps", "-o", "stat=", "-p", str(pid)], capture_output=True, text=True).stdout.strip()
    return bool(out) and not out.startswith("Z")


class WorkerTimeoutTest(unittest.TestCase):
    def run_stub(self, honour):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        job_dir = Path(tmp.name) / "job0"
        job_dir.mkdir()
        stub = Path(tmp.name) / "stub.py"
        stub.write_text(STUB_WORKER)
        t = time.monotonic()
        code = driver.run_worker(job_dir / "job.json", job_dir / "worker.log", deadline=1.5, grace=1.0,
                                 cmd=[sys.executable, str(stub), str(job_dir), "1" if honour else "0"])
        self.assertLess(time.monotonic() - t, 30)
        pid = int((job_dir / "child.pid").read_text())
        deadline = time.monotonic() + 5
        while alive(pid) and time.monotonic() < deadline:
            time.sleep(0.1)
        return code, job_dir, pid

    def test_timeout_stops_the_worker_and_what_it_launched(self):
        code, job_dir, pid = self.run_stub(honour=True)
        self.assertEqual(code, "timeout")
        self.assertTrue((job_dir / "finally").exists(), "SIGTERM first, so the worker's finally can close delugemu")
        self.assertFalse(alive(pid), "the emulator stand-in in its own session must not outlive the timeout")

    def test_a_worker_that_ignores_sigterm_is_killed_and_its_emulator_too(self):
        code, job_dir, pid = self.run_stub(honour=False)
        self.assertEqual(code, "timeout")
        self.assertFalse(alive(pid))

    def test_kill_marked_spares_other_jobs(self):
        with tempfile.TemporaryDirectory() as tmp:
            mine = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(600)", f"{tmp}/job1/card.img"],
                                    start_new_session=True)
            other = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(600)", f"{tmp}/job10/card.img"],
                                     start_new_session=True)
            try:
                self.assertEqual(procs.kill_marked(f"{tmp}/job1/card.img", grace=2), 1)
                mine.wait(timeout=5)
                self.assertIsNone(other.poll(), "job10 is not job1")
            finally:
                for p in (mine, other):
                    if p.poll() is None:
                        p.kill()
                        p.wait()

    def test_kill_marked_spares_a_user_reading_the_job_folder(self):
        """A `tail -f .../job1/worker.log | grep` the user runs names the job folder, not the card clone."""
        with tempfile.TemporaryDirectory() as tmp:
            reader = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(600)", f"{tmp}/job1/worker.log"],
                                      start_new_session=True)
            try:
                self.assertEqual(procs.kill_marked(f"{tmp}/job1/card.img", grace=2), 0)
                time.sleep(0.2)
                self.assertIsNone(reader.poll(), "a reader of the worker log is not the emulator")
            finally:
                reader.kill()
                reader.wait()

    def test_kill_marked_signals_a_group_only_when_its_leader_matches(self):
        """A matched process in someone else's group (a shell pipeline, say) goes alone: its leader is spared."""
        with tempfile.TemporaryDirectory() as tmp:
            card = f"{tmp}/job1/card.img"
            pid_file = Path(tmp) / "child.pid"
            leader = subprocess.Popen(
                [sys.executable, "-c", textwrap.dedent("""
                    import os, subprocess, sys, time
                    child = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(600)", os.environ["CARD"]])
                    open(os.environ["PID_FILE"], "w").write(str(child.pid))
                    time.sleep(600)
                """)], env=dict(os.environ, CARD=card, PID_FILE=str(pid_file)), start_new_session=True)
            try:
                deadline = time.monotonic() + 10
                while not pid_file.exists() and time.monotonic() < deadline:
                    time.sleep(0.05)
                time.sleep(0.1)
                child = int(pid_file.read_text())
                self.assertEqual(procs.kill_marked(card, grace=2), 1)
                deadline = time.monotonic() + 5
                while alive(child) and time.monotonic() < deadline:
                    time.sleep(0.05)
                self.assertFalse(alive(child), "the matched process goes")
                self.assertIsNone(leader.poll(), "its group's leader didn't match: no killpg")
            finally:
                leader.kill()
                leader.wait()


class SlotTest(unittest.TestCase):
    def test_the_worker_starts_only_once_a_slot_is_held(self):
        events, lines = [], []

        @contextlib.contextmanager
        def take(size, folder, out):
            events.append(("take", size, folder))
            out(f"waiting for a real-time emulator slot: all {size} are in use or others wait first "
                "(DELUGE_EMU_SLOTS sets the pool; python3 scripts/generative/emu_slots.py shows them)")
            out(f"waited 3 s for a real-time emulator slot (slot 1 of {size})")
            yield
            events.append(("release",))

        def run(job, log_path, deadline):
            events.append(("run", deadline))
            return 0

        code = driver.run_held("job.json", "worker.log", 99, take=take, log=lines.append, run=run)
        self.assertEqual(code, 0)
        self.assertEqual(events, [("take", reference.SLOTS, str(reference.SLOT_FOLDER)), ("run", 99), ("release",)],
                         "the worker's deadline starts inside the slot")
        self.assertNotIn("DELUGE_EMU_SLOTS sets", lines[0], "that variable sizes the firmware's pool, not this one")
        self.assertIn(str(reference.SLOT_FOLDER), lines[0])
        self.assertIn("parity delugemu slot", lines[1])


class RunReferencesTest(unittest.TestCase):
    def test_each_worker_runs_inside_a_slot(self):
        held, ran = [], []

        class Slots:
            @staticmethod
            @contextlib.contextmanager
            def take(size, folder, out):
                held.append(True)
                yield
                held.pop()

        def worker(job_path, log_path, deadline):
            ran.append(bool(held))
            return 0

        preset = driver.make_preset(SINE)
        with tempfile.TemporaryDirectory() as tmp, \
                mock.patch.object(driver, "slot_pool", return_value=Slots), \
                mock.patch.object(driver, "run_worker", side_effect=worker):
            driver.run_references([preset], cache_root=Path(tmp) / "c", commit="c", card_id="i", elf="e",
                                  fw=FIRMWARE, sd_image="s", delugemu="d", qemu="q", instances=1,
                                  scratch=Path(tmp) / "s", log=lambda _: None)
        self.assertEqual(ran, [True])


class WavTest(unittest.TestCase):
    def test_s32_dump_becomes_the_engines_24_bit_wav(self):
        import struct
        samples = [0, -1, 0x7FFFFF00, -0x80000000, 0x12345678, -0x12345678]
        pcm = struct.pack(f"<{len(samples)}i", *samples)
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "x.wav"
            wavfile.write_s32_as_24(path, pcm)
            with wave.open(str(path)) as w:
                self.assertEqual((w.getnchannels(), w.getsampwidth(), w.getframerate()), (2, 3, 44100))
            rate, back = wavfile.read_24(path)
            self.assertEqual(rate, 44100)
            self.assertEqual(back, [s >> 8 for s in samples])


if __name__ == "__main__":
    unittest.main()
