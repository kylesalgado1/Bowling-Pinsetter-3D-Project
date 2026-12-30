"""The setting table.

Hierarchy. ``table.assembly`` is a static empty; its ``table.assembly__pivot`` empty is the moving
table (the carriage) that lowers and raises. Parts that ride on the table are children of the
carriage; parts fixed to the frame (table motor, gears, shaft and cranks, lowering chains, switch A
in the switch cluster housing, stroke limiter, the TS1 jam switch with its plate, and the TS1 actuator
arm that slides on that plate) are direct children of ``table.assembly``. Both kinds keep ``table.assembly`` as their nearest
component ancestor, as the registry requires.

Motions come from GS-TS Section 6 (``MOTIONS`` in common.py): the table lowers to detect or set
pins and raises to home, the table shaft turns clockwise, the swing shafts rotate and the rear one
returns to horizontal, pin holders are plumb while setting, a standing pin pushes its detector
plate up, the tongs close on standing pins and open fully, switch A is closed at home. Amplitudes,
viewpoints and every position are gameplay assumptions or figure estimates; object sources are the
registry doc_refs. The pin release levers belong to the distributor's pin stations (distributor
module).

Groups and second names (ASSET_CONTRACT section 4). ``table.pin_detector_plate`` is an empty that
groups the ten plates ``table.pin_detector_plate.NN``, each a child of its pin holder on its own
hinge. ``table.pin_detect_switch`` is an empty: another name for the ten pin holder switches (OSM
p.2-10). ``table.spotting_tongs`` groups the ten ``table.spotting_tong.NN`` and keeps the gear
racks and each tong's deck plate, centre post, gear, connector and links, which have no IDs and do
not move. A tong has two arms, and both turn about the tong's one centre post, which also carries
its gear (PARTS p.13F and p.15F exploded views). The component object is the right arm seen from
the post toward the pin, and the left arm is its ``__mirror`` twin with its origin on the same post
(ASSET_CONTRACT section 3). ``table.tong_insert`` is an empty, a second name for the ten tongs: the
inserts are the dampers on the arms and are part of the arm meshes.

Stack-up, bottom to top (order from PARTS p.3F and OSM Figures 1-21, 5-33, 1-12, 1-14, 1-18, 1-19;
heights are figure estimates, see the constants):

- tray floor with ten pin holes, and the low tray wall;
- spotting tongs, their toothed racks and gears, lying on the floor;
- pin detector plates, one hanging under each holder;
- swing shafts, near the top of the supports at the tray's side edges;
- pin holders lying over the shafts, grippers standing up through them.

Detection height follows from the plates: the table lowers until standing pins have pushed the
plates up to 3-5 mm under the pin holders. That clearance is printed for the detecting height, with
the table's weight on the stroke limiter (OSM p.5-36); no page prints a gap for the hanging plate
(OSM p.5-33 only says to check the clearance to the holders in front), so the rest slope is a figure
estimate. With the holders at SHAFT_Z the table bottom is then 0.17 m above the deck, so the tongs
close on the pin's shoulder below the neck. OSM p.1-17 Figure 1-13 shows picked-up pins hanging under
the table with their upper part inside it, and p.1-26 Figure 1-23 has no scale: where exactly the
tongs grip, and so the grip width, is a consequence of these heights (see TONG_GRIP_R).

A plumb pin hangs through the tray floor, so the frame is far lower than a pin; the printed 140 mm to
the distributor is taken from the support tops (OSM p.5-27) and the printed 10-15 mm from the tray
bottom to the lane (OSM p.5-28). When a holder goes plumb its base end stops above the tray wall (OSM
p.1-18 Figure 1-14, p.1-22 Figure 1-19), so it never reaches the tongs.

Not settled by the documents (the values used are in the constants): how far the pin axis is from the
swing shaft (0.02-0.03 m in the PARTS 5F plan, 0.07-0.11 m in the OSM side views; 0.07 is used, the
smallest at which a pin lying in the holder as in OSM Figure 1-15 clears the shaft), where the shaft
crosses the holder, and how the pin sits along the holder: OSM Figure 1-15 draws a loaded pin's head
flush with the holder's head end, OSM Figure 1-14 draws the plumb pin's head about 0.2 pin below it.
With these constants a pin standing on the deck under a plumb holder has its head 0.064 m below the
holder's head end at the table's lowest position.

Swing timing. The table roller on the rear swing shaft (``table.ts1_mechanism``) rides under the
TS1 actuator arm, held at its home height, on the way down and on the way up (OSM p.1-23 Figure 1-20,
p.5-39), so the holders' angle is a function of the table height (``swing_angle``): they turn
toward plumb as the table lowers and back to horizontal as it rises to home. The roller lever is a
figure estimate (OSM p.1-22 Figures 1-18, 1-19) whose rise, with this table travel, makes the
holders start back while pins just set are still inside them: a known fault the documents do not
resolve, measured as ``SET_PIN_CLEAR_FRAME`` and stated in the swing notes and descriptions.

J1. ``table.ts1_actuator_arm`` slides up and down on the TS1 switch plate (OSM p.5-39 Figure 5-45),
pulled down onto the roller by two tension springs whose lower ends are fixed to the plate (which end
is fixed is a gameplay_assumption). It stays at its home height through both table strokes
(``TS1_ARM_FOLLOW`` = 0.0, a gameplay_assumption, see its pivot note); the ``jam_ts1`` verb turns the
rear swing shaft to ``TS1_JAM_DEG`` with the table at home, and the roller lifts the arm until its
stem top meets the switch plunger (``ts1_lift``). ``MACHINE_SERIES`` (common.py) is GS-X: the parts
catalog lists the TS1 parts only for GS-10 - GS-98, so for GS-X they are cited to the service manual.

Detection. A standing pin pushes its detector plate up, and the plate pushes the holder's upper
switch finger (OSM p.2-10 Figure 2-8): the finger's ``push_by_plate`` action is keyed from the
plate's angle (``finger_turn_deg``).
"""

from __future__ import annotations

import math
from typing import TYPE_CHECKING

from mathutils import Vector
from mathutils.geometry import delaunay_2d_cdt

from bslib.build import Geo, Pivot
from pinsetter.common import (MACHINE_SERIES, MACHINE_SERIES_CHOICES, MOTIONS, OSM, PARTS, SCROLL_PITCH, Ctx,
                              GearDrive, actuator_geo, doc, motor_geo, motor_grille, pivot, ref, solenoid_geo, switch_geo)

if TYPE_CHECKING:
    from pinsetter.layout import Layout

PIN_HOLDER_LEN = 0.355  # holder length: 0.91-0.95 of a pin (OSM Figures 1-15, 1-14), 1.37 row pitches (PARTS 5F inset)
HOLDER_HEAD = 0.200     # swing shaft to the holder's head (rear) end, 0.56 of the length (0.53-0.71 in the figures)
HOLDER_FRONT = PIN_HOLDER_LEN - HOLDER_HEAD  # swing shaft to the base (front) end
HOLDER_NECK = 0.060     # the wide base part ends and the narrow head part starts here, behind the shaft
GRIPPER_Y = 0.055       # gripper shafts behind the swing shaft (0.61 of the pin from its base, OSM Figure 1-15)
SHAFT_OFFSET = 0.07     # pin axis above the shaft (holder horizontal) = in front of it (plumb); see the stack-up note
SHAFT_Z = 0.232         # swing shaft axis above the table bottom (figure estimate, 0.21-0.26)
WALL_H = 0.055          # tray wall height, ~0.15 of a pin (OSM Figures 1-12, 1-14; figure estimate)
WALL_T = 0.006          # tray wall thickness (gameplay_assumption)
FLOOR_T = 0.004         # tray floor thickness (gameplay_assumption)
HOLE_R = 0.11           # floor holes: 0.68-0.81 of the pin spacing in the figures; 0.72 fits this narrower tray
FRONT_HALF_X = 0.20     # half width of the tray's front edge (PARTS 5F inset 0.17; OSM Figure 1-21 photo wider)
TAPER_Y = 0.40          # the sides run straight from the rear to H + 0.40, then taper to the front (figure estimate)
SUPPORT_INSET = 0.016   # swing shaft supports stand this far inside the tray edge
TIE_DROP = 0.03         # the table tubes and their ties to the tray end this far below the support tops (assumption)
TONG_Z = 0.030          # centre height of the tong arms above the table bottom (gameplay_assumption: no side view)
TONG_ARM_H = 0.028      # height of a tong arm strip (gameplay_assumption)
TONG_ARM_LEN = 0.210    # tong centre post to the arm tip, along the closed arm (OSM Figure 1-23 scales to about 0.33
#                         with the arms as far apart as here; cut to fit this tray)
TONG_HUB_R = 0.174      # hole centre to the tong's centre post: the tong gear on the post meshes the rack that runs
#                         midway between two pin rows (OSM p.1-24 Figure 1-21), so this is half a row pitch + rack + gear
TONG_GRIP_R = 0.043     # closed: damper face to the tong centre line = the pin's radius there at detecting height
TONG_ARM_S = TONG_GRIP_R + 0.006  # closed: the arm strip's centre line from the tong centre line
TONG_EAR_T = 0.020      # the pivot wing's ear, where the tong arm joins it, ahead of the centre post (figure estimate)
TONG_GEAR_R = 0.0365    # tong drive gear (figure estimate, OSM p.1-26 Figure 1-23: 0.73 of the closed arms' half spacing);
#                         its teeth reach 0.5 mm into the rack's (unmodelled) teeth, so gear and rack are in mesh
TONG_OPEN_DEG = 20.0    # each arm's swing from open to closed. OSM Figure 1-23 reads 30 to 31; at 20 the open arms of
#                         neighbouring tongs on one rack still pass each other in this narrower tray
TONG_RACK_HALF = 0.006  # half width of a toothed rack (gameplay_assumption)
TONG_FRONT_FACING = (1, 4, 5, 6)  # OSM p.1-26: front facing at pins 1, 4, 5, 6; rear facing at 2, 3, 7, 8, 9, 10
DETECT_R = 0.08         # detector plate disc radius. PARTS 5F inset reads 0.64-0.67 row pitches across (0.085-0.088);
#                         0.08 lets the pin 10 plate swing past the table harness riser at swing shaft No.4 (wiring.py)
PLATE_HINGE_Y = HOLDER_HEAD - 0.007  # detector plate hinge behind the swing shaft: in the holder's head-end lugs
PLATE_HINGE_Z = -0.045  # ... and below the shaft axis (the holder's lower head-end corner, OSM Figure 1-15)
PLATE_REACH = PLATE_HINGE_Y + SHAFT_OFFSET  # hinge to the disc centre, which is over the pin spot
PLATE_T = 0.003         # detector plate thickness (gameplay_assumption)
PLATE_REST_DEG = 4.5    # hanging, the plate slopes down toward the front by this much. Figure estimate: OSM p.1-19
#                         Figure 1-15 and p.1-22 Figure 1-18 draw it sloping, the latter by about 10 degrees; 4.5
#                         keeps it clear of the pin holder in front. No page prints a gap for the hanging plate.
PLATE_UP_DEG = 4.8      # on a pin at detecting height it slopes up by this much: then it is 4 mm under the holder's
#                         mount plate bolts (printed 3-5 mm at detecting height, OSM p.5-36) and at the switch finger
#                         (OSM p.2-10 Figure 2-8 item 5)
PLATE_LIFT_DEG = PLATE_REST_DEG + PLATE_UP_DEG  # the swing a standing pin gives the plate
PLATE_STOP_DEG = 1.0    # from there to the plate's highest point, held up against the holder (OSM p.5-36 step 3)
PLATE_SOURCE = doc(OSM, "2-10", "Section 2: Electronics, Switches, Solenoids and Motors, Pin Holder Switches, "
                                "Figure 2-8 Pin Holder Detecting")  # the plate pushed up during detection works the switch
# Underside of the plate at the disc centre, above the table bottom: hanging at rest, and pushed up at detection.
PLATE_REST_Z = SHAFT_Z + PLATE_HINGE_Z - PLATE_REACH * math.sin(math.radians(PLATE_REST_DEG)) - PLATE_T / 2
DETECT_Z = SHAFT_Z + PLATE_HINGE_Z + PLATE_REACH * math.sin(math.radians(PLATE_UP_DEG)) - PLATE_T / 2
TS1_ROLLER_Y = 0.168    # table roller axis behind the rear swing shaft with the holders horizontal, and ...
TS1_ROLLER_Z = -0.173   # ... below it (figure estimates, OSM p.1-22 Figures 1-18 and 1-19)
TS1_ROLLER_R = 0.04     # roller radius (figure estimate, same figures)
TS1_HOME_PUSH = 0.020   # at home the roller holds the TS1 actuator arm up about 20 mm (printed, OSM p.5-39)
TS1_JAM_DEG = 3.0       # rear swing shaft angle a J1 jam holds with the table at home, at which the roller has lifted the
#                         arm onto the switch plunger: not printed (gameplay_assumption); the plunger is placed from it
TS1_JAM_VERB = "jam_ts1"
TS1_JAM_KEYS = [(1.0, 0.0), (11.0, TS1_JAM_DEG), (26.0, TS1_JAM_DEG), (36.0, 0.0)]  # timing: gameplay_assumption, as
#                         tower.py's JAM_KEYS for TS-2
TS1_STEM_DX = 0.0025    # the arm's plane, inboard of the roller's, so its stem slides 0.5 mm clear of the switch plate
TS1_STEM_TOP = 0.16     # the stem's top, under the spring bracket at the top of the arm, above the roller's top at home
#                         (figure estimate, OSM p.5-39 Figure 5-45: the arm runs up between the springs to the bracket)
#                         and low enough that wiring.switch_ts1, which leaves the switch 0.03 m above it, passes under
#                         the left side frame's middle rail
TS1_SPRING_LO = 0.08    # the springs' fixed lower anchors on the switch plate, above the roller's top at home
#                         (figure estimate, the same figure: the crossbar near the plate's lower edge)
TS1_BRACKET_DZ = 0.006  # the spring bracket's rod on the arm, this far below the stem top, so the stem top alone meets
#                         the switch plunger
TS1_ARM_FOLLOW = 0.0    # build config: how far the arm may follow the roller down on the table strokes. 0.0 (Kyle's
#                         decision, 2026-12-11; gameplay_assumption): the arm is frame-mounted and meets the roller only
#                         as the table nears home. Only 0.0 builds: a non-zero value moves the arm on the strokes, and
#                         the holders' swing timing (swing_angle, swing_keys) would have to follow from the same value
TS1_PLUNGER_T = 0.005   # thickness of the switch plunger the stem top meets (gameplay_assumption)
SET_FRAMES = (1, 31, 46, 76)  # table lower_to_set: home, lowest, lowest, home
SWING_STEPS = 24        # key frames per half of the set stroke: between keys the roller stays within 0.14 mm of the
#                         TS1 actuator arm's foot (the angle follows the table height, see swing_angle)
FINGER_BASE_Y, FINGER_BASE_Z = 0.036, -0.005  # the switch finger's hinge, 2 mm inside the back lower edge of the
#                         switch body, from the shaft axis in the holder's frame (gameplay_assumption)
FINGER_TIP_Y = GRIPPER_Y + 0.003  # where the detector plate meets the switch finger's tip roller: between the gripper
#                         shafts (OSM p.2-10 Figure 2-8 item 5); figure estimate
FINGER_ROLLER_R = 0.0044  # radius of the roller at the finger's tip (actuator_geo: 2.2 x the 2 mm rod radius)
FINGER_CONTACT_DEG = PLATE_LIFT_DEG - 1.0  # the rising plate reaches the finger's roller here, so that the finger is
#                         pushed (the switch worked) by the time the table is at detecting height (gameplay_assumption)
FINGER_STEPS = 6        # key frames of the finger's push each way: it stays within 0.05 mm of the plate between them
SET_PIN_CLEAR_FRAME = 66.1  # measured, not chosen: with pin.glb standing on the ten spots from frame 46, holders,
#                         switch actuators and plates touch the pins from frame 47.4 to 66.0 of lower_to_set (sampled
#                         every 0.1 frame); clear from this frame on (see swing_description)

