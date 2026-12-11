"""Renders presets on both sides of Parity (spec §9.1, §9.2): the Reference in delugemu, cached, and the Engine.

The Reference cache lives in ~/.cache/deluge-engine/references/<firmware commit>/refs/, one WAV and one JSON per
preset, named by the preset's hash (the file and the samples it names) and the script's hash. A Reference whose
metadata says it failed (a load that failed, or cpu_direness above 0) is never a cache hit: the next run tries again.
"""

import concurrent.futures
import hashlib
import json
import math
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from dataclasses import dataclass, field
from pathlib import Path

from tools.parity import firmware, procs, reference, script as scripts

ROOT = Path(__file__).resolve().parents[2]
CACHE_ROOT = Path.home() / ".cache" / "deluge-engine" / "references"
OUT_ROOT = Path.home() / ".cache" / "deluge-engine" / "parity" / "renders"
SD_IMAGE = Path.home() / "source" / "delugemu-sd" / "deluge_sd.img"
DELUGEMU = Path.home() / "source" / "delugemu"
QEMU = (Path.home() / "source" / "delugemu-nightly" / "DelugEmu-macos-arm64" / "DelugEmu.app" / "Contents" / "MacOS"
        / "qemu-system-arm")
ENGINE = ROOT / "build" / "release" / "deluge-engine"

MAX_INSTANCES = 4  # delugemu instances at once (spec §9.2; the shared machine's limit)
BOOT_TIMEOUT_S = 300  # per delugemu boot (up to 3 tries) and, once a job, the card
PRESET_TIMEOUT_S = 120  # per preset in a job, wall clock
ENGINE_TIMEOUT_S = 180
# Spec §9.1's render-window check: the Engine at two host window sizes, set by the virtual clock's ticks per timer
# read. 33 (the default, ~1 us) gives windows of about 8 samples on GEN Sine Sub; 330 about 59. At 1000 the clock
# outruns the audio routine: the DMA overruns (the sink takes frames nobody rendered), so that render is not a window
# size but a broken render. A render with any overrun is refused (overruns()).
WINDOW_TICKS_PER_READ = (33, 330)


def window_mean(stderr):
    """The mean render window `deluge-engine render` reports ("render windows: N renders, mean M samples"), or None."""
    m = re.search(r"render windows: \d+ renders, mean ([0-9.]+) samples", stderr or "")
    return float(m.group(1)) if m else None


def play_events(stderr):
    """The play lines' test-port events `deluge-engine render --script` reports ("play event: ...")."""
    return [line[len("play event: "):] for line in (stderr or "").splitlines() if line.startswith("play event: ")]


def overruns(stderr):
    """The DMA overruns `deluge-engine render` reports on its "wrote ..." line (0 if it reports none)."""
    m = re.search(r"overruns (\d+)", stderr or "")
    return int(m.group(1)) if m else 0

# Spec §9.2's budget: the full tier is 171 synths and 43 kits, each rendered twice (calibration), in 3 hours.
FULL_TIER_PRESETS = 214
RENDERS_PER_PRESET = 2
BUDGET_S = 3 * 3600
SPEED_SAMPLE = 10


@dataclass
class Preset:
    card_root: Path
    card_path: str  # on the card, "/" separated
    kind: str  # "synth" | "kit"
    files: list  # [(card path, local file)]
    lines: list  # the script
    preset_hash: str
    script_hash: str
    calibration: bool = False
    timings: dict = field(default_factory=dict)
    tail_ms: int = None  # the wait after the last note-off when not the script's RELEASE_MS (the song FX tier)
    fx_song: tuple = None  # (card path, local Path) of an FX song (E37), or None for the blank song's defaults
    sample_roots: tuple = ()  # card folders its samples may come from when its own lacks them (E57)

    @property
    def name(self):
        return Path(self.card_path).stem

    def key(self, commit, card_id):
        """The Reference cache key: firmware commit, delugemu's master card image, preset hash, script hash."""
        return f"{commit}/{card_id}/{self.preset_hash}/{self.script_hash}"

    def ref_stem(self, cache_root, commit, card_id):
        return (Path(cache_root) / commit / "refs"
                / f"{self.kind}-{self.preset_hash[:16]}-{self.script_hash[:16]}-{card_id[:12]}")


