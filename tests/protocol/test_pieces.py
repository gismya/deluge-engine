"""The card and Pieces over the protocol (E15, spec §6.3, §6.4, §6.5, §7.4, §7.5).

`deluge-engine serve --audio null` on the CC0 pack/ card, driven by tools/engine_client.py: SetCard, Catalog and Genres,
RenderPiece through render workers, CancelRender, and a worker that freezes or hangs.

    DELUGE_ENGINE_BUILD=build/release python3 -m unittest tests/protocol/test_pieces.py

Every Engine run has a timeout. Nothing here reads the factory card.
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

import engine_client  # noqa: E402
from proto_gen import engine_pb2 as pb  # noqa: E402
from tests.helpers import build_dir  # noqa: E402

FIRMWARE = Path(os.environ.get("DELUGE_FIRMWARE_DIR", ROOT / "firmware"))  # tools/check.py --firmware-dir
PACK = FIRMWARE / "pack"
CARD_TIMEOUT_S = 120
RENDER_TIMEOUT_S = 240  # two 20 s Pieces under ASan, in parallel, with a third queued
GENRE = "techno-dub"
# CC0 pack/ Sound picks for Dub techno's roster (as tests/piece/test_piece.py's).
PICKS = [
    ("part", 1, "SYNTHS/GENERATIVE/GEN Dub Sub.XML"),
    ("part", 2, "SYNTHS/GENERATIVE/GEN Echo Chord Dry.XML"),
    ("part", 3, "SYNTHS/GENERATIVE/GEN Dark FM Pad High.XML"),
    ("lane", 0, "SAMPLES/DRUMS/Kick/Psy/GEN PSYKICK-Radar.wav"),
    ("lane", 1, "SAMPLES/DRUMS/Snare/Dub/GEN DDD1 Snare wet.wav"),
    ("lane", 3, "SAMPLES/DRUMS/Block/GEN Wood 1.wav"),
    ("lane", 4, "SAMPLES/DRUMS/Other/GEN Ping 1.wav"),
    ("lane", 5, "SAMPLES/DRUMS/Ride/GEN Ride 1.wav"),
    ("lane", 7, "SAMPLES/DRUMS/Ride/GEN Ride 2.wav"),
    ("lane", 8, "SAMPLES/DRUMS/Other/GEN Mallet 1.wav"),
    ("lane", 10, "SAMPLES/DRUMS/Other/GEN Mallet 2.wav"),
    ("lane", 11, "SAMPLES/FX/Riser/GEN Riser 1.wav"),
    ("lane", 12, "SYNTHS/GENERATIVE/FX/GEN Fall.XML"),
    ("lane", 13, "SYNTHS/GENERATIVE/FX/GEN Impact Boom.XML"),
]


def engine_binary():
    return build_dir() / "deluge-engine"


def recipe(seed, picks=PICKS, genre=GENRE):
    r = pb.Recipe(genre=genre, seed=seed)
    for kind, index, path in picks:
        r.picks.append(pb.SoundPick(path=path, **{kind: index}))
    return r


def render_request(rid, wav, seed=1, length=20.0, picks=PICKS):
    return pb.ToEngine(render_piece=pb.RenderPiece(id=rid, recipe=recipe(seed, picks), length_s=length,
                                                  wav_path=str(wav)))


def kind(msg):
    return msg.WhichOneof("kind")


def render_id(msg):
    k = kind(msg)
    return getattr(msg, k).id if k in ("render_progress", "render_done", "render_failed") else None


class Session:
    """An Engine on pack/ with its own card cache and socket."""

    def __init__(self, tmp, *extra):
        self.tmp = Path(tmp)
        self.client = engine_client.EngineClient(engine_binary(), audio="null",
                                                 extra_args=["--card-cache", str(self.tmp / "cache"), *extra])

    def __enter__(self):
        self.client.start()
        return self.client

    def __exit__(self, *exc):
        try:
            if self.client.proc is not None and self.client.proc.poll() is None and self.client.sock is not None:
                self.client.shutdown(timeout=10.0)
        finally:
            self.client.close()
        return False


def set_card(client, folder=PACK):
    """SetCard, then everything up to and including Templates, which follows Genres (E49), or a CardStatus error."""
    client.send(pb.ToEngine(set_card=pb.SetCard(folder=str(folder))))
    seen = []
    deadline = time.monotonic() + CARD_TIMEOUT_S
    while time.monotonic() < deadline:
        msg = client.recv(timeout=deadline - time.monotonic())
        seen.append(msg)
        if kind(msg) == "templates" or (kind(msg) == "card_status" and msg.card_status.WhichOneof("state") == "error"):
            return seen
    raise TimeoutError("no Templates after SetCard")


def until_done(client, ids, timeout=RENDER_TIMEOUT_S):
    """Every message until each id has a RenderDone or RenderFailed; returns ({id: terminal}, all messages)."""
    ids = set(ids)
    terminal = {}
    seen = []
    deadline = time.monotonic() + timeout
    while ids - terminal.keys():
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            raise TimeoutError(f"no result for {sorted(ids - terminal.keys())}")
        msg = client.recv(timeout=remaining)
        seen.append(msg)
        if kind(msg) in ("render_done", "render_failed") and render_id(msg) in ids:
            terminal[render_id(msg)] = msg
    return terminal, seen


def assert_cancel_of_unknown_id_says_nothing(test, client, rid):
    """CancelRender for a render that has finished gets no reply (its RenderDone may have crossed the cancel): the
    next command's reply comes first. An empty Play answers ErrorReply{play}."""
    client.send(pb.ToEngine(cancel_render=pb.CancelRender(id=rid)))
    client.send(pb.ToEngine(play=pb.Play(wav_path="", position_s=0.0)))
    reply, skipped = client.recv_until(lambda m: kind(m) == "error", timeout=5)
    test.assertEqual(reply.error.command, "play")
    test.assertFalse([m for m in skipped if kind(m) in ("render_failed", "render_done")], skipped)


