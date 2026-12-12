"""Agent access (E59, spec-v2 §14): the CLI verbs for Synths and Kits, driven as an agent would, on CC0 content.

This folder is the "CI script" of spec-v2 §14.4: the local gate (tools/check.py's asan and release steps) runs it.
One script (setUpClass) drives every verb on a temporary card folder of pack/'s CC0 files (tools/cc0_card.py, with a
CC0 wavetable) and its own card cache, each run with a timeout and `--audio null`; the tests read what it did:

- `templates`: every template, its kind, areas and ranges;
- `roll --name`: the agent form of §8.3 writes a new file under SYNTHS/AGENT/ (KITS/AGENT/ for the Kit template),
  and an area roll from a card file (`--area A --from CARDPATH`);
- `get`: every Setting and cable with raw and display values (display values checked against tools/templates.py's
  shown_number, the GUI's scaling); named Settings only;
- `set` with a param, a choice and a cable (display values, and a raw one as `raw:N`) saves a new file, and `get`
  after it sees the new file; a second `set` to an existing name fails, also in another case; a refused edit writes
  nothing;
- `save-as`: a copy by the firmware's writer, the same values;
- `render --metrics`: level, third-octave spectrum and envelope per note (the bands checked against
  tools/parity/metrics.py's on the WAV `--out` wrote), and `--out` inside the card refused (also roll's worker form);
- a Kit through roll, set and save-as into KITS/AGENT/;
- nothing outside SYNTHS/AGENT/ and KITS/AGENT/ changes in the card folder.

    DELUGE_ENGINE_BUILD=build/release python3 -m unittest tests/agent/test_agent_cli.py
"""

import hashlib
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(ROOT / "tools"))
FIRMWARE = Path(os.environ.get("DELUGE_FIRMWARE_DIR", ROOT / "firmware"))

import cc0_card  # noqa: E402
import templates  # noqa: E402
from tools.parity import metrics as parity_metrics  # noqa: E402
from tests.helpers import build_dir  # noqa: E402

TIMEOUT_S = 300  # one verb: a boot, and for roll at most 20 draws of about 12 s of audio, offline (ASan is slower)
WAVETABLE = "SAMPLES/WAVETABLES/E59 Table.wav"
SOURCE = "SYNTHS/GENERATIVE/GEN Sine Sub.XML"
CATALOGUE = templates.load_catalogue()
SETTINGS = {s["name"]: s for s in CATALOGUE["settings"]}
NUMBER_KINDS = {"std50", "half50", "pan25", "knob128", "int", "semitones", "cents", "cable"}
VIBRATO = "lfo1->cable.pitch"  # a cable shown as a Setting: display kind `cable`


def cable_shown(amount):
    """A cable amount as the Deluge shows it (values.dart's formatCableAmount)."""
    h = (amount * 5000 + (1 << 29)) >> 30
    return ("+" if h > 0 else "-" if h < 0 else "") + f"{abs(h) // 100}.{abs(h) % 100:02d}"


def engine():
    return build_dir() / "deluge-engine"


def snapshot(card):
    """Every file and folder of the card folder outside the AGENT folders, by path, with a hash of each file's bytes.
    SYNTHS/ and KITS/ themselves are left out: saving into KITS/AGENT/ makes KITS/ on a card that has none."""
    out = {}
    for p in sorted(card.rglob("*")):
        rel = p.relative_to(card).as_posix()
        if rel.upper().startswith(("SYNTHS/AGENT", "KITS/AGENT")) or rel.upper() in ("SYNTHS", "KITS"):
            continue
        out[rel] = hashlib.sha256(p.read_bytes()).hexdigest() if p.is_file() else "dir"
    return out


class Run:
    def __init__(self, args, proc):
        self.args = args
        self.code = proc.returncode
        self.stderr = proc.stderr
        try:
            self.json = json.loads(proc.stdout) if proc.stdout.strip() else None
        except json.JSONDecodeError:
            self.json = None
        self.stdout = proc.stdout

    def why(self):
        return f"{' '.join(self.args)}\nexit {self.code}\nstdout {self.stdout[-2000:]}\nstderr {self.stderr[-3000:]}"


