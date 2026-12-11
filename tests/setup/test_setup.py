"""Setups (E11, spec §5): several presets at once, each on its own MIDI channel, and the audition instrument.

    DELUGE_ENGINE_BUILD=build/release python3 -m unittest tests/setup/test_setup.py

The checks are the Setup spike's (docs/setup-findings.md), on renders of `deluge-engine render --setup`. They compare
levels, not samples: a command shifts later note timing, and LFOs and oscillators start at other times in renders with
other histories (spec §5). In CI they run on CC0 content (firmware/pack/ and generated presets).

The same checks on the spike's factory Setup (two synths and a Kit on channel 10) run locally only, when
DELUGE_SETUP_FACTORY_IMAGE names a factory card image (~/source/delugemu-sd/deluge_sd.img). Renders go to a temporary
folder that is deleted afterwards: nothing from the factory card stays anywhere.
"""

import math
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))  # run as a script too: `tests` and `tools` import from the repo root
from tests.core.test_engine import CC0_TEST_KIT_XML, make_cc0_card_with_kit  # noqa: E402
from tests.helpers import build_dir  # noqa: E402

RENDER_TIMEOUT_S = 180
TEST_TIMEOUT_S = 300
SR = 44100

# Every render starts at this audio sample timer (0.5 s after boot, past any of these Setups' loads), so renders of
# Setups that take different times to load meet their notes at the same time since boot: free-running oscillators
# then beat alike (025 Soft Synth Organ's did not, 0.54 dB in its release, before this).
START_SAMPLE = 22050
LEVEL_DB = 0.5  # the ticket's tolerances
F0_CENTS = 3.0

# A sample-based synth whose sample the card lacks (CC0, generated here).
MISSING_SAMPLE_XML = """<?xml version="1.0" encoding="UTF-8"?>
<firmwareVersion>c1.3.0</firmwareVersion>
<sound>
\t<osc1>
\t\t<type>sample</type>
\t\t<fileName>SAMPLES/NO SUCH/SAMPLE.wav</fileName>
\t\t<loopMode>1</loopMode>
\t</osc1>
\t<osc2>
\t\t<type>sine</type>
\t</osc2>
\t<polyphonic>poly</polyphonic>
\t<mode>subtractive</mode>
\t<lpfMode>24dB</lpfMode>
\t<defaultParams>
\t\t<oscAVolume>0x7FFFFFFF</oscAVolume>
\t\t<oscBVolume>0x7FFFFFFF</oscBVolume>
\t\t<noiseVolume>0x80000000</noiseVolume>
\t\t<volume>0x3851EB64</volume>
\t\t<lpfFrequency>0x7FFFFFFF</lpfFrequency>
\t\t<lpfResonance>0x80000000</lpfResonance>
\t\t<hpfFrequency>0x80000000</hpfFrequency>
\t\t<envelope1>
\t\t\t<attack>0x80000000</attack>
\t\t\t<decay>0xE6666654</decay>
\t\t\t<sustain>0x7FFFFFFF</sustain>
\t\t\t<release>0x80000000</release>
\t\t</envelope1>
\t</defaultParams>
</sound>
"""


def engine_binary():
    return build_dir() / "deluge-engine"


# ---- MIDI files and WAVs


def varlen(n):
    out = [n & 0x7F]
    n >>= 7
    while n:
        out.insert(0, 0x80 | (n & 0x7F))
        n >>= 7
    return bytes(out)


