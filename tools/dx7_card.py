#!/usr/bin/env python3
"""Write the CC0 DX7 test card (E20): tests/fixtures/dx7-card/, a card folder of DX7 synths for Parity.

    python3 tools/dx7_card.py            (re)write the card's presets and LICENSES.md
    python3 tools/dx7_card.py --check    exit 1 if a file differs from what this would write, or isn't one it writes

No factory synth and no pack/ synth uses the DX7 oscillator, so the DX7 engine had nothing to judge it. These presets
are made here, field by field, from operator settings chosen for this repo (no third-party DX7 patch data, nothing
from the factory card), and released under CC0 1.0. Between them they cover algorithms 1, 2, 4, 5, 7 and 32, operator
feedback, ratio and fixed-frequency operators, the three engine modes (auto, modern, vintage), velocity and keyboard
scaling, the pitch envelope and the LFO.

A preset's `dx7patch` is the DX7's 156-byte single-voice layout (as the firmware's DxPatch::params holds it): six
operators of 21 bytes, operator 6 first, then 30 global bytes. Its <sound> around the oscillator is what the firmware
sets up for a new DX7 synth (Sound::setupAsBlankSynth with is_dx): oscillator B off, the filter open, no patch cables
(velocity goes to the DX7 engine), and the amplitude envelope fully open, so the operators' envelopes shape the
sound.
"""

import argparse
import sys
from dataclasses import dataclass, field, replace
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CARD = ROOT / "tests" / "fixtures" / "dx7-card"
FOLDER = "SYNTHS/DX7"


@dataclass
class Op:
    """One operator, in the DX7's own ranges (0..99 unless noted)."""
    level: int  # output level
    coarse: int = 1  # ratio mode: 0 = 0.5, 1..31 = the ratio; fixed mode: 10^(coarse & 3) Hz
    fine: int = 0
    detune: int = 7  # 0..14, 7 = none
    fixed: bool = False
    rates: tuple = (99, 99, 99, 99)
    levels: tuple = (99, 99, 99, 0)
    break_point: int = 39  # C3
    left_depth: int = 0
    right_depth: int = 0
    left_curve: int = 0  # 0..3: -lin, -exp, +exp, +lin
    right_curve: int = 0
    rate_scaling: int = 0  # 0..7
    amp_mod_sens: int = 0  # 0..3
    velocity_sens: int = 2  # 0..7

    def bytes(self):
        return [*self.rates, *self.levels, self.break_point, self.left_depth, self.right_depth, self.left_curve,
                self.right_curve, self.rate_scaling, self.amp_mod_sens, self.velocity_sens, self.level,
                1 if self.fixed else 0, self.coarse, self.fine, self.detune]


@dataclass
class Patch:
    name: str  # the preset's file name, without .XML
    voice_name: str  # the DX7's 10-character voice name
    algorithm: int  # 1..32, as the DX7 numbers them
    ops: list  # operators 1..6
    about: str
    feedback: int = 0  # 0..7
    osc_key_sync: bool = True
    lfo_speed: int = 35
    lfo_delay: int = 0
    lfo_pitch_depth: int = 0
    lfo_amp_depth: int = 0
    lfo_key_sync: bool = True
    lfo_wave: int = 4  # 0 triangle, 1 saw down, 2 saw up, 3 square, 4 sine, 5 sample and hold
    pitch_mod_sens: int = 0  # 0..7
    transpose: int = 24  # 24 = no transposition
    pitch_rates: tuple = (99, 99, 99, 99)
    pitch_levels: tuple = (50, 50, 50, 50)  # 50 = no pitch change
    engine_mode: int = 0  # 0 auto, 1 modern, 2 vintage (written only when not 0, as the firmware does)
    extra: dict = field(default_factory=dict)

    def params(self):
        assert len(self.ops) == 6 and 1 <= self.algorithm <= 32 and len(self.voice_name) <= 10
        out = []
        for op in reversed(self.ops):  # operator 6 first
            out += op.bytes()
        name = self.voice_name.ljust(10)
        out += [*self.pitch_rates, *self.pitch_levels, self.algorithm - 1, self.feedback, int(self.osc_key_sync),
                self.lfo_speed, self.lfo_delay, self.lfo_pitch_depth, self.lfo_amp_depth, int(self.lfo_key_sync),
                self.lfo_wave, self.pitch_mod_sens, self.transpose, *(ord(c) for c in name), 0b111111]
        assert len(out) == 156, len(out)
        assert all(0 <= b <= 127 for b in out)
        return bytes(out)


