"""Cross-check the GS diagnostic matrix against data, implementation and tests."""
from __future__ import annotations

import csv
import json
import re
import unittest
from pathlib import Path
from typing import Any


ROOT = Path(__file__).resolve().parents[2]


def read_data(name: str) -> dict[str, Any]:
    data = json.loads((ROOT / "data" / name).read_text(encoding="utf-8"))
    if not isinstance(data, dict):
        raise ValueError(f"Expected JSON object in {name}")
    return data


with (ROOT / "docs/GS_TRACEABILITY.csv").open(encoding="utf-8", newline="") as file:
    ROWS = list(csv.DictReader(file))
CODES = {item["code"]: item for item in read_data("error_codes/error_codes.json")["codes"]}


class TestTraceability(unittest.TestCase):
    def test_registry_power_display_and_reference_are_separate(self) -> None:
        kinds = {item["code"]: item["kind"] for item in ROWS}
        self.assertEqual(len(kinds), len(ROWS), "duplicate indication")
        self.assertEqual(kinds, {**dict.fromkeys(CODES, "fault"), "PF": "display", "IL": "reference"})
        displays = {s.get("display_code") for s in read_data("machine_states.json")["states"]}
        self.assertIn("PF", displays)
        self.assertNotIn("IL", displays)

    def test_evidence_and_procedures(self) -> None:
        components = {c["id"] for c in read_data("components/components.json")["components"]}
        for row in ROWS:
            code = row["code"]
            with self.subTest(code=code):
                self.assertNotIn(None, row, "unexpected CSV column")
                self.assertTrue(all(row.values()))
                inputs = row["inputs"].split()
                self.assertFalse(set(inputs) - components)
                self.assertIn("6-5", row["service_dec2017"].split())
                self.assertIn("46", row["ce_aug2019"].split())
                if code not in CODES:
                    self.assertEqual(row["troubleshooting_undated"], "absent")
                    continue
                entry = CODES[code]
                page = entry["source"]["page"]
                self.assertIn(page, row["troubleshooting_undated"].split())
                self.assertIn(page, row["service_dec2017"].split())
                # The cause tables occupy printed 6-8 through 6-12 in both
                # service sources and 48 through 52 in the CE guide.
                self.assertIn(str(40 + int(page.split("-")[1])), row["ce_aug2019"].split())
                procedure = read_data(f"repair_procedures/{code}.json")
                self.assertEqual(procedure["code"], code)
                self.assertTrue(procedure["procedures"])
                for condition in entry["sensor_conditions"]:
                    for check in condition.get("any", [condition]):
                        self.assertIn(check["component_id"], inputs)
                if code == "EJ":
                    self.assertIn("elevator.switch_ec", inputs)
                if "60" <= code <= "76":
                    self.assertIn(entry["sensor_conditions"][0]["value"], row["trigger"].split())
                elif "90" <= code <= "95":
                    # Table 6-2 uses different column orders in the two editions.
                    by_input = {c["component_id"]: c["value"] for c in entry["sensor_conditions"]}
                    self.assertEqual(inputs, ["table.switch_a", "sweep.switch_g",
                                              "sweep.switch_sm", "table.switch_st"])
                    self.assertEqual(row["trigger"], "A G SM ST = " + " ".join(by_input[i] for i in inputs))

    def test_manual_watchdog_intervals_are_distinct_from_training_delays(self) -> None:
        deadlines = {f"{spot:02}": 90 for spot in range(1, 11)}
        deadlines.update(EL=5, EJ=6)
        for row in ROWS:
            code = row["code"]
            if code in deadlines:
                self.assertTrue(row["documented_timing"].startswith(f"{deadlines[code]} s "), code)
            if "50" <= code <= "59":
                self.assertIn("no numeric delay", row["documented_timing"], code)

    def test_controller_and_behavior_test_references(self) -> None:
        targets = {"native": "native/src", "godot": "godot/scripts/core", "core_test": "godot/tests/core"}
        for row in ROWS:
            for column, directory in targets.items():
                for ref in row[column].split():
                    with self.subTest(code=row["code"], target=ref):
                        if column == "native" and row["code"] == "IL":
                            self.assertEqual(ref, "none")
                            continue
                        path, name = ref.split("#")
                        if column == "core_test":
                            self.assertTrue(name.startswith("test_"))
                        source = (ROOT / directory / path).read_text(encoding="utf-8")
                        keyword = "fn" if column == "native" else "func"
                        pattern = rf"(?m)^\s*(?:pub |static )?{keyword} {re.escape(name)}\("
                        self.assertIsNotNone(re.search(pattern, source), ref)