def write_midi(path, notes):
    """notes: (channel 1-16, note, start s, length s[, velocity]). A format 0 file at 120 BPM, 480 ticks a beat."""
    events = []
    for n in notes:
        ch, note, start, length = n[:4]
        vel = n[4] if len(n) > 4 else 100
        events.append((start, 1, bytes([0x90 | (ch - 1), note, vel])))
        events.append((start + length, 0, bytes([0x80 | (ch - 1), note, 64])))
    events.sort(key=lambda e: (e[0], e[1]))
    track = bytearray(b"\x00\xff\x51\x03\x07\xa1\x20")  # tempo 500000 us a beat
    tick = 0
    for t, _, msg in events:
        at = round(t * 960)  # 480 ticks a beat, 2 beats a second
        track += varlen(at - tick) + msg
        tick = at
    track += b"\x00\xff\x2f\x00"
    Path(path).write_bytes(b"MThd" + struct.pack(">IHHH", 6, 0, 1, 480) + b"MTrk" + struct.pack(">I", len(track))
                          + bytes(track))


def read_wav24(path):
    """Interleaved L R floats in -1..1."""
    data = Path(path).read_bytes()
    assert data[:4] == b"RIFF" and data[8:12] == b"WAVE", path
    i = 12
    while i < len(data):
        tag, size = data[i:i + 4], struct.unpack_from("<I", data, i + 4)[0]
        if tag == b"data":
            raw = data[i + 8:i + 8 + size]
            return [int.from_bytes(raw[j:j + 3], "little", signed=True) / 8388608.0 for j in range(0, len(raw), 3)]
        i += 8 + size + (size & 1)
    raise AssertionError(f"no data chunk in {path}")


def db(x):
    return 20 * math.log10(x) if x > 0 else -999.0


def rms(xs):
    return math.sqrt(sum(x * x for x in xs) / len(xs)) if xs else 0.0


def seg(a, t0, t1):
    return a[2 * int(t0 * SR):2 * int(t1 * SR)]


def env_delta(a, b, t0, t1, win=0.05, floor=-60):
    """Largest level difference (dB) between a and b over win-long windows in [t0, t1) where either is above floor."""
    worst, where = 0.0, None
    t = t0
    while t < t1 - 1e-9:
        la, lb = db(rms(seg(a, t, t + win))), db(rms(seg(b, t, t + win)))
        if max(la, lb) > floor and abs(la - lb) > worst:
            worst, where = abs(la - lb), round(t, 3)
        t += win
    return worst, where


def _acf_peak(x, lo, hi):
    """Lag (fractional) of the autocorrelation's peak in [lo, hi], each lag's sum divided by its overlap (an undivided
    sum falls with the lag, which pulls the peak short), with parabolic interpolation."""
    n = len(x)
    r = {k: sum(x[i] * x[i + k] for i in range(n - k)) / (n - k) for k in range(lo - 1, hi + 2)}
    k = max(range(lo, hi + 1), key=lambda k: r[k])
    y0, y1, y2 = r[k - 1], r[k], r[k + 1]
    den = y0 - 2 * y1 + y2
    return k + (0.5 * (y0 - y2) / den if den else 0.0)


def f0(a, t0, expect_hz, dur=0.2):
    """Fundamental of the left channel over [t0, t0 + dur): the autocorrelation's peak near the expected period, then
    refined at the lag of as many periods as fit in half the window (the error shrinks by that many)."""
    x = seg(a, t0, t0 + dur)[0::2]
    m = sum(x) / len(x)
    x = [v - m for v in x]
    period = SR / expect_hz
    p1 = _acf_peak(x, int(period * 0.94), int(period * 1.06) + 1)
    periods = max(1, int(len(x) / 2 / p1))
    pm = _acf_peak(x, int(p1 * periods) - 2, int(p1 * periods) + 2)
    return SR * periods / pm


def cents(a, b):
    return 1200 * math.log2(a / b)


def goertzel(x, f):
    """Level of frequency f in x, Hann-windowed (amplitude scaled back up)."""
    n = len(x)
    w = 2 * math.cos(2 * math.pi * f / SR)
    s1 = s2 = 0.0
    for i, v in enumerate(x):
        v *= (1 - math.cos(2 * math.pi * i / (n - 1)))
        s1, s2 = v + w * s1 - s2, s1
    return math.sqrt(max(0.0, s1 * s1 + s2 * s2 - w * s1 * s2)) * 2 / n