def no_render_files(wav):
    wav = Path(wav)
    return not wav.exists() and not Path(str(wav) + ".part").exists()


@unittest.skipUnless(engine_binary().exists(), f"no {engine_binary()}")
class CardTest(unittest.TestCase):
    def test_set_card_sends_ready_then_catalog_and_genres(self):
        with tempfile.TemporaryDirectory(prefix="e15-card-") as tmp, Session(tmp) as client:
            # No send_to_deluge (E61): EngineClient sets DELUGE_ENGINE_NO_DELUGE_MIDI.
            self.assertEqual(list(client.hello.capabilities),
                             ["pieces", "render", "roll", "samples", "setups", "audition", "play_live", "editor",
                              "kits", "dx7_banks", "save", "try_in_piece", "try_unsaved"])
            seen = set_card(client)
            kinds = [kind(m) for m in seen if kind(m) not in ("heartbeat", "devices")]
            self.assertTrue(all(k == "card_status" for k in kinds[:-4]), kinds)
            self.assertEqual(kinds[-4:], ["card_status", "catalog", "genres", "templates"], kinds)
            statuses = [m.card_status for m in seen if kind(m) == "card_status"]
            self.assertEqual(statuses[-1].WhichOneof("state"), "ready")
            # A first build reports its progress (the image is new in this cache).
            progress = [s.progress for s in statuses if s.WhichOneof("state") == "progress"]
            self.assertTrue(progress, "no CardStatus progress for a new card image")
            self.assertEqual(progress[-1].done, progress[-1].total)

            catalog = seen[-3].catalog
            synths = {e.path: e.name for e in catalog.synths}
            self.assertEqual(synths.get("SYNTHS/GENERATIVE/GEN Dub Sub.XML"), "GEN Dub Sub")
            self.assertEqual(list(catalog.kits), [])  # pack/ has no KITS
            self.assertEqual([e.path for e in catalog.synths], sorted((e.path for e in catalog.synths), key=str.lower))

            # E49 (spec-v2 §10.5): Templates with Catalog and Genres, in spec-v2 §8.1's order.
            self.assertEqual([t.id for t in seen[-1].templates.templates],
                             ["bass", "lead", "pad", "pluck", "keys", "bell", "texture", "fx", "blank", "wavetable",
                              "dx7", "kit"])
            self.assertEqual(list(seen[-1].templates.templates[11].areas), [])  # a Kit roll is always whole (E56)
            self.assertEqual(seen[-1].templates.templates[2].name, "Pad")
            self.assertIn("filter", seen[-1].templates.templates[2].areas)
            genres = {g.id: g for g in seen[-2].genres.genres}
            self.assertIn(GENRE, genres)
            dub = genres[GENRE]
            self.assertEqual(dub.name, "DUB TECHNO")
            self.assertEqual([p.index for p in dub.parts], list(range(len(dub.parts))))  # roster order
            drums = dub.parts[0]
            self.assertEqual((drums.name, drums.role), ("DRUMS", "drums"))
            self.assertEqual(drums.lanes[0].name, "KICK")
            self.assertEqual([lane.index for lane in drums.lanes], sorted(lane.index for lane in drums.lanes))
            sub = dub.parts[1]
            self.assertEqual(sub.role, "bass")
            self.assertFalse(sub.lanes)
            self.assertTrue(sub.palette and all(e.weight > 0 for e in sub.palette), sub)
            # Lanes: what the firmware's own roll picks over this card, weighted by how often.
            fx = next(p for p in dub.parts if p.role == "fx")
            riser = next(lane for lane in fx.lanes if lane.name == "RISER")
            self.assertTrue(riser.palette)
            self.assertTrue(all(e.path.startswith("SAMPLES/FX/Riser/") for e in riser.palette), riser)
            self.assertEqual(sum(e.weight for e in riser.palette), 1000)
            # Heartbeats keep coming.
            hb, _ = client.recv_until(lambda m: kind(m) == "heartbeat", timeout=2.0)
            self.assertEqual(kind(hb), "heartbeat")

    def test_a_folder_that_isnt_there_is_a_card_error(self):
        with tempfile.TemporaryDirectory(prefix="e15-card-") as tmp, Session(tmp) as client:
            seen = set_card(client, Path(tmp) / "no-such-card")
            self.assertEqual(seen[-1].card_status.WhichOneof("state"), "error")
            self.assertIn("no-such-card", seen[-1].card_status.error.text)


