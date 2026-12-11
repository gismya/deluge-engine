"""Parity tools (spec §9).

    python3 -m tools.parity render --preset PATH [--preset PATH ...] [--out DIR] [--jobs N]
    python3 -m tools.parity render --card FOLDER --all [--limit N] [--kits-only | --synths-only]
    python3 -m tools.parity speed [--card FOLDER]
    python3 -m tools.parity check (--preset PATH ... | --card FOLDER --all) [--name NAME]
    python3 -m tools.parity smoke [--local]
    python3 -m tools.parity store [--dx7 | --saved [--only PRESET ...]] [--accept-worse PRESET ...]
    python3 -m tools.parity pieces [--genre NAME ...] [--seed N ...] [--seconds S] [--jobs N]
    python3 -m tools.parity songfx [--presets-only | --pieces-only | --fx-only] [--store [--accept-worse PRESET ...]]
    python3 -m tools.parity resave [--card FOLDER [--preset PATH ...] [--save-card DIR]]
    python3 -m tools.parity saved-sound [--kits] [--preset PATH ...] [--repo-report] [--no-listen]
    python3 -m tools.parity saved-fixture
    python3 -m tools.parity roll-fixtures
    python3 -m tools.parity kit-fixtures

render   renders each preset's script (spec §9.1) in delugemu (the Reference, cached by firmware commit, preset hash
         and script hash in ~/.cache/deluge-engine/references/) and in the Engine (`deluge-engine render --script`),
         and writes both WAVs to --out (default ~/.cache/deluge-engine/parity/renders/), plus run.json. PATH is a
         preset file on a card folder (its card is the folder holding its SYNTHS or KITS folder, or --card).
speed    the speed rule of spec §9.2: renders the first 10 presets of --card (default: the factory card folder)
         into a scratch cache with --jobs instances, and prints the projection for the full tier.
check    spec §9.1 in full: the Reference and its calibration twin (37 ms later) in delugemu, the Engine at two
         host window sizes, the metrics and the verdict (pass, fail, listen, not run). Writes report.md and
         results.json to ~/.cache/deluge-engine/parity/NAME/ and the blind listening pack to
         ~/.cache/deluge-engine/listening/NAME/ (spec §9.4).
smoke    the smoke tier. By default (CI): every pack/ synth's Engine renders against the metric References stored
         in parity/references/pack/; no delugemu. Exits 1 on a regression: a preset that does worse than stored
         (pass < listen < fail < not run), a metric over tolerance that parity/known-failures.json doesn't name for
         it, or a named one now larger than listed there. A known failure stays failed in the report. The DX7 test
         card's synths (tests/fixtures/dx7-card, tools/dx7_card.py) go the same way against
         parity/references/dx7/ and parity/dx7-known-failures.json (report and results.json in --out's dx7/), and
         the saved card's (tests/fixtures/saved-card, E46; its Kits, E57, take their samples from pack/) against
         parity/references/saved/ (in --out's saved/).
         --local: `check` on every pack/ synth, the DX7 test card's, and about 12 factory presets, one per sound
         type (report in ~/.cache/deluge-engine/parity/smoke/).
store    `check` on every pack/ synth, then writes their References as numbers (with the Engine's worst values) to
         parity/references/pack/, the failing ones to parity/known-failures.json, and the pack report to
         parity/report.md (CC0 content only, spec §2). Refuses, writing nothing, when any preset would be stored
         worse than it is (the gate's rule) unless --accept-worse names it (card path or file name without .XML;
         repeatable); each acceptance is printed. --dx7: the DX7 test card's synths instead, to
         parity/references/dx7/, parity/dx7-known-failures.json and parity/dx7-report.md. --saved: the saved card's
         synths and Kits (tests/fixtures/saved-card, E46, E57), to parity/references/saved/,
         parity/saved-known-failures.json and parity/saved-smoke-report.md. --saved --only PRESET (repeatable, E57):
         only those presets, each other stored Reference and known failure kept as it was (stored at an older
         firmware commit, it stays there); their report goes in its own section of saved-smoke-report.md.

pieces   Piece Parity (spec §9.3, tools/parity/piece.py): every genre the firmware lists (or --genre), Seeds 7 and
         12345 (or --seed), 60 s, rolled picks, on the plain factory card. The Reference and its calibration twin
         (entry 0.5 s later) in delugemu, cached in ~/.cache/deluge-engine/references/<commit>/pieces/; the Engine with
         `render --piece`; check 1 (the same Recipe), check 2 (gen_emu.py check against generator_render, --render),
         check 3 (the level metrics). Report and results.json in ~/.cache/deluge-engine/parity/pieces/, the listening
         pack in ~/.cache/deluge-engine/listening/pieces/, and the verdict counts (only) in parity/report.md's Pieces
         section (--no-repo-report leaves it). Exits 1 if any Piece failed or wasn't run.

songfx   song FX Parity (E18, E37, tools/parity/songfx.py). Presets with a reverb or delay send, the preset script with
         a 4 s tail after the last note, under the blank song's defaults (E18: every pack/ synth with a clear send and
         the factory card's 3 largest reverb and 3 largest delay sends, report in ~/.cache/deluge-engine/parity/songfx/,
         listening pack in ~/.cache/deluge-engine/listening/songfx/) and under the CC0 fixture FX song
         (E37: tests/fixtures/fx-song/SONGS/FX SONG.XML, pack/ synths with a clear send, report section appended to
         songfx/report.md and full report in songfx-fx/, listening pack in listening/songfx-fx/). Then Pieces of
         techno-dub, dub and psytrance-classic, long enough to reach a Break (and dub a Drop), as `pieces` plus the
         tail windows (report in ~/.cache/deluge-engine/parity/songfx-pieces/). Writes parity/report.md's Song FX
         section: pack/ names with their verdicts, counts only for the rest. Exits 1 if any failed or wasn't run.
         --store: the pack/ synths with a send only (blank song in parity/references/songfx/ and fixture FX song in
         parity/references/songfx-fx/, with parity/songfx-known-failures.json, parity/songfx-fx-known-failures.json
         and parity/songfx-report.md; the smoke tier gates both in CI). --fx-only runs or stores only the FX-song set.

resave   the re-save gate (spec-v2 §12, E46, tools/parity/saved.py), Engine only: per synth or Kit, open, save, open
         the saved file, save again, and compare the two saves' bytes: any byte that differs fails. By default (the
         check): every CC0 pack/ synth, the same with the scripted edit session (saved.SESSION) before the first save,
         every CC0 Kit (E57, spec-v2 §13.8: tests/fixtures/cc0-kit and tools/parity/kits.py's generated Kits on pack/'s
         CC0 drum samples), the same with the Kit edit session (kits.SESSION), and the saved card's synths and Kits
         (tests/fixtures/saved-card). Exits 1 if any differs or fails. --card FOLDER: every synth, then every Kit, on
         that card folder instead (or --preset, card paths on it), such as the factory card, locally; --save-card DIR
         also clones the card folder to DIR (outside the repo) with each preset replaced by its first save, for `check
         --card DIR --all --synths-only` or `--kits-only` (the full tier on saved files). The report (names, counts and
         line numbers only) in ~/.cache/deluge-engine/parity/NAME/.
saved-sound
         the edited sound against its saved file (spec-v2 §12), Engine against Engine: per synth (default: every CC0
         pack/ synth whose samples are on pack/), the live-edited Editor sound against the saved file reloaded, under
         the §9.1 script with retrigPhase on, and the saved file's self-variation over 4 loads at different moments.
         Per metric: pass, listen (over tolerance, within self-variation) or the listening list (above it). Never
         fails on a verdict (the re-save is the gate); exits 1 only if a synth couldn't be rendered. Report and
         results.json in ~/.cache/deluge-engine/parity/saved-sound/, the blind pairs in
         ~/.cache/deluge-engine/listening/saved-sound/; --repo-report also writes parity/saved-report.md (CC0 only).
         --kits: the CC0 Kits instead (E57: the resave set, the Kit edit session, the §9.1 Kit script), in
         saved-kit-sound/ and parity/saved-kit-report.md.
saved-fixture
         (re)writes the smoke tier's saved, edited pack/ synth (tests/fixtures/saved-card/SYNTHS/SAVED/): GEN House
         Stab opened, edited by the session and saved by the Engine. Then `store --saved` stores its Reference.
roll-fixtures
         (re)writes the smoke tier's rolls (E50, spec-v2 §12): each Starting-sound template at Roll number 1, rolled by
         `deluge-engine roll`, in tests/fixtures/saved-card/SYNTHS/ROLLED/. Then `store --saved --accept-worse ...`
         stores their References (a new Reference that fails or listens needs --accept-worse, E18).
kit-fixtures
         (re)writes the smoke tier's saved, edited CC0 Kits (E57, spec-v2 §13.8) in tests/fixtures/saved-card/KITS/
         SAVED/: generated CC0 Kits (saved.KIT_FIXTURE_SOURCES) opened, edited by the Kit session and saved by the
         Engine. Then `store --saved --accept-worse ...` stores their References.

Local only: delugemu and the factory card never run in CI. Never commit or upload what this writes from the factory
card (spec §2). The Engine always runs with --audio null.
"""

