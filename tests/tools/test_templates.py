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
        self.assertIn("pad", r.stdout)
        self.assertIn("bell", r.stdout)

    def test_pad_and_bell_in_the_spec_order(self):
        ids = [t["id"] for t in templates.check_all()]
        self.assertEqual(ids[:2], ["pad", "bell"])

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
