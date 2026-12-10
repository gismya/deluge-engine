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


class TestCountTests(unittest.TestCase):
    """The summary gives each log's test count (T1: the counts per step, before and after, must match)."""

    def test_unittest_runs_add_up(self):
        self.assertEqual(check.test_count("x\nRan 12 tests in 1.0s\n\nOK\n==== b\nRan 1 test in 0.1s\nOK\n"), 13)

    def test_flutter_counts_its_last_line(self):
        self.assertEqual(check.test_count("00:01 +1: a\n00:09 +219: All tests passed!\n"), 219)
        self.assertEqual(check.test_count("00:09 +210 ~3: All tests passed!\n"), 213)

    def test_cpputest(self):
        self.assertEqual(check.test_count("OK (1 tests, 1 ran, 4202 checks, 0 ignored, 0 filtered out, 1 ms)\n"), 1)

    def test_no_tests_is_none(self):
        self.assertIsNone(check.test_count("[1/3] Building CXX object x.o\n"))


if __name__ == "__main__":
    unittest.main()
