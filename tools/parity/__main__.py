"""Parity tools (spec §9).

    python3 -m tools.parity render --preset PATH [--preset PATH ...] [--out DIR] [--jobs N]
    python3 -m tools.parity render --card FOLDER --all [--limit N] [--kits-only | --synths-only]
    python3 -m tools.parity speed [--card FOLDER]
    python3 -m tools.parity check (--preset PATH ... | --card FOLDER --all) [--name NAME]
    python3 -m tools.parity smoke [--local]
    python3 -m tools.parity store [--accept-worse PRESET ...]
    python3 -m tools.parity pieces [--genre NAME ...] [--seed N ...] [--seconds S] [--jobs N]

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
         it, or a named one now larger than listed there. A known failure stays failed in the report.
         --local: `check` on every pack/ synth plus about 12 factory presets, one per sound type (report in
         ~/.cache/deluge-engine/parity/smoke/).
store    `check` on every pack/ synth, then writes their References as numbers (with the Engine's worst values) to
         parity/references/pack/, the failing ones to parity/known-failures.json, and the pack report to
         parity/report.md (CC0 content only, spec §2). Refuses, writing nothing, when any preset would be stored
         worse than it is (the gate's rule) unless --accept-worse names it (card path or file name without .XML;
         repeatable); each acceptance is printed.

pieces   Piece Parity (spec §9.3, tools/parity/piece.py): every genre the firmware lists (or --genre), Seeds 7 and
         12345 (or --seed), 60 s, rolled picks, on the plain factory card. The Reference and its calibration twin
         (entry 0.5 s later) in delugemu, cached in ~/.cache/deluge-engine/references/<commit>/pieces/; the Engine with
         `render --piece`; check 1 (the same Recipe), check 2 (gen_emu.py check against generator_render, --render),
         check 3 (the level metrics). Report and results.json in ~/.cache/deluge-engine/parity/pieces/, the listening
         pack in ~/.cache/deluge-engine/listening/pieces/, and the verdict counts (only) in parity/report.md's Pieces
         section (--no-repo-report leaves it). Exits 1 if any Piece failed or wasn't run.

Local only: delugemu and the factory card never run in CI. Never commit or upload what this writes from the factory
card (spec §2). The Engine always runs with --audio null.
"""

import argparse
import sys
import tempfile
from pathlib import Path

from tools.parity import driver, firmware, piece, tier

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
    return p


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


def run_check(presets, args, name, *, labels=None, report_path=None, listen=True, notes=(), known=None):
    """`check` on `presets`: the report, results.json and the listening pack. Returns (results, meta)."""
    folder = tier.REPORT_ROOT / name
    results, meta = tier.check(presets, out=folder / "renders", jobs=args.jobs, sd_image=args.sd_image,
                               delugemu=args.delugemu, qemu=args.qemu, engine=args.engine,
                               cache_root=Path(args.cache), card_cache=args.card_cache, labels=labels)
    meta["engine"] = str(Path(args.engine).resolve())
    path = tier.report(results, title=name, path=report_path or folder / "report.md", presets=presets,
                       meta={"firmware": meta["firmware_commit"]}, notes=notes, known=known)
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
    if not 1 <= args.jobs <= driver.MAX_INSTANCES:
        raise SystemExit(f"--jobs must be 1..{driver.MAX_INSTANCES}")
    if args.command == "pieces":
        return run_pieces(args)
    if args.command == "check":
        results, _ = run_check(select(args), args, args.name, listen=not args.no_listen,
                               notes=[tier.REPEATABILITY_NOTE], known=tier.load_known())
        return verdict(results)
    if args.command == "smoke":
        presets = pack_synths()
        if not args.local:
            out = Path(args.out) if args.out != str(driver.OUT_ROOT) else driver.ROOT / "build" / "parity-smoke"
            commit = firmware.commit_or_none(firmware.firmware_dir())
            results = tier.stored_check(presets, engine=args.engine, out=out, card_cache=args.card_cache,
                                        commit=commit)
            path = tier.report(results, title="smoke tier, pack/ synths against stored References",
                               path=out / "report.md", presets=presets, meta={"firmware": commit},
                               known=tier.load_known())
            tier.write_results(results, out / "results.json")
            print(f"report: {path}")
            verdict(results)
            known = [r for r in results if r.status == "fail" and r.known and not r.regression]
            if known:
                print(f"known failures, no worse ({tier.KNOWN_FAILURES.name}): "
                      + ", ".join(r.preset for r in known))
            worse = tier.regressions(results)
            for r in worse:
                print(f"REGRESSION {r.preset}: " + "; ".join(r.regression))
            return 1 if worse else 0
        labels = {p.card_path: "pack" for p in presets}
        factory = []
        for card_path, label in tier.FACTORY_SMOKE:
            path = Path(args.factory_card) / card_path
            if path.exists():
                factory.append(driver.make_preset(path, args.factory_card))
                labels[card_path] = label
        notes = [f"No factory preset uses a {t} oscillator, so the smoke tier covers no {t} sound."
                 for t in tier.UNCOVERED_TYPES]
        results, _ = run_check(presets + factory, args, "smoke", labels=labels,
                               notes=notes + [tier.REPEATABILITY_NOTE], known=tier.load_known())
        return verdict(results)
    if args.command == "store":
        presets = pack_synths()
        results, meta = run_check(presets, args, "pack", listen=True, notes=[tier.REPEATABILITY_NOTE],
                                  known=tier.load_known())
        try:
            written = tier.store(results, presets, meta["firmware_commit"], accept=args.accept_worse)
        except tier.StoreRefused as refused:
            for name, reasons in refused.refused:
                print(f"REFUSED {name}: " + "; ".join(reasons))
            print("store wrote nothing: a preset would be stored worse than it is. Fix it, or name it with "
                  "--accept-worse PRESET (the report in ~/.cache/deluge-engine/parity/pack/ shows it)")
            return 1
        tier.report(results, title="pack", path=tier.PACK_REPORT, presets=presets,
                    meta={"firmware": meta["firmware_commit"]}, known=tier.load_known(),
                    notes=[tier.REPEATABILITY_NOTE, tier.TRIED_NOTE] + tier.factory_summary())
        if piece.summary_lines():  # the local Piece tier's counts survive a re-store
            piece.update_repo_report(tier.PACK_REPORT, piece.summary_lines())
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
