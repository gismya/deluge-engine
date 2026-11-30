"""tools/run_app.py: the app's own arguments, and `--audio null` reaching the app (spec §12, AGENTS.md)."""

import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))
import run_app  # noqa: E402


def app_args(*argv):
    return run_app.app_args(run_app.parse_args(list(argv)))


class RunAppTest(unittest.TestCase):
    def test_audio_null_goes_to_the_app(self):
        self.assertEqual(app_args("--audio", "null", "--no-build"), ["--audio", "null"])

    def test_no_audio_flag_leaves_the_app_its_default(self):
        self.assertEqual(app_args(), [])

    def test_fake_and_trace_go_too(self):
        self.assertEqual(app_args("--audio", "null", "--fake", "--trace", "--timeout", "5"),
                         ["--audio", "null", "--fake", "--trace"])

    def test_no_build_without_an_app_says_so(self):
        if run_app.EXECUTABLE.exists():
            self.skipTest("an app is built")
        with self.assertRaises(SystemExit) as e:
            run_app.main(["--no-build", "--audio", "null", "--timeout", "1"])
        self.assertIn("no app at", str(e.exception))


if __name__ == "__main__":
    unittest.main()
