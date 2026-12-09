"""Spike #143, point 4: load a preset, save it unchanged with the firmware's writer, get the file out of the write
overlay, diff it, load the saved file, render both under the §9.1 script, and save the saved file again.

    python3 spike/edit/roundtrip.py [--card FOLDER] [PRESET ...]     (card paths; default: pack's GENERATIVE synths)
"""

import argparse
import json
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import common  # noqa: E402
from common import scripts  # noqa: E402
from tools.parity import metrics  # noqa: E402


START = 8820  # both renders take their play lines at this sample, so their histories match


def aligned(out, name, a, b):
    """Max |difference| (24-bit LSBs) of two renders lined up on their first note (the test port's sample stamp)."""
    def first_note(tag):
        log = (out / f"{name}.{tag}.log").read_text()
        return (int(re.search(r"sample_timer sample=(\d+)", log).group(1))
                - int(re.search(r"start sample: (\d+)", log).group(1)))
    xa = common.samples(out / f"{name}.{a}.wav")[2 * first_note(a):]
    xb = common.samples(out / f"{name}.{b}.wav")[2 * first_note(b):]
    return max((abs(x - y) for x, y in zip(xa, xb)), default=None)


def retrig_variant(card, rel):
    """A copy of `rel` with both oscillators' phase reset at note-on (retrigPhase 0), under SYNTHS/RETRIG/."""
    text = (card / rel).read_text()
    text = re.sub(r"<retrigPhase>[^<]*</retrigPhase>", "", text)
    text = re.sub(r"(<osc[12]>)", r"\1<retrigPhase>0</retrigPhase>", text)
    dst = card / "SYNTHS/RETRIG" / Path(rel).name
    dst.parent.mkdir(parents=True, exist_ok=True)
    dst.write_text(text)
    return str(dst.relative_to(card))


def one(card, rel, out):
    name = Path(rel).stem + (" RETRIG" if "/RETRIG/" in rel else "")
    saved1 = f"SYNTHS/EDIT/{name}.XML"
    host1 = card / saved1
    host1.parent.mkdir(parents=True, exist_ok=True)
    host2 = out / f"{name}.save2.XML"
    r = {"preset": rel}

    code, log = common.run(card, [f"load synth {rel}", f"edit save {saved1}", f"edit export {saved1} => {host1}",
                                  "wait 10"], out / f"{name}.save1.wav", "save1")
    if code != 0 or not host1.exists():
        r["error"] = "save1 failed"
        return r
    code, _ = common.run(card, [f"load synth {saved1}", f"edit save SYNTHS/EDIT2/{name}.XML",
                                f"edit export SYNTHS/EDIT2/{name}.XML => {host2}", "wait 10"],
                         out / f"{name}.save2.wav", "save2")
    if code != 0 or not host2.exists():
        r["error"] = "save2 failed"
        return r

    a, b = common.flatten(card / rel), common.flatten(host1)
    only_a, only_b, differ = common.flat_diff(a, b)
    r["orig_keys"], r["saved_keys"] = len(a), len(b)
    r["only_in_original"] = only_a
    r["only_in_saved"] = len(only_b)
    r["differ"] = {k: [a[k], b[k]] for k in differ}
    r["save2_identical"] = host1.read_bytes() == host2.read_bytes()

    # §9.1's script on the original and on the saved file, each twice: at START, and 37 ms later (the calibration
    # shift), so the difference can be held against the preset's own variation.
    lines = scripts.build("synth", rel)
    feats = {}
    for tag, path in (("orig", rel), ("saved", saved1)):
        for shift in (0, 1632):
            key = f"{tag}{'+37ms' if shift else ''}"
            wav = out / f"{name}.{key}.wav"
            code, _ = common.run(card, scripts.build("synth", path), wav, key, start_sample=START + shift)
            if code != 0:
                r["error"] = f"render {key} failed"
                return r
            feats[key] = metrics.analyse(str(wav), lines, align_to=feats.get("orig"))
    worst = lambda a, b: metrics.compare(feats[a], feats[b])["worst"]  # noqa: E731
    diff, self_o, self_s = worst("orig", "saved"), worst("orig", "orig+37ms"), worst("saved", "saved+37ms")
    r["metrics"] = {m: {"orig_vs_saved": diff[m], "self_variation": max(v for v in (self_o[m], self_s[m]) if v is not None)
                        if self_o[m] is not None or self_s[m] is not None else None} for m in metrics.METRICS}
    r["aligned_max_abs_diff"] = {"orig_vs_saved": aligned(out, name, "orig", "saved"),
                                 "orig_vs_orig+37ms": aligned(out, name, "orig", "orig+37ms")}
    r["over_tolerance"] = [m for m in metrics.over(diff)]
    r["over_tolerance_and_self_variation"] = [m for m in r["over_tolerance"]
                                              if r["metrics"][m]["self_variation"] is None
                                              or diff[m] > r["metrics"][m]["self_variation"]]
    return r


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--card", help="a card folder to copy (default firmware/pack)")
    ap.add_argument("--name", default="roundtrip")
    ap.add_argument("--retrig", action="store_true", help="also each preset with its oscillators' phase reset at note-on")
    ap.add_argument("presets", nargs="*")
    args = ap.parse_args()
    src = Path(args.card) if args.card else common.ROOT / "firmware/pack"
    card = common.make_card(f"card-{args.name}", src)
    presets = args.presets or sorted(str(p.relative_to(card)) for p in (card / "SYNTHS/GENERATIVE").glob("*.XML"))
    if args.retrig:
        presets = presets + [retrig_variant(card, rel) for rel in presets]
    out = common.SCRATCH / args.name
    out.mkdir(parents=True, exist_ok=True)
    results = []
    for rel in presets:
        r = one(card, rel, out)
        results.append(r)
        print(f"{Path(rel).stem}: save2_identical={r.get('save2_identical')} "
              f"aligned={r.get('aligned_max_abs_diff')} over_tolerance={r.get('over_tolerance')} beyond_self_variation={r.get('over_tolerance_and_self_variation')} "
              f"only_in_original={r.get('only_in_original')} differ={r.get('differ')} {r.get('error', '')}", flush=True)
    (out / "results.json").write_text(json.dumps(results, indent=1))
    print(f"results: {out / 'results.json'}")


if __name__ == "__main__":
    main()
