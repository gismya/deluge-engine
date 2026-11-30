"""A Kit in a Setup maps notes to drums as the firmware does (E13, spec §5): its first row on note 36, the next rows on
the notes above (Kit::offerReceivedNote), and nothing below 36 or above its last row. In `render --setup` and in
`play --setup` (the live path).

    DELUGE_ENGINE_BUILD=build/release python3 -m unittest tests/setup/test_kit_notes.py

The fixture is a Kit generated here from firmware/pack/'s mono drum samples (CC0), one row each, with open filters, no
attack and full sustain, so a row plays its sample (up to a gain) and stops at its note-off. Each note's drum is identified by the
normalised correlation of the render with every sample file at their onsets (as read, or half a frame in: the
firmware's own playback): the right drum correlates near 1, and far better than every other row's sample.

Which note an onset belongs to: in `render --setup`, the note whose slot it starts in (the MIDI file's times are
exact). In `play --setup`, the note-on `play` pushed last before it: `--test-log-midi` prints the backend frame each
event went in at, and the capture's frame 0 is the backend's first. A real-time feed can go in late on a loaded machine
(E25: GitHub's runner pushed two notes so close that their drums blurred into one onset), so slots don't hold there.
"""

import os
import re
import shutil
import subprocess
import tempfile
import unittest
import wave
from pathlib import Path

from tests.core.test_engine import CC0_TEST_KIT_XML, FIRMWARE
from tests.setup.test_setup import RENDER_TIMEOUT_S, SR, engine_binary, read_wav24, write_midi

KIT_PATH = "KITS/TEST CC0 ROWS.XML"
CHANNEL = 10
FIRST_NOTE = 36
SPACING_S = 0.4  # one note every 0.4 s
HOLD_S = 0.15  # held this long; the release is the shortest, so each drum is silent before the next
CORR_FRAMES = 2048  # ~46 ms of each drum from its onset
MATCH_MIN = 0.95  # the right drum's correlation
MARGIN = 0.1  # ...and how far ahead of the next best row's
LAG = 8  # frames either side of the found onsets
ONSET_FLOOR = 1e-3  # -60 dBFS: above it a drum is sounding
GAP_S = 0.05  # this long under the floor ends a drum
PUSH_LATE_S = 0.1  # a play note-on later than this leaves under 0.15 s of quiet between two drums (nominally 0.25 s)
PLAY_ATTEMPTS = 3  # a play run that fails with an event that late is run again (it proves nothing about the mapping)
UNEXPECTED = "unexpected onset"  # an onset in no note's slot, or before every note-on
PUSHED = re.compile(r"play: pushed ([0-9A-F]{2}) ([0-9A-F]{2}) ([0-9A-F]{2}) at backend frame (\d+) \(due (\d+)\)")


def drum_samples():
    """pack/'s mono drum samples, in name order: the Kit's rows."""
    root = FIRMWARE / "pack"
    out = []
    for path in sorted((root / "SAMPLES" / "DRUMS").rglob("*.wav")):
        with wave.open(str(path)) as w:
            if w.getnchannels() == 1 and w.getsampwidth() == 2 and w.getframerate() == SR:
                out.append(path.relative_to(root).as_posix())
    return out


def kit_xml(samples):
    """A Kit with one row per sample, each row CC0_TEST_KIT_XML's first (an open, unenveloped sample player) cut at
    its note-off."""
    head, rest = CC0_TEST_KIT_XML.split("\t\t<sound>", 1)
    row = "\t\t<sound>" + rest.split("\t\t</sound>", 1)[0] + "\t\t</sound>\n"
    tail = "\t</soundSources>" + CC0_TEST_KIT_XML.split("\t</soundSources>", 1)[1]
    row = row.replace("<loopMode>1</loopMode>", "<loopMode>0</loopMode>")  # CUT: a note-off ends the drum
    rows = "".join(row.replace("<name>CLAP</name>", f"<name>ROW {i + 1}</name>")
                   .replace("SAMPLES/DRUMS/Clap/GEN Clap 1.wav", path) for i, path in enumerate(samples))
    assert rows.count("<sound>") == len(samples)
    return head + rows + tail


def read_mono16(path):
    with wave.open(str(path)) as w:
        raw = w.readframes(w.getnframes())
    return [int.from_bytes(raw[i:i + 2], "little", signed=True) / 32768.0 for i in range(0, len(raw), 2)]


