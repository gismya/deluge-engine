"""Piece Parity (spec §9.3): does the Engine play the same Piece as delugemu, at the same levels?

Per Piece (a genre and a Seed; entropy = the Seed, as `render --piece` sets it; rolled picks; 60 s), three renders:
- the Reference: `gen_emu.py capture`'s steps in delugemu (tools.parity.piece_reference, byte for byte the WAV
  `gen_emu.py capture` writes), which also keeps the entry's events and quick-saves the Recipe as it played;
- its calibration twin, the same with the entry 0.5 s of virtual time later;
- the Engine: `deluge-engine render --piece ... --events --recipe-file`.

The checks, each pass, fail or not run:
1. **The same Recipe.** The Engine's Recipe file (Engine::currentRecipeFile(), the firmware's writeRecipeFile()) and
   the Reference's quick save, parsed, have every field equal (genre and its version, tempo, key, scale, swing and
   its interval, the Seed, the macros, each Part's take, octave, biases and pick, each lane's pick, the variants);
   and the entry's sound events (gen_sound: each Part's and lane's source, path, voice mode, priority, arp,
   portamento, volume; gen_sound_level, gen_sound_transpose, gen_row_level, gen_sound_delay, gen_sound_missing) are
   the same lines on both sides.
2. **The same notes.** The Engine's WAV passes `gen_emu.py check` (run as it is, on a 32-bit copy of the WAV, its
   format) against the harness render of the same Recipe (`generator_render`, built from the firmware at the pinned
   commit): sound in the beat after every step where the harness starts a note. The Reference gets the same check;
   a Reference that fails it is reported (a check-2 failure is the Engine's only when the Reference passes).
3. **The same levels** (`levels()`, `compare()`), after aligning the Engine's file to the Reference's by their 10 ms
   energy envelopes (one every 1 ms, in dB, best Pearson correlation over ±ALIGN_MS), over the stretch both hold:
   whole-file RMS, RMS per 4 s window, octave bands from 40 Hz to 20 kHz over the whole file (Hann frames of
   FFT_SIZE, half overlap, both channels' power summed), and stereo balance (left over right energy, dB). Windows and
   bands are judged where either side is within DYNAMIC_RANGE_DB of the loudest window or band (either side).
   The twin against the Reference, aligned the same way, is the self-variation. `judge()`: a metric over its
   tolerance fails; self-variation above half a tolerance puts the Piece on the listening list (under the tolerance
   it makes it listen; over it, it stays failed, decision #10). No calibration: never pass.

A Piece's verdict is the worst of the three (pass < listen < not run < fail: a check that ran and
failed outranks one that didn't run, RANK). A check-1 or check-2 failure is an Engine
bug (the ticket's rule); a check-3 failure stays failed with its metrics. TOLERANCES are spec §9.3's starting ones:
never loosen one to pass (spec §9.5).

Everything here is local: it needs delugemu and the factory card. The report and results go to
~/.cache/deluge-engine/parity/pieces/, the blind listening pack to ~/.cache/deluge-engine/listening/pieces/; the
repo's parity/report.md gets the verdict counts only (decision #11). Nothing plays audio.
"""

import array
import collections
import concurrent.futures
import datetime
import hashlib
import itertools
import json
import math
import operator
import os
import re
import subprocess
import sys
import tempfile
import time
import wave
import xml.etree.ElementTree as ET
from dataclasses import dataclass, field
from pathlib import Path

from tools.parity import driver, dsp, firmware, procs, tier, wavfile
from tools.parity.piece_reference import FORMAT as WORKER_FORMAT, PLAY_AFTER_WATCH_S, event_text, garbled, lost_gaps, \
    put_back

SEEDS = (7, 12345)
SECONDS = 60.0
TWIN_DELAY_MS = 500  # spec §9.3: the calibration twin's entry, 0.5 s of virtual time later
RATE = dsp.RATE

# Spec §9.3, dB. "tail" (E18, song FX): the 4 s windows in the TAIL_S after a Drop or a Break starts, where the FX
# tail is most exposed; they are 4 s windows, held to the 4 s window's tolerance.
TOLERANCES = {"rms": 1.0, "window": 1.5, "band": 1.5, "balance": 1.0, "tail": 1.5}
METRICS = tuple(TOLERANCES)
LABELS = {"rms": "RMS (dB)", "window": "4 s window (dB)", "band": "octave band (dB)", "balance": "balance (dB)",
          "tail": "tail window (dB)"}
ENV_SPAN = RATE // 100  # 10 ms energy windows ...
ENV_HOP_MS = 1  # ... one every 1 ms
ENV_FLOOR_DB = -100.0  # envelope values below this count as this (silence doesn't steer the alignment)
ALIGN_MS = 50  # spec §9.3: ±50 ms
WINDOW_S = 4.0
MIN_WINDOW_S = 2.0  # a last window shorter than this isn't judged
TAIL_S = 8.0  # E18: the tail windows cover this much after a Drop or a Break starts (two 4 s windows)
FFT_SIZE = 8192
BAND_EDGES = tuple(40.0 * 2 ** k for k in range(9)) + (20000.0,)  # 40, 80 ... 10240, 20000 Hz: 9 octave bands
DYNAMIC_RANGE_DB = 40.0
SILENT_DB = -100.0

REPORT_ROOT = Path.home() / ".cache" / "deluge-engine" / "parity" / "pieces"
LISTEN_ROOT = Path.home() / ".cache" / "deluge-engine" / "listening" / "pieces"
CACHE_ROOT = driver.CACHE_ROOT
FACTORY_CARD = Path.home() / "source" / "delugemu-sd" / "sdcard"
# generator_render for check 2: the one tools/check.py's piece-parity step builds from the pinned firmware.
RENDER = driver.ROOT / "build" / "firmware-tests" / "spec" / "generator" / "generator_render"
CAPTURE_TIMEOUT_S = 900  # one capture: boot, entry, 60 s of audio (20-70 s of wall time), the save
ENGINE_TIMEOUT_S = 300
CHECK_TIMEOUT_S = 600
LISTEN_MAX = 10  # pairs of 60 s, worst first (disk: about 30 MB a pair)
LISTEN_RANDOM = 3
RANK = {"pass": 0, "listen": 1, "not run": 2, "fail": 3}  # a check that ran and failed outranks one that didn't run
SOUND_EVENTS = ("gen_sound", "gen_row_level")  # gen_sound, gen_sound_level/_transpose/_delay/_missing, gen_row_level


# ---- audio

@dataclass
class Audio:
    """A stereo render, full scale 1, with prefix sums of power (both channels) for O(1) window energies."""
    left: array.array
    right: array.array

    def __post_init__(self):
        self.n = len(self.left)
        self.pl = array.array("d", itertools.accumulate((v * v for v in self.left), initial=0.0))
        self.pr = array.array("d", itertools.accumulate((v * v for v in self.right), initial=0.0))

    def energy(self, a, b):
        a, b = max(0, min(a, self.n)), max(0, min(b, self.n))
        return self.pl[b] - self.pl[a], self.pr[b] - self.pr[a]


