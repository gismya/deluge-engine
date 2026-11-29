"""The smoke Parity tier in CI (spec §9.1, §11): every pack/ synth's Engine renders, at both host window sizes,
against the metric References stored in parity/references/pack/ (numbers only; no delugemu). CC0 content only.
It fails when a preset does worse than when its Reference was stored; one that failed then stays failed in the
report (listed for E7), at its tolerance.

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
TIMEOUT_S = 1500  # 26 synths, two Engine renders and three analyses each; the ASan build is the slow one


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
            rank = {"pass": 0, "listen": 1, "fail": 2, "not run": 3}
            self.assertFalse([p["preset"] for p in judged if rank[p["status"]] > rank[p["stored_status"]]],
                             "no preset does worse than when its Reference was stored")


if __name__ == "__main__":
    unittest.main()
