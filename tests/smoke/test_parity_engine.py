"""The Engine side of preset Parity (E5, spec §9.1): `deluge-engine render --script` runs the Parity script through
the inject route, and `tools.parity` takes a cached Reference without delugemu. CC0 content only (firmware/pack/).

    DELUGE_ENGINE_BUILD=build/release python3 -m unittest tests/smoke/test_parity_engine.py
"""

import math
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))  # run as a script too: `tests` and `tools` import from the repo root
from tests.core.test_engine import make_cc0_card_with_kit  # noqa: E402
from tests.helpers import build_dir  # noqa: E402
from tools.parity import driver, metrics, script, songfx, tier, wavfile  # noqa: E402

FIRMWARE = Path(os.environ.get("DELUGE_FIRMWARE_DIR", ROOT / "firmware"))
SINE = "SYNTHS/GENERATIVE/GEN Sine Sub.XML"
TIMEOUT_S = 180
SILENT = 1e-4  # of full scale


def engine_binary():
    return build_dir() / "deluge-engine"


def rms(left, rate, a, b):
    seg = left[int(a * rate):int(b * rate)]
    return math.sqrt(sum(v * v for v in seg) / max(1, len(seg))) / 2**23


def render_script(card, lines, out, cache, extra=()):
    path = Path(out).with_suffix(".txt")
    path.write_text(script.text(list(script.SESSION_LINES) + lines))
    return subprocess.run([str(engine_binary()), "render", "--card", str(card), "--card-cache", str(cache),
                           "--script", str(path), "--out", str(out), "--audio", "null", *extra],
                          capture_output=True, text=True, timeout=TIMEOUT_S)


def mean_window(stderr):
    m = re.search(r"render windows: (\d+) renders, mean ([0-9.]+) samples", stderr)
    assert m, stderr
    return float(m.group(2))


