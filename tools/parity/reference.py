"""The Reference side (spec §9, §9.1): many presets per delugemu boot, under icount.

    python3 -m tools.parity.reference JOB.json      (run by tools.parity, one process per delugemu instance)

A job is one boot: the test-port ELF, the master card image, and a list of presets, each with its script, the local
files to put on the card (the preset and its samples) and where its WAV and metadata go. The worker clones the master
card, writes the files the clone lacks, boots delugemu with gen_emu.py's boot() and session (test port on, icount),
sends the session lines once, then per preset: the load (waited out by its preset_loaded event), the play lines, and
the capture, read from delugemu's SSIF dump. It asks the test port for its state on a fixed grid of the capture's
virtual time, one request every STATE_EVERY_MS (50 ms) from the first, and keeps the highest cpu_direness: a Reference
rendered above 0 is refused (spec §9.5). The firmware takes 1 off cpuDireness only once 125 ms of audio have passed
since it last changed (audio_engine.cpp, kSampleRate >> 3), so a spike is seen if no span from one request to the
next reply is longer than that (the firmware answers somewhere between the two). capture() records the longest such
span, and a Reference whose longest span is over DIRENESS_HOLD_MS is refused too. Each preset's WAV and its metadata
JSON go to a temporary name and are renamed into place only when the preset is done, so the cache never holds half a
Reference.

Before each load the worker runs delugemu until its output is silent (settle()): the Engine, booted fresh for every
render, starts from silence. (In a shared boot the last preset's tail ran into the next lead-in.) It waits before the
load, not after it: a free-running LFO's phase at the first note follows the time from the load, and the Engine
plays at once. A Reference whose lead-in never falls silent is refused.

Each preset gets a delugemu boot of its own (PRESETS_PER_BOOT). Settling to silence isn't enough: some state
outlives a preset in one boot (with its reverb send, GEN Melodica rendered third in a boot was 7.4 dB off the Engine
in its 10 ms envelope; alone in a fresh boot, 0.12 dB). The Engine boots fresh for every render, so the Reference
does too. A boot costs about 3 s of wall time against about 30 s for the capture.

A preset that raises (a test port that stops answering, a frozen firmware) gets failed metadata and ends its boot;
after MAX_BROKEN_BOOTS boots in a row that ended so, the job gives up on the rest. The job's deadline (SIGALRM) and SIGTERM from the
driver raise JobAbort, which no preset catches, so the `finally` that closes delugemu always runs. A job runs one boot
at a time, and the driver holds one of the machine's SLOTS parity slots for the whole worker (driver.run_held(),
emu_slots.take() on SLOT_FOLDER, an flock pool shared by every parity run), so the deadline starts once it is held.
"""

import argparse
import array
import json
import os
import signal
import sys
import time
from pathlib import Path

from tools.parity import firmware, script as scripts, wavfile

STATE_EVERY_MS = 50  # virtual time between state requests, on a fixed grid (a reply takes 10-30 ms more)
DIRENESS_HOLD_MS = 125  # a cpuDireness rise holds at least this long (audio_engine.cpp, kSampleRate >> 3)
SETTLE_STEP_MS = 100  # the silence settle() waits for: a whole step of it
SETTLE_LIMIT_MS = 30000  # a tail still sounding after this refuses the Reference
SILENT_PEAK = 1 << 11  # S32 samples: -120 dBFS; the firmware's idle output is exact zeros
CARD_NAME = "card.img"  # the job's card clone in its folder: the driver's marker for what the worker launched
STATE_LIMIT_STEPS = 200  # LINK_STEP_MS steps a state reply may take
PRESETS_PER_BOOT = 1  # a fresh boot per preset: no state carried from the last one (see the docstring)
MAX_BROKEN_BOOTS = 3  # boots in a row that ended on a preset that raised: the emulator is broken, stop
SLOTS = 4  # delugemu instances at once on this machine, across every parity run (spec §9.2, the shared Mac)
SLOT_FOLDER = Path.home() / ".cache" / "deluge-engine" / "parity-slots"


class JobAbort(BaseException):
    """The job's deadline or the driver's SIGTERM: ends the job, never caught per preset."""


def _abort(signum, _frame):
    raise JobAbort(f"signal {signal.Signals(signum).name}")


def _modules(fw):
    sys.path.insert(0, str(firmware.scripts_dir(fw)))
    import deluge_probe  # noqa: E402
    import fat_image  # noqa: E402
    import gen_emu  # noqa: E402
    import preset_emu  # noqa: E402

    return deluge_probe, fat_image, gen_emu, preset_emu