import argparse
import json
import sys
import tempfile
from pathlib import Path

from tools.parity import driver, firmware, kits, piece, saved, songfx, tier

FACTORY_CARD = Path.home() / "source" / "delugemu-sd" / "sdcard"


def parser():
    p = argparse.ArgumentParser(prog="python3 -m tools.parity", description=__doc__,
                                formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="command", required=True)

    def common(q):
        q.add_argument("--card", help="the card folder the presets are on (default: inferred from each --preset)")
        q.add_argument("--out", default=str(driver.OUT_ROOT), help="where both WAVs and run.json go")
        q.add_argument("--jobs", type=int, default=driver.MAX_INSTANCES,
                       help=f"delugemu instances at once (at most {driver.MAX_INSTANCES})")
        q.add_argument("--sd-image", default=str(driver.SD_IMAGE), help="delugemu's master card image (never written)")
        q.add_argument("--delugemu", default=str(driver.DELUGEMU))
        q.add_argument("--qemu", default=str(driver.QEMU))
        q.add_argument("--engine", default=str(driver.ENGINE), help="the deluge-engine binary")
        q.add_argument("--card-cache", help="the Engine's card image cache (default: its own)")
        q.add_argument("--cache", default=str(driver.CACHE_ROOT), help="the Reference cache")

    r = sub.add_parser("render", help="render presets on both sides")
    common(r)
    r.add_argument("--preset", action="append", default=[], help="a preset file (repeatable)")
    r.add_argument("--all", action="store_true", help="every preset on --card")
    r.add_argument("--synths-only", action="store_true")
    r.add_argument("--kits-only", action="store_true")
    r.add_argument("--limit", type=int, help="only the first N presets")
    r.add_argument("--reference-only", action="store_true", help="skip the Engine side")

    s = sub.add_parser("speed", help="time the first 10 presets and project the full tier (spec §9.2)")
    common(s)
    s.set_defaults(card=str(FACTORY_CARD))

    c = sub.add_parser("check", help="judge presets against their References (spec §9.1)")
    common(c)
    c.add_argument("--preset", action="append", default=[], help="a preset file (repeatable)")
    c.add_argument("--all", action="store_true", help="every preset on --card")
    c.add_argument("--synths-only", action="store_true")
    c.add_argument("--kits-only", action="store_true")
    c.add_argument("--limit", type=int, help="only the first N presets")
    c.add_argument("--name", default="check", help="the report's folder under ~/.cache/deluge-engine/parity/")
    c.add_argument("--no-listen", action="store_true", help="skip the listening pack")

    m = sub.add_parser("smoke", help="the smoke tier (spec §9.1): pack/ synths against stored References")
    common(m)
    m.add_argument("--local", action="store_true", help="with delugemu: pack/ synths plus the factory smoke presets")
    m.add_argument("--factory-card", default=str(FACTORY_CARD))

    t = sub.add_parser("store", help="render pack/ synth References and store them as numbers in the repo")
    common(t)
    t.add_argument("--accept-worse", action="append", default=[], metavar="PRESET",
                   help="store this preset even though it is worse than stored (repeatable)")
    t.add_argument("--only", action="append", default=[], metavar="PRESET",
                   help="with --saved: render and store only this preset (card path or name; repeatable), keeping "
                        "every other stored Reference and known failure as it is")
    which = t.add_mutually_exclusive_group()
    which.add_argument("--dx7", action="store_true", help="the DX7 test card's synths (tests/fixtures/dx7-card) instead")
    which.add_argument("--saved", action="store_true",
                       help="the saved card's synths and Kits (tests/fixtures/saved-card) instead")
    q = sub.add_parser("pieces", help="Piece Parity (spec §9.3): every genre, Seeds 7 and 12345, 60 s")
    common(q)
    q.add_argument("--genre", action="append", default=[], help="only this genre (repeatable)")
    q.add_argument("--seed", action="append", type=int, default=[], help="only this Seed (repeatable)")
    q.add_argument("--seconds", type=float, default=piece.SECONDS)
    q.add_argument("--factory-card", default=str(FACTORY_CARD), help="the Engine's card folder (delugemu's image's "
                                                                      "files)")
    q.add_argument("--render", default=str(piece.RENDER), help="generator_render for check 2 (built from the firmware "
                                                               "at the pinned commit)")
    q.add_argument("--name", default="pieces", help="the report's folder under ~/.cache/deluge-engine/parity/")
    q.add_argument("--no-listen", action="store_true", help="skip the listening pack")
    q.add_argument("--no-repo-report", action="store_true", help="leave parity/report.md as it is")
    q.add_argument("--store-pack", action="store_true",
                   help="the pack Piece (techno-dub Seed 7, 30 s, every pick on pack/) instead: checked as above, then "
                        f"stored as numbers in {piece.PACK_STORED.relative_to(driver.ROOT)} for CI")
    q.add_argument("--stored", action="store_true",
                   help="no delugemu: the Engine's pack Piece against the stored one, as CI checks it")

    f = sub.add_parser("songfx", help="song FX Parity (E18, E37): presets with a send (4 s tail, blank and FX song) "
                                      "and Pieces' tail windows")
    common(f)
    f.add_argument("--factory-card", default=str(FACTORY_CARD))
    f.add_argument("--render", default=str(piece.RENDER), help="generator_render for the Pieces' check 2")
    f.add_argument("--presets-only", action="store_true")
    f.add_argument("--pieces-only", action="store_true")
    f.add_argument("--fx-only", action="store_true", help="only the pack/ synths under the fixture FX song (E37)")
    f.add_argument("--no-listen", action="store_true", help="skip the listening packs")
    f.add_argument("--store", action="store_true", help="store the pack/ synths (blank and FX song) for CI (no factory, "
                                                        "no Pieces)")
    f.add_argument("--accept-worse", action="append", default=[], metavar="PRESET",
                   help="with --store: store this preset even though it is worse than stored (repeatable)")

    def engine_only(q):
        q.add_argument("--engine", default=str(driver.ENGINE), help="the deluge-engine binary")
        q.add_argument("--card-cache", help="the Engine's card image cache (default: one in a temporary folder)")

    v = sub.add_parser("resave", help="the re-save gate (spec-v2 §12): load, save, load the saved file, save again")
    engine_only(v)
    v.add_argument("--card", help="every synth and Kit on this card folder (the factory card, locally) instead of the "
                                  "CC0 sets")
    v.add_argument("--preset", action="append", default=[], help="with --card: only this card path (repeatable)")
    v.add_argument("--save-card", help="with --card: clone the card folder here with each preset's first save")
    v.add_argument("--name", help="the report's folder under ~/.cache/deluge-engine/parity/ (default: resave, or "
                                  "resave-card with --card)")
    v.add_argument("--out", help="the report's folder (default: from --name)")

    w = sub.add_parser("saved-sound", help="the edited sound against its saved file (spec-v2 §12), Engine only")
    engine_only(w)
    w.add_argument("--preset", action="append", default=[], help="a CC0 pack/ synth's card path, or with --kits a "
                                                                   "CC0 Kit's (repeatable)")
    w.add_argument("--kits", action="store_true", help="the CC0 Kits instead of the synths (E57)")
    w.add_argument("--name", help="the report's folder under ~/.cache/deluge-engine/parity/ (default: saved-sound, "
                                  "or saved-kit-sound with --kits)")
    w.add_argument("--no-listen", action="store_true", help="skip the listening pack")
    w.add_argument("--repo-report", action="store_true",
                   help=f"also write {saved.SAVED_REPORT.relative_to(driver.ROOT)}, or with --kits "
                        f"{saved.SAVED_KIT_REPORT.relative_to(driver.ROOT)} (CC0 only)")

    x = sub.add_parser("saved-fixture", help="(re)write the smoke tier's saved, edited pack/ synth")
    engine_only(x)
    y = sub.add_parser("roll-fixtures", help="(re)write the smoke tier's rolls, one per template (E50)")
    engine_only(y)
    z = sub.add_parser("kit-fixtures", help="(re)write the smoke tier's saved, edited CC0 Kits (E57)")
    engine_only(z)
    return p


