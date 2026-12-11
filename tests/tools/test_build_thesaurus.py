"""The Editor thesaurus page (docs/thesaurus/index.html): current with its Markdown source, covering the catalogue, and
self-contained. tools/build_thesaurus.py builds it.

    python3 -m unittest tests/tools/test_build_thesaurus.py
"""

import json
import re
import subprocess
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
TOOL = ROOT / "tools/build_thesaurus.py"
TIMEOUT_S = 60

sys.path.insert(0, str(ROOT / "tools"))
import build_thesaurus  # noqa: E402

CATALOGUE = json.loads((ROOT / "catalogue/sound-menu.json").read_text())

# Settings the Editor doesn't show (spec-v2 §11.4): the entries mention them in prose, not as keys.
NOT_SHOWN = {"clip.sequenceDirection"}

# Option sections whose key lines are file values of these Settings.
OPTION_SECTIONS = {
    "synth-modes": ["mode"],
    "oscillator-types": ["osc1.type"],
    "filter-modes": ["lpfMode", "hpfMode"],
    "lfo-shapes": ["lfo1.type"],
    "mod-fx-types": ["modFXType"],
}


def entries():
    return [(m, e) for _, m, e in build_thesaurus.entries(build_thesaurus.parse())]


class ThePage(unittest.TestCase):
    def test_the_page_is_current(self):
        r = subprocess.run([sys.executable, str(TOOL), "--check"], capture_output=True, text=True, timeout=TIMEOUT_S)
        self.assertEqual(r.returncode, 0, r.stderr + "\nrun: python3 tools/build_thesaurus.py")

    def test_ids_on_the_page_are_unique(self):
        """A repeated id breaks references: a diagram's url(#ar) went with the first entry when a filter hid it."""
        ids = re.findall(r'\sid="([^"]+)"', (ROOT / "docs/thesaurus/index.html").read_text())
        dupes = sorted({i for i in ids if ids.count(i) > 1})
        self.assertEqual(dupes, [])

    def test_the_page_is_self_contained(self):
        """It opens from disk with no network: no external scripts, styles, images or fonts."""
        page = (ROOT / "docs/thesaurus/index.html").read_text()
        self.assertNotRegex(page, r'(src|href)="(https?:)?//')
        self.assertNotIn("<img", page)
        self.assertNotIn("<link", page)
        self.assertNotIn("@import", page)
        self.assertNotIn("url(http", page)


class TheSource(unittest.TestCase):
    def test_every_setting_the_editor_shows_has_an_entry(self):
        keys = {k["key"] for _, e in entries() for k in e["keys"]}
        missing = sorted(n for n in build_thesaurus.catalogue_names() - NOT_SHOWN if n not in keys)
        self.assertEqual(missing, [], "catalogue Settings with no thesaurus entry")

    def test_every_patch_source_has_an_entry(self):
        sources = {k["key"] for m, e in entries() if m["id"] == "sources" for k in e["keys"]}
        self.assertEqual(sorted(s["name"] for s in CATALOGUE["patch_sources"] if s["name"] not in sources), [])

    def test_option_entries_name_real_options(self):
        """An option entry's value is one the catalogue's Setting offers, so the app can map it."""
        settings = {s["name"]: s for s in CATALOGUE["settings"]}
        for m, e in entries():
            if m["id"] not in OPTION_SECTIONS:
                continue
            offered = {str(o["value"]) for n in OPTION_SECTIONS[m["id"]] for o in settings[n]["options"]}
            for k in e["keys"]:
                value = k["value"] or k["key"]
                self.assertIn(value, offered, f"{e['name']} in {m['title']}")

    def test_ids_are_unique_and_links_resolve(self):
        ids = [e["id"] for _, e in entries()]
        self.assertEqual(len(ids), len(set(ids)))
        for fig in build_thesaurus.diagrams():
            self.assertIn(fig, ids, "a diagram for an entry that doesn't exist")
        links = build_thesaurus.see_also(build_thesaurus.parse())
        for a, bs in links.items():
            for b in bs:
                self.assertIn(b, ids, f"{a} links to {b}")

    def test_every_entry_says_what_it_does(self):
        for m, e in entries():
            self.assertTrue(e["body"], f"{e['name']} in {m['title']} has no text")

    def test_unconfirmed_entries_are_marked(self):
        """The page's filter needs at least the ones the review left unconfirmed, and nothing marked by accident."""
        marked = {e["id"] for _, e in entries() if e["unconfirmed"]}
        for must in ("polyphonic", "defaultParams.lpfFrequency", "defaultParams.compressorThreshold"):
            self.assertIn(must, marked)
        for confirmed in ("defaultParams.arpeggiatorGate", "arpeggiator.noteMode", "defaultParams.ratchetAmount",
                          "defaultParams.spreadOctave", "defaultParams.chordPolyphony"):
            self.assertNotIn(confirmed, marked)

    def test_the_parser_reads_its_grammar(self):
        doc = build_thesaurus.parse(
            "# T\n\nIntro.\n\n## G\n\n### M\n\nModule intro.\n\n#### Cutoff\n\n`defaultParams.lpfFrequency` · "
            "`defaultParams.hpfFrequency`\n\nAlso called: fc, brightness.\n\nWhat it does.\n\n- Range: 0 to 50.\n"
            "- Try: something.\n- Not confirmed: the Hz.\n\n## Options\n\n#### Sine\n\n`sine`\n\nA wave.\n")
        (_, m, e), (_, m2, e2) = list(build_thesaurus.entries(doc))
        self.assertEqual(e["id"], "defaultParams.lpfFrequency")
        self.assertEqual([k["key"] for k in e["keys"]], ["defaultParams.lpfFrequency", "defaultParams.hpfFrequency"])
        self.assertEqual(e["also"], ["fc", "brightness"])
        self.assertEqual(e["tips"], ["something."])
        self.assertEqual(e["unconfirmed"], ["the Hz."])
        self.assertEqual(e["body"], [("p", "What it does."), ("ul", ["Range: 0 to 50."])])
        self.assertEqual((m["id"], m2["id"], e2["id"]), ("m", "options", "options-sine"))


if __name__ == "__main__":
    unittest.main()
