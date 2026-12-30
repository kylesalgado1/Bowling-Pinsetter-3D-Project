"""The sweep (all 24 ``sweep.*`` registry components).

What the manuals say (OSM 47-902735-000 p.1-4, 1-27 to 1-33, 2-6, 2-20, 5-42 and 5-47, PARTS
47-902712-000 p.2E/3E, 6E/7E, 10G/11G, 11E, 26G/27G and 34G/35G, all opened for this module; GS-TS
p.6-6, 6-10, 6-11 and 6-17, also via ``MOTIONS``): the sweep wagon is held up by the sweep release assembly ("waiting for a
ball"). On a ball or SET/RESET the release solenoid pulls the swing lever rearward, the tipper
pivots and the sweep drops to the guarding position; the attenuator with its shock absorber
controls the drop and actuates switch G when the sweep is fully down (p.1-27, 2-6, 2-20). The
sweep motor then turns the sweep drive shaft clockwise so that the sweep crank arms drive the sweep
rearward, then forward; a cam on the right crank arm closes SM and the motor's internal brake stops
the sweep exactly at the fully forward position (p.1-29). Near the end of the cycle the table
motor, turning clockwise, positions the tipper on the release under the wagon and raises the sweep
with the table (pick-up chain and pivot link, p.1-30). The middle pulley is turned by hand to move
the sweep forward (GS-TS p.6-17).

Hierarchy. ``sweep.assembly`` is a static empty; its ``sweep.assembly__pivot`` carriage does the
wagon's travel along Y on the side-frame guide rails (frame.py). Riding on the carriage:
``sweep.wagon`` (the rail-level wagon frame with its hinge brackets and pusher-rod pins) with its
guide rollers, and ``sweep.board``, which swings about the wagon's top front roller axis. The board
object carries the two wagon legs as well as the plank, the tipper roller and the attenuator's
follower pin: they swing up and down as one, and a rotary part holds only what moves with it, so the
rail-level frame stays on ``sweep.wagon``. Fixed to the frame (children of the static empty): the
pendulum (``sweep.shaft`` tube and its sibling ``sweep.arms``, same joint and identical keys) with
``sweep.crank_links`` on the shaft and a ``sweep.pusher_rod`` on each arm end; ``sweep.drive_shaft``
with the two ``sweep.crank`` arms rigid on it; the motor and its static drive; ``sweep.release``
(lifted by the pick-up chain, linear Z) carrying ``sweep.release_tipper`` (rotary, the part that
lets the sweep go) and the solenoid; the ``sweep.attenuator`` lever on the top shaft of its holder;
SM, G and the attenuator stop screw. Static hardware sits on static owners: the drive brackets,
bearings, output sprocket and drive chain are extra meshes of ``sweep.motor``; the attenuator's
holder with the top shaft and the shock absorber's body is the extra mesh of ``sweep.switch_g``.

Kinematics. The sweep is a crank-rocker: the cranks on the sweep drive shaft (``L.sweep_drive``,
radius ``L.sweep_crank_r``) drive the flat connecting links, which swing the pendulum about
``L.sweep_pivot`` through a crank lever on each arm; the pusher rods, pinned to the arm ends and to
the wagon, carry the arm ends' motion to the wagon. The rearward swing comes from ``L.sweep_travel``
(arm-end travel); the lever radius and link length are solved so that home is the stretched dead
point (crank in line with the link, arms ``L.sweep_arm_home_deg`` forward of vertical) and the rear
extreme is the folded one. One crank revolution is sampled at every frame into LINEAR keys for the
drive shaft, arms, shaft, links, pusher rods and the carriage, so every pinned joint closes frame by
frame. The board, the release with its tipper and the attenuator are keyed from the board angle in
the same way (``lower_guard``, ``raise_waiting``). Positions are figure estimates (OSM Fig 4-3 via
the Track 2 scout, or the figure named in the object's note) or gameplay assumptions, as commented;
x stations are gameplay assumptions chosen to clear the frame, table, tower, switch cluster and
distributor modules.

Where the model departs from the figures: the real wagon frame hinges on its rear rollers and lifts
its front rollers into the attenuator's fork (OSM Fig 1-24, 1-25), and the real release hangs behind
the lifted roller and tilts on a pivot link (Fig 1-27, 1-28). Here the board and legs hinge on the
front roller axis and the wagon frame stays on the rails (layout.py), so the tipper roller (on an
arm in the left leg's plane) and the attenuator's follower pin (on the leg's outboard face) are
stand-ins that swing with the left leg. The attenuator is a small forked lever that swings wholly
under the distributor frame's front hanger (distributor.py), outboard of the leg; its shock
absorber's body stays on the holder and the rod to the lever is not modelled. The tipper is
pivoted rearward of the roller and reaches forward under it, with the pull solenoid behind it, as
the figures draw them, but they sit on a cheek of a release whose column, cross bar and chain end
stand forward of the holder (the space behind the roller is taken by the sweep arms, the
distributor's front hanger and the drive), so the release travels straight up and down; the
tipper's return under the roller is done on the tipper's own pivot, a stand-in for the pivot link,
which is not modelled. The sweep cranks point up at home where Figure 1-26 draws the right one
forward (``CRANK_HOME``). The pusher rods are bent far more than the catalogue draws them, to pass
the distributor's rear hanger and the table rack at the rear extreme. The notes of those parts say
so.

Order of the verbs. ``lower_guard`` ends with the follower pin at the open end of the attenuator's
fork, and only then can the wagon leave: ``sweep_once`` follows ``lower_guard``, it does not overlap
it. ``raise_waiting`` repeats the lowering in its first 13 frames (every action starts at the rest
pose), so after a sweep it is played from frame 13. ``drop_sweep`` (tipper, board, attenuator) has
the same keys as ``lower_guard``; ``sweep.pickup_chain`` has no action and does not follow the
release (its pivot's ``lower_end`` says what Track 3 must do).
"""

from __future__ import annotations

import math
from typing import Any, Sequence

import bmesh
from mathutils import Matrix

from bslib.build import Geo
from pinsetter.common import MOTIONS, OSM, PARTS, SCROLL_PITCH, Ctx, GearDrive, Vec, doc, motor_grille, motor_housing, pivot, ref, switch_geo

YZ = tuple[float, float]

# -- x stations, |x| (gameplay_assumption: fitted between the distributor side members at 0.565-0.595,
#    the frame's motor rails at 0.576-0.616, the right guide tower at 0.665, the left tower posts at 0.685
#    and the wagon rails at 0.7186-0.7486; chain wheel and SM cam 0.6175-0.6245, crank arms 0.6245-0.6285,
#    links 0.6295-0.6395, arms 0.6425-0.6615, pusher rods 0.665-0.675). Around the left leg, from the centre
#    outward: release cheek 0.578-0.588 | in the leg's own plane (0.592-0.608, which passes outside the table):
#    tipper and tipper roller 0.593-0.603, roller bar 0.604-0.608 | follower bar 0.608-0.612, wagon hinge plate
#    0.613-0.621, attenuator lever 0.623-0.631 (follower pin 0.608-0.633), holder side plate 0.636-0.641,
#    pick-up chain and the release's column 0.668-0.692 --
LEG_X = 0.600        # wagon legs (swing with the board)
DISC_X = 0.6225      # drive chain plane, left (outboard of the frame's motor rails, 0.576-0.616)
WHEEL_X = (0.6175, 0.6245)  # chain wheel (left) and SM cam (right) on the sweep drive shaft
CRANK_X = (0.6245, 0.6285)  # crank arms, on the outboard face of the wheel and of the cam
LINK_X = 0.6345      # flat connecting links (sweep.crank_links)
LINK_T = 0.010       # link thickness
HINGE_PLATE_X = (0.613, 0.621)  # wagon hinge brackets, just outboard of the legs (0.592-0.608)
FOLLOW_BAR_X = (0.608, 0.612)   # bar on the left leg's outboard face that carries the attenuator's follower pin
FOLLOW_PIN_X = (0.608, 0.633)   # follower pin: from its bar through the attenuator's fork
ROLL_BAR_X = (0.604, 0.608)     # arm forward of the left leg, in the leg's plane, that carries the tipper roller
TIP_ROLL_X = (0.593, 0.603)     # tipper roller, left, beside its arm: inside the leg's width, because anything on the
                                # leg further inboard would run into the table as the sweep passes it (|x| to 0.587)
TIPPER_X = (0.593, 0.603)       # sweep.release_tipper, under the roller
CHEEK_X = (0.578, 0.588)        # release cheek that carries the tipper's pivot pin and the solenoid, inboard of the leg
ATT_X = 0.627                   # attenuator lever plane, left: just outboard of the wagon's hinge plate
HOLDER_SIDE_X = (0.636, 0.641)  # attenuator holder's side plate (carries the top shaft, switch G and the shock absorber)
HOLDER_PLATE_X0 = 0.614         # inboard edge of the holder's front mounting plate; it runs out to the side frame
FRAME_TUBE = 0.04               # frame.py's square tube (TUBE): the side frame's inner face is frame_x_c - TUBE / 2
TUBE_END_X = 0.715   # right end of the pivot tube, inboard of the table crank (see build)
HANGER_Z = 1.72      # underside of the right bearing hanger: above the table crank's swept disc (top ~1.71 here)
ARM_X = 0.652        # sweep arms and their crank levers (inboard of the right guide tower, 0.665)
ROD_X = 0.670        # pusher rods: inboard of the wagon's horizontal guide rollers (from 0.6786), which the rods
                     # dip past as the arm ends go through the bottom of their swing
MEMBER_X = (0.685, 0.705)  # wagon side members
CHAIN_X = -0.680     # pick-up chain and the release's hanger column, left side. PARTS p.3E draws a roller, item 40
                     # ("Roller" in the p.2E index), on the left end of the wagon frame; that it is the tipper roller
                     # of OSM p.1-31 Figure 1-28 is TODO(UNVERIFIED), the catalogue does not name it so
# -- sizes (gameplay_assumption unless noted) -------------------------------------------------------
ARM_R = 0.0095       # arm tube radius
ELBOW_DEG = 78.0     # the arms leave the pivot this far forward of vertical ...
ELBOW_LEN = 0.38     # ... for this length, then run to the arm end (clears the frame's top cross member,
                     # the table rack's tower cross piece, the table gears and the switch cluster over the swing)
BOARD_T = 0.033      # board thickness (figure estimate, OSM Fig 4-3 via the scout)
BOARD_HALF_W = 0.64  # plank half length; with the gutter adapters the board is 1.37 m (figure estimate)
ADAPTER_HALF_W = 0.685
BOARD_GAP = 0.006    # plank bottom above the lane in the guard position
ADAPTER_BLOCK_TOP = -0.004  # top of lane.gutter_adapter_block (build_lane.py), which the adapters must clear
LEG_W = 0.016
ROLL_R, ROLL_W = 0.025, 0.02  # vertical guide rollers; they sit on the rail top
HROLL_R = 0.02       # horizontal guide rollers, against the rail's inner face
ROLL_SPREAD = 0.20   # front to rear vertical roller (keeps the rear rollers on the rails at the rear end)
HINGE_BAR_Y = 0.228  # wagon cross bar to the hinge bracket, behind the hinge: just behind the pusher rod pin, so
                     # the rods (which swing through the hinge axis' height) never cross it
ROD_LEN = 0.30       # pusher rod, pin to pin (long enough for the arm end's rise at the rear extreme)
ROD_PIN_Z = 0.64     # pusher rod pin on the wagon: as high as passes under the table rack's ties (table.py, from
                     # z 0.665), which keeps the wagon's travel close to the arm ends'
ROD_DROP = (0.015, 0.20)  # the rod's bend: at the rear extreme it hangs this far (forward of, below) the raised arm
                          # end before it runs back to the wagon pin, in front of and under the distributor's rear
                          # hanger and under the table rack's rear tie (PARTS p.3E draws the L.H. pusher rod, item
                          # 19, with a shallow bend; this deep one is a gameplay_assumption)
ROD_EYE_R = 0.014    # pusher rod eyes, outer radius
ROD_EYE_BORE = 0.008  # their bore: the pins are 0.006, and the LINEAR keys leave the eye up to 1.6 mm off its pin
                      # between frames (measured), so 2 mm of play keeps pin and eye apart
DRIVE_SHAFT_R = 0.02  # sweep drive shaft; it turns in a bearing ring in each hanger
DISC_R = 0.195       # chain wheel on the sweep drive shaft, left (figure estimate: PARTS p.27G draws the wheel about
                     # as large as the bar bolted across its face)