def run_resave(args):
    """`resave`: the gate on the CC0 sets (default) or on --card's synths and Kits. 1 if any save differs or
    failed."""
    if not args.card and (args.preset or args.save_card):
        raise SystemExit("--preset and --save-card go with --card")
    if args.card and args.out and Path(args.out).resolve().is_relative_to(driver.ROOT.resolve()):
        raise SystemExit(f"--out {args.out} is inside the repo: a --card report names that card's presets, which "
                         "never go in the repo (spec §2)")
    with tempfile.TemporaryDirectory(prefix="deluge-resave-") as tmp:
        cache = args.card_cache or str(Path(tmp) / "cards")
        if args.card:
            card = Path(args.card)
            if args.preset:
                runs = [(f"Re-save, {len(args.preset)} presets on {card.name}", card, args.preset, ())]
            else:
                synths, kit_paths = saved.card_synths(card), saved.card_kits(card)
                runs = [(f"Re-save, {len(synths)} synths on {card.name}", card, synths, ()),
                        (f"Re-save, {len(kit_paths)} Kits on {card.name}", card, kit_paths, ())]
            name = args.name or "resave-card"
        else:
            cc0 = saved.make_cc0_card(Path(tmp) / "cc0")
            synths = saved.cc0_synths()
            kit_card = kits.make_card(Path(tmp) / "kits")
            cc0_kits = kits.cc0_kits()
            # The saved card's Kits play pack/'s samples: on a CC0 card with the saved card on it (E57).
            saved_card = saved.make_saved_card(Path(tmp) / "saved")
            runs = [("Re-save, every CC0 pack/ synth", cc0, synths, ()),
                    ("Re-save after the scripted edit session, every CC0 pack/ synth", cc0, synths, saved.SESSION),
                    ("Re-save, every CC0 Kit", kit_card, cc0_kits, ()),
                    ("Re-save after the Kit edit session, every CC0 Kit", kit_card, cc0_kits, kits.SESSION),
                    ("Re-save, the saved card (tests/fixtures/saved-card)", saved_card,
                     saved.card_synths(tier.SAVED_CARD) + saved.card_kits(tier.SAVED_CARD), ())]
            name = args.name or "resave"
        lines, failed, every = ["# The re-save gate (spec-v2 §12)", "", saved.RESAVE_NOTE, ""], 0, []
        for title, card, presets, session in runs:
            print(f"== {title}")
            results = saved.resave(args.engine, card, presets, session=session, card_cache=cache)
            every += results
            lines += saved.resave_lines(title, results)
            failed += sum(1 for r in results if not r.ok)
            print(f"{title}: {sum(1 for r in results if r.ok)} of {len(results)} pass ("
                  + ", ".join(f"{n} {s}" for s, n in saved.resave_counts(results).items()) + ")")
        if args.save_card:
            written = saved.save_card(args.card, args.save_card, every)
            print(f"{written} saved presets in a clone of {args.card} at {args.save_card}")
    path = (Path(args.out) if args.out else tier.REPORT_ROOT / name) / "report.md"
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("\n".join(lines))
    print(f"report: {path}")
    return 1 if failed else 0


