"""Does a render hold its Recipe's tempo? The beat-folded phase of a render, span by span (E28).

    python3 -m tools.parity.tempo_grid --result RESULT.json ENGINE.wav REFERENCE.wav [TWIN.wav] [--span 8]
    python3 -m tools.parity.tempo_grid --bpm 117 RENDER.wav ...
    python3 -m tools.parity.tempo_grid --restore --result RESULT.json ENGINE.wav REFERENCE.wav TWIN.wav

`--result` is the Engine's result file (`render --piece --result`): the Recipe's tempo and the Section starts.
`--restore` reads each WAV as Piece Parity's check 3 does (E29): a capture whose metadata (the JSON beside it, as the
Reference cache keeps them) records delugemu's dump losses gets them put back as silence first.

Each span's low band (two one-pole low-passes, 200 Hz: the kick and the bass) is turned into a 0.5 ms energy envelope
in dB and folded onto one beat of the Recipe's tempo at 44.1 kHz. A span's phase is the circular lag that best lines
its folded beat up with the first span's (of the same Section, with --result: a new Section changes the drum
pattern, so the folded beat changes shape). A render that holds the tempo keeps every span at 0 within the 0.5 ms
resolution; one that loses audio steps earlier where it lost it; one running slow tends to drift later span by span.

Limits: each span is held against its Section's first span, so a loss inside that first span moves the shape every
later span is held against and isn't seen (a 516-frame cut 1 s into a Section reads 0 throughout). And the lag only
means something between spans whose folded beat has the same shape: where the pattern changes inside a Section (an
Intro's first spans, a fill), 4 s spans can read a few ms off and come back. A measurement that reads 0 says the
render holds the grid against that first span, no more; one that doesn't points towards failing, not passing.

Measured this way (E28), the Engine holds the Recipe's tempo exactly, while delugemu's captures step earlier by a few
whole 128-frame rings at phrase boundaries: its SSIF dump loses frames the firmware rendered (piece_reference.py
records how many). Only pack/ (CC0) renders go into tests; factory numbers stay local (decision #11).
"""

import argparse
import json
import math
import sys
import wave
from array import array
from pathlib import Path

from tools.parity import piece_reference

RATE = 44100
LOWPASS_HZ = 200.0
RESOLUTION_S = 0.0005
FLOOR = 1e-12


