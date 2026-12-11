"""Kits in `serve` (E52, spec-v2 §13.1, §10.3), over the socket with tools/engine_client.py.

`deluge-engine serve --audio null --no-midi` on a temporary CC0 card (tools/cc0_card.py, with the hand-written CC0 Kit
of tests/fixtures/cc0-kit): OpenSound on a Kit answers SoundOpened with its drums and every drum's and Kit FX's
Setting; Edits and EditKits share one queue, each with exactly one reply in order; a removed drum's XML puts it back;
a KitChanged makes the recovery copy due; a Kit saves under KITS/ only, and the saved file opened again writes the same
bytes.

    DELUGE_ENGINE_BUILD=build/release python3 -m unittest tests/protocol/test_kit_serve.py

Every Engine run has a timeout, plays to no speaker, and writes only inside the test's temporary folder.
"""

import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))  # run as a script too: `tests` and `tools` import from the repo root
sys.path.insert(0, str(ROOT / "tools"))
sys.path.insert(0, str(ROOT / "tests/protocol"))

import cc0_card  # noqa: E402
import engine_client  # noqa: E402
import test_pieces  # noqa: E402  (its CC0 picks)
from tests.protocol.test_editor_serve import EditorLive, value  # noqa: E402
from tests.protocol.test_live import PACK, kind  # noqa: E402
from proto_gen import engine_pb2 as pb  # noqa: E402

KIT = "KITS/E52 CC0 KIT.XML"
KIT_FIXTURE = ROOT / "tests" / "fixtures" / "cc0-kit"
DRUMS = [("CLAP", "sound"), ("RIDE", "sound"), ("MIDI", "midi"), ("WOOD", "sound")]


def drums(msg):
    return [(d.name, d.kind) for d in msg.drums]


def values(msg):
    return {v.name: value(v.value) for v in msg.values}


def is_reply(m):
    return kind(m) in ("sound_changed", "kit_changed") or (
        kind(m) == "error" and m.error.command in ("edit", "edit_kit"))


class KitLive(EditorLive):
    def replies(self, count):
        """The next `count` replies to Edits and EditKits, in order."""
        return [self.recv_until(is_reply) for _ in range(count)]

    def save(self, path, overwrite=False):
        self.send(engine_client.save_sound_message(path, overwrite))
        return self.recv_until(lambda m: kind(m) == "sound_saved").sound_saved


