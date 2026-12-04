"""The FX song (E36, #131, spec §5): a Setup, or a single preset, plays under a song file's Song FX and tempo.

    DELUGE_ENGINE_BUILD=build/release python3 -m unittest tests/setup/test_fx_song.py

The card is a copy of CC0 firmware/pack/ with tests/fixtures/fx-song's SONGS/FX SONG.XML (hand-written, CC0: its
LICENSES.md lists its Song FX) and two songs written here: one with no song-level tag, one from before firmware 1.2.
Renders compare levels, not samples (spec §5), except a render against itself, which must repeat byte for byte.
"""

import math
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

from tests.core.test_engine import make_cc0_card_with_kit
from tests.setup.test_setup import (_acf_peak, build_dir, db, engine_binary, env_delta, read_wav24, rms, seg,
                                    write_midi)

ROOT = Path(__file__).resolve().parents[2]
FIXTURE = ROOT / "tests/fixtures/fx-song"
FX_SONG = "SONGS/FX SONG.XML"
FX_SONG_2 = "SONGS/FX SONG 2.XML"  # the fixture with a smaller room (0.7): the same reverb model and delay
SINE = "SYNTHS/GENERATIVE/GEN Sine Sub.XML"
SHORT = "SYNTHS/GENERATIVE/GEN Short Sharp Dry.XML"  # a dry, short pluck: what follows it is the Song FX
KIT = "KITS/TEST CC0 KIT.XML"  # tests/core's CC0 Kit: its first row (note 36) is a short sample hit
SR = 44100
RENDER_TIMEOUT_S = 180
TEST_TIMEOUT_S = 300
START_SAMPLE = 22050

# A song file with no song-level tag at all: everything stays as the blank song has it (but the reverb model, which
# Song::readFromFile sets to Freeverb before it reads, for files from before the models).
EMPTY_SONG_XML = """<?xml version="1.0" encoding="UTF-8"?>
<song>
</song>
"""

# A song from firmware 1.1: no reverb model, and an open LPF with 50 % resonance, which Song::readFromFile puts back to
# 0 for files older than 1.2 (GlobalEffectable::compensateVolumeForResonance).
# A song chorus as the Deluge saves one: a chorus may not have FEEDBACK as its gold-knob param
# (ensureModFXParamIsValid), so the song is saved on DEPTH, with the feedback at its minimum. The mod FX only plays
# while the param `modFXCurrentParam` names is above its minimum (GlobalEffectable::getActiveModFXType).
CHORUS_SONG_XML = """<?xml version="1.0" encoding="UTF-8"?>
<song
\tfirmwareVersion="c1.3.0"
\tmodFXType="chorus"
\tmodFXCurrentParam="depth">
\t<songParams
\t\tmodFXDepth="0x60000000"
\t\tmodFXRate="0x20000000"
\t\tmodFXOffset="0x00000000"
\t\tmodFXFeedback="0x80000000" />
\t<instruments>
\t</instruments>
</song>
"""

# A song for a firmware from the future: the firmware refuses it (earliestCompatibleFirmware), and so does the Engine.
TOO_NEW_SONG_XML = """<?xml version="1.0" encoding="UTF-8"?>
<song
\tfirmwareVersion="c99.0.0"
\tearliestCompatibleFirmware="c99.0.0"
\ttimePerTimerTick="551">
\t<reverb
\t\troomSize="1932735283" />
</song>
"""

OLD_SONG_XML = """<?xml version="1.0" encoding="UTF-8"?>
<song
\tfirmwareVersion="1.1.0"
\ttimePerTimerTick="229"
\tinputTickMagnitude="2">
\t<reverb
\t\troomSize="1073741824"
\t\tdampening="1546188288"
\t\twidth="2147483647"
\t\tpan="0" />
\t<songParams
\t\treverbAmount="0x80000000"
\t\tvolume="0x00000000">
\t\t<lpf
\t\t\tfrequency="0x7FFFFFFF"
\t\t\tresonance="0x00000000" />
\t</songParams>
\t<instruments>
\t</instruments>
</song>
"""


