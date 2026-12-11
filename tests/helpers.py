"""Helpers the test folders share (E65). Import as `from tests.helpers import ...`: check.py discovers each folder with
`-t .` and the by-hand commands run from the repo root, so `tests` is a package on the path in every runner.

Standard library only: the plain and the protobuf Python both import it.
"""

import os
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def build_dir():
    """The Engine build under test: DELUGE_ENGINE_BUILD, else build/release."""
    return Path(os.environ.get("DELUGE_ENGINE_BUILD", ROOT / "build/release"))


def files_under(folder):
    """Every file under `folder`, by its path relative to it, with its bytes: a card folder's state to compare."""
    return {str(p.relative_to(folder)): p.read_bytes() for p in Path(folder).rglob("*") if p.is_file()}
