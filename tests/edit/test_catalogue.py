"""The catalogue's C++ table (E40, spec-v2 §4.1): test_catalogue includes engine/edit/catalogue.g.inc, is linked
against the firmware (every param ID, menu-item global and class exists), and prints its table, which must be the
committed catalogue's.

    DELUGE_ENGINE_BUILD=build/release python3 -m unittest tests/edit/test_catalogue.py
"""

import json
import subprocess
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))  # run as a script too: `tests` and `tools` import from the repo root
from tests.helpers import build_dir  # noqa: E402

TIMEOUT_S = 60


class CatalogueTable(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        r = subprocess.run([str(build_dir() / "test_catalogue")], capture_output=True, text=True, timeout=TIMEOUT_S)
        cls.returncode, cls.output = r.returncode, r.stdout + r.stderr
        cls.rows = [line.split("\t") for line in r.stdout.splitlines() if "\t" in line]
        cls.catalogue = json.loads((ROOT / "catalogue/sound-menu.json").read_text())

    def test_the_table_links_and_checks_out(self):
        self.assertEqual(self.returncode, 0, self.output)

    def test_the_table_has_every_setting_with_its_route(self):
        table = {row[1]: row[0] for row in self.rows if row[0] != "destination"}
        expected = {e["name"]: e["route"] for e in self.catalogue["settings"]}
        self.assertEqual(table, expected)

    def test_param_ids_are_the_firmwares(self):
        index = {p["id"]: p["index"] for p in self.catalogue["patched_params"]}
        settings = {e["name"]: e for e in self.catalogue["settings"]}
        for kind, name, param, *_ in (row for row in self.rows if row[0] == "patched"):
            self.assertEqual(int(param), index[settings[name]["param"]], name)
        destinations = sorted((row[1], int(row[2])) for row in self.rows if row[0] == "destination")
        expected = sorted((d["name"], index[t["param"]]) for d in self.catalogue["cable_destinations"]
                          for t in d["targets"])
        self.assertEqual(destinations, expected)

    def test_param_and_cable_row_ranges_are_the_catalogues(self):
        # The Engine clamps an edit's value to these (spec-v2 §5.4).
        table = {row[1]: [int(row[4]), int(row[5])] for row in self.rows
                 if row[0] in ("patched", "unpatched", "cable")}
        expected = {e["name"]: e["range"] for e in self.catalogue["settings"]
                    if e["route"] in ("patched", "unpatched", "cable")}
        self.assertEqual(table, expected)

    def test_read_only_settings(self):
        read_only = sorted(row[1] for row in self.rows if row[0] != "destination" and row[3] == "1")
        self.assertEqual(read_only, sorted(e["name"] for e in self.catalogue["settings"] if e["read_only"]))


if __name__ == "__main__":
    unittest.main()