CHAIN_R = 0.005      # drive chain's modelled radius; its centre line runs 1.5 mm further out, so the turning wheel
                     # stays clear of the chain's facets
CRANK_BOSS_R = 0.020  # crank arm end around the crank pin: stays inside the drive chain's wrap (DISC_R)
CAM_R = 0.215        # SM cam lobe tip radius
LEVER_DEG = 118.0    # crank lever on the pendulum, forward of straight down: keeps the links and lever forward of
                     # the table drive, switch A and the switch cluster over the whole cycle (gameplay_assumption)
# Why the cranks point up at home although OSM p.1-29 Figure 1-26 draws the right crank forward (scanned with
# SweepLinkage's equations over lever angles -60..180 deg and lever radii up to 1 m, frozen layout values):
CRANK_HOME = ("Figure contradiction forced by the frozen layout (layout.py sweep_pivot, sweep_drive, sweep_crank_r and the "
              "arm swing from sweep_arm_len, sweep_arm_home_deg and sweep_travel; table.py's lateral table shaft at "
              "H + 0.15, z 1.45). With home (fully forward) at the stretched dead point, every lever that gives the swing "
              "puts the crank 77-138 deg from forward, i.e. pointing up. With home at the folded dead point the crank "
              "points forward only for a lever hanging about straight down from the pivot (as PARTS p.27G draws the "
              "link on a stub of the sweep shaft tube, item 12), and every such lever sweeps through the table shaft. "
              "The model keeps the stretched-home linkage with the lever up.")
N_SAMPLES = 60       # crank samples per revolution: a key on every frame, so the pinned joints (crank pin in the
                     # link eye, pusher rod on the wagon pin) close on every frame, not only every other one
CYCLE_FRAMES = 60
DOWN_FRAME = 13.0             # lower_guard and raise_waiting: the board is down at this frame
RAISE_FRAMES = (25.0, 55.0)   # raise_waiting: the board is lifted over these frames
# -- release and tipper, relative to the board hinge (gameplay_assumption unless noted) ------------
TIP_ROLL_ARM = 0.153  # tipper roller's distance from the board hinge: gameplay_assumption, fitted so that the lift
                      # (0.186 m) suits the board's 75 deg swing about this model's hinge. For comparison, OSM p.1-30
                      # Figure 1-27 scaled by the drawn roller spacing taken as ROLL_SPREAD (itself an assumption)
                      # puts the roller about 0.11 m from the wagon's rear (hinge) roller, measured by the first pass
                      # and its review
TIP_ROLL_R = 0.015    # tipper roller radius
# The tipper is pivoted rearward of the held roller and reaches forward under it, as OSM p.1-30 Figure 1-27 and
# p.1-31 Figure 1-28 draw it (pivot at the lower end of the release arm, rearward of the roller):
TIPPER_BACK = 0.050   # tipper pivot rearward of the held roller's centre: between the roller and the board hinge, far
                      # enough forward of the hinge that the left leg passes under it as the board is raised
TIPPER_FWD = 0.045    # tongue end forward of the held roller's centre: during the lift the roller rolls forward along
                      # the tongue to 0.032 m ahead of its rest place (its arc about the hinge) and back
TIPPER_T = 0.020      # tipper tongue thickness; its pivot is in the middle of it
TIPPER_LASH = 0.0001  # tongue top below the roller at rest: keeps the roller off the tongue between frames (the
                      # release's per-frame LINEAR keys follow chords of the roller's rise, up to 0.022 mm above it)
TIPPER_OUT = 85.0     # released: +X drops the tongue's front end until it hangs from its pivot, rearward of the
                      # roller's rear face, so that the lowered release can pass the roller (gameplay_assumption)
RELEASE_FRAMES = (1.0, 5.0)    # the tipper swings out over these frames (it outruns the falling roller)
RELEASE_DOWN_FRAME = 21.0      # raise_waiting: the release has been lowered to the roller by this frame
RELATCH_FRAMES = (21.0, 25.0)  # raise_waiting: the tipper swings back under the lowered roller
RELEASE_FWD = 0.26    # release cross bar, column and chain end forward of the board hinge: forward of the attenuator
                      # holder's front mounting plate, which stands across the column's x. The figures hang the
                      # release behind the roller; here that space is taken in the release's 0.186 m let-down by the
                      # sweep arms at home (x 0.643-0.662), the distributor's front hanger (y H-0.6525, z 0.805-0.835,
                      # x 0.595-0.79) and, inboard of the arms, the drive's chain wheel and crank, so only the cheek,
                      # the tipper and the solenoid reach back there (see sweep.release's note)
RELEASE_HANG = 0.245  # chain end (the release's hanger pin) above the board hinge with the release up: z 0.86
RELEASE_CLEAR_WHEN = ("measured in scratch by driving the release through its travel with the board and tipper posed "
                      "(1 mm steps): with sweep.board up it meets the board's left leg below -0.067 m; with the board "
                      "at 60 deg or more and sweep.release_tipper swung out (85 deg) it is clear over its whole "
                      "travel; with the tipper under the roller it meets the lowered roller below -0.137 m. So it goes "
                      "down only after the sweep has dropped and with the tipper out, and comes back up only with the "
                      "tipper under the roller and the board rising with it, as keyed in raise_waiting")
TIPPER_CLEAR_WHEN = ("measured in scratch in 0.5 deg steps: with sweep.board held up the tipper is clear only up to 62 "
                     "deg (beyond that its hanging tongue meets the left leg under it), and with the board at 25-30 deg "
                     "and the tipper still under the roller the falling roller meets the tongue. So the tipper leads "
                     "the board, as keyed in lower_guard and drop_sweep (frames 1-5: tipper 0 to 85 deg while the "
                     "board falls 0 to 25 deg), which is clear on every quarter frame")
SOL_X = 0.578         # release solenoid's axis, |x|: on top of the cheek, clear of the leg (from 0.592)
SOL_R, SOL_LEN = 0.012, 0.045  # coil radius and length (gameplay_assumption)
SOL_STUB = 0.016      # plunger stub out of the coil's front end
SOL_STROKE = 0.010    # plunger stroke into the coil (gameplay_assumption)
# -- attenuator (gameplay_assumption unless noted). It is small: the whole lever swings under the distributor's
#    front hanger (distributor.py: x 0.595-0.79, 0.19-0.22 above the board hinge, 0.09-0.11 forward of it) --
FOLLOW_ARM = 0.115    # attenuator follower pin's distance from the board hinge; straight forward of it, sweep down
FOLLOW_R = 0.007      # follower pin radius
ATTEN_LEN = 0.16      # attenuator top shaft above the lowered follower pin: with FOLLOW_ARM this gives a swing of
                      # 60.1 deg (gameplay_assumption, fitted to the board's swing and the distributor's hanger). For
                      # comparison, OSM p.1-27 Figure 1-24 draws the raised attenuator about 53 deg from vertical, and
                      # p.2-6 Figure 2-4 draws it hanging vertical when down (figure estimate)
ATTEN_LASH = 0.002    # play between the follower pin and each prong of the fork
ATTEN_PRONG_W = 0.008  # prong width
ATTEN_T = 0.008       # lever thickness
ATTEN_HUB_R = 0.016   # lever hub around the top shaft
ATTEN_SHAFT_R = 0.006  # top shaft
ATTEN_STOP_GAP = 0.085  # front mounting plate to the lever's front face at the stop screw, attenuator down
                        # (printed: 85 mm +- 1 mm, OSM p.5-42 Figure 5-50)
ATTEN_STOP_ARM = 0.13  # stop screw below the top shaft: on the long (front) prong, about three quarters of the way
                       # down the lever (figure estimate, OSM p.2-6 Figure 2-4)
ATTEN_LUG = 0.026     # shock absorber stud on the lever, forward of the top shaft with the attenuator down
                      # (PARTS p.11E draws a stud beside the lever's hub)
SHOCK_PIN = (0.040, 0.090)  # shock absorber's lower pin in the holder: (forward of, below) the top shaft (OSM p.1-27
                            # Figure 1-24 draws it dashed, from below the top shaft down to a lower pin)
SHOCK_BODY = 0.050    # modelled length of the shock absorber's body from its lower pin
SHOCK_X = 0.6165      # shock absorber plane, inboard of the lever
G_DEPTH = 0.045       # switch G's plunger below the top shaft: on the lever's stem, above the fork (OSM p.2-6
                      # Figure 2-4 draws the switch in the upper third of the lever)
SWITCH_GAP = 0.0005   # a closed switch's plunger tip to the part that closes it: drawn apart, not pressed in (the switches
                      # are single static objects with no moving plunger; Godot owns their open or closed state)
SM_PLUNGER = 0.012    # SM plunger length


# -- small helpers --------------------------------------------------------------------------------

def _rot(p: YZ, c: YZ, deg: float) -> YZ:
    """Rotate (y, z) about centre c by ``deg`` about +X (Blender's right-hand sense)."""
    a = math.radians(deg)
    y, z = p[0] - c[0], p[1] - c[1]
    return (c[0] + y * math.cos(a) - z * math.sin(a), c[1] + y * math.sin(a) + z * math.cos(a))


def _ang(v: YZ) -> float:
    return math.degrees(math.atan2(v[1], v[0]))


def _sub(a: YZ, b: YZ) -> YZ:
    return (a[0] - b[0], a[1] - b[1])


def _xyz(x: float, p: YZ) -> Vec:
    return (x, p[0], p[1])


def _rotate_geo_x(g: Geo, centre: Vec, deg: float) -> None:
    bmesh.ops.rotate(g.bm, verts=g.bm.verts, cent=centre, matrix=Matrix.Rotation(math.radians(deg), 3, "X"))


def _bar(g: Geo, x: float, a: YZ, b: YZ, half_w: float, half_t: float) -> None:
    """A flat bar in the plane x = const from a to b (centre line), ``half_w`` in-plane, ``half_t`` along X."""
    dy, dz = b[0] - a[0], b[1] - a[1]
    n = math.hypot(dy, dz)
    ny, nz = -dz / n * half_w, dy / n * half_w
    corners = [(x - half_t, a[0] - ny, a[1] - nz), (x - half_t, b[0] - ny, b[1] - nz),
               (x - half_t, b[0] + ny, b[1] + nz), (x - half_t, a[0] + ny, a[1] + nz),
               (x + half_t, a[0] - ny, a[1] - nz), (x + half_t, b[0] - ny, b[1] - nz),
               (x + half_t, b[0] + ny, b[1] + nz), (x + half_t, a[0] + ny, a[1] + nz)]
    g.hexahedron(corners)


def _pull_solenoid(x: float, rear: YZ, radius: float, length: float, stub: float) -> Geo:
    """A pull solenoid along Y: the coil runs forward (-Y) from ``rear`` and the plunger stub comes out of its
    front end, so a stroke toward +Y draws the plunger into the coil (common.solenoid_geo always puts the stub on
    the +Y end, which would make a rearward stroke a push)."""
    g = Geo().cylinder(radius, length, "Y", (x, rear[0] - length / 2, rear[1]), segments=20)
    g.cylinder(radius * 0.35, stub, "Y", (x, rear[0] - length - stub / 2, rear[1]), segments=12)
    return g


def _hull_loop(circles: Sequence[tuple[YZ, float]], seg: int = 40) -> list[YZ]:
    """Closed path around two or more circles in the y-z plane (the belt or chain line)."""
    pts: list[YZ] = []
    for (c, r) in circles:
        for i in range(seg):
            a = 2 * math.pi * i / seg
            pts.append((c[0] + r * math.cos(a), c[1] + r * math.sin(a)))
    pts = sorted(set(pts))

    def cross(o: YZ, a: YZ, b: YZ) -> float:
        return (a[0] - o[0]) * (b[1] - o[1]) - (a[1] - o[1]) * (b[0] - o[0])

    lower: list[YZ] = []
    for p in pts:
        while len(lower) >= 2 and cross(lower[-2], lower[-1], p) <= 0:
            lower.pop()
        lower.append(p)
    upper: list[YZ] = []
    for p in reversed(pts):
        while len(upper) >= 2 and cross(upper[-2], upper[-1], p) <= 0:
            upper.pop()
        upper.append(p)
    return lower[:-1] + upper[:-1]


def _loop_tube(g: Geo, x: float, circles: Sequence[tuple[YZ, float]], radius: float, pattern: str) -> tuple[float, int]:
    """A closed belt or chain line around the circles, as one tube with scroll UVs. Returns the loop
    length and its whole number of pattern tiles. U increases counter-clockwise seen from +X (the
    hull path's order), which is the way the loop travels when its pulleys turn +X."""
    path = _hull_loop(circles)
    pts = [_xyz(x, p) for p in path]
    length = sum(math.dist(pts[i], pts[(i + 1) % len(pts)]) for i in range(len(pts)))
    tiles = Geo.tiles_for(length, SCROLL_PITCH[pattern])
    g.tube_path(pts, radius, segments=6, closed=True, tiles=tiles)
    return length, tiles


