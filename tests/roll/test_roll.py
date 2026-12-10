"""Starting sounds (E49, spec-v2 §8): `deluge-engine roll`, the worker form, on CC0 content.

- the pure parts (tests/roll/test_roll_unit.cpp): SplitMix64, the table, drawing, the script, the metrics, the rules;
- each template at Roll numbers 1 to 5 passes the playability rules, and keeps what it fixes (spec-v2 §17);
- the same Roll number gives the same bytes twice;
- rolls at Roll numbers 1 to 3 re-save byte-identically (spec-v2 §12, tools/parity/saved.py's gate);
- `--out` inside `--card` is refused; `--json` prints the template, the Roll number, the draws, values and metrics.

    DELUGE_ENGINE_BUILD=build/release python3 -m unittest tests/roll/test_roll.py

Every Engine run has a timeout and plays to no speaker (a roll renders offline into memory). The card is a temporary
folder of pack/'s CC0 files (tools/cc0_card.py), with its own card cache.
"""

import json
import os
import subprocess
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
FIRMWARE = Path(os.environ.get("DELUGE_FIRMWARE_DIR", ROOT / "firmware"))
sys.path.insert(0, str(ROOT / "tools"))

import cc0_card  # noqa: E402
import templates  # noqa: E402
from tools.parity import saved  # noqa: E402

ROLL_TIMEOUT_S = 300  # one roll: at most 20 draws of about 12 s of audio, offline (ASan is slower)
TEMPLATES = ["pad", "bell"]


def build_dir():
    return Path(os.environ.get("DELUGE_ENGINE_BUILD", ROOT / "build/release"))


def engine():
    return build_dir() / "deluge-engine"


def env():
    return dict(os.environ, DELUGE_ENGINE_NO_DELUGE_MIDI="1")


def attributes(xml_text):
    """Every attribute of the preset, by its dotted path below <sound> (spec-v2 §5.3's names)."""
    sound = templates.parse_base(xml_text)
    out = {}

    def walk(el, prefix):
        for k, v in el.attrib.items():
            out[prefix + k] = v
        for child in el:
            if child.text and child.text.strip() and not list(child):
                out[prefix + child.tag] = child.text.strip()
            walk(child, prefix + child.tag + ".")
    walk(sound, "")
    return out


def file_value(v):
    """A preset value as a number when it is one (hex as the file's signed 32-bit form), else its text."""
    if isinstance(v, int):
        return v
    if v.startswith("0x"):
        n = int(v, 16)
        return n - 2**32 if n >= 2**31 else n
    try:
        return int(v)
    except ValueError:
        return v


class PureParts(unittest.TestCase):
    def test_unit(self):
        r = subprocess.run([str(build_dir() / "test_roll_unit")], capture_output=True, text=True, timeout=60)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("roll unit tests: 0 failure(s)", r.stderr)