def track(a, hz, t0, t1, win=0.1, hop=0.01):
    """Level (dBFS) of one frequency over time on the left channel: win-long windows every hop."""
    out = []
    t = t0
    while t < t1 - 1e-9:
        out.append((round(t, 3), db(goertzel(seg(a, t, t + win)[0::2], hz))))
        t += hop
    return out


def silences(a, t0, t1, win=0.001, floor=-60):
    """Runs of win-long windows below floor dBFS in [t0, t1)."""
    runs, start = [], None
    t = t0
    while t < t1 - 1e-9:
        quiet = db(rms(seg(a, t, t + win))) < floor
        if quiet and start is None:
            start = t
        if not quiet and start is not None:
            runs.append((round(start, 4), round(t, 4)))
            start = None
        t += win
    if start is not None:
        runs.append((round(start, 4), round(t1, 4)))
    return runs


def hz_of(note):
    return 440.0 * 2 ** ((note - 69) / 12)


# A CC0 Kit of pack/'s low mallet thuds (under 400 Hz), so its hits stay out of a held A6's band.
CC0_MALLET_KIT_XML = (CC0_TEST_KIT_XML.replace("SAMPLES/DRUMS/Clap/GEN Clap 1.wav", "SAMPLES/DRUMS/Other/GEN Mallet 3.wav")
                      .replace("SAMPLES/DRUMS/Ride/GEN Ride 1.wav", "SAMPLES/DRUMS/Other/GEN Mallet 1.wav")
                      .replace("<name>CLAP</name>", "<name>MALLET 3</name>")
                      .replace("<name>RIDE</name>", "<name>MALLET 1</name>"))


