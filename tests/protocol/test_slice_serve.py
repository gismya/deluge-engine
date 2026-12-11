"""The slicer in `serve` (E58, spec-v2 §13.6, §13.1), over the socket with tools/engine_client.py.

`deluge-engine serve --audio null --no-midi` on a temporary CC0 card (tools/cc0_card.py): a Kit made from a sample
(OpenSound{kit_from_sample}) is sliced into 8 drums, each on the same file; SliceSample, EditKit and Edit replies come
one each, in queue order; set_drums with the removed drum puts the Kit back byte for byte, its drum selected; the
sliced Kit saves under KITS/ and, opened again, writes the same bytes; a refusal is ErrorReply{slice_sample} and
changes nothing.

    DELUGE_ENGINE_BUILD=build/release python3 -m unittest tests/protocol/test_slice_serve.py

Every Engine run has a timeout, plays to no speaker, and writes only inside the test's temporary folder.
"""

import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))  # run as a script too: `tests` and `tools` import from the repo root
sys.path.insert(0, str(ROOT / "tools"))

import cc0_card  # noqa: E402
import engine_client  # noqa: E402
from proto_gen import engine_pb2 as pb  # noqa: E402
from tests.protocol.test_kit_serve import KitLive  # noqa: E402
from tests.protocol.test_live import PACK, kind  # noqa: E402

RISER = "SAMPLES/FX/Riser/GEN Riser 3.wav"


def is_reply(m):
    return kind(m) in ("sound_changed", "kit_changed") or (
        kind(m) == "error" and m.error.command in ("edit", "edit_kit", "slice_sample"))


class SliceLive(KitLive):
    def replies(self, count):
        """The next `count` replies to Edits, EditKits and SliceSamples, in order."""
        return [self.recv_until(is_reply) for _ in range(count)]


class SliceServeTests(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory(prefix="deluge-e58-")
        self.tmp = Path(self._tmp.name)
        self.card = self.tmp / "card"
        cc0_card.make_card(PACK, self.card)

    def tearDown(self):
        self._tmp.cleanup()

    def test_slice_in_order_undo_save_and_refusals(self):
        with SliceLive(self.tmp) as live:
            live.set_card(self.card)
            live.setup_applied()
            opened = live.open(engine_client.open_sound_message(kit_from_sample=RISER))
            self.assertTrue(opened.ok, opened.error)
            one = live.sound_xml().xml
            self.assertIn("<selectedDrumIndex>0</selectedDrumIndex>", one)

            # A refusal first, then a slice between two Edits: one reply each, in order.
            live.send(engine_client.slice_sample_message(RISER, count=1))
            live.send(engine_client.edit_message(seq=1, settings=[("soundSources.0.lpfFrequency", 30)]))
            live.send(engine_client.slice_sample_message(RISER, count=8))
            live.send(engine_client.edit_message(seq=2, settings=[("soundSources.7.lpfFrequency", 30)]))
            refused, edited, sliced, edited2 = live.replies(4)
            self.assertEqual((kind(refused), refused.error.command), ("error", "slice_sample"))
            self.assertIn("2 to 256", refused.error.message)
            self.assertEqual(kind(edited), "sound_changed")
            self.assertEqual(kind(sliced), "kit_changed")
            self.assertEqual(kind(edited2), "sound_changed")
            self.assertEqual(edited2.sound_changed.seq, 2)
            k = sliced.kit_changed
            self.assertEqual([(d.name, d.kind, d.sample_path) for d in k.drums][1:],
                             [(str(i), "sound", RISER) for i in range(2, 9)])
            self.assertEqual(len(k.removed_xml), 1)
            self.assertEqual(list(k.removed_selected), [True])
            self.assertIn("soundSources.7.osc1.zone.endSamplePos", {v.name for v in k.values})

            # Undo, last first: the Edit's undo, then set_drums puts the one drum back, then the first Edit's undo.
            def undo_of(reply, seq):
                return engine_client.edit_message(seq=seq, settings=[
                    pb.SettingValue(name=c.name, value=c.old_value) for c in reply.sound_changed.changes])
            live.send(undo_of(edited2, 3))
            live.send(engine_client.set_drums_message(k.removed_xml, selected=0))
            _, undone = live.replies(2)
            self.assertEqual(kind(undone), "kit_changed")
            self.assertEqual(len(undone.kit_changed.drums), 1)
            self.assertEqual(len(undone.kit_changed.removed_xml), 8)
            self.assertEqual(list(undone.kit_changed.removed_selected), [True] + [False] * 7)
            live.send(undo_of(edited, 4))
            self.assertEqual(kind(live.replies(1)[0]), "sound_changed")
            self.assertEqual(live.sound_xml().xml, one, "the slice's undo gives the Kit it was")

            # Redo, save, and the saved Kit opened again writes the same bytes.
            live.send(engine_client.slice_sample_message(RISER, points=[(0, 0), (40000, 5), (90000, -2)]))
            self.assertEqual(len(live.replies(1)[0].kit_changed.drums), 3)
            saved = live.save("KITS/SLICED.XML")
            self.assertTrue(saved.ok, saved.error)
            written = (self.card / "KITS" / "SLICED.XML").read_bytes().decode()
            self.assertEqual(written.count("fileName=\"" + RISER + "\""), 3)
            reopened = live.open(engine_client.open_sound_message(path="KITS/SLICED.XML"))
            self.assertTrue(reopened.ok, reopened.error)
            self.assertEqual(live.sound_xml().xml, written)

            # A Kit with three drums can't be sliced; nothing changes.
            live.send(engine_client.slice_sample_message(RISER, count=4))
            more = live.replies(1)[0]
            self.assertEqual((kind(more), more.error.command), ("error", "slice_sample"))
            self.assertIn("one drum", more.error.message)
            self.assertEqual(live.sound_xml().xml, written)


if __name__ == "__main__":
    unittest.main()
