"""The Parity metrics (spec §9.1) on synthetic renders with a known difference: each metric must read the difference
it was given, read near zero for a render that differs only in oscillator phase or start time, and the verdict must
follow the calibration (self-variation above half a tolerance listens, never passes)."""

import math
import random
import unittest

from tools.parity import metrics, script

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
    def features(cls, lines=SYNTH, **kw):
        key = (id(lines), tuple(sorted(kw.items())))
        if key not in cls.cache:
            cls.cache[key] = metrics.analyse(synth(lines, **kw), lines)
        return cls.cache[key]


def worst(other, ref=None, lines=SYNTH):
    ref = ref or Cached.features(lines)
    return metrics.compare(ref, other)["worst"]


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


class MetricTest(unittest.TestCase):
    def test_identical_renders_read_zero(self):
        w = worst(Cached.features())
        for m in metrics.METRICS:
            self.assertLess(w[m], 1e-6, m)

    def test_oscillator_phase_alone_reads_near_zero_on_a_single_note(self):
        notes = metrics.compare(Cached.features(), Cached.features(seed=2))["notes"]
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
        calibration = worst(Cached.features(seed=2))
        chord = metrics.compare(Cached.features(), Cached.features(seed=2))["notes"][2]
        self.assertLess(chord["level_db"], 0.05)
        self.assertLess(chord["f0_cents"], 0.05)
        status, reasons = metrics.judge(calibration, calibration)
        self.assertEqual(status, "listen", reasons)

    def test_a_later_start_is_aligned_away(self):
        """The calibration's second Reference starts 37 ms later; the aligner finds each onset."""
        shifted = script.build("synth", "SYNTHS/X.XML")
        shifted[1] = f"wait {script.LEAD_IN_MS + 37}"
        other = metrics.analyse(synth(shifted), shifted)
        self.assertAlmostEqual(other["notes"][0]["onset_s"] - Cached.features()["notes"][0]["onset_s"], 0.037,
                               delta=0.0005)
        self.assertEqual(metrics.over(worst(other)), [])

    def test_a_late_note_on_is_found_by_its_onset(self):
        """A side processes a note-on at its next render window, up to 128 samples (2.9 ms) late."""
        w = worst(Cached.features(seed=2, jitter_s=0.0029))
        self.assertEqual(metrics.over(w), [], w)

    def test_level(self):
        w = worst(Cached.features(gain_db=1.0))
        self.assertAlmostEqual(w["level_db"], 1.0, delta=0.02)
        self.assertAlmostEqual(w["envelope_db"], 1.0, delta=0.05)
        self.assertAlmostEqual(w["spectrum_db"], 1.0, delta=0.05)
        self.assertLess(w["balance_db"], 0.01)
        self.assertLess(w["f0_cents"], 0.05)
        self.assertEqual(set(metrics.over(w)), {"level_db"})

    def test_fundamental(self):
        for cents in (2.0, 5.0, -4.0):
            w = worst(Cached.features(cents=cents))
            self.assertAlmostEqual(w["f0_cents"], abs(cents), delta=0.1, msg=cents)
        self.assertEqual(metrics.over(worst(Cached.features(cents=2.0))), [])
        self.assertIn("f0_cents", metrics.over(worst(Cached.features(cents=5.0))))

    def test_stereo_balance(self):
        w = worst(Cached.features(right_db=-1.0))
        self.assertAlmostEqual(w["balance_db"], 1.0, delta=0.01)
        self.assertIn("balance_db", metrics.over(w))

    def test_release_time(self):
        w = worst(Cached.features(release_s=0.18))
        self.assertAlmostEqual(w["release_ratio"], 0.2, delta=0.02)
        self.assertIn("release_ratio", metrics.over(w))
        self.assertLess(worst(Cached.features(release_s=0.155))["release_ratio"], 0.1)

    def test_third_octave_spectrum(self):
        """The 4th harmonic 2 dB up: its band reads 2 dB, the level hardly moves."""
        w = worst(Cached.features(harmonic_db=2.0))
        self.assertAlmostEqual(w["spectrum_db"], 2.0, delta=0.15)
        self.assertIn("spectrum_db", metrics.over(w))
        self.assertLess(w["f0_cents"], 0.05)

    def test_noise_has_no_pitch_to_judge(self):
        ref = Cached.features(noise=True)
        self.assertLess(ref["notes"][0]["prominence_db"], metrics.F0_PROMINENCE_DB)
        self.assertIsNone(worst(Cached.features(noise=True, seed=5), ref=ref)["f0_cents"])

    def test_a_missing_pitch_fails(self):
        self.assertEqual(worst(Cached.features(noise=True))["f0_cents"], math.inf)

    def test_kit_renders(self):
        """Drums as short sine bursts (a sample starts at its start, so its phase doesn't wander)."""
        ref = Cached.features(KIT, release_s=0.05, pure=True)
        self.assertEqual(len(ref["notes"]), 8)
        w = worst(Cached.features(KIT, release_s=0.05, pure=True, seed=4, jitter_s=0.002), ref=ref, lines=KIT)
        self.assertEqual(metrics.over(w), [], w)
        w = worst(Cached.features(KIT, release_s=0.05, pure=True, gain_db=1.0), ref=ref, lines=KIT)
        self.assertEqual(metrics.over(w), ["level_db"])

    def test_onsets_ignore_a_rippling_tail(self):
        """A low note's tail ripples with its waveform; the next onset is not found in that ripple."""
        a = Cached.features(KIT, release_s=0.05)
        b = Cached.features(KIT, release_s=0.05, seed=4)
        for x, y in zip(a["notes"], b["notes"]):
            self.assertAlmostEqual(x["onset_s"], y["onset_s"], delta=0.001)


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
        status, _ = metrics.judge(dict(self.CLEAN, envelope_db=3.0), dict(self.CLEAN, envelope_db=0.8))
        self.assertEqual(status, "listen")

    def test_render_window_disagreement_fails(self):
        status, reasons = metrics.judge(self.CLEAN, self.CLEAN, dict(self.CLEAN, spectrum_db=2.0))
        self.assertEqual(status, "fail")
        self.assertIn("render window", reasons[0])


if __name__ == "__main__":
    unittest.main()
