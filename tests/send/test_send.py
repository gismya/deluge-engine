"""Send to a Deluge tests (E48, spec-v2 §7.1-§7.4): C++ unit tests plus integration tests of `deluge-engine send`
against the fake Deluge (`deluge-engine probe --din-udp ... --pace 0 --audio null`).

    DELUGE_ENGINE_BUILD=build/release python3 -m unittest discover -v -s tests/send -t .

Every test that sends uses `--deluge-udp` (never CoreMIDI, never a real Deluge), runs the fake with `--audio null` and
a timeout, and uses the CC0 card built by `tools/cc0_card.py` (never raw `firmware/pack/`). The guard probes in test_06
run `send` without `--deluge-udp`, under DELUGE_ENGINE_NO_DELUGE_MIDI and with a card folder that doesn't exist, so even
an Engine without the guard reads no file and sends nothing.
"""

import json
import re
import os
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import threading
import time
import unittest
import uuid
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))  # run as a script too: `tests` and `tools` import from the repo root
sys.path.insert(0, str(ROOT / "tools"))
import cc0_card  # noqa: E402
from tests.helpers import build_dir  # noqa: E402

FIRMWARE = Path(os.environ.get("DELUGE_FIRMWARE_DIR", ROOT / "firmware"))
UNIT_TIMEOUT_S = 60
SEND_TIMEOUT_S = 30
BOOT_TIMEOUT_S = 90
STOP_GRACE_S = 10

SYSEX_HEADER = bytes([0xF0, 0x00, 0x21, 0x7B, 0x01])

# The fake's --seconds is virtual time, and at --pace 0 virtual time runs free: about 36 times real time on an M-series
# Mac. 1200 s lasted ~33 s of wall time, and a loaded run (30-80 s) outlived it: test_10 then asked an exited fake for
# a session. tearDownClass stops the fake, so this only has to outlast the class: ~28 min at 36 times, ~10 min on a
# Mac three times faster. Bounded, so a fake orphaned by a killed run (a check.py timeout kills only Python) stops.
FAKE_VIRTUAL_S = 60_000


def free_udp_port():
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def unpack_7to8(data):
    """Independent Python 7-in-8 unpacker matching firmware/src/deluge/util/pack.c."""
    out = bytearray()
    i = 0
    n = len(data)
    while i + 1 < n:
        hi = data[i]
        chunk = min(7, n - i - 1)
        for j in range(chunk):
            b = data[i + 1 + j] & 0x7F
            if hi & (1 << j):
                b |= 0x80
            out.append(b)
        i += 8
    return bytes(out)


