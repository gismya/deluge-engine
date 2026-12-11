"""Parity tiers (spec §9.1, §9.4): judge presets against their References, write the report and the listening pack.

Per preset, four renders:
- the Reference (delugemu), and its calibration twin, whose notes start 37 ms later;
- the Engine at two host window sizes (driver.WINDOW_TICKS_PER_READ).
The Engine (first window size) is compared with the Reference, the twin with the Reference (the preset's
self-variation), and the second window size with the first (the render-window check). metrics.judge() gives pass,
fail or listen; a preset missing a render is "not run".

The smoke tier's CI half has no delugemu: each `pack/` synth's Reference is stored in the repo as numbers only, its
features, its self-variation and the Engine's worst value per metric when it was stored (parity/references/pack/,
written by `store`), and only the Engine renders. The presets known to fail are listed, with the metrics over
tolerance and their values, in parity/known-failures.json. CI fails on any other failure, a metric over tolerance
that the list doesn't name, or a named one that got larger (gate()). `store` refuses to write anything worse than
what is stored unless it is named with --accept-worse.

Factory content never goes in the repo (spec §2): a report or stored Reference for a preset that isn't on the
firmware's pack/ card is refused inside the repo. Nothing here plays audio.
"""

import collections
import datetime
import json
import math
import os
import random
import shutil
import tempfile
from dataclasses import dataclass, field
from pathlib import Path

from tools.parity import driver, firmware, metrics, script as scripts, wavfile

ROOT = driver.ROOT
PACK_REFS = ROOT / "parity" / "references" / "pack"
PACK_REPORT = ROOT / "parity" / "report.md"
KNOWN_FAILURES = ROOT / "parity" / "known-failures.json"
# The CC0 DX7 test card (E20, tools/dx7_card.py): no factory or pack/ synth uses the DX7 oscillator, so its synths
# are stored and gated like pack/'s, in their own folder, known-failures list and report.
DX7_CARD = ROOT / "tests" / "fixtures" / "dx7-card"
DX7_REFS = ROOT / "parity" / "references" / "dx7"
DX7_KNOWN = ROOT / "parity" / "dx7-known-failures.json"
DX7_REPORT = ROOT / "parity" / "dx7-report.md"
# The saved-file card (E46, spec-v2 §12, tools/parity/saved.py): a CC0 pack/ synth edited and saved by the Engine,
# stored and gated like pack/'s, in its own folder, known-failures list and report.
SAVED_CARD = ROOT / "tests" / "fixtures" / "saved-card"
SAVED_REFS = ROOT / "parity" / "references" / "saved"
SAVED_KNOWN = ROOT / "parity" / "saved-known-failures.json"
SAVED_REPORT = ROOT / "parity" / "saved-smoke-report.md"
# The song FX tier's pack/ set (E18, tools/parity/songfx.py): pack/ synths with a send, rendered with a 4 s tail.
SONGFX_REFS = ROOT / "parity" / "references" / "songfx"
SONGFX_KNOWN = ROOT / "parity" / "songfx-known-failures.json"
SONGFX_REPORT = ROOT / "parity" / "songfx-report.md"
# The song FX tier's FX-song set (E37, #132): the same pack/ synths with a send under the CC0 fixture FX song.
FX_SONG_DIR = ROOT / "tests" / "fixtures" / "fx-song"
FX_SONG_CARD_PATH = "SONGS/FX SONG.XML"
FX_SONG_FILE = FX_SONG_DIR / FX_SONG_CARD_PATH
SONGFX_FX_REFS = ROOT / "parity" / "references" / "songfx-fx"
SONGFX_FX_KNOWN = ROOT / "parity" / "songfx-fx-known-failures.json"
CACHE = Path.home() / ".cache" / "deluge-engine"
LISTEN_ROOT = CACHE / "listening"
REPORT_ROOT = CACHE / "parity"
LISTEN_MAX = 20  # pairs, worst first
LISTEN_RANDOM = 3  # plus this many from the rest, at random
LISTEN_RMS_DB = -20.0  # both sides of a pair are set to this RMS
LISTEN_PEAK_DB = -1.0  # unless a peak would pass this: then both come down together
STORED_FORMAT = 2  # 2: the Engine's worst values stored too, readable JSON
SIGNIFICANT = 4  # digits a stored metric value keeps; the gate compares at this rounding

# Spec §9.1's local smoke presets: about 12 factory presets covering each sound type. The factory card has no
# wavetable or DX7 synth: the DX7 test card covers DX7, and wavetable is covered by none (the report says so).
FACTORY_SMOKE = (
    ("SYNTHS/000 Rich Saw Bass.XML", "subtractive, saw"),
    ("SYNTHS/017 Impact Saw Lead.XML", "subtractive, analog saw"),
    ("SYNTHS/010 Gravel Basscamp.XML", "subtractive, analog square"),
    ("SYNTHS/135 Soothing Growth Pad.XML", "subtractive pad"),
    ("SYNTHS/049 Basic FM.XML", "FM"),
    ("SYNTHS/051 FM Rich Brass.XML", "FM"),
    ("SYNTHS/033 Rich Square.XML", "ring mod"),
    ("SYNTHS/070 Glockenspiel.XML", "ring mod"),
    ("SYNTHS/168 Hang Drum.XML", "sample"),
    ("SYNTHS/169 Double Bass.XML", "sample"),
    ("KITS/000 TR-808.XML", "kit"),
    ("KITS/003 TR-909.XML", "kit"),
)
UNCOVERED_TYPES = ("wavetable",)
# What E20 found on the DX7 test card, for its report (parity/dx7-report.md).
DX7_NOTE = ("DX7 Fixed Pluck is the card's one preset with oscillator key sync off: at each note the firmware starts "
            "every operator's phase from getNoise() (DxVoice::oscUnSync), so where the modulators sit against the "
            "carrier depends on the random generator's state, which differs between delugemu and the Engine. The same "
            "preset with key sync on (otherwise identical) passed (E20, local run). getNoise() also sets every "
            "operator's per-voice detune at each DX7 note, key sync or not (DxVoice::init, dx7note.cpp:258); it moves "
            "the pitch only with the preset's dx7randomdetune above 0, which no preset on the DX7 test card sets. It "
            "stays failed at its tolerance "
            "and on the listening list (spec §9.5); its blind pairs are in ~/.cache/deluge-engine/listening/dx7/.")

