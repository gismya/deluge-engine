"""The smoke Parity tier in CI (spec §9.1, §11): every pack/ synth's Engine renders, at both host window sizes,
against the metric References stored in parity/references/pack/ (numbers only; no delugemu), the DX7 test card's
(tests/fixtures/dx7-card, E20) against parity/references/dx7/, the pack/ synths with a reverb or delay send with
a 4 s tail (song FX, E18) against parity/references/songfx/, the same send synths under the CC0 fixture FX song
(E37, #132) against parity/references/songfx-fx/, and the saved card's edited, saved pack/ synth (E46) and one roll
per Starting-sound template (E50, tests/fixtures/saved-card) against parity/references/saved/. CC0 content only.
It fails on a regression: a preset that does worse than when its Reference was stored, a metric over tolerance that
parity/known-failures.json doesn't name for it, or a named one now larger than listed. A known failure stays failed
in the report (listed for E7), at its tolerance.

    DELUGE_ENGINE_BUILD=build/release python3 -m unittest tests/smoke/test_parity_smoke.py
"""

import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))  # run as a script too: `tests` and `tools` import from the repo root
from tests.helpers import build_dir  # noqa: E402

# 26 pack/ synths and 6 DX7 synths, two Engine renders and three analyses each: the whole tests/smoke folder took
# 107 s on CI's ASan build before the DX7 synths (44 s for this test on a local release build with them). The song
# FX set adds 7 pack/ synths at 11.5 s of audio each.
# Under tools/check.py's TEST_TIMEOUT_S (900 s) for that folder, so this test's own timeout fires first.
TIMEOUT_S = 600


def engine_binary():
    return build_dir() / "deluge-engine"


class ParitySmokeTierTest(unittest.TestCase):
    def test_every_stored_synth_against_its_reference(self):
        with tempfile.TemporaryDirectory(prefix="deluge-e6-smoke-") as tmp:
            r = subprocess.run([sys.executable, "-m", "tools.parity", "smoke", "--engine", str(engine_binary()),
                                "--out", tmp, "--card-cache", str(Path(tmp) / "cards")],
                               cwd=ROOT, capture_output=True, text=True, timeout=TIMEOUT_S)
            for report in (Path(tmp, "report.md"), Path(tmp, "dx7", "report.md"), Path(tmp, "saved", "report.md"),
                           Path(tmp, "songfx", "report.md"), Path(tmp, "songfx-fx", "report.md")):
                sys.stderr.write(report.read_text() if report.exists() else f"(no {report.relative_to(tmp)})\n")
            self.assertEqual(r.returncode, 0, r.stdout[-4000:] + r.stderr[-4000:])
            for out, refs, known_file in ((Path(tmp), "pack", "known-failures.json"),
                                          (Path(tmp, "dx7"), "dx7", "dx7-known-failures.json"),
                                          (Path(tmp, "saved"), "saved", "saved-known-failures.json"),
                                          (Path(tmp, "songfx"), "songfx", "songfx-known-failures.json"),
                                          (Path(tmp, "songfx-fx"), "songfx-fx", "songfx-fx-known-failures.json")):
                with self.subTest(refs):
                    self.check_set(out, refs, known_file)

    def check_set(self, out, refs, known_file):
        results = json.loads(Path(out, "results.json").read_text())["presets"]
        stored = sorted(p for p in ROOT.glob(f"parity/references/{refs}/*.json"))
        judged = [p for p in results if not p["excluded"]]
        self.assertEqual(len(judged), len(stored), f"every {refs} synth it can judge has a stored Reference")
        self.assertFalse([p["preset"] for p in judged if p["status"] == "not run"])
        known = json.loads((ROOT / "parity" / known_file).read_text())["presets"]
        tol = json.loads((ROOT / "parity" / known_file).read_text())["tolerances"]
        rank = {"pass": 0, "listen": 1, "fail": 2, "not run": 3}
        worse = []
        for p in judged:
            limits = known.get(p["preset"], {}).get("over", {})
            if p["preset"] not in known and rank[p["status"]] > rank[p["stored_status"]]:
                worse.append((p["preset"], p["stored_status"], p["status"]))
            for m, v in (p["engine"] or {}).items():
                v = float("inf") if v == "inf" else v
                if v is None or v <= tol[m]:
                    continue
                limit = limits.get(m)
                limit = float("inf") if limit == "inf" else limit
                if limit is None or float(f"{v:.4g}") > limit:
                    worse.append((p["preset"], m, v, limit))
        self.assertFalse(worse, f"no {refs} preset does worse than stored, and no metric is over tolerance unless "
                                f"{known_file} lists it at that value or more")


if __name__ == "__main__":
    unittest.main()
