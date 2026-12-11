"""Pipeline proof fixture: a small part that exercises every risky export path.

    blender --background --python tools/blender/tests/fixtures/build_proof.py -- OUT_DIR

Builds OUT_DIR/proof.blend and OUT_DIR/build_records/proof.json with:
  * ``table.switch_a``: a static switch body with a ``__mesh_01`` second-material piece and a
    convex collision helper;
  * ``table.switch_a_actuator``: a movable child whose origin is its hinge, with a pivot record
    and one action, ``table.switch_a_actuator__press``;
  * ``table.pin_release_lever.01``: a movable part whose origin is not its hinge, so its axis is
    marked with a ``__pivot`` empty;
  * ``table.switch_st``: a concave static part with a trimesh (``__col-colonly``) helper;
  * ``table.spotting_tongs``: a group ID (an empty with ``group_of``) whose member
    ``table.spotting_tong.01`` is one tong arm with a ``__mirror`` twin on its own hinge, which has its
    own ``__mirror_col-convcolonly`` collision shape.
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
    tongs = b.empty("table.spotting_tongs", (0.9, 1.0, 0.8), None, group_of=["table.spotting_tong.01"])
    b.pivot(tongs, Pivot("rotary", "Z", 0.0, 20.0, "deg", "open", FIXTURE_SOURCE, "fixture: stands for its members"))
    # World coordinates: arm A hinged at x 0.88, arm B (the mirror) at x 0.92, both reaching toward +Y.
    arm = b.part("table.spotting_tong.01", Geo().box((0.01, 0.10, 0.01), (0.88, 1.05, 0.8)), (0.88, 1.0, 0.8), tongs,
                 "machined_steel", collision="convex")
    b.mirror_part(arm, Geo().box((0.01, 0.10, 0.01), (0.92, 1.05, 0.8)), (0.92, 1.0, 0.8), "machined_steel",
                  note="fixture")
    b.pivot(arm, Pivot("rotary", "Z", 0.0, 20.0, "deg", "open", FIXTURE_SOURCE, "fixture: closes toward the mirror",
                       extra={"driven_by": "fixture"}))
    b.finish()


if __name__ == "__main__":
    run(main)
