#!/usr/bin/env python3
"""Python client for the deluge-engine Unix domain socket protocol (spec §7.1, §7.2).

Starts `deluge-engine serve`, connects with retries, reads Hello, sends ToEngine frames,
receives FromEngine frames, and shuts the Engine down cleanly.
"""

import argparse
import os
import socket
import struct
import subprocess
import sys
import tempfile
import time
from pathlib import Path

_TOOLS_DIR = Path(__file__).resolve().parent
if str(_TOOLS_DIR) not in sys.path:
    sys.path.insert(0, str(_TOOLS_DIR))

if __name__ == "__main__":
    # Run under the pinned protobuf (proto/versions.json): an old google.protobuf may fail to load the generated code.
    import proto_env
    try:
        import google.protobuf
        _have = google.protobuf.__version__
    except ModuleNotFoundError:
        _have = None
    if _have != proto_env.load_versions()["python_protobuf_version"]:
        py = proto_env.ensure_python_protobuf()
        if os.path.abspath(py) != os.path.abspath(sys.executable):  # not resolved: a venv's python is a symlink
            os.execv(py, [py, *sys.argv])

try:
    from proto_gen import engine_pb2 as pb  # noqa: E402
except ModuleNotFoundError as exc:
    raise ModuleNotFoundError(
        "google.protobuf is required for tools/engine_client.py; "
        "install tools/requirements.txt or run with proto_env.ensure_python_protobuf()"
    ) from exc

MAX_FRAME_BYTES = 16 * 1024 * 1024  # spec §7.1
MAX_UNIX_SOCKET_PATH_BYTES = 100    # spec §7.1: pick under $TMPDIR if < 100 bytes, else /tmp

# Capability strings advertised in Hello.capabilities (v1 spec §7.2, v2 spec-v2 §10.1).
CAPABILITY_SETUPS = "setups"
CAPABILITY_AUDITION = "audition"
CAPABILITY_PIECES = "pieces"
CAPABILITY_RENDER = "render"
CAPABILITY_PLAY_LIVE = "play_live"
CAPABILITY_EDITOR = "editor"
CAPABILITY_SAVE = "save"
CAPABILITY_SEND_TO_DELUGE = "send_to_deluge"
CAPABILITY_ROLL = "roll"
CAPABILITY_TRY_IN_PIECE = "try_in_piece"
CAPABILITY_TRY_UNSAVED = "try_unsaved"
CAPABILITY_KITS = "kits"
CAPABILITY_SAMPLES = "samples"  # E53: ListFolder, GetWaveform, ImportSample, OpenSound.kit_from_sample
CAPABILITY_DX7_BANKS = "dx7_banks"  # E54: ListDx7Bank, LoadDx7Patch

V1_CAPABILITIES = (
    CAPABILITY_SETUPS,
    CAPABILITY_AUDITION,
    CAPABILITY_PIECES,
    CAPABILITY_RENDER,
    CAPABILITY_PLAY_LIVE,
)
V2_CAPABILITIES = (
    CAPABILITY_EDITOR,
    CAPABILITY_SAVE,
    CAPABILITY_SEND_TO_DELUGE,
    CAPABILITY_ROLL,
    CAPABILITY_TRY_IN_PIECE,
    CAPABILITY_TRY_UNSAVED,
    CAPABILITY_KITS,
    CAPABILITY_SAMPLES,
    CAPABILITY_DX7_BANKS,
)


class ProtocolError(RuntimeError):
    pass


def setup_message(bindings, fx_song="", editor_channel=0):
    """A SetSetup (spec §7.4, spec-v2 §10.3): `bindings` as (channel, card path) pairs, `fx_song` the Setup's FX
    song (empty for None), `editor_channel` 0 for Auto or 1..16."""
    return pb.ToEngine(set_setup=pb.SetSetup(
        bindings=[pb.SetupBinding(channel=channel, path=path) for channel, path in bindings],
        fx_song=fx_song,
        editor_channel=editor_channel,
    ))


def set_devices_message(audio_output="", midi_inputs=(), deluge_port=""):
    """A SetDevices (spec §7.4, spec-v2 §10.4)."""
    return pb.ToEngine(set_devices=pb.SetDevices(
        audio_output=audio_output,
        midi_inputs=list(midi_inputs),
        deluge_port=deluge_port,
    ))


def value_message(value):
    """Convert an int, str, or pb.Value to pb.Value (spec-v2 §10.3)."""
    if isinstance(value, pb.Value):
        return value
    if isinstance(value, bool):
        raise ValueError("Value must be an int or str, not bool")
    if isinstance(value, int):
        return pb.Value(number=value)
    if isinstance(value, str):
        return pb.Value(text=value)
    raise ValueError(f"unsupported Value type: {type(value).__name__}")


