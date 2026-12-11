#!/usr/bin/env python3
"""The Starting-sound templates (spec-v2 §8.1, §8.2): check them against the catalogue and build the Engine's table.

    python3 tools/templates.py            write engine/roll/templates.g.inc from templates/
    python3 tools/templates.py --check    exit 1 if a template is wrong or the table is stale (check.py's guards)

A template is two hand-written CC0 files in templates/ (never derived from a factory preset or any file on the factory
card, spec-v2 §2): a base preset `<id>.xml` and a ranges table `<id>.ranges.json`. The table's form (schema 1):

    {
      "id": "pad", "name": "Pad", "base": "pad.xml",
      "fixed": ["defaultParams.volume", "mode", "polyphonic", "maxVoices",
                "arpeggiator.arpMode", "arpeggiator.noteMode", "arpeggiator.octaveMode", ...],
      "ranges": {
        "osc1.type": {"choices": {"saw": 3, "analogSaw": 2}},
        "osc2.transpose": {"choices": {"0": 3, "12": 1}},
        "defaultParams.envelope1.attack": {"display": [22, 30]},
        "defaultParams.lfo1Rate": {"display": [10, 20], "area": "modulation"}
      },
      "cables": {"count": [0, 3], "from": [
        {"source": "lfo1", "destination": "defaultParams.oscAPulseWidth", "display": [-10, 10]}
      ]},
      "targets": {"rms_db": -18, "release_s": 4.0, "caps": {"defaultParams.lpfResonance": 30}}
    }

- Names are the catalogue's Setting names (catalogue/sound-menu.json, spec-v2 §5.3). Values are the Deluge's display
  units, as its menu shows them (the catalogue's `display` scaling): 0..50 for a knob, the option's stored string for
  a choice. A cable's `display` is the menu's -50..50 (whole numbers; the menu shows them as 50.00).
- `base`: the base preset, `<id>.xml` next to the table. Left out, the base is the firmware's own new synth
  (Sound::setupAsBlankSynth, spec-v2 §8.2: Blank); this check can't read its values, so the Engine checks at roll
  time that it holds every ranged Setting at a value its range can draw.
- `fixed`: what the roll keeps from the base. It must hold REQUIRED_FIXED (spec-v2 §8.2: volume, the synth mode,
  voice mode and polyphony, the arp's stored fields) and nothing in `ranges`.
- `ranges`: each entry is drawn, in the table's order: `choices` (a weight per value; numbers written as strings) or
  `display` ([lo, hi], every whole display value equally likely). `area` overrides the catalogue's `roll_area`.
- `cables.from`: a draw picks `count` of them (lo..hi, each count equally likely, distinct cables equally likely), each
  with an amount from its `display` range, 0 left out (amount 0 deletes a cable). The ones not picked are deleted if
  the base has them. A cable's destination is its protocol name (the catalogue's `cable_destinations`).
- `targets`: `rms_db` and `release_s` for the playability rules (spec-v2 §8.4); `caps` holds a Setting's highest
  display value, checked on the rolled values.
- `kind` (E56): "synth" (left out) or "kit". A Kit's base is a `<kit>` file; its drums' Settings are named
  `soundSources.<i>.<name>` (spec-v2 §13.1, i counting the base's drums), and its `fixed` holds the Kit's volume and
  each sound drum's volume, synth mode and polyphony (KIT_DRUM_FIXED) instead of REQUIRED_FIXED. A Kit has no cables.
- `samples` (E56, spec-v2 §13.7): {fileName Setting: WORD}. A roll picks each such file at random, before the ranges,
  from the card's WAV files under SAMPLES/ in a folder whose name holds WORD (any case; files in its subfolders count
  too). A Kit's drum whose word finds nothing is left out of the roll (none found: "no drum samples under SAMPLES/");
  a Synth's fails the roll. Kit words are spec-v2 §13.7's DRUM_WORDS; a Synth's file is a Wavetable's (WAVETABLE).
- A DX7 voice's Settings (`osc1.dx7patch.<param>`) are read from the base's `dx7patch` bytes (spec-v2 §13.4's names).

The check (`--check`, and every build): every name exists and can be set, every range and cap fits the Setting's
display range, every choice is an option, every cable is one the firmware lets an edit make, every base file parses
and has no comment (the firmware's reader freezes with E365 on a long one), and the base holds every ranged Setting at
a value its range can draw and every capped one at or below its cap (a drawn Setting the sound hides keeps the base's
value, so the base must be a value the template allows). The table it writes holds each base file
verbatim and each range as the stored values it can draw, so the Engine converts nothing.
"""

