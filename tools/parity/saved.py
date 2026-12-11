"""Parity for saved files (spec-v2 §12, E46): the re-save gate, and the edited sound against its saved file.

The gate: a saved file reloads the same. Per preset, in one Engine run (`render --script` with `edit` lines, the
overlay writer of E44): open it, [run the scripted edit session], save (the first save), open the saved file, save
again (the second save), and compare the two saves' bytes: any byte that differs fails it (no mask: since F10, #237,
the firmware's `ArpeggiatorSettings::cloneFrom` copies the arp's `notePattern` into the clip, so a load keeps the
file's pattern). `--card` runs it on another card folder's synths (the factory card, locally): its report holds
names, counts and line numbers only.

The edited sound against its saved file, Engine against Engine (never against delugemu, never sample by sample): per
scripted synth, the live-edited Editor sound (open, the edit session, save) and the saved file reloaded, under the
v1 §9.1 script, compared with the v1 §9.1 metrics. The session turns `retrigPhase` on for both oscillators (renders
don't line up sample for sample across loads, and free-running phases move a chord's envelope, E7). Self-variation is
measured over 4 loads of the saved file at different moments: as saved, and padded with 4000, 40000 and 160000
newlines before `<sound`, which the reader skips but which take the Engine about 1.6, 11 and 38 ms of audio to read
(never a long XML comment: the reader freezes on one, E365). Per metric: within its v1 §9.1 tolerance it passes;
over it but within the measured self-variation, "listen"; above the self-variation, the listening list. Never a red
check: the re-save is the gate.

Nothing here plays audio: every Engine run is `--audio null` with a timeout and DELUGE_ENGINE_NO_DELUGE_MIDI=1.
"""

import json
import os
import re
import shutil
import subprocess
import tempfile
from dataclasses import dataclass, field
from pathlib import Path

from tools import cc0_card
from tools.parity import driver, firmware, kits, metrics, procs, script as scripts, tier

ROOT = driver.ROOT

# The scripted edit session (E46): Settings and a cable every CC0 pack synth has, through the Editor's `edit` lines.
# retrigPhase 0 on both oscillators first (spec-v2 §12: the edited-sound report runs with retrigPhase on).
SESSION = (
    "osc1.retrigPhase=0 osc2.retrigPhase=0",
    "defaultParams.lpfFrequency=0x30000000 defaultParams.lpfResonance=0x20000000",
    "defaultParams.envelope1.release=0x10000000 cable:velocity:defaultParams.lpfFrequency=0x20000000",
)

# Newlines before `<sound` for the self-variation loads: each load starts later by the time the reader takes.
PADDINGS = (4000, 40000, 160000)

OVERLAY = "_ENGINE/RESAVE"  # where the gate's saves go in the Engine's overlay (never the card folder)
CHUNK = 25  # presets per Engine run in the gate
RUN_TIMEOUT_S = 120  # per Engine run, plus PER_PRESET_S per preset in it
PER_PRESET_S = 4
RENDER_TIMEOUT_S = 180

REPORT_ROOT = tier.REPORT_ROOT  # ~/.cache/deluge-engine/parity/<name>/
LISTEN_ROOT = tier.LISTEN_ROOT
SOUND_NAME = "saved-sound"
SAVED_REPORT = ROOT / "parity" / "saved-report.md"  # the edited-sound report on CC0 pack synths (--repo-report)
KIT_SOUND_NAME = "saved-kit-sound"
SAVED_KIT_REPORT = ROOT / "parity" / "saved-kit-report.md"  # the same on the CC0 Kits (E57, --kits --repo-report)