def patch_cable_message(source, destination, amount=0, polarity="", depth_of=None):
    """Build a PatchCable (spec-v2 §10.3)."""
    kwargs = {
        "cable": pb.Cable(source=source, destination=destination),
        "amount": amount,
        "polarity": polarity,
    }
    if depth_of is not None:
        kwargs["depth_of"] = depth_of
    return pb.PatchCable(**kwargs)


def open_sound_message(*, path=None, xml=None, kit_from_sample=None, name="", source_path=""):
    """Build an OpenSound command (spec-v2 §10.3); `kit_from_sample`: a new Kit playing that card sample (§13.3)."""
    if sum(x is not None for x in (path, xml, kit_from_sample)) > 1:
        raise ValueError("OpenSound takes at most one of path, xml or kit_from_sample")
    kwargs = {"name": name, "source_path": source_path}
    if path is not None:
        kwargs["path"] = path
    elif xml is not None:
        kwargs["xml"] = xml
    elif kit_from_sample is not None:
        kwargs["kit_from_sample"] = kit_from_sample
    return pb.ToEngine(open_sound=pb.OpenSound(**kwargs))


def list_folder_message(path):
    """Build a ListFolder command (spec-v2 §13.2): a card folder under SAMPLES or DX7."""
    return pb.ToEngine(list_folder=pb.ListFolder(path=path))


def get_waveform_message(path, start_frame=None, end_frame=None):
    """Build a GetWaveform command (spec-v2 §13.2): the whole file, or the frames [start_frame, end_frame)."""
    msg = pb.GetWaveform(path=path)
    if start_frame is not None:
        msg.start_frame = start_frame
    if end_frame is not None:
        msg.end_frame = end_frame
    return pb.ToEngine(get_waveform=msg)


def import_sample_message(host_path):
    """Build an ImportSample command (spec-v2 §13.3): a file on the computer into SAMPLES/IMPORTED/."""
    return pb.ToEngine(import_sample=pb.ImportSample(host_path=str(host_path)))


def list_dx7_bank_message(path):
    """Build a ListDx7Bank command (spec-v2 §13.4): a .syx file's voice names."""
    return pb.ToEngine(list_dx7_bank=pb.ListDx7Bank(path=path))


def load_dx7_patch_message(path, index, seq=0, drum=None):
    """Build a LoadDx7Patch command (spec-v2 §13.4): voice `index` of a .syx bank into oscillator 1 (a Kit's `drum`)."""
    msg = pb.LoadDx7Patch(seq=seq, osc=1, path=path, index=index)
    if drum is not None:
        msg.drum = drum
    return pb.ToEngine(load_dx7_patch=msg)


def close_sound_message():
    """Build a CloseSound command (spec-v2 §10.3)."""
    return pb.ToEngine(close_sound=pb.CloseSound())


def edit_message(seq=0, settings=(), cables=(), drag=False):
    """Build an Edit command (spec-v2 §10.3). `settings` items may be (name, value) pairs or pb.SettingValue."""
    setting_msgs = []
    for item in settings:
        if isinstance(item, pb.SettingValue):
            setting_msgs.append(item)
        else:
            name, val = item
            setting_msgs.append(pb.SettingValue(name=name, value=value_message(val)))
    return pb.ToEngine(edit=pb.Edit(seq=seq, settings=setting_msgs, cables=list(cables), drag=drag))


def get_sound_xml_message():
    """Build a GetSoundXml command (spec-v2 §10.3)."""
    return pb.ToEngine(get_sound_xml=pb.GetSoundXml())


def add_drum_message(after=-1, xml=None, selected=False):
    """Build an EditKit that adds a drum after drum `after` (-1: first), from `xml` (one drum element) or, without,
    the firmware's new drum (spec-v2 §13.1, E52); `selected` makes it the Kit's selected drum (the undo of removing
    the selected one passes back KitChanged.removed_selected)."""
    add = pb.AddDrum(after=after, selected=selected)
    if xml is not None:
        add.xml = xml
    return pb.ToEngine(edit_kit=pb.EditKit(add_drum=add))


def remove_drum_message(index):
    """Build an EditKit that removes drum `index` (spec-v2 §13.1)."""
    return pb.ToEngine(edit_kit=pb.EditKit(remove_drum=pb.RemoveDrum(index=index)))


