"""tools/engine_client.py's message helpers (E36: the FX song in SetSetup, spec §5, §7.4)."""

import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))

import engine_client  # noqa: E402
from proto_gen import engine_pb2 as pb  # noqa: E402


class SetupMessageTests(unittest.TestCase):
    def test_bindings_and_an_fx_song(self):
        msg = engine_client.setup_message([(1, "SYNTHS/A.XML"), (10, "KITS/B.XML")], fx_song="SONGS/S.XML")
        decoded = pb.ToEngine.FromString(msg.SerializeToString())
        self.assertEqual(decoded.WhichOneof("kind"), "set_setup")
        self.assertEqual([(b.channel, b.path) for b in decoded.set_setup.bindings],
                         [(1, "SYNTHS/A.XML"), (10, "KITS/B.XML")])
        self.assertEqual(decoded.set_setup.fx_song, "SONGS/S.XML")

    def test_none_is_an_empty_fx_song(self):
        msg = engine_client.setup_message([(1, "SYNTHS/A.XML")])
        self.assertEqual(msg.set_setup.fx_song, "")
        self.assertEqual(engine_client.setup_message([]).WhichOneof("kind"), "set_setup")  # an empty Setup too

    def test_the_fx_song_result_and_catalog_songs_round_trip(self):
        applied = pb.FromEngine(setup_applied=pb.SetupApplied(
            results=[pb.BindingResult(channel=1, ok=True)],
            fx_song_result=pb.FxSongResult(ok=False, error="song not found on card image: SONGS/X.XML")))
        decoded = pb.FromEngine.FromString(applied.SerializeToString())
        self.assertFalse(decoded.setup_applied.fx_song_result.ok)
        self.assertIn("not found", decoded.setup_applied.fx_song_result.error)
        catalog = pb.Catalog(songs=[pb.PresetEntry(path="SONGS/S.XML", name="S")])
        self.assertEqual(pb.Catalog.FromString(catalog.SerializeToString()).songs[0].name, "S")


if __name__ == "__main__":
    unittest.main()
