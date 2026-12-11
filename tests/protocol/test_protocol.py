"""Protocol end-to-end tests (E10, spec §7.1, §7.2, §7.4, §7.5, §7.7).

Drives `deluge-engine serve --audio null` via `tools/engine_client.py` over a Unix domain socket.

    DELUGE_ENGINE_BUILD=build/release python3 -m unittest tests/protocol/test_protocol.py
"""

import socket
import struct
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))  # run as a script too: `tests` and `tools` import from the repo root
sys.path.insert(0, str(ROOT / "tools"))

import engine_client  # noqa: E402
from proto_gen import engine_pb2  # noqa: E402
from tests.helpers import build_dir  # noqa: E402

TIMEOUT_S = 20


def engine_binary():
    return build_dir() / "deluge-engine"


def unit_binary():
    return build_dir() / "test_protocol_unit"


class ProtocolUnitTests(unittest.TestCase):
    def test_cpp_unit_suite(self):
        # 0.3 s normally; the limit is generous because a loaded machine once stalled it past 20 s.
        r = subprocess.run([str(unit_binary())], capture_output=True, text=True, timeout=120)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)


class ProtocolServeTests(unittest.TestCase):
    def test_hello_heartbeats_for_two_seconds_and_clean_shutdown(self):
        """Ticket #26 acceptance: start with --audio null, read Hello, count heartbeats for 2 s, shutdown exit 0."""
        with engine_client.EngineClient(engine_binary(), audio="null") as client:
            hello = client.hello
            self.assertEqual(hello.protocol_version, engine_pb2.PROTOCOL_VERSION_CURRENT)
            self.assertEqual(hello.protocol_version, 6)
            self.assertTrue(hello.engine_version, "engine_version should be non-empty")
            self.assertTrue(hello.firmware_commit, "firmware_commit should be non-empty")
            # E15, E12, E19, E44 (editor), E45 (save), E49 (roll), E51 (try_unsaved); E41 adds v2 schema without advertising unimplemented v2
            # capabilities.
            # send_to_deluge (E61) isn't here either: EngineClient sets DELUGE_ENGINE_NO_DELUGE_MIDI, so this serve,
            # with MIDI and without --deluge-udp, has no route to a Deluge.
            self.assertEqual(list(hello.capabilities),
                             ["pieces", "render", "roll", "samples", "setups", "audition", "play_live", "editor",
                              "kits", "dx7_banks", "save", "try_in_piece", "try_unsaved"])
            for v2_cap in engine_client.V2_CAPABILITIES:
                if v2_cap not in (engine_client.CAPABILITY_EDITOR, engine_client.CAPABILITY_SAVE,
                                  engine_client.CAPABILITY_TRY_IN_PIECE, engine_client.CAPABILITY_ROLL,
                                  engine_client.CAPABILITY_TRY_UNSAVED, engine_client.CAPABILITY_KITS,
                                  engine_client.CAPABILITY_SAMPLES, engine_client.CAPABILITY_DX7_BANKS):
                    self.assertNotIn(v2_cap, hello.capabilities)

            # E16: Devices goes out right after Hello (spec §7.4).
            first = client.recv(timeout=5.0)
            self.assertEqual(first.WhichOneof("kind"), "devices")

            heartbeats = []
            deadline = time.monotonic() + 2.1
            while time.monotonic() < deadline:
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    break
                try:
                    msg = client.recv(timeout=min(remaining, 0.5))
                except TimeoutError:
                    continue
                self.assertEqual(msg.WhichOneof("kind"), "heartbeat")
                self.assertEqual(msg.heartbeat.voices, 0)
                self.assertEqual(msg.heartbeat.underruns, 0)
                heartbeats.append(msg.heartbeat)

            # 4 Hz over ~2.1 s => expect roughly 7-9 heartbeats (allow CI scheduling slack: 5..14).
            self.assertGreaterEqual(len(heartbeats), 5, f"too few heartbeats in 2.1 s: {len(heartbeats)}")
            self.assertLessEqual(len(heartbeats), 14, f"too many heartbeats in 2.1 s: {len(heartbeats)}")

            rc = client.shutdown(timeout=5.0)
            self.assertEqual(rc, 0, client.stderr_text())
            self.assertFalse(Path(client.socket_path).exists(), "serve should unlink its socket on clean shutdown")

    def test_pieces_live_before_a_card(self):
        # Every message is implemented now (E19 was the last); set_setup, audition, note, play_piece and stop_piece
        # are tested with a card in tests/protocol/test_live.py. Before a card: PlayPiece answers ErrorReply{play_piece}
        # (a bad Recipe at once, a good one because nothing runs), StopPiece with no Piece answers nothing.
        cases = [
            (engine_pb2.ToEngine(play_piece=engine_pb2.PlayPiece()), "the recipe needs a genre"),
            (engine_pb2.ToEngine(play_piece=engine_pb2.PlayPiece(recipe=engine_pb2.Recipe(genre="techno-dub"))),
             "send setcard first"),
        ]
        with engine_client.EngineClient(engine_binary(), audio="null") as client:
            client.send(engine_pb2.ToEngine(stop_piece=engine_pb2.StopPiece()))
            for req, text in cases:
                client.send(req)
                reply, _ = client.recv_until(lambda m: m.WhichOneof("kind") not in ("heartbeat", "devices"),
                                             timeout=5.0)
                self.assertEqual(reply.WhichOneof("kind"), "error", f"{req} got {reply}")
                self.assertEqual(reply.error.command, "play_piece")
                self.assertIn(text, reply.error.message.lower())
            self.assertEqual(client.shutdown(timeout=5.0), 0)

    def test_v2_unimplemented_commands_get_error_reply_and_new_fields_ignored(self):
        """E41 (spec-v2 §10.3-§10.6): every new GUI->Engine command not yet implemented gets ErrorReply
        (unimplemented). The editor's (E44) and SaveSound (E45) answer before a card that the live Engine isn't running (CloseSound answers
        nothing); tests/protocol/test_editor_serve.py tests them with one. SetSetup's editor channel is 0 (none) before
        a card. SetDevices.deluge_port is accepted (E61). SendToDeluge and CancelSend (E61) are tested in
        tests/send/test_send_serve.py, always with --deluge-udp: never here, where serve would send through CoreMIDI."""
        with engine_client.EngineClient(engine_binary(), audio="null") as client:
            # New GUI -> Engine commands must each answer ErrorReply naming the command.
            client.close_sound()  # E44: nothing is open, so no reply (the next reply is open_sound's)
            commands = [
                ("open_sound", "send setcard first",
                 lambda: client.open_sound(path="SYNTHS/A.XML", name="A", source_path="SYNTHS/A.XML")),
                ("edit", "send setcard first", lambda: client.edit(seq=1, settings=[("osc1.type", "saw")])),
                ("get_sound_xml", "send setcard first", lambda: client.get_sound_xml()),
                ("save_sound", "send setcard first", lambda: client.save_sound("SYNTHS/Out.XML", overwrite=False)),
            ]
            for expected_cmd, text, invoke in commands:
                invoke()
                reply, _ = client.recv_until(
                    lambda m: m.WhichOneof("kind") not in ("heartbeat", "devices"), timeout=5.0
                )
                self.assertEqual(reply.WhichOneof("kind"), "error", f"{expected_cmd} got {reply}")
                self.assertEqual(reply.error.command, expected_cmd)
                self.assertIn(text, reply.error.message.lower())

            # E49: a Roll before a card answers RollFailed (every Roll gets RollDone or RollFailed), not ErrorReply.
            client.roll("r1", "pad")
            reply, _ = client.recv_until(lambda m: m.WhichOneof("kind") not in ("heartbeat", "devices"), timeout=5.0)
            self.assertEqual(reply.WhichOneof("kind"), "roll_failed", reply)
            self.assertEqual(reply.roll_failed.id, "r1")
            self.assertIn("send setcard first", reply.roll_failed.error.lower())

            # SetSetup with editor_channel is accepted; before a card the editor listens nowhere.
            applied = client.set_setup([], editor_channel=16, timeout=5.0)
            self.assertEqual(len(applied.results), 0)
            self.assertEqual(applied.editor_channel, 0)
            self.assertFalse(applied.editor_all_channels)

            # SetDevices with deluge_port is accepted (E61: the port the next send uses); no ErrorReply follows.
            client.set_devices(deluge_port="Deluge Port 1")
            # E47 (spec-v2 §9): PlayPiece takes an XML pick (here it gets as far as the missing card) and refuses an
            # editor pick by name, rather than dropping either silently.
            for pick, text in ((engine_client.sound_pick_message(part=1, xml="<sound/>", xml_name="Bass"),
                                "send setcard first"),
                               (engine_client.sound_pick_message(part=1, editor=True), "editor pick")):
                client.send(engine_pb2.ToEngine(play_piece=engine_pb2.PlayPiece(
                    recipe=engine_pb2.Recipe(genre="techno-dub", picks=[pick]))))
                reply, _ = client.recv_until(
                    lambda m: m.WhichOneof("kind") not in ("heartbeat", "devices"), timeout=5.0
                )
                self.assertEqual(reply.WhichOneof("kind"), "error")
                self.assertEqual(reply.error.command, "play_piece")
                self.assertIn(text, reply.error.message.lower())

            self.assertEqual(client.shutdown(timeout=5.0), 0)

    def test_trace_logs_messages_in_protobuf_text_format(self):
        with engine_client.EngineClient(engine_binary(), audio="null", trace=True) as client:
            client.send(engine_client.setup_message([(1, "SYNTHS/trace-card.XML")]))
            # No card yet: the binding fails (E12).
            reply, _ = client.recv_until(lambda m: m.WhichOneof("kind") == "setup_applied", timeout=5.0)
            self.assertFalse(reply.setup_applied.results[0].ok)
            client.send(engine_pb2.ToEngine(play_piece=engine_pb2.PlayPiece()))
            reply, _ = client.recv_until(lambda m: m.WhichOneof("kind") == "error", timeout=5.0)
            self.assertEqual(reply.error.command, "play_piece")
            # Wait for at least one heartbeat so trace output includes it.
            hb, _ = client.recv_until(lambda m: m.WhichOneof("kind") == "heartbeat", timeout=5.0)
            self.assertEqual(hb.WhichOneof("kind"), "heartbeat")
            rc = client.shutdown(timeout=5.0)
            self.assertEqual(rc, 0)
            stderr = client.stderr_text()
            self.assertIn("hello {", stderr)
            self.assertIn("protocol_version: 6", stderr)
            self.assertIn("set_setup {", stderr)
            self.assertIn("SYNTHS/trace-card.XML", stderr)
            self.assertIn("setup_applied {", stderr)
            self.assertIn("error {", stderr)
            self.assertIn("heartbeat {", stderr)
            self.assertIn("shutdown {", stderr)

    def test_oversized_frame_is_rejected_cleanly(self):
        with tempfile.TemporaryDirectory(prefix="deluge_sock_", dir="/tmp") as d:
            sock_path = str(Path(d) / "eng.sock")
            proc = subprocess.Popen(
                [str(engine_binary()), "serve", "--socket", sock_path, "--audio", "null"],
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
            )
            try:
                sock = engine_client.connect_with_retry(sock_path, timeout=5.0)
                try:
                    # Read initial Hello
                    hello_msg = engine_client.read_frame(sock, engine_pb2.FromEngine, timeout=5.0)
                    self.assertEqual(hello_msg.WhichOneof("kind"), "hello")
                    # Send frame length exceeding 16 MiB limit (spec §7.1)
                    sock.sendall(struct.pack("<I", engine_client.MAX_FRAME_BYTES + 1))
                    # Expect an ErrorReply or clean disconnect, never a crash/signal.
                    try:
                        msg = engine_client.read_frame(sock, engine_pb2.FromEngine, timeout=5.0)
                        while msg.WhichOneof("kind") in ("heartbeat", "devices"):
                            msg = engine_client.read_frame(sock, engine_pb2.FromEngine, timeout=5.0)
                        self.assertEqual(msg.WhichOneof("kind"), "error")
                    except EOFError:
                        pass
                finally:
                    sock.close()
                rc = proc.wait(timeout=5.0)
                self.assertGreaterEqual(rc, 0, f"engine crashed with signal {-rc}: {proc.stderr.read()}")
            finally:
                if proc.poll() is None:
                    proc.kill()
                    proc.wait(timeout=5.0)

    def test_client_gone_mid_frame_ends_serve_cleanly(self):
        """A client that dies halfway through a frame (its header and part of the payload sent): serve treats it as a
        disconnect, runs its shutdown and exits 0, with no socket file left."""
        client = engine_client.EngineClient(engine_binary(), audio="null")
        client.start()
        try:
            frame = engine_client.encode_frame(engine_pb2.ToEngine(set_card=engine_pb2.SetCard(folder="/x" * 50)))
            client.sock.sendall(frame[: len(frame) // 2])
            client.sock.close()
            client.sock = None
            rc = client.proc.wait(timeout=10.0)
            self.assertEqual(rc, 0, client.stderr_text())
            self.assertFalse(Path(client.socket_path).exists())
        finally:
            client.close()

    def test_cli_usage_errors(self):
        r = subprocess.run([str(engine_binary()), "serve"], capture_output=True, text=True, timeout=TIMEOUT_S)
        self.assertEqual(r.returncode, 2)
        r2 = subprocess.run([str(engine_binary()), "unknown-cmd"], capture_output=True, text=True, timeout=TIMEOUT_S)
        self.assertEqual(r2.returncode, 2)


if __name__ == "__main__":
    unittest.main()
