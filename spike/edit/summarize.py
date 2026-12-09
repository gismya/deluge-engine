"""Markdown tables from live.py's and roundtrip.py's results.json (spike #143)."""

import json
import sys


def fmt(v):
    return "" if v is None else (f"{v:+.1f}" if isinstance(v, float) else str(v))


def live(path):
    r = json.load(open(path))
    print("| Scenario | Voices at the edit | Click (dB, baseline) | Level step 10 ms (dB) | Second note (dBFS) | Voices at end | In the saved file |")
    print("|---|---|---|---|---|---|---|")
    base_note = r.get("baseline", {}).get("second_note_dbfs")
    for name, v in r.items():
        if name == "baseline":
            print(f"| baseline | | | | {base_note} | {v.get('voices_at_end')} | |")
            continue
        es = [e for e in v.get("edits", []) if not e["result"].startswith(("lpfFrequency = ",))]
        if not es:
            print(f"| {name} | exit {v['exit']} | | | | | |")
            continue
        main = max(es, key=lambda e: e["click_db"])
        main = [e for e in es if e["at_s"] == 1.5][-1] if any(e["at_s"] == 1.5 for e in es) else main
        worst = max(es, key=lambda e: e["click_db"])
        click = f"{main['click_db']:+.1f} ({main['baseline']['click_db']:+.1f})"
        if worst is not main:
            click += f"; worst {worst['click_db']:+.1f} at {worst['at_s']} s"
        f = v.get("file_vs_baseline_save", {})
        changed = list(f.get("changed", {})) + [f"+{k}" for k in f.get("added", [])] + [f"-{k}" for k in f.get("removed", [])]
        changed = ", ".join(c.replace("/sound/", "").replace("defaultParams/", "") for c in changed[:3]) + (
            f" (+{len(changed) - 3})" if len(changed) > 3 else "")
        print(f"| {name} | {main['voices'][0]} → {main['voices'][1]} | {click} | {main['level_step_db']:+.1f} | "
              f"{v.get('second_note_dbfs')} | {v.get('voices_at_end')} | {changed or 'no change'} |")


def roundtrip(path):
    r = json.load(open(path))
    print("| Preset | Re-save identical | Only in original | Changed | Over tolerance (orig vs saved) | Beyond self-variation | Aligned max diff, orig vs saved / vs itself +37 ms (LSB) |")
    print("|---|---|---|---|---|---|---|")
    for x in r:
        name = x["preset"].split("/")[-1].replace(".XML", "") + (" (retrig)" if "/RETRIG/" in x["preset"] else "")
        diff = ", ".join(f"{k.replace('/sound/', '')}" for k in x.get("differ", {}))
        beyond = ", ".join(f"{m} {x['metrics'][m]['orig_vs_saved']:.2f} vs {x['metrics'][m]['self_variation']:.2f}"
                           for m in x.get("over_tolerance_and_self_variation", []))
        al = x.get("aligned_max_abs_diff", {})
        print(f"| {name} | {x.get('save2_identical')} | {', '.join(k.replace('/sound/', '') for k in x.get('only_in_original', []))} | "
              f"{diff} | {', '.join(x.get('over_tolerance', []))} | {beyond} | {al.get('orig_vs_saved')} / {al.get('orig_vs_orig+37ms')} |")


if __name__ == "__main__":
    (live if sys.argv[1] == "live" else roundtrip)(sys.argv[2])
