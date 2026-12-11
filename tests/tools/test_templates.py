"""The Starting-sound templates' check (E49, spec-v2 §8.2): tools/templates.py loads every table against the catalogue.

    python3 -m unittest tests/tools/test_templates.py
"""

import json
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
TOOL = ROOT / "tools/templates.py"
TIMEOUT_S = 60

sys.path.insert(0, str(ROOT / "tools"))
import templates  # noqa: E402


def run_tool(*args):
    return subprocess.run([sys.executable, str(TOOL), *map(str, args)], capture_output=True, text=True,
                          timeout=TIMEOUT_S)


class TheRepoTemplates(unittest.TestCase):
    def test_check_passes_and_the_table_is_current(self):
        r = run_tool("--check")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("12 ok", r.stdout)

    def test_the_spec_order(self):
        """spec-v2 §8.1's table, in its order (Templates keeps it), then §13.7's (E56)."""
        ids = [t["id"] for t in templates.check_all()]
        self.assertEqual(ids, ["bass", "lead", "pad", "pluck", "keys", "bell", "texture", "fx", "blank", "wavetable",
                               "dx7", "kit"])

    def test_blank_has_no_base_file(self):
        """spec-v2 §8.2: Blank's base is the firmware's setupAsBlankSynth, so the table holds no XML for it."""
        self.assertNotIn("base", json.loads((ROOT / "templates/blank.ranges.json").read_text()))
        self.assertFalse((ROOT / "templates/blank.xml").exists())
        blank = next(t for t in templates.check_all() if t["id"] == "blank")
        self.assertEqual(blank["xml"], "")
        self.assertIn('k_blank_xml = R"deluge_xml()deluge_xml";', templates.generate(templates.check_all()))

    def test_every_template_keeps_its_character(self):
        """spec-v2 §8.2: Pluck keeps a zero sustain (fixed, and 0 in its base); Pad keeps a slow attack."""
        pluck = json.loads((ROOT / "templates/pluck.ranges.json").read_text())
        self.assertIn("defaultParams.envelope1.sustain", pluck["fixed"])
        sound = templates.parse_base((ROOT / "templates/pluck.xml").read_text())
        self.assertEqual(templates.base_value(sound, "defaultParams.envelope1.sustain"), -2**31)

    def test_only_built_in_waves(self):
        """spec-v2 §8.1: sine, triangle, square, saw and their analog versions; nothing else in a base or a range.
        §13.7's templates (E56) are the wavetable, DX7 and Kit ones."""
        waves = {"sine", "triangle", "square", "analogSquare", "saw", "analogSaw"}
        for path in templates.template_paths():
            t = json.loads(path.read_text())
            if t["id"] in ("wavetable", "dx7", "kit"):
                continue
            for name in ("osc1.type", "osc2.type"):
                if name in t["ranges"]:
                    self.assertLessEqual(set(t["ranges"][name]["choices"]), waves, f"{path.name} {name}")
            if "base" in t:
                sound = templates.parse_base((path.parent / t["base"]).read_text())
                for name in ("osc1.type", "osc2.type"):
                    self.assertIn(templates.base_value(sound, name), waves, f"{t['base']} {name}")

    def test_every_template_fixes_what_the_spec_fixes(self):
        for path in templates.template_paths():
            t = json.loads(path.read_text())
            if t.get("kind") == "kit":
                continue  # test_the_kit_template
            for name in templates.REQUIRED_FIXED:
                self.assertIn(name, t["fixed"], path.name)
                self.assertNotIn(name, t["ranges"], path.name)

    def test_the_kit_template(self):
        """spec-v2 §13.7: one sound drum per drum word, each picking its sample by that word; the Kit's volume and each
        drum's volume, synth mode and polyphony fixed; no cables, no areas."""
        t = json.loads((ROOT / "templates/kit.ranges.json").read_text())
        kit = templates.parse_base((ROOT / "templates/kit.xml").read_text())
        drums = templates.kit_drums(kit)
        self.assertEqual((kit.tag, t["kind"]), ("kit", "kit"))
        self.assertEqual(len(drums), len(templates.DRUM_WORDS))
        self.assertEqual(t["samples"], {f"soundSources.{i}.osc1.fileName": w for i, w in enumerate(templates.DRUM_WORDS)})
        for i, word in enumerate(templates.DRUM_WORDS):
            self.assertEqual(templates.base_value(kit, f"soundSources.{i}.name"), word)
            self.assertEqual(templates.base_value(kit, f"soundSources.{i}.osc1.type"), "sample")
            for name in templates.KIT_DRUM_FIXED:
                self.assertIn(f"soundSources.{i}.{name}", t["fixed"])
        self.assertIn("defaultParams.volume", t["fixed"])
        self.assertNotIn("cables", t)

    def test_the_wavetable_and_dx7_templates(self):
        """spec-v2 §13.7: the Wavetable template picks its file from the card; DX7 randomises algorithm, ratios, output
        levels and envelope rates, with feedback capped, from a hand-written voice with key sync on and the engine mode
        set (E20: random phases with key sync off; auto mode is decided before the patch loads)."""
        wt = json.loads((ROOT / "templates/wavetable.ranges.json").read_text())
        self.assertEqual(wt["samples"], {"osc1.fileName": "WAVETABLE"})
        sound = templates.parse_base((ROOT / "templates/wavetable.xml").read_text())
        self.assertEqual((templates.base_value(sound, "osc1.type"), templates.base_value(sound, "osc1.fileName")),
                         ("wavetable", ""))
        dx7 = json.loads((ROOT / "templates/dx7.ranges.json").read_text())
        voice = templates.parse_base((ROOT / "templates/dx7.xml").read_text())
        self.assertEqual(templates.base_value(voice, "osc1.type"), "dx7")
        self.assertEqual(templates.base_value(voice, "osc1.dx7patch.oscKeySync"), 1)
        self.assertEqual(templates.base_value(voice, "osc1.dx7enginemode"), 1)  # modern, never auto
        self.assertEqual(templates.base_value(voice, "osc1.dx7patch.algorithm"), 4)  # stored from 0: algorithm 5
        self.assertEqual(templates.base_value(voice, "osc1.dx7patch.op1.outputLevel"), 95)
        self.assertEqual(templates.base_value(voice, "osc1.dx7patch.op6.freqCoarse"), 3)
        for name in ("osc1.dx7enginemode", "osc1.dx7patch.oscKeySync", "osc1.dx7randomdetune"):
            self.assertIn(name, dx7["fixed"])
        self.assertIn("osc1.dx7patch.feedback", dx7["targets"]["caps"])
        drawn = {n.rsplit(".", 1)[-1] for n in dx7["ranges"]}
        self.assertLessEqual({"algorithm", "feedback", "freqCoarse", "outputLevel", "rate1", "rate2"}, drawn)

    def test_licence(self):
        text = (ROOT / "templates/LICENSES.md").read_text()
        self.assertIn("CC0", text)
        for path in templates.template_paths():
            self.assertIn(path.name, text)
            if "base" in json.loads(path.read_text()):
                self.assertIn(path.name.replace(".ranges.json", ".xml"), text)


