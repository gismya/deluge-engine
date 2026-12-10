"""startup_guard.py: the text hash of deluge_main and registerTasks (spec §3.4)."""

import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))
import startup_guard  # noqa: E402

DELUGE_CPP = """
void registerTasks() {
	addRepeatingTask(&AudioEngine::routine, 0, 8 / 44100.0, {16});
	if (x) { addOnceTask(&y); }
}

void other() {}

extern "C" int32_t deluge_main(void) {
	functionsInit();
	// a } in a comment and "a { in a string"
	registerTasks();
	return 0;
}
"""


class StartupGuard(unittest.TestCase):
    def test_finds_each_function_whole(self):
        self.assertEqual(startup_guard.function_text(DELUGE_CPP, "registerTasks"),
                         "void registerTasks() {\n\taddRepeatingTask(&AudioEngine::routine, 0, 8 / 44100.0, {16});\n"
                         "\tif (x) { addOnceTask(&y); }\n}")
        self.assertTrue(startup_guard.function_text(DELUGE_CPP, "deluge_main").endswith("return 0;\n}"))

    def test_missing_function_is_an_error(self):
        with self.assertRaises(startup_guard.GuardError):
            startup_guard.function_text(DELUGE_CPP, "hardwareInit")

    def test_a_changed_body_fails_and_update_accepts_it(self):
        with tempfile.TemporaryDirectory() as d:
            src, stored = Path(d) / "deluge.cpp", Path(d) / "hashes.json"
            src.write_text(DELUGE_CPP)
            self.assertEqual(startup_guard.main(["--source", str(src), "--hashes", str(stored), "--update"]), 0)
            self.assertEqual(startup_guard.main(["--source", str(src), "--hashes", str(stored)]), 0)
            src.write_text(DELUGE_CPP.replace("functionsInit();", "functionsInit();\n\tpicSetup();"))
            self.assertEqual(startup_guard.main(["--source", str(src), "--hashes", str(stored)]), 1)
            # The function that didn't change keeps its hash.
            before = json.loads(stored.read_text())["registerTasks"]
            startup_guard.main(["--source", str(src), "--hashes", str(stored), "--update"])
            self.assertEqual(json.loads(stored.read_text())["registerTasks"], before)

    def test_the_pinned_firmware_matches_the_stored_hashes(self):
        firmware = Path(os.environ.get("DELUGE_FIRMWARE_DIR", ROOT / "firmware"))  # tools/check.py --firmware-dir
        r = subprocess.run([sys.executable, str(ROOT / "tools/startup_guard.py"), "--source",
                            str(firmware / "src/deluge/deluge.cpp")], capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)

    def test_the_pinned_firmware_matches_the_blank_synth_hashes(self):
        """E50's small host copy (spec-v2 §2): Blank's new synth follows InstrumentClipMinder::createNewInstrument."""
        firmware = Path(os.environ.get("DELUGE_FIRMWARE_DIR", ROOT / "firmware"))
        blank = startup_guard.BLANK_SYNTH
        r = subprocess.run([sys.executable, str(ROOT / "tools/startup_guard.py"), "--source",
                            str(firmware / blank["source"]), "--hashes", str(ROOT / blank["hashes"]),
                            *[a for f in blank["functions"] for a in ("--function", f)]],
                           capture_output=True, text=True, timeout=60)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)

    def test_a_copy_names_itself_and_its_update_command(self):
        with tempfile.TemporaryDirectory() as d:
            src, stored = Path(d) / "minder.cpp", Path(d) / "copy.json"
            src.write_text(DELUGE_CPP)
            args = ["--source", str(src), "--hashes", str(stored), "--function", "other", "--host", "my/copy.cpp"]
            self.assertEqual(startup_guard.main(args + ["--update"]), 0)
            self.assertEqual(set(json.loads(stored.read_text())), {"other", "checked_at_firmware"})
            src.write_text(DELUGE_CPP.replace("void other() {}", "void other() { x(); }"))
            r = subprocess.run([sys.executable, str(ROOT / "tools/startup_guard.py"), *args], capture_output=True,
                               text=True, timeout=60)
            self.assertEqual(r.returncode, 1)
            self.assertIn("my/copy.cpp", r.stderr)
            self.assertIn("--function other --host 'my/copy.cpp' --update", r.stderr)


if __name__ == "__main__":
    unittest.main()
