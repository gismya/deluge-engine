"""Song FX Parity (E18, spec §1 and §9): the song-level FX in the two places v1 uses them.

- **Presets with a send.** A preset plays under the blank song's defaults on both sides (spec §1): its reverb send
  (reverbAmount) feeds the song's reverb, and its delay (delayFeedback, the Deluge's delay amount) runs its own echo.
  The preset tier's script (spec §9.1) runs with a longer tail, scripts.SONGFX_TAIL_MS after the last note-off, so the
  metrics of the last note (its segment runs to the end of the capture: level, envelope, release) take in the FX tail.
  The sets:
  - pack/ (CC0): every pack/ synth with a clear send (CLEAR_SEND on either), stored as numbers in
    parity/references/songfx/ and gated in CI like the pack/ smoke tier (tier.SONGFX_KNOWN, parity/songfx-report.md);
  - factory (local only): the FACTORY_EACH largest reverb sends among the card's numbered synths, then the
    FACTORY_EACH largest delay sends among the rest (factory_picks()). Their report stays out of the repo.
- **Pieces that lean on delay and sidechain.** Dub techno (its stab echoes from a dotted-8th delay with delay Throws)
  and Dub (delay and reverb Throws and drop-outs are its motion), Seeds 7 and 12345; and Psytrance (E26), whose Bass
  ducks under the Kick, Seed 5 (PIECE_SEEDS). Rolled picks, long enough (PIECE_SECONDS) that each reaches its first
  Break, and Dub its first Drop. Piece Parity's three checks, plus the tail windows (piece.level_check()): the level per
  4 s window in the 8 s after each Drop or Break starts, where the FX tail is most exposed. The CC0 pack Piece
  (techno-dub Seed 7, 30 s) ends before its first Groove, so it has no Drop or Break and CI has no tail window to gate.
- **The sidechain (E26).** A Piece's sidechain is heard only through a pick with a sidechain -> volume cable: the Kick
  always sends to it at full (the firmware's perform_song.cpp), and the song reverb's AUTO ducking follows the sound
  with the most reverb only when that sound has such a cable. Among the genres' palettes, psytrance-classic's Bass
  leans on it (GEN Psy Roll Bass, its only pick while pack/ is there); one Dub Bass has a cable too small to matter.
  Most Seeds' captures of that genre run dire at a section start, so its Piece is the one Seed of those E26 tried that
  reaches a Break with a Reference (docs/implementation-notes.md, E26).

parity/report.md gets a "Song FX" section: the pack/ presets' names and verdicts, and counts only for the factory
presets and the Pieces (decision #11). Nothing here plays audio.
"""

import json
import re
from pathlib import Path

from tools.parity import driver, firmware, metrics, piece, script as scripts, tier

SENDS = {"reverb": "reverbAmount", "delay": "delayFeedback"}
CLEAR_SEND = 14.0  # on the Deluge's 0..50 display scale: a send at or above this is clear
FACTORY_EACH = 3  # factory presets picked by the largest reverb send, then as many by the largest delay send
# Seconds per genre, from the Engine's sections at Seeds 7 and 12345 (firmware 775637caf): Dub's 240 s hold its first
# Break and first Drop, each with its 8 s. Dub techno's 128 s hold its first Break and its 8 s and stop before its
# Drop: a delugemu capture of that Drop ran dire (spec §9.5 refuses such a Reference), and E26 found no Seed or length
# that avoids it (docs/implementation-notes.md, E26). Psytrance (E26, the sidechain): Seed 5 alone, whose first Break
# comes before its first Drop; its 144 s hold that Break and its 8 s, and its capture is a Reference spec §9.5 takes.
PIECE_SECONDS = {"techno-dub": 128.0, "dub": 240.0, "psytrance-classic": 144.0}
PIECE_SEEDS = {"psytrance-classic": (5,)}  # a genre not named here plays piece.SEEDS
PIECE_GENRES = tuple(PIECE_SECONDS)