# The song FX tier's report (parity/songfx-report.md, E18).
SONGFX_NOTE = ("Song FX (E18): pack/ synths with a reverb or delay send (reverbAmount or delayFeedback at least 14 on the "
               "Deluge's 0-50 scale), each under the blank song's defaults on both sides (spec §1), with the preset "
               "script of spec §9.1 and a 4 s tail after the last note-off instead of 1.5 s. The last note's segment runs "
               "to the end of the capture, so its level, envelope and release take in the reverb and delay tail. "
               "Same tolerances as the preset tier, never loosened (spec §9.5).")
# The FX-song section of parity/songfx-report.md (E37, #132).
SONGFX_FX_NOTE = ("Song FX under an FX song (E37, #132): the same pack/ synths with a send and 4 s tail, played under "
                  "the CC0 fixture song tests/fixtures/fx-song/SONGS/FX SONG.XML (100 BPM at magnitude 1, digital "
                  "reverb room 0.9, synced 8th-note analog song delay, LPF 12 dB and HPF moved, EQ, master compressor "
                  "engaged). Engine: `render --script --fx-song`; Reference: delugemu `load song` then `load synth` "
                  "(an empty clip in the fixture song lands delugemu in clip view so `load synth` swaps the preset in). "
                  "Same tolerances as the preset tier, never loosened (spec §9.5).")


@dataclass
class Result:
    preset: str  # card path
    kind: str
    card: str
    status: str = "not run"  # pass | fail | listen | not run
    reasons: list = field(default_factory=list)
    engine: dict = None  # worst value per metric: Engine against Reference
    calibration: dict = None  # Reference against its calibration twin
    window: dict = None  # Engine at the second window size against the first
    notes: list = None  # per note, the Engine's metrics
    wavs: dict = field(default_factory=dict)  # reference / engine WAV paths, for the listening pack
    features: dict = None  # the Reference's (for `store`); not written to results.json
    label: str = ""  # what the preset stands for in its tier (a sound type)
    lines: list = None  # its script
    engine_error: str = ""  # why the first Engine render failed, if it did
    excluded: str = ""  # why the preset can't be judged in this tier at all (not run, and not a failure)
    start_sample: int = None  # the Reference's audio sample timer where the sample clock took its first play line
    fx_song_sample: int = None  # the Reference's audio sample timer when `load song` finished (E37)
    stamps: dict = None  # "report sample" stamps: {"reference": n, "engine": [n per window size]} (seam S8)
    stored_status: str = None  # the verdict when its Reference was stored (the CI tier's baseline)
    known: dict = None  # its parity/known-failures.json entry, if it is a known failure
    regression: list = field(default_factory=list)  # why the gate fails it (gate())
    render_windows: dict = None  # mean render window in samples: {"delugemu": n, "engine": [n per window size]}

    def badness(self):
        return metrics.badness(self.engine) if self.engine else 0.0

    def summary(self):
        out = {k: getattr(self, k) for k in ("preset", "kind", "card", "status", "reasons", "engine", "calibration",
                                             "window", "notes", "wavs", "label", "excluded", "stored_status", "known",
                                             "regression", "render_windows", "start_sample", "fx_song_sample",
                                             "stamps")}
        return json.loads(json.dumps(out, default=_json_default))


def _json_default(v):
    if isinstance(v, float) and math.isinf(v):
        return "inf"
    raise TypeError(type(v))


def _finite(d):
    """A dict of metric values with inf as the string "inf" (JSON has no infinity)."""
    if d is None:
        return None
    return {k: ("inf" if isinstance(v, float) and math.isinf(v) else v) for k, v in d.items()}


def _unfinite(d):
    if d is None:
        return None
    return {k: (math.inf if v == "inf" else v) for k, v in d.items()}


def finish(result, reference, engine_wavs, calibration_features=None, log=print):
    """Judges one preset from its Reference's features, its calibration (the twin's features, or a stored
    self-variation dict) and its two Engine renders (paths; None for a render that failed)."""
    lines = result.lines
    first, second = engine_wavs
    if first is None:
        result.status = "not run"
        result.reasons.append(result.engine_error or "no Engine render")
        return result
    engine = metrics.analyse(first, lines, align_to=reference)
    cmp = metrics.compare(reference, engine)
    result.engine, result.notes = cmp["worst"], cmp["notes"]
    if isinstance(calibration_features, dict) and "notes" in calibration_features:
        result.calibration = metrics.compare(reference, calibration_features)["worst"]
    elif calibration_features is not None:
        result.calibration = calibration_features
    if second is not None:
        result.window = metrics.compare(engine, metrics.analyse(second, lines, align_to=engine))["worst"]
    status, reasons = metrics.judge(result.engine, result.calibration, result.window)
    if second is None:
        reasons.append("render window not checked: the second Engine render failed")
        if status == "pass":
            status = "listen"
    result.status = status
    result.reasons += reasons
    log(f"{status} {result.preset}" + "".join(f"\n    {r}" for r in reasons))
    return result


