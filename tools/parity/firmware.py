"""The Reference firmware: the ARM build with the test port, from the commit the submodule pins (spec §9, §9.1).

The ELF is built once per firmware commit, in ~/.cache/deluge-engine/references/<commit>/build, with the firmware's
own CMake and its dbt toolchain. A checkout with uncommitted changes to tracked files is refused: a Reference is
keyed by commit, so it must be built from exactly that commit.
"""

import os
import shlex
import subprocess
from pathlib import Path

from tools.parity import procs

ROOT = Path(__file__).resolve().parents[2]
BUILD_TIMEOUT_S = 3600


def firmware_dir():
    """The firmware checkout: DELUGE_FIRMWARE_DIR, or the submodule."""
    return Path(os.environ.get("DELUGE_FIRMWARE_DIR", ROOT / "firmware")).resolve()


def scripts_dir(fw=None):
    """The firmware's scripts/generative, whose gen_emu.py and preset_emu.py the Reference driver reuses."""
    return (fw or firmware_dir()) / "scripts" / "generative"


def commit(fw=None):
    """The firmware checkout's HEAD commit. Raises if it has changes, tracked or untracked (not ignored): the
    Reference cache is keyed by commit, so a build from a dirty tree would be cached under the wrong key. Untracked
    files count because the firmware's CMake globs its sources: a stray .cpp is compiled in."""
    fw = fw or firmware_dir()
    head = subprocess.run(["git", "-C", str(fw), "rev-parse", "HEAD"], check=True, capture_output=True,
                          text=True).stdout.strip()
    dirty = subprocess.run(["git", "-C", str(fw), "status", "--porcelain", "--untracked-files=normal"], check=True,
                           capture_output=True, text=True).stdout.strip()
    if dirty:
        raise RuntimeError(f"the firmware checkout {fw} has uncommitted changes; a Reference is built from a commit:\n"
                           + dirty)
    return head


def commit_or_none(fw=None):
    """The checkout's HEAD commit, dirty or not; None if it isn't a git checkout (for a report's header only)."""
    fw = fw or firmware_dir()
    r = subprocess.run(["git", "-C", str(fw), "rev-parse", "HEAD"], capture_output=True, text=True, check=False)
    return r.stdout.strip() or None if r.returncode == 0 else None


def toolchain_root(fw=None):
    """The directory whose toolchain/current holds the dbt toolchain: the checkout's own, else
    ~/source/deluge-generative's (a submodule or worktree has none of its own)."""
    fw = fw or firmware_dir()
    for base in (fw, Path.home() / "source" / "deluge-generative"):
        if (base / "toolchain" / "current" / "arm-none-eabi-gcc").is_dir():
            return base
    raise RuntimeError("no dbt toolchain: run ./dbt once in ~/source/deluge-generative")


def elf_path(cache_root, sha):
    return Path(cache_root) / sha / "build" / "Release" / "deluge.elf"


def build_elf(cache_root, fw=None, log=print):
    """Builds (incrementally) the test-port Release firmware for the checkout's commit and returns its ELF path.
    Output goes to <cache_root>/<commit>/build.log."""
    fw = fw or firmware_dir()
    sha = commit(fw)
    build = Path(cache_root) / sha / "build"
    elf = elf_path(cache_root, sha)
    build.parent.mkdir(parents=True, exist_ok=True)
    stamp = build.parent / "elf.ok"
    if elf.exists() and stamp.exists():
        return elf
    env = dict(os.environ, DBT_TOOLCHAIN_PATH=str(toolchain_root(fw)), DBT_NO_SYNC="1")
    steps = []
    if not (build / "CMakeCache.txt").exists():
        steps.append(f"cmake -B {shlex.quote(str(build))} -S {shlex.quote(str(fw))} -G 'Ninja Multi-Config' "
                     "-DCMAKE_CROSS_CONFIGS:STRING=all '-DCMAKE_DEFAULT_CONFIGS=Debug;Release' "
                     "-DENABLE_SYSEX_TEST:BOOL=ON")
    steps.append(f"cmake --build {shlex.quote(str(build))} --config Release --target deluge")
    log_path = build.parent / "build.log"
    log(f"building the test-port firmware {sha[:9]} (log: {log_path})")
    with open(log_path, "a") as out:
        for step in steps:
            out.write(f"$ ./dbt exec {step}\n")
            out.flush()
            # Its own process group, stopped whole on a timeout: dbt, cmake and ninja's compilers with it.
            code, _ = procs.run_bounded([str(fw / "dbt"), "exec", step], timeout=BUILD_TIMEOUT_S, grace=10, cwd=fw,
                                        env=env, stdout=out, stderr=subprocess.STDOUT)
            if code:
                raise RuntimeError(f"firmware build failed (exit {code}); see {log_path}")
    if not elf.exists():
        raise RuntimeError(f"the firmware build made no {elf}")
    stamp.write_text(sha + "\n")
    return elf
