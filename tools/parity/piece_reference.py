"""The Piece Parity Reference (spec §9.3): one `gen_emu.py capture` of a Recipe in delugemu, plus what check 1 needs.

    python3 -m tools.parity.piece_reference JOB.json      (run by tools.parity pieces, one process per capture)

A job is one capture: the test-port ELF, the master card image, the Recipe (genre, Seed, entropy, and for a pack
Piece its picks and the files to put on the card), the length, the entry delay (0, or 500 ms for the calibration
twin) and where the WAV and the metadata JSON go. Picks go in as "next recipe part|lane N PATH" lines after
gen_emu's own, as `render --piece --pick` sends them. The worker runs the
steps of gen_emu.py's capture_one() with gen_emu's own functions, in its order and at its virtual times: boot (test
port on, icount), send_recipe(), settle, enter_perform(), check_recipe_taken(), settle, check_perform_plays() (PLAY
and --seconds of audio from the SSIF dump). Three things are added, none of which runs the VM differently before the
audio ends:

- **The entry's events** (gen_sound, gen_sound_level ... gen_next_recipe taken): check_recipe_taken() pumps them and
  then stops the events; the worker keeps the lines the port collected (the Engine sends the same events at its entry).
- **cpuDireness** is read from the firmware's RAM after every one of the capture's 100 ms run_to() steps (HMP `xp`
  while the VM is stopped, no MIDI traffic). It holds at least 125 ms once it rises (audio_engine.cpp), so a rise is
  never missed. A Reference rendered above 0 is refused (spec §9.5).
- **The audio delugemu's dump lost** (E28): after the same steps the worker reads the firmware's
  `AudioEngine::audioSampleTimer` (the samples it rendered) and the dump's size. The two grow alike, within the
  ±16 frames a step's edge moves them apart, except where delugemu's SSIF dump drops whole 128-frame rings the firmware
  rendered (a few at Perform's phrase boundaries, 2 to 4 per minute). The metadata lists each loss (`dump_lost`, in
  Piece time) and their sum (`dump_lost_frames`): the Reference runs that many frames early after each one, while the
  firmware and the Engine hold the Recipe's tempo (`python3 -m tools.parity.tempo_grid`). Not a refusal: every long
  capture has them.
- **The Recipe as it played**: once the audio is in, with the Piece still playing, the worker subscribes to the
  events again and taps SAVE: Perform's quick save (spec §16.4) writes the Current Recipe to RECIPES/<name>.XML on the
  card. The card is a clone (APFS copy on write) booted without -snapshot so the file lands on it; the worker reads it
  back once delugemu has exited. Check 1 holds it against the Engine's `render --piece --recipe-file`.

The calibration twin (entry_delay_ms 500) waits that long after the Recipe settles, before the entry: everything after
it, PLAY included, lands 0.5 s of virtual time later than in the Reference.

The worker ends itself at the job's deadline (SIGALRM) or on SIGTERM, closing delugemu in a `finally`. The WAV (24-bit,
the Engine's format, wavfile.write_s32_as_24) and the metadata go to temporary names and are renamed into place only
when the capture is whole, so the cache never holds half a Reference.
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

from tools.parity import firmware, wavfile

CARD_NAME = "card.img"  # the card clone in the job's folder: the driver's marker for what the worker launched
DIRENESS = "AudioEngine::cpuDireness"
SAMPLE_TIMER = "AudioEngine::audioSampleTimer"
DUMP_FRAME = 8  # S32LE stereo, as DELUGEMU_SSIF_DUMP writes it
DUMP_LOSS_FRAMES = 64  # a step whose dump grew this much less than the sample timer lost audio (edges move ±16)
RATE = 44100
LOSS_STEP_S = 0.1  # gen_emu's STEP: the run_to steps the watch reads after; a loss lies in the step it's recorded at
PLAY_AFTER_WATCH_S = 0.6  # check_perform_plays() presses PLAY after check_part_focus()'s two 300 ms waits
SAVED = re.compile(r"gen_recipe_save quick saved name=(.+)$")
SAVE_TRIES = 3  # SAVE taps before the quick save is given up on
SAVE_TRY_MS = 2000  # virtual time a tap's gen_recipe_save event may take
SAVE_STEP_MS = 100
FORMAT = 1


class JobAbort(BaseException):
    """The job's deadline or the driver's SIGTERM: never caught, so delugemu is always closed."""


def _abort(signum, _frame):
    raise JobAbort(f"signal {signal.Signals(signum).name}")


def _modules(fw):
    sys.path.insert(0, str(firmware.scripts_dir(fw)))
    import fat_image  # noqa: E402
    import gen_emu  # noqa: E402

    return fat_image, gen_emu


def symbol_address(fw, elf, name):
    """Where the ELF keeps the symbol `name` (demangled), or None."""
    nm = firmware.toolchain_root(fw) / "toolchain" / "current" / "arm-none-eabi-gcc" / "bin" / "arm-none-eabi-nm"
    try:
        out = subprocess.run([str(nm), "-C", str(elf)], capture_output=True, text=True, timeout=120, check=True).stdout
    except (OSError, subprocess.SubprocessError):
        return None
    for line in out.splitlines():
        parts = line.split(" ", 2)
        if len(parts) == 3 and parts[2] == name:
            return int(parts[0], 16)
    return None


def read_word(emu, address):
    """A signed 32-bit word of the firmware's RAM, read over QMP while the VM is stopped."""
    word = int(emu.s.q.hmp(f"xp /1wx {address:#x}").split(":")[1].split()[0], 16)
    return word - (1 << 32) if word & 0x80000000 else word


