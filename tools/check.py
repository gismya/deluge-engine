#!/usr/bin/env python3
"""Run the checks, the gate for every PR (spec §11): in full before a PR's first push, then the steps a change
touches (--changed).

    python3 tools/check.py                    everything
    python3 tools/check.py --only guards      one step or more (comma-separated): see STEPS
    python3 tools/check.py --changed          the steps your branch's changes need (`git diff origin/main...HEAD`,
                                              with main merged in: your own changes), and why. Fix rounds and
                                              merges of main. --changed BASE diffs against another base
    python3 tools/check.py --firmware-dir ~/source/deluge-generative-wt   build against another firmware checkout
    python3 tools/check.py --serial           one step and one test folder at a time, in order (the old way)
    python3 tools/check.py --allow-dirty      run on uncommitted changes (local iteration, never the gate run)

It prints HEAD first, and refuses a checkout with modified or untracked files (ignored ones don't count) or the firmware
off its pin (not checked with --firmware-dir), unless --allow-dirty. The gate checks what is committed.

Steps (each command has a timeout). They run side by side, except that gui-e2e waits for release and gui, and
piece-parity for asan, release and pointer-keys (AFTER). After a failure nothing new starts; what is running finishes.
  guards         the factory-content guard, the protobuf codegen check, the settings catalogue's --check (spec-v2 §4.1:
                 the firmware inputs and menu-item classes unchanged, the three generated tables current), the
                 Starting-sound templates' --check (spec-v2 §8.2: every table against the catalogue, every base file
                 parses, engine/roll/templates.g.inc current), the tool tests (tests/tools), the startup text-hash guard
                 and the one for Blank's new synth (E50: InstrumentClipMinder::createNewInstrument, startup_guard.py's
                 BLANK_SYNTH)
  gui            Flutter (it must be gui/.flutter-version's: the goldens follow it) pub get, analyze, widget/golden
                 tests, and the macOS app build with no Engine inside (an empty DELUGE_ENGINE_BUILD)
  asan           configure and build build/asan (ASan + UBSan, -O1; the compiler's version in asan-compiler.log),
                 check its includes, then run every Engine suite
                 folder: each tests/<area>/ with a test_*.py, found on its own (test_folders(); SPECIAL_FOLDERS holds
                 the few that run another way). Each folder's module docstrings say what it covers
  release        the same for build/release (-O2)
  gui-e2e        the GUI's integration tests (gui/integration_test/): builds build/release (nothing to do after the
                 release step, which it waits for when chosen), builds the app with that Engine inside and drives
                 the Piece flow (G5), the Setup flow with a card change and an Engine kill (G7) and the editor flow
                 (edit, undo, Save as, reopen, roll, recovery after an Engine kill; G29) on a card folder of pack/'s
                 CC0 files, `--audio null`. It opens a window
  pointer-keys   the firmware's PointerKeyTests (tests/unit/pointer_keys), built natively: 64-bit, which the
                 firmware's own CI never runs (it builds its tests -m32)
  piece-parity   Piece Parity on pack/ content (E17, spec §9.3): builds the firmware's generator_render beside
                 PointerKeyTests, renders the pack Piece with the asan (else release) Engine and holds it against the
                 Reference stored in parity/references/pieces/ (`python3 -m tools.parity pieces --stored`): the same
                 Recipe, the same notes (gen_emu.py check), the level metrics no worse than stored. Needs an Engine
                 build (the asan or release step first)

Test folders run side by side too: --test-jobs at once (default: the CPUs, up to 4), shared by both suites, the slowest
on the last run first (build/check/durations.json). A folder marked `alone` in SPECIAL_FOLDERS (its tests assert
realtime playback) runs with no other test folder and no build beside it. One log per folder, `<suite>-<area>.log`,
and a summary at the end.

--changed (AGENTS.md's map, CHANGE_RULES): guards always. engine/ or CMakeLists.txt adds asan, release, gui-e2e and
piece-parity; gui/ gui, release and gui-e2e; proto/ gui, asan, release and gui-e2e; Parity asan and piece-parity; an
Engine suite folder, a tool one uses or a tools/ file that isn't Python, asan and release; Python tools, their tests or
docs, nothing more. A rename counts as both its paths. check.py itself, the firmware pin, --firmware-dir or any other
path runs everything.

The gate sets DELUGE_ENGINE_STRICT_REALTIME=1: a real-time test whose every run went in late fails, not skips.

Not a step: tools/piece_stress.py renders the piece tests' Piece 50 times or more under load and checks every run gives
the same bytes (E22). It takes minutes; run it when a change could touch determinism (the allocator, the scheduler).

Logs go to build/check/. Needs cmake (3.25+) and, if found, ninja. When they aren't on PATH, the firmware's dbt
toolchain (firmware/toolchain/current, or ~/source/deluge-generative/toolchain/current) is used.
"""

import argparse
import contextlib
import dataclasses
import functools
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import threading
import time
import traceback
from dataclasses import dataclass
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
LOGS = ROOT / "build/check"
sys.path.insert(0, str(ROOT / "tools"))
import cc0_card  # noqa: E402
import proto_env  # noqa: E402
import startup_guard  # noqa: E402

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


