#!/usr/bin/env python3
"""Run every check CI runs (spec §11). Run it before pushing.

    python3 tools/check.py                    everything
    python3 tools/check.py --only guards      one step or more (comma-separated): see STEPS
    python3 tools/check.py --firmware-dir ~/source/deluge-generative-wt   build against another firmware checkout

Steps, in order (each has a timeout, and the first failure stops the run):
  guards         the factory-content guard, the protobuf codegen check, the settings catalogue's --check (spec-v2 §4.1:
                 the firmware inputs and menu-item classes unchanged, the three generated tables current), the tool
                 tests, the startup text-hash guard
  gui            Flutter pub get, analyze, widget/golden tests, and macOS app build in gui/
  asan           configure and build build/asan (ASan + UBSan, -O1), check its includes, run platform (with the DX7
                 kernel's test_fm_kernel), storage, core, smoke (the smoke Parity tier: pack/, the DX7 test card, and
                 pack/'s synths with a send at a 4 s tail under both the blank song and the CC0 fixture FX song),
                 protocol, pump (audio output, real-time `play`, MIDI input), setup (Setups and the audition:
                 `render --setup`, `play --setup`; a Kit's notes from 36 to its rows; the FX song, `--fx-song`),
                 piece (`render --piece`, the probe route), edit (the settings catalogue's C++ table, compiled and
                 linked against the firmware) and send (smSysex client, UDP link, `deluge-engine send` against the
                 fake Deluge) tests
  release        the same for build/release (-O2)
  gui-e2e        the GUI's integration tests (gui/integration_test/): builds the app with build/release's Engine inside
                 and drives the Piece flow (G5) and the Setup flow with a card change and an Engine kill (G7) on a card
                 folder of pack/'s CC0 files, `--audio null`. Needs the release step's build; it opens a window
  pointer-keys   the firmware's PointerKeyTests (tests/unit/pointer_keys), built natively: 64-bit, which the
                 firmware's own CI never runs (it builds its tests -m32)
  piece-parity   Piece Parity on pack/ content (E17, spec §9.3): builds the firmware's generator_render beside
                 PointerKeyTests, renders the pack Piece with the asan (else release) Engine and holds it against the
                 Reference stored in parity/references/pieces/ (`python3 -m tools.parity pieces --stored`): the same
                 Recipe, the same notes (gen_emu.py check), the level metrics no worse than stored. Needs an Engine
                 build (the asan or release step first)

Not a step: tools/piece_stress.py renders the piece tests' Piece 50 times or more under load and checks every run gives
the same bytes (E22). It takes minutes; run it when a change could touch determinism (the allocator, the scheduler).

Logs go to build/check/. Needs cmake (3.25+) and, if found, ninja. When they aren't on PATH, the firmware's dbt
toolchain (firmware/toolchain/current, or ~/source/deluge-generative/toolchain/current) is used.
"""

import argparse
import hashlib
import os
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
LOGS = ROOT / "build/check"
sys.path.insert(0, str(ROOT / "tools"))
import cc0_card  # noqa: E402
import proto_env  # noqa: E402

CONFIGURE_TIMEOUT_S = 900  # the first configure clones argon and etl
BUILD_TIMEOUT_S = 3600
TEST_TIMEOUT_S = 900
GUI_ANALYZE_TIMEOUT_S = 300
GUI_TEST_TIMEOUT_S = 600
GUI_BUILD_TIMEOUT_S = 900
GUI_E2E_TIMEOUT_S = 1200

FACTORY_SUFFIXES = (".wav", ".img")


class StepFailed(Exception):
    pass


def factory_violations(repo):
    """Tracked files that may hold factory content: anything under build/, any WAV, any card image. References in
    this repo are metrics, not audio; CC0 audio comes from the firmware's pack/, and fixtures that must be audio are
    generated at test time (spec §2)."""
    out = subprocess.run(["git", "-C", str(repo), "ls-files", "-z"], check=True, capture_output=True, text=True)
    paths = [p for p in out.stdout.split("\0") if p]
    return sorted(p for p in paths if p.lower().startswith("build/") or p.lower().endswith(FACTORY_SUFFIXES))


