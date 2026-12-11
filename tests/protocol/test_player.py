"""The Render player over the protocol (E16, spec §3.8, §6.5, §7.4, §7.5): Play, Seek, Stop, Position, a .wav
Audition, Devices and SetDevices, through `deluge-engine serve --audio null --capture WAV`.

    DELUGE_ENGINE_BUILD=build/release python3 tools/proto_env.py ... -m unittest tests/protocol/test_player.py

The WAVs are generated here (no factory content). Each frame says where it came from: the left sample is the file's
frame number + 1, the right sample is the file's marker, so the capture shows exactly which file played which frame,
and any gap, repeat or silence. Never a real device: `--audio null` (AGENTS.md). Every serve has a timeout.
"""

import os
import struct
import sys
import tempfile
import threading
import time
import unittest
import wave
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))  # run as a script too: `tests` and `tools` import from the repo root
sys.path.insert(0, str(ROOT / "tools"))

import engine_client  # noqa: E402
from proto_gen import engine_pb2 as pb  # noqa: E402
from tests.helpers import build_dir  # noqa: E402

SAMPLE_RATE = 44100
TIMEOUT_S = 30
NO_SUCH_OUTPUT = "deluge-engine test: no such output"
MARK_A, MARK_B, MARK_SAMPLE = 7, -7, 3


def engine_binary():
    return build_dir() / "deluge-engine"


def write_ramp(path, seconds, marker, rate=SAMPLE_RATE):
    """A 24-bit stereo WAV: frame n is (n + 1, marker)."""
    frames = int(seconds * rate)
    raw = bytearray()
    m = struct.pack("<i", marker)[:3]
    for n in range(frames):
        raw += struct.pack("<i", n + 1)[:3] + m
    with wave.open(str(path), "wb") as w:
        w.setnchannels(2)
        w.setsampwidth(3)
        w.setframerate(rate)
        w.writeframes(bytes(raw))
    return frames


def read_capture(path):
    with wave.open(str(path), "rb") as w:
        assert w.getnchannels() == 2 and w.getsampwidth() == 3 and w.getframerate() == SAMPLE_RATE
        raw = w.readframes(w.getnframes())
    s = [int.from_bytes(raw[i:i + 3], "little", signed=True) for i in range(0, len(raw), 3)]
    return list(zip(s[0::2], s[1::2]))


def segments(frames):
    """Runs of the capture: (marker, first file frame, length) for each contiguous run of one file, (0, 0, length)
    for silence. A run breaks when the marker changes or the file frame doesn't follow the last one."""
    out = []
    for left, right in frames:
        mark = right if (left, right) != (0, 0) else 0
        if out:
            m, start, length = out[-1]
            if m == mark and (mark == 0 or left == start + length + 1):
                out[-1] = (m, start, length + 1)
                continue
        out.append((mark, left - 1 if mark else 0, 1))
    return out


def kind(msg):
    return msg.WhichOneof("kind")