class ParityEngineSideTest(unittest.TestCase):
    def test_synth_script_renders_its_notes_and_repeats_exactly(self):
        lines = script.build("synth", SINE)
        lead = script.LEAD_IN_MS / 1000
        with tempfile.TemporaryDirectory(prefix="deluge-e5-script-") as tmp:
            outs = []
            for n in range(2):
                out = Path(tmp) / f"sine{n}.wav"
                r = render_script(FIRMWARE / "pack", lines, out, Path(tmp) / "cache")
                self.assertEqual(r.returncode, 0, r.stderr)
                self.assertIn("preset_loaded type=synth", r.stderr)
                outs.append(out.read_bytes())
            self.assertEqual(outs[0], outs[1], "the inject route must render the same bytes twice")
            rate, samples = wavfile.read_24(Path(tmp) / "sine0.wav")
            left = samples[0::2]
            self.assertEqual(len(left), round(script.played_ms(lines[1:]) * rate / 1000))
            self.assertLess(rms(left, rate, 0, lead - 0.05), SILENT, "silent before the first note")
            onset = next(i for i, v in enumerate(left) if abs(v) > SILENT * 2**23) / rate
            self.assertAlmostEqual(onset, lead, delta=0.02)
            self.assertGreater(rms(left, rate, lead + 0.2, lead + 0.8), 10 * SILENT, "C2 sounds")
            self.assertGreater(rms(left, rate, lead + 5.2, lead + 6.8), 10 * SILENT, "the chord sounds")

    def test_ticks_per_read_sets_the_render_window(self):
        """Spec §9.1's render-window check renders at two host window sizes: the virtual clock's step per timer read
        (--ticks-per-read) sets how much audio the DMA has drained when the audio routine runs."""
        lines = script.build("synth", SINE)
        with tempfile.TemporaryDirectory(prefix="deluge-e6-window-") as tmp:
            windows = []
            for ticks in (driver.WINDOW_TICKS_PER_READ[0], driver.WINDOW_TICKS_PER_READ[1]):
                out = Path(tmp) / f"w{ticks}.wav"
                r = render_script(FIRMWARE / "pack", lines, out, Path(tmp) / "cache", ("--ticks-per-read", str(ticks)))
                self.assertEqual(r.returncode, 0, r.stderr)
                self.assertEqual(driver.overruns(r.stderr), 0, "a render with overruns captured unrendered audio")
                self.assertIn("overruns 0", r.stderr)
                windows.append(mean_window(r.stderr))
            self.assertGreater(windows[1], 2 * windows[0], f"mean windows {windows}")
            self.assertLessEqual(windows[1], 128)
            r = render_script(FIRMWARE / "pack", lines, Path(tmp) / "bad.wav", Path(tmp) / "cache",
                              ("--ticks-per-read", "0"))
            self.assertEqual(r.returncode, 2, r.stderr)

    def test_start_sample_meets_the_references_sample_timer(self):
        """A free-running LFO's phase at a new Sound's first note follows the firmware's audio sample timer, so the
        Engine plays its script from the Reference's value (delugemu boots for seconds before its first preset)."""
        lines = script.build("synth", SINE)
        with tempfile.TemporaryDirectory(prefix="deluge-e6-start-") as tmp:
            r = render_script(FIRMWARE / "pack", lines, Path(tmp) / "a.wav", Path(tmp) / "cache")
            self.assertEqual(r.returncode, 0, r.stderr)
            natural = int(re.search(r"start sample: (\d+)", r.stderr).group(1))
            target = natural + 5 * 44100
            r = render_script(FIRMWARE / "pack", lines, Path(tmp) / "b.wav", Path(tmp) / "cache",
                              ("--start-sample", str(target)))
            self.assertEqual(r.returncode, 0, r.stderr)
            got = int(re.search(r"start sample: (\d+)", r.stderr).group(1))
            self.assertGreaterEqual(got, target)
            self.assertLess(got - target, 128, "within a render window")
            rate, samples = wavfile.read_24(Path(tmp) / "b.wav")
            self.assertEqual(len(samples) // 2, round(script.played_ms(lines[1:]) * rate / 1000))
            r = render_script(FIRMWARE / "pack", lines, Path(tmp) / "c.wav", Path(tmp) / "cache",
                              ("--start-sample", "1"))
            self.assertEqual(r.returncode, 1, "a start the Engine has already passed is an error")
            self.assertIn("behind", r.stderr)

    def test_the_sample_clock_stamps_the_first_note_on_the_lead_ins_end(self):
        """Seam S8: under the session's "hold sample_clock" the lead-in starts on the first render window at the start
        sample and lasts exactly its ms * 44.1 samples; render --script prints the play lines' events, so the
        "report sample" stamp comes out of the Engine as it does out of delugemu, and no line runs late."""
        lines = script.build("synth", SINE)
        self.assertIn("hold sample_clock", script.SESSION_LINES)
        with tempfile.TemporaryDirectory(prefix="deluge-e23-clock-") as tmp:
            for extra in ((), ("--start-sample", "300000")):
                r = render_script(FIRMWARE / "pack", lines, Path(tmp) / "a.wav", Path(tmp) / "cache", extra)
                self.assertEqual(r.returncode, 0, r.stderr)
                start = int(re.search(r"start sample: (\d+)", r.stderr).group(1))
                events = driver.play_events(r.stderr)
                self.assertEqual(script.stamp(events), start + script.lead_in_samples(lines), r.stderr)
                self.assertEqual(script.late_lines(events), [])

    def test_kit_script_plays_each_drum(self):
        with tempfile.TemporaryDirectory(prefix="deluge-e5-kit-") as tmp:
            card = Path(tmp) / "card"
            make_cc0_card_with_kit(card)
            path = "KITS/TEST CC0 KIT.XML"
            lines = script.build("kit", path, (card / path).read_bytes())
            self.assertEqual(len([line for line in lines if line.startswith("midi 9f")]), 2)
            out = Path(tmp) / "kit.wav"
            r = render_script(card, lines, out, Path(tmp) / "cache")
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertIn("preset_loaded type=kit", r.stderr)
            rate, samples = wavfile.read_24(out)
            left = samples[0::2]
            lead = script.LEAD_IN_MS / 1000
            self.assertLess(rms(left, rate, 0, lead - 0.05), SILENT)
            for i in range(2):
                t = lead + i * script.KIT_SPACING_MS / 1000
                self.assertGreater(rms(left, rate, t, t + 0.1), 10 * SILENT, f"drum {i} sounds")

    def test_script_with_fx_song_changes_the_output_against_the_blank_song(self):
        """E37 (#132): `render --script --fx-song` applies the fixture song's Song FX and tempo, repeats byte for byte,
        fails on a missing FX song (never falls back silently), and changes the output well past Parity tolerances
        against the blank song so an ignored FX song can't pass."""
        stab = "SYNTHS/GENERATIVE/GEN House Stab.XML"
        lines = script.build("synth", stab, tail_ms=script.SONGFX_TAIL_MS)
        with tempfile.TemporaryDirectory(prefix="deluge-e37-fx-") as tmp:
            tmp = Path(tmp)
            card = tmp / "card"
            shutil.copytree(FIRMWARE / "pack", card)
            dst_song = card / tier.FX_SONG_CARD_PATH
            dst_song.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy(tier.FX_SONG_FILE, dst_song)
            cache = tmp / "cache"

            dry = tmp / "dry.wav"
            r_dry = render_script(card, lines, dry, cache, ("--start-sample", "300000"))
            self.assertEqual(r_dry.returncode, 0, r_dry.stderr)
            self.assertNotIn("fx song", r_dry.stderr)

            wet1 = tmp / "wet1.wav"
            r_wet1 = render_script(card, lines, wet1, cache,
                                   ("--start-sample", "300000", "--fx-song", tier.FX_SONG_CARD_PATH))
            self.assertEqual(r_wet1.returncode, 0, r_wet1.stderr)
            self.assertIn(f"render: fx song applied {tier.FX_SONG_CARD_PATH}", r_wet1.stderr)

            wet2 = tmp / "wet2.wav"
            r_wet2 = render_script(card, lines, wet2, cache,
                                   ("--start-sample", "300000", "--fx-song", tier.FX_SONG_CARD_PATH))
            self.assertEqual(r_wet2.returncode, 0, r_wet2.stderr)
            self.assertEqual(wet1.read_bytes(), wet2.read_bytes(), "FX-song script render must repeat exactly")

            cmp = metrics.compare(metrics.analyse(dry, lines), metrics.analyse(wet1, lines))
            over = metrics.over(cmp["worst"])
            self.assertTrue(over, f"FX song didn't move output past tolerance: {cmp['worst']}")
            self.assertGreater(cmp["worst"]["envelope_db"], 3.0, cmp["worst"])

            r_bad = render_script(card, lines, tmp / "bad.wav", cache, ("--fx-song", "SONGS/NO SUCH SONG.XML"))
            self.assertEqual(r_bad.returncode, 1, r_bad.stderr)
            self.assertIn("fx song failed", r_bad.stderr)
            self.assertFalse((tmp / "bad.wav").exists())

            # --fx-song-sample advances to N before applying the FX song, so a new reverb model's LFOs start there.
            r_fx_s = render_script(card, lines, tmp / "fx-s.wav", cache,
                                   ("--fx-song", tier.FX_SONG_CARD_PATH, "--fx-song-sample", "280000",
                                    "--start-sample", "300000"))
            self.assertEqual(r_fx_s.returncode, 0, r_fx_s.stderr)
            self.assertIn(f"render: fx song applied {tier.FX_SONG_CARD_PATH}", r_fx_s.stderr)
            r_no_fx = render_script(card, lines, tmp / "no-fx.wav", cache, ("--fx-song-sample", "280000"))
            self.assertEqual(r_no_fx.returncode, 2, r_no_fx.stderr)

    def test_failed_load_fails_the_render(self):
        with tempfile.TemporaryDirectory(prefix="deluge-e5-missing-") as tmp:
            r = render_script(FIRMWARE / "pack", script.build("synth", "SYNTHS/NO SUCH.XML"), Path(tmp) / "x.wav",
                              Path(tmp) / "cache")
            self.assertEqual(r.returncode, 1, r.stderr)
            self.assertIn("preset_load_failed", r.stderr)
            self.assertFalse((Path(tmp) / "x.wav").exists())

    def test_driver_takes_a_cached_reference_without_delugemu(self):
        preset = driver.make_preset(FIRMWARE / "pack" / SINE)
        with tempfile.TemporaryDirectory(prefix="deluge-e5-driver-") as tmp:
            tmp = Path(tmp)
            cache = tmp / "refs"
            card_id = driver.card_identity(tmp / "none.img")
            stem = preset.ref_stem(cache, "testcommit", card_id)
            stem.parent.mkdir(parents=True)
            wavfile.write_s32_as_24(stem.with_suffix(".wav"), b"\0" * 8 * 441)
            stem.with_suffix(".json").write_text(
                f'{{"ok": true, "cpu_direness": 0, "key": "{preset.key("testcommit", card_id)}"}}')
            options = dict(out=tmp / "out", jobs=4, sd_image=tmp / "none.img", delugemu=tmp / "none",
                           qemu=tmp / "none", engine=engine_binary(), card_cache=tmp / "cards", log=lambda _: None)
            with mock.patch.object(driver.firmware, "commit", return_value="testcommit"):
                summary, failed = driver.render([preset], cache_root=cache, elf_root=tmp / "elf", **options)
                self.assertEqual(failed, [])
                entry = summary["presets"][0]
                self.assertTrue(entry["reference_cached"])
                self.assertTrue(Path(entry["reference_wav"]).exists())
                self.assertTrue(Path(entry["engine_wav"]).exists())
                self.assertIsNone(summary["speed"])

                # A cache miss needs delugemu and its card: missing, the run stops (spec §14: park the ticket).
                stem.with_suffix(".json").unlink()
                with self.assertRaisesRegex(RuntimeError, "park the ticket"):
                    driver.render([preset], cache_root=cache, elf_root=tmp / "elf", **options)


if __name__ == "__main__":
    unittest.main()