def dump_losses(rows, frame=DUMP_FRAME, least=DUMP_LOSS_FRAMES):
    """Where delugemu's dump grew less than the firmware's sample timer: [[seconds, frames lost]], one entry per run
    of consecutive lossy steps, at the run's first step. `rows`: (seconds, dump bytes, audioSampleTimer) after each
    step, the first one the start."""
    losses, run = [], None
    for (_, bytes0, timer0), (t, bytes1, timer1) in zip(rows, rows[1:]):
        short = ((timer1 - timer0) & 0xFFFFFFFF) - (bytes1 - bytes0) // frame
        if short >= least:
            if run is None:
                run = [round(t, 1), 0]
                losses.append(run)
            run[1] += short
        else:
            run = None
    return losses


def lost_gaps(lost, rate=RATE):
    """Where each recorded loss (`dump_lost`: [[Piece seconds, frames]]) goes back, as [(first frame, frames)] on the
    firmware's timeline (Piece time: the Reference with its earlier losses put back), in order. A loss is recorded at
    the end of the run_to step whose dump fell short (LOSS_STEP_S, to the 0.1 s it's rounded to); it goes back in
    that step's middle, so at most about 0.1 s of audio around it sits its frames early or late. A loss recorded at
    or before 0 s (a step that ended by PLAY, where the WAV starts) lost frames before the file: it has no place in
    it and is left out, rather than shifting the whole file."""
    return sorted((int(round((seconds - LOSS_STEP_S / 2) * rate)), int(frames)) for seconds, frames in lost
                  if seconds > 0)


def put_back(samples, gaps):
    """`samples` (an array.array of one channel) with each gap of lost_gaps() put back as zeros, the length kept: the
    samples the gaps push past the end are dropped (the capture ran on to fill its length; the Engine's render has
    none of them)."""
    out = samples[:0]
    taken = 0  # input samples copied so far
    for start, frames in gaps:
        if len(out) >= len(samples):
            break
        copy = max(0, start - len(out))
        out += samples[taken:taken + copy]
        taken += copy
        out += array.array(samples.typecode, [0]) * frames
    out += samples[taken:taken + max(0, len(samples) - len(out))]
    del out[len(samples):]
    return out


class DirenessWatch:
    """Wraps emu.run_to so the highest cpuDireness after any step is kept, and the dump's size and the firmware's
    sample timer after each step (`timer_address`: the ELF's AudioEngine::audioSampleTimer; None reads neither)."""

    def __init__(self, emu, address, timer_address=None):
        self.highest = 0
        self.reads = 0
        self.dire = []  # (seconds after the watch began, cpuDireness) of every read above 0
        self.timer = []  # (seconds after the watch began, dump bytes, audioSampleTimer) after every step
        if address is None:
            raise RuntimeError(f"the ELF has no {DIRENESS}: can't tell whether the Reference ran dire (spec §9.5)")
        run_to = emu.run_to
        began = emu.t

        def sample(t):
            if timer_address is not None:
                self.timer.append(((t - began) / 1e9, emu.dump_size(), read_word(emu, timer_address) & 0xFFFFFFFF))

        def watched(ns, each_step=None):
            def step(t):
                value = read_word(emu, address)
                self.highest = max(self.highest, value)
                self.reads += 1
                if value > 0:
                    self.dire.append((round((t - began) / 1e9, 1), value))
                sample(t)
                if each_step:
                    each_step(t)

            run_to(ns, step)

        sample(began)
        emu.run_to = watched

    def dump_lost(self):
        """The dump's losses in Piece time (PLAY at 0): [[seconds, frames]]."""
        return [[round(t - PLAY_AFTER_WATCH_S, 1), frames] for t, frames in dump_losses(self.timer)]