OFF = Op(level=0)

PATCHES = [
    Patch("DX7 Stack Bass", "STACK BASS", 1, about="algorithm 1: two carriers, a three-deep stack with feedback",
          feedback=5, ops=[
              Op(99, coarse=1, rates=(99, 45, 30, 70), levels=(99, 86, 70, 0), velocity_sens=3),
              Op(80, coarse=1, rates=(99, 55, 40, 70), levels=(99, 60, 40, 0), velocity_sens=5),
              Op(88, coarse=0, rates=(99, 50, 35, 70), levels=(99, 80, 60, 0)),
              Op(72, coarse=1, rates=(99, 60, 45, 70), levels=(99, 55, 30, 0)),
              Op(60, coarse=2, rates=(99, 65, 50, 70), levels=(99, 50, 25, 0)),
              Op(56, coarse=1, rates=(99, 70, 50, 70), levels=(99, 45, 20, 0)),
          ]),
    Patch("DX7 Tine Keys", "TINE KEYS", 5, about="algorithm 5: three two-operator pairs, a bright ratio-9 attack",
          feedback=4, ops=[
              Op(99, coarse=1, rates=(99, 38, 25, 55), levels=(99, 80, 0, 0), velocity_sens=4),
              Op(62, coarse=9, rates=(99, 72, 40, 60), levels=(99, 30, 0, 0), velocity_sens=6),
              Op(93, coarse=1, detune=5, rates=(99, 36, 24, 55), levels=(99, 78, 0, 0), velocity_sens=3),
              Op(70, coarse=1, rates=(99, 50, 30, 60), levels=(99, 60, 0, 0)),
              Op(86, coarse=1, detune=9, rates=(99, 34, 22, 55), levels=(99, 76, 0, 0), right_depth=30,
                 right_curve=1),
              Op(48, coarse=1, rates=(99, 45, 30, 60), levels=(99, 55, 0, 0)),
          ]),
    Patch("DX7 Drawbar", "DRAWBAR", 32, about="algorithm 32: six sine carriers (0.5, 1, 2, 3, 4 and 8), no feedback",
          ops=[
              Op(92, coarse=0, rates=(99, 99, 99, 75), levels=(99, 99, 99, 0), velocity_sens=0),
              Op(99, coarse=1, rates=(99, 99, 99, 75), levels=(99, 99, 99, 0), velocity_sens=0),
              Op(90, coarse=2, rates=(99, 99, 99, 75), levels=(99, 99, 99, 0), velocity_sens=0),
              Op(86, coarse=3, rates=(99, 99, 99, 75), levels=(99, 99, 99, 0), velocity_sens=0),
              Op(80, coarse=4, rates=(99, 99, 99, 75), levels=(99, 99, 99, 0), velocity_sens=0),
              Op(72, coarse=8, rates=(99, 99, 99, 75), levels=(99, 99, 99, 0), velocity_sens=0),
          ]),
    Patch("DX7 Feedback Lead", "FB LEAD", 7, about="algorithm 7: full feedback on operator 6, a delayed sine LFO on "
          "pitch, a short pitch-envelope dip", feedback=7, lfo_speed=33, lfo_delay=40, lfo_pitch_depth=10,
          pitch_mod_sens=3, pitch_rates=(80, 70, 99, 60), pitch_levels=(44, 50, 50, 50), ops=[
              Op(99, coarse=1, rates=(85, 40, 40, 65), levels=(99, 92, 88, 0), rate_scaling=2),
              Op(74, coarse=1, rates=(80, 45, 40, 65), levels=(99, 85, 80, 0)),
              Op(94, coarse=2, detune=8, rates=(85, 40, 40, 65), levels=(99, 92, 88, 0)),
              Op(66, coarse=3, rates=(80, 50, 40, 65), levels=(99, 80, 70, 0)),
              Op(58, coarse=1, rates=(80, 50, 40, 65), levels=(99, 80, 70, 0)),
              Op(70, coarse=1, rates=(80, 50, 40, 65), levels=(99, 85, 75, 0)),
          ]),
    Patch("DX7 Vintage Bell", "VTG BELL", 4, about="algorithm 4 with feedback on the vintage engine (EngineMkI, the "
          "only one that runs algorithm 4's feedback loop), inharmonic ratios, long decays", feedback=6,
          engine_mode=2, ops=[
              Op(99, coarse=1, rates=(99, 28, 20, 35), levels=(99, 60, 0, 0)),
              Op(68, coarse=3, fine=50, rates=(99, 30, 22, 35), levels=(99, 50, 0, 0)),
              Op(90, coarse=2, detune=10, rates=(99, 30, 20, 35), levels=(99, 55, 0, 0)),
              Op(64, coarse=5, fine=41, rates=(99, 40, 25, 35), levels=(99, 45, 0, 0)),
              Op(55, coarse=1, fine=20, rates=(99, 45, 30, 35), levels=(99, 40, 0, 0)),
              Op(50, coarse=7, rates=(99, 50, 30, 35), levels=(99, 40, 0, 0)),
          ]),
    Patch("DX7 Fixed Pluck", "FIXED PLCK", 2, about="algorithm 2 on the modern engine, set explicitly: a "
          "fixed-frequency modulator, keyboard rate and level scaling, free-running operator phases (no key sync)",
          feedback=3, engine_mode=1, osc_key_sync=False, ops=[
              Op(99, coarse=1, rates=(99, 60, 35, 60), levels=(99, 70, 0, 0), rate_scaling=4, left_depth=20,
                 left_curve=3, velocity_sens=5),
              Op(78, coarse=2, fixed=True, fine=30, rates=(99, 75, 45, 60), levels=(99, 40, 0, 0)),
              Op(92, coarse=2, rates=(99, 55, 35, 60), levels=(99, 65, 0, 0), rate_scaling=3),
              Op(66, coarse=1, rates=(99, 65, 45, 60), levels=(99, 45, 0, 0)),
              Op(60, coarse=4, rates=(99, 70, 50, 60), levels=(99, 35, 0, 0)),
              OFF,
          ]),
]