class KitServeTests(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory(prefix="deluge-e52-")
        self.tmp = Path(self._tmp.name)
        self.card = self.tmp / "card"
        cc0_card.make_card(PACK, self.card, extras=[KIT_FIXTURE])

    def tearDown(self):
        self._tmp.cleanup()

    def test_open_edits_edit_kits_in_order_undo_and_save(self):
        with KitLive(self.tmp) as live:
            self.assertIn("kits", list(live.client.hello.capabilities))
            live.set_card(self.card)
            live.setup_applied()

            opened = live.open(engine_client.open_sound_message(path=KIT, name="E52 CC0 KIT", source_path=KIT))
            self.assertTrue(opened.ok, opened.error)
            self.assertEqual(opened.kind, "kit")
            self.assertEqual(drums(opened), DRUMS)
            self.assertEqual(opened.drums[0].sample_path, "SAMPLES/DRUMS/Clap/GEN Clap 1.wav")
            got = values(opened)
            self.assertEqual(got["soundSources.0.name"], ("text", "CLAP"))
            self.assertEqual(got["soundSources.3.name"], ("text", "WOOD"))
            self.assertIn("defaultParams.lpf.frequency", got)  # Kit FX
            self.assertFalse([n for n in got if n.startswith("soundSources.2.")])  # the MIDI drum has none
            self.assertIn(("velocity", "soundSources.1.defaultParams.volume"),
                          [(c.cable.source, c.cable.destination) for c in opened.cables])

            # Try in a Piece takes a Synth: an editor pick with a Kit open fails at once.
            live.send(pb.ToEngine(render_piece=pb.RenderPiece(
                id="kit-try", recipe=pb.Recipe(picks=[pb.SoundPick(part=0, editor=pb.SoundPickEditor())]))))
            failed = live.recv_until(lambda m: kind(m) == "render_failed").render_failed
            self.assertEqual((failed.id, failed.error), ("kit-try", "the open sound is a Kit: this takes a Synth"))

            # An Edit to a drum and to Kit FX, named as SoundOpened names them.
            live.send(engine_client.edit_message(1, [("soundSources.1.defaultParams.lpfFrequency", 0x10000000),
                                                     ("defaultParams.volume", 0x30000000)], drag=True))
            changed = live.changed(1)
            self.assertEqual(sorted(c.name for c in changed.changes),
                             ["defaultParams.volume", "soundSources.1.defaultParams.lpfFrequency"])

            # Edits and EditKits in one queue: one reply each, in order; a refusal is ErrorReply{edit_kit}.
            live.send(engine_client.remove_drum_message(0))
            live.send(engine_client.edit_message(2, [("soundSources.0.name", "RIDE 2")]))
            live.send(engine_client.remove_drum_message(99))
            live.send(engine_client.edit_message(3, [("defaultParams.volume", 0x31000000)], drag=True))
            r = live.replies(4)
            self.assertEqual([kind(m) for m in r], ["kit_changed", "sound_changed", "error", "sound_changed"])
            removed = r[0].kit_changed
            self.assertEqual(drums(removed), DRUMS[1:])
            self.assertEqual(len(removed.removed_xml), 1)
            self.assertTrue(removed.removed_xml[0].startswith("<sound"), removed.removed_xml[0][:40])
            self.assertIn("CLAP", removed.removed_xml[0])
            moved = values(removed)
            # The names shifted: RIDE is drum 0 now, and keeps its edit.
            self.assertEqual(moved["soundSources.0.name"], ("text", "RIDE"))
            self.assertEqual(moved["soundSources.0.defaultParams.lpfFrequency"], ("number", 0x10000000))
            self.assertFalse([n for n in moved if n.startswith("soundSources.1.")])
            self.assertEqual(r[1].sound_changed.seq, 2)
            self.assertEqual([c.name for c in r[1].sound_changed.changes], ["soundSources.0.name"])
            self.assertEqual(r[2].error.command, "edit_kit")
            self.assertEqual(r[3].sound_changed.seq, 3)

            # A KitChanged makes the recovery copy due, as a SoundChanged does.
            self.assertTrue(live.recv_until(lambda m: kind(m) == "sound_xml").sound_xml.xml.startswith("<?xml"))

            # Undo of the remove: the removed XML back, first.
            live.send(engine_client.add_drum_message(-1, removed.removed_xml[0]))
            back = live.replies(1)[0].kit_changed
            self.assertEqual(drums(back), [("CLAP", "sound"), ("RIDE 2", "sound"), ("MIDI", "midi"), ("WOOD", "sound")])
            self.assertEqual(list(back.removed_xml), [])

            # A move, and the firmware's new drum.
            live.send(engine_client.move_drum_message(3, 0))
            live.send(engine_client.add_drum_message(0))
            r = live.replies(2)
            self.assertEqual(drums(r[0].kit_changed)[0], ("WOOD", "sound"))
            added = drums(r[1].kit_changed)
            self.assertEqual((len(added), added[1]), (5, ("U1", "sound")))

            # A Kit saves under KITS/ only.
            refused = live.save("SYNTHS/E52 Kit.XML")
            self.assertFalse(refused.ok)
            self.assertIn("KITS/", refused.error)
            saved = live.save("KITS/E52 Saved.XML")
            self.assertTrue(saved.ok, saved.error)
            on_card = (self.card / "KITS/E52 Saved.XML").read_text()
            self.assertIn("<kit", on_card)
            self.assertIn("U1", on_card)

            # The saved file, opened again, writes the same bytes (spec-v2 §12's re-save).
            again = live.open(engine_client.open_sound_message(xml=on_card, name="E52 Saved"))
            self.assertTrue(again.ok, again.error)
            self.assertEqual(again.kind, "kit")
            self.assertEqual(live.sound_xml().xml, on_card)

    def kit_with_selected(self, index):
        """The CC0 Kit's file with drum `index` selected (the writer's <selectedDrumIndex>, after </soundSources>)."""
        xml = (self.card / KIT).read_text()
        self.assertNotIn("<selectedDrumIndex>", xml)
        return xml.replace("</soundSources>", f"</soundSources>\n\t<selectedDrumIndex>{index}</selectedDrumIndex>", 1)

    def open_selected(self, live, xml):
        live.set_card(self.card)
        live.setup_applied()
        opened = live.open(engine_client.open_sound_message(xml=xml, name="E52 CC0 KIT"))
        self.assertTrue(opened.ok, opened.error)
        return live.sound_xml().xml

    def test_undoing_the_selected_drums_remove_across_a_live_piece(self):
        """§5.8 keeps the Editor sound across a Piece so the GUI's undo stays valid: the remove's removed_selected,
        passed back as add_drum{selected}, puts the Kit back byte for byte with nothing kept in the Engine."""
        with KitLive(self.tmp) as live:
            original = self.open_selected(live, self.kit_with_selected(1))
            self.assertIn("<selectedDrumIndex>1</selectedDrumIndex>", original)
            live.send(engine_client.remove_drum_message(1))
            removed = live.replies(1)[0].kit_changed
            self.assertEqual((len(removed.removed_xml), list(removed.removed_selected)), (1, [True]))
            self.assertNotIn("<selectedDrumIndex>", live.sound_xml().xml)

            live.send(pb.ToEngine(play_piece=pb.PlayPiece(recipe=test_pieces.recipe(1))))
            # The Piece plays (so it took the Editor sound away) before it stops.
            live.heartbeats_until(lambda h: h.voices > 0, timeout=60)
            live.send(pb.ToEngine(stop_piece=pb.StopPiece()))
            live.recv_until(lambda m: kind(m) == "setup_applied")

            live.send(engine_client.add_drum_message(0, removed.removed_xml[0], selected=removed.removed_selected[0]))
            back = live.replies(1)[0]
            self.assertEqual(kind(back), "kit_changed", back)
            self.assertEqual(live.sound_xml().xml, original)

    def test_undoing_the_selected_drums_remove_after_a_restart(self):
        """A restarted serve reopens the recovery copy (spec-v2 §5.7); the GUI's undo stack still undoes the remove."""
        with KitLive(self.tmp) as live:
            original = self.open_selected(live, self.kit_with_selected(3))
            live.send(engine_client.remove_drum_message(3))
            removed = live.replies(1)[0].kit_changed
            self.assertEqual(list(removed.removed_selected), [True])
            recovery = live.sound_xml().xml
        with KitLive(self.tmp) as live:
            self.open_selected(live, recovery)
            live.send(engine_client.add_drum_message(2, removed.removed_xml[0], selected=True))
            self.assertEqual(kind(live.replies(1)[0]), "kit_changed")
            self.assertEqual(live.sound_xml().xml, original)


if __name__ == "__main__":
    unittest.main()