def run_saved_sound(args):
    """`saved-sound`: the report; never fails on a verdict, only when a synth or Kit couldn't be rendered."""
    if args.kits:
        return run_saved_kit_sound(args)
    args.name = args.name or saved.SOUND_NAME
    presets = args.preset or saved.sound_synths()
    unknown = [p for p in presets if p not in saved.cc0_synths()]
    if unknown:
        raise SystemExit(f"not a CC0 pack/ synth: {', '.join(unknown)}")
    folder = tier.REPORT_ROOT / args.name
    with tempfile.TemporaryDirectory(prefix="deluge-saved-sound-") as tmp:
        card = saved.make_cc0_card(Path(tmp) / "cc0")
        results = saved.sound_check(args.engine, card, presets, folder / "renders",
                                    card_cache=args.card_cache or str(Path(tmp) / "cards"))
    path = saved.write_sound_report(results, folder / "report.md")
    (folder / "results.json").write_text(json.dumps([r.summary() for r in results], indent=1) + "\n")
    print(f"report: {path}")
    if args.repo_report:
        print(f"repo report: {saved.write_sound_report(results, saved.SAVED_REPORT)}")
    if not args.no_listen:
        pairs = saved.sound_listening_pack(results, tier.LISTEN_ROOT / args.name)
        print(f"listening pack: {pairs} blind pairs in {tier.LISTEN_ROOT / args.name} (key.json says which is which)")
    counts = {s: sum(1 for r in results if r.status == s) for s in saved.VERDICTS + ("not run",)}
    print("saved sound: " + ", ".join(f"{n} {s}" for s, n in counts.items()) + " (not a gate: the re-save is)")
    return 1 if counts["not run"] else 0


def run_saved_kit_sound(args):
    """`saved-sound --kits` (E57): the edited Kit against its saved file on the CC0 Kits."""
    name = args.name or saved.KIT_SOUND_NAME
    presets = args.preset or kits.cc0_kits()
    unknown = [p for p in presets if p not in kits.cc0_kits()]
    if unknown:
        raise SystemExit(f"not a CC0 Kit (spec §2: CC0 only): {', '.join(unknown)}")
    folder = tier.REPORT_ROOT / name
    title = "The edited Kit against its saved file"
    with tempfile.TemporaryDirectory(prefix="deluge-saved-kit-sound-") as tmp:
        card = kits.make_card(Path(tmp) / "cc0")
        results = saved.sound_check(args.engine, card, presets, folder / "renders",
                                    card_cache=args.card_cache or str(Path(tmp) / "cards"))
    path = saved.write_sound_report(results, folder / "report.md", title=title, session=kits.SESSION)
    tier.write_results(results, folder / "results.json")
    print(f"report: {path}")
    if args.repo_report:
        repo = saved.write_sound_report(results, saved.SAVED_KIT_REPORT, title=title, session=kits.SESSION)
        print(f"repo report: {repo}")
    if not args.no_listen:
        pairs = saved.sound_listening_pack(results, tier.LISTEN_ROOT / name)
        print(f"listening pack: {pairs} blind pairs in {tier.LISTEN_ROOT / name} (key.json says which is which)")
    counts = {s: sum(1 for r in results if r.status == s) for s in saved.VERDICTS + ("not run",)}
    print("saved Kit sound: " + ", ".join(f"{n} {s}" for s, n in counts.items()) + " (not a gate: the re-save is)")
    return 1 if counts["not run"] else 0


