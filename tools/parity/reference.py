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

A Reference repeats to the byte only if every test-port exchange plays out at the same virtual times in every run
(exchange()): each request in the firmware's receive ring before the VM runs on (deliver(), which watches the ring's
write position rather than sleeping), each reply read in the step it was sent in, after a wall-clock wait long enough
for QEMU to hand it over (REPLY_WALL_S), and the play lines sent at a virtual time fixed by the load's own length
(load()), not by when the host read its event. Each exchange's steps are counted (Exchanges); a Reference where one took more than REPLY_STEPS
is refused, and the job renders it once more in a fresh boot. The first play line and the start sample's state request
go in together (start_play()), so the sample timer is read as the line is queued.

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
import re
import signal
import subprocess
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


REPLY_WALL_S = 0.5  # wall-clock time a reply the VM sent in a step may take to reach us (8 ms alone, 27 ms busy)
REPLY_STEPS = 1  # LINK_STEP_MS steps any test-port reply takes when the exchange went as it should
LOAD_MARGIN_MS = 200  # virtual time after the load's end (its event's ms=) before the play lines go in
LOAD_STEP_MS = 20  # virtual time between looks for the load's event
PLAY_BATCH = 4  # play lines queued per exchange (stepped_injects()); 8 took two link steps, 5 or fewer one


class Exchanges:
    """The test-port exchanges of one Reference and the LINK_STEP_MS steps each took. Under icount every exchange is
    the same in every run only if each reply is read in the step it was sent in (REPLY_STEPS): a reply read a step
    late moves every later line, and with them the start sample and the Reference's audio. `late` lists those that
    weren't, and reference_meta() refuses a Reference with any."""

    def __init__(self):
        self.count = 0
        self.max_steps = 0
        self.late = []  # "what: N steps"

    def add(self, what, steps, allowed=REPLY_STEPS):
        self.count += 1
        self.max_steps = max(self.max_steps, steps)
        if steps > allowed:
            self.late.append(f"{what}: {steps} steps")

    def summary(self):
        return {"count": self.count, "max_steps": self.max_steps, "late": list(self.late)}


MIDI_RX_CRDA = 0xE820055C  # delugemu's DMAC channel 13 (MIDI receive) CRDA: where its next byte goes in the ring
DELIVER_LIMIT_S = 10.0  # wall clock a request may take to reach the firmware's receive ring
DELIVER_POLL_S = 0.001


def _crda(emu):
    """The MIDI receive ring's write position, read over QMP while the VM is stopped."""
    return int(emu.s.q.hmp(f"xp /1wx {MIDI_RX_CRDA:#x}").split(":")[1].split()[0], 16)


def deliver(deluge_probe, emu, msg):
    """Sends `msg` to delugemu's DIN MIDI and returns once delugemu has put it in the firmware's receive ring, so it
    reaches the firmware at the virtual time the VM runs on from. (gen_emu's IcountLink sleeps 0.1 s and hopes: under
    load a request now and then went in a fraction of a ms into the next step, and the Reference moved.) QEMU reads
    the datagram and pushes all its bytes into the ring in one go, so the ring's write position moving means it's in."""
    before = _crda(emu)
    deluge_probe.UdpLink.send(emu.port.link, msg)
    end = time.monotonic() + DELIVER_LIMIT_S
    while _crda(emu) == before:
        if time.monotonic() > end:
            raise TimeoutError(f"delugemu didn't take a MIDI message in {DELIVER_LIMIT_S} s")
        time.sleep(DELIVER_POLL_S)


def _subscribe(deluge_probe, emu):
    deliver(deluge_probe, emu, deluge_probe.LOG_ON)


def _reply(deluge_probe, seq, codes):
    return lambda m: m[:6] == deluge_probe.HDR + [0x02] and m[6] in codes and m[7] == seq


def _send(deluge_probe, emu, command, payload):
    seq = emu.port._next_seq()
    deliver(deluge_probe, emu, deluge_probe.HDR + [0x02, command, seq] + emu.port.key + list(payload) + [0xF7])
    return seq


