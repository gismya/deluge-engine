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
from unittest import mock

from tools.parity import driver, firmware, procs, reference, script, wavfile

ROOT = Path(__file__).resolve().parents[2]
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

    def test_kind_from_card_path(self):
        self.assertEqual(script.preset_kind("KITS/000 TR-808.XML"), "kit")
        self.assertEqual(script.preset_kind("/kits/x.xml"), "kit")
        self.assertEqual(script.preset_kind("SYNTHS/KITS.XML"), "synth")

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
            self.assertEqual(summary["presets"][0]["engine_error"], "timeout after 1 s")
            self.assertTrue((tmp / "out" / "run.json").exists(), "a timeout still writes run.json")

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
        ok = reference.reference_meta(self.PRESET, "preset_loaded type=synth", 100, 0, 1, 9.0, 3.0, 0)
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

            def capture(_mods, _emu, lines):
                if "b.XML" in lines[0]:
                    raise TimeoutError("no reply to the test port's state request")
                return {"event": "preset_loaded type=synth", "pcm": b"\1" * 8 * 100, "direness": 0, "voices": 1,
                        "gap_ms": 60, "settle_ms": 100, "start_sample": 1000}

            FakeEmu.closed = 0
            with mock.patch.object(reference, "capture", side_effect=capture):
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

    def test_direness_is_sampled_faster_than_the_firmware_decays_it(self):
        self.assertLess(reference.STATE_EVERY_MS, reference.DIRENESS_HOLD_MS,
                        "cpuDireness drops by 1 125 ms after it last rose (kSampleRate >> 3)")
        self.assertGreaterEqual(script.SCRIPT_VERSION, 3, "References sampled off a fixed grid must not be reused")
        self.assertGreaterEqual(script.SCRIPT_VERSION, 5, "References rendered after another preset in one boot neither")


class ClockEmu:
    """A stand-in delugemu with only a virtual clock (ns), as capture() uses it."""

    def __init__(self):
        self.t = 0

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

        def state(_probe, _gen, e):
            requests.append(e.t)
            e.t += reply_ms(len(requests)) * ClockGenEmu.MS
            return {"cpu_direness": direness(len(requests)), "voices": 2,
                    "sample_timer": 44100 * e.t // 1_000_000_000}

        class SlowInject(ClockPresetEmu):
            @staticmethod
            def inject(e, line):
                e.t += inject_ms * ClockGenEmu.MS

        mods = (None, None, ClockGenEmu, SlowInject)
        with mock.patch.object(reference, "stepped_state", side_effect=state):
            got = reference.capture(mods, emu, script.build("synth", "SYNTHS/A.XML"))
        self.last = got
        return requests[1:], got["direness"], got["gap_ms"]  # the first asks for the start sample

    def test_the_start_sample_and_the_injects_are_inside_the_sampling(self):
        """The play lines' injects take ~10 ms each (~150 ms for a script): no span from the start sample's request
        through them may go unmeasured, and the start sample's own reply counts."""
        lines = script.play_lines(script.build("synth", "SYNTHS/A.XML"))
        self.assertGreater(len(lines) * 12, reference.DIRENESS_HOLD_MS, "the injects alone outlast a spike")
        _, direness, gap = self.run_capture(lambda n: 10, inject_ms=12)
        self.assertLessEqual(gap, reference.DIRENESS_HOLD_MS)
        _, direness, _ = self.run_capture(lambda n: 10, inject_ms=12, direness=lambda n: 1 if n == 1 else 0)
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
