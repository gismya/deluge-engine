"""tools/parity without delugemu or an Engine build: the per-preset script (spec §9.1), the cache keys, the batching
into at most 4 delugemu instances, the speed projection (spec §9.2), the refusal of a Reference rendered with
cpu_direness above 0 (spec §9.5), and the WAV format."""

import json
import os
import subprocess
import tempfile
import unittest
import wave
from pathlib import Path

from tools.parity import driver, firmware, reference, script, wavfile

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
        with tempfile.TemporaryDirectory() as tmp:
            stem = p.ref_stem(tmp, "abc")
            stem.parent.mkdir(parents=True)
            self.assertIsNone(driver.cached(p, tmp, "abc"))
            stem.with_suffix(".wav").write_bytes(b"RIFF")
            good = {"ok": True, "key": p.key("abc"), "cpu_direness": 0}
            for meta, hit in ((good, True), (dict(good, cpu_direness=1), False), (dict(good, ok=False), False),
                              (dict(good, key="other"), False)):
                stem.with_suffix(".json").write_text(json.dumps(meta))
                self.assertEqual(driver.cached(p, tmp, "abc") is not None, hit, meta)
            self.assertIsNone(driver.cached(p, tmp, "def"), "another firmware commit is another key")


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
            (repo / "untracked.txt").write_text("u")
            self.assertEqual(len(firmware.commit(repo)), 40, "untracked files don't make a checkout dirty")
            (repo / "a.txt").write_text("b")
            with self.assertRaises(RuntimeError):
                firmware.commit(repo)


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
