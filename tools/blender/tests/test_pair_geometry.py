"""Mechanical fit checks supplement manifest and glTF validation."""

import unittest
from pathlib import Path

from helpers import blender_bin, run_blender

from bslib import registry as reg
from pinsetter.layout import Layout


class PairGeometryTests(unittest.TestCase):
    def test_pair_datum_and_drive_lengths(self):
        dims = reg.load_json(reg.DIMENSIONS_PATH)["dimensions"]
        layout = Layout.from_dimensions(dims)
        self.assertAlmostEqual(2 * layout.accel_x, dims["lane.partner_spacing"]["value"])
        self.assertAlmostEqual(layout.accel_x, 0.930)
        records = reg.load_json(reg.REPO_ROOT / "assets/build_records/pinsetter.json")
        for motor in ("sweep", "table"):
            loop = records["driven_materials"][f"scroll_{motor}_drive_belt"]
            self.assertAlmostEqual(loop["loop_length_m"], dims["pinsetter.gear_belt_length"]["value"])

    @unittest.skipUnless(blender_bin(), "Blender is required for the paired-door clearance probe")
    def test_ball_passes_only_with_door_open(self):
        result = run_blender(Path(__file__).with_name("check_pair_clearance.py"))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("Paired entry clear", result.stdout, result.stdout[-1500:] + result.stderr)
