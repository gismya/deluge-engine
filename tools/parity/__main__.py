"""Parity tools (spec §9).

    python3 -m tools.parity render --preset PATH [--preset PATH ...] [--out DIR] [--jobs N]
    python3 -m tools.parity render --card FOLDER --all [--limit N] [--kits-only | --synths-only]
    python3 -m tools.parity speed [--card FOLDER]
    python3 -m tools.parity check (--preset PATH ... | --card FOLDER --all) [--name NAME]
    python3 -m tools.parity smoke [--local]
    python3 -m tools.parity store [--accept-worse PRESET ...]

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

Local only: delugemu and the factory card never run in CI. Never commit or upload what this writes from the factory
card (spec §2). The Engine always runs with --audio null.
"""

import argparse
import sys
import tempfile
from pathlib import Path

from tools.parity import driver, firmware, tier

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
    return p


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
