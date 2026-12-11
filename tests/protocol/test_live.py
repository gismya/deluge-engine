"""The firmware live in `serve` (E12, spec §5, §7.3, §7.4, §7.7).

`deluge-engine serve --audio null` on the CC0 pack/ card, driven by tools/engine_client.py: SetCard boots the live
firmware, SetSetup answers SetupApplied, Note plays and shows as MidiActivity and voices in Heartbeat, preset
Audition, a forced freeze and a stalled engine thread arrive as Freeze before exit 70, a Render doesn't interrupt held
notes, a restart gives the same state, and MIDI from the virtual input. E19 (spec §6.6): PlayPiece plays a Piece live in
place of the Setup, and StopPiece gives the Setup back.

    DELUGE_ENGINE_BUILD=build/release python3 -m unittest tests/protocol/test_live.py

Every Engine run has a timeout. Nothing here reads the factory card, and nothing plays to a speaker.
"""

import math
import os
import subprocess
import sys
import tempfile
import time
import unittest
import uuid
import wave
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))  # run as a script too: `tests` and `tools` import from the repo root
sys.path.insert(0, str(ROOT / "tools"))

import engine_client  # noqa: E402
from tests.core.test_engine import make_din_mpe_card  # noqa: E402
from tests.pump.midi_sender import MidiSender  # noqa: E402
from tests.setup.test_fx_song import FX_SONG, make_fx_song_card  # noqa: E402
from proto_gen import engine_pb2 as pb  # noqa: E402
from tests.helpers import build_dir  # noqa: E402

FIRMWARE = Path(os.environ.get("DELUGE_FIRMWARE_DIR", ROOT / "firmware"))  # tools/check.py --firmware-dir
PACK = FIRMWARE / "pack"
CARD_TIMEOUT_S = 120
STEP_TIMEOUT_S = 60
RENDER_TIMEOUT_S = 240
SINE = "SYNTHS/GENERATIVE/GEN Sine Sub.XML"  # CC0 (firmware/pack/LICENSES.md)
DUB = "SYNTHS/GENERATIVE/GEN Dub Sub.XML"
MELODICA = "SYNTHS/GENERATIVE/GEN Melodica.XML"
FREEZE_NOTE = 1
STALL_NOTE = 2


def engine_binary():
    return build_dir() / "deluge-engine"


def sanitized():
    return "asan" in build_dir().name


def kind(msg):
    return msg.WhichOneof("kind")


def note(channel, number, on, velocity=100):
    return pb.ToEngine(note=pb.Note(channel=channel, note=number, velocity=velocity, on=on))


def setup(*bindings, fx_song=""):
    return engine_client.setup_message(bindings, fx_song)


def read_wav24_left(path):
    with wave.open(str(path), "rb") as w:
        raw = w.readframes(w.getnframes())
    return [int.from_bytes(raw[i:i + 3], "little", signed=True) for i in range(0, len(raw), 6)]


class Live:
    """A serve on pack/ with its own card cache and socket; every message it sends is kept in `seen`."""

    def __init__(self, tmp, *extra):
        self.tmp = Path(tmp)
        # connect_timeout: a limit, not a speed (a loaded machine took over 5 s to start serve once).
        self.client = engine_client.EngineClient(
            engine_binary(), audio="null", connect_timeout=30.0,
            extra_args=["--card-cache", str(self.tmp / "cache"), "--no-midi", *extra])
        self.seen = []
        self.times = []  # time.monotonic() at which each of `seen` arrived

    def __enter__(self):
        self.client.start()
        return self

    def __exit__(self, *exc):
        try:
            if self.client.proc is not None and self.client.proc.poll() is None and self.client.sock is not None:
                self.client.shutdown(timeout=20.0)
        finally:
            self.client.close()
        return False

    def send(self, msg):
        self.client.send(msg)

    def recv_until(self, predicate, timeout=STEP_TIMEOUT_S):
        deadline = time.monotonic() + timeout
        while True:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                raise TimeoutError("timed out; last messages: " + ", ".join(kind(m) for m in self.seen[-12:]))
            msg = self.client.recv(timeout=remaining)
            self.seen.append(msg)
            self.times.append(time.monotonic())
            if predicate(msg):
                return msg

    def ended(self, job_id, kinds, timeout):
        """The message of one of `kinds` (a job's ends, such as roll_done and roll_failed) whose `id` is `job_id`:
        already in `seen` (jobs run side by side and finish in either order), or else waited for."""
        def ends(m):
            return kind(m) in kinds and getattr(m, kind(m)).id == job_id
        return next((m for m in self.seen if ends(m)), None) or self.recv_until(ends, timeout=timeout)

    def set_card(self, folder=PACK):
        self.send(pb.ToEngine(set_card=pb.SetCard(folder=str(folder))))
        return self.recv_until(lambda m: kind(m) == "genres" or (
            kind(m) == "card_status" and m.card_status.WhichOneof("state") == "error"), timeout=CARD_TIMEOUT_S)

    def apply(self, *bindings, timeout=STEP_TIMEOUT_S):
        """SetSetup; returns SetupApplied's results as (channel, ok, error)."""
        return self.apply_fx(*bindings, timeout=timeout)[0]

    def apply_fx(self, *bindings, fx_song="", timeout=STEP_TIMEOUT_S):
        """SetSetup with an FX song; returns SetupApplied's results as (channel, ok, error), and its fx_song_result as
        (ok, error)."""
        self.send(setup(*bindings, fx_song=fx_song))
        applied = self.recv_until(lambda m: kind(m) == "setup_applied", timeout=timeout).setup_applied
        return ([(r.channel, r.ok, r.error) for r in applied.results],
                (applied.fx_song_result.ok, applied.fx_song_result.error))

    def heartbeats_until(self, predicate, timeout=30):  # a limit, not a speed (ASan on CI's VM)
        return self.recv_until(lambda m: kind(m) == "heartbeat" and predicate(m.heartbeat), timeout=timeout)

    def stderr(self):
        return self.client.stderr_text()