def recipe_args(gen_emu, job):
    """gen_emu's own argument namespace for this capture (its parser, so every field capture_one reads is there)."""
    argv = ["capture", "--genre", job["genre"], "--seed", str(job["seed"]), "--entropy", str(job["entropy"]),
            "--seconds", f"{job['seconds']:g}", "--elf", job["elf"], "--out", job["wav"], "--no-check",
            "--card", job["sd_image"], "--delugemu", job["delugemu"], "--qemu", job["qemu"]]
    return gen_emu.parser().parse_args(argv)


STAMP = re.compile(r"(?:^|[^0-9.])(\d+\.\d+): ")


def event_text(line):
    """An event line without its "S.SSSS: " stamp. A line fused from the cut-off end of one event and the next one
    (delugemu's UDP bridge does that now and then) gives the last event: the text after the last stamp."""
    head, sep, rest = line.partition(": ")
    if sep and head.replace(".", "", 1).isdigit():
        line = rest
    found = list(STAMP.finditer(line))
    return line[found[-1].end():] if found and garbled(line) else line


def garbled(text):
    """Whether an event line holds bytes no event prints: a fused or cut-off message."""
    return any(ord(c) < 32 or c == "\ufffd" for c in text)


def quick_save(gen_emu, emu, seen):
    """SAVE while the Piece plays: Perform's quick save. Returns the saved name, or raises with the event's reason.
    A tap that gets no gen_recipe_save event in SAVE_TRY_MS is tapped again, SAVE_TRIES times in all. Every event
    text that came goes in `seen`."""
    emu.port.events.clear()
    emu.port.subscribe()
    for _ in range(SAVE_TRIES):
        emu.tap("SAVE")
        waited = 0
        while waited < SAVE_TRY_MS:
            emu.port.pump(0.05)
            for line in emu.port.events:
                text = event_text(line)
                seen.append(text)
                # Searched, not matched at the start: delugemu's UDP bridge now and then fuses the end of one event
                # message with the next, so a line can start with another event's cut-off text.
                saved = SAVED.search(text)
                if saved:
                    return saved.group(1).strip()
                if "gen_recipe_save" in text:
                    raise RuntimeError(f"the quick save didn't save: {text[text.index('gen_recipe_save'):]}")
            emu.port.events.clear()
            emu.wait(SAVE_STEP_MS)
            waited += SAVE_STEP_MS
    raise RuntimeError(f"no gen_recipe_save event after {SAVE_TRIES} SAVE taps {SAVE_TRY_MS} ms apart; "
                       f"{len(seen)} events came: " + " | ".join(seen[-6:]))


def recipe_names(fat_image, card):
    """The RECIPES/*.XML files on a card image. FatImage opens for writing: never call it on the master image."""
    with fat_image.FatImage(str(card)) as image:
        if not image.exists("RECIPES"):
            return set()
        return {n for n in image.listdir("RECIPES") if n.upper().endswith(".XML")}


def master_recipe_names(fat_image, gen_emu, master, scratch):
    """recipe_names() of the master image, read from a throwaway copy-on-write clone of it."""
    clone = Path(scratch) / "before.img"
    gen_emu.clone_card(master, str(clone))
    try:
        return recipe_names(fat_image, clone)
    finally:
        os.remove(clone)


