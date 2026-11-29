"""Signal helpers for the Parity metrics, in pure Python (no numpy, as the firmware's wav_levels.py): an FFT, a Hann
window, prefix sums of power for O(1) window energies, and dB."""

import cmath
import itertools
import math

RATE = 44100
FULL_SCALE = float(1 << 23)  # a 24-bit sample's full scale: samples are scaled to [-1, 1) by this
FLOOR_DB = -150.0  # the dB of zero power


def db_power(p):
    """10·log10 of a power (mean square, full scale = 1), floored at FLOOR_DB."""
    return 10.0 * math.log10(p) if p > 1e-15 else FLOOR_DB


_TWIDDLES = {}
_REVERSE = {}


def _plan(n):
    if n not in _TWIDDLES:
        if n & (n - 1) or n < 2:
            raise ValueError(f"FFT size {n} is not a power of 2")
        _TWIDDLES[n] = [cmath.exp(-2j * math.pi * k / n) for k in range(n // 2)]
        bits = n.bit_length() - 1
        _REVERSE[n] = [int(format(i, f"0{bits}b")[::-1], 2) for i in range(n)]
    return _TWIDDLES[n], _REVERSE[n]


def fft(x):
    """The DFT of the complex (or real) sequence `x`, whose length is a power of 2. Iterative radix 2."""
    n = len(x)
    tw, rev = _plan(n)
    a = [complex(x[i]) for i in rev]
    size = 2
    while size <= n:
        half = size // 2
        step = n // size
        ws = tw[::step][:half]
        for start in range(0, n, size):
            lo = a[start:start + half]
            hi = [w * v for w, v in zip(ws, a[start + half:start + size])]
            a[start:start + half] = [p + q for p, q in zip(lo, hi)]
            a[start + half:start + size] = [p - q for p, q in zip(lo, hi)]
        size *= 2
    return a


def hann(n):
    """A periodic Hann window of length n."""
    return [0.5 - 0.5 * math.cos(2.0 * math.pi * i / n) for i in range(n)]


def prefix_power(left, right):
    """Prefix sums of each channel's square: (PL, PR), each len(left) + 1 long. A window [a, b)'s energy is
    PL[b] - PL[a]."""
    return (list(itertools.accumulate((v * v for v in left), initial=0.0)),
            list(itertools.accumulate((v * v for v in right), initial=0.0)))


def stereo_fft_powers(z):
    """From the FFT `z` of left + 1j·right (both real), the summed power |L_k|² + |R_k|² and the left channel's
    complex bin L_k, for k = 0 .. n/2."""
    n = len(z)
    power, left = [], []
    for k in range(n // 2 + 1):
        a = z[k]
        b = z[-k].conjugate() if k else z[0].conjugate()
        power.append((abs(a) ** 2 + abs(b) ** 2) / 2.0)
        left.append((a + b) / 2.0)
    return power, left
