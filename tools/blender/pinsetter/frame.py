"""pinsetter.assembly: the root empty's frame mesh (side frames, drive frame top, left guide tower).

The side frames stand on the kickbacks. The drive frame on top carries the three motors along the
left side and the switch cluster housing inside the right frame (OSM p.1-33, Figure 1-29). The
right-hand guide tower is tower.assembly (tower.py); the left one is part of this frame, as are the
sweep wagon's guide rails (inside each side frame, OSM Fig 4-3).
"""

from __future__ import annotations

from bslib.build import Geo
from pinsetter.common import OSM, Ctx, doc

TUBE = 0.04  # square frame tube
TERMINAL_HALF = 0.080
TERMINAL_DY = 0.070   # behind front crossmember datum
TERMINAL_Z = 0.82     # centre of loom socket


def tube(g: Geo, a: tuple[float, float, float], b: tuple[float, float, float], s: float = TUBE) -> None:
    """A square tube between two points that differ along one axis, or a round rod otherwise."""
    diffs = [abs(a[i] - b[i]) > 1e-9 for i in range(3)]
    if sum(diffs) == 1:
        lo = tuple(min(a[i], b[i]) - (0 if diffs[i] else s / 2) for i in range(3))
        hi = tuple(max(a[i], b[i]) + (0 if diffs[i] else s / 2) for i in range(3))
        g.box_between(lo, hi)
    else:
        g.rod(a, b, s * 0.45)


def build(ctx: Ctx) -> None:
    b, L, f = ctx.b, ctx.L, ctx.f
    xc = L.frame_x_c
    z0, z1 = L.frame_base_z, L.frame_top_z
    y0, y1 = L.y_front, L.y_rear

    g, plates, bolts = Geo(), Geo(), Geo()
    for sx in (-1.0, 1.0):
        x = sx * xc
        # side frame: base rail on the kickback, top rail, posts and a diagonal brace
        tube(g, (x, y0, z0 + TUBE / 2), (x, y1, z0 + TUBE / 2))
        tube(g, (x, y0, z1 - TUBE / 2), (x, y1, z1 - TUBE / 2))
        tube(g, (x, y0, L.distributor_z - 0.05), (x, y1, L.distributor_z - 0.05))
        for y in (y0 + TUBE / 2, (y0 + y1) / 2, y1 - TUBE / 2):
            tube(g, (x, y, z0), (x, y, z1))
        # Inclined front brace and folded frame rails (PARTS 5H, 5G, 35G).
        # Anchor both ends through the post and base rail. Extra flanges face
        # inwards so that bolt heads stay within the steel's outer envelope.
        brace_top = (x, y0 + TUBE / 2, z1 - 0.36)
        brace_foot = (x, y0 + 0.67, z0 + TUBE / 2)
        tube(g, brace_top, brace_foot, 0.026)
        for anchor in (brace_top, brace_foot):
            bolts.cylinder(0.010, TUBE, "X", anchor, segments=6)
        for a, c in ((y0 + TUBE, L.H - 0.13), (L.H + 0.08, L.H + 0.38), (L.H + 0.49, y1 - TUBE)):
            xa, xb = sorted((x - sx * 0.004, x + sx * 0.001))
            plates.box_between((xa, a, z1 - 0.148), (xb, c, z1 - TUBE))
            plates.box((0.025, c - a, 0.005), (x - sx * 0.006, (a + c) / 2, z1 - 0.148))
            for y in (a + 0.028, c - 0.028):
                for z in (z1 - 0.064, z1 - 0.126):
                    bolts.cylinder(0.011, 0.002, "X", (x + sx * 0.002, y, z), segments=12)
                    bolts.cylinder(0.008, 0.007, "X", (x + sx * 0.0065, y, z), segments=6)
    # drive frame top: cross members (front, table shaft, rear) and two longitudinal motor rails
    for y in (y0 + TUBE / 2, y1 - TUBE / 2):
        tube(g, (-xc, y, z1 - TUBE / 2), (xc, y, z1 - TUBE / 2))
    # the table-shaft cross member ends at the right motor rail, clear of the table crank's swept disc
    tube(g, (-xc, L.table_shaft_y - 0.12, z1 - TUBE / 2), (xc - 0.18, L.table_shaft_y - 0.12, z1 - TUBE / 2))
    for x in (-xc + 0.18, xc - 0.18):
        tube(g, (x, y0, z1 - TUBE / 2), (x, y1, z1 - TUBE / 2))
    # left-hand guide tower (the right one is tower.assembly): two posts from the table top to the frame top
    tx, ty = -L.tower_x, L.tower_y
    for dy in (-0.06, 0.06):
        tube(g, (tx, ty + dy, L.table_top_home_z + 0.005), (tx, ty + dy, z1), 0.03)
    tube(g, (tx, ty - 0.06, z1 - 0.015), (-xc, ty - 0.06, z1 - 0.015), 0.03)
    # wagon guide rails, one inside each side frame (OSM Fig 4-3), from the front frame back past the deck
    for sx in (-1.0, 1.0):
        x = sx * (L.frame_x_in - 0.03)
        rail_end = L.H + 1.20  # the wagon runs back until the board clears the pit edge
        g.box_between((x - 0.015, y0, L.sweep_rail_z - 0.03), (x + 0.015, rail_end, L.sweep_rail_z - 0.01))
        for y in (y0 + 0.05, (y0 + L.H) / 2, rail_end - 0.05):  # brackets down to the side frame's base rail
            tube(g, (x, y, z0 + 0.02), (x, y, L.sweep_rail_z - 0.03), 0.02)
            tube(g, (x, y, z0 + 0.02), (sx * xc, y, z0 + 0.02), 0.02)
    # Low-voltage terminal on each machine, carried by two folded brackets.
    # Odd has a controller on the other face. Even connects via the pair loom.
    x = L.nexgen_center[0]
    y = y0 + TERMINAL_DY
    for dx in (-0.060, 0.060):
        tube(g, (x + dx, y, 1.00), (x + dx, y, z1 - 0.020), 0.014)
        tube(g, (x + dx, y, z1 - 0.020), (x + dx, y0 + TUBE, z1 - 0.020), 0.014)
    g.box((2 * TERMINAL_HALF, 0.046, 0.254), (x, y, TERMINAL_Z + 0.082))
    bolts.cylinder(0.029, 0.042, "Y", (x, y - 0.044, TERMINAL_Z), segments=8)
    frame = b.part("pinsetter.assembly", g, (0.0, f.headpin_y, 0.0), None, "frame_steel", collision="trimesh",
                   source=doc(OSM, "1-33", "Section 1 Operations, Figure 1-29 Drive Frame Assemblies"),
                   note="Origin on the head pin spot. Side braces from PARTS 5H and drive rails from 5G and 35G. "
                        "Member sizes and positions and the front harness termination are gameplay assumptions.")
    b.extra_mesh(frame, 1, plates, "painted_steel")
    b.extra_mesh(frame, 2, bolts, "machined_steel")
    ctx.notes.append(f"frame: x {xc:.3f}, y {y0:.3f}..{y1:.3f}, z {z0:.3f}..{z1:.3f}")
