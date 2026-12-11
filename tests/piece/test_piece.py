"""Pieces offline (E14, spec §6.1, §6.2, §3.7): `deluge-engine render --piece` on the CC0 pack/ card, and the DIN-over-UDP
route through tools/probe_run.py.

    DELUGE_ENGINE_BUILD=build/release python3 -m unittest discover -s tests/piece -t .

Every run of the Engine has a timeout. Nothing here reads the factory card.
"""

import json
import os
import struct
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))
from tools import cc0_card  # noqa: E402
from tools.parity import piece, tempo_grid  # noqa: E402
FIRMWARE = Path(os.environ.get("DELUGE_FIRMWARE_DIR", ROOT / "firmware"))  # tools/check.py --firmware-dir
PACK = FIRMWARE / "pack"
RENDER_TIMEOUT_S = 300  # ASan renders a 30 s Piece in well under a minute
PROBE_TIMEOUT_S = 240

GENRE = "techno-dub"
SEED = 12345
LENGTH_S = 60.0  # the spec's default length: past the Intro, so a second Section starts
# A CC0 pack/ Sound pick for every Part and lane of Dub techno's roster (the result names them; the test checks it).
PICKS = {
    ("part", 1): "SYNTHS/GENERATIVE/GEN Dub Sub.XML",
    ("part", 2): "SYNTHS/GENERATIVE/GEN Echo Chord Dry.XML",
    ("part", 3): "SYNTHS/GENERATIVE/GEN Dark FM Pad High.XML",
    ("lane", 0): "SAMPLES/DRUMS/Kick/Psy/GEN PSYKICK-Radar.wav",
    ("lane", 1): "SAMPLES/DRUMS/Snare/Dub/GEN DDD1 Snare wet.wav",
    ("lane", 3): "SAMPLES/DRUMS/Block/GEN Wood 1.wav",
    ("lane", 4): "SAMPLES/DRUMS/Other/GEN Ping 1.wav",
    ("lane", 5): "SAMPLES/DRUMS/Ride/GEN Ride 1.wav",
    ("lane", 7): "SAMPLES/DRUMS/Ride/GEN Ride 2.wav",
    ("lane", 8): "SAMPLES/DRUMS/Other/GEN Mallet 1.wav",
    ("lane", 10): "SAMPLES/DRUMS/Other/GEN Mallet 2.wav",
    ("lane", 11): "SAMPLES/FX/Riser/GEN Riser 1.wav",
    ("lane", 12): "SYNTHS/GENERATIVE/FX/GEN Fall.XML",
    ("lane", 13): "SYNTHS/GENERATIVE/FX/GEN Impact Boom.XML",
}


def build_dir():
    return Path(os.environ.get("DELUGE_ENGINE_BUILD", ROOT / "build/release"))


def engine_binary():
    return build_dir() / "deluge-engine"


def pick_args(picks):
    args = []
    for (kind, index), path in picks.items():
        args += ["--pick", f"{kind}:{index}={path}"]
    return args


def render_piece(cache, out, *extra, seed=SEED, length=LENGTH_S, picks=PICKS, genre=GENRE, card=PACK):
    cmd = [str(engine_binary()), "render", "--piece", "--card", str(card), "--card-cache", str(cache),
           "--genre", genre, "--seed", str(seed), "--length", str(length), "--audio", "null",
           *pick_args(picks), "--out", str(out), *extra]
    return subprocess.run(cmd, capture_output=True, text=True, timeout=RENDER_TIMEOUT_S)


def read_wav24(path):
    data = Path(path).read_bytes()
    assert data[:4] == b"RIFF" and data[8:16] == b"WAVEfmt "
    channels, rate = struct.unpack_from("<HI", data, 22)
    bits = struct.unpack_from("<H", data, 34)[0]
    assert data[36:40] == b"data"
    size = struct.unpack_from("<I", data, 40)[0]
    pcm = data[44:44 + size]
    samples = [int.from_bytes(pcm[i:i + 3], "little", signed=True) for i in range(0, len(pcm), 3)]
    return channels, rate, bits, samples


class PieceRenderTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if not engine_binary().exists():
            raise unittest.SkipTest(f"no {engine_binary()}")
        cls.tmp = tempfile.TemporaryDirectory(prefix="e14-piece-")
        cls.dir = Path(cls.tmp.name)
        cls.cache = cls.dir / "cache"
        cls.runs = []
        for n in (1, 2):
            out = cls.dir / f"piece{n}.wav"
            r = render_piece(cls.cache, out, "--recipe-file", str(out.with_suffix(".recipe.xml")))
            cls.runs.append((r, out, out.with_suffix(".json")))

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def result(self, n=0):
        r, wav, js = self.runs[n]
        self.assertEqual(r.returncode, 0, r.stderr[-3000:])
        return json.loads(js.read_text())

    def test_renders_twice_to_the_same_bytes(self):
        (r1, wav1, js1), (r2, wav2, js2) = self.runs
        self.assertEqual(r1.returncode, 0, r1.stderr[-3000:])
        self.assertEqual(r2.returncode, 0, r2.stderr[-3000:])
        self.assertEqual(wav1.read_bytes(), wav2.read_bytes(), "the WAV differs between two renders")
        self.assertEqual(js1.read_bytes(), js2.read_bytes(), "the result differs between two renders")
        self.assertFalse(Path(str(wav1) + ".part").exists())

    def test_wav_is_the_length_asked_and_not_silent(self):
        self.result()
        channels, rate, bits, samples = read_wav24(self.runs[0][1])
        self.assertEqual((channels, rate, bits), (2, 44100, 24))
        self.assertEqual(len(samples), int(LENGTH_S * 44100) * 2)
        peak = max(abs(s) for s in samples)
        self.assertGreater(peak, 2 ** 23 // 100, "the Piece is silent (peak below -40 dBFS)")
        # Sound in every 5 s window, not only a click at the start.
        window = 5 * 44100 * 2
        for start in range(0, len(samples), window):
            self.assertGreater(max(abs(s) for s in samples[start:start + window]), 2 ** 23 // 1000,
                               f"silent from {start // 2 / 44100:.0f} s")

    def test_reports_the_recipe_with_every_pick(self):
        res = self.result()
        recipe = res["recipe"]
        self.assertEqual(recipe["genre"], GENRE)
        self.assertEqual(recipe["seed"], SEED)
        self.assertEqual(res["request"]["entropy"], SEED, "the Seed sets entropy too (spec 6.1)")
        self.assertTrue(20 <= recipe["tempo"] <= 999)
        self.assertIn(recipe["key"], range(12))
        self.assertEqual(set(recipe["macros"]), {"energy", "density", "complexity", "motion"})
        slots = set()
        for part in recipe["parts"]:
            if "lanes" in part:
                for lane in part["lanes"]:
                    key = ("lane", lane["lane"])
                    slots.add(key)
                    self.assertEqual(lane["pick"], PICKS.get(key), f"{part['name']} {lane['name']}")
                    self.assertEqual(lane["played"], {"source": "pick", "path": PICKS.get(key)},
                                     f"{part['name']} {lane['name']}")
            else:
                key = ("part", part["index"])
                slots.add(key)
                self.assertEqual(part["pick"], PICKS.get(key), part["name"])
                self.assertEqual(part["played"], {"source": "pick", "path": PICKS.get(key)}, part["name"])
        self.assertEqual(slots, set(PICKS), "the test's picks must be every Part and lane of the roster")
        self.assertEqual(res["warnings"], [])
        self.assertEqual(res["sounds_missing"], 0)

    def test_writes_the_recipe_as_it_played_as_a_recipe_file(self):
        # Piece Parity's check 1 (E17) holds this against the Recipe delugemu's quick save writes.
        res = self.result()
        texts = [js.with_suffix(".recipe.xml").read_text() for _r, _wav, js in self.runs]
        self.assertEqual(texts[0], texts[1], "the Recipe file differs between two renders")
        fields = piece.recipe_fields(texts[0])
        recipe = res["recipe"]
        self.assertEqual(fields["recipe.genre"], GENRE)
        self.assertEqual(fields["recipe.seed"], str(SEED))
        self.assertEqual(int(fields["recipe.tempo"]), round(recipe["tempo"] * 100))
        self.assertEqual(int(fields["recipe.key"]), recipe["key"])
        self.assertEqual(fields["recipe.scale"], recipe["scale_name"])
        self.assertEqual(int(fields["recipe.swing"]), recipe["swing"])
        for part in recipe["parts"]:
            self.assertEqual(fields[f"part[{part['name']}].take"], "0")
            if "lanes" not in part:
                self.assertEqual(fields[f"part[{part['name']}].sound"], PICKS[("part", part["index"])])
        lanes = {v for k, v in fields.items() if k.startswith("lane[") and k.endswith(".sound")}
        self.assertEqual(lanes, {path for (kind, _), path in PICKS.items() if kind == "lane"})

    def test_the_audio_holds_the_recipes_tempo(self):
        """E28: the Engine's audio stays on the Recipe's beat grid at 44.1 kHz. Each 8 s span's kick and bass, folded
        onto one beat, sits where its Section's first span's does, within tempo_grid's 0.5 ms (one bin). A render
        150 ppm slow would drift 3.6 ms over the Groove's 24 s; delugemu's lost rings step 10-25 ms at a phrase
        (its Reference of the pack Piece: 11.5 ms at bar 8). A new firmware pattern could change a span's folded
        shape: look with `python3 -m tools.parity.tempo_grid --result RESULT.json --span 4 WAV` before blaming
        the Engine's clock."""
        result = self.result()
        tempo, sections = float(result["recipe"]["tempo"]), [s["time_s"] for s in result["sections"]]
        _, _, _, samples = read_wav24(self.runs[0][1])
        mono = [(samples[i] + samples[i + 1]) / (2.0 * (1 << 23)) for i in range(0, len(samples), 2)]
        lags = tempo_grid.phases(mono, tempo, span_s=8.0, sections=sections, max_ms=40)
        self.assertGreaterEqual(len(lags), 6, lags)
        off = [(round(a, 1), lag) for a, _, lag in lags if abs(lag) > tempo_grid.RESOLUTION_S * 1000]
        self.assertEqual(off, [], f"spans off the Recipe's grid ({tempo:g} BPM): {lags}")

    def test_reports_sections_peaks_and_voices(self):
        res = self.result()
        sections = res["sections"]
        self.assertGreaterEqual(len(sections), 2, sections)
        self.assertEqual(sections[0]["name"], "INTRO")
        self.assertEqual(sections[0]["bar"], 0)
        self.assertLess(sections[0]["time_s"], 0.01)
        times = [s["time_s"] for s in sections]
        self.assertEqual(times, sorted(times))
        self.assertTrue(all(0 <= t < LENGTH_S for t in times))
        self.assertGreater(sections[1]["bar"], 0)
        self.assertTrue(1900 <= len(res["peaks"]) <= 2000, len(res["peaks"]))
        self.assertTrue(all(-1 <= lo <= hi <= 1 for lo, hi in res["peaks"]))
        self.assertGreater(res["peak_voices"], 0)
        self.assertEqual(res["dma_overruns"], 0)
        self.assertEqual(res["frames"], int(LENGTH_S * 44100))
        self.assertEqual(res["duration_s"], LENGTH_S)


    def test_reports_notes_per_part_and_lane_from_performs_log(self):
        res = self.result()
        notes = res["notes"]
        self.assertEqual(notes["source"], "perform_log", notes.get("error"))
        self.assertEqual(notes["ticks_per_beat"], 96)
        tracks = notes["tracks"]
        keys = [(t["part"], t.get("lane", -1)) for t in tracks]
        self.assertEqual(keys, sorted(keys), "tracks go by part, then lane")
        self.assertEqual(len(keys), len(set(keys)))
        parts = {p["index"]: p for p in res["recipe"]["parts"]}
        for track in tracks:
            part = parts[track["part"]]
            if "lanes" in part:
                self.assertIn(track["lane"], [lane["lane"] for lane in part["lanes"]])
            else:
                self.assertNotIn("lane", track)
            self.assertTrue(track["notes"])
            starts = [n[0] for n in track["notes"]]
            self.assertEqual(starts, sorted(starts))
            for seconds, length, pitch, velocity, tick, ticks in track["notes"]:
                self.assertTrue(0 <= seconds < LENGTH_S)
                self.assertGreater(length, 0)
                self.assertGreater(ticks, 0)
                self.assertIn(pitch, range(128))
                self.assertIn(velocity, range(1, 128))
        # Steady tempo: a note's time is its tick at the Recipe's tempo.
        seconds_per_tick = 60.0 / (res["recipe"]["tempo"] * 96)
        first = tracks[0]["notes"][-1]
        self.assertAlmostEqual(first[0], first[4] * seconds_per_tick, places=3)
        self.assertGreaterEqual(len({t["part"] for t in tracks}), 3, "most parts play in a minute")


class PieceFailureTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if not engine_binary().exists():
            raise unittest.SkipTest(f"no {engine_binary()}")
        cls.tmp = tempfile.TemporaryDirectory(prefix="e14-fail-")
        cls.dir = Path(cls.tmp.name)
        cls.cache = cls.dir / "cache"

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def test_no_recipe_taken_fails_and_leaves_no_wav(self):
        out = self.dir / "norecipe.wav"
        r = render_piece(self.cache, out, "--test-no-recipe", length=2, picks={})
        self.assertEqual(r.returncode, 1, r.stderr[-2000:])
        self.assertIn("gen_next_recipe taken", r.stderr)
        self.assertFalse(out.exists())
        self.assertFalse(Path(str(out) + ".part").exists())
        self.assertFalse(out.with_suffix(".json").exists())

    def test_freeze_exits_70_with_its_code(self):
        out = self.dir / "freeze.wav"
        r = render_piece(self.cache, out, "--test-freeze-at", "6", length=5, picks={})
        self.assertEqual(r.returncode, 70, r.stderr[-2000:])
        self.assertIn("FREEZE_WITH_ERROR TEST", r.stderr)
        self.assertFalse(out.exists())
        self.assertFalse(Path(str(out) + ".part").exists(), "a freeze left the WAV's .part file")
        self.assertFalse(out.with_suffix(".json").exists())

    def test_the_optional_recipe_fields_are_played(self):
        out = self.dir / "fields.wav"
        r = render_piece(self.cache, out, "--macros", "10,20,30,40", "--tempo", "123.5", "--key", "4", "--scale", "1",
                         "--swing", "-5", length=2, picks={})
        self.assertEqual(r.returncode, 0, r.stderr[-2000:])
        recipe = json.loads(out.with_suffix(".json").read_text())["recipe"]
        self.assertEqual(recipe["macros"], {"energy": 10, "density": 20, "complexity": 30, "motion": 40})
        self.assertEqual((recipe["tempo"], recipe["key"], recipe["scale"], recipe["swing"]), (123.5, 4, 1, -5))

    def test_the_firmware_s_last_scale_is_played_and_named(self):
        # Whatever the firmware's count (#123): its last scale renders under its own name.
        names = piece.scale_names(FIRMWARE)
        out = self.dir / "last-scale.wav"
        r = render_piece(self.cache, out, "--scale", str(len(names) - 1), length=2, picks={})
        self.assertEqual(r.returncode, 0, r.stderr[-2000:])
        recipe = json.loads(out.with_suffix(".json").read_text())["recipe"]
        self.assertEqual((recipe["scale"], recipe["scale_name"]), (len(names) - 1, names[-1]))

    def test_rolled_picks_on_a_card_without_them_warn(self):
        out = self.dir / "rolled.wav"
        r = render_piece(self.cache, out, length=2, picks={}, seed=7)
        self.assertEqual(r.returncode, 0, r.stderr[-2000:])
        res = json.loads(out.with_suffix(".json").read_text())
        self.assertGreater(res["sounds_missing"], 0)
        self.assertEqual(res["notes"]["source"], "perform_log", res["notes"].get("error"))
        self.assertTrue(res["warnings"])
        for w in res["warnings"]:
            self.assertIn(w["source"], {"silent", "default", "fallback", "card_error"})

    def test_option_errors(self):
        out = self.dir / "bad.wav"
        cases = [
            (["--genre", "no-such-genre"], "unknown genre"),
            (["--pick", "part:x=Y"], "--pick takes"),
            (["--pick", "slot:1=Y"], "--pick takes"),
            (["--pick", "part:7=Y"], "--pick takes"),
            (["--pick", "lane:15=Y"], "--pick takes"),
            (["--macros", "1,2,3"], "--macros"),
            (["--macros", "1,2,3,51"], "--macros"),
            (["--tempo", "9.99"], "--tempo"),
            (["--key", "12"], "--key"),
            (["--scale", str(len(piece.scale_names(FIRMWARE)))], "--scale"),
            (["--swing", "50"], "--swing"),
            (["--length", "0"], "--length"),
            (["--length", "1201"], "--length"),
            (["--seed", "-1"], "--seed"),
            (["--audio", "default"], "--audio null"),
            (["--bogus"], "unknown option"),
        ]
        for extra, message in cases:
            with self.subTest(extra=extra):
                r = render_piece(self.cache, out, *extra, length=1, picks={})
                self.assertEqual(r.returncode, 2, r.stderr[-1000:])
                self.assertIn(message, r.stderr)
        r = subprocess.run([str(engine_binary()), "render", "--piece", "--card", str(PACK), "--out", str(out)],
                           capture_output=True, text=True, timeout=60)
        self.assertEqual(r.returncode, 2)
        self.assertIn("--genre", r.stderr)

    def test_a_pick_the_test_port_refuses_fails(self):
        out = self.dir / "refused.wav"
        # Within the option's bounds, but longer than a Sound pick holds: the test port refuses the line.
        r = render_piece(self.cache, out, length=1, picks={("part", 6): "SYNTHS/" + "X" * 300 + ".XML"})
        self.assertEqual(r.returncode, 1, r.stderr[-1000:])
        self.assertIn("refused", r.stderr)
        self.assertFalse(out.exists())


# A Deluge's MIDI routing file (firmware #588): drums, bass and chords to MIDI channels. On a Deluge those Parts become
# MIDI tracks; the host drops DIN output (spec-v2 §7.1), so the Engine ignores the file and plays every Part as sound.
MIDI_OUT_XML = """<?xml version="1.0" encoding="UTF-8"?>
<midiOut>
	<route
		row="drums"
		channel="10" />
	<route
		row="bass"
		channel="2" />
	<route
		row="chords"
		channel="3" />
</midiOut>
"""


class MidiRoutingFileTest(unittest.TestCase):
    def test_a_card_s_midi_routing_file_changes_no_sample(self):
        if not engine_binary().exists():
            self.skipTest(f"no {engine_binary()}")
        with tempfile.TemporaryDirectory(prefix="deluge-midi-out-") as tmp:
            outs = {}
            for routed in (False, True):
                card = Path(tmp, f"card-{routed}")
                cc0_card.make_card(PACK, card)
                # Both cards get the folder: its presence alone moves the Piece's start by a few samples.
                (card / "GENERATIVE").mkdir(exist_ok=True)
                if routed:
                    (card / "GENERATIVE" / "MIDI OUT.XML").write_text(MIDI_OUT_XML)
                out = Path(tmp, f"piece-{routed}.wav")
                r = render_piece(Path(tmp, f"cache-{routed}"), out, length=10, card=card)
                self.assertEqual(r.returncode, 0, r.stderr[-3000:])
                outs[routed] = out.read_bytes()
            self.assertTrue(outs[True] == outs[False], "a routed Part went silent: the Engine read MIDI OUT.XML")
            self.assertEqual((card / "GENERATIVE" / "MIDI OUT.XML").read_text(), MIDI_OUT_XML, "the card's file stays")


class ProbeRouteTest(unittest.TestCase):
    """DIN MIDI over UDP (spec 3.7): the firmware's own probe runs its smoke script against the Engine."""

    def test_probe_run_passes_the_test_port_smoke_script(self):
        if not engine_binary().exists():
            self.skipTest(f"no {engine_binary()}")
        with tempfile.TemporaryDirectory(prefix="e14-probe-") as tmp:
            log = Path(tmp) / "engine.log"
            r = subprocess.run([sys.executable, str(ROOT / "tools/probe_run.py"), "--engine", str(engine_binary()),
                                "--firmware-dir", str(FIRMWARE), "--card", str(PACK), "--card-cache",
                                str(Path(tmp) / "cache"), "--script", "test_port_smoke.txt", "--pace", "1",
                                "--timeout", str(PROBE_TIMEOUT_S - 30), "--log", str(log)],
                               capture_output=True, text=True, timeout=PROBE_TIMEOUT_S)
            self.assertEqual(r.returncode, 0, r.stdout[-3000:] + log.read_text()[-2000:])
            self.assertIn("test_port_smoke.txt: 12 expects, 0 failed", r.stdout)
            self.assertIn("probe: done (signal)", log.read_text())

    def test_probe_option_errors(self):
        if not engine_binary().exists():
            self.skipTest(f"no {engine_binary()}")
        for args, message in [([], "--din-udp"), (["--din-udp", "1"], "LISTEN:SEND"),
                              (["--din-udp", "1:2", "--pace", "-1"], "--pace"),
                              (["--din-udp", "1:2", "--audio", "default"], "--audio null")]:
            with self.subTest(args=args):
                r = subprocess.run([str(engine_binary()), "probe", "--card", str(PACK), *args], capture_output=True,
                                   text=True, timeout=60)
                self.assertEqual(r.returncode, 2, r.stderr)
                self.assertIn(message, r.stderr)


if __name__ == "__main__":
    unittest.main()