def test_count(log_text):
    """How many tests a log ran: unittest's "Ran N tests" (summed over a joined log), flutter's last "+N: All tests
    passed!" (skips "~M" counted in), CppUTest's "OK (N tests". None when it ran none of these."""
    ran = [int(n) for n in re.findall(r"^Ran (\d+) tests? in ", log_text, re.M)]
    if ran:
        return sum(ran)
    flutter = re.findall(r"\+(\d+)(?: ~(\d+))?(?: -\d+)?: All tests passed!", log_text)
    if flutter:
        passed, skipped = flutter[-1]
        return int(passed) + int(skipped or 0)
    cpputest = re.findall(r"^OK \((\d+) tests?, ", log_text, re.M)
    if cpputest:
        return sum(int(n) for n in cpputest)
    return None


_PRINT = threading.Lock()
RESULTS = []  # (log, "ok" or "FAIL", seconds), for the summary at the end


def say(text):
    """One line or block to stdout, whole: steps and test folders print from several threads."""
    with _PRINT:
        print(text, flush=True)


def run(cmd, log, timeout, cwd=ROOT, env=None):
    path = LOGS / log
    path.parent.mkdir(parents=True, exist_ok=True)
    t0 = time.monotonic()
    with open(path, "w") as f:
        f.write("$ " + " ".join(str(c) for c in cmd) + "\n")
        f.flush()
        try:
            r = subprocess.run([str(c) for c in cmd], cwd=cwd, env=env, stdout=f, stderr=subprocess.STDOUT,
                               timeout=timeout)
        except subprocess.TimeoutExpired:
            RESULTS.append((log, "FAIL", time.monotonic() - t0))
            raise StepFailed(f"{log}: timed out after {timeout} s (log: {path})")
    took = time.monotonic() - t0
    if r.returncode != 0:
        RESULTS.append((log, "FAIL", took))
        tail = path.read_text(errors="replace").splitlines()[-30:]
        raise StepFailed(f"{log}: exit {r.returncode} after {took:.0f} s (log: {path})\n"
                         + "\n".join("    " + line for line in tail))
    RESULTS.append((log, "ok", took))
    text = path.read_text(errors="replace")
    count = test_count(text)
    lines = [f"  ok  {log} ({took:.0f} s{'' if count is None else f', {count} tests'})"]
    lines += [f"      skipped {skipped}" for skipped in skipped_tests(text)]
    say("\n".join(lines))


def firmware_tests_dir(firmware_dir):
    """Where the firmware's own tests build (pointer-keys, piece-parity): build/firmware-tests for the submodule, which
    tools/parity's generator_render default points into, and a folder per other checkout (--firmware-dir), since a
    CMake build folder belongs to one source folder (#123: the canary's tip beside the pin)."""
    firmware_dir = Path(firmware_dir).resolve()
    if firmware_dir == (ROOT / "firmware").resolve():
        return ROOT / "build/firmware-tests"
    return ROOT / "build" / f"firmware-tests-{hashlib.sha1(str(firmware_dir).encode()).hexdigest()[:10]}"


# ---- test folders
TESTS = ROOT / "tests"

# The one table of test folders that don't run the default way. Every other tests/<area>/ holding a test_*.py (and
# an __init__.py) is an Engine suite folder: the asan and release steps each run it against their build
# (DELUGE_ENGINE_BUILD), under check.py's Python, beside the suite's other folders. So a new folder needs no edit here.
#   step   "guards": runs in the guards step, with no Engine build
#   python "proto": the pinned protobuf runtime's Python (tools/proto_env.py), for tests that import the protocol
#   alone  runs with no other test folder and no build beside it (TestPool, Checker.build_lock), from either suite:
#          for the folders whose tests assert realtime playback (no underrun, no silent second), which a busy CPU
#          breaks. pump and protocol are also the folders that make CoreMIDI sources or connect every source
#          (`--midi-in all`), and would take each other's notes.
#   split  each test module runs as its own process, side by side in the pool (logs in <log>/<module>.log, joined
#          into the folder's log after): for a folder of independent modules that is slow run one after another
# The GUI's integration test (gui/integration_test/, the gui-e2e step: it opens a window and needs the release
# step's Engine) isn't under tests/; it has its own step.
SPECIAL_FOLDERS = {
    "tools": {"step": "guards", "python": "proto", "split": True},
    "protocol": {"python": "proto", "alone": True},
    "pump": {"alone": True},
    "setup": {"alone": True},  # test_kit_notes: play's notes must go in on time (DELUGE_ENGINE_STRICT_REALTIME)
    "send": {"python": "proto"},  # its Engine-side tests talk the protocol (E61)
}


@dataclass(frozen=True)
class TestFolder:
    name: str
    step: str  # "engine" (the asan and release steps) or "guards"
    python: str  # "plain" (check.py's) or "proto"
    alone: bool = False  # runs with no other test folder beside it
    split: bool = False  # a process per test module
    module: str | None = None  # set on the units of a split folder


def test_folders(tests_dir=TESTS):
    """Every tests/<area>/ with a test_*.py, in name order, with its rules from SPECIAL_FOLDERS."""
    out = []
    for d in sorted(p for p in Path(tests_dir).iterdir() if p.is_dir() and not p.name.startswith(("_", "."))):
        if not any(d.glob("test_*.py")):
            continue  # fixtures, not tests
        if not (d / "__init__.py").exists():
            raise StepFailed(f"tests/{d.name} has tests but no __init__.py: unittest's discover -t . can't import "
                             "it, so its tests would never run")
        rules = SPECIAL_FOLDERS.get(d.name, {})
        out.append(TestFolder(d.name, rules.get("step", "engine"), rules.get("python", "plain"),
                              rules.get("alone", False),
                              rules.get("split", False)))
    return out