def run_kit_fixtures(args):
    with tempfile.TemporaryDirectory(prefix="deluge-kit-fixtures-") as tmp:
        paths = saved.write_kit_fixtures(args.engine, tier.SAVED_CARD,
                                         card_cache=args.card_cache or str(Path(tmp) / "c"))
    print("wrote " + ", ".join(str(p) for p in paths) + "; store their References with python3 -m tools.parity "
          "store --saved")
    return 0


def run_roll_fixtures(args):
    with tempfile.TemporaryDirectory(prefix="deluge-roll-fixtures-") as tmp:
        paths = saved.write_roll_fixtures(args.engine, tier.SAVED_CARD, card_cache=args.card_cache or str(Path(tmp) / "c"))
    print(f"wrote {len(paths)} rolls in {paths[0].parent}; store their References with python3 -m tools.parity "
          "store --saved")
    return 0


def run_saved_fixture(args):
    with tempfile.TemporaryDirectory(prefix="deluge-saved-fixture-") as tmp:
        path = saved.write_fixture(args.engine, tier.SAVED_CARD, card_cache=args.card_cache or str(Path(tmp) / "c"))
    print(f"wrote {path}; store its Reference with python3 -m tools.parity store --saved")
    return 0


def run_songfx(args):
    """`songfx`: the local song FX tier, or (--store) the pack/ sets (blank song and fixture FX song) stored for CI."""
    pack = songfx.pack_presets()
    fx_pack = songfx.fx_pack_presets()
    excluded = songfx.pack_excluded(pack)
    if args.store:
        code = 0
        if not args.fx_only:
            stored = store_set(args, pack, tier.SONGFX_REFS, tier.SONGFX_KNOWN, tier.SONGFX_REPORT, "songfx-pack")
            if stored is None:
                return 1
            results, meta, written = stored
            before_report = tier.SONGFX_REPORT.read_text() if tier.SONGFX_REPORT.exists() else ""
            tier.report(results, title="song FX, pack/ synths with a send (4 s tail)", path=tier.SONGFX_REPORT,
                        presets=pack, meta={"firmware": meta["firmware_commit"]},
                        known=tier.load_known(tier.SONGFX_KNOWN), known_path=tier.SONGFX_KNOWN,
                        notes=[tier.SONGFX_NOTE, tier.REPEATABILITY_NOTE])
            if songfx.FX_SECTION_BEGIN in before_report and songfx.FX_SECTION_END in before_report:
                # Preserve the existing FX-song section until fx_stored below succeeds and replaces it.
                body = before_report.split(songfx.FX_SECTION_BEGIN, 1)[1].split(songfx.FX_SECTION_END, 1)[0].strip()
                tier.update_section(tier.SONGFX_REPORT, songfx.FX_SECTION_BEGIN, songfx.FX_SECTION_END,
                                    songfx.FX_SECTION_HEADING, body.splitlines())
            judged = [r for r in results if not r.excluded]
            print(f"stored {len(written)} of {len(judged)} References in {tier.SONGFX_REFS}, "
                  f"{len(tier.load_known(tier.SONGFX_KNOWN))} known failures in {tier.SONGFX_KNOWN}; report: "
                  f"{tier.SONGFX_REPORT}")
            code |= 1 if len(written) < len(judged) else 0
        fx_stored = store_set(args, fx_pack, tier.SONGFX_FX_REFS, tier.SONGFX_FX_KNOWN,
                              songfx.FX_REPORT_ROOT / "report.md", "songfx-fx")
        if fx_stored is None:
            return 1
        fx_results, fx_meta, fx_written = fx_stored
        songfx.write_fx_section(tier.SONGFX_REPORT, fx_results, fx_pack,
                                meta={"firmware": fx_meta["firmware_commit"]},
                                known=tier.load_known(tier.SONGFX_FX_KNOWN), known_path=tier.SONGFX_FX_KNOWN,
                                notes=[tier.SONGFX_FX_NOTE, tier.REPEATABILITY_NOTE])
        songfx.update_repo_report(tier.PACK_REPORT, excluded=excluded)
        fx_judged = [r for r in fx_results if not r.excluded]
        print(f"stored {len(fx_written)} of {len(fx_judged)} FX-song References in {tier.SONGFX_FX_REFS}, "
              f"{len(tier.load_known(tier.SONGFX_FX_KNOWN))} known failures in {tier.SONGFX_FX_KNOWN}; section in "
              f"{tier.SONGFX_REPORT}; Song FX section in {tier.PACK_REPORT}")
        return code | (1 if len(fx_written) < len(fx_judged) else 0)
    code = 0
    if not args.pieces_only:
        if not args.fx_only:
            factory = songfx.factory_presets(args.factory_card) if Path(args.factory_card).is_dir() else []
            labels = {p.card_path: "pack" for p in pack}
            labels.update({p.card_path: "factory" for p in factory})
            results, _ = run_check(pack + factory, args, "songfx", labels=labels, listen=not args.no_listen,
                                   notes=[tier.SONGFX_NOTE, tier.REPEATABILITY_NOTE],
                                   known=tier.load_known(tier.SONGFX_KNOWN), known_path=tier.SONGFX_KNOWN)
            code |= verdict(results)
        fx_results, fx_meta = run_check(fx_pack, args, "songfx-fx", listen=not args.no_listen,
                                        notes=[tier.SONGFX_FX_NOTE, tier.REPEATABILITY_NOTE],
                                        known=tier.load_known(tier.SONGFX_FX_KNOWN), known_path=tier.SONGFX_FX_KNOWN)
        if (songfx.REPORT_ROOT / "report.md").exists():
            songfx.write_fx_section(songfx.REPORT_ROOT / "report.md", fx_results, fx_pack,
                                    meta={"firmware": fx_meta["firmware_commit"]},
                                    known=tier.load_known(tier.SONGFX_FX_KNOWN), known_path=tier.SONGFX_FX_KNOWN,
                                    notes=[tier.SONGFX_FX_NOTE, tier.REPEATABILITY_NOTE])
        code |= verdict(fx_results)
    if not args.presets_only and not args.fx_only:
        results = piece.run(songfx.pieces(), engine=args.engine, jobs=args.jobs, sd_image=args.sd_image,
                            delugemu=args.delugemu, qemu=args.qemu, cache_root=Path(args.cache),
                            card=args.factory_card, render=args.render, card_cache=args.card_cache,
                            name=songfx.PIECES_NAME, listen=not args.no_listen)
        c = piece.counts(results)
        print("song FX pieces: " + piece._count_text(c["pieces"]))
        code |= 1 if c["pieces"].get("fail") or c["pieces"].get("not run") else 0
    songfx.update_repo_report(tier.PACK_REPORT, excluded=excluded)
    print(f"Song FX section in {tier.PACK_REPORT} (counts and pack/ names only)")
    return code