def find_tool(name, subdir):
    found = shutil.which(name)
    if found:
        return found
    for base in (ROOT / "firmware/toolchain/current", Path.home() / "source/deluge-generative/toolchain/current"):
        candidate = base / subdir / name
        if candidate.exists():
            return str(candidate)
    return None


def skipped_tests(log_text):
    """The tests a unittest log says were skipped, each with its reason, so a passing step still shows what didn't
    run (the CoreMIDI tests skip where CoreMIDI can't be reached). With -v a test that has a docstring puts its name
    on one line and `... skipped 'why'` on the next."""
    out = []
    prev = ""
    for line in log_text.splitlines():
        if " ... skipped " in line:
            head, reason = line.split(" ... skipped ", 1)
            name = head if re.match(r"\w+ \(\S+\)$", head) else prev
            out.append(f"{name.split(' (')[0].strip()}: {reason.strip()}")
        prev = line
    return out


def run(cmd, log, timeout, cwd=ROOT, env=None):
    LOGS.mkdir(parents=True, exist_ok=True)
    path = LOGS / log
    t0 = time.monotonic()
    with open(path, "w") as f:
        f.write("$ " + " ".join(str(c) for c in cmd) + "\n")
        f.flush()
        try:
            r = subprocess.run([str(c) for c in cmd], cwd=cwd, env=env, stdout=f, stderr=subprocess.STDOUT,
                               timeout=timeout)
        except subprocess.TimeoutExpired:
            raise StepFailed(f"{log}: timed out after {timeout} s (log: {path})")
    if r.returncode != 0:
        tail = path.read_text(errors="replace").splitlines()[-30:]
        raise StepFailed(f"{log}: exit {r.returncode} after {time.monotonic() - t0:.0f} s (log: {path})\n"
                         + "\n".join("    " + line for line in tail))
    print(f"  ok  {log} ({time.monotonic() - t0:.0f} s)")
    for skipped in skipped_tests(path.read_text(errors="replace")):
        print(f"      skipped {skipped}")


def firmware_tests_dir(firmware_dir):
    """Where the firmware's own tests build (pointer-keys, piece-parity): build/firmware-tests for the submodule, which
    tools/parity's generator_render default points into, and a folder per other checkout (--firmware-dir), since a
    CMake build folder belongs to one source folder (#123: the canary's tip beside the pin)."""
    firmware_dir = Path(firmware_dir).resolve()
    if firmware_dir == (ROOT / "firmware").resolve():
        return ROOT / "build/firmware-tests"
    return ROOT / "build" / f"firmware-tests-{hashlib.sha1(str(firmware_dir).encode()).hexdigest()[:10]}"