class TestPool:
    """Runs test folders side by side: at most `jobs` at once across every suite that shares the pool, in the order
    given. An `alone` folder runs with nothing beside it: once one is next, no suite starts anything else until it
    has run. After a failure (or once `stop` is set) it starts nothing new; what is running finishes."""

    def __init__(self, jobs, stop=None):
        self.cv = threading.Condition()
        self.jobs = max(1, jobs)
        self.free = self.jobs
        self.alone_waiting = 0  # suites whose next folder is an alone one, waiting for the pool to empty
        self.stop = stop or threading.Event()

    def run_folders(self, folders, run_one):
        """run_one(folder) for each folder; returns the failures' messages."""
        pending, failures, threads = list(folders), [], []

        def worker(folder):
            try:
                run_one(folder)
            except Exception as e:  # StepFailed, or a bug in check.py: either fails the run
                message = str(e) if isinstance(e, StepFailed) else \
                    f"tests/{folder.name}: check.py error: {''.join(traceback.format_exception(e)).rstrip()}"
                with self.cv:
                    failures.append(message)
                self.stop.set()
            finally:
                with self.cv:
                    self.free += self.jobs if folder.alone else 1
                    self.cv.notify_all()

        with self.cv:
            while pending and not self.stop.is_set():
                pick = pending[0]
                if pick.alone:
                    if self.free < self.jobs:  # wait for the pool to empty, and keep the other suite from refilling it
                        self.alone_waiting += 1
                        self.cv.wait(1.0)
                        self.alone_waiting -= 1
                        continue
                    self.free = 0
                elif self.free == 0 or self.alone_waiting:
                    self.cv.wait(1.0)
                    continue
                else:
                    self.free -= 1
                pending.remove(pick)
                t = threading.Thread(target=worker, args=(pick,), name=f"tests-{pick.name}")
                t.start()
                threads.append(t)
        for t in threads:
            t.join()
        if pending:
            failures.append("not run after a failure: " + ", ".join(f"tests/{f.name}" + (f" ({f.module})" if f.module
                                                                                         else "") for f in pending))
        return failures


# ---- steps: what waits for what, and running them side by side
# A step starts once the steps it waits for, among those chosen, have passed. gui-e2e puts the release step's Engine
# in the app the gui step builds (both write gui/build); piece-parity needs an Engine build (asan, else release:
# it waits for both so it picks as before) and builds in pointer-keys' folder.
AFTER = {
    "gui-e2e": ("release", "gui"),
    "piece-parity": ("asan", "release", "pointer-keys"),
}


def ready_steps(selected, done, started):
    """The chosen steps, in check order, that can start now."""
    return [s for s in selected if s not in started
            and all(d in done for d in AFTER.get(s, ()) if d in selected)]


def run_steps(selected, actions, serial=False, quiet=False, stop=None, passed=None):
    """Runs actions[step]() for the chosen steps: side by side where AFTER allows, or one at a time in order with
    `serial`. After a failure, nothing new starts. Returns {step: failure message}; `passed` gets the steps that
    passed."""
    stop = stop or threading.Event()
    failures, started = {}, set()
    done = passed if passed is not None else set()
    cv = threading.Condition()
    t0 = {}

    def note(text):
        if not quiet:
            say(text)

    def worker(step):
        try:
            actions[step]()
        except Exception as e:  # StepFailed, or a bug in check.py: either fails the run
            message = str(e) if isinstance(e, StepFailed) else \
                f"check.py error: {''.join(traceback.format_exception(e)).rstrip()}"
            with cv:
                failures[step] = message
            stop.set()
        else:
            with cv:
                done.add(step)
            note(f"-- {step} passed ({time.monotonic() - t0[step]:.0f} s)")
        finally:
            with cv:
                running.discard(step)
                cv.notify_all()

    running = set()
    threads = []
    with cv:
        while not stop.is_set():
            ready = ready_steps(selected, done, started)
            if serial and running:
                ready = []
            if serial:
                ready = ready[:1]
            for step in ready:
                started.add(step)
                running.add(step)
                t0[step] = time.monotonic()
                note(f"== {step}")
                t = threading.Thread(target=worker, args=(step,), name=f"step-{step}")
                t.start()
                threads.append(t)
            if not running:
                break
            cv.wait(1.0)
    for t in threads:
        t.join()
    return failures


# ---- --changed: the steps a diff needs
EVERYTHING = None


def tools_used_in(text, names):
    """Which of the tool modules `names` a Python file uses: imported (`import x`, `import tools.x`,
    `from tools.x import y`, `from tools import x, y`), run as a module (`-m tools.x`, "tools.x"), or named by a
    quoted path ("tools/x.py"). A mention in prose ("see tools/x") doesn't count."""
    from_tools = " ".join(m.group(1) or m.group(2) for m in
                          re.finditer(r"^\s*from\s+tools\s+import\s+(?:\(([^)]*)\)|([^\n]*))", text, re.M))
    return {n for n in names
            if re.search(rf"^\s*(?:from|import)\s+(?:tools\.)?{n}\b", text, re.M)
            or re.search(rf"(?:-m\s+|[\"'])tools[./]{n}\b", text)
            or re.search(rf"\b{n}\b", from_tools)}