from __future__ import annotations

import argparse
import json
import re
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TEMPLATES = ROOT / "templates"
CATALOGUE = ROOT / "catalogue" / "sound-menu.json"
OUT_INC = ROOT / "engine" / "roll" / "templates.g.inc"

INT32_MIN, INT32_MAX = -(2**31), 2**31 - 1
STD50_STEP = 85899345  # value_scaling.cpp, computeFinalValueForStandardMenuItem
PAN25_STEP = 42949672 * 2  # computeFinalValueForPan
PHASE_STEP = 11930464
CABLE_MENU_MAX = 5000  # patch_cable_strength.h, kMaxMenuPatchCableValue: the menu's ±50.00 as ±5000
CABLE_MAGIC = (922337203685477 * 5000) // CABLE_MENU_MAX  # PatchCableStrength::writeCurrentValue
CABLE_DISPLAY = (-50, 50)
MAX_CABLES = 3  # spec-v2 §8.2: 0 to 3 patch cables
AREAS = ("oscillators", "filter", "envelopes", "modulation", "fx")
REQUIRED_FIXED = ("defaultParams.volume", "mode", "polyphonic", "maxVoices", "arpeggiator.arpMode",
                  "arpeggiator.noteMode", "arpeggiator.octaveMode")
XML_DELIMITER = "deluge_xml"  # the raw string's delimiter in the generated table
KINDS = ("synth", "kit")
KIT_FIXED = ("defaultParams.volume",)  # a Kit's own volume
KIT_DRUM_FIXED = ("defaultParams.volume", "mode", "polyphonic")  # each sound drum's, as soundSources.<i>.<name>
DRUM_WORDS = ("KICK", "SNARE", "HAT", "CLAP", "TOM", "PERC", "CYMBAL", "RIDE", "CRASH")  # spec-v2 §13.7
WAVETABLE_WORD = "WAVETABLE"
DRUM = re.compile(r"soundSources\.(\d+)\.(.+)")
DX7_PATCH = re.compile(r"(osc1)\.dx7patch\.(?:op([1-6])\.)?(\w+)")


class TemplateError(Exception):
    pass


def load_catalogue(path=CATALOGUE):
    return json.loads(Path(path).read_text(encoding="utf-8"))


def stored_number(setting, shown):
    """The stored value the Deluge's menu writes for display value `shown` (the catalogue's `display` scaling;
    gui/lib/catalogue/values.dart's storedNumber, with the firmware's own integer arithmetic)."""
    for stored, value in (setting.get("display_map") or {}).items():
        if value == shown:
            return int(stored)
    kind = setting["display"]
    if kind in ("std50", "std50_named"):
        v = INT32_MAX if shown >= 50 else shown * STD50_STEP - 2**31
    elif kind == "half50":
        v = INT32_MAX if shown >= 50 else (0 if shown <= 0 else (shown * STD50_STEP) >> 1)
    elif kind == "pan25":
        v = INT32_MAX if shown >= 25 else (INT32_MIN if shown <= -25 else shown * PAN25_STEP)
    elif kind == "knob128":
        v = shown << 24
    elif kind == "phase":
        v = ((shown * PHASE_STEP + 2**31) % 2**32) - 2**31
    elif kind == "midi_channel":
        v = shown - 1
    elif kind == "rate_table":
        v = setting["display_table"][shown]
    else:
        v = shown
    lo, hi = setting.get("range") or (None, None)
    return v if lo is None else max(lo, min(hi, v))