def make_fx_song_card(dst: Path):
    """pack/ with the CC0 Kit (tests/core), the fixture FX song and its twin with a smaller room, and the empty, old,
    chorus and too-new songs."""
    make_cc0_card_with_kit(dst)
    songs = dst / "SONGS"
    songs.mkdir(exist_ok=True)
    shutil.copy(FIXTURE / FX_SONG, songs / "FX SONG.XML")
    fixture = (FIXTURE / FX_SONG).read_text(encoding="utf-8")
    assert 'roomSize="1932735283"' in fixture
    (songs / "FX SONG 2.XML").write_text(fixture.replace('roomSize="1932735283"', 'roomSize="1503238553"'),
                                         encoding="utf-8")
    (songs / "EMPTY.XML").write_text(EMPTY_SONG_XML, encoding="utf-8")
    (songs / "OLD.XML").write_text(OLD_SONG_XML, encoding="utf-8")
    (songs / "CHORUS.XML").write_text(CHORUS_SONG_XML, encoding="utf-8")
    (songs / "TOO NEW.XML").write_text(TOO_NEW_SONG_XML, encoding="utf-8")


class EngineApiFxSongTests(unittest.TestCase):
    """tests/setup/test_setup.cpp --fx-song: the Song FX the Engine reads, and the blank defaults it puts back."""

    def test_engine_api(self):
        with tempfile.TemporaryDirectory(prefix="deluge-fx-song-api-") as tmp:
            card = Path(tmp) / "card"
            make_fx_song_card(card)
            r = subprocess.run([str(build_dir() / "test_setup"), "--fx-song", str(card), tmp], capture_output=True,
                               text=True, timeout=TEST_TIMEOUT_S)
            self.assertEqual(r.returncode, 0, r.stderr[-4000:])


def envelope(audio, t0, t1, win=0.01):
    """Left-channel RMS in win-long windows over [t0, t1)."""
    out, t = [], t0
    while t < t1 - 1e-9:
        out.append(rms(seg(audio, t, t + win)[0::2]))
        t += win
    return out


