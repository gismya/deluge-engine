"""The menu route (E43, spec-v2 §5.4, §5.5): Settings that aren't params, through the firmware's menu items.

    DELUGE_ENGINE_BUILD=build/release python3 -m unittest tests/edit/test_menu_route.py

- the behaviour checks of test_menu_route --engine (first pass, voice-killing Settings, hidden Settings, options);
- the walk: every Setting a preset stores, set and set back in each synth mode where it shows (acceptance 1);
- "shown when" (spec-v2 §4.3): the catalogue's `shown_if` against the firmware's isRelevant() in every synth mode,
  oscillator type and the other states that change what shows. A disagreement is fixed in tools/sound_catalogue.py's
  SHOWN_IF, not here.

On CC0 content only (a copy of firmware/pack/). Every Engine run has a timeout and plays to no speaker.
"""

import json
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))  # run as a script too: `tests` and `tools` import from the repo root
from tests.helpers import build_dir  # noqa: E402

PACK = ROOT / "firmware" / "pack"
CATALOGUE = ROOT / "catalogue" / "sound-menu.json"
TEST_TIMEOUT_S = 600

# Displays whose menu value rounds the stored one (the knob position, a rate table's index, whole degrees, Max Voices
# past 16): setting back an arbitrary stored value can land on the nearest one the menu writes.
ROUNDED_DISPLAYS = {"knob128", "rate_table", "phase"}


def run_tool(*args):
    with tempfile.TemporaryDirectory() as tmp:
        card = Path(tmp) / "card"
        shutil.copytree(PACK, card)
        r = subprocess.run([str(build_dir() / "test_menu_route"), args[0], str(card), tmp, *args[1:]],
                           capture_output=True, text=True, timeout=TEST_TIMEOUT_S)
    return r


def catalogue():
    return json.loads(CATALOGUE.read_text())


def preset_settings(cat):
    """The Settings a preset stores and an edit may set (the amendment to acceptance 1: not the not_in_preset ones)."""
    return [s for s in cat["settings"] if not s["not_in_preset"] and not s.get("read_only")]


class MenuRouteBehaviour(unittest.TestCase):
    def test_first_pass_voices_hidden_and_options(self):
        r = run_tool("--engine")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr[-6000:])
        self.assertIn("menu route tests: 0 failure(s)", r.stderr)


