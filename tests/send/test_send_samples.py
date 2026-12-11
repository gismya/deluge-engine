"""Sending with samples (E55, spec-v2 §13.5) in `serve`, against the fake Deluge (`deluge-engine probe --din-udp ...
--pace 0 --audio null`, the firmware's own smSysex handler): only the samples the Deluge lacks go, then the preset;
a sample at the same path with another size stops the send before anything is written; a cancel during a sample
leaves no partial file and no preset; SendProgress counts every byte sent.

    DELUGE_ENGINE_BUILD=build/release python3 -m unittest -v tests/send/test_send_samples.py

Every serve runs with `--deluge-udp`, `--no-midi` and `--audio null` (never CoreMIDI, never a real Deluge), under
DELUGE_ENGINE_NO_DELUGE_MIDI (EngineClient sets it); every Engine run has a timeout. CC0 content only: the samples
are pack/'s CC0 ones (tools/cc0_card.py) and bytes this test makes.
"""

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

REPLY_TIMEOUT_S = 120

# Two of pack/'s CC0 samples (pack/LICENSES.md, "Generated files").
CLAP = "SAMPLES/DRUMS/Clap/GEN Clap 1.wav"
RIDE = "SAMPLES/DRUMS/Ride/GEN Ride 1.wav"


def preset_naming(*samples):
    """A Synth preset whose oscillators play `samples` (written as the firmware writes fileName: osc1 as an element,
    osc2 as an attribute)."""
    osc1 = f'\t<osc1 type="sample">\n\t\t<fileName>{samples[0]}</fileName>\n\t</osc1>\n'
    osc2 = f'\t<osc2 type="sample" fileName="{samples[1]}">\n\t</osc2>\n' if len(samples) > 1 else ""
    return (f'<?xml version="1.0" encoding="UTF-8"?>\n<sound firmwareVersion="4.1.0" mode="subtractive">\n'
            f'{osc1}{osc2}</sound>\n').encode()


def made_bytes(n, seed):
    return bytes((i * 131 + seed) & 0xFF for i in range(n))


class ServeSendSamplesTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.engine = build_dir() / "deluge-engine"
        if not cls.engine.exists():
            raise unittest.SkipTest(f"no {cls.engine}")
        cls.tmp = tempfile.TemporaryDirectory(prefix="e55-send-samples-")
        cls.dir = Path(cls.tmp.name)
        cls.card = cls.dir / "card"
        cls.fake_card = cls.dir / "fake-card"
        cc0_card.make_card(FIRMWARE / "pack", cls.card)
        cc0_card.make_card(FIRMWARE / "pack", cls.fake_card)
        cls.clap = (cls.card / CLAP).read_bytes()
        cls.ride = (cls.card / RIDE).read_bytes()

        # 1. Two CC0 samples, the clap already on the fake (same size, other bytes: judged by path and size, it
        # mustn't be sent again), the ride not.
        cls.fake_clap = bytes(reversed(cls.clap))
        assert cls.fake_clap != cls.clap
        cls._put(cls.fake_card, CLAP, cls.fake_clap)
        # More files beside it than one `dir` reply holds, so the listing takes several pages.
        for i in range(11):
            cls._put(cls.fake_card, f"SAMPLES/DRUMS/Clap/E55 filler sample with a longish name {i:02d}.wav",
                     made_bytes(10 + i, i))
        (cls.fake_card / RIDE).unlink()
        cls.two_path = "SYNTHS/E55/TWO SAMPLES.XML"
        cls.two = preset_naming(CLAP, RIDE)
        cls._put(cls.card, cls.two_path, cls.two)

        # 2. A sample at the same path with another size, and one the fake lacks.
        cls.clash_sample = "SAMPLES/E55/CLASH.wav"
        cls.clash_other = "SAMPLES/E55/CLASH OTHER.wav"
        cls._put(cls.card, cls.clash_sample, made_bytes(1000, 1))
        cls._put(cls.fake_card, cls.clash_sample, made_bytes(999, 2))
        cls._put(cls.card, cls.clash_other, made_bytes(700, 3))
        cls.clash_path = "SYNTHS/E55/CLASH.XML"
        cls._put(cls.card, cls.clash_path, preset_naming(cls.clash_other, cls.clash_sample))

        # 3. A sample big enough that a cancel lands mid-sample (2048 blocks).
        cls.big_sample = "SAMPLES/E55/BIG.wav"
        cls._put(cls.card, cls.big_sample, made_bytes(1024 * 1024, 7))
        cls.big_path = "SYNTHS/E55/BIG.XML"
        cls._put(cls.card, cls.big_path, preset_naming(cls.big_sample))

        cls.listen_port = free_udp_port()
        cls.send_port = free_udp_port()
        while cls.send_port == cls.listen_port:
            cls.send_port = free_udp_port()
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

    def client(self):
        return engine_client.EngineClient(self.engine, audio="null", card=self.card,
                                          extra_args=["--no-midi", "--deluge-udp", self.udp])

    def read_from_fake(self, path):
        reader = SmSysexUdpReader(self.listen_port, self.send_port)
        try:
            return reader.read_file(path)
        finally:
            reader.close()

    def until_done(self, client, send_id):
        """The send's SendProgress messages and its SendDone or SendClash."""
        progress = []
        deadline = time.monotonic() + REPLY_TIMEOUT_S
        while True:
            msg = client.recv(timeout=max(0.1, deadline - time.monotonic()))
            kind = msg.WhichOneof("kind")
            if kind == "send_progress" and msg.send_progress.id == send_id:
                progress.append(msg.send_progress)
            elif kind in ("send_done", "send_clash") and getattr(msg, kind).id == send_id:
                return progress, msg
            elif kind == "error":
                self.fail(f"ErrorReply: {msg.error}")

    def test_only_the_missing_sample_is_sent_then_the_preset(self):
        with self.client() as c:
            c.send_to_deluge("two", self.two_path, pb.SendToDeluge.ASK)
            progress, done = self.until_done(c, "two")
        self.assertEqual(done.WhichOneof("kind"), "send_done", done)
        d = done.send_done
        self.assertTrue(d.ok, d.error)
        self.assertEqual(d.deluge_path, self.two_path)
        self.assertEqual(list(d.sent), [RIDE, self.two_path])
        self.assertEqual(list(d.present), [CLAP])
        self.assertEqual(d.bytes_sent, len(self.ride) + len(self.two))

        # The first SendProgress comes while the Deluge is checked, with no files yet.
        self.assertTrue(progress)
        self.assertEqual((progress[0].done_bytes, progress[0].total_bytes, len(progress[0].files)), (0, 0, 0))
        progress = progress[1:]
        # Then SendProgress counts every byte sent, over both files, with the plan in each.
        total = len(self.ride) + len(self.two)
        self.assertTrue(progress)
        for p in progress:
            self.assertEqual(p.total_bytes, total)
            self.assertEqual([(f.path, f.size) for f in p.files],
                             [(RIDE, len(self.ride)), (self.two_path, len(self.two))])
            self.assertEqual(list(p.present), [CLAP])
        done_bytes = [p.done_bytes for p in progress]
        self.assertEqual(done_bytes, sorted(done_bytes))
        self.assertEqual(progress[0].done_bytes, 0)
        self.assertEqual((progress[-1].done_bytes, progress[-1].current, progress[-1].file_done_bytes),
                         (total, 1, len(self.two)))
        preset_start = [p for p in progress if p.current == 1 and p.file_done_bytes == 0]
        self.assertEqual([p.done_bytes for p in preset_start], [len(self.ride)])

        self.assertEqual(self.read_from_fake(RIDE), self.ride)
        self.assertEqual(self.read_from_fake(self.two_path), self.two)
        self.assertEqual(self.read_from_fake(CLAP), self.fake_clap)  # not sent again

    def test_a_sample_of_another_size_stops_before_anything_is_written(self):
        with self.client() as c:
            for send_id, on_clash in (("clash-ask", pb.SendToDeluge.ASK), ("clash-replace", pb.SendToDeluge.REPLACE)):
                c.send_to_deluge(send_id, self.clash_path, on_clash)
                progress, done = self.until_done(c, send_id)
                self.assertEqual(done.WhichOneof("kind"), "send_done", done)
                d = done.send_done
                self.assertFalse(d.ok)
                self.assertIn("nothing was sent", d.error)
                self.assertIn(f"{self.clash_sample} (1000 bytes here, 999 on the Deluge)", d.error)
                self.assertEqual([(s.path, s.size, s.deluge_size) for s in d.size_clashes],
                                 [(self.clash_sample, 1000, 999)])
                self.assertEqual(list(d.sent), [])
                self.assertEqual(d.bytes_sent, 0)
                # Only the one while the Deluge was checked: no file was planned.
                self.assertEqual([(p.total_bytes, len(p.files)) for p in progress], [(0, 0)])
        self.assertEqual(self.read_from_fake(self.clash_sample), made_bytes(999, 2))
        for path in (self.clash_other, self.clash_path):
            with self.assertRaises(FileNotFoundError, msg=path):
                self.read_from_fake(path)

    def test_cancel_during_a_sample_leaves_no_partial_file_and_no_preset(self):
        with self.client() as c:
            c.send_to_deluge("big", self.big_path, pb.SendToDeluge.ASK)
            first, _ = c.recv_until(lambda m: m.WhichOneof("kind") == "send_progress"
                                    and m.send_progress.file_done_bytes > 0, timeout=REPLY_TIMEOUT_S)
            self.assertEqual(first.send_progress.files[first.send_progress.current].path, self.big_sample)
            c.cancel_send("big")
            progress, done = self.until_done(c, "big")
        self.assertEqual(done.WhichOneof("kind"), "send_done")
        d = done.send_done
        self.assertFalse(d.ok)
        self.assertTrue(d.error.startswith("cancelled; partial file removed"), d.error)
        self.assertIn("the preset wasn't sent", d.error)
        self.assertEqual(list(d.sent), [])
        self.assertTrue(all(p.current == 0 for p in progress))
        self.assertLess(max([p.done_bytes for p in progress] or [0]), 1024 * 1024)
        for path in (self.big_sample, self.big_path):
            with self.assertRaises(FileNotFoundError, msg=path):
                self.read_from_fake(path)


if __name__ == "__main__":
    unittest.main()
