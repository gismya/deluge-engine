"""Spike #143 helpers: run the Engine on a script with "edit ..." host lines, flatten preset XML, read WAVs."""

import os
import re
import shutil
import subprocess
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))
from tools.parity import script as scripts  # noqa: E402
from tools.parity import wavfile  # noqa: E402

ENGINE = ROOT / "build/release/deluge-engine"
SCRATCH = Path(os.environ.get("EDIT_SCRATCH", ROOT / "build/edit-spike"))
CARDS = SCRATCH / "cards"
TIMEOUT_S = 120


def make_card(name, src=ROOT / "firmware/pack"):
    """A scratch card folder: a copy of `src`'s SYNTHS and SAMPLES (so exports never land in the submodule)."""
    card = SCRATCH / name
    if card.exists():
        shutil.rmtree(card)
    card.mkdir(parents=True)
    for sub in ("SYNTHS", "SAMPLES"):
        if (src / sub).exists():
            shutil.copytree(src / sub, card / sub)
    return card


def run(card, lines, out_wav, tag, start_sample=None):
    """Render `lines` (session lines added) on `card` to `out_wav`. Returns (exit code, stderr text)."""
    out_wav = Path(out_wav)
    out_wav.parent.mkdir(parents=True, exist_ok=True)
    script = out_wav.with_suffix(".txt")
    script.write_text(scripts.text(list(scripts.SESSION_LINES) + list(lines)))
    cmd = [str(ENGINE), "render", "--card", str(card), "--card-cache", str(CARDS), "--script", str(script),
           "--out", str(out_wav), "--audio", "null"]
    if start_sample is not None:
        cmd += ["--start-sample", str(start_sample)]
    p = subprocess.run(cmd, capture_output=True, text=True, timeout=TIMEOUT_S)
    out_wav.with_suffix(".log").write_text(p.stderr)
    if p.returncode != 0:
        print(f"[{tag}] engine exit {p.returncode}:\n" + "\n".join(p.stderr.splitlines()[-8:]))
    return p.returncode, p.stderr


def flatten(path):
    """A preset file as {path: value}: attributes and child elements are the same thing to the firmware's reader,
    repeated siblings are numbered, hex values upper-cased."""
    text = Path(path).read_text(errors="replace")
    text = re.sub(r"<\?xml[^>]*\?>", "", text, count=1)
    root = ET.fromstring("<r>" + text + "</r>")
    out = {}

    def norm(v):
        v = (v or "").strip()
        return v.upper() if v.lower().startswith("0x") else v

    def walk(el, prefix):
        items = [(k, v) for k, v in el.attrib.items()]
        counts = {}
        for child in el:
            counts[child.tag] = counts.get(child.tag, 0) + 1
        seen = {}
        for child in el:
            i = seen.get(child.tag, 0)
            seen[child.tag] = i + 1
            tag = child.tag if counts[child.tag] == 1 else f"{child.tag}[{i}]"
            if child.tag == "patchCable":  # cables by what they join, not by their order in the file
                f = {**child.attrib, **{c.tag: (c.text or "").strip() for c in child if len(c) == 0}}
                tag = f"patchCable[{f.get('source')}->{f.get('destination')}]"
            if len(child) == 0 and not child.attrib:
                items.append((tag, child.text))
            else:
                walk(child, f"{prefix}/{tag}")
        for k, v in items:
            out[f"{prefix}/{k}"] = norm(v)

    walk(root, "")
    # firmwareVersion is a sibling element in old files and an attribute of <sound> in new ones
    for k in list(out):
        if k.endswith("/firmwareVersion") or k.endswith("/earliestCompatibleFirmware"):
            out["/" + k.rsplit("/", 1)[1]] = out.pop(k)
    return out


def flat_diff(a, b):
    """(only in a, only in b, differing) between two flattened presets."""
    only_a = sorted(k for k in a if k not in b)
    only_b = sorted(k for k in b if k not in a)
    differ = sorted(k for k in a if k in b and a[k] != b[k])
    return only_a, only_b, differ


def samples(wav):
    rate, s = wavfile.read_24(wav)
    return s