REPORT_ROOT = tier.REPORT_ROOT / "songfx"  # the local preset report (factory names: never in the repo)
FX_SONG = (tier.FX_SONG_CARD_PATH, tier.FX_SONG_FILE)
FX_REPORT_ROOT = tier.REPORT_ROOT / "songfx-fx"  # local FX-song renders, results.json, report.md
PIECES_NAME = "songfx-pieces"  # the local Piece report's folder under ~/.cache/deluge-engine/parity/
PIECES_ROOT = tier.REPORT_ROOT / PIECES_NAME
REPORT_BEGIN = "<!-- songfx: written by python3 -m tools.parity songfx -->"
REPORT_END = "<!-- /songfx -->"
FX_SECTION_BEGIN = "<!-- songfx-fx: written by python3 -m tools.parity songfx -->"
FX_SECTION_END = "<!-- /songfx-fx -->"
FX_SECTION_HEADING = f"Under the fixture FX song ({tier.FX_SONG_CARD_PATH})"
FACTORY_LINE = "Factory synths with a send"
PIECES_LINE = "Pieces with tail windows"


def send_levels(xml_bytes):
    """{"reverb", "delay"}: a preset's sends on the Deluge's 0..50 scale (its first value of each; 0 when absent)."""
    text = xml_bytes.decode("utf-8", errors="replace")
    out = {}
    for key, name in SENDS.items():
        m = re.search(rf'<{name}>\s*(0x[0-9A-Fa-f]+)\s*</{name}>|\b{name}="(0x[0-9A-Fa-f]+)"', text)
        if not m:
            out[key] = 0.0
            continue
        v = int(m.group(1) or m.group(2), 16)
        v -= 2 ** 32 if v >= 2 ** 31 else 0
        out[key] = round((v + 2 ** 31) / 2 ** 32 * 50, 1)
    return out


def clear_send(xml_bytes):
    return max(send_levels(xml_bytes).values()) >= CLEAR_SEND


def pack_presets(fw=None):
    """The pack/ set: every pack/ synth with a clear send, its script with the song FX tail."""
    pack = (firmware.firmware_dir() if fw is None else Path(fw)) / "pack"
    return [driver.make_preset(p, pack, tail_ms=scripts.SONGFX_TAIL_MS)
            for p in driver.card_presets(pack, ("SYNTHS",)) if clear_send(p.read_bytes())]


def fx_pack_presets(fw=None, fx_song=FX_SONG):
    """The pack/ FX-song set (E37, #132): every pack/ synth with a clear send, 4 s tail, under the fixture FX song."""
    pack = (firmware.firmware_dir() if fw is None else Path(fw)) / "pack"
    return [driver.make_preset(p, pack, tail_ms=scripts.SONGFX_TAIL_MS, fx_song=fx_song)
            for p in driver.card_presets(pack, ("SYNTHS",)) if clear_send(p.read_bytes())]


def factory_picks(card):
    """Card paths of the factory set: among the card's numbered synths (SYNTHS/*.XML, not its subfolders), the
    FACTORY_EACH largest reverb sends, then the FACTORY_EACH largest delay sends of the rest (a tie by name)."""
    synths = sorted((p for p in (Path(card) / "SYNTHS").glob("*") if p.suffix.upper() == ".XML"
                     and not p.name.startswith(".")), key=lambda p: p.name.lower())
    sends = {p: send_levels(p.read_bytes()) for p in synths}
    picked = []
    for key in ("reverb", "delay"):
        rest = [p for p in synths if p not in picked and sends[p][key] > 0]
        picked += sorted(rest, key=lambda p: -sends[p][key])[:FACTORY_EACH]
    return [p.relative_to(card).as_posix() for p in picked]


def factory_presets(card):
    return [driver.make_preset(Path(card) / c, card, tail_ms=scripts.SONGFX_TAIL_MS) for c in factory_picks(card)]


def pieces():
    return [piece.Piece(g, s, PIECE_SECONDS[g]) for g in PIECE_GENRES for s in PIECE_SEEDS.get(g, piece.SEEDS)]


# ---- parity/report.md's Song FX section

def _counts(statuses):
    return ", ".join(f"{sum(1 for s in statuses if s == k)} {k}" for k in ("pass", "fail", "listen", "not run"))


def stored_entries(folder=None):
    folder = Path(folder or tier.SONGFX_REFS)
    return [json.loads(p.read_text()) for p in sorted(folder.glob("*.json"))] if folder.exists() else []