# The smoke tier's saved, edited pack/ synth (spec-v2 §12): written by `python3 -m tools.parity saved-fixture`.
FIXTURE_SOURCE = "SYNTHS/GENERATIVE/GEN House Stab.XML"
FIXTURE_PATH = "SYNTHS/SAVED/GEN House Stab Edited.XML"
# E50: one roll per Starting-sound template on the saved card, for the smoke tier (spec-v2 §12): Roll number 1.
ROLL_TEMPLATES = ("bass", "lead", "pad", "pluck", "keys", "bell", "texture", "fx", "blank")
ROLL_FIXTURE_NUMBER = 1
ROLL_TIMEOUT_S = 300  # one roll: at most 20 draws of about 12 s of audio, offline


def roll_fixture_path(template):
    return f"SYNTHS/ROLLED/{template.upper()} {ROLL_FIXTURE_NUMBER}.XML"


# E57: saved, edited CC0 Kits for the smoke tier's Kit tier (spec-v2 §13.8): each generated Kit here, opened, edited
# by kits.SESSION and saved by the Engine's writer. They play pack/'s CC0 drum samples, which the saved card doesn't
# hold: the smoke tier takes them from pack/ (driver.make_preset's sample_roots).
KIT_FIXTURE_SOURCES = (kits.EVERY_DRUM, kits.SHAPED)


def kit_fixture_path(source):
    return f"KITS/SAVED/{Path(source).stem} EDITED.XML"


def fixture_paths():
    """Every synth the saved card should hold: the edited one and the rolls, in card order."""
    return sorted([FIXTURE_PATH] + [roll_fixture_path(t) for t in ROLL_TEMPLATES])


def kit_fixture_paths():
    """Every Kit the saved card should hold (E57), in card order."""
    return sorted(kit_fixture_path(s) for s in KIT_FIXTURE_SOURCES)


def make_saved_card(out, pack=None):
    """A card folder of pack/'s CC0 files with the saved card (tests/fixtures/saved-card) on it, so its Kits find their
    samples."""
    cc0_card.make_card(Path(pack) if pack else firmware.firmware_dir() / "pack", out, extras=[tier.SAVED_CARD])
    return Path(out)

VERDICTS = ("pass", "listen", "listening list")


def engine_env():
    return dict(os.environ, DELUGE_ENGINE_NO_DELUGE_MIDI="1")


def session_lines(session=SESSION):
    return [f"edit seq={i} {items}" for i, items in enumerate(session, 1)]


# ---- the re-save gate

def compare_saves(first, second):
    """(status, detail) for two saves of one sound: "identical", or "differs" with the line of the first difference
    (a line number only: no content, so it is safe for any card's report)."""
    if first == second:
        return "identical", ""
    at = next((i for i, (x, y) in enumerate(zip(first, second)) if x != y), min(len(first), len(second)))
    line = first[:at].count(b"\n") + 1
    sizes = f" ({len(first)} and {len(second)} bytes)" if len(first) != len(second) else ""
    return "differs", f"first difference on line {line}{sizes}"


@dataclass
class Resave:
    preset: str  # card path
    status: str  # "identical" | "differs" | "failed"
    detail: str = ""
    first: bytes = None
    second: bytes = None
    edit_errors: list = field(default_factory=list)  # the session's "edit error ..." lines for this preset

    @property
    def ok(self):
        return self.status == "identical" and not self.edit_errors


def _save_paths(i, card_path):
    stem = Path(card_path).stem
    return f"{OVERLAY}/A/{i:04d}/{stem}.XML", f"{OVERLAY}/B/{i:04d}/{stem}.XML"


def resave_script(card_paths, session=()):
    """The `render --script` lines for the gate on `card_paths`: per preset, open, the session's edits, save, open the
    saved file, save again."""
    lines = list(scripts.SESSION_LINES)
    for i, card_path in enumerate(card_paths):
        first, second = _save_paths(i, card_path)
        lines += [f"edit open {card_path}", *session_lines(session), f"edit save {first}", f"edit open {first}",
                  f"edit save {second}"]
    return lines + ["wait 10"]


def _edit_errors(log):
    """Per "edit open: NAME" block of a render log, its "edit error" lines, in order of the opens."""
    blocks = []
    for line in log.splitlines():
        if line.startswith("edit open: "):
            blocks.append([])
        elif line.startswith("edit error ") and blocks:
            blocks[-1].append(line)
    return blocks


