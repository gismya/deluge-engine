"""tests/helpers.py: the helpers the test folders share, and no folder keeping its own copy (E65)."""

import os
import re
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))  # run as a script too: `tests` and `tools` import from the repo root
from tests import helpers  # noqa: E402

TESTS = Path(helpers.__file__).resolve().parent
SHARED = ("build_dir", "files_under")


class HelpersTest(unittest.TestCase):
    def test_build_dir_is_the_env_build_else_release(self):
        with mock.patch.dict(os.environ, {"DELUGE_ENGINE_BUILD": "/x/asan"}):
            self.assertEqual(helpers.build_dir(), Path("/x/asan"))
        env = {k: v for k, v in os.environ.items() if k != "DELUGE_ENGINE_BUILD"}
        with mock.patch.dict(os.environ, env, clear=True):
            self.assertEqual(helpers.build_dir(), helpers.ROOT / "build/release")

    def test_files_under_maps_relative_paths_to_bytes(self):
        with tempfile.TemporaryDirectory() as tmp:
            (Path(tmp) / "SYNTHS").mkdir()
            (Path(tmp) / "SYNTHS/A.XML").write_bytes(b"<sound/>")
            (Path(tmp) / "B.wav").write_bytes(b"RIFF")
            self.assertEqual(helpers.files_under(tmp), {"SYNTHS/A.XML": b"<sound/>", "B.wav": b"RIFF"})

    def test_no_test_file_keeps_its_own_copy(self):
        for path in sorted(TESTS.rglob("*.py")):
            if path == TESTS / "helpers.py":
                continue
            text = path.read_text(errors="replace")
            for name in SHARED:
                self.assertIsNone(re.search(rf"^def {name}\(", text, re.M),
                                  f"{path.relative_to(TESTS.parent)} defines {name}: import it from tests.helpers")
            # The build lookup under another name (binary(), engine(), ...): build_dir() / "..." instead.
            self.assertIsNone(re.search(r'environ\.get\("DELUGE_ENGINE_BUILD"', text),
                              f"{path.relative_to(TESTS.parent)} looks up the build itself: use build_dir()")


if __name__ == "__main__":
    unittest.main()