def engine_renders(preset, *, engine, out, scratch, card_cache, start_sample=None, fx_song_sample=None, windows=None,
                   stamps=None):
    """The Engine at both window sizes, from the Reference's `start_sample` (and `fx_song_sample` for an FX song):
    ([wav or None, wav or None], first error or ""). Each render's mean window in samples goes in `windows` (a list),
    and its "report sample" stamp in `stamps` (a list), when given. A render driver.engine_problem() finds a problem
    with is refused (None): DMA overruns, a line late on the sample clock, or a stamp missing or not within a render
    window after the Reference's."""
    wavs, error = [], ""
    for ticks in driver.WINDOW_TICKS_PER_READ:
        dst = Path(out) / f"{driver.safe_name(preset)}.engine-t{ticks}.wav"
        extra = {"fx_song_sample": fx_song_sample} if fx_song_sample is not None else {}
        code, err, _wall = driver.run_engine(preset, engine, dst, scratch, card_cache, ticks_per_read=ticks,
                                             start_sample=start_sample, **extra)
        if windows is not None:
            windows.append(driver.window_mean(err) if code == 0 else None)
        if stamps is not None:
            stamps.append(scripts.stamp(driver.play_events(err)) if code == 0 else None)
        problem = driver.engine_problem(preset, code, err, start_sample, ticks_per_read=ticks)
        wavs.append(None if problem else str(dst))
        error = error or problem
    return wavs, error


def new_result(preset, label=""):
    return Result(preset.card_path, preset.kind, str(preset.card_root), label=label, lines=preset.lines)


def missing_samples(preset):
    """The samples a preset names that neither its card folder nor its sample roots have (E57). The Engine plays from
    those, while delugemu's card image may hold them (four pack/ synths name factory samples): such a preset can't be
    judged on its card."""
    have = {card_path for card_path, _ in preset.files}
    return [ref for ref in scripts.referenced_files((Path(preset.card_root) / preset.card_path).read_bytes())
            if ref not in have]


def exclude(preset, label=""):
    """A Result for a preset this tier can't judge: not run, with the reason, not counted as a failure."""
    result = new_result(preset, label)
    missing = missing_samples(preset)
    result.excluded = (f"names {len(missing)} sample(s) its card folder lacks ({', '.join(missing[:3])}): the Engine "
                       "would play without them, and the Reference would take them from delugemu's card image")
    result.reasons.append(result.excluded)
    return result


def check(presets, *, out, jobs, sd_image, delugemu, qemu, engine, cache_root, card_cache=None, labels=None,
          log=print):
    """Spec §9.1 in full, with delugemu: each preset's Reference and calibration twin (cached), the Engine at two
    window sizes, and the verdict. Returns the Results in the presets' order."""
    out = Path(out).resolve()
    out.mkdir(parents=True, exist_ok=True)
    runnable = [p for p in presets if not missing_samples(p)]
    twins = {p.card_path: driver.twin(p) for p in runnable}
    summary, _failed = driver.render(runnable + list(twins.values()), out=out / "references", jobs=jobs,
                                     sd_image=sd_image, delugemu=delugemu, qemu=qemu, engine=engine,
                                     cache_root=cache_root, engine_side=False, card_cache=card_cache, log=log)
    by_key = {(e["preset"], e["key"]): e for e in summary["presets"]}
    commit, card_id = summary["firmware_commit"], summary["card_image_id"]
    scratch = Path(tempfile.mkdtemp(prefix=".engine-", dir=out))
    results = []
    try:
        for preset in presets:
            label = (labels or {}).get(preset.card_path, "")
            if preset.card_path not in twins:
                results.append(exclude(preset, label))
                log(f"not run {preset.card_path}: {results[-1].excluded}")
                continue
            twin = twins[preset.card_path]
            result = new_result(preset, label)
            ref = by_key.get((preset.card_path, preset.key(commit, card_id)), {})
            cal = by_key.get((twin.card_path, twin.key(commit, card_id)), {})
            if "reference_wav" not in ref:
                result.reasons.append("no Reference: " + ref.get("reference_error", "not rendered"))
                results.append(result)
                log(f"not run {preset.card_path}: {result.reasons[-1]}")
                continue
            result.wavs["reference"] = ref["reference_wav"]
            reference = metrics.analyse(ref["reference_wav"], preset.lines)
            result.features = reference
            twin_features = None
            if "reference_wav" in cal:
                twin_features = metrics.analyse(cal["reference_wav"], twin.lines, align_to=reference)
            result.start_sample = ref.get("start_sample")
            result.fx_song_sample = ref.get("fx_song_sample")
            result.render_windows = {"delugemu": ref.get("render_window"), "engine": []}
            result.stamps = {"reference": ref.get("stamp"), "engine": []}
            wavs, result.engine_error = engine_renders(preset, engine=engine, out=out, scratch=scratch,
                                                       card_cache=card_cache, start_sample=result.start_sample,
                                                       fx_song_sample=result.fx_song_sample,
                                                       windows=result.render_windows["engine"],
                                                       stamps=result.stamps["engine"])
            if wavs[0]:
                result.wavs["engine"] = wavs[0]
            results.append(finish(result, reference, wavs, twin_features, log=log))
    finally:
        shutil.rmtree(scratch, ignore_errors=True)
    return results, {"firmware_commit": commit, "card_image_id": card_id}


# ---- stored References (the smoke tier in CI)

def stored_path(preset, folder=PACK_REFS):
    return Path(folder) / (driver.safe_name(preset) + ".json")


def rounded(v):
    """A metric value as stored: SIGNIFICANT digits, inf as "inf", None kept."""
    if v is None:
        return None
    if isinstance(v, str) or math.isinf(v):
        return "inf"
    return float(f"{v:.{SIGNIFICANT}g}")


def _value(v):
    return math.inf if v == "inf" else v


def readable_json(data):
    """JSON a diff can read: one key per line, sorted; a list of plain values stays on one line."""
    def enc(v, ind):
        pad = " " * (ind + 1)
        if isinstance(v, dict):
            if not v:
                return "{}"
            return "{\n" + ",\n".join(f"{pad}{json.dumps(k)}: {enc(v[k], ind + 1)}" for k in sorted(v)) + \
                "\n" + " " * ind + "}"
        if isinstance(v, list) and any(isinstance(x, (dict, list)) for x in v):
            return "[\n" + ",\n".join(pad + enc(x, ind + 1) for x in v) + "\n" + " " * ind + "]"
        return json.dumps(v, separators=(", ", ": "))
    return enc(data, 0) + "\n"


