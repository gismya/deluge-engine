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
            fx_song_result=pb.FxSongResult(ok=False, error="song not found on card image: SONGS/X.XML"),
            editor_channel=16,
            editor_all_channels=True))
        decoded = pb.FromEngine.FromString(applied.SerializeToString())
        self.assertFalse(decoded.setup_applied.fx_song_result.ok)
        self.assertIn("not found", decoded.setup_applied.fx_song_result.error)
        self.assertEqual(decoded.setup_applied.editor_channel, 16)
        self.assertTrue(decoded.setup_applied.editor_all_channels)
        catalog = pb.Catalog(songs=[pb.PresetEntry(path="SONGS/S.XML", name="S")])
        self.assertEqual(pb.Catalog.FromString(catalog.SerializeToString()).songs[0].name, "S")

    def test_v2_editor_save_send_roll_and_device_builders(self):
        self.assertEqual(
            engine_client.V2_CAPABILITIES,
            ("editor", "save", "send_to_deluge", "roll", "try_in_piece", "try_unsaved", "kits", "samples",
             "dx7_banks"),
        )
        bank = engine_client.list_dx7_bank_message("DX7/A.SYX")
        self.assertEqual(bank.list_dx7_bank.path, "DX7/A.SYX")
        load = engine_client.load_dx7_patch_message("DX7/A.SYX", 3, seq=7, drum=2)
        self.assertEqual((load.load_dx7_patch.osc, load.load_dx7_patch.index, load.load_dx7_patch.seq,
                          load.load_dx7_patch.drum), (1, 3, 7, 2))
        self.assertFalse(engine_client.load_dx7_patch_message("DX7/A.SYX", 0).load_dx7_patch.HasField("drum"))

        setup = engine_client.setup_message([(1, "SYNTHS/A.XML")], fx_song="SONGS/S.XML", editor_channel=15)
        self.assertEqual(setup.set_setup.editor_channel, 15)

        devs = engine_client.set_devices_message(
            audio_output="Built-in", midi_inputs=["Keystep"], deluge_port="Deluge Port 1"
        )
        self.assertEqual(devs.WhichOneof("kind"), "set_devices")
        self.assertEqual(devs.set_devices.deluge_port, "Deluge Port 1")

        open_p = engine_client.open_sound_message(path="SYNTHS/A.XML", name="A", source_path="SYNTHS/A.XML")
        self.assertEqual(open_p.open_sound.WhichOneof("source"), "path")
        open_x = engine_client.open_sound_message(xml="<sound/>", name="Rolled")
        self.assertEqual(open_x.open_sound.WhichOneof("source"), "xml")
        open_k = engine_client.open_sound_message(kit_from_sample="SAMPLES/A.wav")
        self.assertEqual(open_k.open_sound.WhichOneof("source"), "kit_from_sample")
        with self.assertRaises(ValueError):
            engine_client.open_sound_message(path="SYNTHS/A.XML", kit_from_sample="SAMPLES/A.wav")

        # E53: the sample messages.
        self.assertEqual(engine_client.list_folder_message("SAMPLES").list_folder.path, "SAMPLES")
        whole = engine_client.get_waveform_message("SAMPLES/A.wav").get_waveform
        self.assertFalse(whole.HasField("start_frame") or whole.HasField("end_frame"))
        ranged = engine_client.get_waveform_message("SAMPLES/A.wav", 0, 10).get_waveform
        self.assertTrue(ranged.HasField("start_frame") and ranged.end_frame == 10)
        self.assertEqual(engine_client.import_sample_message("/tmp/A.wav").import_sample.host_path, "/tmp/A.wav")
        with self.assertRaises(ValueError):
            engine_client.open_sound_message(path="SYNTHS/A.XML", xml="<sound/>")
        with self.assertRaises(ValueError):
            engine_client.value_message(True)

        self.assertEqual(engine_client.close_sound_message().WhichOneof("kind"), "close_sound")
        self.assertEqual(engine_client.get_sound_xml_message().WhichOneof("kind"), "get_sound_xml")

        edit = engine_client.edit_message(
            seq=7,
            settings=[("defaultParams.lpfFrequency", 0x40000000), ("osc1.type", "saw")],
            cables=[engine_client.patch_cable_message("lfo1", "cable.pitch", 0x08000000, "bipolar", depth_of="velocity")],
            drag=True,
        )
        self.assertEqual(edit.WhichOneof("kind"), "edit")
        self.assertEqual(edit.edit.seq, 7)
        self.assertEqual(edit.edit.settings[0].value.number, 0x40000000)
        self.assertEqual(edit.edit.settings[1].value.text, "saw")
        self.assertEqual(edit.edit.cables[0].depth_of, "velocity")
        self.assertTrue(edit.edit.drag)

        # E52: EditKit's three changes; add_drum's xml is optional (absent: the firmware's new drum).
        add = engine_client.add_drum_message()
        self.assertEqual((add.WhichOneof("kind"), add.edit_kit.WhichOneof("change")), ("edit_kit", "add_drum"))
        self.assertEqual(add.edit_kit.add_drum.after, -1)
        self.assertFalse(add.edit_kit.add_drum.HasField("xml"))
        back = engine_client.add_drum_message(2, "<sound/>")
        self.assertEqual((back.edit_kit.add_drum.after, back.edit_kit.add_drum.xml), (2, "<sound/>"))
        self.assertEqual(engine_client.remove_drum_message(3).edit_kit.remove_drum.index, 3)
        move = engine_client.move_drum_message(0, 4).edit_kit.move_drum
        self.assertEqual((move.from_index, move.to_index), (0, 4))

        save = engine_client.save_sound_message("SYNTHS/New.XML", overwrite=True)
        self.assertEqual((save.save_sound.path, save.save_sound.overwrite), ("SYNTHS/New.XML", True))

        send = engine_client.send_to_deluge_message("s1", "SYNTHS/New.XML", on_clash=pb.SendToDeluge.REPLACE)
        self.assertEqual(send.send_to_deluge.on_clash, pb.SendToDeluge.REPLACE)

        cancel = engine_client.cancel_send_message("s1")
        self.assertEqual(cancel.cancel_send.id, "s1")

        roll_whole = engine_client.roll_message("r1", "pad")
        self.assertFalse(roll_whole.roll.HasField("roll_number"))
        self.assertFalse(roll_whole.roll.HasField("area"))
        roll_area = engine_client.roll_message("r2", "pad", roll_number=99, area="filter")
        self.assertEqual((roll_area.roll.roll_number, roll_area.roll.area), (99, "filter"))

        pick_xml = engine_client.sound_pick_message(part=1, xml="<sound/>", xml_name="Bass")
        self.assertEqual(pick_xml.WhichOneof("sound"), "xml")
        self.assertEqual((pick_xml.xml.name, pick_xml.xml.xml), ("Bass", "<sound/>"))
        pick_ed = engine_client.sound_pick_message(part=2, editor=True)
        self.assertEqual(pick_ed.WhichOneof("sound"), "editor")


if __name__ == "__main__":
    unittest.main()