def store_pack(args):
    results = piece.run([piece.PACK_PIECE], engine=args.engine, jobs=args.jobs, sd_image=args.sd_image,
                        delugemu=args.delugemu, qemu=args.qemu, cache_root=Path(args.cache), render=args.render,
                        card_cache=args.card_cache, name="pieces-pack", listen=False)
    r = results[0]
    print(f"pack Piece: {r.status} (" + ", ".join(f"{k} {v['status']}" for k, v in r.checks.items()) + ")"
          + (f": {r.error}" if r.error else ""))
    if r.error or "levels" not in r.checks:
        print("nothing stored: the pack Piece wasn't judged")
        return 1
    failed = [c for c in piece.IDENTITY_CHECKS if r.checks.get(c, {}).get("status") == "fail"]
    if failed:
        print("nothing stored: check " + " and ".join(str(("recipe", "notes").index(c) + 1) for c in failed)
              + " fails (a different Recipe or different notes is a bug, never a known failure to store)")
        return 1
    fw = firmware.firmware_dir()
    commit = firmware.commit(fw)
    ref = piece.cached(piece.PACK_PIECE, Path(args.cache), commit, driver.card_identity(args.sd_image), 0)
    path = piece.write_stored(piece.stored_entry(r, piece.PACK_PIECE, ref[1], commit, fw))
    print(f"stored {path}")
    return 0


def check_stored(args):
    if not Path(args.render).is_file():
        print(f"--stored needs a generator_render for check 2: --render {args.render} is no file")
        return 1
    with tempfile.TemporaryDirectory(prefix="pieces-stored-") as out:
        r, regressions = piece.stored_check(args.engine, out, card_cache=args.card_cache, render=args.render)
    print(f"pack Piece against {piece.PACK_STORED.name}: {r.status} ("
          + ", ".join(f"{k} {v['status']}" for k, v in r.checks.items()) + "); "
          + ", ".join(f"{m} {piece.fmt(v)}" for m, v in r.engine.items()))
    for line in regressions:
        print("REGRESSION " + line)
    return 1 if regressions else 0


def run_pieces(args):
    if args.store_pack:
        return store_pack(args)
    if args.stored:
        return check_stored(args)
    known = piece.genres()
    chosen = args.genre or known
    unknown = [g for g in chosen if g not in known]
    if unknown:
        raise SystemExit(f"unknown genre: {', '.join(unknown)} (have {', '.join(known)})")
    pieces = [piece.Piece(g, s, args.seconds) for g in chosen for s in (args.seed or piece.SEEDS)]
    results = piece.run(pieces, engine=args.engine, jobs=args.jobs, sd_image=args.sd_image, delugemu=args.delugemu,
                        qemu=args.qemu, cache_root=Path(args.cache), card=args.factory_card, render=args.render,
                        card_cache=args.card_cache, name=args.name, listen=not args.no_listen)
    c = piece.counts(results)
    print("pieces: " + piece._count_text(c["pieces"]) + "; check 1 " + piece._count_text(c["recipe"])
          + "; check 2 " + piece._count_text(c["notes"]) + "; check 3 " + piece._count_text(c["levels"]))
    if not args.no_repo_report and args.name == "pieces":
        piece.update_repo_report(tier.PACK_REPORT, piece.summary_lines())
        print(f"counts in {tier.PACK_REPORT}")
    return 1 if c["pieces"].get("fail") or c["pieces"].get("not run") else 0


def select(args):
    if args.all:
        if not args.card:
            raise SystemExit("--all needs --card")
        kinds = ("SYNTHS",) if args.synths_only else ("KITS",) if args.kits_only else ("SYNTHS", "KITS")
        paths = driver.card_presets(args.card, kinds)
    else:
        paths = [Path(p) for p in args.preset]
    if args.limit:
        paths = paths[: args.limit]
    if not paths:
        raise SystemExit("no presets: pass --preset PATH or --card FOLDER --all")
    return [driver.make_preset(p, args.card) for p in paths]


def pack_synths():
    pack = firmware.firmware_dir() / "pack"
    return [driver.make_preset(p, pack) for p in driver.card_presets(pack, ("SYNTHS",))]


def dx7_synths():
    return [driver.make_preset(p, tier.DX7_CARD) for p in driver.card_presets(tier.DX7_CARD, ("SYNTHS",))]


def saved_presets():
    """The saved card's synths and Kits. Its Kits play pack/'s CC0 drum samples, which it doesn't hold (E57)."""
    pack = firmware.firmware_dir() / "pack"
    return [driver.make_preset(p, tier.SAVED_CARD, sample_roots=(pack,)) for p in driver.card_presets(tier.SAVED_CARD)]


SAVED_TITLE = "saved, edited pack/ synths (E46), one roll per template (E50) and saved, edited CC0 Kits (E57)"


# The stored sets the smoke tier gates in CI: (name, presets, References folder, known failures, report title).
def stored_sets():
    return [("pack", pack_synths(), tier.PACK_REFS, tier.KNOWN_FAILURES, "pack/ synths"),
            ("dx7", dx7_synths(), tier.DX7_REFS, tier.DX7_KNOWN, "DX7 test card synths"),
            ("saved", saved_presets(), tier.SAVED_REFS, tier.SAVED_KNOWN, SAVED_TITLE),
            ("songfx", songfx.pack_presets(), tier.SONGFX_REFS, tier.SONGFX_KNOWN,
             "pack/ synths with a send, 4 s tail (song FX)"),
            ("songfx-fx", songfx.fx_pack_presets(), tier.SONGFX_FX_REFS, tier.SONGFX_FX_KNOWN,
             "pack/ synths with a send under the fixture FX song, 4 s tail (E37)")]


