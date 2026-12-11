"""Starting sounds (E49, E50, spec-v2 §8): `deluge-engine roll`, the worker form, on CC0 content.

- the pure parts (tests/roll/test_roll_unit.cpp): SplitMix64, the table, drawing, the script, the metrics, the rules;
- each template at Roll numbers 1 to 5 passes the playability rules, and keeps what it fixes (spec-v2 §17);
- the same Roll number gives the same bytes twice;
- rolls at Roll numbers 1 to 3 re-save byte-identically (spec-v2 §12, tools/parity/saved.py's gate);
- `--out` inside `--card` is refused; `--json` prints the template, the Roll number, the draws, values and metrics;
- an area roll (`--area A --base FILE`, spec-v2 §8.5) changes only its area's Settings and cables, its rules hold on
  the whole sound, and `area_edit` lists what it changed;
- E56 (spec-v2 §13.7): the Wavetable template picks the card's wavetable (a CC0 one cc0_card.wavetable_wav writes:
  pack/ has none), DX7 rolls its voice's Settings, and the Kit template picks each drum's sample from the folders named
  like its word, leaving out the drums whose word finds nothing; the same gates hold.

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
sys.path.insert(0, str(ROOT))  # run as a script too: `tests` and `tools` import from the repo root
FIRMWARE = Path(os.environ.get("DELUGE_FIRMWARE_DIR", ROOT / "firmware"))
sys.path.insert(0, str(ROOT / "tools"))

import cc0_card  # noqa: E402
import templates  # noqa: E402
from tools.parity import saved  # noqa: E402
from tests.helpers import build_dir  # noqa: E402

ROLL_TIMEOUT_S = 300  # one roll: at most 20 draws of about 12 s of audio, offline (ASan is slower)
TEMPLATES = ["bass", "lead", "pad", "pluck", "keys", "bell", "texture", "fx", "blank", "wavetable", "dx7"]
AREAS = ["oscillators", "filter", "envelopes", "modulation", "fx"]
CATALOGUE = templates.load_catalogue()
ROLL_AREA = {s["name"]: s.get("roll_area") for s in CATALOGUE["settings"]}
DX7_NAMES = [s["name"] for s in CATALOGUE["settings"] if s["name"].startswith("osc1.dx7patch.")]
WAVETABLE = "SAMPLES/WAVETABLES/E56 Table.wav"


def make_card(card):
    """pack/'s CC0 card with a CC0 wavetable (spec-v2 §13.7: pack/ has none)."""
    cc0_card.make_card(FIRMWARE / "pack", card)
    (card / WAVETABLE).parent.mkdir(parents=True, exist_ok=True)
    (card / WAVETABLE).write_bytes(cc0_card.wavetable_wav(cycles=8))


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
    if "osc1.dx7patch" in out:
        # The DX7 voice by its Settings (spec-v2 §13.4), not as one hex attribute.
        del out["osc1.dx7patch"]
        out.update({n: templates.base_value(sound, n) for n in DX7_NAMES if templates.base_value(sound, n) is not None})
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
        make_card(cls.card)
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

    def base(self, template):
        """The template's base attributes: its file, or for Blank (no file: the firmware's new synth) its first roll's,
        so the other rolls are held to the same fixed values."""
        path = ROOT / f"templates/{template}.xml"
        return attributes(path.read_text() if path.exists() else self.rolled(template, 1)[1].decode())

    def test_roll_numbers_1_to_5_pass_and_keep_what_is_fixed(self):
        for template in TEMPLATES:
            table = json.loads((ROOT / f"templates/{template}.ranges.json").read_text())
            base = self.base(template)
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
                    base_values = base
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
        """spec-v2 §12's gate on Roll numbers 1 to 3 of each template: byte-identical, nothing masked."""
        card = self.dir / "resave-card"
        make_card(card)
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

    def test_an_area_roll_changes_only_its_area(self):
        """spec-v2 §8.5, for every template and every area it draws in, on its Roll number 1: only that area's
        Settings (the catalogue's roll_area, or the table's override) and, for modulation, the cables differ from the
        base; area_edit holds only those; the rules hold on the whole sound."""
        for template in TEMPLATES:
            table = json.loads((ROOT / f"templates/{template}.ranges.json").read_text())
            area_of = {n: spec.get("area", ROLL_AREA.get(n)) for n, spec in table["ranges"].items()}
            area_of.update({n: ROLL_AREA.get(n) for n in table.get("samples", {})})  # a picked file (E56)
            _, base_xml = self.rolled(template, 1)
            base_path = self.out / f"{template}-1-base.xml"
            base_path.write_bytes(base_xml)
            base = attributes(base_xml.decode())
            areas = [a for a in AREAS if a in area_of.values() or (a == "modulation" and table.get("cables", {}).get("from"))]
            for area in areas:
                with self.subTest(template=template, area=area):
                    r, out = self.roll(template, 7, out=self.out / f"{template}-area-{area}.xml",
                                       extra=("--area", area, "--base", str(base_path)))
                    result = json.loads(r.stdout)
                    self.assertEqual((result["ok"], result["area"]), (True, area))
                    rolled = attributes(out.read_text())
                    changed = {k for k in set(base) | set(rolled) if base.get(k) != rolled.get(k)}
                    cables = {k for k in changed if ".patchCables." in k}
                    self.assertEqual(changed - cables, {k for k in changed - cables if area_of.get(k) == area},
                                     f"outside {area}: {sorted(k for k in changed - cables if area_of.get(k) != area)}")
                    if area != "modulation":
                        self.assertEqual(cables, set())
                    edit = result["area_edit"]
                    self.assertTrue(all(area_of.get(s["name"]) == area for s in edit["settings"]), edit)
                    self.assertTrue(area == "modulation" or not edit["cables"], edit)
                    for s in edit["settings"]:
                        self.assertEqual(file_value(rolled[s["name"]]), file_value(s["value"]), s)
                    m = result["metrics"]
                    self.assertLessEqual(m["peak_dbfs"], -1.0)
                    self.assertLessEqual(abs(m["rms_dbfs"] - table["targets"]["rms_db"]), 3.0)
                    self.assertGreater(m["min_note_rms_dbfs"], -40.0)
                    self.assertLess(m["tail_rms_dbfs"], -60.0)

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
                           (["--template", "pad", "--out", "/tmp/x.xml", "--area", "filter"], "go together"),
                           (["--template", "pad", "--out", "/tmp/x.xml", "--base", "/tmp/b.xml"], "go together"),
                           (["--template", "pad", "--out", "/tmp/x.xml", "--area", "lfo", "--base", "/tmp/b.xml"],
                            "unknown area 'lfo'"),
                           (["--template", "bell", "--out", "/tmp/x.xml", "--area", "filter", "--base", "/tmp/b.xml"],
                            "draws nothing in the filter area"),
                           (["--template", "pad", "--out", "/tmp/x.xml", "--area", "filter", "--base",
                             "/nonexistent/b.xml"], "cannot read --base"),
                           (["--template", "pad", "--out", "/tmp/x.xml", "--audio", "default"], "only --audio null"),
                           (["--template", "pad", "--out", "/tmp/x.xml", "--test-fail-rule", "pitch"],
                            "--test-fail-rule")):
            with self.subTest(args=args):
                r = subprocess.run([str(engine()), "roll", "--card", str(self.card), *args],
                                   capture_output=True, text=True, timeout=60, env=env())
                self.assertEqual(r.returncode, 2, r.stderr)
                self.assertIn(text, r.stderr)