def _run_resave(engine, card, card_paths, session, scratch, card_cache):
    """One Engine run of the gate on `card_paths`. Returns (exit code, stderr, out folder)."""
    scratch = Path(tempfile.mkdtemp(prefix="resave-", dir=scratch))
    script = scratch / "script.txt"
    script.write_text(scripts.text(resave_script(card_paths, session)))
    out = scratch / "out"
    cmd = [str(engine), "render", "--card", str(card), "--script", str(script), "--out", str(scratch / "out.wav"),
           "--edit-out", str(out), "--audio", "null"]
    if card_cache:
        cmd += ["--card-cache", str(card_cache)]
    code, err = procs.run_bounded(cmd, timeout=RUN_TIMEOUT_S + PER_PRESET_S * len(card_paths), grace=5,
                                  capture=True, env=engine_env())
    return code, err, out


def resave(engine, card, card_paths, *, session=(), card_cache=None, scratch=None, log=print):
    """The gate on `card_paths` (on the card folder `card`), `session` edits made after each open. A list of Resave
    in their order. Runs CHUNK presets per Engine run; a run that fails is retried one preset at a time, so a preset
    that doesn't open or save is "failed" on its own."""
    own = scratch is None
    scratch = Path(tempfile.mkdtemp(prefix="deluge-resave-")) if own else Path(scratch)
    try:
        results = []
        for start in range(0, len(card_paths), CHUNK):
            chunk = list(card_paths[start:start + CHUNK])
            got, _ = _resave_chunk(engine, card, chunk, session, scratch, card_cache)
            if got is None:
                got = []
                for p in chunk:
                    one, problem = _resave_chunk(engine, card, [p], session, scratch, card_cache)
                    got += one if one is not None else [Resave(p, "failed", problem)]
            for r in got:
                log(f"{r.status} {r.preset}" + (f": {r.detail}" if r.detail else "")
                    + "".join(f"\n    {e}" for e in r.edit_errors))
            results += got
        return results
    finally:
        if own:
            shutil.rmtree(scratch, ignore_errors=True)


def _resave_chunk(engine, card, chunk, session, scratch, card_cache):
    """(a Resave per preset, "") or (None, why the run failed)."""
    code, err, out = _run_resave(engine, card, chunk, session, scratch, card_cache)
    if code != 0:
        tail = err.strip().splitlines()[-1] if err.strip() else ""
        return None, "Engine timeout" if code == "timeout" else f"Engine exit {code}: {tail}"
    errors = _edit_errors(err)
    got = []
    for i, card_path in enumerate(chunk):
        first_path, second_path = (out / p for p in _save_paths(i, card_path))
        if not (first_path.is_file() and second_path.is_file()):
            return None, "a save is missing from --edit-out"
        first, second = first_path.read_bytes(), second_path.read_bytes()
        status, detail = compare_saves(first, second)
        # Two opens per preset: the errors of both blocks (the session's are in the first).
        errs = [e for block in errors[2 * i:2 * i + 2] for e in block]
        got.append(Resave(card_path, status, detail, first, second, errs))
    return got, ""


def resave_counts(results):
    counts = {s: sum(1 for r in results if r.status == s) for s in ("identical", "differs", "failed")}
    counts["edit errors"] = sum(1 for r in results if r.edit_errors)
    return counts


def resave_lines(title, results):
    """A Markdown section for one gate run: the counts, then every preset that isn't plain identical (names, status,
    line numbers: never file content)."""
    c = resave_counts(results)
    ok = sum(1 for r in results if r.ok)
    lines = [f"## {title}", "",
             f"{ok} of {len(results)} pass: " + ", ".join(f"{n} {s}" for s, n in c.items() if n or s == "identical")
             + ".", ""]
    odd = [r for r in results if r.status != "identical" or r.edit_errors]
    if odd:
        lines += ["| Preset | Re-save | Detail |", "|---|---|---|"]
        for r in odd:
            detail = r.detail
            if r.edit_errors:
                detail = (detail + "; " if detail else "") + f"{len(r.edit_errors)} edit error(s)"
            lines.append(f"| {r.preset} | {r.status} | {detail} |")
        lines.append("")
    return lines