class AgentVerbs(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory(prefix="deluge-e59-")
        cls.dir = Path(cls.tmp.name)
        cls.card = cls.dir / "card"
        cc0_card.make_card(FIRMWARE / "pack", cls.card)
        (cls.card / WAVETABLE).parent.mkdir(parents=True, exist_ok=True)
        (cls.card / WAVETABLE).write_bytes(cc0_card.wavetable_wav(cycles=8))
        cls.cache = cls.dir / "cache"
        cls.out = cls.dir / "out"
        cls.out.mkdir()
        cls.before = snapshot(cls.card)

        # The script: every verb, in the order an agent would use them.
        cls.templates = cls.verb("templates")
        cls.roll = cls.verb("roll", "--template", "pad", "--roll", "1", "--name", "Agent Pad")
        cls.area_roll = cls.verb("roll", "--template", "pad", "--roll", "2", "--area", "filter",
                                "--from", "SYNTHS/AGENT/Agent Pad.XML", "--name", "Agent Pad Filter")
        cls.get = cls.verb("get", "--preset", "SYNTHS/AGENT/Agent Pad.XML")
        cls.set = cls.verb("set", "--preset", "SYNTHS/AGENT/Agent Pad.XML", "--name", "Agent Pad 2",
                          "defaultParams.lpfFrequency=20", "osc1.type=Square", "defaultParams.lpfResonance=raw:0",
                          f"{VIBRATO}=1.25", "--cable", "lfo1:defaultParams.pan=12.5")
        cls.get_after = cls.verb("get", "--preset", "SYNTHS/AGENT/Agent Pad 2.XML", "defaultParams.lpfFrequency",
                                "osc1.type", "defaultParams.lpfResonance", VIBRATO)
        # get -> set with get's own text for every Setting and cable changes nothing (the stored values stay).
        everything = [f"{x['name']}={x['display']}" for x in cls.get.json["settings"]] if cls.get.json else []
        for c in (cls.get.json or {}).get("cables", []):
            everything += ["--cable", f"{c['source']}:{c['destination']}" + (f":{c['depth_of']}" if "depth_of" in c else "")
                           + f"={c['display']}"]
        cls.round_trip = cls.verb("set", "--preset", "SYNTHS/AGENT/Agent Pad.XML", "--name", "Agent Pad Same",
                                  *everything)
        cls.set_twice = cls.verb("set", "--preset", "SYNTHS/AGENT/Agent Pad.XML", "--name", "Twice",
                                 "defaultParams.pan=+3", "defaultParams.pan=-3")
        cls.roll_frozen = cls.verb("roll", "--template", "pad", "--roll", "1", "--name", "Frozen",
                                   "--test-freeze-at", "0.5")
        cls.set_again = cls.verb("set", "--preset", "SYNTHS/AGENT/Agent Pad.XML", "--name", "Agent Pad 2",
                                "defaultParams.lpfFrequency=30")
        cls.set_again_case = cls.verb("set", "--preset", "SYNTHS/AGENT/Agent Pad.XML", "--name", "agent pad 2",
                                     "defaultParams.lpfFrequency=30")
        cls.set_refused = cls.verb("set", "--preset", "SYNTHS/AGENT/Agent Pad.XML", "--name", "Refused",
                                  "defaultParams.lpfFrequency=20", "no.such.setting=3")
        cls.save_as = cls.verb("save-as", "--preset", SOURCE, "--name", "Sine Copy")
        cls.get_source = cls.verb("get", "--preset", SOURCE)
        cls.get_copy = cls.verb("get", "--preset", "SYNTHS/AGENT/Sine Copy.XML")
        cls.render = cls.verb("render", "--preset", "SYNTHS/AGENT/Agent Pad 2.XML", "--metrics",
                             "--out", str(cls.out / "pad.wav"))
        cls.render_inside = cls.verb("render", "--preset", SOURCE, "--metrics", "--out", str(cls.card / "x.wav"))
        cls.roll_inside = cls.verb("roll", "--template", "pad", "--roll", "1", "--out", str(cls.card / "SYNTHS/x.XML"))
        cls.kit_roll = cls.verb("roll", "--template", "kit", "--roll", "1", "--name", "Agent Kit")
        cls.kit_set = cls.verb("set", "--preset", "KITS/AGENT/Agent Kit.XML", "--name", "Agent Kit 2",
                              "soundSources.0.defaultParams.pan=-10", "defaultParams.volume=30",
                              "--cable", "lfo1:soundSources.0.defaultParams.pan=-20:unipolar")
        cls.kit_get = cls.verb("get", "--preset", "KITS/AGENT/Agent Kit 2.XML")
        cls.kit_save_as = cls.verb("save-as", "--preset", "KITS/AGENT/Agent Kit 2.XML", "--name", "Agent Kit 3")
        cls.kit_render = cls.verb("render", "--preset", "KITS/AGENT/Agent Kit 3.XML", "--metrics")
        cls.area_from_kit = cls.verb("roll", "--template", "pad", "--roll", "1", "--area", "filter",
                                     "--from", "KITS/AGENT/Agent Kit.XML", "--name", "Pad From Kit")
        cls.after = snapshot(cls.card)

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    @classmethod
    def verb(cls, verb, *args):
        argv = [str(engine()), verb, "--card", str(cls.card), "--card-cache", str(cls.cache), "--audio", "null",
                "--json", *args]
        proc = subprocess.run(argv, capture_output=True, text=True, timeout=TIMEOUT_S,
                              env=dict(os.environ, DELUGE_ENGINE_NO_DELUGE_MIDI="1"))
        return Run(argv[1:], proc)

    def ok(self, run):
        self.assertEqual(run.code, 0, run.why())
        self.assertIsNotNone(run.json, run.why())
        self.assertTrue(run.json["ok"], run.why())
        return run.json

    def failed(self, run, code, text):
        self.assertEqual(run.code, code, run.why())
        self.assertIsNotNone(run.json, run.why())
        self.assertFalse(run.json["ok"], run.why())
        self.assertIn(text, run.json["error"], run.why())

    def card_file(self, path):
        return self.card / path

    # templates

    def test_templates_lists_every_template_with_its_kind_areas_and_ranges(self):
        out = self.ok(self.templates)
        ids = [t["id"] for t in out["templates"]]
        self.assertEqual(ids, list(templates.ORDER))
        by_id = {t["id"]: t for t in out["templates"]}
        self.assertEqual(by_id["kit"]["kind"], "kit")
        self.assertEqual(by_id["kit"]["areas"], [])
        self.assertEqual(by_id["pad"]["kind"], "synth")
        self.assertEqual(by_id["pad"]["areas"], ["oscillators", "filter", "envelopes", "modulation", "fx"])
        cutoff = next(r for r in by_id["pad"]["ranges"] if r["name"] == "defaultParams.lpfFrequency")
        self.assertEqual((cutoff["area"], cutoff["from"], cutoff["to"]), ("filter", "24", "34"))
        osc = next(r for r in by_id["pad"]["ranges"] if r["name"] == "osc1.type")
        self.assertEqual(sorted(osc["choices"]), ["analogSaw", "saw", "triangle"])
        self.assertEqual(by_id["pad"]["cables"]["count"], [0, 3])
        self.assertEqual([s["word"] for s in by_id["wavetable"]["samples"]], ["WAVETABLE"])

    # roll

    def test_roll_writes_a_new_file_under_synths_agent(self):
        out = self.ok(self.roll)
        self.assertEqual(out["path"], "SYNTHS/AGENT/Agent Pad.XML")
        self.assertEqual((out["template"], out["roll_number"]), ("pad", 1))
        data = self.card_file("SYNTHS/AGENT/Agent Pad.XML").read_bytes()
        self.assertIn(b"<sound", data)
        self.assertNotIn(b"._engine-", b"".join(p.name.encode() for p in self.card.rglob("*")))

    def test_an_area_roll_from_a_card_file(self):
        out = self.ok(self.area_roll)
        self.assertEqual(out["area"], "filter")
        self.assertEqual(out["path"], "SYNTHS/AGENT/Agent Pad Filter.XML")
        self.assertTrue(self.card_file(out["path"]).is_file())
        base = templates.parse_base(self.card_file("SYNTHS/AGENT/Agent Pad.XML").read_text())
        rolled = templates.parse_base(self.card_file(out["path"]).read_text())
        self.assertEqual(base.find("osc1").get("type"), rolled.find("osc1").get("type"))  # not the filter's

    # get

    def test_get_gives_every_setting_and_cable_raw_and_display(self):
        out = self.ok(self.get)
        self.assertEqual(out["kind"], "synth")
        names = [s["name"] for s in out["settings"]]
        self.assertIn("defaultParams.lpfFrequency", names)
        self.assertGreater(len(names), 100)
        checked = 0
        for s in out["settings"]:
            meta = SETTINGS.get(s["name"])
            self.assertIn("raw", s)
            self.assertIn("display", s)
            if meta and meta["display"] in NUMBER_KINDS and not meta.get("not_in_preset") and isinstance(s["raw"], int):
                if meta["display"] == "cable":
                    self.assertEqual(s["display"], cable_shown(s["raw"]), s)
                else:
                    shown = templates.shown_number(meta, s["raw"])
                    self.assertEqual(s["display"].lstrip("+"), str(shown), s)
                checked += 1
        self.assertGreater(checked, 50)
        osc = next(s for s in out["settings"] if s["name"] == "osc1.type")
        self.assertIn({"value": "square", "label": "Square"}, osc["choices"])
        for c in out["cables"]:
            self.assertRegex(c["display"], r"^[+-]?\d+\.\d\d$")

    # set

    def test_set_saves_a_param_a_choice_and_a_cable_and_get_sees_the_new_file(self):
        out = self.ok(self.set)
        self.assertEqual(out["path"], "SYNTHS/AGENT/Agent Pad 2.XML")
        got = {s["name"]: s for s in self.ok(self.get_after)["settings"]}
        self.assertEqual(sorted(got), ["defaultParams.lpfFrequency", "defaultParams.lpfResonance", VIBRATO, "osc1.type"])
        self.assertEqual(got[VIBRATO]["display"], "+1.25")
        self.assertEqual(got[VIBRATO]["raw"], (templates.CABLE_MAGIC * 125) >> 32)
        self.assertEqual(got["defaultParams.lpfFrequency"]["display"], "20")
        self.assertEqual(got["defaultParams.lpfFrequency"]["raw"],
                         templates.stored_number(SETTINGS["defaultParams.lpfFrequency"], 20))
        self.assertEqual(got["osc1.type"]["raw"], "square")
        self.assertEqual(got["defaultParams.lpfResonance"]["raw"], 0)
        cable = [c for c in self.get_after.json["cables"]
                 if (c["source"], c["destination"]) == ("lfo1", "defaultParams.pan")]
        self.assertEqual(len(cable), 1, self.get_after.json["cables"])
        self.assertEqual(cable[0]["display"], "+12.50")
        self.assertEqual(cable[0]["raw"], (templates.CABLE_MAGIC * 1250) >> 32)  # the menu's 12.50
        # The source file is untouched.
        self.assertEqual(self.ok(self.get)["path"], "SYNTHS/AGENT/Agent Pad.XML")

    def test_a_second_set_to_an_existing_name_fails_also_in_another_case(self):
        self.failed(self.set_again, 1, "exists")
        self.failed(self.set_again_case, 1, "exists")
        got = {s["name"]: s for s in self.get_after.json["settings"]}
        self.assertEqual(got["defaultParams.lpfFrequency"]["display"], "20")  # still the first set's
        self.assertEqual([p.name for p in (self.card / "SYNTHS/AGENT").iterdir() if p.name.lower() == "agent pad 2.xml"],
                         ["Agent Pad 2.XML"])

    def test_get_then_set_with_gets_own_text_is_byte_identical(self):
        self.ok(self.round_trip)
        self.assertGreater(len(self.round_trip.args), 200)
        self.assertEqual(self.card_file("SYNTHS/AGENT/Agent Pad Same.XML").read_bytes(),
                         self.card_file("SYNTHS/AGENT/Agent Pad.XML").read_bytes())
        self.assertEqual(self.round_trip.json["changes"], [])

    def test_a_setting_named_twice_is_refused(self):
        self.failed(self.set_twice, 2, "named twice")
        self.assertFalse(self.card_file("SYNTHS/AGENT/Twice.XML").exists())

    def test_a_freeze_exits_70_with_json_and_writes_nothing(self):
        self.failed(self.roll_frozen, 70, "freeze")
        self.assertNotIn("path", self.roll_frozen.json)
        self.assertFalse(self.card_file("SYNTHS/AGENT/Frozen.XML").exists())

    def test_a_failed_roll_has_no_path(self):
        self.assertNotEqual(self.area_from_kit.code, 0, self.area_from_kit.why())
        self.assertFalse(self.area_from_kit.json["ok"], self.area_from_kit.why())
        self.assertNotIn("path", self.area_from_kit.json)
        self.assertFalse(self.card_file("SYNTHS/AGENT/Pad From Kit.XML").exists())

    def test_a_refused_edit_writes_nothing(self):
        self.failed(self.set_refused, 1, "no.such.setting")
        self.assertFalse(self.card_file("SYNTHS/AGENT/Refused.XML").exists())

    # save-as

    def test_save_as_writes_a_copy_with_the_same_values(self):
        out = self.ok(self.save_as)
        self.assertEqual(out["path"], "SYNTHS/AGENT/Sine Copy.XML")
        source, copy = self.ok(self.get_source), self.ok(self.get_copy)
        self.assertEqual(source["settings"], copy["settings"])
        self.assertEqual(source["cables"], copy["cables"])

    # render

    def test_render_metrics_per_note_with_third_octaves_and_envelope(self):
        out = self.ok(self.render)
        self.assertEqual(len(out["notes"]), 3)  # C2, C4, the C3-E3-G3 chord
        self.assertEqual([n["pitches"] for n in out["notes"]], [[48], [72], [60, 64, 67]])
        for key in ("peak_dbfs", "rms_dbfs", "min_note_rms_dbfs", "tail_rms_dbfs"):
            self.assertIn(key, out["metrics"])
        wav = self.out / "pad.wav"
        self.assertTrue(wav.is_file())
        left, right = parity_metrics.samples_of(wav)
        sig = parity_metrics.Signal(left, right)
        for note in out["notes"]:
            self.assertEqual([b["hz"] for b in note["bands"]], [round(b, 1) for b in parity_metrics.BANDS])
            self.assertEqual(len(note["envelope_dbfs"]), (note["end_frame"] - note["on_frame"]) // 441)
            self.assertLess(note["level_dbfs"], 0)
            self.assertGreater(note["attack_s"], 0)
            power, frame, _ = parity_metrics.spectrum(sig, note["on_frame"], note["off_frame"])
            for mine, theirs in zip(note["bands"], parity_metrics.band_levels(power, frame)):
                if theirs is None:
                    self.assertIsNone(mine["db"])
                elif theirs > -100:
                    self.assertAlmostEqual(mine["db"], theirs, delta=0.05, msg=(note["pitches"], mine))

    def test_out_inside_the_card_is_refused(self):
        self.failed(self.render_inside, 2, "outside the card folder")
        self.failed(self.roll_inside, 2, "outside the card folder")
        self.assertFalse((self.card / "x.wav").exists())
        self.assertFalse((self.card / "SYNTHS/x.XML").exists())

    # Kits

    def test_a_kit_through_roll_set_and_save_as_into_kits_agent(self):
        self.assertEqual(self.ok(self.kit_roll)["path"], "KITS/AGENT/Agent Kit.XML")
        self.assertEqual(self.ok(self.kit_set)["path"], "KITS/AGENT/Agent Kit 2.XML")
        self.assertEqual(self.ok(self.kit_save_as)["path"], "KITS/AGENT/Agent Kit 3.XML")
        for name in ("Agent Kit", "Agent Kit 2", "Agent Kit 3"):
            self.assertIn(b"<kit", self.card_file(f"KITS/AGENT/{name}.XML").read_bytes())
        got = self.ok(self.kit_get)
        self.assertEqual(got["kind"], "kit")
        self.assertGreater(len(got["drums"]), 0)
        values = {s["name"]: s for s in got["settings"]}
        self.assertEqual(values["soundSources.0.defaultParams.pan"]["display"], "-10")
        self.assertEqual(values["defaultParams.volume"]["display"], "30")
        cable = [c for c in got["cables"] if (c["source"], c["destination"]) == ("lfo1", "soundSources.0.defaultParams.pan")]
        self.assertEqual([(c["display"], c["polarity"]) for c in cable], [("-20.00", "unipolar")])
        render = self.ok(self.kit_render)
        self.assertEqual(len(render["notes"]), len(got["drums"]))

    # §14.2

    def test_nothing_outside_the_agent_folders_changes(self):
        self.assertEqual(self.after, self.before)
        written = sorted(p.relative_to(self.card).as_posix() for p in self.card.rglob("*.XML")
                         if p.parent.name == "AGENT")
        self.assertEqual(written, ["KITS/AGENT/Agent Kit 2.XML", "KITS/AGENT/Agent Kit 3.XML", "KITS/AGENT/Agent Kit.XML",
                                   "SYNTHS/AGENT/Agent Pad 2.XML", "SYNTHS/AGENT/Agent Pad Filter.XML", "SYNTHS/AGENT/Agent Pad Same.XML",
                                   "SYNTHS/AGENT/Agent Pad.XML", "SYNTHS/AGENT/Sine Copy.XML"])


class Usage(unittest.TestCase):
    """Refusals that come before the Engine boots: bad names, missing options, a forbidden audio device."""

    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory(prefix="deluge-e59-usage-")
        cls.card = Path(cls.tmp.name) / "card"
        (cls.card / "SYNTHS").mkdir(parents=True)

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def run_verb(self, *args):
        proc = subprocess.run([str(engine()), *args], capture_output=True, text=True, timeout=60,
                              env=dict(os.environ, DELUGE_ENGINE_NO_DELUGE_MIDI="1"))
        return Run(list(args), proc)

    def test_refusals(self):
        card = str(self.card)
        cases = [
            (("set", "--card", card, "--preset", "SYNTHS/A.XML", "--name", "   ", "--json"), "--name"),
            (("set", "--card", card, "--preset", "SYNTHS/A.XML", "--name", "foo.", "--json"), "--name"),
            (("roll", "--card", card, "--template", "pad", "--roll", "abc", "--name", "N", "--json"), "--roll"),
            (("roll", "--card", card, "--template", "pad", "--bogus", "--name", "N", "--json"), "--bogus"),
            (("roll", "--card", card, "--template", "pad", "--audio", "coreaudio", "--name", "N", "--json"),
             "--audio null"),
            (("roll", "--card", card, "--template", "pad", "--name", "N", "--audio", "null", "--json", "--roll"),
             "requires a value"),
            (("set", "--card", card, "--preset", "SYNTHS/A.XML", "--name", "a/b", "--json"), "--name"),
            (("set", "--card", card, "--preset", "SYNTHS/A.XML", "--name", "a:b", "--json"), "--name"),
            (("set", "--card", card, "--preset", "SYNTHS/A.XML", "--json"), "--name"),
            (("set", "--card", card, "--preset", "SYNTHS/A.XML", "--name", "N", "novalue", "--json"), "NAME=VALUE"),
            (("set", "--card", card, "--preset", "SYNTHS/A.XML", "--name", "N", "--cable", "lfo1=3", "--json"),
             "SOURCE:DEST"),
            (("save-as", "--card", card, "--name", "N", "--json"), "--preset"),
            (("get", "--card", card, "--preset", "SYNTHS/A.XML", "--audio", "default", "--json"), "--audio null"),
            (("render", "--card", card, "--preset", "SYNTHS/A.XML", "--metrics", "--notes", "60", "--json"),
             "--notes"),
            (("roll", "--card", card, "--template", "pad", "--name", "N", "--out", "/tmp/x.XML", "--json"),
             "one form"),
            (("roll", "--card", card, "--template", "pad", "--area", "filter", "--name", "N", "--json"), "--from"),
        ]
        for args, text in cases:
            if "--audio" not in args:
                args = (*args, "--audio", "null")
            with self.subTest(args=args):
                r = self.run_verb(*args)
                self.assertEqual(r.code, 2, r.why())
                self.assertIsNotNone(r.json, r.why())
                self.assertFalse(r.json["ok"])
                self.assertIn(text, r.json["error"], r.why())
        self.assertEqual([p.name for p in self.card.rglob("*")], ["SYNTHS"])


if __name__ == "__main__":
    unittest.main()