class LiveUnitTests(unittest.TestCase):
    def test_cpp_unit_suite(self):
        """tests/protocol/test_live_unit.cpp: the LiveHandler against a fake firmware and MIDI input."""
        r = subprocess.run([str(build_dir() / "test_live_unit")], capture_output=True, text=True, timeout=120)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)


class LiveServeTests(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory(prefix="deluge-e12-")
        self.tmp = Path(self._tmp.name)

    def tearDown(self):
        self._tmp.cleanup()

    def test_setup_of_three_notes_activity_and_voices(self):
        """Ticket #28: the pack/ card, a Setup of three presets, Notes; MidiActivity and voices above 0 on --audio null.
        Then a Setup with one bad path gets one error and two oks."""
        with Live(self.tmp) as live:
            self.assertEqual(list(live.client.hello.capabilities),
                             ["pieces", "render", "roll", "samples", "setups", "audition", "play_live", "editor",
                              "kits", "dx7_banks", "save", "try_in_piece", "try_unsaved"])
            # Before the card, a Note can't play.
            live.send(note(1, 48, True))
            reply = live.recv_until(lambda m: kind(m) == "error")
            self.assertEqual(reply.error.command, "note")

            card = live.set_card()
            self.assertEqual(kind(card), "genres")
            results = live.apply((1, SINE), (2, DUB), (3, MELODICA))
            self.assertEqual(results, [(1, True, ""), (2, True, ""), (3, True, "")], live.stderr()[-3000:])
            for ch in (1, 2, 3):
                live.send(note(ch, 48 + ch, True))
            channels = set()
            live.recv_until(lambda m: kind(m) == "midi_activity" and (channels.add(m.midi_activity.channel)
                                                                       or channels >= {1, 2, 3}))
            hb = live.heartbeats_until(lambda h: h.voices > 0)
            self.assertGreaterEqual(hb.heartbeat.voices, 3)
            self.assertGreaterEqual(hb.heartbeat.cpu_load, 0.0)
            self.assertLessEqual(hb.heartbeat.cpu_load, 1.0)
            for ch in (1, 2, 3):
                live.send(note(ch, 48 + ch, False))
            live.heartbeats_until(lambda h: h.voices == 0, timeout=30)

            bad = "SYNTHS/GENERATIVE/NO SUCH PRESET.XML"
            results = live.apply((1, SINE), (2, bad), (3, MELODICA))
            self.assertEqual([(c, ok) for c, ok, _ in results], [(1, True), (2, False), (3, True)])
            self.assertIn("not found", results[1][2])
            self.assertEqual(results[0][2] + results[2][2], "")
            # Unbound now (it failed): a Note on channel 2 plays nothing.
            live.send(note(2, 50, True))
            time.sleep(0.5)
            live.send(engine_client.setup_message([]))  # empty: everything released
            self.assertEqual(live.recv_until(lambda m: kind(m) == "setup_applied").setup_applied.results, [])
            errors = [m for m in live.seen if kind(m) == "error"]
            self.assertEqual([e.error.command for e in errors], ["note"], errors)

    def test_audition_of_a_preset(self):
        """A preset Audition plays beside the Setup; one that doesn't load, or with all 16 channels bound, answers
        ErrorReply{audition}."""
        with Live(self.tmp) as live:
            live.set_card()
            self.assertEqual(live.apply((1, SINE)), [(1, True, "")])
            live.send(pb.ToEngine(audition=pb.Audition(path=DUB, note=48, velocity=100, ms=1500)))
            live.heartbeats_until(lambda h: h.voices > 0, timeout=30)
            live.send(pb.ToEngine(audition=pb.Audition(path="SYNTHS/NO SUCH.XML", note=48, velocity=100, ms=100)))
            reply = live.recv_until(lambda m: kind(m) == "error")
            self.assertEqual(reply.error.command, "audition")
            self.assertIn("not found", reply.error.message)
            results = live.apply(*[(c, SINE) for c in range(1, 17)], timeout=CARD_TIMEOUT_S)
            self.assertTrue(all(ok for _, ok, _ in results), results)
            live.send(pb.ToEngine(audition=pb.Audition(path=DUB, note=48, velocity=100, ms=100)))
            reply = live.recv_until(lambda m: kind(m) == "error")
            self.assertEqual(reply.error.command, "audition")
            self.assertIn("all 16 channels", reply.error.message)

    def test_card_mpe_zones_on_din_dont_take_setup_channels(self):
        """G12: a card whose SETTINGS/MIDIDevices.XML puts the DIN input's channels in MPE zones (here every channel:
        a lower zone of 1 member, an upper zone of 13) still plays a binding on channel 1 and an Audition on channel
        15 (below the editor's, spec-v2 §5.2). The Engine feeds every input through the DIN ring, and the firmware turned zone channels into zones, which
        match no binding: both were silent, with no error."""
        card = self.tmp / "card"
        make_din_mpe_card(card)
        with Live(self.tmp) as live:
            self.assertEqual(kind(live.set_card(card)), "genres")
            self.assertEqual(live.apply((1, SINE)), [(1, True, "")])
            live.send(note(1, 60, True))
            live.heartbeats_until(lambda h: h.voices > 0, timeout=30)
            live.send(note(1, 60, False))
            live.heartbeats_until(lambda h: h.voices == 0, timeout=30)
            live.send(pb.ToEngine(audition=pb.Audition(path=DUB, note=60, velocity=100, ms=600)))
            live.heartbeats_until(lambda h: h.voices > 0, timeout=30)
            errors = [m for m in live.seen if kind(m) == "error"]
            self.assertEqual(errors, [])

    def test_forced_freeze_arrives_as_freeze_then_exit_70(self):
        with Live(self.tmp, "--test-freeze-note", str(FREEZE_NOTE)) as live:
            live.set_card()
            self.assertEqual(live.apply((1, SINE)), [(1, True, "")])
            live.send(note(1, FREEZE_NOTE, True))
            freeze = live.recv_until(lambda m: kind(m) == "freeze", timeout=20)
            self.assertEqual(freeze.freeze.code, "TEST")
            self.assertIn("1=" + SINE, freeze.freeze.loaded)
            self.assertEqual(live.client.proc.wait(timeout=20), 70)

    def test_stalled_engine_thread_arrives_as_hang_then_exit_70(self):
        with Live(self.tmp, "--test-stall-note", str(STALL_NOTE)) as live:
            live.set_card()
            self.assertEqual(live.apply((1, SINE)), [(1, True, "")])
            t0 = time.monotonic()
            live.send(note(1, STALL_NOTE, True))
            freeze = live.recv_until(lambda m: kind(m) == "freeze", timeout=20)
            self.assertEqual(freeze.freeze.code, "HANG")
            self.assertLess(time.monotonic() - t0, 10)
            # The protocol thread sent Heartbeat while the engine thread was stuck (spec §7.7).
            self.assertIn("heartbeat", [kind(m) for m in live.seen[-20:]])
            self.assertEqual(live.client.proc.wait(timeout=20), 70)

    def test_a_render_does_not_interrupt_held_notes(self):
        """Ticket #28: a Render started while a note sounds doesn't interrupt it: no dropout in the captured output
        while it renders, and (release build) no underrun.

        The FIFO is the spec's 512 frames (11.6 ms). (GitHub's macOS runner, gone with CI, needed 2048: its VM woke
        threads up to ~28 ms late with the CPU idle; docs/implementation-notes.md, E8.) serve's exit line
        (engine_load, max_wait_ms, backend_late_wakes) is printed to tell such a wake from the Render's load."""
        sys.path.insert(0, str(ROOT / "tests/protocol"))
        import test_pieces  # noqa: E402  (its CC0 picks)
        capture = self.tmp / "live.wav"
        wav = self.tmp / "render.wav"
        with Live(self.tmp, "--capture", str(capture), "--fifo", "512") as live:
            live.set_card()
            self.assertEqual(live.apply((1, SINE)), [(1, True, "")])
            live.send(note(1, 36, True))
            live.heartbeats_until(lambda h: h.voices > 0)
            time.sleep(0.5)
            t0 = time.monotonic()
            live.send(test_pieces.render_request("r1", wav, length=20.0))
            done = live.recv_until(lambda m: kind(m) in ("render_done", "render_failed"), timeout=RENDER_TIMEOUT_S)
            render_s = time.monotonic() - t0
            self.assertEqual(kind(done), "render_done", done)
            time.sleep(0.5)
            live.send(note(1, 36, False))
            live.heartbeats_until(lambda h: h.voices == 0, timeout=30)
            beats = [m.heartbeat for m in live.seen if kind(m) == "heartbeat"]
            self.assertEqual(live.client.shutdown(timeout=20.0), 0)
            stats = [line for line in live.stderr().splitlines() if line.startswith("serve: live:")]
        left = read_wav24_left(capture)
        loud = [i for i in range(0, len(left), 64) if abs(left[i]) > 256]
        self.assertTrue(loud, "the held note never sounded")
        first, last = loud[0], loud[-1]
        # The note was on 0.5 s (wall) before the RenderPiece and 0.5 s after RenderDone. The null backend's clock can
        # fall behind the wall by its late wakes (CI: 2, under 25 ms each), far inside that margin.
        self.assertGreater((last - first) / 44100, render_s, "the note didn't sound for the whole render")
        # A dropout: a 10 ms window with nothing above -90 dBFS inside the held note.
        win = 441
        quiet = [i for i in range(first + 4410, last - 4410 - win, win)
                 if max(abs(x) for x in left[i:i + win]) < 256]
        self.assertEqual(quiet, [], f"silent windows at {[round(i / 44100, 3) for i in quiet[:10]]} s")
        underruns = beats[-1].underruns
        print(f"render {render_s:.1f} s beside a held note: underruns {underruns}, held {(last - first) / 44100:.1f} s; "
              + (stats[0] if stats else "no stats line"))
        self.assertTrue(stats, "serve printed no live stats line")
        if not sanitized():
            self.assertEqual(underruns, 0)

    def test_same_messages_after_a_restart_give_the_same_state(self):
        """Ticket #28: the Engine killed and started again; the same messages give the same replies."""
        def session():
            with Live(self.tmp) as live:
                live.set_card()
                applied = live.apply((1, SINE), (2, "SYNTHS/NO SUCH.XML"), (10, DUB))
                catalog = next(m.catalog for m in live.seen if kind(m) == "catalog")
                live.send(note(1, 40, True))
                # MidiActivity comes from the report thread up to ~100 ms after the Note: wait for it, so both runs
                # have it before the kill.
                live.recv_until(lambda m: kind(m) == "midi_activity" and m.midi_activity.channel == 1)
                live.heartbeats_until(lambda h: h.voices > 0)
                live.client.proc.kill()  # no Shutdown: a crash
                live.client.proc.wait(timeout=10)
                kinds = [kind(m) for m in live.seen if kind(m) not in ("heartbeat", "devices", "card_status")]
                return applied, [(s.path, s.name) for s in catalog.synths], kinds

        first = session()
        second = session()
        self.assertEqual(first[0], second[0])
        self.assertEqual(first[0][1][:2], (2, False))
        self.assertEqual(first[1], second[1])
        self.assertEqual(first[2], second[2])

    def test_a_failed_first_boot_is_tried_again_on_the_next_card(self):
        """Review round 1: SetCard on a folder that isn't there fails before the firmware starts, so the next SetCard
        boots it (a GUI whose saved card folder moved, then the user picks the right one)."""
        with Live(self.tmp) as live:
            live.send(pb.ToEngine(set_card=pb.SetCard(folder=str(self.tmp / "no such card"))))
            # Both answer: the live firmware's boot (ErrorReply) and the list helper (CardStatus error), in any order.
            got = {}
            while len(got) < 2:
                m = live.recv_until(lambda m: kind(m) == "error" or (
                    kind(m) == "card_status" and m.card_status.WhichOneof("state") == "error"), timeout=CARD_TIMEOUT_S)
                got["live" if kind(m) == "error" else "helper"] = m
            self.assertEqual(got["live"].error.command, "set_card")
            self.assertEqual(kind(live.set_card()), "genres")
            self.assertEqual(live.apply((1, SINE)), [(1, True, "")], live.stderr()[-3000:])
            self.assertEqual(live.client.proc.poll(), None)

    def test_another_card_once_booted_restarts(self):
        """The firmware boots once per process: a SetCard naming another card once it runs ends serve with status 75
        (EX_TEMPFAIL), after an ErrorReply{set_card}; the GUI restarts it (spec §7.7)."""
        other = self.tmp / "other-card"
        other.mkdir()
        with Live(self.tmp) as live:
            live.set_card()
            self.assertEqual(live.apply((1, SINE)), [(1, True, "")])
            live.send(pb.ToEngine(set_card=pb.SetCard(folder=str(PACK))))  # the same card: fine
            live.recv_until(lambda m: kind(m) == "genres", timeout=CARD_TIMEOUT_S)
            live.send(pb.ToEngine(set_card=pb.SetCard(folder=str(other))))
            reply = live.recv_until(lambda m: kind(m) == "error")
            self.assertEqual(reply.error.command, "set_card")
            self.assertIn("restarts", reply.error.message)
            self.assertEqual(live.client.proc.wait(timeout=20), 75)


    def test_a_card_change_during_the_first_boot_restarts_with_heartbeats(self):
        """E24: a card change while the first boot still builds its card image (held here by --test-boot-gate) restarts
        serve (75), and Heartbeats go on while serve waits for that boot (spec §7.7: the app takes 2 s without one for
        a HANG). Before, serve's shutdown waited on the protocol thread and sent nothing. No timing: the boot is held
        until the test has seen the Heartbeats, and every wait is a limit."""
        other = self.tmp / "other-card"
        other.mkdir()
        gate = self.tmp / "boot-gate"
        with Live(self.tmp, "--test-boot-gate", str(gate)) as live:
            live.send(pb.ToEngine(set_card=pb.SetCard(folder=str(PACK))))
            deadline = time.monotonic() + STEP_TIMEOUT_S
            while "boot waits for" not in live.stderr():  # the boot has started: the next SetCard is a change
                self.assertLess(time.monotonic(), deadline, live.stderr()[-3000:])
                time.sleep(0.05)
            live.send(pb.ToEngine(set_card=pb.SetCard(folder=str(other))))
            reply = live.recv_until(lambda m: kind(m) == "error")
            self.assertEqual(reply.error.command, "set_card")
            self.assertIn("restarts", reply.error.message)
            # serve is stopping and waits for the boot. 10 Heartbeats (2.5 s at 4 Hz) is past the app's 2 s.
            for _ in range(10):
                live.recv_until(lambda m: kind(m) == "heartbeat", timeout=30)
            self.assertIsNone(live.client.proc.poll(), "serve didn't wait for the boot")
            gate.touch()
            # The boot finishes, serve stops it and closes the socket: Heartbeats (and the helper's card replies) until
            # then, and nothing that says the Engine failed.
            while True:
                try:
                    m = live.client.recv(timeout=CARD_TIMEOUT_S)
                except EOFError:
                    break
                self.assertNotIn(kind(m), ("freeze", "error"), m)
            self.assertEqual(live.client.proc.wait(timeout=60), 75, live.stderr()[-3000:])

class LiveFxSongTests(unittest.TestCase):
    """E36 (spec §5, §7.4): SetSetup.fx_song, SetupApplied.fx_song_result and Catalog.songs over the socket."""

    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory(prefix="deluge-e36-")
        self.tmp = Path(self._tmp.name)
        make_fx_song_card(self.tmp / "card")

    def tearDown(self):
        self._tmp.cleanup()

    def test_the_fx_song_changes_without_disturbing_a_held_note(self):
        """Catalog lists the card's songs. A note held on channel 1 through three SetSetups that change only the FX
        song (the fixture, None, a missing song) plays on: the binding is never loaded again, which would release it.
        None and the missing song both leave the blank song's defaults, so the note's level is the same under both, once
        the FX song's reverb tail (which rings on through a change, spec §5.1) has died away under None."""
        capture = self.tmp / "live.wav"
        with Live(self.tmp, "--capture", str(capture), "--fifo", "2048") as live:
            live.set_card(self.tmp / "card")
            catalog = next(m.catalog for m in live.seen if kind(m) == "catalog")
            self.assertEqual([(e.path, e.name) for e in catalog.songs],
                             [("SONGS/CHORUS.XML", "CHORUS"), ("SONGS/EMPTY.XML", "EMPTY"),
                              ("SONGS/FX SONG 2.XML", "FX SONG 2"), ("SONGS/FX SONG.XML", "FX SONG"),
                              ("SONGS/OLD.XML", "OLD"), ("SONGS/TOO NEW.XML", "TOO NEW")])
            results, fx = live.apply_fx((1, SINE), fx_song=FX_SONG)
            self.assertEqual((results, fx), ([(1, True, "")], (True, "")), live.stderr()[-3000:])
            live.send(note(1, 45, True))
            live.heartbeats_until(lambda h: h.voices > 0, timeout=10)
            time.sleep(1.0)
            self.assertEqual(live.apply_fx((1, SINE), fx_song=""), ([(1, True, "")], (True, "")))
            time.sleep(3.0)  # the FX song's reverb tail rings on through the change; let it die away under None
            results, (ok, error) = live.apply_fx((1, SINE), fx_song="SONGS/NO SUCH SONG.XML")
            self.assertEqual(results, [(1, True, "")])
            self.assertFalse(ok)
            self.assertIn("not found", error)
            time.sleep(1.0)
            live.send(note(1, 45, False))
            live.heartbeats_until(lambda h: h.voices == 0, timeout=30)
            errors = [m for m in live.seen if kind(m) in ("error", "freeze")]
            self.assertEqual(live.client.shutdown(timeout=20.0), 0)
        self.assertEqual(errors, [])
        tenths = windows_db(read_wav24_left(capture), 4410)
        onset = next(i for i, db in enumerate(tenths) if db > -40.0)
        held = tenths[onset + 1:onset + 49]  # the 5 s the note is held, its attack left out
        self.assertTrue(all(db > -40.0 for db in held), f"the held note stopped: {[round(d, 1) for d in held]}")
        # The last 0.4 s of None (after the FX song's tail has died away) and the missing song's second, each with 0.3 s
        # of margin for wall-clock timing: the same level.
        none, missing = held[33:37], held[43:47]
        spread = max(none + missing) - min(none + missing)
        self.assertLess(spread, 1.0, f"None {[round(d, 1) for d in none]}, missing {[round(d, 1) for d in missing]}")

    def test_a_refused_setup_answers_none_as_ok_and_a_named_song_with_the_refusal(self):
        """Spec §7.4: a Setup refused as a whole (here a channel given twice) changes nothing. Every binding answers the
        refusal; the FX song None is always ok, and a named FX song answers the refusal too, since it wasn't read."""
        with Live(self.tmp) as live:
            live.set_card(self.tmp / "card")
            # Refused by the Engine for the channel given twice, not by a serve that failed to boot.
            results, fx = live.apply_fx((1, SINE), (1, SINE), fx_song="")
            self.assertEqual(len(results), 2)
            self.assertTrue(all(not ok and "twice" in why for _, ok, why in results), results)
            self.assertEqual(fx, (True, ""))
            results, (ok, error) = live.apply_fx((1, SINE), (1, SINE), fx_song=FX_SONG)
            self.assertEqual(len(results), 2)
            self.assertTrue(all(not ok and "twice" in why for _, ok, why in results), results)
            self.assertFalse(ok)
            self.assertEqual(error, results[0][2])
            errors = [m for m in live.seen if kind(m) in ("error", "freeze")]
            self.assertEqual(live.client.shutdown(timeout=20.0), 0)
        self.assertEqual(errors, [])


def windows_db(samples, size):
    """Each `size`-sample window's peak in dBFS (24-bit), -inf for digital silence."""
    out = []
    for i in range(0, len(samples) - size + 1, size):
        peak = max(abs(x) for x in samples[i:i + size])
        out.append(20 * math.log10(peak / 8388608) if peak else float("-inf"))
    return out


class LivePieceTests(unittest.TestCase):
    """E19 (spec §6.6): PlayPiece unloads the Setup and plays a Piece live with a render's lines; StopPiece leaves
    Perform and loads the Setup again. The Recipe is test_pieces.py's: every Part and lane picked from pack/."""

    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory(prefix="deluge-e19-")
        self.tmp = Path(self._tmp.name)

    def tearDown(self):
        self._tmp.cleanup()

    @staticmethod
    def play_piece(live, seed=1, genre=None):
        sys.path.insert(0, str(ROOT / "tests/protocol"))
        import test_pieces  # noqa: E402  (its CC0 picks)
        recipe = test_pieces.recipe(seed) if genre is None else test_pieces.recipe(seed, genre=genre)
        live.send(pb.ToEngine(play_piece=pb.PlayPiece(recipe=recipe)))

    def test_a_piece_plays_live_then_the_setup_comes_back(self):
        """Ticket #34: on the null backend with file capture, PlayPiece plays 20 s of sound that isn't silent, with no
        underrun (release) and Heartbeats throughout; after StopPiece a note on the Setup's channel sounds again.

        The FIFO is 512 frames, as the other no-underrun tests (E8, E12)."""
        capture = self.tmp / "live.wav"
        with Live(self.tmp, "--capture", str(capture), "--fifo", "512") as live:
            # pack/ and the FX song fixture (E36): the Setup comes back after the Piece with its FX song.
            make_fx_song_card(self.tmp / "card")
            live.set_card(self.tmp / "card")
            self.assertEqual(live.apply_fx((1, SINE), fx_song=FX_SONG), ([(1, True, "")], (True, "")))
            first_beat = len(live.seen)
            self.play_piece(live)
            # The entry takes a few seconds of the firmware's time; the Piece's voices show once it plays.
            live.heartbeats_until(lambda h: h.voices > 0, timeout=STEP_TIMEOUT_S)
            playing_at = time.monotonic()
            while time.monotonic() - playing_at < 21.0:  # 20 s of Piece, and a margin for the null clock's late wakes
                live.heartbeats_until(lambda h: True, timeout=5)
            live.send(pb.ToEngine(stop_piece=pb.StopPiece()))
            applied = live.recv_until(lambda m: kind(m) == "setup_applied", timeout=STEP_TIMEOUT_S)
            self.assertEqual([(r.channel, r.ok, r.error) for r in applied.setup_applied.results], [(1, True, "")])
            self.assertTrue(applied.setup_applied.fx_song_result.ok, applied.setup_applied.fx_song_result.error)
            stopped_at = len(live.seen)
            live.heartbeats_until(lambda h: h.voices == 0, timeout=30)
            time.sleep(2.0)  # the Piece's tails (delay, reverb) fade before the Setup's note
            live.send(note(1, 60, True))
            live.heartbeats_until(lambda h: h.voices > 0, timeout=10)
            time.sleep(1.0)
            live.send(note(1, 60, False))
            live.heartbeats_until(lambda h: h.voices == 0, timeout=30)
            # The same note under None (E36): the FX song's reverb model and delay go, so it starts from silence; it
            # differs in level from the note before only if the FX song was back after the Piece.
            time.sleep(2.0)
            self.assertEqual(live.apply_fx((1, SINE), fx_song=""), ([(1, True, "")], (True, "")))
            time.sleep(1.0)
            live.send(note(1, 60, True))
            live.heartbeats_until(lambda h: h.voices > 0, timeout=10)
            time.sleep(1.0)
            live.send(note(1, 60, False))
            live.heartbeats_until(lambda h: h.voices == 0, timeout=30)
            errors = [m for m in live.seen if kind(m) in ("error", "freeze")]
            beats = [(t, m.heartbeat) for t, m in zip(live.times, live.seen) if kind(m) == "heartbeat"]
            span = [t for t, m in zip(live.times[first_beat:stopped_at], live.seen[first_beat:stopped_at])
                    if kind(m) == "heartbeat"]
            self.assertEqual(live.client.shutdown(timeout=20.0), 0)
            stats = [line for line in live.stderr().splitlines() if line.startswith("serve: live:")]
        self.assertEqual(errors, [])
        # Heartbeat goes on while the Piece enters, plays and leaves: the GUI restarts an Engine after 2 s without one.
        gaps = [b - a for a, b in zip(span, span[1:])]
        self.assertGreater(len(span), 80, "too few Heartbeats while the Piece played")
        self.assertLess(max(gaps), 2.0, "a gap in the Heartbeats")

        left = read_wav24_left(capture)
        loud = [i for i, x in enumerate(left) if abs(x) > 256]  # above -90 dBFS: nothing sounded before the Piece
        self.assertTrue(loud, "nothing sounded")
        piece = left[loud[0]:loud[0] + 20 * 44100]
        self.assertEqual(len(piece), 20 * 44100, "less than 20 s of capture after the Piece started")
        piece_db = windows_db(piece, 44100)
        quiet = [i for i, db in enumerate(piece_db) if db < -60.0]
        self.assertEqual(quiet, [], f"silent seconds in the Piece: {quiet} ({[round(d, 1) for d in piece_db]})")
        # The Setup's note: the last sound of the capture, after a quiet stretch (the 2 s before it). A note that
        # starts in a tenth's last few ms leaves that tenth between -60 and -40 dB (its attack), so the first tenth
        # above -40 may follow the quiet one or that partial one (E27: 1 in 18 note alignments missed otherwise).
        tenths = windows_db(left, 4410)
        onsets = [i for i in range(1, len(tenths)) if tenths[i] > -40.0
                  and (tenths[i - 1] < -60.0 or (i >= 2 and tenths[i - 1] <= -40.0 and tenths[i - 2] < -60.0))
                  and i * 4410 > loud[0] + 20 * 44100]
        self.assertGreaterEqual(len(onsets), 2, "no quiet stretch and two notes after the Piece")
        fx_note, none_note = onsets[-2], onsets[-1]
        for onset in (fx_note, none_note):
            held = tenths[onset:onset + 8]
            self.assertTrue(all(db > -40.0 for db in held),
                            f"the Setup's note didn't sound: {[round(d, 1) for d in held]}")
        # The FX song came back with the Setup: its note isn't the level of the same note under the blank song's FX.
        under_fx = sorted(tenths[fx_note + 2:fx_note + 8])[3]
        under_none = sorted(tenths[none_note + 2:none_note + 8])[3]
        self.assertGreater(abs(under_fx - under_none), 3.0,
                           f"the same note at {under_fx:.1f} dB after the Piece and {under_none:.1f} dB under None")
        underruns = beats[-1][1].underruns
        print(f"live Piece: {len(span)} Heartbeats, longest gap {max(gaps):.2f} s, peak voices "
              f"{max(h.voices for _, h in beats)}, underruns {underruns}; " + (stats[0] if stats else "no stats line"))
        self.assertTrue(stats, "serve printed no live stats line")
        if not sanitized():
            self.assertEqual(underruns, 0)

    def test_another_piece_a_failed_piece_and_auditions_while_one_plays(self):
        """PlayPiece while a Piece plays leaves it for the new one; a preset Audition meanwhile is refused and a
        SetSetup waits for StopPiece. A Piece that can't start answers ErrorReply{play_piece}, and the Setup comes
        back. The Setup holds a Kit, whose free yields to the scheduler once per row."""
        from tests.core.test_engine import make_cc0_card_with_kit  # noqa: E402
        card = self.tmp / "card"
        make_cc0_card_with_kit(card)
        kit = "KITS/TEST CC0 KIT.XML"
        with Live(self.tmp) as live:
            live.set_card(card)
            self.assertEqual(live.apply((1, SINE), (10, kit)), [(1, True, ""), (10, True, "")])
            self.play_piece(live, seed=1)
            live.heartbeats_until(lambda h: h.voices > 0, timeout=STEP_TIMEOUT_S)
            playing = len(live.seen)
            live.send(pb.ToEngine(audition=pb.Audition(path=DUB, note=60, velocity=100, ms=200)))
            reply = live.recv_until(lambda m: kind(m) == "error")
            self.assertEqual(reply.error.command, "audition")
            live.send(setup((1, SINE), (2, DUB)))
            self.play_piece(live, seed=2)
            # The second Piece plays: its entry's Heartbeats show the voices drop as the first leaves, then rise.
            live.heartbeats_until(lambda h: h.voices == 0, timeout=STEP_TIMEOUT_S)
            live.heartbeats_until(lambda h: h.voices > 0, timeout=STEP_TIMEOUT_S)
            self.assertFalse([m for m in live.seen[playing:] if kind(m) in ("setup_applied", "freeze")])
            live.send(pb.ToEngine(stop_piece=pb.StopPiece()))
            applied = live.recv_until(lambda m: kind(m) == "setup_applied", timeout=STEP_TIMEOUT_S)
            self.assertEqual([(r.channel, r.ok) for r in applied.setup_applied.results], [(1, True), (2, True)])
            # A genre the firmware doesn't have: the test port refuses its line.
            self.play_piece(live, genre="no-such-genre")
            reply = live.recv_until(lambda m: kind(m) == "error", timeout=STEP_TIMEOUT_S)
            self.assertEqual(reply.error.command, "play_piece")
            applied = live.recv_until(lambda m: kind(m) == "setup_applied", timeout=STEP_TIMEOUT_S)
            self.assertEqual([(r.channel, r.ok) for r in applied.setup_applied.results], [(1, True), (2, True)])
            live.send(note(2, 48, True))
            live.heartbeats_until(lambda h: h.voices > 0, timeout=10)
            live.send(note(2, 48, False))
            live.heartbeats_until(lambda h: h.voices == 0, timeout=30)
            # The Kit back as before: into a Piece and out again.
            self.assertEqual(live.apply((1, SINE), (10, kit)), [(1, True, ""), (10, True, "")])
            self.play_piece(live, seed=3)
            live.heartbeats_until(lambda h: h.voices > 0, timeout=STEP_TIMEOUT_S)
            live.send(pb.ToEngine(stop_piece=pb.StopPiece()))
            applied = live.recv_until(lambda m: kind(m) == "setup_applied", timeout=STEP_TIMEOUT_S)
            self.assertEqual([(r.channel, r.ok) for r in applied.setup_applied.results], [(1, True), (10, True)])
            live.heartbeats_until(lambda h: h.voices == 0, timeout=30)
            live.send(note(10, 36, True))
            live.heartbeats_until(lambda h: h.voices > 0, timeout=10)
            live.send(note(10, 36, False))
            live.heartbeats_until(lambda h: h.voices == 0, timeout=30)
            # #227: a Setup refused as a whole, before a Piece and while it plays, never comes back after it: the
            # refusal answers StopPiece, and the Kit plays again.
            twice = live.apply((1, SINE), (1, SINE))
            self.assertTrue(all(not ok and "twice" in why for _, ok, why in twice), twice)
            self.play_piece(live, seed=4)
            live.heartbeats_until(lambda h: h.voices > 0, timeout=STEP_TIMEOUT_S)
            live.send(setup((2, DUB), (2, SINE)))
            live.send(pb.ToEngine(stop_piece=pb.StopPiece()))
            applied = live.recv_until(lambda m: kind(m) == "setup_applied", timeout=STEP_TIMEOUT_S)
            self.assertEqual([(r.channel, r.ok) for r in applied.setup_applied.results], [(2, False), (2, False)])
            self.assertIn("twice", applied.setup_applied.results[0].error)
            answered = len(live.seen)
            live.heartbeats_until(lambda h: h.voices == 0, timeout=30)
            live.send(note(10, 36, True))
            live.heartbeats_until(lambda h: h.voices > 0, timeout=10)
            live.send(note(10, 36, False))
            self.assertFalse([m for m in live.seen[answered:] if kind(m) == "setup_applied"])  # the reload sends none
            self.assertFalse([m for m in live.seen if kind(m) == "freeze"])
            self.assertEqual(live.client.shutdown(timeout=20.0), 0)


class LiveMidiTests(unittest.TestCase):
    def test_virtual_input_plays_and_shows_activity(self):
        """MIDI sent to serve's virtual input plays the Setup and shows as MidiActivity; Devices lists the inputs."""
        name = f"deluge-engine test serve {uuid.uuid4().hex[:8]}"
        with tempfile.TemporaryDirectory(prefix="deluge-e12-midi-") as tmp:
            client = engine_client.EngineClient(
                engine_binary(), audio="null", connect_timeout=30.0,
                extra_args=["--card-cache", str(Path(tmp) / "cache"), "--midi-virtual-name", name])
            with client:
                live = Live.__new__(Live)
                live.client, live.seen, live.times, live.tmp = client, [], [], Path(tmp)
                devices = live.recv_until(lambda m: kind(m) == "devices", timeout=10)
                if "MIDI in unavailable" in client.stderr_text():
                    raise unittest.SkipTest("CoreMIDI can't be reached here: " + client.stderr_text().strip())
                self.assertIsNotNone(devices.devices.midi_inputs)
                live.set_card()
                self.assertEqual(live.apply((1, SINE)), [(1, True, "")])
                # One sender kept open until the note has played: a sender that exits straight after its send can
                # lose the message in the MIDI server (E24). First a note-off for a note that isn't playing, sent
                # again every 2 s until it shows as MidiActivity on channel 1: the path to the virtual input is up.
                with MidiSender(build_dir(), name) as sender:
                    activity, deadline = None, time.monotonic() + 30
                    while activity is None:
                        self.assertLess(time.monotonic(), deadline, "serve never showed the first message")
                        self.assertIsNone(client.proc.poll(), client.stderr_text()[-3000:])
                        sender.send("80 3C 00")
                        try:
                            activity = live.recv_until(lambda m: kind(m) == "midi_activity", timeout=2)
                        except TimeoutError:
                            pass
                    self.assertEqual(activity.midi_activity.channel, 1)
                    sender.send("90 3C 64")
                    live.heartbeats_until(lambda h: h.voices > 0)
                    sender.send("80 3C 00")
                # A name that isn't there: an error now, it connects when it appears.
                live.send(engine_client.set_devices_message(midi_inputs=["no such input " + name]))
                reply = live.recv_until(lambda m: kind(m) == "error")
                self.assertEqual(reply.error.command, "set_devices")
                client.shutdown(timeout=20)


if __name__ == "__main__":
    unittest.main()
