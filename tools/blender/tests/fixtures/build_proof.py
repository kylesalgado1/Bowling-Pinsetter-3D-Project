"""Pipeline proof fixture: a small part that exercises every risky export path.

    blender --background --python tools/blender/tests/fixtures/build_proof.py -- OUT_DIR

Builds OUT_DIR/proof.blend and OUT_DIR/build_records/proof.json with:
  * ``table.switch_a``: a static switch body with a ``__mesh_01`` second-material piece and a
    convex collision helper;
  * ``table.switch_a_actuator``: a movable child whose origin is its hinge, with a pivot record
    and one action, ``table.switch_a_actuator__press``;
  * ``table.pin_release_lever.01``: a movable part whose origin is not its hinge, so its axis is
    marked with a ``__pivot`` empty;
  * ``table.switch_st``: a concave static part with a trimesh (``__col-colonly``) helper.
The motion and sizes are fixture values (gameplay_assumption), not manual facts. Nothing here
is written into assets/.
"""

from __future__ import annotations

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))

from bslib.build import AssetBuilder, Geo, Pivot, script_args  # noqa: E402
from bslib.cli import run  # noqa: E402

FIXTURE_SOURCE = "gameplay_assumption"


def main() -> None:
    out_dir = Path(script_args()[0]).resolve()
    b = AssetBuilder("proof", out_blend=out_dir / "proof.blend", records_dir=out_dir / "build_records")
    body = b.part("table.switch_a", Geo().box((0.03, 0.02, 0.05), (0.0, 0.0, 0.025)), (0.5, 1.0, 0.8), None,
                  "switch_body", collision="convex", local=True)
    b.extra_mesh(body, 1, Geo().cylinder(0.004, 0.01, "Y", (0.0, -0.012, 0.04)), "brass", local=True)
    lever = b.part("table.switch_a_actuator", Geo().box((0.006, 0.004, 0.04), (0.0, 0.0, 0.02)), (0.5, 0.988, 0.85),
                   body, "switch_actuator", collision="convex", local=True)
    b.pivot(lever, Pivot("rotary", "X", -15.0, 0.0, "deg", "released", FIXTURE_SOURCE, "fixture"))
    b.action(lever, "press", "rotation_euler", 0, [(1, 0.0), (10, -15.0), (20, 0.0)],
             description="Fixture: lever pressed and released.", source=FIXTURE_SOURCE)
    rel = b.part("table.pin_release_lever.01", Geo().box((0.01, 0.08, 0.01)), (0.6, 1.0, 0.8), None,
                 "machined_steel", collision="box", local=True)
    b.pivot_empty(rel, (0.6, 0.96, 0.8))
    b.pivot(rel, Pivot("rotary", "X", 0.0, 20.0, "deg", "down", FIXTURE_SOURCE, "fixture: axis at one end"))
    st = b.part("table.switch_st", Geo().box((0.04, 0.03, 0.02)).box((0.01, 0.03, 0.04), (0.015, 0.0, 0.03)),
                (0.7, 1.0, 0.8), None, "switch_body", collision="trimesh", local=True)
    b.finish()


if __name__ == "__main__":
    run(main)
