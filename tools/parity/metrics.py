"""The preset Parity metrics (spec §9.1): phase-insensitive, per note, against starting tolerances.

A render is analysed alone into its features (`analyse`), so a Reference can be kept as numbers only (the smoke tier's
stored References) and compared later (`compare`). Per render:

- **The notes** come from its script: each group of note-ons at one time is a note (a chord is one), held until its
  note-offs, and its segment runs until the next note's onset (or the end), so it includes the release.
- **Onsets, aligned by envelope.** The first note's onset is the first 1 ms window at or above ONSET_DB (the lead-in
  is silent). The script puts every other note at a known time after it, and each is then refined in a small range
  (ONSET_SEARCH_MS) to the first 2 ms window that rises RISE_DB above the 5 ms before: each side processes a note-on
  at its next render window, up to 128 samples later. Every feature is taken from the note's own onset, so two
  renders are compared onset to onset whatever their start.
- **Level:** the segment's RMS, both channels. **Stereo balance:** left energy over right, in dB. **RMS envelope:**
  one value per 10 ms window of the segment, each the RMS under a 20 ms Hann centred on its window. A plain 10 ms
  RMS of a steady C2 sine moves ±0.5 dB with the oscillator's phase (the window holds 1.3 periods), and phase is
  what free-running oscillators don't share; the Hann takes that ripple down about tenfold. The Hann is clipped to
  the segment, so a neighbour's onset never leaks in. All in dB of full scale. (Beating between the notes of a
  chord, or between coinciding partials, is real and moves with phase too: the calibration shows it.)
- **Third-octave spectrum** of the held part: Hann frames of FFT_SIZE (half overlap; a shorter hold is one frame
  zero-padded), summed power of both channels per band, 25 Hz to 20 kHz. A band narrower than two of the frame's
  frequency steps is not judged.
- **Fundamental:** the strongest spectral peaks of the held part, their frequency refined from the phase advance
  between frames (or from the shape of the peak for a one-frame hold). The dominant peak is the pitch the other side
  is held to: the other side's strongest peak within F0_SEARCH_CENTS of it must sit within the tolerance. Both sides
  then measure the same partial, so a preset whose loudest partial is not the fundamental is still judged on pitch.
  A note whose dominant peak is not F0_PROMINENCE_DB above the spectrum's median (noise, most drums) has no pitch to
  judge.
- **Release time:** from the note-off until the envelope (as above, every 0.25 ms) first falls RELEASE_DROP_DB below
  the level of the 50 ms before the note-off. A note that had already decayed by its note-off has none to judge; one that hasn't fallen by the end of
  its segment is "beyond", with the segment's end as a lower bound.

Windows and bands are judged only where either side is within DYNAMIC_RANGE_DB of the note's loudest (on either
side): below that the numbers are noise floor, and extra energy on either side still counts.

TOLERANCES are the starting tolerances of spec §9.1. Never loosen one to pass (spec §9.5): a tolerance that looks
wrong goes in the report as a question for the user.
"""

import math
import statistics
from dataclasses import dataclass

from tools.parity import dsp, script as scripts, wavfile

TOLERANCES = {
    "level_db": 0.5,  # Level, ≤ 0.5 dB
    "envelope_db": 1.5,  # RMS envelope, 10 ms windows, ≤ 1.5 dB
    "f0_cents": 3.0,  # Fundamental frequency, ± 3 cents
    "spectrum_db": 1.5,  # Third-octave spectrum, ≤ 1.5 dB per band
    "balance_db": 0.5,  # Stereo balance, ≤ 0.5 dB
    "release_ratio": 0.10,  # Release time, ± 10%
}
METRICS = tuple(TOLERANCES)
LABELS = {
    "level_db": "level (dB)",
    "envelope_db": "envelope (dB)",
    "f0_cents": "f0 (cents)",
    "spectrum_db": "1/3 oct (dB)",
    "balance_db": "balance (dB)",
    "release_ratio": "release (ratio)",
}

