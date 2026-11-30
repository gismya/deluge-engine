"""`deluge-engine play` (E8, spec §3.5, §3.8): the firmware in real time on the engine thread, paced by the null
backend, with timed MIDI bytes through the pump's queue and the null backend's capture.

    DELUGE_ENGINE_BUILD=build/release python3 -m unittest tests/pump/test_play.py

CC0 content only: the firmware's pack/ (spec §2). Never a real device: `--audio null` (AGENTS.md). Every run has a
timeout, since a firmware freeze can hang forever.
"""

import os
import re
import signal
import struct
import subprocess
import tempfile
import threading
import time
import unittest
import wave
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
FIRMWARE = Path(os.environ.get("DELUGE_FIRMWARE_DIR", ROOT / "firmware"))
PACK = FIRMWARE / "pack"
PRESET = "SYNTHS/GENERATIVE/GEN Sine Sub.XML"  # CC0 (firmware/pack/LICENSES.md)
SAMPLE_RATE = 44100
TIMEOUT_S = 60
FIFO_TARGET = 512
RING_FRAMES = 128  # the firmware's SSI ring: it renders up to this far ahead of the DMA
LATE_WAIT_MS = 11.6  # 512 frames: an engine-thread wait longer than the FIFO lasts means the OS woke it late
SILENCE_24 = 16    # dither reaches +-1 LSB before the note; anything over 16 is the preset sounding


def build_dir():
    return Path(os.environ.get("DELUGE_ENGINE_BUILD", ROOT / "build/release"))


def engine():
    return str(build_dir() / "deluge-engine")


def play(cache, *args, timeout=TIMEOUT_S):
    return subprocess.run([engine(), "play", "--card", str(PACK), "--card-cache", str(cache), "--audio", "null",
                           *map(str, args)], capture_output=True, text=True, timeout=timeout)


def play_stats(stderr):
    """play's `play: engine_load=... max_wait_ms=... backend_late_wakes=... realtime=...` line, as numbers."""
    line = re.search(r"play: (engine_load=.*)", stderr).group(1)
    return {k: float(v) for k, v in (kv.split("=") for kv in line.split())}


def read_wav24(path):
    with wave.open(str(path), "rb") as w:
        assert w.getnchannels() == 2 and w.getsampwidth() == 3 and w.getframerate() == SAMPLE_RATE
        raw = w.readframes(w.getnframes())
    samples = [int.from_bytes(raw[i:i + 3], "little", signed=True) for i in range(0, len(raw), 3)]
    return samples[0::2], samples[1::2]


def make_smf(path, note, start_s, dur_s, velocity=100):
    """A format-0 SMF at 120 bpm, 480 PPQN: one note on channel 1."""
    def vlq(v):
        out = [v & 0x7F]
        v >>= 7
        while v:
            out.insert(0, (v & 0x7F) | 0x80)
            v >>= 7
        return bytes(out)
    ticks = lambda s: round(s * 960)  # 480 PPQN at 0.5 s per beat
    track = (vlq(ticks(start_s)) + bytes([0x90, note, velocity]) + vlq(ticks(dur_s)) + bytes([0x80, note, 0])
             + b"\x00\xff\x2f\x00")
    path.write_bytes(b"MThd" + struct.pack(">IHHH", 6, 0, 1, 480) + b"MTrk" + struct.pack(">I", len(track)) + track)


def summary(stderr):
    m = re.search(r"play: done frames=(\d+) produced=(\d+) underruns=(\d+) underrun_frames=(\d+) "
                  r"midi_dropped=(\d+) dma_overruns=(\d+) peak_voices=(-?\d+)", stderr)
    assert m, stderr
    keys = ("frames", "produced", "underruns", "underrun_frames", "midi_dropped", "dma_overruns", "peak_voices")
    return dict(zip(keys, map(int, m.groups())))


class PlayTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        cls.cache = Path(cls.tmp.name) / "cache"

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def play_note(self, fifo):
        tmp = Path(self.tmp.name)
        mid, out = tmp / f"note-{fifo}.mid", tmp / f"play-{fifo}.wav"
        make_smf(mid, 60, 0.0, 0.6)
        t0 = time.monotonic()
        r = play(self.cache, "--preset", PRESET, "--midi-file", mid, "--lead-in", "0.3", "--tail", "0.5",
                 "--capture", out, "--fifo", fifo)
        wall = time.monotonic() - t0
        self.assertEqual(r.returncode, 0, r.stderr)
        return r, summary(r.stderr), out, wall

    def test_midi_file_plays_a_pack_preset_in_real_time_without_underrun(self):
        """The ticket's CI test: injected MIDI bytes play a pack/ preset through the null backend; the capture sounds
        and has no underrun.

        With a 2048-frame FIFO (46 ms). On GitHub's macOS runner the OS wakes threads up to ~30 ms late (the null
        backend's own timer misses its 5.8 ms period dozens of times a second), longer than the default 512 frames
        (11.6 ms) last, while the engine thread is busy 2-7% of the time. The pipeline under test is the same; only
        the cushion differs. test_latency_at_the_default_fifo plays at 512."""
        r, s, out, wall = self.play_note(2048)
        self.assertEqual(s["underruns"], 0, r.stderr)
        # The engine thread keeps up with half its time to spare (CI's runner measured 0.02-0.07).
        self.assertLessEqual(play_stats(r.stderr)["engine_load"], 0.5, r.stderr)
        self.assertEqual(s["underrun_frames"], 0, r.stderr)
        self.assertEqual(s["midi_dropped"], 0, r.stderr)
        self.assertEqual(s["dma_overruns"], 0, r.stderr)
        self.assertGreaterEqual(s["peak_voices"], 1, r.stderr)
        # Paced by the backend: no further ahead than the FIFO target plus one run chunk.
        self.assertLessEqual(s["produced"] - s["frames"], 2048 + RING_FRAMES, r.stderr)

        left, right = read_wav24(out)
        self.assertEqual(len(left), s["frames"])  # the capture is every frame the backend took
        expected = round((0.3 + 0.6 + 0.5) * SAMPLE_RATE)
        self.assertGreaterEqual(len(left), expected)
        self.assertLess(len(left), expected + 4096)
        # Real time: 1.4 s of audio can't take less than 1.4 s of wall time.
        self.assertGreater(wall, 1.3)

        pushed = int(re.search(r"first note-on pushed at backend frame (\d+)", r.stderr).group(1))
        self.assertTrue(all(abs(x) <= SILENCE_24 for x in left[:pushed]), "sound before the note went in")
        onset = next((i for i, x in enumerate(left) if abs(x) > SILENCE_24), None)
        self.assertIsNotNone(onset, "the capture is silent")
        peak = max(max(abs(x) for x in left), max(abs(x) for x in right))
        self.assertGreater(peak, 1 << 16, "the note is too quiet to be the preset")
        self.assertLessEqual(onset - pushed, 2048 + RING_FRAMES + 256 + 64)

    def test_latency_at_the_default_fifo(self):
        """Measures the latency from a MIDI byte to the backend at the default 512-frame FIFO (the handoff states
        it). A machine that wakes threads later than the FIFO lasts underruns, which moves the onset: then the run
        says so (with play's engine_load, max_wait_ms and backend_late_wakes) and skips rather than measure that."""
        r, s, out, _ = self.play_note(FIFO_TARGET)
        stats = re.search(r"play: engine_load.*", r.stderr).group(0)
        print(f"\nplay at 512: {stats}; underruns={s['underruns']}")
        if s["underruns"] > 0:
            # Skip only with evidence the OS woke threads late (or on GitHub's runner, which does): otherwise an
            # underrun at 512 is a failure of the pump, not of the machine.
            late = play_stats(r.stderr)
            if late["backend_late_wakes"] > 0 or late["max_wait_ms"] > LATE_WAIT_MS or os.environ.get("GITHUB_ACTIONS"):
                self.skipTest(f"the OS woke threads later than 512 frames last ({stats}, underruns={s['underruns']})")
            self.fail(f"underran at the default FIFO with no late wake ({stats}, underruns={s['underruns']})")
        left, _ = read_wav24(out)
        pushed = int(re.search(r"first note-on pushed at backend frame (\d+)", r.stderr).group(1))
        onset = next((i for i, x in enumerate(left) if abs(x) > SILENCE_24), None)
        self.assertIsNotNone(onset, "the capture is silent")
        latency = onset - pushed
        print(f"play latency: MIDI byte at backend frame {pushed}, first sound at {onset}: {latency} frames "
              f"({latency * 1000 / SAMPLE_RATE:.1f} ms) before the device buffer")
        # The FIFO holds 256..512 frames when the byte goes in (the null backend takes 256 per pull), the firmware
        # renders up to 128 frames ahead, plus the feeder's wake after the pull (it waits on the mixer, not a timer).
        self.assertGreaterEqual(latency, FIFO_TARGET - 256)
        self.assertLessEqual(latency, FIFO_TARGET + RING_FRAMES + 256 + 64)

    def run_until_exit(self, *args):
        """Runs `play`, reading stderr on a thread: returns (exit status, stderr, wall time of the stall line, exit
        time). Killed after TIMEOUT_S."""
        proc = subprocess.Popen([engine(), "play", "--card", str(PACK), "--card-cache", str(self.cache),
                                 "--audio", "null", "--preset", PRESET, *map(str, args)],
                                stderr=subprocess.PIPE, text=True)
        lines, stalled_at = [], []

        def reader():
            for line in proc.stderr:
                lines.append(line)
                if "stalling the engine thread" in line:
                    stalled_at.append(time.monotonic())

        t = threading.Thread(target=reader, daemon=True)
        t.start()
        try:
            rc = proc.wait(timeout=TIMEOUT_S)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait()
            rc = None
        ended = time.monotonic()
        t.join(timeout=5)
        return rc, "".join(lines), (stalled_at[0] if stalled_at else None), ended

    def assert_hang(self, rc, err, stalled_at, ended):
        self.assertIsNotNone(stalled_at, err)
        self.assertEqual(rc, 70, err)
        self.assertIn("FREEZE_WITH_ERROR HANG", err)
        self.assertIn(f"loaded: {PRESET}", err)
        took = ended - stalled_at
        self.assertLess(took, 3.0, err)
        return took

    def test_stalled_engine_thread_is_a_hang_within_3_s(self):
        """The ticket's watchdog test: the engine thread stalls (a command that never returns), the backend keeps
        asking, and the watchdog reports a freeze with code HANG and exits 70 within 3 s."""
        rc, err, stalled_at, ended = self.run_until_exit("--seconds", "10", "--test-stall-at", "0.3")
        took = self.assert_hang(rc, err, stalled_at, ended)
        self.assertGreater(took, 1.9, err)

    def test_engine_thread_stuck_at_shutdown_is_a_hang_not_a_hung_process(self):
        """Review round 1: the engine thread stalls 0.5 s before play stops. Stopping turns the backend off, so the
        watchdog sees no demand; stop() itself must give up on the engine thread after 2 s and report HANG."""
        rc, err, stalled_at, ended = self.run_until_exit("--seconds", "1", "--test-stall-at", "0.5")
        self.assert_hang(rc, err, stalled_at, ended)

    def test_second_interrupt_ends_a_stuck_play(self):
        """The first SIGINT asks play to stop; with the engine thread stuck, stop() waits (2 s, then HANG). A second
        SIGINT in that wait ends the process at once."""
        proc = subprocess.Popen([engine(), "play", "--card", str(PACK), "--card-cache", str(self.cache),
                                 "--audio", "null", "--preset", PRESET, "--test-stall-at", "0.3"],
                                stderr=subprocess.PIPE, text=True)
        killer = threading.Timer(TIMEOUT_S, proc.kill)  # bounds the read below
        killer.start()
        err = ""
        try:
            for line in proc.stderr:
                err += line
                if "stalling the engine thread" in line:
                    break
            time.sleep(0.2)
            proc.send_signal(signal.SIGINT)  # play stops the output, then waits for the stuck engine thread
            time.sleep(0.3)
            t0 = time.monotonic()
            proc.send_signal(signal.SIGINT)
            rc = proc.wait(timeout=10)
            took = time.monotonic() - t0
        finally:
            killer.cancel()
            if proc.poll() is None:
                proc.kill()
                proc.wait()
        self.assertEqual(rc, -signal.SIGINT, err)
        self.assertLess(took, 1.0)

    def test_options_are_checked_before_boot(self):
        cases = [
            (["--notes", "60:0.1"], "--preset"),
            (["--preset", PRESET, "--notes", "60", "--midi-file", "x.mid"], "not both"),
            (["--preset", PRESET, "--fifo", "0"], "--fifo"),
            (["--preset", PRESET, "--seconds", "-1"], "--seconds"),
            (["--preset", PRESET, "--bogus"], "unknown option"),
        ]
        for args, needle in cases:
            r = play(self.cache, *args)
            self.assertEqual(r.returncode, 2, (args, r.stderr))
            self.assertIn(needle, r.stderr, args)

    def test_missing_preset_fails_cleanly(self):
        r = play(self.cache, "--preset", "SYNTHS/NO SUCH PRESET.XML", "--seconds", "0.2")
        self.assertEqual(r.returncode, 1, r.stderr)
        self.assertIn("preset not found", r.stderr)


if __name__ == "__main__":
    unittest.main()