def capture(job, log=print):
    """One capture as gen_emu.capture_one() makes it, with the entry's events, the highest cpuDireness and the quick
    save's Recipe file. Returns (S32LE pcm, meta)."""
    fw = Path(job["firmware_dir"])
    fat_image, gen_emu = _modules(fw)
    out = Path(job["scratch"])
    out.mkdir(parents=True, exist_ok=True)
    card = out / CARD_NAME
    master = Path(job["sd_image"])
    if job.get("files"):  # a pack Piece: its files on a clone of the master, which boot() clones again
        master = out / "master.img"
        gen_emu.clone_card(job["sd_image"], str(master))
        with fat_image.FatImage(str(master)) as image:
            for card_path, local in job["files"]:
                image.write_file(card_path, Path(local).read_bytes())
    args = recipe_args(gen_emu, dict(job, sd_image=str(master)))
    lines = gen_emu.recipe_lines(args) + [f"next recipe {kind} {index} {path}" for kind, index, path in
                                          job.get("picks", [])]
    address = symbol_address(fw, job["elf"], DIRENESS)
    timer_address = symbol_address(fw, job["elf"], SAMPLE_TIMER)
    tag = f"piece-pid{os.getpid()}"  # gen_emu.BOOT_FILE needs the -pid, or remove_boot_files() misses it
    t0 = time.monotonic()
    emu = gen_emu.boot(args, job["elf"], str(out), tag, card=str(card), snapshot=False, test_port=True)
    boot_s = time.monotonic() - t0
    try:
        booted = emu.t
        gen_emu.send_recipe(emu, lines)
        gen_emu.settle(emu, booted + gen_emu.RECIPE_SETTLE_S * gen_emu.SEC, "sending the Recipe")
        if job.get("entry_delay_ms"):
            emu.wait(int(job["entry_delay_ms"]))
        if not gen_emu.enter_perform(emu):
            raise RuntimeError("Perform's song never finished loading")
        entered = emu.t
        gen_emu.check_recipe_taken(emu)
        events = [event_text(e) for e in emu.port.events]
        gen_emu.settle(emu, entered + gen_emu.RECIPE_SETTLE_S * gen_emu.SEC, "the entry's events")
        watch = DirenessWatch(emu, address, timer_address)
        warnings = []
        pcm = gen_emu.check_perform_plays(emu, args.seconds, lambda what, ok: ok or warnings.append(what),
                                          check_silence=False)
        # the save's card write isn't the audio's
        played_until, dire, reads, dire_at = emu.t, watch.highest, watch.reads, list(watch.dire)
        dump_lost = watch.dump_lost() if timer_address is not None else None
        save_events = []
        try:
            name, save_error = quick_save(gen_emu, emu, save_events), None
        except RuntimeError as error:  # the audio stands; check 1 is then "not run" and says why
            name, save_error = None, str(error)
    finally:
        emu.close()
        gen_emu.remove_boot_files(str(out), tag, "s32")
        if master != Path(job["sd_image"]) and master.exists():
            os.remove(master)
    gen_emu.remove_boot_files(str(out), tag, "log")
    recipe_file = None
    if name is None:
        # The event can be lost while the save still happened: one new Recipe file on the clone is the save's.
        found = sorted(recipe_names(fat_image, card) - master_recipe_names(fat_image, gen_emu, job["sd_image"], out))
        if len(found) == 1:
            name = found[0][:-4]
            save_error = f"{save_error} (but the clone has one new Recipe file, {found[0]}: read)"
    if name is not None:
        with fat_image.FatImage(str(card)) as image:
            recipe_file = image.read_file(f"RECIPES/{name}.XML").decode("utf-8", "replace")
    meta = {
        "format": FORMAT, "ok": True, "genre": job["genre"], "seed": job["seed"], "entropy": job["entropy"],
        "seconds": job["seconds"], "entry_delay_ms": job.get("entry_delay_ms", 0), "key": job["key"],
        "frames": len(pcm) // gen_emu.FRAME, "events": events, "recipe_file": recipe_file, "recipe_name": name,
        "recipe_error": save_error, "save_events": save_events[-60:],
        "cpu_direness_max": dire, "direness_reads": reads,
        "dire_reads": dire_at, "warnings": warnings,
        "dump_lost": dump_lost, "dump_lost_frames": None if dump_lost is None else sum(f for _, f in dump_lost),
        "play_end_virtual_s": played_until / gen_emu.SEC, "boot_wall_seconds": round(boot_s, 1),
        "wall_seconds": round(time.monotonic() - t0, 1),
    }
    if dire > 0:
        meta["ok"] = False
        meta["error"] = (f"cpuDireness reached {dire} during the capture (spec §9.5: never a Reference): above 0 in "
                         f"{len(dire_at)} of {reads} reads (one per 100 ms), {dire_at[0][0]} to {dire_at[-1][0]} s "
                         "after the watch began (PLAY 0.6 s after it)")
    return pcm, meta


def publish(pcm, meta, job):
    """The WAV and the metadata, each through a temporary name, the metadata last."""
    wav, meta_path = Path(job["wav"]), Path(job["meta"])
    wav.parent.mkdir(parents=True, exist_ok=True)
    if pcm is not None and meta.get("ok"):
        tmp = wav.with_suffix(".wav.part")
        wavfile.write_s32_as_24(tmp, pcm)
        os.replace(tmp, wav)
    tmp = meta_path.with_suffix(".json.part")
    tmp.write_text(json.dumps(meta, indent=1) + "\n")
    os.replace(tmp, meta_path)


def run_job(job):
    signal.signal(signal.SIGTERM, _abort)
    signal.signal(signal.SIGALRM, _abort)
    if job.get("deadline_s"):
        signal.alarm(int(job["deadline_s"]))
    card = Path(job["scratch"]) / CARD_NAME
    try:
        try:
            pcm, meta = capture(job)
        except Exception as error:  # noqa: BLE001 - the metadata says why; JobAbort is not an Exception
            pcm, meta = None, {"format": FORMAT, "ok": False, "key": job["key"], "error": f"{type(error).__name__}: "
                                                                                          f"{error}"}
        publish(pcm, meta, job)
    finally:
        signal.alarm(0)
        for image in (card, card.parent / "master.img"):
            if image.exists():
                os.remove(image)
    return 0 if meta.get("ok") else 1


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("job", help="the job JSON tools.parity pieces wrote")
    args = p.parse_args(argv)
    sys.exit(run_job(json.loads(Path(args.job).read_text())))


if __name__ == "__main__":
    main()
