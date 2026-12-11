"""The Parity metrics (spec §9.1) on synthetic renders with a known difference: each metric must read the difference
it was given, read near zero for a render that differs only in oscillator phase or start time, and the verdict must
follow the calibration (self-variation above half a tolerance listens, never passes)."""

import math
import random
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))  # run as a script too: `tests` and `tools` import from the repo root
from tools.parity import metrics, script  # noqa: E402

RATE = metrics.RATE
SYNTH = script.build("synth", "SYNTHS/X.XML")
KIT = script.build("kit", "KITS/K.XML")


def freq(note, cents=0.0):
    return 440.0 * 2 ** ((note - 69) / 12 + cents / 1200)


def synth(lines, *, gain_db=0.0, cents=0.0, right_db=0.0, release_s=0.15, harmonic_db=None, seed=1, shift_s=0.0,
          jitter_s=0.0, noise=False, pure=False):
    """A render of `lines`: each note a tone (4 harmonics) per pitch, 5 ms attack, an exponential release from the
    note-off with time constant `release_s`. Phases are random by `seed`."""
    rnd = random.Random(seed)
    n = int(round(script.played_ms(script.play_lines(lines)) * RATE / 1000 + shift_s * RATE))
    left = [0.0] * n
    amp = 0.1 * 10 ** (gain_db / 20)
    harmonics = [1.0] if pure else [1.0, 0.5, 0.3, 0.2]
    if harmonic_db is not None:
        harmonics[3] *= 10 ** (harmonic_db / 20)
    for i, note in enumerate(metrics.notes_of(lines)):
        on = note.on_ms / 1000 + shift_s + (jitter_s if i else 0.0)
        off = note.off_ms / 1000 + shift_s + (jitter_s if i else 0.0)
        a, b = int(on * RATE), min(n, int((note.end_ms / 1000 + shift_s) * RATE))
        for pitch in note.pitches:
            partials = [(2 * math.pi * freq(pitch, cents) * (h + 1) / RATE, g, rnd.uniform(0, 2 * math.pi))
                        for h, g in enumerate(harmonics)]
            for s in range(a, b):
                t = s / RATE - on
                env = min(1.0, t / 0.005) * (math.exp(-(s / RATE - off) / release_s) if s / RATE > off else 1.0)
                if noise:
                    left[s] += amp * env * rnd.uniform(-1, 1)
                else:
                    left[s] += amp * env * sum(g * math.sin(w * (s - a) + p) for w, g, p in partials)
    right = [v * 10 ** (right_db / 20) for v in left]
    return left, right


class Cached:
    cache = {}

    @classmethod
    def features(cls, lines=SYNTH, align_to=None, **kw):
        key = (id(lines), id(align_to), tuple(sorted(kw.items())))
        if key not in cls.cache:
            cls.cache[key] = metrics.analyse(synth(lines, **kw), lines, align_to=align_to)
        return cls.cache[key]


def other(lines=SYNTH, ref=None, **kw):
    """A render analysed against the Reference `ref` (default: `lines` rendered with the defaults)."""
    return Cached.features(lines, align_to=ref or Cached.features(lines), **kw)


def worst(other, ref=None, lines=SYNTH):
    ref = ref or Cached.features(lines)
    return metrics.compare(ref, other)["worst"]



class SegmentTest(unittest.TestCase):
    """Since the sample clock (seam S8) notes start exactly on their script times, so a note's segment ends exactly
    where the next note starts. A render whose onsets the matcher places a few ms off must not take the next note's
    attack into the last envelope window of the one before (E23: 100 dB "differences" between the Engine's own two
    window sizes)."""

    def test_a_segment_ends_at_the_next_notes_onset_on_its_own_render(self):
        notes = metrics.notes_of(SYNTH)
        self.assertEqual(metrics.segment_ends(notes, [100, 200 + metrics.ms(2500) - 132, 999999]),
                         [200 + metrics.ms(2500) - 132, 200 + metrics.ms(2500) - 132 + metrics.ms(2500),
                          999999 + metrics.ms(notes[2].end_ms - notes[2].on_ms)])

    def test_next_note_early_does_not_leak_into_the_segment_before(self):
        ref = Cached.features()
        early = metrics.analyse(synth(SYNTH, jitter_s=-0.003), SYNTH, align_to=ref)
        got = metrics.compare(ref, early)["notes"][0]
        self.assertLess(got["envelope_db"], 0.5, "note 0's last window holds none of note 1's attack")

