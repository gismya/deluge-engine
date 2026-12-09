"""Spike #143, points 1 and 2: edit a playing preset from host code and look for clicks and stuck voices.

Each scenario plays C3 from 0.5 s to 3.0 s (the edits land while it sounds), then C3 again from 3.5 to 4.5 s (a voice
made after the edits), then 3.5 s of tail. A baseline render does the same with no edit. The preset is then saved with
the firmware's writer and exported, so each edit can be found in the file.

    python3 spike/edit/live.py [--preset CARDPATH] [--only "NAME;NAME..."]
"""

import argparse
import json
import math
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import common  # noqa: E402

RATE = 44100
NOTE_ON, NOTE_OFF = "midi 9f 3c 64", "midi 8f 3c 40"  # C3 on MIDI follow's channel A
START = 8820

# name -> [(seconds into the play lines, edit line)]
SCENARIOS = {
    "baseline": [],
    "patched lpfFrequency open jump to low": [(1.5, "param lpfFrequency 0xC0000000")],
    "patched volumePostFX": [(1.5, "param volumePostFX 0x10000000")],
    "patched oscAVolume": [(1.5, "param oscAVolume 0x20000000")],
    "unpatched bass": [(1.5, "param bass 0x60000000")],
    "unpatched bitcrushAmount": [(1.5, "param bitcrushAmount 0x40000000")],
    "unpatched portamento": [(1.5, "param portamento 0x40000000")],
    "cable create+depth+delete": [(1.5, "cable lfo1 pitch 0x08000000"), (2.0, "cable lfo1 pitch 0x20000000"),
                                  (2.5, "cable lfo1 pitch 0")],
    "cable create kept": [(1.5, "cable envelope2 lpfFrequency 0x20000000")],
    "cable delete velocity->volume": [(1.5, "cable velocity volume 0")],
    "osc0 sine->saw": [(1.5, "osc 0 saw")],
    "osc0 ->square": [(1.5, "osc 0 square")],
    "osc0 ->wavetable": [(1.5, "osc 0 wavetable")],
    "osc0 ->sample": [(1.5, "osc 0 sample")],
    "osc1 ->dx7": [(1.5, "osc 1 dx7")],
    "synthmode fm": [(1.5, "synthmode fm")],
    "synthmode ringmod": [(1.5, "synthmode ringmod")],
    "unison 4": [(1.5, "unison 4")],
    "unison 1": [(1.5, "unison 1")],
    "lpfmode 24dB": [(1.5, "lpfmode 1")],
    "lpfmode svf band": [(1.5, "lpfmode 3")],
    "lpfmode off": [(1.5, "lpfmode 6")],
    "hpfmode ladder": [(1.5, "hpfmode 5")],
    "lfo1 type square": [(1.5, "lfotype 0 square")],
    "lfo2 type saw": [(1.5, "lfotype 1 saw")],
    "release then edit": [(1.5, "killvoices")],  # the cost of a kill on its own, for comparison
}


def stepped(param, start, end, steps, ms_each, at=1.5):
    """Host-paced: `steps` param edits `ms_each` apart, from just past `start` to `end` (as a dragged slider)."""
    return [(round(at + i * ms_each / 1000.0, 4),
             f"param {param} {hex((start + (end - start) * (i + 1) // steps) & 0xFFFFFFFF)}") for i in range(steps)]


VOLUME = 0x3851EB64  # volumePostFX of the pack presets these scenarios run on (GEN Sine Sub, GEN Ambient Drone 2)


MID = [(1.0, "param lpfFrequency 0x40000000")]  # off fully open first: opening and closing the filter is its own case


SCENARIOS.update({
    "patched lpfFrequency 1 knob step from open": [(1.5, "param lpfFrequency 0x7C000000")],
    "patched lpfFrequency mid jump to low": MID + [(1.5, "param lpfFrequency 0xC0000000")],
    "patched lpfFrequency mid 32 steps over 64 ms to low": MID + stepped("lpfFrequency", 0x40000000, -(1 << 30), 32, 2),
    "patched lpfFrequency mid 1 knob step": MID + [(1.5, "param lpfFrequency 0x3C000000")],
    "patched lpfFrequency live ramp 384 ticks": [(1.5, "ramp lpfFrequency 0xC0000000 384"), (2.5, "get lpfFrequency")],
    "volumePostFX 32 steps over 64 ms": stepped("volumePostFX", VOLUME, 0x10000000, 32, 2),
    "fastrelease alone": [(1.5, "fastrelease")],
    "synthmode fm 10 ms after fastrelease": [(1.5, "fastrelease"), (1.51, "synthmode fm")],
    "osc0 ->wavetable 10 ms after fastrelease": [(1.5, "fastrelease"), (1.51, "osc 0 wavetable")],
    "unison 4 10 ms after fastrelease": [(1.5, "fastrelease"), (1.51, "unison 4")],
})


