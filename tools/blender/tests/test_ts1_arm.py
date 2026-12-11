"""The TS1 actuator arm and the J1 pose (table.py): the arm slides on +Z, rides the table roller, and in
``jam_ts1`` rises by the roller's lift until its stem top meets the switch plunger. Reads the committed
pinsetter build record; runs in the venv (no Blender needed).

    .venv/bin/python -m unittest discover -s tools/blender/tests -v
"""

from __future__ import annotations

import math
import sys
import unittest
from pathlib import Path
from typing import Any

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))

from bslib import registry as reg  # noqa: E402

ARM = "table.ts1_actuator_arm"
SHAFT = "table.swing_shaft"
VERB = "jam_ts1"


def at(keys: list[list[float]], frame: float) -> float:
    """Linear interpolation of an action's keys."""
    for (f0, v0), (f1, v1) in zip(keys, keys[1:]):
        if f0 <= frame <= f1:
            return v0 + (v1 - v0) * (frame - f0) / (f1 - f0)
    raise ValueError(f"frame {frame} is outside the keys")


class Ts1ArmTests(unittest.TestCase):
    rec: dict[str, Any]
    registry: dict[str, Any]

    @classmethod
    def setUpClass(cls) -> None:
        cls.rec = reg.load_json(reg.BUILD_RECORDS_DIR / "pinsetter.json")
        cls.registry = reg.load_registry()

    def lift(self, deg: float) -> float:
        p = self.rec["pivots"][ARM]
        return p["hypot_m"] * math.sin(math.radians(deg - p["below_deg"])) - p["roller_z_m"]

    def test_arm_is_a_frame_child_sliding_on_z(self) -> None:
        self.assertTrue(self.registry[ARM]["movable"])
        self.assertEqual(self.rec["objects"][ARM]["parent"], "table.assembly")
        # on the frame, not on the moving table (the carriage table.assembly__pivot)
        side = reg.load_json(reg.REPO_ROOT / "assets/models/pinsetter.components.json")
        paths = [n["path"] for n in side["nodes"] if n.get("name") == ARM]
        self.assertEqual(paths, ["pinsetter.assembly/table.assembly/table.ts1_actuator_arm"])
        for anim in side["animations"]:
            if anim["name"] == f"{ARM}__{VERB}":
                self.assertTrue(all("table.assembly__pivot" not in t for t in anim["target_paths"]))
        p = self.rec["pivots"][ARM]
        self.assertEqual((p["motion"], p["axis_vector"]), ("linear", [0.0, 0.0, 1.0]))
        self.assertEqual((p["driven_by"], p["rides"], p["makes"]),
                         ("table.ts1_mechanism", "table.ts1_mechanism", "table.switch_ts1"))
        self.assertAlmostEqual(p["travel"]["min"], -0.020)
        self.assertAlmostEqual(p["travel"]["max"], p["makes_switch_at_m"], places=6)

    def test_lift_formula_is_zero_at_home_and_makes_the_switch_at_the_jam_angle(self) -> None:
        p = self.rec["pivots"][ARM]
        self.assertAlmostEqual(self.lift(0.0), 0.0, places=5)
        self.assertAlmostEqual(self.lift(p["jam_deg"]), p["makes_switch_at_m"], places=5)

    def test_stem_top_meets_the_contact_point_at_the_switch_lift(self) -> None:
        p = self.rec["pivots"][ARM]
        lo, hi = self.rec["objects"][ARM]["bounds"]["min"], self.rec["objects"][ARM]["bounds"]["max"]
        cx, cy, cz = p["contact_point"]
        self.assertAlmostEqual(hi[2] + p["makes_switch_at_m"], cz, places=5)
        self.assertTrue(lo[0] <= cx <= hi[0] and lo[1] <= cy <= hi[1], "contact point is not over the arm")
        sw = self.rec["objects"]["table.switch_ts1"]["bounds"]
        self.assertTrue(all(sw["min"][i] <= p["contact_point"][i] <= sw["max"][i] for i in range(3)),
                        "contact point is not on the switch")

    def test_jam_actions_share_a_clock_and_follow_the_roller(self) -> None:
        shaft = self.rec["animations"][f"{SHAFT}__{VERB}"]["keys"]
        arm = self.rec["animations"][f"{ARM}__{VERB}"]["keys"]
        self.assertEqual((shaft[0][0], shaft[-1][0]), (arm[0][0], arm[-1][0]))
        p = self.rec["pivots"][ARM]
        self.assertAlmostEqual(max(v for _, v in shaft), p["jam_deg"])
        for frame, z in arm:
            self.assertAlmostEqual(z, self.lift(at(shaft, frame)), places=5, msg=f"frame {frame}")
        for i in range(1, 1 + 10 * int(arm[-1][0] - arm[0][0])):  # between keys, too
            frame = arm[0][0] + i / 10
            self.assertLess(abs(at(arm, frame) - self.lift(at(shaft, frame))), 1e-5, f"frame {frame}")

    def test_arm_has_no_stroke_actions(self) -> None:
        own = sorted(n for n in self.rec["animations"] if n.startswith(f"{ARM}__"))
        self.assertEqual(own, [f"{ARM}__{VERB}"])

    def test_springs_are_fixed_below_and_stretch_as_the_arm_rises(self) -> None:
        # Kyle's decision (2026-12-11, gameplay_assumption): the springs bias the arm down toward the roller, so
        # their fixed ends are the lower ones and they lengthen as the roller lifts the arm.
        p = self.rec["pivots"][ARM]
        self.assertEqual(p["spring_fixed_end"], "lower")
        home, jam = p["spring_length_home_jam_m"]
        self.assertGreater(jam, home)
        self.assertEqual(len(p["spring_ends"]), 2)
        lo, hi = self.rec["objects"][ARM]["bounds"]["min"], self.rec["objects"][ARM]["bounds"]["max"]
        for lower, upper in p["spring_ends"]:
            self.assertLess(lower[2], upper[2])
            self.assertAlmostEqual(math.dist(lower, upper), home, places=3)
            moved = [upper[0], upper[1], upper[2] + p["makes_switch_at_m"]]
            self.assertAlmostEqual(math.dist(lower, moved), jam, places=3)
            self.assertTrue(lo[2] <= upper[2] <= hi[2], "the upper end is not on the arm")
            self.assertLess(lower[2], upper[2] - p["makes_switch_at_m"] - 0.020, "anchor not below the arm's travel")

    def test_build_config_values_are_recorded(self) -> None:
        p = self.rec["pivots"][ARM]
        self.assertEqual(p["follow_down_m"], 0.0)  # TS1_ARM_FOLLOW: only 0.0 builds
        self.assertIn(p["machine_series"], ("GS-X", "GS-10-GS-98"))

if __name__ == "__main__":
    unittest.main()
