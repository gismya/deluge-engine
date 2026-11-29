"""WAV files in the Engine's format: 44.1 kHz stereo 24-bit PCM, the top 24 bits of the firmware's 32-bit SSI words
(engine/core/wav.cpp). The Reference's S32LE dump is written the same way, so both sides of a pair compare like for
like."""

import array
import sys
import wave

RATE = 44100


def s32_to_24(pcm):
    """S32LE stereo bytes to packed 24-bit little-endian bytes: each sample's top 3 bytes."""
    if len(pcm) % 4:
        raise ValueError("S32LE data must be whole samples")
    mv = memoryview(pcm)
    out = bytearray(len(pcm) // 4 * 3)
    out[0::3] = mv[1::4]
    out[1::3] = mv[2::4]
    out[2::3] = mv[3::4]
    return bytes(out)


def write_s32_as_24(path, pcm):
    with wave.open(str(path), "wb") as w:
        w.setnchannels(2)
        w.setsampwidth(3)
        w.setframerate(RATE)
        w.writeframes(s32_to_24(pcm))


def read_24(path):
    """(rate, interleaved stereo samples as ints scaled to 24 bits) of a 24-bit WAV."""
    with wave.open(str(path), "rb") as w:
        if w.getsampwidth() != 3 or w.getnchannels() != 2:
            raise ValueError(f"{path}: not stereo 24-bit")
        rate, raw = w.getframerate(), w.readframes(w.getnframes())
    padded = bytearray(len(raw) // 3 * 4)
    padded[1::4] = raw[0::3]
    padded[2::4] = raw[1::3]
    padded[3::4] = raw[2::3]
    samples = array.array("i")
    samples.frombytes(bytes(padded))
    if sys.byteorder != "little":
        samples.byteswap()
    return rate, [s >> 8 for s in samples]
