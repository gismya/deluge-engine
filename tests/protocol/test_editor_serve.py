"""The editor in `serve` (E44, spec-v2 §5, §10.3), over the socket with tools/engine_client.py.

`deluge-engine serve --audio null --no-midi` on the CC0 pack/ card: OpenSound by path and by XML, Edit's one reply per
Edit in order (refusals included), SoundChanged's changes, hidden list and options, GetSoundXml and the recovery copy,
the editor channel in SetSetup and Audition's channel, Note on channel 0 (and a `Note` on another channel isn't
rewritten to the editor's), the Editor sound kept across a live Piece, and a restarted serve reopening the recovery
copy. E51 (spec-v2 §15): the Song's reverb and the clip's bend ranges, tried through Edit, never in the XML, and the
reverb back (a SoundChanged with seq 0) at an FX song change.

    DELUGE_ENGINE_BUILD=build/release python3 -m unittest tests/protocol/test_editor_serve.py

Every Engine run has a timeout, plays to no speaker, and reads only pack/ and the repo's fixtures (CC0).
"""

import re
import sys
import tempfile
import time
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))
sys.path.insert(0, str(ROOT / "tests/protocol"))

import engine_client  # noqa: E402
import test_pieces  # noqa: E402  (its CC0 picks)
from tests.protocol.test_live import DUB, MELODICA, SINE, STEP_TIMEOUT_S, Live, kind, note  # noqa: E402
from tests.setup.test_fx_song import make_fx_song_card  # noqa: E402
from proto_gen import engine_pb2 as pb  # noqa: E402

LPF_OPEN = 0x7FFFFFFF


def value(v):
    return (v.WhichOneof("kind"), getattr(v, v.WhichOneof("kind") or "number"))


def number(n):
    return pb.Value(number=n)


def text(t):
    return pb.Value(text=t)


def edit(seq, settings=(), cables=(), drag=False):
    return pb.ToEngine(edit=pb.Edit(
        seq=seq, drag=drag, settings=[pb.SettingValue(name=n, value=v) for n, v in settings],
        cables=[pb.PatchCable(cable=pb.Cable(source=s, destination=d), amount=a) for s, d, a in cables]))


def open_path(path, name="Sound"):
    return pb.ToEngine(open_sound=pb.OpenSound(path=path, name=name, source_path=path))


def open_xml(xml, name="Sound", source_path=""):
    return pb.ToEngine(open_sound=pb.OpenSound(xml=xml, name=name, source_path=source_path))


def without_note_pattern(xml):
    """The XML without the arp's notePattern: a clip's arp settings start with a random one, and loading a preset
    doesn't take the file's (ArpeggiatorSettings::cloneFrom leaves it out), so each load writes another. No Setting
    holds it (docs/implementation-notes.md, E44)."""
    return re.sub(r'notePattern="[0-9A-F]*"', 'notePattern=""', xml)


def is_edit_reply(m):
    """A reply to an Edit; a SoundChanged with seq 0 answers none (spec-v2 §10.3, E51)."""
    return ((kind(m) == "sound_changed" and m.sound_changed.seq != 0)
            or (kind(m) == "error" and m.error.command == "edit"))


class Sound:
    """The Editor sound as the GUI keeps it: SoundOpened's values and cables, then each SoundChanged's."""

    def __init__(self, opened):
        self.values = {v.name: value(v.value) for v in opened.values}
        self.cables = {(c.cable.source, c.cable.destination, c.depth_of): (c.amount, c.polarity) for c in opened.cables}

    def apply(self, changed):
        for c in changed.changes:
            self.values[c.name] = value(c.new_value)
        for c in changed.cable_changes:
            key = (c.cable.source, c.cable.destination, c.depth_of)
            if c.new_amount == 0:
                self.cables.pop(key, None)
            else:
                self.cables[key] = (c.new_amount, c.new_polarity)