Vec2 = tuple[float, float]
Vec3 = tuple[float, float, float]


def tray_half_width(L: "Layout", y: float) -> float:
    """Half width of the tray outline at lane position ``y``: straight at the rear, tapering to the front."""
    yk = L.H + TAPER_Y
    if y >= yk:
        return L.table_half_x
    t = max((y - L.table_y0) / (yk - L.table_y0), 0.0)
    return FRONT_HALF_X + (L.table_half_x - FRONT_HALF_X) * t


def shaft_rows(L: "Layout") -> list[float]:
    """Lane position of the four swing shafts, front (No.1) to rear (No.4)."""
    rows = sorted({round(L.f.spot(n)[1], 6) for n in range(1, 11)})
    return [ry + SHAFT_OFFSET for ry in rows]


def support_x(L: "Layout", shaft_y: float) -> float:
    """|x| of the swing shaft supports of the shaft at ``shaft_y`` (they stand at the tray's side edges)."""
    return tray_half_width(L, shaft_y) - SUPPORT_INSET


def bar(g: Geo, p0: Vec2, p1: Vec2, width: float, z_lo: float, z_hi: float) -> Geo:
    """A straight bar in plan from ``p0`` to ``p1``, ``width`` wide, between two heights."""
    dx, dy = p1[0] - p0[0], p1[1] - p0[1]
    d = math.hypot(dx, dy)
    nx, ny = -dy / d * width / 2, dx / d * width / 2
    plan = [(p0[0] - nx, p0[1] - ny), (p1[0] - nx, p1[1] - ny), (p1[0] + nx, p1[1] + ny), (p0[0] + nx, p0[1] + ny)]
    return g.hexahedron([(x, y, z_lo) for x, y in plan] + [(x, y, z_hi) for x, y in plan])


def plate_with_holes(g: Geo, outline: list[Vec2], holes: list[tuple[Vec2, float]], z_lo: float, z_hi: float,
                     segments: int = 32) -> Geo:
    """A flat plate with round holes: ``outline`` counter-clockwise in plan, ``holes`` as (centre, radius)."""
    pts = [Vector(p) for p in outline]
    loops = [list(range(len(outline)))]
    for (cx, cy), r in holes:
        start = len(pts)
        pts += [Vector((cx + r * math.cos(2 * math.pi * k / segments), cy + r * math.sin(2 * math.pi * k / segments)))
                for k in range(segments)]
        loops.append(list(range(start, start + segments)))
    out = delaunay_2d_cdt(pts, [], loops, 2, 1e-6)  # 2: triangles inside the outline, holes left out
    vs, tris = out[0], [list(t) for t in out[2]]
    n = len(vs)
    for t in tris:  # counter-clockwise seen from above
        a, b, c = vs[t[0]], vs[t[1]], vs[t[2]]
        if (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x) < 0:
            t.reverse()
    edges = {(t[i], t[(i + 1) % 3]) for t in tris for i in range(3)}
    faces: list[list[int]] = [[i + n for i in t] for t in tris] + [list(reversed(t)) for t in tris]
    faces += [[i, j, j + n, i + n] for i, j in edges if (j, i) not in edges]  # outer rim and hole walls
    return g.raw([(v.x, v.y, z_lo) for v in vs] + [(v.x, v.y, z_hi) for v in vs], faces)


def detector_plate_geo(hinge: Vec3, slope_deg: float) -> Geo:
    """One pin detector plate hanging from its hinge axis (along X through ``hinge``), sloping ``slope_deg`` down
    toward the front, after PARTS p.21F item 20: a flat round plate over the pin spot on an arm that is about half
    the plate's diameter wide at the hinge and tapers into the plate, a cross bar with two lugs at the hinge end,
    and a short pivot pin through each lug into the holder's lug (item 26 is one of them). The arm's side walls
    and the plate's ribs are not modelled."""
    c, s = math.cos(math.radians(slope_deg)), math.sin(math.radians(slope_deg))
    g = Geo()

    def at(dx: float, u: float, w: float) -> Vec3:
        """``u`` forward from the hinge along the plate, ``w`` up from the plate's mid plane."""
        return (hinge[0] + dx, hinge[1] - u * c - w * s, hinge[2] - u * s + w * c)

    def slab(outline: list[Vec2], w_lo: float, w_hi: float) -> None:
        n = len(outline)
        verts = [at(dx, u, w_lo) for dx, u in outline] + [at(dx, u, w_hi) for dx, u in outline]
        g.raw(verts, [list(range(n)), list(range(n, 2 * n))] + [[i, (i + 1) % n, (i + 1) % n + n, i + n] for i in range(n)])

    half = PLATE_T / 2
    slab([(DETECT_R * math.cos(2 * math.pi * k / 32), PLATE_REACH + DETECT_R * math.sin(2 * math.pi * k / 32))
          for k in range(32)], -half, half)
    arm_end = PLATE_REACH - DETECT_R + 0.01   # 10 mm into the round plate, where its chord is 0.077 wide
    # tapered arm: 80 mm wide at the hinge, 44 mm where it meets the round plate's edge and 42 mm at its end
    # (figure estimate, 21F)
    slab([(-0.040, 0.004), (0.040, 0.004), (0.021, arm_end), (-0.021, arm_end)], -half, half)
    slab([(-0.043, 0.0), (0.043, 0.0), (0.043, 0.012), (-0.043, 0.012)], -half, half)   # cross bar at the hinge
    for sx in (-1.0, 1.0):
        # lug on the cross bar, just inside the holder's own lug (x 0.045-0.049), and its pivot pin from the lug's
        # inner face out through the holder's lug, with its head against the holder lug's outer face
        slab([(sx * 0.039, -0.004), (sx * 0.043, -0.004), (sx * 0.043, 0.004), (sx * 0.039, 0.004)], -0.004, 0.004)
        g.cylinder(0.003, 0.011, "X", (hinge[0] + sx * 0.0445, hinge[1], hinge[2]), segments=12)
        g.cylinder(0.005, 0.003, "X", (hinge[0] + sx * 0.0505, hinge[1], hinge[2]), segments=12)
    return g


def finger_tip() -> Vec2:
    """(y, z) of the switch finger's tip roller centre from the swing shaft axis, in the pin holder's frame, with
    the finger released: at FINGER_TIP_Y, resting on the detector plate's top when the plate has turned
    FINGER_CONTACT_DEG up from hanging."""
    a = math.radians(PLATE_REST_DEG - FINGER_CONTACT_DEG)   # the plate's slope, down toward the front
    w = PLATE_T / 2 + FINGER_ROLLER_R      # the roller centre's height over the plate's mid plane
    u = (PLATE_HINGE_Y - FINGER_TIP_Y - w * math.sin(a)) / math.cos(a)
    return FINGER_TIP_Y, PLATE_HINGE_Z - u * math.sin(a) + w * math.cos(a)


def finger_turn_deg(lift_deg: float) -> float:
    """How far (degrees, positive = tip up) the detector plate, turned ``lift_deg`` up from hanging, pushes the
    switch finger: 0 until the plate reaches the finger's roller (FINGER_CONTACT_DEG)."""
    a = math.radians(PLATE_REST_DEG - lift_deg)
    ty, tz = finger_tip()
    arm = math.hypot(ty - FINGER_BASE_Y, tz - FINGER_BASE_Z)
    a0 = math.atan2(tz - FINGER_BASE_Z, ty - FINGER_BASE_Y)

    def clearance(phi: float) -> float:
        """The roller's gap over the plate's top with the finger turned up ``phi`` radians (negative: inside it)."""
        cy, cz = FINGER_BASE_Y + arm * math.cos(a0 + phi), FINGER_BASE_Z + arm * math.sin(a0 + phi)
        return ((cy - PLATE_HINGE_Y) * -math.sin(a) + (cz - PLATE_HINGE_Z) * math.cos(a)
                - PLATE_T / 2 - FINGER_ROLLER_R)

    if clearance(0.0) >= 0.0:
        return 0.0
    lo, hi = 0.0, math.pi / 4
    for _ in range(50):
        mid = (lo + hi) / 2
        lo, hi = (mid, hi) if clearance(mid) < 0.0 else (lo, mid)
    return math.degrees(hi)


def swing_angle(down: float) -> float:
    """Swing shaft and pin holder angle (degrees) with the table ``down`` metres below home while the table roller
    rides under the TS1 actuator arm held at its home height: 0 at home, 90 once the table is
    TS1_ROLLER_Y - TS1_ROLLER_Z down (the roller is then that much higher on the table than at rest). The roller
    centre stays at its home height."""
    arm = math.hypot(TS1_ROLLER_Y, TS1_ROLLER_Z)
    below = math.degrees(math.atan2(-TS1_ROLLER_Z, TS1_ROLLER_Y))   # the lever points this far below horizontal
    d = min(max(down, 0.0), TS1_ROLLER_Y - TS1_ROLLER_Z)
    return max(0.0, below + math.degrees(math.asin(max(-1.0, min(1.0, (d + TS1_ROLLER_Z) / arm)))))


def ts1_lift(deg: float) -> float:
    """Height (m) the table roller lifts the TS1 actuator arm above its home position when the rear swing shaft is
    turned ``deg`` with the table at home: the rise of the roller's top, hypot(Y, Z) sin(theta - below) - Z with
    below = atan2(-Z, Y) (the inverse of swing_angle). Valid while the roller is under the arm's foot."""
    below = math.atan2(-TS1_ROLLER_Z, TS1_ROLLER_Y)
    return math.hypot(TS1_ROLLER_Y, TS1_ROLLER_Z) * math.sin(math.radians(deg) - below) - TS1_ROLLER_Z


def swing_keys(travel: float) -> list[tuple[float, float]]:
    """Key frames (frame, degrees) of the swing shafts and pin holders against the table's lower_to_set stroke.

    The table roller on the rear swing shaft rides under the TS1 actuator arm, held at its home height, both ways,
    so the shaft angle is a function of the table height (swing_angle). Going down, the latch is released as the
    stroke starts and the spring turns the holders toward vertical as the table lowers (OSM p.1-22, p.2-21), held
    back by the arm (OSM p.5-39: a smooth transition when the holders are released to vertical); they are plumb once the
    table is TS1_ROLLER_Y - TS1_ROLLER_Z down. Coming up, they stay plumb until the roller meets the arm again,
    and the arm forces the roller down as the table goes on rising, which turns them back to horizontal as the
    table reaches home (OSM p.1-23 Figure 1-20). Each half is sampled SWING_STEPS times."""
    lo, low, up0, home = SET_FRAMES   # home, lowest, the table starts to rise, home again
    rise = TS1_ROLLER_Y - TS1_ROLLER_Z
    if rise >= travel:
        raise ValueError("the table travel is shorter than the roller's rise: the holders could never go plumb")
    plumb = lo + (low - lo) * rise / travel        # going down, plumb from here
    meet = home - (home - up0) * rise / travel     # coming up, the roller meets the arm here
    keys: list[tuple[float, float]] = []
    for i in range(SWING_STEPS + 1):
        f = lo + (plumb - lo) * i / SWING_STEPS
        keys.append((round(f, 4), round(swing_angle(travel * (f - lo) / (low - lo)), 5)))
    for i in range(SWING_STEPS + 1):
        f = meet + (home - meet) * i / SWING_STEPS
        keys.append((round(f, 4), round(swing_angle(travel * (home - f) / (home - up0)), 5)))
    return keys


def swing_description(travel: float) -> str:
    """The part of the swing actions' description that both share (holders and rear swing shaft)."""
    lo, low, up0, home = SET_FRAMES
    rise = TS1_ROLLER_Y - TS1_ROLLER_Z
    plumb = lo + (low - lo) * rise / travel
    meet = home - (home - up0) * rise / travel
    return (f"On the clock of table lower_to_set ({home} frames). The table roller on the rear swing shaft rides under "
            "the TS1 actuator arm, held at its home height, both ways, so the angle follows the table height: going "
            "down, the released holders turn toward vertical as the table lowers (OSM p.1-22, p.2-21), held back by "
            f"the arm (OSM p.5-39), and are plumb from frame {plumb:.1f}; coming up, the arm forces the roller down "
            f"from frame {meet:.1f} and the holders are horizontal as the table reaches home (OSM p.1-23 Figure "
            "1-20). Releasing the latch at frame 1 is a gameplay_assumption. Known fault, not resolved by the "
            "documents: the holders start back while pins just set on the deck are still inside them, so between "
            f"frames {up0} and {SET_PIN_CLEAR_FRAME:g} holders, their switch actuators and the detector plates pass "
            "through set pins (already before the return, the plumb holders' troughs and actuators do not let a set "
            "pin out as the table starts up); see table.swing_shaft's pivot note.")