def move_drum_message(from_index, to_index):
    """Build an EditKit that moves drum `from_index` to `to_index` (spec-v2 §13.1)."""
    return pb.ToEngine(edit_kit=pb.EditKit(move_drum=pb.MoveDrum(from_index=from_index, to_index=to_index)))


def set_drums_message(xml, selected=None):
    """Build an EditKit that replaces every drum with `xml` (drum elements, in order), the drum at index `selected`
    selected, or none for None (spec-v2 §13.1, E58): the undo of a SliceSample, passing back its removed_xml and the
    index its removed_selected marks."""
    drums = pb.SetDrums(xml=list(xml))
    if selected is not None:
        drums.selected = selected
    return pb.ToEngine(edit_kit=pb.EditKit(set_drums=drums))


def slice_sample_message(path, count=0, points=()):
    """Build a SliceSample (spec-v2 §13.6, E58): `count` equal slices, or `points` as (start, transpose) pairs."""
    return pb.ToEngine(slice_sample=pb.SliceSample(
        path=path, count=count, points=[pb.SlicePoint(start=s, transpose=t) for s, t in points]))


def save_sound_message(path, overwrite=False):
    """Build a SaveSound command (spec-v2 §10.4)."""
    return pb.ToEngine(save_sound=pb.SaveSound(path=path, overwrite=overwrite))


def send_to_deluge_message(send_id, path, on_clash=pb.SendToDeluge.ASK):
    """Build a SendToDeluge command (spec-v2 §10.4)."""
    return pb.ToEngine(send_to_deluge=pb.SendToDeluge(id=send_id, path=path, on_clash=on_clash))


def cancel_send_message(send_id):
    """Build a CancelSend command (spec-v2 §10.4)."""
    return pb.ToEngine(cancel_send=pb.CancelSend(id=send_id))


def roll_message(roll_id, template_id, roll_number=None, area=None):
    """Build a Roll command (spec-v2 §10.5)."""
    kwargs = {"id": roll_id, "template_id": template_id}
    if roll_number is not None:
        kwargs["roll_number"] = roll_number
    if area is not None:
        kwargs["area"] = area
    return pb.ToEngine(roll=pb.Roll(**kwargs))


def sound_pick_message(*, part=None, lane=None, path=None, xml=None, xml_name="", editor=False):
    """Build a SoundPick (spec §7.5, spec-v2 §10.6)."""
    if (part is not None) == (lane is not None):
        raise ValueError("SoundPick needs exactly one of part or lane")
    chosen = sum(1 for x in (path is not None, xml is not None, bool(editor)) if x)
    if chosen > 1:
        raise ValueError("SoundPick takes at most one of path, xml, or editor")
    kwargs = {"part": part} if part is not None else {"lane": lane}
    if path is not None:
        kwargs["path"] = path
    elif xml is not None:
        kwargs["xml"] = pb.SoundPickXml(name=xml_name, xml=xml)
    elif editor:
        kwargs["editor"] = pb.SoundPickEditor()
    return pb.SoundPick(**kwargs)


def make_socket_path(prefix="deluge-engine"):
    """Create a short temporary directory and Unix socket path (< 100 bytes per spec §7.1)."""
    tmpdir = os.environ.get("TMPDIR", "/tmp")
    candidate_dir = tempfile.TemporaryDirectory(prefix=f"{prefix}-", dir=tmpdir)
    candidate_path = os.path.join(candidate_dir.name, "e.sock")
    if len(candidate_path.encode("utf-8")) < MAX_UNIX_SOCKET_PATH_BYTES:
        return candidate_path, candidate_dir
    candidate_dir.cleanup()
    fallback_dir = tempfile.TemporaryDirectory(prefix="de-", dir="/tmp")
    return os.path.join(fallback_dir.name, "e.sock"), fallback_dir


def encode_frame(msg):
    payload = msg.SerializeToString()
    if len(payload) > MAX_FRAME_BYTES:
        raise ProtocolError(f"outgoing frame too large: {len(payload)} > {MAX_FRAME_BYTES}")
    return struct.pack("<I", len(payload)) + payload


def write_frame(sock, msg):
    sock.sendall(encode_frame(msg))


def _recv_exact(sock, n, deadline):
    chunks = []
    remaining = n
    while remaining > 0:
        timeout = deadline - time.monotonic()
        if timeout <= 0:
            raise TimeoutError("timed out waiting for protocol frame")
        sock.settimeout(timeout)
        try:
            data = sock.recv(remaining)
        except socket.timeout as exc:
            raise TimeoutError("timed out waiting for protocol frame") from exc
        if not data:
            raise EOFError("engine closed the socket")
        chunks.append(data)
        remaining -= len(data)
    return b"".join(chunks)