@functools.lru_cache(maxsize=None)
def _suite_tool_modules():
    """The tools/ modules the Engine suite folders use (tools_used_in), directly or through another tool. check.py
    is the runner, not something a test uses."""
    tools = ROOT / "tools"
    names = ({p.stem for p in tools.glob("*.py")} | {p.name for p in tools.iterdir()
                                                     if p.is_dir() and not p.name.startswith(("_", "."))}) - {"check"}

    def used_in(text):
        return tools_used_in(text, names)

    def texts(path):
        files = [path] if path.is_file() else sorted(path.rglob("*.py"))
        return "\n".join(f.read_text(errors="replace") for f in files)

    used = set()
    for folder in test_folders():
        if folder.step == "engine":
            used |= used_in(texts(TESTS / folder.name))
    todo = list(used)
    while todo:
        n = todo.pop()
        path = tools / f"{n}.py" if (tools / f"{n}.py").exists() else tools / n
        for m in used_in(texts(path)) - used:
            used.add(m)
            todo.append(m)
    return used


def _tool_module(path):
    parts = path.split("/")
    return Path(parts[1]).stem if len(parts) > 1 else None


# Each path goes to the first rule that matches it: (test, steps beside guards, why). guards always runs (the factory
# guard). The map is AGENTS.md's (Checks, #209's amendment): with no CI, nothing runs after --changed, so each path runs
# every step that builds or tests what it touches, and a path the map doesn't name runs everything.
SUITES = ["asan", "release"]

# The tools check.py's own steps run or import, and the steps that use them (beyond guards, which always runs). A tool
# check.py starts using needs a row (test_check_steps holds that), or --changed would miss it.
STEP_TOOLS = {
    "cc0_card": ["gui-e2e"],  # gui-e2e's card folder
    "proto_env": SUITES,  # the protobuf Python the protocol and send folders run under (and guards' tool tests)
    "gen_proto": [],  # guards' codegen check
    "sound_catalogue": [],  # guards' catalogue check
    "templates": [],  # guards' template check (the roll tests in the suites import it too)
    "startup_guard": [],  # guards' text-hash guard
    "parity": ["piece-parity"],  # piece-parity's Reference check
}


def _tool_steps(path, used):
    """A tools/ module's steps: the step rows of STEP_TOOLS, and both suites when an Engine suite folder uses it."""
    module = _tool_module(path)
    return [*STEP_TOOLS.get(module, []), *(SUITES if module in used() else [])]


CHANGE_RULES = [
    (lambda p, _: p == "tools/check.py", EVERYTHING, "check.py itself"),
    (lambda p, _: p == "firmware" or p == ".gitmodules", EVERYTHING, "the firmware pin"),
    (lambda p, _: p.startswith("gui/"), ["gui", "release", "gui-e2e"], "the GUI (gui-e2e embeds the release Engine)"),
    (lambda p, _: p.startswith("proto/"), ["gui", *SUITES, "gui-e2e"],
     "the protocol (the Dart, C++ and Python code generate from it)"),
    (lambda p, _: p.startswith(("parity/", "tools/parity/")), ["asan", "piece-parity"],
     "Parity (the smoke tier in the Engine suites, piece-parity)"),
    (lambda p, used: p.startswith("tools/") and (_tool_module(p) in used() or _tool_module(p) in STEP_TOOLS),
     _tool_steps, "a tool a step or an Engine suite folder uses"),
    (lambda p, _: p.startswith("tools/") and not p.endswith(".py"), SUITES,
     "a tools/ file that isn't Python (requirements, data: no import shows who uses it)"),
    (lambda p, _: p.startswith(("tools/", "tests/tools/")), [], "Python tools and their tests"),
    (lambda p, _: p.startswith("docs/") or p.endswith(".md") or p == "LICENSE", [], "docs"),
    (lambda p, _: p.startswith("engine/") or p == "CMakeLists.txt", [*SUITES, "gui-e2e", "piece-parity"], "the Engine"),
    (lambda p, _: p.startswith("templates/"), SUITES,
     "the Starting-sound templates (guards checks them; the Engine builds them in and the suites roll them)"),
    (lambda p, _: p.startswith("tests/"), SUITES, "an Engine suite folder"),
]


def changed_steps(paths):
    """The steps a list of changed paths needs, in check order, and the reasons, one line per rule that matched."""
    cache = {}

    def used():
        if "used" not in cache:
            cache["used"] = _suite_tool_modules()
        return cache["used"]

    chosen, hits = {"guards"}, {}
    everything = False
    for path in paths:
        for test, steps, why in CHANGE_RULES:
            if test(path, used):
                if callable(steps):
                    steps = steps(path, used)
                break
        else:
            steps, why = EVERYTHING, "a path no rule knows"
        hits.setdefault((why, None if steps is None else tuple(steps)), []).append(path)
        if steps is None:
            everything = True
        else:
            chosen |= set(steps)
    reasons = []
    for (why, steps), ps in hits.items():
        shown = ", ".join(ps[:3]) + (f" and {len(ps) - 3} more" if len(ps) > 3 else "")
        runs = "everything" if steps is None else ", ".join(["guards", *steps])
        reasons.append(f"{why}: {shown} -> {runs}")
    if not paths:
        reasons.append("no change: guards")
    if everything:
        return list(STEPS), reasons
    return [s for s in STEPS if s in chosen], reasons