def card_identity(sd_image):
    """The master card image's part of the cache key: its name, size and modification time. A preset can name a
    sample its card folder lacks but the image has, so the image is part of what a Reference was rendered from.
    (Hashing 4 GB on every run would cost more than the References it guards.)"""
    path = Path(sd_image).resolve()
    try:
        st = path.stat()
        text = f"{path}\0{st.st_size}\0{st.st_mtime_ns}"
    except FileNotFoundError:
        text = f"{path}\0missing"
    return hashlib.sha256(text.encode()).hexdigest()


def card_root_of(path):
    """The card folder a preset file sits in: the parent of its SYNTHS or KITS folder."""
    path = Path(path).resolve()
    for parent in path.parents:
        if parent.name.upper() in ("SYNTHS", "KITS"):
            return parent.parent
    raise ValueError(f"{path} is not under a SYNTHS or KITS folder: pass --card")


def resolve_fx_song(fx_song, card_root):
    """(card path, resolved local Path) for an FX song, or None. Accepts (card_path, local_path), a card-relative path
    on `card_root`, or a local file path."""
    if fx_song is None:
        return None
    if isinstance(fx_song, (tuple, list)):
        card_path, local = fx_song
        local = Path(local).resolve()
        if not local.is_file():
            raise FileNotFoundError(f"FX song not found: {local}")
        return str(card_path).replace("\\", "/").lstrip("/"), local
    found = scripts.find_on_card(card_root, str(fx_song))
    if found is not None:
        return str(fx_song).replace("\\", "/").lstrip("/"), found.resolve()
    local = Path(fx_song).resolve()
    if not local.is_file():
        raise FileNotFoundError(f"FX song not found: {fx_song}")
    for parent in local.parents:
        if parent.name.upper() == "SONGS":
            return local.relative_to(parent.parent).as_posix(), local
    return f"SONGS/{local.name}", local


def make_preset(path, card=None, calibration=False, tail_ms=None, fx_song=None, sample_roots=()):
    """The Preset for a preset file; `calibration`: its calibration twin, whose script starts 37 ms later;
    `tail_ms`: the wait after its last note-off (scripts.build()); `fx_song`: (card path, local file) or path of an
    FX song (E37) whose Song FX and tempo both sides play under; `sample_roots`: card folders the samples it names
    come from when its card lacks them (E57: the saved card's Kits play pack/'s), put on both sides' cards."""
    path = Path(path).resolve()
    root = Path(card).resolve() if card else card_root_of(path)
    try:
        card_path = path.relative_to(root).as_posix()
    except ValueError:
        raise ValueError(f"{path} is not on the card {root}") from None
    kind = scripts.preset_kind(card_path)
    sample_roots = tuple(Path(r).resolve() for r in sample_roots)
    files = scripts.preset_files(root, card_path, sample_roots)
    fx = resolve_fx_song(fx_song, root)
    if fx is not None:
        files = list(files) + [fx]  # puts the song on delugemu's card clone and hashes its bytes into preset_hash
    lines = scripts.build(kind, card_path, path.read_bytes(), calibration=calibration, tail_ms=tail_ms,
                          fx_song=fx[0] if fx else None)
    return Preset(root, card_path, kind, files, lines, scripts.preset_hash(files), scripts.script_hash(lines),
                  calibration=calibration, tail_ms=tail_ms, fx_song=fx, sample_roots=sample_roots)


def twin(preset):
    """The calibration twin of `preset`: the same script (tail and FX song included), its notes 37 ms later."""
    return make_preset(Path(preset.card_root) / preset.card_path, preset.card_root, calibration=True,
                       tail_ms=preset.tail_ms, fx_song=preset.fx_song, sample_roots=preset.sample_roots)


def card_presets(card, kinds=("SYNTHS", "KITS")):
    """Every preset file on a card folder, synths then kits, each in name order (the factory numbering)."""
    out = []
    for folder in kinds:
        top = Path(card) / folder
        if top.is_dir():
            out += sorted((p for p in top.rglob("*") if p.suffix.upper() == ".XML" and not p.name.startswith(".")),
                          key=lambda p: p.relative_to(top).as_posix().lower())
    return out


def cached(preset, cache_root, commit, card_id):
    stem = preset.ref_stem(cache_root, commit, card_id)
    wav, meta = stem.with_suffix(".wav"), stem.with_suffix(".json")
    if not (wav.exists() and meta.exists()):
        return None
    info = json.loads(meta.read_text())
    if not info.get("ok") or info.get("key") != preset.key(commit, card_id) or info.get("cpu_direness") != 0:
        return None
    if preset.fx_song is not None and info.get("fx_song_sample") is None:
        return None
    return wav, info