def exchange(deluge_probe, gen_emu, emu, what, sends, exchanges, limit=STATE_LIMIT_STEPS):
    """Sends each (command, payload, reply codes) of `sends` while the VM is stopped, so all reach the firmware at
    one virtual time, then runs the VM in LINK_STEP_MS steps until every reply is in. After each step it waits up to
    REPLY_WALL_S of wall clock for them: QEMU hands a reply to its UDP socket a few ms after the step ends (about 8 ms
    alone, up to 27 ms with 4 instances running), and a read that gave up sooner (deluge_probe's 5 ms) ran another
    step on about half the state requests, which moved everything after it. Returns the replies in order; records
    the steps in `exchanges` under `what`."""
    port = emu.port
    pending = [(n, _reply(deluge_probe, _send(deluge_probe, emu, command, payload), codes))
               for n, (command, payload, codes) in enumerate(sends)]
    replies = [None] * len(sends)
    for steps in range(1, limit + 1):
        emu.wait(gen_emu.LINK_STEP_MS)
        while pending:
            msg = port.receive_until(lambda m: any(match(m) for _, match in pending), REPLY_WALL_S)
            if msg is None:
                break
            n = next(n for n, match in pending if match(msg))
            replies[n] = msg
            pending = [(k, match) for k, match in pending if k != n]
        if not pending:
            exchanges.add(what, steps)
            return replies
    raise TimeoutError(f"no reply to {what} in {limit} steps of {gen_emu.LINK_STEP_MS} ms")


def _state(deluge_probe, msg):
    if msg[6] == deluge_probe.STATUS_REPLY:
        raise RuntimeError("state: status " + str(msg[8]))
    return json.loads(bytes(msg[8:-1]).decode("ascii"))


def _queued(deluge_probe, line, msg):
    if msg[8] != deluge_probe.QUEUED:
        raise RuntimeError(f"test port: {deluge_probe.InjectRejected(line, msg[8])}")


def _state_send(deluge_probe):
    return deluge_probe.STATE, [], (deluge_probe.STATUS_REPLY, deluge_probe.STATE_REPLY)


def _inject_send(deluge_probe, line):
    return deluge_probe.INJECT, line.encode("ascii"), (deluge_probe.STATUS_REPLY,)


def stepped_state(deluge_probe, gen_emu, emu, exchanges):
    """The test port's state under icount (TestPort.state() waits on the wall clock, which never moves a stopped
    VM)."""
    (msg,) = exchange(deluge_probe, gen_emu, emu, "state", [_state_send(deluge_probe)], exchanges)
    return _state(deluge_probe, msg)


