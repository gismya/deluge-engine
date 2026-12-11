"""Saving in `serve` (E45, spec-v2 §6, §10.4), over the socket with tools/engine_client.py.

`deluge-engine serve --audio null --no-midi` on a temporary card folder of pack/'s CC0 files (tools/cc0_card.py):
SaveSound's `exists` guard on a file that isn't the user's (in another case too), a new file and an overwrite reaching
the card folder, SoundSaved before the card refresh's Catalog, a render worker started after the save loading the
saved file, a Binding playing on when its file is overwritten, a crash's leftover `._engine-save-` file never in the
Catalog, and late files (one copied in after boot, one changed after boot) opening with their bytes.

    DELUGE_ENGINE_BUILD=build/release python3 -m unittest tests/protocol/test_save_serve.py

Every Engine run has a timeout, plays to no speaker, and writes only inside the test's temporary folder.
"""

import sys
import tempfile
import time
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))  # run as a script too: `tests` and `tools` import from the repo root
sys.path.insert(0, str(ROOT / "tools"))
sys.path.insert(0, str(ROOT / "tests/protocol"))

import cc0_card  # noqa: E402
import engine_client  # noqa: E402
import test_pieces  # noqa: E402  (its CC0 picks and render requests)
from tests.protocol.test_editor_serve import EditorLive, value  # noqa: E402
from tests.protocol.test_live import DUB, PACK, RENDER_TIMEOUT_S, SINE, kind, note  # noqa: E402
from tests.helpers import files_under  # noqa: E402

LEFTOVER = "SYNTHS/._engine-save-deadbeef00c0ffee"  # a temporary file a crash left behind
CATALOG_TIMEOUT_S = 120  # the refresh boots the list helper (a limit, not a speed)


def catalog_paths(catalog):
    return [e.path for e in list(catalog.synths) + list(catalog.kits) + list(catalog.songs)]


class SaveLive(EditorLive):
    def save(self, path, overwrite=False):
        """SaveSound; returns (SoundSaved, its index in `seen`)."""
        self.send(engine_client.save_sound_message(path, overwrite))
        msg = self.recv_until(lambda m: kind(m) == "sound_saved" or (
            kind(m) == "error" and m.error.command == "save_sound"))
        return msg, len(self.seen) - 1

    def catalog_after(self, index):
        """The first Catalog after `seen[index]`, waiting for it."""
        for m in self.seen[index + 1:]:
            if kind(m) == "catalog":
                return m.catalog
        return self.recv_until(lambda m: kind(m) == "catalog", timeout=CATALOG_TIMEOUT_S).catalog