# -- the crank-rocker --------------------------------------------------------------------------------

class SweepLinkage:
    """Planar crank-rocker in the y-z plane (bpy-free): pivot P, drive shaft D, crank r, arm length.

    The links drive a lever on the pendulum that points ``lever_deg`` forward of straight down (up and
    forward of the pivot). Home (sweep fully forward) is the stretched dead point: the crank points at
    the lever's joint. The rear extreme is the folded dead point. The lever radius is solved so that
    the pendulum swing between them is the swing the arm-end travel needs.
    """

    def __init__(self, P: YZ, D: YZ, r: float, arm_len: float, home_deg: float, travel: float,
                 lever_deg: float) -> None:
        self.P, self.D, self.r, self.arm_len = P, D, r, arm_len
        self.home_deg = home_deg
        sin_back = (travel - arm_len * math.sin(math.radians(home_deg))) / arm_len
        self.back_deg = math.degrees(math.asin(sin_back))   # rear extreme, behind vertical
        self.swing = home_deg + self.back_deg                 # positive rotation about +X = rearward
        self.E0: YZ = (P[0] - arm_len * math.sin(math.radians(home_deg)), P[1] - arm_len * math.cos(math.radians(home_deg)))
        self.lever_deg = lever_deg
        lo, hi = 0.25, 0.45
        if self._dead_point_gap(lo) * self._dead_point_gap(hi) > 0:
            raise ValueError("sweep linkage: no lever radius gives the swing")
        for _ in range(80):
            m = (lo + hi) / 2
            if self._dead_point_gap(lo) * self._dead_point_gap(m) <= 0:
                hi = m
            else:
                lo = m
        self.rocker = (lo + hi) / 2
        self.S0: YZ = self._lever_point(self.rocker)
        d0 = math.dist(self.S0, D)
        self.link = d0 - r
        self.C0: YZ = (D[0] + r * (self.S0[0] - D[0]) / d0, D[1] + r * (self.S0[1] - D[1]) / d0)
        ground = math.dist(P, D)
        bars = sorted([r, self.link, self.rocker, ground])
        if not (bars[0] == r and bars[0] + bars[3] <= bars[1] + bars[2]):
            raise ValueError("sweep linkage is not a Grashof crank-rocker")

    def _lever_point(self, rho: float) -> YZ:
        a = math.radians(self.lever_deg)
        return (self.P[0] - rho * math.sin(a), self.P[1] - rho * math.cos(a))

    def _dead_point_gap(self, rho: float) -> float:
        S0 = self._lever_point(rho)
        S1 = _rot(S0, self.P, self.swing)
        return math.dist(S0, self.D) - math.dist(S1, self.D) - 2 * self.r

    def solve(self, crank_deg: float, prev: YZ) -> YZ:
        """Lever joint S for the crank at ``crank_deg`` (atan2 angle about D), nearest ``prev``."""
        C = (self.D[0] + self.r * math.cos(math.radians(crank_deg)), self.D[1] + self.r * math.sin(math.radians(crank_deg)))
        d = math.dist(self.P, C)
        a = (self.rocker ** 2 - self.link ** 2 + d ** 2) / (2 * d)
        h = math.sqrt(max(self.rocker ** 2 - a ** 2, 0.0))
        ux, uy = (C[0] - self.P[0]) / d, (C[1] - self.P[1]) / d
        m = (self.P[0] + a * ux, self.P[1] + a * uy)
        s1 = (m[0] - h * uy, m[1] + h * ux)
        s2 = (m[0] + h * uy, m[1] - h * ux)
        return s1 if math.dist(s1, prev) <= math.dist(s2, prev) else s2

    def cycle(self, n: int) -> list[tuple[float, float, float, float]]:
        """Samples over one crank revolution: (fraction, arm rotation, link rotation relative to the arm,
        arm-end y offset). The crank turns in the positive sense about +X: clockwise seen from the left."""
        out: list[tuple[float, float, float, float]] = []
        S = self.S0
        a_s0 = _ang(_sub(self.S0, self.P))
        phi0 = _ang(_sub(self.C0, self.S0))
        prev_arm, prev_phi = 0.0, 0.0
        psi0 = _ang(_sub(self.C0, self.D))
        for k in range(n + 1):
            psi = psi0 + 360.0 * k / n
            S = self.solve(psi, S)
            C = (self.D[0] + self.r * math.cos(math.radians(psi)), self.D[1] + self.r * math.sin(math.radians(psi)))
            arm = _ang(_sub(S, self.P)) - a_s0
            arm += 360.0 * round((prev_arm - arm) / 360.0)
            phi = _ang(_sub(C, S)) - phi0
            phi += 360.0 * round((prev_phi - phi) / 360.0)
            prev_arm, prev_phi = arm, phi
            E = _rot(self.E0, self.P, arm)
            out.append((k / n, arm, phi - arm, E[0] - self.E0[0]))
        out[-1] = (1.0, 0.0, 0.0, 0.0)  # closes exactly on home
        return out