def run_roll(card, cache, template, number, out, extra=()):
    r = subprocess.run([str(engine()), "roll", "--card", str(card), "--card-cache", str(cache), "--template", template,
                        "--roll", str(number), "--out", str(out), "--json", "--audio", "null", *extra],
                       capture_output=True, text=True, timeout=ROLL_TIMEOUT_S, env=env())
    return r, (json.loads(r.stdout) if r.stdout.strip() else None)


class KitRolls(unittest.TestCase):
    """E56 (spec-v2 §13.7): the Kit template on the CC0 card, whose SAMPLES/DRUMS/Snare, Clap and Ride hold WAVs and
    whose other drum words find no folder."""

    WORDS = ["KICK", "SNARE", "HAT", "CLAP", "TOM", "PERC", "CYMBAL", "RIDE", "CRASH"]
    FOUND = {"SNARE": "SAMPLES/DRUMS/Snare/", "CLAP": "SAMPLES/DRUMS/Clap/", "RIDE": "SAMPLES/DRUMS/Ride/"}

    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory(prefix="deluge-e56-")
        cls.dir = Path(cls.tmp.name)
        cls.card = cls.dir / "card"
        make_card(cls.card)
        cls.out = cls.dir / "out"
        cls.out.mkdir()
        cls.results = {}
        cls.table = json.loads((ROOT / "templates/kit.ranges.json").read_text())
        cls.base = templates.parse_base((ROOT / "templates/kit.xml").read_text())

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def rolled(self, number):
        if number not in self.results:
            out = self.out / f"kit-{number}.xml"
            r, result = run_roll(self.card, self.dir / "cache", "kit", number, out)
            self.assertEqual(r.returncode, 0, r.stderr[-3000:])
            self.results[number] = (result, out.read_bytes())
        return self.results[number]

    def test_roll_numbers_1_to_5_pass_pick_by_folder_and_keep_what_is_fixed(self):
        kept = [w for w in self.WORDS if w in self.FOUND]
        for n in range(1, 6):
            with self.subTest(roll=n):
                result, xml = self.rolled(n)
                self.assertTrue(result["ok"])
                self.assertEqual(result["left_out"], [w for w in self.WORDS if w not in self.FOUND])
                m = result["metrics"]
                self.assertLessEqual(m["peak_dbfs"], -1.0)
                self.assertLessEqual(abs(m["rms_dbfs"] - self.table["targets"]["rms_db"]), 3.0)
                self.assertGreater(m["min_note_rms_dbfs"], -40.0)
                self.assertLess(m["tail_rms_dbfs"], -60.0)
                kit = templates.parse_base(xml.decode())
                self.assertEqual(kit.tag, "kit")
                self.assertEqual(len(templates.kit_drums(kit)), len(kept))
                for j, word in enumerate(kept):
                    path = templates.base_value(kit, f"soundSources.{j}.osc1.fileName")
                    self.assertTrue(path.startswith(self.FOUND[word]) and path.endswith(".wav"), (word, path))
                    self.assertTrue((self.card / path).is_file(), path)
                # What is fixed: the Kit's volume, and each kept drum's (base drum i is rolled drum j).
                self.assertEqual(templates.base_value(kit, "defaultParams.volume"),
                                 templates.base_value(self.base, "defaultParams.volume"))
                for name in self.table["fixed"]:
                    i, _, rest = name.removeprefix("soundSources.").partition(".")
                    if name.startswith("soundSources.") and self.WORDS[int(i)] in self.FOUND:
                        j = kept.index(self.WORDS[int(i)])
                        self.assertEqual(templates.base_value(kit, f"soundSources.{j}.{rest}"),
                                         templates.base_value(self.base, name), name)
                # Every drawn value is in the file, under the Kit's own drum numbers.
                for s in result["settings"]:
                    have = templates.base_value(kit, s["name"])
                    if have is None and s["name"].endswith((".transpose", ".cents")):
                        have = 0  # the writer leaves a sample's transpose and cents out when they are 0
                    if s["applied"]:
                        self.assertEqual(file_value(have), file_value(s["value"]), s)

    def test_the_same_roll_number_gives_the_same_bytes(self):
        _, first = self.rolled(1)
        out = self.out / "kit-1-again.xml"
        r, _ = run_roll(self.card, self.dir / "cache", "kit", 1, out)
        self.assertEqual(r.returncode, 0, r.stderr[-3000:])
        self.assertEqual(out.read_bytes(), first)

    def test_rolls_re_save_byte_identically(self):
        card = self.dir / "resave-card"
        make_card(card)
        paths = []
        for n in range(1, 4):
            _, xml = self.rolled(n)
            path = f"KITS/ROLLED/KIT {n}.XML"
            (card / path).parent.mkdir(parents=True, exist_ok=True)
            (card / path).write_bytes(xml)
            paths.append(path)
        results = saved.resave(engine(), card, paths, card_cache=self.dir / "resave-cache", log=lambda *_: None)
        self.assertEqual([(r.preset, r.ok) for r in results], [(p, True) for p in paths],
                         [(r.preset, r.status, r.detail) for r in results])

    def sample_card(self, name, files):
        """A card folder holding only `files` (card path: CC0 WAV bytes)."""
        card = self.dir / name
        for path, data in files.items():
            (card / path).parent.mkdir(parents=True, exist_ok=True)
            (card / path).write_bytes(data)
        return card

    def test_no_drum_folders_fails(self):
        riser = next((self.card / "SAMPLES/FX").rglob("*.wav")).read_bytes()
        card = self.sample_card("no-drums", {"SAMPLES/FX/Riser/a.wav": riser, "SAMPLES/Kick.wav": riser})
        r, result = run_roll(card, self.dir / "cache-no-drums", "kit", 1, self.out / "never.xml")
        self.assertEqual(r.returncode, 1, r.stderr[-3000:])
        self.assertIn("no drum samples under SAMPLES/", r.stderr)
        self.assertEqual(result["error"], "no drum samples under SAMPLES/")
        self.assertFalse((self.out / "never.xml").exists())

    def test_files_in_a_matching_folders_subfolders_count(self):
        """Real cards nest (SAMPLES/DRUMS/Kick/909/...): a file anywhere under a folder named like the word counts."""
        clap = (self.card / "SAMPLES/DRUMS/Clap/GEN Clap 1.wav").read_bytes()
        card = self.sample_card("nested", {"SAMPLES/Percussion/Shakers/E56 Perc.wav": clap,
                                           "SAMPLES/Percussion/Shakers/._E56 Perc.wav": b"AppleDouble"})
        r, result = run_roll(card, self.dir / "cache-nested", "kit", 1, self.out / "nested.xml")
        self.assertEqual(r.returncode, 0, r.stderr[-3000:])
        self.assertEqual(result["left_out"], [w for w in self.WORDS if w != "PERC"])
        kit = templates.parse_base((self.out / "nested.xml").read_text())
        self.assertEqual(len(templates.kit_drums(kit)), 1)
        self.assertEqual(templates.base_value(kit, "soundSources.0.osc1.fileName"),
                         "SAMPLES/Percussion/Shakers/E56 Perc.wav")


