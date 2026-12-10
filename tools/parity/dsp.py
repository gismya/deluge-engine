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
    """The DFT of the complex (or real) sequence `x`, whose length is a power of 2. Iterative radix 2.

    Each stage's butterflies are looped over by block where blocks are few (late stages) and by position in the block
    where they are (early stages), so no stage loops more than about sqrt(n) times in Python. Every output is the same
    operations on the same values either way (w * v, then p + q and p - q), so the result is the same to the bit."""
    n = len(x)
    tw, rev = _plan(n)
    a = [complex(x[i]) for i in rev]
    size = 2
    while size <= n:
        half = size // 2
        step = n // size
        ws = tw[::step][:half]
        if n // size > half:
            for j, w in enumerate(ws):  # the j-th butterfly of every block at once
                lo = a[j::size]
                hi = [w * v for v in a[j + half::size]]
                a[j::size] = [p + q for p, q in zip(lo, hi)]
                a[j + half::size] = [p - q for p, q in zip(lo, hi)]
        else:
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
    a = z[:n // 2 + 1]
    b = [z[0].conjugate()] + [v.conjugate() for v in z[:n // 2 - 1:-1]]  # b[k] = conj(z[-k]), conj(z[0]) at k = 0
    power = [(abs(p) ** 2 + abs(q) ** 2) / 2.0 for p, q in zip(a, b)]
    left = [(p + q) / 2.0 for p, q in zip(a, b)]
    return power, left


def prefix_rotated(left, right, span):
    """Prefix sums of each sample's summed power l² + r² times exp(2πi·m/span): with prefix_power's, they give the
    energy under a Hann of length `span` at any start in O(1) (hann_energy)."""
    rot = [cmath.exp(2j * math.pi * m / span) for m in range(span)]
    out = [0j] * (len(left) + 1)
    acc = 0j
    for m, (l, r) in enumerate(zip(left, right)):
        acc += (l * l + r * r) * rot[m % span]
        out[m + 1] = acc
    return out


def hann_energy(pl, pr, rotated, a, span, lo, hi):
    """(Σ w(k)·(l² + r²)(a + k) / 2, Σ w(k)) over the k with a + k in [lo, hi), for the Hann w(k) = 0.5 − 0.5·cos(2πk/
    span), k = 0 .. span−1: the weighted energy and the weight it had, so a window clipped at a segment's edge (or the
    render's) is still a mean."""
    lo, hi = max(a, lo), min(a + span, hi)
    if hi <= lo:
        return 0.0, 0.0
    turn = cmath.exp(-2j * math.pi * (a % span) / span)
    plain = (pl[hi] - pl[lo]) + (pr[hi] - pr[lo])
    turned = ((rotated[hi] - rotated[lo]) * turn).real
    if hi - lo == span:
        weight = span / 2.0
    else:
        weight = sum(0.5 - 0.5 * math.cos(2.0 * math.pi * (m - a) / span) for m in range(lo, hi))
    return (0.5 * plain - 0.5 * turned) / 2.0, weight
