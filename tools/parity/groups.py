"""Failure groups of a Parity run (E7's grouping, as a rule that rebuilds the counts from a results.json).

    python3 -m tools.parity.groups RESULTS.json      writes groups.json beside it and prints the counts

Each failed preset goes in exactly one group, tried in this order:

- **dx7**: the preset names a DX7 oscillator (E20's Engine work).
- **A, within self-variation**: every failing metric is at most SELF_FACTOR (2) times what delugemu varies by itself
  (the calibration twin), or half the tolerance if that is larger. Free-running state (RNG-drawn oscillator phases,
  free LFOs, noise) the two sides never share.
- **B, note-edge timing**: the metrics beyond self-variation are only the release ratio, and the envelope at a note's
  edges: the envelope with EDGE_WINDOWS 10 ms windows on each side of every onset and note-off left out is within
  the tolerance (or twice self-variation). Needs the WAVs.
- **C1, timing-chaotic**: what remains beyond self-variation moves at least CHAOS_FACTOR (half) as much between the
  Engine's own two host window sizes as between the Engine and the Reference.
- **C2, unexplained**: the rest.

The groups are a reading aid for the local reports, not a verdict: every one of these presets stays failed (decision
#10). Names and numbers of factory presets stay out of the repo (decision #11): write groups.json next to the
factory results, under ~/.cache/deluge-engine/parity/.
"""

import collections
import json
import math
import sys
from pathlib import Path

from tools.parity import driver, metrics

SELF_FACTOR = 2.0
CHAOS_FACTOR = 0.5
EDGE_WINDOWS = 2
ORDER = ("dx7", "A", "B", "C1", "C2")
NAMES = {
    "dx7": "DX7 oscillator (waits on E20)",
    "A": "within self-variation",
    "B": "note-edge timing only",
    "C1": "timing-chaotic: the Engine moves as much between its own window sizes",
    "C2": "beyond self-variation, unexplained",
}


def num(v):
    return math.inf if v == "inf" else (0.0 if v is None else float(v))


def beyond(entry):
    """The failing metrics of a results.json entry that are beyond self-variation."""
    engine, calibration = entry.get("engine") or {}, entry.get("calibration") or {}
    failing = [m for m in metrics.METRICS if num(engine.get(m)) > metrics.TOLERANCES[m]]
    return failing, [m for m in failing
                     if num(engine.get(m)) > SELF_FACTOR * max(num(calibration.get(m)), metrics.TOLERANCES[m] / 2)]


def envelope_without_edges(ref, eng, lines):
    """The worst envelope difference with EDGE_WINDOWS windows around every onset and note-off left out."""
    worst = 0.0
    for r, e, note in zip(ref["notes"], eng["notes"], metrics.notes_of(lines)):
        off = (note.off_ms - note.on_ms) // 10
        keep = [i for i in range(min(len(r["envelope_db"]), len(e["envelope_db"])))
                if i > EDGE_WINDOWS and not off - EDGE_WINDOWS <= i <= off + EDGE_WINDOWS]
        v = metrics._masked_max([r["envelope_db"][i] for i in keep], [e["envelope_db"][i] for i in keep])
        worst = max(worst, v or 0.0)
    return worst


def classify(entry, lines=None, preset_text=""):
    """(group, the metrics that put it there) for one failed results.json entry. `lines` is its script (needed for
    group B's envelope check; without it the envelope counts as beyond), `preset_text` the preset file's text."""
    failing, rest = beyond(entry)
    if "dx7" in preset_text.lower():
        return "dx7", failing
    if not rest:
        return "A", failing
    edge = []
    wavs = entry.get("wavs") or {}
    if "envelope_db" in rest and lines and wavs.get("reference") and wavs.get("engine"):
        ref = metrics.analyse(wavs["reference"], lines)
        eng = metrics.analyse(wavs["engine"], lines, align_to=ref)
        allowed = max(metrics.TOLERANCES["envelope_db"],
                      SELF_FACTOR * num((entry.get("calibration") or {}).get("envelope_db")))
        if envelope_without_edges(ref, eng, lines) <= allowed:
            edge.append("envelope_db")
    if "release_ratio" in rest:
        edge.append("release_ratio")
    left = [m for m in rest if m not in edge]
    if not left:
        return "B", rest
    window, engine = entry.get("window") or {}, entry.get("engine") or {}
    if all(num(window.get(m)) >= CHAOS_FACTOR * num(engine.get(m)) for m in left):
        return "C1", left
    return "C2", left


def group(results, log=print):
    """{group: [(preset, metrics)]} for the failed entries of a results.json's "presets"."""
    out = collections.defaultdict(list)
    for entry in results:
        if entry.get("status") != "fail":
            continue
        path = Path(entry["card"]) / entry["preset"]
        text = path.read_text(errors="replace") if path.exists() else ""
        lines = driver.make_preset(path, entry["card"]).lines if path.exists() else None
        name, which = classify(entry, lines, text)
        out[name].append((entry["preset"], which))
    for name in ORDER:
        log(f"{name}: {len(out.get(name, []))} ({NAMES[name]})")
    return out


def main(argv=None):
    argv = sys.argv[1:] if argv is None else argv
    if len(argv) != 1:
        raise SystemExit("usage: python3 -m tools.parity.groups RESULTS.json")
    path = Path(argv[0])
    data = json.loads(path.read_text())
    groups = group(data.get("presets", []))
    summary = {name: len(groups.get(name, [])) for name in ORDER}
    (path.parent / "groups.json").write_text(json.dumps({"summary": summary, "groups": groups}, indent=1) + "\n")
    print(f"groups: {path.parent / 'groups.json'}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