class NotesTest(unittest.TestCase):
    def test_synth_notes_are_the_scripts_three(self):
        notes = metrics.notes_of(SYNTH)
        lead = script.LEAD_IN_MS
        self.assertEqual([(n.on_ms, n.off_ms, n.end_ms, n.pitches) for n in notes], [
            (lead, lead + 1000, lead + 2500, (48,)),
            (lead + 2500, lead + 3500, lead + 5000, (72,)),
            (lead + 5000, lead + 7000, lead + 8500, (60, 64, 67)),
        ])

    def test_kit_notes_are_its_drums(self):
        notes = metrics.notes_of(KIT)
        self.assertEqual(len(notes), 8)
        self.assertEqual(notes[1].on_ms - notes[0].on_ms, 500)
        self.assertEqual(notes[0].off_ms - notes[0].on_ms, 250)
        self.assertEqual(notes[-1].end_ms - notes[-1].off_ms, 250 + 1500)


BLANK = {"level_db": -20.0, "envelope_db": [], "bands_db": [], "balance_db": 0.0,
         "release": {"state": "n/a", "s": None}}


class MetricTest(unittest.TestCase):
    def test_identical_renders_read_zero(self):
        w = worst(other())
        for m in metrics.METRICS:
            self.assertLess(w[m], 1e-6, m)

    def test_oscillator_phase_alone_reads_near_zero_on_a_single_note(self):
        notes = metrics.compare(Cached.features(), other(seed=2))["notes"]
        for n in notes[:2]:  # C2 and C4 alone
            self.assertLess(n["level_db"], 0.02)
            self.assertLess(n["envelope_db"], 0.5, "a steady tone's envelope doesn't follow its phase")
            self.assertLess(n["f0_cents"], 0.05)
            self.assertLess(n["spectrum_db"], 0.1)
            self.assertLess(n["balance_db"], 0.01)
            self.assertLess(n["release_ratio"], 0.03)

    def test_a_chord_beats_by_phase_and_the_calibration_listens(self):
        """The chord's notes beat, and their 4th and 3rd harmonics nearly coincide (G3·2 and C3·3): that is real
        and moves with phase, so a Reference against its own re-render varies, and the preset is listened to."""
        calibration = worst(other(seed=2))
        chord = metrics.compare(Cached.features(), other(seed=2))["notes"][2]
        self.assertLess(chord["level_db"], 0.05)
        self.assertLess(chord["f0_cents"], 0.05)
        status, reasons = metrics.judge(calibration, calibration)
        self.assertEqual(status, "listen", reasons)

    def test_a_later_start_is_aligned_away(self):
        """The calibration's second Reference starts 37 ms later; the aligner finds each onset."""
        shifted = script.build("synth", "SYNTHS/X.XML")
        shifted[1] = f"wait {script.LEAD_IN_MS + 37}"
        later = metrics.analyse(synth(shifted), shifted, align_to=Cached.features())
        for a, b in zip(Cached.features()["notes"], later["notes"]):
            self.assertAlmostEqual(b["onset_s"] - a["onset_s"], 0.037, delta=0.0003)
        self.assertEqual(metrics.over(worst(later)), [])

    def test_a_late_note_on_is_found_by_its_onset(self):
        """A side processes a note-on at its next render window, up to 128 samples (2.9 ms) late."""
        w = worst(other(seed=2, jitter_s=0.0029))
        self.assertEqual(metrics.over(w), [], w)

    def test_level(self):
        w = worst(other(gain_db=1.0))
        self.assertAlmostEqual(w["level_db"], 1.0, delta=0.02)
        self.assertAlmostEqual(w["envelope_db"], 1.0, delta=0.05)
        self.assertAlmostEqual(w["spectrum_db"], 1.0, delta=0.05)
        self.assertLess(w["balance_db"], 0.01)
        self.assertLess(w["f0_cents"], 0.05)
        self.assertEqual(set(metrics.over(w)), {"level_db"})

    def test_fundamental(self):
        for cents in (2.0, 5.0, -4.0):
            w = worst(other(cents=cents))
            self.assertAlmostEqual(w["f0_cents"], abs(cents), delta=0.1, msg=cents)
        self.assertEqual(metrics.over(worst(other(cents=2.0))), [])
        self.assertIn("f0_cents", metrics.over(worst(other(cents=5.0))))

    def test_stereo_balance(self):
        w = worst(other(right_db=-1.0))
        self.assertAlmostEqual(w["balance_db"], 1.0, delta=0.01)
        self.assertIn("balance_db", metrics.over(w))

    def test_release_time(self):
        w = worst(other(release_s=0.18))
        self.assertAlmostEqual(w["release_ratio"], 0.2, delta=0.02)
        self.assertIn("release_ratio", metrics.over(w))
        self.assertLess(worst(other(release_s=0.155))["release_ratio"], 0.1)

    def test_third_octave_spectrum(self):
        """The 4th harmonic 2 dB up: its band reads 2 dB, the level hardly moves."""
        w = worst(other(harmonic_db=2.0))
        self.assertAlmostEqual(w["spectrum_db"], 2.0, delta=0.15)
        self.assertIn("spectrum_db", metrics.over(w))
        self.assertLess(w["f0_cents"], 0.05)

    def test_pitch_is_judged_on_the_fundamental_not_a_cluster_of_partials(self):
        """GEN FM Lead Soft's C4: its strongest peak sits among partials 1560-1578 Hz; the fundamental is clear."""
        ref = {"prominence_db": 100.0, "peaks": [[1577.6, -31.7], [522.58, -34.2], [1565.7, -35.6]]}
        other = {"prominence_db": 100.0, "peaks": [[1560.0, -32.5], [522.66, -33.8], [1571.9, -35.1]]}
        self.assertEqual(metrics.pitch_partial(ref["peaks"]), 522.58)
        self.assertLess(metrics.compare_note(dict(BLANK, **ref), dict(BLANK, **other))["f0_cents"], 0.5)

    def test_a_render_against_itself_reads_no_pitch_difference(self):
        """E23: the pitch partial (the lowest peak within F0_LEVEL_DB of the strongest) can have a stronger neighbour
        within F0_SEARCH_CENTS. Taking the other side's strongest peak near it read 31 cents for a factory kit's
        Reference against itself, and the same on its twin and on the Engine. Both sides now pick by the same rule."""
        peaks = [[468.3, -92.2], [477.3, -92.3], [485.0, -92.4], [488.7, -92.5], [460.9, -92.5], [452.6, -101.0]]
        note = dict(BLANK, prominence_db=30.0, peaks=peaks)
        self.assertEqual(metrics.pitch_partial(peaks), 452.6)
        self.assertEqual(metrics.compare_note(note, note)["f0_cents"], 0.0)
        shifted = dict(note, peaks=[[f * 2 ** (5 / 1200), db] for f, db in peaks])
        self.assertAlmostEqual(metrics.compare_note(note, shifted)["f0_cents"], 5.0, places=6)

    def test_noise_has_no_pitch_to_judge(self):
        ref = Cached.features(noise=True)
        self.assertLess(ref["notes"][0]["prominence_db"], metrics.F0_PROMINENCE_DB)
        self.assertIsNone(worst(other(ref=ref, noise=True, seed=5), ref=ref)["f0_cents"])

    def test_a_missing_pitch_fails(self):
        self.assertEqual(worst(other(noise=True))["f0_cents"], math.inf)

    def test_kit_renders(self):
        """Drums as short tone bursts that start the same way each time, as a sample does, one side's note-ons a
        render window (2 ms) late."""
        ref = Cached.features(KIT, release_s=0.05)
        self.assertEqual(len(ref["notes"]), 8)
        late = other(KIT, ref, release_s=0.05, jitter_s=0.002)
        for i, (a, b) in enumerate(zip(ref["notes"], late["notes"])):
            self.assertAlmostEqual(b["onset_s"] - a["onset_s"], 0.002 if i else 0.0, delta=0.0003)
        w = worst(late, ref=ref, lines=KIT)
        self.assertEqual(metrics.over(w), [], w)
        w = worst(other(KIT, ref, release_s=0.05, gain_db=1.0), ref=ref, lines=KIT)
        self.assertEqual(metrics.over(w), ["level_db"])