class Checker:
    def __init__(self, firmware_dir, jobs):
        self.firmware_dir = Path(firmware_dir).resolve() if firmware_dir else ROOT / "firmware"
        self.jobs = jobs
        self.cmake = find_tool("cmake", "cmake/bin")
        self.ninja = find_tool("ninja", "ninja-build/bin")
        self.flutter = shutil.which("flutter")
        # The tests read the firmware (pack/, fat_image.py, deluge.cpp, the RZ/A1 headers) from here too.
        # DELUGE_ENGINE_NO_DELUGE_MIDI: no Engine a step starts (the gui-e2e app's too) can send to a real Deluge.
        self.env = dict(os.environ, DELUGE_FIRMWARE_DIR=str(self.firmware_dir), DELUGE_ENGINE_NO_DELUGE_MIDI="1")
        if self.ninja:
            self.env["PATH"] = str(Path(self.ninja).parent) + os.pathsep + self.env.get("PATH", "")
        self._proto_python = None

    def require_cmake(self):
        if not self.cmake:
            raise StepFailed("cmake not found (PATH, or the firmware's dbt toolchain)")
        return self.cmake

    def require_flutter(self):
        if not self.flutter:
            raise StepFailed("flutter not found on PATH")
        return self.flutter

    def proto_python(self):
        if self._proto_python is None:
            try:
                self._proto_python = proto_env.ensure_python_protobuf()
            except Exception as e:
                raise StepFailed(f"python protobuf environment: {e}") from e
        return self._proto_python

    def generator(self):
        return ["-G", "Ninja"] if self.ninja else []

    def build_command(self, build_dir, target=None):
        cmd = [self.require_cmake(), "--build", build_dir, "--parallel", str(self.jobs)]
        return cmd + (["--target", target] if target else [])

    # ---- steps
    def guards(self):
        bad = factory_violations(ROOT)
        if bad:
            raise StepFailed("factory-content guard: tracked files that must never be committed (build output, "
                             "*.wav, *.img):\n" + "\n".join("    " + p for p in bad))
        print("  ok  factory-content guard")
        run([sys.executable, "tools/gen_proto.py", "--check"], "proto-check.log", 180, env=self.env)
        run([sys.executable, "tools/sound_catalogue.py", "--check", "--firmware-dir", self.firmware_dir],
            "catalogue-check.log", 120, env=self.env)
        run([self.proto_python(), "-m", "unittest", "discover", "-s", "tests/tools", "-t", "."], "tool-tests.log",
            TEST_TIMEOUT_S, env=self.env)
        run([sys.executable, "tools/startup_guard.py", "--source", self.firmware_dir / "src/deluge/deluge.cpp"],
            "startup-guard.log", 60)

    def gui(self):
        flutter = self.require_flutter()
        gui_dir = ROOT / "gui"
        run([flutter, "pub", "get"], "gui-pub-get.log", GUI_ANALYZE_TIMEOUT_S, cwd=gui_dir, env=self.env)
        run([flutter, "analyze", "--no-pub"], "gui-analyze.log", GUI_ANALYZE_TIMEOUT_S, cwd=gui_dir, env=self.env)
        run([flutter, "test", "--no-pub"], "gui-test.log", GUI_TEST_TIMEOUT_S, cwd=gui_dir, env=self.env)
        run([flutter, "build", "macos", "--no-pub"], "gui-build-macos.log", GUI_BUILD_TIMEOUT_S,
            cwd=gui_dir, env=self.env)

    def gui_e2e(self):
        flutter = self.require_flutter()
        build_dir = ROOT / "build/release"
        if not (build_dir / "deluge-engine").exists():
            raise StepFailed(f"gui-e2e: no Engine at {build_dir}/deluge-engine (run the release step first)")
        card = ROOT / "build/e2e/card"
        # The CC0 FX song fixture too: the Setup flow sets it as the Setup's FX song (G15).
        cc0_card.make_card(self.firmware_dir / "pack", card, extras=[cc0_card.FX_SONG_FIXTURE])
        print(f"  ok  CC0 card folder ({card})")
        gui_dir = ROOT / "gui"
        # gui/macos/embed_engine.sh copies the Engine from DELUGE_ENGINE_BUILD into the bundle.
        env = dict(self.env, DELUGE_ENGINE_BUILD=str(build_dir))
        env.pop("DELUGE_ENGINE_BIN", None)  # the test must start the Engine in the bundle
        run([flutter, "pub", "get"], "gui-e2e-pub-get.log", GUI_ANALYZE_TIMEOUT_S, cwd=gui_dir, env=env)
        try:
            run([flutter, "test", "--no-pub", "integration_test", "-d", "macos", f"--dart-define=DELUGE_E2E_CARD={card}"],
                "gui-e2e.log", GUI_E2E_TIMEOUT_S, cwd=gui_dir, env=env)
        finally:
            left = self.sweep_bundle_engines(gui_dir)
        if left:
            raise StepFailed(f"gui-e2e: Engines left running after the test (killed): {left}")

    @staticmethod
    def sweep_bundle_engines(gui_dir):
        """An Engine the test app started must exit with it. Kills the test build's app if it's still running (a
        `flutter test` timeout kills only flutter), then any Engine still running from its bundle, and returns the
        Engines' pids."""
        macos = gui_dir / "build/macos/Build/Products/Debug/Deluge Engine.app/Contents/MacOS"

        def kill_all(executable):
            out = subprocess.run(["pgrep", "-f", str(executable)], capture_output=True, text=True).stdout.split()
            pids = [int(p) for p in out if p.isdigit() and int(p) != os.getpid()]
            for pid in pids:
                try:
                    os.kill(pid, 9)
                except ProcessLookupError:
                    pass
            return pids

        if kill_all(macos / "Deluge Engine"):
            time.sleep(0.5)  # its Engines see the socket close; what's left is swept below
        return kill_all(macos / "deluge-engine")

    def engine(self, name, cmake_args):
        build_dir = ROOT / "build" / name
        run([self.require_cmake(), "-S", ROOT, "-B", build_dir, *self.generator(),
             f"-DDELUGE_FIRMWARE_DIR={self.firmware_dir}", *cmake_args],
            f"{name}-configure.log", CONFIGURE_TIMEOUT_S, env=self.env)
        run(self.build_command(build_dir), f"{name}-build.log", BUILD_TIMEOUT_S, env=self.env)
        self.check_includes(build_dir)
        env = dict(self.env, DELUGE_ENGINE_BUILD=str(build_dir))
        run([sys.executable, "-m", "unittest", "discover", "-v", "-s", "tests/platform", "-t", "."],
            f"{name}-platform.log", TEST_TIMEOUT_S, env=env)
        run([sys.executable, "-m", "unittest", "discover", "-v", "-s", "tests/storage", "-t", "."],
            f"{name}-storage.log", TEST_TIMEOUT_S, env=env)
        run([sys.executable, "-m", "unittest", "discover", "-v", "-s", "tests/core", "-t", "."],
            f"{name}-core.log", TEST_TIMEOUT_S, env=env)
        run([sys.executable, "-m", "unittest", "discover", "-v", "-s", "tests/smoke", "-t", "."],
            f"{name}-smoke.log", TEST_TIMEOUT_S, env=env)
        run([self.proto_python(), "-m", "unittest", "discover", "-v", "-s", "tests/protocol", "-t", "."],
            f"{name}-protocol.log", TEST_TIMEOUT_S, env=env)
        run([sys.executable, "-m", "unittest", "discover", "-v", "-s", "tests/pump", "-t", "."],
            f"{name}-pump.log", TEST_TIMEOUT_S, env=env)
        run([sys.executable, "-m", "unittest", "discover", "-v", "-s", "tests/setup", "-t", "."],
            f"{name}-setup.log", TEST_TIMEOUT_S, env=env)
        run([sys.executable, "-m", "unittest", "discover", "-v", "-s", "tests/piece", "-t", "."],
            f"{name}-piece.log", TEST_TIMEOUT_S, env=env)
        run([sys.executable, "-m", "unittest", "discover", "-v", "-s", "tests/edit", "-t", "."],
            f"{name}-edit.log", TEST_TIMEOUT_S, env=env)
        run([self.proto_python(), "-m", "unittest", "discover", "-v", "-s", "tests/send", "-t", "."],
            f"{name}-send.log", TEST_TIMEOUT_S, env=env)

    def check_includes(self, build_dir):
        """No translation unit may read the firmware's own register headers: the generated host ones replace them
        (spec §3.3). Read from ninja's dependency log, so it needs a Ninja build."""
        if not self.ninja:
            print("  --  include check skipped (needs ninja)")
            return
        deps = subprocess.run([self.ninja, "-C", str(build_dir), "-t", "deps"], capture_output=True, text=True,
                              timeout=120, check=True).stdout
        # Resolved on both sides: ninja logs paths as the compiler saw them (symlinks, "..").
        firmware_headers = os.path.realpath(self.firmware_dir / "src/RZA1/system") + "/iodefine"
        bad = sorted({path for path in (os.path.realpath(line.strip()) for line in deps.splitlines()
                                        if line.startswith(" ") and line.strip())
                      if path.startswith(firmware_headers)})
        if bad:
            raise StepFailed("include check: the firmware's own register headers were compiled in, not the host "
                             "ones:\n" + "\n".join("    " + b for b in bad))
        print(f"  ok  include check ({build_dir.name})")

    def pointer_keys(self):
        build_dir = firmware_tests_dir(self.firmware_dir)
        run([self.require_cmake(), "-S", self.firmware_dir / "tests", "-B", build_dir, *self.generator(),
             "-DCMAKE_BUILD_TYPE=Debug"], "pointer-keys-configure.log", CONFIGURE_TIMEOUT_S, env=self.env)
        run(self.build_command(build_dir, "PointerKeyTests"), "pointer-keys-build.log", BUILD_TIMEOUT_S, env=self.env)
        binary = next(build_dir.rglob("PointerKeyTests"), None)
        if binary is None:
            raise StepFailed("pointer-keys: no PointerKeyTests binary after the build")
        run([binary], "pointer-keys-run.log", TEST_TIMEOUT_S)


    def piece_parity(self):
        engine = next((ROOT / "build" / b / "deluge-engine" for b in ("asan", "release")
                       if (ROOT / "build" / b / "deluge-engine").exists()), None)
        if engine is None:
            raise StepFailed("piece-parity: no Engine build (run the asan or release step first)")
        build_dir = firmware_tests_dir(self.firmware_dir)
        run([self.require_cmake(), "-S", self.firmware_dir / "tests", "-B", build_dir, *self.generator(),
             "-DCMAKE_BUILD_TYPE=Debug"], "piece-parity-configure.log", CONFIGURE_TIMEOUT_S, env=self.env)
        run(self.build_command(build_dir, "generator_render_cli"), "piece-parity-build.log", BUILD_TIMEOUT_S,
            env=self.env)
        render = next((p for p in build_dir.rglob("generator_render") if p.is_file() and os.access(p, os.X_OK)),
                      None)
        if render is None:
            raise StepFailed("piece-parity: no generator_render after the build")
        env = dict(self.env, DELUGE_FIRMWARE_DIR=str(self.firmware_dir))
        run([sys.executable, "-m", "tools.parity", "pieces", "--stored", "--engine", engine, "--render", render],
            "piece-parity.log", TEST_TIMEOUT_S, env=env)


