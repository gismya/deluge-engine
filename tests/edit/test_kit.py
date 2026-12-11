"""Kits in the editor (E52, spec-v2 §13.1) through the Engine API: tests/edit/test_kit.cpp.

- the Kit XML helpers and the behaviour checks;
- "shown when" (spec-v2 §4.3) for a Kit: the catalogue's Kit FX and drum lists (`shown_if`, `in_kit_drum`) against
  what the firmware hides, through the Engine, in the states that change it. A disagreement is fixed in
  tools/sound_catalogue.py (SHOWN_IF, CLASSES' kit_fx and kit_drum), not here.

    DELUGE_ENGINE_BUILD=build/release python3 -m unittest tests/edit/test_kit.py

On CC0 content only: the card tools/cc0_card.py makes from pack/'s generated files, with the hand-written CC0 Kit of
tests/fixtures/cc0-kit. Every Engine run has a timeout and plays to no speaker.
"""

import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))  # run as a script too: `tests` and `tools` import from the repo root
sys.path.insert(0, str(ROOT / "tools"))
import cc0_card  # noqa: E402
from tests.helpers import build_dir  # noqa: E402

PACK = ROOT / "firmware" / "pack"
KIT_FIXTURE = ROOT / "tests" / "fixtures" / "cc0-kit"
CATALOGUE = ROOT / "catalogue" / "sound-menu.json"
TEST_TIMEOUT_S = 300
DRUM = "soundSources.0."


class KitXmlHelpers(unittest.TestCase):
    def test_split_join_and_drum_elements(self):
        r = subprocess.run([str(build_dir() / "test_kit"), "--unit-pure"], capture_output=True, text=True, timeout=60)
        self.assertEqual(r.returncode, 0, r.stderr)


class KitThroughTheEngineApi(unittest.TestCase):
    def test_open_edit_edit_kit_notes_and_rewrite(self):
        with tempfile.TemporaryDirectory() as tmp:
            card = Path(tmp) / "card"
            cc0_card.make_card(PACK, card, extras=[KIT_FIXTURE])
            r = subprocess.run([str(build_dir() / "test_kit"), "--engine", str(card), tmp], capture_output=True,
                               text=True, timeout=TEST_TIMEOUT_S)
            self.assertEqual(r.returncode, 0, r.stdout + r.stderr[-6000:])
            self.assertIn("kit tests: 0 failure(s)", r.stderr)


class KitShownWhen(unittest.TestCase):
    """The Kit lists' "shown when" against the firmware's isRelevant(), as tests/edit/test_menu_route.py does for a
    Synth: Kit FX (filters, Mod-FX; the Kit arpeggiator stays off) and drum 0 (filters, Mod-FX, arp, polyphony)."""

    def states(self):
        with tempfile.TemporaryDirectory() as tmp:
            card = Path(tmp) / "card"
            cc0_card.make_card(PACK, card, extras=[KIT_FIXTURE])
            r = subprocess.run([str(build_dir() / "test_kit"), "--shown", str(card), tmp], capture_output=True,
                               text=True, timeout=TEST_TIMEOUT_S)
        self.assertEqual(r.returncode, 0, r.stderr[-6000:])
        states, current = [], None
        for line in r.stdout.splitlines():
            if line.startswith("STATE "):
                current = (dict(kv.split("=", 1) for kv in line[6:].split()), set())
            elif line.startswith("HIDDEN "):
                current[1].add(line[7:])
            elif line == "END":
                states.append(current)
        return states

    def test_the_kit_lists_agree_with_is_relevant(self):
        cat = json.loads(CATALOGUE.read_text())
        kit_row = {e["name"]: e for e in cat["kit_row_settings"]}
        drum_list = [kit_row.get(e["name"], e) for e in cat["settings"]] + [
            e for e in kit_row.values() if not e.get("replaces")]
        states = self.states()
        self.assertEqual(sorted({s["target"] for s, _ in states}), ["drum", "kit_fx"])
        self.assertGreater(len(states), 30)
        disagree = {}
        for state, hidden in states:
            drum = state["target"] == "drum"
            for s in drum_list if drum else cat["kit_fx_settings"]:
                if s["not_in_preset"]:
                    continue  # a Kit offers none of §15's values
                name = DRUM + s["name"] if drum else s["name"]
                env = dict(state)
                env["osc"] = state["osc2" if s["source"] == 1 else "osc1"]
                env["file"] = drum and s["source"] == 0 and state["file1"] == "1"
                env["useSongStutter"] = True  # every load sets it; only choosing a stutter direction clears it
                env["name"] = s["name"]
                shown = s.get("in_kit_drum", True) and bool(eval(s["shown_if"], {"__builtins__": {}}, env))
                if shown == (name in hidden):
                    disagree.setdefault(name, []).append(
                        f"{'shown' if shown else 'hidden'} by the catalogue ({s['shown_if']!r}), "
                        f"{'hidden' if shown else 'shown'} by the firmware in {state}")
        report = "\n".join(f"{n}: {len(v)} state(s), e.g. {v[0]}" for n, v in sorted(disagree.items()))
        self.assertEqual(disagree, {}, "\n" + report)


if __name__ == "__main__":
    unittest.main()