RATE = dsp.RATE
ENV_WINDOW = RATE // 100  # 10 ms
ENV_SPAN = 2 * ENV_WINDOW  # the Hann under each 10 ms window spans 20 ms
OFF_LEVEL_MS = 50  # the level at a note-off: the RMS of the 50 ms before it
ONSET_WINDOW = RATE // 1000  # 1 ms
ONSET_DB = -80.0  # the first note's onset: the first 1 ms window at or above this
ONSET_SEARCH_MS = (-5, 15)  # a later note's onset, around where the script puts it
RISE_WINDOW = RATE // 500  # 2 ms
RISE_DB = 6.0
TAIL_MS = 20  # longer than a period of the lowest note played (C1, 15 ms)
FFT_SIZE = 16384
BANDS = tuple(1000.0 * 2.0 ** (k / 3.0) for k in range(-16, 14))  # 25 Hz .. 20 kHz
PEAKS = 8
PEAK_RANGE_HZ = (30.0, 12000.0)
F0_PROMINENCE_DB = 25.0
F0_SEARCH_CENTS = 50.0
RELEASE_DROP_DB = 20.0
RELEASE_HOP = RATE // 4000  # 0.25 ms
DYNAMIC_RANGE_DB = 40.0
SILENT_DB = -100.0  # windows and bands below this on both sides are never judged


@dataclass
class Note:
    on_ms: int
    off_ms: int
    end_ms: int
    pitches: tuple


def notes_of(lines):
    """The notes of a script (its play lines): each group of note-ons at one time, with its note-off time and the
    time its segment ends (the next group's onset, or the end of the capture)."""
    play = scripts.play_lines(lines)
    t, ons, offs = 0, {}, {}
    for line in play:
        parts = line.split()
        if parts[0] == "wait":
            t += int(parts[1])
        elif parts[0] == "midi":
            status, note = int(parts[1], 16), int(parts[2], 16)
            if status & 0xF0 == 0x90 and int(parts[3], 16) > 0:
                ons.setdefault(t, []).append(note)
            elif status & 0xF0 in (0x80, 0x90):
                offs[note] = offs.get(note, []) + [t]
    total = scripts.played_ms(play)
    times = sorted(ons)
    out = []
    for i, on in enumerate(times):
        end = times[i + 1] if i + 1 < len(times) else total
        off = max(min((x for x in offs.get(n, []) if x > on), default=end) for n in ons[on])
        out.append(Note(on, min(off, end), end, tuple(ons[on])))
    return out


def samples_of(wav):
    """(left, right) of a 24-bit stereo WAV, scaled so full scale is 1."""
    rate, samples = wavfile.read_24(wav)
    if rate != RATE:
        raise ValueError(f"{wav}: {rate} Hz, not {RATE}")
    scale = 1.0 / dsp.FULL_SCALE
    return [v * scale for v in samples[0::2]], [v * scale for v in samples[1::2]]


class Signal:
    """A stereo render with prefix sums of power, for O(1) window energies, plain or under a Hann of ENV_SPAN."""

    def __init__(self, left, right):
        self.left, self.right = left, right
        self.n = len(left)
        self.pl, self.pr = dsp.prefix_power(left, right)
        self.hann_prefix = dsp.prefix_rotated(left, right, ENV_SPAN)

    def hann_db(self, centre, lo=0, hi=None):
        """dB of the mean square of both channels under a Hann of ENV_SPAN centred on sample `centre`, only over
        [lo, hi) (a note's segment: its neighbours' onsets stay out) and the render."""
        hi = self.n if hi is None else min(hi, self.n)
        energy, weight = dsp.hann_energy(self.pl, self.pr, self.hann_prefix, centre - ENV_SPAN // 2, ENV_SPAN,
                                         max(0, lo), hi)
        return dsp.db_power(energy / weight) if weight > 0 else dsp.FLOOR_DB

    def energy(self, a, b):
        """(left, right) energy over samples [a, b), clamped to the render."""
        a, b = max(0, min(a, self.n)), max(0, min(b, self.n))
        return self.pl[b] - self.pl[a], self.pr[b] - self.pr[a]

    def power(self, a, b):
        """Mean square of both channels over [a, b)."""
        el, er = self.energy(a, b)
        n = max(1, min(b, self.n) - max(a, 0))
        return (el + er) / (2.0 * n)

    def db(self, a, b):
        return dsp.db_power(self.power(a, b))


def ms(x):
    return int(round(x * RATE / 1000.0))


def first_onset(sig, near):
    """The first sample, from 50 ms before `near` on, where a 1 ms window reaches ONSET_DB; None if none does."""
    for s in range(max(0, near - ms(50)), sig.n - ONSET_WINDOW):
        if sig.db(s, s + ONSET_WINDOW) >= ONSET_DB:
            return s
    return None