def prepare_card(fat_image, gen_emu, master, card, files):
    """Clones `master` to `card` and writes each (card path, local file) the clone lacks or holds different bytes
    of. Returns how many files it wrote."""
    gen_emu.clone_card(master, card)
    written = 0
    with fat_image.FatImage(card) as image:
        for card_path, local in files:
            data = Path(local).read_bytes()
            if image.exists(card_path) and image.read_file(card_path) == data:
                continue
            image.write_file(card_path, data)
            written += 1
    return written


def stepped_state(deluge_probe, gen_emu, emu):
    """The test port's state under icount: the request, then the VM in LINK_STEP_MS steps until the reply.
    (TestPort.state() waits on the wall clock, which never moves a stopped VM.)"""
    port = emu.port
    seq = port._next_seq()
    port.link.send(deluge_probe.HDR + [0x02, deluge_probe.STATE, seq] + port.key + [0xF7])
    for _ in range(STATE_LIMIT_STEPS):
        emu.wait(gen_emu.LINK_STEP_MS)
        msg = port.receive_until(
            lambda m: m[:6] == deluge_probe.HDR + [0x02]
            and m[6] in (deluge_probe.STATUS_REPLY, deluge_probe.STATE_REPLY)
            and m[7] == seq,
            0.005,
        )
        if msg is None:
            continue
        if msg[6] == deluge_probe.STATUS_REPLY:
            raise RuntimeError("state: status " + str(msg[8]))
        return json.loads(bytes(msg[8:-1]).decode("ascii"))
    raise TimeoutError("no reply to the test port's state request")


class StateSampler:
    """The capture's state samples: the highest cpu_direness and voice count, and the longest span from one request
    to the next reply (ms of virtual time), the longest a direness spike could go unseen. It takes every state request
    from the start sample's on (start_sample()), so the play lines' injects are inside a span it measures."""

    def __init__(self, deluge_probe, gen_emu, emu):
        self.probe, self.gen_emu, self.emu = deluge_probe, gen_emu, emu
        self.direness = 0
        self.voices = 0
        self.gap_ms = 0.0
        self.last_request = None
        self.state = None  # the last reply

    def due(self):
        """Whether STATE_EVERY_MS has passed since the last request."""
        return self.last_request is not None and self.emu.t - self.last_request >= STATE_EVERY_MS * self.gen_emu.MS

    def sample(self):
        """Asks for the state now. Returns the request's virtual time (ns); the reply is in self.state."""
        request = self.emu.t
        state = self.state = stepped_state(self.probe, self.gen_emu, self.emu)
        if self.last_request is not None:
            self.gap_ms = max(self.gap_ms, (self.emu.t - self.last_request) / self.gen_emu.MS)
        self.last_request = request
        self.direness = max(self.direness, int(state.get("cpu_direness", 0)))
        self.voices = max(self.voices, int(state.get("voices", 0)))
        return request


def settle(gen_emu, emu):
    """Runs the emulator until a whole SETTLE_STEP_MS of its output is silent (peak under SILENT_PEAK). Returns the
    milliseconds it ran, or None if it was still sounding after SETTLE_LIMIT_MS."""
    waited = 0
    while waited < SETTLE_LIMIT_MS:
        pos = emu.dump_size()
        emu.wait(SETTLE_STEP_MS)
        waited += SETTLE_STEP_MS
        frames = (emu.dump_size() - pos) // gen_emu.FRAME
        if frames <= 0:
            continue
        samples = array.array("i")
        samples.frombytes(emu.audio(pos, frames / wavfile.RATE)[: frames * gen_emu.FRAME])
        if max(max(samples, default=0), -min(samples, default=0)) <= SILENT_PEAK:
            return waited
    return None


def start_sample(sampler):
    """The firmware's audio sample timer now, from the test port's state (the sampler's first request, so its
    cpu_direness counts): the request goes out, the firmware reads the timer somewhere before its reply, and the play
    lines go in at the reply. So the middle of that span."""
    request = sampler.sample()
    return int(sampler.state["sample_timer"]) + round((sampler.emu.t - request) / sampler.gen_emu.MS
                                                      * wavfile.RATE / 1000 / 2)