def plan_batches(presets, instances):
    """Splits presets into at most `instances` boots of near-equal size, keeping their order within each."""
    n = max(1, min(instances, MAX_INSTANCES, len(presets)))
    size = math.ceil(len(presets) / n) if presets else 0
    return [presets[i:i + size] for i in range(0, len(presets), size)] if presets else []


def project(timed, instances, boot_s):
    """The full tier's wall time from the per-preset wall seconds `timed`, at `instances` delugemu at once: one
    boot each, then their share of the 214 × 2 renders."""
    if not timed:
        return None
    per = sum(timed) / len(timed)
    share = math.ceil(FULL_TIER_PRESETS * RENDERS_PER_PRESET / max(1, instances))
    return boot_s + share * per


def run_references(presets, *, cache_root, commit, card_id, elf, fw, sd_image, delugemu, qemu, instances, scratch,
                   log):
    """Renders every uncached preset in delugemu, `instances` boots at once. Returns the per-preset metadata it
    rendered (in the presets' order), the boots' wall seconds and how many instances ran."""
    todo = [p for p in presets if cached(p, cache_root, commit, card_id) is None]
    if not todo:
        return [], [], 0
    batches = plan_batches(todo, instances)
    log(f"reference: {len(todo)} presets to render in delugemu, {len(batches)} instance(s)")
    jobs = []
    for i, batch in enumerate(batches):
        job_dir = Path(scratch) / f"job{i}"
        job_dir.mkdir(parents=True, exist_ok=True)
        entries = []
        for p in batch:
            stem = p.ref_stem(cache_root, commit, card_id)
            stem.parent.mkdir(parents=True, exist_ok=True)
            entries.append({
                "card_path": p.card_path, "kind": p.kind, "key": p.key(commit, card_id), "script": p.lines,
                "files": [[cp, str(local)] for cp, local in p.files],
                "wav": str(stem.with_suffix(".wav")), "meta": str(stem.with_suffix(".json")),
            })
        deadline = (BOOT_TIMEOUT_S + PRESET_TIMEOUT_S) * len(batch)  # a boot per preset (reference.PRESETS_PER_BOOT)
        job = {"firmware_dir": str(fw), "elf": str(elf), "sd_image": str(sd_image), "delugemu": str(delugemu),
               "qemu": str(qemu), "scratch": str(job_dir), "tag": f"parity{os.getpid()}-{i}", "presets": entries,
               "deadline_s": deadline}
        path = job_dir / "job.json"
        path.write_text(json.dumps(job, indent=1))
        jobs.append((path, job_dir / "worker.log", deadline))

    slots = slot_pool(fw)

    def work(item):
        path, log_path, deadline = item
        return path, log_path, run_held(path, log_path, deadline, take=slots.take, log=log)

    codes = []
    with concurrent.futures.ThreadPoolExecutor(len(jobs)) as pool:
        for path, log_path, code in pool.map(work, jobs):
            codes.append(code)
            if code:
                log(f"reference: worker {path.parent.name} exit {code} (log: {log_path})")
    metas, boots = [], []
    for p in todo:
        meta = p.ref_stem(cache_root, commit, card_id).with_suffix(".json")
        if meta.exists():
            info = json.loads(meta.read_text())
            if info.get("key") == p.key(commit, card_id):
                metas.append(info)
                if info.get("boot_wall_seconds"):
                    boots.append(info["boot_wall_seconds"])
    return metas, boots, len(batches)


def slot_pool(fw):
    """The firmware's emu_slots module (an flock pool), which run_held() uses on the parity pool's own folder."""
    folder = str(firmware.scripts_dir(fw))
    if folder not in sys.path:
        sys.path.insert(0, folder)
    import emu_slots  # noqa: E402 - on the path just set

    return emu_slots


def slot_message(text):
    """emu_slots' lines in the parity pool's words: its "real-time emulator slot" and DELUGE_EMU_SLOTS are the
    firmware's own pool, which doesn't size this one."""
    if text.startswith("waiting for a real-time emulator slot"):
        return (f"reference: waiting for a parity delugemu slot: all {reference.SLOTS} are in use or other parity "
                f"runs wait first (the pool is {reference.SLOT_FOLDER}; DELUGE_EMU_SLOTS doesn't size it)")
    return "reference: " + text.replace("a real-time emulator slot", "a parity delugemu slot")