def read_frame(sock, msg_cls=pb.FromEngine, timeout=5.0):
    deadline = time.monotonic() + timeout
    header = _recv_exact(sock, 4, deadline)
    (length,) = struct.unpack("<I", header)
    if length > MAX_FRAME_BYTES:
        raise ProtocolError(f"incoming frame exceeds 16 MiB limit: {length}")
    payload = _recv_exact(sock, length, deadline) if length else b""
    msg = msg_cls()
    msg.ParseFromString(payload)
    return msg


def connect_with_retry(socket_path, timeout=5.0, proc=None):
    """Connect to the Engine's Unix domain socket, retrying up to `timeout` seconds (spec §7.1)."""
    deadline = time.monotonic() + timeout
    last_err = None
    while True:
        if proc is not None and proc.poll() is not None:
            raise ProtocolError(f"deluge-engine exited early with status {proc.returncode} before accepting")
        sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        try:
            sock.connect(str(socket_path))
            return sock
        except OSError as exc:
            sock.close()
            last_err = exc
            if time.monotonic() >= deadline:
                raise TimeoutError(f"failed to connect to {socket_path} within {timeout:.1f}s: {last_err}") from exc
            time.sleep(0.02)


class EngineClient:
    """Context-managed client for a single `deluge-engine serve` process."""

    def __init__(
        self,
        binary,
        *,
        audio="null",
        card=None,
        socket_path=None,
        trace=False,
        connect_timeout=5.0,
        check_version=True,
        extra_args=None,
    ):
        self.binary = Path(binary)
        self.audio = audio
        self.card = Path(card) if card is not None else None
        self._owns_socket_dir = socket_path is None
        self._socket_dir = None
        self.socket_path = str(socket_path) if socket_path is not None else None
        self.trace = trace
        self.connect_timeout = connect_timeout
        self.check_version = check_version
        self.extra_args = list(extra_args) if extra_args else []

        self.proc = None
        self.sock = None
        self.hello = None
        self._stderr_file = None

    def start(self):
        if self.socket_path is None:
            self.socket_path, self._socket_dir = make_socket_path()

        cmd = [str(self.binary), "serve", "--socket", self.socket_path, "--audio", self.audio]
        if self.card is not None:
            cmd.extend(["--card", str(self.card)])
        if self.trace:
            cmd.append("--trace")
        cmd.extend(self.extra_args)

        # Write stderr to a temporary file so verbose --trace output never blocks on a full pipe.
        self._stderr_file = tempfile.TemporaryFile(mode="w+b")
        # A test's Engine never sends to a real Deluge (spec-v2 §7.1): only --deluge-udp gives it a route.
        env = dict(os.environ, DELUGE_ENGINE_NO_DELUGE_MIDI="1")
        self.proc = subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                     stderr=self._stderr_file, env=env)
        try:
            self.sock = connect_with_retry(self.socket_path, timeout=self.connect_timeout, proc=self.proc)
            first = self.recv(timeout=self.connect_timeout)
            if first.WhichOneof("kind") != "hello":
                raise ProtocolError(f"expected Hello as first message, got {first.WhichOneof('kind')!r}")
            self.hello = first.hello
            if self.check_version and self.hello.protocol_version != pb.PROTOCOL_VERSION_CURRENT:
                raise ProtocolError(
                    f"protocol_version mismatch: engine={self.hello.protocol_version}, "
                    f"client={pb.PROTOCOL_VERSION_CURRENT}"
                )
            return self.hello
        except Exception as exc:
            stderr = self.stderr_text()
            self.close()
            if stderr:
                raise ProtocolError(f"failed starting engine ({cmd}): {exc}\n{stderr}") from exc
            raise

    def send(self, msg):
        if self.sock is None:
            raise ProtocolError("client is not connected")
        write_frame(self.sock, msg)

    def recv(self, timeout=5.0):
        if self.sock is None:
            raise ProtocolError("client is not connected")
        return read_frame(self.sock, pb.FromEngine, timeout=timeout)

    def recv_until(self, predicate, timeout=5.0):
        """Read messages until `predicate(msg)` is true; returns (matched_msg, skipped_msgs)."""
        deadline = time.monotonic() + timeout
        skipped = []
        while True:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                raise TimeoutError("timed out waiting for matching message")
            msg = self.recv(timeout=remaining)
            if predicate(msg):
                return msg, skipped
            skipped.append(msg)

    def set_setup(self, bindings, fx_song="", editor_channel=0, timeout=60.0):
        """Sends setup_message(bindings, fx_song, editor_channel) and returns the SetupApplied that answers it."""
        self.send(setup_message(bindings, fx_song, editor_channel=editor_channel))
        msg, _ = self.recv_until(lambda m: m.WhichOneof("kind") == "setup_applied", timeout=timeout)
        return msg.setup_applied

    def set_devices(self, audio_output="", midi_inputs=(), deluge_port=""):
        self.send(set_devices_message(audio_output=audio_output, midi_inputs=midi_inputs, deluge_port=deluge_port))

    def open_sound(self, *, path=None, xml=None, name="", source_path=""):
        self.send(open_sound_message(path=path, xml=xml, name=name, source_path=source_path))

    def close_sound(self):
        self.send(close_sound_message())

    def edit(self, seq=0, settings=(), cables=(), drag=False):
        self.send(edit_message(seq=seq, settings=settings, cables=cables, drag=drag))

    def get_sound_xml(self):
        self.send(get_sound_xml_message())

    def save_sound(self, path, overwrite=False):
        self.send(save_sound_message(path, overwrite=overwrite))

    def add_drum(self, after=-1, xml=None):
        self.send(add_drum_message(after=after, xml=xml))

    def remove_drum(self, index):
        self.send(remove_drum_message(index))

    def move_drum(self, from_index, to_index):
        self.send(move_drum_message(from_index, to_index))

    def send_to_deluge(self, send_id, path, on_clash=pb.SendToDeluge.ASK):
        self.send(send_to_deluge_message(send_id, path, on_clash=on_clash))

    def cancel_send(self, send_id):
        self.send(cancel_send_message(send_id))

    def roll(self, roll_id, template_id, roll_number=None, area=None):
        self.send(roll_message(roll_id, template_id, roll_number=roll_number, area=area))

    def shutdown(self, timeout=5.0):
        """Send Shutdown, wait for clean process exit, and return the exit code."""
        if self.sock is not None:
            try:
                self.send(pb.ToEngine(shutdown=pb.Shutdown()))
            except OSError:
                pass
            try:
                self.sock.close()
            finally:
                self.sock = None
        if self.proc is None:
            return 0
        try:
            return self.proc.wait(timeout=timeout)
        except subprocess.TimeoutExpired:
            self.proc.kill()
            self.proc.wait(timeout=5.0)
            raise

    def stderr_text(self):
        if self._stderr_file is None:
            return ""
        self._stderr_file.flush()
        self._stderr_file.seek(0)
        return self._stderr_file.read().decode("utf-8", errors="replace")

    def close(self):
        if self.sock is not None:
            try:
                self.sock.close()
            finally:
                self.sock = None
        if self.proc is not None:
            if self.proc.poll() is None:
                self.proc.terminate()
                try:
                    self.proc.wait(timeout=2.0)
                except subprocess.TimeoutExpired:
                    self.proc.kill()
                    self.proc.wait(timeout=5.0)
            self.proc = None
        if self._stderr_file is not None:
            self._stderr_file.close()
            self._stderr_file = None
        if self._socket_dir is not None:
            self._socket_dir.cleanup()
            self._socket_dir = None

    def __enter__(self):
        self.start()
        return self

    def __exit__(self, exc_type, exc, tb):
        try:
            if self.proc is not None and self.proc.poll() is None and self.sock is not None:
                self.shutdown(timeout=5.0)
        finally:
            self.close()
        return False