def shown_number(setting, stored):
    """What the Deluge's menu shows for `stored` (values.dart's shownNumber): the inverse of stored_number."""
    for key, value in (setting.get("display_map") or {}).items():
        if int(key) == stored:
            return value
    kind = setting["display"]
    if kind in ("std50", "std50_named"):
        return ((stored + 2**31) * 50 + 2**31) >> 32
    if kind == "half50":
        return (stored * 50 + 2**30) >> 31
    if kind == "pan25":
        return (stored * 50 + 2**31) >> 32
    if kind == "knob128":
        return stored >> 24
    if kind == "phase":
        return (stored % 2**32) // PHASE_STEP
    if kind == "midi_channel":
        return stored + 1
    if kind == "rate_table":
        table = setting["display_table"]
        return min(range(len(table)), key=lambda i: abs(table[i] - stored))
    return stored


def kit_drums(kit):
    """A Kit file's drums, in file order (every kind: spec-v2 §13.1's i counts them all)."""
    sources = kit.find("soundSources")
    return [] if sources is None else list(sources)


def dx7_value(patch_hex, op, param):
    """One DX7 parameter of a `dx7patch` (156 bytes, operator 6 first; tools/sound_catalogue.py's names), or None."""
    from sound_catalogue import DX7_OP_NAMES, DX7_VOICE_NAMES
    try:
        patch = bytes.fromhex(patch_hex)
    except ValueError:
        return None
    if op is not None:
        if param not in DX7_OP_NAMES:
            return None
        at = (6 - int(op)) * len(DX7_OP_NAMES) + DX7_OP_NAMES.index(param)
    elif param in DX7_VOICE_NAMES:
        at = 6 * len(DX7_OP_NAMES) + DX7_VOICE_NAMES.index(param)
    elif param == "transpose":
        at = 6 * len(DX7_OP_NAMES) + len(DX7_VOICE_NAMES)
    else:
        return None
    return patch[at] if at < len(patch) else None


def base_value(sound, name):
    """The base preset's value of Setting `name` (its path below <sound>, attributes and child tags alike, spec-v2
    §5.3): a number (hex as the file's signed 32-bit form) or a string; None when the file doesn't hold it. In a Kit
    (`sound` is its <kit>), `soundSources.<i>.<name>` is drum i's; a DX7 parameter is read from `dx7patch`."""
    drum = DRUM.fullmatch(name)
    if drum and sound.tag == "kit":
        drums = kit_drums(sound)
        i = int(drum.group(1))
        return base_value(drums[i], drum.group(2)) if i < len(drums) else None
    dx7 = DX7_PATCH.fullmatch(name)
    if dx7:
        osc = sound.find(dx7.group(1))
        patch = None if osc is None else osc.get("dx7patch")
        if patch is None and osc is not None and osc.find("dx7patch") is not None:
            patch = (osc.find("dx7patch").text or "").strip()
        return None if patch is None else dx7_value(patch, dx7.group(2), dx7.group(3))
    *path, last = name.split(".")
    el = sound
    for part in path:
        el = el.find(part)
        if el is None:
            return None
    text = el.get(last)
    if text is None:
        child = el.find(last)
        text = child.text.strip() if child is not None and child.text else None
    if text is None:
        return None
    if re.fullmatch(r"0x[0-9A-Fa-f]{1,8}", text):
        v = int(text, 16)
        return v - 2**32 if v >= 2**31 else v
    if re.fullmatch(r"-?\d+", text):
        return int(text)
    return text


def cable_stored(shown):
    """A cable amount: the menu's -50..50, as the menu's hundredths, then PatchCableStrength's scaling."""
    return (CABLE_MAGIC * shown * 100) >> 32


def display_range(setting):
    lo = setting.get("display_range") or setting.get("range")
    return tuple(lo) if lo else None


def option_values(setting):
    return [o["value"] for o in setting.get("options") or []]


def comment_problem(text):
    if "<!--" in text:
        return "has a comment (the firmware's reader freezes with E365 on a long one: keep base files free of them)"
    return None


