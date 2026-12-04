"""check.py builds the firmware's tests in a folder per firmware checkout: a CMake build folder belongs to one source
folder, so `--firmware-dir` (the canary's tip, #123) must not reuse the submodule's (it fails to configure)."""

import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))
import check  # noqa: E402


class FirmwareTestsDirTests(unittest.TestCase):
    def test_the_submodule_keeps_build_firmware_tests(self):
        # tools/parity's piece.RENDER defaults to this folder's generator_render.
        self.assertEqual(check.firmware_tests_dir(ROOT / "firmware"), ROOT / "build/firmware-tests")
        self.assertEqual(check.firmware_tests_dir((ROOT / "firmware").resolve()), ROOT / "build/firmware-tests")

    def test_another_checkout_gets_its_own_stable_folder(self):
        a = check.firmware_tests_dir(Path("/somewhere/fw-tip"))
        self.assertNotEqual(a, ROOT / "build/firmware-tests")
        self.assertEqual(a.parent, ROOT / "build")
        self.assertTrue(a.name.startswith("firmware-tests-"))
        self.assertEqual(a, check.firmware_tests_dir(Path("/somewhere/fw-tip")))
        self.assertNotEqual(a, check.firmware_tests_dir(Path("/elsewhere/fw-tip")))


if __name__ == "__main__":
    unittest.main()