class SaveServeTests(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory(prefix="deluge-e45-")
        self.tmp = Path(self._tmp.name)
        self.card = self.tmp / "card"
        cc0_card.make_card(PACK, self.card)
        (self.card / LEFTOVER).write_text("<sound>half a save</sound>\n")

    def tearDown(self):
        self._tmp.cleanup()

    def test_exists_save_overwrite_catalog_render_and_a_binding(self):
        with SaveLive(self.tmp) as live:
            self.assertIn("save", list(live.client.hello.capabilities))
            live.set_card(self.card)
            first = next(m.catalog for m in live.seen if kind(m) == "catalog")
            self.assertIn(DUB, catalog_paths(first))
            self.assertFalse([p for p in catalog_paths(first) if "._engine" in p])
            live.setup_applied()

            # No sound open: refused whole.
            msg, _ = live.save("SYNTHS/Nothing.XML")
            self.assertEqual((kind(msg), msg.error.message), ("error", "no sound is open"))

            opened = live.open(engine_client.open_sound_message(path=DUB, name="GEN Dub Sub", source_path=DUB))
            self.assertTrue(opened.ok, opened.error)
            live.send(engine_client.edit_message(1, [("defaultParams.lpfFrequency", 0x30000000)]))
            self.assertEqual(live.edit_replies(1), [1])

            # A file that isn't the user's: `exists` without overwrite, in any case, and the card doesn't change.
            before = files_under(self.card)
            for path in (DUB, DUB.upper(), DUB.lower()):
                msg, _ = live.save(path)
                self.assertEqual((msg.sound_saved.path, msg.sound_saved.ok, msg.sound_saved.error),
                                 (path, False, "exists"))
            # A bad path: refused, nothing written.
            for path in ("SYNTHS/../Up.XML", "SYNTHS/What?.XML", "KITS/K.XML", "SYNTHS/" + "n" * 97 + ".XML"):
                msg, _ = live.save(path, overwrite=True)
                self.assertFalse(msg.sound_saved.ok, path)
                self.assertNotEqual(msg.sound_saved.error, "", path)
            self.assertEqual(files_under(self.card), before)

            # A new file in a new folder: in the card folder in the writer's form, SoundSaved, then the refresh's
            # Catalog lists it (and never the leftover).
            mine = "SYNTHS/AGENT/My Dub.XML"
            msg, at = live.save(mine)
            self.assertEqual((msg.sound_saved.path, msg.sound_saved.ok), (mine, True), msg.sound_saved.error)
            written = (self.card / mine).read_text()
            self.assertTrue(written.startswith("<?xml"), written[:80])
            self.assertIn('lpfFrequency="0x30000000"', written)
            catalog = live.catalog_after(at)
            self.assertIn(mine, catalog_paths(catalog))
            self.assertFalse([p for p in catalog_paths(catalog) if "._engine" in p])
            self.assertEqual({k: v for k, v in files_under(self.card).items() if k != mine}, before)

            # The sound now carries the file's name and path: GetSoundXml and later edits still answer in order.
            live.send(engine_client.edit_message(2, [("defaultParams.lpfFrequency", 0x28000000)]))
            self.assertEqual(live.edit_replies(1), [2])

            # Overwrite with another case: the file keeps its name, and the folder still has one file.
            msg, at = live.save("synths/agent/MY DUB.xml", overwrite=True)
            self.assertEqual((msg.sound_saved.path, msg.sound_saved.ok), (mine, True), msg.sound_saved.error)
            self.assertIn("0x28000000", (self.card / mine).read_text())
            self.assertEqual(sorted(p.name for p in (self.card / "SYNTHS/AGENT").iterdir()), ["My Dub.XML"])
            live.catalog_after(at)

            # A render worker started after the save boots on the refreshed image and loads the saved file as its
            # pick: it warns no more than one picking the file it was saved from.
            wavs = {rid: self.tmp / f"{rid}.wav" for rid in ("from", "saved")}
            picks = {"from": test_pieces.PICKS,
                     "saved": [(k, i, mine if (k, i) == ("part", 1) else p) for k, i, p in test_pieces.PICKS]}
            for rid, wav in wavs.items():
                live.send(test_pieces.render_request(rid, wav, seed=3, length=2.0, picks=picks[rid]))
            done = {}
            while len(done) < 2:
                m = live.recv_until(lambda m: kind(m) in ("render_done", "render_failed"), timeout=RENDER_TIMEOUT_S)
                done[getattr(m, kind(m)).id] = m
            for rid, m in done.items():
                self.assertEqual(kind(m), "render_done", (rid, m))
            played = {(p.WhichOneof("target"), getattr(p, p.WhichOneof("target"))): p.path
                      for p in done["saved"].render_done.recipe.picks}
            self.assertEqual(played[("part", 1)], mine)
            self.assertEqual(len(done["saved"].render_done.warnings), len(done["from"].render_done.warnings),
                             (list(done["saved"].render_done.warnings), list(done["from"].render_done.warnings)))

            # A Binding on the saved file plays on, as loaded, when its file is overwritten: no SetupApplied (nothing
            # reloads it) and its notes still sound. That it plays as it loaded (its level unchanged after a save that
            # silences the sound) is tests/edit/test_editor.cpp's testSaveAndLateFiles: serve plays to no output here.
            applied = live.setup_applied((1, mine))
            self.assertEqual([(r.channel, r.ok) for r in applied.results], [(1, True)], applied)
            live.send(engine_client.edit_message(3, [("defaultParams.lpfFrequency", 0x20000000)]))
            self.assertEqual(live.edit_replies(1), [3])
            msg, at = live.save(mine, overwrite=True)
            self.assertTrue(msg.sound_saved.ok, msg.sound_saved.error)
            live.catalog_after(at)
            self.assertFalse([m for m in live.seen[at:] if kind(m) == "setup_applied"])
            live.send(note(1, 48, True))
            live.heartbeats_until(lambda h: h.voices > 0)
            live.send(note(1, 48, False))
            self.assertIn("0x20000000", (self.card / mine).read_text())
            self.assertFalse([p for p in self.card.rglob("._engine-save-*") if p.name != Path(LEFTOVER).name])

    def test_late_files_open_with_their_bytes(self):
        with SaveLive(self.tmp) as live:
            live.set_card(self.card)
            live.setup_applied()
            sine = (self.card / SINE).read_text()
            self.assertIn("<lpfFrequency>0x7FFFFFFF</lpfFrequency>", sine)

            # A file copied into the card folder after boot opens with OpenSound{path}.
            late = "SYNTHS/LATE/Copied Sine.XML"
            (self.card / late).parent.mkdir(parents=True)
            (self.card / late).write_text(sine.replace("<lpfFrequency>0x7FFFFFFF", "<lpfFrequency>0x40000000"))
            opened = live.open(engine_client.open_sound_message(path=late, name="Sound", source_path=late))
            self.assertTrue(opened.ok, opened.error)
            values = {v.name: value(v.value) for v in opened.values}
            self.assertEqual(values["defaultParams.lpfFrequency"], ("number", 0x40000000))

            # A file changed after boot (same size, a later mtime) opens with its new content.
            time.sleep(0.01)
            (self.card / SINE).write_text(sine.replace("<lpfFrequency>0x7FFFFFFF", "<lpfFrequency>0x20000000"))
            opened = live.open(engine_client.open_sound_message(path=SINE, name="Sound", source_path=SINE))
            self.assertTrue(opened.ok, opened.error)
            values = {v.name: value(v.value) for v in opened.values}
            self.assertEqual(values["defaultParams.lpfFrequency"], ("number", 0x20000000))
            self.assertIn("late file: " + SINE, live.stderr())


if __name__ == "__main__":
    unittest.main()