def card_synths(card):
    """Every synth on a card folder (card paths), in name order."""
    return [p.relative_to(Path(card)).as_posix() for p in driver.card_presets(card, ("SYNTHS",))]


def card_kits(card):
    """Every Kit on a card folder (card paths), in name order (E57)."""
    return [p.relative_to(Path(card)).as_posix() for p in driver.card_presets(card, ("KITS",))]


def cc0_synths(pack=None):
    """The CC0 synths of the firmware's pack/ (LICENSES.md's "Generated files"; the orchestrator's reading of spec-v2
    §12's "every pack/ synth", #166): card paths."""
    pack = Path(pack) if pack else firmware.firmware_dir() / "pack"
    return [p for p in cc0_card.cc0_files((pack / "LICENSES.md").read_text()) if p.upper().startswith("SYNTHS/")]


def sound_synths(pack=None):
    """The CC0 pack/ synths the edited-sound report runs by default: those whose samples are CC0 files too (four FX
    synths name factory samples or a derived one, which the CC0 card lacks)."""
    pack = Path(pack) if pack else firmware.firmware_dir() / "pack"
    cc0 = {p.upper() for p in cc0_card.cc0_files((pack / "LICENSES.md").read_text())}
    return [p for p in cc0_synths(pack)
            if all(ref.lstrip("/").upper() in cc0 for ref in scripts.referenced_files((pack / p).read_bytes()))]


def make_cc0_card(out, pack=None):
    cc0_card.make_card(Path(pack) if pack else firmware.firmware_dir() / "pack", out)
    return Path(out)


def _clone(src, dest):
    """Copies the folder `src` to `dest` as APFS clones (`cp -c`: nothing written twice), else as plain copies."""
    if subprocess.run(["cp", "-cR", str(src), str(dest)], capture_output=True).returncode != 0:
        if Path(dest).exists():
            shutil.rmtree(dest)
        shutil.copytree(src, dest)


def save_card(src, dest, results):
    """A copy of the card folder `src` at `dest` (APFS clones where it can: no factory byte is written twice), each
    re-saved preset replaced by its first save: a card of saved files for `python3 -m tools.parity check --card DEST
    --all` (spec-v2 §12's full tier on saved files, when the user asks). `dest` must not exist."""
    src, dest = Path(src).resolve(), Path(dest).resolve()
    if dest.exists():
        raise SystemExit(f"{dest} exists: give a new folder")
    if dest.is_relative_to(ROOT.resolve()):
        raise SystemExit(f"{dest} is inside the repo: saved factory presets never go there (spec §2)")
    _clone(src, dest)
    written = 0
    for r in results:
        if r.first is not None:
            path = dest / r.preset
            path.unlink()  # a new file, never a write through a clone or a link to the original
            path.write_bytes(r.first)
            written += 1
    return written


RESAVE_NOTE = ("Per synth or Kit, in one Engine run: open it, [the scripted edit session,] save, open the saved file, "
               "save again, and compare the two saves' bytes. Any byte that differs fails it.")


# ---- the edited sound against its saved file

def padded(xml, newlines):
    """The file with `newlines` newlines before its `<sound` or `<kit` (the reader skips them; reading them takes
    time). A Kit's first `<sound` is a drum's, inside `<kit`: the newlines go before the `<kit`."""
    found = [i for i in (xml.find(b"<sound"), xml.find(b"<kit")) if i >= 0]
    if not found:
        raise ValueError("no <sound> or <kit> element")
    at = min(found)
    return xml[:at] + b"\n" * newlines + xml[at:]