def stepped_inject(deluge_probe, gen_emu, emu, line, exchanges):
    """Queues one line under icount (as gen_emu.send_recipe(), whose 5 ms read loses replies; see exchange())."""
    _subscribe(deluge_probe, emu)
    (msg,) = exchange(deluge_probe, gen_emu, emu, repr(line), [_inject_send(deluge_probe, line)], exchanges,
                      gen_emu.REPLY_LIMIT_MS // gen_emu.LINK_STEP_MS)
    _queued(deluge_probe, line, msg)


def stepped_injects(deluge_probe, gen_emu, emu, lines, exchanges):
    """Queues `lines` in one exchange: all reach the firmware at one virtual time (deliver() puts each in the receive
    ring before the next), and their replies come back in its step. A Kit's 35 play lines went in one a step (~14 ms
    each with the state requests), close to the 500 ms lead-in; in PLAY_BATCH they're in about 120 ms."""
    _subscribe(deluge_probe, emu)
    replies = exchange(deluge_probe, gen_emu, emu, f"{len(lines)} lines from {lines[0]!r}",
                       [_inject_send(deluge_probe, line) for line in lines], exchanges,
                       gen_emu.REPLY_LIMIT_MS // gen_emu.LINK_STEP_MS)
    for line, msg in zip(lines, replies):
        _queued(deluge_probe, line, msg)


def stepped_start(deluge_probe, gen_emu, emu, line, exchanges):
    """Queues `line` and asks for the state in the same step (see start_play()). Returns the state."""
    _subscribe(deluge_probe, emu)
    queued, reply = exchange(deluge_probe, gen_emu, emu, f"{line!r} with the start sample's state",
                             [_inject_send(deluge_probe, line), _state_send(deluge_probe)], exchanges)
    _queued(deluge_probe, line, queued)
    return _state(deluge_probe, reply)


LOAD_MS = re.compile(r"\bms=(\d+)\b")


def load(mods, emu, kind, path, exchanges, limit_s=30, done=None):
    """Sends "load KIND PATH" (song, synth or kit), waits for its song_loaded / preset_loaded (or *_load_failed) event
    (None after `limit_s` of virtual time), and returns it without its time stamp. The VM then stands at a virtual time
    fixed by the load's own length (the event's ms=, firmware time): LOAD_MARGIN_MS after it ended, on the LOAD_STEP_MS
    grid from the load line. The event is read on the wall clock and may be read a step or two late; that no longer
    moves the play lines. One read later than the margin is recorded in `exchanges` as late. When `done` is a list,
    appends the virtual time (ns) the load finished (`sent + LINK_STEP_MS + ms`)."""
    deluge_probe, _, gen_emu, _ = mods
    prefix, ok_prefix = ("song_load", "song_loaded ") if kind == "song" else ("preset_load", "preset_loaded ")
    seen = len(emu.port.events)  # a short load sends its event before the inject's reply is read
    sent = emu.t
    stepped_inject(deluge_probe, gen_emu, emu, f"load {kind} {path}", exchanges)
    end = sent + limit_s * gen_emu.SEC
    while True:
        emu.port.pump(0.01)
        event = next((line.partition(": ")[2] for line in emu.port.events[seen:]
                      if line.partition(": ")[2].startswith(prefix)), None)
        if event is not None:
            break
        seen = len(emu.port.events)
        if emu.t >= end:
            gen_emu.log(f"no {prefix} event in {limit_s} s of virtual time")
            return None
        emu.wait(LOAD_STEP_MS)
    took = LOAD_MS.search(event)
    if not event.startswith(ok_prefix) or took is None:
        return event
    if done is not None:
        done.append(sent + (gen_emu.LINK_STEP_MS + int(took.group(1))) * gen_emu.MS)
    after = gen_emu.LINK_STEP_MS + int(took.group(1)) + 1 + LOAD_MARGIN_MS  # taken in the inject's step; ms rounds down
    ready = sent + -(-after // LOAD_STEP_MS) * LOAD_STEP_MS * gen_emu.MS
    if emu.t > ready:
        exchanges.add(f"the load's event, read {(emu.t - ready) / gen_emu.MS:.0f} ms past its margin", 2, 1)
    else:
        emu.run_to(ready)
    return event


class StateSampler:
    """The capture's state samples: the highest cpu_direness and voice count, and the longest span from one request
    to the next reply (ms of virtual time), the longest a direness spike could go unseen. It takes every state request
    from the start sample's on (start_play()), so the play lines' injects are inside a span it measures."""

    def __init__(self, deluge_probe, gen_emu, emu, exchanges):
        self.probe, self.gen_emu, self.emu = deluge_probe, gen_emu, emu
        self.exchanges = exchanges
        self.direness = 0
        self.voices = 0
        self.gap_ms = 0.0
        self.last_request = None
        self.state = None  # the last reply

    def due(self):
        """Whether STATE_EVERY_MS has passed since the last request."""
        return self.last_request is not None and self.emu.t - self.last_request >= STATE_EVERY_MS * self.gen_emu.MS

    def sample(self, first_line=None):
        """Asks for the state now (after queuing `first_line`, in the same step). Returns the request's virtual time
        (ns); the reply is in self.state."""
        request = self.emu.t
        if first_line is None:
            state = stepped_state(self.probe, self.gen_emu, self.emu, self.exchanges)
        else:
            state = stepped_start(self.probe, self.gen_emu, self.emu, first_line, self.exchanges)
        self.state = state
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


RENDER_TIMING = "TestPort::renderTiming"  # counts, samples, maxCounts, culls, lastCulled, hist[7] (test_port_render.h)


def render_timing_address(fw, elf):
    """Where the ELF keeps TestPort::renderTiming (its symbol), or None."""
    nm = firmware.toolchain_root(fw) / "toolchain" / "current" / "arm-none-eabi-gcc" / "bin" / "arm-none-eabi-nm"
    try:
        out = subprocess.run([str(nm), "-C", str(elf)], capture_output=True, text=True, timeout=120, check=True).stdout
    except (OSError, subprocess.SubprocessError):
        return None
    for line in out.splitlines():
        parts = line.split(" ", 2)
        if len(parts) == 3 and parts[2] == RENDER_TIMING:
            return int(parts[0], 16)
    return None


def read_windows(emu, address):
    """(samples, renders) the firmware has rendered since boot, from TestPort::renderTiming in its RAM (its samples,
    and its histogram of render times, one count a render), or None without an address."""
    if address is None:
        return None
    text = emu.s.q.hmp(f"xp /12wx {address:#x}")
    words = [int(w, 16) for line in text.splitlines() if ":" in line for w in line.split(":", 1)[1].split()]
    return words[1], sum(words[5:12])


def window_mean(before, after):
    """The mean render window in samples between two read_windows(), or None."""
    if before is None or after is None or after[1] <= before[1]:
        return None
    return round((after[0] - before[0]) / (after[1] - before[1]), 2)


def start_play(sampler, first_line):
    """Queues the first play line and asks for the state in the same step (both reach the firmware at one virtual
    time, and the test port answers them in one pass). The sampler's first request: its cpu_direness counts. Returns
    the state's sample timer, the firmware's as that line was queued: diagnostic only since the sample clock (seam
    S8), whose stamp gives the start exactly (capture()); the two differ by the queue's take latency."""
    sampler.sample(first_line)
    return int(sampler.state["sample_timer"])


def capture(mods, emu, lines, exchanges=None, timing=None):
    """Loads and plays one script. Returns {"event": the load event, "pcm": S32LE, "direness": the highest
    cpu_direness, "voices": the voices peak, "gap_ms": the longest sampling gap, "settle_ms": ms waited for silence
    before the load (None if it never came), "stamp": the "report sample" line's sample_timer (the sample the first
    note starts on, seam S8; None if it never came), "start_sample": the stamp less the lead-in's samples, where the
    sample clock took the first play line (the Engine plays from the same, render --start-sample), "queued_sample":
    the firmware's sample timer as that line was queued (diagnostic), "queued_by": its sample timer once every play
    line was queued (before the stamp, or a line may have come in late), "late": the sample_late events, "exchanges":
    the test-port exchanges' steps, "render_window": the firmware's mean render window over the capture, in samples
    (None without `timing`, the address of TestPort::renderTiming)}."""
    deluge_probe, _, gen_emu, _ = mods
    exchanges = exchanges if exchanges is not None else Exchanges()
    loads, play = scripts.load_lines(lines), scripts.play_lines(lines)
    settled = settle(gen_emu, emu)  # before the load: nothing of it runs on into the capture
    event = None
    song_done_ns = None
    for load_line in loads:
        kind, path = load_line.split(" ", 2)[1:]
        ok_prefix = "song_loaded " if kind == "song" else "preset_loaded "
        done = []
        event = load(mods, emu, kind, path, exchanges, done=done)
        if event is None or not event.startswith(ok_prefix):
            return {"event": event, "pcm": b"", "direness": None, "voices": None, "gap_ms": None, "settle_ms": settled,
                    "start_sample": None, "fx_song_sample": None, "stamp": None, "late": [],
                    "exchanges": exchanges.summary()}
        if kind == "song" and done:
            song_done_ns = done[0]
    sampler = StateSampler(deluge_probe, gen_emu, emu, exchanges)
    windows = read_windows(emu, timing)
    seen = len(emu.port.events)
    play_start_ns = emu.t
    start = emu.dump_size()  # the first play line reaches the firmware at this virtual time
    queued = start_play(sampler, play[0])
    for at in range(1, len(play), PLAY_BATCH):
        if sampler.due():  # each batch takes a step: keep the grid's spans through them
            sampler.sample()
        stepped_injects(deluge_probe, gen_emu, emu, play[at:at + PLAY_BATCH], exchanges)
    request = sampler.sample()  # every line is in: its sample timer must be before the stamp
    queued_by = int(sampler.state["sample_timer"])
    ms = scripts.played_ms(play)
    end = emu.t + ms * gen_emu.MS
    while emu.t < end:
        emu.run_to(min(end, request + STATE_EVERY_MS * gen_emu.MS))  # the grid: a slow reply doesn't shift it
        request = sampler.sample()
    gen_emu.run_for_audio(emu, start, ms / 1000)
    sampler.sample()
    emu.port.pump(0.01)
    windows = window_mean(windows, read_windows(emu, timing))
    events = emu.port.events[seen:]
    stamp = scripts.stamp(events)
    start_sample = None if stamp is None else stamp - scripts.lead_in_samples(lines)
    fx_song_sample = (None if song_done_ns is None or start_sample is None else
                      max(0, start_sample - round((play_start_ns - song_done_ns) * scripts.SAMPLE_RATE / gen_emu.SEC)))
    return {"event": event, "pcm": emu.audio(start, ms / 1000), "direness": sampler.direness,
            "voices": sampler.voices, "gap_ms": sampler.gap_ms, "settle_ms": settled, "stamp": stamp,
            "start_sample": start_sample, "fx_song_sample": fx_song_sample,
            "queued_sample": queued, "queued_by": queued_by, "late": scripts.late_lines(events),
            "exchanges": exchanges.summary(), "render_window": windows}


def reference_meta(preset, event, frames, direness, voices, wall, boot_s, before, error=None, gap_ms=None,
                   settle_ms=0, start_sample=None, fx_song_sample=None, exchanges=None, render_window=None,
                   clock=None):
    """The metadata saved with a Reference. ok only when the preset loaded, audio came out and cpu_direness stayed 0
    for the whole capture (spec §9.5: a Reference rendered above 0 is refused), sampled often enough to know it
    (`gap_ms`, the longest span from one state request to the next reply, at most DIRENESS_HOLD_MS), every
    test-port exchange took the steps it should (`exchanges`, Exchanges.summary(): none late), so the Reference
    repeats, and, for a script on the sample clock, its stamp came, no clocked line ran late, and every play line was
    queued before the stamp (`clock`: capture()'s "stamp", "late", "queued_sample" and "queued_by")."""
    gap_bad = gap_ms is not None and gap_ms > DIRENESS_HOLD_MS
    loud = bool(frames) and settle_ms is None
    late = (exchanges or {}).get("late") or []
    clock = clock or {}
    clocked = scripts.REPORT_SAMPLE in scripts.play_lines(preset["script"])
    stamp, late_lines, queued_by = clock.get("stamp"), clock.get("late") or [], clock.get("queued_by")
    clock_bad = ""
    if clocked and frames:
        if stamp is None:
            clock_bad = "no sample_timer stamp from the \"report sample\" line: the notes' samples are unknown"
        elif late_lines:
            clock_bad = "a clocked line ran after its wait's due sample (" + "; ".join(late_lines[:3]) + ")"
        elif queued_by is not None and queued_by >= stamp:
            clock_bad = (f"the play lines were still going in at sample {queued_by}, past the stamp {stamp}: a line "
                         "may have run late unseen")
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
        "stamp": stamp,
        "queued_sample": clock.get("queued_sample"),
        "queued_by": queued_by,
        "sample_late": late_lines,
        "wall_seconds": round(wall, 3),
        "boot_wall_seconds": round(boot_s, 3) if boot_s is not None else None,
        "audio_seconds": scripts.played_ms(scripts.play_lines(preset["script"])) / 1000,
        "frames": frames,
        "presets_before_in_boot": before,
        "exchanges": exchanges,
        "render_window": render_window,
        "ok": bool(frames) and direness == 0 and not gap_bad and not loud and not late and not clock_bad,
    }
    if fx_song_sample is not None:
        meta["fx_song_sample"] = fx_song_sample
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
    elif late:
        meta["error"] = (f"{len(late)} test-port exchange(s) took more than {REPLY_STEPS} link step: "
                         + "; ".join(late[:3]) + ". This Reference may not repeat: refused")
    elif clock_bad:
        meta["error"] = f"sample clock: {clock_bad}: refused"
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
    _deluge_probe, _fat_image, gen_emu, _preset_emu = mods
    out = Path(job["scratch"])
    args = argparse.Namespace(card=job["sd_image"], delugemu=job["delugemu"], qemu=job["qemu"])
    t_boot = time.monotonic()
    emu = gen_emu.boot(args, job["elf"], str(out), tag, card=str(card), test_port=True)
    boot_s = time.monotonic() - t_boot
    log(f"boot {tag}: {boot_s:.1f} s wall")
    try:
        session = Exchanges()  # the session lines' exchanges count with the boot's first preset
        for line in scripts.SESSION_LINES:
            stepped_inject(mods[0], gen_emu, emu, line, session)
        for n, preset in enumerate(presets):
            t = time.monotonic()
            try:
                got = capture(mods, emu, preset["script"], session if n == 0 else Exchanges(),
                              job.get("render_timing"))
            except Exception as error:  # noqa: BLE001 - the firmware or the link broke: this boot is done
                meta = reference_meta(preset, None, 0, None, None, time.monotonic() - t, None, n,
                                      error=f"{type(error).__name__}: {error}")
                publish(None, preset["wav"], meta, preset["meta"])
                log(f"FAIL {preset['card_path']}: {meta['error']}; ending this boot")
                return presets[n + 1:], True
            wall = time.monotonic() - t
            meta = reference_meta(preset, got["event"], len(got["pcm"]) // gen_emu.FRAME, got["direness"],
                                  got["voices"], wall, boot_s if n == 0 else None, n, gap_ms=got["gap_ms"],
                                  settle_ms=got["settle_ms"], start_sample=got["start_sample"],
                                  fx_song_sample=got.get("fx_song_sample"),
                                  exchanges=got.get("exchanges"), render_window=got.get("render_window"),
                                  clock={k: got.get(k) for k in ("stamp", "late", "queued_sample", "queued_by")})
            tmp_wav = None
            if meta["ok"]:
                tmp_wav = Path(preset["wav"] + ".tmp")
                wavfile.write_s32_as_24(tmp_wav, got["pcm"])
            publish(tmp_wav, preset["wav"], meta, preset["meta"])
            log(f"{'ok' if meta['ok'] else 'FAIL'} {preset['card_path']}: {wall:.1f} s wall, direness "
                f"{got['direness']}, start sample {got['start_sample']}, stamp {got.get('stamp')}"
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


def late_exchange(meta_path):
    """Whether the Reference at `meta_path` was refused for a late test-port exchange or a late line on the sample
    clock (a host hiccup either way: worth one more render)."""
    meta = json.loads(Path(meta_path).read_text())
    if meta.get("ok"):
        return False
    return bool((meta.get("exchanges") or {}).get("late")) or str(meta.get("error", "")).startswith("sample clock:")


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
    job["render_timing"] = render_timing_address(fw, job["elf"])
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
        again = [p for p in job["presets"] if p not in remaining and late_exchange(p["meta"])]
        if again:  # a host hiccup made it unrepeatable: once more, in a fresh boot
            log(f"rendering {len(again)} again: a test-port exchange was late")
            remaining += run_presets(again, lambda group, n: run_boot(mods, job, card, f"{job['tag']}-r{n}", group,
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
