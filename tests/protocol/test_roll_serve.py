"""Starting sounds in `serve` (E49, E50, spec-v2 §8.3, §8.5, §10.5), over the socket with tools/engine_client.py.

`deluge-engine serve --audio null --no-midi` on a temporary card folder of pack/'s CC0 files (tools/cc0_card.py):
Templates arrives after Catalog and Genres; a Roll gives RollDone with the rolled XML, which OpenSound{xml} opens; the
same Roll number gives the same XML; a second Roll cancels the first (RollFailed "cancelled"); a roll worker that
freezes gives RollFailed with its freeze code, and serve goes on. An area roll rolls the Editor sound as every Edit
before it left it, and its RollDone.area_edit, sent back as an Edit, makes the Editor sound the rolled one. The card
folder is the same after all of it.

    DELUGE_ENGINE_BUILD=build/release python3 -m unittest tests/protocol/test_roll_serve.py

Every Engine run has a timeout, plays to no speaker, and writes only inside the test's temporary folder.
"""

import re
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


def masked(xml):
    """The arp's notePattern is random on every load (E46): the rest must match byte for byte."""
    return re.sub(r'notePattern="[0-9A-Fa-f]*"', 'notePattern=""', xml)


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

            # Refused before a worker starts: an unknown template, an area that isn't one or that the template
            # draws nothing in.
            live.send(engine_client.roll_message("f", "harp"))
            self.assertIn("unknown template", live.rolled("f").roll_failed.error)
            live.send(engine_client.roll_message("g", "pad", area="lfo"))
            self.assertEqual(live.rolled("g").roll_failed.error,
                             "unknown area 'lfo': oscillators, filter, envelopes, modulation or fx")
            live.send(engine_client.roll_message("g2", "bell", area="filter"))
            self.assertEqual(live.rolled("g2").roll_failed.error, "the template 'bell' draws nothing in the filter area")
        self.assertEqual(files_under(self.card), before)

    def test_an_area_roll_on_the_editor_sound(self):
        """spec-v2 §8.5: Roll{area} rolls the Editor sound as the Edits before it left it; area_edit, sent as a
        non-drag Edit, turns the Editor sound into RollDone's XML."""
        before = files_under(self.card)
        with RollLive(self.tmp) as live:
            listed = live.card_with_templates(self.card)
            self.assertEqual(kind(listed), "templates", listed)
            templates = {t.id: t for t in listed.templates.templates}
            self.assertEqual(len(templates), 9)
            self.assertEqual(list(templates["blank"].areas), ["oscillators", "filter", "envelopes"])

            # No sound open: refused by its id.
            live.send(engine_client.roll_message("n", "pad", area="filter"))
            self.assertEqual(live.rolled("n").roll_failed.error, "no sound is open in the editor")

            live.send(engine_client.roll_message("w", "pad", roll_number=2))
            whole = live.rolled("w").roll_done
            opened = live.open(pb.ToEngine(open_sound=pb.OpenSound(xml=whole.xml, name="Pad 2")))
            self.assertTrue(opened.ok, opened.error)
            # An Edit just before the Roll: the roll sees it (the same queue), and keeps it (not its area).
            resonance = pb.SettingValue(name="defaultParams.lpfResonance", value=pb.Value(number=-1717986923))
            live.send(pb.ToEngine(edit=pb.Edit(seq=1, settings=[resonance])))
            for seq, area in ((2, "envelopes"), (3, "modulation"), (4, "oscillators")):
                with self.subTest(area=area):
                    rid = f"area-{area}"
                    live.send(engine_client.roll_message(rid, "pad", roll_number=seq, area=area))
                    done = live.rolled(rid)
                    self.assertEqual(kind(done), "roll_done", done)
                    d = done.roll_done
                    self.assertEqual((d.template_id, d.roll_number), ("pad", seq))
                    self.assertTrue(d.HasField("area_edit"))
                    self.assertFalse(d.area_edit.drag)
                    self.assertIn('lpfResonance="0x99999995"', d.xml)
                    if area != "modulation":
                        self.assertEqual(len(d.area_edit.cables), 0)
                    edit = pb.Edit()
                    edit.CopyFrom(d.area_edit)
                    edit.seq = seq
                    live.send(pb.ToEngine(edit=edit))
                    changed = live.changed(seq)
                    self.assertEqual(list(changed.errors), [])
                    self.assertEqual(masked(live.sound_xml().xml), masked(d.xml))

            # A modulation area roll on FX/Noise (ring mod): it makes a cable to a cable.* destination and deletes
            # cables the template lists (amount 0), and the round trip still gives the rolled bytes.
            live.send(engine_client.roll_message("fx", "fx", roll_number=1))
            fx = live.rolled("fx").roll_done
            opened = live.open(pb.ToEngine(open_sound=pb.OpenSound(xml=fx.xml, name="FX 1")))
            self.assertTrue(opened.ok, opened.error)
            live.send(engine_client.roll_message("fx-mod", "fx", roll_number=3, area="modulation"))
            done = live.rolled("fx-mod")
            self.assertEqual(kind(done), "roll_done", done)
            cables = [(c.cable.source, c.cable.destination, c.amount) for c in done.roll_done.area_edit.cables]
            self.assertTrue(any(d.startswith("cable.") and a != 0 for _, d, a in cables), cables)
            self.assertTrue(any(a == 0 for _, _, a in cables), cables)
            edit = pb.Edit()
            edit.CopyFrom(done.roll_done.area_edit)
            edit.seq = 10
            live.send(pb.ToEngine(edit=edit))
            self.assertEqual(list(live.changed(10).errors), [])
            self.assertEqual(masked(live.sound_xml().xml), masked(done.roll_done.xml))

            # A newer Roll cancels an area roll still waiting for its turn (a GetSoundXml ahead of it in the queue).
            live.send(pb.ToEngine(get_sound_xml=pb.GetSoundXml()))
            live.send(engine_client.roll_message("q1", "pad", roll_number=5, area="filter"))
            live.send(engine_client.roll_message("q2", "bell", roll_number=1))
            self.assertEqual(live.rolled("q1").roll_failed.error, "cancelled")
            self.assertEqual(kind(live.rolled("q2")), "roll_done")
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