def judge_metric(value, self_variation, tolerance):
    """spec-v2 §12's verdict for one metric (None: nothing to judge)."""
    if value is None:
        return None
    if value <= tolerance:
        return "pass"
    if self_variation is not None and value <= self_variation and value != float("inf"):
        return "listen"  # an unmeasurable value (inf) is never within a self-variation, even an unmeasurable one
    return "listening list"


def judge_saved(edited, self_variation):
    """(status, {metric: verdict}): the worst metric's verdict (pass < listen < listening list)."""
    verdicts = {}
    for m in metrics.METRICS:
        v = judge_metric((edited or {}).get(m), (self_variation or {}).get(m), metrics.TOLERANCES[m])
        if v is not None:
            verdicts[m] = v
    status = max(verdicts.values(), key=VERDICTS.index, default="pass")
    return status, verdicts


@dataclass
class SoundResult:
    preset: str
    status: str = "not run"  # pass | listen | listening list | not run
    edited: dict = None  # worst value per metric: the edited sound against the saved file's first load
    self_variation: dict = None  # worst per metric over the other loads against the first
    loads: list = None  # per padded load, its worst values against the first load
    verdicts: dict = None
    reasons: list = field(default_factory=list)
    wavs: dict = field(default_factory=dict)  # "saved" (the first load) and "edited"
    start_samples: dict = None  # the sample each render's play lines started at (the load moments differ)

    def badness(self):
        return metrics.badness(self.edited) if self.edited else 0.0

    def summary(self):
        keys = ("preset", "status", "edited", "self_variation", "loads", "verdicts", "reasons", "wavs",
                "start_samples")
        return json.loads(json.dumps({k: getattr(self, k) for k in keys}, default=tier._json_default))


def _render(engine, card, lines, out_wav, card_cache, edit_out=None):
    """One Engine render of `lines` (session lines added). (problem or "", stderr)."""
    script = Path(out_wav).with_suffix(".script.txt")
    script.write_text(scripts.text(list(scripts.SESSION_LINES) + list(lines)))
    cmd = [str(engine), "render", "--card", str(card), "--script", str(script), "--out", str(out_wav),
           "--audio", "null"]
    if card_cache:
        cmd += ["--card-cache", str(card_cache)]
    if edit_out:
        cmd += ["--edit-out", str(edit_out)]
    code, err = procs.run_bounded(cmd, timeout=RENDER_TIMEOUT_S, grace=5, capture=True, env=engine_env())
    if code != 0:
        tail = err.strip().splitlines()[-1] if err.strip() else ""
        return ("Engine timeout" if code == "timeout" else f"Engine exit {code}: {tail}"), err
    if driver.overruns(err):
        return f"{driver.overruns(err)} DMA overruns", err
    late = scripts.late_lines(driver.play_events(err))
    if late:
        return "a line ran late on the sample clock (" + "; ".join(late[:3]) + ")", err
    return "", err


def _start_sample(err):
    m = re.search(r"start sample: (\d+)", err or "")
    return int(m.group(1)) if m else None


def play_lines(kind, xml):
    """The v1 §9.1 script's notes for a sound: a synth's, or a Kit's first 8 drums (fewer if it has fewer)."""
    if kind != "kit":
        return scripts.synth_lines()
    drums = scripts.kit_drum_count(xml)
    return scripts.kit_lines(min(scripts.KIT_DRUMS, drums) if drums else scripts.KIT_DRUMS)


