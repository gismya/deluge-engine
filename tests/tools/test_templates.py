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
        self.assertIn("9 ok", r.stdout)

    def test_the_nine_in_the_spec_order(self):
        """spec-v2 §8.1's table, in its order (Templates keeps it)."""
        ids = [t["id"] for t in templates.check_all()]
        self.assertEqual(ids, ["bass", "lead", "pad", "pluck", "keys", "bell", "texture", "fx", "blank"])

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
        """spec-v2 §8.1: sine, triangle, square, saw and their analog versions; nothing else in a base or a range."""
        waves = {"sine", "triangle", "square", "analogSquare", "saw", "analogSaw"}
        for path in templates.template_paths():
            t = json.loads(path.read_text())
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
            for name in templates.REQUIRED_FIXED:
                self.assertIn(name, t["fixed"], path.name)
                self.assertNotIn(name, t["ranges"], path.name)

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
