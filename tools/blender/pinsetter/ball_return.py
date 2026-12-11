"""The ball pit (ball_return.*) and the ball accelerator (ball_accelerator.*), 13 registry components.

The ball pit (OSM p.1-5 to 1-7) is the transport band on the pit floor between the kickbacks and
the ball cushion hanging across the pit in front of the elevator. The cushion guides the ball to
the ball door in the ball-return (+X) kickback (OSM p.1-6, p.5-8). The ball accelerator (OSM p.1-8)
stands between the two pinsetters of the lane pair, under the ball-return kickbacks at
``L.accel_x``. Its flat belt runs on a front drum and on a rear drum that holds the three-phase motor
(OSM p.2-26). The belt grips the ball against the ball track rods and sends it forward to the
transition track and the return track.

Hierarchy (registry). ``ball_return.assembly`` and ``ball_accelerator.assembly`` are static meshes.
They carry the parts that have no registry ID: band side frames, rollers and support boards, cushion
bearing blocks and shock absorber, accelerator frame, ball track rods, tension bar and spring,
locking-bolt housing and the ball door shaft brackets. The registry makes the ball door solenoid a
child of the ball door, so it rides the door. The band, the band drive belt, the flat belt and the
front drum get pivot records but no actions (loops, and a drum that turns only with its loop). The
ball door opens (MOTIONS), the cushion swings back on impact (OSM p.1-6), and the locking solenoid
pulls the bolt down (OSM p.1-9).

Positions come from the Layout. The other literals here are figure estimates, read from OSM
Figures 1-2 to 1-5, 5-7 and 5-12, or gameplay assumptions, and each one says which.
"""

from __future__ import annotations

import math
from typing import Sequence

from bslib.build import Geo
from pinsetter.common import MOTIONS, OSM, PARTS, Ctx, Vec, cable_geo, doc, pivot, ref

# -- transport band ------------------------------------------------------------------------------
# PARTS p.6B item 1 prints only 'Transport Band Belt (2450 mm x 1440 mm)'; taking 1440 mm as the width (it must fit
# between the kickbacks) is a reading, not a printed fact. Neither value is in dimensions.json: figure estimates.
BAND_HALF = 0.72        # half of 1440 mm: figure estimate
BAND_LOOP = 2.45        # 2450 mm loop, used only as the band's travel per loop: figure estimate
BELT_T = 0.005          # band thickness: gameplay_assumption
ROLLER_R = 0.045        # roller radius: gameplay_assumption (the loop must clear the pit floor below the band top)
SIDE_X0, SIDE_X1 = 0.724, 0.732   # band side frame plates, |x| (figure estimate, OSM Fig 1-3; inside the kickbacks)
# V-belt pulley on the rear roller end (OSM Fig 1-3 item 5, drawn for a right pinsetter). The side is a
# gameplay_assumption: -x (outboard) matches distributor.py; OSM Fig 1-8 puts the T-band drive pulley at the pin-10 (+x) end.
VPULLEY_X = -0.743      # gameplay_assumption; inside the frame tube at |x| 0.756
# the transport band drive assembly that the V-belt comes down from (OSM p.5-7 Figure 5-5) is built by
# distributor.py (distributor.transport_drive) at x VBELT_X, y rear shaft + TDRIVE_DY, z TDRIVE_Z; mirrored here.
# The belt sits on the outboard half of that pulley (x -0.733..-0.725) so it passes outside the cushion board (|x| 0.725).
DRIVE_ASM_X, DRIVE_ASM_DY, DRIVE_ASM_Z = -0.729, 0.20, 0.60   # gameplay_assumption (distributor.py VBELT_X, TDRIVE_DY, TDRIVE_Z)
VPULLEY_R = 0.04        # gameplay_assumption; the same radius as distributor.py's V pulley
DRIVE_BELT_W = 0.008    # gameplay_assumption
LANE_PIT_FACE_T = 0.02  # gameplay_assumption copied from build_lane.py (pit front face under the tail plank); the band starts behind it
# -- ball cushion --------------------------------------------------------------------------------
CUSH_HALF = 0.725       # board half width: figure estimate (scout ~1.45 m, OSM Fig 1-2)
CUSH_BOTTOM_ABOVE_BAND = 0.13   # lying pins pass under the flaps (OSM p.1-6): gameplay_assumption
CUSH_TOP = 0.40         # board top: figure estimate (scout board ~0.6 m tall)
CUSH_PIVOT_Z = 0.70     # pillow-block axis near the frame top: figure estimate (OSM Fig 1-2; Working Areas side view)
CUSH_PIVOT_DY = 0.075   # pivot behind the cushion face: figure estimate, keeps the frame ahead of the elevator
CUSH_SWING = 4.0        # deg rearward on impact: gameplay_assumption
# -- ball door (OSM Figs 1-4, 1-5, 5-12) --------------------------------------------------------
DOOR_R = 0.15           # door disc radius: figure estimate (Fig 1-4, ~0.30 m)
DOOR_T = 0.015          # gameplay_assumption
DOOR_Z_ABOVE_BAND = 0.17  # door centre above the band top: figure estimate (scout z -0.15)
DOOR_FLAT = 0.135       # flat bottom of the disc below its centre (Fig 5-12): figure estimate
DOOR_ARM = 0.38         # vertical shaft behind the door centre: figure estimate (Fig 1-4 ~0.37 m, Fig 5-12 ~0.42 m)
DOOR_OPEN = 20.0        # deg; the far edge then stays inside the accelerator: gameplay_assumption
SOL_DY, SOL_Z = -0.09, 0.38   # locking solenoid forward of / above the door: figure estimate (Fig 1-4 item 8)
SOL_R, SOL_LEN = 0.018, 0.05  # coil can: gameplay_assumption (common.solenoid_geo proportions)
PLUNGER_R = 0.006       # gameplay_assumption
# -- ball accelerator (OSM Fig 1-4, p.5-13, p.5-14) -----------------------------------------------
ACC_HALF = 0.10         # frame half width about L.accel_x: fits between the kickbacks of the pair (gameplay_assumption)
# The ball (217 mm) is as wide as the gap between the kickbacks of the pair, so no frame member may stand beside it below
# the belt: the top beams hang from the left pinsetter's side frame base rail (straps) and stand on posts only behind
# the ball door. gameplay_assumption (OSM p.1-8 says only that the accelerator is mounted between the two pinsetters).
STRAP_W = 0.02          # hanger strap width: gameplay_assumption
DRUM_R = 0.105          # front and rear drum radius: figure estimate (Fig 1-4, ~0.21 m)
DRUM_W = 0.15           # drum width: gameplay_assumption (not shown)
FLAT_BELT_W = 0.13      # flat belt width: gameplay_assumption (not printed)
FLAT_BELT_T = 0.006     # gameplay_assumption
RAIL_Z0, RAIL_Z1 = 0.22, 0.26   # frame top beams: figure estimate (Fig 1-4)
LEVER_TOP = 0.42        # pivot levers (front yoke) reach the tension spring: figure estimate (Fig 1-4, ~0.4 m)
SPRING_LEN = 0.185      # figure estimate: OSM p.5-13 prints ~185 mm hook to hook at proper tension; not in dimensions.json
TRACK_AHEAD = 0.33      # ball track rods run this far ahead of the front drum: figure estimate (Fig 1-4)
ROD_X = (-0.04, 0.04)   # ball track rods either side of the centre line: gameplay_assumption
ROD_R = 0.008           # gameplay_assumption