def update_section(path, begin, end, heading, lines):
    """Puts `lines` between the `begin` and `end` markers of the report at `path`, replacing what was there, or at its
    end under "## `heading`". The Pieces' and Song FX sections of parity/report.md, which other runs rewrite around."""
    path = Path(path)
    text = path.read_text() if path.exists() else ""
    block = "\n".join([begin, ""] + list(lines) + ["", end]) + "\n"
    if begin in text and end in text:
        head, rest = text.split(begin, 1)
        after = rest.split(end, 1)[1].lstrip("\n")
        text = head + block + ("\n" + after if after else "")  # the blank line before what follows stays
    else:
        text = text.rstrip("\n") + f"\n\n## {heading}\n\n" + block
    path.write_text(text)
    return path


def known_entry(result):
    """A failing Result's parity/known-failures.json entry: its status, the metrics over tolerance with their
    (rounded) values, and the metrics that also vary by themselves."""
    return {"status": result.status,
            "over": {m: rounded(result.engine[m]) for m in metrics.over(result.engine or {})},
            "self_varies": metrics.over(result.calibration or {}, 0.5)}


# Each stored set's folder: its known-failures list, which presets it holds, and the tickets that say what was tried.
KNOWN_SETS = {
    PACK_REFS: (KNOWN_FAILURES, "pack/ synths", "E7 and E23"),
    DX7_REFS: (DX7_KNOWN, "DX7 test card's synths (tests/fixtures/dx7-card)", "E20"),
    SAVED_REFS: (SAVED_KNOWN, "saved, edited pack/ synths, one roll per template and saved, edited CC0 Kits "
                              "(tests/fixtures/saved-card, E46, E50, E57)", "E46, E50 and E57"),
    SONGFX_REFS: (SONGFX_KNOWN, "pack/ synths with a reverb or delay send (song FX, E18: rendered with a 4 s tail)",
                  "E18"),
    SONGFX_FX_REFS: (SONGFX_FX_KNOWN,
                     "pack/ synths with a reverb or delay send under the fixture FX song (E37: 4 s tail)", "E37"),
}


def known_beside(folder):
    """The known-failures list that goes with a folder of stored References (another folder: its own
    known-failures.json)."""
    known = KNOWN_SETS.get(Path(folder))
    return known[0] if known else Path(folder) / "known-failures.json"


def known_about(path):
    """The "about" text of the known-failures list at `path`."""
    which, tried = next(((which, tried) for known, which, tried in KNOWN_SETS.values() if known == Path(path)),
                        KNOWN_SETS[PACK_REFS][1:])
    return (f"The {which} the smoke Parity tier knows fail (spec §9.5: a failed preset stays failed, at its "
            f"tolerance; see docs/implementation-notes.md, {tried}, for what was tried). Per preset: the "
            "metrics over tolerance with the Engine's worst value "
            f"({SIGNIFICANT} significant digits), and those whose self-variation is above half the tolerance "
            "(listen too). CI fails on any other failure, on a metric over tolerance not named here, and on a "
            "named one now larger. Written by `python3 -m tools.parity store`, which refuses to make an entry "
            "worse unless --accept-worse names the preset.")


def load_known(path=KNOWN_FAILURES):
    path = Path(path)
    return json.loads(path.read_text())["presets"] if path.exists() else {}


def write_known(results, path=KNOWN_FAILURES, commit=None, keep=None):
    """Writes the known-failures list of `results`' failures, with the entries of `keep` (other presets' entries,
    kept as they were) beside them."""
    entries = dict(keep or {})
    entries.update({r.preset: known_entry(r) for r in results if r.status == "fail"})
    data = {
        "about": known_about(path),
        "firmware_commit": commit,
        "tolerances": dict(metrics.TOLERANCES),
        "presets": entries,
    }
    Path(path).write_text(readable_json(data))
    return entries


def worse(before, status, engine):
    """How `status` and `engine` (worst value per metric) are worse than `before` ({"status", "over": the metrics
    over tolerance with their stored values}; None: a preset stored as passing or listening, nothing over). The gate's
    rule, and `store`'s: a worse verdict (pass < listen < fail < not run), a metric over tolerance that wasn't, or
    one that was and is now larger than stored at SIGNIFICANT digits. Returns the reasons (empty: not worse)."""
    out = []
    was = (before or {}).get("status") or "pass"
    if RANK[status] > RANK[was]:
        out.append(f"{was} when stored, {status} now" if before else f"not stored before, {status} now")
    before = before or {}
    allowed = before.get("over") or {}
    for m in metrics.over(engine or {}):
        now = rounded(engine[m])
        if m not in allowed:
            out.append(f"{m} {metrics.fmt(engine[m])} > {metrics.TOLERANCES[m]:g}: was under tolerance")
        elif _value(now) > _value(allowed[m]):
            out.append(f"{m} {metrics.fmt(engine[m])}: was {metrics.fmt(_value(allowed[m]))}, larger now")
    if engine is not None:
        for m in allowed:
            if engine.get(m) is None:
                out.append(f"{m} no longer measured (was {metrics.fmt(_value(allowed[m]))})")
    return out


def _stored_baseline(path):
    """The baseline a stored Reference holds: {"status", "over"} (None when there is none)."""
    if not path.exists():
        return None
    data = json.loads(path.read_text())
    engine = _unfinite(data.get("engine")) or {}
    return {"status": data.get("status"), "over": {m: rounded(engine[m]) for m in metrics.over(engine)}}


def _matches(name, preset):
    return name in (preset, Path(preset).stem)


