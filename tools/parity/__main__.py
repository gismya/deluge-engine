"""Parity tools (spec §9).

    python3 -m tools.parity render --preset PATH [--preset PATH ...] [--out DIR] [--jobs N]
    python3 -m tools.parity render --card FOLDER --all [--limit N] [--kits-only | --synths-only]
    python3 -m tools.parity speed [--card FOLDER]

render   renders each preset's script (spec §9.1) in delugemu (the Reference, cached by firmware commit, preset hash
         and script hash in ~/.cache/deluge-engine/references/) and in the Engine (`deluge-engine render --script`),
         and writes both WAVs to --out (default ~/.cache/deluge-engine/parity/renders/), plus run.json. PATH is a
         preset file on a card folder (its card is the folder holding its SYNTHS or KITS folder, or --card).
speed    the speed rule of spec §9.2: renders the first 10 presets of --card (default: the factory card folder)
         into a scratch cache with --jobs instances, and prints the projection for the full tier.

Local only: delugemu and the factory card never run in CI. Never commit or upload what this writes from the factory
card (spec §2). The Engine always runs with --audio null.
"""

import argparse
import sys
import tempfile
from pathlib import Path

from tools.parity import driver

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


def main(argv=None):
    args = parser().parse_args(argv)
    if not 1 <= args.jobs <= driver.MAX_INSTANCES:
        raise SystemExit(f"--jobs must be 1..{driver.MAX_INSTANCES}")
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