def main(argv=None):
    ap = argparse.ArgumentParser(description="Smoke-drive `deluge-engine serve` over its Unix socket.")
    ap.add_argument("--binary", required=True, help="path to deluge-engine binary")
    ap.add_argument("--audio", default="null", help="audio backend (default: null)")
    ap.add_argument("--seconds", type=float, default=2.0, help="how long to listen for heartbeats")
    ap.add_argument("--trace", action="store_true", help="pass --trace to the Engine")
    args = ap.parse_args(argv)

    with EngineClient(args.binary, audio=args.audio, trace=args.trace) as client:
        print(f"Hello: v{client.hello.protocol_version} engine={client.hello.engine_version} "
              f"fw={client.hello.firmware_commit} caps={list(client.hello.capabilities)}")
        count = 0
        deadline = time.monotonic() + args.seconds
        while time.monotonic() < deadline:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                break
            try:
                msg = client.recv(timeout=min(remaining, 0.5))
            except TimeoutError:
                continue
            if msg.WhichOneof("kind") == "heartbeat":
                count += 1
        rc = client.shutdown(timeout=5.0)
        print(f"Heartbeats in {args.seconds:.1f}s: {count}, shutdown exit={rc}")
        return rc


if __name__ == "__main__":
    sys.exit(main())
