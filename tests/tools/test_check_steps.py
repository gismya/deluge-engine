"""check.py's own logic (T1 #209): finding the test folders, choosing steps for `--changed`, and running steps and
test folders side by side without breaking their order or the machine's limits."""

import os
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))
import check  # noqa: E402


def make_tests_dir(tmp, layout):
    """layout: folder -> file names, each made empty."""
    base = Path(tmp) / "tests"
    for folder, files in layout.items():
        (base / folder).mkdir(parents=True)
        for f in files:
            (base / folder / f).write_text("")
    return base


class DiscoveryTests(unittest.TestCase):
    def test_every_folder_with_a_test_file_is_found(self):
        with tempfile.TemporaryDirectory() as tmp:
            base = make_tests_dir(tmp, {
                "core": ["__init__.py", "test_engine.py"],
                "fixtures": ["card.XML"],
                "newarea": ["__init__.py", "test_new.py", "helper.py"],
                "__pycache__": ["test_x.cpython-315.pyc"],
                "tools": ["__init__.py", "test_tool.py"],
                "protocol": ["__init__.py", "test_protocol.py"],
                "pump": ["__init__.py", "test_pump.py"],
            })
            folders = {f.name: f for f in check.test_folders(base)}
        self.assertEqual(sorted(folders), ["core", "newarea", "protocol", "pump", "tools"])
        # A new folder needs no entry: it is an Engine suite folder under check.py's Python.
        self.assertEqual(folders["newarea"], check.TestFolder("newarea", "engine", "plain"))
        self.assertFalse(folders["newarea"].alone)
        self.assertEqual(folders["tools"].step, "guards")
        self.assertEqual(folders["tools"].python, "proto")
        self.assertTrue(folders["tools"].split)
        self.assertFalse(folders["newarea"].split)
        self.assertEqual(folders["protocol"].python, "proto")
        # Their tests assert realtime playback (no underrun, no silent second), and make or take CoreMIDI sources.
        self.assertTrue(folders["pump"].alone)
        self.assertTrue(folders["protocol"].alone)

    def test_a_test_folder_without_init_is_refused(self):
        # unittest's discover -t . can't import a folder that isn't a package: its tests would never run.
        with tempfile.TemporaryDirectory() as tmp:
            base = make_tests_dir(tmp, {"newarea": ["test_new.py"]})
            with self.assertRaises(check.StepFailed) as cm:
                check.test_folders(base)
        self.assertIn("newarea", str(cm.exception))
        self.assertIn("__init__.py", str(cm.exception))

    def test_every_special_folder_names_a_known_rule(self):
        for name, rules in check.SPECIAL_FOLDERS.items():
            self.assertLessEqual(set(rules), {"step", "python", "alone", "split"}, name)
            self.assertIn(rules.get("step", "engine"), {"engine", "guards"}, name)
            self.assertIn(rules.get("python", "plain"), {"plain", "proto"}, name)

    def test_the_repo_suite_is_every_folder_that_ran_before(self):
        # The folders the hand-written list ran (T1 #209: the same tests as before). A folder added later joins
        # without an edit here or in check.py.
        engine = {f.name for f in check.test_folders() if f.step == "engine"}
        self.assertLessEqual({"platform", "storage", "core", "smoke", "protocol", "pump", "setup", "piece", "edit",
                              "send"}, engine)
        self.assertEqual([f.name for f in check.test_folders() if f.step == "guards"], ["tools"])


