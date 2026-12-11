"""Build assets/blender/pin.blend: one regulation tenpin (USBC contour) with a convex collision hull.

    blender --background --python tools/blender/build_pin.py

The contour is the USBC station table (assets/dimensions.json profiles.pin_contour, USBC ES
Manual p.20), interpolated smoothly between stations. The origin is the centre of the base, so
a pin placed at a pin spot stands on it. Pins are props, not registry components.
"""

from __future__ import annotations

import math
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from bslib import registry as reg  # noqa: E402
from bslib.build import AssetBuilder, Geo  # noqa: E402
from bslib.cli import run  # noqa: E402

USBC_P20 = {"source_id": "usbc_esm_2026_11", "page": "20", "section": "USBC Tenpin Specifications > Bowling Pin Dimensions"}


def catmull_rom(points: list[tuple[float, float]], samples_per_span: int) -> list[tuple[float, float]]:
    """Centripetal-free uniform Catmull-Rom through (z, r) points; returns (z, r) samples."""
    out: list[tuple[float, float]] = []
    pts = [points[0]] + points + [points[-1]]
    for i in range(1, len(pts) - 2):
        p0, p1, p2, p3 = pts[i - 1], pts[i], pts[i + 1], pts[i + 2]
        for k in range(samples_per_span):
            t = k / samples_per_span
            t2, t3 = t * t, t * t * t
            out.append(tuple(  # type: ignore[arg-type]
                0.5 * ((2 * p1[j]) + (-p0[j] + p2[j]) * t + (2 * p0[j] - 5 * p1[j] + 4 * p2[j] - p3[j]) * t2
                       + (-p0[j] + 3 * p1[j] - 3 * p2[j] + p3[j]) * t3)
                for j in range(2)))
    out.append(points[-1])
    return out


def pin_profile(b: AssetBuilder) -> list[tuple[float, float]]:
    """(radius, z) from the base centre to the crown apex."""
    dims = reg.load_json(reg.DIMENSIONS_PATH)
    rows: list[list[float]] = dims["profiles"]["pin_contour"]["rows"]
    height = b.dim("pin.height")
    edge = b.dim("pin.base_edge_radius")
    base_r = b.dim("pin.base_flat_diameter") / 2
    b.dim("pin.max_diameter")
    stations = [(h, d / 2) for h, d in rows]  # (z, r)
    # Round the base edge: the flat base (r = base_r at z = 0) turns up through a 5/32 in fillet.
    fillet = [(edge * (1 - math.cos(a)), base_r + edge * math.sin(a)) for a in (math.radians(30), math.radians(60))]
    body = catmull_rom([(0.0, base_r)] + fillet + stations[1:], 8)
    # Crown: a sphere of the USBC top radius (1.273 in, p.21) whose apex is at the pin height.
    top_r = 1.2735 * 0.0254
    centre = height - top_r
    last_z, last_r = stations[-1]
    crown = []
    for i in range(1, 13):
        a = (math.pi / 2) * i / 12
        z = centre + top_r * math.sin(a)
        if z <= last_z:
            continue
        crown.append((z, min(last_r, top_r) * math.cos(a)))
    zr = [p for p in body if p[0] < last_z - 1e-6] + [(last_z, last_r)] + crown
    profile = [(0.0, 0.0)] + [(r, z) for z, r in zr] + [(0.0, height)]
    return profile


def radius_at(profile: list[tuple[float, float]], z: float) -> float:
    for (r0, z0), (r1, z1) in zip(profile, profile[1:]):
        if z0 <= z <= z1 and z1 > z0:
            return r0 + (r1 - r0) * (z - z0) / (z1 - z0)
    return 0.0


def main() -> None:
    b = AssetBuilder("pin")
    profile = pin_profile(b)
    pin = b.part("pin", Geo().lathe(profile, segments=48), (0.0, 0.0, 0.0), None, "pin_white",
                 collision="convex", source=USBC_P20,
                 note="USBC contour. The convex hull fills the neck: a single convex shape cannot follow it (see assets/README.md).")
    # Two neck stripes, a hair proud of the surface so they never z-fight with it.
    band = b.dim("pin.stripe_band")
    stripes = Geo()
    for z0 in (0.2413, 0.2413 + band * 1.6):
        zs = [z0 + band * k / 4 for k in range(5)]
        ring = [(radius_at(profile, z) + 0.0004, z) for z in zs]
        stripes.lathe(ring, segments=48)
    b.extra_mesh(pin, 1, stripes, "pin_red")
    b.finish()


if __name__ == "__main__":
    run(main)
