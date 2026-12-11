"""gen_proto.py and engine.proto schema tests (E10, spec §7.1, §7.2, §7.4, §7.5)."""

import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
GEN_PROTO = ROOT / "tools/gen_proto.py"
TIMEOUT_S = 180


class GenProtoTests(unittest.TestCase):
    def test_committed_generated_files_are_up_to_date(self):
        r = subprocess.run([sys.executable, str(GEN_PROTO), "--check"],
                           capture_output=True, text=True, timeout=TIMEOUT_S)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)

    def test_check_fails_when_generated_file_drifts(self):
        with tempfile.TemporaryDirectory() as d:
            py_dir = Path(d) / "py"
            dart_dir = Path(d) / "dart"
            shutil.copytree(ROOT / "tools/proto_gen", py_dir)
            shutil.copytree(ROOT / "gui/lib/proto", dart_dir)
            pb_py = py_dir / "engine_pb2.py"
            pb_py.write_text(pb_py.read_text() + "\n# drift\n")
            r = subprocess.run([sys.executable, str(GEN_PROTO), "--check",
                                "--python-out", str(py_dir), "--dart-out", str(dart_dir)],
                               capture_output=True, text=True, timeout=TIMEOUT_S)
            self.assertNotEqual(r.returncode, 0, "gen_proto --check should fail on drifted Python output")
            self.assertIn("engine_pb2.py", r.stdout + r.stderr)

            # Also verify drift detection on Dart output.
            shutil.rmtree(py_dir)
            shutil.copytree(ROOT / "tools/proto_gen", py_dir)
            pb_dart = dart_dir / "engine.pb.dart"
            pb_dart.write_text(pb_dart.read_text() + "\n// drift\n")
            r = subprocess.run([sys.executable, str(GEN_PROTO), "--check",
                                "--python-out", str(py_dir), "--dart-out", str(dart_dir)],
                               capture_output=True, text=True, timeout=TIMEOUT_S)
            self.assertNotEqual(r.returncode, 0, "gen_proto --check should fail on drifted Dart output")
            self.assertIn("engine.pb.dart", r.stdout + r.stderr)

    def test_dart_generated_files_present_and_have_envelopes(self):
        dart_dir = ROOT / "gui/lib/proto"
        for name in ("engine.pb.dart", "engine.pbenum.dart", "engine.pbjson.dart"):
            path = dart_dir / name
            self.assertTrue(path.is_file(), f"missing {path}")
        pb_text = (dart_dir / "engine.pb.dart").read_text()
        for sym in ("class ToEngine ", "class FromEngine ", "class Hello ", "class Heartbeat ",
                    "class RenderDone ", "class ErrorReply ", "class OpenSound ", "class Edit ",
                    "class SoundOpened ", "class SoundChanged ", "class SoundXml ", "class Value ",
                    "class SaveSound ", "class SoundSaved ", "class SendToDeluge ", "class SendDone ",
                    "class Roll ", "class Templates ", "class RollDone ", "class RollFailed ",
                    "class SoundPickXml ", "class SoundPickEditor "):
            self.assertIn(sym, pb_text)
        enum_text = (dart_dir / "engine.pbenum.dart").read_text()
        self.assertIn("PROTOCOL_VERSION_CURRENT", enum_text)
        self.assertIn("class SendToDeluge_OnClash ", enum_text)

    def test_python_schema_covers_all_spec_messages_and_roundtrips(self):
        sys.path.insert(0, str(ROOT / "tools"))
        from proto_gen import engine_pb2  # noqa: PLC0415

        self.assertEqual(engine_pb2.PROTOCOL_VERSION_CURRENT, 6)

        expected_to = {
            "set_card", "set_setup", "audition", "note", "set_devices", "shutdown",
            "render_piece", "cancel_render", "play", "seek", "stop", "play_piece", "stop_piece",
            "open_sound", "close_sound", "edit", "get_sound_xml",
            "save_sound", "send_to_deluge", "cancel_send",
            "roll",
            "edit_kit",  # E52
            "list_folder", "get_waveform", "import_sample",  # E53
            "slice_sample",  # E58
            "list_dx7_bank", "load_dx7_patch",  # E54
        }
        actual_to = {f.name for f in engine_pb2.ToEngine.DESCRIPTOR.oneofs_by_name["kind"].fields}
        self.assertEqual(actual_to, expected_to)

        expected_from = {
            "hello", "heartbeat", "card_status", "catalog", "genres", "setup_applied",
            "midi_activity", "devices", "freeze", "render_progress", "render_done",
            "render_failed", "position", "error",
            "sound_opened", "sound_changed", "sound_xml",
            "sound_saved", "send_progress", "send_clash", "send_done",
            "templates", "roll_done", "roll_failed",
            "kit_changed",  # E52
            "folder_listing", "waveform", "sample_imported",  # E53
            "dx7_bank",  # E54
        }
        actual_from = {f.name for f in engine_pb2.FromEngine.DESCRIPTOR.oneofs_by_name["kind"].fields}
        self.assertEqual(actual_from, expected_from)

        # Round-trip a rich RenderPiece + RenderDone to verify optional/oneof/repeated fields.
        req = engine_pb2.ToEngine(
            render_piece=engine_pb2.RenderPiece(
                id="r1",
                length_s=60.0,
                wav_path="/tmp/a.wav",
                recipe=engine_pb2.Recipe(
                    genre="techno-dub",
                    seed=12345,
                    picks=[
                        engine_pb2.SoundPick(part=1, path="SYNTHS/002 Basic Square Bass.XML"),
                        engine_pb2.SoundPick(lane=0, path="SAMPLES/DRUMS/Kick/909 Kick.wav"),
                    ],
                ),
            )
        )
        decoded_req = engine_pb2.ToEngine.FromString(req.SerializeToString())
        self.assertEqual(decoded_req.WhichOneof("kind"), "render_piece")
        self.assertFalse(decoded_req.render_piece.recipe.HasField("entropy"))
        self.assertFalse(decoded_req.render_piece.recipe.HasField("tempo"))
        self.assertEqual(decoded_req.render_piece.recipe.picks[0].WhichOneof("target"), "part")
        self.assertEqual(decoded_req.render_piece.recipe.picks[1].WhichOneof("target"), "lane")

        done = engine_pb2.FromEngine(
            render_done=engine_pb2.RenderDone(
                id="r1",
                wav_path="/tmp/a.wav",
                duration_s=60.0,
                recipe=engine_pb2.Recipe(
                    genre="techno-dub",
                    seed=12345,
                    entropy=12345,
                    macros=[25, 30, 20, 15],
                    tempo=124.5,
                    key=9,
                    scale=1,
                    swing=10,
                    scale_name="Minor",
                ),
                sections=[engine_pb2.SectionMarker(name="INTRO", time_s=0.0)],
                peaks=[engine_pb2.PeakPair(min=-0.5, max=0.5)],
                notes=[engine_pb2.TimelineNote(part=1, start_s=0.0, length_s=0.25, pitch=36, velocity=100)],
                warnings=["missing FX sample"],
                peak_voices=12,
            )
        )
        decoded_done = engine_pb2.FromEngine.FromString(done.SerializeToString())
        self.assertEqual(decoded_done.render_done.peak_voices, 12)
        self.assertAlmostEqual(decoded_done.render_done.recipe.tempo, 124.5)
        self.assertEqual(list(decoded_done.render_done.recipe.macros), [25, 30, 20, 15])

    def test_v2_messages_and_oneofs_roundtrip(self):
        sys.path.insert(0, str(ROOT / "tools"))
        from proto_gen import engine_pb2 as pb  # noqa: PLC0415

        # Value oneof: number vs text
        v_num = pb.Value.FromString(pb.Value(number=-2147483648).SerializeToString())
        self.assertEqual(v_num.WhichOneof("kind"), "number")
        self.assertEqual(v_num.number, -2147483648)
        v_txt = pb.Value.FromString(pb.Value(text="analogSaw").SerializeToString())
        self.assertEqual(v_txt.WhichOneof("kind"), "text")
        self.assertEqual(v_txt.text, "analogSaw")

        # SoundPick oneof: path vs xml vs editor
        p_path = pb.SoundPick.FromString(pb.SoundPick(part=1, path="SYNTHS/A.XML").SerializeToString())
        self.assertEqual(p_path.WhichOneof("sound"), "path")
        self.assertEqual(p_path.path, "SYNTHS/A.XML")
        p_xml = pb.SoundPick.FromString(
            pb.SoundPick(part=2, xml=pb.SoundPickXml(name="Lead", xml="<sound/>")).SerializeToString()
        )
        self.assertEqual(p_xml.WhichOneof("sound"), "xml")
        self.assertEqual((p_xml.xml.name, p_xml.xml.xml), ("Lead", "<sound/>"))
        p_ed = pb.SoundPick.FromString(pb.SoundPick(part=3, editor=pb.SoundPickEditor()).SerializeToString())
        self.assertEqual(p_ed.WhichOneof("sound"), "editor")

        # OpenSound oneof: path vs xml
        open_p = pb.ToEngine.FromString(
            pb.ToEngine(open_sound=pb.OpenSound(path="SYNTHS/A.XML", name="A", source_path="SYNTHS/A.XML"))
            .SerializeToString()
        )
        self.assertEqual(open_p.open_sound.WhichOneof("source"), "path")
        open_x = pb.ToEngine.FromString(
            pb.ToEngine(open_sound=pb.OpenSound(xml="<sound/>", name="Pad 7")).SerializeToString()
        )
        self.assertEqual(open_x.open_sound.WhichOneof("source"), "xml")

        # Edit and SoundChanged
        edit = pb.Edit(
            seq=42,
            settings=[pb.SettingValue(name="osc1.type", value=pb.Value(text="saw"))],
            cables=[
                pb.PatchCable(
                    cable=pb.Cable(source="lfo1", destination="defaultParams.lpfFrequency"),
                    depth_of="velocity",
                    amount=0x08000000,
                    polarity="bipolar",
                )
            ],
            drag=True,
        )
        dec_edit = pb.ToEngine.FromString(pb.ToEngine(edit=edit).SerializeToString()).edit
        self.assertEqual(dec_edit.seq, 42)
        self.assertTrue(dec_edit.drag)
        self.assertTrue(dec_edit.cables[0].HasField("depth_of"))
        self.assertEqual(dec_edit.cables[0].depth_of, "velocity")

        changed = pb.FromEngine(
            sound_changed=pb.SoundChanged(
                seq=42,
                changes=[
                    pb.SettingChange(
                        name="osc1.type",
                        old_value=pb.Value(text="square"),
                        new_value=pb.Value(text="saw"),
                    )
                ],
                cable_changes=[
                    pb.CableChange(
                        cable=pb.Cable(source="lfo1", destination="cable.pitch"),
                        old_amount=0,
                        new_amount=0x08000000,
                        old_polarity="",
                        new_polarity="bipolar",
                    )
                ],
                hidden=[pb.HiddenSetting(name="osc1.type", reason="FM doesn't use the oscillator type")],
                hidden_changed=True,
                options=[
                    pb.SettingOptions(
                        name="osc1.type",
                        choices=[pb.OptionChoice(value="saw", label="Saw")],
                    )
                ],
                voices_released=True,
                errors=[pb.EditError(name="bad.setting", message="unknown setting")],
            )
        )
        dec_changed = pb.FromEngine.FromString(changed.SerializeToString()).sound_changed
        self.assertEqual(dec_changed.changes[0].old_value.text, "square")
        self.assertEqual(dec_changed.changes[0].new_value.text, "saw")
        self.assertFalse(dec_changed.cable_changes[0].HasField("depth_of"))
        self.assertTrue(dec_changed.hidden_changed)
        self.assertTrue(dec_changed.voices_released)

        # Save, Send, Roll
        send_req = pb.ToEngine.FromString(
            pb.ToEngine(
                send_to_deluge=pb.SendToDeluge(
                    id="s1", path="SYNTHS/A.XML", on_clash=pb.SendToDeluge.KEEP_BOTH
                )
            ).SerializeToString()
        )
        self.assertEqual(send_req.send_to_deluge.on_clash, pb.SendToDeluge.KEEP_BOTH)

        roll_done = pb.FromEngine.FromString(
            pb.FromEngine(
                roll_done=pb.RollDone(
                    id="r1",
                    template_id="pad",
                    roll_number=123456,
                    xml="<sound/>",
                    area_edit=edit,
                    draws=3,
                    metrics=pb.RollMetrics(
                        peak_dbfs=-3.2, rms_dbfs=-18.1, min_note_rms_dbfs=-22.0, tail_rms_dbfs=-72.0
                    ),
                )
            ).SerializeToString()
        ).roll_done
        self.assertEqual(roll_done.template_id, "pad")
        self.assertEqual(roll_done.roll_number, 123456)
        self.assertTrue(roll_done.HasField("area_edit"))
        self.assertAlmostEqual(roll_done.metrics.peak_dbfs, -3.2)


if __name__ == "__main__":
    unittest.main()
