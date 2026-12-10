"""Try in a Piece in `serve` (E47, spec-v2 §9, §10.6), over the socket with tools/engine_client.py.

`deluge-engine serve --audio null --no-midi` on a temporary card folder of pack/'s CC0 files (tools/cc0_card.py): a
RenderPiece with an `editor` pick renders the Editor sound as it is at the request (an Edit after it isn't in it), and
its RenderDone gives the pick back as `xml{name, xml}` with the sound's name and its XML byte for byte; rendering again
from that XML pick gives the same WAV, twice. An `editor` pick with no sound open is RenderFailed. PlayPiece plays an
XML pick (serve's log shows the Part loading it from its SYNTHS/_EDITOR path) and refuses an `editor` pick. The card
folder is the same after all of it.

    DELUGE_ENGINE_BUILD=build/release python3 -m unittest tests/protocol/test_try_in_piece.py

Every Engine run has a timeout, plays to no speaker, and writes only inside the test's temporary folder.
"""

import re
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))
sys.path.insert(0, str(ROOT / "tests/protocol"))

import cc0_card  # noqa: E402
import test_pieces  # noqa: E402  (its CC0 picks for techno-dub)
from tests.protocol.test_editor_serve import EditorLive, edit, number, open_path  # noqa: E402
from tests.protocol.test_live import DUB, PACK, RENDER_TIMEOUT_S, STEP_TIMEOUT_S, kind  # noqa: E402
from proto_gen import engine_pb2 as pb  # noqa: E402

PART = 1  # techno-dub's SUB, a Synth Part (test_pieces.PICKS picks GEN Dub Sub for it)
LENGTH_S = 8.0
NO_SOUND = "no sound is open in the editor"


def files_under(folder):
    return {str(p.relative_to(folder)): p.read_bytes() for p in Path(folder).rglob("*") if p.is_file()}


def recipe(sound_pick, seed=5):
    """techno-dub with test_pieces' picks, Part 1's replaced by `sound_pick` (a SoundPick with its `sound` set)."""
    r = test_pieces.recipe(seed, picks=[p for p in test_pieces.PICKS if p[:2] != ("part", PART)])
    pick = r.picks.add()
    pick.CopyFrom(sound_pick)
    pick.part = PART
    return r


def editor_pick():
    return pb.SoundPick(editor=pb.SoundPickEditor())


def render(rid, wav, r):
    return pb.ToEngine(render_piece=pb.RenderPiece(id=rid, recipe=r, length_s=LENGTH_S, wav_path=str(wav)))


def part_pick(done, part=PART):
    return next(p for p in done.recipe.picks if p.WhichOneof("target") == "part" and p.part == part)


class TryLive(EditorLive):
    def rendered(self, rid, timeout=RENDER_TIMEOUT_S):
        """RenderDone or RenderFailed for `rid`, already received (two renders run at once and finish in either
        order) or waited for."""
        def ends(m):
            return kind(m) in ("render_done", "render_failed") and getattr(m, kind(m)).id == rid
        return next((m for m in self.seen if ends(m)), None) or self.recv_until(ends, timeout=timeout)


class TryInPieceTests(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory(prefix="deluge-e47-")
        self.tmp = Path(self._tmp.name)
        self.card = self.tmp / "card"
        cc0_card.make_card(PACK, self.card)
        self.renders = self.tmp / "renders"
        self.renders.mkdir()

    def tearDown(self):
        self._tmp.cleanup()

    def test_editor_and_xml_picks_render_play_and_leave_the_card_alone(self):
        before = files_under(self.card)
        with TryLive(self.tmp) as live:
            self.assertIn("try_in_piece", list(live.client.hello.capabilities))
            live.set_card(self.card)
            live.setup_applied()

            # No sound open: RenderFailed by its id (an ErrorReply would leave the GUI's render pending).
            live.send(render("none", self.renders / "none.wav", recipe(editor_pick())))
            msg = live.rendered("none", timeout=STEP_TIMEOUT_S)
            self.assertEqual((kind(msg), msg.render_failed.error), ("render_failed", NO_SOUND))

            # The Editor sound with an edit; the editor pick takes it as it is at the request: the Edit after the
            # RenderPiece isn't in it.
            opened = live.open(open_path(DUB, name="My Dub"))
            self.assertTrue(opened.ok, opened.error)
            live.send(edit(1, [("defaultParams.lpfFrequency", number(0x20000000))]))
            self.assertEqual(live.edit_replies(1), [1])
            at_request = live.sound_xml().xml
            live.send(render("E", self.renders / "E.wav", recipe(editor_pick())))
            live.send(edit(2, [("defaultParams.lpfFrequency", number(0x50000000))]))
            self.assertEqual(live.edit_replies(1), [2])
            after = live.sound_xml().xml
            self.assertNotEqual(at_request, after)
            msg = live.rendered("E")
            self.assertEqual(kind(msg), "render_done", msg)
            e = msg.render_done
            pick = part_pick(e)
            self.assertEqual(pick.WhichOneof("sound"), "xml", pick)
            self.assertEqual(pick.xml.name, "My Dub")
            self.assertEqual(pick.xml.xml, at_request)  # byte for byte: the GUI's working-pick token hashes it
            self.assertFalse([w for w in e.warnings if w.startswith("SUB")], list(e.warnings))

            # Rendering again from that XML pick, twice: the same WAV each time, and the same as the editor's.
            again = recipe(pb.SoundPick(xml=pick.xml))
            live.send(render("X1", self.renders / "X1.wav", again))
            live.send(render("X2", self.renders / "X2.wav", again))
            for rid in ("X1", "X2"):
                msg = live.rendered(rid)
                self.assertEqual(kind(msg), "render_done", msg)
                self.assertEqual(part_pick(msg.render_done).xml, pick.xml)
            wav = (self.renders / "E.wav").read_bytes()
            self.assertEqual((self.renders / "X1.wav").read_bytes(), wav, "an XML pick's render didn't repeat")
            self.assertEqual((self.renders / "X2.wav").read_bytes(), wav, "an XML pick's render didn't repeat")

            # PlayPiece refuses an editor pick, and plays an XML pick from its fixed overlay path.
            live.send(pb.ToEngine(play_piece=pb.PlayPiece(recipe=recipe(editor_pick()))))
            msg = live.recv_until(lambda m: kind(m) == "error" and m.error.command == "play_piece")
            self.assertIn("editor pick", msg.error.message)
            live.send(pb.ToEngine(play_piece=pb.PlayPiece(recipe=again)))
            live.heartbeats_until(lambda h: h.voices > 0, timeout=STEP_TIMEOUT_S)
            live.send(pb.ToEngine(stop_piece=pb.StopPiece()))
            live.recv_until(lambda m: kind(m) == "setup_applied")
            refused = lambda m: m.error.command == "play_piece" and "editor pick" in m.error.message  # noqa: E731
            errors = [m for m in live.seen if kind(m) == "freeze" or (kind(m) == "error" and not refused(m))]
            self.assertEqual(live.client.shutdown(timeout=20.0), 0)
            log = live.stderr()
        self.assertEqual(errors, [])
        self.assertRegex(log, re.compile(r"serve: live Piece: .*gen_sound \S+ - pick .*SYNTHS/_EDITOR/PART_1\.XML"))
        # Nothing reached the card folder: no _EDITOR folder, no file changed.
        self.assertEqual(files_under(self.card), before)


if __name__ == "__main__":
    unittest.main()