def run_held(job_path, log_path, deadline, *, take, log, run=None):
    """Runs one Reference worker while it holds one of the machine's parity slots (`take`, emu_slots.take): the
    worker's deadline and the driver's start only once the slot is held, so a wait for a slot never eats them."""
    run = run or run_worker
    with take(size=reference.SLOTS, folder=str(reference.SLOT_FOLDER), out=lambda text: log(slot_message(text))):
        return run(job_path, log_path, deadline)


def run_worker(job_path, log_path, deadline, grace=procs.GRACE_S, cmd=None):
    """Runs one Reference worker on `job_path`. The worker ends itself at `deadline` (SIGALRM, closing delugemu);
    past that plus `grace` the driver stops its group, then anything still running on its card clone (run.sh and
    qemu are in a session of their own, and both name the clone). Returns the exit code or "timeout"."""
    job_dir = Path(job_path).parent
    cmd = cmd or [sys.executable, "-m", "tools.parity.reference", str(job_path)]
    with open(log_path, "w") as fh:
        code, _ = procs.run_bounded(cmd, timeout=deadline + grace, grace=grace, marker=str(job_dir / reference.CARD_NAME),
                                    cwd=ROOT, stdout=fh, stderr=subprocess.STDOUT)
    return code


def _off_card(preset):
    """[(card path, bytes)] of the files the preset needs that its card folder lacks or holds other bytes of: an FX
    song fixture outside it (E37), samples from its sample roots (E57)."""
    extra = list(preset.files[1:])
    if preset.fx_song is not None and tuple(preset.fx_song) not in extra:
        extra.append(tuple(preset.fx_song))
    out = []
    for card_path, local in extra:
        existing = scripts.find_on_card(preset.card_root, card_path)
        if existing is not None and existing.resolve() == Path(local).resolve():
            continue
        data = Path(local).read_bytes()
        if existing is None or existing.read_bytes() != data:
            out.append((card_path, data))
    return out


def stage_card(preset, scratch):
    """The card folder the Engine reads: `preset.card_root` as-is unless the preset needs a file it lacks (an FX song
    fixture outside it, E37, or samples from its sample roots, E57), in which case a copy with those files added is
    staged once per (card, files) inside `scratch` so every render in the run shares one Engine card image."""
    extra = _off_card(preset)
    if not extra:
        return preset.card_root
    h = hashlib.sha256(f"{Path(preset.card_root).resolve()}\0".encode())
    for card_path, data in extra:
        h.update(f"{card_path}\0".encode() + hashlib.sha256(data).digest())
    staged = Path(scratch) / f"card-{h.hexdigest()[:12]}"
    if not staged.exists():
        shutil.copytree(preset.card_root, staged)
        for card_path, data in extra:
            dst = staged / card_path
            dst.parent.mkdir(parents=True, exist_ok=True)
            dst.write_bytes(data)
    return staged


def run_engine(preset, engine, out_wav, scratch, card_cache=None, ticks_per_read=None, start_sample=None,
               fx_song_sample=None):
    """The Engine side: the session lines and the script through `deluge-engine render --script` (inject route).
    `ticks_per_read` sets the host render window (WINDOW_TICKS_PER_READ); `start_sample` is the Reference's audio
    sample timer as its play lines went in, where the Engine starts its own (a free-running LFO's phase at the
    first note follows it). An FX song (E37) goes via --fx-song (not `load song` in the script), at `fx_song_sample`
    when given so a newly constructed reverb model starts its tank LFOs at the same phase as delugemu's `load song`."""
    card = stage_card(preset, scratch)
    script_file = Path(scratch) / (safe_name(preset) + ".script.txt")
    script_file.write_text(scripts.text(list(scripts.SESSION_LINES) + scripts.engine_lines(preset.lines)))
    cmd = [str(engine), "render", "--card", str(card), "--script", str(script_file), "--out",
           str(out_wav), "--audio", "null"]
    if preset.fx_song is not None:
        cmd += ["--fx-song", preset.fx_song[0]]
        if fx_song_sample is not None:
            cmd += ["--fx-song-sample", str(fx_song_sample)]
    if card_cache:
        cmd += ["--card-cache", str(card_cache)]
    if ticks_per_read:
        cmd += ["--ticks-per-read", str(ticks_per_read)]
    if start_sample is not None:
        cmd += ["--start-sample", str(start_sample)]
    t = time.monotonic()
    code, err = procs.run_bounded(cmd, timeout=ENGINE_TIMEOUT_S, grace=5, capture=True)
    return code, err, time.monotonic() - t