def onsets(mono):
    """The frames where a drum starts: over ONSET_FLOOR after at least GAP_S under it (or at the start)."""
    out, quiet, gap = [], int(GAP_S * SR), int(GAP_S * SR)
    for i, x in enumerate(mono):
        if abs(x) >= ONSET_FLOOR:
            if quiet >= gap:
                out.append(i)
            quiet = 0
        else:
            quiet += 1
    return out


def correlation(a, b):
    num = sum(x * y for x, y in zip(a, b))
    den = (sum(x * x for x in a) * sum(y * y for y in b)) ** 0.5
    return num / den if den else 0.0


def half_sample_in(sample):
    """The sample read half a frame in, linearly interpolated: how the firmware plays a sample at its own rate
    (measured on pack/'s Ride 1: correlation 0.99999 with this, 0.40 with the file's frames, whose noise is mostly
    high)."""
    return [(a + b) / 2 for a, b in zip(sample, sample[1:])]


def peak(xs):
    return max((abs(x) for x in xs), default=0.0)


def best_correlation(render, start, sample):
    """The best normalised correlation of the render from a drum's onset `start` (where it crossed ONSET_FLOOR) with
    the sample (as read, or half a frame in) from the frame where it crosses the same floor at the render's level,
    within ±LAG frames."""
    k0 = next(i for i, x in enumerate(sample) if x != 0.0)
    gain = peak(render[start:start + SR // 10]) / peak(sample[k0:k0 + SR // 10])
    k = next(i for i in range(k0, len(sample)) if abs(sample[i]) * gain >= ONSET_FLOOR)
    best = 0.0
    for version in (sample, half_sample_in(sample[:k + LAG + CORR_FRAMES + 1])):
        ref = version[k:k + CORR_FRAMES]
        best = max(best, max(correlation(render[start + lag:start + lag + len(ref)], ref)
                             for lag in range(-LAG, LAG + 1)))
    return best


def identify(mono, samples):
    """For each onset in the render: (onset frame, the row whose sample it is or None, its correlation, the
    runner-up's)."""
    out = []
    for start in onsets(mono):
        scores = sorted(((best_correlation(mono, start, s), row) for row, s in enumerate(samples)), reverse=True)
        (best, row), (second, _) = scores[0], scores[1]
        out.append((start, row if best >= MATCH_MIN and best - second >= MARGIN else None, round(best, 3),
                    round(second, 3)))
    return out


def pushed_events(log):
    """`play --test-log-midi`'s lines: (status, data 1, data 2, backend frame, due frame) for every event."""
    return [(int(m[1], 16), int(m[2], 16), int(m[3], 16), int(m[4]), int(m[5])) for m in PUSHED.finditer(log)]


class KitNoteMapTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.mkdtemp(prefix="deluge-e13-")
        card = Path(cls.tmp) / "card"
        shutil.copytree(FIRMWARE / "pack", card)
        cls.paths = drum_samples()
        (card / "KITS").mkdir(exist_ok=True)
        (card / KIT_PATH).write_text(kit_xml(cls.paths), encoding="utf-8")
        cls.samples = [read_mono16(card / p) for p in cls.paths]
        cls.card_args = ["--card", str(card), "--card-cache", str(Path(cls.tmp) / "cache")]
        # Below the first row, every row, then above the last: in that order, one at a time.
        cls.notes = [FIRST_NOTE - 1] + [FIRST_NOTE + i for i in range(len(cls.paths))] + [FIRST_NOTE + len(cls.paths)]

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def midi(self, name, start=0.2):
        mid = Path(self.tmp) / f"{name}.mid"
        write_midi(mid, [(CHANNEL, note, start + i * SPACING_S, HOLD_S) for i, note in enumerate(self.notes)])
        return mid

    def check(self, audio, log, note_at):
        """`note_at(frame)`: the note an onset at that frame of the WAV belongs to (None: no note's, such as a stray
        onset before the first note: an unexpected onset). Each drum must sound for its own note."""
        mono = [audio[i] + audio[i + 1] for i in range(0, len(audio), 2)]
        found = identify(mono, self.samples)
        heard = [(UNEXPECTED if (note := note_at(frame)) is None else note, row) for frame, row, _, _ in found]
        report = "\n".join(f"  {frame / SR:.3f} s (note {note}): row {'?' if row is None else row + 1} (corr {best}, "
                           f"next {second})" for (frame, row, best, second), (note, _) in zip(found, heard))
        report += "\n" + log[-2000:]
        self.assertGreaterEqual(len(self.paths), 8, "pack/ should give the Kit at least 8 rows")
        # Note 36 plays row 1, 37 row 2, and so on; note 35 and the note above the last row play nothing.
        self.assertEqual(heard, [(FIRST_NOTE + row, row) for row in range(len(self.paths))], report)
        print(f"{len(found)} notes, each its own row: correlation {min(b for _, _, b, _ in found):.3f} or more, "
              f"next best {max(s for _, _, _, s in found):.3f} or less")

    def test_render_setup_maps_notes_from_36_to_the_rows(self):
        out = Path(self.tmp) / "render.wav"
        duration = 0.2 + len(self.notes) * SPACING_S + 0.3
        cmd = [str(engine_binary()), "render", *self.card_args, "--setup", f"{CHANNEL}={KIT_PATH}", "--midi",
               str(self.midi("render")), "--out", str(out), "--lead-in", "0", "--duration", f"{duration:g}",
               "--audio", "null"]
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=RENDER_TIMEOUT_S)
        self.assertEqual(r.returncode, 0, r.stderr[-3000:])
        self.assertRegex(r.stderr, rf"setup: ch {CHANNEL} loaded kit")
        # Each onset in its own note's slot: the first note (35) is due at 0.2 s.
        self.check(read_wav24(out), r.stderr, lambda frame: self.slot_note(frame / SR - 0.2))

    def slot_note(self, t):
        """The note whose slot time `t` (from the first note) is in; None outside every slot. A negative index is
        out of range, not a note from the end."""
        i = round(t / SPACING_S)
        return self.notes[i] if 0 <= i < len(self.notes) else None

    def play_once(self):
        """One `play --setup` run: (the capture, play's stderr, its pushed events)."""
        out = Path(self.tmp) / "play.wav"
        cmd = [str(engine_binary()), "play", *self.card_args, "--setup", f"{CHANNEL}={KIT_PATH}", "--midi-file",
               str(self.midi("play", start=0.0)), "--lead-in", "0.3", "--tail", "0.5", "--capture", str(out),
               "--fifo", "2048", "--test-log-midi", "--audio", "null"]
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=RENDER_TIMEOUT_S)
        self.assertEqual(r.returncode, 0, r.stderr[-3000:])
        self.assertRegex(r.stderr, rf"setup: ch {CHANNEL} loaded kit")
        done = re.search(r"play: done .*underruns=(\d+) .*dma_overruns=(\d+)", r.stderr)
        self.assertIsNotNone(done, r.stderr)
        self.assertEqual(done[2], "0", r.stderr)
        return read_wav24(out), r.stderr, pushed_events(r.stderr)

    def test_play_setup_maps_notes_from_36_to_the_rows(self):
        """Each onset belongs to the note-on play pushed last before it. A run that fails with an event pushed more
        than PUSH_LATE_S late (the OS woke the feeder late, and two drums may have blurred into one onset) says
        nothing about the mapping: it runs again, up to PLAY_ATTEMPTS times, then skips with the evidence. A run that
        fails on time fails the test. On CI (`CI` set) the late runs fail the test too: a skip there goes green
        with only a "skipped" line, and the mapping is then never tested in real time."""
        late = []
        for attempt in range(1, PLAY_ATTEMPTS + 1):
            audio, log, events = self.play_once()
            note_ons = [(frame, note, due) for status, note, vel, frame, due in events
                        if status == 0x90 | (CHANNEL - 1) and vel > 0]
            self.assertEqual([note for _, note, _ in note_ons], self.notes, "play pushed other notes\n" + log[-3000:])

            def note_at(frame):
                before = [note for pushed, note, _ in note_ons if pushed <= frame]
                return before[-1] if before else None

            # Note-ons only: a late note-off can't blur two onsets, so it mustn't excuse a failing run.
            worst = max(frame - due for frame, _, due in note_ons) / SR
            try:
                self.check(audio, log, note_at)
            except AssertionError as e:
                if worst <= PUSH_LATE_S:
                    raise
                late.append(f"attempt {attempt}: a note-on went in {worst:.3f} s late, and:\n{e}")
                print(f"\nplay attempt {attempt}: a note-on went in {worst:.3f} s late (the feeder woke late) and the "
                      f"drums didn't map; running again")
                continue
            print(f"play: every note-on within {worst * 1000:.1f} ms of its due frame (attempt {attempt})")
            return
        why = f"every play run had a note-on over {PUSH_LATE_S} s late:\n" + "\n".join(late)[-4000:]
        if os.environ.get("CI"):
            self.fail(why)
        self.skipTest(why)

if __name__ == "__main__":
    unittest.main()
