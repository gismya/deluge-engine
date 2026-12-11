"""Samples in `serve` (E53, spec-v2 §13.2, §13.3, §10.8), over the socket with tools/engine_client.py.

`deluge-engine serve --audio null --no-midi` on a temporary CC0 card (tools/cc0_card.py): ListFolder lists pack/'s
SAMPLES folders and files with their sizes; GetWaveform gives about 2000 min/max pairs, or a range's, and refuses a range
outside the file; ImportSample copies a WAV the test generates into SAMPLES/IMPORTED/ (" 2" on a taken name, nothing
overwritten), into the overlay, and refreshes the card image; an Edit assigns a sample (a late one too) and
OpenSound{kit_from_sample} makes a Kit that plays one. Every request has exactly one reply, in the order they came.

    DELUGE_ENGINE_BUILD=build/release python3 -m unittest tests/protocol/test_sample_serve.py

Every Engine run has a timeout, plays to no speaker, and writes only inside the test's temporary folder.
"""

import math
import struct
import sys
import tempfile
import unittest
import wave
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))  # run as a script too: `tests` and `tools` import from the repo root
sys.path.insert(0, str(ROOT / "tools"))

import cc0_card  # noqa: E402
import engine_client  # noqa: E402
from tests.protocol.test_editor_serve import EditorLive  # noqa: E402
from tests.protocol.test_live import PACK, kind, note  # noqa: E402

SINE = "SYNTHS/GENERATIVE/GEN Sine Sub.XML"
RIDE = "SAMPLES/DRUMS/Ride/GEN Ride 1.wav"


def write_tone(path, frames=3000, rate=44100, channels=1):
    """A generated 16-bit tone (CC0: made here)."""
    path.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(path), "wb") as w:
        w.setnchannels(channels)
        w.setsampwidth(2)
        w.setframerate(rate)
        w.writeframes(b"".join(struct.pack("<h", int(12000 * math.sin(i / 7.0))) * channels for i in range(frames)))


def frames_of(path):
    """The WAV's frames, each a list of its channels' samples (-1..1)."""
    with wave.open(str(path), "rb") as w:
        width, channels, n = w.getsampwidth(), w.getnchannels(), w.getnframes()
        raw = w.readframes(n)
    assert width == 2, width
    values = [v / 32768.0 for (v,) in struct.iter_unpack("<h", raw)]
    return [values[i:i + channels] for i in range(0, len(values), channels)]


def is_sample_reply(m):
    return kind(m) in ("folder_listing", "waveform") or (
        kind(m) == "error" and m.error.command in ("list_folder", "get_waveform"))


class SampleLive(EditorLive):
    def replies(self, count):
        return [self.recv_until(is_sample_reply) for _ in range(count)]

    def imported(self, host_path):
        self.send(engine_client.import_sample_message(host_path))
        return self.recv_until(lambda m: kind(m) == "sample_imported").sample_imported