def refine_onset(sig, nominal):
    """A later note's onset: the first 2 ms window in ONSET_SEARCH_MS around `nominal` that rises RISE_DB above every
    2 ms window of the TAIL_MS before the search (the last note's tail, whose waveform ripples), and reaches
    ONSET_DB. `nominal` if none does (a slow attack, or a loud tail)."""
    lo, hi = nominal + ms(ONSET_SEARCH_MS[0]), nominal + ms(ONSET_SEARCH_MS[1])
    before = max(sig.db(s, s + RISE_WINDOW) for s in range(lo - ms(TAIL_MS), lo - RISE_WINDOW + 1, RISE_WINDOW // 4))
    for s in range(max(0, lo), min(hi, sig.n - RISE_WINDOW)):
        level = sig.db(s, s + RISE_WINDOW)
        if level >= ONSET_DB and level >= before + RISE_DB:
            return s
    return nominal


def onsets(sig, notes):
    """Each note's onset sample, aligned by envelope (see the module's docstring)."""
    if not notes:
        return []
    start = ms(notes[0].on_ms)
    first = first_onset(sig, start)
    if first is None:
        first = start  # silent: nothing to align on
    out = [first]
    for note in notes[1:]:
        out.append(refine_onset(sig, first + ms(note.on_ms - notes[0].on_ms)))
    return out


def spectrum(sig, a, b):
    """The held part [a, b)'s summed power spectrum (bins 0 .. FFT_SIZE/2), the frame length, and per frame the
    complex bins of both channels (for the phase-advance frequency)."""
    a, b = max(0, a), min(b, sig.n)
    length = b - a
    if length <= 0:
        return [0.0] * (FFT_SIZE // 2 + 1), 0, []
    if length >= FFT_SIZE:
        frame, hop = FFT_SIZE, FFT_SIZE // 2
        starts = list(range(a, b - FFT_SIZE + 1, hop))
    else:
        frame, starts = length, [a]
    window = dsp.hann(frame)
    norm = FFT_SIZE * sum(w * w for w in window)
    total = [0.0] * (FFT_SIZE // 2 + 1)
    frames = []
    for s in starts:
        z = [complex(sig.left[s + i] * w, sig.right[s + i] * w) for i, w in enumerate(window)]
        z += [0j] * (FFT_SIZE - frame)
        z = dsp.fft(z)
        power, left = dsp.stereo_fft_powers(z)
        right = [(z[k] - z[-k].conjugate()) / 2j for k in range(FFT_SIZE // 2 + 1)] if frame == FFT_SIZE else None
        total = [t + p for t, p in zip(total, power)]
        frames.append((left, right))
    count = len(starts)
    return [t / (count * norm) for t in total], frame, frames


def band_levels(power, frame):
    """dB per third-octave band of BANDS; None for a band narrower than two of the frame's frequency steps."""
    step = RATE / FFT_SIZE
    out = []
    for fc in BANDS:
        lo, hi = fc * 2 ** (-1 / 6), fc * 2 ** (1 / 6)
        if frame == 0 or hi - lo < 2.0 * RATE / frame or hi >= RATE / 2:
            out.append(None)
            continue
        k0, k1 = int(math.ceil(lo / step)), int(math.ceil(hi / step))
        out.append(round(dsp.db_power(sum(power[k0:k1])), 3))
    return out


def peaks(power, frame, frames):
    """[(frequency Hz, dB)] of the PEAKS strongest local maxima in PEAK_RANGE_HZ, strongest first, and the
    strongest's prominence over the range's median (dB)."""
    step = RATE / FFT_SIZE
    k0, k1 = int(PEAK_RANGE_HZ[0] / step), int(PEAK_RANGE_HZ[1] / step)
    found = [k for k in range(max(1, k0), k1) if power[k] > power[k - 1] and power[k] >= power[k + 1]]
    found.sort(key=lambda k: power[k], reverse=True)
    median = statistics.median(power[k0:k1]) if k1 > k0 else 0.0
    out = [(round(refine_frequency(power, k, frame, frames), 4), round(dsp.db_power(power[k]), 3))
           for k in found[:PEAKS]]
    prominence = dsp.db_power(power[found[0]]) - dsp.db_power(median) if found else 0.0
    return out, round(prominence, 3)


def refine_frequency(power, k, frame, frames):
    """The frequency of the peak at bin k: from the phase advance of bin k between frames half a frame apart (the
    channel louder there), or, for a one-frame hold, from the log-parabola through the peak's three bins."""
    step = RATE / FFT_SIZE
    if len(frames) >= 2 and frame == FFT_SIZE:
        hop = FFT_SIZE // 2
        expected = 2.0 * math.pi * k * hop / FFT_SIZE
        estimates = []
        for (l0, r0), (l1, r1) in zip(frames, frames[1:]):
            x0, x1 = (l0[k], l1[k]) if abs(l0[k]) + abs(l1[k]) >= abs(r0[k]) + abs(r1[k]) else (r0[k], r1[k])
            if x0 == 0 or x1 == 0:
                continue
            dphi = math.remainder(math.atan2(x1.imag, x1.real) - math.atan2(x0.imag, x0.real) - expected,
                                  2.0 * math.pi)
            estimates.append((k + dphi * FFT_SIZE / (2.0 * math.pi * hop)) * step)
        if estimates:
            return statistics.median(estimates)
    a, b, c = (math.log(max(power[i], 1e-300)) for i in (k - 1, k, k + 1))
    denom = a - 2.0 * b + c
    delta = 0.5 * (a - c) / denom if denom < 0 else 0.0
    return (k + max(-0.5, min(0.5, delta))) * step


def release(sig, off, end, peak_db):
    """{"state": "ok", "s": seconds} from the note-off until the 10 ms level falls RELEASE_DROP_DB below its level at
    the note-off; "beyond" (s: the segment's end, a lower bound) if it doesn't by `end`; "n/a" if the note had
    already decayed (DYNAMIC_RANGE_DB under its loudest, or under ONSET_DB) by its note-off."""
    at_off = sig.db(off - ms(OFF_LEVEL_MS), off)
    if at_off < peak_db - DYNAMIC_RANGE_DB or at_off < ONSET_DB:
        return {"state": "n/a", "s": None}
    target = at_off - RELEASE_DROP_DB
    prev_t, prev_db = off, at_off
    last = min(end, sig.n) - ENV_SPAN // 2
    for t in range(off, last + 1, RELEASE_HOP):
        level = sig.hann_db(t, off - ENV_SPAN // 2, end)
        if level <= target:
            frac = (prev_db - target) / (prev_db - level) if prev_db > level else 0.0
            cross = prev_t + frac * (t - prev_t)
            return {"state": "ok", "s": round((cross - off) / RATE, 5)}
        prev_t, prev_db = t, level
    return {"state": "beyond", "s": round((max(last, off) - off) / RATE, 5)}


def analyse(wav, lines):
    """The features of one render (a WAV path, or (left, right) scaled to full scale 1) of the script `lines`."""
    left, right = samples_of(wav) if not isinstance(wav, tuple) else wav
    sig = Signal(left, right)
    notes = notes_of(lines)
    out = []
    for note, onset in zip(notes, onsets(sig, notes)):
        end = onset + ms(note.end_ms - note.on_ms)
        off = onset + ms(note.off_ms - note.on_ms)
        env = [round(sig.hann_db(s + ENV_WINDOW // 2, onset, end), 3)
               for s in range(onset, min(end, sig.n) - ENV_WINDOW + 1, ENV_WINDOW)]
        el, er = sig.energy(onset, end)
        balance = 0.0 if el + er <= 0 else max(-60.0, min(60.0, dsp.db_power(el) - dsp.db_power(er)))
        power, frame, frames = spectrum(sig, onset, off)
        found, prominence = peaks(power, frame, frames)
        out.append({
            "on_ms": note.on_ms,
            "onset_s": round(onset / RATE, 6),
            "pitches": list(note.pitches),
            "level_db": round(sig.db(onset, end), 3),
            "envelope_db": env,
            "balance_db": round(balance, 3),
            "bands_db": band_levels(power, frame),
            "peaks": [list(p) for p in found],
            "prominence_db": prominence,
            "release": release(sig, off, end, max(env, default=dsp.FLOOR_DB)),
        })
    return {"notes": out, "frames": sig.n}


def _masked_max(ref, other):
    """The largest |difference| over the pairs where either side is within DYNAMIC_RANGE_DB of the loudest (either
    side) and above SILENT_DB; None if no pair is."""
    pairs = [(r, o) for r, o in zip(ref, other) if r is not None and o is not None]
    if not pairs:
        return None
    top = max(max(r, o) for r, o in pairs)
    judged = [abs(r - o) for r, o in pairs if max(r, o) >= max(top - DYNAMIC_RANGE_DB, SILENT_DB)]
    return max(judged) if judged else None


def _f0(ref, other):
    if ref["prominence_db"] < F0_PROMINENCE_DB or not ref["peaks"]:
        return None
    f = ref["peaks"][0][0]
    near = [(fo, lo) for fo, lo in other["peaks"] if abs(1200.0 * math.log2(fo / f)) <= F0_SEARCH_CENTS]
    if not near:
        return math.inf
    fo = max(near, key=lambda p: p[1])[0]
    return abs(1200.0 * math.log2(fo / f))


def _release(ref, other):
    r, o = ref["release"], other["release"]
    if r["state"] == "n/a" or o["state"] == "n/a":
        return None
    if r["state"] == o["state"] == "beyond":
        return 0.0
    if r["state"] == "ok" and o["state"] == "ok":
        return abs(o["s"] - r["s"]) / r["s"] if r["s"] > 0 else (0.0 if o["s"] == 0 else math.inf)
    # One side hasn't fallen by the segment's end: its "s" is a lower bound, so this is the least the ratio can be.
    ok, beyond = (r, o) if r["state"] == "ok" else (o, r)
    if ok["s"] <= 0:
        return math.inf
    return max(0.0, beyond["s"] - ok["s"]) / (r["s"] if r is ok else ok["s"])


def compare_note(ref, other):
    """The metrics of one note: how far `other` is from `ref` (None: nothing to judge)."""
    return {
        "level_db": abs(other["level_db"] - ref["level_db"]),
        "envelope_db": _masked_max(ref["envelope_db"], other["envelope_db"]),
        "f0_cents": _f0(ref, other),
        "spectrum_db": _masked_max(ref["bands_db"], other["bands_db"]),
        "balance_db": abs(other["balance_db"] - ref["balance_db"]),
        "release_ratio": _release(ref, other),
    }


def compare(ref, other):
    """{"notes": per-note metrics, "worst": per metric the worst note's value (None: nothing to judge)}."""
    if len(ref["notes"]) != len(other["notes"]):
        raise ValueError(f"{len(ref['notes'])} notes against {len(other['notes'])}: not the same script")
    notes = [compare_note(r, o) for r, o in zip(ref["notes"], other["notes"])]
    worst = {}
    for m in METRICS:
        values = [n[m] for n in notes if n[m] is not None]
        worst[m] = max(values) if values else None
    return {"notes": notes, "worst": worst}


def over(worst, scale=1.0):
    """The metrics of `worst` above `scale` × their tolerance."""
    return [m for m in METRICS if worst.get(m) is not None and worst[m] > scale * TOLERANCES[m]]


def judge(engine, calibration=None, window=None):
    """Spec §9.1's verdict for a preset from its comparisons' worst values: Engine against Reference, the
    calibration (the Reference against itself shifted 37 ms) and the render window (the Engine at two window sizes).

    A metric whose self-variation is above half its tolerance can't be judged by numbers: it puts the preset on the
    listening list, not the pass list. Any other metric over its tolerance, on the Engine or between window sizes,
    fails it. Returns (status, reasons): "pass", "fail" or "listen"."""
    noisy = set(over(calibration, 0.5)) if calibration else set()
    reasons = []
    failed = [m for m in over(engine) if m not in noisy]
    reasons += [f"{m} {fmt(engine[m])} > {TOLERANCES[m]:g}" for m in failed]
    if window:
        window_failed = [m for m in over(window) if m not in noisy]
        reasons += [f"render window: {m} {fmt(window[m])} > {TOLERANCES[m]:g}" for m in window_failed]
        failed += window_failed
    listen = [f"self-variation {m} {fmt(calibration[m])} > {TOLERANCES[m] / 2:g}" for m in sorted(noisy, key=METRICS.index)]
    if failed:
        return "fail", reasons + listen
    if noisy:
        return "listen", listen
    return "pass", []


def badness(worst):
    """The largest value/tolerance among `worst`'s metrics (0 if none judged): how far over a preset is."""
    ratios = [worst[m] / TOLERANCES[m] for m in METRICS if worst.get(m) is not None]
    return max(ratios, default=0.0)


def fmt(v):
    if v is None:
        return "-"
    if v == math.inf:
        return "inf"
    return f"{v:.3g}" if abs(v) < 100 else f"{v:.0f}"