@unittest.skipUnless(engine_binary().exists(), f"no {engine_binary()}")
class RenderTest(unittest.TestCase):
    def test_two_renders_in_parallel_and_a_queued_third(self):
        with tempfile.TemporaryDirectory(prefix="e15-render-") as tmp, Session(tmp) as client:
            set_card(client)
            wavs = {rid: Path(tmp) / f"{rid}.wav" for rid in ("A", "B", "C")}
            client.send(render_request("A", wavs["A"], seed=1))
            client.send(render_request("B", wavs["B"], seed=2))
            client.send(render_request("C", wavs["C"], seed=3, length=2.0, picks=[]))
            terminal, seen = until_done(client, wavs)

            for rid in ("A", "B"):
                with self.subTest(render=rid):
                    msg = terminal[rid]
                    self.assertEqual(kind(msg), "render_done", msg)
                    done = msg.render_done
                    self.assertEqual(done.wav_path, str(wavs[rid]))
                    self.assertTrue(wavs[rid].exists())
                    self.assertFalse(Path(str(wavs[rid]) + ".part").exists())
                    self.assertEqual(done.duration_s, 20.0)
                    # 44-byte header, 24-bit stereo.
                    self.assertEqual(wavs[rid].stat().st_size, 44 + int(20.0 * 44100) * 6)
                    self.assertEqual(done.sections[0].name, "INTRO")
                    self.assertLess(done.sections[0].time_s, 0.01)
                    self.assertTrue(1900 <= len(done.peaks) <= 2000, len(done.peaks))
                    self.assertTrue(any(p.max > 0.01 for p in done.peaks), "silent peaks")
                    self.assertGreater(done.peak_voices, 0)
                    self.assertTrue(done.notes, "no notes: Perform's log should give them on pack/")
                    self.assertTrue(all(0 <= n.start_s < 20.0 for n in done.notes))
                    # The Recipe as played: the request's genre and Seed, and every pick it gave.
                    r = done.recipe
                    self.assertEqual((r.genre, r.seed, r.entropy), (GENRE, 1 if rid == "A" else 2, r.seed))
                    self.assertEqual(len(r.macros), 4)
                    self.assertGreater(r.tempo, 0)
                    self.assertTrue(r.scale_name)
                    played = {(p.WhichOneof("target"), getattr(p, p.WhichOneof("target"))): p.path for p in r.picks}
                    for k, index, path in PICKS:
                        self.assertEqual(played.get((k, index)), path, (k, index))
                    progress = [m.render_progress for m in seen if kind(m) == "render_progress"
                                and m.render_progress.id == rid]
                    self.assertTrue(progress, "no RenderProgress")
                    self.assertEqual(progress[-1].done_s, 20.0)
                    self.assertTrue(all(p.total_s == 20.0 for p in progress))
                    self.assertEqual([p.done_s for p in progress], sorted(p.done_s for p in progress))
            # A and B rendered at once: B's progress started before A was done.
            order = [render_id(m) + ":" + kind(m) for m in seen if render_id(m)]
            self.assertLess(order.index("B:render_progress"), order.index("A:render_done"), order)
            # C waited for a free worker, then rendered; its rolled picks on pack/ warn.
            c = terminal["C"]
            self.assertEqual(kind(c), "render_done", c)
            self.assertGreater(order.index("C:render_progress"), min(order.index("A:render_done"),
                                                                     order.index("B:render_done")), order)
            self.assertTrue(c.render_done.warnings)
            self.assertEqual(c.render_done.duration_s, 2.0)

    def test_a_bad_request_fails_at_once(self):
        with tempfile.TemporaryDirectory(prefix="e15-bad-") as tmp, Session(tmp) as client:
            wav = Path(tmp) / "x.wav"
            client.send(render_request("nocard", wav))
            terminal, _ = until_done(client, ["nocard"], timeout=10)
            self.assertIn("SetCard", terminal["nocard"].render_failed.error)
            set_card(client)
            bad = {
                "long": render_request("long", wav, length=1201),
                "lane": render_request("lane", wav, picks=[("lane", 15, "SAMPLES/X.wav")]),
                "nogenre": pb.ToEngine(render_piece=pb.RenderPiece(id="nogenre", wav_path=str(wav))),
            }
            for rid, req in bad.items():
                client.send(req)
            terminal, _ = until_done(client, bad, timeout=10)
            for rid in bad:
                self.assertEqual(kind(terminal[rid]), "render_failed", rid)
                self.assertEqual(terminal[rid].render_failed.freeze_code, "")
            # A second request with a running render's id is refused; the running one goes on.
            dup = Path(tmp) / "dup.wav"
            client.send(render_request("dup", dup, length=600.0, picks=[]))
            client.send(render_request("dup", dup, length=600.0, picks=[]))
            reply, _ = client.recv_until(lambda m: kind(m) == "error", timeout=10)
            self.assertEqual(reply.error.command, "render_piece")
            client.send(pb.ToEngine(cancel_render=pb.CancelRender(id="dup")))
            terminal, _ = until_done(client, ["dup"], timeout=30)
            self.assertEqual(terminal["dup"].render_failed.error, "cancelled")
            self.assertTrue(no_render_files(dup))
            client.send(pb.ToEngine(render_piece=pb.RenderPiece(
                id="genre", recipe=pb.Recipe(genre="no-such-genre"), wav_path=str(wav))))
            terminal, _ = until_done(client, ["genre"])
            self.assertIn("unknown genre", terminal["genre"].render_failed.error)
            self.assertTrue(no_render_files(wav))


