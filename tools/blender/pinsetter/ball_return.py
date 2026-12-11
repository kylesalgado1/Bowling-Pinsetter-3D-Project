"""The ball pit (ball_return.*) and the ball accelerator (ball_accelerator.*), 14 registry components.

The ball pit (OSM p.1-5 to 1-7) is the transport band on the pit floor between the kickbacks and
the ball cushion hanging across the pit in front of the elevator. The cushion guides the ball to
the ball door in the ball-return (+X) kickback (OSM p.1-6, p.5-8). The ball accelerator (OSM p.1-8)
stands between the two pinsetters of the lane pair, beside the ball-return kickback at
``L.accel_x``. Its flat belt runs on a front drum and on a rear drum that holds the three-phase motor
(OSM p.2-26). The belt grips the ball against the ball track rods and sends it forward to the
transition track and the return track. The accelerator hangs in the Ball Accelerator Box (PARTS
p.4D item 1, drawn on p.5D), ``ball_accelerator.box``: a sheet metal box with the ball door opening in
its side wall and an open front end. p.5D draws EJOT screws coming through the Ball Door Protector Plate
into nut plates in the box wall; six of them, through the lane model's kickback, are what holds the box
in this model, because the lane and environment models have no floor under it.

Hierarchy (registry). ``ball_return.assembly`` and ``ball_accelerator.assembly`` are static meshes.
They carry the parts that have no registry ID: band side frames, rollers and support boards, cushion
bearing blocks and shock absorber, the accelerator's drive frame (one centre beam with its brackets,
PARTS p.9D), bottom plate, ball track rods on their spacers, tension rod and spring, locking mechanism
bracket with the static half of the door's locking unit (frame, guide, solenoid and plunger), the ball
door shaft brackets, and the mounts that hold the accelerator in the box (PARTS p.4D, p.5D): two Front
Supports with a Front Accelerator Mount Bracket w/Pin each, on whose pins the Front Bracket hangs,
the Rear Bracket's end tabs screwed to the box walls, the bottom plate bolted to the box's front cross
channel, and the Rear Ball Rod Assembly Mount w/Pin on a ledge of the door wall.
``ball_return.ball_door_solenoid`` is a child of ``ball_accelerator.assembly`` and is only the locking
bolt with its fork, the part that moves. The band,
the band drive belt, the flat belt and the front drum get pivot records but no actions (loops, and a
drum that turns only with its loop). The ball door opens (MOTIONS), the cushion swings back on impact
(OSM p.1-6), and the locking solenoid forces the bolt down (OSM p.1-9).

Departures from the documents, each explained where it is built: the box is narrower than the width
taken for it and longer in proportion than PARTS p.5D draws it, its -x wall stands against the lane
model's kickback and its +x wall has no door opening; its door opening is larger than drawn; the
drive frame's mounts are 0.10-0.16 m higher on the walls than p.5D draws them, because the frame's
height follows the Layout; the Ball Door Protector Plates (PARTS p.4D items 2, 3) are absent; what the
Rear Ball Rod Assembly Mount w/Pin (item 13) stands on and what its pin enters are assumptions; the
door leaf stands inside the box wall, not in the door opening where OSM p.5-11 Figure 5-12 draws it,
and a ball does not fit between the wall and the open leaf; the ball track is 4 mm to +x of
``L.accel_x``; one of the two locking units of OSM p.5-12 Figure 5-13 is modelled, and the toggle
links between its plunger and the bolt are replaced by a static plunger pin in a slotted fork on the
bolt; the beam is solid; the drums are about 6 diameters apart; the sloped Accelerator Plate (PARTS
p.9D item 34) is absent.

Positions come from the Layout. The other literals here are figure estimates, read from OSM
Figures 1-2 to 1-5, 2-16, 5-7, 5-12 to 5-15 and PARTS p.5D and p.9D, or gameplay assumptions, and
each one says which.
"""

from __future__ import annotations

import math
from typing import Sequence

from bslib.build import Geo
from pinsetter.common import MOTIONS, OSM, PARTS, SCROLL_PITCH, Ctx, Vec, cable_geo, doc, pivot, ref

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
# The flat belt grips the ball and propels it forward to the ball lift (OSM p.1-8, text); the ball rides
# between the lower run and the ball track rods, so the lower run moves forward (Figure 1-4 arrows).
ACCEL_TRAVEL_SOURCE = doc(OSM, "1-8", "Section 1 Operations, Ball Accelerator, Figure 1-4")
# The door opens when the button at its top is pressed and the lever passes under the locking bolt; item 3 of the figure
# is the ball door closing spring (OSM p.1-9, text under Figure 1-5). MOTIONS['ball_return.ball_door'] cites GS-TS p.6-13,
# which only lists door faults, so the door's pivot and action cite this page.
DOOR_MOTION_SOURCE = doc(OSM, "1-9", "Section 1 Operations, Ball Accelerator, Figure 1-5 Ball Door Assembly")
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
# -- ball door lock (OSM p.1-9 Figure 1-5, p.2-19 Figure 2-16, p.5-12 Figure 5-13) ----------------
SOL_DY = 0.0            # the locking bolt hangs over the door centre: figure estimate (OSM p.1-8 Figure 1-4 item 8)
LOCK_TOP = 0.47         # top of the Bracket (locking mechanism) and of the solenoid: figure estimate (Figure 5-13 draws the
                        # unit about three bracket widths tall); it stays under the box's top plate
LOCK_SCREW_Z = (0.33, 0.43)       # the unit's two hex head screws in the upright's slots: figure estimate (Figure 5-13 item 5)
COIL_SIZE = (0.034, 0.04, 0.06)   # solenoid body, x y z: figure estimate (Figure 5-13: it fills the space between bolt and upright)
BOLT_BAR = (0.010, 0.024)         # locking bolt section, x y: figure estimate (Figure 5-13, Figure 2-16)
BOLT_FOOT = (0.020, 0.012)        # the bolt's foot: reach toward the centre line and thickness: figure estimate (Figure 5-13)
BOLT_TOP = 0.39         # upper end of the locking bolt, under the solenoid: figure estimate (Figure 5-13)
# What joins the solenoid to the bolt in the machine is a toggle of two links (OSM p.1-9 Figure 1-5, p.5-12 Figure 5-13):
# the plunger is pulled in (up) and the toggle forces the bolt down. The links have no registry ID and cannot move
# inside one rigid object, so they are replaced by a static plunger with a cross pin (on the assembly) in a slotted
# fork on the bolt: gameplay_assumption, every size below.
PLUNGER_R = 0.004       # static plunger rod under the solenoid: gameplay_assumption
LINK_PIN_R = 0.003      # its cross pin: gameplay_assumption
LINK_PIN_Z = 0.370      # height of the cross pin: gameplay_assumption
FORK_Y = (0.005, 0.009) # the fork's two cheeks either side of the plunger, |y| from the unit's centre: gameplay_assumption
FORK_Z0 = 0.360         # lower edge of the fork: gameplay_assumption (it stays above the bolt's guide when the bolt is down)
FORK_REACH = 0.008      # the fork ends this far beyond the plunger's axis: gameplay_assumption
BOLT_IN = 0.004         # the bolt's outer face inside the closed leaf's inner face: gameplay_assumption
LEVER_PROUD = 0.012     # door lever above the leaf's rim: gameplay_assumption
LEVER_CLEAR = 0.003     # lever under the resting bolt with the door key pressed: OSM p.5-12 prints 2-4 mm (not in dimensions.json)
LOCK_STROKE = 0.01      # bolt travel when the solenoid is energised: gameplay_assumption (it must exceed LEVER_CLEAR)
# -- ball accelerator (OSM Fig 1-4, Fig 5-14, Fig 5-15; PARTS p.9D GS-X/CPO Ball Accelerator) -------
ACC_HALF = 0.10         # half width of the unit about L.accel_x: fits between the kickbacks of the pair (gameplay_assumption)
TRAY_HALF = 0.075       # half width of the Bottom Accelerator Plate: gameplay_assumption (PARTS 9D draws a channel narrower than
                        # the cross brackets); it leaves room beside it for the Rear Ball Rod Assembly Mount w/Pin
BEAM_HALF = 0.04        # centre beam half width: figure estimate (PARTS 9D draws the section about twice as wide as tall)
PLATE_T = 0.006         # bracket sheet thickness: gameplay_assumption
LOCK_T = 0.003          # sheet thickness of the locking mechanism bracket: gameplay_assumption (the AS cable passes inside it)
CHEEK_IN = ACC_HALF - 0.012   # inner faces of the Motor Support Bracket cheeks (the rear drum's axle ends): gameplay_assumption
FLARE_Z = 0.16          # where the Motor Support Bracket's slanted sides reach the cheeks: figure estimate (PARTS 9D item 2)
LEVER_JOG = 0.16        # height of the pivot levers' outward step, above the belt: figure estimate (PARTS 9D item 14)
LEVER_AXLE_R = 0.007    # Axle between the pivot levers, in the holder's hook slots: figure estimate (PARTS 9D item 17)
TRAY_LIP, TRAY_END = 0.035, 0.07   # bottom plate side flanges and rear end above its underside: figure estimate (Fig 1-4, PARTS 9D)
TRAY_FOOT_Y = 0.05      # length of the feet under the bottom plate ahead of the box: gameplay_assumption
DRUM_R = 0.105          # front and rear drum radius: figure estimate (Fig 1-4, ~0.21 m)
DRUM_W = 0.15           # drum width: gameplay_assumption (not shown)
FLAT_BELT_W = 0.13      # flat belt width: gameplay_assumption (not printed)
FLAT_BELT_T = 0.006     # gameplay_assumption
RAIL_Z0, RAIL_Z1 = 0.22, 0.26   # centre beam bottom and top: figure estimate (Fig 1-4)
LEVER_TOP = 0.42        # pivot levers (front yoke) reach the tension spring: figure estimate (Fig 1-4, ~0.4 m)
SPRING_LEN = 0.185      # figure estimate: OSM p.5-13 prints ~185 mm hook to hook at proper tension; not in dimensions.json
SPRING_COIL = 0.085     # coil body within that length: figure estimate (Fig 5-14 inset, a little under half)
ROD_THREAD = 0.05       # tension rod thread beyond the outside nut: OSM p.5-13 hint (a starting point; not in dimensions.json)
TRACK_AHEAD = 0.33      # ball track rods run this far ahead of the front drum: figure estimate (Fig 1-4)
ROD_X = (-0.04, 0.04)   # ball track rods either side of the track's centre line: gameplay_assumption
ROD_R = 0.008           # gameplay_assumption
SPACER_R = 0.007        # Spacers under the ball rods (PARTS 9D item 27): gameplay_assumption
PIN_R = 0.005           # pin of the Front Accelerator Mount Bracket w/Pin (PARTS 4D item 9): gameplay_assumption
FLANGE_T = 0.004        # sheet thickness of the Front Bracket's down-turned flange: gameplay_assumption
SLOT_X = (0.066, 0.086) # the flange's two slots, distance from the centre line: figure estimate (PARTS 9D item 24)
# -- ball accelerator box (PARTS p.4D item 1 Ball Accelerator Box (complete), drawn on p.5D) -------
# The drawing prints no size. Its proportions, read by eye from the axonometric view with the box's width as 1:
# height about 3.7, length about 3.0, round door opening about 1.2 across with its centre 0.9 above the bottom and
# 0.64 of the length from the front, front flanges 0.22 each, foot flanges about 0.4. The known dimension is the
# width: the box is taken to be as wide as the lane capping that covers the ball return between the lanes
# (lane.capping_width, 10 1/2 in; that the two are equal is a gameplay_assumption). That gives a box about 0.99 m
# tall with a 0.32 m door opening, which is the opening the lane model cuts in its kickback from DOOR_R.
BOX_T = 0.002           # sheet thickness: gameplay_assumption (not printed)
BOX_GAP = 0.0002        # air between the lane model's kickback and the box's -x wall: gameplay_assumption
BOX_TOP_BELOW_FRAME = 0.006   # top plate below the kickback top, on which the side frame's base tube lies and overhangs
                        # the kickback by 7.5 mm (frame.py): gameplay_assumption. The box is then 0.947 m tall (drawn ~0.99 m).