class EditorLive(Live):
    def open(self, msg):
        self.send(msg)
        return self.recv_until(lambda m: kind(m) == "sound_opened").sound_opened

    def edit_replies(self, count, timeout=STEP_TIMEOUT_S):
        """The next `count` replies to Edits, each as the seq or "error"."""
        out = []
        while len(out) < count:
            m = self.recv_until(is_edit_reply, timeout=timeout)
            out.append(m.sound_changed.seq if kind(m) == "sound_changed" else "error")
        return out

    def changed(self, seq):
        return self.recv_until(lambda m: kind(m) == "sound_changed" and m.sound_changed.seq == seq).sound_changed

    def sound_xml(self):
        self.send(pb.ToEngine(get_sound_xml=pb.GetSoundXml()))
        return self.recv_until(lambda m: kind(m) == "sound_xml").sound_xml

    def setup_applied(self, *bindings, editor_channel=0, timeout=STEP_TIMEOUT_S):
        self.send(engine_client.setup_message(bindings, editor_channel=editor_channel))
        return self.recv_until(lambda m: kind(m) == "setup_applied", timeout=timeout).setup_applied


class EditorServeTests(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory(prefix="deluge-e44-")
        self.tmp = Path(self._tmp.name)

    def tearDown(self):
        self._tmp.cleanup()

    def assert_same_sound(self, opened, sound):
        got = Sound(opened)
        self.assertEqual(got.values, sound.values)
        self.assertEqual(got.cables, sound.cables)

    def test_open_edit_replies_xml_recovery_notes_and_a_live_piece(self):
        with EditorLive(self.tmp) as live:
            self.assertIn("editor", list(live.client.hello.capabilities))
            live.set_card()
            applied = live.setup_applied()
            self.assertEqual((applied.editor_channel, applied.editor_all_channels), (16, True))

            # Open by path: every Setting, the cables, what hides, the options.
            opened = live.open(open_path(SINE, name="Sine Sub"))
            self.assertTrue(opened.ok, opened.error)
            self.assertEqual((opened.name, opened.source_path, opened.kind), ("Sine Sub", SINE, "synth"))
            sound = Sound(opened)
            self.assertEqual(sound.values["defaultParams.lpfFrequency"], ("number", LPF_OPEN))
            self.assertIn(("velocity", "defaultParams.volume", ""), sound.cables)
            self.assertGreater(len(opened.hidden), 0)
            self.assertIn("sample", [c.value for o in opened.options if o.name == "osc1.type" for c in o.choices])

            # A param, a choice that changes what shows, a cable: each reply has its edit's seq and the changes.
            live.send(edit(1, [("defaultParams.lpfFrequency", number(0x40000000))]))
            live.send(edit(2, [("mode", text("ringmod"))]))
            live.send(edit(3, cables=[("lfo1", "defaultParams.pan", 0x10000000)]))
            self.assertEqual(live.edit_replies(3), [1, 2, 3])
            c1, c2, c3 = (m.sound_changed for m in live.seen if kind(m) == "sound_changed")
            self.assertEqual([(c.name, value(c.old_value), value(c.new_value)) for c in c1.changes],
                             [("defaultParams.lpfFrequency", ("number", LPF_OPEN), ("number", 0x40000000))])
            self.assertFalse(c1.hidden_changed)
            self.assertIn(("mode", ("text", "subtractive"), ("text", "ringmod")),
                          [(c.name, value(c.old_value), value(c.new_value)) for c in c2.changes])
            self.assertTrue(c2.hidden_changed)
            self.assertNotEqual({h.name for h in c2.hidden}, {h.name for h in opened.hidden})
            ring_osc = [[c.value for c in o.choices] for o in c2.options if o.name == "osc1.type"]
            self.assertEqual(len(ring_osc), 1, c2.options)
            self.assertNotIn("sample", ring_osc[0])  # ring mod offers no Sample
            self.assertEqual([(c.cable.source, c.cable.destination, c.old_amount, c.new_amount)
                              for c in c3.cable_changes], [("lfo1", "defaultParams.pan", 0, 0x10000000)])
            for c in (c1, c2, c3):
                sound.apply(c)

            # A burst of drags, GetSoundXml, then a whole-edit refusal (no sound open between a close and an open of
            # that XML) and one more edit: one reply per Edit, in order.
            for seq in range(10, 20):
                live.send(edit(seq, [("defaultParams.pan", number(seq * 0x100000))], drag=True))
            live.send(pb.ToEngine(get_sound_xml=pb.GetSoundXml()))
            live.send(pb.ToEngine(close_sound=pb.CloseSound()))
            live.send(edit(20, [("defaultParams.pan", number(0))]))
            self.assertEqual(live.edit_replies(11), list(range(10, 20)) + ["error"])
            for m in live.seen:
                if kind(m) == "sound_changed" and 10 <= m.sound_changed.seq < 20:
                    sound.apply(m.sound_changed)
            refusal = [m for m in live.seen if kind(m) == "error" and m.error.command == "edit"][-1]
            self.assertIn("no sound is open", refusal.error.message)
            # GetSoundXml's (a recovery copy of edits 1-3 may have come before it).
            xml_msg = next(m.sound_xml for m in live.seen if kind(m) == "sound_xml" and m.sound_xml.seq == 19)
            xml = xml_msg.xml
            self.assertTrue(xml.startswith("<?xml"), xml[:100])
            self.assertIn('lpfFrequency="0x40000000"', xml)
            self.assertIn("ringmod", xml)

            # Opening that XML gives the same values and cables.
            reopened = live.open(open_xml(xml, name="Sine Sub", source_path=SINE))
            self.assertTrue(reopened.ok, reopened.error)
            self.assert_same_sound(reopened, sound)

            # The recovery copy about 1 s after the last edit that changed something, holding it.
            live.send(edit(21, [("defaultParams.lpfFrequency", number(0x30000000))]))
            changed_at = time.monotonic()
            sound.apply(live.changed(21))
            copy = live.recv_until(lambda m: kind(m) == "sound_xml", timeout=10).sound_xml
            waited = time.monotonic() - changed_at
            self.assertGreaterEqual(waited, 0.8)
            self.assertLess(waited, 5.0)  # a limit, not a speed
            self.assertEqual(copy.seq, 21)
            self.assertIn('lpfFrequency="0x30000000"', copy.xml)

            # `Note` on channel 0 plays the Editor sound; a `Note` on channel 3 is the Engine's own MIDI, never
            # rewritten to the editor's channel, so with nothing bound there it plays nothing.
            live.send(note(3, 60, True))
            quiet_until = time.monotonic() + 1.5
            while time.monotonic() < quiet_until:
                hb = live.heartbeats_until(lambda h: True, timeout=5).heartbeat
                self.assertEqual(hb.voices, 0)
            live.send(note(3, 60, False))
            live.send(note(0, 60, True))
            live.heartbeats_until(lambda h: h.voices > 0, timeout=10)
            live.send(note(0, 60, False))
            live.heartbeats_until(lambda h: h.voices == 0, timeout=30)

            # A live Piece: the sound leaves with the Setup; Edit, OpenSound and SaveSound get ErrorReply, GetSoundXml
            # gives the kept bytes; after StopPiece it is back with the same values, with no SoundOpened.
            before_piece = live.sound_xml().xml
            opened_count = sum(1 for m in live.seen if kind(m) == "sound_opened")
            piece_at = len(live.seen)
            live.send(pb.ToEngine(play_piece=pb.PlayPiece(recipe=test_pieces.recipe(1))))
            live.send(edit(30, [("defaultParams.lpfFrequency", number(0x20000000))]))
            live.send(open_path(DUB))
            live.send(pb.ToEngine(save_sound=pb.SaveSound(path="SYNTHS/E44.XML")))
            self.assertEqual(live.edit_replies(1), ["error"])
            def refused():
                return {m.error.command for m in live.seen[piece_at:] if kind(m) == "error"}
            if not refused() >= {"open_sound", "save_sound"}:
                live.recv_until(lambda m: refused() >= {"open_sound", "save_sound"})
            self.assertEqual(live.sound_xml().xml, before_piece)  # the bytes it left with
            live.send(pb.ToEngine(stop_piece=pb.StopPiece()))
            live.recv_until(lambda m: kind(m) == "setup_applied")
            self.assertEqual(without_note_pattern(live.sound_xml().xml), without_note_pattern(before_piece))
            live.send(edit(31, [("defaultParams.lpfFrequency", number(0x20000000))]))
            after = live.changed(31)
            self.assertEqual([(c.name, value(c.old_value)) for c in after.changes],
                             [("defaultParams.lpfFrequency", sound.values["defaultParams.lpfFrequency"])])
            self.assertEqual(sum(1 for m in live.seen if kind(m) == "sound_opened"), opened_count)
            errors = [m.error for m in live.seen if kind(m) == "error"]
            self.assertEqual(sorted({e.command for e in errors}), ["edit", "open_sound", "save_sound"], errors)

    def test_editor_channel_and_audition_channel(self):
        with EditorLive(self.tmp) as live:
            live.set_card()
            applied = live.setup_applied()
            self.assertEqual((applied.editor_channel, applied.editor_all_channels), (16, True))
            self.assertTrue(live.open(open_path(SINE)).ok)

            # The editor on a Binding's channel: refused as a whole; nothing changes.
            applied = live.setup_applied((1, DUB), editor_channel=1)
            self.assertEqual([(r.channel, r.ok) for r in applied.results], [(1, False)])
            self.assertIn("editor", applied.results[0].error)
            self.assertEqual((applied.editor_channel, applied.editor_all_channels), (16, True))

            applied = live.setup_applied((1, DUB))
            self.assertEqual([(r.channel, r.ok) for r in applied.results], [(1, True)])
            self.assertEqual((applied.editor_channel, applied.editor_all_channels), (16, False))
            self.assert_audition_channel(live, 15)  # the highest with neither a Binding nor the editor

            applied = live.setup_applied((1, DUB), editor_channel=15)
            self.assertEqual((applied.editor_channel, applied.editor_all_channels), (15, False))
            self.assert_audition_channel(live, 16)

            # All 16 bound: the editor has no channel (0), and plays only from Note on channel 0.
            bindings = [(ch, DUB if ch % 2 else MELODICA) for ch in range(1, 17)]
            applied = live.setup_applied(*bindings, timeout=240)
            self.assertTrue(all(r.ok for r in applied.results), applied.results)
            self.assertEqual((applied.editor_channel, applied.editor_all_channels), (0, False))
            live.send(note(0, 60, True))
            live.heartbeats_until(lambda h: h.voices > 0, timeout=10)
            live.send(note(0, 60, False))
            live.heartbeats_until(lambda h: h.voices == 0, timeout=30)

    def assert_audition_channel(self, live, channel):
        seen = len(re.findall(r"serve: audition: .* on channel \d+", live.stderr()))
        live.send(pb.ToEngine(audition=pb.Audition(path=MELODICA, note=60, velocity=100, ms=100)))
        deadline = time.monotonic() + STEP_TIMEOUT_S
        while True:
            lines = re.findall(r"serve: audition: .* on channel (\d+)", live.stderr())
            if len(lines) > seen:
                self.assertEqual(int(lines[-1]), channel)
                return
            self.assertLess(time.monotonic(), deadline, live.stderr()[-2000:])
            try:
                live.recv_until(lambda m: kind(m) == "heartbeat", timeout=2)
            except TimeoutError:
                pass

    def test_a_restarted_serve_reopens_the_recovery_copy(self):
        """After a restart the GUI sends the card, the Setup, then OpenSound with the recovery copy (spec-v2 §5.7):
        the same values come back."""
        with EditorLive(self.tmp) as live:
            live.set_card()
            live.setup_applied((1, DUB))
            opened = live.open(open_path(SINE, name="Sine Sub"))
            sound = Sound(opened)
            live.send(edit(1, [("defaultParams.lpfFrequency", number(0x35000000)), ("osc1.type", text("saw"))],
                           cables=[("lfo1", "defaultParams.pan", -0x8000000)]))
            sound.apply(live.changed(1))
            copy = live.recv_until(lambda m: kind(m) == "sound_xml", timeout=10).sound_xml
            self.assertEqual(copy.seq, 1)
        with EditorLive(self.tmp) as live:  # the same card cache
            live.send(edit(1, [("defaultParams.lpfFrequency", number(0))]))  # before the card: refused in turn
            self.assertEqual(live.edit_replies(1), ["error"])
            live.set_card()
            live.setup_applied((1, DUB))
            reopened = live.open(open_xml(copy.xml, name="Sine Sub", source_path=SINE))
            self.assertTrue(reopened.ok, reopened.error)
            self.assertEqual((reopened.name, reopened.source_path), ("Sine Sub", SINE))
            self.assert_same_sound(reopened, sound)


    def test_trying_the_songs_reverb_and_the_bend_ranges(self):
        """E51 (spec-v2 §15): the values the preset doesn't store, edited as any Setting, never saved, and the Song's
        reverb back at an FX song change (SoundChanged with seq 0, after SetupApplied) and after a restart."""
        card = self.tmp / "card"
        make_fx_song_card(card)
        with EditorLive(self.tmp) as live:
            self.assertIn("try_unsaved", list(live.client.hello.capabilities))
            live.set_card(card)
            live.setup_applied()
            opened = live.open(open_path(DUB, name="Dub Sub"))
            self.assertTrue(opened.ok, opened.error)
            sound = Sound(opened)
            self.assertEqual(sound.values["song.reverb.roomSize"], ("number", 30))
            self.assertEqual(sound.values["clip.bendRange"], ("number", 2))
            self.assertEqual(sound.values["clip.bendRangeMPE"], ("number", 48))
            self.assertEqual(sound.values["song.reverb.compressor.volume"], ("number", -1))
            self.assertNotIn("clip.sequenceDirection", sound.values)
            hidden = {h.name: h.reason for h in opened.hidden}
            self.assertEqual(hidden["song.reverb.compressor.shape"], "The reverb's sidechain volume is Auto")
            options = {o.name: [c.value for c in o.choices] for o in opened.options}
            self.assertEqual(options["song.reverb.model"], ["0", "1", "2"])
            self.assertEqual(len(options["song.reverb.compressor.sync"]), 10)
            self.assertEqual(options["song.reverb.compressor.sync"][0], "0:0")

            live.send(edit(1, [("song.reverb.roomSize", number(40)), ("clip.bendRange", number(12))]))
            changed = live.changed(1)
            self.assertEqual({c.name: (c.old_value.number, c.new_value.number) for c in changed.changes},
                             {"song.reverb.roomSize": (30, 40), "clip.bendRange": (2, 12)})
            self.assertEqual(list(changed.errors), [])
            xml = live.sound_xml().xml
            self.assertNotIn("roomSize", xml)
            self.assertNotIn("bendRange", xml)

            # An FX song change: its reverb comes in, and the GUI hears it with seq 0 right after SetupApplied.
            live.send(setup_with_fx("SONGS/FX SONG.XML"))
            live.send(edit(2, [("song.reverb.width", number(10))]))
            live.recv_until(lambda m: kind(m) == "setup_applied")
            back = live.recv_until(lambda m: kind(m) == "sound_changed").sound_changed
            self.assertEqual(back.seq, 0)
            moved = {c.name: (value(c.old_value), value(c.new_value)) for c in back.changes}
            self.assertEqual(moved["song.reverb.roomSize"], (("number", 40), ("number", 45)))  # the song's 0.9
            self.assertEqual(moved["song.reverb.model"], (("number", 1), ("number", 2)))  # Digital
            self.assertNotIn("clip.bendRange", moved)  # the clip's: it stays until the sound closes
            self.assertEqual(live.edit_replies(1), [2])

            # Closing the sound: the bend ranges go with its clip, the reverb is the FX song's.
            live.send(pb.ToEngine(close_sound=pb.CloseSound()))
            again = Sound(live.open(open_path(DUB, name="Dub Sub")))
            self.assertEqual(again.values["clip.bendRange"], ("number", 2))
            self.assertEqual(again.values["song.reverb.roomSize"], ("number", 45))
            live.send(edit(3, [("song.reverb.roomSize", number(5))]))
            live.changed(3)
        # A restart: the blank song's reverb again, whatever was tried.
        with EditorLive(self.tmp) as live:
            live.set_card(card)
            live.setup_applied()
            opened = Sound(live.open(open_path(DUB, name="Dub Sub")))
            self.assertEqual(opened.values["song.reverb.roomSize"], ("number", 30))


def setup_with_fx(fx_song):
    return engine_client.setup_message((), fx_song)


if __name__ == "__main__":
    unittest.main()
