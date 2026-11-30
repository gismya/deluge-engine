#!/usr/bin/env python3
"""Opt-in stress test for the Piece render's byte-repeatability (E22, spec §6.2): `render --piece` of the same request
many times, some at once (so the renders load the machine and each other), each against the first run's bytes.

    python3 tools/piece_stress.py --build build/release --runs 50 --jobs 3
    python3 tools/piece_stress.py --build build/asan --runs 50 --jobs 3 --hogs 2

A run whose WAV or JSON differs from the reference keeps both pairs in --keep and prints the first differing frame. Every
run has a timeout. The request is tests/piece/test_piece.py's (the CC0 pack/ card). Not part of tools/check.py: it
takes minutes. Exit status 0 when every run matched, 1 otherwise.
"""

import argparse
import concurrent.futures
import importlib.util
import multiprocessing
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
WAV_HEADER_BYTES = 44  # the canonical RIFF/fmt/data header `render --piece` writes (engine/core/wav.cpp)
FRAME_BYTES = 6  # 24-bit stereo: 3 bytes a sample, 2 channels
RENDER_TIMEOUT_S = 600


def load_piece_test():
    spec = importlib.util.spec_from_file_location("test_piece", ROOT / "tests/piece/test_piece.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def render(tp, engine, cache, out, length):
    cmd = [str(engine), "render", "--piece", "--card", str(tp.PACK), "--card-cache", str(cache), "--genre", tp.GENRE,
           "--seed", str(tp.SEED), "--length", str(length), "--audio", "null", *tp.pick_args(tp.PICKS),
           "--out", str(out)]
    started = time.monotonic()
    r = subprocess.run(cmd, capture_output=True, text=True, timeout=RENDER_TIMEOUT_S)
    return r, time.monotonic() - started


def first_difference(a, b):
    """The first differing frame of two 24-bit stereo WAVs (WAV_HEADER_BYTES headers), or None."""
    if a[:WAV_HEADER_BYTES] != b[:WAV_HEADER_BYTES]:
        return "header"
    for i in range(WAV_HEADER_BYTES, min(len(a), len(b))):
        if a[i] != b[i]:
            frame = (i - WAV_HEADER_BYTES) // FRAME_BYTES
            return f"frame {frame} ({frame / 44100:.4f} s)"
    return None if len(a) == len(b) else "length"


def hog(stop):
    x = 0
    while not stop.is_set():
        x = (x * 1103515245 + 12345) & 0xFFFFFFFF


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--build", default=str(ROOT / "build/release"))
    ap.add_argument("--runs", type=int, default=50)
    ap.add_argument("--jobs", type=int, default=3, help="renders at once")
    ap.add_argument("--hogs", type=int, default=0, help="extra busy processes for load")
    ap.add_argument("--length", type=float, default=None, help="seconds (default the test's)")
    ap.add_argument("--cold-every", type=int, default=5, help="every Nth run builds its own card cache (0: never)")
    ap.add_argument("--keep", default=None, help="where differing pairs go (default a temp dir that is kept)")
    args = ap.parse_args()

    tp = load_piece_test()
    engine = Path(args.build).resolve() / "deluge-engine"
    if not engine.exists():
        sys.exit(f"no {engine}")
    length = args.length if args.length is not None else tp.LENGTH_S
    work = Path(tempfile.mkdtemp(prefix="e22-stress-"))
    keep = Path(args.keep) if args.keep else work / "differs"
    shared_cache = work / "cache"

    stop = multiprocessing.Event()
    hogs = [multiprocessing.Process(target=hog, args=(stop,), daemon=True) for _ in range(args.hogs)]
    for h in hogs:
        h.start()
    try:
        ref_wav = work / "ref.wav"
        r, secs = render(tp, engine, shared_cache, ref_wav, length)
        if r.returncode != 0:
            print(r.stderr[-3000:])
            sys.exit(f"the reference render failed ({r.returncode})")
        ref = (ref_wav.read_bytes(), ref_wav.with_suffix(".json").read_bytes())
        ref_stderr = r.stderr
        print(f"reference: {secs:.1f} s", flush=True)

        def one(n):
            cache = work / f"cache{n}" if args.cold_every and n % args.cold_every == 0 else shared_cache
            out = work / f"run{n}.wav"
            r, secs = render(tp, engine, cache, out, length)
            if r.returncode != 0:
                return n, secs, f"exit {r.returncode}: {r.stderr[-2000:]}"
            wav, js = out.read_bytes(), out.with_suffix(".json").read_bytes()
            why = []
            if wav != ref[0]:
                why.append("WAV differs at " + str(first_difference(ref[0], wav)))
            if js != ref[1]:
                why.append("JSON differs")
            if why:
                keep.mkdir(parents=True, exist_ok=True)
                for src in (out, out.with_suffix(".json"), ref_wav, ref_wav.with_suffix(".json")):
                    shutil.copy(src, keep / src.name)
                (keep / f"run{n}.stderr").write_text(r.stderr)
                (keep / "ref.stderr").write_text(ref_stderr)
            for f in (out, out.with_suffix(".json")):
                f.unlink(missing_ok=True)
            if cache != shared_cache:
                shutil.rmtree(cache, ignore_errors=True)
            return n, secs, "; ".join(why)

        bad = 0
        with concurrent.futures.ThreadPoolExecutor(max_workers=args.jobs) as pool:
            for n, secs, why in pool.map(one, range(1, args.runs + 1)):
                print(f"run {n}: {secs:.1f} s {'OK' if not why else 'DIFFERS: ' + why}", flush=True)
                bad += bool(why)
        print(f"{args.runs - bad}/{args.runs} matched; differing pairs in {keep}" if bad else
              f"{args.runs}/{args.runs} matched")
    finally:
        stop.set()
        for h in hogs:
            h.join(timeout=5)
        if not keep.exists():
            shutil.rmtree(work, ignore_errors=True)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
