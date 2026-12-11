"""The DX7 operator kernel's host port (E20, engine/platform/host_fm_kernel.c) against the firmware's assembly.

`test_fm_kernel --unit` checks values worked out by hand. This file reads dsp/dx/neon_fm_kernel.s a second time, in
Python, one NEON instruction per step with float32 rounding after each (a product or sum of two float32 values is exact
in a double, so rounding the double once gives the float32 result), and holds the binary's `--dump` output to it
sample for sample.

    DELUGE_ENGINE_BUILD=build/release python3 -m unittest tests/platform/test_fm_kernel.py
"""

import struct
import subprocess
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))  # run as a script too: `tests` and `tools` import from the repo root
from tests.helpers import build_dir  # noqa: E402

TIMEOUT_S = 60

# neon_fm_kernel_const: the polynomial's coefficients, as the assembler stores them (float32).
C0, C1, C2, C3 = -0.01880853017455781, 0.25215252666796095, -1.2333439964934032, 1.0


def f32(x):
    return struct.unpack("<f", struct.pack("<f", x))[0]


def s32(x):
    x &= 0xFFFFFFFF
    return x - (1 << 32) if x & 0x80000000 else x


def vcvt_s32_f32_q24(y):
    """vcvt.s32.f32 #24: scale by 2^24, round toward zero, saturate."""
    s = y * 16777216.0
    if s >= 2147483647:
        return 2147483647
    if s <= -2147483648:
        return -2147483648
    return int(s)


def kernel(inp, busin, n, phase0, freq, gain1, dgain):
    c0, c1, c2, c3 = (f32(c) for c in (C0, C1, C2, C3))
    gains = [f32(s32(gain1 + dgain * j) / 16777216.0) for j in range(4)]  # vmla.i32 then vcvt.f32.s32 #24
    step = f32(dgain / 4194304.0)  # vcvt.f32.s32 #22 of dgain: four samples' worth
    out = []
    for i in range(n):
        if i and i % 4 == 0:
            gains = [f32(g + step) for g in gains]  # vadd.f32, one group of four after another
        x = (inp[i] + phase0 + i * freq) & 0xFFFFFFFF  # vadd.i32
        sign = -1 if x & 0x800000 else 0  # vtst.32 against 0x800000
        t = f32(((x & 0x7FFFFF) - 0x400000) / 4194304.0)  # vand, vsub.i32, vcvt.f32.s32 #22
        t2 = f32(t * t)
        p = f32(c1 + f32(t2 * c0))  # vmla.f32 is a multiply, rounded, then an add
        p = f32(c2 + f32(t2 * p))
        p = f32(c3 + f32(t2 * p))
        y = f32(p * gains[i % 4])
        out.append(s32((vcvt_s32_f32_q24(y) ^ sign) + busin[i]))  # veor, vadd.i32
    return out


def binary():
    return build_dir() / "test_fm_kernel"


def run(*args):
    return subprocess.run([str(binary()), *args], capture_output=True, text=True, timeout=TIMEOUT_S)


def parse_dump(text):
    cases, lines = [], text.splitlines()
    i = 0
    while i < len(lines):
        head = lines[i].split()
        assert head[0] == "case", lines[i]
        name, (n, phase0, freq, gain1, dgain) = head[1], map(int, head[2:])
        rows = [tuple(map(int, line.split())) for line in lines[i + 1:i + 1 + n]]
        cases.append((name, n, phase0, freq, gain1, dgain, rows))
        i += 1 + n
    return cases


class FmKernelTests(unittest.TestCase):
    def test_hand_worked_values(self):
        r = run("--unit")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)

    def test_the_python_reading_agrees_with_the_hand_worked_quarter_turn(self):
        # The same numbers test_fm_kernel --unit works out by hand (testQuarterTurnSteps).
        self.assertEqual(kernel([0] * 4, [0] * 4, 4, 0x400000, 0x400000, 1 << 24, 0),
                         [1 << 24, -2, -(1 << 24) - 1, 1])

    def test_every_sample_matches_the_assembly_read_in_python(self):
        r = run("--dump")
        self.assertEqual(r.returncode, 0, r.stderr)
        cases = parse_dump(r.stdout)
        self.assertEqual(len(cases), 8)
        for name, n, phase0, freq, gain1, dgain, rows in cases:
            inp = [row[0] for row in rows]
            bus = [row[1] for row in rows]
            got = [row[2] for row in rows]
            want = kernel(inp, bus, n, phase0, freq, gain1, dgain)
            diffs = [i for i in range(n) if got[i] != want[i]]
            self.assertFalse(diffs, f"{name}: {len(diffs)} of {n} samples differ, first at {diffs[:1]}: "
                                    f"got {[got[i] for i in diffs[:3]]}, want {[want[i] for i in diffs[:3]]}")
            self.assertTrue(any(v != b for v, b in zip(got, bus)), f"{name}: the kernel added nothing")


if __name__ == "__main__":
    unittest.main()