def sound_check(engine, card, card_paths, out, *, session=None, card_cache=None, log=print):
    """The edited sound against its saved file for each of `card_paths` on the card folder `card` (copied into
    `out`, which gets the saved files and the renders). `session`: the edit session, by default SESSION for a synth
    and kits.SESSION for a Kit (E57). A list of SoundResult."""
    out = Path(out).resolve()
    stage = out / "card"
    if stage.exists():
        shutil.rmtree(stage)
    _clone(Path(card).resolve(), stage)
    results = []
    for card_path in card_paths:
        r = SoundResult(card_path)
        results.append(r)
        kind = scripts.preset_kind(card_path)
        play = play_lines(kind, (stage / card_path).read_bytes())
        edits = session if session is not None else kits.SESSION if kind == "kit" else SESSION
        stem = Path(card_path).stem
        folder = "KITS/SAVED" if kind == "kit" else "SYNTHS/SAVED"
        saved = f"{folder}/{stem}.XML"
        base = out / re.sub(r"[^A-Za-z0-9._-]+", "_", stem)
        edited_wav = base.with_suffix(".edited.wav")
        problem, err = _render(engine, stage, [f"edit open {card_path}", *session_lines(edits), f"edit save {saved}",
                                               *play], edited_wav, card_cache, edit_out=out / "edit-out")
        errors = [line for line in err.splitlines() if line.startswith("edit error ")]
        if problem or errors:
            r.reasons.append(f"the edited render: {problem or '; '.join(errors)}")
            log(f"not run {card_path}: {r.reasons[-1]}")
            continue
        xml = (out / "edit-out" / saved).read_bytes()
        (stage / saved).parent.mkdir(parents=True, exist_ok=True)
        (stage / saved).write_bytes(xml)
        loads = [(saved, 0)]
        for n in PADDINGS:
            path = f"{folder}/{stem} PAD{n}.XML"
            (stage / path).write_bytes(padded(xml, n))
            loads.append((path, n))
        wavs, starts = [], {"edited": _start_sample(err)}
        for path, n in loads:
            wav = base.with_suffix(f".load{n}.wav")
            problem, lerr = _render(engine, stage, [f"edit open {path}", *play], wav, card_cache)
            if problem:
                r.reasons.append(f"the saved file's load padded {n}: {problem}")
                break
            wavs.append(str(wav))
            starts[f"load{n}"] = _start_sample(lerr)
        if len(wavs) < len(loads):
            log(f"not run {card_path}: {r.reasons[-1]}")
            continue
        r.start_samples = starts
        r.wavs = {"saved": wavs[0], "edited": str(edited_wav)}
        first = metrics.analyse(wavs[0], play)
        r.edited = metrics.compare(first, metrics.analyse(str(edited_wav), play, align_to=first))["worst"]
        r.loads = [metrics.compare(first, metrics.analyse(w, play, align_to=first))["worst"] for w in wavs[1:]]
        r.self_variation = {m: max((l[m] for l in r.loads if l.get(m) is not None), default=None)
                            for m in metrics.METRICS}
        r.status, r.verdicts = judge_saved(r.edited, r.self_variation)
        r.reasons = [f"{m} {metrics.fmt(r.edited[m])} > {metrics.TOLERANCES[m]:g} (self-variation "
                     f"{metrics.fmt(r.self_variation[m])}): {v}" for m, v in r.verdicts.items() if v != "pass"]
        log(f"{r.status} {card_path}" + "".join(f"\n    {x}" for x in r.reasons))
    return results


SOUND_NOTE = (
    "Engine against Engine (spec-v2 §12): the live-edited Editor sound (open, the edit session below, save) against "
    "the saved file reloaded, under the v1 §9.1 script, compared with the v1 §9.1 metrics at their v1 tolerances "
    "(never loosened), never sample by sample. Self-variation: the worst of 3 more loads of the saved file at "
    "different moments (padded with 4000, 40000 and 160000 newlines) against the first. Per metric: within tolerance, "
    "pass; over it but within the self-variation, listen; above the self-variation, the listening list. Not a gate: "
    "the byte-identical re-save is. Nothing here says two sounds are or aren't audibly different: the listening "
    "pack is for the user.")