class SetupChecks:
    """The ticket's checks, on a card and three presets the subclass names."""

    CARD_ARGS = None  # set up in setUpClass
    SYNTH_1 = SYNTH_2 = KIT = SWAP_TO = AUDITION = None
    PULSE_KIT = None  # the audition test's beat: its first row's hits shouldn't reach the held note's band
    F0_NOTES = None  # (channel, note, start) of the synth notes whose f0 is compared
    HELD_NOTE = 93   # A6 on ch 1 across a swap or an audition: clear of the other sounds' partials
    SWAP_NOTES = (45, 52)  # ch 2's note held across the swap, and the next one: no partial near HELD_NOTE
    AUDITION_NOTE = 60

    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.mkdtemp(prefix="deluge-e11-")
        cls.card_args = cls.make_card(Path(cls.tmp))

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def render(self, name, setup, notes, duration, extra=()):
        mid = Path(self.tmp) / f"{name}.mid"
        out = Path(self.tmp) / f"{name}.wav"
        write_midi(mid, notes)
        cmd = [str(engine_binary()), "render", *self.card_args, "--setup", setup, "--midi", str(mid), "--out",
               str(out), "--lead-in", "0", "--duration", str(duration), "--start-sample", str(START_SAMPLE), "--audio",
               "null", *extra]
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=RENDER_TIMEOUT_S)
        self.assertEqual(r.returncode, 0, f"{name}: {r.stderr[-3000:]}")
        m = re.search(r"setup_overruns (\d+)", r.stderr)
        self.assertIsNotNone(m, r.stderr)
        return read_wav24(out), r.stderr, int(m[1])

    def setup(self, *bindings):
        return ",".join(f"{ch}={path}" for ch, path in bindings)

    # ---- Routing

    def test_each_channel_plays_its_preset_as_it_plays_alone(self):
        s1, s2, kit = (1, self.SYNTH_1), (2, self.SYNTH_2), (10, self.KIT)
        notes = {
            1: [(1, 45, 1.0, 1.0), (1, 52, 2.5, 0.5)],
            2: [(2, 63, 1.5, 1.0), (2, 70, 3.0, 0.5)],
            10: [(10, 36, 1.2, 0.05), (10, 37, 1.7, 0.05), (10, 36, 2.2, 0.05), (10, 37, 2.7, 0.05)],
        }
        everything = self.setup(s1, s2, kit)
        report = []
        for binding in (s1, s2, kit):
            ch = binding[0]
            alone, _, ov_a = self.render(f"alone{ch}", self.setup(binding), notes[ch], 4.5)
            together, log, ov_t = self.render(f"all{ch}", everything, notes[ch], 4.5)
            self.assertEqual((ov_a, ov_t), (0, 0), log)
            self.assertGreater(db(rms(seg(alone, 0.9, 4.0))), -50, f"ch {ch} made no sound alone")
            delta, at = env_delta(alone, together, 0.9, 4.5)
            report.append(f"ch {ch}: 50 ms envelope within {delta:.3f} dB (worst at {at} s)")
            self.assertLessEqual(delta, LEVEL_DB, "\n".join(report))
            for nch, note, start in self.F0_NOTES:
                if nch != ch:
                    continue
                fa, ft = f0(alone, start + 0.2, hz_of(note)), f0(together, start + 0.2, hz_of(note))
                report.append(f"  note {note}: f0 {fa:.2f} Hz alone, {ft:.2f} Hz with all bound "
                              f"({cents(ft, fa):+.2f} cents)")
                self.assertLessEqual(abs(cents(ft, fa)), F0_CENTS, "\n".join(report))
        print("\n".join(report))

    def test_notes_on_unbound_channels_change_nothing(self):
        everything = self.setup((1, self.SYNTH_1), (2, self.SYNTH_2), (10, self.KIT))
        quiet, _, _ = self.render("quiet", everything, [], 3.0)
        unbound, log, _ = self.render("unbound", everything,
                                      [(5, 60, 0.5, 0.5), (3, 48, 1.0, 0.5), (16, 72, 1.5, 0.5), (11, 36, 2.0, 0.1)],
                                      3.0)
        self.assertEqual(len(quiet), len(unbound))
        self.assertTrue(quiet == unbound, "notes on unbound channels changed the render")
        self.assertIn("peak_voices 0", log)

    # ---- Changing a binding

    def test_swap_leaves_the_held_note_alone_and_no_gap(self):
        base = self.setup((1, self.SYNTH_1), (2, self.SYNTH_2))
        swap = ["--setup-at", "2.0:" + self.setup((1, self.SYNTH_1), (2, self.SWAP_TO))]
        held = [(1, self.HELD_NOTE, 1.0, 3.0)]
        # ch 2 holds a note across the swap; the next note-on goes in as the swap returns (a command runs before the
        # MIDI at the same time).
        old, new = self.SWAP_NOTES
        ch2 = [(2, old, 1.0, 2.5), (2, new, 2.0, 1.5)]
        both, log, overruns = self.render("swap_both", base, held + ch2, 4.5, swap)
        only1, _, _ = self.render("swap_only1", base, held, 4.5)
        only2, log2, _ = self.render("swap_only2", base, ch2, 4.5, swap)
        self.assertEqual(overruns, 0, log)
        self.assertRegex(log, r"setup-at: ch 2 loaded")
        took = float(re.search(r"setup-at: at [\d.]+ s took ([\d.]+) ms virtual", log2)[1]) / 1000
        f1 = hz_of(self.HELD_NOTE)
        tb, t1 = track(both, f1, 1.5, 3.5), track(only1, f1, 1.5, 3.5)
        dev = max(abs(x[1] - y[1]) for x, y in zip(tb, t1))
        print(f"held ch 1 note ({f1:.0f} Hz) within {dev:.3f} dB of the render without the swap; swap took "
              f"{took * 1000:.1f} ms virtual")
        self.assertLessEqual(dev, LEVEL_DB)
        gaps = silences(only2, 2.0, 2.0 + took + 0.25)
        self.assertEqual(gaps, [], f"ch 2 went silent across the swap: {gaps}")

    # ---- Audition

    def test_audition_leaves_the_setup_alone_and_keeps_its_tail(self):
        base = self.setup((1, self.SYNTH_1), (10, self.PULSE_KIT))
        held = [(1, self.HELD_NOTE, 1.0, 4.5)]
        kicks = [(10, 36, 1.0 + 0.25 * k, 0.05) for k in range(20)]
        aud = ["--audition-at", f"2.0:{self.AUDITION_NOTE}:100:500:{self.AUDITION}"]
        ref, _, _ = self.render("aud_ref", base, held + kicks, 7.0)
        played, log, overruns = self.render("aud_played", base, held + kicks, 7.0, aud)
        alone, log_alone, _ = self.render("aud_alone", base, [], 7.0, aud)
        self.assertEqual(overruns, 0, log)
        self.assertRegex(log, r"audition: at 2\.0\d* s .* on ch 15: loaded")
        # The held note's level throughout, and every kick the audition doesn't sound over.
        f1 = hz_of(self.HELD_NOTE)
        ta, tb = track(ref, f1, 1.5, 5.4), track(played, f1, 1.5, 5.4)
        dev = max(abs(x[1] - y[1]) for x, y in zip(ta, tb))
        # Each kick's level over 65 ms from just before its note-on (a command shifts later notes by up to ~1 ms).
        worst_kick, kicks_compared = 0.0, 0
        for _, _, t, _ in kicks:
            la = db(rms(seg(ref, t - 0.005, t + 0.06)))
            lb = db(rms(seg(played, t - 0.005, t + 0.06)))
            if db(rms(seg(alone, t - 0.005, t + 0.06))) > la - 40:
                continue  # the audition sounds over this kick
            kicks_compared += 1
            worst_kick = max(worst_kick, abs(la - lb))
        print(f"audition: held note within {dev:.3f} dB, {kicks_compared} kicks' levels within {worst_kick:.3f} dB")
        self.assertLessEqual(dev, LEVEL_DB)
        self.assertGreaterEqual(kicks_compared, 8)
        self.assertLessEqual(worst_kick, LEVEL_DB)
        # Its own tail: it played, its note ended at 2.5 s, and it went only once its tail had died away.
        self.assertGreater(db(rms(seg(alone, 2.1, 2.5))), -50, "the audition made no sound")
        m = re.search(r"audition: removed from ch 15 at ([\d.]+) s", log_alone)
        self.assertIsNotNone(m, log_alone)
        removed = float(m[1])
        before = db(rms(seg(alone, removed - 0.02, removed)))
        print(f"audition removed at {removed:.3f} s, the 20 ms before at {before:.1f} dBFS")
        self.assertGreater(removed, 2.5)
        self.assertLess(before, -90, "the audition was removed before its tail had died away")
        windows = [db(rms(seg(alone, 2.5 + i * 0.001, 2.501 + i * 0.001))) for i in range(int((removed - 2.5) * 1000))]
        drops = [(round(2.5 + i * 0.001, 3), windows[i - 1], windows[i]) for i in range(1, len(windows))
                 if windows[i - 1] > -90 and windows[i] < windows[i - 1] - 20]
        self.assertEqual(drops, [], "the audition's tail was cut")

    # ---- Errors

    def test_a_missing_preset_fails_alone_and_the_others_play(self):
        notes = [(1, 45, 0.5, 1.0), (2, 60, 0.5, 1.0), (10, 36, 1.0, 0.05)]
        good = self.setup((1, self.SYNTH_1), (10, self.KIT))
        bad = self.setup((1, self.SYNTH_1), (2, "SYNTHS/NO SUCH PRESET.XML"), (10, self.KIT))
        ref, _, _ = self.render("missing_ref", good, notes, 3.0)
        got, log, _ = self.render("missing", bad, notes, 3.0)
        self.assertRegex(log, r"setup: ch 2 failed synth SYNTHS/NO SUCH PRESET\.XML .*preset not found")
        self.assertRegex(log, r"setup: ch 1 loaded")
        self.assertRegex(log, r"setup: ch 10 loaded kit")
        delta, at = env_delta(ref, got, 0.4, 3.0)
        self.assertLessEqual(delta, LEVEL_DB, f"worst at {at} s")
        self.assertGreater(db(rms(seg(got, 0.6, 1.4))), -50)