def parse_base(text):
    """Parses a Deluge preset (several top-level elements may follow the declaration). Raises ET.ParseError."""
    body = re.sub(r"<\?xml[^>]*\?>", "", text, count=1)
    root = ET.fromstring("<r>" + body + "</r>")
    sound = root.find("sound")
    if sound is None:
        sound = root.find("kit")
    if sound is None:
        raise ET.ParseError("no <sound> or <kit> element")
    return sound


def check_int_pair(value, where):
    if (not isinstance(value, list) or len(value) != 2 or not all(type(v) is int for v in value)
            or value[0] > value[1]):
        raise TemplateError(f"{where}: [lo, hi] with whole numbers, lo <= hi")
    return value


class Checker:
    def __init__(self, catalogue):
        self.settings = {s["name"]: s for s in catalogue["settings"]}
        self.destinations = {d["name"]: d for d in catalogue["cable_destinations"]}
        self.sources = {s["name"] for s in catalogue["patch_sources"]}

    def setting(self, name, where, drums=None):
        """The catalogue's Setting for `name`. In a Kit (`drums`: its base's drums), only a sound drum's Settings,
        `soundSources.<i>.<name>`."""
        if drums is not None:
            m = DRUM.fullmatch(name)
            if m is None:
                raise TemplateError(f"{where}: a Kit template draws only its drums' Settings (soundSources.<i>.<name>)")
            i = int(m.group(1))
            if i >= len(drums) or drums[i].tag != "sound":
                raise TemplateError(f"{where}: the base has no sound drum {i}")
            name = m.group(2)
        s = self.settings.get(name)
        if s is None:
            raise TemplateError(f"{where}: unknown Setting {name!r}")
        if s.get("not_in_preset"):
            raise TemplateError(f"{where}: {name!r} isn't in the preset")
        if s.get("read_only"):
            raise TemplateError(f"{where}: {name!r} is read-only ({s.get('read_only_reason', '')})")
        if s.get("stored_in") == "cable":
            raise TemplateError(f"{where}: {name!r} is a cable row: put it under cables")
        return s

    def candidates(self, setting, spec, where):
        """[(shown, stored, weight)] for one ranges entry."""
        keys = set(spec) - {"choices", "display", "area"}
        if keys:
            raise TemplateError(f"{where}: unknown keys {sorted(keys)}")
        if ("choices" in spec) == ("display" in spec):
            raise TemplateError(f"{where}: give exactly one of choices and display")
        if "choices" in spec:
            choices = spec["choices"]
            if not isinstance(choices, dict) or not choices:
                raise TemplateError(f"{where}: choices is an object of value: weight")
            out = []
            for key, weight in choices.items():
                if type(weight) is not int or weight <= 0:
                    raise TemplateError(f"{where}: the weight of {key!r} must be a whole number above 0")
                out.append((key, self.choice_value(setting, key, where), weight))
            return out
        lo, hi = check_int_pair(spec["display"], f"{where}: display")
        if setting["value_type"] != "number" or setting["display"] in ("enum", "toggle", "sync", "text"):
            raise TemplateError(f"{where}: {setting['name']!r} is a choice: use choices")
        allowed = display_range(setting)
        if allowed is None or lo < allowed[0] or hi > allowed[1]:
            raise TemplateError(f"{where}: display {[lo, hi]} is outside {setting['name']!r}'s range {allowed}")
        return [(str(v), stored_number(setting, v), 1) for v in range(lo, hi + 1)]

    def choice_value(self, setting, key, where):
        options = option_values(setting)
        if setting["value_type"] == "text":
            if setting["display"] == "sync" or not options:
                raise TemplateError(f"{where}: {setting['name']!r} has no fixed options to choose from")
            if key not in options:
                raise TemplateError(f"{where}: {key!r} isn't an option of {setting['name']!r} ({options})")
            return key
        try:
            shown = int(key)
        except ValueError:
            raise TemplateError(f"{where}: {setting['name']!r} takes numbers: {key!r}") from None
        if options:
            if shown not in options:
                raise TemplateError(f"{where}: {key!r} isn't an option of {setting['name']!r} ({options})")
            return shown
        allowed = display_range(setting)
        if allowed is None or not allowed[0] <= shown <= allowed[1]:
            raise TemplateError(f"{where}: {key!r} is outside {setting['name']!r}'s range {allowed}")
        return stored_number(setting, shown)

    def base_in_range(self, sound, name, setting, spec, candidates, where):
        """The base's value of a ranged Setting must be one the range could draw, so a draw that leaves it (a Setting
        the drawn sound hides keeps the base's value) never holds a value outside the template."""
        have = base_value(sound, name)
        if have is None:
            raise TemplateError(f"{where}: the base file doesn't hold it (write every ranged Setting in the base)")
        if "choices" in spec:
            if have not in [stored for _, stored, _ in candidates]:
                raise TemplateError(f"{where}: the base's value {have!r} isn't one of its choices")
            return
        if isinstance(have, str):
            raise TemplateError(f"{where}: the base's value {have!r} isn't a number")
        lo, hi = spec["display"]
        shown = shown_number(setting, have)
        if not lo <= shown <= hi:
            raise TemplateError(f"{where}: the base's value shows as {shown}, outside its range {[lo, hi]}")

    def area(self, setting, spec, where):
        area = spec.get("area", setting.get("roll_area"))
        if area not in AREAS:
            raise TemplateError(f"{where}: {setting['name']!r} has no roll area: give one of {list(AREAS)}")
        return area

    def cable(self, entry, where):
        keys = set(entry) - {"source", "destination", "display"}
        if keys or not {"source", "destination", "display"} <= set(entry):
            raise TemplateError(f"{where}: a cable is {{source, destination, display}}")
        source, dest = entry["source"], entry["destination"]
        if source not in self.sources:
            raise TemplateError(f"{where}: unknown source {source!r}")
        d = self.destinations.get(dest)
        if d is None:
            raise TemplateError(f"{where}: unknown cable destination {dest!r}")
        target = next((t for t in d["targets"] if source in t["sources"]), None)
        if target is None:
            raise TemplateError(f"{where}: {dest!r} takes no cable from {source!r}")
        if source in target["refused"]:
            raise TemplateError(f"{where}: the firmware refuses {source} -> {dest}")
        lo, hi = check_int_pair(entry["display"], f"{where}: display")
        if lo < CABLE_DISPLAY[0] or hi > CABLE_DISPLAY[1]:
            raise TemplateError(f"{where}: display {[lo, hi]} is outside {list(CABLE_DISPLAY)}")
        amounts = [(str(v), cable_stored(v), 1) for v in range(lo, hi + 1) if v != 0]
        if not amounts:
            raise TemplateError(f"{where}: display {[lo, hi]} holds only 0, which deletes the cable")
        return amounts

    def samples(self, t, sound, drums, where):
        """spec-v2 §13.7's picks: [(fileName Setting, WORD, area)], in the table's order."""
        samples = t.get("samples", {})
        if not isinstance(samples, dict):
            raise TemplateError(f"{where}: samples is an object of fileName Setting: WORD")
        if drums is not None and not samples:
            raise TemplateError(f"{where}: a Kit template picks its drums' samples (samples)")
        out = []
        for name, word in samples.items():
            w = f"{where}: samples.{name}"
            s = self.setting(name, w, drums)
            if s.get("route") != "sample_file":
                raise TemplateError(f"{w}: not a file Setting (an oscillator's fileName)")
            if name in t.get("ranges", {}) or name in t.get("fixed", []):
                raise TemplateError(f"{w}: it is also ranged or fixed")
            words = DRUM_WORDS if drums is not None else (WAVETABLE_WORD,)
            if word not in words:
                raise TemplateError(f"{w}: {word!r} isn't one of {list(words)} (spec-v2 §13.7)")
            osc_type = "sample" if drums is not None else "wavetable"
            have = base_value(sound, name.rsplit(".", 1)[0] + ".type")
            if have != osc_type:
                raise TemplateError(f"{w}: its oscillator in the base must be a {osc_type} (it is {have!r})")
            out.append((name, word, self.area(s, {}, w)))
        return out

    def template(self, path):
        """Checks one ranges table; returns it in the generated table's form."""
        where = path.name
        try:
            t = json.loads(path.read_text(encoding="utf-8"))
        except json.JSONDecodeError as e:
            raise TemplateError(f"{where}: not JSON: {e}") from None
        keys = set(t) - {"id", "name", "kind", "base", "fixed", "ranges", "cables", "targets", "samples"}
        if keys:
            raise TemplateError(f"{where}: unknown keys {sorted(keys)}")
        tid = t.get("id")
        if not isinstance(tid, str) or path.name != f"{tid}.ranges.json" or not re.fullmatch(r"[a-z][a-z0-9_]*", tid):
            raise TemplateError(f"{where}: id must be the file's name before .ranges.json, lower case")
        if not isinstance(t.get("name"), str) or not t["name"]:
            raise TemplateError(f"{where}: name is missing")
        if "base" in t:
            base = path.parent / str(t["base"])
            if t["base"] != f"{tid}.xml" or not base.is_file():
                raise TemplateError(f"{where}: base must be {tid}.xml, next to it (or left out: the firmware's new synth)")
            xml = base.read_text(encoding="utf-8")
            problem = comment_problem(xml)
            if problem:
                raise TemplateError(f"{base.name}: {problem}")
            if f'){XML_DELIMITER}"' in xml:
                raise TemplateError(f"{base.name}: holds the generated table's raw-string end")
            try:
                sound = parse_base(xml)
            except ET.ParseError as e:
                raise TemplateError(f"{base.name}: doesn't parse: {e}") from None
        else:
            # The firmware's new synth (setupAsBlankSynth): its values are checked by the Engine when it rolls.
            base, xml, sound = Path(f"setupAsBlankSynth ({tid})"), "", None

        kind = t.get("kind", "synth")
        if kind not in KINDS:
            raise TemplateError(f"{where}: kind is one of {list(KINDS)}")
        drums = None
        if kind == "kit":
            if sound is None or sound.tag != "kit":
                raise TemplateError(f"{where}: a Kit template's base is a <kit> file")
            drums = kit_drums(sound)
        elif sound is not None and sound.tag != "sound":
            raise TemplateError(f"{where}: a Synth template's base is a <sound> file")

        fixed = t.get("fixed")
        if not isinstance(fixed, list):
            raise TemplateError(f"{where}: fixed is a list of Setting names")
        for name in fixed:
            m = DRUM.fullmatch(name) if drums is not None else None
            if (m.group(2) if m else name) not in self.settings:
                raise TemplateError(f"{where}: fixed: unknown Setting {name!r}")
        required = REQUIRED_FIXED
        if drums is not None:
            required = KIT_FIXED + tuple(f"soundSources.{i}.{n}" for i, d in enumerate(drums) if d.tag == "sound"
                                         for n in KIT_DRUM_FIXED)
        missing = [n for n in required if n not in fixed]
        if missing:
            raise TemplateError(f"{where}: fixed must hold {missing} (spec-v2 §8.2)")
        arp = sound.find("arpeggiator") if sound is not None else None
        if drums is None and sound is not None and (arp is None or arp.get("arpMode") != "off"):
            raise TemplateError(f"{base.name}: the arp must be off (<arpeggiator arpMode=\"off\" ...>)")

        ranges = t.get("ranges")
        if not isinstance(ranges, dict):
            raise TemplateError(f"{where}: ranges is an object of Setting name: range")
        out_ranges = []
        for name, spec in ranges.items():
            w = f"{where}: ranges.{name}"
            if name in fixed:
                raise TemplateError(f"{w}: it is fixed")
            if not isinstance(spec, dict):
                raise TemplateError(f"{w}: a range is an object")
            s = self.setting(name, w, drums)
            candidates = self.candidates(s, spec, w)
            if sound is not None:
                self.base_in_range(sound, name, s, spec, candidates, f"{base.name}: {name}")
            out_ranges.append((name, self.area(s, spec, w), candidates, "display" in spec))

        cables = t.get("cables", {"count": [0, 0], "from": []})
        if not isinstance(cables, dict) or set(cables) != {"count", "from"} or not isinstance(cables["from"], list):
            raise TemplateError(f"{where}: cables is {{count, from}}")
        lo, hi = check_int_pair(cables["count"], f"{where}: cables.count")
        if drums is not None and (cables["from"] or hi):
            raise TemplateError(f"{where}: a Kit template has no cables")
        if lo < 0 or hi > min(MAX_CABLES, len(cables["from"])):
            raise TemplateError(f"{where}: cables.count must be within 0..{min(MAX_CABLES, len(cables['from']))}")
        out_cables, seen = [], set()
        for i, entry in enumerate(cables["from"]):
            w = f"{where}: cables.from[{i}]"
            if not isinstance(entry, dict):
                raise TemplateError(f"{w}: a cable is an object")
            amounts = self.cable(entry, w)
            key = (entry["source"], entry["destination"])
            if key in seen:
                raise TemplateError(f"{w}: {key[0]} -> {key[1]} is listed twice")
            seen.add(key)
            out_cables.append((entry["source"], entry["destination"], amounts))

        targets = t.get("targets")
        if not isinstance(targets, dict) or set(targets) - {"rms_db", "release_s", "caps"}:
            raise TemplateError(f"{where}: targets is {{rms_db, release_s, caps}}")
        rms, release = targets.get("rms_db"), targets.get("release_s")
        if type(rms) not in (int, float) or not -60 <= rms <= 0:
            raise TemplateError(f"{where}: targets.rms_db must be a number of dBFS (-60..0)")
        if type(release) not in (int, float) or not 0 < release <= 30:
            raise TemplateError(f"{where}: targets.release_s must be seconds (above 0, at most 30)")
        caps = targets.get("caps", {})
        if not isinstance(caps, dict):
            raise TemplateError(f"{where}: targets.caps is an object of Setting name: highest display value")
        out_caps = []
        for name, shown in caps.items():
            w = f"{where}: targets.caps.{name}"
            m = DRUM.fullmatch(name) if drums is not None else None
            s = self.settings.get(m.group(2) if m else name)
            if s is None or s.get("not_in_preset") or s["value_type"] != "number":
                raise TemplateError(f"{w}: not a number Setting of the preset")
            allowed = display_range(s)
            if type(shown) is not int or allowed is None or not allowed[0] <= shown <= allowed[1]:
                raise TemplateError(f"{w}: {shown!r} is outside the range {allowed}")
            cap = stored_number(s, shown)
            have = base_value(sound, name) if sound is not None else None
            if isinstance(have, int) and have > cap:
                raise TemplateError(f"{base.name}: {name} is {shown_number(s, have)}, above its cap {shown}")
            out_caps.append((name, cap, str(shown)))

        samples = self.samples(t, sound, drums, where) if sound is not None else []
        if sound is None and t.get("samples"):
            raise TemplateError(f"{where}: samples needs a base file")
        return dict(id=tid, name=t["name"], kind=kind, xml=xml, ranges=out_ranges, cables=out_cables,
                    cable_count=(lo, hi), rms_db=float(rms), release_s=float(release), caps=out_caps, samples=samples)