def _disc_yz(g: Geo, x0: float, x1: float, yc: float, zc: float, r: float, flat: float, n: int = 32) -> Geo:
    """A door leaf: a disc in the YZ plane between x0 and x1 with its bottom cut flat ``flat`` below the centre."""
    outline: list[tuple[float, float]] = []
    for i in range(n):
        a = 2 * math.pi * i / n
        outline.append((yc + r * math.cos(a), max(zc + r * math.sin(a), zc - flat)))
    clean: list[tuple[float, float]] = []
    for p in outline:  # the flat cut can make neighbours coincide
        if not clean or math.dist(p, clean[-1]) > 1e-6:
            clean.append(p)
    if math.dist(clean[0], clean[-1]) <= 1e-6:
        clean.pop()
    m = len(clean)
    verts = [(x0, y, z) for y, z in clean] + [(x1, y, z) for y, z in clean]
    faces: list[Sequence[int]] = [list(reversed(range(m))), list(range(m, 2 * m))]
    for i in range(m):
        j = (i + 1) % m
        faces.append((i, j, m + j, m + i))
    return g.raw(verts, faces)


def _helix_y(c: Vec, length: float, radius: float, turns: int, wire: float) -> Geo:
    """A coil spring along +Y starting at ``c``."""
    pts: list[Vec] = []
    steps = turns * 8
    for k in range(steps + 1):
        a = 2 * math.pi * k / 8
        pts.append((c[0] + radius * math.cos(a), c[1] + length * k / steps, c[2] + radius * math.sin(a)))
    return Geo().polyline_tube(pts, wire, 6)