class PackSetupTests(SetupChecks, unittest.TestCase):
    """CI: firmware/pack/ synths (CC0, "Generated files") and a generated CC0 Kit of pack/ samples."""

    SYNTH_1 = "SYNTHS/GENERATIVE/GEN Sine Sub.XML"
    SYNTH_2 = "SYNTHS/GENERATIVE/GEN Dub Sub.XML"
    KIT = "KITS/TEST CC0 KIT.XML"
    PULSE_KIT = "KITS/TEST CC0 MALLETS.XML"
    SWAP_TO = "SYNTHS/GENERATIVE/GEN Melodica.XML"
    AUDITION = "SYNTHS/GENERATIVE/GEN Sine Sub.XML"
    AUDITION_NOTE = 48
    F0_NOTES = [(1, 45, 1.0), (1, 52, 2.5), (2, 63, 1.5), (2, 70, 3.0)]

    @classmethod
    def make_card(cls, tmp):
        card = tmp / "card"
        make_cc0_card_with_kit(card)
        (card / "SYNTHS" / "TEST" / "MISSING SAMPLE.XML").write_text(MISSING_SAMPLE_XML, encoding="utf-8")
        (card / "KITS" / "TEST CC0 MALLETS.XML").write_text(CC0_MALLET_KIT_XML, encoding="utf-8")
        return ["--card", str(card), "--card-cache", str(tmp / "cache")]

    def test_a_missing_sample_is_reported_and_the_preset_plays(self):
        setup = self.setup((1, self.SYNTH_1), (2, "SYNTHS/TEST/MISSING SAMPLE.XML"))
        got, log, _ = self.render("missing_sample", setup, [(2, 69, 0.5, 1.0)], 2.0)
        self.assertRegex(log, r"setup: ch 2 loaded synth SYNTHS/TEST/MISSING SAMPLE\.XML .*missing sample: "
                              r"SAMPLES/NO SUCH/SAMPLE\.wav")
        self.assertGreater(db(rms(seg(got, 0.6, 1.4))), -50, "its sine oscillator should still play")

    def test_play_setup_routes_channels_in_real_time(self):
        """`play --setup` on the live path (the pump, the null backend): ch 1 and ch 10 sound, ch 5 isn't bound."""
        mid, out = Path(self.tmp) / "play.mid", Path(self.tmp) / "play.wav"
        write_midi(mid, [(1, 69, 0.0, 0.4), (10, 36, 0.5, 0.05), (5, 60, 0.7, 0.2)])
        cmd = [str(engine_binary()), "play", *self.card_args, "--setup", self.setup((1, self.SYNTH_1), (10, self.KIT)),
               "--midi-file", str(mid), "--lead-in", "0.3", "--tail", "0.7", "--capture", str(out), "--fifo", "2048",
               "--audio", "null"]
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=RENDER_TIMEOUT_S)
        self.assertEqual(r.returncode, 0, r.stderr[-3000:])
        self.assertRegex(r.stderr, r"setup: ch 1 loaded synth")
        self.assertRegex(r.stderr, r"setup: ch 10 loaded kit")
        done = re.search(r"play: done .*underruns=(\d+) .*dma_overruns=(\d+) peak_voices=(\d+)", r.stderr)
        self.assertIsNotNone(done, r.stderr)
        self.assertEqual(done[2], "0", r.stderr)
        self.assertGreaterEqual(int(done[3]), 1, r.stderr)
        audio = read_wav24(out)
        # The synth note, then the Kit's first row on note 36 (the capture starts when the backend does).
        self.assertGreater(db(rms(seg(audio, 0.35, 0.7))), -50, r.stderr)
        self.assertGreater(max(abs(x) for x in seg(audio, 0.8, 0.95)), 10 ** (-40 / 20), r.stderr)

    def test_setup_option_errors(self):
        pack = str(Path(os.environ.get("DELUGE_FIRMWARE_DIR", ROOT / "firmware")) / "pack")
        out = str(Path(self.tmp) / "unused.wav")
        base = [str(engine_binary()), "render", "--card", pack, "--notes", "60", "--out", out]
        for args, why in (
            (["--setup", "17=SYNTHS/A.XML"], "outside 1-16"),
            (["--setup", "1=SYNTHS/A.XML,1=SYNTHS/B.XML"], "given twice"),
            (["--setup", "1="], "no preset path"),
            (["--setup", "SYNTHS/A.XML"], "expected CHANNEL=PATH"),
            (["--setup", "1=SYNTHS/A.XML", "--preset", "SYNTHS/A.XML"], "not both"),
            (["--setup-at", "1:1=SYNTHS/A.XML", "--preset", "SYNTHS/A.XML"], "need --setup"),
            (["--setup", "1=SYNTHS/A.XML", "--audition-at", "1:60:0:100:SYNTHS/A.XML"], "VELOCITY(1-127)"),
            (["--setup", "1=SYNTHS/A.XML", "--script", "/dev/null"], "--script takes no"),
        ):
            r = subprocess.run(base + args, capture_output=True, text=True, timeout=RENDER_TIMEOUT_S)
            self.assertEqual(r.returncode, 2, f"{args}: {r.stderr}")
            self.assertIn(why, r.stderr, args)


