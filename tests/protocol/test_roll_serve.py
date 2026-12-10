"""Starting sounds in `serve` (E49, spec-v2 §8.3, §10.5), over the socket with tools/engine_client.py.

`deluge-engine serve --audio null --no-midi` on a temporary card folder of pack/'s CC0 files (tools/cc0_card.py):
Templates arrives after Catalog and Genres; a Roll gives RollDone with the rolled XML, which OpenSound{xml} opens; the
same Roll number gives the same XML; a second Roll cancels the first (RollFailed "cancelled"); a roll worker that
freezes gives RollFailed with its freeze code, and serve goes on. The card folder is the same after all of it.

    DELUGE_ENGINE_BUILD=build/release python3 -m unittest tests/protocol/test_roll_serve.py

Every Engine run has a timeout, plays to no speaker, and writes only inside the test's temporary folder.
"""

import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))

import cc0_card  # noqa: E402
import engine_client  # noqa: E402
from tests.protocol.test_editor_serve import EditorLive  # noqa: E402
from tests.protocol.test_live import CARD_TIMEOUT_S, PACK, kind  # noqa: E402
from proto_gen import engine_pb2 as pb  # noqa: E402

ROLL_TIMEOUT_S = 240  # a roll is at most 20 draws of about 12 s of audio each, offline (ASan is slower)


def files_under(folder):
    return {str(p.relative_to(folder)): p.read_bytes() for p in Path(folder).rglob("*") if p.is_file()}


class RollLive(EditorLive):
    def rolled(self, rid, timeout=ROLL_TIMEOUT_S):
        """RollDone or RollFailed for `rid`, already received or waited for."""
        def ends(m):
            return kind(m) in ("roll_done", "roll_failed") and getattr(m, kind(m)).id == rid
        return next((m for m in self.seen if ends(m)), None) or self.recv_until(ends, timeout=timeout)

    def card_with_templates(self, folder):
        self.send(pb.ToEngine(set_card=pb.SetCard(folder=str(folder))))
        return self.recv_until(lambda m: kind(m) == "templates" or (
            kind(m) == "card_status" and m.card_status.WhichOneof("state") == "error"), timeout=CARD_TIMEOUT_S)


class RollServeTests(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory(prefix="deluge-e49-")
        self.tmp = Path(self._tmp.name)
        self.card = self.tmp / "card"
        cc0_card.make_card(PACK, self.card)

    def tearDown(self):
        self._tmp.cleanup()

    def test_templates_roll_done_open_and_cancel(self):
        before = files_under(self.card)
        with RollLive(self.tmp) as live:
            self.assertIn("roll", list(live.client.hello.capabilities))
            templates = live.card_with_templates(self.card)
            self.assertEqual(kind(templates), "templates", templates)
            kinds = [kind(m) for m in live.seen if kind(m) not in ("heartbeat", "devices", "card_status")]
            self.assertEqual(kinds[-3:], ["catalog", "genres", "templates"])
            by_id = {t.id: t for t in templates.templates.templates}
            self.assertEqual(by_id["pad"].name, "Pad")
            self.assertEqual(by_id["bell"].name, "Bell")
            self.assertEqual(list(by_id["pad"].areas), ["oscillators", "filter", "envelopes", "modulation", "fx"])

            # A Roll with a Roll number: RollDone with the XML, the draws and the metrics.
            live.send(engine_client.roll_message("a", "pad", roll_number=3))
            done = live.rolled("a")
            self.assertEqual(kind(done), "roll_done", done)
            d = done.roll_done
            self.assertEqual((d.template_id, d.roll_number), ("pad", 3))
            self.assertTrue(d.xml.startswith('<?xml version="1.0" encoding="UTF-8"?>\n<sound'), d.xml[:80])
            self.assertTrue(1 <= d.draws <= 20)
            self.assertLessEqual(d.metrics.peak_dbfs, -1.0)
            self.assertLess(d.metrics.tail_rms_dbfs, -60.0)
            self.assertFalse(d.HasField("area_edit"))

            # It doesn't open itself: the GUI opens it as XML.
            opened = live.open(pb.ToEngine(open_sound=pb.OpenSound(xml=d.xml, name="Pad 3")))
            self.assertTrue(opened.ok, opened.error)

            # The same Roll number gives the same sound; with none, serve draws one and reports it.
            live.send(engine_client.roll_message("b", "pad", roll_number=3))
            again = live.rolled("b")
            self.assertEqual(kind(again), "roll_done", again)
            self.assertEqual(again.roll_done.xml, d.xml)

            # A second Roll while one runs cancels the first.
            live.send(engine_client.roll_message("c", "bell"))
            live.send(engine_client.roll_message("e", "bell", roll_number=1))
            first = live.rolled("c")
            self.assertEqual(kind(first), "roll_failed", first)
            self.assertEqual(first.roll_failed.error, "cancelled")
            second = live.rolled("e")
            self.assertEqual(kind(second), "roll_done", second)
            self.assertEqual(second.roll_done.template_id, "bell")

            # Refused before a worker starts: an unknown template, an area roll (E50).
            live.send(engine_client.roll_message("f", "harp"))
            self.assertIn("unknown template", live.rolled("f").roll_failed.error)
            live.send(engine_client.roll_message("g", "pad", area="filter"))
            self.assertIn("area rolls", live.rolled("g").roll_failed.error)
        self.assertEqual(files_under(self.card), before)

    def test_a_worker_that_freezes(self):
        with RollLive(self.tmp, "--test-roll-arg", "--test-freeze-at", "--test-roll-arg", "2") as live:
            live.card_with_templates(self.card)
            live.send(engine_client.roll_message("z", "pad", roll_number=1))
            failed = live.rolled("z")
            self.assertEqual(kind(failed), "roll_failed", failed)
            self.assertEqual(failed.roll_failed.freeze_code, "TEST")
            self.assertIn("freeze", failed.roll_failed.error)
            # serve goes on: it still answers.
            opened = live.open(pb.ToEngine(open_sound=pb.OpenSound(path="SYNTHS/GENERATIVE/GEN Dub Sub.XML",
                                                                   name="Dub Sub")))
            self.assertTrue(opened.ok, opened.error)

    def test_a_roll_whose_every_draw_fails(self):
        with RollLive(self.tmp, "--test-roll-arg", "--test-fail-rule", "--test-roll-arg", "rms") as live:
            live.card_with_templates(self.card)
            live.send(engine_client.roll_message("y", "bell", roll_number=2))
            failed = live.rolled("y")
            self.assertEqual(kind(failed), "roll_failed", failed)
            self.assertIn("in 20: 'rms' failed 20 times", failed.roll_failed.error)
            self.assertEqual(failed.roll_failed.freeze_code, "")

    def test_a_worker_that_stalls_is_a_hang(self):
        with RollLive(self.tmp, "--worker-stall-s", "2", "--test-roll-arg", "--test-stall-at",
                      "--test-roll-arg", "2") as live:
            live.card_with_templates(self.card)
            live.send(engine_client.roll_message("h", "pad", roll_number=1))
            failed = live.rolled("h", timeout=60)
            self.assertEqual(kind(failed), "roll_failed", failed)
            self.assertEqual(failed.roll_failed.freeze_code, "HANG")


if __name__ == "__main__":
    unittest.main()