def smoke_stored(args):
    """The CI smoke tier: each stored set's presets in the Engine against their stored References. pack/'s report and
    results.json go in --out, the DX7 card's in --out/dx7/. 1 on a regression in any set."""
    root = Path(args.out) if args.out != str(driver.OUT_ROOT) else driver.ROOT / "build" / "parity-smoke"
    commit = firmware.commit_or_none(firmware.firmware_dir())
    worse = []
    for name, presets, folder, known_path, title in stored_sets():
        out = root if name == "pack" else root / name
        results = tier.stored_check(presets, engine=args.engine, out=out, folder=folder, known_path=known_path,
                                    card_cache=args.card_cache, commit=commit)
        path = tier.report(results, title=f"smoke tier, {title} against stored References", path=out / "report.md",
                           presets=presets, meta={"firmware": commit}, known=tier.load_known(known_path),
                           known_path=known_path)
        tier.write_results(results, out / "results.json")
        print(f"{name} report: {path}")
        verdict(results)
        known = [r for r in results if r.status == "fail" and r.known and not r.regression]
        if known:
            print(f"known failures, no worse ({known_path.name}): " + ", ".join(r.preset for r in known))
        for r in tier.regressions(results):
            print(f"REGRESSION {r.preset}: " + "; ".join(r.regression))
            worse.append(r)
    return 1 if worse else 0


ONLY_BEGIN = "<!-- store --only: begin -->"
ONLY_END = "<!-- store --only: end -->"


def store_saved_only(args, presets):
    """`store --saved --only PRESET ...` (E57): renders and stores only the named presets of the saved set; the rest
    keep their stored References and known-failure entries (stored at an older firmware commit, they stay there).
    Their report goes in its own section of parity/saved-smoke-report.md, replaced by the next --only run and gone
    after a full `store --saved`."""
    chosen = [p for p in presets if any(tier._matches(o, p.card_path) for o in args.only)]
    unknown = [o for o in args.only if not any(tier._matches(o, p.card_path) for p in presets)]
    if unknown:
        raise SystemExit(f"not on the saved card: {', '.join(unknown)}")
    stored = store_set(args, chosen, tier.SAVED_REFS, tier.SAVED_KNOWN, tier.SAVED_REPORT, "saved-only",
                       keep_others=True)
    if stored is None:
        return 1
    results, meta, written = stored
    tier.guard_repo_paths([tier.SAVED_REPORT], chosen)
    lines = tier.report_lines(results, title="Stored alone (store --saved --only)", presets=chosen,
                              meta={"firmware": meta["firmware_commit"]}, notes=[tier.REPEATABILITY_NOTE], level=2)
    tier.update_section(tier.SAVED_REPORT, ONLY_BEGIN, ONLY_END, "Stored alone", lines[2:])
    print(f"stored {len(written)} of {len(results)} References in {tier.SAVED_REFS} (the rest as they were); "
          f"report section in {tier.SAVED_REPORT}")
    return 1 if len(written) < len(results) else 0


def store_set(args, presets, folder, known_path, report_path, name, keep_others=False):
    results, meta = run_check(presets, args, name, listen=True, notes=[tier.REPEATABILITY_NOTE],
                              known=tier.load_known(known_path), known_path=known_path)
    try:
        written = tier.store(results, presets, meta["firmware_commit"], folder=folder, known_path=known_path,
                             accept=args.accept_worse, keep_others=keep_others)
    except tier.StoreRefused as refused:
        for preset, reasons in refused.refused:
            print(f"REFUSED {preset}: " + "; ".join(reasons))
        print("store wrote nothing: a preset would be stored worse than it is. Fix it, or name it with "
              f"--accept-worse PRESET (the report in ~/.cache/deluge-engine/parity/{name}/ shows it)")
        return None
    return results, meta, written


def run_check(presets, args, name, *, labels=None, report_path=None, listen=True, notes=(), known=None,
              known_path=None):
    """`check` on `presets`: the report, results.json and the listening pack. Returns (results, meta)."""
    folder = tier.REPORT_ROOT / name
    results, meta = tier.check(presets, out=folder / "renders", jobs=args.jobs, sd_image=args.sd_image,
                               delugemu=args.delugemu, qemu=args.qemu, engine=args.engine,
                               cache_root=Path(args.cache), card_cache=args.card_cache, labels=labels)
    meta["engine"] = str(Path(args.engine).resolve())
    path = tier.report(results, title=name, path=report_path or folder / "report.md", presets=presets,
                       meta={"firmware": meta["firmware_commit"]}, notes=notes, known=known, known_path=known_path)
    tier.write_results(results, folder / "results.json", meta)
    print(f"report: {path}")
    if listen:
        pairs = tier.listening_pack(results, tier.LISTEN_ROOT / name)
        print(f"listening pack: {pairs} blind pairs in {tier.LISTEN_ROOT / name} (key.json says which is which)")
    return results, meta


def verdict(results):
    """Prints the counts; 1 if any preset failed or wasn't run (one excluded from the tier doesn't count)."""
    counts = {s: sum(1 for r in results if r.status == s and not r.excluded) for s in ("pass", "fail", "listen",
                                                                                     "not run")}
    counts["not judged here"] = sum(1 for r in results if r.excluded)
    print("parity: " + ", ".join(f"{n} {s}" for s, n in counts.items()))
    return 1 if counts["fail"] or counts["not run"] else 0