def sound_report_lines(results, *, title, level=1, session=SESSION):
    h = "#" * level
    counts = {s: sum(1 for r in results if r.status == s) for s in VERDICTS + ("not run",)}
    lines = [f"{h} {title}", "", SOUND_NOTE, "",
             "The edit session (`edit` lines, after the open): " + "; ".join(f"`{s}`" for s in session) + ".", "",
             ", ".join(f"{n} {s}" for s, n in counts.items()) + ".", "",
             "| Preset | Verdict | " + " | ".join(metrics.LABELS[m] + " edited (self-var.)" for m in metrics.METRICS)
             + " |",
             "|---|---|" + "---|" * len(metrics.METRICS)]
    for r in results:
        cells = []
        for m in metrics.METRICS:
            if not r.edited or r.edited.get(m) is None:
                cells.append("-")
                continue
            mark = {"listen": " listen", "listening list": " **list**"}.get((r.verdicts or {}).get(m), "")
            cells.append(f"{metrics.fmt(r.edited[m])} ({metrics.fmt((r.self_variation or {}).get(m))}){mark}")
        lines.append(f"| {r.preset} | {r.status} | " + " | ".join(cells) + " |")
    notrun = [r for r in results if r.status == "not run"]
    if notrun:
        lines += ["", "Not run:"] + [f"- {r.preset}: {'; '.join(r.reasons)}" for r in notrun]
    return lines + [""]


def write_sound_report(results, path, *, title="The edited sound against its saved file", session=SESSION):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("\n".join(sound_report_lines(results, title=title, session=session)))
    return path


def sound_listening_pack(results, dest):
    """Blind, level-matched pairs of the edited sound and the saved file reloaded, for every preset on the listening
    list or marked listen, worst first (tier.listening_pack's format; key.json says which is which)."""
    return tier.listening_pack(results, dest, statuses=("listening list", "listen"), extra=0, sides=("saved", "edited"),
                               readme="Blind A/B pairs (spec-v2 12). In each pair one file is the live-edited sound "
                                      "and one the saved file\nreloaded, both from the Engine, in random order, at "
                                      "the same loudness. Listen before you open key.json,\nwhich says which is "
                                      "which.\n")


# ---- the smoke tier's saved, edited synth

SMOKE_NOTE = ("The saved card (tests/fixtures/saved-card, E46, spec-v2 §12) holds a CC0 pack/ synth opened in the "
              "Engine's Editor, edited by the scripted session (tools/parity/saved.py SESSION) and saved by the "
              "Engine's writer, and one roll of each Starting-sound template (E50: Roll number 1, written by "
              "`deluge-engine roll`, then saved with both oscillators' retrigPhase 0 so the Reference and the "
              "Engine start them alike; the templates are CC0, templates/LICENSES.md), and CC0 Kits (E57, spec-v2 "
              "§13.8: tools/parity/kits.py's generated Kits on pack/'s CC0 drum samples, edited by kits.SESSION and "
              "saved by the Engine's writer; their samples come from pack/): a saved file is a preset, so the §9.1 "
              "preset tier, and its Kit tier for a Kit, runs on it unchanged, against delugemu. Same tolerances as the "
              "preset tier, never loosened (spec §9.5).")


# The smoke tier's rolls start their oscillators at phase 0 (E50): a roll's free-running phases (retrigPhase -1) make
# every load sound different, so delugemu's Reference and the Engine would never agree (E7). The rolls as rolled,
# free-running, are in the re-save gate (tests/roll/test_roll.py, Roll numbers 1 to 3 of every template).
ROLL_FIXTURE_SESSION = ("osc1.retrigPhase=0 osc2.retrigPhase=0",)