class Session:
    """A serve with the null backend capturing to a file, and a thread that reads every message with its time."""

    def __init__(self, tmp, *extra, audio="null", capture=True):
        self.capture = Path(tmp) / f"capture-{time.monotonic_ns()}.wav"
        args = (["--capture", str(self.capture)] if capture else []) + list(extra)
        self.client = engine_client.EngineClient(engine_binary(), audio=audio, extra_args=args,
                                                 connect_timeout=TIMEOUT_S)
        self.messages = []  # (monotonic time, FromEngine)
        self.lock = threading.Condition()
        self.reader = None
        self.closed = False

    def __enter__(self):
        self.client.start()
        self.reader = threading.Thread(target=self._read, daemon=True)
        self.reader.start()
        return self

    def _read(self):
        while True:
            try:
                msg = engine_client.read_frame(self.client.sock, pb.FromEngine, timeout=TIMEOUT_S)
            except Exception:
                with self.lock:
                    self.closed = True
                    self.lock.notify_all()
                return
            with self.lock:
                self.messages.append((time.monotonic(), msg))
                self.lock.notify_all()

    def send(self, **kw):
        self.client.send(pb.ToEngine(**kw))

    def wait_for(self, predicate, timeout=5.0, since=0):
        """The first message from index `since` on that matches; returns (index, time, msg)."""
        deadline = time.monotonic() + timeout
        with self.lock:
            i = since
            while True:
                while i < len(self.messages):
                    t, msg = self.messages[i]
                    if predicate(msg):
                        return i, t, msg
                    i += 1
                remaining = deadline - time.monotonic()
                if remaining <= 0 or self.closed:
                    raise AssertionError(f"no matching message in {timeout} s; got {self.kinds(since)}\n"
                                         f"{self.client.stderr_text()}")
                self.lock.wait(remaining)

    def mark(self):
        with self.lock:
            return len(self.messages)

    def since(self, i, k=None):
        with self.lock:
            return [(t, m) for t, m in self.messages[i:] if k is None or kind(m) == k]

    def kinds(self, since=0):
        return sorted({kind(m) for _, m in self.since(since)})

    def positions_reaching(self, seconds, timeout=TIMEOUT_S):
        return self.wait_for(lambda m: kind(m) == "position" and m.position.time_s >= seconds, timeout)

    def shutdown(self):
        """Shutdown, then wait for serve to exit and close its end, so the reader sees the end of the stream (a socket
        closed under a blocked read doesn't wake it)."""
        self.send(shutdown=pb.Shutdown())
        rc = self.client.proc.wait(timeout=TIMEOUT_S)
        if self.reader is not None:
            self.reader.join(timeout=5)
        return rc

    def __exit__(self, *exc):
        self.client.close()


class PlayerTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        tmp = Path(cls.tmp.name)
        cls.a, cls.b = tmp / "render-a.wav", tmp / "render-b.wav"
        cls.a_frames = write_ramp(cls.a, 10.0, MARK_A)
        cls.b_frames = write_ramp(cls.b, 10.0, MARK_B)
        cls.card = tmp / "card"
        (cls.card / "SAMPLES").mkdir(parents=True)
        write_ramp(cls.card / "SAMPLES" / "Ramp.wav", 2.0, MARK_SAMPLE)
        write_ramp(cls.card / "SAMPLES" / "Ramp22k.wav", 2.0, MARK_SAMPLE, rate=22050)
        cls.silence = tmp / "silence.wav"  # a clock: Positions without adding anything to the capture
        with wave.open(str(cls.silence), "wb") as w:
            w.setnchannels(2)
            w.setsampwidth(3)
            w.setframerate(SAMPLE_RATE)
            w.writeframes(bytes(6 * SAMPLE_RATE * 2))

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def finish(self, s):
        self.assertEqual(s.shutdown(), 0, s.client.stderr_text())
        return read_capture(s.capture)

    def test_switch_from_a_to_b_at_5_s_leaves_no_gap(self):
        """The ticket's CI test: play Render A, switch to B at 5 s; the capture is A, then B from 5 s, no silence."""
        with Session(self.tmp.name) as s:
            s.send(play=pb.Play(wav_path=str(self.a), position_s=0.0))
            s.positions_reaching(4.9)
            s.send(play=pb.Play(wav_path=str(self.b), position_s=5.0))
            s.wait_for(lambda m: kind(m) == "position" and m.position.wav_path == str(self.b)
                       and m.position.time_s >= 5.5)
            s.send(stop=pb.Stop())
            time.sleep(0.2)
            frames = self.finish(s)
        runs = [r for r in segments(frames)]
        sounding = [r for r in runs if r[0] != 0]
        self.assertGreaterEqual(len(sounding), 2, runs[:10])
        a, b = sounding[0], sounding[1]
        self.assertEqual(a[0], MARK_A, runs[:10])
        self.assertEqual(a[1], 0, "A starts at its first frame")
        self.assertGreaterEqual(a[2], int(4.9 * SAMPLE_RATE), "A plays until the switch")
        self.assertEqual(b[0], MARK_B, runs[:10])
        self.assertEqual(b[1], 5 * SAMPLE_RATE, "B starts at 5 s")
        self.assertGreaterEqual(b[2], int(0.5 * SAMPLE_RATE))
        ia = runs.index(a)
        self.assertEqual(runs[ia + 1], b, f"something between A and B: {runs[ia:ia + 3]}")
        self.assertEqual(len(sounding), 2, runs)  # and only silence after the Stop

    def test_position_advances_at_the_files_rate_about_10_times_a_second(self):
        with Session(self.tmp.name) as s:
            m0 = s.mark()
            s.send(play=pb.Play(wav_path=str(self.a), position_s=1.0))
            _, _, first = s.wait_for(lambda m: kind(m) == "position")
            self.assertAlmostEqual(first.position.time_s, 1.0, places=4)  # sent when it's cued
            s.positions_reaching(3.0)  # two seconds of the file played
            positions = [(t, m.position) for t, m in s.since(m0, "position")]
            self.assertTrue(all(p.wav_path == str(self.a) for _, p in positions))
            times = [p.time_s for _, p in positions]
            self.assertEqual(times, sorted(times))
            # About 10 a second (spec §6.5), counted over the stretch of the file actually observed, between the
            # first tick and the last. The ticks come from the audio clock (every 4410 frames played), so the count
            # follows the file whatever the OS does to the player thread's wake-ups.
            ticks = positions[1:]
            span = ticks[-1][1].time_s - ticks[0][1].time_s
            self.assertGreaterEqual(len(ticks), 15, positions)
            per_second = (len(ticks) - 1) / span
            self.assertGreater(per_second, 8.0, positions)
            self.assertLess(per_second, 12.0, positions)
            # And the file advances at its own rate against wall time, measured over the same observed stretch.
            # The null backend plays at wall rate and never faster; a late OS wake makes it lag, not race.
            (t0, p0), (t1, p1) = ticks[0], ticks[-1]
            rate = (p1.time_s - p0.time_s) / (t1 - t0)
            self.assertGreater(rate, 0.8, positions)
            self.assertLess(rate, 1.1, positions)
            self.finish(s)

    def test_seek_and_stop(self):
        with Session(self.tmp.name) as s:
            s.send(play=pb.Play(wav_path=str(self.a), position_s=0.0))
            s.positions_reaching(0.5)
            s.send(seek=pb.Seek(position_s=8.0))
            s.positions_reaching(8.3)
            s.send(stop=pb.Stop())
            time.sleep(0.3)
            after = s.mark()
            time.sleep(0.5)
            self.assertEqual(s.since(after, "position"), [], "Position after Stop")
            frames = self.finish(s)
        sounding = [r for r in segments(frames) if r[0] != 0]
        self.assertEqual(len(sounding), 2, sounding)
        first, second = sounding
        self.assertEqual((first[0], first[1]), (MARK_A, 0))
        self.assertEqual((second[0], second[1]), (MARK_A, 8 * SAMPLE_RATE))
        runs = segments(frames)
        self.assertEqual(runs[runs.index(first) + 1], second, "a seek leaves no gap")
        self.assertEqual(runs[-1][0], 0, "silence after Stop")

    def test_the_end_of_a_file_sends_its_last_position_and_a_seek_plays_it_again(self):
        with Session(self.tmp.name) as s:
            s.send(play=pb.Play(wav_path=str(self.a), position_s=9.6))
            _, _, last = s.wait_for(lambda m: kind(m) == "position" and m.position.time_s >= 10.0, timeout=5)
            self.assertAlmostEqual(last.position.time_s, self.a_frames / SAMPLE_RATE, places=6)
            after = s.mark()
            time.sleep(0.5)
            self.assertEqual(s.since(after, "position"), [], "quiet after the end")
            # The GUI still shows it playing: a Seek on the timeline plays it again from there.
            s.send(seek=pb.Seek(position_s=9.8))
            s.wait_for(lambda m: kind(m) == "position" and m.position.time_s >= 10.0, since=after)
            s.send(stop=pb.Stop())
            frames = self.finish(s)
        sounding = [r for r in segments(frames) if r[0] != 0]
        self.assertEqual(sounding, [(MARK_A, int(9.6 * SAMPLE_RATE), self.a_frames - int(9.6 * SAMPLE_RATE)),
                                    (MARK_A, int(9.8 * SAMPLE_RATE), self.a_frames - int(9.8 * SAMPLE_RATE))])

    def test_a_seek_after_the_end_finds_a_deleted_file_gone(self):
        """E16 review: an ended Render gets no ticks, so a file deleted after its end is found at the Seek, before any
        of it plays again."""
        doomed = Path(self.tmp.name) / "ended.wav"
        write_ramp(doomed, 1.0, MARK_A)
        with Session(self.tmp.name) as s:
            s.send(play=pb.Play(wav_path=str(doomed), position_s=0.5))
            s.wait_for(lambda m: kind(m) == "position" and m.position.time_s >= 1.0, timeout=15)
            time.sleep(0.2)
            os.remove(doomed)
            after = s.mark()
            s.send(seek=pb.Seek(position_s=0.2))
            _, _, err = s.wait_for(lambda m: kind(m) == "error", since=after, timeout=10)
            self.assertEqual(err.error.command, "play")
            self.assertIn(str(doomed), err.error.message)
            self.assertEqual(s.since(after, "position"), [])
            frames = self.finish(s)
        sounding = [r for r in segments(frames) if r[0] != 0]
        self.assertEqual(sounding, [(MARK_A, int(0.5 * SAMPLE_RATE), int(0.5 * SAMPLE_RATE))])

    def test_deleting_the_playing_file_stops_playback_cleanly(self):
        doomed = Path(self.tmp.name) / "doomed.wav"
        write_ramp(doomed, 10.0, MARK_A)
        with Session(self.tmp.name) as s:
            s.send(play=pb.Play(wav_path=str(doomed), position_s=0.0))
            s.positions_reaching(0.5)
            os.remove(doomed)
            gone = time.monotonic()
            _, t, err = s.wait_for(lambda m: kind(m) == "error", timeout=3)
            self.assertEqual(err.error.command, "play")
            self.assertIn(str(doomed), err.error.message)
            self.assertLess(t - gone, 1.0)
            after = s.mark()
            time.sleep(0.4)
            self.assertEqual(s.since(after, "position"), [])
            # serve goes on: it plays the next file.
            s.send(play=pb.Play(wav_path=str(self.b), position_s=0.0))
            s.wait_for(lambda m: kind(m) == "position" and m.position.wav_path == str(self.b)
                       and m.position.time_s >= 0.3, since=after)
            s.send(stop=pb.Stop())
            time.sleep(0.2)
            frames = self.finish(s)
        runs = segments(frames)
        sounding = [r for r in runs if r[0] != 0]
        self.assertEqual([r[0] for r in sounding], [MARK_A, MARK_B])
        self.assertEqual(runs[runs.index(sounding[0]) + 1][0], 0, "silence after the file went")

    def test_bad_plays_are_errors_and_serve_goes_on(self):
        not_wav = Path(self.tmp.name) / "not.wav"
        not_wav.write_text("not a wav")
        with Session(self.tmp.name) as s:
            for path, pos, words in [(Path(self.tmp.name) / "missing.wav", 0.0, "missing.wav"),
                                     (not_wav, 0.0, "not a WAV"), (self.a, float("nan"), "position_s"),
                                     ("", 0.0, "wav_path")]:
                m0 = s.mark()
                s.send(play=pb.Play(wav_path=str(path), position_s=pos))
                _, _, err = s.wait_for(lambda m: kind(m) == "error", since=m0)
                self.assertEqual(err.error.command, "play")
                self.assertIn(words, err.error.message)
            s.send(seek=pb.Seek(position_s=1.0))  # nothing plays: nothing happens
            s.send(stop=pb.Stop())
            m0 = s.mark()
            s.send(play=pb.Play(wav_path=str(self.a), position_s=0.0))
            s.wait_for(lambda m: kind(m) == "position", since=m0)
            self.assertNotIn("error", s.kinds(m0))
            self.finish(s)

    def test_wav_audition_plays_from_the_card_folder_for_ms(self):
        with Session(self.tmp.name, "--card", str(self.card)) as s:
            s.send(audition=pb.Audition(path="SAMPLES/Ramp.wav", note=60, velocity=100, ms=200))
            # Wait in audio time, not wall time (a loaded machine plays late): the player's thread cues the audition
            # before it takes this Play, so 0.5 s of the silent file means the 0.2 s audition has played out.
            s.send(play=pb.Play(wav_path=str(self.silence), position_s=0.0))
            s.positions_reaching(0.5)
            s.send(stop=pb.Stop())
            m0 = s.mark()
            s.send(audition=pb.Audition(path="SAMPLES/Missing.wav", note=60, velocity=100, ms=200))
            _, _, err = s.wait_for(lambda m: kind(m) == "error", since=m0)
            self.assertEqual(err.error.command, "audition")
            m0 = s.mark()
            s.send(audition=pb.Audition(path="/etc/hosts.wav", note=60, velocity=100, ms=200))
            _, _, err = s.wait_for(lambda m: kind(m) == "error", since=m0)
            self.assertIn("relative", err.error.message)
            m0 = s.mark()  # a preset audition is the live Engine's (E12): not here yet
            s.send(audition=pb.Audition(path="SYNTHS/X.XML", note=60, velocity=100, ms=200))
            _, _, err = s.wait_for(lambda m: kind(m) == "error", since=m0)
            self.assertEqual(err.error.command, "audition")
            self.assertFalse([p for _, p in s.since(0, "position") if p.position.wav_path != str(self.silence)],
                             "an audition sends no Position")
            frames = self.finish(s)
        sounding = [(i, f) for i, f in enumerate(frames) if f != (0, 0)]
        full = [f for _, f in sounding if f[1] == MARK_SAMPLE]
        cut = 200 * SAMPLE_RATE // 1000
        fade = 441
        self.assertEqual(len(sounding), cut, "the audition plays for ms")
        self.assertEqual(len(full), cut - fade)
        self.assertEqual(full[0][0], 1)  # from its first frame
        self.assertEqual(sounding[-1][0] - sounding[0][0], cut - 1, "contiguous")
        tail = [f for _, f in sounding[-fade:]]
        self.assertTrue(all(abs(r) < MARK_SAMPLE for _, r in tail[-fade // 2:]), "it fades out")

    def audition_range(self, path, start, end, ms=0):
        """The frames one ranged .wav audition plays: (index in the capture, (left, right)) for each sounding frame."""
        with Session(self.tmp.name, "--card", str(self.card)) as s:
            s.send(audition=pb.Audition(path=path, note=60, velocity=100, ms=ms, start_frame=start, end_frame=end))
            s.send(play=pb.Play(wav_path=str(self.silence), position_s=0.0))  # a clock, as above
            s.positions_reaching(1.0)
            s.send(stop=pb.Stop())
            self.assertFalse([m for _, m in s.since(0, "error")])
            frames = self.finish(s)
        return [(i, f) for i, f in enumerate(frames) if f != (0, 0)]

    def test_wav_audition_plays_a_frame_range(self):
        """E58 (spec-v2 §13.6, hearing a slice): Audition's start_frame and end_frame, in the file's own frames."""
        fade = 441
        sounding = self.audition_range("SAMPLES/Ramp.wav", 22050, 33075)
        self.assertEqual(len(sounding), 11025, "the range's frames")
        self.assertEqual([f[0] for _, f in sounding[:3]], [22051, 22052, 22053], "from start_frame")
        self.assertEqual(sounding[-fade - 1][1][0], 33075 - fade, "up to end_frame, its last frames faded")
        self.assertEqual(sounding[-1][0] - sounding[0][0], 11025 - 1, "contiguous")
        # A 22.05 kHz file: its frames, played at 44.1 kHz.
        sounding = self.audition_range("SAMPLES/Ramp22k.wav", 11025, 22050)
        self.assertEqual(len(sounding), 22050)
        self.assertEqual(sounding[0][1][0], 11026, "source frame 11025 first")
        # end_frame 0: to the file's end; ms still caps a range.
        self.assertEqual(len(self.audition_range("SAMPLES/Ramp.wav", 88200 - 4410, 0)), 4410)
        self.assertEqual(len(self.audition_range("SAMPLES/Ramp.wav", 4410, 44100, ms=100)), 4410)

    def test_a_wav_audition_range_outside_the_file_is_an_error(self):
        with Session(self.tmp.name, "--card", str(self.card)) as s:
            for start, end, why in ((100, 100, "isn't before"), (200, 100, "isn't before"),
                                    (0, 88201, "outside"), (88200, 0, "outside")):
                m0 = s.mark()
                s.send(audition=pb.Audition(path="SAMPLES/Ramp.wav", note=60, velocity=100, start_frame=start,
                                            end_frame=end))
                _, _, err = s.wait_for(lambda m: kind(m) == "error", since=m0)
                self.assertEqual(err.error.command, "audition")
                self.assertIn(why, err.error.message)
            self.finish(s)

    def test_devices_at_start_and_set_devices_keeps_the_null_output(self):
        import subprocess
        listed = subprocess.run([str(engine_binary()), "outputs"], capture_output=True, text=True, timeout=TIMEOUT_S)
        self.assertEqual(listed.returncode, 0, listed.stderr)
        names = [line.split("\t")[0] for line in listed.stdout.splitlines() if line]
        with Session(self.tmp.name) as s:
            i, _, dev = s.wait_for(lambda m: kind(m) == "devices")
            self.assertEqual(kind(s.since(0)[0][1]), "devices", "Devices comes right after Hello")
            self.assertEqual(list(dev.devices.audio_outputs), names)
            s.send(play=pb.Play(wav_path=str(self.a), position_s=0.0))
            s.positions_reaching(0.3)
            m0 = s.mark()
            # --audio null pins the null backend: nothing is opened, playback goes on, no error.
            s.send(set_devices=pb.SetDevices(audio_output=NO_SUCH_OUTPUT))
            s.send(set_devices=pb.SetDevices(audio_output=""))
            s.positions_reaching(0.9)
            self.assertNotIn("error", s.kinds(m0))
            s.send(stop=pb.Stop())
            stderr = s.client.stderr_text()
            self.finish(s)
        self.assertIn("keeping the null output", stderr)
        frames = read_capture(s.capture)
        sounding = [r for r in segments(frames) if r[0] != 0]
        self.assertEqual(len(sounding), 1, sounding)  # one unbroken run through both SetDevices

    def test_an_output_that_fails_to_open_leaves_serve_running(self):
        """A name that matches no output fails at the lookup, before anything is opened (E21)."""
        # Not --audio null, so nothing pins the null output: this test must send no SetDevices. The OutputSwitch plays
        # the system default after a failed select, which would reach the speakers (AGENTS.md). The switch's
        # fallbacks are tested with a fake opener in tests/pump/test_player.cpp.
        with Session(self.tmp.name, audio=NO_SUCH_OUTPUT, capture=False) as s:
            s.wait_for(lambda m: kind(m) == "devices")
            s.send(play=pb.Play(wav_path=str(self.a), position_s=0.0))
            _, _, err = s.wait_for(lambda m: kind(m) == "error")
            self.assertEqual(err.error.command, "play")
            self.assertIn("no audio output", err.error.message)
            self.assertEqual(s.shutdown(), 0)

    def test_capture_needs_the_null_backend(self):
        import subprocess
        r = subprocess.run([str(engine_binary()), "serve", "--socket", str(Path(self.tmp.name) / "s.sock"),
                            "--audio", NO_SUCH_OUTPUT, "--capture", str(Path(self.tmp.name) / "c.wav")],
                           capture_output=True, text=True, timeout=TIMEOUT_S)
        self.assertEqual(r.returncode, 2)
        self.assertIn("--capture needs --audio null", r.stderr)


if __name__ == "__main__":
    unittest.main()