# spec-v2 §8.1's order, which Templates (§10.5) keeps, then §13.7's (E56); a template not listed goes after them, by id.
ORDER = ("bass", "lead", "pad", "pluck", "keys", "bell", "texture", "fx", "blank", "wavetable", "dx7", "kit")


def template_paths(folder=TEMPLATES):
    def key(p):
        tid = p.name[:-len(".ranges.json")]
        return (ORDER.index(tid) if tid in ORDER else len(ORDER), tid)
    return sorted(Path(folder).glob("*.ranges.json"), key=key)


def check_all(folder=TEMPLATES, catalogue=None):
    """Every template in `folder`, checked. Raises TemplateError on the first problem."""
    checker = Checker(catalogue or load_catalogue())
    paths = template_paths(folder)
    if not paths:
        raise TemplateError(f"no templates in {folder}")
    if not (Path(folder) / "LICENSES.md").is_file():
        raise TemplateError(f"{folder} has no LICENSES.md")
    return [checker.template(p) for p in paths]


def c_string(text):
    return json.dumps(text, ensure_ascii=True)


def c_value(stored):
    if isinstance(stored, str):
        return f"{{true, 0, {c_string(stored)}}}"
    return f"{{false, INT64_C({stored}), \"\"}}"


def c_array(kind, name, rows):
    """A constexpr array, or an empty span (C++ has no zero-length arrays)."""
    if not rows:
        return [f"constexpr std::span<const {kind}> {name}{{}};"]
    return [f"constexpr {kind} {name}[] = {{", *[f"\t{r}," for r in rows], "};"]