class EngineApiSetupTests(unittest.TestCase):
    """tests/setup/test_setup.cpp: two Setups queued back to back run one after the other through the pump's command
    queue; nothing re-enters a running change; the audition's channel; memory after the Setup is emptied."""

    def test_spec_parser(self):
        r = subprocess.run([str(build_dir() / "test_setup"), "--unit-pure"], capture_output=True, text=True,
                           timeout=RENDER_TIMEOUT_S)
        self.assertEqual(r.returncode, 0, r.stderr)

    def test_queue_reentry_audition_and_memory(self):
        with tempfile.TemporaryDirectory(prefix="deluge-e11-api-") as tmp:
            card = Path(tmp) / "card"
            make_cc0_card_with_kit(card)
            r = subprocess.run([str(build_dir() / "test_setup"), "--engine", str(card), tmp], capture_output=True,
                               text=True, timeout=TEST_TIMEOUT_S)
            self.assertEqual(r.returncode, 0, r.stderr[-4000:])
            print(r.stderr.strip().splitlines()[-2])


@unittest.skipUnless(os.environ.get("DELUGE_SETUP_FACTORY_IMAGE"), "local only: DELUGE_SETUP_FACTORY_IMAGE not set")
class FactorySetupTests(SetupChecks, unittest.TestCase):
    """The spike's factory Setup (docs/setup-findings.md): never in CI, and nothing it renders is kept."""

    SYNTH_1 = "SYNTHS/026 PW Organ.XML"
    SYNTH_2 = "SYNTHS/025 Soft Synth Organ.XML"
    KIT = "KITS/000 TR-808.XML"
    PULSE_KIT = KIT
    SWAP_TO = "SYNTHS/020 Soft Saw Lead.XML"
    AUDITION = "SYNTHS/131 Warm Strings.XML"
    SWAP_NOTES = (63, 64)  # the spike's: Soft Synth Organ at 45 sounds 220 Hz, whose 8th harmonic is A6
    # Soft Synth Organ's oscillators sound an octave up.
    F0_NOTES = [(1, 45, 1.0), (1, 52, 2.5), (2, 75, 1.5), (2, 82, 3.0)]

    @classmethod
    def make_card(cls, tmp):
        return ["--card-image", os.environ["DELUGE_SETUP_FACTORY_IMAGE"]]


if __name__ == "__main__":
    unittest.main()