def read_mono(path):
    """The mean of both channels of a 24- or 32-bit stereo WAV, full scale 1."""
    with wave.open(str(path), "rb") as w:
        width, channels, rate = w.getsampwidth(), w.getnchannels(), w.getframerate()
        raw = w.readframes(w.getnframes())
    if rate != RATE or channels != 2 or width not in (3, 4):
        raise ValueError(f"{path}: not 44.1 kHz stereo 24- or 32-bit")
    if width == 3:
        padded = bytearray(len(raw) // 3 * 4)
        padded[1::4], padded[2::4], padded[3::4] = raw[0::3], raw[1::3], raw[2::3]
        raw = bytes(padded)
    samples = array("i")
    samples.frombytes(raw)
    if sys.byteorder != "little":
        samples.byteswap()
    scale = 0.5 / float(1 << 31)
    return array("d", ((samples[i] + samples[i + 1]) * scale for i in range(0, len(samples), 2)))


def envelope(mono, rate=RATE, lowpass_hz=LOWPASS_HZ, resolution_s=RESOLUTION_S):
    """Mean power of the low-passed signal per `resolution_s` bin (bin k covers [k, k+1) * resolution_s)."""
    k = 1.0 - math.exp(-2.0 * math.pi * lowpass_hz / rate)
    y1 = y2 = acc = 0.0
    count = 0
    out = array("d")
    edge = 1
    next_end = int(round(resolution_s * rate))
    for i, v in enumerate(mono):
        y1 += k * (v - y1)
        y2 += k * (y1 - y2)
        acc += y2 * y2
        count += 1
        if i + 1 >= next_end:
            out.append(acc / count)
            acc, count = 0.0, 0
            edge += 1
            next_end = int(round(edge * resolution_s * rate))
    return out


def folded(env, start_s, end_s, period_s, resolution_s=RESOLUTION_S):
    """The span's envelope folded onto one period, in dB less its mean (a shape, not a level)."""
    bins = int(round(period_s / resolution_s))
    sums, counts = [0.0] * bins, [0] * bins
    for i in range(int(start_s / resolution_s), min(len(env), int(end_s / resolution_s))):
        b = int(((i * resolution_s) % period_s) / resolution_s) % bins
        sums[b] += env[i]
        counts[b] += 1
    db = [10.0 * math.log10(sums[b] / counts[b] + FLOOR) if counts[b] else 10.0 * math.log10(FLOOR)
          for b in range(bins)]
    mean = sum(db) / bins
    return [v - mean for v in db]


def circular_lag(p, q, resolution_s=RESOLUTION_S, max_ms=None):
    """The lag (ms) of q against p that correlates best: positive when q's beat sits later."""
    n = len(p)
    reach = n // 2 if max_ms is None else min(n // 2, int(round(max_ms / 1000.0 / resolution_s)))
    best = None
    for s in range(-reach, reach + 1):
        r = sum(p[j] * q[(j + s) % n] for j in range(n))
        if best is None or r > best[0]:
            best = (r, s)
    return best[1] * resolution_s * 1000.0


def spans(length_s, span_s, sections=()):
    """(section index, start, end) of whole spans; with `sections` (start times in seconds, the first 0) no span
    crosses a Section's start."""
    # A Section starting within one bin of 0 starts at 0 (the Engine's first starts 68 us in): no empty Section 0.
    bounds = sorted(set([0.0] + [float(s) for s in sections if RESOLUTION_S <= s < length_s])) + [length_s]
    out = []
    for i, (a, b) in enumerate(zip(bounds, bounds[1:])):
        t = a
        while t + span_s <= b + 1e-9:
            out.append((i, t, t + span_s))
            t += span_s
    return out


def phases(mono, bpm, span_s=8.0, sections=(), period_beats=1.0, max_ms=None, rate=RATE):
    """[(start, end, lag ms)] of every span against the first span of its Section (see the module docstring: a loss
    inside that first span isn't seen)."""
    period = 60.0 / bpm * period_beats
    env = envelope(mono, rate)
    length = len(env) * RESOLUTION_S
    out, first = [], {}
    for section, a, b in spans(length, span_s, sections):
        shape = folded(env, a, b, period)
        first.setdefault(section, shape)
        out.append((a, b, circular_lag(first[section], shape, max_ms=max_ms)))
    return out


def steps(lags, min_ms=2.0):
    """[(start of the span, change in ms)] where the lag moves by at least `min_ms` from the span before."""
    return [(b[0], b[2] - a[2]) for a, b in zip(lags, lags[1:]) if abs(b[2] - a[2]) >= min_ms]


def recipe_grid(result_path):
    """(tempo in BPM, Section start times in s) of an Engine result file (`render --piece --result`)."""
    with open(result_path) as f:
        result = json.load(f)
    return float(result["recipe"]["tempo"]), [s["time_s"] for s in result.get("sections", [])]


def restored(path, mono):
    """`mono` with the dump losses its capture's metadata (`path` with .json) records put back as silence (E29), and
    how many frames that was (0: none recorded, or no metadata)."""
    meta = Path(path).with_suffix(".json")
    lost = json.loads(meta.read_text()).get("dump_lost") if meta.exists() else None
    if not lost:
        return mono, 0
    return piece_reference.put_back(mono, piece_reference.lost_gaps(lost, RATE)), sum(f for _, f in lost)


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("wavs", nargs="+", help="renders of one Piece, each starting at its gen_start")
    p.add_argument("--result", help="an Engine result file: its Recipe's tempo, and spans don't cross its Sections")
    p.add_argument("--bpm", type=float, help="the Recipe's tempo (default: the result file's)")
    p.add_argument("--span", type=float, default=8.0, help="seconds per span (default 8)")
    p.add_argument("--period-beats", type=float, default=1.0, help="fold onto this many beats (default 1)")
    p.add_argument("--restore", action="store_true",
                   help="put back the dump losses each WAV's metadata (WAV path with .json) records (E29)")
    args = p.parse_args(argv)
    bpm, sections = recipe_grid(args.result) if args.result else (None, ())
    bpm = args.bpm or bpm
    if not bpm:
        p.error("give --bpm or --result")
    table = []
    for w in args.wavs:
        mono = read_mono(w)
        if args.restore:
            mono, frames = restored(w, mono)
            if frames:
                print(f"{w}: {frames} frames put back as silence (its dump's losses, E29)")
        table.append(phases(mono, bpm, args.span, sections, args.period_beats))
    print("span (s)      " + "  ".join(f"{w[-24:]:>24}" for w in args.wavs))
    for i, (a, b, _) in enumerate(table[0]):
        print(f"{a:6.1f}-{b:6.1f}  " + "  ".join(f"{t[i][2]:24.1f}" if i < len(t) else " " * 24 for t in table))
    for w, t in zip(args.wavs, table):
        found = steps(t)
        print(f"{w}: " + (", ".join(f"{d:+.1f} ms at {s:g} s" for s, d in found) if found else "no step"))


if __name__ == "__main__":
    main()