XML = """<?xml version="1.0" encoding="UTF-8"?>
<firmwareVersion>c1.3.0</firmwareVersion>
<sound>
	<osc1 type="dx7" dx7patch="{patch}"{mode} />
	<osc2>
		<type>square</type>
		<transpose>0</transpose>
		<cents>0</cents>
	</osc2>
	<polyphonic>poly</polyphonic>
	<mode>subtractive</mode>
	<transpose>0</transpose>
	<lpfMode>24dB</lpfMode>
	<defaultParams>
		<portamento>0x80000000</portamento>
		<oscAVolume>0x7FFFFFFF</oscAVolume>
		<oscBVolume>0x80000000</oscBVolume>
		<noiseVolume>0x80000000</noiseVolume>
		<volume>0x3851EB64</volume>
		<pan>0x00000000</pan>
		<lpfFrequency>0x7FFFFFFF</lpfFrequency>
		<lpfResonance>0x80000000</lpfResonance>
		<hpfFrequency>0x80000000</hpfFrequency>
		<envelope1>
			<attack>0x80000000</attack>
			<decay>0xE6666654</decay>
			<sustain>0x7FFFFFFF</sustain>
			<release>0x7FFFFFFF</release>
		</envelope1>
		<envelope2>
			<attack>0x80000000</attack>
			<decay>0xE6666654</decay>
			<sustain>0x7FFFFFFF</sustain>
			<release>0x0A3D708B</release>
		</envelope2>
		<delayFeedback>0x80000000</delayFeedback>
		<reverbAmount>0x80000000</reverbAmount>
	</defaultParams>
</sound>
"""