STEPS = {
    "guards": lambda c: c.guards(),
    "gui": lambda c: c.gui(),
    "asan": lambda c: c.engine("asan", ["-DCMAKE_BUILD_TYPE=Debug", "-DDELUGE_SANITIZE=ON"]),
    "release": lambda c: c.engine("release", ["-DCMAKE_BUILD_TYPE=Release", "-DDELUGE_SANITIZE=OFF"]),
    "gui-e2e": lambda c: c.gui_e2e(),
    "pointer-keys": lambda c: c.pointer_keys(),
    "piece-parity": lambda c: c.piece_parity(),
}


def main(argv=None):
    sys.stdout.reconfigure(line_buffering=True)  # step lines show as they happen in a redirected log
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--only", help="comma-separated steps: " + ", ".join(STEPS))
    ap.add_argument("--firmware-dir", help="build against this firmware checkout instead of the submodule")
    ap.add_argument("--jobs", type=int, default=os.cpu_count())
    a = ap.parse_args(argv)
    steps = a.only.split(",") if a.only else list(STEPS)
    unknown = [s for s in steps if s not in STEPS]
    if unknown:
        ap.error(f"unknown step(s): {', '.join(unknown)}")
    t0 = time.monotonic()
    try:
        checker = Checker(a.firmware_dir, a.jobs)
        for step in steps:
            print(f"== {step}")
            STEPS[step](checker)
    except StepFailed as e:
        print(f"FAIL {e}", file=sys.stderr)
        return 1
    print(f"PASS ({', '.join(steps)}) in {time.monotonic() - t0:.0f} s")
    return 0


if __name__ == "__main__":
    sys.exit(main())