class WavetablePicks(unittest.TestCase):
    """E56: the Wavetable template's file comes from the card's wavetables, or the roll fails."""

    def test_no_wavetables_fails(self):
        with tempfile.TemporaryDirectory(prefix="deluge-e56-wt-") as tmp:
            card = Path(tmp) / "card"
            cc0_card.make_card(FIRMWARE / "pack", card)
            r, result = run_roll(card, Path(tmp) / "cache", "wavetable", 1, Path(tmp) / "never.xml")
            self.assertEqual(r.returncode, 1, r.stderr[-3000:])
            self.assertEqual(result["error"], "no wavetables under SAMPLES/")

    def test_a_file_that_doesnt_load_as_a_wavetable_draws_again(self):
        """A stereo WAV under WAVETABLES/ (the firmware loads it as a sample, never a wavetable): every draw picks it,
        the Engine refuses it, and the roll fails with the 'file' rule after 20 draws."""
        with tempfile.TemporaryDirectory(prefix="deluge-e56-wt-") as tmp:
            card = Path(tmp) / "card"
            path = card / "SAMPLES/WAVETABLES/Stereo.wav"
            path.parent.mkdir(parents=True)
            path.write_bytes(cc0_card.wavetable_wav(cycles=4, channels=2))
            r, result = run_roll(card, Path(tmp) / "cache", "wavetable", 1, Path(tmp) / "never.xml")
            self.assertEqual(r.returncode, 1, r.stderr[-3000:])
            self.assertEqual((result["draws"], result["most_failed"], result["failures"]), (20, "file", {"file": 20}))
            self.assertIn("SAMPLES/WAVETABLES/Stereo.wav", r.stderr)


if __name__ == "__main__":
    unittest.main()