class SmSysexUdpReader:
    """Minimal independent Python smSysex client used to read files back from the fake Deluge."""

    def __init__(self, listen_port, send_port):
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.sock.bind(("127.0.0.1", listen_port))
        self.peer = ("127.0.0.1", send_port)
        self.buf = bytearray()
        self.mid_min = 1
        self.mid_max = 7
        self.next_mid = 1

    def close(self):
        self.sock.close()

    def _send(self, msg_id, payload_obj):
        body = json.dumps(payload_obj, separators=(",", ":")).encode("ascii")
        frame = SYSEX_HEADER + bytes([0x04, msg_id & 0x7F]) + body + bytes([0xF7])
        self.sock.sendto(frame, self.peer)

    def _recv_sysex(self, timeout_s=2.0):
        deadline = time.monotonic() + timeout_s
        while True:
            start = self.buf.find(0xF0)
            stop = self.buf.find(0xF7, start) if start >= 0 else -1
            if stop >= 0:
                msg = bytes(self.buf[start : stop + 1])
                del self.buf[: stop + 1]
                return msg
            if start < 0:
                self.buf.clear()
            left = deadline - time.monotonic()
            if left <= 0:
                raise TimeoutError("timed out waiting for smSysex reply")
            self.sock.settimeout(left)
            try:
                data, _ = self.sock.recvfrom(65536)
            except TimeoutError as exc:
                raise TimeoutError("timed out waiting for smSysex reply") from exc
            self.buf += bytes(b for b in data if b < 0xF8)

    def _next_mid(self):
        mid = self.next_mid
        self.next_mid = self.mid_min if mid >= self.mid_max else mid + 1
        return mid

    def _parse(self, msg):
        if len(msg) < 9 or not msg.startswith(SYSEX_HEADER) or msg[-1] != 0xF7:
            return None
        cmd, mid = msg[5], msg[6]
        body = msg[7:-1]
        sep = body.find(0x00)
        if sep >= 0:
            js = json.loads(body[:sep].decode("ascii"))
            raw = unpack_7to8(body[sep + 1 :])
        else:
            js = json.loads(body.decode("ascii"))
            raw = b""
        return cmd, mid, js, raw

    def open_session(self, tag="deluge-test-reader", timeout_s=2.0):
        self._send(0, {"session": {"tag": tag}})
        deadline = time.monotonic() + timeout_s
        while True:
            msg = self._recv_sysex(max(0.05, deadline - time.monotonic()))
            parsed = self._parse(msg)
            if parsed is None:
                continue
            cmd, _mid, js, _raw = parsed
            if cmd in (0x04, 0x05) and "^session" in js and js["^session"].get("tag") == tag:
                sess = js["^session"]
                self.mid_min = int(sess["midMin"])
                self.mid_max = int(sess["midMax"])
                self.next_mid = self.mid_min
                return sess

    def _request(self, payload_obj, expected_key, timeout_s=2.0):
        mid = self._next_mid()
        self._send(mid, payload_obj)
        deadline = time.monotonic() + timeout_s
        while True:
            msg = self._recv_sysex(max(0.05, deadline - time.monotonic()))
            parsed = self._parse(msg)
            if parsed is None:
                continue
            cmd, rmid, js, raw = parsed
            if cmd == 0x05 and rmid == mid:
                if expected_key not in js:
                    raise AssertionError(f"expected {expected_key} in {js}")
                return js[expected_key], raw

    def open_without_close(self, deluge_path):
        """Opens a file for reading and leaves it open (to make the fake recycle its 4 smSysex file slots)."""
        rep, _ = self._request({"open": {"path": deluge_path}}, "^open")
        return rep

    def read_file(self, deluge_path):
        self.open_session()
        if not deluge_path.startswith("/"):
            deluge_path = "/" + deluge_path
        rep, _ = self._request({"open": {"path": deluge_path}}, "^open")
        if rep.get("err", -1) != 0:
            raise FileNotFoundError(f"smSysex open {deluge_path} failed: err={rep.get('err')}")
        fid = int(rep["fid"])
        total = int(rep["size"])
        out = bytearray()
        try:
            addr = 0
            while addr < total:
                want = min(512, total - addr)
                rrep, chunk = self._request({"read": {"fid": fid, "addr": addr, "size": want}}, "^read")
                if rrep.get("err", -1) != 0:
                    raise RuntimeError(f"smSysex read failed: {rrep}")
                got = int(rrep["size"])
                if got == 0:
                    break
                out.extend(chunk[:got])
                addr += got
        finally:
            self._request({"close": {"fid": fid}}, "^close")
        return bytes(out)


