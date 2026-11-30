"""The smoke Parity tier in CI (spec §9.1, §11): every pack/ synth's Engine renders, at both host window sizes,
against the metric References stored in parity/references/pack/ (numbers only; no delugemu). CC0 content only.
It fails on a regression: a preset that does worse than when its Reference was stored, a metric over tolerance that
parity/known-failures.json doesn't name for it, or a named one now larger than listed. A known failure stays failed
in the report (listed for E7), at its tolerance.

    DELUGE_ENGINE_BUILD=build/release python3 -m unittest tests/smoke/test_parity_smoke.py
"""

import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
# 26 synths, two Engine renders and three analyses each: the whole tests/smoke folder took 107 s on CI's ASan build. Under tools/check.py's
# Under tools/check.py's TEST_TIMEOUT_S (900 s) for that folder, so this test's own timeout fires first.
TIMEOUT_S = 600


def engine_binary():
    return Path(os.environ.get("DELUGE_ENGINE_BUILD", ROOT / "build" / "release")) / "deluge-engine"


class ParitySmokeTierTest(unittest.TestCase):
    def test_every_pack_synth_against_its_stored_reference(self):
        with tempfile.TemporaryDirectory(prefix="deluge-e6-smoke-") as tmp:
            r = subprocess.run([sys.executable, "-m", "tools.parity", "smoke", "--engine", str(engine_binary()),
                                "--out", tmp, "--card-cache", str(Path(tmp) / "cards")],
                               cwd=ROOT, capture_output=True, text=True, timeout=TIMEOUT_S)
            report = Path(tmp, "report.md").read_text() if Path(tmp, "report.md").exists() else "(no report)"
            sys.stderr.write(report)
            self.assertEqual(r.returncode, 0, r.stdout[-4000:] + r.stderr[-4000:])
            results = json.loads(Path(tmp, "results.json").read_text())["presets"]
            stored = sorted(ROOT.glob("parity/references/pack/*.json"))
            judged = [p for p in results if not p["excluded"]]
            self.assertEqual(len(judged), len(stored), "every pack/ synth it can judge has a stored Reference")
            self.assertFalse([p["preset"] for p in judged if p["status"] == "not run"])
            known = json.loads((ROOT / "parity" / "known-failures.json").read_text())["presets"]
            tol = json.loads((ROOT / "parity" / "known-failures.json").read_text())["tolerances"]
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
            self.assertFalse(worse, "no preset does worse than stored, and no metric is over tolerance unless "
                                    "known-failures.json lists it at that value or more")

if __name__ == "__main__":
    unittest.main()