class RenderFxSongTests(unittest.TestCase):
    """`deluge-engine render --fx-song` for a preset and for a Setup (offline, deterministic)."""

    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp(prefix="deluge-fx-song-"))
        make_fx_song_card(cls.tmp / "card")
        cls.card_args = ["--card", str(cls.tmp / "card"), "--card-cache", str(cls.tmp / "cache")]

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def run_engine(self, name, *args):
        out = self.tmp / f"{name}.wav"
        r = subprocess.run([str(engine_binary()), "render", *self.card_args, *args, "--out", str(out), "--audio",
                            "null"], capture_output=True, text=True, timeout=RENDER_TIMEOUT_S)
        self.assertEqual(r.returncode, 0, f"{name}: {r.stderr[-3000:]}")
        return out, r.stderr

    def preset(self, name, *extra):
        """One short C4 at 0 s, then 3 s of tail."""
        return self.run_engine(name, "--preset", SHORT, "--notes", "C4@0.0:0.1", "--lead-in", "0.1", "--tail", "3",
                               *extra)

    def test_a_preset_under_the_fx_song_rings_on_and_repeats(self):
        dry, err = self.preset("dry")
        self.assertNotIn("fx song", err)
        wet, err = self.preset("wet", "--fx-song", FX_SONG)
        self.assertRegex(err, r"render: fx song applied SONGS/FX SONG\.XML")
        again, _ = self.preset("wet-again", "--fx-song", FX_SONG)
        self.assertEqual(wet.read_bytes(), again.read_bytes(), "the same render under the FX song doesn't repeat")
        dry_a, wet_a = read_wav24(dry), read_wav24(wet)
        # The pluck is gone by 1 s alone; under the FX song its echoes and the reverb ring on.
        dry_tail, wet_tail = db(rms(seg(dry_a, 1.0, 2.5))), db(rms(seg(wet_a, 1.0, 2.5)))
        self.assertLess(dry_tail, -90, "the dry pluck has a tail of its own")
        self.assertGreater(wet_tail, -50, f"no Song FX tail: {wet_tail:.1f} dB")

    def test_the_song_delay_repeats_on_the_fx_songs_8th_note(self):
        """The song delay repeats every 8th note at the song's 100 BPM (0.3 s), not the blank song's 16th at 120
        (0.125 s) and not a 16th at 100 (0.15 s, the file's sync level read at the file's tick magnitude). Measured
        on the CC0 Kit's first row, a sample: no detuned unison or free-running LFO whose beating the envelope would
        pick up (GEN Short Sharp Dry's moved with the render's history)."""
        out, err = self.run_engine("echoes", "--setup", f"1={KIT}", "--notes", "C2@0.0:0.05", "--lead-in", "0.1",
                                   "--tail", "3", "--fx-song", FX_SONG)
        self.assertRegex(err, r"setup: fx song applied")
        # The level in dB, each 10 ms less its 0.21 s neighbourhood's mean: the echoes without the tail's decay, whose
        # trend would otherwise win every short lag.
        env = [db(e) for e in envelope(read_wav24(out), 0.1, 2.5)]
        hp = [env[i] - sum(env[max(0, i - 10):i + 11]) / len(env[max(0, i - 10):i + 11]) for i in range(len(env))]
        lag = _acf_peak(hp, 10, 50) * 0.01
        self.assertAlmostEqual(lag, 0.3, delta=0.02, msg=f"echoes every {lag:.3f} s")

    def setup_render(self, name, *extra):
        """GEN Sine Sub on channel 1: a note at 0.2 s and two from 5 s on, the WAV from the same sample timer as every
        other (a plain sine: a detuned unison or a free-running LFO would make renders with other histories differ)."""
        mid = self.tmp / "setup.mid"
        write_midi(mid, [(1, 60, 0.2, 0.1), (1, 64, 5.0, 0.3), (1, 67, 5.6, 0.3)])
        out, err = self.run_engine(name, "--setup", f"1={SINE}", "--midi", str(mid), "--lead-in", "0", "--duration",
                                   "7", "--start-sample", str(START_SAMPLE), *extra)
        return read_wav24(out), err

    def test_a_missing_fx_song_is_reported_and_the_setup_plays_under_the_blank_song(self):
        never, _ = self.setup_render("never-missing")
        missing, err = self.setup_render("missing", "--fx-song", "SONGS/NO SUCH SONG.XML")
        self.assertRegex(err, r"setup: fx song failed SONGS/NO SUCH SONG\.XML .*not found")
        self.assertRegex(err, r"setup: ch 1 loaded synth")
        worst, where = env_delta(never, missing, 0.0, 7.0)
        self.assertLess(worst, 0.5, f"{worst:.2f} dB at {where} s")

    def test_a_setup_keeps_its_bindings_when_only_the_fx_song_changes_and_none_is_the_blank_song(self):
        """The note at 0.2 s under the FX song; at 1 s the FX song goes (None); the notes from 5 s on play as they do
        in a render that never had one. The binding stays loaded through both changes, and a --setup-at keeps the FX
        song."""
        never, _ = self.setup_render("never")
        cleared, err = self.setup_render("cleared", "--fx-song", FX_SONG, "--setup-at", f"0.5:1={SINE}",
                                         "--fx-song-at", "1.0:")
        self.assertRegex(err, r"setup: fx song applied SONGS/FX SONG\.XML")
        self.assertRegex(err, r"setup-at: ch 1 unchanged")
        self.assertRegex(err, r"setup-at: fx song unchanged SONGS/FX SONG\.XML")
        self.assertRegex(err, r"setup-at: fx song none \(applied\)")
        self.assertNotRegex(err, r"setup-at: ch 1 loaded")
        # Under the FX song the note plays through its filters, compressor, reverb and echoes.
        under, without = db(rms(seg(cleared, 0.2, 1.0))), db(rms(seg(never, 0.2, 1.0)))
        self.assertGreater(abs(under - without), 3.0, f"{under:.1f} dB under the FX song, {without:.1f} dB without")
        worst, where = env_delta(never, cleared, 4.0, 7.0)
        self.assertLess(worst, 0.5, f"after None: {worst:.2f} dB at {where} s")

    def test_play_takes_the_fx_song_for_a_preset_and_for_a_setup(self):
        """`play` (real time, the null backend): the pluck's echoes ring on after it under the FX song."""
        for mode, args, prefix in (("preset", ["--preset", SHORT], "play"), ("setup", ["--setup", f"1={SHORT}"],
                                                                             "setup")):
            out = self.tmp / f"play-{mode}.wav"
            r = subprocess.run([str(engine_binary()), "play", *self.card_args, *args, "--fx-song", FX_SONG, "--notes",
                                "C4@0.0:0.1", "--lead-in", "0.2", "--tail", "1.5", "--capture", str(out), "--fifo",
                                "2048", "--audio", "null"], capture_output=True, text=True, timeout=RENDER_TIMEOUT_S)
            self.assertEqual(r.returncode, 0, r.stderr[-3000:])
            self.assertRegex(r.stderr, prefix + r": fx song applied SONGS/FX SONG\.XML")
            audio = read_wav24(out)
            tail = db(rms(seg(audio, len(audio) / 2 / SR - 1.0, len(audio) / 2 / SR - 0.5)))
            self.assertGreater(tail, -60, f"{mode}: no Song FX tail ({tail:.1f} dB)")

    def test_a_ringing_tail_goes_on_through_a_new_fx_song_with_the_same_reverb_model(self):
        """Spec §5.1: tails already ringing go on through the new FX. The pluck at 0.2 s rings in the FX song's reverb
        and delay; at 0.6 s the Setup changes to a song with the same reverb model and delay and a smaller room. Its
        tail goes on (the reverb and delay keep their buffers), as loud as under the first song give or take the
        room."""
        mid = self.tmp / "tail.mid"
        write_midi(mid, [(1, 60, 0.2, 0.1)])
        common = ["--setup", f"1={SHORT}", "--midi", str(mid), "--lead-in", "0", "--duration", "2",
                  "--start-sample", str(START_SAMPLE), "--fx-song", FX_SONG]
        stay, _ = self.run_engine("tail-stay", *common)
        moved, err = self.run_engine("tail-moved", *common, "--fx-song-at", f"0.6:{FX_SONG_2}")
        self.assertRegex(err, r"setup-at: fx song applied SONGS/FX SONG 2\.XML")
        stay_a, moved_a = read_wav24(stay), read_wav24(moved)
        before, after = db(rms(seg(stay_a, 0.62, 0.9))), db(rms(seg(moved_a, 0.62, 0.9)))
        self.assertGreater(before, -50, f"no tail under the first song ({before:.1f} dB)")
        self.assertGreater(after, before - 6.0, f"the tail stopped at the change: {after:.1f} dB, {before:.1f} without")
        # Nothing played under the blank song's defaults while the new song was read: just before the change both
        # renders are the same.
        worst, where = env_delta(stay_a, moved_a, 0.2, 0.6, win=0.02)
        self.assertLess(worst, 0.5, f"{worst:.2f} dB at {where} s")

    def test_a_freeze_after_an_fx_song_names_the_preset(self):
        """A single preset under an FX song: a freeze (the watchdog's HANG) names the preset as loaded, not the song."""
        r = subprocess.run([str(engine_binary()), "play", *self.card_args, "--preset", SINE, "--fx-song", FX_SONG,
                            "--seconds", "10", "--test-stall-at", "1", "--audio", "null"], capture_output=True,
                           text=True, timeout=RENDER_TIMEOUT_S)
        self.assertEqual(r.returncode, 70, r.stderr[-3000:])
        self.assertIn("play: fx song applied", r.stderr)
        self.assertIn("FREEZE_WITH_ERROR HANG", r.stderr)
        self.assertIn(f"loaded: {SINE}", r.stderr)

    def test_a_song_chorus_saved_on_its_depth_param_is_heard(self):
        """A held sine under the chorus song beats (its level moves with the chorus's sweep); under None it is steady.
        The chorus plays only because the song's gold-knob param (DEPTH) comes with it."""
        mid = self.tmp / "chorus.mid"
        write_midi(mid, [(1, 57, 0.1, 2.5)])
        common = ["--setup", f"1={SINE}", "--midi", str(mid), "--lead-in", "0", "--duration", "3",
                  "--start-sample", str(START_SAMPLE)]
        plain, _ = self.run_engine("chorus-none", *common)
        chorus, err = self.run_engine("chorus", *common, "--fx-song", "SONGS/CHORUS.XML")
        self.assertRegex(err, r"setup: fx song applied SONGS/CHORUS\.XML")

        def swing(audio):
            levels = [db(e) for e in envelope(read_wav24(audio), 0.6, 2.4, win=0.02)]
            return max(levels) - min(levels)

        steady, swept = swing(plain), swing(chorus)
        self.assertLess(steady, 1.0, f"the plain sine isn't steady: {steady:.2f} dB")
        self.assertGreater(swept, steady + 1.0, f"no chorus: {swept:.2f} dB of swing, {steady:.2f} dB without")
