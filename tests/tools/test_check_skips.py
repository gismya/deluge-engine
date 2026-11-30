"""check.py prints the tests a passing step skipped (E9: CI must show whether the CoreMIDI tests ran)."""

import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))
import check  # noqa: E402


class SkippedTestsTests(unittest.TestCase):
    def test_reads_skips_with_and_without_a_docstring(self):
        log = "\n".join([
            "test_input_list (tests.pump.test_midi_in.CoreMidiTests.test_input_list) ... skipped "
            "'SKIP: CoreMIDI can't be reached here: x'",
            "test_loopback (tests.pump.test_midi_in.CoreMidiTests.test_loopback)",
            "The ticket's loopback: a client sends ... skipped 'SKIP: CoreMIDI can't be reached here: y'",
            "test_unit_suite (tests.pump.test_midi_in.MidiInUnitTests.test_unit_suite) ... ok",
            "",
            "OK (skipped=2)",
        ])
        self.assertEqual(check.skipped_tests(log), [
            "test_input_list: 'SKIP: CoreMIDI can't be reached here: x'",
            "test_loopback: 'SKIP: CoreMIDI can't be reached here: y'",
        ])

    def test_nothing_skipped(self):
        self.assertEqual(check.skipped_tests("test_a (m.T.test_a) ... ok\n\nOK\n"), [])


if __name__ == "__main__":
    unittest.main()
