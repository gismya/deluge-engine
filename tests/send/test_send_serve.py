"""Send to a Deluge in `serve` (E61, spec-v2 §7.1, §7.2, §10.4): SendToDeluge, CancelSend, SetDevices.deluge_port and
Devices.deluge_ports over the socket, against the fake Deluge (`deluge-engine probe --din-udp ... --pace 0 --audio
null`).

    DELUGE_ENGINE_BUILD=build/release python3 -m unittest -v tests/send/test_send_serve.py

Every serve that sends runs with `--deluge-udp` and `--no-midi` (never CoreMIDI, never a real Deluge: DelugEmu's
"Deluge Port 1" may be on this Mac). `test_no_coremidi_route_under_the_guard` runs without `--no-midi` and without
`--deluge-udp`, under DELUGE_ENGINE_NO_DELUGE_MIDI (EngineClient sets it), to see the guard leave it no route; it only
reads MIDI input, and it sends SendToDeluge only after seeing the capability missing. Every serve runs with `--audio
null`; every Engine run has a timeout. CC0 content only: the card built by `tools/cc0_card.py`.
"""

import os
import sys
import tempfile
import time
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))  # run as a script too: `tests` and `tools` import from the repo root
sys.path.insert(0, str(ROOT / "tools"))
import cc0_card  # noqa: E402
import engine_client  # noqa: E402
from proto_gen import engine_pb2 as pb  # noqa: E402

from tests.helpers import build_dir  # noqa: E402
from tests.send.test_send import FIRMWARE, FakeDeluge, SmSysexUdpReader, free_udp_port  # noqa: E402

REPLY_TIMEOUT_S = 60


def other_port(*taken):
    port = free_udp_port()
    while port in taken:
        port = free_udp_port()
    return port


class ServeSendTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.engine = build_dir() / "deluge-engine"
        if not cls.engine.exists():
            raise unittest.SkipTest(f"no {cls.engine}")
        cls.tmp = tempfile.TemporaryDirectory(prefix="e61-serve-send-")
        cls.dir = Path(cls.tmp.name)
        cls.fake_card = cls.dir / "fake-card"
        cls.card = cls.dir / "card"
        cc0_files = cc0_card.make_card(FIRMWARE / "pack", cls.fake_card)
        synths = [p for p in cc0_files if p.startswith("SYNTHS/") and p.upper().endswith(".XML")]
        assert len(synths) >= 2, synths
        cls.bytes_a = (cls.fake_card / synths[0]).read_bytes()
        cls.bytes_b = (cls.fake_card / synths[1]).read_bytes()
        assert cls.bytes_a != cls.bytes_b

        cls.new_path = "SYNTHS/E61/SERVE NEW.XML"
        cls._put(cls.card, cls.new_path, cls.bytes_b)
        # Each clash test has its own path, on both cards with different bytes.
        cls.clash = {name: f"SYNTHS/E61/CLASH {name}.XML" for name in ("REPLACE", "KEEP")}
        for path in cls.clash.values():
            cls._put(cls.fake_card, path, cls.bytes_a)
            cls._put(cls.card, path, cls.bytes_b)
        # Big enough that a cancel lands mid-send (2048 blocks).
        cls.big_path = "SAMPLES/E61/BIG.WAV"
        cls._put(cls.card, cls.big_path, bytes((i * 131 + 7) & 0xFF for i in range(1024 * 1024)))
        cls.port_path = "SYNTHS/E61/PORT.XML"
        cls._put(cls.card, cls.port_path, cls.bytes_a)

        cls.listen_port = free_udp_port()
        cls.send_port = other_port(cls.listen_port)
        cls.udp = f"{cls.listen_port}:{cls.send_port}"
        cls.fake = FakeDeluge(cls.engine, cls.fake_card, cls.dir / "cache", cls.listen_port, cls.send_port, pace=0)
        cls.fake.start()

    @classmethod
    def tearDownClass(cls):
        if hasattr(cls, "fake"):
            cls.fake.stop()
        if hasattr(cls, "tmp"):
            cls.tmp.cleanup()

    @staticmethod
    def _put(card, path, data):
        (card / path).parent.mkdir(parents=True, exist_ok=True)
        (card / path).write_bytes(data)

    def client(self, *extra):
        return engine_client.EngineClient(self.engine, audio="null", card=self.card,
                                          extra_args=["--no-midi", *extra])

    def read_from_fake(self, path):
        reader = SmSysexUdpReader(self.listen_port, self.send_port)
        try:
            return reader.read_file(path)
        finally:
            reader.close()

    def until_done(self, client, send_id):
        """The send's messages up to its SendDone or SendClash: (progress list, the final message)."""
        progress = []
        deadline = time.monotonic() + REPLY_TIMEOUT_S
        while True:
            msg = client.recv(timeout=max(0.1, deadline - time.monotonic()))
            kind = msg.WhichOneof("kind")
            if kind == "send_progress" and msg.send_progress.id == send_id:
                progress.append((msg.send_progress.done_bytes, msg.send_progress.total_bytes))
            elif kind in ("send_done", "send_clash") and getattr(msg, kind).id == send_id:
                return progress, msg
            elif kind == "error":
                self.fail(f"ErrorReply: {msg.error}")

    def send(self, client, send_id, path, on_clash=pb.SendToDeluge.ASK):
        client.send_to_deluge(send_id, path, on_clash)
        return self.until_done(client, send_id)

    def test_capability_and_devices_list_the_udp_port(self):
        with self.client("--deluge-udp", self.udp) as c:
            self.assertIn(engine_client.CAPABILITY_SEND_TO_DELUGE, c.hello.capabilities)
            first = c.recv(timeout=5.0)
            self.assertEqual(first.WhichOneof("kind"), "devices")
            self.assertEqual(list(first.devices.deluge_ports), [f"udp {self.udp}"])

    def test_no_route_without_midi_or_udp(self):
        # --no-midi and no --deluge-udp: no Deluge to send to, so no capability and an ErrorReply.
        with self.client() as c:
            self.assertNotIn(engine_client.CAPABILITY_SEND_TO_DELUGE, c.hello.capabilities)
            c.send_to_deluge("x", self.new_path)
            reply, _ = c.recv_until(lambda m: m.WhichOneof("kind") == "error", timeout=10.0)
            self.assertEqual(reply.error.command, "send_to_deluge")

    def test_no_coremidi_route_under_the_guard(self):
        # A serve with MIDI and without --deluge-udp would send through CoreMIDI; EngineClient sets
        # DELUGE_ENGINE_NO_DELUGE_MIDI, so it has no route. Sent only after the capability is seen to be missing.
        with engine_client.EngineClient(self.engine, audio="null", card=self.card,
                                        extra_args=["--midi-virtual-name", f"E61 guard {os.getpid()}"]) as c:
            self.assertNotIn(engine_client.CAPABILITY_SEND_TO_DELUGE, c.hello.capabilities)
            devices, _ = c.recv_until(lambda m: m.WhichOneof("kind") == "devices", timeout=10.0)
            self.assertEqual(list(devices.devices.deluge_ports), [])
            c.send_to_deluge("guarded", self.new_path)
            reply, _ = c.recv_until(lambda m: m.WhichOneof("kind") in ("error", "send_done"), timeout=10.0)
            self.assertEqual(reply.WhichOneof("kind"), "error")
            self.assertEqual(reply.error.command, "send_to_deluge")

    def test_send_gives_progress_and_done(self):
        with self.client("--deluge-udp", self.udp) as c:
            progress, done = self.send(c, "new", self.new_path)
            self.assertEqual(done.WhichOneof("kind"), "send_done", done)
            self.assertTrue(done.send_done.ok, done.send_done.error)
            self.assertEqual(done.send_done.deluge_path, self.new_path)
            self.assertTrue(progress, "no SendProgress")
            # The first comes while the Deluge is checked, with no files yet (E55).
            self.assertEqual(progress[0], (0, 0))
            progress = progress[1:]
            self.assertEqual(progress[-1], (len(self.bytes_b), len(self.bytes_b)))
            self.assertEqual([t for _, t in progress], [len(self.bytes_b)] * len(progress))
            self.assertEqual(progress, sorted(progress))
        self.assertEqual(self.read_from_fake(self.new_path), self.bytes_b)

    def test_ask_clash_then_replace(self):
        path = self.clash["REPLACE"]
        with self.client("--deluge-udp", self.udp) as c:
            _, clash = self.send(c, "r1", path)
            self.assertEqual(clash.WhichOneof("kind"), "send_clash", clash)
            self.assertEqual(clash.send_clash.path, path)
            self.assertEqual(self.read_from_fake(path), self.bytes_a)  # untouched
            _, done = self.send(c, "r2", path, pb.SendToDeluge.REPLACE)
            self.assertTrue(done.send_done.ok, done.send_done.error)
            self.assertEqual(done.send_done.deluge_path, path)
        self.assertEqual(self.read_from_fake(path), self.bytes_b)

    def test_ask_clash_then_keep_both(self):
        path = self.clash["KEEP"]
        kept = path[: -len(".XML")] + " 2.XML"
        with self.client("--deluge-udp", self.udp) as c:
            _, clash = self.send(c, "k1", path)
            self.assertEqual(clash.WhichOneof("kind"), "send_clash", clash)
            _, done = self.send(c, "k2", path, pb.SendToDeluge.KEEP_BOTH)
            self.assertTrue(done.send_done.ok, done.send_done.error)
            self.assertEqual(done.send_done.deluge_path, kept)
        self.assertEqual(self.read_from_fake(path), self.bytes_a)
        self.assertEqual(self.read_from_fake(kept), self.bytes_b)

    def test_deluge_port_from_set_devices(self):
        with self.client("--deluge-udp", self.udp) as c:
            c.set_devices(deluge_port="E61 no such port")
            _, done = self.send(c, "p1", self.port_path)
            self.assertFalse(done.send_done.ok)
            self.assertIn("'E61 no such port'", done.send_done.error)
            c.set_devices(deluge_port=f"udp {self.udp}")
            _, done = self.send(c, "p2", self.port_path, pb.SendToDeluge.REPLACE)
            self.assertTrue(done.send_done.ok, done.send_done.error)
            c.set_devices()  # empty: found by name again
            _, done = self.send(c, "p3", self.port_path, pb.SendToDeluge.REPLACE)
            self.assertTrue(done.send_done.ok, done.send_done.error)
        self.assertEqual(self.read_from_fake(self.port_path), self.bytes_a)

    def test_cancel_mid_send_leaves_no_partial_file(self):
        with self.client("--deluge-udp", self.udp) as c:
            c.send_to_deluge("big", self.big_path)
            # A second send waits behind it; cancelling it answers at once and it never starts.
            c.send_to_deluge("queued", self.new_path, pb.SendToDeluge.REPLACE)
            first, _ = c.recv_until(lambda m: m.WhichOneof("kind") == "send_progress"
                                    and m.send_progress.total_bytes > 0, timeout=REPLY_TIMEOUT_S)
            self.assertEqual(first.send_progress.id, "big")
            self.assertLess(first.send_progress.done_bytes, first.send_progress.total_bytes)
            c.cancel_send("queued")
            _, queued = self.until_done(c, "queued")
            self.assertFalse(queued.send_done.ok)
            self.assertIn("cancelled", queued.send_done.error)
            c.cancel_send("big")
            progress, done = self.until_done(c, "big")
            self.assertEqual(done.WhichOneof("kind"), "send_done")
            self.assertFalse(done.send_done.ok)
            self.assertIn("cancelled", done.send_done.error)
            self.assertIn("partial file removed", done.send_done.error)
            self.assertLess(max([d for d, _ in progress] or [0]), 1024 * 1024)
        with self.assertRaises(FileNotFoundError):
            self.read_from_fake(self.big_path)


if __name__ == "__main__":
    unittest.main()