def build(ctx: Ctx) -> None:
    b, L = ctx.b, ctx.L
    M = MOTIONS
    H = L.H

    def R(cid: str, page: str | None = None) -> dict[str, Any]:
        return ref(ctx, cid, page)

    osm_p127 = doc(OSM, "1-27", "Section 1 Operations, Sweep Wagon, Figure 1-24 Sweep Release - Raised Position")
    osm_p128 = doc(OSM, "1-28", "Section 1 Operations, Sweep Wagon, Figure 1-25 Sweep Motion")
    osm_p129 = doc(OSM, "1-29", "Section 1 Operations, Sweep Wagon (sweep driven rearward then forward), Figure 1-26")
    osm_p130 = doc(OSM, "1-30", "Section 1 Operations, raising the sweep, Figure 1-27")
    parts_7e = doc(PARTS, "7E", "Sweep Release")
    parts_27g = doc(PARTS, "27G", "Sweep Drive Assembly")
    parts_35g = doc(PARTS, "35G", "Right Drive Frame Assembly (Machine Series 443 and Above)")

    P: YZ = (L.sweep_pivot[1], L.sweep_pivot[2])
    D: YZ = (L.sweep_drive[1], L.sweep_drive[2])
    lk = SweepLinkage(P, D, L.sweep_crank_r, L.sweep_arm_len, L.sweep_arm_home_deg, L.sweep_travel, LEVER_DEG)
    samples = lk.cycle(N_SAMPLES)

    rail_x = L.frame_x_in - 0.03                 # wagon guide rail centre line (frame.py)
    rail_top = L.sweep_rail_z - 0.01             # rail top (frame.py)
    ax_z = rail_top + ROLL_R                     # top front roller axis = board hinge
    ax_y = L.sweep_board_y + BOARD_T + 0.004 + LEG_W / 2   # legs bolted behind the board through 4 mm pads (gameplay_assumption)
    AX: Vec = (0.0, ax_y, ax_z)
    cm_y = L.table_shaft_y - 0.12                # the drive frame's top cross member behind the pivot (frame.py)
    top_z = L.frame_top_z

    # -- sweep.assembly and its carriage ------------------------------------------------------------
    asm = b.empty("sweep.assembly", AX, ctx.obj("pinsetter.assembly"), size=0.2, source=R("sweep.assembly"),
                  note="Static empty on the board hinge at home; the travelling wagon is sweep.assembly__pivot (the carriage). "
                       "Home is forward (GS-TS p.6-6) and up, waiting for a ball (p.6-10).")
    car = b.pivot_empty(asm, AX)
    # The wagon is pushed through the pusher rods (OSM Fig 1-25), pinned at the arm end and at the wagon: the
    # wagon pin stays at ROD_PIN_Z on the rails, so its offset is the arm end's y plus the rod's horizontal
    # reach at that arm-end height, relative to home (the arm end dips ~0.18 m through mid-swing).
    w0_y = lk.E0[0] + math.sqrt(ROD_LEN ** 2 - (lk.E0[1] - ROD_PIN_Z) ** 2)  # pusher rod pin on the wagon at home

    def wagon_offset(arm_deg: float) -> float:
        e = _rot(lk.E0, P, arm_deg)
        return e[0] + math.sqrt(ROD_LEN ** 2 - (e[1] - ROD_PIN_Z) ** 2) - w0_y

    car_keys = [wagon_offset(s[1]) for s in samples]
    car_keys[-1] = 0.0
    travel = max(car_keys)
    b.pivot(asm, pivot("linear", "Y", 0.0, round(travel, 4), "m", "fully forward (home, SM closed)", M["sweep.forward_home"],
                       note="Carriage = sweep.assembly__pivot on the wagon's top front roller axis; it rolls rearward and "
                            "back on the side-frame guide rails, pushed by the arm ends through the pusher rods (pinned both "
                            "ends). The arm-end travel is L.sweep_travel (gameplay_assumption: the figure estimate of 1.1-1.45 m lengthened until the board reaches the pit edge); "
                            "the wagon's differs by the rods' tilt."))
    frames = [1.0 + CYCLE_FRAMES * s[0] for s in samples]
    b.action(car, "sweep_once", "location", 1, list(zip(frames, car_keys)),
             description="One sweep: the wagon is driven rearward, then forward to home, by the arm ends through the "
                         "pusher rods (one crank revolution, crank-rocker kinematics).", source=osm_p129)

    # -- sweep.wagon: rail-level frame, axles, hinge brackets and pusher-rod pins (rides the carriage) --
    wg = Geo()
    mz0, mz1 = ax_z - 0.015, ax_z + 0.02
    bar_y = ax_y + HINGE_BAR_Y
    for s in (-1.0, 1.0):
        x0, x1 = sorted((s * MEMBER_X[0], s * MEMBER_X[1]))
        wg.box_between((x0, ax_y - 0.035, mz0), (x1, bar_y + 0.012, mz1))
        for dy in (0.0, ROLL_SPREAD):   # roller stub axles, outboard of the member
            lo, hi = sorted((s * MEMBER_X[1], s * (rail_x - ROLL_W / 2)))
            wg.cylinder(0.008, hi - lo, "X", ((lo + hi) / 2, ax_y + dy, ax_z), segments=12)
        hx = s * (rail_x - 0.015 - HROLL_R)
        wg.cylinder(0.005, mz0 - (rail_top - 0.001), "Z", (hx, ax_y + 0.06, (mz0 + rail_top - 0.001) / 2), segments=10)
        # hinge bracket: a cross bar behind the pusher rod pin and a side plate forward to the board hinge. An
        # axle straight from the member to the leg would stand in the pusher rod's swing.
        lo, hi = sorted((s * HINGE_PLATE_X[0], s * MEMBER_X[0]))
        wg.box_between((lo, bar_y - 0.008, ax_z - 0.008), (hi, bar_y + 0.008, ax_z + 0.008))
        lo, hi = sorted((s * HINGE_PLATE_X[0], s * HINGE_PLATE_X[1]))
        wg.box_between((lo, ax_y, ax_z - 0.014), (hi, bar_y + 0.008, ax_z + 0.014))
        wg.cylinder(0.016, HINGE_PLATE_X[1] - HINGE_PLATE_X[0], "X", ((lo + hi) / 2, ax_y, ax_z), segments=16)
        lo, hi = sorted((s * (LEG_X - LEG_W / 2 - 0.002), s * HINGE_PLATE_X[1]))
        wg.cylinder(0.008, hi - lo, "X", ((lo + hi) / 2, ax_y, ax_z), segments=12)          # hinge pin through the leg
        bx0, bx1 = sorted((s * MEMBER_X[0], s * (MEMBER_X[0] + 0.012)))
        wg.box_between((bx0, w0_y - 0.012, min(ROD_PIN_Z - 0.012, mz0)), (bx1, w0_y + 0.012, max(ROD_PIN_Z + 0.012, mz1)))  # pusher rod bracket
        px0, px1 = sorted((s * (ROD_X - 0.007), s * (MEMBER_X[0] + 0.012)))
        wg.cylinder(0.006, px1 - px0, "X", ((px0 + px1) / 2, w0_y, ROD_PIN_Z), segments=12)   # pusher rod pin
    wagon = b.part("sweep.wagon", wg, AX, car, "painted_steel", collision="trimesh", source=R("sweep.wagon"),
                   note="Rail-level wagon frame: a side member inside each side frame carrying the roller axles, the pin "
                        "for the pusher rod (sweep.pusher_rod.01/.02, OSM p.1-28 Figure 1-25) and a hinge bracket for the "
                        "leg that swings with sweep.board. The bracket reaches the hinge from behind the pusher rod pin "
                        "because the rod swings through the hinge axis' height. The real wagon is one weldment with its "
                        "legs that hinges on the rear rollers (PARTS p.3E; OSM p.1-27 Figure 1-24); the split into a rail-level "
                        "frame and a swinging board, the brackets and all sizes are gameplay assumptions.")
    b.pivot(wagon, pivot("linear", "Y", 0.0, round(travel, 4), "m", "fully forward (home)", M["sweep.wagon_forward"],
                         note="Moves with the carriage sweep.assembly__pivot (action sweep.assembly__sweep_once); "
                              "its forward position is set by both arms and crank links (GS-TS p.6-10)."))

    rg = Geo()
    for s in (-1.0, 1.0):
        for dy in (0.0, ROLL_SPREAD):
            rg.cylinder(ROLL_R, ROLL_W, "X", (s * rail_x, ax_y + dy, ax_z), segments=20)
        rg.cylinder(HROLL_R, 0.018, "Z", (s * (rail_x - 0.015 - HROLL_R), ax_y + 0.06, rail_top - 0.01), segments=20)
    rollers = b.part("sweep.wagon_guide_roller", rg, (-rail_x, ax_y, ax_z), wagon, "plastic_black", collision="trimesh",
                     source=R("sweep.wagon_guide_roller"),
                     note="Six guide rollers (OSM p.1-29): per side two vertical rollers resting on the rail and one horizontal "
                          "roller that sets the side-to-side position (OSM p.5-42, Sweep Wagon Roller Adjustment; the 2+1 "
                          "split is a gameplay_assumption). One registry ID, "
                          "one object; origin on the front left vertical roller's axle.")
    b.pivot(rollers, pivot("rotary", "X", 0.0, 360.0, "deg", "home", R("sweep.wagon_guide_roller"),
                           note="The vertical rollers roll about X (the horizontal ones about Z) as the wagon travels; no "
                                "action: a rigid rotation of six axles would be faked. Track 3 spins them from the travel."))

    # -- sweep.board: plank, gutter adapters and the two legs, swinging about the roller axis ---------
    gap = b.dim("pinsetter.sweep_gutter_adapter_max_gap")
    zb0, zb1 = BOARD_GAP, BOARD_GAP + L.sweep_board_h
    yb0, yb1 = L.sweep_board_y, L.sweep_board_y + BOARD_T
    bg = Geo()
    bg.box_between((-BOARD_HALF_W, yb0, zb0), (BOARD_HALF_W, yb1, zb1))
    for s in (-1.0, 1.0):
        x0, x1 = sorted((s * BOARD_HALF_W, s * ADAPTER_HALF_W))
        bg.box_between((x0, yb0, ADAPTER_BLOCK_TOP + gap), (x1, yb0 + 0.07, zb1))   # gutter adapter
        lx = s * LEG_X
        bg.box_between((lx - LEG_W / 2, ax_y - LEG_W / 2, zb0 + 0.02), (lx + LEG_W / 2, ax_y + LEG_W / 2, ax_z))
        bg.cylinder(0.016, LEG_W, "X", (lx, ax_y, ax_z), segments=16)                 # hinge eye
    # Left leg (all built in the down pose, like the rest of the board): on an arm in its own plane the tipper
    # roller the release holds, on its outboard face the follower pin the attenuator's fork rides on.
    hinge: YZ = (ax_y, ax_z)
    half_up = math.radians(L.sweep_up_deg / 2)
    # tipper roller: forward of the hinge, as far below its level with the sweep down as above it with the sweep
    # up, so the release lifts it straight up
    roll_dn: YZ = (ax_y - TIP_ROLL_ARM * math.cos(half_up), ax_z - TIP_ROLL_ARM * math.sin(half_up))
    roll_up: YZ = _rot(roll_dn, hinge, -L.sweep_up_deg)
    follow_dn: YZ = (ax_y - FOLLOW_ARM, ax_z)
    rbx, rbt = -(ROLL_BAR_X[0] + ROLL_BAR_X[1]) / 2, (ROLL_BAR_X[1] - ROLL_BAR_X[0]) / 2
    _bar(bg, rbx, (ax_y, roll_dn[1]), roll_dn, 0.012, rbt)                              # tipper roller arm
    bg.cylinder(0.005, ROLL_BAR_X[1] - TIP_ROLL_X[0], "X",
                (-(ROLL_BAR_X[1] + TIP_ROLL_X[0]) / 2, roll_dn[0], roll_dn[1]), segments=10)
    bg.cylinder(TIP_ROLL_R, TIP_ROLL_X[1] - TIP_ROLL_X[0], "X",
                (-(TIP_ROLL_X[0] + TIP_ROLL_X[1]) / 2, roll_dn[0], roll_dn[1]), segments=20)   # tipper roller
    fbx, fbt = -(FOLLOW_BAR_X[0] + FOLLOW_BAR_X[1]) / 2, (FOLLOW_BAR_X[1] - FOLLOW_BAR_X[0]) / 2
    _bar(bg, fbx, (ax_y, ax_z - 0.035), follow_dn, 0.010, fbt)                         # follower bar, clear of the hinge pin
    bg.cylinder(0.011, 2 * fbt, "X", (fbx, follow_dn[0], follow_dn[1]), segments=16)
    bg.cylinder(FOLLOW_R, FOLLOW_PIN_X[1] - FOLLOW_PIN_X[0], "X",
                (-(FOLLOW_PIN_X[0] + FOLLOW_PIN_X[1]) / 2, follow_dn[0], follow_dn[1]), segments=16)  # follower pin
    _rotate_geo_x(bg, AX, -L.sweep_up_deg)
    bumpers = Geo()
    for s in (-1.0, 1.0):
        for z in (zb0 + 0.04, zb0 + 0.10):
            bumpers.cylinder(0.014, 0.004, "Y", (s * LEG_X, yb1 + 0.002, z), segments=12)
    _rotate_geo_x(bumpers, AX, -L.sweep_up_deg)
    board = b.part("sweep.board", bg, AX, car, "painted_steel", collision="trimesh", source=R("sweep.board"),
                   note="Board (1.37 m with its gutter adapters, 0.13 m tall, figure estimates) bolted through rubber "
                        "pads (gameplay_assumption) to the two wagon legs, which swing with it about the wagon's top front roller axis. Rest "
                        "pose is up, swung forward by L.sweep_up_deg (waiting for a ball). In the guard position the "
                        "adapters clear lane.gutter_adapter_block by the 5 mm of OSM p.5-47. On an arm forward of the left "
                        "leg, inside the leg's width: the tipper roller, which rests on sweep.release_tipper (OSM "
                        "p.1-30: the tipper contacts the roller; Figure 1-27 draws the roller on a bracket forward of "
                        "the leg). Its radius from the hinge (0.153 m) and its angle are gameplay assumptions fitted "
                        "to this model's hinge so that the lift is vertical; Figure 1-27, scaled by an assumed roller "
                        "spacing, puts it about 0.11 m from the wagon's rear (hinge) roller. On the leg's "
                        "outboard face: the follower pin in "
                        "the fork of sweep.attenuator. The follower is a gameplay_assumption: the real fork cradles the "
                        "wagon's own front guide roller, which lifts with the wagon frame (OSM p.1-27 Figure 1-24), "
                        "and in this model the wagon frame stays on the rails. Which side of the leg each sits on is "
                        "a gameplay_assumption.")
    b.extra_mesh(board, 1, bumpers, "rubber")
    b.pivot(board, pivot("rotary", "X", 0.0, L.sweep_up_deg, "deg", "up, waiting for a ball (switch G open)",
                         M["sweep.raise_waiting"],
                         note="+X lowers the board to the guard position (switch G closed, GS-TS p.6-11). The swing angle is "
                              "a figure estimate."))
    b.action(board, "lower_guard", "rotation_euler", 0, [(1.0, 0.0), (DOWN_FRAME, L.sweep_up_deg)],
             description="Released: the sweep drops to the guarding position, speed controlled by the attenuator.",
             source=M["sweep.lower_guard"])
    # Every action must start at the rest pose: the exporter evaluates the stashed NLA strips at frame 1, so an
    # action that began in the guard position would export the board down. The raise is frames 25-55.
    b.action(board, "raise_waiting", "rotation_euler", 0,
             [(1.0, 0.0), (DOWN_FRAME, L.sweep_up_deg), (RAISE_FRAMES[0], L.sweep_up_deg), (RAISE_FRAMES[1], 0.0)],
             description="Down to guard (frames 1-13, as lower_guard), held, then the release's tipper lifts the sweep back "
                         "up with the table (frames 25-55; table motor clockwise, OSM p.1-30).",
             source=M["sweep.raise_waiting"])
    # drop_sweep is the release's verb: the tipper lets the roller go and the sweep drops, so the board (and the
    # attenuator riding on it) drop with it rather than hang unsupported. Same keys as lower_guard.
    b.action(board, "drop_sweep", "rotation_euler", 0, [(1.0, 0.0), (DOWN_FRAME, L.sweep_up_deg)],
             description="Released by the tipper (sweep.release_tipper__drop_sweep), the sweep drops to the guarding "
                         "position with its speed controlled by the attenuator. Same keys as lower_guard.",
             source=osm_p127)

    def board_deg(frame: float) -> float:
        """The board's rotation from rest at a frame of raise_waiting (lower_guard is its first 13 frames)."""
        if frame <= DOWN_FRAME:
            return L.sweep_up_deg * (frame - 1.0) / (DOWN_FRAME - 1.0)
        if frame <= RAISE_FRAMES[0]:
            return L.sweep_up_deg
        return L.sweep_up_deg * (RAISE_FRAMES[1] - frame) / (RAISE_FRAMES[1] - RAISE_FRAMES[0])

    lower_frames = [float(f) for f in range(1, int(DOWN_FRAME) + 1)]
    raise_frames = [float(f) for f in range(int(RAISE_FRAMES[0]), int(RAISE_FRAMES[1]) + 1)]

    # -- pendulum: sweep.shaft (tube) and sweep.arms (sibling, same joint and keys) ------------------
    Pw: Vec = (0.0, P[0], P[1])
    # the right end stops at TUBE_END_X, inboard of the table crank's plane (x 0.723-0.747): the crank's
    # swept disc (radius 0.30 about the table shaft) contains the tube's axis line
    shg = Geo().cylinder(0.025, L.frame_x_c + TUBE_END_X, "X", ((TUBE_END_X - L.frame_x_c) / 2, P[0], P[1]), segments=24)
    shaft = b.part("sweep.shaft", shg, Pw, asm, "machined_steel", collision="convex", source=R("sweep.shaft"),
                   note="Lateral pivot tube of the sweep pendulum, in a bearing on the left drive frame and, on the right, in a bearing hung over the table crank (gameplay_assumption; figure estimate "
                        "per the Track 2 scout, L.sweep_pivot). OSM Fig 1-25 (p.1-28) labels the pendulum hanging from its "
                        "pivot point the 'sweep shaft'; the registry splits it into this tube and sweep.arms.")
    arm_keys = [(f, s[1]) for f, s in zip(frames, samples)]
    b.pivot(shaft, pivot("rotary", "X", 0.0, round(lk.swing, 3), "deg",
                         f"home: arms {L.sweep_arm_home_deg:.0f} deg forward of vertical (sweep forward)", osm_p129,
                         note="+X swings the arms rearward. The swing follows from L.sweep_travel and the arm length "
                              "(gameplay_assumption)."))
    b.action(shaft, "sweep_once", "rotation_euler", 0, arm_keys,
             description="The crank links swing the pendulum rearward and back once per crank revolution.", source=osm_p129)

    elbow = (P[0] - ELBOW_LEN * math.sin(math.radians(ELBOW_DEG)), P[1] - ELBOW_LEN * math.cos(math.radians(ELBOW_DEG)))
    ag = Geo()
    for s in (-1.0, 1.0):
        x = s * ARM_X
        ag.cylinder(0.035, 0.03, "X", (x, P[0], P[1]), segments=20)            # hub clamped on the tube
        ag.rod(_xyz(x, P), _xyz(x, elbow), ARM_R)
        ag.sphere(ARM_R, _xyz(x, elbow), segments=12, rings=6)
        ag.rod(_xyz(x, elbow), _xyz(x, lk.E0), ARM_R)
        bx0, bx1 = sorted((s * (ARM_X - ARM_R), s * (ROD_X - 0.0055)))
        ag.cylinder(0.014, bx1 - bx0, "X", ((bx0 + bx1) / 2, lk.E0[0], lk.E0[1]), segments=16)  # arm-end bushing
        px0, px1 = sorted((s * ARM_X, s * (ROD_X + 0.007)))
        ag.cylinder(0.006, px1 - px0, "X", ((px0 + px1) / 2, lk.E0[0], lk.E0[1]), segments=12)  # pin through the pusher rod's eye
        # crank lever on the hub, up and forward to the link joint (PARTS 27G/35G per the scout)
        _bar(ag, x, P, lk.S0, 0.016, 0.007)
        ag.cylinder(0.02, 0.014, "X", _xyz(x, lk.S0), segments=16)
        px0, px1 = sorted((s * (LINK_X + 0.005), s * (ARM_X - 0.007)))
        ag.cylinder(0.009, px1 - px0, "X", ((px0 + px1) / 2, lk.S0[0], lk.S0[1]), segments=12)  # link pin
    arms = b.part("sweep.arms", ag, Pw, asm, "painted_steel", collision="trimesh", source=R("sweep.arms"),
                  note="Both sweep arms: tubes from the pivot tube to the pusher rods, with the crank levers the links drive. The "
                       "dog-leg near the pivot is a gameplay assumption that keeps the swing clear of the drive frame's top "
                       "cross member and the table rack (frame.py, table.py); the arm ends are at the figure-estimate "
                       "length and home angle. The arms run at |x| 0.643-0.662, inboard of the scout's |x| ~0.75, to fit "
                       "between the frame's motor rails and the right guide tower (gameplay_assumption). The crank "
                       "levers point up and forward of the pivot (see sweep.crank_links).")
    b.pivot(arms, pivot("rotary", "X", 0.0, round(lk.swing, 3), "deg",
                        f"home: {L.sweep_arm_home_deg:.0f} deg forward of vertical (sweep forward)", osm_p129,
                        note="Same joint and keys as sweep.shaft (one weldment, two registry IDs)."))
    b.action(arms, "sweep_once", "rotation_euler", 0, arm_keys,
             description="Swing rearward and back with the sweep shaft; the arm ends push the wagon through the pusher rods.",
             source=osm_p129)

    # -- sweep.pusher_rod.01/.02: arm end to the wagon pin, one per arm (children of the arms) ---------
    W0: YZ = (w0_y, ROD_PIN_Z)
    rod_rest = _ang(_sub(W0, lk.E0))
    rod_keys: list[tuple[float, float]] = []
    prev_rod = 0.0
    for f, smp, car_y in zip(frames, samples, car_keys):
        e = _rot(lk.E0, P, smp[1])
        local = _ang(_sub((W0[0] + car_y, W0[1]), e)) - rod_rest - smp[1]   # relative to the arm it rides on
        local += 360.0 * round((prev_rod - local) / 360.0)
        prev_rod = local
        rod_keys.append((f, local))
    rod_keys[-1] = (frames[-1], 0.0)
    # The rod is bent (ROD_DROP): find its turn at the rear extreme and place the elbow from there.
    rear = max(range(len(samples)), key=lambda i: samples[i][1])
    rear_turn = rod_keys[rear][1] + samples[rear][1]                     # the rod's rotation in the world at the rear extreme
    elbow_off = _rot((-ROD_DROP[0], -ROD_DROP[1]), (0.0, 0.0), -rear_turn)  # elbow relative to the arm-end pin, at home
    K: YZ = (lk.E0[0] + elbow_off[0], lk.E0[1] + elbow_off[1])
    for index, s in ((1, -1.0), (2, 1.0)):
        x = s * ROD_X
        rdg = Geo()
        inset = ROD_EYE_R - 0.003
        for end in (lk.E0, W0):
            n = math.dist(end, K)
            _bar(rdg, x, (end[0] + (K[0] - end[0]) * inset / n, end[1] + (K[1] - end[1]) * inset / n), K, 0.010, 0.004)
            rdg.ring(ROD_EYE_BORE, ROD_EYE_R, 0.010, "X", _xyz(x, end), segments=20)
        rdg.cylinder(0.010, 0.008, "X", _xyz(x, K), segments=16)                  # rounded elbow
        cid = f"sweep.pusher_rod.{index:02d}"
        side = "left" if s < 0 else "right"
        # trimesh: a convex hull of the bent rod would fill the V between its two bars (a phantom triangle over
        # the gutter that flying pins would bounce off)
        rod = b.part(cid, rdg, _xyz(x, lk.E0), arms, "painted_steel", collision="trimesh", source=osm_p128,
                     note=f"Pusher rod, {side}: a flat bar from the pin on the sweep arm's end to the pin on the wagon (OSM "
                          "p.1-28 Figure 1-25 item 7 shows it between arm and wagon; PARTS p.3E draws the L.H. Pusher "
                          "Rod, item 19 of the p.2E index, as a flat bar with a shallow bend). Here it is 0.30 m "
                          "between eyes and bent much more deeply than drawn: the elbow lets it hang down from the "
                          "raised arm end at the rear extreme, in front of the distributor's rear hanger and under "
                          "the table rack's rear tie. Its length, the bend, the pin's place on the wagon frame (the "
                          "catalogue drawing pins it to the wagon's leg) and its section are gameplay assumptions.")
        b.pivot(rod, pivot("rotary", "X", round(min(k[1] for k in rod_keys), 3), round(max(k[1] for k in rod_keys), 3), "deg",
                           "home: its pins level, wagon fully forward", osm_p129,
                           note="Rotation relative to the sweep arm about the arm-end pin. Not free: the far eye stays on "
                                "the wagon's pin, so the angle follows the arm and the carriage (action "
                                f"{cid}__sweep_once, keyed on every frame of sweep.arms__sweep_once and "
                                "sweep.assembly__sweep_once).", driven_by="sweep.arms"))
        b.action(rod, "sweep_once", "rotation_euler", 0, rod_keys,
                 description="Tilts on the arm end so that its far eye stays on the wagon's pin while the arm end dips and "
                             "rises through the sweep.", source=osm_p129,
                 amplitude_note="derived: closes the arm end - rod - wagon pin triangle on every frame (rod length is a "
                                "gameplay_assumption)")

    # -- sweep.crank_links: the flat connecting links (child of the shaft) ---------------------------
    S0w = lk.S0
    lg = Geo()
    for s in (-1.0, 1.0):
        x = s * LINK_X
        _bar(lg, x, (lk.C0[0] + (S0w[0] - lk.C0[0]) * 0.018 / lk.link, lk.C0[1] + (S0w[1] - lk.C0[1]) * 0.018 / lk.link),
             S0w, 0.014, LINK_T / 2)
        lg.ring(0.011, 0.022, LINK_T, "X", _xyz(x, lk.C0), segments=20)   # eye on the crank pin (0.5 mm of play)
        lg.cylinder(0.02, LINK_T, "X", _xyz(x, S0w), segments=16)
    links = b.part("sweep.crank_links", lg, _xyz(0.0, S0w), shaft, "machined_steel", collision="trimesh",
                   source=R("sweep.crank_links"),
                   note=f"Flat connecting links (PARTS p.27G, Flat Connecting Link) from the crank pins (radius "
                        f"{L.sweep_crank_r:.2f} m) to the crank levers on the "
                        f"arms; length {lk.link:.3f} m and lever radius {lk.rocker:.3f} m are solved so home is the stretched "
                        "dead point (gameplay_assumption: the lever points up and forward of the pivot so the linkage clears "
                        "the table drive, switch A and the switch cluster; this puts the lever joint at z ~1.78, not on a "
                        "stub below the pivot at z ~1.33 as the Track 2 scout estimated). The links run at |x| 0.630-0.640, "
                        "inboard of the scout's |x| ~0.80, between the crank arms and the sweep arms (gameplay_assumption). "
                        "Both must be tight (GS-TS p.6-10). Each link's eye rides on the crank pin of sweep.crank.01/.02.")
    link_keys = [(f, s[2]) for f, s in zip(frames, samples)]
    b.pivot(links, pivot("rotary", "X", round(min(k[1] for k in link_keys), 3), round(max(k[1] for k in link_keys), 3), "deg",
                         "home: in line with the crank (sweep forward)", osm_p129,
                         note="Rotation relative to the sweep shaft about the lever joint; the crank turns clockwise (OSM "
                              "p.1-29), judged from the left side (OSM p.1-4, Pinsetter Orientation)."))
    b.action(links, "sweep_once", "rotation_euler", 0, link_keys,
             description="Coupler motion of the crank-rocker while the crank turns one revolution.", source=osm_p129)

    # -- motor, drive and the static drive hardware --------------------------------------------------
    mc = L.sweep_motor
    mr, ml = 0.06, 0.18
    mg = motor_housing(mc, mr, ml)
    mg.cylinder(mr * 0.8, 0.02, "X", (mc[0] - ml / 2 - 0.01, mc[1], mc[2]), segments=32)
    mg.box((0.06, 0.05, 0.035), (mc[0] + 0.02, mc[1], mc[2] + mr + 0.015))            # terminal box
    # Locate both wheels in the same plane. The rim sits 11.7 mm outboard of
    # the frame on both machines, clear of the narrow accelerator walkway.
    drive = GearDrive.from_dimensions(ctx)
    mp_x = -(L.frame_x_c + 0.026)
    driver = (mp_x, mc[1], mc[2])
    mg.cylinder(0.008, mc[0] - ml / 2 - mp_x + 0.005, "X", ((mc[0] - ml / 2 + mp_x - 0.005) / 2, mc[1], mc[2]), segments=12)
    mg.merge(drive.pulley(driver, driven=False))
    motor = b.part("sweep.motor", mg, mc, asm, "motor_housing", collision="convex", source=R("sweep.motor"),
                   note="1/4 HP sweep motor with internal brake, the centre motor of the three on the left drive frame "
                        "(OSM p.1-32, Drive Frame; Figure 1-29 p.1-33). Place is L.sweep_motor (figure estimate). Its extra "
                        "meshes are the static drive: mount plate, gear box and bearing supports, the pendulum's pivot "
                        "bearings, the gear box's output sprocket and the drive chain to the chain wheel on "
                        "sweep.drive_shaft.")
    brk = (mc[0] + ml / 2 + 0.0125, mc[1], mc[2])
    brake = b.part("sweep.motor_brake", Geo().cylinder(0.05, 0.025, "X", brk, segments=24), brk, motor, "motor_housing",
           collision="convex", source=R("sweep.motor_brake"),
           note="The motor's internal brake (it stops the sweep at the forward position, GS-TS p.6-11), shown as the end "
                "cap opposite the drive end: its place is a gameplay_assumption.")

    b.extra_mesh(brake, 1, motor_grille((brk[0] + 0.0125, brk[1], brk[2]), 1, 0.05), "machined_steel")
    mp = drive.driven(driver, 1.41)
    gb_x = (-0.735, -0.69)             # sweep gear box inside the left frame (gameplay_assumption)
    out_c: YZ = (H - 0.62, 1.22)       # gear box output sprocket, forward of the arms' swing (gameplay_assumption)
    st = Geo()  # painted brackets and housings
    st.box_between((mc[0] - 0.08, mc[1] - 0.07, top_z), (mc[0] + 0.08, mc[1] + 0.07, mc[2] - mr + 0.002))  # mount plate
    st.box_between((gb_x[0], out_c[0] - 0.05, out_c[1] - 0.05), (gb_x[1], mp[1] + 0.04, mp[2] + 0.05))     # gear box
    st.box_between((-L.frame_x_c, H - 0.35, mp[2] + 0.05), (gb_x[1], H - 0.25, top_z - 0.04))              # gear box hanger
    for s in (-1.0, 1.0):
        hx0, hx1 = sorted((s * 0.575, s * 0.59))
        # drive shaft hanger: a bearing ring around the turning shaft (0.5 mm radial clearance) and a block from
        # above the ring up to the drive frame
        st.ring(DRIVE_SHAFT_R + 0.0005, 0.03, hx1 - hx0, "X", ((hx0 + hx1) / 2, D[0], D[1]), segments=24)
        st.box_between((hx0, D[0] - 0.03, D[1] + 0.025), (hx1, D[0] + 0.03, top_z - 0.04))
        st.box_between((hx0, D[0] - 0.03, top_z - 0.06), (hx1, cm_y + 0.02, top_z - 0.04))                 # to the cross member
        if s < 0:
            fx0, fx1 = sorted((s * (L.frame_x_c - 0.02), s * (L.frame_x_c + 0.02)))
            st.box_between((fx0, P[0] - 0.03, top_z), (fx1, P[0] + 0.03, P[1] - 0.03))                     # pivot tube support
        else:  # right bearing hung from an inverted L over the table crank's swept disc (gameplay_assumption)
            hz = HANGER_Z
            st.box_between((L.frame_x_c - 0.01, P[0] - 0.03, top_z), (L.frame_x_c + 0.01, P[0] + 0.03, hz + 0.02))  # post
            st.box_between((TUBE_END_X - 0.025, P[0] - 0.03, hz), (L.frame_x_c + 0.01, P[0] + 0.03, hz + 0.02))  # beam
            st.box_between((TUBE_END_X - 0.025, P[0] - 0.03, P[1] - 0.03), (TUBE_END_X, P[0] + 0.03, hz))       # bearing drop
    b.extra_mesh(motor, 1, st, "painted_steel")
    dv = Geo()  # machined drive parts that do not turn with the sweep drive shaft
    for s in (-1.0, 1.0):
        dv.ring(0.025, 0.04, 0.03, "X", (s * L.frame_x_c, P[0], P[1]), segments=24)                         # pivot bearings
    dv.cylinder(0.04, 0.012, "X", _xyz(-DISC_X, out_c), segments=24)                                        # output sprocket
    dv.cylinder(0.012, abs(gb_x[1]) - DISC_X + 0.006, "X", ((gb_x[1] - DISC_X - 0.006) / 2, out_c[0], out_c[1]), segments=12)
    b.extra_mesh(motor, 2, dv, "machined_steel")
    dch = Geo()  # drive chain from the output sprocket to the chain wheel: a loop of its own, so it can scroll
    dc_len, dc_tiles = _loop_tube(dch, -DISC_X, [(D, DISC_R + CHAIN_R + 0.0015), (out_c, 0.044)], CHAIN_R, "roller_chain")
    dco = b.extra_mesh(motor, 3, dch, "scroll_sweep_drive_chain")
    b.scroll_loop("scroll_sweep_drive_chain", dco, length=dc_len, tiles=dc_tiles,
                  travel="with the sweep shaft, which turns clockwise seen from the left side (+X here: the top strand "
                         "moves toward the front)",
                  travel_source=osm_p129,
                  note="The drive chain has no registry ID (sweep.motor__mesh_03). The shaft's sense is printed (OSM "
                       "p.1-29: the sweep motor turns the sweep shaft clockwise); that the chain runs with it is "
                       "derived, and its path is a gameplay_assumption. 50 Link Chain in the catalogue (PARTS p.26G "
                       "index item 3, drawn on p.27G); its pitch is not printed.")

    # -- sweep.drive_shaft with its chain wheel, and the two crank arms rigid on it -------------------
    Dw: Vec = (0.0, D[0], D[1])
    dsg = Geo().cylinder(DRIVE_SHAFT_R, 2 * CRANK_X[1], "X", Dw, segments=20)
    dsg.cylinder(DISC_R, WHEEL_X[1] - WHEEL_X[0], "X", (-(WHEEL_X[0] + WHEEL_X[1]) / 2, D[0], D[1]), segments=40)  # chain wheel
    dshaft = b.part("sweep.drive_shaft", dsg, Dw, asm, "machined_steel", collision="trimesh", source=parts_27g,
                    note="Sweep drive shaft with its large chain wheel on the left end (PARTS p.27G, Sweep Drive Assembly: "
                         "the 'Gear and Shaft' the chain from the gear box drives), in hangers under the drive frame "
                         "(sweep.motor__mesh_01). The sweep motor turns it clockwise and its crank arms drive the sweep "
                         "(OSM p.1-29). Place is L.sweep_drive (figure estimate, OSM Fig 4-3 via the Track 2 scout); "
                         "diameters and the x stations are gameplay assumptions.")
    b.pivot(dshaft, pivot("rotary", "X", 0.0, 360.0, "deg", "home: crank pins at the dead point (sweep fully forward, SM closed)",
                          osm_p129,
                          note="One turn per sweep, +X: clockwise seen from the left side. OSM p.1-29 prints that the "
                               "sweep motor turns the sweep shaft clockwise, and OSM p.1-4 (Pinsetter Orientation) prints "
                               "that clockwise is judged looking at the pinsetter from the left side or top. "
                               "sweep.crank.01/.02 are rigid on it. The gear ratio from the motor is not printed."))
    b.action(dshaft, "sweep_once", "rotation_euler", 0, [(f, 360.0 * smp[0]) for f, smp in zip(frames, samples)],
             description="One turn, clockwise seen from the left: its crank arms drive the sweep rearward, then forward to "
                         "home, where the cam on the right crank closes SM.", source=osm_p129,
             amplitude_note="one revolution per sweep cycle (OSM p.1-29: SM closes again at the fully forward position)")
    crank_x = (CRANK_X[0] + CRANK_X[1]) / 2
    crank_t = CRANK_X[1] - CRANK_X[0]
    pin_end = LINK_X + LINK_T / 2 + 0.0015
    for index, s in ((1, -1.0), (2, 1.0)):
        cx = s * crank_x
        cg = Geo()
        # left: the arm is bolted across the chain wheel's face, so it runs on past the shaft (PARTS p.27G)
        tail: YZ = (D[0] - 0.5 * (lk.C0[0] - D[0]), D[1] - 0.5 * (lk.C0[1] - D[1])) if s < 0 else D
        _bar(cg, cx, tail, lk.C0, 0.018, crank_t / 2)
        cg.cylinder(0.032, crank_t, "X", _xyz(cx, D), segments=20)                    # hub on the shaft
        cg.cylinder(CRANK_BOSS_R, crank_t, "X", _xyz(cx, lk.C0), segments=16)
        px0, px1 = sorted((s * CRANK_X[1], s * pin_end))
        cg.cylinder(0.010, px1 - px0, "X", ((px0 + px1) / 2, lk.C0[0], lk.C0[1]), segments=16)   # crank pin, in the link's eye
        cid = f"sweep.crank.{index:02d}"
        if s < 0:
            crank_note = ("Left sweep crank: a flat arm bolted across the outboard face of the chain wheel on "
                          "sweep.drive_shaft, with the crank pin at one end (PARTS p.27G, Sweep Drive Assembly: a bar on "
                          "the face of the Gear and Shaft, item 2, carries the pin of the Flat Connecting Link, item 8). "
                          "It points up at home, not forward as OSM p.1-29 Figure 1-26 draws the right one. "
                          + CRANK_HOME)
        else:
            wx = (WHEEL_X[0] + WHEEL_X[1]) / 2
            cg.cylinder(0.045, WHEEL_X[1] - WHEEL_X[0], "X", (wx, D[0], D[1]), segments=24)    # cam hub
            cg.box_between((WHEEL_X[0], D[0], D[1] - 0.012), (WHEEL_X[1], D[0] + CAM_R, D[1] + 0.012))  # cam lobe
            crank_note = ("Right sweep crank with the SM cam on its hub. OSM p.1-29: when the cam on the right side crank "
                          "arm activates switch SM, the sweep motor shuts off and its internal brake engages; Figure 1-26 "
                          "(SM Switch Closed - Sweep Forward) shows the cam (item 3) on the sweep drive shaft (item 4) "
                          "beside SM (item 1). PARTS p.34G (index of the p.35G drawing, Right Drive Frame Assembly) lists "
                          "a Sweep Crank (item 6), the Cam (item 9) and the Switch (item 16) in that assembly. At home the "
                          "cam's lobe points rearward onto the actuator of sweep.switch_sm, as Figure 1-26 draws the cam "
                          "toward SM, and is clear of it everywhere else. Figure 1-26 draws the crank arm pointing "
                          "forward at home with the cam on the opposite (rear) side of the hub; here the arm points up "
                          "at home and the lobe is 90 deg from it. " + CRANK_HOME)
        crank = b.part(cid, cg, _xyz(cx, D), dshaft, "machined_steel", collision="trimesh",
                       source=parts_27g if s < 0 else parts_35g,
                       note=crank_note + f" Crank radius {L.sweep_crank_r:.2f} m (figure estimate via the Track 2 scout); "
                                         "the pin runs in the eye of sweep.crank_links. GS-TS p.6-10 (code 65, cause 4) "
                                         "says to check both sweep arms and that both sweep crank links on the sweep "
                                         "shaft are tight; that this applies to the crank arms on the drive shaft is an "
                                         "interpretation (the "
                                         "registry entry of sweep.drive_shaft notes the same ambiguity). Sizes are "
                                         "gameplay assumptions.")
        b.pivot(crank, pivot("rotary", "X", 0.0, 360.0, "deg", "home: crank pin at the dead point, in line with the link",
                             osm_p129,
                             note="Rigid on sweep.drive_shaft: the origin is on the shaft axis and the crank turns only "
                                  "because its parent turns (sweep.drive_shaft__sweep_once). It has no action and no "
                                  "rotation of its own; do not drive it separately.",
                             rigid_with="sweep.drive_shaft", driven_by="sweep.drive_shaft"))

    mpg = drive.pulley(mp, driven=True)
    mpg.cylinder(0.012, gb_x[0] - mp_x, "X", ((mp_x + gb_x[0]) / 2, mp[1], mp[2]), segments=12)              # pinion shaft
    mpul = b.part("sweep.middle_pulley", mpg, mp, asm, "machined_steel", collision="convex", source=R("sweep.middle_pulley"),
                  note="Large V-belt pulley of the sweep gear train, outboard of the left frame (place and size are "
                       "gameplay assumptions). Turn it by hand to move the sweep forward (GS-TS p.6-17).")
    b.pivot(mpul, pivot("rotary", "X", 0.0, 360.0, "deg", "sweep forward", M["sweep.middle_pulley"],
                        note="Gear ratio to the crank is not printed: one turn of the action is a gameplay_assumption."))
    b.action(mpul, "turn_by_hand", "rotation_euler", 0, [(1.0, 0.0), (61.0, 360.0)],
             description="Turned by hand to move the sweep manually (to fully forward, GS-TS p.6-17).",
             source=M["sweep.middle_pulley"])
    sb_len = drive.length
    sb_tiles = Geo.tiles_for(sb_len, SCROLL_PITCH["round_belt"])
    belt = drive.belt(driver, mp, sb_tiles)
    bel = b.part("sweep.drive_belt", belt, mp, asm, "scroll_sweep_drive_belt", collision="convex", source=R("sweep.drive_belt"),
                 note="Motor to middle pulley, 10 x 6 x 875 mm (PARTS 10G/11G, item 1). Estimated radii, solved centres.")
    b.pivot(bel, pivot("rotary", "X", 0.0, 360.0, "deg", "home", R("sweep.drive_belt"),
                       note="A loop: it circulates with the pulleys. No action (a rigid rotation would be faked); Track 3 "
                            "scrolls it."))
    b.scroll_loop("scroll_sweep_drive_belt", bel, length=sb_len, tiles=sb_tiles,
                  travel="with its pulleys turning +X (clockwise seen from the left side), as sweep.middle_pulley's action",
                  travel_source="gameplay_assumption",
                  note="A gear pair sits between this pulley and the chain sprocket (PARTS p.10G/11G), so the belt's "
                       "sense relative to the sweep shaft is not settled by the documents.")

    # -- release, tipper, solenoid and the pick-up chain (left) ------------------------------------------
    lift = roll_up[1] - roll_dn[1]                     # the release's travel: the tipper roller's rise
    # tipper pivot (release up): rearward of the held roller, the tongue's top TIPPER_LASH under the roller
    T: YZ = (roll_up[0] + TIPPER_BACK, roll_up[1] - TIP_ROLL_R - TIPPER_LASH - TIPPER_T / 2)
    fy = ax_y - RELEASE_FWD                            # cross bar, column and chain end
    rh: Vec = (CHAIN_X, fy, ax_z + RELEASE_HANG)       # chain end: the hanger pin at the top of the column
    col_x = (CHAIN_X - 0.012, CHAIN_X + 0.012)
    rel = Geo()
    rel.box_between((-CHEEK_X[1], fy - 0.012, T[1] - 0.012), (-CHEEK_X[0], T[0] + 0.012, T[1] + 0.012))   # cheek
    rel.cylinder(0.005, TIPPER_X[1] + 0.0005 - CHEEK_X[0], "X", (-(TIPPER_X[1] + 0.0005 + CHEEK_X[0]) / 2, T[0], T[1]),
                 segments=12)                                                                           # tipper pivot pin
    rel.box_between((col_x[0], fy - 0.012, T[1] - 0.012), (-CHEEK_X[0], fy + 0.012, T[1] + 0.012))        # cross bar
    rel.box_between((col_x[0], fy - 0.015, T[1] - 0.012), (col_x[1], fy + 0.015, rh[2] + 0.012))          # column
    rel.cylinder(0.008, 0.03, "X", rh, segments=12)                                                      # hanger pin
    release = b.part("sweep.release", rel, rh, asm, "painted_steel", collision="trimesh", source=R("sweep.release"),
                     note="Sweep release assembly (PARTS p.7E, Sweep Release; its p.6E index lists among others the "
                          "yoke, chain, solenoid and plunger, arm, tipper, lever, swing lever and tension springs; OSM "
                          "p.1-30 puts the tipper on the sweep release arm; OSM p.1-27 Figure 1-24) hanging from the "
                          "pick-up chain at the front left. It carries sweep.release_tipper and sweep.release_solenoid "
                          "on a cheek inboard of the left leg. Figure contradiction: OSM p.1-27 Figure 1-24, p.1-30 "
                          "Figure 1-27, p.1-31 Figure 1-28 and p.2-20 Figure 2-17 draw the whole release (solenoid, "
                          "swing lever, release lever, tipper) behind the wagon leg, hanging on its chain from the "
                          "pivot bearing at the table shaft (Figure 1-27 items 1 and 5) and set by a pivot link "
                          "(item 2). Here only the tipper, "
                          "pivoted rearward of the roller as drawn, and the solenoid sit back there; the column, cross "
                          "bar and chain end stand forward of the attenuator holder, because in the release's let-down "
                          "the space behind the roller is crossed by the sweep arms at home (x 0.643-0.662), the "
                          "distributor's front hanger (y H-0.6525, z 0.805-0.835) and, inboard of the arms, the drive's "
                          "chain wheel and crank (layout.py and distributor.py, frozen here). So the release travels "
                          "straight up and down, and the swing lever, release lever, springs and pivot link are not "
                          "modelled. Shape and place are gameplay assumptions.")
    b.pivot(release, pivot("linear", "Z", round(-lift, 4), 0.0, "m", "up: its tipper holds the sweep up", osm_p130,
                           note="Lifted and lowered by the pick-up chain from the table drive: the clockwise run of the "
                                "table motor positions the tipper under the wagon and raises the sweep along with the "
                                "table (OSM p.1-30; GS-TS p.6-10 code 65 cause 3: the release can miss the sweep during "
                                "the clockwise rotation of the table shaft). The travel is the tipper roller's rise in "
                                "this model (gameplay_assumption, from the board's swing). It does not move when the "
                                "sweep is released. Its keys are not derived from the table shaft (no mapping is "
                                "printed): see keyed_from and clear_when.",
                           driven_by="table.shaft",
                           keyed_from="sweep.board: during the lift (raise_waiting frames 25-55) Z = the height of the "
                                      "board's tipper roller at the board's angle minus its height at rest, so that the "
                                      "roller stays on the tongue of sweep.release_tipper",
                           clear_when=RELEASE_CLEAR_WHEN))
    rel_keys = [(1.0, 0.0), (DOWN_FRAME, 0.0), (RELEASE_DOWN_FRAME, -lift)]
    rel_keys += [(f, _rot(roll_up, hinge, board_deg(f))[1] - roll_up[1]) for f in raise_frames]
    rel_keys[-1] = (raise_frames[-1], 0.0)
    b.action(release, "raise_waiting", "location", 2, rel_keys,
             description="With the sweep down (frames 1-13) the release is let down past the tipper roller (13-21), "
                         "its tipper is brought back under the roller (21-25, a stand-in, see "
                         "sweep.release_tipper__raise_waiting) and the release lifts the sweep back up with the table "
                         "(25-55), keyed on every frame to the roller's height.",
             source=osm_p130,
             amplitude_note="derived: the tipper roller's rise for the board's swing. The let-down before the lift and "
                            "its frames are gameplay assumptions: the manual describes the clockwise run that puts the "
                            "tipper under the wagon and raises the sweep, prints that the tipper can only come in "
                            "contact with the roller when the table motor turns clockwise, and captions Figure 1-27 "
                            "'Sweep remains down (CCW)'; how far the release travels in the counterclockwise run is not "
                            "printed.")

    tw = TIPPER_X[1] - TIPPER_X[0]
    tx = -(TIPPER_X[0] + TIPPER_X[1]) / 2
    tpg = Geo()
    tpg.ring(0.0055, 0.012, tw, "X", (tx, T[0], T[1]), segments=20)                                       # eye on the pivot pin
    tpg.box_between((-TIPPER_X[1], roll_up[0] - TIPPER_FWD, T[1] - TIPPER_T / 2),
                    (-TIPPER_X[0], T[0] - 0.009, T[1] + TIPPER_T / 2))                                  # tongue under the roller
    tipper = b.part("sweep.release_tipper", tpg, (tx, T[0], T[1]), release, "machined_steel",
                    collision="convex", source=parts_7e,
                    note="Tipper (PARTS p.7E, Sweep Release, item 25 of the p.6E index, drawn with a tension spring, "
                         "item 26; OSM p.1-27 Figure 1-24 item 3): a tongue on a pivot pin at the rear end of the "
                         "release's cheek, rearward of the tipper roller of the left wagon leg and reaching forward "
                         "under it, as OSM p.1-30 Figure 1-27 and p.1-31 Figure 1-28 draw the tipper at the lower end of "
                         "the release arm. At rest the roller sits on it (0.1 mm above it) and it holds the sweep up; "
                         "when the solenoid pulls the swing lever rearward the tipper rotates and the sweep drops (OSM "
                         "p.1-27; p.2-20 Figure 2-17). The swing lever and spring are not modelled. Its shape, sizes "
                         "and release angle are gameplay assumptions.")
    b.pivot(tipper, pivot("rotary", "X", 0.0, TIPPER_OUT, "deg", "under the tipper roller, holding the sweep up", osm_p127,
                          note="Rotates on its pivot pin in sweep.release; +X drops its front end from under the roller "
                               "until it hangs from the pin, rearward of the roller's rear face (the angle is a "
                               "gameplay_assumption). OSM p.1-27: pulling the swing lever rearward allows the tipper "
                               "to rotate; here it is keyed to lead the falling roller (see clear_when).",
                          clear_when=TIPPER_CLEAR_WHEN))
    tip_out = [(1.0, 0.0), (RELEASE_FRAMES[1], TIPPER_OUT), (DOWN_FRAME, TIPPER_OUT)]
    b.action(tipper, "lower_guard", "rotation_euler", 0, tip_out,
             description="The solenoid pulls the swing lever rearward and the tipper rotates out from under the "
                         "roller (frames 1-5); it stays out while the sweep drops.", source=osm_p127,
             amplitude_note="angle and frames are gameplay assumptions; it outruns the falling roller")
    b.action(tipper, "drop_sweep", "rotation_euler", 0, tip_out,
             description="The release drops the sweep: the tipper rotates out from under the roller (frames 1-5) and "
                         "stays out while the sweep drops (sweep.board__drop_sweep). Same keys as lower_guard.",
             source=osm_p127,
             amplitude_note="angle and frames are gameplay assumptions. No return is keyed: when and how the tipper "
                            "goes back (PARTS p.7E draws a tension spring on it) is not described.")
    b.action(tipper, "raise_waiting", "rotation_euler", 0,
             [(1.0, 0.0), (RELEASE_FRAMES[1], TIPPER_OUT), (RELATCH_FRAMES[0], TIPPER_OUT), (RELATCH_FRAMES[1], 0.0),
              (RAISE_FRAMES[1], 0.0)],
             description="Out from under the roller as the sweep drops (frames 1-5). Frames 21-25 are a stand-in, "
                         "not Brunswick's path: the tipper swings back under the lowered roller on its own pin, "
                         "whereas OSM p.1-30 (Figures 1-27 and 1-28) has the table motor's clockwise run position the "
                         "tipper under the wagon by the angle of the release chain and release assembly set by the "
                         "pivot link, which is not modelled. The rising release then lifts the sweep on it (25-55).",
             source=osm_p130,
             amplitude_note="Frames 1-5: angle and timing are gameplay assumptions. Frames 21-25: a substitute motion "
                            "on the tipper's own pivot for the documented tilt of the release on its pivot link; path "
                            "and timing are gameplay assumptions.")

    # pull solenoid on the cheek's rear end, the coil behind its plunger, so that its stroke (+Y) draws the plunger
    # rearward into the coil, as OSM p.1-27 prints ("pull the swing lever rearward") and p.2-20 Figure 2-17 draws
    sol_rear: YZ = (T[0] + 0.012, T[1] + 0.012 + SOL_R)
    solg = _pull_solenoid(-SOL_X, sol_rear, SOL_R, SOL_LEN, SOL_STUB)
    solg.box_between((-(SOL_X + 0.008), sol_rear[0] - SOL_LEN + 0.004, T[1] + 0.012),
                     (-(SOL_X - 0.008), sol_rear[0] - 0.004, sol_rear[1] - SOL_R / 2))  # saddle on the cheek's top
    sol = b.part("sweep.release_solenoid", solg,
                 (-SOL_X, sol_rear[0] - SOL_LEN / 2, sol_rear[1]), release, "solenoid_coil",
                 collision="convex", source=R("sweep.release_solenoid"),
                 note="Sweep release solenoid on the release (OSM p.1-27 Figure 1-24 item 6; p.2-20 Figure 2-17, drawn "
                      "at the rear of the release with its motion rearward): it energizes to pull the swing lever "
                      "rearward (p.1-27). Here it lies in a saddle on top of the release's cheek, inboard of the "
                      "tipper roller, with the coil rearward and the plunger stub out of its front end, so its stroke "
                      "draws the plunger into the coil. The swing lever it pulls is not modelled; its place and size "
                      "are gameplay assumptions.")
    b.pivot(sol, pivot("linear", "Y", 0.0, SOL_STROKE, "m", "de-energised (sweep held up)", osm_p127,
                       note="+Y: the plunger is drawn rearward into the coil when energized. The stroke is a "
                            "gameplay_assumption; the object holds coil and plunger together, so only the stroke is "
                            "recorded (no action)."))

    ct: Vec = (CHAIN_X, cm_y, 1.27)  # top bearing, just under table.py's table reducer housing (gameplay_assumption)
    chg = Geo().polyline_tube([ct, rh], 0.006, 6)
    chg.box((0.02, 0.03, 0.03), ct)
    chain = b.part("sweep.pickup_chain", chg, ct, asm, "machined_steel", collision="convex", source=R("sweep.pickup_chain"),
                   note="Release (lift) chain from the pivot bearing on the table drive down to the hanger pin at the top "
                        "of the sweep release (OSM p.1-30). The table gear is inside table.py's reducer housing, so the "
                        "chain ends at its top bearing just below it; length is adjustable at the screw on its end "
                        "(GS-TS p.6-17). Drawn for the rest pose (release up); its path is a gameplay_assumption. It "
                        "is one rigid object: when sweep.release is let down and lifted (raise_waiting frames 13-55) "
                        "its lower end does not follow the release's hanger pin (see the pivot's lower_end).")
    b.pivot(chain, pivot("rotary", "X", -15.0, 15.0, "deg", "hanging (table home, sweep up)", osm_p130,
                         note="Swings with the table drive's pivot bearing; no action (the table drive moves it, and "
                              "a rigid chain cannot follow the release's vertical travel). Angle range is a "
                              "gameplay_assumption.",
                         lower_end="follows sweep.release's hanger pin (the release's origin): the release moves "
                                   "down to -0.186 m in raise_waiting frames 13-21 and back by frame 55 while this "
                                   "object stays put, so Track 3 must hide it, or stretch it from its top bearing to "
                                   "that pin, while the release is off its rest pose"))

    # -- SM on the right, at the cam of sweep.crank.02 ----------------------------------------------------
    sm_x = (WHEEL_X[0] + WHEEL_X[1]) / 2               # the cam's plane
    sm_tip = D[0] + CAM_R + SWITCH_GAP                 # plunger tip, just off the lobe at home
    smc: Vec = (sm_x, sm_tip + SM_PLUNGER + 0.02, D[1])
    smg = switch_geo(smc, size=(0.02, 0.04, 0.05))
    smg.cylinder(0.004, SM_PLUNGER, "Y", (sm_x, sm_tip + SM_PLUNGER / 2, D[1]), segments=10)             # plunger at the cam
    smg.box_between((0.606, smc[1] + 0.008, D[1] + 0.025), (0.618, smc[1] + 0.02, top_z - 0.04))          # hanger to the motor rail
    b.part("sweep.switch_sm", smg, smc, asm, "switch_body", collision="box", source=R("sweep.switch_sm"),
           note="SM beside the sweep drive shaft on the right, hung from the drive frame's right motor rail; the cam on "
                "the right crank (sweep.crank.02) closes it with the sweep fully forward (OSM p.1-29; Figure 1-26 shows "
                "SM next to the cam at the sweep drive shaft). Its plunger is in the cam's plane, x 0.621. It is drawn "
                "extended, its tip 0.5 mm off the lobe's tip at home: the switch is one static object with no moving "
                "plunger, so the plunger's pressed travel is not modelled and the drawn gap is a drawing convention; "
                "whether SM is open or closed is Godot's state (GS-TS p.6-6, Table 6-2: open when not forward). It is "
                "not at the scout's x 0.80, y H-0.11, because the drive shaft and its cranks are inboard of the right "
                "guide tower here (gameplay_assumption).")

    # -- attenuator, its holder, switch G and the stop screw (left, outboard of the leg) -----------------
    S: YZ = (follow_dn[0], ax_z + ATTEN_LEN)           # top shaft, straight above the lowered follower pin
    half_w = FOLLOW_R + ATTEN_LASH + ATTEN_PRONG_W     # lever half width in the swing plane

    def follower(frame: float) -> YZ:
        return _rot(follow_dn, hinge, board_deg(frame) - L.sweep_up_deg)

    def atten_deg(frame: float) -> float:
        """The lever's angle from hanging straight down (+: lower end rearward) with the follower pin in its fork."""
        fpt = follower(frame)
        return math.degrees(math.atan2(fpt[0] - S[0], S[1] - fpt[1]))

    # the pin slides along the fork as the lever swings: the slot runs from above its highest place to the open end
    slot_top = min(math.dist(follower(1.0 + (DOWN_FRAME - 1.0) * i / 240), S) for i in range(241)) - FOLLOW_R - 0.006
    front_end = ATTEN_LEN + FOLLOW_R + 0.005           # the long front prong ends below the lowered pin
    rear_end = ATTEN_LEN - FOLLOW_R - 0.004            # the rear prong ends above it: the pin leaves rearward with the wagon
    a_up = atten_deg(1.0)
    ax0, ax1 = -ATT_X - ATTEN_T / 2, -ATT_X + ATTEN_T / 2
    Sw: Vec = (-ATT_X, S[0], S[1])
    lug: YZ = (S[0] - ATTEN_LUG, S[1])
    stud_x = (-(ATT_X - ATTEN_T / 2), -(SHOCK_X - 0.005))   # shock absorber stud, inboard of the lever
    atg = Geo()   # built hanging straight down (sweep down), then swung to the rest pose
    atg.ring(ATTEN_SHAFT_R + 0.0005, ATTEN_HUB_R, ATTEN_T, "X", Sw, segments=24)                          # hub on the top shaft
    atg.box_between((ax0, S[0] - half_w, S[1] - slot_top), (ax1, S[0] + half_w, S[1] - ATTEN_SHAFT_R - 0.004))  # stem
    atg.box_between((ax0, S[0] - half_w, S[1] - front_end), (ax1, S[0] - half_w + ATTEN_PRONG_W, S[1] - slot_top))
    atg.box_between((ax0, S[0] + half_w - ATTEN_PRONG_W, S[1] - rear_end), (ax1, S[0] + half_w, S[1] - slot_top))
    atg.box_between((ax0, lug[0] - 0.006, S[1] - 0.006), (ax1, S[0] - ATTEN_SHAFT_R - 0.004, S[1] + 0.006))  # shock absorber ear
    atg.cylinder(0.003, stud_x[1] - stud_x[0], "X", ((stud_x[0] + stud_x[1]) / 2, lug[0], lug[1]), segments=10)
    _rotate_geo_x(atg, Sw, a_up)
    atten = b.part("sweep.attenuator", atg, Sw, asm, "painted_steel", collision="trimesh", source=osm_p127,
                   note="Sweep attenuator (OSM p.1-27 Figure 1-24 item 7; p.2-6 Figure 2-4 item 4, both drawn as a fork; "
                        "PARTS p.11E, GS-X Sweep Attenuator Assembly): a forked lever on the top shaft of its holder at "
                        "the front left, with a long front prong and a shorter rear one. Its fork rides on the follower "
                        "pin of the left wagon leg (a stand-in for the wagon's front guide roller, see sweep.board), so "
                        "it swings rearward as the sweep is raised and hangs straight down with the sweep down, where "
                        "its stem meets the plunger of switch G (drawn 0.5 mm off, see sweep.switch_g) and its front "
                        "prong stands at the stop screw (OSM p.2-6; p.5-42 Figure 5-50; GS-TS p.6-17). The stud beside the hub is where the shock absorber's rod end attaches. It is "
                        f"much smaller than drawn (lever {front_end:.2f} m): in this model the board hinges on the "
                        "wagon's front roller axis, and the whole lever has to swing under the distributor frame's "
                        "front hanger. Sizes and x station are gameplay assumptions.")
    b.pivot(atten, pivot("rotary", "X", round(-a_up, 3), 0.0, "deg", "swung rearward: sweep raised, switch G open", osm_p127,
                         note="Rotates on the top shaft of its holder; the negative sense brings it down to vertical "
                              "(sweep down, G closed). Not free: its fork follows the follower pin on the wagon leg, so "
                              "the angle follows the board (keys on every frame). The swing follows from the follower "
                              "pin's place and the lever length (gameplay assumptions); OSM p.1-27 Figure 1-24 draws the "
                              "raised lever about 53 deg from vertical and p.2-6 Figure 2-4 draws it vertical when down "
                              "(figure estimates, for comparison).", driven_by="sweep.board"))
    atten_lower = [(f, atten_deg(f) - a_up) for f in lower_frames]
    atten_raise = [(f, atten_deg(f) - a_up) for f in raise_frames]
    atten_raise[-1] = (raise_frames[-1], 0.0)
    b.action(atten, "lower_guard", "rotation_euler", 0, atten_lower,
             description="Swings down to vertical with the dropping sweep (the shock absorber controls the drop) and "
                         "closes switch G when the sweep is fully down.", source=osm_p127,
             amplitude_note="derived: the fork stays on the follower pin on every frame of sweep.board__lower_guard "
                            "(the pin's place is a gameplay_assumption)")
    b.action(atten, "raise_waiting", "rotation_euler", 0, atten_lower + atten_raise,
             description="Down with the sweep (frames 1-13, as lower_guard), held, then swung back rearward by the "
                         "rising sweep (25-55).", source=osm_p127,
             amplitude_note="derived: the fork stays on the follower pin on every frame of sweep.board__raise_waiting")
    b.action(atten, "drop_sweep", "rotation_euler", 0, atten_lower,
             description="As lower_guard: swings down to vertical with the dropping sweep and meets switch G when the "
                         "sweep is fully down.", source=osm_p127,
             amplitude_note="derived: the fork stays on the follower pin on every frame of sweep.board__drop_sweep")

    plate_y = S[0] - half_w - ATTEN_STOP_GAP           # rear face of the front mounting plate
    frame_face = L.frame_x_c - FRAME_TUBE / 2          # the left side frame's inner face
    hz0, hz1 = ax_z, ax_z + 0.18                       # holder: under the distributor's hanger, above the wagon rail
    g_tip = S[0] - half_w - SWITCH_GAP                 # switch G's plunger tip, just off the lowered lever's front face
    g_len = 0.010
    gc: Vec = (-(HOLDER_SIDE_X[0] - 0.006), g_tip - g_len - 0.015, S[1] - G_DEPTH)
    gsg = switch_geo(gc, size=(0.012, 0.03, 0.036))    # against the side plate's inner face
    gsg.cylinder(0.003, g_len, "Y", (-ATT_X, g_tip - g_len / 2, gc[2]), segments=10)                      # plunger
    g_sw = b.part("sweep.switch_g", gsg, gc, asm, "switch_body", collision="box", source=R("sweep.switch_g"),
                  note="Switch G in the attenuator holder at the front left; the attenuator actuates it when the sweep is "
                       "all the way down (OSM p.1-27; p.2-6 Figure 2-4 Attenuator Down, Closing G Switch). Open with the "
                       "sweep up, closed with it down (GS-TS p.6-6, Table 6-2). Its plunger points rearward at the "
                       "lever's stem. Figures 2-4 and 5-50 show it pressed by the lowered attenuator with free play "
                       "left (p.5-42 Figure 5-50 item 6, 'plunger free play with switch closed'); here the switch is one "
                       "static object with no moving plunger, so the plunger is drawn extended with its tip 0.5 mm off "
                       "the lowered lever (a drawing convention) and whether G is open or closed is Godot's state. Its "
                       "extra mesh is the holder: the front mounting plate (OSM p.5-42 Figure 5-50) out to the left "
                       "side frame, where a tab carries it on the frame's middle rail, a side plate with the top shaft, "
                       "and the shock absorber's body on its lower pin (OSM p.1-27 Figure 1-24 item 1; PARTS p.11E). The "
                       "shock absorber's rod to the stud on the lever is not modelled. Sizes and places are gameplay "
                       "assumptions.")
    q: YZ = (S[0] - SHOCK_PIN[0], S[1] - SHOCK_PIN[1])  # shock absorber's lower pin
    q_len = math.dist(q, lug)
    q_top: YZ = (q[0] + (lug[0] - q[0]) * SHOCK_BODY / q_len, q[1] + (lug[1] - q[1]) * SHOCK_BODY / q_len)
    hold = Geo()
    hold.box_between((-frame_face, plate_y - 0.006, hz0), (-HOLDER_PLATE_X0, plate_y, hz1))               # front mounting plate
    # mounting tab on the plate's outboard end, flat against the inner face of the side frame's middle rail
    # (frame.py: square tube at distributor_z - 0.05) and 0.05 mm into it, so that the holder is carried by the
    # rail over a 46 x 40 mm face rather than by the plate's 6 mm end face (gameplay_assumption)
    rail_zc = L.distributor_z - 0.05
    hold.box_between((-(frame_face + 0.00005), plate_y - 0.006, rail_zc - FRAME_TUBE / 2),
                     (-(frame_face - 0.004), plate_y + 0.040, rail_zc + FRAME_TUBE / 2))
    hold.box_between((-HOLDER_SIDE_X[1], plate_y, ax_z + 0.05), (-HOLDER_SIDE_X[0], S[0] + 0.010, hz1))   # side plate
    shaft_x = (-HOLDER_SIDE_X[0], -(ATT_X - ATTEN_T / 2 - 0.002))
    hold.cylinder(ATTEN_SHAFT_R, shaft_x[1] - shaft_x[0], "X", ((shaft_x[0] + shaft_x[1]) / 2, S[0], S[1]), segments=12)  # top shaft
    pin_x = (-HOLDER_SIDE_X[0], -(SHOCK_X - 0.005))
    hold.cylinder(0.003, pin_x[1] - pin_x[0], "X", ((pin_x[0] + pin_x[1]) / 2, q[0], q[1]), segments=10)  # shock absorber's lower pin
    hold.rod(_xyz(-SHOCK_X, q), _xyz(-SHOCK_X, q_top), 0.0045)                                           # shock absorber body
    b.extra_mesh(g_sw, 1, hold, "painted_steel")

    ss_z = S[1] - ATTEN_STOP_ARM
    ss_y = (plate_y - 0.018, S[0] - half_w - SWITCH_GAP)   # from in front of the plate to the lowered lever's front prong
    ssg = Geo().cylinder(0.004, ss_y[1] - ss_y[0], "Y", (-ATT_X, (ss_y[0] + ss_y[1]) / 2, ss_z), segments=12)
    for y in (plate_y - 0.009, plate_y + 0.003):
        ssg.cylinder(0.007, 0.006, "Y", (-ATT_X, y, ss_z), segments=6)                                   # lock nuts
    b.part("sweep.attenuator_stop_screw", ssg, (-ATT_X, plate_y - 0.003, ss_z), asm, "machined_steel", collision="box",
           source=R("sweep.attenuator_stop_screw"),
           note="Stop screw with hex nuts through the holder's front mounting plate; the lowered attenuator's long "
                "prong stands at its tip, 85 mm +- 1 mm from the plate (OSM p.5-42 Figure 5-50, printed; p.2-6 Figure "
                "2-4 'adjustable screw'). 'Adjust stop screw' (GS-TS p.6-17). Its height on the plate is a figure "
                "estimate.")

    ctx.notes.append(f"sweep: pivot {P}, drive {D}, link {lk.link:.3f} m, lever radius {lk.rocker:.3f} m, swing "
                     f"{lk.swing:.1f} deg, travel {travel:.3f} m, board hinge y {ax_y:.3f} z {ax_z:.3f}")