def write_roll_fixtures(engine, dest_card, *, card_cache=None, pack=None, templates=ROLL_TEMPLATES):
    """Writes each template's roll at ROLL_FIXTURE_NUMBER into the card folder `dest_card` (roll_fixture_path):
    rolled by `deluge-engine roll` on a CC0 card, then opened in the Editor, given ROLL_FIXTURE_SESSION's edits and
    saved by the Engine's writer, as write_fixture does. Returns their paths."""
    out = []
    with tempfile.TemporaryDirectory(prefix="deluge-roll-fixtures-") as tmp:
        card = make_cc0_card(Path(tmp) / "card", pack)
        cache = str(card_cache or Path(tmp) / "cache")
        for template in templates:
            path = roll_fixture_path(template)
            rolled = card / f"SYNTHS/ROLLED/{template.upper()} AS ROLLED.XML"
            rolled.parent.mkdir(parents=True, exist_ok=True)
            r = subprocess.run([str(engine), "roll", "--card", str(card), "--card-cache", cache, "--template", template,
                                "--roll", str(ROLL_FIXTURE_NUMBER), "--out", str(Path(tmp) / "rolled.xml")],
                               capture_output=True, text=True, timeout=ROLL_TIMEOUT_S, env=engine_env())
            if r.returncode != 0:
                raise SystemExit(f"rolling {template} failed: {r.stderr[-2000:]}")
            rolled.write_bytes((Path(tmp) / "rolled.xml").read_bytes())
            edits = Path(tmp) / f"edit-{template}"
            problem, err = _render(engine, card, [f"edit open {rolled.relative_to(card).as_posix()}",
                                                  *session_lines(ROLL_FIXTURE_SESSION), f"edit save {path}", "wait 10"],
                                   Path(tmp) / f"{template}.wav", cache, edit_out=edits)
            errors = [line for line in err.splitlines() if line.startswith("edit error ")]
            if problem or errors:
                raise SystemExit(f"{template}'s phase edit failed: {problem or '; '.join(errors)}")
            dest = Path(dest_card) / path
            dest.parent.mkdir(parents=True, exist_ok=True)
            dest.write_bytes((edits / path).read_bytes())
            out.append(dest)
    return out


def write_fixture(engine, dest_card, *, card_cache=None, pack=None):
    """Writes FIXTURE_PATH into the card folder `dest_card`: FIXTURE_SOURCE (CC0) opened, edited by SESSION and saved
    by the Engine's writer. Returns its path."""
    with tempfile.TemporaryDirectory(prefix="deluge-saved-fixture-") as tmp:
        card = make_cc0_card(Path(tmp) / "card", pack)
        problem, err = _render(engine, card, [f"edit open {FIXTURE_SOURCE}", *session_lines(),
                                              f"edit save {FIXTURE_PATH}", "wait 10"],
                               Path(tmp) / "out.wav", card_cache, edit_out=Path(tmp) / "out")
        errors = [line for line in err.splitlines() if line.startswith("edit error ")]
        if problem or errors:
            raise SystemExit(f"the fixture's edit session failed: {problem or '; '.join(errors)}")
        dest = Path(dest_card) / FIXTURE_PATH
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_bytes((Path(tmp) / "out" / FIXTURE_PATH).read_bytes())
    return dest


def write_kit_fixtures(engine, dest_card, *, card_cache=None, pack=None, sources=KIT_FIXTURE_SOURCES):
    """Writes each of `sources` (generated CC0 Kits, kits.py) into the card folder `dest_card` at kit_fixture_path:
    opened, edited by kits.SESSION and saved by the Engine's writer (E57). Returns their paths."""
    out = []
    with tempfile.TemporaryDirectory(prefix="deluge-kit-fixtures-") as tmp:
        card = kits.make_card(Path(tmp) / "card", pack)
        for source in sources:
            path = kit_fixture_path(source)
            edits = Path(tmp) / f"edit-{Path(source).stem}"
            problem, err = _render(engine, card, [f"edit open {source}", *session_lines(kits.SESSION),
                                                  f"edit save {path}", "wait 10"],
                                   Path(tmp) / f"{Path(source).stem}.wav", card_cache, edit_out=edits)
            errors = [line for line in err.splitlines() if line.startswith("edit error ")]
            if problem or errors:
                raise SystemExit(f"{source}'s edit session failed: {problem or '; '.join(errors)}")
            dest = Path(dest_card) / path
            dest.parent.mkdir(parents=True, exist_ok=True)
            dest.write_bytes((edits / path).read_bytes())
            out.append(dest)
    return out