class Rolls(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory(prefix="deluge-e49-")
        cls.dir = Path(cls.tmp.name)
        cls.card = cls.dir / "card"
        cc0_card.make_card(FIRMWARE / "pack", cls.card)
        cls.cache = cls.dir / "cache"
        cls.out = cls.dir / "out"
        cls.out.mkdir()
        cls.results = {}

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def roll(self, template, number, out=None, extra=(), check=True):
        out = out or self.out / f"{template}-{number}.xml"
        r = subprocess.run([str(engine()), "roll", "--card", str(self.card), "--card-cache", str(self.cache),
                            "--template", template, "--roll", str(number), "--out", str(out), "--json", *extra],
                           capture_output=True, text=True, timeout=ROLL_TIMEOUT_S, env=env())
        if check:
            self.assertEqual(r.returncode, 0, f"{template} {number}: {r.stderr[-3000:]}")
        return r, out

    def rolled(self, template, number):
        """The roll's JSON and XML bytes, rolled once per test class."""
        key = (template, number)
        if key not in self.results:
            r, out = self.roll(template, number)
            self.results[key] = (json.loads(r.stdout), out.read_bytes())
        return self.results[key]

    def test_roll_numbers_1_to_5_pass_and_keep_what_is_fixed(self):
        for template in TEMPLATES:
            table = json.loads((ROOT / f"templates/{template}.ranges.json").read_text())
            base = attributes((ROOT / f"templates/{template}.xml").read_text())
            for n in range(1, 6):
                with self.subTest(template=template, roll=n):
                    result, xml = self.rolled(template, n)
                    self.assertTrue(result["ok"])
                    self.assertEqual((result["template"], result["roll_number"]), (template, n))
                    self.assertTrue(1 <= result["draws"] <= 20)
                    m = result["metrics"]
                    self.assertLessEqual(m["peak_dbfs"], -1.0)
                    self.assertLessEqual(abs(m["rms_dbfs"] - table["targets"]["rms_db"]), 3.0)
                    self.assertGreater(m["min_note_rms_dbfs"], -40.0)
                    self.assertLess(m["tail_rms_dbfs"], -60.0)
                    rolled = attributes(xml.decode())
                    for name in table["fixed"]:
                        if name in base:
                            self.assertEqual(rolled.get(name), base[name], f"{name} is fixed")
                    self.assertEqual(rolled.get("arpeggiator.arpMode"), "off")
                    # Every drawn value is in the file (a Setting the sound hides keeps the base's value), as the
                    # writer writes it: params in hex (the file's 32-bit form), the rest as text or decimal.
                    base_values = attributes((ROOT / f"templates/{template}.xml").read_text())
                    for s in result["settings"]:
                        self.assertIn(s["name"], rolled, s["name"])
                        want = s["value"] if s["applied"] else base_values[s["name"]]
                        self.assertEqual(file_value(rolled[s["name"]]), file_value(want), s)

    def test_the_same_roll_number_gives_the_same_bytes(self):
        for template in TEMPLATES:
            with self.subTest(template=template):
                _, first = self.rolled(template, 1)
                r, out = self.roll(template, 1, out=self.out / f"{template}-1-again.xml")
                self.assertEqual(out.read_bytes(), first)

    def test_rolls_re_save_byte_identically(self):
        """spec-v2 §12's gate on Roll numbers 1 to 3 of each template (the arp's random notePattern masked, as E46)."""
        card = self.dir / "resave-card"
        cc0_card.make_card(FIRMWARE / "pack", card)
        paths = []
        for template in TEMPLATES:
            for n in range(1, 4):
                _, xml = self.rolled(template, n)
                path = f"SYNTHS/ROLLED/{template.upper()} {n}.XML"
                (card / path).parent.mkdir(parents=True, exist_ok=True)
                (card / path).write_bytes(xml)
                paths.append(path)
        results = saved.resave(engine(), card, paths, card_cache=self.dir / "resave-cache", log=lambda *_: None)
        self.assertEqual([(r.preset, r.ok) for r in results], [(p, True) for p in paths],
                         [(r.preset, r.status, r.detail) for r in results])

    def test_json(self):
        result, _ = self.rolled("pad", 2)
        self.assertEqual(set(result) >= {"template", "roll_number", "ok", "draws", "metrics", "settings", "cables"},
                         True, result.keys())
        self.assertEqual(set(result["metrics"]), {"peak_dbfs", "rms_dbfs", "min_note_rms_dbfs", "tail_rms_dbfs"})
        table = json.loads((ROOT / "templates/pad.ranges.json").read_text())
        self.assertEqual([s["name"] for s in result["settings"]], list(table["ranges"]))
        for c in result["cables"]:
            self.assertIn({"source": c["source"], "destination": c["destination"]},
                          [{"source": f["source"], "destination": f["destination"]} for f in table["cables"]["from"]])

    def test_without_a_roll_number_it_takes_one_and_reports_it(self):
        out = self.out / "random.xml"
        r = subprocess.run([str(engine()), "roll", "--card", str(self.card), "--card-cache", str(self.cache),
                            "--template", "bell", "--out", str(out), "--json"],
                           capture_output=True, text=True, timeout=ROLL_TIMEOUT_S, env=env())
        self.assertEqual(r.returncode, 0, r.stderr[-3000:])
        result = json.loads(r.stdout)
        self.assertTrue(0 <= result["roll_number"] < 2**32)
        self.assertIn(f"Roll number {result['roll_number']}", r.stderr)

    def test_twenty_failed_draws_fail_with_the_rule_that_failed_most(self):
        """The redraws run to the end: --test-fail-rule makes every draw fail one rule."""
        r, out = self.roll("bell", 4, out=self.out / "never.xml", extra=("--test-fail-rule", "silence", "--audio", "null"),
                           check=False)
        self.assertEqual(r.returncode, 1, r.stderr[-3000:])
        result = json.loads(r.stdout)
        self.assertFalse(result["ok"])
        self.assertEqual(result["draws"], 20)
        self.assertEqual(result["most_failed"], "silence")
        self.assertEqual(result["failures"]["silence"], 20)
        self.assertIn("'silence' failed 20 times", result["error"])
        self.assertEqual(r.stderr.count("roll: draw "), 40)  # each draw's metrics line and values line
        self.assertFalse(out.exists())

    def test_out_inside_the_card_is_refused(self):
        inside = [self.card / "SYNTHS/ROLL.XML", self.card / "ROLL.XML", self.card,
                  Path(str(self.card).upper()) / "SYNTHS/ROLL.XML", self.card / "SYNTHS/../KITS/x.xml"]
        link = self.dir / "link-to-card"
        link.symlink_to(self.card)
        inside.append(link / "SYNTHS/ROLL.XML")
        for out in inside:
            with self.subTest(out=str(out)):
                r = subprocess.run([str(engine()), "roll", "--card", str(self.card), "--template", "pad", "--roll", "1",
                                    "--out", str(out)], capture_output=True, text=True, timeout=60, env=env())
                self.assertEqual(r.returncode, 2, r.stderr)
                self.assertIn("outside the card folder", r.stderr)
        self.assertFalse((self.card / "SYNTHS/ROLL.XML").exists())

    def test_usage_errors(self):
        for args, text in ((["--template", "harp"], "unknown --template"),
                           (["--template", "pad", "--roll", "-1"], "--roll"),
                           (["--template", "pad", "--roll", "4294967296"], "--roll"),
                           (["--template", "pad"], "--out"),
                           (["--template", "pad", "--area", "filter"], "unknown option"),
                           (["--template", "pad", "--out", "/tmp/x.xml", "--audio", "default"], "only --audio null"),
                           (["--template", "pad", "--out", "/tmp/x.xml", "--test-fail-rule", "pitch"],
                            "--test-fail-rule")):
            with self.subTest(args=args):
                r = subprocess.run([str(engine()), "roll", "--card", str(self.card), *args],
                                   capture_output=True, text=True, timeout=60, env=env())
                self.assertEqual(r.returncode, 2, r.stderr)
                self.assertIn(text, r.stderr)


if __name__ == "__main__":
    unittest.main()