@unittest.skipUnless(engine_binary().exists(), f"no {engine_binary()}")
class CancelTest(unittest.TestCase):
    def test_a_cancelled_render_leaves_no_file(self):
        with tempfile.TemporaryDirectory(prefix="e15-cancel-") as tmp, Session(tmp) as client:
            set_card(client)
            wavs = {rid: Path(tmp) / f"{rid}.wav" for rid in ("long1", "long2", "queued")}
            for rid in wavs:
                client.send(render_request(rid, wavs[rid], length=600.0, picks=[]))
            # long1 writes audio, so its .part file exists, before the cancel.
            client.recv_until(lambda m: kind(m) == "render_progress" and m.render_progress.id == "long1"
                              and m.render_progress.done_s > 0, timeout=RENDER_TIMEOUT_S)
            self.assertTrue(Path(str(wavs["long1"]) + ".part").exists())
            for rid in ("queued", "long1", "long2"):
                client.send(pb.ToEngine(cancel_render=pb.CancelRender(id=rid)))
            terminal, _ = until_done(client, wavs, timeout=30)
            for rid, wav in wavs.items():
                self.assertEqual(kind(terminal[rid]), "render_failed", rid)
                self.assertEqual(terminal[rid].render_failed.error, "cancelled")
                self.assertTrue(no_render_files(wav), rid)
            assert_cancel_of_unknown_id_says_nothing(self, client, "long1")

    def test_renders_wait_for_the_card_helper(self):
        """A render sent while SetCard's helper builds the card image starts once the helper is done: a worker on the
        same card would wait on the image's build lock and send nothing, and a long build would get it killed."""
        with tempfile.TemporaryDirectory(prefix="e15-hold-") as tmp, Session(tmp) as client:
            wav = Path(tmp) / "held.wav"
            client.send(pb.ToEngine(set_card=pb.SetCard(folder=str(PACK))))
            client.send(render_request("held", wav, length=2.0, picks=[]))
            terminal, seen = until_done(client, ["held"])
            self.assertEqual(kind(terminal["held"]), "render_done", terminal["held"])
            kinds = [kind(m) for m in seen]
            self.assertIn("genres", kinds)
            self.assertLess(kinds.index("genres"), kinds.index("render_progress"), kinds)

    def test_a_worker_whose_serve_is_killed_leaves_no_part_file(self):
        """serve SIGKILLed: the worker's next frame write fails (SIGPIPE is ignored), it removes its .part and exits."""
        with tempfile.TemporaryDirectory(prefix="e15-orphan-") as tmp:
            wav = Path(tmp) / "orphan.wav"
            part = Path(str(wav) + ".part")
            with Session(tmp) as client:
                set_card(client)
                client.send(render_request("orphan", wav, length=600.0, picks=[]))
                client.recv_until(lambda m: kind(m) == "render_progress" and m.render_progress.done_s > 0,
                                  timeout=RENDER_TIMEOUT_S)
                self.assertTrue(part.exists())
                client.proc.kill()
                client.proc.wait(timeout=10)
                deadline = time.monotonic() + 10
                while part.exists() and time.monotonic() < deadline:
                    time.sleep(0.1)
                self.assertTrue(no_render_files(wav), "the orphaned worker left its files")

    def test_shutdown_stops_the_workers_and_leaves_no_part_file(self):
        with tempfile.TemporaryDirectory(prefix="e15-shutdown-") as tmp:
            wav = Path(tmp) / "long.wav"
            with Session(tmp) as client:
                set_card(client)
                client.send(render_request("long", wav, length=600.0, picks=[]))
                client.recv_until(lambda m: kind(m) == "render_progress" and m.render_progress.done_s > 0,
                                  timeout=RENDER_TIMEOUT_S)
                self.assertEqual(client.shutdown(timeout=15.0), 0)
            self.assertTrue(no_render_files(wav))


