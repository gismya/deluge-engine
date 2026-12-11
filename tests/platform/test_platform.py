"""Platform-layer tests (E2, spec §3.4 & §3.5): clock, pacing, DMA, allocator/LRU/F3, freezes, scheduler startup.

    DELUGE_ENGINE_BUILD=build/release python3 -m unittest tests/platform/test_platform.py
"""

import subprocess
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))  # run as a script too: `tests` and `tools` import from the repo root
from tests.helpers import build_dir  # noqa: E402

TIMEOUT_S = 60
FREEZE_TIMEOUT_S = 20  # a freeze must exit immediately, never busy-wait


def binary():
    return build_dir() / "test_platform"


def run_tool(*args, timeout=TIMEOUT_S):
    return subprocess.run([str(binary()), *args], capture_output=True, text=True, timeout=timeout)


class PlatformLayerTests(unittest.TestCase):
    def test_unit_suite(self):
        r = run_tool("--unit")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)

    def test_gma_addresses_are_the_same_on_every_run(self):
        # E22: the firmware orders a Kit's drums by their pointers' low 32 bits, so the allocator's addresses
        # (modulo 4 GiB) must not change from run to run, whatever malloc does.
        runs = [run_tool("--gma-addresses") for _ in range(3)]
        for r in runs:
            self.assertEqual(r.returncode, 0, r.stderr)
        self.assertGreater(len(runs[0].stdout.split()), 100)
        self.assertEqual(runs[0].stdout, runs[1].stdout)
        self.assertEqual(runs[0].stdout, runs[2].stdout)

    @unittest.skipUnless("asan" in str(binary()), "ASan build only")
    def test_asan_still_sees_gma_overflow_and_use_after_free(self):
        for mode in ("--gma-overflow", "--gma-use-after-free"):
            r = run_tool(mode)
            self.assertNotEqual(r.returncode, 0, mode + ": " + r.stderr)
            self.assertIn("AddressSanitizer", r.stderr, mode)

    def test_a_gma_double_free_aborts_in_every_build(self):
        # E22 review: without ASan a second free queued the block twice in its class's FIFO, and two later
        # allocations shared it. Now a freed block's class word holds a sentinel and the second free aborts.
        r = run_tool("--gma-double-free")
        self.assertNotEqual(r.returncode, 0, r.stderr)
        self.assertNotIn("not caught", r.stderr)

    def test_a_double_free_of_a_big_block_aborts_after_its_pages_are_reclaimed(self):
        # E33: a freed block of 1 MiB or more gives its pages back. When the page holding its class word was among
        # them, the kernel's reclaim turned the freed sentinel into 0, a valid class, and a second free passed.
        r = run_tool("--gma-double-free-big")
        self.assertNotEqual(r.returncode, 3, r.stderr)
        self.assertNotEqual(r.returncode, 0, r.stderr)
        self.assertNotIn("not caught", r.stderr)

    def test_real_wall_clock_pacing(self):
        r = run_tool("--pace-real", timeout=FREEZE_TIMEOUT_S)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)

    def test_freeze_macro_exits_70_with_code_loaded_and_backtrace(self):
        r = run_tool("--freeze-macro", "E999", "SYNTHS/GEN Sine Sub.XML", timeout=FREEZE_TIMEOUT_S)
        self.assertEqual(r.returncode, 70, r.stderr)
        self.assertIn("FREEZE_WITH_ERROR E999", r.stderr)
        self.assertIn("SYNTHS/GEN Sine Sub.XML", r.stderr)
        self.assertIn("backtrace:", r.stderr)
        self.assertIn("0x", r.stderr)

    def test_display_freeze_exits_70_without_busy_wait(self):
        r = run_tool("--freeze-display", "B001", timeout=FREEZE_TIMEOUT_S)
        self.assertEqual(r.returncode, 70, r.stderr)
        self.assertIn("FREEZE_WITH_ERROR B001", r.stderr)
        self.assertIn("backtrace:", r.stderr)

    def test_freeze_callback_runs_before_exit_70(self):
        r = run_tool("--freeze-callback", "E777", timeout=FREEZE_TIMEOUT_S)
        self.assertEqual(r.returncode, 70, r.stderr)
        self.assertIn("CALLBACK code=E777 loaded=SYNTHS/CALLBACK.XML", r.stderr)
        self.assertNotIn("bt_len=0", r.stderr)

    def test_firmware_s002_freeze_exits_70(self):
        r = run_tool("--freeze-s002", timeout=FREEZE_TIMEOUT_S)
        self.assertEqual(r.returncode, 70, r.stderr)
        self.assertIn("FREEZE_WITH_ERROR S002", r.stderr)
        self.assertIn("STRING_S002", r.stderr)
        self.assertIn("backtrace:", r.stderr)


if __name__ == "__main__":
    unittest.main()