def changed_paths(base, root=ROOT):
    """What changed against BASE: the commits since the merge base (BASE...HEAD), and what isn't committed yet.
    A rename counts as both its paths (--no-renames): moving Engine C++ to docs/ must still run asan."""
    def git(*args):
        r = subprocess.run(["git", "-C", str(root), *args], capture_output=True, text=True)
        if r.returncode != 0:
            raise StepFailed(f"git {' '.join(args)}: {r.stderr.strip()}")
        return [line for line in r.stdout.splitlines() if line]
    paths = git("diff", "--name-only", "--no-renames", f"{base}...HEAD") + \
        git("diff", "--name-only", "--no-renames", "HEAD") + git("ls-files", "--others", "--exclude-standard")
    return sorted(set(paths))


def select_changed(base, firmware_dir=None, root=ROOT):
    """--changed: (paths, steps, reasons). Another firmware checkout runs everything, like a pin change."""
    paths = changed_paths(base, root)
    steps, reasons = changed_steps(paths)
    if firmware_dir:
        steps = list(STEPS)
        reasons.append(f"--firmware-dir {firmware_dir}: another firmware -> everything")
    return paths, steps, reasons


# ---- the gate's preconditions: what is checked is what is committed, built with the pinned toolchain
def checkout_problems(root=ROOT, firmware_dir=None):
    """Why this checkout isn't what a gate run may check: modified or untracked files (ignored ones don't count), and
    the firmware submodule off its pin (not checked with --firmware-dir, which builds another checkout)."""
    def git(*args):
        return subprocess.run(["git", "-C", str(root), *args], capture_output=True, text=True, check=True).stdout

    problems = []
    # Edits inside firmware/ count (a commit off the pin too); its untracked build leftovers don't. With --firmware-dir
    # the submodule isn't what builds, so it doesn't count at all.
    submodules = "all" if firmware_dir else "untracked"
    dirty = [line for line in git("status", "--porcelain", f"--ignore-submodules={submodules}").splitlines() if line]
    if dirty:
        shown = "; ".join(dirty[:10]) + (f"; and {len(dirty) - 10} more" if len(dirty) > 10 else "")
        problems.append(f"uncommitted changes: {shown}")
    if not firmware_dir and (Path(root) / ".gitmodules").exists():
        problem = submodule_problem(git("submodule", "status", "firmware").strip())
        if problem:
            problems.append(problem)
    return problems


def submodule_problem(status_line):
    """`git submodule status firmware`'s line: a "+" is a checkout off the pin, a "-" one not checked out."""
    if status_line.startswith("+"):
        return f"firmware is off its pin ({status_line}): run `git submodule update firmware`, or --firmware-dir"
    if status_line.startswith("-"):
        return f"firmware isn't checked out ({status_line}): run `git submodule update --init firmware`"
    return None


def flutter_version_problem(machine_output, pinned):
    """`flutter --version --machine` against gui/.flutter-version: another Flutter moves the goldens."""
    pinned = pinned.strip()
    start = machine_output.find("{")
    try:
        version = json.loads(machine_output[start:])["frameworkVersion"] if start >= 0 else None
    except (ValueError, KeyError):
        version = None
    if version is None:
        return f"flutter --version --machine gave no version: {machine_output.strip()[:200]}"
    if version != pinned:
        return f"flutter is {version}, gui/.flutter-version pins {pinned} (the goldens follow it)"
    return None


def cmake_compiler(cache_text):
    """The C++ compiler a CMake build dir uses, from its CMakeCache.txt."""
    m = re.search(r"^CMAKE_CXX_COMPILER:\w+=(.+)$", cache_text, re.M)
    return m.group(1).strip() if m else None


