"""Child processes with a deadline that leave nothing behind.

`subprocess.run(timeout=...)` kills only the process it started. A Reference worker starts delugemu through
gen_emu.launch_with_midi(), which puts run.sh and qemu in a session of their own, so killing the worker left qemu
running for ever (paused, holding its memory and one of the machine's delugemu instances). run_bounded() starts the
child in its own process group and, past the deadline, sends the group SIGTERM (a worker turns it into an exception,
so its `finally` closes the emulator), waits `grace`, then SIGKILL. It then kills every process whose command line
holds `marker`: the driver passes the job's card clone (`job_dir/card.img`), which is in run.sh's and qemu's
arguments, so whatever the worker launched goes too, in whatever session it is. Not the job folder: a user's
`tail -f job0/worker.log | grep ...` names that too, and must survive.
"""

import os
import signal
import subprocess
import time

GRACE_S = 30


def marked_processes(marker, exclude=()):
    """[(pid, pgid)] of the processes whose command line contains `marker`, but not those in `exclude`."""
    out = subprocess.run(["ps", "-A", "-o", "pid=,pgid=,command="], capture_output=True, text=True,
                         check=False).stdout
    found = []
    for line in out.splitlines():
        parts = line.split(None, 2)
        if len(parts) < 3 or marker not in parts[2]:
            continue
        pid, pgid = int(parts[0]), int(parts[1])
        if pid not in exclude and pid != os.getpid():
            found.append((pid, pgid))
    return found


def kill_marked(marker, grace=5.0, exclude=()):
    """Stops every process whose command line contains `marker`, and the process group of each that leads one:
    SIGTERM, then SIGKILL after `grace`. Returns how many processes it found."""
    found = marked_processes(marker, exclude)
    if not found:
        return 0
    # A group goes whole only when its leader is one of the matched processes (run.sh's session): a matched process
    # in some other group (a pipeline a user started, say) goes alone.
    pids = {pid for pid, _ in found}
    groups = {pgid for _, pgid in found if pgid in pids and pgid != os.getpgid(0)}
    for sig in (signal.SIGTERM, signal.SIGKILL):
        for pgid in groups:
            _signal_group(pgid, sig)
        for pid, _ in found:
            _signal(pid, sig)
        end = time.monotonic() + grace
        while time.monotonic() < end and marked_processes(marker, exclude):
            time.sleep(0.2)
        if not marked_processes(marker, exclude):
            break
    return len(found)


def _signal(pid, sig):
    try:
        os.kill(pid, sig)
    except (ProcessLookupError, PermissionError):
        pass


def _signal_group(pgid, sig):
    try:
        os.killpg(pgid, sig)
    except (ProcessLookupError, PermissionError):
        pass


def run_bounded(cmd, *, timeout, grace=GRACE_S, marker=None, cwd=None, env=None, stdout=None, stderr=None,
                capture=False):
    """Runs `cmd` in its own process group. Returns (exit code, or "timeout"; captured stderr if `capture`).
    Past `timeout`: SIGTERM to the group, `grace` seconds, SIGKILL. Whatever the exit, processes whose command line
    holds `marker` are then stopped too (see kill_marked)."""
    if capture:
        stdout, stderr = subprocess.PIPE, subprocess.PIPE
    proc = subprocess.Popen([str(c) for c in cmd], cwd=cwd, env=env, stdin=subprocess.DEVNULL, stdout=stdout,
                            stderr=stderr, start_new_session=True, text=capture or None)
    code, err = None, ""
    try:
        try:
            out, err = proc.communicate(timeout=timeout)
            code = proc.returncode
        except subprocess.TimeoutExpired:
            code = "timeout"
            _signal_group(proc.pid, signal.SIGTERM)
            try:
                out, err = proc.communicate(timeout=grace)
            except subprocess.TimeoutExpired:
                _signal_group(proc.pid, signal.SIGKILL)
                out, err = proc.communicate()
    finally:
        if proc.poll() is None:  # an exception in this thread: never leave the child behind
            _signal_group(proc.pid, signal.SIGKILL)
            proc.wait()
        if marker:
            kill_marked(marker, exclude=(proc.pid,))
    return code, (err or "") if capture else ""