class ChangedTests(unittest.TestCase):
    def steps(self, *paths):
        steps, _reasons = check.changed_steps(list(paths))
        return steps

    def test_gui_only_runs_gui(self):
        self.assertEqual(self.steps("gui/lib/main.dart", "gui/test/x_test.dart"), ["guards", "gui"])

    def test_the_gui_integration_test_runs_gui_e2e_with_its_release_engine(self):
        self.assertEqual(self.steps("gui/integration_test/app_test.dart"), ["guards", "gui", "release", "gui-e2e"])

    def test_docs_only_runs_guards(self):
        self.assertEqual(self.steps("docs/spec-v2.md", "AGENTS.md", "GLOSSARY.md", "README.md"), ["guards"])

    def test_python_tools_run_guards(self):
        self.assertEqual(self.steps("tools/gen_proto.py", "tests/tools/test_gen_proto.py"), ["guards"])

    def test_a_tool_an_engine_suite_imports_runs_asan_too(self):
        self.assertEqual(self.steps("tools/engine_client.py"), ["guards", "asan"])

    def test_parity_tools_and_references_run_piece_parity(self):
        self.assertEqual(self.steps("tools/parity/piece.py"), ["guards", "asan", "piece-parity"])
        self.assertEqual(self.steps("parity/references/pieces/pack-techno-dub-s7.json"),
                         ["guards", "asan", "piece-parity"])

    def test_engine_cpp_runs_guards_and_asan(self):
        self.assertEqual(self.steps("engine/core/engine.cpp"), ["guards", "asan"])
        self.assertEqual(self.steps("CMakeLists.txt"), ["guards", "asan"])
        self.assertEqual(self.steps("tests/send/test_send.py"), ["guards", "asan"])

    def test_the_protocol_runs_every_side_that_generates_from_it(self):
        self.assertEqual(self.steps("proto/deluge_engine.proto"), ["guards", "gui", "asan"])

    def test_steps_add_up_in_check_order(self):
        self.assertEqual(self.steps("gui/lib/main.dart", "engine/core/engine.cpp", "docs/x.md"),
                         ["guards", "gui", "asan"])

    def test_anything_unclear_runs_everything(self):
        for path in ("firmware", ".github/workflows/ci.yml", "tools/check.py", "somewhere/new.txt"):
            self.assertEqual(self.steps("docs/x.md", path), list(check.STEPS), path)

    def test_a_tools_data_file_runs_asan(self):
        # tools/requirements.txt and other non-Python files: no import to follow, so assume a suite uses them.
        self.assertEqual(self.steps("tools/requirements.txt"), ["guards", "asan"])

    def test_the_catalogue_runs_asan(self):
        # tests/edit reads catalogue/sound-menu.json.
        self.assertEqual(self.steps("catalogue/sound-menu.json"), ["guards", "asan"])

    def test_no_change_runs_guards(self):
        self.assertEqual(self.steps(), ["guards"])

    def test_it_says_why(self):
        steps, reasons = check.changed_steps(["gui/lib/main.dart", "docs/spec.md"])
        text = "\n".join(reasons)
        self.assertIn("gui/lib/main.dart", text)
        self.assertIn("docs/spec.md", text)
        steps, reasons = check.changed_steps(["somewhere/new.txt"])
        self.assertIn("somewhere/new.txt", "\n".join(reasons))
        self.assertIn("everything", "\n".join(reasons))


class ToolUseTests(unittest.TestCase):
    """How a suite file can use a tool: every form counts, a mention in prose doesn't."""

    def used(self, text):
        return check.tools_used_in(text, {"engine_client", "parity", "cc0_card", "proto_env"})

    def test_imports(self):
        self.assertEqual(self.used("import engine_client\n"), {"engine_client"})
        self.assertEqual(self.used("from tools.parity import dsp\n"), {"parity"})
        self.assertEqual(self.used("    import tools.cc0_card as cc0\n"), {"cc0_card"})

    def test_from_tools_import(self):
        self.assertEqual(self.used("from tools import engine_client, cc0_card\n"), {"engine_client", "cc0_card"})
        self.assertEqual(self.used("from tools import (\n    engine_client,\n    parity,\n)\n"),
                         {"engine_client", "parity"})

    def test_run_as_a_module_or_a_path(self):
        self.assertEqual(self.used('cmd = [sys.executable, "-m", "tools.parity", "pieces"]\n'), {"parity"})
        self.assertEqual(self.used("subprocess.run('python3 -m tools.cc0_card x', shell=True)\n"), {"cc0_card"})
        self.assertEqual(self.used('ROOT / "tools/proto_env.py"\n'), {"proto_env"})

    def test_prose_doesnt_count(self):
        self.assertEqual(self.used('"""Like tools/check.py, see engine_client for the reader."""\n'), set())


def git(root, *args):
    subprocess.run(["git", "-C", str(root), *args], check=True, capture_output=True,
                   env={**os.environ, "GIT_AUTHOR_NAME": "t", "GIT_AUTHOR_EMAIL": "t@example.invalid",
                        "GIT_COMMITTER_NAME": "t", "GIT_COMMITTER_EMAIL": "t@example.invalid"})