class Checker:
    def __init__(self, firmware_dir, jobs, test_jobs=None, stop=None, serial=False):
        self.firmware_dir = Path(firmware_dir).resolve() if firmware_dir else ROOT / "firmware"
        self.jobs = jobs
        self.serial = serial
        self.stop = stop or threading.Event()
        # One pool for both suites, so asan's and release's folders together stay under test_jobs.
        self.pool = TestPool(test_jobs or default_test_jobs(), self.stop)
        self.cmake = find_tool("cmake", "cmake/bin")
        self.ninja = find_tool("ninja", "ninja-build/bin")
        self.flutter = shutil.which("flutter")
        # The tests read the firmware (pack/, fat_image.py, deluge.cpp, the RZ/A1 headers) from here too.
        # DELUGE_ENGINE_STRICT_REALTIME: a real-time test whose runs all went in late fails rather than skips (the gate
        # must test the live path; tests/setup/test_kit_notes.py). DELUGE_ENGINE_NO_DELUGE_MIDI: no Engine a step
        # starts (the gui-e2e app's too) can send to a real Deluge.
        self.env = dict(os.environ, DELUGE_FIRMWARE_DIR=str(self.firmware_dir), DELUGE_ENGINE_STRICT_REALTIME="1",
                        DELUGE_ENGINE_NO_DELUGE_MIDI="1")
        if self.ninja:
            self.env["PATH"] = str(Path(self.ninja).parent) + os.pathsep + self.env.get("PATH", "")
        self._proto_python = None
        self._proto_lock = threading.Lock()
        self.gui_dir = ROOT / "gui"
        # Builds take turns (Checker.build_engine). The other heavy phases (flutter's analyze, tests and gui-e2e, the
        # piece-parity render) take it too, and an alone test folder holds it: nothing heavy runs beside one.
        self.build_lock = threading.Lock()

    def require_cmake(self):
        if not self.cmake:
            raise StepFailed("cmake not found (PATH, or the firmware's dbt toolchain)")
        return self.cmake

    def require_flutter(self):
        if not self.flutter:
            raise StepFailed("flutter not found on PATH")
        return self.flutter

    def proto_python(self):
        with self._proto_lock:  # steps run side by side
            if self._proto_python is None:
                try:
                    self._proto_python = proto_env.ensure_python_protobuf()
                except Exception as e:
                    raise StepFailed(f"python protobuf environment: {e}") from e
            return self._proto_python

    def python(self, folder):
        return self.proto_python() if folder.python == "proto" else sys.executable

    def run_test_folders(self, suite, folders, env, verbose=True):
        """The folders' unittest runs, side by side in the shared pool, slowest last time first; one log each,
        `<suite>-<folder>.log` ("tool-tests.log" for the guards' folder). A split folder runs a process per module,
        each logged in `<log>/<module>.log`, and those logs are joined into its log in module order."""
        last = durations()

        def base(folder):
            return "tool-tests" if suite == "guards" else f"{suite}-{folder.name}"

        def log_name(unit):
            return f"{base(unit)}/{unit.module}.log" if unit.module else f"{base(unit)}.log"

        units = []
        for folder in folders:
            if folder.split:
                shutil.rmtree(LOGS / base(folder), ignore_errors=True)  # no module log from an older run
                units += [dataclasses.replace(folder, module=p.stem)
                          for p in sorted((TESTS / folder.name).glob("test_*.py"))]
            else:
                units.append(folder)

        def run_one(unit):
            # unittest's -v goes after "discover", or discover rejects its own -s and -t.
            v = ["-v"] if verbose else []
            target = [*v, f"tests.{unit.name}.{unit.module}"] if unit.module else \
                ["discover", *v, "-s", f"tests/{unit.name}", "-t", "."]
            with self.build_lock if unit.alone else contextlib.nullcontext():
                run([self.python(unit), "-m", "unittest", *target], log_name(unit), TEST_TIMEOUT_S, env=env)

        # Slowest first, so the long ones don't start last; --serial keeps the folders' order.
        order = units if self.serial else sorted(units, key=lambda u: -last.get(log_name(u), float("inf")))
        t0 = time.monotonic()
        failures = self.pool.run_folders(order, run_one)
        for folder in folders:
            if folder.split:
                parts = sorted((LOGS / base(folder)).glob("*.log"))
                (LOGS / f"{base(folder)}.log").write_text("".join(
                    f"==== {p.stem} ({p.relative_to(ROOT)})\n{p.read_text(errors='replace')}\n" for p in parts))
                # The folder as a whole: from its first module's start to its last one's end.
                RESULTS.append((f"{base(folder)}.log", "FAIL" if failures else "ok", time.monotonic() - t0))
        if failures:
            raise StepFailed("\n".join(failures))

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
        run([sys.executable, "tools/templates.py", "--check"], "templates-check.log", 60, env=self.env)
        self.run_test_folders("guards", [f for f in test_folders() if f.step == "guards"], self.env, verbose=False)
        run([sys.executable, "tools/startup_guard.py", "--source", self.firmware_dir / "src/deluge/deluge.cpp"],
            "startup-guard.log", 60)
        blank = startup_guard.BLANK_SYNTH  # E50's small host copy: Blank's new synth (spec-v2 §2)
        run([sys.executable, "tools/startup_guard.py", "--source", self.firmware_dir / blank["source"],
             "--hashes", ROOT / blank["hashes"], *[a for f in blank["functions"] for a in ("--function", f)],
             "--host", blank["host"]], "blank-synth-guard.log", 60)

    def check_flutter_version(self, flutter, log):
        run([flutter, "--version", "--machine"], log, GUI_ANALYZE_TIMEOUT_S, env=self.env)
        problem = flutter_version_problem((LOGS / log).read_text(errors="replace"),
                                          (ROOT / "gui/.flutter-version").read_text())
        if problem:
            raise StepFailed(problem)

    def gui(self):
        flutter = self.require_flutter()
        self.check_flutter_version(flutter, "gui-flutter-version.log")
        gui_dir = self.gui_dir
        run([flutter, "pub", "get"], "gui-pub-get.log", GUI_ANALYZE_TIMEOUT_S, cwd=gui_dir, env=self.env)
        # The flutter phases hold the build lock as builds do: an alone folder's real-time tests run with none beside.
        with self.build_lock:
            run([flutter, "analyze", "--no-pub"], "gui-analyze.log", GUI_ANALYZE_TIMEOUT_S, cwd=gui_dir,
                env=self.env)
        with self.build_lock:
            run([flutter, "test", "--no-pub"], "gui-test.log", GUI_TEST_TIMEOUT_S, cwd=gui_dir, env=self.env)
        # With no Engine to embed (an empty DELUGE_ENGINE_BUILD), as the GUI-only build was on CI: the app must still
        # build, and say at start that it has none (gui/macos/embed_engine.sh). gui-e2e builds it with one.
        no_engine = LOGS / "no-engine"
        shutil.rmtree(no_engine, ignore_errors=True)
        no_engine.mkdir(parents=True)
        with self.build_lock:
            run([flutter, "build", "macos", "--no-pub"], "gui-build-macos.log", GUI_BUILD_TIMEOUT_S,
                cwd=gui_dir, env=dict(self.env, DELUGE_ENGINE_BUILD=str(no_engine)))
        embedded = sorted((gui_dir / "build/macos/Build/Products/Release").glob("*.app/Contents/MacOS/deluge-engine"))
        if embedded:
            raise StepFailed(f"gui: the app built with no Engine has one inside: {embedded[0]}")

    def gui_e2e(self):
        flutter = self.require_flutter()
        self.check_flutter_version(flutter, "gui-e2e-flutter-version.log")
        # The Engine it embeds, current: nothing to do after the release step, a build when only the GUI changed.
        build_dir = self.build_engine("release", RELEASE_CMAKE_ARGS)
        card = ROOT / "build/e2e/card"
        # The CC0 FX song fixture too: the Setup flow sets it as the Setup's FX song (G15).
        cc0_card.make_card(self.firmware_dir / "pack", card, extras=[cc0_card.FX_SONG_FIXTURE])
        print(f"  ok  CC0 card folder ({card})")
        gui_dir = self.gui_dir
        # gui/macos/embed_engine.sh copies the Engine from DELUGE_ENGINE_BUILD into the bundle.
        env = dict(self.env, DELUGE_ENGINE_BUILD=str(build_dir))
        env.pop("DELUGE_ENGINE_BIN", None)  # the test must start the Engine in the bundle
        run([flutter, "pub", "get"], "gui-e2e-pub-get.log", GUI_ANALYZE_TIMEOUT_S, cwd=gui_dir, env=env)
        try:
            with self.build_lock:  # it builds the app and runs it: nothing beside an alone folder
                run([flutter, "test", "--no-pub", "integration_test", "-d", "macos",
                     f"--dart-define=DELUGE_E2E_CARD={card}"], "gui-e2e.log", GUI_E2E_TIMEOUT_S, cwd=gui_dir, env=env)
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
        build_dir = self.build_engine(name, cmake_args)
        self.check_includes(build_dir)
        env = dict(self.env, DELUGE_ENGINE_BUILD=str(build_dir))
        self.run_test_folders(name, [f for f in test_folders() if f.step == "engine"], env)

    def build_engine(self, name, cmake_args):
        """Configures and builds build/<name>, logging the compiler's version (<name>-compiler.log)."""
        build_dir = ROOT / "build" / name
        # asan and release share one FetchContent folder (build/_deps, CMakeLists.txt), which every configure
        # rewrites, and ninja reconfigures during a build when a CMakeLists changed: two at once fail. So their
        # configures and builds take turns (each build uses every core anyway); their test folders run side by side.
        # The other builds take the same lock, and so does an alone test folder: no build runs beside it.
        with self.build_lock:
            if self.stop.is_set():  # another step failed while this one waited
                raise StepFailed(f"{name}: not built after another step's failure")
            run([self.require_cmake(), "-S", ROOT, "-B", build_dir, *self.generator(),
                 f"-DDELUGE_FIRMWARE_DIR={self.firmware_dir}", *cmake_args],
                f"{name}-configure.log", CONFIGURE_TIMEOUT_S, env=self.env)
            compiler = cmake_compiler((build_dir / "CMakeCache.txt").read_text(errors="replace"))
            if compiler is None:
                raise StepFailed(f"{name}: no CMAKE_CXX_COMPILER in {build_dir}/CMakeCache.txt")
            run([compiler, "--version"], f"{name}-compiler.log", CONFIGURE_TIMEOUT_S, env=self.env)
            run(self.build_command(build_dir), f"{name}-build.log", BUILD_TIMEOUT_S, env=self.env)
        return build_dir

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
        with self.build_lock:
            run([self.require_cmake(), "-S", self.firmware_dir / "tests", "-B", build_dir, *self.generator(),
                 "-DCMAKE_BUILD_TYPE=Debug"], "pointer-keys-configure.log", CONFIGURE_TIMEOUT_S, env=self.env)
            run(self.build_command(build_dir, "PointerKeyTests"), "pointer-keys-build.log", BUILD_TIMEOUT_S,
                env=self.env)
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
        with self.build_lock:
            run([self.require_cmake(), "-S", self.firmware_dir / "tests", "-B", build_dir, *self.generator(),
                 "-DCMAKE_BUILD_TYPE=Debug"], "piece-parity-configure.log", CONFIGURE_TIMEOUT_S, env=self.env)
            run(self.build_command(build_dir, "generator_render_cli"), "piece-parity-build.log", BUILD_TIMEOUT_S,
                env=self.env)
        render = next((p for p in build_dir.rglob("generator_render") if p.is_file() and os.access(p, os.X_OK)),
                      None)
        if render is None:
            raise StepFailed("piece-parity: no generator_render after the build")
        env = dict(self.env, DELUGE_FIRMWARE_DIR=str(self.firmware_dir))
        with self.build_lock:  # two renders at full speed: nothing beside an alone folder
            run([sys.executable, "-m", "tools.parity", "pieces", "--stored", "--engine", engine, "--render", render],
                "piece-parity.log", TEST_TIMEOUT_S, env=env)