def store(results, presets, commit, folder=PACK_REFS, known_path=None, accept=(), keep_others=False, log=print):
    """Writes each preset's Reference as numbers (its features, its self-variation, the Engine's worst values and the
    verdict) and parity/known-failures.json. Only `pack/` presets, or the DX7 or saved test card's (CC0 all).

    Refuses (writes nothing, raises StoreRefused) when a preset would be stored worse than it is now (worse()), or
    a stored preset would be dropped while it is still on pack/ and judged, unless `accept` names it (its card path
    or its file name without .XML). Each acceptance is logged. A preset now excluded or gone from pack/ is dropped.

    `keep_others` (`store --only`, E57): `presets` are some of the set; every other stored Reference and known-failures
    entry stays as it is (a set rendered at an older firmware commit keeps its References)."""
    folder = Path(folder)
    known_path = Path(known_path) if known_path else known_beside(folder)
    guard_repo_paths([folder, known_path], presets)
    known = load_known(known_path)
    keep = [(r, p) for r, p in zip(results, presets) if r.features is not None and r.calibration is not None]
    kept = {p.card_path for _, p in keep}
    gone = {p.card_path: r.excluded for r, p in zip(results, presets) if r.excluded}
    refused, accepted, used = [], [], set()
    for result, preset in keep:
        before = known.get(preset.card_path) or _stored_baseline(stored_path(preset, folder))
        reasons = worse(before, result.status, result.engine)
        if reasons:
            names = [a for a in accept if _matches(a, preset.card_path)]
            (accepted if names else refused).append((preset.card_path, reasons))
            used.update(names)
    on_pack = {p.card_path for p in presets}
    for old in sorted(folder.glob("*.json")) if folder.exists() else []:
        card_path = json.loads(old.read_text()).get("preset", old.name)
        if card_path in kept or (keep_others and card_path not in on_pack):
            continue
        if card_path in gone:
            log(f"DROPPED {card_path}: stored, but not judged here now ({gone[card_path]})")
            continue
        if card_path not in on_pack:  # renamed or removed from pack/: nothing to keep
            continue
        names = [a for a in accept if _matches(a, card_path)]
        (accepted if names else refused).append((card_path, ["would be dropped: no Reference or calibration this run"]))
        used.update(names)
    for name, reasons in accepted:
        log(f"ACCEPTED WORSE {name}: " + "; ".join(reasons))
    for name in accept:
        if name not in used:
            log(f"--accept-worse {name}: nothing worse to accept")
    if refused:
        raise StoreRefused(refused)
    folder.mkdir(parents=True, exist_ok=True)
    for old in folder.glob("*.json"):  # a preset no longer stored (gone, now excluded, or accepted) leaves nothing
        if not keep_others or json.loads(old.read_text()).get("preset", old.name) in on_pack:
            os.remove(old)
    written = []
    for result, preset in keep:
        data = {
            "format": STORED_FORMAT,
            "preset": preset.card_path,
            "kind": preset.kind,
            "preset_hash": preset.preset_hash,
            "script_hash": preset.script_hash,
            "firmware_commit": commit,
            "calibration": _finite(result.calibration),
            "engine": {m: rounded(v) for m, v in (result.engine or {}).items()},
            "start_sample": result.start_sample,
            "stamp": (result.stamps or {}).get("reference"),
            "status": result.status,
            "features": result.features,
        }
        if preset.fx_song is not None:
            data["fx_song"] = preset.fx_song[0]
            if result.fx_song_sample is not None:
                data["fx_song_sample"] = result.fx_song_sample
        path = stored_path(preset, folder)
        path.write_text(readable_json(data))
        written.append(path)
    others = {k: v for k, v in known.items() if k not in on_pack} if keep_others else {}
    write_known([r for r, _ in keep], known_path, commit, keep=others)
    return written


class StoreRefused(RuntimeError):
    def __init__(self, refused):
        self.refused = refused
        super().__init__("store refused: " + " | ".join(f"{n}: {'; '.join(r)}" for n, r in refused)
                         + " (name each with --accept-worse to accept it)")


def stored_check(presets, *, engine, out, folder=PACK_REFS, known_path=None, card_cache=None, commit=None, log=print):
    """The smoke tier without delugemu: the Engine against each preset's stored Reference, then gate()."""
    known = load_known(known_path or known_beside(folder))
    out = Path(out).resolve()
    out.mkdir(parents=True, exist_ok=True)
    scratch = Path(tempfile.mkdtemp(prefix=".engine-", dir=out))
    results = []
    try:
        for preset in presets:
            if missing_samples(preset):
                results.append(exclude(preset))
                log(f"not run {preset.card_path}: {results[-1].excluded}")
                continue
            result = new_result(preset)
            path = stored_path(preset, folder)
            if not path.exists():
                result.reasons.append(f"no stored Reference ({path.name}): run python3 -m tools.parity store")
                results.append(result)
                log(f"not run {preset.card_path}: {result.reasons[-1]}")
                continue
            data = json.loads(path.read_text())
            stale = [k for k in ("preset_hash", "script_hash") if data.get(k) != getattr(preset, k)]
            if data.get("format") != STORED_FORMAT:
                stale.append("format")
            if stale:
                result.reasons.append(f"stored Reference is stale ({', '.join(stale)} changed): run python3 -m "
                                      "tools.parity store")
                results.append(result)
                log(f"not run {preset.card_path}: {result.reasons[-1]}")
                continue
            if commit and data.get("firmware_commit") != commit:
                result.reasons.append(f"stored Reference from firmware {data.get('firmware_commit', '?')[:9]}, "
                                      f"the Engine is built from {commit[:9]}")
            result.stored_status = data.get("status")
            result.known = known.get(preset.card_path)
            result.start_sample = data.get("start_sample")
            result.fx_song_sample = data.get("fx_song_sample")
            result.stamps = {"reference": data.get("stamp"), "engine": []}
            wavs, result.engine_error = engine_renders(preset, engine=engine, out=out, scratch=scratch,
                                                       card_cache=card_cache, start_sample=result.start_sample,
                                                       fx_song_sample=result.fx_song_sample,
                                                       stamps=result.stamps["engine"])
            if wavs[0]:
                result.wavs["engine"] = wavs[0]
            results.append(finish(result, data["features"], wavs, _unfinite(data["calibration"]), log=log))
    finally:
        shutil.rmtree(scratch, ignore_errors=True)
    gate(results)
    return results