BOX_FRONT_AHEAD = 0.23  # front end ahead of the Front Bracket: figure estimate (p.5D: front mount ~0.2 of the length back)
BOX_REAR_BEHIND = 0.035 # rear end behind the drive frame's rear end: figure estimate (p.5D: Mount Bracket ~0.9 of the length back)
BOX_FLANGE_GAP = 0.075  # half the clear width between the front flanges: figure estimate (p.5D, 0.57 of the width)
BOX_FLANGE_Z = (-0.10, -0.04)   # lower end of a front flange at the wall and at its free edge: gameplay_assumption. p.5D draws
                        # the flanges ending 0.16-0.25 of the height above the bottom; the Layout's ball track is higher than that
BOX_FOOT_W = 0.10       # out-turned foot flange: figure estimate (p.5D, ~0.4 of the width)
BOX_TOP_FLANGE = 0.02   # in-turned wall flange that the top plate's screws go into: gameplay_assumption (not visible on p.5D)
BOX_TOP_SCREWS = 7      # screw heads along each long edge of the top plate: figure estimate (p.5D)
BOX_OPEN_R = 0.17       # ball door opening radius, 10 mm more than the lane kickback's opening so that the 0.30 m leaf
                        # stands clear of it: gameplay_assumption. p.5D draws the opening about 1.0 box widths across
                        # (radius 0.13 m at this width); this is 1.27 widths
BOX_OPEN_SEG = 16       # strips across the opening
# p.5D draws the opening extended to the rear by a rectangular cut at the door's centre height (the level of the door
# arm in OSM p.5-11 Figure 5-12), from 0.84 to 1.36 opening radii behind the door centre and 0.58 radii above and
# below it, with a tongue left standing in the middle of its rear edge that carries countersunk screw 16.
BOX_NOTCH_Y = (0.14, 0.23)    # the cut, behind the door centre: figure estimate (p.5D)
BOX_NOTCH_Z = (-0.10, 0.10)   # and about the door centre's height: figure estimate (p.5D)
BOX_TONGUE_Y = 0.17           # front end of the tongue, behind the door centre: figure estimate (p.5D, about 1.0 radius)
BOX_TONGUE_Z = (-0.045, 0.04)   # the tongue's lower and upper edges: figure estimate (p.5D, -0.27 and +0.23 radii)
# Cross channel between the walls at the bottom of the front end (p.5D, two holes in its top face). The Bottom
# Accelerator Plate lies on it here (OSM p.1-8 Figure 1-4 draws the plate bolted down at about this station).
BOX_CHAN_H = 0.03       # channel height: figure estimate (p.5D, about 0.1 of the width)
BOX_CHAN_Y = (0.01, 0.07)     # its front and rear faces behind the box's front end: figure estimate (p.5D, about 0.25 of the width deep)
# EJOT Plastic Fastener (Nut Plate) and Screw (PARTS p.4D items 4, 5, washer 6): p.5D draws the screws coming through the
# Ball Door Protector Plate into nut plates that sit in rectangular holes of the box wall. Six are modelled round the opening.
EJOT_AT = ((-0.24, -0.12), (-0.24, 0.12), (0.26, -0.14), (0.26, 0.14), (-0.10, 0.24), (0.12, 0.24))  # behind and above the
                        # door centre (y, z): figure estimate (p.5D draws about 14 holes in rows; these are not their exact places)
EJOT_NUT = (0.004, 0.022, 0.014)   # nut plate, x y z: gameplay_assumption
EJOT_R = 0.003          # screw shank radius: gameplay_assumption (the printed '25 mm x 60 mm' is not a shank diameter I can read)
# Rear Ball Rod Assembly Mount w/Pin (PARTS p.4D item 13): p.5D draws it bolted from above (screw 10, washers 12, locknut 11
# underneath) to a horizontal surface at the bottom of the box just inside the door wall, under the door opening.
MOUNT13_LEDGE = 0.03    # in-turned ledge on the wall that it stands on: gameplay_assumption (the surface cannot be told from p.5D)
MOUNT13_Y = (-0.04, 0.04)     # the mount's base, about the door centre station: figure estimate (p.5D: under the opening)
# The gap between the lane's kickback and its mirror image about L.accel_x is 222.8 mm and the ball is 217 mm, so a wall
# standing against the kickback would leave the ball 0.7 mm. The ball track is therefore moved toward +x, where the box
# is as wide as the drawing makes it: gameplay_assumption (see the shared request about Layout.accel_x).
TRACK_DX = 0.004        # ball track centre line to +x of L.accel_x: gameplay_assumption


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


Span = tuple[float, float]


def _door_opening(yc: float, zc: float) -> tuple[list[float], list[tuple[Span, Span]]]:
    """The box wall's ball door opening about (yc, zc): stations along Y and, for each strip between two stations,
    the opening's (lower, upper) z at the strip's two ends. A circle with a flat bottom (the lane kickback's opening
    has the same bottom edge) and a rectangular cut that extends it to the rear at the door centre's height (PARTS
    p.5D). The tongue in the cut's rear edge is a separate sheet (``box_panels``)."""
    r, flat = BOX_OPEN_R, DOOR_FLAT + 0.01
    n0, n1 = BOX_NOTCH_Y
    stations = sorted({round(-r * math.cos(math.pi * i / BOX_OPEN_SEG), 6) for i in range(BOX_OPEN_SEG + 1)} | {n0, n1})

    def span(dy: float, mid: float) -> Span:
        s = math.sqrt(max(r * r - dy * dy, 0.0))
        lower, upper = -min(s, flat), s
        if n0 < mid < n1:
            lower, upper = min(lower, BOX_NOTCH_Z[0]), max(upper, BOX_NOTCH_Z[1])
        return (zc + lower, zc + upper)

    spans = [(span(a, (a + c) / 2), span(c, (a + c) / 2)) for a, c in zip(stations, stations[1:])]
    return [yc + d for d in stations], spans