def tong_point(spot: Vec2, n: int, s: float, t: float) -> Vec2:
    """Plan position of a point of tong ``n`` in the tong's own frame: ``t`` from its centre post toward its pin,
    ``s`` to the right when looking that way. A front facing tong's frame is a rear facing one turned half round."""
    sgn = -1.0 if n in TONG_FRONT_FACING else 1.0
    return (spot[0] + sgn * s, spot[1] + sgn * (t - TONG_HUB_R))


def tong_arm_geo(spot: Vec2, n: int, side: float, z0: float, grip_only: bool = False) -> Geo:
    """One arm of tong ``n``, swung open by TONG_OPEN_DEG about the tong's centre post: the right arm (``side`` +1,
    seen from the post toward the pin) or the left (-1). An arm is a Pivot Wing, whose hub turns on the post, and
    the Tong fixed in the wing's ear: a strip with an in-turned tip and the Damper on its inner face (PARTS p.13F
    items 7, 8, 10, 11, 12 and 13; OSM p.1-26 Figure 1-23). The two hubs are stacked on the post, the right arm's
    below the left arm's; the strips are full height. ``grip_only`` leaves the wing out: the strip, tip and damper
    are convex together, the whole arm is not (its hull would reach across the pin)."""
    ang = math.radians(-side * TONG_OPEN_DEG)  # seen from above, the right arm opens clockwise
    ca, sa = math.cos(ang), math.sin(ang)

    def at(s: float, t: float) -> Vec2:
        """A point given on the closed right arm, from the centre post."""
        ss = side * s
        return tong_point(spot, n, ss * ca - t * sa, ss * sa + t * ca)

    zc = z0 + TONG_Z
    zl, zh = zc - TONG_ARM_H / 2, zc + TONG_ARM_H / 2
    ear = at(TONG_ARM_S, TONG_EAR_T)
    g = Geo()
    if not grip_only:
        wl, wh = (zl, zc - 0.0005) if side > 0 else (zc + 0.0005, zh)        # this arm's wing
        g.cylinder(0.011, wh - wl, "Z", (*at(0.0, 0.0), (wl + wh) / 2))    # hub on the centre post
        bar(g, at(0.0, 0.0), ear, 0.010, wl, wh)
        g.cylinder(0.005, TONG_ARM_H, "Z", (*ear, zc))
    bar(g, ear, at(TONG_ARM_S, TONG_ARM_LEN - 0.013), 0.004, zl, zh)
    bar(g, at(TONG_ARM_S, TONG_ARM_LEN - 0.013), at(TONG_ARM_S - 0.010, TONG_ARM_LEN), 0.004, zl, zh)
    bar(g, at(TONG_ARM_S - 0.004, TONG_HUB_R - 0.045), at(TONG_ARM_S - 0.004, TONG_HUB_R + 0.020), 0.004,
        zl + 0.004, zh - 0.004)  # damper
    return g