def _pack_lines(stored, excluded=()):
    if not stored:
        return ["pack/ synths with a send: none stored yet (`python3 -m tools.parity songfx --store`)."]
    lines = [f"pack/ synths with a clear send (reverb or delay at least {CLEAR_SEND:g} of 50), "
             f"{scripts.SONGFX_TAIL_MS / 1000:g} s tail after the last note, the blank song's defaults on both sides: "
             f"{len(stored)} stored in {tier.SONGFX_REFS.relative_to(driver.ROOT).as_posix()} and gated in CI with "
             f"the smoke tier ({_counts([d.get('status') for d in stored])}; metrics in "
             f"{tier.SONGFX_REPORT.relative_to(driver.ROOT).as_posix()}):"]
    lines += [f"  - {Path(d['preset']).stem}: {d.get('status')}" for d in sorted(stored, key=lambda d: d["preset"])]
    lines += [f"  - {Path(name).stem}: not judged here ({why})" for name, why in excluded]
    return lines


def _fx_pack_lines(stored):
    if not stored:
        return [f"pack/ synths with a clear send under the fixture FX song ({tier.FX_SONG_CARD_PATH}): "
                "none stored yet (`python3 -m tools.parity songfx --store`)."]
    lines = [f"pack/ synths with a clear send under the fixture FX song "
             f"({tier.FX_SONG_FILE.relative_to(driver.ROOT).as_posix()}), {scripts.SONGFX_TAIL_MS / 1000:g} s tail: "
             f"{len(stored)} stored in {tier.SONGFX_FX_REFS.relative_to(driver.ROOT).as_posix()} and gated in CI with "
             f"the smoke tier ({_counts([d.get('status') for d in stored])}; metrics in "
             f"{tier.SONGFX_REPORT.relative_to(driver.ROOT).as_posix()}):"]
    lines += [f"  - {Path(d['preset']).stem}: {d.get('status')}" for d in sorted(stored, key=lambda d: d["preset"])]
    return lines


def write_fx_section(path, results, presets, *, meta=None, notes=(), known=None, known_path=tier.SONGFX_FX_KNOWN):
    """Writes or updates the FX-song section in a song FX report (parity/songfx-report.md or the local report)."""
    path = Path(path)
    tier.guard_repo_paths([path], presets)
    lines = tier.report_lines(results, title=FX_SECTION_HEADING, presets=presets, meta=meta, notes=notes,
                              known=known, known_path=known_path, level=2)
    # tier.update_section supplies "## {FX_SECTION_HEADING}" and blank lines around the block: drop the leading heading.
    body = lines[2:] if len(lines) >= 2 and lines[0].startswith("## ") and lines[1] == "" else lines
    return tier.update_section(path, FX_SECTION_BEGIN, FX_SECTION_END, FX_SECTION_HEADING, body)


def _factory_line(path):
    path = Path(path)
    if not path.exists():
        return None
    data = json.loads(path.read_text())
    factory = [p for p in data.get("presets", []) if p.get("label") == "factory"]
    if not factory:
        return None
    judged = [p["status"] for p in factory if not p.get("excluded")]
    commit = ((data.get("meta") or {}).get("firmware_commit") or "unknown")[:9]
    return (f"{FACTORY_LINE} (the {FACTORY_EACH} largest reverb sends and the {FACTORY_EACH} largest delay sends "
            f"among the card's numbered synths, the same script and tail), run locally (the report stays out of the "
            f"repo): {len(factory)} factory synths: {_counts(judged)}"
            + (f", {len(factory) - len(judged)} not judged here" if len(judged) < len(factory) else "")
            + f"; firmware {commit}.")


def _genre_text(genres):
    """"a", "a and b", "a, b and c": the genres' stable names (or any words)."""
    genres = list(genres)
    return genres[0] if len(genres) == 1 else ", ".join(genres[:-1]) + " and " + genres[-1]


def _seeds_text(rows):
    """Each genre's Seeds, genres with the same Seeds together: "Seeds 7 and 12345 for techno-dub and dub, Seed 5 for
    psytrance-classic". From the run's rows; from PIECE_SEEDS when there are none."""
    played = {}
    for row in rows:
        played.setdefault(row["genre"], set()).add(row["seed"])
    if not played:
        played = {g: set(PIECE_SEEDS.get(g, piece.SEEDS)) for g in PIECE_GENRES}
    groups = {}  # Seeds -> genres, in PIECE_GENRES order
    for genre in sorted(played, key=lambda g: (PIECE_GENRES.index(g) if g in PIECE_GENRES else len(PIECE_GENRES), g)):
        groups.setdefault(tuple(sorted(played[genre])), []).append(genre)
    return ", ".join(f"Seed{'s' if len(seeds) > 1 else ''} {_genre_text(str(s) for s in seeds)} "
                     f"for {_genre_text(genres)}" for seeds, genres in groups.items())


