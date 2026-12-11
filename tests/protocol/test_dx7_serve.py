"""Wavetables and DX7 banks in `serve` (E54, spec-v2 §13.4, §10.9), over the socket with tools/engine_client.py.

`deluge-engine serve --audio null --no-midi` on a temporary CC0 card: ListDx7Bank gives a generated bank's 32 voice
names and refuses what isn't one; LoadDx7Patch loads a voice in the editor's queue and answers SoundChanged in turn
with Edits; GetWaveform gives a wavetable's cycle_frames and reads an AIFF; an Edit sets a Wavetable's file. Every
request has exactly one reply, in the order they came.

    DELUGE_ENGINE_BUILD=build/release python3 -m unittest tests/protocol/test_dx7_serve.py

On CC0 content only (tools/cc0_card.py, tools/dx7_card.py and files the test writes). Every Engine run has a timeout,
plays to no speaker, and writes only inside the test's temporary folder.
"""

import math
import struct
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))  # run as a script too: `tests` and `tools` import from the repo root
sys.path.insert(0, str(ROOT / "tools"))

import cc0_card  # noqa: E402
import dx7_card  # noqa: E402
import engine_client  # noqa: E402
from tests.protocol.test_editor_serve import EditorLive  # noqa: E402
from tests.protocol.test_live import PACK, kind, pb  # noqa: E402

TINE = "SYNTHS/DX7/DX7 Tine Keys.XML"
BANK = "DX7/E54 CC0.SYX"
TABLE = "SAMPLES/WAVETABLES/E54 Table.wav"
RIDE = "SAMPLES/DRUMS/Ride/GEN Ride 1.wav"


def aiff(frames=1000, rate=44100, channels=1, bits=16):
    """A plain AIFF tone (CC0: made here): COMM of 18 bytes, big-endian PCM, as the Deluge reads it."""
    width = bits // 8
    samples = [int(0.5 * math.sin(i / 9.0) * (2 ** (bits - 1) - 1)) for i in range(frames)]
    data = b"".join(v.to_bytes(width, "big", signed=True) * channels for v in samples)
    exponent, mantissa = 16383 + rate.bit_length() - 1, rate << (64 - rate.bit_length())
    comm = struct.pack(">hIh", channels, frames, bits) + struct.pack(">HQ", exponent, mantissa)
    chunks = b"COMM" + struct.pack(">I", 18) + comm
    chunks += b"SSND" + struct.pack(">I", 8 + len(data)) + struct.pack(">II", 0, 0) + data
    return b"FORM" + struct.pack(">I", 4 + len(chunks)) + b"AIFF" + chunks, samples


def is_reply(m, commands):
    return kind(m) in ("dx7_bank", "waveform", "folder_listing") or (
        kind(m) == "error" and m.error.command in commands)


class Dx7Live(EditorLive):
    def replies(self, count):
        return [self.recv_until(lambda m: is_reply(m, ("list_dx7_bank", "get_waveform", "list_folder")))
                for _ in range(count)]

    def edit_or_load(self, count):
        """The next `count` replies to Edits and LoadDx7Patches: each a SoundChanged, or the ErrorReply's command."""
        out = []
        while len(out) < count:
            m = self.recv_until(lambda m: kind(m) == "sound_changed" or (
                kind(m) == "error" and m.error.command in ("edit", "load_dx7_patch")))
            out.append(m.sound_changed if kind(m) == "sound_changed" else m.error.command)
        return out