ASAN_CMAKE_ARGS = ["-DCMAKE_BUILD_TYPE=Debug", "-DDELUGE_SANITIZE=ON"]
RELEASE_CMAKE_ARGS = ["-DCMAKE_BUILD_TYPE=Release", "-DDELUGE_SANITIZE=OFF"]

STEPS = {
    "guards": lambda c: c.guards(),
    "gui": lambda c: c.gui(),
    "asan": lambda c: c.engine("asan", ASAN_CMAKE_ARGS),
    "release": lambda c: c.engine("release", RELEASE_CMAKE_ARGS),
    "gui-e2e": lambda c: c.gui_e2e(),
    "pointer-keys": lambda c: c.pointer_keys(),
    "piece-parity": lambda c: c.piece_parity(),
}


def default_test_jobs():
    """Test folders at once: the CPUs, up to 4 (the shared Mac's limit, AGENTS.md)."""
    return max(1, min(4, os.cpu_count() or 1))


def durations():
    """Each log's time on its last passing run, to start the slowest test folders first."""
    try:
        return json.loads((LOGS / "durations.json").read_text())
    except (OSError, ValueError):
        return {}


def save_durations():
    known = durations()
    known.update({log: round(took, 1) for log, status, took in RESULTS if status == "ok"})
    LOGS.mkdir(parents=True, exist_ok=True)
    (LOGS / "durations.json").write_text(json.dumps(known, indent=1, sort_keys=True) + "\n")