RANK = {"pass": 0, "listen": 1, "fail": 2, "not run": 3}


def gate(results):
    """The CI tier's gate: sets each Result's `regression` (worse(), against its known-failures.json entry, or for a
    preset not on that list, its stored verdict with nothing over tolerance). A known failure that is no worse stays
    failed in the report, at its tolerance, and passes the gate. Returns the Results that regressed."""
    for r in results:
        if r.excluded:
            continue
        r.regression = worse(r.known or {"status": r.stored_status, "over": {}}, r.status, r.engine)
    return regressions(results)


def regressions(results):
    return [r for r in results if r.regression]


# ---- the report

def guard_repo_paths(paths, presets):
    """Refuses to write inside the repo for a preset that isn't on the firmware's pack/ card, the DX7 test card or the
    saved card, or an FX song outside those CC0 fixtures (spec §2): factory content and renders of it never go in the
    repo, and a report of local presets stays outside it too."""
    cc0 = [(firmware.firmware_dir() / "pack").resolve(), DX7_CARD.resolve(), SAVED_CARD.resolve()]
    cc0_songs = cc0 + [FX_SONG_DIR.resolve()]
    inside = [p for p in paths if Path(p).resolve().is_relative_to(ROOT.resolve())]
    if not inside:
        return
    foreign = [p.card_path for p in presets
               if not all(any(Path(root).resolve().is_relative_to(card) for card in cc0)
                          for root in (p.card_root, *p.sample_roots))]
    foreign += [p.fx_song[0] for p in presets if p.fx_song is not None
                and not any(Path(p.fx_song[1]).resolve().is_relative_to(card) for card in cc0_songs)]
    if foreign:
        raise RuntimeError(f"refusing to write {inside[0]} inside the repo for presets or FX songs not on CC0 cards: "
                           f"{', '.join(foreign[:3])} (spec §2); write it under {REPORT_ROOT}")


def _cell(worst, m):
    if not worst or worst.get(m) is None:
        return "-"
    v = worst[m]
    text = metrics.fmt(v)
    return f"**{text}**" if v > metrics.TOLERANCES[m] else text


REPEATABILITY_NOTE = (
    "A Reference repeats to the byte for the same job: the same card clone (it holds every file of the job's "
    "presets, so a preset rendered in another job boots from another card) and the same script; each preset has a "
    "boot of its own. Twelve renders of one preset in one job, four alone and eight with four delugemu instances "
    "running, gave the same WAV (script v9). The same preset in another job can start on another sample (243118 "
    "against 243103 in E7's check), so a free-running LFO meets the notes elsewhere. Each test-port request is in the "
    "firmware's receive ring before the emulator runs on, each reply is read in the link step it went out in, and "
    "every exchange's steps are counted: a Reference where one took more than it should is refused and rendered "
    "again. Since script v10 the session holds the test port's sample clock (seam S8): the play lines run at the "
    "start of a render window, each wait lasts exactly its ms * 44.1 samples on both sides, and the \"report "
    "sample\" line after the lead-in stamps the sample the first note starts on, so the start sample (the stamp less "
    "the lead-in) is exact. A Reference with a clocked line late, or play lines still going in at the stamp, is "
    "refused. Numbers stored before v10 aren't comparable with these.")


def stamp_note(results):
    """One line on the sample clock's stamps: how far the Engine's first note started from the Reference's (the
    Engine plays from the Reference's start sample but reaches it only at a render window's end), or [] without
    stamps."""
    gaps = [r.stamps["engine"][0] - r.stamps["reference"] for r in results
            if r.stamps and r.stamps.get("reference") is not None and r.stamps.get("engine")
            and r.stamps["engine"][0] is not None]
    if not gaps:
        return []
    exact = sum(1 for g in gaps if g == 0)
    return [f"Sample clock stamps (the sample each side's first note starts on), Engine at its default window less "
            f"the Reference: {exact} of {len(gaps)} presets exact; range {min(gaps)} to {max(gaps)} samples, median "
            f"{sorted(gaps)[len(gaps) // 2]}. The Engine starts its lead-in on the first render window boundary at or "
            "after the Reference's start sample."]


TRIED_NOTE = ("What was tried on the known failures, and why they stay failed: the notes tagged (E7) and (E23) in "
              "docs/implementation-notes/.")


FACTORY_RESULTS = REPORT_ROOT / "full" / "results.json"
KIT_RESULTS = REPORT_ROOT / "kits" / "results.json"


def factory_summary(path=FACTORY_RESULTS, kits_path=None):
    """Lines for the committed report: the local factory tiers' counts per verdict (synths at `path`, kits at
    `kits_path`, default KIT_RESULTS), [] for a tier that hasn't run. Never a preset name or a number per preset: those
    stay in the local reports (decision #11, AGENTS.md)."""
    lines = []
    for what, tier_path in (("synth", path), ("kit", KIT_RESULTS if kits_path is None else kits_path)):
        tier_path = Path(tier_path)
        if not tier_path.exists():
            continue
        data = json.loads(tier_path.read_text())
        presets = data.get("presets", [])
        counts = collections.Counter("not judged here" if p.get("excluded") else p.get("status") for p in presets)
        commit = (data.get("meta") or {}).get("firmware_commit") or "unknown"
        verdicts = ", ".join(f"{counts.get(s, 0)} {s}" for s in ("pass", "fail", "listen", "not run"))
        if counts.get("not judged here"):
            verdicts += f", {counts['not judged here']} not judged here"
        lines.append(f"Factory {what} tier, run locally (its report stays out of the repo): {len(presets)} {what}s: "
                     f"{verdicts}, firmware {commit[:9]}.")
    return lines