class InOrderDelayProxy:
    """Sits between the sender and the fake Deluge: sender -> `from_sender` -> fake's SEND port, and fake ->
    `from_fake` -> sender. The k-th reply that `hold(msg)` picks is held for `delays_s[k]`, and every later reply
    waits behind it: replies leave in the order the fake sent them. That is a late reply as a busy Deluge gives one
    (the firmware answers in order)."""

    def __init__(self, from_sender_port, to_fake_port, from_fake_port, to_sender_port, hold, delays_s):
        self.up_sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.up_sock.bind(("127.0.0.1", from_sender_port))
        self.down_sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.down_sock.bind(("127.0.0.1", from_fake_port))
        self.to_fake = ("127.0.0.1", to_fake_port)
        self.to_sender = ("127.0.0.1", to_sender_port)
        self.hold = hold
        self.delays_s = list(delays_s)
        self.held = 0
        self.queue = []  # (release time, message), in the fake's order
        self.buf = bytearray()
        self.stopping = threading.Event()
        self.threads = [threading.Thread(target=self._up, daemon=True), threading.Thread(target=self._down, daemon=True)]
        for t in self.threads:
            t.start()

    def _up(self):
        self.up_sock.settimeout(0.05)
        while not self.stopping.is_set():
            try:
                data, _ = self.up_sock.recvfrom(65536)
            except (TimeoutError, OSError):
                continue
            self.down_sock.sendto(data, self.to_fake)

    def _flush_due(self):
        now = time.monotonic()
        while self.queue and self.queue[0][0] <= now:
            self.up_sock.sendto(self.queue.pop(0)[1], self.to_sender)

    def _down(self):
        self.down_sock.settimeout(0.02)
        while not self.stopping.is_set():
            self._flush_due()
            try:
                data, _ = self.down_sock.recvfrom(65536)
            except (TimeoutError, OSError):
                continue
            self.buf += bytes(b for b in data if b < 0xF8)
            while True:
                start = self.buf.find(0xF0)
                stop = self.buf.find(0xF7, start) if start >= 0 else -1
                if stop < 0:
                    break
                msg = bytes(self.buf[start : stop + 1])
                del self.buf[: stop + 1]
                release = time.monotonic()
                if self.held < len(self.delays_s) and self.hold(msg):
                    release += self.delays_s[self.held]
                    self.held += 1
                if self.queue:
                    release = max(release, self.queue[-1][0])
                self.queue.append((release, msg))
            self._flush_due()

    def close(self):
        self.stopping.set()
        for t in self.threads:
            t.join(timeout=2)
        self.up_sock.close()
        self.down_sock.close()


class FakeDeluge:
    """Runs `deluge-engine probe --card FOLDER --din-udp LISTEN:SEND --pace 0 --audio null` as the fake Deluge."""

    def __init__(self, engine_bin, card_dir, cache_dir, listen_port, send_port, pace=0):
        self.listen_port = listen_port
        self.send_port = send_port
        self.cmd = [
            str(engine_bin), "probe",
            "--card", str(card_dir),
            "--card-cache", str(cache_dir),
            "--din-udp", f"{listen_port}:{send_port}",
            "--pace", str(pace),
            "--audio", "null",
            "--seconds", str(FAKE_VIRTUAL_S),
        ]
        self.proc = None
        self.stderr_lines = []
        self._ready = threading.Event()
        self._reader = None

    def start(self):
        self.proc = subprocess.Popen(
            self.cmd, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
            stderr=subprocess.PIPE, text=True, bufsize=1,
        )

        def pump():
            assert self.proc.stderr is not None
            for line in self.proc.stderr:
                self.stderr_lines.append(line)
                if "probe: booted" in line:
                    self._ready.set()

        self._reader = threading.Thread(target=pump, daemon=True)
        self._reader.start()

        deadline = time.monotonic() + BOOT_TIMEOUT_S
        while not self._ready.is_set():
            if self.proc.poll() is not None:
                raise RuntimeError(f"fake Deluge exited early ({self.proc.returncode}): {''.join(self.stderr_lines)}")
            if time.monotonic() > deadline:
                self.stop()
                raise TimeoutError(f"fake Deluge did not boot in {BOOT_TIMEOUT_S} s: {''.join(self.stderr_lines)}")
            self._ready.wait(0.05)

    def stop(self):
        if self.proc is None:
            return
        if self.proc.poll() is None:
            self.proc.send_signal(signal.SIGTERM)
            try:
                self.proc.wait(timeout=STOP_GRACE_S)
            except subprocess.TimeoutExpired:
                self.proc.kill()
                self.proc.wait()
        if self._reader is not None:
            self._reader.join(timeout=2)


class SendUnitTests(unittest.TestCase):
    def test_cpp_unit_suite(self):
        binary = build_dir() / "test_send_unit"
        if not binary.exists():
            self.skipTest(f"no {binary}")
        r = subprocess.run([str(binary)], capture_output=True, text=True, timeout=UNIT_TIMEOUT_S)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)


class SendIntegrationTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.engine = build_dir() / "deluge-engine"
        if not cls.engine.exists():
            raise unittest.SkipTest(f"no {cls.engine}")
        cls.tmp = tempfile.TemporaryDirectory(prefix="e48-send-")
        cls.dir = Path(cls.tmp.name)
        cls.fake_card = cls.dir / "fake-card"
        cls.sender_card = cls.dir / "sender-card"
        cls.cache = cls.dir / "cache"

        # Build the CC0 card from firmware/pack via tools/cc0_card.py (never raw firmware/pack/).
        cc0_files = cc0_card.make_card(FIRMWARE / "pack", cls.fake_card)
        synths = [p for p in cc0_files if p.startswith("SYNTHS/") and p.upper().endswith(".XML")]
        assert len(synths) >= 2, f"expected at least 2 CC0 synths, got {synths}"
        cls.existing_preset = synths[0]
        cls.other_preset = synths[1]

        # Prepare sender's card folder with:
        # 1. A brand-new subfolder path holding a CC0 preset (no clash on fake Deluge).
        # 2. The existing preset path holding a DIFFERENT CC0 preset's bytes (to test fail/keep-both/replace).
        cls.new_path = "SYNTHS/SENT/GEN Upload Test.XML"
        cls.new_bytes = (cls.fake_card / cls.other_preset).read_bytes()
        cls._put(cls.sender_card, cls.new_path, cls.new_bytes)

        # Each clash test has its own path, present on both cards with different bytes, so no test depends on another.
        cls.orig_existing_bytes = (cls.fake_card / cls.existing_preset).read_bytes()
        cls.alt_bytes = (cls.fake_card / cls.other_preset).read_bytes()
        assert cls.orig_existing_bytes != cls.alt_bytes
        cls.clash_paths = {name: f"SYNTHS/E48/CLASH {name}.XML" for name in ("FAIL", "KEEP", "REPLACE")}
        for path in cls.clash_paths.values():
            cls._put(cls.fake_card, path, cls.orig_existing_bytes)
            cls._put(cls.sender_card, path, cls.alt_bytes)

        # A binary payload: every byte value, odd length (SysEx 7-in-8 packing ends in a partial group).
        cls.binary_path = "SAMPLES/E48/ALL BYTES.WAV"
        cls.binary_bytes = bytes(range(256)) * 9 + bytes((i * 151 + 7) & 0xFF for i in range(1001))
        assert len(cls.binary_bytes) % 2 == 1 and set(cls.binary_bytes) == set(range(256))
        cls._put(cls.sender_card, cls.binary_path, cls.binary_bytes)

        # Files for the late-reply tests, sent through InOrderDelayProxy (a few blocks each).
        cls.late_close_path = "SYNTHS/E48/LATE CLOSE.XML"
        cls.late_open_path = "SYNTHS/E48/LATE OPEN.XML"
        cls.late_open2_path = "SYNTHS/E48/LATE OPEN TWICE.XML"
        cls._put(cls.sender_card, cls.late_open2_path, cls.new_bytes)
        cls._put(cls.sender_card, cls.late_close_path, cls.new_bytes)
        cls._put(cls.sender_card, cls.late_open_path, cls.new_bytes)
        cls.filler_paths = ["/" + p for p in synths[:4]]

        cls.listen_port = free_udp_port()
        cls.send_port = free_udp_port()
        while cls.send_port == cls.listen_port:
            cls.send_port = free_udp_port()

        cls.fake = FakeDeluge(cls.engine, cls.fake_card, cls.cache, cls.listen_port, cls.send_port, pace=0)
        cls.fake.start()

    def setUp(self):
        # The fake serves the whole class: a test must not start against one that has exited.
        if self.fake.proc.poll() is not None:
            self.fail(f"the fake Deluge exited ({self.fake.proc.returncode}) before this test: "
                      f"{''.join(self.fake.stderr_lines)[-2000:]}")

    @staticmethod
    def _put(card, path, data):
        (card / path).parent.mkdir(parents=True, exist_ok=True)
        (card / path).write_bytes(data)

    @classmethod
    def tearDownClass(cls):
        if hasattr(cls, "fake"):
            cls.fake.stop()
        if hasattr(cls, "tmp"):
            cls.tmp.cleanup()

    def _run_send(self, card, path, *extra, udp=None, timeout=SEND_TIMEOUT_S):
        udp_spec = udp or f"{self.listen_port}:{self.send_port}"
        cmd = [str(self.engine), "send", "--card", str(card), "--path", path, "--deluge-udp", udp_spec, *extra]
        return subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)

    def _read_from_fake(self, path):
        reader = SmSysexUdpReader(self.listen_port, self.send_port)
        try:
            return reader.read_file(path)
        finally:
            reader.close()

    def _send_through_late_proxy(self, path, hold, delays_s=(2.5,)):
        """Sends `path` with the fake's replies that `hold` picks held for `delays_s` (the sender waits 2 s)."""
        sender_listen = free_udp_port()
        proxy_port = free_udp_port()
        while proxy_port == sender_listen:
            proxy_port = free_udp_port()
        proxy = InOrderDelayProxy(from_sender_port=proxy_port, to_fake_port=self.send_port,
                                  from_fake_port=self.listen_port, to_sender_port=sender_listen,
                                  hold=hold, delays_s=delays_s)
        try:
            r = self._run_send(self.sender_card, path, udp=f"{sender_listen}:{proxy_port}")
            held = proxy.held
            time.sleep(max(delays_s) + 0.3)  # let the held replies drain before the proxy goes
        finally:
            proxy.close()
        self.assertEqual(held, len(delays_s), "the proxy held fewer replies than asked")
        return r

    def test_01_send_new_preset_and_read_back_identical_bytes(self):
        r = self._run_send(self.sender_card, self.new_path)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn(self.new_path, r.stdout)
        got = self._read_from_fake(self.new_path)
        self.assertEqual(got, self.new_bytes)

    def test_02_clash_fail_default_refuses_and_preserves_original(self):
        path = self.clash_paths["FAIL"]
        r = self._run_send(self.sender_card, path)
        self.assertNotEqual(r.returncode, 0, "default --on-clash fail must refuse an existing file")
        self.assertIn("exists", r.stderr.lower())
        self.assertEqual(self._read_from_fake(path), self.orig_existing_bytes)

    def test_03_clash_keep_both_writes_numbered_copies(self):
        path = self.clash_paths["KEEP"]
        stem, ext = os.path.splitext(path)
        expected_2 = f"{stem} 2{ext}"
        expected_3 = f"{stem} 3{ext}"

        r2 = self._run_send(self.sender_card, path, "--on-clash", "keep-both")
        self.assertEqual(r2.returncode, 0, r2.stdout + r2.stderr)
        self.assertIn(expected_2, r2.stdout)
        self.assertEqual(self._read_from_fake(expected_2), self.alt_bytes)
        self.assertEqual(self._read_from_fake(path), self.orig_existing_bytes)

        r3 = self._run_send(self.sender_card, path, "--on-clash", "keep-both")
        self.assertEqual(r3.returncode, 0, r3.stdout + r3.stderr)
        self.assertIn(expected_3, r3.stdout)
        self.assertEqual(self._read_from_fake(expected_3), self.alt_bytes)

    def test_04_clash_replace_overwrites_existing_file(self):
        path = self.clash_paths["REPLACE"]
        r = self._run_send(self.sender_card, path, "--on-clash", "replace")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn(path, r.stdout)
        self.assertEqual(self._read_from_fake(path), self.alt_bytes)

    def test_05_no_reply_fails_with_no_file_api_within_timeout(self):
        dead_listen = free_udp_port()
        dead_send = free_udp_port()
        while dead_send == dead_listen:
            dead_send = free_udp_port()
        t0 = time.monotonic()
        r = self._run_send(self.sender_card, self.new_path, udp=f"{dead_listen}:{dead_send}", timeout=15)
        elapsed = time.monotonic() - t0
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("no file API: the Deluge needs community firmware 1.3.0 or later", r.stderr)
        self.assertGreaterEqual(elapsed, 1.5)
        self.assertLess(elapsed, 10.0)

    def test_07_binary_payload_with_every_byte_value_reads_back_identical(self):
        r = self._run_send(self.sender_card, self.binary_path)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertEqual(self._read_from_fake(self.binary_path), self.binary_bytes)

    def test_08_late_close_reply_keeps_the_sent_file(self):
        # The firmware closes the file, but its ^close reply comes after the sender's 2 s timeout.
        r = self._send_through_late_proxy(self.late_close_path, hold=lambda msg: b"^close" in msg)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertEqual(self._read_from_fake(self.late_close_path), self.new_bytes)

    @staticmethod
    def _is_write_open_reply(msg):
        return b"^open" in msg and re.search(rb'"err":\s*0\b', msg) is not None and b'"size": 0' in msg

    def _assert_survives_slot_recycling(self, path):
        # Filling the fake's 4 file slots recycles any handle left open: a leaked write handle would then write its
        # stale directory entry (an empty file) over the sent one.
        reader = SmSysexUdpReader(self.listen_port, self.send_port)
        try:
            reader.open_session()
            for filler in self.filler_paths:
                self.assertEqual(reader.open_without_close(filler).get("err"), 0, filler)
        finally:
            reader.close()
        self.assertEqual(self._read_from_fake(path), self.new_bytes)

    def test_09_late_write_open_reply_leaves_no_handle_to_empty_the_file(self):
        # The firmware opens the file for writing, but its ^open reply comes late (during the retry's wait), so the
        # sender retries and the retry opens a second handle.
        r = self._send_through_late_proxy(self.late_open_path, hold=self._is_write_open_reply)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self._assert_survives_slot_recycling(self.late_open_path)

    def test_10_both_write_open_replies_late_leave_no_handle(self):
        # Both ^open replies come late: the first during the retry's wait, the retry's own after it (the sender's
        # ping then collects it).
        r = self._send_through_late_proxy(self.late_open2_path, hold=self._is_write_open_reply, delays_s=(2.5, 2.5))
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self._assert_survives_slot_recycling(self.late_open2_path)

    def test_06_cli_refuses_coremidi_under_the_guard_and_conflicting_flags(self):
        # E61: DELUGE_ENGINE_NO_DELUGE_MIDI (tools/check.py sets it; set here too, for a run by hand) leaves `send` no
        # CoreMIDI route: with --port (a name no port has) or without, it exits 2 naming the variable before CoreMIDI
        # is touched. The --port probe runs first and gates the no---port one: if the guard is missing it fails the
        # test (exit 1, not 2) before the probe that could auto-pick a port runs. And the card folder doesn't exist:
        # `send` loads the file before it opens any port (sendCardFileVia), so even an Engine without the guard fails
        # on the folder without touching CoreMIDI. A wrong port name is tested through the link itself
        # (tests/pump/test_deluge_midi.cpp's loopback).
        guarded = dict(os.environ, DELUGE_ENGINE_NO_DELUGE_MIDI="1")
        no_card = self.dir / f"no-such-card-{uuid.uuid4().hex}"
        self.assertFalse(no_card.exists())
        for port in (["--port", f"E61 no such port {uuid.uuid4().hex}"], []):
            r = subprocess.run(
                [str(self.engine), "send", "--card", str(no_card), "--path", self.new_path, *port],
                capture_output=True, text=True, timeout=30, env=guarded,
            )
            self.assertEqual(r.returncode, 2, r.stderr)
            self.assertIn("DELUGE_ENGINE_NO_DELUGE_MIDI", r.stderr)

        r_both = subprocess.run(
            [str(self.engine), "send", "--card", str(self.sender_card), "--path", self.new_path,
             "--port", "Deluge Port 1", "--deluge-udp", f"{self.listen_port}:{self.send_port}"],
            capture_output=True, text=True, timeout=10,
        )
        self.assertEqual(r_both.returncode, 2)

        r_unknown = subprocess.run(
            [str(self.engine), "send", "--bogus"], capture_output=True, text=True, timeout=10,
        )
        self.assertEqual(r_unknown.returncode, 2)
        self.assertIn("unknown option", r_unknown.stderr)


if __name__ == "__main__":
    unittest.main()