def summary(wall):
    """Each log's status, time and test count, in the order they finished. A split folder shows each module's log,
    then its joined log with the folder's total."""
    lines = [f"== summary ({wall:.0f} s wall; logs in {LOGS.relative_to(ROOT)}/)"]
    for log, status, took in RESULTS:
        path = LOGS / log
        count = test_count(path.read_text(errors="replace")) if path.exists() else None
        lines.append(f"  {status:4} {took:5.0f} s  {log}" + ("" if count is None else f"  ({count} tests)"))
    return "\n".join(lines)


def main(argv=None):
    sys.stdout.reconfigure(line_buffering=True)  # step lines show as they happen in a redirected log
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    pick = ap.add_mutually_exclusive_group()
    pick.add_argument("--only", help="comma-separated steps: " + ", ".join(STEPS))
    pick.add_argument("--changed", nargs="?", const="origin/main", metavar="BASE",
                      help="the steps `git diff BASE...HEAD` and the uncommitted changes need (BASE: origin/main)")
    ap.add_argument("--firmware-dir", help="build against this firmware checkout instead of the submodule")
    ap.add_argument("--jobs", type=int, default=os.cpu_count(), help="build jobs per build (default: the CPUs)")
    ap.add_argument("--test-jobs", type=int, default=default_test_jobs(),
                    help="test folders at once, across both suites (default: the CPUs, up to 4)")
    ap.add_argument("--serial", action="store_true",
                    help="one step and one test folder at a time, in order (the old way)")
    ap.add_argument("--allow-dirty", action="store_true",
                    help="run on uncommitted changes or a firmware off its pin (local iteration; never the gate run)")
    a = ap.parse_args(argv)
    t0 = time.monotonic()
    head = subprocess.run(["git", "-C", str(ROOT), "rev-parse", "HEAD"], capture_output=True, text=True).stdout.strip()
    print(f"HEAD {head}")
    problems = checkout_problems(ROOT, a.firmware_dir)
    for problem in problems:
        print(f"{'warning' if a.allow_dirty else 'FAIL'}: {problem}", file=sys.stderr)
    if problems and not a.allow_dirty:
        print("The gate checks what is committed: commit or stash it, or pass --allow-dirty to iterate locally.",
              file=sys.stderr)
        return 1
    if a.changed:
        try:
            paths, steps, reasons = select_changed(a.changed, a.firmware_dir)
        except StepFailed as e:
            print(f"FAIL --changed: {e}", file=sys.stderr)
            return 1
        print(f"--changed against {a.changed}: {len(paths)} paths, steps {', '.join(steps)}")
        for reason in reasons:
            print(f"  {reason}")
    else:
        steps = a.only.split(",") if a.only else list(STEPS)
    unknown = [s for s in steps if s not in STEPS]
    if unknown:
        ap.error(f"unknown step(s): {', '.join(unknown)}")
    stop = threading.Event()
    checker = Checker(a.firmware_dir, a.jobs, 1 if a.serial else a.test_jobs, stop, serial=a.serial)
    passed = set()
    failures = run_steps(steps, {s: (lambda s=s: STEPS[s](checker)) for s in steps}, serial=a.serial, stop=stop,
                         passed=passed)
    save_durations()
    print(summary(time.monotonic() - t0))
    if failures:
        for step, message in failures.items():
            print(f"FAIL {step}: {message}", file=sys.stderr)
        not_run = [s for s in steps if s not in failures and s not in passed]
        if not_run:
            print(f"not run after the failure: {', '.join(not_run)}", file=sys.stderr)
        return 1
    print(f"PASS ({', '.join(steps)}) in {time.monotonic() - t0:.0f} s")
    return 0


if __name__ == "__main__":
    sys.exit(main())