def build(ctx: Ctx) -> None:
    b, L, f = ctx.b, ctx.L, ctx.f
    M = MOTIONS

    def R(cid: str, page: str | None = None) -> dict[str, object]:
        return ref(ctx, cid, page)

    pins = range(1, 11)
    spots = {n: f.spot(n) for n in pins}
    pin_h = b.dim("pin.height")
    z0 = L.table_home_z            # tray bottom at home
    zt = L.table_top_home_z        # swing shaft support tops at home
    hx = L.table_half_x
    ya, yb = L.table_y0, L.table_y1
    yc = L.table_center_y

    # -- table.assembly and its carriage --------------------------------------------------------
    asm = b.empty("table.assembly", (0.0, yc, z0), ctx.obj("pinsetter.assembly"), size=0.2,
                  source=R("table.assembly"),
                  note="Static empty; the moving table is table.assembly__pivot (the carriage).")
    car = b.pivot_empty(asm, (0.0, yc, z0))
    b.pivot(asm, pivot("linear", "-Z", 0.0, L.table_travel, "m",
                       "home: fully raised, switch A closed (GS-TS p.6-10, Table 6-2)", M["table.raise_home"],
                       note="Carriage = table.assembly__pivot, origin on the tray bottom. Travel runs from home down "
                            "to the lowest position, 10-15 mm above the lane (OSM p.5-28). Home height is a gameplay_assumption."))
    for key in ("pinsetter.table_lowest_height", "pinsetter.table_raised_to_distributor"):
        b.use_dimension(key)
    t = L.table_travel
    b.action(car, "lower_to_set", "location", 2, [(f, z) for f, z in zip(SET_FRAMES, (0.0, -t, -t, 0.0))],
             description="Long stroke: lower to the lowest position and release the pins, then raise to home.",
             source=M["table.lower_release"])
    detect = min(max(z0 + DETECT_Z - pin_h, 0.05), t)
    b.action(car, "lower_to_detect", "location", 2, [(1, 0.0), (25, -detect), (35, -detect), (60, 0.0)],
             description="Short stroke: lower until standing pins have pushed the detector plates up to 3-5 mm under "
                         "their pin holders (OSM p.5-36), then raise to home.",
             source=M["table.lower_detect"])
    # The plates' lift_on_pin action follows this stroke: a pin head meets the hanging plate after `touch` of
    # the stroke, and the plate is fully up at the end of it. The two key frames are fractional so that the
    # plate stays on the pin head all the way.
    touch = (z0 + PLATE_REST_Z - pin_h) / detect
    plate_touch, plate_leave = 1 + 24 * touch, 35 + 25 * (1 - touch)
    plate_ids = [f"table.pin_detector_plate.{n:02d}" for n in range(1, 11)]
    # The switch fingers' push_by_plate follows lift_on_pin, which is linear in angle from plate_touch to frame 25
    # and from frame 35 to plate_leave: the finger is keyed from the plate's angle at FINGER_STEPS frames each way.
    finger_keys: list[tuple[float, float]] = [(1, 0.0)]
    for i in range(FINGER_STEPS + 1):
        lift = FINGER_CONTACT_DEG + (PLATE_LIFT_DEG - FINGER_CONTACT_DEG) * i / FINGER_STEPS
        finger_keys.append((round(plate_touch + (25 - plate_touch) * lift / PLATE_LIFT_DEG, 4), round(finger_turn_deg(lift), 5)))
    for i in range(FINGER_STEPS + 1):
        lift = PLATE_LIFT_DEG - (PLATE_LIFT_DEG - FINGER_CONTACT_DEG) * i / FINGER_STEPS
        finger_keys.append((round(plate_leave - (plate_leave - 35) * lift / PLATE_LIFT_DEG, 4), round(finger_turn_deg(lift), 5)))
    finger_keys.append((60, 0.0))
    finger_max = finger_turn_deg(PLATE_LIFT_DEG + PLATE_STOP_DEG)

    def plate_pivot(lead: str = "") -> Pivot:
        return pivot("rotary", "X", -(PLATE_LIFT_DEG + PLATE_STOP_DEG), 0.0, "deg", "hanging down (no pin under it)",
                     PLATE_SOURCE,
                     note=f"{lead}Negative = the free (front) end rises: 'the pin detector plate being pushed up during "
                          "detection of a standing pin' works the holder's switch (OSM p.2-10 Figure 2-8); it must move "
                          f"freely and drop back (GS-TS p.6-19 problem 22; p.6-20 problem 24). The plate's top reaches the "
                          f"roller of the switch finger (Figure 2-8 item 5) at -{FINGER_CONTACT_DEG:g} (a "
                          f"gameplay_assumption) and pushes it up from there. -{PLATE_LIFT_DEG:g} is the plate on a pin at "
                          "detecting height, 3-5 mm under the pin holder (OSM p.5-36, printed; 4 mm under the mount plate "
                          f"bolts here), with the finger turned {finger_turn_deg(PLATE_LIFT_DEG):.1f} degrees. The last "
                          f"{PLATE_STOP_DEG:g} degree is the plate held up to its highest point, against the holder (OSM "
                          f"p.5-36), with the finger at {finger_max:.1f} degrees. Whenever this plate turns past "
                          f"-{FINGER_CONTACT_DEG:g}, the finger (table.pinholder_switch_finger.NN) must turn with it "
                          "(finger_turn_deg in table.py; the finger's push_by_plate action does this for lift_on_pin). The "
                          "rest slope is a figure estimate (OSM p.1-19 Figure 1-15, p.1-22 Figure 1-18); no page prints a "
                          "gap for the hanging plate. No figure shows the plate while the holder is plumb (OSM p.1-22 "
                          "Figure 1-19 leaves it out): here it keeps this angle to the holder (a gameplay_assumption).")

    # -- the table frame (ride on the carriage): tray, swing shaft supports, shafts No.1-3, racks -----
    # A shallow open-topped tray: a floor with ten round holes and a low wall (PARTS p.3F item 30 'Setting
    # Table Frame'; OSM p.1-24 Figure 1-21). The swing shaft supports stand on it at the side edges and
    # carry the four swing shafts (OSM p.5-27 Figure 5-31; PARTS p.3F).
    fig_frame = "PARTS p.3F item 30; OSM p.1-24 Figure 1-21"
    zs = z0 + SHAFT_Z              # swing shaft axes
    zw = z0 + WALL_H               # tray wall top
    yk = L.H + TAPER_Y
    outline: list[Vec2] = [(-FRONT_HALF_X, ya), (FRONT_HALF_X, ya), (hx, yk), (hx, yb), (-hx, yb), (-hx, yk)]
    rack = Geo()
    plate_with_holes(rack, outline, [(spots[n], HOLE_R) for n in pins], z0, z0 + FLOOR_T)
    for i, p in enumerate(outline):
        bar(rack, p, outline[(i + 1) % len(outline)], WALL_T, z0, zw)
    rows_y = sorted({round(spots[n][1], 6) for n in pins})
    shafts_y = shaft_rows(L)
    for k, sy in enumerate(shafts_y):
        xs = support_x(L, sy)
        if k < 3:  # swing shafts No.1-3 (the rear one, No.4, is table.swing_shaft)
            rack.cylinder(0.012, 2 * xs + 0.04, "X", (0.0, sy, zs))
        for sx in (-1.0, 1.0):  # each support: two upright plates with a U notch for the shaft
            for dx in (-0.010, 0.010):
                px = sx * xs + dx
                # the shaft (radius 12 mm) rests 1 mm into the notch bottom
                rack.box_between((px - 0.0025, sy - 0.022, z0 + FLOOR_T), (px + 0.0025, sy + 0.022, zs - 0.011))
                for dy in (-0.022, 0.015):
                    rack.box_between((px - 0.0025, sy + dy, zs - 0.011), (px + 0.0025, sy + dy + 0.007, zt))
    # pedestal on the tray floor for the pin holder shaft latch (table.pinholder_shaft_latch pivots on its top)
    latch_xy = (-hx + 0.09, shafts_y[-1] + 0.07)
    # (kept low: the pin 7 detector plate hangs down behind the rear shaft here when its holder is plumb)
    rack.box_between((latch_xy[0] - 0.012, latch_xy[1] - 0.012, z0 + FLOOR_T), (latch_xy[0] + 0.012, latch_xy[1] + 0.012, zw - 0.034))
    # the two vertical racks (table tubes with toothed racks) rise through the guide towers
    rack_top = L.frame_top_z - 0.02  # stays below the motors on the drive frame
    for sx in (-1.0, 1.0):
        rx = sx * L.tower_x
        # 32 mm wide in x, so it passes the wagon guide rail (inner face ~0.7186) as the table lowers
        rack.box_between((rx - 0.016, L.tower_y - 0.02, zt - TIE_DROP), (rx + 0.016, L.tower_y + 0.02, rack_top))
        rack.box_between((rx - 0.003 * sx - 0.003, L.tower_y + 0.02, zt + 0.05), (rx - 0.003 * sx + 0.003, L.tower_y + 0.045, rack_top - 0.05))
        # tie to a post on the tray's rear corner, then forward outboard of the sweep arms' swing plane
        # (|x| 0.63-0.67): straight across at the tower it would sit in the arms' path (gameplay_assumption).
        # The tie stays within TIE_DROP of the support tops, above the sweep wagon that rolls back under it.
        # The cross piece starts at the post, clear of the TS1 roller lever that swings up inboard of it.
        post = sorted((sx * (hx - 0.022), sx * hx))
        rack.box_between((post[0], yb - 0.03, z0), (post[1], yb, zt))
        xa, xb = sorted((sx * (hx - 0.022), rx + sx * 0.016))
        rack.box_between((xa, yb, zt - TIE_DROP), (xb, yb + 0.03, zt))
        rack.box_between((rx - 0.016, L.tower_y - 0.02, zt - TIE_DROP), (rx + 0.016, yb + 0.03, zt))
    b.use_dimension("pinsetter.table_stud_default")
    b.part("table.rack", rack, (0.0, yc, z0), car, "table_steel", collision="trimesh", source=R("table.rack"),
           note="Setting table frame: a shallow tray (floor with ten pin holes, low wall, sides tapering to the front; "
                f"{fig_frame}), the eight swing shaft supports at its side edges with swing shafts No.1-3 (OSM p.5-27 "
                "Figure 5-31; p.1-18), and the two vertical racks that rise through the guide towers (OSM p.1-21; PARTS "
                "22F). The 140 mm to the distributor is measured from the support tops (OSM p.5-27, printed). Wall and "
                "support heights, hole size and the taper are figure estimates (OSM Figures 1-12, 1-14, 1-18, 1-19, "
                "1-21, 5-31); plate thicknesses, the rear posts, the rack ties, the 1 mm seat of each shaft in its support "
                "notch and the pedestal under the pin holder shaft latch are gameplay assumptions. This tray is "
                "narrower than the PARTS 5F plan (half width 0.645) so the sweep arms pass outside it. The links and "
                "levers that join the swing shafts (OSM p.1-22 Figure 1-18) are not modelled. The registry has movable: "
                "false, but the racks ride the table.")

    # -- table angle adjustment: two stop screws at the right crank, one per direction -----------
    crank_x = L.tower_x + 0.035
    for i, dy in ((1, 0.12), (2, 0.18)):
        cid = f"table.angle_adjustment.{i:02d}"
        c = (crank_x - 0.04, L.table_shaft_y + dy, L.table_shaft_z + 0.10)  # inboard of the crank's swept disc
        g = Geo().cylinder(0.006, 0.07, "Y", c).cylinder(0.011, 0.012, "Y", (c[0], c[1] - 0.03, c[2]))
        g.box_between((c[0] - 0.02, c[1] - 0.005, c[2] - 0.03), (c[0] + 0.02, c[1] + 0.005, c[2] + 0.02))
        o = b.part(cid, g, c, asm, "machined_steel", collision="box", source=R(cid),
                   note="The chain-to-crank angle at the switch A stop, set for each direction of rotation (OSM Table "
                        "Height Adjustment). Shown as two stop screws by the right crank; shape and place are gameplay assumptions.")
        b.pivot(o, pivot("linear", "-Y", -0.01, 0.01, "m", "factory setting", R(cid),
                         note="Adjustment travel is a gameplay_assumption."))

    # -- pin holders: one per spot, clamped on its row's swing shaft ------------------------------
    # Stack-up (see the module docstring). Horizontal: base to the front, head to the rear, lying over the
    # shaft. Plumb: +90 deg about X, so the head end rises and the base end drops in front of the shaft
    # (OSM p.1-22 Figures 1-18, 1-19: the roller lever swings from behind-below to behind-above).
    a = SHAFT_OFFSET
    fig_holder = "OSM p.1-19 Figure 1-15, p.2-10 Figure 2-8; PARTS p.21F"
    for n in pins:
        x, y_spot = spots[n]
        y = y_spot + SHAFT_OFFSET  # the row's swing shaft
        cid = f"table.pinholder.{n:02d}"
        g = Geo()

        def hb(x0: float, x1: float, y0: float, y1: float, zl: float, zh: float, g: Geo = g, x: float = x, y: float = y) -> None:
            g.box_between((x + min(x0, x1), y + y0, zs + zl), (x + max(x0, x1), y + y1, zs + zh))

        # wide base part: a trough for the pin body, stepping up over the shaft
        hb(-0.066, 0.066, -HOLDER_FRONT, -0.02, 0.002, 0.006)
        hb(-0.066, 0.066, -0.022, -0.018, 0.002, 0.019)
        for sx in (-1.0, 1.0):
            hb(sx * 0.066, sx * 0.070, -HOLDER_FRONT, -0.02, 0.002, a + 0.001)
            hb(sx * 0.066, sx * 0.070, -0.02, HOLDER_NECK, 0.015, a + 0.001)
            hb(sx * 0.008, sx * 0.066, -0.02, HOLDER_NECK, 0.015, 0.019)          # floor, slotted for the switch lever
            hb(sx * 0.049, sx * 0.070, HOLDER_NECK - 0.004, HOLDER_NECK, 0.015, a + 0.001)  # shoulder
            # narrow head part, open underneath (solenoid, OSM Figure 2-8 bottom view)
            hb(sx * 0.045, sx * 0.049, HOLDER_NECK, HOLDER_HEAD, -0.040, 0.067)
            hb(sx * 0.045, sx * 0.049, HOLDER_HEAD - 0.014, HOLDER_HEAD, -0.050, -0.040)  # detector plate hinge lugs
            # pin grippers: stems up through the floor, jaws closed on the pin neck (de-energised)
            g.cylinder(0.006, 0.076, "Z", (x + sx * 0.052, y + GRIPPER_Y, zs + 0.057))
            hb(sx * 0.031, sx * 0.052, GRIPPER_Y - 0.006, GRIPPER_Y + 0.006, a - 0.008, a + 0.008)
            hb(sx * 0.042, sx * 0.062, GRIPPER_Y - 0.020, GRIPPER_Y + 0.005, -0.004, 0.015)  # gripper gear and drive
            hb(sx * 0.010, sx * 0.040, -0.012, 0.012, 0.011, 0.015)              # saddle pad seated on the shaft
            for by in (-0.022, 0.019):  # fastening bolts: head under the mount plate, shank up into the floor
                g.cylinder(0.005, 0.004, "Z", (x + sx * 0.03, y + by, zs - 0.019))
                g.cylinder(0.003, 0.034, "Z", (x + sx * 0.03, y + by, zs))
        hb(-0.045, 0.045, HOLDER_NECK, HOLDER_HEAD, 0.030, 0.034)                 # deck under the pin head
        hb(-0.049, 0.049, HOLDER_HEAD - 0.004, HOLDER_HEAD, -0.040, 0.034)
        # mount plate clamped under the shaft by four bolts (OSM p.5-34 Figure 5-38; PARTS p.21F item 22)
        hb(-0.040, 0.040, -0.028, 0.023, -0.017, -0.011)
        hb(-0.040, 0.040, -0.028, -0.016, -0.015, 0.002)
        hb(-0.040, 0.040, 0.015, 0.023, -0.015, 0.015)
        # trimesh: a convex hull would fill the trough, so a pin lying in it, the pin release lever's button and the
        # retaining bow at its limit would all start inside the holder's collision shape
        ph = b.part(cid, g, (x, y, zs), car, "table_steel", collision="trimesh", source=R(cid),
                    note="Pin holder, horizontal (loading, waiting, detecting): a trough about 0.93 pin long with a wide "
                         "base end to the front and a narrow head end to the rear, clamped over its swing shaft by a mount "
                         f"plate and four bolts ({fig_holder}; OSM p.5-34 Figure 5-38). Two pin grippers stand up through "
                         "it behind the shaft; the solenoid is under the narrow end. Sizes are figure estimates; the saddle pads "
                         "on the shaft and the bolt shanks are gameplay assumptions; where the "
                         "shaft crosses the holder (0.56 of its length from the head end here) reads 0.53-0.71 in the "
                         f"figures. The detector plate hinged in the lugs under its head end is {plate_ids[n - 1]}.")
        b.pivot(ph, pivot("rotary", "X", 0.0, 90.0, "deg", "horizontal (loading); +90 is plumb, setting",
                          M["table.swing_shaft"],
                          note="Plumb while setting: GS-TS p.6-19. The holders are vertical only when the table lowers all "
                               "the way to set new pins (OSM p.1-18). Positive = the head (rear) end rises (OSM p.1-22 "
                               "Figures 1-18, 1-19). 90 degrees is a gameplay_assumption."))
        b.action(ph, "swing_to_set", "rotation_euler", 0, swing_keys(t),
                 description="Swing from horizontal to plumb to set the pin, then back to horizontal. " + swing_description(t),
                 source=M["table.pinholder_plumb"],
                 amplitude_note="90 degrees: a gameplay_assumption (plumb, OSM p.1-18); the angle at each table height "
                                "follows from the roller lever, a figure estimate (OSM p.1-22 Figures 1-18, 1-19)")
        sw_id = f"table.pinholder_switch.{n:02d}"
        sw_c = (x + 0.012, y + 0.0305, zs + 0.002)   # front face against the mount plate's back (y + 0.023)
        sw = b.part(sw_id, switch_geo(sw_c, size=(0.030, 0.015, 0.018)), sw_c, ph, "switch_body", collision="box",
                    source=R(sw_id),
                    note="The holder's single switch, under the floor just on the base side of the gripper shafts (OSM "
                         "p.2-10 Figure 2-8 item 2), fixed to the back of the mount plate (the fastening is a "
                         "gameplay_assumption). Made when a pin drops into the holder (GS-TS p.6-8); the detector "
                         "plate works the same switch when a standing pin pushes it up (OSM p.2-10).")
        act_id = f"table.pinholder_switch_actuator.{n:02d}"
        act_base = (x, y + 0.032, zs + 0.011)
        act = b.part(act_id, actuator_geo(act_base, (0.0, 0.0, 1.0), 0.025, 0.0025), act_base, sw, "switch_actuator",
                     collision="box", source=R(act_id),
                     note="Stands up through the trough floor, where a loaded pin presses it down; shape and place are "
                          "gameplay assumptions.")
        b.pivot(act, pivot("rotary", "Y", 0.0, 15.0, "deg", "released (no pin)", M["table.pinholder_switch"],
                           note="A loaded pin presses the actuator; the angle is a gameplay_assumption."))
        fin_id = f"table.pinholder_switch_finger.{n:02d}"
        fin_base = (x, y + FINGER_BASE_Y, zs + FINGER_BASE_Z)
        tip_y, tip_z = finger_tip()
        fin_dir = (0.0, tip_y - FINGER_BASE_Y, tip_z - FINGER_BASE_Z)
        fin = b.part(fin_id, actuator_geo(fin_base, fin_dir, math.hypot(fin_dir[1], fin_dir[2]), 0.002), fin_base, sw,
                     "switch_actuator", collision="convex", source=R(fin_id),
                     note="The upper switch finger, reaching back from the switch to between the gripper shafts, where the "
                          "pin detector plate makes contact after detecting a standing pin (OSM p.2-10 Figure 2-8 items 3 "
                          "and 5); a small roller at its tip rides on the plate. Shape, length and the roller are gameplay "
                          "assumptions.")
        b.pivot(fin, pivot("rotary", "X", 0.0, float(math.ceil(finger_max)), "deg", "released", PLATE_SOURCE,
                           note="Positive = the tip rises: the rising detector plate pushes it up, which works the switch "
                                f"(OSM p.2-10). It turns {finger_turn_deg(PLATE_LIFT_DEG):.1f} degrees with the plate at "
                                f"detecting height and {finger_max:.1f} at the plate's highest point; the angle for any plate "
                                "angle is finger_turn_deg in table.py. The angles are gameplay assumptions."))
        b.action(fin, "push_by_plate", "rotation_euler", 0, finger_keys,
                 description="The detector plate pushes the finger up as it rises on a standing pin, and the finger drops "
                             "back with it (OSM p.2-10: the switch is activated by the plate being pushed up during "
                             f"detection). Keyed from the plate's lift_on_pin on the clock of table lower_to_detect: the "
                             f"roller meets the plate at frame {finger_keys[1][0]:.1f} and leaves it at frame "
                             f"{finger_keys[-2][0]:.1f}.",
                 source=PLATE_SOURCE,
                 amplitude_note=f"{finger_turn_deg(PLATE_LIFT_DEG):.1f} degrees: follows from the plate's lift to detecting "
                                "height (OSM p.5-36) and the finger's shape and contact angle (gameplay assumptions)")
        so_id = f"table.pinholder_solenoid.{n:02d}"
        so_c = (x, y + 0.140, zs - 0.005)  # under the narrow head end, plunger toward the middle
        sog = Geo().cylinder(0.016, 0.05, "Y", so_c).cylinder(0.005, 0.02, "Y", (so_c[0], so_c[1] - 0.035, so_c[2]), segments=12)
        so = b.part(so_id, sog, so_c, ph, "solenoid_coil", collision="convex", source=R(so_id),
                    note="Under the narrow head end with its plunger pointing at the gripper shafts (OSM p.2-10 Figure "
                         "2-8 item 4; p.2-23 Figure 2-20). Energised, it opens the grippers.")
        b.pivot(so, pivot("linear", "-Y", 0.0, 0.008, "m", "de-energised", R(so_id),
                          note="Plunger stroke is a gameplay_assumption."))
        # pin detector plate: hangs under the holder from a hinge in the holder's head-end lugs
        pl_id = plate_ids[n - 1]
        hinge = (x, y + PLATE_HINGE_Y, zs + PLATE_HINGE_Z)
        pl = b.part(pl_id, detector_plate_geo(hinge, PLATE_REST_DEG), hinge, ph, "painted_steel", collision="convex",
                    source=R(pl_id, "6-19"),
                    note="Pin detector plate: a round plate over the pin spot on a tapered arm, about half the plate's "
                         "diameter wide at the hinge, that runs back under the swing shaft to a cross bar with two lugs, "
                         "each hung on a short pivot pin through the holder's lug at its head end (after PARTS p.21F item 20 "
                         "'Pin Detector Plate w/Pin' and item 26 'Pivot Pin'; the arm's side walls and the plate's ribs "
                         "drawn there are not modelled; OSM p.1-19 Figure 1-15; p.5-36 Figure 5-41 draws the plate wider "
                         "than the holder). Shown hanging at rest, "
                         f"sloping {PLATE_REST_DEG:g} degrees down toward the front (figure estimate: Figure 1-15, and p.1-22 Figure "
                         "1-18, which draws about 10 degrees; the plate is drawn straight, Figure 1-15 kinks it at the hinge). Must "
                         "hang level left to right (GS-TS p.6-9) and move freely (p.6-19). The plate clears the narrow head "
                         "ends of the holders in the row in front by about 22 mm in plan; OSM p.5-33 says to check that "
                         "clearance and prints no value. Disc and arm sizes are figure estimates (the disc is a little "
                         "smaller than the PARTS 5F inset, see DETECT_R); the thickness and the hinge lugs are gameplay "
                         "assumptions.")
        b.pivot(pl, plate_pivot())
        b.action(pl, "lift_on_pin", "rotation_euler", 0,
                 [(1, 0.0), (plate_touch, 0.0), (25, -PLATE_LIFT_DEG), (35, -PLATE_LIFT_DEG), (plate_leave, 0.0), (60, 0.0)],
                 description="A standing pin pushes the plate up as the table lowers to detecting height (OSM p.2-10), "
                             "and it drops back as the table rises (GS-TS p.6-19 problem 22). Timed against table "
                             "lower_to_detect (60 frames): the plate starts to turn when the pin head reaches it; the "
                             "two fractional key frames follow from the two heights. At the bottom of the stroke its "
                             "top touches the switch finger's roller; the last degree that works the switch (see the "
                             "pivot note) is left to Track 3, which knows whether a pin is already loaded.",
                 source=PLATE_SOURCE,
                 amplitude_note=f"{PLATE_LIFT_DEG:g} degrees: from the rest slope (figure estimate, OSM p.1-19 Figure 1-15) "
                                "to 3-5 mm under the pin holder (printed for the detecting height, OSM p.5-36)")

    # -- rear swing shaft, TS1 roller lever and switch, latch -------------------------------------
    back_y = shafts_y[-1]
    xs4 = support_x(L, back_y)
    ssh = Geo().cylinder(0.012, 2 * xs4 + 0.04, "X", (0.0, back_y, zs))  # supports are in table.rack (they do not turn)
    sws = b.part("table.swing_shaft", ssh, (0.0, back_y, zs), car, "machined_steel", collision="convex",
                 source=R("table.swing_shaft"), note="Swing shaft No.4, the rear (7-10) row, between its two supports.")
    rise = TS1_ROLLER_Y - TS1_ROLLER_Z
    b.pivot(sws, pivot("rotary", "X", 0.0, 90.0, "deg", "horizontal (must return here after setting, J1)",
                       M["table.swing_shaft"],
                       note="Positive = the holders' head ends rise (OSM p.1-22 Figures 1-18, 1-19). While the table roller "
                            "(table.ts1_mechanism) rides under the TS1 actuator arm, held at its home height, the angle "
                            f"is a function of the table height d below home: theta = {math.degrees(math.atan2(-TS1_ROLLER_Z, TS1_ROLLER_Y)):.2f} "
                            f"+ asin((d - {-TS1_ROLLER_Z:.3f}) / {math.hypot(TS1_ROLLER_Y, TS1_ROLLER_Z):.4f}) degrees for d "
                            f"from 0 to {rise:.3f} m, 90 below that (swing_angle in table.py). The arm, table.ts1_actuator_arm, "
                            "stays at its home height through the stroke (pushed up about 20 mm by the roller, OSM p.5-39; "
                            "gameplay_assumption). The real arm is spring tensioned (OSM p.2-13), so as the table leaves "
                            "home it can follow the roller down by up to those 20 mm, which would delay the swing by as "
                            "much of the stroke; the keys turn the holders from the first frame. J1 is the jam_ts1 verb: "
                            f"with the table at home this shaft turns to {TS1_JAM_DEG:g} degrees and the roller lifts the "
                            "arm onto the TS1 switch plunger (table.ts1_actuator_arm's pivot record). Known fault (not "
                            "resolved by the documents): the roller lever "
                            f"(figure estimate, rise {rise:.3f} m) makes the holders start back when the table is only "
                            f"{t - rise:.3f} m above its lowest, while pins just set are still inside them. Measured with "
                            "pin.glb standing on the ten spots, the holders, their switch actuators and the plates touch "
                            f"the set pins until frame {SET_PIN_CLEAR_FRAME:g}, when the table is "
                            f"{t * (SET_PIN_CLEAR_FRAME - SET_FRAMES[2]) / (SET_FRAMES[3] - SET_FRAMES[2]):.3f} m above its "
                            f"lowest. With this table travel ({t:.4f} m, Layout) the lever's rise and that clearing rise do "
                            "not fit; the real machine must differ in the travel, the lever or the holder shape, which no "
                            "page settles. Until then Track 3 must not let table.pinholder.NN, "
                            "table.pinholder_switch_actuator.NN and table.pin_detector_plate.NN act on pins standing on "
                            f"the deck between frames {SET_FRAMES[2]} and {SET_PIN_CLEAR_FRAME:g} of the set stroke."))
    b.action(sws, "swing_and_return", "rotation_euler", 0, swing_keys(t),
             description="Rotate to set the back row, then return to horizontal (TS1 is made if it cannot). Keyed like the "
                         "holders' swing_to_set. " + swing_description(t),
             source=M["table.swing_shaft"],
             amplitude_note="90 degrees: a gameplay_assumption (plumb, OSM p.1-18); the angle at each table height follows "
                            "from the roller lever, a figure estimate (OSM p.1-22 Figures 1-18, 1-19)")
    # roller lever at the left end: the roller hangs behind and below the shaft when the holders are
    # horizontal and swings up behind it when they go plumb (OSM p.1-22 Figures 1-18, 1-19; figure estimate)
    lever_x = -(xs4 - 0.024)
    roller_c = (lever_x, back_y + TS1_ROLLER_Y, zs + TS1_ROLLER_Z)
    ts1g = Geo().rod((lever_x, back_y, zs), roller_c, 0.007)
    ts1g.cylinder(0.018, 0.012, "X", (lever_x, back_y, zs))
    ts1g.cylinder(TS1_ROLLER_R, 0.016, "X", roller_c, segments=32)
    roller_col = Geo().cylinder(TS1_ROLLER_R, 0.016, "X", roller_c, segments=32)
    ts1 = b.part("table.ts1_mechanism", ts1g, (lever_x, back_y, zs), sws, "machined_steel", collision="convex",
                 collision_geo=roller_col, source=R("table.ts1_mechanism"),
                 note="Roller lever on the left end of the rear swing shaft: as the table rises, the TS1 actuator arm on "
                      "the frame forces the roller down and returns the holders to horizontal (OSM p.1-23 Figure 1-20; "
                      "p.5-39 Figure 5-45; 'a roller on the setting table's rear swing shaft', OSM p.2-13; the catalog "
                      "lists the Roller with the swing shafts, GS-X/CPO p.8F/9F item 15 on lever 24 'Lever (7-10 pin)' "
                      "of shaft assembly 4, GS-10 - GS-98 p.6F item 45, the same part number). TS1 is made if the shaft "
                      "cannot return (GS-TS J1). Lengths are figure estimates (OSM p.1-22 Figures 1-18, 1-19: the roller "
                      "low behind the shaft with the holders horizontal, high behind it with them plumb). The "
                      "TS1 actuator arm (table.ts1_actuator_arm) rests on this roller with the table at home. The "
                      "collision shape is the roller alone, the only part of the lever that meets anything (a hull of "
                      "the whole lever would reach into the arm's foot).")
    b.pivot(ts1, pivot("rotary", "X", 0.0, 90.0, "deg", "shaft horizontal: TS1 open", M["table.swing_shaft"],
                       note="Fixed on the rear swing shaft: it turns only with table.swing_shaft (its parent), never on its "
                            "own, so Track 3 leaves this node's own rotation at 0. The range is the shaft's. With the table "
                            "at home a shaft angle above 0 lifts table.ts1_actuator_arm by ts1_lift(angle) (that part's "
                            "pivot record), onto the TS1 switch plunger at "
                            f"{TS1_JAM_DEG:g} degrees (jam_ts1).",
                       driven_by="table.swing_shaft"))
    # TS1 jam switch assembly, fixed to the frame above the table roller: a switch plate with the switch on it, and
    # the actuator arm (table.ts1_actuator_arm) that slides on the plate with its foot on the roller (OSM p.5-39
    # Figure 5-45, p.2-13 Figure 2-11). Which ends of the two springs are fixed is not printed: here the lower ends
    # hook on the plate and the upper ends on the arm's spring bracket, so the springs pull the arm down toward the
    # roller (Kyle's decision, 2026-12-11; gameplay_assumption, see the arm's pivot note).
    if MACHINE_SERIES not in MACHINE_SERIES_CHOICES:
        raise ValueError(f"table: MACHINE_SERIES {MACHINE_SERIES!r} is not one of {MACHINE_SERIES_CHOICES}")
    if TS1_ARM_FOLLOW != 0.0:
        raise ValueError("table: TS1_ARM_FOLLOW must be 0.0 until swing_angle and swing_keys follow from it")
    ts1_parts = ("PARTS p.6F/7F items 33 and 39-46 (GS-10 - GS-98 Setting Table Swing Shafts, an inset marked 'FOR UNITS "
                 "SO EQUIPPED'; the GS-X/CPO swing shaft pages 8F/9F list no TS1 switch, arm, plate or spring bracket, "
                 "and no other page of the catalog does)")
    roller_top = roller_c[2] + TS1_ROLLER_R
    foot_y1 = roller_c[1] + math.hypot(TS1_ROLLER_Y, TS1_ROLLER_Z) - TS1_ROLLER_Y + 0.018  # past the roller's rearmost place
    rail_z = L.distributor_z - 0.05            # the left side frame's middle rail (frame.py), a 0.04 m tube
    rail_face = -(L.frame_x_c - 0.02)          # its inboard face
    px0, px1 = lever_x - 0.006, lever_x - 0.002   # the switch plate, just outboard of the roller's plane
    ry = roller_c[1]
    arm_x = lever_x + TS1_STEM_DX                 # the arm's plane: the stem slides 0.5 mm clear of the plate
    stem_top = roller_top + TS1_STEM_TOP
    bracket_z = stem_top - TS1_BRACKET_DZ         # the spring bracket's rod on the arm: the springs' upper ends
    pin_lo = roller_top + TS1_SPRING_LO           # the springs' fixed lower anchors on the plate
    jam_lift = ts1_lift(TS1_JAM_DEG)
    plunger_z = stem_top + jam_lift               # the plunger's underside: the stem top meets it at TS1_JAM_DEG
    s1c = (px0 - 0.014, ry, plunger_z + 0.012)    # the switch body beside the top of the arm (Figure 5-45 item 1)
    below = math.atan2(-TS1_ROLLER_Z, TS1_ROLLER_Y)
    jam_roller_y = back_y + math.hypot(TS1_ROLLER_Y, TS1_ROLLER_Z) * math.cos(math.radians(TS1_JAM_DEG) - below)
    if arm_x - 0.004 <= px1:
        raise ValueError("table: the TS1 actuator arm's stem is inside the switch plate")
    if not (s1c[2] - 0.025 < plunger_z and plunger_z + TS1_PLUNGER_T < s1c[2] + 0.025):
        raise ValueError("table: the TS1 switch plunger is not on the switch body at the jam lift")
    if not (ry - 0.012 < jam_roller_y < foot_y1):
        raise ValueError("table: at the jam angle the table roller is no longer under the TS1 actuator arm's foot")
    if s1c[2] + 0.025 >= rail_z - 0.003 or jam_lift <= 0.0:
        raise ValueError("table: the TS1 switch must sit on the plate below the rail bracket")
    if not (roller_top + 0.07 < pin_lo - 0.003 and pin_lo + 0.003 < bracket_z - 0.003 - TS1_HOME_PUSH):
        raise ValueError("table: the TS1 springs' lower anchors must be on the plate and below the arm's bracket")

    def ts1_plate() -> Geo:
        g = Geo().box_between((px0, ry - 0.03, roller_top + 0.07), (px1, ry + 0.03, rail_z + 0.003))      # switch plate
        # bracket to the rail, along the plate's rear edge: the switch cable (wiring.py) leaves the switch body
        g.box_between((rail_face, ry + 0.012, rail_z - 0.003), (px1, ry + 0.03, rail_z + 0.003))
        for sy in (-1.0, 1.0):
            # the springs' fixed lower anchors: two stub pins from the plate, clear of the stem (|dy| >= 0.016)
            g.rod((lever_x, ry + sy * 0.016, pin_lo), (lever_x, ry + sy * 0.028, pin_lo), 0.003, segments=8)
            # the tension springs, at home length, from the anchor up to the arm's spring bracket
            g.rod((lever_x, ry + sy * 0.022, pin_lo), (arm_x, ry + sy * 0.022, bracket_z), 0.003, segments=8)
        return g

    def ts1_arm(collision_only: bool = False) -> Geo:
        g = Geo().box_between((arm_x - 0.004, ry - 0.012, roller_top + 0.008), (arm_x + 0.004, ry + 0.012, stem_top))
        # the foot: long enough to stay on the roller, which only moves rearward of its home place as the shaft
        # turns; its front is flush with the stem's, so the lever's rod passes 1.2 mm under it on the set stroke
        g.box_between((arm_x - 0.006, ry - 0.012, roller_top), (arm_x + 0.006, foot_y1, roller_top + 0.008))
        if not collision_only:      # the spring bracket (PARTS item 42), a rod across the top of the arm
            g.rod((arm_x, ry - 0.026, bracket_z), (arm_x, ry + 0.026, bracket_z), 0.003, segments=8)
        return g

    def ts1_switch() -> Geo:
        g = switch_geo(s1c)
        # plunger from the switch body's inboard face through the plate, over the arm's stem
        g.box_between((px0 - 0.002, ry - 0.004, plunger_z), (arm_x + 0.006, ry + 0.004, plunger_z + TS1_PLUNGER_T))
        return g

    s1col = ts1_switch()
    s1col.merge(ts1_plate())
    s1 = b.part("table.switch_ts1", ts1_switch(), s1c, asm, "switch_body", collision="trimesh", collision_geo=s1col,
                source=R("table.switch_ts1", "6-12"),
                note="TS-1 jam switch, 'mounted on the back left side of the pinsetter frame near the 7 pin' (OSM p.2-13): "
                     "the switch on its switch plate and the actuator arm, table.ts1_actuator_arm, which slides on the "
                     "plate with its foot on the table roller, between two tension springs (OSM p.2-13 Figure 2-11; "
                     f"p.5-39 Figure 5-45 items 1 and 4-6; {ts1_parts}). Built as {MACHINE_SERIES} "
                     "(MACHINE_SERIES); the parts catalog lists these parts only for GS-10 - GS-98, so for a GS-X they "
                     "are cited to the service manual, which draws the assembly with no series restriction. The "
                     "figures draw the springs between the channel bracket at the top (PARTS item 42, 'Table Jam "
                     "Switch Actuator Spring Bracket') and a crossbar near the plate's lower edge. Which of the two "
                     "is fixed is not printed: here the lower ends hook on stub pins on the plate and the upper ends "
                     "on the arm's spring bracket, so the springs stretch as the roller lifts the arm and pull it "
                     "back down onto the roller (gameplay_assumption, see the arm's pivot note). If the rear swing "
                     "shaft cannot return to horizontal the roller overpowers the spring tensioned arm and the switch "
                     "is made (OSM p.2-13; GS-TS p.6-12, J1). The switch body is on the plate's outboard face, beside "
                     "the top of the arm, and works through a plunger that reaches through the plate over the arm's "
                     "stem: Figure 5-45 draws the switch on the same face as the arm, so the plunger and the face are "
                     f"gameplay assumptions. The plunger's underside is {jam_lift * 1000:.1f} mm above the stem top at "
                     "home, the lift the roller gives the arm at the jam angle "
                     f"({TS1_JAM_DEG:g} degrees, gameplay_assumption). Sizes are figure estimates. PARTS p.7F item 41 is "
                     "a Bracket on the switch plate, but no figure shows what it is fixed to: the flat bracket to the "
                     "left side frame's middle rail is a gameplay_assumption. The plate, bracket, spring anchors and "
                     "springs are the __mesh_01 piece; the springs have no registry ID and are static at their home "
                     "length (see table.ts1_actuator_arm's pivot record).")
    b.extra_mesh(s1, 1, ts1_plate(), "machined_steel")

    arm_o = (arm_x, ry, roller_top)               # the foot's underside, over the roller's top at home
    arm_src = doc(OSM, "5-39", "Section 5: Adjustments, TS1 Actuator Arm Adjustment, Figure 5-45 item 5")
    arm = b.part("table.ts1_actuator_arm", ts1_arm(), arm_o, asm, "machined_steel", collision="convex",
                 collision_geo=ts1_arm(collision_only=True), source=arm_src,
                 note="TS1 actuator arm (OSM p.5-39 Figure 5-45 item 5, p.2-13 Figure 2-11 item 5; 'TS1 Jam Assembly "
                      f"Arm', OSM p.1-23 Figure 1-20; {ts1_parts}, item 39 in assembly 44). A stem standing on a foot "
                      "that rests on the table roller, running up between the two tension springs to the spring "
                      "bracket at its top. With the table at home the arm 'should push upward approximately 20 mm, "
                      "and be located squarely on the table roller' (OSM p.5-39, a target setting, with no steps "
                      "printed) and it is drawn there. Figure 5-45 draws the roller in a fork at the arm's lower end, "
                      "but p.2-13 puts the roller on the setting table's rear swing shaft and the catalog lists it "
                      "with the shafts (GS-X/CPO p.8F/9F item 15, on lever 24 'Lever (7-10 pin)' of shaft assembly "
                      "4; GS-10 - GS-98 p.6F item 45): here the roller is on the shaft (table.ts1_mechanism) and the "
                      "arm has a foot. Figure 1-20 (schematic) draws the foot about 1.3 roller diameters long with the "
                      "stem rising from its rear end and the foot pointing forward; here the foot is as long as drawn "
                      "but the L is turned front to back, the stem over the roller's home place and the foot reaching "
                      "rearward, so the roller, which moves back as the shaft turns, stays under it through the whole "
                      "swing (gameplay_assumption; Figure 1-20's own geometry would leave the home roller ahead of the "
                      "foot, against 'located squarely on the table roller', OSM p.5-39). The arm's plane is "
                      f"{TS1_STEM_DX * 1000:.1f} mm inboard of the roller's so the stem slides clear of the switch plate "
                      "(gameplay_assumption). Sizes are figure estimates. Origin: the foot's underside over the roller's "
                      "top at home. Collision: the stem and foot (convex); the spring bracket is visual only.")
    spring_ends = [[[round(v, 5) for v in (lever_x, ry + sy * 0.022, pin_lo)],
                    [round(v, 5) for v in (arm_x, ry + sy * 0.022, bracket_z)]] for sy in (-1.0, 1.0)]
    spring_home = math.dist((lever_x, 0.0, pin_lo), (arm_x, 0.0, bracket_z))
    spring_jam = math.dist((lever_x, 0.0, pin_lo), (arm_x, 0.0, bracket_z + jam_lift))
    b.pivot(arm, pivot("linear", "Z", -TS1_HOME_PUSH, round(jam_lift, 5), "m",
                       "table at home: held up about 20 mm by the table roller, TS1 open (OSM p.5-39)",
                       doc(OSM, "2-13", "Section 2: Electronics, Switches, Solenoids and Motors, TS-1 Switch, Figure 2-11"),
                       note="A straight slide along +Z. Motion chosen from the figures, which print none: OSM p.5-39 "
                            "Figure 5-45 (the same drawing as p.2-13 Figure 2-11) draws the arm as a straight stem "
                            "running up between the two springs, parallel to them, to the channel bracket at the top of "
                            "the switch plate, with the 20 mm callout at the top and the push given as 'upward'; the "
                            "catalog lists no pivot part for item 39 (p.6F/7F), only fasteners (items 34-38 and nut "
                            "plate 43, for the plate and the item 42 spring bracket). The roller drives it: lift = "
                            f"ts1_lift(theta) = {math.hypot(TS1_ROLLER_Y, TS1_ROLLER_Z):.4f} sin(theta - "
                            f"{math.degrees(below):.2f} deg) + {-TS1_ROLLER_Z:.3f} m for a rear swing shaft angle theta "
                            "with the table at home (the rise of the roller's top; figure-estimate lever). The roller "
                            "stays under the foot through the whole shaft swing. Travel: 0 at home; the minimum, "
                            "-0.020 m, is the printed 'push upward approximately 20 mm' (OSM p.5-39) read as the drop "
                            "to where the springs alone would hold the arm (not printed; no action uses it); the maximum, "
                            f"{jam_lift * 1000:.2f} mm at {TS1_JAM_DEG:g} degrees (gameplay_assumption), is where the "
                            "stem top meets the underside of table.switch_ts1's plunger (contact_point) and TS1 is "
                            "made; switch-made travel and contact point are not printed. Strokes (follow_down_m, the "
                            "build config TS1_ARM_FOLLOW = 0.0; Kyle's decision, gameplay_assumption): the arm is "
                            "frame-mounted and meets the roller only as the table nears home. It is not keyed on "
                            "lower_to_set or lower_to_detect and stays at its home height: on the set stroke the roller "
                            "rides under it until the holders are plumb, then leaves it until it comes back on the way "
                            "up; on the detect stroke the shaft does not turn and the roller drops away with the table. "
                            "If the 20 mm push were the drop to the arm's stop, the real arm would follow the roller "
                            "down by up to 20 mm. Springs (no registry ID, drawn at home length in "
                            "table.switch_ts1__mesh_01): two tension springs (catalog item 33) from fixed lower anchors "
                            "on the plate to the spring bracket at the top of this arm (spring_ends, world coordinates "
                            "at rest, lower end first). The upper ends ride the arm, so at the jam lift each spring is "
                            "longer by about the lift (spring_length_home_jam_m): the springs resist the roller and "
                            "pull the arm down onto it, matching 'the roller overpowers a spring tensioned actuator "
                            "arm' (OSM p.2-13) and 'the TS1 Jam Assembly Arm forces the roller down' (OSM p.1-23). "
                            "Which spring end is fixed is not printed (gameplay_assumption, Kyle's decision "
                            "2026-12-11): the adjustment bolt leaders in Figure 5-45 point at the upper bracket, which "
                            "could instead mean the bracket is fixed to the plate and the springs lift the arm.",
                       driven_by="table.ts1_mechanism", rides="table.ts1_mechanism",
                       lift_formula="hypot_m * sin(theta - below_deg) - roller_z_m",
                       hypot_m=round(math.hypot(TS1_ROLLER_Y, TS1_ROLLER_Z), 5),
                       below_deg=round(math.degrees(below), 4), roller_z_m=TS1_ROLLER_Z,
                       jam_deg=TS1_JAM_DEG, makes_switch_at_m=round(jam_lift, 5),
                       contact_point=[round(v, 5) for v in (arm_x, ry, plunger_z)], makes="table.switch_ts1",
                       follow_down_m=TS1_ARM_FOLLOW, machine_series=MACHINE_SERIES,
                       spring_fixed_end="lower", spring_ends=spring_ends,
                       spring_length_home_jam_m=[round(spring_home, 4), round(spring_jam, 4)]))
    # J1: the table at home, the rear swing shaft held off horizontal and the roller lifting the arm onto the plunger.
    jam_src = M["table.swing_shaft"]
    jam_frames = [float(f) for f in range(int(TS1_JAM_KEYS[0][0]), int(TS1_JAM_KEYS[1][0]) + 1)]
    jam_frames += [float(f) for f in range(int(TS1_JAM_KEYS[2][0]), int(TS1_JAM_KEYS[3][0]) + 1)]

    def jam_angle(f: float) -> float:
        for (f0, a0), (f1, a1) in zip(TS1_JAM_KEYS, TS1_JAM_KEYS[1:]):
            if f0 <= f <= f1:
                return a0 + (a1 - a0) * (f - f0) / (f1 - f0)
        raise ValueError(f"frame {f} is outside TS1_JAM_KEYS")

    b.action(sws, TS1_JAM_VERB, "rotation_euler", 0, TS1_JAM_KEYS,
             description="J1 (TS1 Jam, GS-TS p.6-12): with the table at home the rear swing shaft cannot return to "
                         f"horizontal and stands at {TS1_JAM_DEG:g} degrees, so its roller (table.ts1_mechanism) "
                         "overpowers the TS1 actuator arm and makes the switch (OSM p.2-13), then returns once the jam "
                         f"is cleared. Play with table.ts1_actuator_arm__{TS1_JAM_VERB} on the same 36-frame clock. The "
                         "pin holders are not keyed: they are joined to the shafts and stand at the same angle, so "
                         "Track 3 poses table.pinholder.NN to it. Angle and timing are gameplay assumptions.",
             source=jam_src,
             amplitude_note=f"{TS1_JAM_DEG:g} degrees: the angle at which the roller lifts the arm onto the switch "
                            "plunger (gameplay_assumption)")
    b.action(arm, TS1_JAM_VERB, "location", 2, [(f, round(ts1_lift(jam_angle(f)), 6)) for f in jam_frames],
             description="Lifted by the table roller while table.swing_shaft__" + TS1_JAM_VERB + " holds the shaft off "
                         f"horizontal: lift = ts1_lift(shaft angle), a key on every frame of the two ramps, up "
                         f"{jam_lift * 1000:.2f} mm until the stem top meets the TS1 switch plunger (OSM p.2-13: the "
                         "roller overpowers the spring tensioned actuator arm to close the switch; J1, GS-TS p.6-12). "
                         "The springs are static: their lower ends stay where they were at rest.",
             source=doc(OSM, "2-13", "Section 2: Electronics, Switches, Solenoids and Motors, TS-1 Switch"),
             amplitude_note=f"{jam_lift * 1000:.2f} mm: the roller's rise at {TS1_JAM_DEG:g} degrees (figure-estimate "
                            "lever, gameplay_assumption angle)")

    latch_c = (latch_xy[0], latch_xy[1], zw)          # on its pedestal (table.rack)
    lg = Geo().box_between((latch_c[0] - 0.02, latch_c[1] - 0.006, latch_c[2] - 0.035), (latch_c[0] + 0.02, latch_c[1] + 0.006, latch_c[2] + 0.01))
    lg.cylinder(0.008, 0.03, "X", latch_c)
    lat = b.part("table.pinholder_shaft_latch", lg, latch_c, car, "machined_steel", collision="box",
                 source=R("table.pinholder_shaft_latch"),
                 note="At the back left of the table near the 7 pin, at the foot of the rear support (OSM p.1-18; p.1-22 "
                      "Figure 1-18 item 4). Shape is a gameplay_assumption, and so is the pedestal it pivots on (table.rack).")
    b.pivot(lat, pivot("rotary", "X", 0.0, 30.0, "deg", "latched", R("table.pinholder_shaft_latch"),
                       note="Swing angle is a gameplay_assumption."))

    # -- spotting tongs: on the tray floor, one two-armed tong per pin ---------------------------
    # OSM p.1-24 Figure 1-21 (photo of the table with the holders removed): the tongs of pins 1-3 sit on the
    # front spotting tong gear rack between rows 1 and 2, those of pins 4-10 on the rear spotting tong gear
    # rack between rows 3 and 4, each in line with its hole and across the rack from its pin, so the arms reach
    # over the rack. The diagonal spotting tong main gear rack along the right edge joins them to the square
    # shaft gears (PARTS p.5F: Toothed Rack (front), Toothed Rack Complete (center), Geared Rack). Front facing tongs at pins 1, 4, 5, 6 and rear facing at 2, 3, 7, 8, 9, 10 (OSM p.1-26).
    # One tong (PARTS p.13F with its list p.12F, p.15F with p.14F): a Deck Plate with a centre post; on the
    # post the two Pivot Wings that carry the Tongs, a Connector (Lever), and the Gear; two Connecting Links
    # from the connector to the wings. Both arms therefore turn about the one centre post, and the gear is on
    # the same post (the exploded views stack them on it; OSM p.1-26 Figure 1-23 draws the gear's arc off the
    # centre nut, so its exact place is a gameplay_assumption). The screws in the deck plate's end holes (the
    # corner dots of Figure 1-23) fasten the plate; they are not hinges.
    fig_tong = "OSM p.1-24 Figure 1-21"
    zg = z0 + TONG_Z
    rack_a_y = (rows_y[0] + rows_y[1]) / 2
    rack_b_y = (rows_y[2] + rows_y[3]) / 2
    main_a, main_b = (0.20, L.H + 0.02), (0.53, L.H + 0.62)   # diagonal main gear rack, right side
    md = (main_b[0] - main_a[0], main_b[1] - main_a[1])
    ml = math.hypot(*md)

    def main_rack_at(y: float) -> Vec2:
        return (main_a[0] + md[0] * (y - main_a[1]) / md[1], y)

    # Heights, bottom to top (gameplay assumptions: no side view shows a tong in the tray): racks, pinions and
    # tong gears lying on the floor, the connector and links on the gear, the two wings and the arms, the deck
    # plate. Each gear's tips reach 0.4-0.5 mm into the bar that stands for its rack's teeth.
    z_rack = (z0 + FLOOR_T, z0 + FLOOR_T + 0.006)
    z_link = (z_rack[1] + 0.0005, zg - TONG_ARM_H / 2 - 0.001)
    z_arm_top = zg + TONG_ARM_H / 2
    z_plate = (z_arm_top + 0.002, z_arm_top + 0.006)
    # The deck plate's two fastening screws, on the pin side of the centre post with the plate's wide edge, as
    # OSM p.1-26 Figure 1-23 draws them. The screws stand from the floor up through the arms' height, so they
    # stand just beyond the gear rack, which runs between the post and the pin (4 mm clear of it; the arms of
    # every tong pass them by 9 mm or more); the figure has no scale to place them more exactly.
    stud = (0.034, 0.056)
    crank = (0.0, -0.022)    # the gear's eccentric pin that carries the connector
    fork = (0.017, 0.004)    # the connector's two ends
    link_end = (0.031, 0.001)  # under each open wing, 0.6 of the way from the post to its ear
    tong_ids = [f"table.spotting_tong.{n:02d}" for n in pins]
    tg = Geo()
    for n in pins:
        def tp(s: float, t: float, z: float, n: int = n) -> Vec3:
            return (*tong_point(spots[n], n, s, t), z)

        tg.rod(tp(0.0, 0.0, z0 + FLOOR_T), tp(0.0, 0.0, z_plate[1]), 0.004)             # centre post
        tg.gear(TONG_GEAR_R, z_rack[1] - z_rack[0], 18, "Z", tp(0.0, 0.0, (z_rack[0] + z_rack[1]) / 2))
        for sx in (-1.0, 1.0):
            tg.rod(tp(sx * stud[0], stud[1], z0 + FLOOR_T), tp(sx * stud[0], stud[1], z_plate[1]), 0.004, segments=8)
            bar(tg, tp(*crank, 0.0)[:2], tp(sx * fork[0], fork[1], 0.0)[:2], 0.006, *z_link)           # connector
            bar(tg, tp(sx * fork[0], fork[1], 0.0)[:2], tp(sx * link_end[0], link_end[1], 0.0)[:2], 0.005, *z_link)
        tg.rod(tp(*crank, z_rack[1]), tp(*crank, z_link[1]), 0.004, segments=8)
        plan = [tp(-0.016, -0.014, 0.0), tp(0.016, -0.014, 0.0),
                tp(stud[0] + 0.008, stud[1] + 0.006, 0.0), tp(-stud[0] - 0.008, stud[1] + 0.006, 0.0)]
        tg.hexahedron([(x, y, z_plate[0]) for x, y, _ in plan] + [(x, y, z_plate[1]) for x, y, _ in plan])
    ra0, ra1 = (-0.24, rack_a_y), main_rack_at(rack_a_y)
    rb0, rb1 = (-hx + 0.065, rack_b_y), main_rack_at(rack_b_y)
    for p0, p1 in ((ra0, ra1), (rb0, rb1), (main_a, rb1)):
        bar(tg, p0, p1, 2 * TONG_RACK_HALF, *z_rack)
    for p in (ra1, rb1):  # pinions in the corners where the cross racks meet the main rack, in mesh with both
        k = TONG_RACK_HALF + 0.012 - 0.0005
        tg.gear(0.012, z_rack[1] - z_rack[0], 8, "Z", (p[0] - k * (1 - md[0] / ml) / (md[1] / ml), p[1] - k,
                                                       (z_rack[0] + z_rack[1]) / 2))
    tongs = b.part("table.spotting_tongs", tg, (0.0, yc, zg), car, "table_steel", collision="trimesh",
                   source=R("table.spotting_tongs", "6-20"),
                   note="Group of the ten spotting tongs, table.spotting_tong.01-.10 (their arms). This node keeps the "
                        "tong drive's hardware that has no ID of its own and does not move here. The three racks "
                        f"({fig_tong} items 4, 1 and 5; PARTS p.5F items 33, 34 and 1 with their list p.4F): the front "
                        "spotting tong gear rack (Toothed Rack, front) with the tongs of pins 1-3, the rear spotting tong "
                        "gear rack (Toothed Rack Complete, center) with those of pins 4-10, each tong in line with its "
                        "hole, and the diagonal spotting tong main gear rack (Geared Rack) on the right. For each tong (PARTS p.13F items 2-6 and "
                        "14, p.15F items 7 and 10-12; OSM p.1-26 Figure 1-23): the Deck Plate with its centre post and two "
                        "fastening screws, the Gear on the post against its rack, the Connector on the gear's pin and the "
                        "two Connecting Links. Front facing at pins 1, 4, 5 and 6, rear facing at the others (OSM p.1-26). "
                        "The parts lists do not use one tong turned round: PARTS p.12F lists different Connectors (items 3, "
                        "4), Pivot Wings (7, 8) and Tongs (12, 13), and two tong assemblies, item 20 for locations 1, 4, 5 "
                        "and 6 and item 21 for the others; p.14F lists an R.H. and an L.H. Tong and gives the Pivot (item "
                        "8) and Lever (item 11) by location. Here every tong is the same shape, a front facing one turned "
                        "half round (gameplay_assumption, tied to the gear direction TODO below). "
                        "Rack lines and the gear size are figure estimates. Gameplay assumptions: every height (no side "
                        "view shows the tongs in the tray), the deck plate's outline (narrower than drawn, so the open "
                        "arms of the next tong pass it) and its length: Figure 1-23 draws the plate's wide edge and its "
                        "two screws on the pin side of the centre nut, the screws about halfway to the edge; here the "
                        "screws stand just beyond the gear rack, which runs between the post and the pin, near the wide "
                        "edge (a longer plate would reach over the pin hole). Also the connector and link shapes, and "
                        "the two pinions where the "
                        "racks meet (PARTS p.5F shows one more Gear, item 21, at the Geared Rack; how the main gear rack "
                        "drives the two cross racks, and which way each tong's gear turns, is not shown: "
                        "TODO(UNVERIFIED)). The links are drawn for open tongs and end under the "
                        "wings. Racks, gears, connectors and links have no IDs and stay still when the arms close.")
    b.stands_for(tongs, group_of=tong_ids)
    b.pivot(tongs, pivot("rotary", "Z", 0.0, TONG_OPEN_DEG, "deg", "fully open (ST made)", M["table.tongs_open"],
                         note="Stands for each arm's swing about its tong's centre post (close: GS-TS p.6-20 problem "
                              "25; fully open: p.6-11 code 76), not a rotation of this node: turn the member tongs."))
    b.empty("table.tong_insert", (0.0, yc, zg), tongs, source=R("table.tong_insert", "6-20"), alias_of=tong_ids,
            note="The tong inserts are the damper strips on the inner faces of the tong arms (OSM p.1-26 Figure 1-23 item "
                 "3; PARTS p.13F item 11; 'the damper inserts in the tongs', OSM p.5-41; worn or missing: pins drop from "
                 "the tongs, GS-TS p.6-20 problem 26, and OSM p.5-41 says to check them when the table drops pins). They "
                 "ride the arms, so they are part of the arm meshes of table.spotting_tong.01-.10 and this ID has no part "
                 "of its own.")

    # The arms. One ID per tong, two arms, both on the tong's centre post. The owner object is the arm on the
    # right when looking from the post toward the pin (the +X arm of a rear facing tong, the -X arm of a front
    # facing one), which closes by turning counter-clockwise seen from above (+Z) on every tong. The left arm
    # is its __mirror twin on the same post; Track 3 gives it the owner's Z rotation times -1.
    for n in pins:
        cid = tong_ids[n - 1]
        facing = "front" if n in TONG_FRONT_FACING else "rear"
        post = (*tong_point(spots[n], n, 0.0, 0.0), zg)
        arm = b.part(cid, tong_arm_geo(spots[n], n, 1.0, z0), post, tongs, "table_steel", collision="convex",
                     collision_geo=tong_arm_geo(spots[n], n, 1.0, z0, grip_only=True), source=R(cid, "6-20"),
                     note=f"Spotting tong {n}, {facing} facing (OSM p.1-26), shown fully open (switch ST made). This object "
                          "is the tong's right arm seen from its centre post toward its pin; the left arm is "
                          f"{cid}__mirror, on the same post. An arm is a Pivot Wing turning on the deck plate's centre post "
                          "with the Tong fixed in its ear: a strip with an in-turned tip and the Damper (tong insert) on "
                          "its inner face (PARTS p.13F items 7, 8 and 10-13, p.15F items 2-4 and 8; OSM p.1-26 Figure 1-23 "
                          "items 2 and 3). The horizontal Shaft that joins tong and wing (PARTS p.13F item 10) is not a "
                          "separate hinge here. The post, deck plate, gear, connector and links are in "
                          f"table.spotting_tongs. Closed, the damper faces are {2 * TONG_GRIP_R * 1000:.0f} mm apart, the "
                          "pin's width at their lower edge with the table at detecting height (a consequence of this "
                          "model's heights, not a printed value). Arm length and the arms' spacing are figure estimates "
                          "cut down from Figure 1-23 to fit this tray; heights and the wing's shape are gameplay "
                          "assumptions. The collision shape is the strip, tip and damper.")
        b.pivot(arm, pivot("rotary", "Z", 0.0, TONG_OPEN_DEG, "deg", "fully open (ST made)", M["table.tongs_close"],
                           note="Positive = this arm closes on the pin (counter-clockwise seen from above, the same on "
                                f"all ten tongs). Track 3 turns {cid}__mirror about the same centre post (its own origin) "
                                "by this angle times -1 (the mirror entry). Racks, gears, connectors and links "
                                "(table.spotting_tongs) do not move. Close: GS-TS p.6-20 problem 25; fully open: p.6-11 "
                                "code 76. OSM p.1-26 Figure 1-23 reads 30 to 31 degrees from open to closed; "
                                f"{TONG_OPEN_DEG:g} is what fits this tray, which is narrower than the PARTS 5F plan. The "
                                "closed tong holds a pin by clamping it between the dampers, not by shape: stops on the "
                                "main gear rack end the closing and the drive clutch slips (OSM p.5-41), the centre pivot "
                                "links lock the closed tongs (OSM p.1-24), and with worn dampers or a weak clutch the "
                                "table drops pins (OSM p.5-41; GS-TS p.6-20 problem 26). "
                                "The closed arms do not wrap the pin, so Track 3 attaches the pin to the table while the "
                                "tong is closed instead of relying on contact."))
        b.mirror_part(arm, tong_arm_geo(spots[n], n, -1.0, z0), post, "table_steel", collision="convex",
                      collision_geo=tong_arm_geo(spots[n], n, -1.0, z0, grip_only=True), factor=-1.0,
                      note="The tong's left arm, on the same centre post as the owner: the owner's Z rotation times -1.")
        b.action(arm, "close", "rotation_euler", 2, [(1, 0.0), (16, TONG_OPEN_DEG)],
                 description="The tong closes on a standing pin (OSM p.1-24 to 1-26). The action turns the owner arm; "
                             "Track 3 turns the __mirror arm by -1 times the same angle. Played backwards it opens.",
                 source=M["table.tongs_close"],
                 amplitude_note=f"{TONG_OPEN_DEG:g} degrees: figure estimate (OSM p.1-26 Figure 1-23 reads 30 to 31), cut "
                                "to fit this tray")
    # square shaft gear train, right side (OSM p.1-24 Figure 1-21 items 5 and 6; PARTS 45G; figure estimate)
    gp = main_rack_at(L.H + 0.27)
    gn = (md[1] / ml, -md[0] / ml)                       # outboard normal of the main rack
    reach = 0.045 + TONG_RACK_HALF - 0.0005              # the large gear's tips 0.5 mm into the main rack's teeth
    gc = (gp[0] + gn[0] * reach, gp[1] + gn[1] * reach, z0 + FLOOR_T + 0.0095)    # large gear, against the rack
    sqx, sqy = gc[0], gc[1] - 0.068
    sq = Geo().box_between((sqx - 0.009, sqy - 0.009, z0 + FLOOR_T + 0.002), (sqx + 0.009, sqy + 0.009, zt + 0.04))
    sqs = b.part("table.square_shaft", sq, (sqx, sqy, zg), tongs, "machined_steel", collision="box",
                 source=R("table.square_shaft"),
                 note="Vertical square shaft on the right of the table that turns the tong gears. OSM shows it fixed in the "
                      "frame with the table gear sliding on it; the registry parents it to the tongs, so here it rides the table.")
    b.pivot(sqs, pivot("rotary", "Z", 0.0, 90.0, "deg", "tongs open", M["table.tongs_close"]))
    gg = Geo().gear(0.022, 0.014, 14, "Z", (sqx, sqy, gc[2])).gear(0.045, 0.014, 28, "Z", gc)
    gears = b.part("table.tong_drive_gears", gg, gc, sqs, "machined_steel", collision="convex",
                   source=R("table.tong_drive_gears"),
                   note=f"Square shaft gear and the large gear that drives the main gear rack ({fig_tong} items 5 and 6).")
    b.pivot(gears, pivot("rotary", "Z", 0.0, 360.0, "deg", "tongs open", M["table.tongs_close"]))
    cc = (-hx + 0.06, L.H + 0.50, zw + 0.04)
    clu = b.part("table.tong_clutch", Geo().cylinder(0.03, 0.03, "X", cc), cc, tongs, "machined_steel", collision="convex",
                 source=R("table.tong_clutch"), note="Tong drive clutch (dirty or lubricated: tongs will not close).")
    b.pivot(clu, pivot("rotary", "X", 0.0, 90.0, "deg", "disengaged", M["table.tongs_close"],
                       note="OSM puts the clutch and tong solenoid on the left side frame at the table drive; the registry "
                            "parents them to the tongs, so they ride the table here (left side)."))
    soc = (cc[0], cc[1] - 0.07, zw + 0.06)
    sol = b.part("table.tong_solenoid", solenoid_geo(soc, "Z", 0.018, 0.05), soc, tongs, "solenoid_coil",
                 collision="convex", source=R("table.tong_solenoid"))
    b.pivot(sol, pivot("linear", "-Z", 0.0, 0.01, "m", "de-energised", R("table.tong_solenoid"),
                       note="Plunger stroke is a gameplay_assumption."))
    stp = main_rack_at(L.H + 0.45)
    stc = (stp[0] + 0.045, stp[1], z0 + FLOOR_T + 0.034)  # right side, beside the main gear rack
    b.part("table.switch_st", switch_geo(stc), stc, car, "switch_body", collision="box", source=R("table.switch_st"),
           note=f"Switch ST: made with the tongs fully open (Table 6-2). Beside the main gear rack ({fig_tong}; figure estimate).")

    # -- the detector plate group and the pin detect switch alias ---------------------------------
    # The ten plates are table.pin_detector_plate.01-.10, each a child of its pin holder (built with the
    # holders above). These two IDs have no part of their own.
    det = b.empty("table.pin_detector_plate", (0.0, yc, z0 + DETECT_Z), car, source=R("table.pin_detector_plate", "6-19"),
                  group_of=plate_ids,
                  note="Group of the ten pin detector plates, table.pin_detector_plate.01-.10: one hangs under each pin "
                       "holder on a hinge at the holder's head end (OSM p.1-19 Figure 1-15; p.5-36 Figure 5-41; PARTS p.21F "
                       "item 20). No geometry of its own; where the empty sits is a gameplay_assumption.")
    b.pivot(det, plate_pivot("Stands for each plate's swing about its own hinge, not a rotation of this node: turn "
                             "the member plates. "))
    b.empty("table.pin_detect_switch", (0.0, yc, z0 + DETECT_Z), det,
            source=doc(OSM, "2-10", "Section 2 Electronics, Switches, Solenoids and Motors, Figure 2-8 Pin Holder Detecting"),
            alias_of=[f"table.pinholder_switch.{n:02d}" for n in pins],
            note="There is no separate pin detect switch: each pin holder has one switch, made by a pin dropping into the "
                 "holder and by the detector plate when a standing pin pushes it up (OSM p.2-10 Figure 2-8). This ID is "
                 "another name for table.pinholder_switch.01-.10.")

    # -- drive, fixed to the frame: motor, gears, shaft with cranks, chains, spring --------------
    mc = (L.motor_x, L.table_motor_y, L.motor_z)
    mot = b.part("table.motor", motor_geo(mc, 0.075, 0.20), mc, asm, "motor_housing", collision="convex",
                 source=doc(OSM, "1-33", "Section 1 Operations, Figure 1-29 Drive Frame Assemblies, item 4"),
                 note="1/2 hp with brake, rear left of the drive frame (OSM Figure 1-29).")
    bc = (mc[0] - 0.115, mc[1], mc[2])
    brake = b.part("table.motor_brake", Geo().cylinder(0.065, 0.03, "X", bc), bc, mot, "motor_housing", collision="convex",
           source=R("table.motor_brake"))
    b.extra_mesh(brake, 1, motor_grille((bc[0] - 0.015, bc[1], bc[2]), -1, 0.065), "machined_steel")
    tb = (mc[0], mc[1], mc[2] + 0.085)
    b.part("table.motor_terminal_block", Geo().box((0.07, 0.06, 0.04), tb), tb, mot, "connector", collision="box",
           source=R("table.motor_terminal_block"), note="Reverse two hot leads here to reverse the motor (p.6-11).")
    gc2 = (-L.frame_x_in + 0.06, L.table_shaft_y, L.table_shaft_z - 0.05)  # left drive frame, figure estimate
    gear_c = (gc2[0] + 0.05, gc2[1], gc2[2])
    # The motor shaft and reducer pinion are parallel. Keep the V-belt in
    # their shared groove plane, clear of the table shaft and sweep drive.
    drive = GearDrive.from_dimensions(ctx)
    tb_c1 = (mc[0] + 0.15, mc[1], mc[2])
    tb_c2 = drive.driven(tb_c1, gear_c[2] + 0.03)
    housing = Geo().box_between((gc2[0] - 0.04, gc2[1] - 0.10, gc2[2] - 0.11),
                                (gc2[0] + 0.04, tb_c2[1] + 0.044, gc2[2] + 0.11))
    # Feet bolt to the left longitudinal frame member.
    for dy in (-0.042, 0.042):
        housing.box((0.18, 0.028, 0.052), (mc[0], mc[1] + dy, L.frame_top_z + 0.026))
    b.extra_mesh(mot, 1, housing, "motor_housing")
    tb_len = drive.length
    tb_tiles = Geo.tiles_for(tb_len, SCROLL_PITCH["round_belt"])
    tbo = b.extra_mesh(mot, 2, drive.belt(tb_c1, tb_c2, tb_tiles), "scroll_table_drive_belt")
    sheaves = drive.pulley(tb_c2, driven=True)
    sheaves.merge(drive.pulley(tb_c1, driven=False))
    sheaves.rod((gc2[0] + 0.04, tb_c2[1], tb_c2[2]), (tb_c2[0] + 0.012, tb_c2[1], tb_c2[2]), 0.012)
    b.extra_mesh(mot, 3, sheaves, "machined_steel")
    b.scroll_loop("scroll_table_drive_belt", tbo, length=tb_len, tiles=tb_tiles,
                  travel="U increases the way the belt runs when its pulleys turn +X; the table shaft turns both ways "
                         "(see table.shaft), so Track 3 scrolls it either way",
                  travel_source="gameplay_assumption",
                  note="Table motor V-belt (table.motor__mesh_02; V-Belt 10 x 6 x 875 mm, PARTS p.10G); it has no registry "
                       "ID and its path is an assumption. The table motor is the only motor that turns both ways (OSM "
                       "p.1-32). The roller chain from the sprocket shaft to the main drive shaft gear (Roller Chain 77 "
                       "Link, PARTS p.28G; OSM p.5-48 Figure 5-58) is not modelled.")
    gbox = Geo().gear(0.11, 0.02, 40, "X", gear_c)
    gears_t = b.part("table.gears", gbox, gear_c, asm, "machined_steel", collision="convex", source=R("table.gears"),
                     note="Reducer and drive between the table motor and the table shaft; layout is a gameplay_assumption.")
    b.pivot(gears_t, pivot("rotary", "X", 0.0, 360.0, "deg", "home", M["table.motor_direction"]))

    crank = L.crank_arm
    b.use_dimension("pinsetter.table_crank_arm_length")
    shg = Geo().cylinder(0.02, 2 * L.frame_x_in - 0.06, "X", (0.0, L.table_shaft_y, L.table_shaft_z))
    shg.box_between((crank_x - 0.012, L.table_shaft_y - 0.02, L.table_shaft_z - crank - 0.02),
                    (crank_x + 0.012, L.table_shaft_y + 0.02, L.table_shaft_z))  # crank arm, pointing down at home
    sh = b.part("table.shaft", shg, (0.0, L.table_shaft_y, L.table_shaft_z), asm, "machined_steel", collision="convex",
                source=R("table.shaft"), note="Lateral table shaft with the crank arm at its right end (282 mm default, OSM p.5-28 Figure 5-32).")
    b.pivot(sh, pivot("rotary", "X", -360.0, 360.0, "deg", "home (cranks down, table raised)", M["table.shaft_clockwise"],
                      note="Positive = clockwise as seen from the left side, the OSM's CW/CCW convention (OSM p.1-4); "
                           "GS-TS p.6-10 names the clockwise rotation. The machine also turns the shaft counterclockwise "
                           "(negative), which has no action here."))
    b.action(sh, "rotate_clockwise", "rotation_euler", 0, [(1, 0.0), (76, 360.0)],
             description="One full revolution of the table shaft, clockwise as seen from the left (OSM p.1-4); GS-TS p.6-10 names this rotation.", source=M["table.shaft_clockwise"])

    hc = (crank_x, L.table_shaft_y, L.table_shaft_z - crank)
    hg = Geo().cylinder(0.018, 0.03, "X", hc).cylinder(0.006, 0.04, "X", hc)  # stays inside the side frame (x < 0.756) as the crank turns
    hadj = b.part("table.height_adjustment", hg, hc, asm, "machined_steel", collision="convex",
                  source=R("table.height_adjustment"),
                  note="Chain length pivot bearing on the right crank arm, hole 3 by default (OSM p.5-28, Figure 5-32).")
    b.pivot(hadj, pivot("linear", "Z", -0.03, 0.03, "m", "hole 3 (default)",
                        doc(OSM, "5-28", "Section 5 Adjustments, Lower Position Measurement, Figure 5-32"),
                        note="Moving the bearing between crank holes changes table height; hole spacing is a gameplay_assumption."))

    # Lift chain: from the chain-length pivot bearing on the crank, up over the sprocket at the top of
    # the right guide tower and down to the right-hand rack (OSM p.1-21; figure estimate).
    sprocket = (crank_x, L.tower_y, L.frame_top_z + 0.12)
    ch = Geo().polyline_tube([hc, (crank_x, L.tower_y - 0.05, sprocket[2] + 0.05), (crank_x, L.tower_y + 0.05, sprocket[2] + 0.05),
                              (L.tower_x, L.tower_y + 0.05, L.frame_top_z - 0.02)], 0.006, 6)
    chain = b.part("table.lowering_chain", ch, hc, asm, "machined_steel", collision="convex",
                   source=R("table.lowering_chain"),
                   note="Lift chain from the crank's pivot bearing over the right tower sprocket to the right-hand rack.")
    b.pivot(chain, pivot("rotary", "X", -30.0, 30.0, "deg", "hanging (table at home)", R("table.lowering_chain"),
                         note="Swings about the crank bearing as the cranks turn; the angle is a gameplay_assumption."))

    # vertical drive spring, left side: from swing shaft No.1 down and back to a low anchor by the next
    # support (OSM p.1-22 Figure 1-18 item 3, drawn fully expanded with the holders horizontal)
    sp_x = -(support_x(L, shafts_y[0]) - 0.043)
    spc = (sp_x, shafts_y[0], zs + 0.015)
    sp_end = (sp_x, shafts_y[1] - 0.04, zw + 0.05)
    turns, r = 14, 0.015
    sp_len = math.dist(spc, sp_end)
    sp_u = tuple((e - s) / sp_len for s, e in zip(spc, sp_end))
    sp_w = (0.0, -sp_u[2], sp_u[1])  # unit vector normal to the spring axis in the y-z plane (the axis has no x part)
    pts = []
    for k in range(turns * 8 + 1):
        ang = 2 * math.pi * k / 8
        t = sp_len * k / (turns * 8)
        pts.append((spc[0] + r * math.cos(ang), spc[1] + sp_u[1] * t + sp_w[1] * r * math.sin(ang),
                    spc[2] + sp_u[2] * t + sp_w[2] * r * math.sin(ang)))
    spr = b.part("table.spring", Geo().polyline_tube(pts, 0.003, 6), spc, car, "machined_steel", collision="convex",
                 source=R("table.spring"),
                 note="Shown as the vertical drive spring on the left of the table, which pulls the swing shafts toward "
                      "vertical: stretched from swing shaft No.1 down to an anchor by the next support while the holders are "
                      "horizontal (OSM p.1-22 Figure 1-18 item 3; PARTS 7F/9F). No document ties the TS 'table spring' "
                      "(p.6-19) to one part. Size is a figure estimate.")
    b.pivot(spr, pivot("linear", "-Z", 0.0, 0.06, "m", "holders horizontal (spring fully expanded)", R("table.spring"),
                       note="The spring relaxes along its own sloping axis as the holders go plumb (OSM p.1-22 Figure 1-19); "
                            "the axis and travel recorded here are a gameplay_assumption."))

    # -- switch A, in the switch cluster housing inside the right frame --------------------------
    scx, scy, scz = L.switch_cluster_center
    ac = (scx + 0.01, scy, scz - 0.09)  # under the switch cluster cam (x + 0.01, switch_cluster.CAM_DX; OSM p.2-4 Fig 2-2, p.5-26 Fig 5-29)
    swa = b.part("table.switch_a", switch_geo(ac), ac, asm, "switch_body", collision="box",
                 source=doc(OSM, "2-4", "Section 2 Switches, Figure 2-2 Switch Cluster"),
                 note="Closed with the table at home (GS-TS Table 6-2). In the switch cluster housing (OSM p.1-33, item 5).")
    aac = (ac[0], ac[1], ac[2] + 0.027)
    aa = b.part("table.switch_a_actuator", actuator_geo(aac, (0.0, 0.0, 1.0), 0.012), aac, swa, "switch_actuator",
                collision="box", source=R("table.switch_a_actuator"),
                note="Arm of switch A reaching up to the switch cluster cam (switch_cluster.cam); the cam holds A closed "
                     "at home (OSM p.2-4, GS-TS Table 6-2).")
    b.pivot(aa, pivot("rotary", "Y", 0.0, 20.0, "deg", "pressed: table at home, A closed", M["table.switch_a_home"]))
    b.action(aa, "release", "rotation_euler", 1, [(1, 0.0), (6, 20.0), (71, 20.0), (76, 0.0)],
             description="Switch A opens as the table leaves home and closes again when it returns.",
             source=M["table.switch_a_home"])

    # -- stroke limiter (frame side, left guide) -----------------------------------------------
    slc = (-L.tower_x - 0.02, L.tower_y + 0.01 - 0.07, 1.09)  # frame-mounted beside the left table tube
    slg = Geo().box_between((slc[0] - 0.015, slc[1] - 0.06, slc[2] - 0.02), (slc[0] + 0.015, slc[1] + 0.02, slc[2] + 0.02))
    slg.cylinder(0.01, 0.04, "X", slc)
    sl = b.part("table.stroke_limiter", slg, slc, asm, "machined_steel", collision="box", source=R("table.stroke_limiter"),
                note="Sets long or short stroke (pin detection height); place and shape are gameplay assumptions.")
    b.pivot(sl, pivot("rotary", "X", 0.0, 25.0, "deg", "long stroke position", M["table.stroke"]))
    # The coil lies horizontally on the left, with a short offset rod to
    # the plate and a hydraulic buffer below it (OSM 1-34, 2-21). The folded
    # carrier supports the solenoid independently of the moving arm.
    ssc = (slc[0] + 0.05, L.H + 0.97, 1.19)
    support = Geo().box_between((-L.frame_x_in, ssc[1] - 0.040, ssc[2] - 0.022),
                                (ssc[0] + 0.026, ssc[1] + 0.040, ssc[2] - 0.016))
    support.box_between((-L.frame_x_in, ssc[1] - 0.040, ssc[2] - 0.022),
                        (-L.frame_x_in + 0.008, ssc[1] + 0.040, L.frame_top_z - 0.145))
    support.box_between((-L.frame_x_in, slc[1] - 0.047, slc[2] - 0.102),
                        (slc[0] + 0.012, slc[1] - 0.018, slc[2] - 0.095))
    support.cylinder(0.012, 0.048, "Z", (slc[0], slc[1] - 0.032, slc[2] - 0.071))
    support.cylinder(0.006, 0.027, "Z", (slc[0], slc[1] - 0.032, slc[2] - 0.0335))
    b.extra_mesh(mot, 4, support, "painted_steel")
    solenoid = solenoid_geo(ssc, "Y", 0.016, 0.045)
    solenoid.rod((ssc[0], ssc[1] - 0.0225, ssc[2]), (ssc[0], ssc[1] - 0.045, ssc[2]), 0.006)
    sls = b.part("table.stroke_limiter_solenoid", solenoid, ssc, sl, "solenoid_coil",
                 collision="convex", source=doc(OSM, "2-21", "Figure 2-18 Stroke Limiter Solenoid"),
                 note="Coil high on the left side. Rigid linkage (mesh_01), buffer and bracket are figure estimates.")
    rod = Geo().polyline_tube([(ssc[0], ssc[1] - 0.045, ssc[2]), (ssc[0], ssc[1] - 0.10, ssc[2]),
                               (slc[0] - 0.014, ssc[1] - 0.22, slc[2] + 0.014),
                               (slc[0] - 0.014, slc[1], slc[2] + 0.014)], 0.004)
    b.extra_mesh(sls, 1, rod, "machined_steel")
    b.pivot(sls, pivot("linear", "Y", 0.0, 0.008, "m", "de-energised", M["table.stroke"],
                       note="Plunger stroke is a gameplay assumption. Direction from OSM Figure 2-18."))