class ChangedPathsTests(unittest.TestCase):
    """--changed must fail safe: the old side of a rename counts as changed."""

    def repo(self, tmp):
        root = Path(tmp)
        git(root, "init", "-q", "-b", "main")
        (root / "engine/cli").mkdir(parents=True)
        (root / "engine/cli/audio_cmd.cpp").write_text("int main() { return 0; }\n" * 20)
        git(root, "add", "-A")
        git(root, "commit", "-qm", "base")
        git(root, "tag", "base")
        (root / "docs").mkdir()
        git(root, "mv", "engine/cli/audio_cmd.cpp", "docs/moved.cpp.txt")
        return root

    def test_a_committed_rename_counts_both_paths(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = self.repo(tmp)
            git(root, "commit", "-qm", "move")
            paths = check.changed_paths("base", root)
        self.assertEqual(paths, ["docs/moved.cpp.txt", "engine/cli/audio_cmd.cpp"])
        self.assertIn("asan", check.changed_steps(paths)[0])

    def test_an_uncommitted_rename_counts_both_paths(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = self.repo(tmp)
            paths = check.changed_paths("base", root)
        self.assertEqual(paths, ["docs/moved.cpp.txt", "engine/cli/audio_cmd.cpp"])

    def test_another_firmware_checkout_runs_everything(self):
        # Like a pin change: any Engine build, test or Parity result may differ.
        with tempfile.TemporaryDirectory() as tmp:
            root = self.repo(tmp)
            git(root, "commit", "-qm", "move")
            paths, steps, reasons = check.select_changed("base", firmware_dir="/elsewhere/firmware", root=root)
        self.assertEqual(steps, list(check.STEPS))
        self.assertTrue(any("--firmware-dir" in r for r in reasons), reasons)
        with tempfile.TemporaryDirectory() as tmp:
            root = self.repo(tmp)
            paths, steps, reasons = check.select_changed("base", root=root)
        self.assertEqual(steps, ["guards", "asan"])


class OrderTests(unittest.TestCase):
    def test_what_waits_for_what(self):
        everything = list(check.STEPS)
        ready = check.ready_steps(everything, done=set(), started=set())
        self.assertEqual(ready, ["guards", "gui", "asan", "release", "pointer-keys"])
        # gui-e2e puts release's Engine in the app gui builds; piece-parity needs an Engine and shares
        # pointer-keys' build folder.
        started = set(ready)
        self.assertEqual(check.ready_steps(everything, done={"release"}, started=started), [])
        self.assertEqual(check.ready_steps(everything, done={"release", "gui"}, started=started), ["gui-e2e"])
        self.assertEqual(check.ready_steps(everything, done={"asan", "pointer-keys"}, started=started), [])
        self.assertEqual(check.ready_steps(everything, done={"asan", "pointer-keys", "release"}, started=started),
                         ["piece-parity"])

    def test_a_step_waits_only_for_the_steps_chosen(self):
        self.assertEqual(check.ready_steps(["release", "gui-e2e"], done={"release"}, started={"release"}),
                         ["gui-e2e"])
        self.assertEqual(check.ready_steps(["asan", "piece-parity"], done=set(), started=set()), ["asan"])
        self.assertEqual(check.ready_steps(["piece-parity"], done=set(), started=set()), ["piece-parity"])


class RunStepsTests(unittest.TestCase):
    def test_independent_steps_run_side_by_side(self):
        running, peak, lock = [0], [0], threading.Lock()

        def step():
            with lock:
                running[0] += 1
                peak[0] = max(peak[0], running[0])
            time.sleep(0.2)
            with lock:
                running[0] -= 1

        failures = check.run_steps(["asan", "release"], {"asan": step, "release": step}, quiet=True)
        self.assertEqual(failures, {})
        self.assertEqual(peak[0], 2)

    def test_serial_runs_one_at_a_time_in_order(self):
        order = []
        actions = {s: (lambda s=s: order.append(s)) for s in ("guards", "asan", "release")}
        self.assertEqual(check.run_steps(["guards", "asan", "release"], actions, serial=True, quiet=True), {})
        self.assertEqual(order, ["guards", "asan", "release"])

    def test_a_failure_starts_nothing_new(self):
        started = []
        gate = threading.Event()

        def fail():
            started.append("guards")
            raise check.StepFailed("guards broke")

        def slow():
            started.append("asan")
            gate.wait(5)

        def later():
            started.append("piece-parity")

        actions = {"guards": fail, "asan": slow, "piece-parity": later}
        timer = threading.Timer(0.3, gate.set)
        timer.start()
        failures = check.run_steps(["guards", "asan", "piece-parity"], actions, quiet=True)
        timer.join()
        self.assertEqual(list(failures), ["guards"])
        self.assertIn("guards broke", failures["guards"])
        self.assertNotIn("piece-parity", started)
        self.assertIn("asan", started)  # already running: it finishes


class CommandTests(unittest.TestCase):
    """The unittest command each folder runs: the same arguments as the hand-written list had."""

    def commands(self, suite, folders, verbose=True):
        calls = []
        checker = check.Checker(None, 1, test_jobs=1)
        checker._proto_python = "PROTO"
        real_run, real_logs = check.run, check.LOGS
        check.run = lambda cmd, log, timeout, cwd=check.ROOT, env=None: calls.append((cmd, log))
        # run_test_folders clears a split folder's log folder: never the real one, which the
        # guards step running this test is writing to.
        with tempfile.TemporaryDirectory() as logs:
            check.LOGS = Path(logs)
            try:
                checker.run_test_folders(suite, folders, {}, verbose=verbose)
            finally:
                check.run, check.LOGS = real_run, real_logs
        return sorted((log, cmd) for cmd, log in calls)

    def test_an_engine_folder_runs_discover_verbose(self):
        got = self.commands("asan", [check.TestFolder("core", "engine", "plain", None),
                                     check.TestFolder("protocol", "engine", "proto", alone=True)])
        self.assertEqual(got, [
            ("asan-core.log", [sys.executable, "-m", "unittest", "discover", "-v", "-s", "tests/core", "-t", "."]),
            ("asan-protocol.log", ["PROTO", "-m", "unittest", "discover", "-v", "-s", "tests/protocol", "-t", "."]),
        ])

    def test_a_split_folder_runs_each_module(self):
        got = self.commands("guards", [f for f in check.test_folders() if f.name == "tools"], verbose=False)
        modules = sorted(p.stem for p in (check.TESTS / "tools").glob("test_*.py"))
        self.assertEqual(got, [(f"tool-tests/{m}.log", ["PROTO", "-m", "unittest", f"tests.tools.{m}"])
                               for m in modules])


class BuildLockTests(unittest.TestCase):
    """Builds take turns (asan's and release's share build/_deps), and no build runs beside an alone folder."""

    def checker(self):
        events = []

        class Recorder:
            def __enter__(self):
                events.append("lock")

            def __exit__(self, *exc):
                events.append("unlock")

        checker = check.Checker(None, 1, test_jobs=2)
        checker._proto_python = "PROTO"
        checker.build_lock = Recorder()
        return checker, events

    def fake_run(self, events):
        real_run, real_logs = check.run, check.LOGS
        check.run = lambda cmd, log, timeout, cwd=check.ROOT, env=None: events.append(log)
        logs = tempfile.TemporaryDirectory()
        check.LOGS = Path(logs.name)

        def restore():
            check.run, check.LOGS = real_run, real_logs
            logs.cleanup()
        self.addCleanup(restore)

    def test_an_alone_folder_holds_the_build_lock_and_others_dont(self):
        checker, events = self.checker()
        self.fake_run(events)
        checker.run_test_folders("asan", [check.TestFolder("protocol", "engine", "proto", alone=True)], {})
        self.assertEqual(events, ["lock", "asan-protocol.log", "unlock"])
        events.clear()
        checker.run_test_folders("asan", [check.TestFolder("core", "engine", "plain")], {})
        self.assertEqual(events, ["asan-core.log"])

    def test_a_build_waiting_for_the_lock_doesnt_start_after_a_failure(self):
        checker, events = self.checker()
        self.fake_run(events)
        checker.stop.set()  # another step failed while this one waited for the lock
        with self.assertRaises(check.StepFailed) as cm:
            checker.engine("release", [])
        self.assertEqual(events, ["lock", "unlock"])
        self.assertIn("not built", str(cm.exception))


class UnexpectedErrorTests(unittest.TestCase):
    """A bug in check.py itself (any exception, not only StepFailed) fails the run: it must never pass quietly."""

    def test_a_step_that_raises_fails(self):
        def broken():
            raise FileNotFoundError("no such log folder")

        failures = check.run_steps(["guards"], {"guards": broken}, quiet=True)
        self.assertEqual(list(failures), ["guards"])
        self.assertIn("no such log folder", failures["guards"])

    def test_a_folder_that_raises_fails(self):
        def broken(folder):
            raise FileNotFoundError("no such log folder")

        failures = check.TestPool(jobs=2).run_folders([check.TestFolder("a", "engine", "plain")], broken)
        self.assertEqual(len(failures), 1)
        self.assertIn("no such log folder", failures[0])


class RunFoldersTests(unittest.TestCase):
    def test_folders_left_unstarted_by_a_failure_elsewhere_are_named(self):
        # asan's folders stop starting when release's send fails: asan must not then read as passed.
        stop = threading.Event()
        stop.set()
        pool = check.TestPool(jobs=2, stop=stop)
        ran = []
        failures = pool.run_folders([check.TestFolder(n, "engine", "plain") for n in ("a", "b")],
                                    lambda f: ran.append(f.name))
        self.assertEqual(ran, [])
        self.assertEqual(len(failures), 1)
        self.assertIn("not run", failures[0])
        self.assertIn("tests/a", failures[0])
        self.assertIn("tests/b", failures[0])

    def record(self, seconds=0.15):
        """run_one that records, for each folder, which folders ran beside it, and the most at once."""
        lock = threading.Lock()
        running, beside, peak = set(), {}, [0]

        def run_one(folder):
            with lock:
                key = f"{folder.name}#{len(beside)}"
                running.add(key)
                peak[0] = max(peak[0], len(running))
                beside[key] = set(running)
            time.sleep(seconds)
            with lock:
                running.discard(key)
                for other in running:
                    beside[other].add(key)
                beside[key] |= running

        return run_one, beside, peak

    def test_slots_hold_and_an_alone_folder_runs_with_nothing_beside_it(self):
        folders = [check.TestFolder("pump", "engine", "plain", alone=True)] + \
                  [check.TestFolder(n, "engine", "plain") for n in "abcd"] + \
                  [check.TestFolder("protocol", "engine", "plain", alone=True)]
        run_one, beside, peak = self.record()
        failures = check.TestPool(jobs=3).run_folders(folders, run_one)
        self.assertEqual(failures, [])
        self.assertEqual(len(beside), 6)
        self.assertEqual(peak[0], 3)
        for key, seen in beside.items():
            if key.startswith(("pump", "protocol")):
                self.assertEqual(seen, {key}, f"{key} ran beside {seen - {key}}")

    def test_two_suites_share_the_slots_and_an_alone_folder_waits_for_both(self):
        # asan's protocol must not run beside release's folders either, nor release's own protocol.
        pool = check.TestPool(jobs=2)
        run_one, beside, peak = self.record()
        folders = [check.TestFolder(n, "engine", "plain") for n in "ab"] + \
                  [check.TestFolder("protocol", "engine", "plain", alone=True)] + \
                  [check.TestFolder(n, "engine", "plain") for n in "cd"]
        results = []
        threads = [threading.Thread(target=lambda: results.append(pool.run_folders(folders, run_one)))
                   for _ in range(2)]
        for t in threads:
            t.start()
        for t in threads:
            t.join(30)
            self.assertFalse(t.is_alive(), "a suite never finished: an alone folder starved or deadlocked")
        self.assertEqual(results, [[], []])
        self.assertEqual(len(beside), 10)
        self.assertEqual(peak[0], 2)
        for key, seen in beside.items():
            if key.startswith("protocol"):
                self.assertEqual(seen, {key}, f"{key} ran beside {seen - {key}}")

    def test_a_failed_folder_is_reported_and_the_rest_not_started(self):
        pool = check.TestPool(jobs=1)
        ran = []

        def run_one(folder):
            ran.append(folder.name)
            if folder.name == "a":
                raise check.StepFailed("a broke")

        folders = [check.TestFolder(n, "engine", "plain") for n in ("a", "b")]
        failures = pool.run_folders(folders, run_one)
        self.assertEqual(failures[0], "a broke")
        self.assertEqual(len(failures), 2)
        self.assertIn("tests/b", failures[1])
        self.assertEqual(ran, ["a"])


if __name__ == "__main__":
    unittest.main()