def capture(mods, emu, lines):
    """Loads and plays one script. Returns {"event": the load event, "pcm": S32LE, "direness": the highest
    cpu_direness, "voices": the voices peak, "gap_ms": the longest sampling gap, "settle_ms": ms waited for silence
    before the load (None if it never came), "start_sample": the firmware's audio sample timer as the play lines went
    in (the Engine plays from the same, render --start-sample)}."""
    deluge_probe, _, gen_emu, preset_emu = mods
    load_line, play = lines[0], scripts.play_lines(lines)
    kind, path = load_line.split(" ", 2)[1:]
    settled = settle(gen_emu, emu)  # before the load: nothing of it runs on into the capture
    event = preset_emu.load(emu, kind, path)
    if event is None or not event.startswith("preset_loaded "):
        return {"event": event, "pcm": b"", "direness": None, "voices": None, "gap_ms": None, "settle_ms": settled,
                "start_sample": None}
    sampler = StateSampler(deluge_probe, gen_emu, emu)
    started = start_sample(sampler)
    start = emu.dump_size()
    for n, line in enumerate(play):
        if n and sampler.due():  # the injects take ~10 ms each: keep the grid's spans through them
            sampler.sample()
        preset_emu.inject(emu, line)
    ms = scripts.played_ms(play)
    end = emu.t + ms * gen_emu.MS
    while True:
        request = sampler.sample()
        if emu.t >= end:
            break
        emu.run_to(min(end, request + STATE_EVERY_MS * gen_emu.MS))  # the grid: a slow reply doesn't shift it
    gen_emu.run_for_audio(emu, start, ms / 1000)
    sampler.sample()
    return {"event": event, "pcm": emu.audio(start, ms / 1000), "direness": sampler.direness,
            "voices": sampler.voices, "gap_ms": sampler.gap_ms, "settle_ms": settled, "start_sample": started}


def reference_meta(preset, event, frames, direness, voices, wall, boot_s, before, error=None, gap_ms=None,
                   settle_ms=0, start_sample=None):
    """The metadata saved with a Reference. ok only when the preset loaded, audio came out and cpu_direness stayed 0
    for the whole capture (spec §9.5: a Reference rendered above 0 is refused), sampled often enough to know it
    (`gap_ms`, the longest span from one state request to the next reply, at most DIRENESS_HOLD_MS)."""
    gap_bad = gap_ms is not None and gap_ms > DIRENESS_HOLD_MS
    loud = bool(frames) and settle_ms is None
    meta = {
        "card_path": preset["card_path"],
        "kind": preset["kind"],
        "key": preset["key"],
        "load_event": event,
        "cpu_direness": direness,
        "voices_peak": voices,
        "direness_gap_ms": round(gap_ms, 1) if gap_ms is not None else None,
        "settle_ms": settle_ms,
        "start_sample": start_sample,
        "wall_seconds": round(wall, 3),
        "boot_wall_seconds": round(boot_s, 3) if boot_s is not None else None,
        "audio_seconds": scripts.played_ms(scripts.play_lines(preset["script"])) / 1000,
        "frames": frames,
        "presets_before_in_boot": before,
        "ok": bool(frames) and direness == 0 and not gap_bad and not loud,
    }
    if error:
        meta["error"] = error
    elif not frames:
        meta["error"] = f"load failed: {event or 'no preset_load event'}"
    elif direness != 0:
        meta["error"] = f"cpu_direness {direness} during the capture: refused (spec 9.5)"
    elif loud:
        meta["error"] = f"the last preset's tail never fell silent in {SETTLE_LIMIT_MS} ms: the lead-in isn't silent"
    elif gap_bad:
        meta["error"] = (f"direness sampling gap {gap_ms:.0f} ms is over {DIRENESS_HOLD_MS} ms: a spike could hide "
                         "(spec 9.5)")
    return meta


def publish(tmp_wav, wav, meta, meta_path):
    tmp_meta = Path(str(meta_path) + ".tmp")
    tmp_meta.write_text(json.dumps(meta, indent=1, sort_keys=True) + "\n")
    if tmp_wav is not None:
        os.replace(tmp_wav, wav)
    os.replace(tmp_meta, meta_path)