def _pieces_line(path):
    path = Path(path)
    if not path.exists():
        return None
    data = json.loads(path.read_text())
    rows = data.get("pieces", [])
    meta = data.get("meta") or {}
    events = [e for p in rows for e in ((p.get("details") or {}).get("engine") or {}).get("tail") or []]
    windows = [(a, b) for e in events for a, b in zip(e["reference"], e["other"])]
    tail_over = sum(1 for p in rows if (p.get("engine") or {}).get("tail") is not None
                    and p["engine"]["tail"] > piece.TOLERANCES["tail"])
    commit = (meta.get("firmware_commit") or "unknown")[:9]
    return (f"{PIECES_LINE} ({_genre_text(PIECE_GENRES)}, the genres that lean on delay Throws or the sidechain; "
            f"{_seeds_text(rows)}, "
            f"{piece.seconds_text(meta.get('seconds', piece.SECONDS))} s, rolled picks, the factory card; run locally, "
            f"the report stays out of the repo): {len(rows)} Pieces: "
            f"{_counts([p.get('status') for p in rows])}; {len(events)} Drops or Breaks with {len(windows)} tail "
            f"windows (4 s each, the {piece.TAIL_S:g} s after each starts; tolerance "
            f"{piece.TOLERANCES['tail']:g} dB); {tail_over} over tolerance on the tail metric; firmware {commit}.")


def _previous(text, prefix):
    if not text or REPORT_BEGIN not in text:
        return None
    block = text.split(REPORT_BEGIN, 1)[1].split(REPORT_END, 1)[0]
    return next((line[2:] for line in block.splitlines() if line.startswith(f"- {prefix}")), None)


def summary_lines(*, stored=None, fx_stored=None, excluded=(), presets_path=REPORT_ROOT / "results.json",
                  pieces_path=PIECES_ROOT / "results.json", previous=None):
    """The Song FX section's lines: pack/ presets by name with their verdicts (CC0, blank song and fixture FX song),
    the factory presets and the Pieces as counts only (decision #11). A local set that hasn't run keeps its line from
    `previous` (the report's text before it was rewritten), if it had one."""
    stored = stored_entries() if stored is None else stored
    fx_stored = stored_entries(tier.SONGFX_FX_REFS) if fx_stored is None else fx_stored
    lines = _pack_lines(stored, excluded)
    lines += _fx_pack_lines(fx_stored)
    for prefix, line in ((FACTORY_LINE, _factory_line(presets_path)), (PIECES_LINE, _pieces_line(pieces_path))):
        line = line or _previous(previous, prefix)
        if line:
            lines.append(line)
    lines.append("The CC0 pack Piece (techno-dub Seed 7, 30 s, the CI Piece gate) ends before its first Groove: it "
                 "has no Drop or Break, so it has no tail window to gate.")
    return lines


def pack_excluded(pack=None):
    """[(card path, why)]: the pack/ synths with a send this tier can't judge (they lack samples), for the Song FX
    section's "not judged here" lines."""
    pack = pack_presets() if pack is None else pack
    return [(p.card_path, tier.exclude(p).excluded) for p in pack if tier.missing_samples(p)]


def update_repo_report(path=tier.PACK_REPORT, *, previous=None, excluded=None, **kwargs):
    """Writes the Song FX section (between REPORT_BEGIN and REPORT_END) in the committed report, replacing what was
    there, or at its end. `excluded` defaults to pack_excluded(): a caller that leaves it out keeps the "not judged
    here" lines (E26)."""
    path = Path(path)
    previous = (path.read_text() if path.exists() else "") if previous is None else previous
    excluded = pack_excluded() if excluded is None else excluded
    lines = summary_lines(previous=previous, excluded=excluded, **kwargs)
    tier.update_section(path, REPORT_BEGIN, REPORT_END, "Song FX",
                        [line if line.startswith("  - ") else f"- {line}" for line in lines])
    return path
