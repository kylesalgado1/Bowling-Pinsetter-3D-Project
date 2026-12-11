"""Build assets/blender/ball.blend: one collection per ball weight (6 to 16 lb).

    blender --background --python tools/blender/build_ball.py

USBC gives every ball the same diameter range whatever its weight (ES Manual p.6), so the balls
differ only in colour and in the mass Godot assigns (assets/dimensions.json ball.weight_<n>lb).
Finger holes are drawn as dark inserts, not cut, so the convex collision sphere stays exact.
"""

from __future__ import annotations

import math
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from bslib.build import AssetBuilder, Geo  # noqa: E402
from bslib.cli import run  # noqa: E402

WEIGHTS = (6, 8, 10, 12, 14, 16)
USBC_P6 = {"source_id": "usbc_esm_2026_11", "page": "6", "section": "Ball Manufacturing Specifications > Physical Specifications"}


def hole_inserts(radius: float, hole_d: float) -> Geo:
    """Thumb and two finger inserts on the upper surface, a hair proud of the sphere."""
    geo = Geo()
    # Grip layout is a gameplay_assumption: thumb toward -Y, fingers toward +Y, about 25 deg apart.
    for azimuth, polar in ((math.radians(-90), math.radians(28)), (math.radians(78), math.radians(26)),
                           (math.radians(102), math.radians(26))):
        n = (math.sin(polar) * math.cos(azimuth), math.sin(polar) * math.sin(azimuth), math.cos(polar))
        centre = tuple(c * (radius - 0.004) for c in n)
        geo.cylinder(hole_d / 2, 0.0094, n, centre, segments=20)
    return geo


def main() -> None:
    first = True
    for weight in WEIGHTS:
        name = f"ball_{weight}lb"
        b = AssetBuilder(name, fresh_file=first)
        first = False
        radius = b.dim("ball.diameter") / 2
        b.dim(f"ball.weight_{weight}lb")
        hole_d = b.dim("ball.finger_hole_diameter")
        ball = b.part(name, Geo().sphere(radius, segments=64, rings=32), (0.0, 0.0, 0.0), None, name,
                      collision="convex", collision_geo=Geo().sphere(radius, segments=24, rings=12), source=USBC_P6,
                      note="Origin at the centre. Mass for Godot: assets/dimensions.json ball.weight_%dlb." % weight)
        ball.data.polygons.foreach_set("use_smooth", [True] * len(ball.data.polygons))
        b.extra_mesh(ball, 1, hole_inserts(radius, hole_d), "ball_hole")
        b.finish()


if __name__ == "__main__":
    run(main)