def _sheet_with_opening(g: Geo, x0: float, x1: float, ys: Sequence[float], spans: Sequence[tuple[Span, Span]],
                        z0: float, z1: float) -> Geo:
    """A sheet in the YZ plane between x0 and x1, from z0 up to z1, with an opening right through it: each strip
    between two stations gets one solid below the opening and one above it."""
    for k, ((lo_a, hi_a), (lo_b, hi_b)) in enumerate(spans):
        ya, yb = ys[k], ys[k + 1]
        for (a0, b0), (a1, b1) in (((z0, z0), (lo_a, lo_b)), ((hi_a, hi_b), (z1, z1))):
            g.hexahedron([(x0, ya, a0), (x1, ya, a0), (x1, yb, b0), (x0, yb, b0),
                          (x0, ya, a1), (x1, ya, a1), (x1, yb, b1), (x0, yb, b1)])
    return g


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

    # Scroll UVs: the top run moves rearward (OSM p.1-7), against Geo.loop_belt's default with c1 the front roller.
    band_len = Geo.loop_length(c1, c2, ROLLER_R)
    band_tiles = Geo.tiles_for(band_len, SCROLL_PITCH["band"])
    band = Geo().loop_belt(c1, c2, ROLLER_R, 2 * BAND_HALF, BELT_T, "X", segments=12, tiles=band_tiles, reverse=True)
    tb = b.part("ball_return.transport_band", band, band_c, br_asm, "scroll_transport_band", collision="box",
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
    b.scroll_loop("scroll_transport_band", tb, length=band_len, tiles=band_tiles,
                  travel="top run toward the rear (+Y), carrying pins to the elevator",
                  travel_source=doc(OSM, "1-7", "Section 1 Operations, Transport Band"),
                  note="V runs across the full band width. The modelled loop is shorter than the 2450 mm band (PARTS p.6B).")

    # transport band drive belt: the V-belt from the transport band drive assembly down to the V pulley
    # on the rear roller (OSM p.5-7 Figure 5-5 item 2; OSM Fig 1-3 item 5). The green round belt from the
    # rear distributor shaft to the drive assembly is part of distributor.transport_drive.
    top = (DRIVE_ASM_X, L.dist_rear_shaft_y + DRIVE_ASM_DY, DRIVE_ASM_Z)
    low = (VPULLEY_X, c2[1], roll_z)
    # Scroll UVs: the V-belt turns the band's rear roller -X (band top rearward, OSM p.1-7): reverse of
    # Geo.loop_belt's default. How the drive assembly gets that sense from the rear shaft is not shown (distributor.py).
    db_loop = 2 * math.dist(low, top) + 2 * math.pi * VPULLEY_R
    db_tiles = Geo.tiles_for(db_loop, SCROLL_PITCH["round_belt"])
    db_geo = Geo().loop_belt(low, top, VPULLEY_R, DRIVE_BELT_W, 0.005, "X", segments=12, tiles=db_tiles, reverse=True)
    db_c = ((low[0] + top[0]) / 2, (low[1] + top[1]) / 2, (low[2] + top[2]) / 2)
    db = b.part("ball_return.transport_band_drive_belt", db_geo, db_c, tb, "scroll_transport_band_drive_belt", collision="convex",
                source=R("ball_return.transport_band_drive_belt"),
                note="V-belt from the transport band drive assembly (distributor.transport_drive, OSM p.5-7 Figure 5-5) down to "
                     "the V pulley on the outboard (-x) end of the band's rear roller (OSM Figure 1-3 item 5, drawn for a right "
                     "pinsetter, mirrored here). The upper pulley belongs to the distributor's drive assembly; its position is "
                     "copied from distributor.py and is a gameplay_assumption.")
    b.pivot(db, pivot("linear", "Y", 0.0, round(db_loop, 3), "m", "running with the distributor motor",
                      M["ball_return.transport_band"],
                      note="A loop running along its diagonal (the axis names the dominant direction). No action. Travel = one "
                           "loop of the modelled belt."))
    b.scroll_loop("scroll_transport_band_drive_belt", db, length=db_loop, tiles=db_tiles,
                  travel="turns the band's rear roller -X, so the band's top run moves rearward",
                  travel_source="gameplay_assumption",
                  note="Derived from the band's travel (OSM p.1-7); the belt's own sense is not printed. "
                       "TODO(UNVERIFIED): where the drive reverses between the rear distributor shaft and the band.")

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
    y_fb = y_rd - 0.16                                      # Front Bracket station (OSM Fig 1-4: just ahead of the rear drum)
    xt = ax + TRACK_DX                                      # centre line of the ball track
    lk_y = yd + SOL_DY                                      # the ball door's locking unit
    rim_z = zdoor + math.sqrt(DOOR_R ** 2 - SOL_DY ** 2)    # the leaf's rim under the locking bolt
    lever_top = rim_z + LEVER_PROUD
    bolt_z0 = lever_top + LEVER_CLEAR                       # lower end of the resting locking bolt
    bolt_x0 = x_door1 + BOLT_IN                             # the bolt bar's outer (-x) face
    bolt_x1 = bolt_x0 + BOLT_BAR[0]
    # The box (ball_accelerator.box, built after the assembly that is its registry parent): wall planes and extent
    bw0 = kb + kb_t + BOX_GAP                               # outer face of the -x wall, against the lane's kickback
    bw1 = kb + b.dim("lane.capping_width")                  # outer face of the +x wall, under the capping's +x edge
    wi0, wi1 = bw0 + BOX_T, bw1 - BOX_T                     # the walls' inner faces
    box_y0, box_y1 = y_fb - BOX_FRONT_AHEAD, y_ar + BOX_REAR_BEHIND
    box_top = L.frame_base_z - BOX_TOP_BELOW_FRAME
    wall_top = box_top - BOX_T

    ag = Geo()

    def bolt(x: float, y: float, z_top: float, z_bottom: float) -> None:
        """A vertical through bolt: hex head on ``z_top``, shank, hex nut under ``z_bottom``."""
        ag.cylinder(0.005, z_top - z_bottom, "Z", (x, y, (z_top + z_bottom) / 2), segments=8)
        ag.cylinder(0.008, 0.006, "Z", (x, y, z_top + 0.003), segments=6)
        ag.cylinder(0.008, 0.006, "Z", (x, y, z_bottom - 0.003), segments=6)

    def wall_screw(s: float, y: float, z: float, grip_t: float) -> None:
        """A screw through the box wall on side ``s`` (-1 or +1) and a part ``grip_t`` thick on the wall's inner face:
        shank, and washer and locknut inside. The button head outside is on the +x wall only: the -x wall's outer
        face lies against the lane model's kickback."""
        w_in, w_out = (wi0, bw0) if s < 0 else (wi1, bw1)
        x_nut = w_in - s * grip_t
        xa, xb = sorted((w_out, x_nut - s * 0.008))
        ag.cylinder(0.004, xb - xa, "X", ((xa + xb) / 2, y, z), segments=8)
        ag.cylinder(0.009, 0.0015, "X", (x_nut - s * 0.00075, y, z), segments=12)
        ag.cylinder(0.007, 0.006, "X", (x_nut - s * 0.0045, y, z), segments=6)
        if s > 0:
            ag.cylinder(0.008, 0.004, "X", (w_out + 0.002, y, z), segments=12)

    # Bottom Accelerator Plate (PARTS 9D item 23): a long shallow tray with upturned side flanges and rear end. It lies
    # on the box's front cross channel (ball_accelerator.box) and is bolted to it through the channel's two holes
    # (PARTS p.5D draws the channel and its holes; OSM Fig 1-4 draws the plate on a lower member with a bolt at its
    # front end: that this bolt is the channel's is a figure estimate). Ahead of the box it stands on two feet
    # (gameplay_assumption: no document shows what carries the plate's front half).
    tray_x0, tray_x1 = ax - TRAY_HALF, ax + TRAY_HALF
    tray_z0 = floor + BOX_CHAN_H                            # underside of the plate = top of the cross channel
    tray_z1 = tray_z0 + 0.01
    ag.box_between((tray_x0, y_af, tray_z0), (tray_x1, y_ar, tray_z1))
    for xa, xb in ((tray_x0, tray_x0 + PLATE_T), (tray_x1 - PLATE_T, tray_x1)):
        ag.box_between((xa, y_af, tray_z1), (xb, y_ar, tray_z0 + TRAY_LIP))
    ag.box_between((tray_x0 + PLATE_T, y_ar - PLATE_T, tray_z1), (tray_x1 - PLATE_T, y_ar, tray_z0 + TRAY_END))
    chan_y = (box_y0 + BOX_CHAN_Y[0] + box_y0 + BOX_CHAN_Y[1]) / 2
    for s in (-1.0, 1.0):
        bolt(ax + s * 0.02, chan_y, tray_z1, tray_z0 - BOX_T)
    for yy in (y_af + 0.03, (y_af + box_y0) / 2):
        ag.box_between((tray_x0, yy, floor), (tray_x1, yy + TRAY_FOOT_Y, tray_z0))
    # Rear Ball Rod Assembly Mount w/Pin (PARTS 4D item 13, drawn on p.5D): a base bolted down on the ledge of the
    # box's door wall under the door opening, with an upright lug at its rear end and a pin along the box, like the
    # Front Accelerator Mount Bracket w/Pin. p.5D draws the box without the ball rod assembly, so what the pin enters
    # is not shown: here it is a hole in an ear on the bottom plate's side flange (gameplay_assumption).
    m13_x0, m13_x1 = wi0, wi0 + MOUNT13_LEDGE
    m13_xc = (m13_x0 + m13_x1) / 2
    m13_y0, m13_y1 = yd + MOUNT13_Y[0], yd + MOUNT13_Y[1]
    m13_top = tray_z0 + 0.004
    m13_pin_z = m13_top + 0.018
    ag.box_between((m13_x0, m13_y0, tray_z0), (m13_x1, m13_y1, m13_top))                               # base
    ag.box_between((m13_xc - 0.008, m13_y1 - 0.004, m13_top), (m13_xc + 0.008, m13_y1, m13_pin_z + 0.010))  # lug
    ag.cylinder(PIN_R, 0.004 + 0.016, "Y", (m13_xc, m13_y1 - 0.004 + 0.010, m13_pin_z), segments=12)   # pin, rearward
    bolt(m13_xc, yd - 0.015, m13_top, tray_z0 - BOX_T)
    ear_y0, ear_y1 = m13_y1 + 0.006, m13_y1 + 0.006 + FLANGE_T                                          # ear on the plate
    ear_x0 = m13_x0 + 0.004
    ag.box_between((ear_x0, ear_y0, tray_z0), (tray_x0, ear_y1, m13_pin_z - PIN_R))
    ag.box_between((ear_x0, ear_y0, m13_pin_z + PIN_R), (tray_x0, ear_y1, tray_z0 + TRAY_LIP))
    ag.box_between((ear_x0, ear_y0, m13_pin_z - PIN_R), (m13_xc - PIN_R, ear_y1, m13_pin_z + PIN_R))
    ag.box_between((m13_xc + PIN_R, ear_y0, m13_pin_z - PIN_R), (tray_x0, ear_y1, m13_pin_z + PIN_R))
    # ball track rods (OSM Fig 1-4 item 4): low under the rear drum, a hump under the belt where the
    # ball is gripped, and a ramp from the ball door down toward the rear drum (figure estimate). They stand on
    # Spacers on the bottom plate at the front, the middle and the rear (PARTS 9D items 21, 27), which are taller
    # here than drawn because the Layout's band top is about 0.1 m above the plate.
    lower_run = zd - DRUM_R - FLAT_BELT_T
    ball_on_rods = math.sqrt((ball_d / 2 + ROD_R) ** 2 - ROD_X[1] ** 2) + ball_d / 2  # rod centre to ball top
    grip = lower_run + 0.016 - ball_on_rods  # rod centre where the belt squeezes the ball ~16 mm (gameplay_assumption)
    profile = [(y_af, -0.30), (y_fd + 0.20, grip), (L.H + 0.70, grip), (y_rd + 0.05, -0.33),
               (yd - DOOR_R, -0.32), (yd + DOOR_R + 0.03, -0.31)]

    def rod_z(y: float) -> float:
        """Height of the rods' centre line at ``y``."""
        for (ya, za), (yb, zb) in zip(profile, profile[1:]):
            if ya <= y <= yb:
                return za + (zb - za) * (y - ya) / (yb - ya)
        raise ValueError(f"y {y} is off the ball track")

    for dx in ROD_X:
        pts = [(xt + dx, yy, zz) for yy, zz in profile]
        ag.polyline_tube(pts, ROD_R, 8)
        for yy in (y_af + 0.03, L.H + 0.70, yd + 0.05):
            ag.cylinder(SPACER_R, rod_z(yy) - tray_z1, "Z", (xt + dx, yy, (rod_z(yy) + tray_z1) / 2), segments=10)

    # -- drive frame (PARTS 9D 'Drive Frame - Complete'): one rectangular beam above both drums. PARTS 9D draws a
    # hollow section; it is a solid bar here.
    bx0, bx1 = ax - BEAM_HALF, ax + BEAM_HALF
    beam_y0 = y_fd + 0.03                                    # the beam ends just behind the pivot levers (Fig 1-4)
    ag.box_between((bx0, beam_y0, RAIL_Z0), (bx1, y_ar, RAIL_Z1))
    under_z1 = RAIL_Z0 - 0.008                               # brackets under the beam sit on a stack of washers (PARTS 9D)
    under_z0 = under_z1 - PLATE_T
    cheek_out = CHEEK_IN + PLATE_T

    # Holder for Roll Lever (PARTS 9D item 31; OSM Fig 5-15): a U channel bolted under the beam's front end. Its cheeks
    # reach forward past the beam and end in hook slots. The slots take the Axle that joins the pivot levers (PARTS 9D
    # item 17, drawn on the line of the levers' large holes; OSM Fig 1-4 draws a round member in the hook): figure estimate.
    hold_y0, hold_y1 = y_fd - 0.03, y_fd + 0.16
    hold_z0 = RAIL_Z0 - PLATE_T
    hook_z = (RAIL_Z0 + RAIL_Z1) / 2
    ag.box_between((bx0 - PLATE_T, beam_y0, hold_z0), (bx1 + PLATE_T, hold_y1, RAIL_Z0))
    for s in (-1.0, 1.0):
        xa, xb = sorted((ax + s * BEAM_HALF, ax + s * (BEAM_HALF + PLATE_T)))
        ag.box_between((xa, y_fd + 0.008, hold_z0), (xb, hold_y1, RAIL_Z1))
        ag.box_between((xa, hold_y0, hold_z0), (xb, y_fd + 0.008, hook_z - 0.008))   # lower finger of the hook
        ag.box_between((xa, hold_y0, hook_z + 0.008), (xb, y_fd + 0.008, RAIL_Z1))   # upper finger
    ag.box_between((bx0, beam_y0 + 0.01, RAIL_Z1), (bx1, beam_y0 + 0.11, RAIL_Z1 + 0.003))  # plate on the beam top
    for yy in (beam_y0 + 0.035, beam_y0 + 0.085):
        bolt(ax, yy, RAIL_Z1 + 0.003, hold_z0)

    # Motor Support Bracket (PARTS 9D item 2; OSM Fig 1-4): a saddle over the beam, held by two bolts, whose sides
    # slant out to two cheeks. Each cheek has a slot that enters from the front and drops to a seat for the rear
    # drum's axle, and a rear leg.
    mb0, mb1 = y_rd - 0.05, y_rd + 0.05
    ag.box_between((bx0 - PLATE_T, mb0, RAIL_Z1), (bx1 + PLATE_T, mb1, RAIL_Z1 + PLATE_T))
    for yy in (y_rd - 0.025, y_rd + 0.025):
        bolt(ax, yy, RAIL_Z1 + PLATE_T, RAIL_Z0)
    for s in (-1.0, 1.0):
        xa, xb = sorted((ax + s * BEAM_HALF, ax + s * (BEAM_HALF + PLATE_T)))
        ca, cb = sorted((ax + s * CHEEK_IN, ax + s * cheek_out))
        ag.box_between((xa, mb0, RAIL_Z0), (xb, mb1, RAIL_Z1))
        ag.hexahedron([(ca, mb0, FLARE_Z), (cb, mb0, FLARE_Z), (cb, mb1, FLARE_Z), (ca, mb1, FLARE_Z),
                       (xa, mb0, RAIL_Z0), (xb, mb0, RAIL_Z0), (xb, mb1, RAIL_Z0), (xa, mb1, RAIL_Z0)])
        ag.box_between((ca, mb0, zd + 0.054), (cb, mb1, FLARE_Z))                       # above the slot
        ag.box_between((ca, mb0, zd - 0.035), (cb, y_rd - 0.012, zd + 0.03))            # lip under the slot's entry
        ag.box_between((ca, y_rd - 0.012, zd - 0.035), (cb, y_rd + 0.012, zd - 0.012))  # seat under the axle
        ag.box_between((ca, y_rd + 0.012, zd - 0.035), (cb, mb1, zd + 0.054))           # behind the axle
        ag.box_between((ca, mb1, zd - 0.035), (cb, y_rd + 0.085, 0.13))                 # rear leg

    # Front Bracket (PARTS 9D item 24; OSM Fig 1-4 and Fig 5-14, under the beam just ahead of the rear drum): a cross
    # bar with a down-turned flange across the unit that has an elongated slot near each end (PARTS 9D). Each slot
    # takes the pin of a Front Accelerator Mount Bracket w/Pin, which is screwed down on a Front Support, an angle
    # screwed to the box wall (PARTS 4D items 9, 29, 30 with screws 10, washers 12 and locknuts 11, drawn on p.5D,
    # which shows one mount bracket; one on each support is inferred from the two slots).
    # OSM Fig 1-4 draws, under the beam at this station, a plate with two holes and a hooked piece on top of it: read
    # here as a Front Support's wall leg and the mount bracket (figure estimate). p.5D draws the pin along the box,
    # on a lug at the rear end of the mount bracket's base (figure estimate).
    tab_z0 = under_z1 - 0.055
    pin_z = (tab_z0 + under_z0) / 2
    sup_z = tab_z0 - 0.004                                   # top of the Front Supports' legs
    fl0, fl1 = y_fb - 0.02, y_fb - 0.02 + FLANGE_T           # the Front Bracket's flange, at the bar's front edge
    fs_screw_z = sup_z - 0.03                                # the Front Supports' screws through the walls
    rb_screw_z = under_z1 - 0.035                            # and the Rear Bracket's
    ag.cylinder(0.011, RAIL_Z0 - under_z1, "Z", (ax, y_fb, (RAIL_Z0 + under_z1) / 2), segments=12)
    ag.box_between((ax - cheek_out, fl0, under_z0), (ax + cheek_out, y_fb + 0.02, under_z1))
    ag.box_between((bx0 + 0.01, y_fb - 0.03, RAIL_Z1), (bx1 - 0.01, y_fb + 0.03, RAIL_Z1 + 0.003))
    bolt(ax, y_fb, RAIL_Z1 + 0.003, under_z0)
    ag.box_between((ax - cheek_out, fl0, tab_z0), (ax + cheek_out, fl1, pin_z - PIN_R))        # flange below the slots
    ag.box_between((ax - cheek_out, fl0, pin_z + PIN_R), (ax + cheek_out, fl1, under_z0))      # and above them
    ag.box_between((ax - SLOT_X[0], fl0, pin_z - PIN_R), (ax + SLOT_X[0], fl1, pin_z + PIN_R))  # between the slots
    for s in (-1.0, 1.0):
        xa, xb = sorted((ax + s * SLOT_X[1], ax + s * cheek_out))                               # outside a slot
        ag.box_between((xa, fl0, pin_z - PIN_R), (xb, fl1, pin_z + PIN_R))
        wall = wi0 if s < 0 else wi1
        pin_x = ax + s * (SLOT_X[0] + SLOT_X[1]) / 2
        leg_end = ax + s * (SLOT_X[0] + 0.002)
        xa, xb = sorted((wall, wall - s * 0.003))                                               # Front Support: wall leg
        ag.box_between((xa, y_fb - 0.11, sup_z - 0.055), (xb, y_fb + 0.09, sup_z))
        xa, xb = sorted((wall, leg_end))                                                        # and the leg on top
        ag.box_between((xa, y_fb - 0.11, sup_z - 0.003), (xb, y_fb + 0.09, sup_z))
        for yy in (y_fb - 0.06, y_fb + 0.07):
            wall_screw(s, yy, fs_screw_z, 0.003)
        xa, xb = sorted((leg_end, pin_x + s * 0.024))                                           # mount bracket: base,
        ag.box_between((xa, y_fb - 0.085, sup_z), (xb, fl0 - 0.008, sup_z + 0.003))
        ag.box_between((pin_x - 0.008, fl0 - 0.012, sup_z + 0.003), (pin_x + 0.008, fl0 - 0.008, pin_z + 0.010))  # lug
        ag.cylinder(PIN_R, 0.012 + FLANGE_T + 0.006, "Y", (pin_x, fl0 - 0.012 + (0.012 + FLANGE_T + 0.006) / 2, pin_z),
                    segments=12)                                                                # and pin, through the slot
        bolt(pin_x + s * 0.012, y_fb - 0.06, sup_z + 0.003, sup_z - 0.003)

    # Rear Bracket (PARTS 9D item 25; OSM Fig 1-4): a cross channel under the beam's rear end with down-turned end tabs.
    # PARTS 4D lists it again as item 23 Mount Bracket (the same part number, 47-035228-003) and p.5D draws the leader
    # of its Button Hd. Socket Screw 22 (washer 12, locknut 11) ending on a hole in the side wall behind the door
    # opening, so it reaches from wall to wall here. p.5D has that hole, and the Front Supports' screws, level with
    # the top of the door opening; here both are 0.10-0.16 m higher, under the beam (departure, see the note).
    rb0, rb1 = y_ar - 0.055, y_ar - 0.005
    y_rb = (rb0 + rb1) / 2
    ag.cylinder(0.011, RAIL_Z0 - under_z1, "Z", (ax, y_rb, (RAIL_Z0 + under_z1) / 2), segments=12)
    ag.box_between((wi0, rb0, under_z0), (wi1, rb1, under_z1))
    for s in (-1.0, 1.0):
        wall = wi0 if s < 0 else wi1
        xa, xb = sorted((wall, wall - s * PLATE_T))
        ag.box_between((xa, rb0, tab_z0), (xb, rb1, under_z0))
        wall_screw(s, y_rb, rb_screw_z, PLATE_T)
    ag.box_between((bx0 + 0.01, y_rb - 0.02, RAIL_Z1), (bx1 - 0.01, y_rb + 0.02, RAIL_Z1 + 0.003))
    bolt(ax, y_rb, RAIL_Z1 + 0.003, under_z0)

    # tension spring, hooked on the cross pin at the pivot levers' tops, and the Tension Rod from the spring back to its
    # upright Bracket on the beam behind the rear drum, held by the two tensioning nuts (OSM p.5-13 Figure 5-14; PARTS
    # 9D items 1, 11, 33). PARTS 9D and Figure 5-14 draw the rod's front end as an open hook and OSM Figure 1-4 as a
    # ring; it is a closed ring here.
    y_hook = y_fd - 0.0145 + SPRING_LEN - 0.010              # rear hook centre: the hooks' outer ends are SPRING_LEN apart
    y_coil0 = y_fd + 0.045
    y_eye = y_hook + 0.012
    y_bar1 = y_rd + 0.17
    ag.ring(0.0105, 0.0145, 0.004, "X", (ax, y_fd, LEVER_TOP), segments=16)            # front hook round the cross pin
    ag.polyline_tube([(ax, y_fd + 0.0125, LEVER_TOP), (ax, y_coil0 - 0.008, LEVER_TOP), (ax + 0.022, y_coil0, LEVER_TOP)], 0.002, 6)
    ag.merge(_helix_y((ax, y_coil0, LEVER_TOP), SPRING_COIL, 0.022, 12, 0.0035))
    ag.polyline_tube([(ax + 0.022, y_coil0 + SPRING_COIL, LEVER_TOP), (ax, y_coil0 + SPRING_COIL + 0.008, LEVER_TOP),
                      (ax, y_hook - 0.008, LEVER_TOP)], 0.002, 6)
    ag.ring(0.006, 0.010, 0.004, "Z", (ax, y_hook, LEVER_TOP), segments=16)            # rear hook, through the rod's eye
    ag.ring(0.008, 0.012, 0.004, "X", (ax, y_eye, LEVER_TOP), segments=16)             # ring on the rod's front end
    y_nut1 = y_bar1 + 0.016                                                             # rear face of the outside nut
    ag.rod((ax, y_eye + 0.010, LEVER_TOP), (ax, y_nut1 + ROD_THREAD, LEVER_TOP), 0.004)
    ag.box_between((ax - 0.02, y_bar1 - PLATE_T, RAIL_Z1), (ax + 0.02, y_bar1, LEVER_TOP + 0.025))        # upright
    ag.box_between((ax - 0.02, y_bar1, RAIL_Z1), (ax + 0.02, y_bar1 + 0.04, RAIL_Z1 + PLATE_T))           # its foot
    bolt(ax, y_bar1 + 0.022, RAIL_Z1 + PLATE_T, RAIL_Z0)
    ag.cylinder(0.009, 0.002, "Y", (ax, y_bar1 + 0.001, LEVER_TOP), segments=12)                          # washer
    for yy in (y_bar1 + 0.0055, y_bar1 + 0.0125):                                                         # the two nuts
        ag.cylinder(0.008, 0.007, "Y", (ax, yy, LEVER_TOP), segments=6)

    # Bracket (locking mechanism) (PARTS 9D item 22; OSM Fig 1-4 item 8, p.5-12): a U bracket on the beam above the
    # door, as wide as the beam, with two slotted uprights. OSM p.5-12 Figure 5-13 draws a locking bolt/solenoid
    # assembly outboard of each upright, each held by two hex head screws through the slots: one unit for each lane's
    # ball door. This lane's unit is the one on the -x upright; the other lane's unit is not modelled. Static here:
    # the unit's frame plate against the upright, its two screws, the guide the locking bolt slides in and the
    # solenoid (the assembly's second mesh). The locking bolt is ball_return.ball_door_solenoid.
    lk0, lk1 = lk_y - 0.0325, lk_y + 0.0325
    slot_half = 0.014
    slots = ((LOCK_SCREW_Z[0] - 0.03, LOCK_SCREW_Z[0] + 0.03), (LOCK_SCREW_Z[1] - 0.03, LOCK_SCREW_Z[1] + 0.03))
    ag.box_between((bx0, lk0, RAIL_Z1), (bx1, lk1, RAIL_Z1 + LOCK_T))
    for xa in (bx0, bx1 - LOCK_T):
        for ya, yb in ((lk0, lk_y - slot_half), (lk_y + slot_half, lk1)):
            ag.box_between((xa, ya, RAIL_Z1 + LOCK_T), (xa + LOCK_T, yb, LOCK_TOP))
        # webs round the slots
        for za, zb in ((RAIL_Z1 + LOCK_T, slots[0][0]), (slots[0][1], slots[1][0]), (slots[1][1], LOCK_TOP)):
            ag.box_between((xa, lk_y - slot_half, za), (xa + LOCK_T, lk_y + slot_half, zb))
    plate_x0 = bx0 - 0.004
    guide_z0, guide_z1 = slots[0][0], slots[0][0] + 0.03
    half_bar = BOLT_BAR[1] / 2
    ag.box_between((plate_x0, lk_y - 0.03, slots[0][0]), (bx0, lk_y + 0.03, LOCK_TOP))                  # frame plate
    for zz in LOCK_SCREW_Z:                                                                             # hex head screws
        ag.cylinder(0.003, bx0 + LOCK_T + 0.006 - plate_x0, "X", ((plate_x0 + bx0 + LOCK_T + 0.006) / 2, lk_y, zz), segments=8)
        ag.cylinder(0.006, 0.004, "X", (bx0 + LOCK_T + 0.002, lk_y, zz), segments=6)
    ag.box_between((bolt_x1, lk_y - half_bar - 0.004, guide_z0), (plate_x0, lk_y + half_bar + 0.004, guide_z1))  # guide block
    for sy in (-1.0, 1.0):                                                                              # and its keeper
        ya, yb = sorted((lk_y + sy * half_bar, lk_y + sy * (half_bar + 0.004)))
        ag.box_between((bolt_x0 - 0.002, ya, guide_z0), (bolt_x1, yb, guide_z1))
    ag.box_between((bolt_x0 - 0.002, lk_y - half_bar, guide_z0), (bolt_x0, lk_y + half_bar, guide_z1))
    coil_lo = (plate_x0 - COIL_SIZE[0], lk_y - COIL_SIZE[1] / 2, LOCK_TOP - COIL_SIZE[2])
    coil_hi = (plate_x0, lk_y + COIL_SIZE[1] / 2, LOCK_TOP)
    # the solenoid's plunger, hanging out of the solenoid's underside, and its cross pin, which sits in the slots of
    # the fork on the locking bolt (see PLUNGER_R: a static stand-in for the toggle links)
    plunger_x = (coil_lo[0] + coil_hi[0]) / 2
    ag.cylinder(PLUNGER_R, coil_lo[2] - (LINK_PIN_Z - PLUNGER_R), "Z", (plunger_x, lk_y, (coil_lo[2] + LINK_PIN_Z - PLUNGER_R) / 2),
                segments=12)
    ag.cylinder(LINK_PIN_R, 2 * FORK_Y[1] + 0.004, "Y", (plunger_x, lk_y, LINK_PIN_Z), segments=12)
    # ball door shaft brackets above and below the shaft (OSM Fig 5-12 item 2 PLASTIC FRAMING, item 3 SHAFT), fixed
    # to the box's -x wall. PARTS p.5D draws an EJOT Screw, an Axle Wedge and a Locknut (items 7, 8, 18) at the rear
    # edge of the Ball Door Protector Plate, taken to be the shaft's holder; the plate is not modelled, so fixing the
    # framing to the wall is a gameplay_assumption.
    for zz in (zdoor - 0.225, zdoor + 0.205):
        ag.box_between((wi0, ys - 0.015, zz), (xs + 0.035, ys + 0.035, zz + 0.02))
    acc = b.part("ball_accelerator.assembly", ag, (ax, (y_fd + y_rd) / 2, zd), br_asm, "frame_steel",
                 collision="trimesh",
                 source=doc(OSM, "1-8", "Section 1 Operations, Ball Accelerator, Figure 1-4"),
                 note="Static accelerator structure between the two pinsetters of the pair, shared by both lanes. Origin "
                      "between the drums. Members and where each is drawn: one rectangular centre beam above both drums "
                      "(PARTS p.9D, inside the outline of item 32 Drive Frame - Complete, drawn as a hollow section and "
                      "modelled solid; OSM p.1-8 Figure 1-4; OSM p.5-14 Figure 5-15). Holder for Roll Lever, a U channel "
                      "under the beam's front end with hook slots (PARTS p.9D item 31; OSM p.5-14 Figure 5-15); that the "
                      "slots take the Axle between the pivot levers is a figure estimate (PARTS p.9D item 17; OSM p.1-8 "
                      "Figure 1-4). Motor Support Bracket, a saddle over the beam on two bolts with slanted sides, slotted "
                      "cheeks and a rear leg (PARTS p.9D item 2; OSM p.1-8 Figure 1-4); the slot outline is simplified. "
                      "Front Bracket under the beam just ahead of the rear drum and Rear Bracket under its rear end, each "
                      "on a bolt with washers (PARTS p.9D items 24, 25; OSM p.1-8 Figure 1-4, p.5-13 Figure 5-14). The "
                      "drive frame hangs in ball_accelerator.box by these two brackets. The Front Bracket has a "
                      "down-turned flange across the unit with an elongated slot near each end (PARTS p.9D item 24). "
                      "Each slot takes the pin of a Front Accelerator Mount Bracket w/Pin, which is screwed down on a "
                      "Front Support, an angle screwed to a box wall (PARTS p.4D items 9, 29, 30, 10, 11, 12, drawn on "
                      "p.5D GS-X/CPO Accelerator Box Assembly). p.5D draws one mount bracket, on the Front Support Right "
                      "Hand, with its pin along the box on an upright lug at the rear end of its base, and it draws "
                      "the box without the drive frame: that there is one on each support (taken from the Front "
                      "Bracket's two slots) and that the pins enter those slots are inferences (TODO(UNVERIFIED)). The "
                      "Rear Bracket is PARTS p.4D item 23 Mount Bracket (the same part number, 47-035228-003); p.5D "
                      "draws it across the box with down-turned end tabs, and the leader of its Button Hd. Socket "
                      "Screw (item 22, with 12, 11) ends on a hole in the side wall behind the door opening, so it "
                      "reaches from wall to wall here with a screw through each wall. Departure in height: p.5D draws "
                      "the Front Support screws and screw 22 at about 0.4 of the wall height, level with the top of "
                      f"the door opening; here they are at {(fs_screw_z - floor) / (box_top - floor):.2f} and "
                      f"{(rb_screw_z - floor) / (box_top - floor):.2f} of the box height, "
                      f"{fs_screw_z - zdoor - BOX_OPEN_R:.2f} m and {rb_screw_z - zdoor - BOX_OPEN_R:.2f} m above "
                      f"the top of the opening, because the drive frame's height follows the Layout (drum axis {zd - floor:.2f} m "
                      "above the floor) and the beam height read from OSM p.1-8 Figure 1-4, and the mounts sit "
                      "directly under the beam. The screws on the -x wall have no head outside, because "
                      "that face lies against the lane model's kickback. Tension "
                      "spring, Tension Rod, upright Bracket on the beam and two tensioning nuts (OSM p.5-13 Figure 5-14; "
                      "PARTS p.9D items 1, 11, 33); the spring is 185 mm over its hooks and the thread runs 50 mm past the "
                      "outside nut, the values OSM p.5-13 prints for proper tension and as a starting point. The spring "
                      "hooks on a cross pin at the levers' tops, which is a "
                      "gameplay_assumption (OSM p.5-14 Figure 5-15 draws its hook in a lever's top hole), and the rod's "
                      "hooked front end is a closed ring here. Bracket (locking mechanism), a U with two slotted uprights "
                      "(PARTS p.9D item 22; OSM p.1-8 Figure 1-4 item 8). OSM p.5-12 has two bolts mount each locking "
                      "bolt/solenoid assembly to the accelerator frame, and Figure 5-13 draws one such assembly outboard "
                      "of each upright, held by two hex head screws through the upright's slots, with the solenoid on "
                      "top and the locking bolt on the side away from the bracket. This lane's assembly is on the -x "
                      "upright: its frame plate, the two screws, the bolt's guide and the solenoid (mesh_01) are static "
                      "here, and the locking bolt is ball_return.ball_door_solenoid. The frame plate and the guide are "
                      "simplified shapes (gameplay_assumption); the bolt slides in the guide with a zero-clearance "
                      "fit. In the machine a toggle of two links joins the solenoid's plunger to the bolt: "
                      "energised, the plunger is pulled in and the toggle forces the bolt down (OSM p.1-9 Figure 1-5 "
                      "and text; p.5-12 step 4c and Figure 5-13). The links have no registry ID and their pivots "
                      "cannot be read from the figures (TODO(UNVERIFIED)), so they are replaced by a plunger rod "
                      "under the solenoid whose cross pin sits in the slots of a fork on the bolt "
                      "(gameplay_assumption); the plunger is static here and does not show the real plunger's "
                      "travel. Not modelled: the other lane's assembly on the +x upright. "
                      "Bottom Accelerator Plate as a shallow tray with side "
                      "flanges and an upturned rear end (PARTS p.9D item 23; OSM p.1-8 Figure 1-4). It lies on the "
                      "cross channel at the bottom of the box's front end and is bolted to it by two bolts through "
                      "the two holes PARTS p.5D draws in the channel (OSM p.1-8 Figure 1-4 draws the plate on a "
                      "lower member with a bolt at that member's front end; that this is the channel is a figure "
                      "estimate). Ahead of the box the plate stands on two feet (gameplay_assumption: no document "
                      "shows what carries its front half), which reach down to the floor level; the lane and "
                      "environment models have no floor there. Rear Ball Rod Assembly Mount w/Pin (PARTS p.4D item "
                      "13): p.5D draws it bolted from above (screw 10, washers 12, locknut 11 underneath) to a "
                      "horizontal surface at the bottom of the box just inside the door wall, under the door "
                      "opening, with an upright lug and a pin like the front mount bracket's. It is built there on "
                      "a ledge of the box wall. What the surface is and what the pin enters are not shown (p.5D "
                      "draws the box without the ball rod assembly): the ledge, and the ear on the plate's side "
                      "flange whose hole takes the pin, are gameplay_assumptions (TODO(UNVERIFIED)). Ball track rods "
                      "with a hump under the belt (OSM p.1-8 Figure 1-4 item 4) on Spacers at the front, the middle "
                      "and the rear (PARTS p.9D items 21, 27; p.9D draws a screw 28 with lockwasher 20 coming up "
                      "through the plate under a spacer, not modelled), and the ball door shaft brackets (OSM p.5-11 "
                      "Figure 5-12 item 2), fixed to the box's -x wall (gameplay_assumption: PARTS p.5D draws an "
                      "EJOT Screw, an Axle Wedge and a Locknut, items 7, 8, 18, at the rear edge of the Ball Door "
                      "Protector Plate, taken here to be the door shaft's holder; the plate is not modelled). The "
                      "part names are those printed in the "
                      "PARTS p.4D and p.8D indexes. Every size and every "
                      "position along the beam is a figure estimate taken from those drawings by eye; plate thicknesses, "
                      "the cheek spacing, the bottom plate's width, the rod spacing, the rods' heights, the fastener "
                      "sizes and the solid beam section are gameplay_assumptions. "
                      f"The ball track's centre line is {TRACK_DX * 1000:.0f} mm to +x of Layout accel_x, so that the ball "
                      "clears the box's -x wall (gameplay_assumption). Not "
                      "modelled: the sloped Accelerator Plate under the door (PARTS p.9D item 34; OSM p.1-8 Figure 1-4), "
                      "and the rods lying on the plate at their ends (OSM p.1-8 Figure 1-4). The "
                      "Layout puts the band top and the transition track about 0.1 m above the plate, so the rods stay "
                      "at that height and their Spacers are taller than PARTS p.9D draws them.")
    b.extra_mesh(acc, 1, Geo().box_between(coil_lo, coil_hi), "solenoid_coil")

    # rear drum with the built-in three-phase motor (OSM p.1-8, p.2-26)
    rd = (ax, y_rd, zd)
    mg = Geo().cylinder(DRUM_R, DRUM_W, "X", rd, segments=32)
    mg.cylinder(0.05, 2 * CHEEK_IN, "X", rd, segments=16)  # end bells, up to the bracket cheeks
    mg.cylinder(0.011, 2 * cheek_out, "X", rd, segments=12)  # axle ends in the cheeks' slots
    for s in (-1.0, 1.0):
        mg.cylinder(0.016, 0.006, "X", (ax + s * (cheek_out + 0.003), y_rd, zd), segments=6)  # axle nuts (OSM Fig 1-4)
    mot = b.part("ball_accelerator.motor", mg, rd, acc, "motor_housing", collision="convex",
                 source=doc(OSM, "2-26", "Section 2 Electronics, Switches, Solenoids and Motors, Ball Accelerator Motor"),
                 note="Rear drum with the motor inside; it runs continuously while either pinsetter runs (OSM p.2-26). The "
                      "registry has movable: false, so the drum gets no pivot even though it turns. Its axle ends sit in the "
                      "slots of the Motor Support Bracket with a hex nut outside each cheek (OSM p.1-8 Figure 1-4; PARTS "
                      "p.9D item 10); axle and nut sizes are figure estimates. The cable runs from the +x end bell up to "
                      "the beam and along its side to the terminal box (PARTS p.9D draws a cable on item 10 and on the "
                      "Terminal Box w/Cable, item 8); the route is a gameplay_assumption. The terminal box sits on the beam "
                      "top at the rear, where OSM p.1-8 Figure 1-4 draws an unlabelled box (figure estimate).")
    # terminal box on the beam top at the rear: figure estimate (Fig 1-4 draws an unlabelled box there; PARTS 9D item 8)
    tbox = (ax + 0.02, L.H + 1.69, RAIL_Z1 + 0.035)
    b.extra_mesh(mot, 1, Geo().box((0.14, 0.06, 0.07), tbox), "connector")
    lead_x = bx1 + 0.005                             # lying against the beam's +x side
    lead_z = (RAIL_Z0 + RAIL_Z1) / 2
    lead = [(x1 - 0.018, y_rd + 0.035, zd + 0.02), (x1 - 0.018, y_rd + 0.11, zd + 0.02),
            (x1 - 0.018, y_rd + 0.11, lead_z), (lead_x, y_rd + 0.13, lead_z),
            (lead_x, tbox[1] - 0.05, lead_z), (lead_x, tbox[1] - 0.05, tbox[2]),
            (lead_x, tbox[1] - 0.03, tbox[2])]  # out of the +x end bell, behind the bracket cheek, along the beam
    b.extra_mesh(mot, 2, cable_geo(lead, 0.005), "wire_black")

    # front drum ("front pulley" in GS-TS p.6-20) and its pivot levers (the "front yoke")
    fd = (ax, y_fd, zd)
    pg = Geo().cylinder(DRUM_R, DRUM_W, "X", fd, segments=32)
    for s in (-1.0, 1.0):
        pg.cylinder(DRUM_R * 0.5, 0.01, "X", (ax + s * (DRUM_W / 2 + 0.004), y_fd, zd), segments=16)
    fp = b.part("ball_accelerator.front_pulley", pg, fd, acc, "machined_steel", collision="convex",
                source=R("ball_accelerator.front_pulley"),
                note="Front drum of the flat belt (OSM Figure 1-4 item 2). It is carried at the pivot levers' lower ends and "
                     "turns with the belt.")
    b.pivot(fp, pivot("rotary", "-X", 0.0, 360.0, "deg", "turning with the belt", M["ball_accelerator.flat_belt"],
                      note="Seen from +x the drum turns so the lower belt run moves forward (-Y), as the arrows in Figure 1-4 "
                           "show. No action: the drum turns only with the belt, which is a loop (and the rear drum is static "
                           "in the registry). Speed is a gameplay_assumption."))

    # Pivot levers (PARTS 9D item 14; OSM Fig 5-15): upper bars against the holder's cheeks, stepped out below the beam
    # to straddle the drum. The Axle between them (PARTS 9D item 17) lies in the holder's hook slots and two cross
    # screws (item 13) clamp the pair above the beam, as OSM Fig 1-4 and Fig 5-15 draw them.
    yk = Geo()
    lev_in, lev_out = BEAM_HALF + PLATE_T, BEAM_HALF + PLATE_T + 0.01
    low_in, low_out = ACC_HALF - 0.016, ACC_HALF - 0.006
    screw_zs = (RAIL_Z1 + 0.025, LEVER_TOP - 0.04)   # figure estimate (Fig 1-4); the AS cable passes between them
    for s in (-1.0, 1.0):
        xa, xb = sorted((ax + s * low_in, ax + s * low_out))
        yk.box_between((xa, y_fd - 0.025, zd - 0.03), (xb, y_fd + 0.025, LEVER_JOG + 0.01))
        xa, xb = sorted((ax + s * lev_in, ax + s * low_out))
        yk.box_between((xa, y_fd - 0.025, LEVER_JOG), (xb, y_fd + 0.025, LEVER_JOG + 0.01))        # the step
        xa, xb = sorted((ax + s * lev_in, ax + s * lev_out))
        yk.box_between((xa, y_fd - 0.025, LEVER_JOG), (xb, y_fd + 0.025, LEVER_TOP + 0.015))
        for zz in screw_zs:                                                                         # screw head and nut
            yk.cylinder(0.007, 0.005, "X", (ax + s * (lev_out + 0.0025), y_fd, zz), segments=6)
    for zz in screw_zs:                                                            # M8 x 150 screws, head at -x
        yk.cylinder(0.004, 0.15, "X", (ax - lev_out - 0.005 + 0.075, y_fd, zz), segments=8)
    yk.cylinder(LEVER_AXLE_R, 2 * (lev_out + 0.003), "X", (ax, y_fd, hook_z), segments=12)   # Axle, in the hook slots
    yk.cylinder(0.012, 2 * low_out, "X", fd, segments=12)                           # front drum shaft
    yk.cylinder(0.01, 2 * lev_out, "X", (ax, y_fd, LEVER_TOP), segments=12)         # spring cross pin (gameplay_assumption)
    b.part("ball_accelerator.front_yoke", yk, fd, acc, "painted_steel", collision="convex",
           source=R("ball_accelerator.front_yoke"),
           note="The two pivot levers that carry the front drum: GS-TS p.6-20 'both yoke halves'. OSM p.5-14 Figure "
                "5-15 calls them pivot levers, and they are tapped to align the belt. Each lever is a bar against a cheek "
                "of the Holder for Roll Lever that steps outward below the beam to pass the drum (PARTS p.9D item 14; OSM "
                "p.5-14 Figure 5-15). The Axle between the levers (PARTS p.9D item 17, drawn on the line of their large "
                "holes) is placed in the holder's hook slots (OSM p.1-8 Figure 1-4 draws a round member in the hook). Two "
                "cross screws clamp the pair above the beam (PARTS p.9D item 13, printed on p.8D as Hex Head Screw (M8 x "
                "150 mm); OSM p.5-14 Figure 5-15 LOOSEN SCREWS; OSM p.1-8 Figure 1-4). Lever height, the step, the screw "
                "heights and the axle size are figure estimates; the lever spacing at the drum and the cross pin that "
                "the spring hooks on are gameplay_assumptions (Figure 5-15 draws the spring's hook in a lever's top "
                "hole). The levers' hooked lower ends and the flats on the Axle (PARTS p.9D) are not modelled.")

    # Scroll UVs: upper run rearward, lower run forward with the ball (OSM Figure 1-4 arrows): reverse of
    # Geo.loop_belt's default with c1 the front drum.
    fb_len = Geo.loop_length(fd, rd, DRUM_R)
    fb_tiles = Geo.tiles_for(fb_len, SCROLL_PITCH["flat_belt"])
    fb = Geo().loop_belt(fd, rd, DRUM_R, FLAT_BELT_W, FLAT_BELT_T, "X", segments=16, tiles=fb_tiles, reverse=True)
    fbc = (ax, (y_fd + y_rd) / 2, zd)
    flat = b.part("ball_accelerator.flat_belt", fb, fbc, acc, "scroll_accelerator_flat_belt", collision="box",
                  source=doc(OSM, "1-8", "Section 1 Operations, Ball Accelerator, Figure 1-4 item 7"),
                  note="Flat belt on the front and rear drums. The ball is gripped between its lower run and the ball track rods "
                       "(OSM p.1-8). Width is not printed.")
    loop_len = 2 * (y_rd - y_fd) + 2 * math.pi * DRUM_R
    b.pivot(flat, pivot("linear", "Y", 0.0, round(loop_len, 3), "m", "running whenever either pinsetter runs (OSM p.2-26)",
                        M["ball_accelerator.flat_belt"],
                        note="A loop: the upper run moves rearward (+Y) and the lower run forward (Figure 1-4 arrows). No action. "
                             "Travel = one loop of the modelled belt."))
    b.scroll_loop("scroll_accelerator_flat_belt", flat, length=fb_len, tiles=fb_tiles,
                  travel="lower run toward the front (-Y), sending the ball to the return track; upper run rearward",
                  travel_source=ACCEL_TRAVEL_SOURCE)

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
        tg.rod((xt + dx, y_af, tz), (xt + dx, L.transition_y, tz), ROD_R, 8)  # abuts the accelerator's ball track rods
    for yy in (y_af - 0.01, L.transition_y + 0.02):
        tg.box_between((xt - 0.06, yy - 0.008, tz - ROD_R - 0.012), (xt + 0.06, yy + 0.008, tz - ROD_R))
        for xx in (xt - 0.06, xt + 0.06):
            tg.box_between((xx - 0.006, yy - 0.008, floor), (xx + 0.006, yy + 0.008, tz - ROD_R - 0.012))
    rods_col = Geo().box_between((xt + ROD_X[0] - ROD_R, L.transition_y, tz - ROD_R), (xt + ROD_X[1] + ROD_R, y_af, tz + ROD_R))
    b.part("ball_return.transition_track", tg, (xt, L.transition_y, tz), br_asm, "machined_steel", collision="box",
           collision_geo=rods_col,
           source=doc(PARTS, "6D", "Ball Accelerator, item 24 Transition Track (GS Accelerators to Return Track)"),
           note="Two parallel rods on stands from the front end of the accelerator's ball track toward the return track, "
                "under the capping (GS-TS p.6-13: the capping is removed to retrieve a ball that fell off it). Placing it at the "
                "front end follows from its name. Position is a figure estimate; the stands are a gameplay_assumption. "
                f"The rods are in line with the accelerator's ball track, {TRACK_DX * 1000:.0f} mm to +x of Layout accel_x. "
                "Collision is the rods only, so a ball rolls on it.")

    # ============================================================================================
    # Ball door and its locking solenoid (OSM p.1-9 Figure 1-5, p.5-11 Figure 5-12, p.5-12)
    # ============================================================================================
    dg = Geo()
    _disc_yz(dg, x_door0, x_door1, yd, zdoor, DOOR_R, DOOR_FLAT)
    dg.box_between((x_door0, lk_y - 0.015, rim_z - 0.02), (x_door1, lk_y + 0.015, lever_top))          # door lever
    dg.box_between((x_door1, yd + 0.08, zdoor - 0.02), (x_door1 + 0.02, ys - 0.01, zdoor + 0.02))      # door arm
    dg.box_between((x_door1, ys - 0.02, zdoor - 0.025), (xs + 0.012, ys + 0.012, zdoor + 0.025))        # arm hub
    dg.cylinder(0.012, 0.42, "Z", (xs, ys, zdoor), segments=16)                                          # door shaft
    door = b.part("ball_return.ball_door", dg, (xs, ys, zdoor), br_asm, "painted_steel", collision="convex",
                  collision_geo=_disc_yz(Geo(), x_door0, x_door1, yd, zdoor, DOOR_R, DOOR_FLAT),
                  source=doc(OSM, "1-9", "Section 1 Operations, Figure 1-5 Ball Door Assembly"),
                  note="Door leaf with a flat bottom, its lever and its arm on the vertical ball door shaft behind it (OSM "
                       "p.1-8 Figure 1-4, p.5-11 Figure 5-12). Origin on the shaft. Departure: OSM p.5-11 Figure 5-12 "
                       "draws the door inside the ball door opening, in the protector ring; here the leaf stands just "
                       "inside the -x wall of ball_accelerator.box, behind the wall's door opening and the lane "
                       "kickback's, because the shaft and the locking bolt are inside the box and the lane model's "
                       "kickback is solid around its opening. The button (mesh_01) is near the top of the leaf's band "
                       "side (OSM p.1-9 Figure 1-5 item 4); it is a fixed block and its place on the leaf is a figure "
                       f"estimate. It is {(DOOR_Z_ABOVE_BAND + 0.085) * 1000:.0f} mm above the band, higher than the top of a "
                       f"{ball_d * 1000:.0f} mm ball standing on the band, so a ball cannot touch it: Figure 5-12 draws the "
                       "door about as tall as the ball, smaller than the leaf modelled from Figure 1-4 "
                       "(TODO(UNVERIFIED): the door's size against the ball). The lever on top of the leaf, under the "
                       "locking bolt (OSM p.1-9 "
                       "Figure 1-5 item 5; p.5-12 Figure 5-13 KEY LEVER), is fixed to the leaf in its lowered position, "
                       f"{LEVER_CLEAR * 1000:.0f} mm under the resting bolt: OSM p.5-12 has the key lever lower and clear "
                       "the bolt by 2-4 mm when the ball presses the door key. The key's own motion is not modelled, so "
                       "open_close shows a door that a ball has unlatched; with the solenoid's lock action played the "
                       "bolt stands in the lever's way. Lever size is a gameplay_assumption.")
    btn = Geo().box_between((x_door0 - 0.004, yd - 0.03, zdoor + 0.085), (x_door0, yd + 0.03, zdoor + 0.115))
    b.extra_mesh(door, 1, btn, "plastic_black")  # the button at the top of the door (OSM p.1-9)
    # How far the open leaf stands from the box walls (for the note: the modelled box is narrower than the real one)
    swing = math.radians(DOOR_OPEN)
    hinge_out = xs - x_door0                                 # shaft axis to the plane of the leaf's band-side face
    reach = (DOOR_ARM - hinge_out * math.sin(swing)) / math.cos(swing)
    open_gap = xs - hinge_out * math.cos(swing) + reach * math.sin(swing) - wi0     # -x wall to the leaf, at the door centre
    edge_x = xs - (xs - x_door1) * math.cos(swing) + (DOOR_ARM + DOOR_R) * math.sin(swing)   # the leaf's free edge
    b.pivot(door, pivot("rotary", "Z", 0.0, DOOR_OPEN, "deg", "closed", DOOR_MOTION_SOURCE,
                        note="Positive swings the leaf into the accelerator (+X) about the vertical shaft. It opens only when the "
                             "ball presses the button; the closing spring shuts it (OSM p.1-9). The angle is a "
                             f"gameplay_assumption. At {DOOR_OPEN:.0f} deg the leaf's band-side face is {open_gap * 1000:.0f} mm "
                             f"from the box's -x wall at the door centre and its free edge is {(wi1 - edge_x) * 1000:.0f} mm "
                             f"short of the +x wall, so the {ball_d * 1000:.0f} mm ball does not fit between the wall and the "
                             "open leaf. The box is narrower than the width taken for the real one (ball_accelerator.box, "
                             "departure 1) and the door's size, arm length and opening angle are figure estimates and "
                             "assumptions, so this says nothing about the real machine (TODO(UNVERIFIED)). In this model a "
                             "rigid ball cannot pass the door by collision alone; Track 3 has to carry it through on a path."))
    b.action(door, "open_close", "rotation_euler", 2, [(1, 0.0), (8, DOOR_OPEN), (30, DOOR_OPEN), (40, 0.0)],
             description="The ball presses the button and pushes the door open into the accelerator, then the closing spring "
                         "shuts it (OSM p.1-9).",
             source=DOOR_MOTION_SOURCE,
             amplitude_note=f"The {DOOR_OPEN:.0f} deg opening angle is a gameplay_assumption.")

    # The moving part of the lock: the locking bolt, a bar that hangs from the unit on the Bracket (locking mechanism)
    # down past the beam to the door lever, with a foot toward the centre line (OSM Fig 1-4 item 8, Fig 5-13 item 7)
    # and the fork that joins it to the solenoid's plunger. The solenoid with its plunger, the unit's frame and the
    # bolt's guide are static in ball_accelerator.assembly.
    bar = (bolt_x0, lk_y - half_bar, bolt_z0), (bolt_x1, lk_y + half_bar, BOLT_TOP)
    foot = (bolt_x1, lk_y - half_bar, bolt_z0), (bolt_x1 + BOLT_FOOT[0], lk_y + half_bar, bolt_z0 + BOLT_FOOT[1])
    sg = Geo().box_between(*bar).box_between(*foot)
    # the fork: two cheeks from the bolt's upper end to either side of the static plunger, each with a vertical slot
    # round the plunger's cross pin. The pin is at the slot's lower end with the bolt up and LOCK_STROKE higher in
    # it with the bolt down, so the two stay engaged through the whole action.
    slot_x0, slot_x1 = plunger_x - LINK_PIN_R, plunger_x + LINK_PIN_R
    slot_z0, slot_z1 = LINK_PIN_Z - LINK_PIN_R, LINK_PIN_Z + LINK_PIN_R + LOCK_STROKE + 0.002
    for sy in (-1.0, 1.0):
        ya, yb = sorted((lk_y + sy * FORK_Y[0], lk_y + sy * FORK_Y[1]))
        sg.box_between((bolt_x1, ya, FORK_Z0), (slot_x0, yb, BOLT_TOP))
        sg.box_between((slot_x1, ya, FORK_Z0), (plunger_x + FORK_REACH, yb, BOLT_TOP))
        sg.box_between((slot_x0, ya, FORK_Z0), (slot_x1, yb, slot_z0))
        sg.box_between((slot_x0, ya, slot_z1), (slot_x1, yb, BOLT_TOP))
    sol_o = ((bolt_x0 + bolt_x1) / 2, lk_y, BOLT_TOP)
    sol = b.part("ball_return.ball_door_solenoid", sg, sol_o, acc, "machined_steel", collision="convex",
                 collision_geo=Geo().box_between(*bar).box_between(*foot),
                 source=doc(OSM, "2-19", "Section 2 Electronics, Switches, Solenoids and Motors, Ball Door Solenoid, Figure 2-16"),
                 note="The locking bolt that the ball door locking solenoid drives (OSM p.1-9 Figure 1-5 items 1-2; p.2-19 "
                      "Figure 2-16). This component is only what moves: the bolt with its foot and the slotted fork at its "
                      "upper end. "
                      "The solenoid, the unit's frame plate and the bolt's guide are static in ball_accelerator.assembly, "
                      "on the -x upright of the Bracket (locking mechanism), where OSM p.5-12 Figure 5-13 draws the unit; "
                      "the bolt hangs on the side away from the bracket, just inside the box wall, as drawn there. It "
                      "reaches down past the beam to the top of the door, over the door centre (OSM p.1-8 Figure 1-4 item "
                      f"8). Origin: the bolt's upper end. At rest its lower end is {LEVER_CLEAR * 1000:.0f} mm above the "
                      "door lever in the lever's lowered position (OSM p.5-12 prints 2-4 mm), so the opening door passes "
                      f"under it; energised, it comes down {LOCK_STROKE * 1000:.0f} mm and stands in the lever's way. In "
                      "the machine a toggle of two links joins the solenoid's plunger to the bolt: the plunger is "
                      "pulled in and the toggle forces the bolt down (OSM p.1-9 Figure 1-5 and text; p.5-12 step 4c, "
                      "Figure 5-13). The links have no registry ID and their pivots cannot be read from the figures "
                      "(TODO(UNVERIFIED)). They are replaced here by a fork on the bolt whose two slotted cheeks "
                      "stand either side of a static plunger rod under the solenoid, round the rod's cross pin "
                      "(gameplay_assumption): the pin is at the lower end of the slots with the bolt up and "
                      f"{LOCK_STROKE * 1000:.0f} mm higher in them with the bolt down, so bolt and solenoid stay "
                      "joined through the whole action. The bolt slides in its guide with a zero-clearance fit. "
                      "Bolt section, length and foot are figure estimates; the fork and the stroke are "
                      "gameplay_assumptions.")
    b.pivot(sol, pivot("linear", "-Z", 0.0, LOCK_STROKE, "m", "de-energised (bolt up)",
                       doc(OSM, "1-9", "Section 1 Operations, Ball Door Assembly"),
                       note="Energised for 3-4 s after ball detection, which forces the locking bolt down so the door cannot open "
                            "even if the ball door button is pressed (OSM p.1-9, p.2-19, p.5-12). Stroke is a "
                            "gameplay_assumption."))
    b.action(sol, "lock", "location", 2, [(1, 0.0), (4, -LOCK_STROKE), (100, -LOCK_STROKE), (104, 0.0)],
             description="Energised for about 3.5 s after ball detection: the locking bolt drops so the door cannot open.",
             source=doc(OSM, "1-9", "Section 1 Operations, Ball Door Assembly"),
             amplitude_note=f"The {LOCK_STROKE * 1000:.0f} mm stroke is a gameplay_assumption; it exceeds the 2-4 mm that the "
                            "door lever clears the resting bolt by (OSM p.5-12).")

    # ============================================================================================
    # Ball accelerator box (PARTS p.4D item 1, drawn on p.5D 'GS-X/CPO Accelerator Box Assembly')
    # ============================================================================================
    def box_panels() -> Geo:
        """The box's sheet metal: two side walls, top plate, front flanges, foot flange, the front cross channel and
        the ledge under the Rear Ball Rod Assembly Mount."""
        g = Geo()
        stations, spans = _door_opening(yd, zdoor)
        g.box_between((bw0, box_y0, floor), (wi0, stations[0], wall_top))                      # -x wall, ahead of the opening
        _sheet_with_opening(g, bw0, wi0, stations, spans, floor, wall_top)
        g.box_between((bw0, stations[-1], floor), (wi0, box_y1, wall_top))                     # and behind it
        g.box_between((bw0, yd + BOX_TONGUE_Y, zdoor + BOX_TONGUE_Z[0]),                       # tongue in the cut's rear edge
                      (wi0, yd + BOX_NOTCH_Y[1], zdoor + BOX_TONGUE_Z[1]))
        cy0, cy1 = box_y0 + BOX_CHAN_Y[0], box_y0 + BOX_CHAN_Y[1]                              # front cross channel: an
        g.box_between((wi0, cy0, tray_z0 - BOX_T), (wi1, cy1, tray_z0))                        # inverted U on the floor
        for ya in (cy0, cy1 - BOX_T):
            g.box_between((wi0, ya, floor), (wi1, ya + BOX_T, tray_z0 - BOX_T))
        g.box_between((wi0, m13_y0 - 0.01, tray_z0 - BOX_T), (m13_x1, ear_y1 + 0.01, tray_z0))  # ledge under mount 13
        g.box_between((wi1, box_y0, floor), (bw1, box_y1, wall_top))                           # +x wall
        g.box_between((bw1, box_y0, floor), (bw1 + BOX_FOOT_W, box_y1, floor + BOX_T))         # its out-turned foot flange
        for xa, xb in ((wi0, wi0 + BOX_TOP_FLANGE), (wi1 - BOX_TOP_FLANGE, wi1)):              # in-turned top flanges
            g.box_between((xa, box_y0, wall_top - BOX_T), (xb, box_y1, wall_top))
        g.box_between((bw0, box_y0, wall_top), (bw1, box_y1, box_top))                         # top plate
        for wall, edge in ((wi0, ax - BOX_FLANGE_GAP), (wi1, ax + BOX_FLANGE_GAP)):            # front flanges
            (xa, za), (xb, zb) = sorted(((wall, BOX_FLANGE_Z[0]), (edge, BOX_FLANGE_Z[1])))
            g.hexahedron([(xa, box_y0, za), (xb, box_y0, zb), (xb, box_y0 + BOX_T, zb), (xa, box_y0 + BOX_T, za),
                          (xa, box_y0, wall_top), (xb, box_y0, wall_top), (xb, box_y0 + BOX_T, wall_top),
                          (xa, box_y0 + BOX_T, wall_top)])
        return g

    bg = box_panels()
    for x in (wi0 + BOX_TOP_FLANGE / 2, wi1 - BOX_TOP_FLANGE / 2):                             # the top plate's screws
        for k in range(BOX_TOP_SCREWS):
            yy = box_y0 + 0.03 + k * (box_y1 - box_y0 - 0.06) / (BOX_TOP_SCREWS - 1)
            bg.cylinder(0.006, 0.003, "Z", (x, yy, box_top + 0.0015), segments=10)
    ejot_x0 = kb - 0.003                                     # screw heads on the kickback's pit face (the Protector Plate
    for dy, dz in EJOT_AT:                                   # they clamp there is not modelled)
        yy, zz = yd + dy, zdoor + dz
        bg.box_between((wi0, yy - EJOT_NUT[1] / 2, zz - EJOT_NUT[2] / 2), (wi0 + EJOT_NUT[0], yy + EJOT_NUT[1] / 2, zz + EJOT_NUT[2] / 2))
        bg.cylinder(EJOT_R, wi0 + EJOT_NUT[0] + 0.004 - kb, "X", ((kb + wi0 + EJOT_NUT[0] + 0.004) / 2, yy, zz), segments=8)
        bg.cylinder(0.007, 0.003, "X", (ejot_x0 + 0.0015, yy, zz), segments=12)
    b.part("ball_accelerator.box", bg, ((bw0 + bw1) / 2, (box_y0 + box_y1) / 2, floor), acc, "painted_steel",
           collision="trimesh", collision_geo=box_panels(),
           source=doc(PARTS, "5D", "GS-X/CPO Accelerator Box Assembly, item 1 Ball Accelerator Box (complete)"),
           note="The sheet metal box that the ball accelerator hangs in, beside the ball-return "
                "kickback (PARTS p.4D item 1 Ball Accelerator Box (complete), drawn on p.5D; OSM p.5-13 has the "
                "accelerator removed 'from the ball box'). Shape as drawn on p.5D: two flat side walls; a top in "
                "two plates, a short front one and the main one with seven screws along each long edge (one "
                "plate here); an open front end with an in-turned flange on each wall that stops above the "
                "bottom and a cross channel with two holes between the walls at the bottom; no bottom sheet "
                "visible through the open front; an out-turned foot flange with slots on both walls; and a round "
                "ball door opening low in the wall that faces the viewer, toward the rear, extended to the rear "
                "by a rectangular cut at the door centre's height (the level of the door arm in OSM p.5-11 Figure "
                "5-12) with a tongue left in the middle of the cut's rear edge. Origin: the middle "
                "of its footprint at floor level. The drawing prints no size, so every size is a figure estimate scaled "
                "from one known dimension, the width: the box is taken to be as wide as the lane capping "
                f"({bw1 - kb:.4f} m, dimensions.json lane.capping_width, 10 1/2 in; that the two are equal is a "
                "gameplay_assumption). With the width as 1 the drawing gives a height of about 3.5 to 3.7, a door "
                "opening about 1.0 to 1.1 across with its centre 0.9 above the bottom, front flanges of 0.22 each "
                "and foot flanges of 0.4. Departures. (1) The lane model's solid kickback stands where the box's -x "
                f"wall would be, so that wall stands {BOX_GAP * 1000:.1f} mm off the kickback's outer face and the box is "
                f"{bw1 - bw0:.3f} m wide; that wall's foot flange, which would lie under the kickback, is left out. The "
                "+x wall stands under the capping's +x edge and has its foot flange, which would lie under the "
                "neighbouring lane's kickback if that lane were modelled. (2) The box is "
                f"{box_top - floor:.3f} m tall, so that its top stays under the side "
                "frame's base tube on the kickback. (3) It is "
                f"{box_y1 - box_y0:.2f} m long (the drawn length is about 3.0 widths, 0.8 m), because the modelled "
                "drive frame, laid out from OSM p.1-8 Figure 1-4, has its Front Bracket and Rear Bracket further "
                "apart than this drawing has the two mounts; the front end is placed ahead of the Front Bracket and "
                "the rear end behind the Rear Bracket in the drawn proportion. (4) The front flanges end higher "
                "above the bottom than drawn, above the ball on the Layout's ball track. (5) PARTS p.4D lists a "
                "L.H. and a R.H. Ball Door Protector Plate (items 2, 3), one for each lane's door, so the box is "
                "taken to have a door opening in each side wall; the +x wall is closed here because the other lane's "
                f"door, which would shut it, is not modelled. (6) The door opening is {2 * BOX_OPEN_R:.2f} m across, "
                f"{2 * BOX_OPEN_R / (bw1 - kb):.2f} widths, larger than drawn, so that the modelled {2 * DOOR_R:.2f} m "
                "leaf stands clear of it; the cut and its tongue are placed in the drawn proportion to the drawn "
                "opening. The front cross channel is an inverted U (the drawn section is not readable); the "
                "Bottom Accelerator Plate lies on it. What holds the box. p.5D draws EJOT Plastic Fastener Screws "
                "with washers (PARTS p.4D items 5, 6) coming through the holes of the Ball Door Protector Plate "
                "into EJOT Nut Plates (item 4) that sit in rectangular holes of the box wall. Six of them are "
                "modelled round the door opening, with the nut plates on the wall's inner face and the screws "
                "coming through the lane model's kickback, their heads on the kickback's pit face where the "
                "protector plate would be: that the kickback lies between plate and wall, and the six places, "
                "are inferences from that drawing (TODO(UNVERIFIED)). The foot flanges' slots suggest the box is "
                "also anchored to the floor; the lane and environment models have no floor under the box (it "
                "ends at the kickback and starts again behind the box), so in the model the box hangs on the "
                "six screws alone. The ledge inside the -x wall under the door opening carries the Rear Ball Rod "
                "Assembly Mount w/Pin (item 13), which p.5D draws bolted to a horizontal surface there; the "
                "ledge's shape is a gameplay_assumption. Not modelled: the protector plates, the remaining "
                "rectangular holes in the walls, the countersunk screw 16 on the tongue, the holes in the front "
                "flanges, the slots in the foot flange, the Ball Cushion Stop and Stop Bracket (items 17, 19), the "
                "ground straps (items 24, 25), a stepped section visible inside the box through the door "
                "opening, and a channel drawn in phantom at the top front. The "
                "rear end is not visible in the drawing and is left open (TODO(UNVERIFIED)). Sheet thickness, the "
                "top flanges under the top plate and the screw sizes are gameplay_assumptions. The drive frame's "
                "Front Supports and its Rear Bracket (Mount Bracket, item 23) are screwed to the walls; they and "
                "their screws are part of ball_accelerator.assembly. Collision is the panels as a triangle mesh, "
                "so a ball passes through the door opening, along the ball track and out of the open front.")

    ctx.notes.append(f"ball_return: band y {c1[1] - ROLLER_R:.3f}..{c2[1] + ROLLER_R:.3f} top {L.band_z:.3f}; cushion face y "
                     f"{face:.3f}, pivot ({py:.3f}, {pz:.3f}); door shaft ({xs:.3f}, {ys:.3f}); accelerator x {x0:.3f}..{x1:.3f}, "
                     f"y {y_af:.3f}..{y_ar:.3f}; box x {bw0:.4f}..{bw1:.4f}, y {box_y0:.3f}..{box_y1:.3f}, top {box_top:.4f}; "
                     f"ball track centre x {xt:.3f}; locking bolt origin ({sol_o[0]:.4f}, {sol_o[1]:.4f}, {sol_o[2]:.3f})")