def report_lines(results, *, title, presets, meta=None, notes=(), known=None, known_path=None, level=1):
    """The Markdown lines of a report (heading `#` at `level=1`, `##` when embedded as a section at `level=2`)."""
    h1, h2 = "#" * level, "#" * (level + 1)
    counts = {s: sum(1 for r in results if r.status == s) for s in ("pass", "fail", "listen", "not run")}
    lines = [f"{h1} {title}", ""]
    if any(r.excluded for r in results):
        counts["not run"] -= sum(1 for r in results if r.excluded)
        counts["not judged here"] = sum(1 for r in results if r.excluded)
    meta = dict(meta or {})
    stamp = meta.pop("written", None) or datetime.date.today().isoformat()
    lines.append(f"Written {stamp} by `python3 -m tools.parity`."
                 + "".join(f" {k.replace('_', ' ').capitalize()}: `{v}`." for k, v in meta.items() if v))
    lines += ["", "Status: " + ", ".join(f"{counts[s]} {s}" for s in counts) + ".", ""]
    lines += [
        "Tolerances (spec §9.1's starting ones; never loosened to pass, spec §9.5): "
        + ", ".join(f"{metrics.LABELS[m]} {metrics.TOLERANCES[m]:g}" for m in metrics.METRICS) + ".",
        "Each metric cell is the Engine's worst note against the Reference; **bold** is over the tolerance, and any "
        "bold cell fails the preset. *Self-var.* lists the metrics whose self-variation (the Reference against itself "
        "started 37 ms later) is above half the tolerance: they put the preset on the listening list too, and under "
        "the tolerance they make it listen rather than pass; they never turn a fail into a listen (spec §9.5). "
        "*Window* is the worst ratio to tolerance between the Engine's two host window sizes.",
        "",
        "| Preset | Status | " + " | ".join(metrics.LABELS[m] for m in metrics.METRICS) + " | Self-var. | Window |",
        "|---|---|" + "---|" * len(metrics.METRICS) + "---|---|",
    ]
    for r in results:
        noisy = ", ".join(metrics.LABELS[m].split(" ")[0] for m in metrics.over(r.calibration or {}, 0.5)) or (
            "-" if r.calibration else "?")
        window = metrics.fmt(metrics.badness(r.window)) if r.window else "-"
        name = r.preset + (f" ({r.label})" if r.label else "")
        status = "not judged here" if r.excluded else r.status
        lines.append(f"| {name} | {status} | " + " | ".join(_cell(r.engine, m) for m in metrics.METRICS)
                     + f" | {noisy} | {window} |")
    regressed = [r for r in results if r.regression]
    if regressed:
        lines += ["", f"{h2} Regressions (the gate fails on these)", ""]
        lines += [f"- **{r.preset}**: " + "; ".join(r.regression) for r in regressed]
    if known is not None:
        listed = Path(known_path or KNOWN_FAILURES).resolve()
        lines += ["", f"{h2} Known failures ({listed.relative_to(ROOT.resolve())}: failures that stay failed; the gate fails only if one gets worse)", ""]
        lines += [f"- **{name}**: " + ", ".join(f"{metrics.LABELS[m]} {metrics.fmt(_value(v))}"
                                              for m, v in entry["over"].items())
                  + (f"; self-varies: {', '.join(metrics.LABELS[m] for m in entry['self_varies'])}"
                     if entry.get("self_varies") else "")
                  for name, entry in sorted(known.items())] or ["- none"]
    flagged = sorted((r for r in results if r.status != "pass" and not r.excluded),
                     key=lambda r: (r.status == "not run", -r.badness()))
    if flagged:
        lines += ["", f"{h2} Not passed, worst first", ""]
        for r in flagged:
            lines.append(f"- **{r.preset}** ({r.status}): " + ("; ".join(r.reasons) or "-"))
    windowed = [r for r in results if metrics.window_matters(r.window, r.calibration)]
    if windowed:
        lines += ["", f"{h2} Render window", "",
                  "The Engine at its two host window sizes (spec §9.1) differs beyond a tolerance on these presets, "
                  "on metrics that don't vary by themselves: for them window size matters. The verdict above is the "
                  "default window's, the one compared with the Reference.", ""]
        for r in windowed:
            lines.append(f"- **{r.preset}**: " + ", ".join(
                f"{metrics.LABELS[m]} {metrics.fmt(r.window[m])}" for m in metrics.window_matters(r.window,
                                                                                               r.calibration)))
    excluded = [r for r in results if r.excluded]
    if excluded:
        lines += ["", f"{h2} Not judged in this tier", ""]
        lines += [f"- **{r.preset}**: {r.excluded}" for r in excluded]
    questions = tolerance_questions(results) + window_questions(results)
    notes = list(notes) + stamp_note(results)
    if questions or notes:
        lines += ["", f"{h2} Notes and questions for the user", ""]
        lines += [f"- {n}" for n in notes]
        lines += [f"- {q}" for q in questions]
    return lines


def report(results, *, title, path, presets, meta=None, notes=(), known=None, known_path=None):
    """Writes the Markdown report: per preset its status and worst metrics, the gate's regressions, the known
    failures (`known`: the presets of `known_path`, parity/known-failures.json by default, or None to leave the
    section out), then the reasons, worst first. No audio."""
    path = Path(path)
    guard_repo_paths([path], presets)
    lines = report_lines(results, title=f"Parity report: {title}", presets=presets, meta=meta, notes=notes,
                         known=known, known_path=known_path, level=1)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("\n".join(lines) + "\n")
    return path


def tolerance_questions(results):
    """A tolerance that most presets' own self-variation passes half of can't sort them: the report asks."""
    judged = [r for r in results if r.calibration]
    out = []
    for m in metrics.METRICS:
        noisy = [r for r in judged if m in metrics.over(r.calibration, 0.5)]
        if len(judged) >= 4 and len(noisy) * 2 > len(judged):
            out.append(f"{metrics.LABELS[m]}: {len(noisy)} of {len(judged)} presets vary by themselves by more than "
                       f"half the {metrics.TOLERANCES[m]:g} tolerance, so it puts them on the listening list (and those over "
                       "it stay failed). Is the "
                       "tolerance, or the way it is measured (spec §9.1), what you want for these sounds?")
    return out