def plan_values(s):
    """What the walk tries for Setting `s`: the Engine's own options for a choice, else values from its range."""
    if s["route"] == "dx7":
        # The DX7 voice (E54): its choices are the catalogue's (no menu item reports options for them).
        if s["value_type"] == "text":
            return ["T:WALKED"]
        lo, hi = s.get("range") or (s["options"][0]["value"], s["options"][-1]["value"])
        return [f"N:{v}" for v in (hi, lo, (lo + hi) // 2)]
    if s["display"] == "toggle":
        return ["N:1", "N:0"]  # a Toggle item reports no options: they're fixed
    if s["route"] in ("patched", "unpatched") and s.get("options"):
        # A param whose menu names its values (the arp rhythm, std50_named): the catalogue's stored values.
        return [f"N:{s['options'][i]['value']}" for i in (-1, 1)]
    if s.get("options") is not None or s["display"] == "sync" or s["value_type"] == "text":
        return ["options"]
    lo, hi = s["range"]
    values = [hi, lo, (lo + hi) // 2]
    if s["display"] in ("std50", "pan25", "half50", "cable", "knob128"):
        values = [lo + (hi - lo) // 4 * 3, lo + (hi - lo) // 4, hi]
    if s.get("display_map"):
        values += [int(k) for k in s["display_map"]]
    return [f"N:{v}" for v in values]


def parse_value(text):
    return text[2:] if text.startswith("T:") else int(text[2:])


class EverySettingThroughItsRoute(unittest.TestCase):
    """Acceptance 1: every Setting a preset stores is settable through its route, or is read_only, in each synth mode
    where it shows. Under ASan+UBSan in check.py's asan step."""

    @classmethod
    def setUpClass(cls):
        cls.cat = catalogue()
        cls.settings = {s["name"]: s for s in preset_settings(cls.cat)}
        with tempfile.TemporaryDirectory() as tmp:
            plan = Path(tmp) / "plan.tsv"
            plan.write_text("".join("\t".join([name, *plan_values(s)]) + "\n" for name, s in cls.settings.items()))
            cls.walk = run_tool("--walk", str(plan))
        cls.lines = cls.walk.stdout.splitlines()

    def test_the_walk_ran(self):
        self.assertEqual(self.walk.returncode, 0, self.walk.stderr[-6000:])
        self.assertIn("VOICES 0", self.lines, "a voice was left stuck")
        modes = [line for line in self.lines if line.startswith("MODE ")]
        self.assertEqual(modes, ["MODE subtractive", "MODE fm", "MODE ringmod", "MODE dx7"])

    def test_every_setting_shown_somewhere_is_set_and_set_back(self):
        set_ok, problems = set(), []
        for line in self.lines:
            kind, _, rest = line.partition(" ")
            if kind not in ("SET", "BACK"):
                continue
            body, _, err = rest.partition(" ERR ")
            name, frm, to, _, now = body.split(" ", 4)
            s = self.settings[name]
            if err:
                problems.append(f"{line}")
                continue
            if kind == "SET":
                if now == frm:
                    problems.append(f"{line}: didn't change")
                else:
                    set_ok.add(name)
            elif now != to and s["display"] not in ROUNDED_DISPLAYS:
                problems.append(f"{line}: not set back")
        self.assertEqual(problems, [], "\n".join(problems))
        # Every Setting a preset stores was set in some synth mode, except those no synth mode shows without a
        # sample or wavetable file, and the file itself, a card path the walk has no value for: tests/edit/
        # test_sample.py sets the file and the markers (E53).
        hidden_in = {}  # mode -> the Settings the walk found hidden in it
        mode = None
        for line in self.lines:
            if line.startswith("MODE "):
                mode = line.split()[1]
                hidden_in[mode] = set()
            elif line.startswith("HIDDEN "):
                hidden_in[mode].add(line.split(" ", 1)[1])
        missed = sorted(n for n in self.settings if n not in set_ok)
        needs_file = {n for n in missed if "file" in (self.settings[n].get("shown_if") or "")}
        files = {n for n in missed if self.settings[n]["route"] == "sample_file"}
        self.assertEqual(sorted(files), ["osc1.fileName", "osc2.fileName"])
        self.assertEqual([n for n in missed if n not in needs_file | files], [],
                         "never set: " + ", ".join(n for n in missed if n not in needs_file | files))
        for mode, hidden in hidden_in.items():
            self.assertEqual(sorted(needs_file - hidden), [], f"shown in {mode} but never set")


class ShownWhen(unittest.TestCase):
    """Spec-v2 §4.3: the catalogue's "shown when" (shown_if) agrees with the firmware's isRelevant()."""

    def test_the_catalogue_agrees_with_is_relevant(self):
        cat = catalogue()
        r = run_tool("--shown")
        self.assertEqual(r.returncode, 0, r.stderr[-6000:])
        states, current = [], None
        for line in r.stdout.splitlines():
            if line.startswith("STATE "):
                current = (dict(kv.split("=", 1) for kv in line[6:].split()), set())
            elif line.startswith("HIDDEN "):
                current[1].add(line[7:])
            elif line == "END":
                states.append(current)
        self.assertGreater(len(states), 60)
        seen_modes = {s["mode"] for s, _ in states}
        self.assertEqual(seen_modes, {"subtractive", "fm", "ringmod"})
        disagree = {}
        for state, hidden in states:
            for s in cat["settings"]:
                if s["not_in_preset"]:
                    continue
                env = dict(state)
                env["osc"] = state["osc2" if s["source"] == 1 else "osc1"]
                env["file"] = False  # no state here has a sample or wavetable file loaded
                env["useSongStutter"] = True  # every load sets it; only choosing a stutter direction clears it
                env["name"] = s["name"]
                shown = bool(eval(s["shown_if"], {"__builtins__": {}}, env))  # test-only expressions, from the repo
                if shown == (s["name"] in hidden):
                    key = s["name"]
                    disagree.setdefault(key, []).append(
                        f"{'shown' if shown else 'hidden'} by shown_if {s['shown_if']!r}, "
                        f"{'hidden' if shown else 'shown'} by the firmware in {state}")
        report = "\n".join(f"{n}: {len(v)} state(s), e.g. {v[0]}" for n, v in sorted(disagree.items()))
        self.assertEqual(disagree, {}, "\n" + report)


if __name__ == "__main__":
    unittest.main()
