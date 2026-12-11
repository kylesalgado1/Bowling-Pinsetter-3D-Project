"""The switch cluster on the right end of the table shaft (6 registry components).

OSM p.2-4: switches A, B, C and D are mounted on a switch cluster housing inside the right frame. A is
a mechanical switch held closed by an actuator when the table is up at home; B, C and D are actuated
by a magnet mounted on the end of the actuator as the table lowers or raises. Figure 2-2 draws the
cam on the table shaft with switch A below it and D, C, B on an arc above it, and gives the order:
clockwise A-D-C-B-A, counterclockwise A-B-C-D-A (OSM p.1-4: CW/CCW as seen from the left side). OSM
p.4-7 and p.4-9: the table motor runs counterclockwise to start a cycle, so the cam leaves A and turns
toward B; it then passes C, and D on the way back up to A. OSM p.5-25/5-26 (Figure 5-29): the cam is
a clamp collar loosened at a screw; at home the middle of the magnet is at the peak of switch A's arm.

Switch A (below the cam) and its arm belong to table.py; this module builds the housing, the cam
collar with its magnet, and the three reed switches. The cam and magnet turn with the table shaft: same
pivot axis and sense (rotary about +X, positive = clockwise seen from the left, OSM p.1-4) and the same
one-turn action. Clockwise carries the magnet down -> rear -> top -> front: A-D-C-B, so D sits at the
rear of the arc, C at the top (opposite A, crank fully extended) and B at the front; the cycle-start
direction (counterclockwise, A-B-C-D) is the same turn played backwards.
"""

from __future__ import annotations

import math

from bslib.build import Geo
from pinsetter.common import MOTIONS, OSM, Ctx, Vec, doc, pivot, ref

SEC2 = "Section 2: Electronics, Switches, Solenoids and Motors"
SEC5 = "Section 5: Adjustments"

CAM_DX = 0.01            # cam plane, just outboard of switch A (table.py) on the shaft (figure estimate)
COLLAR_R = 0.03          # clamp collar outer radius; table.shaft radius is 0.02 (gameplay_assumption)
MAGNET_R = (0.044, 0.054)  # magnet radial extent at the end of the cam lobe (gameplay_assumption)
SWITCH_R = 0.064         # reed switch centre radius: C touches the housing's top plate (gameplay_assumption)
# Reed switch angles from home (cam pointing down), measured counterclockwise seen from the left (A-B-C-D). C is opposite A;
# B and D sit symmetrically either side of it, a little above the shaft (OSM Figs 1-31, 2-2; figure estimate).
SWITCH_DEG = {"switch_cluster.switch_b": 117.0, "switch_cluster.switch_c": 180.0, "switch_cluster.switch_d": 243.0}
# The shaft action table.py records; used if the table module did not run (--only).
SHAFT_KEYS = [(1.0, 0.0), (76.0, 360.0)]


def _radial(deg: float) -> tuple[float, float]:
    """(y, z) unit vector of the cam direction after ``deg`` of rotation about -X from pointing down."""
    a = math.radians(deg)
    return (-math.sin(a), -math.cos(a))


def _oriented_box(c: Vec, radial: tuple[float, float], size_x: float, size_t: float, size_r: float) -> Geo:
    """A box in the cam's plane: ``size_r`` along the radial direction, ``size_t`` tangential, ``size_x`` along X."""
    ry, rz = radial
    ty, tz = -rz, ry
    corners: list[Vec] = []
    for sr in (-0.5, 0.5):
        for sx, st in ((-0.5, -0.5), (0.5, -0.5), (0.5, 0.5), (-0.5, 0.5)):
            corners.append((c[0] + sx * size_x,
                            c[1] + st * size_t * ty + sr * size_r * ry,
                            c[2] + st * size_t * tz + sr * size_r * rz))
    return Geo().hexahedron(corners)