def window_questions(results):
    """When the Engine's two window sizes disagree on presets that don't vary by themselves, the second window size
    itself is in question: the report asks, citing the largest finite gap, on a preset with no self-variation above
    half a tolerance if there is one."""
    judged = [r for r in results if r.window]
    windowed = [r for r in judged if metrics.window_matters(r.window, r.calibration)]
    if not windowed:
        return []
    gaps = [(r, m) for r in windowed for m in metrics.window_matters(r.window, r.calibration)
            if not math.isinf(r.window[m])]
    quiet = [(r, m) for r, m in gaps if not metrics.over(r.calibration or {}, 0.5)]
    example = ""
    if gaps:
        r, m = max(quiet or gaps, key=lambda g: g[0].window[g[1]] / metrics.TOLERANCES[g[1]])
        example = (f" The largest{' on a preset that varies by itself on no metric' if quiet else ''}: "
                   f"{Path(r.preset).stem}, {metrics.LABELS[m]} {metrics.fmt(r.window[m])}.")
    return [f"Render window: {len(windowed)} of {len(judged)} presets differ between the Engine's two host window "
            "sizes beyond a tolerance on a metric that doesn't vary by itself." + example + " The second size is "
            f"`--ticks-per-read {driver.WINDOW_TICKS_PER_READ[1]}` (about 59 samples a window against 8.5). Is that "
            "render sound, or does running the virtual clock that much faster per timer read change more than the "
            "window size? The verdicts use the default window only."]


def write_results(results, path, meta=None):
    data = {"meta": meta or {}, "presets": [r.summary() for r in results]}
    Path(path).write_text(json.dumps(data, indent=1) + "\n")


# ---- the listening pack

def listening_pack(results, dest, *, seed=None, max_pairs=LISTEN_MAX, extra=LISTEN_RANDOM, statuses=("fail", "listen"),
                   sides=("reference", "engine"), readme=None):
    """Blind, level-matched A/B pairs (spec §9.4): the presets that failed or need listening, worst first, then
    `extra` others at random. Each pair is NN-A.wav and NN-B.wav, one the Reference and one the Engine in random
    order, both set to LISTEN_RMS_DB (brought down together if a peak would pass LISTEN_PEAK_DB). key.json says
    which is which. Returns the pairs written. Never plays anything. `statuses`: the verdicts picked worst first;
    `sides`: the two `wavs` keys of each pair; `readme`: README.txt's text (default: Reference against Engine)."""
    dest = Path(dest)
    if dest.resolve().is_relative_to(ROOT.resolve()):
        raise RuntimeError(f"the listening pack holds audio: never inside the repo ({dest})")
    rng = random.Random(seed)
    usable = [r for r in results if all(s in r.wavs for s in sides)]
    worst = sorted((r for r in usable if r.status in statuses), key=lambda r: -r.badness())[:max_pairs]
    rest = [r for r in usable if r not in worst]
    picks = [(r, "worst") for r in worst] + [(r, "random") for r in rng.sample(rest, min(extra, len(rest)))]
    if dest.exists():
        shutil.rmtree(dest)
    dest.mkdir(parents=True)
    key = {"seed": seed, "pairs": {}}
    for n, (r, why) in enumerate(picks, 1):
        order = list(sides)
        rng.shuffle(order)
        left = {s: metrics.samples_of(r.wavs[s]) for s in order}
        gains = level_match(list(left.values()))
        tag = f"{n:02d}"
        for letter, side, gain in zip("AB", order, gains):
            l, rr = left[side]
            write_scaled(dest / f"{tag}-{letter}.wav", l, rr, gain)
        key["pairs"][tag] = {"preset": r.preset, "status": r.status, "picked": why, "A": order[0], "B": order[1],
                             "gain_db": [round(20 * math.log10(g), 2) if g > 0 else None for g in gains]}
    (dest / "key.json").write_text(json.dumps(key, indent=1) + "\n")
    (dest / "README.txt").write_text(readme or (
        "Blind A/B pairs from the Parity tools (spec 9.4). In each pair one file is the Reference (delugemu) and one\n"
        "the Engine, in random order, both set to the same loudness. Listen before you open key.json, which says\n"
        "which is which and why each pair is here (the worst first, then a few at random).\n"))
    return len(picks)


def level_match(signals):
    """The gain per (left, right) signal that sets each to LISTEN_RMS_DB, all brought down together if a peak would
    pass LISTEN_PEAK_DB."""
    target = 10 ** (LISTEN_RMS_DB / 20)
    gains = []
    for left, right in signals:
        n = max(1, len(left))
        rms = math.sqrt((sum(v * v for v in left) + sum(v * v for v in right)) / (2 * n))
        gains.append(target / rms if rms > 0 else 0.0)
    peak = max((g * max((abs(v) for v in left + right), default=0.0) for g, (left, right) in zip(gains, signals)),
               default=0.0)
    limit = 10 ** (LISTEN_PEAK_DB / 20)
    if peak > limit:
        gains = [g * limit / peak for g in gains]
    return gains


def write_scaled(path, left, right, gain):
    """A 24-bit stereo WAV of (left, right) times `gain`, clipped to full scale."""
    full = float(1 << 23)
    top = (1 << 23) - 1
    frames = bytearray()
    for l, r in zip(left, right):
        for v in (l, r):
            s = max(-top - 1, min(top, int(round(v * gain * full))))
            frames += (s & 0xFFFFFF).to_bytes(3, "little")
    pcm = bytes(frames)
    padded = bytearray(len(pcm) // 3 * 4)
    padded[1::4], padded[2::4], padded[3::4] = pcm[0::3], pcm[1::3], pcm[2::3]
    wavfile.write_s32_as_24(path, bytes(padded))
