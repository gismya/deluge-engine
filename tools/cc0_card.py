#!/usr/bin/env python3
"""Make a card folder of the CC0 files in the firmware's pack/ (spec §2, §8).

    python3 tools/cc0_card.py --out build/e2e/card            from firmware/pack (or $DELUGE_FIRMWARE_DIR/pack)
    python3 tools/cc0_card.py --pack PATH --out DIR [--extra FIXTURE ...]

pack/ isn't all CC0: `pack/LICENSES.md` lists the files `make_pack.py` writes under "Generated files" (CC0 1.0) and
the ones "Derived from the factory presets", which carry no CC0 claim. The card folder gets the first list only, at
the same paths, so CI and the GUI's integration test never read anything else. DIR is emptied first.

`--extra FIXTURE` also copies a fixture folder of this repo into the card, at the same paths, such as
tests/fixtures/fx-song (its `SONGS/FX SONG.XML`, for the Setup's FX song). The folder must have a LICENSES.md saying
where its files come from; that file stays out of the card.
"""

import argparse
import os
import re
import shutil
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

# The CC0 FX song fixture (E36): the GUI's Setup integration test sets it as the Setup's FX song.
FX_SONG_FIXTURE = ROOT / "tests/fixtures/fx-song"

# The CC0 Kit fixture (E52): the GUI's Kit integration test opens it in the Editor (G31).
KIT_FIXTURE = ROOT / "tests/fixtures/cc0-kit"

# A row of the licence table: | `PATH` | what it is |
ROW = re.compile(r"^\|\s*`([^`]+)`\s*\|")


def cc0_files(licenses_text):
    """The paths the "Generated files" section of LICENSES.md lists, in order."""
    paths, inside = [], False
    for line in licenses_text.splitlines():
        if line.startswith("## "):
            inside = line.strip() == "## Generated files"
            continue
        m = ROW.match(line) if inside else None
        if m:
            paths.append(m.group(1))
    return paths


def extra_files(fixture):
    """The files of a fixture folder, relative to it, but its LICENSES.md. Fails when it has no LICENSES.md."""
    fixture = Path(fixture)
    if not (fixture / "LICENSES.md").is_file():
        raise SystemExit(f"{fixture} has no LICENSES.md: only fixtures that say where they come from go on the card")
    return sorted(str(p.relative_to(fixture)) for p in fixture.rglob("*")
                  if p.is_file() and p.relative_to(fixture) != Path("LICENSES.md"))


def make_card(pack, out, extras=()):
    """Copies pack/'s CC0 files, then each fixture folder of `extras` (see extra_files), into `out` (emptied first)
    and returns their paths. Fails on a listed file that's missing, or a path that leaves pack/."""
    pack, out = Path(pack).resolve(), Path(out)
    licenses = pack / "LICENSES.md"
    if not licenses.is_file():
        raise SystemExit(f"no LICENSES.md in {pack}")
    paths = cc0_files(licenses.read_text())
    if not paths:
        raise SystemExit(f"{licenses} lists no Generated files")
    for rel in paths:
        src = (pack / rel).resolve()
        if pack not in src.parents:
            raise SystemExit(f"{rel} is outside {pack}")
        if not src.is_file():
            raise SystemExit(f"{licenses} lists {rel}, which isn't in {pack}")
    copies = [(pack / rel, rel) for rel in paths]
    for fixture in extras:
        copies += [(Path(fixture) / rel, rel) for rel in extra_files(fixture)]
    if out.exists():
        shutil.rmtree(out)
    for src, rel in copies:
        dest = out / rel
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(src, dest)
    return [rel for _, rel in copies]


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    firmware = Path(os.environ.get("DELUGE_FIRMWARE_DIR", ROOT / "firmware"))
    ap.add_argument("--pack", default=str(firmware / "pack"))
    ap.add_argument("--out", required=True)
    ap.add_argument("--extra", action="append", default=[], help="a fixture folder with a LICENSES.md to add")
    a = ap.parse_args(argv)
    paths = make_card(a.pack, a.out, extras=a.extra)
    print(f"{len(paths)} CC0 files from {a.pack} in {a.out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