def build(ctx: Ctx) -> None:
    b, L, f = ctx.b, ctx.L, ctx.f
    M = MOTIONS

    def R(cid: str, page: str | None = None) -> dict[str, object]:
        return ref(ctx, cid, page)

    kb = f.kickback_half_spacing
    kb_t = b.dim("lane.kickback_thickness")
    tail = b.dim("lane.tail_plank_thickness")
    ball_d = b.dim("ball.diameter")
    floor = f.floor_z

    # ============================================================================================
    # Ball pit: transport band
    # ============================================================================================
    pit_face = f.pit_edge_y + tail + LANE_PIT_FACE_T
    y_band0 = max(L.band_y0, pit_face + 0.005)   # behind the lane's pit front face (consistency)
    roll_z = L.band_z - BELT_T - ROLLER_R
    c1 = (0.0, y_band0 + BELT_T + ROLLER_R, roll_z)
    c2 = (0.0, L.band_y1 - BELT_T - ROLLER_R, roll_z)
    band_c = (0.0, (c1[1] + c2[1]) / 2, L.band_z)

    pit = Geo()
    for sx in (-1.0, 1.0):  # side frames (OSM Fig 1-3 item 7) with the roller slots, standing on the pit floor
        xa, xb = sorted((sx * SIDE_X0, sx * SIDE_X1))
        pit.box_between((xa, max(c1[1] - 0.07, pit_face), floor), (xb, c2[1] + 0.07, roll_z + 0.035))  # butts the pit face
        for yy in (c1[1] + 0.10, c2[1] - 0.10):  # frame feet
            pit.box_between((xa, yy - 0.03, floor), (xb, yy + 0.03, floor + 0.02))
    for c in (c1, c2):  # front (fixed) and rear (adjustable) rollers: turn with the band, not animated
        pit.cylinder(ROLLER_R, 2 * SIDE_X1, "X", c, segments=24)
    # front (flat) and rear support boards inside the loop, under the top run (OSM Fig 1-3 items 3, 6)
    board_top = roll_z + ROLLER_R - 0.002
    y_mid = (c1[1] + c2[1]) / 2
    pit.box_between((-BAND_HALF + 0.01, c1[1] + ROLLER_R + 0.01, board_top - 0.025), (BAND_HALF - 0.01, y_mid - 0.005, board_top))
    pit.box_between((-BAND_HALF + 0.01, y_mid + 0.005, board_top - 0.025), (BAND_HALF - 0.01, c2[1] - ROLLER_R - 0.01, board_top))
    # "V" belt drive pulley on the outboard (-x) end of the rear roller (OSM Fig 1-3 item 5)
    pit.cylinder(VPULLEY_R, 0.012, "X", (VPULLEY_X, c2[1], roll_z), segments=24)
    pit.cylinder(0.01, abs(VPULLEY_X) - SIDE_X1 + 0.006, "X", ((VPULLEY_X - SIDE_X1) / 2, c2[1], roll_z), segments=12)

    # ball cushion supports: pillow-block bearings near the frame top on both sides, fixed to the
    # side frames' rear posts, and the shock absorber on the ball-return side (OSM Fig 1-2 items 5-6)
    face = L.cushion_y
    py, pz = face + CUSH_PIVOT_DY, CUSH_PIVOT_Z
    for sx in (-1.0, 1.0):
        xa, xb = sorted((sx * 0.71, sx * 0.75))
        pit.box_between((xa, py - 0.03, pz - 0.05), (xb, py + 0.03, pz + 0.03))
        xa, xb = sorted((sx * 0.75, sx * L.frame_x_in))
        pit.box_between((xa, py - 0.02, pz - 0.04), (xb, py + 0.02, pz + 0.02))  # plate to the frame post
    shock = (0.64, py, pz + 0.13)
    pit.cylinder(0.018, 0.14, "Z", shock, segments=16)
    pit.box_between((0.63, py - 0.01, pz + 0.195), (L.frame_x_in, py + 0.01, pz + 0.215))

    br_asm = b.part("ball_return.assembly", pit, band_c, ctx.obj("pinsetter.assembly"), "painted_steel",
                    collision="trimesh",
                    source=doc(OSM, "1-5", "Section 1 Operations, Pinsetter Description, Ball Pit"),
                    note="Static ball pit structure: transport band side frames, front and rear rollers, support boards and "
                         "the V-belt drive pulley (OSM p.1-7 Figure 1-3); cushion pillow blocks and shock absorber (OSM p.1-6 "
                         "Figure 1-2). The rollers turn with the band in the machine but have no registry ID, so they are not "
                         "animated. The rear board's taper at the ball door is not modelled. Origin: band top centre. Every size "
                         "and position is a figure estimate or gameplay_assumption.")

    band = Geo().loop_belt(c1, c2, ROLLER_R, 2 * BAND_HALF, BELT_T, "X", segments=12)
    tb = b.part("ball_return.transport_band", band, band_c, br_asm, "belt_rubber", collision="box",
                source=doc(OSM, "1-7", "Section 1 Operations, Transport Band, Figure 1-3"),
                note=f"Band loop on the pit floor between the kickbacks, {2 * BAND_HALF:.2f} m wide (PARTS p.6B prints 2450 x 1440 mm; "
                     "1440 mm read as the width). "
                     f"Front roller behind the lane's pit front face (y {c1[1] - ROLLER_R:.3f}; Layout band_y0 is "
                     f"{L.band_y0:.3f}), rear roller at Layout band_y1, under the elevator mouth. The modelled loop is shorter "
                     "than a 2450 mm loop.")
    b.pivot(tb, pivot("linear", "Y", 0.0, BAND_LOOP, "m", "running whenever the distributor motor runs",
                      M["ball_return.transport_band"],
                      note="A loop: the top run moves rearward (+Y), carrying pins to the elevator and holding the ball against "
                           "the cushion (OSM p.1-7). No action; Track 3 scrolls it. Travel = one 2450 mm loop (PARTS p.6B; figure estimate)."))

    # transport band drive belt: the V-belt from the transport band drive assembly down to the V pulley
    # on the rear roller (OSM p.5-7 Figure 5-5 item 2; OSM Fig 1-3 item 5). The green round belt from the
    # rear distributor shaft to the drive assembly is part of distributor.transport_drive.
    top = (DRIVE_ASM_X, L.dist_rear_shaft_y + DRIVE_ASM_DY, DRIVE_ASM_Z)
    low = (VPULLEY_X, c2[1], roll_z)
    db_geo = Geo().loop_belt(low, top, VPULLEY_R, DRIVE_BELT_W, 0.005, "X", segments=12)
    db_loop = 2 * math.dist(low, top) + 2 * math.pi * VPULLEY_R
    db_c = ((low[0] + top[0]) / 2, (low[1] + top[1]) / 2, (low[2] + top[2]) / 2)
    db = b.part("ball_return.transport_band_drive_belt", db_geo, db_c, tb, "belt_rubber", collision="convex",
                source=R("ball_return.transport_band_drive_belt"),
                note="V-belt from the transport band drive assembly (distributor.transport_drive, OSM p.5-7 Figure 5-5) down to "
                     "the V pulley on the outboard (-x) end of the band's rear roller (OSM Figure 1-3 item 5, drawn for a right "
                     "pinsetter, mirrored here). The upper pulley belongs to the distributor's drive assembly; its position is "
                     "copied from distributor.py and is a gameplay_assumption.")
    b.pivot(db, pivot("linear", "Y", 0.0, round(db_loop, 3), "m", "running with the distributor motor",
                      M["ball_return.transport_band"],
                      note="A loop running along its diagonal (the axis names the dominant direction). No action. Travel = one "
                           "loop of the modelled belt."))

    # ============================================================================================
    # Ball cushion: pivoting frame, boards, rubber facing, impact strips, flaps (OSM p.1-6 Fig 1-2)
    # ============================================================================================
    zb = L.band_z + CUSH_BOTTOM_ABOVE_BAND
    cg = Geo()
    # lower (ball) board; its back stays ahead of elevator.py's pin feed deflector tips (y elevator_y0 - 0.06)
    cg.box_between((-CUSH_HALF, face + 0.012, zb), (CUSH_HALF, face + 0.040, 0.10))
    cg.box_between((-CUSH_HALF, face + 0.02, 0.12), (CUSH_HALF, face + 0.05, CUSH_TOP))           # upper board
    for x in (-0.45, -0.15, 0.15, 0.45):                                                        # impact strips
        cg.box_between((x - 0.012, face - 0.004, zb + 0.01), (x + 0.012, face, 0.09))
    cg.box_between((-0.70, py - 0.025, pz - 0.025), (0.70, py + 0.025, pz + 0.025))              # square tube
    for x in (-0.45, 0.0, 0.45):                                                                # frame arms
        cg.box_between((x - 0.015, face + 0.040, zb + 0.04), (x + 0.015, py + 0.0, pz))
    for sx in (-1.0, 1.0):                                                                     # axle stubs
        cg.cylinder(0.015, 0.06, "X", (sx * 0.72, py, pz), segments=16)
    cg.box_between((0.625, py - 0.02, pz + 0.025), (0.655, py + 0.02, pz + 0.06))                # shock lug
    cush = b.part("ball_return.ball_cushion", cg, (0.0, py, pz), br_asm, "pit_cushion", collision="convex",
                  collision_geo=Geo().box_between((-CUSH_HALF, face - 0.004, zb), (CUSH_HALF, face + 0.044, CUSH_TOP)),
                  source=doc(OSM, "1-6", "Section 1 Operations, Ball Cushion, Figure 1-2"),
                  note="Cushion boards on a frame that pivots about a lateral axis at the pillow blocks. The face is at Layout "
                       "cushion_y, about 5 mm in front of the ball door protector ring (OSM p.5-8, Figure 5-7). Collision is the "
                       "board only, so pins can pass under the flaps (OSM p.1-6). The board's slight lean in Figure 5-7 is not "
                       "modelled.")
    facing = Geo().box_between((-CUSH_HALF, face, zb), (CUSH_HALF, face + 0.012, 0.10))
    b.extra_mesh(cush, 1, facing, "rubber")
    flaps = Geo()
    for k in range(6):  # check-valve flaps at the bottom, near the accelerator (+x)
        x = 0.10 + k * 0.095
        flaps.box_between((x, face + 0.02, L.band_z + 0.008), (x + 0.085, face + 0.03, zb + 0.02))
    b.extra_mesh(cush, 2, flaps, "rubber")
    b.pivot(cush, pivot("rotary", "X", 0.0, CUSH_SWING, "deg", "forward, against the adjusting bolt stop (OSM p.5-8)",
                        doc(OSM, "1-6", "Section 1 Operations, Ball Cushion"),
                        note="Positive = bottom swings rearward on ball impact; the shock absorber returns it forward (OSM p.1-6). "
                             "The angle is a gameplay_assumption."))
    b.action(cush, "absorb_impact", "rotation_euler", 0, [(1, 0.0), (4, CUSH_SWING), (16, 0.0)],
             description="The ball hits the cushion, which swings back on its pivoting frame; the shock absorber returns it "
                         "to its forward position.",
             source=doc(OSM, "1-6", "Section 1 Operations, Ball Cushion"))

    # ============================================================================================
    # Ball accelerator (OSM p.1-8 Figure 1-4)
    # ============================================================================================
    ax = L.accel_x
    x0, x1 = ax - ACC_HALF, ax + ACC_HALF
    y_fd, y_rd, zd = L.accel_y0, L.accel_y1, L.accel_z      # front drum, rear drum (motor), drum axis height
    y_af = y_fd - TRACK_AHEAD                               # front end of the ball track rods
    yd = L.ball_door_y
    x_door0 = kb + kb_t + 0.004                             # just outside the lane's solid kickback (see notes)
    x_door1 = x_door0 + DOOR_T
    zdoor = L.band_z + DOOR_Z_ABOVE_BAND
    xs, ys = x_door1 + 0.03, yd + DOOR_ARM                  # ball door shaft (vertical)
    y_ar = ys + 0.045                                       # rear end of the accelerator frame
    sol_c = (ax, yd + SOL_DY, SOL_Z)

    ag = Geo()
    ag.box_between((x0, y_af, floor), (x1, y_ar, floor + 0.01))                      # bottom accelerator plate
    rail_y0 = y_fd + 0.045
    for xa, xb in ((x0, x0 + 0.025), (x1 - 0.025, x1)):                               # frame top beams
        ag.box_between((xa, rail_y0, RAIL_Z0), (xb, y_ar, RAIL_Z1))
    # rear posts behind the ball door, out of the ball's path (the ball enters at the door and rolls forward)
    for xa, xb in ((x0, x0 + 0.02), (x1 - 0.02, x1)):
        ag.box_between((xa, y_ar - 0.025, floor + 0.01), (xb, y_ar - 0.005, RAIL_Z0))
    # hanger straps from the top beams up to the left side frame's base rail, with a cross tie between the beams
    # (above the ball and the belt); see STRAP_W
    rail_z = L.frame_base_z
    for yp in (y_fd + 0.35, L.H + 0.40, y_rd + 0.20):
        ag.box_between((x0, yp - STRAP_W / 2, RAIL_Z1), (x0 + 0.01, yp + STRAP_W / 2, rail_z + 0.04))
        ag.box_between((L.frame_x_out - 0.005, yp - STRAP_W / 2, rail_z + 0.03), (x0 + 0.01, yp + STRAP_W / 2, rail_z + 0.04))
        ag.box_between((x0, yp - STRAP_W / 2, RAIL_Z1 - 0.015), (x1, yp + STRAP_W / 2, RAIL_Z1))
    # rear drum (motor) support brackets
    for xa, xb in ((x0, x0 + 0.012), (x1 - 0.012, x1)):
        ag.box_between((xa, y_rd - 0.03, zd - 0.03), (xb, y_rd + 0.03, RAIL_Z0))
    # ball track rods (OSM Fig 1-4 item 4): low under the rear drum, a hump under the belt where the
    # ball is gripped, and a ramp from the ball door down toward the rear drum (figure estimate)
    lower_run = zd - DRUM_R - FLAT_BELT_T
    ball_on_rods = math.sqrt((ball_d / 2 + ROD_R) ** 2 - ROD_X[1] ** 2) + ball_d / 2  # rod centre to ball top
    grip = lower_run + 0.016 - ball_on_rods  # rod centre where the belt squeezes the ball ~16 mm (gameplay_assumption)
    profile = [(y_af, -0.30), (y_fd + 0.20, grip), (L.H + 0.70, grip), (y_rd + 0.05, -0.33),
               (yd - DOOR_R, -0.32), (yd + DOOR_R + 0.03, -0.31)]
    for dx in ROD_X:
        pts = [(ax + dx, yy, zz) for yy, zz in profile]
        ag.polyline_tube(pts, ROD_R, 8)
        for yy, zz in profile[:-1]:  # hangers down to the plate
            ag.box_between((ax + dx - 0.006, yy - 0.006, floor + 0.01), (ax + dx + 0.006, yy + 0.006, zz - ROD_R))
    # tension bar from the spring at the front levers back to the rear of the frame (OSM p.5-13)
    y_spring1 = y_fd + 0.03 + SPRING_LEN
    y_bar1 = y_rd + 0.17
    ag.merge(_helix_y((ax, y_fd + 0.03, LEVER_TOP), SPRING_LEN, 0.022, 12, 0.004))
    ag.rod((ax, y_spring1, LEVER_TOP), (ax, y_bar1, LEVER_TOP), 0.006)
    ag.box_between((x0, y_bar1 - 0.015, RAIL_Z0), (x1, y_bar1 + 0.015, RAIL_Z1))      # rear cross member
    ag.box_between((ax - 0.012, y_bar1 - 0.012, RAIL_Z1), (ax + 0.012, y_bar1 + 0.012, LEVER_TOP + 0.02))
    ag.box_between((ax - 0.03, y_bar1 - 0.02, LEVER_TOP - 0.02), (ax + 0.03, y_bar1 + 0.0, LEVER_TOP + 0.02))  # tension nuts
    # locking bolt assembly housing on the frame above the door (OSM Fig 1-4 item 8, p.5-12), with the solenoid's coil
    # can hanging under it: the coil is bolted to the frame and only the plunger and locking bolt move (OSM Figure 1-5)
    ag.box_between((sol_c[0] - 0.04, sol_c[1] - 0.04, sol_c[2] + 0.025), (sol_c[0] + 0.04, sol_c[1] + 0.04, 0.62))
    ag.cylinder(SOL_R, SOL_LEN, "Z", sol_c, segments=24)
    ag.box_between((sol_c[0] + 0.04, sol_c[1] - 0.02, RAIL_Z1), (x1 - 0.01, sol_c[1] + 0.02, 0.62))
    # ball door shaft brackets (OSM Fig 5-12 items 3, 5)
    ag.box_between((xs + 0.015, ys + 0.015, floor + 0.01), (xs + 0.035, ys + 0.035, RAIL_Z0))
    for zz in (zdoor - 0.225, zdoor + 0.205):
        ag.box_between((xs - 0.015, ys - 0.015, zz), (xs + 0.035, ys + 0.035, zz + 0.02))
    acc = b.part("ball_accelerator.assembly", ag, (ax, (y_fd + y_rd) / 2, zd), br_asm, "frame_steel",
                 collision="trimesh",
                 source=doc(OSM, "1-8", "Section 1 Operations, Ball Accelerator, Figure 1-4"),
                 note="Static accelerator frame between the two pinsetters of the pair: bottom plate, top beams, ball track rods "
                      "with their hangers, the tension bar with its spring (printed 185 mm hook to hook, OSM p.5-13), the locking "
                      "bolt housing (mounted to the frame, OSM p.5-12) and the ball door shaft brackets. Shared by both lanes. "
                      "Origin between the drums. Every size and position is a figure estimate or gameplay_assumption.")

    # rear drum with the built-in three-phase motor (OSM p.1-8, p.2-26)
    rd = (ax, y_rd, zd)
    mg = Geo().cylinder(DRUM_R, DRUM_W, "X", rd, segments=32)
    mg.cylinder(0.05, x1 - x0 - 0.024, "X", rd, segments=16)  # end bells and axle into the brackets
    mot = b.part("ball_accelerator.motor", mg, rd, acc, "motor_housing", collision="convex",
                 source=doc(OSM, "2-26", "Section 2 Electronics, Switches, Solenoids and Motors, Ball Accelerator Motor"),
                 note="Rear drum with the motor inside; it runs continuously while either pinsetter runs (OSM p.2-26). The "
                      "registry has movable: false, so the drum gets no pivot even though it turns.")
    tbox = (ax + 0.02, L.H + 1.69, RAIL_Z1 + 0.035)  # terminal box on the frame top at the rear: figure estimate
    b.extra_mesh(mot, 1, Geo().box((0.14, 0.06, 0.07), tbox), "connector")
    lead = [(x1 - 0.018, y_rd + 0.035, zd + 0.02), (x1 - 0.018, y_rd + 0.035, RAIL_Z0 - 0.02),
            (ax + 0.018, y_rd + 0.13, RAIL_Z0 - 0.02), (ax + 0.018, y_rd + 0.13, RAIL_Z1 + 0.03),
            (ax + 0.018, tbox[1] - 0.03, RAIL_Z1 + 0.03)]  # drum cable out of the +x end bell, between the beams
    b.extra_mesh(mot, 2, cable_geo(lead, 0.005), "wire_black")

    # front drum ("front pulley" in GS-TS p.6-20) and its pivot levers (the "front yoke")
    fd = (ax, y_fd, zd)
    pg = Geo().cylinder(DRUM_R, DRUM_W, "X", fd, segments=32)
    for s in (-1.0, 1.0):
        pg.cylinder(DRUM_R * 0.5, 0.01, "X", (ax + s * (DRUM_W / 2 + 0.004), y_fd, zd), segments=16)
    fp = b.part("ball_accelerator.front_pulley", pg, fd, acc, "machined_steel", collision="convex",
                source=R("ball_accelerator.front_pulley"),
                note="Front drum of the flat belt (OSM Figure 1-4 item 2). It is an idler turning on the yoke axle.")
    b.pivot(fp, pivot("rotary", "-X", 0.0, 360.0, "deg", "turning with the belt", M["ball_accelerator.flat_belt"],
                      note="Seen from +x the drum turns so the lower belt run moves forward (-Y), as the arrows in Figure 1-4 "
                           "show. No action: the drum turns only with the belt, which is a loop (and the rear drum is static "
                           "in the registry). Speed is a gameplay_assumption."))

    yk = Geo()
    for xa in (x0 + 0.006, x1 - 0.016):
        yk.box_between((xa, y_fd - 0.025, zd - 0.03), (xa + 0.01, y_fd + 0.025, LEVER_TOP + 0.015))
        yk.box_between((xa, y_fd + 0.025, RAIL_Z0), (xa + 0.01, rail_y0, RAIL_Z1))  # pinned to the frame beams
    yk.cylinder(0.012, x1 - x0 - 0.012, "X", fd, segments=12)                       # axle
    yk.cylinder(0.01, x1 - x0 - 0.012, "X", (ax, y_fd, LEVER_TOP), segments=12)     # spring cross pin
    b.part("ball_accelerator.front_yoke", yk, fd, acc, "painted_steel", collision="convex",
           source=R("ball_accelerator.front_yoke"),
           note="The two pivot levers that carry the front drum axle: GS-TS p.6-20 'both yoke halves'. OSM p.5-14 Figure "
                "5-15 calls them pivot levers, and they are tapped to align the belt. Height is a figure estimate (Figure 1-4).")

    fb = Geo().loop_belt(fd, rd, DRUM_R, FLAT_BELT_W, FLAT_BELT_T, "X", segments=16)
    fbc = (ax, (y_fd + y_rd) / 2, zd)
    flat = b.part("ball_accelerator.flat_belt", fb, fbc, acc, "belt_rubber", collision="box",
                  source=doc(OSM, "1-8", "Section 1 Operations, Ball Accelerator, Figure 1-4 item 7"),
                  note="Flat belt on the front and rear drums. The ball is gripped between its lower run and the ball track rods "
                       "(OSM p.1-8). Width is not printed.")
    loop_len = 2 * (y_rd - y_fd) + 2 * math.pi * DRUM_R
    b.pivot(flat, pivot("linear", "Y", 0.0, round(loop_len, 3), "m", "running whenever either pinsetter runs (OSM p.2-26)",
                        M["ball_accelerator.flat_belt"],
                        note="A loop: the upper run moves rearward (+Y) and the lower run forward (Figure 1-4 arrows). No action. "
                             "Travel = one loop of the modelled belt."))

    # AS cable: from the terminal box forward along the frame and across to the Nexgen box (OSM p.2-26:
    # the overload is monitored through the 'AS' cable)
    nx, ny, nz = L.nexgen_center
    sxn, syn, szn = L.nexgen_size
    route: list[Vec] = [(tbox[0] + 0.009, tbox[1] - 0.03, tbox[2]), (ax + 0.029, tbox[1] - 0.06, 0.30),
                        (ax + 0.029, y_fd - 0.12, 0.30), (ax + 0.029, L.y_front + 0.08, 0.32),
                        (nx + sxn / 2 + 0.17, ny + 0.02, nz - 0.17), (nx + sxn / 2 + 0.005, ny, nz - 0.17)]
    b.part("ball_accelerator.as_cable", cable_geo(route, 0.005), route[0], acc, "wire_grey", collision=None,
           source=R("ball_accelerator.as_cable"),
           note="AS cable from the accelerator terminal box to the right-hand face of the Nexgen box. The route between "
                "its ends is not drawn in any document, so it is a gameplay_assumption.")

    # transition track: two rods on stands from the end of the ball track rods forward (PARTS p.6D item 24). The stands
    # stay below the ball (the 217 mm ball fills the gap between the kickbacks of the pair): gameplay_assumption.
    tz = -0.30  # rod height at the accelerator's front end (Layout comment: transition_y ... z -0.30)
    tg = Geo()
    for dx in ROD_X:
        tg.rod((ax + dx, y_af, tz), (ax + dx, L.transition_y, tz), ROD_R, 8)  # abuts the accelerator's ball track rods
    for yy in (y_af - 0.01, L.transition_y + 0.02):
        tg.box_between((ax - 0.06, yy - 0.008, tz - ROD_R - 0.012), (ax + 0.06, yy + 0.008, tz - ROD_R))
        for xx in (ax - 0.06, ax + 0.06):
            tg.box_between((xx - 0.006, yy - 0.008, floor), (xx + 0.006, yy + 0.008, tz - ROD_R - 0.012))
    rods_col = Geo().box_between((ax + ROD_X[0] - ROD_R, L.transition_y, tz - ROD_R), (ax + ROD_X[1] + ROD_R, y_af, tz + ROD_R))
    b.part("ball_return.transition_track", tg, (ax, L.transition_y, tz), br_asm, "machined_steel", collision="box",
           collision_geo=rods_col,
           source=doc(PARTS, "6D", "Ball Accelerator, item 24 Transition Track (GS Accelerators to Return Track)"),
           note="Two parallel rods on stands from the front end of the accelerator's ball track toward the return track, "
                "under the capping (GS-TS p.6-13: the capping is removed to retrieve a ball that fell off it). Placing it at the "
                "front end follows from its name. Position is a figure estimate; the stands are a gameplay_assumption. "
                "Collision is the rods only, so a ball rolls on it.")

    # ============================================================================================
    # Ball door and its locking solenoid (OSM p.1-9 Figure 1-5, p.5-11 Figure 5-12, p.5-12)
    # ============================================================================================
    dg = Geo()
    _disc_yz(dg, x_door0, x_door1, yd, zdoor, DOOR_R, DOOR_FLAT)
    lever_y = yd + SOL_DY
    rim_z = zdoor + math.sqrt(DOOR_R ** 2 - SOL_DY ** 2)
    dg.box_between((x_door0, lever_y - 0.02, rim_z - 0.03), (x_door1 + 0.02, lever_y + 0.02, rim_z))   # door lever
    dg.box_between((x_door1, yd + 0.08, zdoor - 0.02), (x_door1 + 0.02, ys - 0.01, zdoor + 0.02))      # door arm
    dg.box_between((x_door1, ys - 0.02, zdoor - 0.025), (xs + 0.012, ys + 0.012, zdoor + 0.025))        # arm hub
    dg.cylinder(0.012, 0.42, "Z", (xs, ys, zdoor), segments=16)                                          # door shaft
    door = b.part("ball_return.ball_door", dg, (xs, ys, zdoor), br_asm, "painted_steel", collision="convex",
                  collision_geo=_disc_yz(Geo(), x_door0, x_door1, yd, zdoor, DOOR_R, DOOR_FLAT),
                  source=doc(OSM, "1-9", "Section 1 Operations, Figure 1-5 Ball Door Assembly"),
                  note="Door leaf with a flat bottom, its lever and its arm on the vertical ball door shaft behind it (OSM "
                       "Figures 1-4 and 5-12). Origin on the shaft. The leaf sits in the ball-return kickback plane, just "
                       "outside the lane model's solid kickback; the real kickback has the door opening and its protector ring "
                       "(OSM p.5-11).")
    btn = Geo().box_between((x_door0 - 0.004, yd - 0.03, zdoor + 0.085), (x_door0, yd + 0.03, zdoor + 0.115))
    b.extra_mesh(door, 1, btn, "plastic_black")  # the button at the top of the door (OSM p.1-9)
    b.pivot(door, pivot("rotary", "Z", 0.0, DOOR_OPEN, "deg", "closed", M["ball_return.ball_door"],
                        note="Positive swings the leaf into the accelerator (+X) about the vertical shaft. It opens only when the "
                             "ball presses the button; the closing spring shuts it (OSM p.1-9). The angle is a gameplay_assumption."))
    b.action(door, "open_close", "rotation_euler", 2, [(1, 0.0), (8, DOOR_OPEN), (30, DOOR_OPEN), (40, 0.0)],
             description="The ball presses the button and pushes the door open into the accelerator, then the closing spring "
                         "shuts it (OSM p.1-9).",
             source=M["ball_return.ball_door"])

    # the moving part: plunger (through the static coil can in ball_accelerator.assembly), link and locking bolt
    sg = Geo().cylinder(PLUNGER_R, SOL_LEN + 0.03, "Z", (sol_c[0], sol_c[1], sol_c[2] + 0.005), segments=12)
    bolt_x = x_door1 + 0.035
    link_z = sol_c[2] - 0.035
    sg.box_between((bolt_x - 0.006, sol_c[1] - 0.008, link_z - 0.006), (sol_c[0] + 0.004, sol_c[1] + 0.008, link_z + 0.006))
    # locking bolt: its lower end overlaps the door lever by 10 mm at rest, so pushing the door makes the lever hit it
    # (OSM p.1-9); the button lowering the lever under it (2-4 mm clearance, OSM p.5-12) is not modelled
    sg.box_between((bolt_x - 0.008, sol_c[1] - 0.01, rim_z - 0.01), (bolt_x + 0.008, sol_c[1] + 0.01, link_z))
    sg.box_between((sol_c[0] - 0.004, sol_c[1] - 0.004, link_z), (sol_c[0] + 0.004, sol_c[1] + 0.004, sol_c[2] - 0.02))
    sol = b.part("ball_return.ball_door_solenoid", sg, sol_c, door, "machined_steel", collision="convex",
                 source=doc(OSM, "2-19", "Section 2 Electronics, Switches, Solenoids and Motors, Ball Door Solenoid, Figure 2-16"),
                 note="Ball door locking solenoid with the locking bolt it drives (OSM Figure 1-5 items 1-2). At rest the bolt's "
                      "lower end is 10 mm below the top of the door lever, so pushing the door makes the lever hit it (OSM p.1-9); "
                      "the button lowering the lever 2-4 mm under the bolt (OSM p.5-12) is not modelled (overlap is a "
                      "gameplay_assumption). This linear part is the plunger, its link and the locking bolt, the pieces that move; "
                      "the coil can is static in the locking bolt housing of ball_accelerator.assembly (OSM p.5-12 bolts the "
                      "assembly to the accelerator frame). The registry parents this component to the ball door, so it rides the "
                      "door when the door opens.")
    b.pivot(sol, pivot("linear", "-Z", 0.0, 0.01, "m", "de-energised (bolt up)",
                       doc(OSM, "1-9", "Section 1 Operations, Ball Door Assembly"),
                       note="Energised for 3-4 s after ball detection, which forces the locking bolt down so the door cannot open "
                            "(OSM p.1-9, p.2-19). Stroke is a gameplay_assumption."))
    b.action(sol, "lock", "location", 2, [(1, 0.0), (4, -0.01), (100, -0.01), (104, 0.0)],
             description="Energised for about 3.5 s after ball detection: the locking bolt drops so the door cannot open.",
             source=doc(OSM, "1-9", "Section 1 Operations, Ball Door Assembly"))

    ctx.notes.append(f"ball_return: band y {c1[1] - ROLLER_R:.3f}..{c2[1] + ROLLER_R:.3f} top {L.band_z:.3f}; cushion face y "
                     f"{face:.3f}, pivot ({py:.3f}, {pz:.3f}); door shaft ({xs:.3f}, {ys:.3f}); accelerator x {x0:.3f}..{x1:.3f}, "
                     f"y {y_af:.3f}..{y_ar:.3f}")