STAMP_GAP_MAX = 128  # samples: the longest render window the firmware renders (F8), the most a window can carry past


def stamp_problem(lines, start_sample, stamp):
    """Why an Engine render's "report sample" stamp can't be trusted, or None. On a clocked script (one with a
    "report sample" line) the stamp must be there and lie 0 to STAMP_GAP_MAX samples after the Reference's (its start
    sample plus the lead-in): the Engine reaches the start sample at a render window's end, so it can only be late,
    by under a window."""
    if scripts.REPORT_SAMPLE not in scripts.play_lines(lines):
        return None
    if stamp is None:
        return "no sample_timer stamp from its \"report sample\" line"
    if start_sample is None:
        return None
    expected = start_sample + scripts.lead_in_samples(lines)
    if not 0 <= stamp - expected <= STAMP_GAP_MAX:
        return (f"its stamp {stamp} is {stamp - expected} samples from the Reference's {expected} (0 to "
                f"{STAMP_GAP_MAX}: at most one render window late)")
    return None


def engine_problem(preset, code, err, start_sample=None, ticks_per_read=None):
    """Why one Engine render (run_engine()'s exit code and stderr) can't be judged, or "": it failed or timed out,
    had DMA overruns, ran a line late on the sample clock (sample_late), or its "report sample" stamp is missing or
    not within a render window after the Reference's (stamp_problem()). The rule for every Engine render Parity
    judges or hands out: tier.engine_renders() and render()."""
    if code != 0:
        tail = err.strip().splitlines()[-1] if err.strip() else ""
        return f"Engine timeout after {ENGINE_TIMEOUT_S} s" if code == "timeout" else f"Engine exit {code}: {tail}"
    at = f"Engine render at --ticks-per-read {ticks_per_read}" if ticks_per_read else "Engine render"
    if preset.fx_song is not None and "fx song applied " not in (err or ""):
        return f"{at}: FX song {preset.fx_song[0]} was not applied"
    lost = overruns(err)
    if lost:
        return f"{at} had {lost} DMA overruns: audio no window rendered was captured"
    events = play_events(err)
    late = scripts.late_lines(events)
    if late:
        return f"{at}: a line ran late on the sample clock (" + "; ".join(late[:3]) + ")"
    bad_stamp = stamp_problem(preset.lines, start_sample, scripts.stamp(events))
    return f"{at}: {bad_stamp}" if bad_stamp else ""


def safe_name(preset):
    return re.sub(r"[^A-Za-z0-9._-]+", "_", f"{preset.kind}-{preset.name}") + ("-cal" if preset.calibration else "")


def speed_report(metas, boots, measured, instances):
    """Spec §9.2's speed rule on the first SPEED_SAMPLE presets rendered: `measured` delugemu instances ran at once,
    and the full tier is projected at `instances`."""
    timed = [m["wall_seconds"] for m in metas[:SPEED_SAMPLE] if m.get("ok")]
    if not timed:
        return None
    audio = sum(m["audio_seconds"] for m in metas[:SPEED_SAMPLE] if m.get("ok")) / len(timed)
    per = sum(timed) / len(timed)
    boot = max(boots) if boots else 0.0
    full = project(timed, instances, boot)
    verdict = "fits" if full <= BUDGET_S else "does not fit"
    return {
        "presets_timed": len(timed),
        "wall_per_preset_s": round(per, 2),
        "audio_per_preset_s": round(audio, 2),
        "realtime_factor": round(audio / per, 3) if per else None,
        "boot_s": round(boot, 1),
        "instances_measured": measured,
        "instances_projected": instances,
        "full_tier_projection_s": round(full),
        "fits_budget": full <= BUDGET_S,
        "line": (f"speed: {len(timed)} presets timed, {per:.1f} s wall each for {audio:.1f} s of audio "
                 f"({audio / per:.2f}x real time) with {measured} instance(s) running; the full tier "
                 f"({FULL_TIER_PRESETS} x {RENDERS_PER_PRESET}) at {instances} instance(s) projects to "
                 f"{full / 3600:.2f} h: {verdict} the 3 h budget" + ("" if full <= BUDGET_S else
                                  " (spec 9.2: run the smoke presets plus every 4th synth and kit)")),
    }