def run_boot(mods, job, card, tag, presets, log):
    """One delugemu boot that renders `presets` in order. Returns (the presets it didn't get to, whether one raised):
    those after one that raised (it has failed metadata), or [] when it got through them all."""
    _deluge_probe, _fat_image, gen_emu, preset_emu = mods
    out = Path(job["scratch"])
    args = argparse.Namespace(card=job["sd_image"], delugemu=job["delugemu"], qemu=job["qemu"])
    t_boot = time.monotonic()
    emu = gen_emu.boot(args, job["elf"], str(out), tag, card=str(card), test_port=True)
    boot_s = time.monotonic() - t_boot
    log(f"boot {tag}: {boot_s:.1f} s wall")
    try:
        for line in scripts.SESSION_LINES:
            preset_emu.inject(emu, line)
        for n, preset in enumerate(presets):
            t = time.monotonic()
            try:
                got = capture(mods, emu, preset["script"])
            except Exception as error:  # noqa: BLE001 - the firmware or the link broke: this boot is done
                meta = reference_meta(preset, None, 0, None, None, time.monotonic() - t, None, n,
                                      error=f"{type(error).__name__}: {error}")
                publish(None, preset["wav"], meta, preset["meta"])
                log(f"FAIL {preset['card_path']}: {meta['error']}; ending this boot")
                return presets[n + 1:], True
            wall = time.monotonic() - t
            meta = reference_meta(preset, got["event"], len(got["pcm"]) // gen_emu.FRAME, got["direness"],
                                  got["voices"], wall, boot_s if n == 0 else None, n, gap_ms=got["gap_ms"],
                                  settle_ms=got["settle_ms"], start_sample=got["start_sample"])
            tmp_wav = None
            if meta["ok"]:
                tmp_wav = Path(preset["wav"] + ".tmp")
                wavfile.write_s32_as_24(tmp_wav, got["pcm"])
            publish(tmp_wav, preset["wav"], meta, preset["meta"])
            log(f"{'ok' if meta['ok'] else 'FAIL'} {preset['card_path']}: {wall:.1f} s wall, direness "
                f"{got['direness']}, start sample {got['start_sample']}"
                + (f", {meta['error']}" if not meta["ok"] else ""))
        return [], False
    finally:
        t_close = time.monotonic()
        emu.close()
        log(f"closed delugemu in {time.monotonic() - t_close:.1f} s wall")
        for attempt in range(1, 4):
            dump = out / (gen_emu.boot_name(tag, attempt) + ".s32")
            if dump.exists():
                os.remove(dump)


def run_presets(presets, boot, per_boot=PRESETS_PER_BOOT):
    """Renders `presets` `per_boot` to a boot (`boot(group, n)` returns (left, raised)). Returns the presets left
    once MAX_BROKEN_BOOTS boots in a row have ended on one that raised ([] when all were tried)."""
    queue, n, broken = list(presets), 0, 0
    while queue:
        n += 1
        left, raised = boot(queue[:per_boot], n)
        queue = left + queue[per_boot:]
        broken = broken + 1 if raised else 0
        if broken >= MAX_BROKEN_BOOTS:
            return queue
    return []


def run_job(job):
    signal.signal(signal.SIGTERM, _abort)
    signal.signal(signal.SIGALRM, _abort)
    if job.get("deadline_s"):
        signal.alarm(int(job["deadline_s"]))
    fw = Path(job["firmware_dir"])
    mods = _modules(fw)
    _deluge_probe, fat_image, gen_emu, _preset_emu = mods
    out = Path(job["scratch"])
    out.mkdir(parents=True, exist_ok=True)
    card = out / CARD_NAME
    log = gen_emu.log
    remaining = list(job["presets"])
    try:
        files = [(p, local) for preset in remaining for p, local in preset["files"]]
        t0 = time.monotonic()
        written = prepare_card(fat_image, gen_emu, job["sd_image"], str(card), files)
        log(f"card: cloned, wrote {written} files in {time.monotonic() - t0:.1f} s")
        remaining = run_presets(remaining, lambda group, n: run_boot(mods, job, card, f"{job['tag']}-b{n}", group,
                                                                     log))
        for preset in remaining:
            meta = reference_meta(preset, None, 0, None, None, 0.0, None, -1,
                                  error=f"not run: {MAX_BROKEN_BOOTS} boots in a row ended on a failed preset")
            publish(None, preset["wav"], meta, preset["meta"])
    finally:
        signal.alarm(0)
        if card.exists():
            os.remove(card)
    failed = sum(1 for p in job["presets"] if not json.loads(Path(p["meta"]).read_text()).get("ok"))
    return 1 if failed else 0


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("job", help="the job JSON tools.parity wrote")
    args = p.parse_args(argv)
    with open(args.job) as fh:
        job = json.load(fh)
    sys.exit(run_job(job))


if __name__ == "__main__":
    main()