def lines(preset, edits, save_to=None, export_to=None, end_s=8.0):
    t, out = 0.0, [f"load synth {preset}", "wait 500", "report sample", NOTE_ON]
    t = 0.5
    events = sorted(edits) + [(3.0, NOTE_OFF), (3.5, NOTE_ON), (4.5, NOTE_OFF)]
    for at, line in events:
        if at > t:
            out.append(f"wait {round((at - t) * 1000)}")
            t = at
        out.append(line if line.startswith("midi") else f"edit {line}")
    out.append(f"wait {round((end_s - t) * 1000)}")
    if save_to:
        out += [f"edit save {save_to}", f"edit export {save_to} => {export_to}"]
    return out


def mono(s):
    return [(s[i] + s[i + 1]) / 2.0 / (1 << 23) for i in range(0, len(s), 2)]


def db(x):
    return 20 * math.log10(x) if x > 0 else -999.0


def rms(x, a, b):
    seg = x[max(0, a):max(0, b)]
    return math.sqrt(sum(v * v for v in seg) / len(seg)) if seg else 0.0


def hf_peak(x, a, b):
    """Peak |second difference|: what a step or kink adds; a smooth signal has little."""
    a = max(2, a)
    return max((abs(x[n] - 2 * x[n - 1] + x[n - 2]) for n in range(a, min(b, len(x)))), default=0.0)


def at_edit(x, frame):
    """Around an edit at `frame`: the second-difference peak in the 6 ms after it against the larger of the 50 ms
    before (pre) and 50-100 ms after (post), and the level 10 ms after against 10 ms before."""
    w = int(0.006 * RATE)
    pre = hf_peak(x, frame - int(0.05 * RATE), frame)
    post = hf_peak(x, frame + int(0.05 * RATE), frame + int(0.1 * RATE))
    trans = hf_peak(x, frame, frame + w)
    lv_before, lv_after = rms(x, frame - 441, frame), rms(x, frame, frame + 441)
    return {"click_db": round(db(trans) - db(max(pre, post)), 2),
            "level_step_db": round(db(lv_after) - db(lv_before), 2),
            "level_before_dbfs": round(db(lv_before), 1)}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--preset", default="SYNTHS/GENERATIVE/GEN Sine Sub.XML")
    ap.add_argument("--card", help="card folder to copy (default firmware/pack)")
    ap.add_argument("--only")
    ap.add_argument("--end", type=float, default=8.0, help="seconds of render (the tail after the second note)")
    ap.add_argument("--name", default=None)
    args = ap.parse_args()
    tag = args.name or Path(args.preset).stem.replace(" ", "_")
    card = common.make_card(f"card-live-{tag}", Path(args.card) if args.card else common.ROOT / "firmware/pack")
    out = common.SCRATCH / f"live-{tag}"
    out.mkdir(parents=True, exist_ok=True)
    only = set(args.only.split(";")) if args.only else None
    results = {}
    base_x = None
    for name, edits in SCENARIOS.items():
        if only and name not in only and name != "baseline":
            continue
        fn = name.replace(" ", "_").replace(">", "").replace("+", "_")
        saved = f"SYNTHS/EDIT/{fn}.XML"
        host = out / f"{fn}.saved.XML"
        wav = out / f"{fn}.wav"
        code, log = common.run(card, lines(args.preset, edits, saved, host, args.end), wav, name, start_sample=START)
        r = {"exit": code, "edits": []}
        if code == 0:
            x = mono(common.samples(wav))
            if name == "baseline":
                base_x = x
            for m in re.finditer(r"edit at ([\d.]+) s \(voices (\d+) -> (\d+)\) (ok|FAILED): (.*)", log):
                at = float(m.group(1))
                if at == 0.0 or m.group(5).startswith(("saved", "exported")):
                    continue
                e = {"at_s": at, "voices": [int(m.group(2)), int(m.group(3))], "result": m.group(5)[:120]}
                e.update(at_edit(x, round(at * RATE)))
                if base_x is not None:
                    e["baseline"] = at_edit(base_x, round(at * RATE))
                r["edits"].append(e)
            r["voices_at_end"] = int(re.search(r"voices at end: (\d+)", log).group(1))
            r["tail_dbfs"] = round(db(rms(x, len(x) - 4410, len(x))), 1)
            r["second_note_dbfs"] = round(db(rms(x, int(3.6 * RATE), int(4.4 * RATE))), 1)
            r["peak_voices"] = int(re.search(r"peak_voices (\d+)", log).group(1))
            r["overruns"] = int(re.search(r"overruns (\d+)", log).group(1))
            if host.exists() and name != "baseline":
                base = common.flatten(out / "baseline.saved.XML")
                mine = common.flatten(host)
                a, b, d = common.flat_diff(base, mine)
                r["file_vs_baseline_save"] = {"removed": a, "added": b, "changed": {k: [base[k], mine[k]] for k in d}}
        results[name] = r
        print(json.dumps({name: r})[:600], flush=True)
    (out / "results.json").write_text(json.dumps(results, indent=1))
    print(f"results: {out / 'results.json'}")


if __name__ == "__main__":
    main()