def main(argv=None):
    sys.stdout.reconfigure(line_buffering=True)  # a long run's progress reaches its log as it happens
    args = parser().parse_args(argv)
    if hasattr(args, "jobs") and not 1 <= args.jobs <= driver.MAX_INSTANCES:
        raise SystemExit(f"--jobs must be 1..{driver.MAX_INSTANCES}")
    if args.command == "resave":
        return run_resave(args)
    if args.command == "saved-sound":
        return run_saved_sound(args)
    if args.command == "saved-fixture":
        return run_saved_fixture(args)
    if args.command == "roll-fixtures":
        return run_roll_fixtures(args)
    if args.command == "kit-fixtures":
        return run_kit_fixtures(args)
    if args.command == "pieces":
        return run_pieces(args)
    if args.command == "songfx":
        return run_songfx(args)
    if args.command == "check":
        results, _ = run_check(select(args), args, args.name, listen=not args.no_listen,
                               notes=[tier.REPEATABILITY_NOTE], known=tier.load_known())
        return verdict(results)
    if args.command == "smoke":
        if not args.local:
            return smoke_stored(args)
        presets = pack_synths()
        dx7 = dx7_synths()
        labels = {p.card_path: "pack" for p in presets}
        labels.update({p.card_path: "DX7 test card" for p in dx7})
        factory = []
        for card_path, label in tier.FACTORY_SMOKE:
            path = Path(args.factory_card) / card_path
            if path.exists():
                factory.append(driver.make_preset(path, args.factory_card))
                labels[card_path] = label
        notes = [f"No factory preset uses a {t} oscillator, so the smoke tier covers no {t} sound."
                 for t in tier.UNCOVERED_TYPES]
        results, _ = run_check(presets + dx7 + factory, args, "smoke", labels=labels,
                               notes=notes + [tier.REPEATABILITY_NOTE], known=tier.load_known())
        return verdict(results)
    if args.command == "store":
        if args.only and not args.saved:
            raise SystemExit("--only goes with --saved")
        if args.saved:
            presets = saved_presets()
            if args.only:
                return store_saved_only(args, presets)
            stored = store_set(args, presets, tier.SAVED_REFS, tier.SAVED_KNOWN, tier.SAVED_REPORT, "saved")
            if stored is None:
                return 1
            results, meta, written = stored
            tier.report(results, title=SAVED_TITLE,
                        path=tier.SAVED_REPORT, presets=presets,
                        meta={"firmware": meta["firmware_commit"]}, known=tier.load_known(tier.SAVED_KNOWN),
                        known_path=tier.SAVED_KNOWN, notes=[tier.REPEATABILITY_NOTE, saved.SMOKE_NOTE])
            print(f"stored {len(written)} of {len(results)} References in {tier.SAVED_REFS}, "
                  f"{len(tier.load_known(tier.SAVED_KNOWN))} known failures in {tier.SAVED_KNOWN}; report: "
                  f"{tier.SAVED_REPORT}")
            return 1 if len(written) < len(results) else 0
        if args.dx7:
            presets = dx7_synths()
            stored = store_set(args, presets, tier.DX7_REFS, tier.DX7_KNOWN, tier.DX7_REPORT, "dx7")
            if stored is None:
                return 1
            results, meta, written = stored
            tier.report(results, title="DX7 test card", path=tier.DX7_REPORT, presets=presets,
                        meta={"firmware": meta["firmware_commit"]}, known=tier.load_known(tier.DX7_KNOWN),
                        known_path=tier.DX7_KNOWN, notes=[tier.REPEATABILITY_NOTE, tier.DX7_NOTE])
            print(f"stored {len(written)} of {len(results)} References in {tier.DX7_REFS}, "
                  f"{len(tier.load_known(tier.DX7_KNOWN))} known failures in {tier.DX7_KNOWN}; report: "
                  f"{tier.DX7_REPORT}")
            return 1 if len(written) < len(results) else 0
        presets = pack_synths()
        stored = store_set(args, presets, tier.PACK_REFS, tier.KNOWN_FAILURES, tier.PACK_REPORT, "pack")
        if stored is None:
            return 1
        results, meta, written = stored
        before = tier.PACK_REPORT.read_text() if tier.PACK_REPORT.exists() else ""
        tier.report(results, title="pack", path=tier.PACK_REPORT, presets=presets,
                    meta={"firmware": meta["firmware_commit"]}, known=tier.load_known(),
                    notes=[tier.REPEATABILITY_NOTE, tier.TRIED_NOTE] + tier.factory_summary())
        # The Pieces' and Song FX sections survive a re-store: from the local runs, else as they were.
        pieces_lines = piece.summary_lines() or piece.previous_lines(before)
        if pieces_lines:
            piece.update_repo_report(tier.PACK_REPORT, pieces_lines)
        if songfx.REPORT_BEGIN in before or songfx.stored_entries():
            songfx.update_repo_report(tier.PACK_REPORT, previous=before, excluded=songfx.pack_excluded())
        judged = [r for r in results if not r.excluded]
        print(f"stored {len(written)} of {len(judged)} References in {tier.PACK_REFS}, "
              f"{len(tier.load_known())} known failures in {tier.KNOWN_FAILURES} "
              f"({len(results) - len(judged)} not judged here); report: {tier.PACK_REPORT}")
        return 1 if len(written) < len(judged) else 0
    options = dict(out=args.out, jobs=args.jobs, sd_image=args.sd_image, delugemu=args.delugemu, qemu=args.qemu,
                   engine=args.engine, card_cache=args.card_cache)
    if args.command == "speed":
        presets = [driver.make_preset(p, args.card) for p in driver.card_presets(args.card)[: driver.SPEED_SAMPLE]]
        with tempfile.TemporaryDirectory(prefix="parity-speed-") as cache:
            summary, failed = driver.render(presets, cache_root=Path(cache), engine_side=False, **options)
        if not summary["speed"]:
            print("speed: no preset rendered", file=sys.stderr)
            return 1
        return 1 if failed else 0
    presets = select(args)
    summary, failed = driver.render(presets, cache_root=Path(args.cache), engine_side=not args.reference_only,
                                    **options)
    sides = "in delugemu" if args.reference_only else "on both sides"
    print(f"{len(presets) - len(failed)} of {len(presets)} presets rendered {sides}; run.json in {args.out}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
