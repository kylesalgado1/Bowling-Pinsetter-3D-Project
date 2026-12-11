"""The right-hand guide tower (5 registry components).

OSM p.1-35 (Figure 1-32): the right-hand guide tower is bolted to the drive frame, with the sprocket
for the table lift chain at its top, the "OOR" switch on the beam and the TS-2 switch near the
sprocket. OSM p.2-9 (Figure 2-7): the out-of-range cam is on the right-hand table tube and passes the
OOR switch as the table lowers. OSM p.2-14 (Figure 2-12): the TS-2 switch sits by an actuator lever on
the sprocket shaft; a tension spring on the lever holds it until a jam overpowers it.

Hierarchy follows the registry: ``tower.assembly`` (static guide beam, sprocket, TS-2 lever) under
``pinsetter.assembly``; ``tower.switch_oor`` and ``tower.switch_ts2`` under the tower;
``tower.oor_cam`` under the OOR switch and ``tower.ts2_spring`` under the TS-2 switch.

Contract conflict: physically the OOR cam is clamped to the moving right-hand table tube (OSM
Figure 2-7 item 1), but the registry parents it to ``tower.switch_oor``. The registry parent is kept;
the cam carries its own linear pivot and the table's lowering actions (same keys as
``table.assembly__lower_to_*``), so it tracks the table tube.

The left-hand tower is part of the frame mesh (frame.py); the lift chain and its crank are table.py's.
The tower's static members are kept out of the disc the table crank and its pivot bearing sweep
(crank plane x = tower_x + 0.035, as in table.py); ``_Boxes`` checks that.
"""

from __future__ import annotations

import math

from bslib.build import Geo
from pinsetter.common import MOTIONS, OSM, Ctx, Vec, actuator_geo, doc, pivot
from pinsetter.frame import TUBE

SEC1 = "Section 1: Operations"
SEC2 = "Section 2: Electronics, Switches, Solenoids and Motors"

CRANK_DX = 0.035         # crank plane = tower_x + 0.035 (mirrors table.py's crank_x; gameplay_assumption)
CRANK_BAND = 0.032       # half width of the crank arm and pivot bearing along x (table.py geometry; gameplay_assumption)
BEARING_R = 0.023        # crank arm / pivot bearing reach beyond the crank length (table.py; gameplay_assumption)
SPROCKET_DZ = 0.12       # sprocket centre above the drive frame top (mirrors table.py's chain path; figure estimate)
SPROCKET_R = 0.044       # table.py runs the chain 0.05 above the sprocket centre (gameplay_assumption)
POST = 0.02              # guide beam flange / post thickness (gameplay_assumption)
LEVER_LEN = 0.34         # TS-2 actuator lever below the sprocket shaft (OSM Fig 2-12 proportions; figure estimate)
LEVER_X = 0.645          # TS-2 lever plane, inboard of the tower (figure estimate, scout x 0.65)
SPRING_LEN = 0.105       # TS-2 tension spring length (gameplay_assumption)


class _Boxes:
    """Box members of one Geo, checked against the table crank's swept disc."""

    def __init__(self, g: Geo, crank_x: float, centre: tuple[float, float], radius: float) -> None:
        self.g = g
        self.crank_x = crank_x
        self.centre = centre
        self.radius = radius

    def add(self, lo: Vec, hi: Vec) -> None:
        if hi[0] > self.crank_x - CRANK_BAND and lo[0] < self.crank_x + CRANK_BAND:
            dy = max(lo[1] - self.centre[0], 0.0, self.centre[0] - hi[1])
            dz = max(lo[2] - self.centre[1], 0.0, self.centre[1] - hi[2])
            if math.hypot(dy, dz) <= self.radius:
                raise ValueError(f"tower member {lo}..{hi} is inside the table crank's swept disc")
        self.g.box_between(lo, hi)


def _helix(start: Vec, length: float, radius: float, turns: int, wire: float) -> Geo:
    """A coil spring along -Y from ``start`` with a straight hook at each end."""
    pts: list[Vec] = [start]
    n = turns * 8
    for k in range(n + 1):
        a = 2 * math.pi * k / 8
        y = start[1] - 0.008 - (length - 0.016) * k / n
        pts.append((start[0] + radius * math.cos(a), y, start[2] + radius * math.sin(a)))
    pts.append((start[0], start[1] - length, start[2]))
    return Geo().polyline_tube(pts, wire, 6)


def _table_keys(ctx: Ctx, verb: str) -> list[tuple[float, float]] | None:
    rec = ctx.b.records["animations"].get(f"table.assembly__{verb}")
    if rec is None:
        return None
    return [(float(f), float(v)) for f, v in rec["keys"]]


