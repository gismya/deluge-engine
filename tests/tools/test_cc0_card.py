"""tools/cc0_card.py: the GUI's integration test reads a card folder of pack/'s CC0 files only (spec §2)."""

import os
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))
import cc0_card  # noqa: E402

LICENSES = """# Generative pack

## Generated files

| File | What it is |
|---|---|
| `SYNTHS/GEN A.XML` | a synth |
| `SAMPLES/DRUMS/GEN B.wav` | a sample |

## Derived from the factory presets

| File | What it is |
|---|---|
| `SYNTHS/Factory C.XML` | a factory copy |
"""


class Cc0CardTest(unittest.TestCase):
    def fake_pack(self, tmp, licenses=LICENSES, files=("SYNTHS/GEN A.XML", "SAMPLES/DRUMS/GEN B.wav",
                                                        "SYNTHS/Factory C.XML")):
        pack = Path(tmp) / "pack"
        for rel in files:
            (pack / rel).parent.mkdir(parents=True, exist_ok=True)
            (pack / rel).write_text(rel)
        (pack / "LICENSES.md").write_text(licenses)
        return pack

    def test_the_wavetable_is_a_mono_wav_with_its_clm_claim(self):
        # E54: the firmware's wavetable signs (AudioFile::loadFile): a `clm ` chunk with `<!>` and the cycle length,
        # or a mono file whose length is a multiple of 2048 frames.
        import struct
        w = cc0_card.wavetable_wav(cycles=8)
        self.assertEqual((w[:4], w[8:12]), (b"RIFF", b"WAVE"))
        self.assertEqual(struct.unpack("<I", w[4:8])[0], len(w) - 8)
        self.assertIn(b"clm ", w)
        self.assertEqual(w[w.index(b"clm ") + 8:w.index(b"clm ") + 15], b"<!>2048")
        data = w.index(b"data")
        self.assertEqual(struct.unpack("<I", w[data + 4:data + 8])[0], 8 * 2048 * 2)
        self.assertEqual(struct.unpack("<H", w[22:24])[0], 1)  # mono
        plain = cc0_card.wavetable_wav(cycles=4, clm=False)
        self.assertNotIn(b"clm ", plain)
        self.assertEqual(struct.unpack("<H", cc0_card.wavetable_wav(cycles=1, channels=2)[22:24])[0], 2)

    def test_only_the_generated_files_are_listed(self):
        self.assertEqual(cc0_card.cc0_files(LICENSES), ["SYNTHS/GEN A.XML", "SAMPLES/DRUMS/GEN B.wav"])

    def test_the_card_holds_the_generated_files_and_nothing_else(self):
        with tempfile.TemporaryDirectory() as tmp:
            pack = self.fake_pack(tmp)
            out = Path(tmp) / "card"
            (out / "stale").mkdir(parents=True)
            cc0_card.make_card(pack, out)
            got = sorted(str(p.relative_to(out)) for p in out.rglob("*") if p.is_file())
            self.assertEqual(got, ["SAMPLES/DRUMS/GEN B.wav", "SYNTHS/GEN A.XML"])
            self.assertEqual((out / "SYNTHS/GEN A.XML").read_text(), "SYNTHS/GEN A.XML")

    def test_a_listed_file_that_is_missing_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            pack = self.fake_pack(tmp, files=("SYNTHS/GEN A.XML",))
            with self.assertRaises(SystemExit) as e:
                cc0_card.make_card(pack, Path(tmp) / "card")
            self.assertIn("GEN B.wav", str(e.exception))

    def test_a_path_outside_the_pack_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            pack = self.fake_pack(tmp, licenses=LICENSES.replace("SYNTHS/GEN A.XML", "../escape.XML"))
            (Path(tmp) / "escape.XML").write_text("x")
            with self.assertRaises(SystemExit):
                cc0_card.make_card(pack, Path(tmp) / "card")

    def test_an_extra_fixture_folder_is_copied_in_without_its_licence(self):
        with tempfile.TemporaryDirectory() as tmp:
            pack = self.fake_pack(tmp)
            extra = Path(tmp) / "fixture"
            (extra / "SONGS").mkdir(parents=True)
            (extra / "SONGS/MY SONG.XML").write_text("song")
            (extra / "LICENSES.md").write_text("CC0")
            out = Path(tmp) / "card"
            paths = cc0_card.make_card(pack, out, extras=[extra])
            self.assertIn("SONGS/MY SONG.XML", paths)
            self.assertEqual((out / "SONGS/MY SONG.XML").read_text(), "song")
            self.assertFalse((out / "LICENSES.md").exists())

    def test_an_extra_without_a_licence_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            pack = self.fake_pack(tmp)
            extra = Path(tmp) / "fixture"
            (extra / "SONGS").mkdir(parents=True)
            (extra / "SONGS/MY SONG.XML").write_text("song")
            with self.assertRaises(SystemExit) as e:
                cc0_card.make_card(pack, Path(tmp) / "card", extras=[extra])
            self.assertIn("LICENSES.md", str(e.exception))

    def test_the_fx_song_fixture_is_a_cc0_extra(self):
        with tempfile.TemporaryDirectory() as tmp:
            pack = self.fake_pack(tmp)
            out = Path(tmp) / "card"
            cc0_card.make_card(pack, out, extras=[cc0_card.FX_SONG_FIXTURE])
            self.assertTrue((out / "SONGS/FX SONG.XML").is_file())

    def test_the_firmware_pack_makes_a_card(self):
        pack = Path(os.environ.get("DELUGE_FIRMWARE_DIR", ROOT / "firmware")) / "pack"
        if not (pack / "LICENSES.md").is_file():
            self.skipTest(f"no firmware pack at {pack}")
        with tempfile.TemporaryDirectory() as tmp:
            paths = cc0_card.make_card(pack, Path(tmp) / "card")
            self.assertTrue(any(p.startswith("SYNTHS/") for p in paths))
            self.assertTrue(any(p.startswith("SAMPLES/") for p in paths))
            self.assertFalse((Path(tmp) / "card/LICENSES.md").exists())


if __name__ == "__main__":
    unittest.main()
