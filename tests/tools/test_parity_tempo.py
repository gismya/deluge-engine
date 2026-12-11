"""tools/parity/tempo_grid.py (E28) on synthetic kicks: a render on the grid, one that lost frames, one running slow.
No delugemu, no Engine, nothing from the factory card."""

import array
import contextlib
import io
import math
import random
import sys
import tempfile
import unittest
import wave
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))  # run as a script too: `tests` and `tools` import from the repo root
from tools.parity import piece_reference, tempo_grid  # noqa: E402

RATE = tempo_grid.RATE
BPM = 120.0


def kicks(seconds, bpm=BPM, drop_at_s=None, drop_frames=0, slow_ppm=0.0, seed=3):
    """A 55 Hz kick with a fast decay on every beat, a little noise; `drop_frames` cut out at `drop_at_s` (as
    delugemu's dump loses them), or every beat `slow_ppm` late against the grid."""
    rng = random.Random(seed)
    beat = 60.0 / bpm * (1.0 + slow_ppm * 1e-6)
    n = int(seconds * RATE) + drop_frames
    out = array.array("d")
    for i in range(n):
        t = i / RATE
        phase = t % beat
        out.append(0.5 * math.exp(-phase * 30.0) * math.sin(2 * math.pi * 55.0 * phase) + 0.001 * (rng.random() - 0.5))
    if drop_frames:
        cut = int(drop_at_s * RATE)
        del out[cut:cut + drop_frames]
    return out


class PhasesTest(unittest.TestCase):
    def test_a_render_on_the_grid_keeps_every_span_at_zero(self):
        lags = tempo_grid.phases(kicks(24.0), BPM, span_s=6.0, max_ms=40)
        self.assertEqual([round(a) for a, _, _ in lags], [0, 6, 12, 18])
        self.assertEqual([lag for _, _, lag in lags], [0.0] * 4)
        self.assertEqual(tempo_grid.steps(lags), [])

    def test_frames_lost_step_the_render_earlier_where_they_went(self):
        lags = tempo_grid.phases(kicks(24.0, drop_at_s=13.0, drop_frames=1024), BPM, span_s=6.0, max_ms=40)
        self.assertEqual([lag for _, _, lag in lags[:2]], [0.0, 0.0])
        for _, _, lag in lags[2:]:  # the span holding the cut (12-18 s) is mostly after it
            self.assertAlmostEqual(lag, -1024 / RATE * 1000, delta=0.5)  # 23.2 ms earlier
        found = tempo_grid.steps(lags)
        self.assertEqual(len(found), 1, found)
        self.assertEqual(round(found[0][0]), 12)
        self.assertAlmostEqual(found[0][1], -23.2, delta=0.5)

    def test_the_lost_frames_put_back_as_silence_bring_the_render_back_on_the_grid(self):
        # E29: the worker records the loss at the end of the 100 ms step that lost it (13.0 s here, cut at 12.97 s).
        lossy = kicks(24.0, drop_at_s=12.97, drop_frames=1024)
        back = piece_reference.put_back(lossy, piece_reference.lost_gaps([[13.0, 1024]]))
        lags = tempo_grid.phases(back, BPM, span_s=6.0, max_ms=40)
        self.assertEqual([lag for _, _, lag in lags], [0.0] * 4)

    def test_a_loss_inside_a_sections_first_span_is_invisible(self):
        # Each span is measured against its Section's first: a cut inside that first span (1 s in, most of the span
        # after it) moves the shape every span is held against, so no span reads the 11.7 ms the cut moved them.
        lags = tempo_grid.phases(kicks(24.0, drop_at_s=1.0, drop_frames=516), BPM, span_s=6.0, max_ms=40)
        self.assertTrue(all(abs(lag) <= 1.0 for _, _, lag in lags), lags)

    def test_a_render_running_slow_drifts_later(self):
        lags = tempo_grid.phases(kicks(24.0, slow_ppm=500.0), BPM, span_s=6.0, max_ms=40)
        late = [lag for _, _, lag in lags]
        self.assertEqual(late, sorted(late))
        self.assertAlmostEqual(late[-1], 18.0 * 500e-6 * 1000, delta=1.0)  # 9 ms after 18 s

    def test_spans_never_cross_a_section_start(self):
        self.assertEqual(tempo_grid.spans(20.0, 6.0, sections=[0.0, 7.5]),
                         [(0, 0.0, 6.0), (1, 7.5, 13.5), (1, 13.5, 19.5)])
        self.assertEqual(tempo_grid.spans(13.0, 6.0), [(0, 0.0, 6.0), (0, 6.0, 12.0)])

    def test_a_first_section_starting_within_one_bin_starts_at_zero(self):
        # The Engine's first Section starts 68 us in: no empty Section 0 before it, and no span at 68 us.
        self.assertEqual(tempo_grid.spans(20.0, 6.0, sections=[6.8e-05, 7.5]),
                         [(0, 0.0, 6.0), (1, 7.5, 13.5), (1, 13.5, 19.5)])

    def test_each_section_is_measured_against_its_own_first_span(self):
        quiet = kicks(12.0)
        loud = array.array("d", (2.0 * v for v in kicks(12.0, drop_at_s=1.0, drop_frames=441)))  # 10 ms off grid
        lags = tempo_grid.phases(quiet + loud, BPM, span_s=6.0, sections=[0.0, 12.0], max_ms=40)
        self.assertEqual([lag for _, _, lag in lags], [0.0, 0.0, 0.0, 0.0])


class WavTest(unittest.TestCase):
    def test_reads_24_bit_wavs_and_takes_the_tempo_and_sections_from_a_result(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "k.wav"
            mono = kicks(2.0)
            with wave.open(str(path), "wb") as w:
                w.setnchannels(2)
                w.setsampwidth(3)
                w.setframerate(RATE)
                frames = bytearray()
                for v in mono:
                    b = int(round(v * 8388607)).to_bytes(3, "little", signed=True)
                    frames += b + b
                w.writeframes(bytes(frames))
            back = tempo_grid.read_mono(path)
            self.assertEqual(len(back), len(mono))
            self.assertAlmostEqual(max(back), max(mono), places=5)
            result = Path(tmp) / "r.json"
            result.write_text('{"recipe": {"tempo": 117.0}, "sections": [{"time_s": 0.0}, {"time_s": 32.8}]}')
            self.assertEqual(tempo_grid.recipe_grid(result), (117.0, [0.0, 32.8]))

    def test_restore_puts_back_the_losses_the_metadata_next_to_a_wav_records(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "ref-d0.wav"
            mono = kicks(18.0, drop_at_s=9.97, drop_frames=1024)
            with wave.open(str(path), "wb") as w:
                w.setnchannels(2)
                w.setsampwidth(3)
                w.setframerate(RATE)
                frames = bytearray()
                for v in mono:
                    b = int(round(v * 8388607)).to_bytes(3, "little", signed=True)
                    frames += b + b
                w.writeframes(bytes(frames))
            out = io.StringIO()
            with contextlib.redirect_stdout(out):
                tempo_grid.main(["--bpm", str(BPM), "--span", "6", str(path)])
            self.assertIn("-23.", out.getvalue())
            path.with_suffix(".json").write_text('{"dump_lost": [[10.0, 1024]], "dump_lost_frames": 1024}')
            out = io.StringIO()
            with contextlib.redirect_stdout(out):
                tempo_grid.main(["--bpm", str(BPM), "--span", "6", "--restore", str(path)])
            self.assertIn("1024 frames put back", out.getvalue())
            self.assertIn(f"{path}: no step", out.getvalue())


if __name__ == "__main__":
    unittest.main()