class TheCheckFails(unittest.TestCase):
    """A copy of templates/ with one fault each: the check names it and exits 1."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = Path(self.tmp.name) / "templates"
        shutil.copytree(ROOT / "templates", self.dir)
        self.out = Path(self.tmp.name) / "templates.g.inc"

    def tearDown(self):
        self.tmp.cleanup()

    def edit_pad(self, change):
        path = self.dir / "pad.ranges.json"
        t = json.loads(path.read_text())
        change(t)
        path.write_text(json.dumps(t))

    def check(self, expect):
        r = run_tool("--check", "--templates", self.dir, "--out", self.out)
        self.assertEqual(r.returncode, 1, r.stdout + r.stderr)
        self.assertIn(expect, r.stderr)
        with self.assertRaises(templates.TemplateError):
            templates.check_all(self.dir)

    def edit(self, tid, change):
        path = self.dir / f"{tid}.ranges.json"
        t = json.loads(path.read_text())
        change(t)
        path.write_text(json.dumps(t))

    def test_a_table_without_a_base_still_has_its_ranges_checked(self):
        self.edit("blank", lambda t: t["ranges"].update({"defaultParams.lpfFrequency": {"display": [40, 60]}}))
        self.check("blank.ranges.json: ranges.defaultParams.lpfFrequency: display [40, 60] is outside")

    def test_a_base_that_names_another_file(self):
        self.edit("blank", lambda t: t.update({"base": "pad.xml"}))
        self.check("base must be blank.xml")

    def test_an_unknown_name(self):
        self.edit_pad(lambda t: t["ranges"].update({"defaultParams.noSuchKnob": {"display": [0, 10]}}))
        self.check("unknown Setting 'defaultParams.noSuchKnob'")

    def test_a_range_outside_the_settings_range(self):
        self.edit_pad(lambda t: t["ranges"].update({"defaultParams.lpfFrequency": {"display": [20, 51]}}))
        self.check("outside 'defaultParams.lpfFrequency'")

    def test_a_choice_that_isnt_an_option(self):
        self.edit_pad(lambda t: t["ranges"].update({"osc1.type": {"choices": {"hypersaw": 1}}}))
        self.check("isn't an option of 'osc1.type'")

    def test_a_cable_range_outside_the_menu(self):
        self.edit_pad(lambda t: t["cables"]["from"].append(
            {"source": "lfo2", "destination": "defaultParams.pan", "display": [10, 60]}))
        self.check("outside [-50, 50]")

    def test_a_cable_the_firmware_refuses(self):
        self.edit_pad(lambda t: t["cables"]["from"].append(
            {"source": "x", "destination": "cable.pitch", "display": [1, 2]}))
        self.check("cable.pitch")

    def test_a_fixed_setting_in_the_ranges(self):
        self.edit_pad(lambda t: t["ranges"].update({"mode": {"choices": {"fm": 1}}}))
        self.check("it is fixed")

    def test_a_base_file_that_doesnt_parse(self):
        (self.dir / "pad.xml").write_text('<?xml version="1.0"?>\n<sound mode="subtractive">\n\t<osc1 type="saw">\n')
        self.check("pad.xml: doesn't parse")

    def test_a_base_file_with_a_comment(self):
        text = (self.dir / "pad.xml").read_text()
        (self.dir / "pad.xml").write_text(text.replace("<sound", "<!-- a note -->\n<sound", 1))
        self.check("comment")

    def edit_base(self, old, new):
        path = self.dir / "pad.xml"
        text = path.read_text()
        self.assertIn(old, text)
        path.write_text(text.replace(old, new, 1))

    def test_a_base_value_outside_its_range(self):
        # A drawn Setting the sound hides keeps the base's value: it must be one the range allows (E49 review).
        self.edit_pad(lambda t: t["ranges"].update({"defaultParams.modFXDepth": {"display": [30, 40]}}))
        self.check("pad.xml: defaultParams.modFXDepth: the base's value shows as 20, outside its range [30, 40]")

    def test_a_base_choice_outside_the_choices(self):
        self.edit_base('type="saw"', 'type="square"')  # osc1, whose choices have no square
        self.check("pad.xml: osc1.type: the base's value 'square' isn't one of its choices")

    def test_a_ranged_setting_the_base_doesnt_hold(self):
        self.edit_base('\t\tmodFXDepth="0xE6666654"\n', "")
        self.check("pad.xml: defaultParams.modFXDepth: the base file doesn't hold it")

    def test_a_base_value_above_its_cap(self):
        self.edit_pad(lambda t: t["targets"]["caps"].update({"defaultParams.lpfResonance": 3}))
        self.check("pad.xml: defaultParams.lpfResonance is 5, above its cap 3")

    def test_a_drum_word_the_spec_doesnt_have(self):
        self.edit("kit", lambda t: t["samples"].update({"soundSources.0.osc1.fileName": "COWBELL"}))
        self.check("'COWBELL' isn't one of")

    def test_a_kit_drum_the_base_doesnt_have(self):
        self.edit("kit", lambda t: t["ranges"].update({"soundSources.9.defaultParams.lpfFrequency": {"display": [40, 50]}}))
        self.check("the base has no sound drum 9")

    def test_a_kit_setting_outside_a_drum(self):
        self.edit("kit", lambda t: t["ranges"].update({"defaultParams.lpfFrequency": {"display": [40, 50]}}))
        self.check("a Kit template draws only its drums' Settings")

    def test_a_kit_without_its_drums_fixed(self):
        self.edit("kit", lambda t: t["fixed"].remove("soundSources.3.polyphonic"))
        self.check("fixed must hold ['soundSources.3.polyphonic']")

    def test_a_pick_that_isnt_a_file(self):
        self.edit("wavetable", lambda t: t["samples"].update({"osc1.transpose": "WAVETABLE"}))
        self.check("not a file Setting")

    def test_a_wavetable_pick_on_another_oscillator_type(self):
        self.edit("wavetable", lambda t: t["samples"].update({"osc2.fileName": "WAVETABLE"}))
        self.check("its oscillator in the base must be a wavetable (it is 'sine')")

    def test_a_dx7_value_outside_its_range(self):
        self.edit("dx7", lambda t: t["ranges"].update({"osc1.dx7patch.op1.outputLevel": {"display": [50, 60]}}))
        self.check("dx7.xml: osc1.dx7patch.op1.outputLevel: the base's value shows as 95, outside its range [50, 60]")

    def test_a_stale_table(self):
        r = run_tool("--check", "--templates", self.dir, "--out", self.out)  # no table there yet
        self.assertEqual(r.returncode, 1)
        self.assertIn("stale", r.stderr)
        self.assertEqual(run_tool("--templates", self.dir, "--out", self.out).returncode, 0)
        self.assertEqual(run_tool("--check", "--templates", self.dir, "--out", self.out).returncode, 0)


class DisplayToStored(unittest.TestCase):
    """The table holds stored values: the conversions follow the firmware's menus (values.dart's storedNumber)."""

    def setting(self, name):
        return next(s for s in templates.load_catalogue()["settings"] if s["name"] == name)

    def test_shown_inverts_stored(self):
        for name in ("defaultParams.lpfFrequency", "defaultParams.oscAPulseWidth", "defaultParams.pan",
                     "audioCompressor.attack", "sidechain.attack", "osc1.retrigPhase", "maxVoices"):
            s = self.setting(name)
            lo, hi = templates.display_range(s)
            for v in range(lo, hi + 1):
                if s["display"] == "knob128" and v == 128:
                    continue  # the menu writes its 128 as 127 << 24
                self.assertEqual(templates.shown_number(s, templates.stored_number(s, v)), v, (name, v))

    def test_conversions(self):
        lpf = self.setting("defaultParams.lpfFrequency")
        self.assertEqual(templates.stored_number(lpf, 0), -2**31)
        self.assertEqual(templates.stored_number(lpf, 25), 25 * 85899345 - 2**31)
        self.assertEqual(templates.stored_number(lpf, 50), 2**31 - 1)
        self.assertEqual(templates.stored_number(self.setting("maxVoices"), 0), 127)  # display_map
        self.assertEqual(templates.stored_number(self.setting("osc1.transpose"), -12), -12)
        # PatchCableStrength::writeCurrentValue: 50.00 is (922337203685477 * 5000) >> 32.
        self.assertEqual(templates.cable_stored(50), (922337203685477 * 5000) >> 32)
        self.assertEqual(templates.cable_stored(-10), (922337203685477 * -1000) >> 32)


if __name__ == "__main__":
    unittest.main()