class JudgeTest(unittest.TestCase):
    CLEAN = {m: 0.0 for m in metrics.METRICS}

    def test_within_tolerance_passes(self):
        self.assertEqual(metrics.judge(dict(self.CLEAN, level_db=0.4), self.CLEAN, self.CLEAN), ("pass", []))

    def test_tolerance_is_the_spec_starting_one(self):
        self.assertEqual(metrics.TOLERANCES, {"level_db": 0.5, "envelope_db": 1.5, "f0_cents": 3.0,
                                              "spectrum_db": 1.5, "balance_db": 0.5, "release_ratio": 0.10})

    def test_over_tolerance_fails(self):
        status, reasons = metrics.judge(dict(self.CLEAN, level_db=0.6), self.CLEAN, self.CLEAN)
        self.assertEqual(status, "fail")
        self.assertIn("level_db", reasons[0])

    def test_self_variation_above_half_a_tolerance_listens_not_passes(self):
        status, reasons = metrics.judge(self.CLEAN, dict(self.CLEAN, envelope_db=0.8), self.CLEAN)
        self.assertEqual(status, "listen")
        self.assertIn("envelope_db", reasons[0])

    def test_a_noisy_metric_does_not_hide_another_failure(self):
        status, _ = metrics.judge(dict(self.CLEAN, envelope_db=3.0, level_db=0.7), dict(self.CLEAN, envelope_db=0.8))
        self.assertEqual(status, "fail")

    def test_a_noisy_metric_over_tolerance_still_fails_and_asks_for_listening(self):
        """Spec §9.5: the preset stays failed while a tolerance is in question. Self-variation adds a listening
        reason, it never turns a fail into a listen (GEN Impact's f0: 36.2 cents off, self-variation 5.28)."""
        status, reasons = metrics.judge(dict(self.CLEAN, f0_cents=36.2), dict(self.CLEAN, f0_cents=5.28))
        self.assertEqual(status, "fail")
        self.assertEqual(reasons, ["f0_cents 36.2 > 3 (fail; self-variation 5.28 > 1.5: listen too)"])

    def test_a_noisy_metric_under_tolerance_listens(self):
        status, reasons = metrics.judge(dict(self.CLEAN, envelope_db=1.4), dict(self.CLEAN, envelope_db=0.8))
        self.assertEqual((status, reasons), ("listen", ["self-variation envelope_db 0.8 > 0.75"]))

    def test_unknown_self_variation_never_passes_and_keeps_the_other_reasons(self):
        # No calibration: never pass (as piece.judge()). The render window's reasons stay beside it.
        window = dict(self.CLEAN, spectrum_db=2.0)
        self.assertEqual(metrics.judge(self.CLEAN, None, window),
                         ("listen", ["render window: spectrum_db 2 > 1.5",
                                     "no calibration Reference: self-variation unknown"]))
        self.assertEqual(metrics.judge(self.CLEAN, None),
                         ("listen", ["no calibration Reference: self-variation unknown"]))
        self.assertEqual(metrics.judge(dict(self.CLEAN, level_db=0.6), None),
                         ("fail", ["level_db 0.6 > 0.5", "no calibration Reference: self-variation unknown"]))

    def test_render_window_disagreement_is_reported_not_judged(self):
        """The Engine's default window is what meets the Reference; two window sizes that disagree mean window size
        matters, which the report asks about."""
        window = dict(self.CLEAN, spectrum_db=2.0)
        status, reasons = metrics.judge(self.CLEAN, self.CLEAN, window)
        self.assertEqual(status, "pass")
        self.assertIn("render window", reasons[0])
        self.assertEqual(metrics.window_matters(window, self.CLEAN), ["spectrum_db"])
        self.assertEqual(metrics.window_matters(window, dict(self.CLEAN, spectrum_db=1.0)), [])


if __name__ == "__main__":
    unittest.main()
