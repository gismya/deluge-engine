#!/usr/bin/env python3
"""Run the firmware's own test-port scripts against the Engine (spec §3.7), as the firmware's test_port_emu.py runs
them against delugemu: `deluge-engine probe` carries the DIN MIDI port over UDP, and the firmware's deluge_probe.py
(unchanged, from the firmware checkout) drives it with --udp ports. One Engine boot runs every --script in order.

    python3 tools/probe_run.py --card FOLDER --script perform_skeleton.txt [--script ...] [--pace 1]

Each --script is a path, or a name under the firmware's scripts/generative/. The probe times its expects by the wall
clock, so scripts need --pace 1 (at 4 most pass, at 10 some fail). Hardware-only expects are skipped, as under
delugemu. Every run has a wall-clock limit (--timeout); the Engine is stopped (SIGTERM, then SIGKILL) at the end.
Exit status 0 only when every script ran with 0 failed expects and the Engine ended cleanly.
"""

import argparse
import os
import re
import signal
import socket
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
READY_TIMEOUT_S = 60  # boot and card image build
STOP_GRACE_S = 10


def free_udp_port():
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]
    s.close()
    return port


def default_engine():
    build = os.environ.get("DELUGE_ENGINE_BUILD")
    return str(Path(build) / "deluge-engine") if build else str(ROOT / "build/release/deluge-engine")


def load_probe(firmware_dir):
    scripts = Path(firmware_dir) / "scripts" / "generative"
    if not (scripts / "deluge_probe.py").exists():
        sys.exit(f"probe_run: no deluge_probe.py under {scripts}")
    sys.path.insert(0, str(scripts))
    import deluge_probe  # noqa: E402 - from the firmware checkout

    return deluge_probe, scripts


def stop(proc):
    """SIGTERM (the Engine's probe ends its loop and exits 0), then SIGKILL. Returns the exit status."""
    if proc.poll() is None:
        proc.send_signal(signal.SIGTERM)
        try:
            return proc.wait(timeout=STOP_GRACE_S)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait()
            return -signal.SIGKILL
    return proc.returncode


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--script", action="append", default=[], required=True)
    ap.add_argument("--card", help="card folder (built into a cached card image by the Engine)")
    ap.add_argument("--card-image", help="a FAT32 card image instead of --card")
    ap.add_argument("--card-cache", help="the Engine's card image cache folder")
    ap.add_argument("--engine", default=default_engine())
    ap.add_argument("--firmware-dir", default=os.environ.get("DELUGE_FIRMWARE_DIR", str(ROOT / "firmware")),
                    help="where deluge_probe.py and the scripts come from (default: the submodule)")
    ap.add_argument("--pace", type=float, default=1.0, help="virtual seconds per wall second (default 1)")
    ap.add_argument("--events", default=None, help="regex: print each script's matching test events")
    ap.add_argument("--timeout", type=float, default=600, help="wall-clock limit for the whole run, seconds")
    ap.add_argument("--log", default=None, help="the Engine's stderr goes here (default: this process's stderr)")
    a = ap.parse_args(argv)
    if bool(a.card) == bool(a.card_image):
        ap.error("give one of --card FOLDER or --card-image FILE")

    deluge_probe, scripts_dir = load_probe(a.firmware_dir)
    scripts = []
    for script in a.script:
        path = Path(script) if Path(script).exists() else scripts_dir / script
        if not path.exists():
            ap.error(f"no script {script} (looked in {scripts_dir})")
        scripts.append(str(path))

    listen, send = free_udp_port(), free_udp_port()
    # A backstop of its own: the Engine stops after the whole run's virtual time plus a margin, even if this script is
    # killed before it can stop the Engine.
    backstop = a.timeout * a.pace + 60
    cmd = [a.engine, "probe", "--din-udp", f"{listen}:{send}", "--pace", str(a.pace), "--audio", "null",
           "--seconds", f"{backstop:.0f}"]
    cmd += ["--card", a.card] if a.card else ["--card-image", a.card_image]
    if a.card_cache:
        cmd += ["--card-cache", a.card_cache]
    log = open(a.log, "w") if a.log else None
    t0 = time.monotonic()
    deadline = t0 + a.timeout
    print("[probe-run] " + " ".join(cmd), flush=True)
    proc = subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stderr=log or None)
    results = []
    port = None
    try:
        port = deluge_probe.wait_ready(lambda: deluge_probe.UdpLink(f"{listen}:{send}"), None,
                                       min(READY_TIMEOUT_S, a.timeout))
        port.on_hardware = False  # as under delugemu: hardware-only expects are skipped
        print(f"[probe-run] test port ready after {time.monotonic() - t0:.2f} s wall", flush=True)
        port.subscribe()
        pattern = deluge_probe.events_pattern(a.events) if a.events else None
        for i, script in enumerate(scripts):
            name = os.path.basename(script)
            if time.monotonic() > deadline:
                results += [(s, 1, 0, "skipped: --timeout reached") for s in scripts[i:]]
                break
            if proc.poll() is not None:
                results += [(s, 1, 0, f"skipped: the Engine exited ({proc.returncode})") for s in scripts[i:]]
                break
            start = time.monotonic()
            skipped_before = port.hardware_only_skipped
            try:
                failed, total = deluge_probe.run_one_script(port, script, out=lambda line, n=name: print(
                    f"[probe-run] {n}: {line}", flush=True), events=pattern)
                error = None
            except deluge_probe.ScriptStopped as exc:
                failed, total, error = exc.result()  # the stop counts as one more failed expect
            skipped = port.hardware_only_skipped - skipped_before
            results.append((script, failed, total, error))
            print(f"[probe-run] {deluge_probe.result_line(name, failed, total, error, skipped)} "
                  f"({time.monotonic() - start:.1f} s wall)", flush=True)
        try:
            port.subscribe(False)
        except Exception:  # noqa: BLE001 - the Engine may have gone
            pass
    except TimeoutError as exc:
        print(f"[probe-run] {exc}", flush=True)
        results.append(("(boot)", 1, 0, str(exc)))
    finally:
        rc = stop(proc)
        if port is not None and hasattr(port.link, "close"):
            port.link.close()
        if log:
            log.close()
    print(f"[probe-run] engine exit {rc}, {time.monotonic() - t0:.1f} s wall", flush=True)
    ok = rc == 0 and results and all(failed == 0 and error is None for _, failed, _, error in results)
    for script, failed, total, error in results:
        print(f"[probe-run] {deluge_probe.result_line(os.path.basename(script), failed, total, error)}")
    print("[probe-run] PASS" if ok else "[probe-run] FAIL", flush=True)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
