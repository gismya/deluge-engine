#!/usr/bin/env python3
"""Build the Engine and the app, and run the app (spec §12).

    python3 tools/run_app.py                          build build/release and the app, then run it
    python3 tools/run_app.py --audio null             the Engine plays into the null output: no sound
    python3 tools/run_app.py --no-build               run the last build
    python3 tools/run_app.py --audio null --timeout 60    quit after 60 s (agents)

The Engine (build/release/deluge-engine) goes into the bundle at Contents/MacOS/deluge-engine
(gui/macos/embed_engine.sh), the bundle is signed ad hoc, and the app starts that Engine. The app is
gui/build/macos/Build/Products/Release/Deluge Engine.app; it stays there to open again from Finder.

Agents and CI run this only with `--audio null` (AGENTS.md: never the speakers) and a `--timeout`. Without
`--audio null` the Engine plays on the system default output, so the GUI's device menu can pick another.
Needs cmake 3.25+ (or the firmware's dbt toolchain, as tools/check.py finds it), Homebrew protobuf, Xcode and Flutter.
"""

import argparse
import os
import shutil
import signal
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
from check import find_tool  # noqa: E402

BUILD = ROOT / "build/release"
APP = ROOT / "gui/build/macos/Build/Products/Release/Deluge Engine.app"
EXECUTABLE = APP / "Contents/MacOS/Deluge Engine"
ENGINE = APP / "Contents/MacOS/deluge-engine"


def step(what, cmd, cwd=ROOT, env=None):
    print(f"== {what}", flush=True)
    r = subprocess.run([str(c) for c in cmd], cwd=cwd, env=env)
    if r.returncode != 0:
        raise SystemExit(f"{what} failed (exit {r.returncode})")


def build(firmware_dir, jobs):
    cmake = find_tool("cmake", "cmake/bin")
    ninja = find_tool("ninja", "ninja-build/bin")
    flutter = shutil.which("flutter")
    if not cmake:
        raise SystemExit("cmake not found (PATH, or the firmware's dbt toolchain)")
    if not flutter:
        raise SystemExit("flutter not found on PATH")
    env = dict(os.environ, DELUGE_ENGINE_BUILD=str(BUILD))
    if ninja:
        env["PATH"] = str(Path(ninja).parent) + os.pathsep + env.get("PATH", "")
    step("configure the Engine", [cmake, "-S", ROOT, "-B", BUILD, *(["-G", "Ninja"] if ninja else []),
                                  f"-DDELUGE_FIRMWARE_DIR={firmware_dir}", "-DCMAKE_BUILD_TYPE=Release",
                                  "-DDELUGE_SANITIZE=OFF"], env=env)
    step("build the Engine", [cmake, "--build", BUILD, "--parallel", str(jobs), "--target", "deluge-engine"], env=env)
    step("build the app", [flutter, "build", "macos"], cwd=ROOT / "gui", env=env)
    if not ENGINE.exists():
        raise SystemExit(f"the app was built without its Engine ({ENGINE})")
    step("check the signature", ["codesign", "--verify", "--strict", APP])


def app_args(a):
    """The app's own arguments: main.dart reads `--audio`, `--fake` and `--trace`."""
    args = []
    if a.audio:
        args += ["--audio", a.audio]
    if a.fake:
        args.append("--fake")
    if a.trace:
        args.append("--trace")
    return args


def children(pid):
    out = subprocess.run(["pgrep", "-P", str(pid)], capture_output=True, text=True).stdout.split()
    return [int(p) for p in out if p.isdigit()]


def run(a):
    if not EXECUTABLE.exists():
        raise SystemExit(f"no app at {APP}: build it first (drop --no-build)")
    cmd = [str(EXECUTABLE), *app_args(a)]
    print("== run " + " ".join(f'"{c}"' if " " in c else c for c in cmd), flush=True)
    # The app's environment must not point it at another Engine.
    env = {k: v for k, v in os.environ.items() if k != "DELUGE_ENGINE_BIN"}
    proc = subprocess.Popen(cmd, env=env)
    engines = set()
    deadline = time.monotonic() + a.timeout if a.timeout else None
    quit_here = False
    try:
        while proc.poll() is None:
            engines.update(children(proc.pid))
            if deadline and time.monotonic() > deadline:
                print(f"== {a.timeout} s are up: quitting the app", flush=True)
                quit_here = True
                break
            time.sleep(0.5)
    except KeyboardInterrupt:
        quit_here = True
    finally:
        if proc.poll() is None:
            proc.send_signal(signal.SIGTERM)
            try:
                proc.wait(timeout=10)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait()
        # The Engine exits when the app's socket closes; make sure of it.
        time.sleep(0.5)
        for pid in engines:
            try:
                os.kill(pid, signal.SIGKILL)
                print(f"== stopped Engine {pid}, left after the app", flush=True)
            except ProcessLookupError:
                pass
    return 0 if quit_here else proc.returncode


def parse_args(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--audio", help="the Engine's audio output: null (no sound), default, or an output's name")
    ap.add_argument("--fake", action="store_true", help="run the app on its FakeBackend, with no Engine")
    ap.add_argument("--trace", action="store_true", help="the Engine logs every protocol message")
    ap.add_argument("--no-build", action="store_true", help="run the last build")
    ap.add_argument("--timeout", type=float, help="quit the app after this many seconds")
    ap.add_argument("--firmware-dir", default=str(ROOT / "firmware"))
    ap.add_argument("--jobs", type=int, default=os.cpu_count())
    return ap.parse_args(argv)


def main(argv=None):
    a = parse_args(argv)
    if not a.no_build:
        build(Path(a.firmware_dir).resolve(), a.jobs)
    return run(a)


if __name__ == "__main__":
    sys.exit(main())