def generate(templates):
    """The C++ table (engine/roll/templates.g.inc), included once by engine/roll/templates.cpp."""
    out = ["// Generated by tools/templates.py from templates/: do not edit. Regenerate with `python3 tools/templates.py`.",
           "// Included once, by engine/roll/templates.cpp, inside namespace deluge::engine::roll.", ""]
    names = []
    for t in templates:
        p = "k_" + t["id"]
        out.append(f"// ---- {t['id']}: {t['name']}")
        out.append(f"constexpr std::string_view {p}_xml = R\"{XML_DELIMITER}({t['xml']}){XML_DELIMITER}\";")
        for i, (_, _, cands, _) in enumerate(t["ranges"]):
            out += c_array("Choice", f"{p}_r{i}",
                           [f"{{{c_string(shown)}, {c_value(stored)}, {w}}}" for shown, stored, w in cands])
        for i, (_, _, amounts) in enumerate(t["cables"]):
            out += c_array("Choice", f"{p}_c{i}",
                           [f"{{{c_string(shown)}, {c_value(stored)}, {w}}}" for shown, stored, w in amounts])
        out += c_array("RangeEntry", f"{p}_ranges",
                       [f"{{{c_string(n)}, {c_string(a)}, {p}_r{i}, {'true' if span else 'false'}}}"
                        for i, (n, a, _, span) in enumerate(t["ranges"])])
        out += c_array("CableEntry", f"{p}_cables",
                       [f"{{{c_string(s)}, {c_string(d)}, {p}_c{i}}}" for i, (s, d, _) in enumerate(t["cables"])])
        out += c_array("Cap", f"{p}_caps",
                       [f"{{{c_string(n)}, INT64_C({v}), {c_string(shown)}}}" for n, v, shown in t["caps"]])
        out += c_array("SamplePick", f"{p}_samples",
                       [f"{{{c_string(n)}, {c_string(w)}, {c_string(a)}}}" for n, w, a in t["samples"]])
        names.append(p)
        out.append("")
    out.append("constexpr Template kTemplates[] = {")
    for t, p in zip(templates, names):
        lo, hi = t["cable_count"]
        out.append(f"\t{{{c_string(t['id'])}, {c_string(t['name'])}, {p}_xml, {p}_ranges, {p}_cables, {lo}, {hi}, "
                   f"{t['rms_db']!r}, {t['release_s']!r}, {p}_caps, {c_string(t['kind'])}, {p}_samples}},")
    out.append("};")
    return "\n".join(out) + "\n"


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--check", action="store_true", help="exit 1 if a template is wrong or the table is stale")
    ap.add_argument("--templates", type=Path, default=TEMPLATES)
    ap.add_argument("--catalogue", type=Path, default=CATALOGUE)
    ap.add_argument("--out", type=Path, default=OUT_INC)
    args = ap.parse_args(argv)
    try:
        templates = check_all(args.templates, load_catalogue(args.catalogue))
    except TemplateError as e:
        print(f"templates: {e}", file=sys.stderr)
        return 1
    text = generate(templates)
    if args.check:
        current = args.out.read_text(encoding="utf-8") if args.out.is_file() else None
        if current != text:
            print(f"templates: {args.out.relative_to(ROOT) if args.out.is_relative_to(ROOT) else args.out} is stale: "
                  "run `python3 tools/templates.py`", file=sys.stderr)
            return 1
        print(f"templates: {len(templates)} ok ({', '.join(t['id'] for t in templates)})")
        return 0
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text(text, encoding="utf-8")
    print(f"templates: wrote {args.out} ({len(templates)} templates)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
