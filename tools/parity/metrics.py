"""The preset Parity metrics (spec §9.1): phase-insensitive, per note, against starting tolerances.

A render is analysed alone into its features (`analyse`), so a Reference can be kept as numbers only (the smoke tier's
stored References) and compared later (`compare`). Per render:

- **The notes** come from its script: each group of note-ons at one time is a note (a chord is one), held until its
  note-offs, and its segment runs until the next note's onset (or the end), so it includes the release. On a render
  the segment ends at the next note's onset as found on that render, if that comes before the script's time.
- **Onsets, aligned by envelope.** The first note's onset is the first 1 ms window at or above ONSET_DB (the lead-in
  is silent), and the script puts every other note at a known time after it. That is a Reference's onsets, and it
  keeps each note's attack envelope (ATTACK_MS of 10 ms Hann windows every 0.5 ms, from 20 ms before the onset:
  shorter or square windows follow a low note's waveform, which moves with its phase). A render
  analysed against a Reference (`analyse(..., align_to=ref)`) then moves each note's onset within ±MATCH_MS to where
  its attack envelope best matches the Reference's (least squared dB difference, level removed; on a tie the onset
  the script gives). Each side processes a note-on at its next render window, and a threshold on a slow attack or a
  loud tail fires at different points on two renders; matching the whole attack does not. Every feature is taken
  from the note's onset, so two renders are compared onset to onset whatever their start. So the timing between
  notes is not judged, up to MATCH_MS a note: each note is measured from its own matched onset, and its segment ends
  at the next onset found on that render, so a note that starts up to MATCH_MS early or late on one side reads the
  same.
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
  between frames (or from the shape of the peak for a one-frame hold). The pitch the other side is held to is the
  Reference's lowest peak within F0_LEVEL_DB of its strongest: the fundamental, or the lowest strong partial when
  the fundamental is weak. The other side's pitch partial, picked by the same rule, must sit within the tolerance of
  it; if that one is more than F0_SEARCH_CENTS away, its strongest peak within F0_SEARCH_CENTS does. (Not the strongest
  peak: in an FM or unison sound it sits in a cluster of partials a few cents apart, and the two sides picked
  different ones of the cluster. Not the strongest peak near the Reference's partial either: when a stronger
  neighbour sits within F0_SEARCH_CENTS, that read a render against itself as tens of cents off.) A note whose strongest peak is not F0_PROMINENCE_DB above
  the spectrum's median (noise, most drums) has no pitch to judge.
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
ATTACK_SPAN = RATE // 100  # 10 ms Hann
ATTACK_STEP = RATE // 2000  # 0.5 ms
ATTACK_MS = (-20, 100)  # the attack envelope kept per note, around its onset
MATCH_MS = 20  # a render's onsets move this far, at most, to match a Reference's attack
MATCH_STEP = RATE // 4000  # 0.25 ms
MATCH_TIE = 1e-3  # relative: a lag no better than this keeps the script's onset
FFT_SIZE = 16384
BANDS = tuple(1000.0 * 2.0 ** (k / 3.0) for k in range(-16, 14))  # 25 Hz .. 20 kHz
PEAKS = 8
PEAK_RANGE_HZ = (30.0, 12000.0)
F0_PROMINENCE_DB = 25.0
F0_SEARCH_CENTS = 50.0
F0_LEVEL_DB = 10.0  # the pitch partial: the lowest peak within this of the strongest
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
        self.attack_prefix = dsp.prefix_rotated(left, right, ATTACK_SPAN)

    def attack_db(self, centre):
        energy, weight = dsp.hann_energy(self.pl, self.pr, self.attack_prefix, centre - ATTACK_SPAN // 2,
                                         ATTACK_SPAN, 0, self.n)
        return dsp.db_power(energy / weight) if weight > 0 else dsp.FLOOR_DB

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


def attack(sig, onset):
    """The attack envelope around `onset`: dB under a 10 ms Hann every 0.5 ms over ATTACK_MS, floored at
    SILENT_DB."""
    return [max(SILENT_DB, sig.attack_db(s))
            for s in range(onset + ms(ATTACK_MS[0]), onset + ms(ATTACK_MS[1]), ATTACK_STEP)]


def match_onset(sig, nominal, target):
    """The onset within ±MATCH_MS of `nominal` whose attack envelope best matches `target` (a Reference's): least
    squared difference once each side's mean is removed. `nominal` unless a lag beats it by more than MATCH_TIE."""
    def cost(onset):
        pairs = list(zip(target, attack(sig, onset)))
        if not pairs:
            return math.inf
        shift = sum(t - e for t, e in pairs) / len(pairs)
        return sum((t - e - shift) ** 2 for t, e in pairs)

    base = cost(nominal)
    best, best_cost = nominal, base
    for lag in range(-ms(MATCH_MS), ms(MATCH_MS) + 1, MATCH_STEP):
        c = cost(nominal + lag)
        if c < best_cost:
            best, best_cost = nominal + lag, c
    return best if best_cost < base * (1 - MATCH_TIE) else nominal


def onsets(sig, notes, align_to=None):
    """Each note's onset sample (see the module's docstring): the script's times from the first onset, or, with
    `align_to` (a Reference's features), each matched to that Reference's attack."""
    if not notes:
        return []
    start = ms(notes[0].on_ms)
    first = first_onset(sig, start)
    if first is None:
        first = start  # silent: nothing to align on
    nominal = [first + ms(note.on_ms - notes[0].on_ms) for note in notes]
    if align_to is None:
        return nominal
    return [match_onset(sig, n, ref["attack_db"]) for n, ref in zip(nominal, align_to["notes"])]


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


def segment_ends(notes, found):
    """Where each note's segment ends on a render whose onsets are `found`: its script length after its onset, but
    never past the next note's onset on the same render. Notes on the sample clock start exactly on their script
    times, so a matched onset a few ms late would otherwise take the next note's attack into the last window."""
    ends = [onset + ms(note.end_ms - note.on_ms) for note, onset in zip(notes, found)]
    return [min(end, nxt) for end, nxt in zip(ends, found[1:])] + ends[len(found) - 1:]


def analyse(wav, lines, align_to=None):
    """The features of one render (a WAV path, or (left, right) scaled to full scale 1) of the script `lines`; with
    `align_to` (the Reference's features), its onsets matched to the Reference's."""
    left, right = samples_of(wav) if not isinstance(wav, tuple) else wav
    sig = Signal(left, right)
    notes = notes_of(lines)
    out = []
    if align_to is not None and len(align_to["notes"]) != len(notes):
        raise ValueError(f"{len(notes)} notes against the Reference's {len(align_to['notes'])}: not the same script")
    found = onsets(sig, notes, align_to)
    for note, onset, end in zip(notes, found, segment_ends(notes, found)):
        off = min(end, onset + ms(note.off_ms - note.on_ms))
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
            "attack_db": [round(v, 2) for v in attack(sig, onset)],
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
    f = pitch_partial(ref["peaks"])
    near = [(fo, lo) for fo, lo in other["peaks"] if abs(1200.0 * math.log2(fo / f)) <= F0_SEARCH_CENTS]
    if not near:
        return math.inf
    picked = pitch_partial(other["peaks"])  # the same rule on both sides: a render against itself reads 0
    fo = picked if abs(1200.0 * math.log2(picked / f)) <= F0_SEARCH_CENTS else max(near, key=lambda p: p[1])[0]
    return abs(1200.0 * math.log2(fo / f))


def pitch_partial(found):
    """The frequency judged for pitch from [(Hz, dB)], strongest first: the lowest within F0_LEVEL_DB of the
    strongest."""
    top = found[0][1]
    return min(f for f, level in found if level >= top - F0_LEVEL_DB)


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

    Any metric over its tolerance fails the preset. A metric whose self-variation is above half its tolerance puts
    the preset on the listening list as well: under its tolerance that makes it "listen", not "pass"; over it, the
    preset still fails (spec §9.5: it stays failed while a tolerance is in question) and the reason says to listen
    too. Self-variation never turns a fail into a listen. No calibration (None): the self-variation is unknown, so the
    preset never passes (as piece.judge()). Returns (status, reasons): "pass", "fail" or "listen".

    The render window doesn't change the verdict: the Engine's own window is the one compared with the Reference.
    Where its two window sizes differ beyond a tolerance (on a metric that doesn't vary by itself), window size
    matters for that preset (spec §9.1 says to stop worrying only when they agree), and the reasons say so for the
    report to ask about."""
    noisy = set(over(calibration, 0.5)) if calibration else set()
    failed = over(engine)
    reasons = []
    for m in failed:
        reasons.append(f"{m} {fmt(engine[m])} > {TOLERANCES[m]:g}" + (
            f" (fail; self-variation {fmt(calibration[m])} > {TOLERANCES[m] / 2:g}: listen too)" if m in noisy else ""))
    listen = [f"self-variation {m} {fmt(calibration[m])} > {TOLERANCES[m] / 2:g}"
              for m in sorted(noisy - set(failed), key=METRICS.index)]
    windowed = [f"render window: {m} {fmt(window[m])} > {TOLERANCES[m]:g}"
                for m in over(window or {}) if m not in noisy]
    unknown = [] if calibration is not None else ["no calibration Reference: self-variation unknown"]
    status = "fail" if failed else "listen" if noisy or unknown else "pass"
    return status, reasons + listen + windowed + unknown


def window_matters(window, calibration=None):
    """The metrics on which the Engine's two window sizes differ beyond the tolerance (those that don't vary by
    themselves): window size matters for the preset."""
    noisy = set(over(calibration, 0.5)) if calibration else set()
    return [m for m in over(window or {}) if m not in noisy]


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