def build(ctx: Ctx) -> None:
    b, L, M = ctx.b, ctx.L, MOTIONS
    tx, ty = L.tower_x, L.tower_y
    zb = L.table_top_home_z - 0.05          # beam bottom: same as the left tower in frame.py
    spz = L.frame_top_z + SPROCKET_DZ       # sprocket / sprocket shaft height
    crank_x = tx + CRANK_DX
    zt_top = spz + 0.04                     # beam top, carries the sprocket shaft bearings
    xi = tx - 0.035                         # beam inboard edge (gameplay_assumption)
    xo = L.frame_x_c - TUBE / 2             # web bolted against the side frame tubes' inner face (frame.py)
    yf0, yf1 = ty - 0.075, ty - 0.075 + POST    # front post
    yr0, yr1 = ty + 0.06, ty + 0.06 + POST      # rear post (behind the lift chain's rear run at ty + 0.05)

    # -- tower.assembly: the guide beam --------------------------------------------------------
    g = Geo()
    m = _Boxes(g, crank_x, (L.table_shaft_y, L.table_shaft_z), L.crank_arm + BEARING_R)
    m.add((xi, yf0, zb), (tx, yf1, zt_top))                   # front post, inboard of the crank plane
    m.add((xi, yr0, zb), (xo, yr1, zt_top))                   # rear flange
    m.add((xo - 0.011, yf0, zb), (xo, yr1, zb + 0.28))        # outboard web, lower part (below the crank disc)
    m.add((xo - 0.011, ty + 0.01, zb + 0.28), (xo, yr1, spz - 0.02))   # web, behind the crank disc
    m.add((xo - 0.011, ty - 0.04, spz - 0.02), (xo, yr1, zt_top))      # web head: sprocket shaft bearing
    m.add((tx - 0.02, yf0, spz - 0.04), (tx, yr1, zt_top))    # inboard head plate: second shaft bearing
    m.add((xi, yf0, zb), (xo, yf1, zb + 0.03))                # bottom tie, front
    m.add((xi, yf0, zb + 0.25), (xo, yf1, zb + 0.28))         # lower tie, front (below the crank disc)
    # table tube guide at the bottom (OSM Fig 1-32 item 10): a U open toward the table, so the deck
    # rack's crossbar to the right-hand tube passes through its inboard side
    m.add((xi, yf0, zb), (xo, ty - 0.025, zb + 0.06))         # front shoe
    m.add((xi, ty + 0.05, zb), (xo, yr1, zb + 0.06))          # rear shoe (behind the toothed rack)
    m.add((tx + 0.03, yf0, zb), (xo, yr1, zb + 0.06))         # outboard shoe
    # TS-2 spring bracket (PARTS 40G item 10, with the guide tower): forward of the front post
    sp_z = spz - LEVER_LEN + 0.02
    m.add((LEVER_X - 0.01, ty - 0.135, sp_z - 0.015), (tx, ty - 0.12, sp_z + 0.015))
    m.add((xi, ty - 0.135, sp_z - 0.015), (xi + 0.015, yf0, sp_z + 0.015))
    tower = b.part("tower.assembly", g, (tx, ty, zb), ctx.obj("pinsetter.assembly"), "frame_steel",
                   collision="trimesh",
                   source=doc(OSM, "1-35", SEC1 + ", Figure 1-32 Right-Hand Guide Tower Assembly"),
                   note="Guide beam bolted to the right drive frame, from the table tube guide at its foot to the "
                        "sprocket at its top (OSM p.1-35). x = tower_x, y = tower_y (figure estimate, mirrors the "
                        "left tower); member sizes are gameplay assumptions. Members stay clear of the table crank's "
                        "swept disc. Origin at the beam foot.")
    # sprocket, its shaft and bearings: static here (no registry ID; turning it is manual work)
    sg = Geo().gear(SPROCKET_R, 0.012, 18, "X", (crank_x, ty, spz))
    sg.cylinder(0.012, (xo + 0.01) - (LEVER_X - 0.01), "X", (((xo + 0.01) + (LEVER_X - 0.01)) / 2, ty, spz))
    sg.cylinder(0.022, 0.02, "X", (xo - 0.005, ty, spz)).cylinder(0.022, 0.02, "X", (tx - 0.01, ty, spz))
    b.extra_mesh(tower, 1, sg, "machined_steel")
    # TS-2 actuator lever (OSM Fig 2-12 item 3): hangs from the sprocket shaft. No registry ID, so it is
    # part of the tower mesh at its rest position (spring holding it).
    lv = Geo().box_between((LEVER_X - 0.004, ty - 0.015, spz - LEVER_LEN), (LEVER_X + 0.004, ty + 0.015, spz + 0.012))
    lv.cylinder(0.02, 0.014, "X", (LEVER_X, ty, spz))
    b.extra_mesh(tower, 2, lv, "painted_steel")

    # -- OOR switch and its cam -----------------------------------------------------------------
    # The cam is clamped near the top of the right-hand table tube (tube: x tx +-0.02, y ty +-0.02,
    # top at frame_top_z - 0.02 at home; table.py) on its front face (figure estimate).
    tube_front = ty - 0.02
    tube_top = L.frame_top_z - 0.02
    cx0, cx1 = tx - 0.016, tx                      # cam width, inboard of the crank plane
    cz0, cz1 = tube_top - 0.11, tube_top - 0.03    # cam base on the tube
    cam_face_y = tube_front - 0.02
    detect_keys = _table_keys(ctx, "lower_to_detect")
    set_keys = _table_keys(ctx, "lower_to_set")
    if detect_keys is None:  # table module not run (--only): same stroke as table.py
        from pinsetter.table import DETECT_Z
        d = min(max(L.table_home_z + DETECT_Z - b.dim("pin.height"), 0.05), L.table_travel)
        detect_keys = [(1, 0.0), (25, -d), (35, -d), (60, 0.0)]
        set_keys = [(1, 0.0), (31, -L.table_travel), (46, -L.table_travel), (76, 0.0)]
    detect = -min(v for _, v in detect_keys)
    # OOR lever roller where the cam face is when the table has lowered to detecting height (OSM p.2-9).
    # The lever is static, so its roller rests just in front of the cam face plane (0.5 mm): the cam
    # rides past it at detecting height without passing through it.
    roller_r = 0.0025 * 2.2                      # actuator_geo's roller radius for a 2.5 mm lever
    tip = (tx - 0.012, cam_face_y - roller_r - 0.0005, (cz0 + cz1) / 2 - detect)
    body_c = (tx - 0.012, ty - 0.05, tip[2] + 0.045)
    sw = Geo().box((0.026, 0.010, 0.045), body_c)
    sw.box((0.024, 0.006, 0.06), (body_c[0], yf1 + 0.002, body_c[2]))   # switch support (PARTS 40G item 3) on the front post
    base = (tip[0], body_c[1] + 0.003, body_c[2] - 0.0225)
    sw.merge(actuator_geo(base, (0.0, tip[1] - base[1], tip[2] - base[2]),
                          math.dist(base, tip), 0.0025))
    oor = b.part("tower.switch_oor", sw, body_c, tower, "switch_body", collision="box",
                 source=doc(OSM, "2-9", SEC2 + ", Out-Of-Range Switch, Figure 2-7"),
                 note="On the right-hand guide tower beside the table tube (OSM p.2-9; GS-TS p.6-10). Placed so its "
                      "lever meets the OOR cam when the table has lowered to detecting height; z follows from the "
                      "table's detect stroke (gameplay_assumption); the body is "
                      f"{spz - body_c[2]:.2f} m below the sprocket (Track 2 figure estimate scaled from OSM Fig 1-32: "
                      "0.33-0.39 m). Lever included (no registry ID) and static: its roller rests against the cam face "
                      "plane, so the cam rides past it at detecting height; the lever's deflection is not modelled.")
    cg = Geo().hexahedron([(cx0, tube_front, cz0), (cx1, tube_front, cz0), (cx1, cam_face_y, cz0 + 0.012),
                           (cx0, cam_face_y, cz0 + 0.012), (cx0, tube_front, cz1), (cx1, tube_front, cz1),
                           (cx1, cam_face_y, cz1 - 0.012), (cx0, cam_face_y, cz1 - 0.012)])
    col = Geo().box_between((cx0, cam_face_y, cz0), (cx1, tube_front, cz1))
    # cam holder (PARTS 22F item 10): a clamp band round the tube, above the toothed rack's end
    hz0, hz1 = tube_top - 0.04, tube_top - 0.025
    # band 1.5 mm proud of the 40 mm tube, so it clears the table crank's plane (x >= tower_x + 0.023)
    cg.box_between((tx - 0.0215, tube_front - 0.003, hz0), (tx + 0.0215, tube_front, hz1))
    cg.box_between((tx - 0.0215, ty + 0.02, hz0), (tx + 0.0215, ty + 0.023, hz1))
    cg.box_between((tx - 0.0215, tube_front, hz0), (tx - 0.02, ty + 0.02, hz1))
    cg.box_between((tx + 0.02, tube_front, hz0), (tx + 0.0215, ty + 0.02, hz1))
    cam_o = ((cx0 + cx1) / 2, (tube_front + cam_face_y) / 2, (cz0 + cz1) / 2)
    cam = b.part("tower.oor_cam", cg, cam_o, oor, "machined_steel", collision="convex", collision_geo=col,
                 source=doc(OSM, "2-9", SEC2 + ", Out-Of-Range Switch, Figure 2-7 item 1"),
                 note="Out-of-range cam clamped near the top of the right-hand table tube (OSM Fig 2-7). At home it "
                      f"is at z {cam_o[2]:.2f}, below Track 2's figure estimate of ~1.6: table.py ends the tube at "
                      f"z {tube_top:.2f}, below the drive-frame motors, and the cam is kept on the tube. Position on the "
                      "tube's front face and size are gameplay assumptions. Contract "
                      "conflict: it rides the table tube, but the registry parents it to tower.switch_oor, so it is "
                      "parented there and moved by its own linear pivot and actions (same keys as the table's).")
    b.pivot(cam, pivot("linear", "-Z", 0.0, L.table_travel, "m", "table at home (cam above the OOR switch)",
                       M["table.lower_detect"],
                       note="Rides the right-hand table tube: travel equals the table's (table.assembly__pivot)."))
    # same order as table.py, so the stashed NLA tracks stack the same way in the blend
    if set_keys is not None:
        b.action(cam, "lower_to_set", "location", 2, set_keys,
                 description="Moves down past the OOR switch with the table tube on the long stroke, and back home.",
                 source=M["table.lower_release"])
    b.action(cam, "lower_to_detect", "location", 2, detect_keys,
             description="Moves down with the table tube to detecting height, closing the OOR switch (OSM p.4-9, "
                         "strike cycle step 4), and back home.",
             source=M["table.lower_detect"])

    # -- TS-2 switch and spring -----------------------------------------------------------------
    ts_c = (LEVER_X, ty - 0.045, spz - 0.10)
    tg = Geo().box((0.018, 0.026, 0.045), ts_c)
    tg.cylinder(0.003, 0.016, "Y", (LEVER_X, ts_c[1] + 0.021, ts_c[2] + 0.01), segments=12)  # plunger to the lever
    tg.box_between((LEVER_X + 0.009, yf0 + 0.01, ts_c[2] - 0.015), (xi + 0.003, ts_c[1] + 0.005, ts_c[2] + 0.015))
    ts2 = b.part("tower.switch_ts2", tg, ts_c, tower, "switch_body", collision="box",
                 source=doc(OSM, "2-14", SEC2 + ", TS-2 Switch, Figure 2-12"),
                 note="Beside the actuator lever just below the sprocket shaft, inside the right side frame near the "
                      "switch cluster (OSM p.2-14, Fig 1-32 item 2). Made when a jam overpowers the lever's spring "
                      "(J2, GS-TS p.6-12). Position is a figure estimate; bracket to the tower's front post assumed.")
    hook = (LEVER_X, ty - 0.015, sp_z)
    spring = b.part("tower.ts2_spring", _helix(hook, SPRING_LEN, 0.008, 10, 0.0015), hook, ts2, "machined_steel",
                    collision="convex", source=doc(OSM, "2-14", SEC2 + ", TS-2 Switch, Figure 2-12 item 4"),
                    note="Tension spring from the lever's lower end forward to the spring bracket on the tower. OSM "
                         "Fig 2-12 and PARTS 41G draw it differently; Fig 2-12's lower-end position is used. Position "
                         "is a figure estimate; length, coil size and the bracket on the tower are gameplay assumptions.")
    b.pivot(spring, pivot("linear", "Y", 0.0, 0.015, "m", "lever held against the stop (no jam)",
                          doc(OSM, "2-14", SEC2 + ", TS-2 Switch"),
                          note="A jam makes the sprocket shaft overpower the spring (OSM p.2-14). The stretch, its "
                               "direction and the lever's swing are gameplay assumptions; the lever has no registry "
                               "ID and is static in tower.assembly__mesh_02. No action: a rigid move cannot stretch a coil."))

    ctx.notes.append(f"tower: x {tx:.3f}, y {ty:.3f}, z {zb:.3f}..{zt_top:.3f}; sprocket z {spz:.3f}; "
                     f"OOR lever tip z {tip[2]:.3f} (detect stroke {detect:.3f} m)")
