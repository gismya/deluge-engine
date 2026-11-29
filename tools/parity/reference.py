"""The Reference side (spec §9, §9.1): many presets per delugemu boot, under icount.

    python3 -m tools.parity.reference JOB.json      (run by tools.parity, one process per delugemu instance)

A job is one boot: the test-port ELF, the master card image, and a list of presets, each with its script, the local
files to put on the card (the preset and its samples) and where its WAV and metadata go. The worker clones the master
card, writes the files the clone lacks, boots delugemu with gen_emu.py's boot() and session (test port on, icount),
sends the session lines once, then per preset: the load (waited out by its preset_loaded event), the play lines, and
the capture, read from delugemu's SSIF dump. Every second of the capture it asks the test port for its state and
keeps the highest cpu_direness: a Reference rendered above 0 is refused (spec §9.5). Each preset's WAV and its
metadata JSON go to a temporary name and are renamed into place only when the preset is done, so the cache never
holds half a Reference.
"""

import argparse
import json
import os
import sys
import time
from pathlib import Path

from tools.parity import firmware, script as scripts, wavfile

STATE_EVERY_MS = 1000  # virtual time between direness samples during a capture
STATE_LIMIT_STEPS = 200  # LINK_STEP_MS steps a state reply may take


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


def capture(mods, emu, lines):
    """Loads and plays one script. Returns (load event, PCM S32LE, highest cpu_direness, voices peak)."""
    deluge_probe, _, gen_emu, preset_emu = mods
    load_line, play = lines[0], scripts.play_lines(lines)
    kind, path = load_line.split(" ", 2)[1:]
    event = preset_emu.load(emu, kind, path)
    if event is None or not event.startswith("preset_loaded "):
        return event, b"", None, None
    start = emu.dump_size()
    for line in play:
        preset_emu.inject(emu, line)
    ms = scripts.played_ms(play)
    end = emu.t + ms * gen_emu.MS
    direness = 0
    voices = 0
    while emu.t < end:
        state = stepped_state(deluge_probe, gen_emu, emu)
        direness = max(direness, int(state.get("cpu_direness", 0)))
        voices = max(voices, int(state.get("voices", 0)))
        emu.run_to(min(end, emu.t + STATE_EVERY_MS * gen_emu.MS))
    gen_emu.run_for_audio(emu, start, ms / 1000)
    state = stepped_state(deluge_probe, gen_emu, emu)
    direness = max(direness, int(state.get("cpu_direness", 0)))
    return event, emu.audio(start, ms / 1000), direness, voices


def reference_meta(preset, event, frames, direness, voices, wall, boot_s, before):
    """The metadata saved with a Reference. ok only when the preset loaded, audio came out and cpu_direness stayed 0
    for the whole capture (spec §9.5: a Reference rendered above 0 is refused)."""
    meta = {
        "card_path": preset["card_path"],
        "kind": preset["kind"],
        "key": preset["key"],
        "load_event": event,
        "cpu_direness": direness,
        "voices_peak": voices,
        "wall_seconds": round(wall, 3),
        "boot_wall_seconds": round(boot_s, 3) if boot_s is not None else None,
        "audio_seconds": scripts.played_ms(scripts.play_lines(preset["script"])) / 1000,
        "frames": frames,
        "presets_before_in_boot": before,
        "ok": bool(frames) and direness == 0,
    }
    if not frames:
        meta["error"] = f"load failed: {event or 'no preset_load event'}"
    elif direness != 0:
        meta["error"] = f"cpu_direness {direness} during the capture: refused (spec 9.5)"
    return meta


def publish(tmp_wav, wav, meta, meta_path):
    tmp_meta = Path(str(meta_path) + ".tmp")
    tmp_meta.write_text(json.dumps(meta, indent=1, sort_keys=True) + "\n")
    if tmp_wav is not None:
        os.replace(tmp_wav, wav)
    os.replace(tmp_meta, meta_path)


def run_job(job):
    fw = Path(job["firmware_dir"])
    mods = _modules(fw)
    deluge_probe, fat_image, gen_emu, preset_emu = mods
    out = Path(job["scratch"])
    out.mkdir(parents=True, exist_ok=True)
    card = out / "card.img"
    files = [(p, local) for preset in job["presets"] for p, local in preset["files"]]
    t0 = time.monotonic()
    written = prepare_card(fat_image, gen_emu, job["sd_image"], str(card), files)
    gen_emu.log(f"card: cloned, wrote {written} files in {time.monotonic() - t0:.1f} s")
    args = argparse.Namespace(card=job["sd_image"], delugemu=job["delugemu"], qemu=job["qemu"])
    failed = 0
    try:
        t_boot = time.monotonic()
        emu = gen_emu.boot(args, job["elf"], str(out), job["tag"], card=str(card), test_port=True)
        boot_s = time.monotonic() - t_boot
        gen_emu.log(f"boot: {boot_s:.1f} s wall")
        try:
            for line in scripts.SESSION_LINES:
                preset_emu.inject(emu, line)
            for n, preset in enumerate(job["presets"]):
                t = time.monotonic()
                lines = preset["script"]
                event, pcm, direness, voices = capture(mods, emu, lines)
                wall = time.monotonic() - t
                meta = reference_meta(preset, event, len(pcm) // gen_emu.FRAME, direness, voices, wall,
                                      boot_s if n == 0 else None, n)
                tmp_wav = None
                if meta["ok"]:
                    tmp_wav = Path(preset["wav"] + ".tmp")
                    wavfile.write_s32_as_24(tmp_wav, pcm)
                else:
                    failed += 1
                publish(tmp_wav, preset["wav"], meta, preset["meta"])
                gen_emu.log(f"{'ok' if meta['ok'] else 'FAIL'} {preset['card_path']}: {wall:.1f} s wall, "
                            f"direness {direness}" + (f", {meta['error']}" if not meta["ok"] else ""))
        finally:
            t_close = time.monotonic()
            emu.close()
            gen_emu.log(f"closed delugemu in {time.monotonic() - t_close:.1f} s wall")
    finally:
        for attempt in range(1, 4):
            dump = out / (gen_emu.boot_name(job["tag"], attempt) + ".s32")
            if dump.exists():
                os.remove(dump)
        if card.exists():
            os.remove(card)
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