def build(ctx: Ctx) -> None:
    b, L, M = ctx.b, ctx.L, MOTIONS
    sx, sy, sz = L.switch_cluster          # on the table shaft axis (y, z = table_shaft_y, table_shaft_z)
    cx = sx + CAM_DX
    rail_x = L.frame_x_c - 0.18 - 0.02     # inner face of the right motor rail on the drive frame (frame.py)
    plate_x = (sx + 0.04, sx + 0.05)       # outboard plate, inboard of the crank plane (tower_x + 0.035)
    y0, y1 = sy - 0.095, sy + 0.10         # clear of the frame's cross member at table_shaft_y - 0.12
    z_top = L.frame_top_z
    z_bot = sz - 0.09
    hole = 0.025                           # half size of the shaft opening in the plate

    # -- switch_cluster.assembly: the housing (switch cluster frame) -----------------------------
    g = Geo()
    g.box_between((rail_x, y0, z_top), (plate_x[1], y1, z_top + 0.008))   # top plate, bolted on the motor rail
    px0, px1 = plate_x
    g.box_between((px0, y0, z_bot), (px1, sy - hole, z_top))               # outboard plate around the shaft
    g.box_between((px0, sy + hole, z_bot), (px1, y1, z_top))
    g.box_between((px0, sy - hole, z_bot), (px1, sy + hole, sz - hole))
    g.box_between((px0, sy - hole, sz + hole), (px1, sy + hole, z_top))
    g.box_between((cx - 0.01, y0, z_bot), (px0, y1, z_bot + 0.008))         # bottom lip
    asm = b.part("switch_cluster.assembly", g, (sx, sy, sz), ctx.obj("pinsetter.assembly"), "painted_steel",
                 collision="trimesh",
                 source=doc(OSM, "2-4", SEC2 + ", Switches A, B, C and D, Figure 2-2 Switch Cluster"),
                 note="Switch cluster housing inside the right frame, on the right end of the table shaft (OSM p.2-4; "
                      "p.1-35 Figure 1-31). Hangs from the drive frame's right motor rail; the shaft passes through its "
                      "outboard plate. Shape and size are gameplay assumptions; origin on the shaft axis.")

    def R(cid: str) -> dict[str, object]:
        return ref(ctx, cid)

    rec = b.records["animations"].get("table.shaft__rotate_clockwise")
    keys = [(float(f), float(v)) for f, v in rec["keys"]] if rec else SHAFT_KEYS
    joint = (cx, sy, sz)

    # -- cam: clamp collar with a fan-shaped lobe pointing down at home ---------------------------
    cg = Geo().ring(0.02, COLLAR_R, 0.02, "X", joint)
    down = _radial(0.0)
    lobe = [(0.022, -0.012), (MAGNET_R[0] + 0.002, -0.022), (MAGNET_R[0] + 0.002, 0.022), (0.022, 0.012)]
    cg.prism(lobe, 0.016, "X", joint)  # local +x of an X-axis prism is world -Z: the lobe points down
    up = _radial(180.0)
    cg.merge(_oriented_box((cx, sy + up[0] * (COLLAR_R + 0.005), sz + up[1] * (COLLAR_R + 0.005)), up,
                           0.012, 0.012, 0.012))  # clamp screw boss (Figure 5-29 item 1)
    cam = b.part("switch_cluster.cam", cg, joint, asm, "machined_steel", collision="convex",
                 source=doc(OSM, "5-26", SEC5 + ", Switch Cluster Cam Timing, Figure 5-29 Cam Position"),
                 note="Clamp-on cam on the table shaft inside the switch cluster; loosen its screw to set the timing "
                      "(OSM p.5-25). At home its lobe points down, with switch A below it (OSM Figs 2-2, 5-29). Turns "
                      "with table.shaft. Its place on the shaft is a figure estimate; shape and size are gameplay "
                      "assumptions.")
    b.pivot(cam, pivot("rotary", "X", -360.0, 360.0, "deg", "home (lobe down)", M["table.shaft_clockwise"],
                       note="Same joint axis and sense as table.shaft (clamped to it). Positive is clockwise seen from the "
                            "left (OSM p.1-4): the magnet passes A-D-C-B (OSM p.2-4 Fig 2-2)."))
    b.action(cam, "rotate_clockwise", "rotation_euler", 0, keys,
             description="One clockwise revolution with the table shaft (same keys as table.shaft__rotate_clockwise): "
                         "the magnet passes A-D-C-B.",
             source=M["table.shaft_clockwise"])

    # -- magnetic switch activator: the magnet on the end of the cam ----------------------------
    mid = (MAGNET_R[0] + MAGNET_R[1]) / 2
    mg = _oriented_box((cx, sy + down[0] * mid, sz + down[1] * mid), down, 0.012, 0.024, MAGNET_R[1] - MAGNET_R[0])
    stem = (0.026 + MAGNET_R[0]) / 2   # carrier from the collar to the magnet, so the part reaches its joint
    mg.merge(_oriented_box((cx, sy + down[0] * stem, sz + down[1] * stem), down, 0.008, 0.008, MAGNET_R[0] - 0.026))
    act = b.part("switch_cluster.magnetic_activator", mg, joint, asm, "sensor", collision="box",
                 source=doc(OSM, "2-4", SEC2 + ", Switches A, B, C and D"),
                 note="The magnet mounted on the end of the actuator (OSM p.2-4); its middle is at the peak of switch "
                      "A's arm at home (OSM p.5-25); here it points down with the cam, over switch A. It closes B, C and D as it passes them (GS-TS p.6-11). Radius and size are "
                      "gameplay assumptions.")
    b.pivot(act, pivot("rotary", "X", -360.0, 360.0, "deg", "home (magnet down, under the shaft)", M["table.shaft_clockwise"],
                       note="Turns with the cam and table.shaft (same axis and sense): positive is clockwise seen from the "
                            "left (OSM p.1-4), magnet order A-D-C-B (Fig 2-2)."))
    b.action(act, "rotate_clockwise", "rotation_euler", 0, keys,
             description="Sweeps past D (frame ~25), C (~38) and B (~52) with the cam during one clockwise table-shaft "
                         "revolution (seen from the left, OSM p.1-4).",
             source=M["table.shaft_clockwise"])

    # -- reed switches B, C, D on holders from the outboard plate ---------------------------------
    for cid, deg in SWITCH_DEG.items():
        r = _radial(deg)
        c = (cx, sy + r[0] * SWITCH_R, sz + r[1] * SWITCH_R)
        sg = _oriented_box(c, r, 0.02, 0.03, 0.012)
        sg.box_between((cx + 0.01, c[1] - 0.005, c[2] - 0.005), (px0, c[1] + 0.005, c[2] + 0.005))  # holder
        letter = cid.rsplit("_", 1)[1].upper()
        b.part(cid, sg, c, asm, "switch_body", collision="box", source=R(cid),
               note=f"Reed switch {letter} on its holder in the switch cluster housing (OSM p.2-4 Figure 2-2, PARTS 42G "
                    f"items 23-24), in the magnet's path {deg:.0f} deg from home, counterclockwise seen from the left. The "
                    "angle is a figure estimate (OSM Figs 1-31, 2-2).")

    ctx.notes.append(f"switch_cluster: cam x {cx:.3f} on the shaft (y {sy:.3f}, z {sz:.3f}); reed switches at r {SWITCH_R} m, "
                     + ", ".join(f"{k.rsplit('_', 1)[1].upper()} {v:.0f} deg" for k, v in SWITCH_DEG.items()))