class SampleServeTests(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory(prefix="deluge-e53-")
        self.tmp = Path(self._tmp.name)
        self.card = self.tmp / "card"
        cc0_card.make_card(PACK, self.card)

    def tearDown(self):
        self._tmp.cleanup()

    def test_list_folders_and_waveforms_in_order(self):
        with SampleLive(self.tmp) as live:
            self.assertIn("samples", list(live.client.hello.capabilities))
            live.send(engine_client.list_folder_message("SAMPLES"))  # before a card: refused
            self.assertEqual(live.replies(1)[0].error.message, "no card: send SetCard first")
            live.set_card(self.card)

            live.send(engine_client.list_folder_message("SAMPLES"))
            live.send(engine_client.list_folder_message("SYNTHS"))
            live.send(engine_client.list_folder_message("samples/drums/Clap"))
            live.send(engine_client.list_folder_message("SAMPLES/../KITS"))
            live.send(engine_client.list_folder_message("SAMPLES/NOWHERE"))
            r = live.replies(5)
            self.assertEqual([kind(m) for m in r], ["folder_listing", "error", "folder_listing", "error", "error"])
            top = r[0].folder_listing
            self.assertEqual(top.path, "SAMPLES")
            self.assertEqual([(f.name, f.file_count) for f in top.folders], [("DRUMS", 0), ("FX", 0)])
            self.assertEqual(list(top.files), [])
            clap = r[2].folder_listing
            self.assertEqual(clap.path, "samples/drums/Clap")
            self.assertEqual(list(clap.folders), [])
            folder = self.card / "SAMPLES/DRUMS/Clap"
            self.assertEqual([(f.name, f.size) for f in clap.files],
                             [(p.name, p.stat().st_size) for p in sorted(folder.glob("*.wav"))])
            self.assertEqual([m.error.command for m in (r[1], r[3], r[4])], ["list_folder"] * 3)

            live.send(engine_client.list_folder_message("SAMPLES/DRUMS"))
            drums = live.replies(1)[0].folder_listing
            want = {p.name: len(list(p.glob("*.wav"))) for p in (self.card / "SAMPLES/DRUMS").iterdir() if p.is_dir()}
            self.assertEqual({f.name: f.file_count for f in drums.folders}, want)
            self.assertEqual(want["Clap"], 2)

            # The whole file: about 2000 pairs over every frame.
            whole = frames_of(self.card / RIDE)
            live.send(engine_client.get_waveform_message(RIDE))
            # A range: one pair per frame when it's shorter than 2000; outside the file or empty: refused.
            live.send(engine_client.get_waveform_message(RIDE, 100, 110))
            live.send(engine_client.get_waveform_message(RIDE, 0, len(whole) + 1))
            live.send(engine_client.get_waveform_message(RIDE, 50, 50))
            live.send(engine_client.get_waveform_message("SAMPLES/DRUMS/Ride/NONE.wav"))
            live.send(engine_client.get_waveform_message(RIDE, 1000, 9000))
            r = live.replies(6)
            self.assertEqual([kind(m) for m in r], ["waveform", "waveform", "error", "error", "error", "waveform"])
            w = r[0].waveform
            self.assertEqual((w.path, w.frames, w.start_frame, w.end_frame, w.cycle_frames),
                             (RIDE, len(whole), 0, len(whole), 0))
            self.assertEqual(w.sample_rate, 44100)
            self.assertEqual(w.channels, len(whole[0]))
            self.assertEqual(len(w.peaks), 2000)
            self.assertAlmostEqual(min(p.min for p in w.peaks), min(min(f) for f in whole), places=4)
            self.assertAlmostEqual(max(p.max for p in w.peaks), max(max(f) for f in whole), places=4)
            short = r[1].waveform
            self.assertEqual((short.start_frame, short.end_frame, len(short.peaks)), (100, 110, 10))
            for p, f in zip(short.peaks, whole[100:110]):
                self.assertAlmostEqual(p.min, min(f), places=5)
                self.assertAlmostEqual(p.max, max(f), places=5)
            self.assertEqual([m.error.command for m in r[2:5]], ["get_waveform"] * 3)
            zoom = r[5].waveform
            self.assertEqual((zoom.start_frame, zoom.end_frame, len(zoom.peaks)), (1000, 9000, 2000))
            self.assertAlmostEqual(zoom.peaks[0].min, min(min(f) for f in whole[1000:1004]), places=5)

    def test_import_assign_and_a_kit_from_a_sample(self):
        source = self.tmp / "elsewhere" / "Field Clap.wav"
        write_tone(source)
        with SampleLive(self.tmp) as live:
            live.set_card(self.card)
            live.setup_applied()

            first = live.imported(source)
            self.assertTrue(first.ok, first.error)
            self.assertEqual((first.card_path, first.host_path), ("SAMPLES/IMPORTED/Field Clap.wav", str(source)))
            # The card image refreshes as a save's does.
            live.recv_until(lambda m: kind(m) == "card_status" and m.card_status.WhichOneof("state") == "ready")
            landed = self.card / first.card_path
            self.assertEqual(landed.read_bytes(), source.read_bytes())

            write_tone(source, frames=5000)  # another file of the same name
            second = live.imported(source)
            self.assertTrue(second.ok, second.error)
            self.assertEqual(second.card_path, "SAMPLES/IMPORTED/Field Clap 2.wav")
            self.assertEqual((self.card / second.card_path).read_bytes(), source.read_bytes())
            self.assertNotEqual(landed.read_bytes(), source.read_bytes())  # the first one is as it was

            live.send(engine_client.list_folder_message("SAMPLES/IMPORTED"))
            listing = live.replies(1)[0].folder_listing
            self.assertEqual([f.name for f in listing.files], ["Field Clap 2.wav", "Field Clap.wav"])

            bad = live.imported(self.tmp / "elsewhere" / "missing.wav")
            self.assertFalse(bad.ok)
            text = self.tmp / "elsewhere" / "notes.wav"
            text.write_text("not audio")
            bad = live.imported(text)
            self.assertEqual((bad.ok, bad.error, bad.card_path), (False, "not a WAV or AIFF file", ""))

            # A long name of 2-byte characters is cut between characters, never inside one: the file lands and the
            # reply parses (a cut inside "é" made the rename fail and the error text invalid UTF-8).
            accented = self.tmp / "elsewhere" / ("é" * 120 + ".wav")
            write_tone(accented)
            cut = live.imported(accented)
            self.assertTrue(cut.ok, cut.error)
            self.assertEqual(cut.card_path, "SAMPLES/IMPORTED/" + "é" * 91 + ".wav")
            self.assertTrue((self.card / cut.card_path).is_file())

            # The imported file is in the overlay: an Edit assigns it at once.
            opened = live.open(engine_client.open_sound_message(path=SINE, name="GEN Sine Sub", source_path=SINE))
            self.assertTrue(opened.ok, opened.error)
            live.send(engine_client.edit_message(1, [("osc1.fileName", second.card_path)]))
            changed = live.changed(1)
            self.assertEqual(list(changed.errors), [])
            self.assertIn("osc1.fileName", [c.name for c in changed.changes])

            # A late file (copied into the card folder after boot) is brought in before the Edit runs.
            write_tone(self.card / "SAMPLES/LATE/Late Tone.wav", frames=4000)
            live.send(engine_client.edit_message(2, [("osc1.fileName", "SAMPLES/LATE/Late Tone.wav")]))
            self.assertEqual(list(live.changed(2).errors), [])

            # A Kit from a sample: one drum, named after it, that plays on C1.
            kit = live.open(engine_client.open_sound_message(kit_from_sample=RIDE, name="ignored"))
            self.assertTrue(kit.ok, kit.error)
            self.assertEqual((kit.kind, kit.name, kit.source_path), ("kit", "GEN Ride 1 Kit", ""))
            self.assertEqual([(d.name, d.kind, d.sample_path) for d in kit.drums], [("GEN Ride 1", "sound", RIDE)])
            live.send(note(0, 36, True))
            live.heartbeats_until(lambda h: h.voices > 0, timeout=30)
            live.send(note(0, 36, False))
            missing = live.open(engine_client.open_sound_message(kit_from_sample="SAMPLES/NONE.wav"))
            self.assertFalse(missing.ok)
            self.assertIn("no such sample", missing.error)


if __name__ == "__main__":
    unittest.main()
