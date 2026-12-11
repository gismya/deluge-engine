"""Audio output tests (E21, spec §3.8): the mixer, the FIFO, the null backend with file capture, output listing.

    DELUGE_ENGINE_BUILD=build/release python3 -m unittest tests/pump/test_pump.py

No test here opens a real output device (AGENTS.md: no speakers). `--audio` is only ever `null`, or a name that
matches no device, which fails at the lookup before anything is opened.
"""

import math
import subprocess
import sys
import tempfile
import unittest
import wave
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))  # run as a script too: `tests` and `tools` import from the repo root
from tests.helpers import build_dir  # noqa: E402

TIMEOUT_S = 60
SAMPLE_RATE = 44100
FULL_SCALE_24 = (1 << 23) - 1
NO_SUCH_OUTPUT = "deluge-engine test: no such output"


def run(binary, *args, timeout=TIMEOUT_S):
    return subprocess.run([str(build_dir() / binary), *args], capture_output=True, text=True, timeout=timeout)


def read_wav24(path):
    with wave.open(str(path), "rb") as w:
        assert w.getnchannels() == 2 and w.getsampwidth() == 3 and w.getframerate() == SAMPLE_RATE
        raw = w.readframes(w.getnframes())
    samples = [int.from_bytes(raw[i:i + 3], "little", signed=True) for i in range(0, len(raw), 3)]
    return samples[0::2], samples[1::2]


def expected_tone(n, freq, amplitude):
    """The tone's documented signal: a sine on the left, a cosine on the right, in 24-bit units."""
    phase = 2.0 * math.pi * freq * n / SAMPLE_RATE
    a = amplitude * FULL_SCALE_24
    return round(a * math.sin(phase)), round(a * math.cos(phase))


class ToneCaptureTests(unittest.TestCase):
    """The ticket's CI test: a test source plays a sine through the null backend into a file, with no gap."""

    def assert_gapless_tone(self, path, freq, amplitude, min_frames):
        left, right = read_wav24(path)
        self.assertGreaterEqual(len(left), min_frames)
        worst = 0
        for n in range(len(left)):
            el, er = expected_tone(n, freq, amplitude)
            worst = max(worst, abs(left[n] - el), abs(right[n] - er))
            if worst > 1:
                self.fail(f"frame {n}: got ({left[n]}, {right[n]}), expected ({el}, {er}): a gap, a repeat or "
                          f"a wrong sample")
        return len(left)

    def test_sine_through_null_backend_capture_has_no_gap(self):
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp) / "tone.wav"
            r = run("deluge-engine", "tone", "--audio", "null", "--capture", out, "--seconds", "1.0",
                    "--freq", "441", "--amplitude", "0.5")
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assert_gapless_tone(out, 441, 0.5, SAMPLE_RATE)

    def test_sine_through_fifo_and_null_backend_has_no_gap(self):
        """The path E8's engine thread takes: a producer thread fills the FIFO, the null backend drains it."""
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp) / "tone.wav"
            r = run("deluge-engine", "tone", "--audio", "null", "--capture", out, "--seconds", "1.0",
                    "--freq", "1000", "--amplitude", "0.25", "--via-fifo")
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertIn("underruns=0", r.stderr)
            self.assert_gapless_tone(out, 1000, 0.25, SAMPLE_RATE)

    def test_null_backend_runs_in_real_time(self):
        """The null backend's timer pulls frames at the device rate, not as fast as it can."""
        import time
        t0 = time.monotonic()
        r = run("deluge-engine", "tone", "--audio", "null", "--seconds", "0.5")
        elapsed = time.monotonic() - t0
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertGreaterEqual(elapsed, 0.45)

    def test_capture_needs_the_null_backend(self):
        r = run("deluge-engine", "tone", "--audio", NO_SUCH_OUTPUT, "--capture", "/nonexistent/x.wav")
        self.assertEqual(r.returncode, 2, r.stderr)
        self.assertIn("--capture", r.stderr)

    def test_empty_audio_value_is_refused(self):
        r = run("deluge-engine", "tone", "--audio", "")
        self.assertEqual(r.returncode, 2, r.stderr)

    def test_unwritable_capture_fails_before_playing(self):
        r = run("deluge-engine", "tone", "--audio", "null", "--capture", "/nonexistent-dir/x.wav")
        self.assertEqual(r.returncode, 1, r.stderr)
        self.assertIn("x.wav", r.stderr)


class OutputListTests(unittest.TestCase):
    """CoreAudio is built and its output list is read. Nothing opens a device."""

    def test_outputs_lists_each_output_once_with_at_most_one_default(self):
        r = run("deluge-engine", "outputs")
        self.assertEqual(r.returncode, 0, r.stderr)
        lines = [line for line in r.stdout.splitlines() if line]
        uids = set()
        defaults = 0
        for line in lines:
            fields = line.split("\t")
            self.assertIn(len(fields), (2, 3), line)
            name, uid = fields[0], fields[1]
            self.assertTrue(name and uid, line)
            self.assertNotIn(uid, uids)
            uids.add(uid)
            if len(fields) == 3:
                self.assertEqual(fields[2], "default", line)
                defaults += 1
        self.assertLessEqual(defaults, 1)

    def test_unknown_output_name_fails_at_lookup(self):
        r = run("deluge-engine", "tone", "--audio", NO_SUCH_OUTPUT, "--seconds", "0.1")
        self.assertEqual(r.returncode, 1, r.stderr)
        self.assertIn("no audio output named", r.stderr)

    def test_output_watch_installs_and_removes(self):
        r = run("test_pump", "--watch-outputs")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)


class PumpUnitTests(unittest.TestCase):
    def test_unit_suite(self):
        r = run("test_pump", "--unit")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("all passed", r.stdout)

    def test_player_unit_suite(self):
        """E16: the WAV reader, the player's cues and lock-free swap, Mixer.waitForPull, the output switch."""
        r = run("test_player", "--unit")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("all passed", r.stdout)

    def test_pump_watchdog_reports_a_stalled_engine_thread_within_3_s(self):
        r = run("test_pump", "--pump-hang")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("hang ok", r.stdout)


if __name__ == "__main__":
    unittest.main()