class Dx7ServeTests(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory(prefix="deluge-e54-")
        self.tmp = Path(self._tmp.name)
        self.card = self.tmp / "card"
        cc0_card.make_card(PACK, self.card, extras=[dx7_card.CARD])
        (self.card / "DX7").mkdir()
        (self.card / BANK).write_bytes(dx7_card.bank_syx())
        (self.card / "DX7" / "NOT A BANK.SYX").write_bytes(b"\x00" * 300)
        tables = self.card / "SAMPLES" / "WAVETABLES"
        tables.mkdir(parents=True)
        (tables / "E54 Table.wav").write_bytes(cc0_card.wavetable_wav(cycles=8))
        (tables / "E54 Plain.wav").write_bytes(cc0_card.wavetable_wav(cycles=4, clm=False))
        (tables / "E54 Stereo.wav").write_bytes(cc0_card.wavetable_wav(cycles=4, channels=2))
        self.aiff, self.aiff_samples = aiff()
        (self.card / "SAMPLES" / "E54 Tone.aif").write_bytes(self.aiff)

    def tearDown(self):
        self._tmp.cleanup()

    def test_banks_waveforms_and_loads_in_order(self):
        with Dx7Live(self.tmp) as live:
            self.assertIn("dx7_banks", list(live.client.hello.capabilities))
            live.send(engine_client.list_dx7_bank_message(BANK))  # before a card: refused
            self.assertEqual(live.replies(1)[0].error.message, "no card: send SetCard first")
            live.set_card(self.card)

            live.send(engine_client.list_folder_message("DX7"))
            live.send(engine_client.list_dx7_bank_message(BANK))
            live.send(engine_client.list_dx7_bank_message("dx7/e54 cc0.syx"))  # names found without case
            live.send(engine_client.list_dx7_bank_message("SAMPLES/E54 Tone.aif"))
            live.send(engine_client.list_dx7_bank_message("DX7/NONE.SYX"))
            live.send(engine_client.list_dx7_bank_message("DX7/NOT A BANK.SYX"))
            live.send(engine_client.list_dx7_bank_message("DX7/../SYNTHS/DX7/DX7 Tine Keys.XML"))
            r = live.replies(7)
            self.assertEqual([kind(m) for m in r],
                             ["folder_listing", "dx7_bank", "dx7_bank", "error", "error", "error", "error"])
            self.assertEqual([f.name for f in r[0].folder_listing.files], ["E54 CC0.SYX", "NOT A BANK.SYX"])
            bank = r[1].dx7_bank
            self.assertEqual(bank.path, BANK)
            self.assertEqual(len(bank.names), 32)
            self.assertEqual(list(bank.names[:2]), ["STACK BASS", "TINE KEYS"])
            self.assertEqual(bank.names[31], "CC0 V32")
            self.assertEqual(r[2].dx7_bank.path, "dx7/e54 cc0.syx")
            self.assertEqual([m.error.command for m in r[3:]], ["list_dx7_bank"] * 4)
            self.assertIn("not a DX7 bank", r[5].error.message)

            # Wavetables: their cycle; a sample's 0; an AIFF read as the Deluge reads one.
            for path in (TABLE, "SAMPLES/WAVETABLES/E54 Plain.wav", "SAMPLES/WAVETABLES/E54 Stereo.wav", RIDE,
                         "SAMPLES/E54 Tone.aif"):
                live.send(engine_client.get_waveform_message(path))
            live.send(engine_client.get_waveform_message(TABLE, 2048 * 3, 2048 * 4))  # one cycle's shape
            r = live.replies(6)
            self.assertEqual([kind(m) for m in r], ["waveform"] * 6)
            self.assertEqual([m.waveform.cycle_frames for m in r[:5]], [2048, 2048, 0, 0, 0])
            self.assertEqual((r[0].waveform.frames, r[1].waveform.frames), (8 * 2048, 4 * 2048))
            tone = r[4].waveform
            self.assertEqual((tone.frames, tone.sample_rate, len(tone.peaks)), (1000, 44100, 1000))
            for p, v in zip(tone.peaks[:50], self.aiff_samples[:50]):
                self.assertAlmostEqual(p.min, v / 32768.0, places=5)
            cycle = r[5].waveform
            self.assertEqual((cycle.start_frame, cycle.end_frame, cycle.cycle_frames, len(cycle.peaks)),
                             (2048 * 3, 2048 * 4, 2048, 2000))

            # LoadDx7Patch in the editor's queue, in turn with Edits; a refusal changes nothing.
            live.setup_applied()
            opened = live.open(engine_client.open_sound_message(path=TINE, name="DX7 Tine Keys", source_path=TINE))
            self.assertTrue(opened.ok, opened.error)
            live.send(engine_client.load_dx7_patch_message(BANK, 0, seq=1))
            live.send(engine_client.load_dx7_patch_message(BANK, 40, seq=2))
            live.send(engine_client.load_dx7_patch_message("SAMPLES/E54 Tone.aif", 0, seq=3))
            live.send(engine_client.edit_message(4, [("osc1.dx7patch.op1.outputLevel", 50)]))
            r = live.edit_or_load(4)
            self.assertEqual(r[1:3], ["load_dx7_patch", "load_dx7_patch"])
            loaded, edited = r[0], r[3]
            self.assertEqual((loaded.seq, edited.seq), (1, 4))
            changes = {c.name: c for c in loaded.changes}
            self.assertEqual((changes["osc1.dx7patch.algorithm"].old_value.number,
                              changes["osc1.dx7patch.algorithm"].new_value.number), (4, 0))
            self.assertEqual(changes["osc1.dx7patch.name"].new_value.text, "STACK BASS")
            self.assertEqual([c.name for c in edited.changes], ["osc1.dx7patch.op1.outputLevel"])

            # A Wavetable's file through an Edit.
            live.send(engine_client.edit_message(5, [("osc1.type", "wavetable"), ("osc1.fileName", TABLE)]))
            r = live.edit_or_load(1)[0]
            self.assertEqual(list(r.errors), [])
            self.assertEqual({c.name: c.new_value.text for c in r.changes if c.name.endswith(("type", "fileName"))},
                             {"osc1.type": "wavetable", "osc1.fileName": TABLE})

    def test_bad_bank_straight_after_set_card(self):
        """A refused bank read before the live firmware has booted names its error without the firmware's chosen
        language (nullptr until the boot): serve stays up (#278 review)."""
        with Dx7Live(self.tmp) as live:
            live.send(pb.ToEngine(set_card=pb.SetCard(folder=str(self.card))))
            for _ in range(4):
                live.send(engine_client.list_dx7_bank_message("DX7/NOT A BANK.SYX"))
            r = live.replies(4)
            self.assertEqual([m.error.command for m in r], ["list_dx7_bank"] * 4)
            for m in r:
                self.assertIn("not a DX7 bank", m.error.message)
                self.assertIn("error: no sysex start", m.error.message)  # the firmware's English text
            live.send(engine_client.list_dx7_bank_message(BANK))
            self.assertEqual(len(live.replies(1)[0].dx7_bank.names), 32)
            self.assertIsNone(live.client.proc.poll())


if __name__ == "__main__":
    unittest.main()