@unittest.skipUnless(engine_binary().exists(), f"no {engine_binary()}")
class WorkerFailureTest(unittest.TestCase):
    def test_a_worker_that_freezes_is_render_failed_with_its_code_and_serve_goes_on(self):
        with tempfile.TemporaryDirectory(prefix="e15-freeze-") as tmp, \
                Session(tmp, "--test-worker-arg", "--test-freeze-at", "--test-worker-arg", "6") as client:
            set_card(client)
            wav = Path(tmp) / "freeze.wav"
            client.send(render_request("F", wav, length=10.0, picks=[]))
            terminal, _ = until_done(client, ["F"])
            failed = terminal["F"].render_failed
            self.assertEqual(kind(terminal["F"]), "render_failed")
            self.assertEqual(failed.freeze_code, "TEST")
            self.assertIn("TEST", failed.error)
            self.assertTrue(no_render_files(wav))
            # serve keeps running: heartbeats, and the next command is answered.
            client.recv_until(lambda m: kind(m) == "heartbeat", timeout=2.0)
            assert_cancel_of_unknown_id_says_nothing(self, client, "F")

    def test_a_worker_that_hangs_is_stopped_as_hang(self):
        with tempfile.TemporaryDirectory(prefix="e15-hang-") as tmp, \
                Session(tmp, "--worker-stall-s", "2", "--test-worker-arg", "--test-stall-at",
                        "--test-worker-arg", "6") as client:
            set_card(client)
            wav = Path(tmp) / "hang.wav"
            client.send(render_request("H", wav, length=10.0, picks=[]))
            terminal, _ = until_done(client, ["H"])
            self.assertEqual(kind(terminal["H"]), "render_failed")
            self.assertEqual(terminal["H"].render_failed.freeze_code, "HANG")
            self.assertTrue(no_render_files(wav))

    def test_a_worker_killed_with_its_wav_in_place_leaves_no_file(self):
        """Killed after renaming .part to the WAV but before its RenderDone: the WAV isn't a Render, so it goes."""
        with tempfile.TemporaryDirectory(prefix="e15-renamed-") as tmp, \
                Session(tmp, "--worker-stall-s", "2", "--test-worker-arg", "--test-stall-before-done") as client:
            set_card(client)
            wav = Path(tmp) / "renamed.wav"
            client.send(render_request("R", wav, length=2.0, picks=[]))
            terminal, _ = until_done(client, ["R"])
            self.assertEqual(kind(terminal["R"]), "render_failed")
            self.assertEqual(terminal["R"].render_failed.freeze_code, "HANG")
            self.assertTrue(no_render_files(wav))


if __name__ == "__main__":
    unittest.main()
