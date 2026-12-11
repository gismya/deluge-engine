"""startup_guard.py: the text hash of deluge_main and registerTasks (spec §3.4), and of the firmware code each small
host copy follows (spec-v2 §2: COPIES)."""

import contextlib
import io
import json
import os
import subprocess
import sys
import tempfile
import unittest
import unittest.mock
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


SONG_CPP = """
Error Song::readFromFile(Deserializer& reader) {
	while (*(tagName = reader.readNextTagOrAttributeName())) {
		switch (*(uint32_t*)tagName) {
		case 0x65766572:
			if (!strcmp(tagName, "reverb")) {
				while (*(tagName = reader.readNextTagOrAttributeName())) {
					if (!strcmp(tagName, "roomSize")) {
						reverbRoomSize = (float)reader.readTagOrAttributeValueInt() / 2147483648u;
					}
					reader.exitTag("model");
				}
			}
			else {
				goto unknownTag;
			}
			reader.exitTag(nullptr, true); // exit value object
			break;
		default:
			if (!strcmp(tagName, "xScroll")) {
				xScroll = 1;
			}
			else if (!strcmp(tagName, "songCompressor")) {
				// a } in a comment
				reader.exitTag("songCompressor");
			}
			else if (!strcmp(tagName, "timerTickFraction")) {
				newTimePerTimerTick = (uint64_t)(uint32_t)reader.readTagOrAttributeValueInt();
			}
			else if (!strcmp(tagName, "twice")) {}
			else if (!strcmp(tagName, "twice")) {}
		}
	}
}

class Song {
	float calculateBPM() {
		return calculateBPM(getTimePerTimerTickFloat());
	}
	float calculateBPM(float t) {
		return 110250 / t;
	}
};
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

    def test_the_pinned_firmware_matches_every_copys_hashes(self):
        """Each small host copy (spec-v2 §2) against the firmware text it follows, as check.py's guards step runs
        it."""
        firmware = Path(os.environ.get("DELUGE_FIRMWARE_DIR", ROOT / "firmware"))
        self.assertIn("fx-song", startup_guard.COPIES)
        for name in startup_guard.COPIES:
            with self.subTest(copy=name):
                r = subprocess.run([sys.executable, str(ROOT / "tools/startup_guard.py"), "--copy", name,
                                    "--firmware-dir", str(firmware)], capture_output=True, text=True, timeout=60)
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

    def test_a_qualified_name_and_an_overload(self):
        self.assertTrue(startup_guard.function_text(SONG_CPP, "Song::readFromFile")
                        .startswith("Error Song::readFromFile("))
        self.assertEqual(startup_guard.function_text(SONG_CPP, "calculateBPM(float t)"),
                         "\tfloat calculateBPM(float t) {\n\t\treturn 110250 / t;\n\t}")
        self.assertIn("float calculateBPM() {", startup_guard.function_text(SONG_CPP, "calculateBPM"))

    def test_a_tag_branch_of_a_reader(self):
        """NAME:TAG is the `if (!strcmp(tagName, "TAG"))` branch of NAME's tag reader, from its line to its brace."""
        branch = startup_guard.function_text(SONG_CPP, "Song::readFromFile:reverb")
        self.assertTrue(branch.startswith("\t\t\tif (!strcmp(tagName, \"reverb\")) {"), branch)
        self.assertTrue(branch.endswith("reader.exitTag(\"model\");\n\t\t\t\t}\n\t\t\t}"), branch)
        self.assertNotIn("goto unknownTag", branch)
        legacy = startup_guard.function_text(SONG_CPP, "Song::readFromFile:songCompressor")
        self.assertTrue(legacy.startswith("\t\t\telse if (!strcmp(tagName, \"songCompressor\")) {"), legacy)
        self.assertTrue(legacy.endswith("reader.exitTag(\"songCompressor\");\n\t\t\t}"), legacy)
        with self.assertRaises(startup_guard.GuardError):
            startup_guard.function_text(SONG_CPP, "Song::readFromFile:delay")
        with self.assertRaises(startup_guard.GuardError):  # twice: which one the copy follows is unclear
            startup_guard.function_text(SONG_CPP, "Song::readFromFile:twice")

    def test_a_case_of_a_reader(self):
        """NAME:case LABEL is a `case LABEL:` of NAME's tag switch, from its line to the `break;` that ends it."""
        case = startup_guard.function_text(SONG_CPP, "Song::readFromFile:case 0x65766572")
        self.assertTrue(case.startswith("\t\tcase 0x65766572:\n\t\t\tif (!strcmp(tagName, \"reverb\")) {"), case)
        self.assertTrue(case.endswith("reader.exitTag(nullptr, true); // exit value object\n\t\t\tbreak;"), case)
        with self.assertRaises(startup_guard.GuardError):
            startup_guard.function_text(SONG_CPP, "Song::readFromFile:case 0x12345678")
        with self.assertRaises(startup_guard.GuardError):  # `default:` holds no break before the switch closes
            startup_guard.function_text("void f() {\n\tswitch (x) {\n\tcase 1: {\n\t\tbreak;\n\t}\n\t}\n}\n",
                                        "f:case 1")
        # A break; of an unbraced loop or if would end the hash early: the case's own break; is followed by the next
        # case, default or the switch's closing brace.
        unbraced = ("void f() {\n\tswitch (x) {\n\tcase 1: while (a) if (b) break; y(); break;\n\tcase 2: break;\n"
                    "\t}\n}\n")
        with self.assertRaises(startup_guard.GuardError):
            startup_guard.function_text(unbraced, "f:case 1")
        self.assertEqual(startup_guard.function_text(unbraced, "f:case 2"), "\tcase 2: break;")
        last = "void f() {\n\tswitch (x) {\n\tcase 1: y(); break; // done\n\t/* end */ default: break;\n\t}\n}\n"
        self.assertEqual(startup_guard.function_text(last, "f:case 1"), "\tcase 1: y(); break;")
        self.assertEqual(startup_guard.function_text(last, "f:case 1").count("break"), 1)

    def test_an_edit_inside_any_hashed_branch_fails(self):
        """Each branch of a copy is hashed on its own: an edit in one fails (#250's review: timerTickFraction)."""
        with tempfile.TemporaryDirectory() as d:
            firmware, stored = Path(d) / "fw", Path(d) / "copy_hashes.json"
            (firmware / "src").mkdir(parents=True)
            (firmware / "src/song.cpp").write_text(SONG_CPP)
            follows = [("src/song.cpp", f"Song::readFromFile:{t}")
                       for t in ("case 0x65766572", "songCompressor", "timerTickFraction")]
            copy = {"host": "my/fx.cpp", "hashes": str(stored), "follows": follows}
            args = ["--copy", "test", "--firmware-dir", str(firmware)]
            edits = {"timerTickFraction": ("(uint64_t)(uint32_t)reader", "(uint64_t)reader"),
                     "case 0x65766572": ("reader.exitTag(nullptr, true);", "reader.exitTag(nullptr, false);")}
            with unittest.mock.patch.dict(startup_guard.COPIES, {"test": copy}):
                self.assertEqual(startup_guard.main(args + ["--update"]), 0)
                for branch, (old, new) in edits.items():
                    with self.subTest(branch=branch):
                        (firmware / "src/song.cpp").write_text(SONG_CPP.replace(old, new))
                        err = io.StringIO()
                        with contextlib.redirect_stderr(err):
                            self.assertEqual(startup_guard.main(args), 1)
                        self.assertIn(f"Song::readFromFile:{branch} (src/song.cpp) changed", err.getvalue())

    def test_a_copy_fails_on_edited_text_and_update_stores_new_hashes(self):
        with tempfile.TemporaryDirectory() as d:
            firmware, stored = Path(d) / "fw", Path(d) / "copy_hashes.json"
            (firmware / "src").mkdir(parents=True)
            (firmware / "src/song.cpp").write_text(SONG_CPP)
            (firmware / "src/deluge.cpp").write_text(DELUGE_CPP)
            copy = {"host": "my/fx.cpp (readReverb)", "hashes": str(stored), "note": "branches only",
                    "follows": [("src/song.cpp", "Song::readFromFile:reverb"), ("src/deluge.cpp", "other")]}
            args = ["--copy", "test", "--firmware-dir", str(firmware)]
            with unittest.mock.patch.dict(startup_guard.COPIES, {"test": copy}):
                self.assertEqual(startup_guard.main(args), 1)  # no hashes yet
                self.assertEqual(startup_guard.main(args + ["--update"]), 0)
                saved = json.loads(stored.read_text())
                self.assertEqual(set(saved), {"Song::readFromFile:reverb", "other", "checked_at_firmware", "note"})
                self.assertEqual(saved["note"], "branches only")
                self.assertEqual(startup_guard.main(args), 0)
                # A change outside the branch doesn't count; one inside it does, and the message says what to run.
                (firmware / "src/song.cpp").write_text(SONG_CPP.replace("xScroll = 1;", "xScroll = 2;"))
                self.assertEqual(startup_guard.main(args), 0)
                (firmware / "src/song.cpp").write_text(SONG_CPP.replace("/ 2147483648u", "/ 2147483647u"))
                err = io.StringIO()
                with contextlib.redirect_stderr(err):
                    self.assertEqual(startup_guard.main(args), 1)
                self.assertIn("Song::readFromFile:reverb (src/song.cpp) changed", err.getvalue())
                self.assertIn("my/fx.cpp (readReverb)", err.getvalue())
                self.assertIn("tools/startup_guard.py --copy test --update", err.getvalue())
                self.assertEqual(startup_guard.main(args + ["--update"]), 0)
                self.assertEqual(startup_guard.main(args), 0)
                self.assertNotEqual(json.loads(stored.read_text())["Song::readFromFile:reverb"],
                                    saved["Song::readFromFile:reverb"])

    def test_every_copy_has_a_hashes_file_and_names_its_host(self):
        for name, copy in startup_guard.COPIES.items():
            with self.subTest(copy=name):
                self.assertTrue((ROOT / copy["hashes"]).exists())
                self.assertTrue((ROOT / copy["host"].split(" ")[0]).exists(), copy["host"])
                stored = json.loads((ROOT / copy["hashes"]).read_text())
                self.assertEqual(set(stored) - {"checked_at_firmware", "note"}, {f for _, f in copy["follows"]})
                self.assertEqual(stored.get("note"), copy.get("note"))


if __name__ == "__main__":
    unittest.main()