def read_audio(path):
    """An Audio of a 24-bit stereo WAV (both sides' format)."""
    with wave.open(str(path), "rb") as w:
        if w.getsampwidth() != 3 or w.getnchannels() != 2 or w.getframerate() != RATE:
            raise ValueError(f"{path}: not 44.1 kHz stereo 24-bit")
        raw = w.readframes(w.getnframes())
    padded = bytearray(len(raw) // 3 * 4)
    padded[1::4], padded[2::4], padded[3::4] = raw[0::3], raw[1::3], raw[2::3]
    samples = array.array("i")
    samples.frombytes(bytes(padded))
    if sys.byteorder != "little":
        samples.byteswap()
    scale = 1.0 / float(1 << 31)
    return Audio(array.array("d", (v * scale for v in samples[0::2])),
                 array.array("d", (v * scale for v in samples[1::2])))


def restore_dump_lost(audio, meta):
    """E29 (decision #17): a delugemu capture on the firmware's timeline. Its dump lost frames the firmware rendered
    (E28: the metadata's `dump_lost`); each goes back as that many frames of silence where it was lost
    (piece_reference.lost_gaps()), the file keeping its length. Returns (Audio, gaps [(first frame, frames)]); the
    audio as it is when nothing was lost or the capture predates the measurement."""
    lost = (meta or {}).get("dump_lost")
    if not lost:
        return audio, []
    gaps = lost_gaps(lost, RATE)
    return Audio(put_back(audio.left, gaps), put_back(audio.right, gaps)), gaps


def _windows_holding(start, frames, origin, end, span_s=WINDOW_S, total_s=None):
    """1-based numbers of the judged 4 s windows from `origin` (stopping at `end`; the TAIL_S after it with
    `total_s`) that hold any of [start, start + frames)."""
    w = int(span_s * RATE)
    stop = end if total_s is None else min(origin + int(total_s * RATE), end)
    out = []
    for k, s in enumerate(range(origin, stop, w)):
        e = min(s + w, stop)
        if e - s < MIN_WINDOW_S * RATE:
            break
        if start < e and start + frames > s:
            out.append(k + 1)
    return out


def envelope(audio):
    """dB of each channel-summed 10 ms window's mean square, one window every ENV_HOP_MS, floored at ENV_FLOOR_DB."""
    out = []
    hop = RATE * ENV_HOP_MS / 1000.0
    k = 0
    while True:
        a = int(round(k * hop))
        if a + ENV_SPAN > audio.n:
            return out
        el, er = audio.energy(a, a + ENV_SPAN)
        out.append(max(ENV_FLOOR_DB, dsp.db_power((el + er) / (2.0 * ENV_SPAN))))
        k += 1


def _pearson(a, b):
    n = len(a)
    if n < 2:
        return -1.0
    ma, mb = sum(a) / n, sum(b) / n
    da = [x - ma for x in a]
    db = [y - mb for y in b]
    num = sum(map(operator.mul, da, db))
    den = math.sqrt(sum(map(operator.mul, da, da)) * sum(map(operator.mul, db, db)))
    return num / den if den > 0 else -1.0


def align(ref_env, other_env, max_ms=ALIGN_MS):
    """The lag in ms (other's time = ref's time + lag) within ±max_ms whose envelopes correlate best, and that
    correlation. A tie keeps the smaller lag."""
    best = (-2.0, 0)
    for lag in sorted(range(-max_ms, max_ms + 1), key=abs):
        lo = max(0, -lag)
        hi = min(len(ref_env), len(other_env) - lag)
        r = _pearson(ref_env[lo:hi], other_env[lo + lag:hi + lag])
        if r > best[0] + 1e-12:
            best = (r, lag)
    return best[1], best[0]


def overlap(ref, other, lag_samples):
    """(ref start, other start, length) of the stretch both renders hold once other is moved by `lag_samples`."""
    r0 = max(0, -lag_samples)
    o0 = r0 + lag_samples
    return r0, o0, max(0, min(ref.n - r0, other.n - o0))


def band_powers(audio, a, n):
    """Power per octave band of BAND_EDGES over [a, a + n): Hann frames of FFT_SIZE, half overlap (one zero-padded
    frame if shorter), both channels' power summed, mean over frames."""
    frame = min(FFT_SIZE, n)
    if frame <= 0:
        return [0.0] * (len(BAND_EDGES) - 1)
    starts = list(range(a, a + n - frame + 1, FFT_SIZE // 2)) if n >= FFT_SIZE else [a]
    window = dsp.hann(frame)
    norm = FFT_SIZE * sum(w * w for w in window)
    total = [0.0] * (FFT_SIZE // 2 + 1)
    for s in starts:
        z = [complex(l * w, r * w) for l, r, w in zip(audio.left[s:s + frame], audio.right[s:s + frame], window)]
        z += [0j] * (FFT_SIZE - frame)
        power, _ = dsp.stereo_fft_powers(dsp.fft(z))
        total = list(map(operator.add, total, power))
    step = RATE / FFT_SIZE
    out = []
    for lo, hi in zip(BAND_EDGES, BAND_EDGES[1:]):
        k0, k1 = int(math.ceil(lo / step)), int(math.ceil(hi / step))
        out.append(2.0 * sum(total[k0:k1]) / (len(starts) * norm))
    return out


def levels(audio, a, n):
    """The level features of [a, a + n): whole-file RMS, per 4 s window, per octave band (all dB) and balance."""
    el, er = audio.energy(a, a + n)
    w = int(WINDOW_S * RATE)
    windows = []
    for s in range(a, a + n, w):
        e = min(s + w, a + n)
        if e - s < MIN_WINDOW_S * RATE:
            break
        wl, wr = audio.energy(s, e)
        windows.append(round(dsp.db_power((wl + wr) / (2.0 * (e - s))), 4))
    return {
        "rms": round(dsp.db_power((el + er) / (2.0 * max(1, n))), 4),
        "balance": round(10 * math.log10(el / er), 4) if el > 0 and er > 0 else None,
        "windows": windows,
        "bands": [round(dsp.db_power(p), 4) for p in band_powers(audio, a, n)],
    }


def _judged_max(ref, other):
    """The largest |difference| among the values where either side is within DYNAMIC_RANGE_DB of the loudest (either
    side) and above SILENT_DB; None if none is."""
    loud = max(ref + other, default=SILENT_DB)
    diffs = [abs(a - b) for a, b in zip(ref, other)
             if max(a, b) > SILENT_DB and max(a, b) >= loud - DYNAMIC_RANGE_DB]
    return round(max(diffs), 4) if diffs else None


def unjudged_over(ref, other, tolerance):
    """(index, |difference|) of the values _judged_max() leaves out (under the DYNAMIC_RANGE_DB floor or SILENT_DB on
    both sides) whose difference is over `tolerance`. Spec §9.3's table has no floor: these are listed for the
    report, never judged (the floor is a question for the user)."""
    loud = max(ref + other, default=SILENT_DB)
    return [(i, round(abs(a - b), 4)) for i, (a, b) in enumerate(zip(ref, other))
            if not (max(a, b) > SILENT_DB and max(a, b) >= loud - DYNAMIC_RANGE_DB) and abs(a - b) > tolerance]


def band_name(i):
    return f"{BAND_EDGES[i]:g}-{BAND_EDGES[i + 1]:g} Hz"


def _tail_pairs(details):
    """[(event, window index, Reference dB, other dB)] of a level_check's tail windows."""
    return [(e, j, a, b) for e in details.get("tail") or [] for j, (a, b) in enumerate(zip(e["reference"], e["other"]))]


def _tail_floor(details):
    """The level a tail window must reach on either side to be judged: DYNAMIC_RANGE_DB under the loudest 4 s or tail
    window (either side), and above SILENT_DB, as for the 4 s windows."""
    values = details["reference"]["windows"] + details["other"]["windows"]
    values += [v for _, _, a, b in _tail_pairs(details) for v in (a, b)]
    return max(max(values, default=SILENT_DB) - DYNAMIC_RANGE_DB, SILENT_DB)


def tail_metric(tail, details):
    """The tail windows' metric: the largest |difference| among the judged ones (None: none is)."""
    details = dict(details, tail=tail)
    floor = _tail_floor(details)
    diffs = [abs(a - b) for _, _, a, b in _tail_pairs(details) if max(a, b) > SILENT_DB and max(a, b) >= floor]
    return round(max(diffs), 4) if diffs else None


def unjudged_reasons(details):
    """Report lines for unjudged_over() among a level_check's windows, bands and tail windows."""
    a, b = details["reference"], details["other"]
    out = [f"not judged, under the {DYNAMIC_RANGE_DB:g} dB floor: 4 s window {i + 1} differs {d:g} dB "
           f"(> {TOLERANCES['window']:g})" for i, d in unjudged_over(a["windows"], b["windows"], TOLERANCES["window"])]
    out += [f"not judged, under the {DYNAMIC_RANGE_DB:g} dB floor: band {band_name(i)} differs {d:g} dB "
            f"(> {TOLERANCES['band']:g}; Reference {a['bands'][i]:g}, other {b['bands'][i]:g} dBFS)"
            for i, d in unjudged_over(a["bands"], b["bands"], TOLERANCES["band"])]
    if details.get("tail"):
        floor = _tail_floor(details)
        out += [f"not judged, under the {DYNAMIC_RANGE_DB:g} dB floor: tail window {j + 1} after the {e['kind']} at "
                f"{e['seconds']:g} s differs {round(abs(ra - ob), 4):g} dB (> {TOLERANCES['tail']:g})"
                for e, j, ra, ob in _tail_pairs(details)
                if not (max(ra, ob) > SILENT_DB and max(ra, ob) >= floor) and abs(ra - ob) > TOLERANCES["tail"]]
    return out


def compare(ref, other):
    """The metrics of spec §9.3's table between two level features: each a dB difference (None: not judged). The tail
    windows aren't level features: level_check() adds "tail"."""
    return {
        "rms": round(abs(ref["rms"] - other["rms"]), 4),
        "window": _judged_max(ref["windows"], other["windows"]),
        "band": _judged_max(ref["bands"], other["bands"]),
        "balance": (round(abs(ref["balance"] - other["balance"]), 4)
                    if ref["balance"] is not None and other["balance"] is not None else None),
        "tail": None,
    }


# ---- the tail windows (E18, song FX)

def tail_events(sections):
    """[(kind, seconds)] where the FX tail is most exposed, from the Engine's sections ({"name", "time_s"}, in Piece
    order): each Break's start ("break"), and each Drop ("drop": a Groove that starts after a Build, spec §9.1 of the
    generative spec)."""
    out = []
    for prev, cur in zip([None] + list(sections), sections):
        if cur["name"] == "BREAK":
            out.append(("break", cur["time_s"]))
        elif cur["name"] == "GROOVE" and prev is not None and prev["name"] == "BUILD":
            out.append(("drop", cur["time_s"]))
    return out


def result_tail_events(path):
    """tail_events() of an Engine result file (`render --piece --result`), [] if there is none. The Engine's sections
    are in its render's time (from gen_start, sample 0 of its WAV)."""
    path = Path(path) if path else None
    if path is None or not path.exists():
        return []
    return tail_events(json.loads(path.read_text()).get("sections") or [])


def tail_levels(audio, start, end):
    """dB of each 4 s window in the TAIL_S from `start`, stopping at `end`; a window shorter than MIN_WINDOW_S isn't
    judged."""
    out = []
    w = int(WINDOW_S * RATE)
    stop = min(start + int(TAIL_S * RATE), end)
    for s in range(start, stop, w):
        e = min(s + w, stop)
        if e - s < MIN_WINDOW_S * RATE:
            break
        wl, wr = audio.energy(s, e)
        out.append(round(dsp.db_power((wl + wr) / (2.0 * (e - s))), 4))
    return out


def level_check(ref, other, events=(), on="reference", gaps=(), other_gaps=()):
    """Aligns `other` to `ref` and compares their levels: (metrics, details). `events` ([(kind, seconds)]: Drops and
    Breaks) adds the tail windows, the TAIL_S after each (details["tail"], each event's time in the Reference's);
    `on` says whose time the events are in ("other": the Engine's own sections, moved by the alignment). `gaps` and
    `other_gaps` ([(first frame, frames)] in each file's own time: restore_dump_lost()) are silence put back:
    details["gaps"] names the windows holding each, every window still judged (E29)."""
    lag_ms, corr = align(envelope(ref), envelope(other))
    lag = int(round(lag_ms * RATE / 1000.0))
    r0, o0, n = overlap(ref, other, lag)
    a, b = levels(ref, r0, n), levels(other, o0, n)
    tail = []
    for kind, seconds in events:
        off = int(round(seconds * RATE)) - (o0 if on == "other" else r0)
        if not 0 <= off < n:
            continue
        rt, ot = tail_levels(ref, r0 + off, r0 + n), tail_levels(other, o0 + off, o0 + n)
        if rt:
            tail.append({"kind": kind, "seconds": round((r0 + off) / RATE, 3), "reference": rt, "other": ot})
    details = {"lag_ms": lag_ms, "correlation": round(corr, 4), "seconds": round(n / RATE, 3), "reference": a,
               "other": b, "at_edge": abs(lag_ms) == ALIGN_MS, "tail": tail,
               "gaps": gap_windows([("reference", g, f) for g, f in gaps]
                                   + [("other", g - lag, f) for g, f in other_gaps], r0, n, tail)}
    out = compare(a, b)
    out["tail"] = tail_metric(tail, details)
    return out, details


def gap_windows(gaps, r0, n, tail=()):
    """Which judged windows of a level_check hold each gap ([(side, first frame in the Reference's time, frames)]):
    [{"side", "seconds" (Reference time), "frames", "windows" (4 s windows, 1-based), "tail" ([kind, event seconds,
    tail window])}]."""
    out = []
    for side, start, frames in gaps:
        tails = [[e["kind"], e["seconds"], j]
                 for e in tail for j in _windows_holding(start, frames, int(round(e["seconds"] * RATE)), r0 + n,
                                                         total_s=TAIL_S)]
        out.append({"side": side, "seconds": round(start / RATE, 3), "frames": frames,
                    "windows": _windows_holding(start, frames, r0, r0 + n), "tail": tails})
    return out


def _numbers(values):
    return ", ".join(str(v) for v in values)


def gap_reasons(details, other="other"):
    """Report lines naming the windows that hold silence put back (E29): one line per side, every gap on it (the
    report keeps a check's first 12 reasons)."""
    sides = {}
    for g in details.get("gaps") or []:
        where = []
        if g["windows"]:
            where.append(f"4 s window{'s' if len(g['windows']) > 1 else ''} {_numbers(g['windows'])}")
        events = {}
        for kind, seconds, j in g["tail"]:
            events.setdefault((kind, seconds), []).append(j)
        where += [f"tail window{'s' if len(js) > 1 else ''} {_numbers(js)} after the {kind} at {seconds:g} s"
                  for (kind, seconds), js in events.items()]
        sides.setdefault(g["side"], []).append(f"{g['frames']} frames at {g['seconds']:g} s ("
                                               + ("in " + " and ".join(where) if where else "outside the judged windows")
                                               + ")")
    return [f"silence put back (E29): {'the Reference' if side == 'reference' else 'the ' + other}'s " + "; ".join(gs)
            for side, gs in sides.items()]


def over(worst, scale=1.0):
    return [m for m in METRICS if worst.get(m) is not None and worst[m] > scale * TOLERANCES[m]]


def fmt(v):
    return "-" if v is None else f"{v:.3g}"


def judge(engine, calibration=None):
    """Check 3's verdict from the Engine's metrics and the self-variation (the twin against the Reference): as
    metrics.judge() for presets. Returns (status, reasons)."""
    noisy = set(over(calibration, 0.5)) if calibration else set()
    failed = over(engine)
    reasons = [f"{m} {fmt(engine[m])} > {TOLERANCES[m]:g}"
               + (f" (fail; self-variation {fmt(calibration[m])} > {TOLERANCES[m] / 2:g}: listen too)"
                  if m in noisy else "") for m in failed]
    reasons += [f"self-variation {m} {fmt(calibration[m])} > {TOLERANCES[m] / 2:g}"
                for m in METRICS if m in noisy and m not in failed]
    if calibration is None:
        reasons.append("no calibration twin: self-variation unknown")
    status = "fail" if failed else "listen" if noisy or calibration is None else "pass"
    return status, reasons


# ---- check 1

def recipe_fields(text):
    """A Recipe file's fields as {"recipe.tempo": "11700", "part[SUB].sound": ..., "lane[kick].sound": ...,
    "variant[build].pick": ...}."""
    root = ET.fromstring(text.split("?>", 1)[1] if text.lstrip().startswith("<?xml") else text)
    fields = {f"recipe.{k}": v for k, v in root.attrib.items()}
    for child in root:
        attrs = dict(child.attrib)
        if child.tag in ("part", "lane"):
            name = attrs.pop("name", "?")
            label = f"{child.tag}[{name}]"
        elif child.tag == "variant":
            label = f"variant[{attrs.pop('set', '?')}]"
        else:
            label = child.tag
        fields.update({f"{label}.{k}": v for k, v in attrs.items()})
        fields.setdefault(f"{label}.present", "1")
    return fields


def recipe_diff(engine_text, reference_text):
    """Every field that differs between the two Recipe files: "field: Engine X, Reference Y" ("-" when absent)."""
    e, r = recipe_fields(engine_text), recipe_fields(reference_text)
    return [f"{k}: Engine {e.get(k, '-')}, Reference {r.get(k, '-')}" for k in sorted(set(e) | set(r))
            if e.get(k) != r.get(k)]


def sound_lines(events):
    """The entry's sound events (SOUND_EVENTS), stamps stripped, in order."""
    return [t for t in (event_text(e) for e in events) if t.startswith(SOUND_EVENTS)]


def sounds_diff(engine_events, reference_events):
    """The sound event lines one side has and the other hasn't (as many times as it has them more)."""
    e, r = collections.Counter(sound_lines(engine_events)), collections.Counter(sound_lines(reference_events))
    return ([f"Engine only: {line}" for line in sorted((e - r).elements())]
            + [f"Reference only: {line}" for line in sorted((r - e).elements())])


def engine_events(stderr):
    """The test events `render --piece --events` printed: "event T S.SSSS: text" lines."""
    return [line.split(" ", 2)[2] for line in stderr.splitlines() if line.startswith("event ") and line.count(" ") >= 2]


def check_recipe(engine_recipe, engine_evts, reference_meta):
    """Check 1: (status, reasons)."""
    if not engine_recipe or not reference_meta.get("recipe_file"):
        why = ("the Engine" if not engine_recipe
               else f"the Reference ({reference_meta.get('recipe_error') or 'its quick save'})")
        return "not run", ["no Recipe file from " + why]
    reasons = recipe_diff(engine_recipe, reference_meta["recipe_file"])
    sounds = sounds_diff(engine_evts, reference_meta.get("events", []))
    reasons += sounds
    cut = [e for e in reference_meta.get("events", []) if garbled(e)]
    if sounds and cut:
        reasons.append(f"{len(cut)} of the Reference's entry events came fused or cut off (delugemu's UDP bridge): "
                       "a line it lost reads as \"Engine only\"")
    if not sound_lines(reference_meta.get("events", [])):
        reasons.append("the Reference sent no sound events at its entry")
    return ("fail" if reasons else "pass"), reasons


# ---- check 2

def s32_copy(wav24, dest):
    """A 32-bit copy of a 24-bit WAV (the format gen_emu.py check reads): each sample's 3 bytes over a zero byte."""
    with wave.open(str(wav24), "rb") as w:
        raw = w.readframes(w.getnframes())
    padded = bytearray(len(raw) // 3 * 4)
    padded[1::4], padded[2::4], padded[3::4] = raw[0::3], raw[1::3], raw[2::3]
    with wave.open(str(dest), "wb") as w:
        w.setnchannels(2)
        w.setsampwidth(4)
        w.setframerate(RATE)
        w.writeframes(bytes(padded))


def check_notes(wav24, piece, render, scratch, fw=None):
    """Check 2: `gen_emu.py check` on the WAV against `render`. Returns (status, reasons)."""
    if not Path(render).exists():
        return "not run", [f"no generator_render at {render}"]
    Path(scratch).mkdir(parents=True, exist_ok=True)
    copy = Path(scratch) / (Path(wav24).stem + "-s32.wav")
    s32_copy(wav24, copy)
    cmd = [sys.executable, str(firmware.scripts_dir(fw) / "gen_emu.py"), "check", str(copy), "--genre", piece.genre,
           "--seed", str(piece.seed), "--entropy", str(piece.entropy), "--seconds", f"{piece.seconds:g}",
           "--render", str(render)]
    out = copy.with_suffix(".log")
    try:
        with open(out, "w") as fh:  # gen_emu.py logs to stdout
            code, _ = procs.run_bounded(cmd, timeout=CHECK_TIMEOUT_S, grace=5, stdout=fh, stderr=subprocess.STDOUT)
        text = out.read_text()
    finally:
        for f in (copy, out):
            if f.exists():
                os.remove(f)
    lines = [line.split("] ", 1)[-1].replace(str(copy), Path(wav24).name) for line in text.splitlines()]
    if code == 0:
        return "pass", [line for line in lines if line.startswith("ok ") or "WARNING" in line]
    bad = [line for line in lines if line.startswith(("BAD", "WARNING")) or "error" in line.lower()]
    return ("fail" if code == 1 else "not run"), bad or [f"gen_emu.py check exit {code}: " + " | ".join(lines[-3:])]


# ---- the set and the cache

@dataclass
class Piece:
    genre: str
    seed: int
    seconds: float = SECONDS
    # A pack Piece's Sound picks, ((kind "part" | "lane", index, card path), ...): the Engine renders it on pack/
    # with --pick, the Reference on the factory image with pack/'s files written to its clone. () rolls them.
    picks: tuple = ()

    @property
    def entropy(self):
        return self.seed  # render --piece's default (spec §6.1)

    @property
    def name(self):
        return f"{self.genre} seed {self.seed}" + (" pack" if self.picks else "")

    @property
    def stem(self):
        return f"{self.genre}-s{self.seed}-{self.seconds:g}s" + ("-pack" if self.picks else "")

    def files(self, fw=None):
        """[(card path, local file)] a pack Piece puts on the Reference's card: every file of pack/."""
        if not self.picks:
            return []
        pack = firmware.firmware_dir() / "pack" if fw is None else Path(fw) / "pack"
        return [(p.relative_to(pack).as_posix(), p) for p in sorted(pack.rglob("*"))
                if p.is_file() and p.suffix.upper() in (".XML", ".WAV")]

    def key(self, commit, card_id, delay_ms):
        fields = [commit, card_id, self.genre, self.seed, self.entropy, self.seconds, delay_ms, WORKER_FORMAT]
        if self.picks:
            h = hashlib.sha256()
            for card_path, local in self.files():
                h.update(card_path.encode() + b"\0" + hashlib.sha256(Path(local).read_bytes()).digest())
            fields += [[list(p) for p in self.picks], h.hexdigest()]
        return hashlib.sha256(json.dumps(fields).encode()).hexdigest()

    def ref_paths(self, cache_root, commit, delay_ms):
        base = Path(cache_root) / commit / "pieces" / f"{self.stem}-d{delay_ms}"
        return base.with_suffix(".wav"), base.with_suffix(".json")


def genres(fw=None):
    """Every genre the firmware lists (gen_emu.genre_names(): the playable ones, in its order)."""
    folder = str(firmware.scripts_dir(fw))
    if folder not in sys.path:
        sys.path.insert(0, folder)
    import gen_emu  # noqa: E402

    return gen_emu.genre_names()


def scale_names(fw=None):
    """The firmware's Scale enum in order, kebab case (gen_emu.scale_names()). gen_emu reads the types.h beside it, so
    `fw` (tools/check.py --firmware-dir) picks the checkout: the pin and generative's tip may differ (#123)."""
    folder = str(firmware.scripts_dir(fw))
    if folder not in sys.path:
        sys.path.insert(0, folder)
    import gen_emu  # noqa: E402

    return gen_emu.scale_names()


def cached(piece, cache_root, commit, card_id, delay_ms):
    wav, meta = piece.ref_paths(cache_root, commit, delay_ms)
    if not (wav.exists() and meta.exists()):
        return None
    info = json.loads(meta.read_text())
    if not info.get("ok") or info.get("key") != piece.key(commit, card_id, delay_ms) or info.get("cpu_direness_max"):
        return None
    if delay_ms == 0 and not info.get("recipe_file"):  # check 1 needs it: capture again
        return None
    if "dump_lost" not in info:  # captured before E28: check 3 needs the dump's losses (the audio comes out the same)
        return None
    return wav, info


def run_references(pieces, *, cache_root, commit, card_id, elf, fw, sd_image, delugemu, qemu, jobs, scratch, log):
    """Captures every uncached Reference and twin, `jobs` at once, each holding a parity slot. Returns how many it
    captured."""
    todo = [(p, d) for p in pieces for d in (0, TWIN_DELAY_MS) if cached(p, cache_root, commit, card_id, d) is None]
    if not todo:
        return 0
    log(f"reference: {len(todo)} captures to make in delugemu, {jobs} at once")
    slots = driver.slot_pool(fw)
    items = []
    for i, (p, d) in enumerate(todo):
        job_dir = Path(scratch) / f"cap{i}"
        job_dir.mkdir(parents=True, exist_ok=True)
        wav, meta = p.ref_paths(cache_root, commit, d)
        job = {"firmware_dir": str(fw), "elf": str(elf), "sd_image": str(sd_image), "delugemu": str(delugemu),
               "qemu": str(qemu), "genre": p.genre, "seed": p.seed, "entropy": p.entropy, "seconds": p.seconds,
               "entry_delay_ms": d, "key": p.key(commit, card_id, d), "wav": str(wav), "meta": str(meta),
               "picks": [list(x) for x in p.picks], "files": [[cp, str(local)] for cp, local in p.files(fw)],
               "scratch": str(job_dir), "deadline_s": CAPTURE_TIMEOUT_S}
        path = job_dir / "job.json"
        path.write_text(json.dumps(job, indent=1))
        items.append((p, d, path))

    def work(item):
        p, d, path = item
        t = time.monotonic()
        code = driver.run_held(path, path.parent / "worker.log", CAPTURE_TIMEOUT_S, take=slots.take, log=log,
                               run=lambda j, lp, dl: driver.run_worker(
                                   j, lp, dl, cmd=[sys.executable, "-m", "tools.parity.piece_reference", str(j)]))
        log(f"reference: {p.name}{' twin' if d else ''}: exit {code} in {time.monotonic() - t:.0f} s")
        return code

    with concurrent.futures.ThreadPoolExecutor(jobs) as pool:
        list(pool.map(work, items))
    return len(todo)


def run_engine(piece, engine, card, out_dir, card_cache=None):
    """`render --piece` with events and the Recipe file. Returns (exit code, stderr, wav, result json, recipe xml)."""
    out_dir.mkdir(parents=True, exist_ok=True)
    wav = out_dir / f"{piece.stem}-engine.wav"
    result = out_dir / f"{piece.stem}-engine.json"
    recipe = out_dir / f"{piece.stem}-engine.recipe.xml"
    cmd = [str(engine), "render", "--piece", "--card", str(card), "--genre", piece.genre, "--seed", str(piece.seed),
           "--length", f"{piece.seconds:g}", "--out", str(wav), "--result", str(result), "--recipe-file", str(recipe),
           "--events", "--audio", "null"]
    for kind, index, path in piece.picks:
        cmd += ["--pick", f"{kind}:{index}={path}"]
    if card_cache:
        cmd += ["--card-cache", str(card_cache)]
    code, err = procs.run_bounded(cmd, timeout=ENGINE_TIMEOUT_S, grace=5, capture=True)
    return code, err, wav, result, recipe


# ---- one Piece's verdict

@dataclass
class PieceResult:
    genre: str
    seed: int
    checks: dict = field(default_factory=dict)  # "recipe" | "notes" | "levels" -> {"status", "reasons"}
    reference_notes: dict = field(default_factory=dict)
    engine: dict = field(default_factory=dict)  # the level metrics, Engine against Reference
    calibration: dict = field(default_factory=dict)  # the twin against the Reference
    details: dict = field(default_factory=dict)
    wavs: dict = field(default_factory=dict)
    error: str = ""

    @property
    def name(self):
        return f"{self.genre} seed {self.seed}"

    @property
    def preset(self):  # tier.listening_pack's name for it
        return self.name

    @property
    def status(self):
        if self.error or not self.checks:
            return "not run"
        return max((c["status"] for c in self.checks.values()), key=RANK.__getitem__)

    def badness(self):
        if self.checks.get("recipe", {}).get("status") == "fail" or self.checks.get("notes", {}).get("status") == "fail":
            return math.inf
        ratios = [self.engine[m] / TOLERANCES[m] for m in METRICS if self.engine.get(m) is not None]
        return max(ratios, default=0.0)

    def summary(self):
        return {"genre": self.genre, "seed": self.seed, "status": self.status, "checks": self.checks,
                "reference_notes": self.reference_notes, "engine": self.engine, "calibration": self.calibration,
                "details": self.details, "error": self.error}


def analyse(piece, ref_wav, ref_meta, twin_wav, engine_wav, engine_recipe, engine_evts, render, scratch, fw=None,
            engine_result=None, twin_meta=None):
    """All three checks of one Piece from its renders (any of the twin's may be None). `engine_result`: the Engine's
    result file, whose sections place the tail windows (its Drops and Breaks; none: no tail window). Check 3 reads
    the Reference and the twin with the frames delugemu's dump lost put back as silence (restore_dump_lost(), from
    `ref_meta` and `twin_meta`); check 2 reads the WAVs as captured. Returns a PieceResult."""
    r = PieceResult(piece.genre, piece.seed)
    r.wavs = {"reference": str(ref_wav), "engine": str(engine_wav)}
    r.checks["recipe"] = dict(zip(("status", "reasons"), check_recipe(engine_recipe, engine_evts, ref_meta)))
    status, reasons = check_notes(engine_wav, piece, render, scratch, fw)
    ref_status, ref_reasons = check_notes(ref_wav, piece, render, scratch, fw)
    r.reference_notes = {"status": ref_status, "reasons": ref_reasons}
    if status == "fail" and ref_status != "pass":
        reasons = reasons + [f"the Reference fails gen_emu.py check too ({ref_status}): not the Engine's alone"]
    r.checks["notes"] = {"status": status, "reasons": reasons}
    ref, gaps = restore_dump_lost(read_audio(ref_wav), ref_meta)
    r.engine, r.details["engine"] = level_check(ref, read_audio(engine_wav), result_tail_events(engine_result),
                                                on="other", gaps=gaps)
    cal = None
    if twin_wav is not None:
        # The twin's tail windows at the Reference's times of the Engine's events (the same Recipe, check 1).
        events = [(e["kind"], e["seconds"]) for e in r.details["engine"]["tail"]]
        twin, twin_gaps = restore_dump_lost(read_audio(twin_wav), twin_meta)
        cal, r.details["calibration"] = level_check(ref, twin, events, gaps=gaps, other_gaps=twin_gaps)
        r.calibration = cal
    status, reasons = judge(r.engine, cal)
    reasons += unjudged_reasons(r.details["engine"])
    if r.details["engine"]["at_edge"]:
        reasons.append(f"alignment at the edge of ±{ALIGN_MS} ms: the files may sit further apart")
    line = dump_lost_reason(ref_meta)  # None: the capture lost nothing
    if line:
        reasons.append(line)
    reasons += gap_reasons(r.details["engine"])
    if twin_wav is not None:
        line = dump_lost_reason(twin_meta)
        if line:
            reasons.append("twin: " + line)
        reasons += ["twin vs Reference: " + line for line in gap_reasons(r.details["calibration"], other="twin")]
    r.checks["levels"] = {"status": status, "reasons": reasons}
    return r


def dump_lost_reason(meta):
    """What delugemu's dump lost of a capture's audio (E28) and that it went back as silence (E29); None if it lost
    nothing. A capture older than the measurement (no `dump_lost`, or None: an ELF without the sample timer) says
    so: nothing was put back."""
    lost = (meta or {}).get("dump_lost")
    if lost is None:
        return ("delugemu's dump losses not measured (a capture older than E28, or an ELF without "
                "AudioEngine::audioSampleTimer): nothing put back; the capture may run early after phrase boundaries")
    if not lost:
        return None
    total = sum(frames for _, frames in lost)
    places = ", ".join(f"{frames} at {seconds:g} s" for seconds, frames in lost[:8]) + (" ..." if len(lost) > 8 else "")
    return (f"delugemu's dump lost {total} frames ({total * 1000.0 / RATE:.1f} ms) the firmware rendered, in "
            f"{len(lost)} place{'s' if len(lost) != 1 else ''} (frames at about Piece time: {places}), put back as "
            "silence there before alignment (E28, E29)")


def dire_summary(meta):
    """Why a Reference was refused for cpuDireness, in Piece time, and what would make it runnable; None if it
    wasn't."""
    reads = meta.get("dire_reads") or []
    if not meta.get("cpu_direness_max") or not reads:
        return None
    first, last = reads[0][0] - PLAY_AFTER_WATCH_S, reads[-1][0] - PLAY_AFTER_WATCH_S
    text = (f"cpuDireness up to {meta['cpu_direness_max']} (spec §9.5 refuses it), above 0 in "
            f"{len(reads)} of {meta.get('direness_reads', '?')} reads, from about {first:.1f} s to {last:.1f} s of "
            "the Piece")
    if first >= 20:
        return text + (f". Runnable as a Piece of about {math.floor(first) - 1} s, or with a delugemu that "
                       "doesn't run dire")
    return text + (". Dire from early on: runnable only with more CPU in delugemu's emulation or a lighter firmware "
                   "(its CPU budget)")


def refusal(meta_path):
    """Why a capture's metadata has no usable Reference."""
    if not meta_path.exists():
        return "not captured"
    meta = json.loads(meta_path.read_text())
    return dire_summary(meta) or meta.get("error") or "unknown"


def _analyse_job(args):
    try:
        return analyse(*args)
    except Exception as error:  # noqa: BLE001 - reported as not run
        piece = args[0]
        r = PieceResult(piece.genre, piece.seed)
        r.error = f"analysis: {type(error).__name__}: {error}"
        return r


# ---- the report

def counts(results):
    """Verdict counts: overall and per check."""
    out = {"pieces": collections.Counter(r.status for r in results)}
    for check in ("recipe", "notes", "levels"):
        out[check] = collections.Counter(r.checks.get(check, {}).get("status", "not run") for r in results)
    return out


def _count_text(counter):
    return ", ".join(f"{counter.get(s, 0)} {s}" for s in ("pass", "fail", "listen", "not run"))


def seconds_text(v):
    """A Piece set's length for a report: one number, or the lengths of a set whose genres differ ("128/240")."""
    return "/".join(f"{s:g}" for s in v) if isinstance(v, (list, tuple)) else f"{v:g}"


def report(results, path, meta):
    """The local Markdown report: counts, a table per Piece (verdict per check, the level metrics, self-variation),
    then the reasons, worst first. Factory content: never inside the repo."""
    path = Path(path)
    if path.resolve().is_relative_to(driver.ROOT.resolve()):
        raise RuntimeError(f"the Piece report names factory sounds: never inside the repo ({path})")
    c = counts(results)
    lines = [f"# Piece Parity report (spec §9.3)", "",
             f"Written {datetime.date.today().isoformat()} by `python3 -m tools.parity pieces`. Firmware: "
             f"`{meta.get('firmware_commit', '?')}`. {len(results)} Pieces: {meta.get('genres', '?')} genres x Seeds "
             f"{', '.join(str(s) for s in meta.get('seeds', SEEDS))}, {seconds_text(meta.get('seconds', SECONDS))} s, rolled "
             "picks, the plain factory card.", "",
             f"Status: {_count_text(c['pieces'])}.", "",
             f"Check 1 (same Recipe): {_count_text(c['recipe'])}. Check 2 (same notes): {_count_text(c['notes'])}. "
             f"Check 3 (same levels): {_count_text(c['levels'])}.", "",
             "Tolerances (spec §9.3's starting ones; never loosened to pass, spec §9.5): "
             + ", ".join(f"{LABELS[m]} {TOLERANCES[m]:g}" for m in METRICS) + ".", "",
             "| Piece | Status | 1 Recipe | 2 notes | 3 levels | " + " | ".join(LABELS[m] for m in METRICS)
             + " | Self-var. | Lag (ms) |",
             "|---|---|---|---|---|" + "---|" * len(METRICS) + "---|---|"]
    for r in sorted(results, key=lambda r: (r.genre, r.seed)):
        cells = [(f"**{fmt(r.engine.get(m))}**" if r.engine.get(m) is not None and r.engine[m] > TOLERANCES[m]
                  else fmt(r.engine.get(m))) for m in METRICS]
        noisy = ", ".join(m for m in over(r.calibration, 0.5)) if r.calibration else "?"
        lag = r.details.get("engine", {}).get("lag_ms")
        lines.append(f"| {r.name} | {r.status} | " + " | ".join(r.checks.get(k, {}).get("status", "not run")
                                                               for k in ("recipe", "notes", "levels"))
                     + " | " + " | ".join(cells) + f" | {noisy or '-'} | {'-' if lag is None else lag} |")
    tails = [r for r in results if r.details.get("engine", {}).get("tail")]
    if tails:
        lines += ["", f"## Tail windows (E18): the {TAIL_S:g} s after each Drop or Break starts", "",
                  "Each 4 s window's level (dBFS), Reference / Engine / twin, at the Engine's Drops and Breaks moved to "
                  "the Reference's time by the alignment.", ""]
        for r in tails:
            twin = {e["seconds"]: e for e in r.details.get("calibration", {}).get("tail") or []}
            for e in r.details["engine"]["tail"]:
                cells = [f"{a:.2f} / {b:.2f}" + (f" / {twin[e['seconds']]['other'][j]:.2f}" if e["seconds"] in twin
                                             and j < len(twin[e["seconds"]]["other"]) else "")
                         for j, (a, b) in enumerate(zip(e["reference"], e["other"]))]
                lines.append(f"- **{r.name}**, {e['kind']} at {e['seconds']:g} s: " + "; ".join(cells))
    lines += ["", "## Reasons, worst first", ""]
    for r in sorted(results, key=lambda r: (-RANK[r.status], -r.badness(), r.name)):
        # A passing Piece is listed only for its reasons (the "not judged" lines under the floor: the one case where
        # the floor changes a verdict, decisions #15).
        if r.status == "pass" and not any(c.get("reasons") for c in r.checks.values()):
            continue
        lines.append(f"- **{r.name}** ({r.status})" + (f": {r.error}" if r.error else ""))
        for check in ("recipe", "notes", "levels"):
            for reason in r.checks.get(check, {}).get("reasons", [])[:12]:
                lines.append(f"  - check {('recipe', 'notes', 'levels').index(check) + 1}: {reason}")
        if r.reference_notes.get("status") not in (None, "pass"):
            lines.append(f"  - the Reference's own gen_emu.py check: {r.reference_notes['status']}: "
                         + "; ".join(r.reference_notes.get("reasons", [])[:3]))
    lines += ["", "## Notes", ""] + [f"- {n}" for n in meta.get("notes", [])]
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("\n".join(lines) + "\n")
    return path


def write_results(results, path, meta):
    Path(path).write_text(json.dumps({"meta": meta, "pieces": [r.summary() for r in results]}, indent=1) + "\n")


REPORT_BEGIN = "<!-- pieces: written by python3 -m tools.parity pieces -->"
REPORT_END = "<!-- /pieces -->"


def summary_lines(path=REPORT_ROOT / "results.json"):
    """Lines for the committed parity/report.md: the local Piece tier's counts per verdict and per check, [] if it
    hasn't run. Never a sound's name or a number per Piece (decision #11, AGENTS.md)."""
    path = Path(path)
    if not path.exists():
        return []
    data = json.loads(path.read_text())
    pieces = [PieceResult(p["genre"], p["seed"], checks=p.get("checks", {}), error=p.get("error", ""))
              for p in data.get("pieces", [])]
    meta = data.get("meta") or {}
    c = counts(pieces)
    commit = (meta.get("firmware_commit") or "unknown")[:9]
    return [f"Piece tier (spec §9.3), run locally on the factory card (its report stays out of the repo): "
            f"{len(pieces)} Pieces ({meta.get('genres', '?')} genres x {len(meta.get('seeds', SEEDS))} Seeds, "
            f"{seconds_text(meta.get('seconds', SECONDS))} s): {_count_text(c['pieces'])}; check 1 (Recipe) "
            f"{_count_text(c['recipe'])}; check 2 (notes) {_count_text(c['notes'])}; check 3 (levels) "
            f"{_count_text(c['levels'])}; firmware {commit}."]


def previous_lines(text):
    """The lines of the Pieces block in a report's text (before it was rewritten), [] if it has none."""
    if REPORT_BEGIN not in text or REPORT_END not in text:
        return []
    block = text.split(REPORT_BEGIN, 1)[1].split(REPORT_END, 1)[0]
    return [line[2:] for line in block.splitlines() if line.startswith("- ")]


def update_repo_report(path, lines):
    """Puts `lines` between REPORT_BEGIN and REPORT_END at the end of the committed report (replacing what was
    there)."""
    tier.update_section(path, REPORT_BEGIN, REPORT_END, "Pieces", [f"- {line}" for line in lines])


# ---- the run

def run(pieces, *, engine, jobs, sd_image=driver.SD_IMAGE, delugemu=driver.DELUGEMU, qemu=driver.QEMU,
        cache_root=CACHE_ROOT, card=FACTORY_CARD, render=RENDER, card_cache=None, name="pieces", listen=True,
        keep_engine=False, log=print):
    """Every Piece: References (cached), the Engine, the three checks, the report, results.json and the listening
    pack. Returns the PieceResults."""
    fw = firmware.firmware_dir()
    commit = firmware.commit(fw)
    elf = firmware.build_elf(cache_root, fw, log=log)
    card_id = driver.card_identity(sd_image)
    folder = REPORT_ROOT if name == "pieces" else REPORT_ROOT.parent / name
    renders = folder / "renders"
    with tempfile.TemporaryDirectory(prefix="pieces-") as scratch:
        t0 = time.monotonic()
        made = run_references(pieces, cache_root=cache_root, commit=commit, card_id=card_id, elf=elf, fw=fw,
                              sd_image=sd_image, delugemu=delugemu, qemu=qemu, jobs=jobs, scratch=scratch, log=log)
        ref_s = time.monotonic() - t0
        jobs_in = []
        results = []
        twin_errors = {}
        t0 = time.monotonic()
        for p in pieces:
            ref = cached(p, cache_root, commit, card_id, 0)
            twin = cached(p, cache_root, commit, card_id, TWIN_DELAY_MS)
            if ref is None:
                r = PieceResult(p.genre, p.seed)
                _, meta_path = p.ref_paths(cache_root, commit, 0)
                r.error = f"no Reference: {refusal(meta_path)}"
                results.append(r)
                continue
            code, err, wav, _result, recipe = run_engine(p, engine, fw / "pack" if p.picks else card, renders,
                                                         card_cache)
            if code != 0 or not wav.exists():
                r = PieceResult(p.genre, p.seed)
                r.error = f"Engine render exit {code}: " + " | ".join(err.strip().splitlines()[-3:])
                results.append(r)
                continue
            if twin is None:
                _, twin_meta = p.ref_paths(cache_root, commit, TWIN_DELAY_MS)
                twin_errors[p.name] = refusal(twin_meta)
            jobs_in.append((p, ref[0], ref[1], twin[0] if twin else None, wav,
                            recipe.read_text() if recipe.exists() else "", engine_events(err), render,
                            str(Path(scratch) / "check"), fw, _result, twin[1] if twin else None))
        engine_s = time.monotonic() - t0
        t0 = time.monotonic()
        with concurrent.futures.ProcessPoolExecutor(max(1, min(jobs, 4))) as pool:
            for r in pool.map(_analyse_job, jobs_in):
                if r.name in twin_errors and "levels" in r.checks:
                    r.checks["levels"]["reasons"].append(f"the twin was refused: {twin_errors[r.name]}")
                log(f"piece: {r.name}: {r.status} ("
                    + ", ".join(f"{k} {v['status']}" for k, v in r.checks.items()) + ")")
                results.append(r)
        analyse_s = time.monotonic() - t0
    results.sort(key=lambda r: (r.genre, r.seed))
    lengths = sorted({p.seconds for p in pieces}) or [SECONDS]  # one number, or a list when genres differ (E18)
    meta = {"firmware_commit": commit, "genres": len({p.genre for p in pieces}),
            "seeds": sorted({p.seed for p in pieces}),
            "seconds": lengths[0] if len(lengths) == 1 else lengths,
            "references_captured": made, "wall_seconds": {"references": round(ref_s), "engine": round(engine_s),
                                                          "analysis": round(analyse_s)},
            "render": str(render), "notes": NOTES}
    folder.mkdir(parents=True, exist_ok=True)
    write_results(results, folder / "results.json", meta)
    path = report(results, folder / "report.md", meta)
    log(f"report: {path}")
    if listen:
        from tools.parity import tier  # noqa: E402 - tier is heavy only for this

        dest = LISTEN_ROOT if name == "pieces" else LISTEN_ROOT.parent / name
        pairs = tier.listening_pack(results, dest, max_pairs=LISTEN_MAX, extra=LISTEN_RANDOM)
        log(f"listening pack: {pairs} blind pairs in {dest} (key.json says which is which)")
    if not keep_engine:
        for r in results:
            wav = Path(r.wavs.get("engine", "")) if r.wavs.get("engine") else None
            if wav and wav.exists():
                os.remove(wav)
    return results


NOTES = [
    "The Reference is `gen_emu.py capture`'s steps run by tools/parity/piece_reference.py: for one "
    "factory-card Piece (10 s) its WAV was byte for byte the one `gen_emu.py capture` writes with the same arguments. It also keeps the entry's "
    "events, reads cpuDireness after every 100 ms step (a Reference above 0 is refused) and quick-saves the Recipe "
    "once the audio is in.",
    "Entropy is the Seed on both sides (`render --piece`'s default; gen_emu.py capture is given --entropy).",
    "The calibration twin enters Perform 0.5 s of virtual time later; its PLAY moves with it.",
    "Check 2 reads the Engine's WAV through a 32-bit copy (gen_emu.py check reads only its own capture format).",
    "Check 3's metric cells are the Engine against the Reference; Self-var. lists the metrics where the twin is "
    "more than half a tolerance from the Reference; Lag is the Engine's alignment to the Reference.",
    "delugemu's SSIF dump loses whole 128-frame rings the firmware rendered, a few at Perform's phrase boundaries "
    "(E28): the capture runs early by them while the Engine holds the Recipe's tempo. The worker records each loss, "
    "and check 3 puts it back as that much silence where it was lost, in the Reference and in the twin, before "
    "alignment and metrics (E29, decision #17). Every window is still judged and the tolerances and the ±50 ms "
    "alignment are unchanged; the reasons name each window that holds put-back silence. The stored WAVs are the "
    "captures as they came (`python3 -m tools.parity.tempo_grid --restore` reads them as check 3 does).",
]


# ---- the pack Piece: stored as numbers, checked in CI without delugemu

# tests/piece's genre and picks. 30 s: at 60 s the Reference ran dire around 32.5 s of the Piece (Seeds 7 and 12345,
# cpuDireness up to 5 for 0.1-0.6 s), which spec §9.5 refuses.
PACK_GENRE, PACK_SEED, PACK_SECONDS = "techno-dub", 7, 30.0
# A CC0 pack/ Sound pick for every Part and lane of the genre's roster (tests/piece/test_piece.py's PICKS).
PACK_PICKS = (
    ("part", 1, "SYNTHS/GENERATIVE/GEN Dub Sub.XML"),
    ("part", 2, "SYNTHS/GENERATIVE/GEN Echo Chord Dry.XML"),
    ("part", 3, "SYNTHS/GENERATIVE/GEN Dark FM Pad High.XML"),
    ("lane", 0, "SAMPLES/DRUMS/Kick/Psy/GEN PSYKICK-Radar.wav"),
    ("lane", 1, "SAMPLES/DRUMS/Snare/Dub/GEN DDD1 Snare wet.wav"),
    ("lane", 3, "SAMPLES/DRUMS/Block/GEN Wood 1.wav"),
    ("lane", 4, "SAMPLES/DRUMS/Other/GEN Ping 1.wav"),
    ("lane", 5, "SAMPLES/DRUMS/Ride/GEN Ride 1.wav"),
    ("lane", 7, "SAMPLES/DRUMS/Ride/GEN Ride 2.wav"),
    ("lane", 8, "SAMPLES/DRUMS/Other/GEN Mallet 1.wav"),
    ("lane", 10, "SAMPLES/DRUMS/Other/GEN Mallet 2.wav"),
    ("lane", 11, "SAMPLES/FX/Riser/GEN Riser 1.wav"),
    ("lane", 12, "SYNTHS/GENERATIVE/FX/GEN Fall.XML"),
    ("lane", 13, "SYNTHS/GENERATIVE/FX/GEN Impact Boom.XML"),
)
PACK_PIECE = Piece(PACK_GENRE, PACK_SEED, PACK_SECONDS, PACK_PICKS)
PACK_STORED = driver.ROOT / "parity" / "references" / "pieces" / f"pack-{PACK_GENRE}-s{PACK_SEED}.json"
STORED_FORMAT = 1
SIGNIFICANT = 4  # digits a stored metric keeps; the gate compares at this rounding
CARD_PATH = re.compile(r"(?:SAMPLES|SYNTHS|KITS)/[^\"|\n]*?\.(?:wav|WAV|XML|xml)")


def card_paths(text):
    return set(CARD_PATH.findall(text))


def rounded(v):
    return None if v is None else float(f"{v:.{SIGNIFICANT}g}")


IDENTITY_CHECKS = ("recipe", "notes")  # checks 1 and 2: a fail is never stored, and is always a regression


def stored_entry(result, piece, ref_meta, commit, fw=None):
    """The pack Piece's Reference as numbers (and its Recipe and sound events, which name pack/ files only): what
    `stored_check` holds a later Engine render against. Raises if it would name a file pack/ hasn't."""
    pack = (firmware.firmware_dir() if fw is None else Path(fw)) / "pack"
    sounds = sound_lines(ref_meta.get("events", []))
    named = card_paths(ref_meta["recipe_file"]) | card_paths("\n".join(sounds))
    foreign = sorted(p for p in named if not (pack / p).exists())
    if foreign:
        raise RuntimeError("the stored pack Piece would name files pack/ hasn't (factory content): "
                           + ", ".join(foreign))
    details = result.details["engine"]
    return {
        "format": STORED_FORMAT, "firmware_commit": commit, "genre": piece.genre, "seed": piece.seed,
        "entropy": piece.entropy, "seconds": piece.seconds, "picks": [list(p) for p in piece.picks],
        "checks": {k: v["status"] for k, v in result.checks.items()},
        "recipe_file": ref_meta["recipe_file"], "sound_lines": sounds,
        "lag_ms": details["lag_ms"], "seconds_judged": details["seconds"], "reference": details["reference"],
        "tail": [{k: e[k] for k in ("kind", "seconds", "reference")} for e in details.get("tail") or []],
        "calibration": {k: rounded(v) for k, v in result.calibration.items()} if result.calibration else None,
        "engine": {k: rounded(v) for k, v in result.engine.items()},
        "dump_lost": ref_meta.get("dump_lost"),  # E28: None in a Reference captured before the measurement
    }


def write_stored(entry, path=PACK_STORED):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    text = json.dumps(entry, indent=1)
    path.write_text(text + "\n")
    return path


def stored_check(engine, out_dir, path=PACK_STORED, card_cache=None, fw=None, render=None):
    """The pack Piece in CI (no delugemu): the Engine renders it and is held against the stored Reference. Check 1:
    its Recipe file and sound events against the stored ones. Check 3: its level features at the stored alignment
    against the stored Reference's, judged with the stored self-variation. Check 2 runs only with a generator_render
    (`render`). Returns (PieceResult, regressions): a regression is a check worse than stored (a check stored as pass
    that doesn't pass now, whether it fails or doesn't run: check 2 without `render` doesn't), a check that ran when
    stored and doesn't now, a check 1 or 2 that fails (stored as fail or not: a different Recipe or different notes
    is never a known failure), or a level metric over tolerance that was not, or larger than stored."""
    stored = json.loads(Path(path).read_text())
    piece = Piece(stored["genre"], stored["seed"], stored["seconds"], tuple(tuple(p) for p in stored["picks"]))
    fw = firmware.firmware_dir() if fw is None else Path(fw)
    r = PieceResult(piece.genre, piece.seed)
    code, err, wav, _result, recipe = run_engine(piece, engine, fw / "pack", Path(out_dir), card_cache)
    if code != 0 or not wav.exists():
        r.error = f"Engine render exit {code}: " + " | ".join(err.strip().splitlines()[-3:])
        return r, [r.error]
    r.wavs = {"engine": str(wav)}
    meta = {"recipe_file": stored["recipe_file"], "events": stored["sound_lines"]}
    r.checks["recipe"] = dict(zip(("status", "reasons"),
                                  check_recipe(recipe.read_text() if recipe.exists() else "", engine_events(err),
                                               meta)))
    if render:
        r.checks["notes"] = dict(zip(("status", "reasons"), check_notes(wav, piece, render, out_dir, fw)))
    audio = read_audio(wav)
    lag = int(round(stored["lag_ms"] * RATE / 1000.0))
    o0 = max(0, -lag) + lag
    n = int(round(stored["seconds_judged"] * RATE))
    if o0 + n > audio.n:
        r.error = f"the Engine's render is {audio.n} frames, shorter than the stored alignment needs ({o0 + n})"
        return r, [r.error]
    engine_levels = levels(audio, o0, n)
    r.engine = compare(stored["reference"], engine_levels)
    # The tail windows (E18) at the stored Reference's Drops and Breaks; a Piece stored with none has none.
    r0 = max(0, -lag)
    tail = []
    for e in stored.get("tail") or []:
        start = o0 + int(round(e["seconds"] * RATE)) - r0
        tail.append(dict(e, other=tail_levels(audio, start, o0 + n)))
    r.details["engine"] = {"lag_ms": stored["lag_ms"], "reference": stored["reference"], "other": engine_levels,
                           "tail": tail}
    r.engine["tail"] = tail_metric(tail, r.details["engine"])
    r.calibration = stored["calibration"] or {}
    status, reasons = judge(r.engine, stored["calibration"])
    # The stored levels are the Reference's with its losses put back (E29): name the windows holding them.
    line = dump_lost_reason(stored)  # None: the stored Reference lost nothing
    if line:
        reasons.append(line)
    gaps = [("reference", g, f) for g, f in lost_gaps(stored.get("dump_lost") or [], RATE)]
    reasons += gap_reasons({"gaps": gap_windows(gaps, r0, n, tail)})
    r.checks["levels"] = {"status": status, "reasons": reasons}
    regressions = []
    for n_check, check in enumerate(("recipe", "notes", "levels"), 1):
        now = r.checks.get(check, {}).get("status", "not run")
        before = stored["checks"].get(check, "not run")
        if (RANK[now] > RANK.get(before, RANK["not run"]) or (now == "not run" and before != "not run")
                or (check in IDENTITY_CHECKS and now == "fail")):
            why = r.checks.get(check, {}).get("reasons") or (["no generator_render given"] if check == "notes"
                                                             else [])
            regressions.append(f"check {n_check} is {now}, stored {before}: " + "; ".join(why[:6]))
    for m in over(r.engine):
        was = stored["engine"].get(m)
        if was is None or was <= TOLERANCES[m] or rounded(r.engine[m]) > was:
            regressions.append(f"{m} {fmt(r.engine[m])} > {TOLERANCES[m]:g} (stored {fmt(was)})")
    for m in over(stored["engine"]):  # as tier.worse(): a known failure can't stop being measured unseen
        if r.engine.get(m) is None:
            regressions.append(f"{m} no longer measured (was {fmt(stored['engine'][m])})")
    return r, regressions