def render(presets, *, out, jobs, sd_image, delugemu, qemu, engine, cache_root, engine_side=True, card_cache=None,
           elf_root=CACHE_ROOT, log=print):
    """Renders `presets` on both sides. References come from `cache_root` or are rendered into it; the test-port
    ELF is built once per firmware commit under `elf_root` (the main cache, whatever `cache_root` is)."""
    fw = firmware.firmware_dir()
    commit = firmware.commit(fw)
    out = Path(out).resolve()  # run.sh runs in the delugemu checkout: every path it gets must be absolute
    out.mkdir(parents=True, exist_ok=True)
    scratch = Path(tempfile.mkdtemp(prefix=".scratch-", dir=out))  # its own: two runs may share --out
    sd_image, delugemu, qemu, cache_root = (Path(x).resolve() for x in (sd_image, delugemu, qemu, cache_root))
    card_id = card_identity(sd_image)
    t0 = time.monotonic()
    hits = [p for p in presets if cached(p, cache_root, commit, card_id) is not None]
    elf = None
    metas, boots, instances = [], [], 0
    if len(hits) < len(presets):
        for need, what in ((sd_image, "the delugemu card image"), (delugemu, "delugemu"), (qemu, "delugemu's qemu")):
            if not need.exists():
                raise RuntimeError(f"{what} is missing: {need} (spec §14: park the ticket)")
        elf = firmware.build_elf(elf_root, fw, log=log)
        metas, boots, instances = run_references(presets, cache_root=cache_root, commit=commit, card_id=card_id,
                                                 elf=elf, fw=fw, sd_image=sd_image, delugemu=delugemu, qemu=qemu,
                                                 instances=jobs, scratch=scratch, log=log)
    results = []
    for p in presets:
        name = safe_name(p)
        entry = {"preset": p.card_path, "kind": p.kind, "card": str(p.card_root), "key": p.key(commit, card_id),
                 "reference_cached": p in hits}
        hit = cached(p, cache_root, commit, card_id)
        if hit is None:
            meta = p.ref_stem(cache_root, commit, card_id).with_suffix(".json")
            info = json.loads(meta.read_text()) if meta.exists() else {}
            entry["reference_error"] = info.get("error", "no Reference rendered (see the worker log)")
        else:
            wav, info = hit
            dst = out / f"{name}.reference.wav"
            shutil.copyfile(wav, dst)
            entry["reference_wav"] = str(dst)
            entry["cpu_direness"] = info["cpu_direness"]
            entry["start_sample"] = info.get("start_sample")
            entry["fx_song_sample"] = info.get("fx_song_sample")
            entry["stamp"] = info.get("stamp")
            entry["render_window"] = info.get("render_window")
        if engine_side:
            dst = out / f"{name}.engine.wav"
            # As `check` renders it (tier.engine_renders()): from the Reference's start sample, refused alike.
            extra = {"fx_song_sample": entry["fx_song_sample"]} if entry.get("fx_song_sample") is not None else {}
            code, err, wall = run_engine(p, engine, dst, scratch, card_cache,
                                         start_sample=entry.get("start_sample"), **extra)
            entry["engine_wall_s"] = round(wall, 2)
            problem = engine_problem(p, code, err, entry.get("start_sample"))
            if problem:
                entry["engine_error"] = problem
            else:
                entry["engine_wav"] = str(dst)
        results.append(entry)
        status = "ok" if ("reference_wav" in entry and (not engine_side or "engine_wav" in entry)) else "FAIL"
        ref_state = ("cached" if entry["reference_cached"] else "rendered" if "reference_wav" in entry
                     else "not rendered")
        log(f"{status} {p.card_path}: reference {ref_state}"
            + "".join(f"\n    {k}: {entry[k]}" for k in ("reference_wav", "engine_wav", "reference_error",
                                                       "engine_error") if k in entry))
    speed = speed_report(metas, boots, instances, jobs) if metas else None
    if speed:
        log(speed["line"])
    summary = {"firmware_commit": commit, "card_image": str(sd_image), "card_image_id": card_id,
               "elapsed_s": round(time.monotonic() - t0, 1), "presets": results, "speed": speed}
    (out / "run.json").write_text(json.dumps(summary, indent=1) + "\n")
    failed = [r for r in results if "reference_wav" not in r or (engine_side and "engine_wav" not in r)]
    if failed or os.environ.get("PARITY_KEEP_SCRATCH"):
        log(f"kept the worker logs and scripts in {scratch}")
    else:
        shutil.rmtree(scratch, ignore_errors=True)
    return summary, failed