LICENSES = """# DX7 test card: origin and licence

Every file here is written by `tools/dx7_card.py` from settings in that script, made for this repo (E20): no
third-party DX7 patch data and nothing from Synthstrom Audible's factory card. They are released under
[CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/). Re-run the script after changing a preset;
`python3 tools/dx7_card.py --check` reports a file that differs.

| File | What it is |
|---|---|
{rows}
"""


# ---- A CC0 .syx bank (E54): the voices above packed as a DX7 32-voice bulk dump, for the editor's bank tests.

def bulk_voice(patch):
    """The voice as a bank holds it (the DX7's 128-byte packed voice), packed as the firmware's
    DX7Cartridge::packProgram packs DxPatch::params."""
    p = patch.params()
    out = bytearray(128)
    for op in range(6):
        s, d = p[op * 21:op * 21 + 21], op * 17
        out[d:d + 11] = s[0:11]
        out[d + 11] = (s[11] & 0x03) | ((s[12] & 0x03) << 2)
        out[d + 12] = (s[13] & 0x07) | ((s[20] & 0x0F) << 3)
        out[d + 13] = (s[14] & 0x03) | ((s[15] & 0x07) << 2)
        out[d + 14] = s[16]
        out[d + 15] = (s[17] & 0x01) | ((s[18] & 0x1F) << 1)
        out[d + 16] = s[19]
    out[102:111] = p[126:135]  # pitch envelope, algorithm
    out[111] = (p[135] & 0x07) | ((p[136] & 0x01) << 3)
    out[112:116] = p[137:141]  # LFO
    out[116] = (p[141] & 0x01) | ((p[142] & 0x07) << 1) | ((p[143] & 0x07) << 4)
    out[117] = p[144]
    out[118:128] = p[145:155]
    return bytes(out)


def bank_patches():
    """32 CC0 voices: the six presets, then 26 of their variations (another algorithm and feedback each), named
    CC0 V07 to CC0 V32."""
    out = list(PATCHES)
    for k in range(len(PATCHES), 32):
        base = PATCHES[k % len(PATCHES)]
        out.append(replace(base, name=f"CC0 VOICE {k + 1}", voice_name=f"CC0 V{k + 1:02}",
                           algorithm=k % 32 + 1, feedback=k % 8))
    return out


def bank_syx(patches=None):
    """A DX7 32-voice bulk dump (4104 bytes: the header, 32 packed voices, the checksum, F7)."""
    patches = bank_patches() if patches is None else patches
    assert len(patches) == 32
    data = b"".join(bulk_voice(p) for p in patches)
    return bytes([0xF0, 0x43, 0x00, 0x09, 0x20, 0x00]) + data + bytes([(-sum(data)) & 0x7F, 0xF7])


def xml(patch):
    mode = f' dx7enginemode="{patch.engine_mode}"' if patch.engine_mode else ""
    return XML.format(patch=patch.params().hex().upper(), mode=mode)


def files():
    out = {f"{FOLDER}/{p.name}.XML": xml(p) for p in PATCHES}
    rows = "\n".join(f"| `{FOLDER}/{p.name}.XML` | {p.about[0].upper() + p.about[1:]} |" for p in PATCHES)
    out["LICENSES.md"] = LICENSES.format(rows=rows)
    return out


def check(card=CARD):
    """The differences between `card` and what this writes: a list of messages (empty when it matches)."""
    want = files()
    problems = [f"{path}: differs from what tools/dx7_card.py writes" for path, text in want.items()
                if not (card / path).is_file() or (card / path).read_text() != text]
    have = {p.relative_to(card).as_posix() for p in card.rglob("*") if p.is_file()}
    problems += [f"{path}: not written by tools/dx7_card.py" for path in sorted(have - set(want))]
    return problems


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--check", action="store_true")
    args = p.parse_args(argv)
    if args.check:
        problems = check()
        for line in problems:
            print(line)
        return 1 if problems else 0
    for path, text in files().items():
        (CARD / path).parent.mkdir(parents=True, exist_ok=True)
        (CARD / path).write_text(text)
    print(f"wrote {len(files())} files in {CARD.relative_to(ROOT)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
