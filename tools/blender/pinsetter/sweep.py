"""The sweep (all 17 ``sweep.*`` registry components).

What the manuals say (OSM 47-902735-000 p.1-27 to 1-31, read for this module; GS-TS Section 6 via
``MOTIONS``): the sweep wagon is held up by the sweep release assembly ("waiting for a ball"). On a
ball or SET/RESET the release solenoid pulls the swing lever rearward, the tipper rotates and the
sweep drops to the guarding position; the attenuator controls the drop and actuates switch G when it
is fully down (p.1-27). The sweep motor then turns the sweep drive so that the sweep crank arms drive
the sweep rearward, then forward; a cam on the right crank arm closes SM and the motor's internal
brake stops the sweep exactly at the fully forward position (p.1-29). Near the end of the cycle the
table motor, turning clockwise, lifts the release (pick-up chain and pivot link) so its tipper raises
the sweep with the table (p.1-30). The middle pulley is turned by hand to move the sweep forward
(GS-TS p.6-17).

Hierarchy. ``sweep.assembly`` is a static empty; its ``sweep.assembly__pivot`` carriage does the
wagon's travel along Y on the side-frame guide rails (frame.py). Riding on the carriage:
``sweep.wagon`` (the rail-level wagon frame, its axles and the pusher rods) with its guide rollers,
and ``sweep.board``, which swings about the wagon's top front roller axis. The board object carries
the two wagon legs as well as the plank: legs and board swing up and down as one, and a rotary part
holds only what moves with it, so the rail-level frame stays on ``sweep.wagon``. Fixed to the frame
(children of the static empty): the pendulum (``sweep.shaft`` tube and its sibling ``sweep.arms``,
same joint and identical keys), ``sweep.crank_links`` on the shaft, the motor and drive, the
release and its chain, SM, G and the attenuator stop screw.

Kinematics. The sweep is a crank-rocker: the crank on the sweep drive shaft (``L.sweep_drive``,
radius ``L.sweep_crank_r``) drives the flat connecting links, which swing the pendulum about
``L.sweep_pivot`` through a crank lever on each arm; pusher rods carry the arm ends' motion to the
wagon. The rearward swing comes from ``L.sweep_travel`` (arm-end travel); the lever radius and link
length are solved so that home is the stretched dead point (crank in line with the link, arms
``L.sweep_arm_home_deg`` forward of vertical) and the rear extreme is the folded one. One crank revolution is sampled into LINEAR keys for the arms, shaft, links and the
carriage, so they stay matched frame by frame. Positions are figure estimates (OSM Fig 4-3 via the
Track 2 scout) or gameplay assumptions, as commented; x stations are gameplay assumptions chosen to
clear the frame, table, tower, switch cluster and distributor modules.
"""

from __future__ import annotations

import math
from typing import Any, Sequence

import bmesh
from mathutils import Matrix

from bslib.build import Geo
from pinsetter.common import MOTIONS, OSM, Ctx, Vec, doc, pivot, pulley_geo, ref, solenoid_geo, switch_geo

YZ = tuple[float, float]

# -- x stations, |x| (gameplay_assumption: fitted between the distributor side members at 0.565-0.595,
#    the frame's motor rails at 0.576-0.616, the right guide tower at 0.665, the left tower posts at 0.685
#    and the wagon rails at 0.7186-0.7486; crank disc 0.6175-0.6275, links 0.6295-0.6395, arms 0.6425-0.6615) --
LEG_X = 0.600        # wagon legs (swing with the board)
DISC_X = 0.6225      # crank discs on the sweep drive shaft (outboard of the frame's motor rails, 0.576-0.616)
LINK_X = 0.6345      # flat connecting links (sweep.crank_links)
TUBE_END_X = 0.715   # right end of the pivot tube, inboard of the table crank (see build)
HANGER_Z = 1.72      # underside of the right bearing hanger: above the table crank's swept disc (top ~1.71 here)
ARM_X = 0.652        # sweep arms and their crank levers (inboard of the right guide tower, 0.665)
ROD_X = 0.676        # pusher rods
MEMBER_X = (0.685, 0.705)  # wagon side members
CHAIN_X = -0.680     # pick-up chain and sweep release, left side (OSM p.1-30 figures are left-side views)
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
TIPPER_ARM = 0.215   # tipper roller on the left leg, this far below the roller axis (down pose)
ROD_LEN = 0.30       # pusher rod (long enough for the arm end's rise at the rear extreme)
ROD_PIN_Z = 0.62     # pusher rod pin on the wagon (mid-height of the arm end's path)
DISC_R = 0.195       # crank disc (left: the large chain sprocket the crank is fixed to; right: crank)
CAM_R = 0.215        # SM cam lobe tip radius
LEVER_DEG = 118.0    # crank lever on the pendulum, forward of straight down: keeps the links and lever forward of
                     # the table drive, switch A and the switch cluster over the whole cycle (gameplay_assumption)
N_SAMPLES = 30       # crank samples per revolution (keys every 2 frames)
CYCLE_FRAMES = 60
RELEASE_DEG = -15.0  # release swing that takes the tipper out from under the tipper roller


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


def _loop_tube(g: Geo, x: float, circles: Sequence[tuple[YZ, float]], radius: float) -> None:
    path = _hull_loop(circles)
    pts = [_xyz(x, p) for p in path]
    g.polyline_tube(pts + [pts[0]], radius, segments=6)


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
    osm_p129 = doc(OSM, "1-29", "Section 1 Operations, Sweep Wagon (sweep driven rearward then forward), Figure 1-26")
    osm_p130 = doc(OSM, "1-30", "Section 1 Operations, raising the sweep, Figure 1-27")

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

    # -- sweep.wagon: rail-level frame, axles and pusher rods (rides the carriage) --------------------
    wg = Geo()
    mz0, mz1 = ax_z - 0.015, ax_z + 0.02
    for s in (-1.0, 1.0):
        x0, x1 = sorted((s * MEMBER_X[0], s * MEMBER_X[1]))
        wg.box_between((x0, ax_y - 0.035, mz0), (x1, ax_y + ROLL_SPREAD + 0.025, mz1))
        lo, hi = sorted((s * (LEG_X - LEG_W / 2), s * (rail_x - ROLL_W / 2)))
        wg.cylinder(0.008, hi - lo, "X", ((lo + hi) / 2, ax_y, ax_z), segments=12)          # front axle (board hinge)
        lo, hi = sorted((s * MEMBER_X[1], s * (rail_x - ROLL_W / 2)))
        wg.cylinder(0.008, hi - lo, "X", ((lo + hi) / 2, ax_y + ROLL_SPREAD, ax_z), segments=12)  # rear axle
        hx = s * (rail_x - 0.015 - HROLL_R)
        wg.cylinder(0.005, mz0 - (rail_top - 0.001), "Z", (hx, ax_y + 0.06, (mz0 + rail_top - 0.001) / 2), segments=10)
        bx0, bx1 = sorted((s * MEMBER_X[0], s * (MEMBER_X[0] + 0.012)))
        wg.box_between((bx0, w0_y - 0.012, min(ROD_PIN_Z - 0.012, mz0)), (bx1, w0_y + 0.012, max(ROD_PIN_Z + 0.012, mz1)))  # pusher rod bracket
        px0, px1 = sorted((s * (ROD_X - 0.005), s * (MEMBER_X[0] + 0.012)))
        wg.cylinder(0.006, px1 - px0, "X", ((px0 + px1) / 2, w0_y, ROD_PIN_Z), segments=12)
        # pusher rod (PARTS 4E idx 5/6 per the scout; no registry ID): shown at home, rigid on the wagon
        rx = s * ROD_X
        wg.rod((rx, lk.E0[0], lk.E0[1]), (rx, w0_y, ROD_PIN_Z), 0.007)
        wg.cylinder(0.014, 0.01, "X", (rx, lk.E0[0], lk.E0[1]), segments=16)
        wg.cylinder(0.014, 0.01, "X", (rx, w0_y, ROD_PIN_Z), segments=16)
    wagon = b.part("sweep.wagon", wg, AX, car, "painted_steel", collision="trimesh", source=R("sweep.wagon"),
                   note="Rail-level wagon frame: a side member inside each side frame carrying the axles and the pusher "
                        "rods to the arm ends (OSM Fig 1-25). Its legs swing with sweep.board. The pusher rods have no "
                        "registry ID, so they are rigid here at their home angle: the carriage keys follow pinned-rod "
                        "kinematics, but the arm end dips up to 0.18 m below the rigid rod's front eye in mid-swing (the "
                        "rods' tilt needs a registry ID or a Track 3 look-at; manual modelling item). "
                        "Sizes are gameplay assumptions.")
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
    tip_c = (-LEG_X - LEG_W / 2 - 0.011, ax_y, ax_z - TIPPER_ARM)
    bg.cylinder(0.006, 0.012, "X", (-LEG_X - LEG_W / 2 - 0.004, ax_y, ax_z - TIPPER_ARM), segments=10)
    bg.cylinder(0.015, 0.016, "X", tip_c, segments=16)                                  # tipper roller, left leg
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
                        "adapters clear lane.gutter_adapter_block by the 5 mm of OSM p.5-47. The tipper roller on the left "
                        "leg rests on the release's tipper.")
    b.extra_mesh(board, 1, bumpers, "rubber")
    b.pivot(board, pivot("rotary", "X", 0.0, L.sweep_up_deg, "deg", "up, waiting for a ball (switch G open)",
                         M["sweep.raise_waiting"],
                         note="+X lowers the board to the guard position (switch G closed, GS-TS p.6-11). The swing angle is "
                              "a figure estimate."))
    b.action(board, "lower_guard", "rotation_euler", 0, [(1.0, 0.0), (13.0, L.sweep_up_deg)],
             description="Released: the sweep drops to the guarding position, speed controlled by the attenuator.",
             source=M["sweep.lower_guard"])
    # Every action must start at the rest pose: the exporter evaluates the stashed NLA strips at frame 1, so an
    # action that began in the guard position would export the board down. The raise is frames 25-55.
    b.action(board, "raise_waiting", "rotation_euler", 0,
             [(1.0, 0.0), (13.0, L.sweep_up_deg), (25.0, L.sweep_up_deg), (55.0, 0.0)],
             description="Down to guard (frames 1-13, as lower_guard), held, then the release's tipper lifts the sweep back "
                         "up with the table (frames 25-55; table motor clockwise, OSM p.1-30).",
             source=M["sweep.raise_waiting"])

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
        bx0, bx1 = sorted((s * (ARM_X - ARM_R), s * (ROD_X - 0.005)))
        ag.cylinder(0.014, bx1 - bx0, "X", ((bx0 + bx1) / 2, lk.E0[0], lk.E0[1]), segments=16)  # arm-end bushing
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

    # -- sweep.crank_links: the flat connecting links (child of the shaft) ---------------------------
    S0w = lk.S0
    lg = Geo()
    for s in (-1.0, 1.0):
        x = s * LINK_X
        _bar(lg, x, lk.C0, S0w, 0.014, 0.005)
        lg.cylinder(0.022, 0.01, "X", _xyz(x, lk.C0), segments=16)
        lg.cylinder(0.02, 0.01, "X", _xyz(x, S0w), segments=16)
        px0, px1 = sorted((s * (DISC_X + 0.0055), s * (LINK_X + 0.005)))
        lg.cylinder(0.01, px1 - px0, "X", ((px0 + px1) / 2, lk.C0[0], lk.C0[1]), segments=12)  # crank pin
    links = b.part("sweep.crank_links", lg, _xyz(0.0, S0w), shaft, "machined_steel", collision="trimesh",
                   source=R("sweep.crank_links"),
                   note=f"Flat connecting links from the crank pins (radius {L.sweep_crank_r:.2f} m) to the crank levers on the "
                        f"arms; length {lk.link:.3f} m and lever radius {lk.rocker:.3f} m are solved so home is the stretched "
                        "dead point (gameplay_assumption: the lever points up and forward of the pivot so the linkage clears "
                        "the table drive, switch A and the switch cluster; this puts the lever joint at z ~1.78, not on a "
                        "stub below the pivot at z ~1.33 as the Track 2 scout estimated). The links run at |x| 0.630-0.640, "
                        "inboard of the scout's |x| ~0.80, between the crank discs and the arms (gameplay_assumption). Both "
                        "must be tight (GS-TS p.6-10). The crank pin rides on the link.")
    link_keys = [(f, s[2]) for f, s in zip(frames, samples)]
    b.pivot(links, pivot("rotary", "X", round(min(k[1] for k in link_keys), 3), round(max(k[1] for k in link_keys), 3), "deg",
                         "home: in line with the crank (sweep forward)", osm_p129,
                         note="Rotation relative to the sweep shaft about the lever joint; the crank turns clockwise seen from "
                              "the left (OSM p.1-29; the viewpoint is a gameplay_assumption)."))
    b.action(links, "sweep_once", "rotation_euler", 0, link_keys,
             description="Coupler motion of the crank-rocker while the crank turns one revolution.", source=osm_p129)

    # -- motor, drive and the static drive hardware --------------------------------------------------
    mc = L.sweep_motor
    mr, ml = 0.06, 0.18
    mg = Geo().cylinder(mr, ml, "X", mc, segments=32)
    mg.cylinder(mr * 0.8, 0.02, "X", (mc[0] - ml / 2 - 0.01, mc[1], mc[2]), segments=32)
    mg.box((0.06, 0.05, 0.035), (mc[0] + 0.02, mc[1], mc[2] + mr + 0.015))            # terminal box
    mp_x = -0.85  # V-belt plane outboard of the left frame, where the middle pulley can be gripped (figure estimate)
    mg.cylinder(0.008, mc[0] - ml / 2 - mp_x + 0.01, "X", ((mc[0] - ml / 2 + mp_x - 0.01) / 2, mc[1], mc[2]), segments=12)
    mg.merge(pulley_geo((mp_x, mc[1], mc[2]), 0.03, 0.02, "X"))                          # motor pulley
    motor = b.part("sweep.motor", mg, mc, asm, "motor_housing", collision="convex", source=R("sweep.motor"),
                   note="1/4 HP sweep motor with internal brake, the centre motor of the three on the left drive frame "
                        "(OSM p.1-32, Drive Frame; Figure 1-29 p.1-33). Place is L.sweep_motor (figure estimate). Its extra meshes are the static drive: mount plate, gear box, the sweep drive shaft "
                        "(no registry ID) with its crank discs and SM cam, the drive chain and the bearing supports.")
    brk = (mc[0] + ml / 2 + 0.0125, mc[1], mc[2])
    b.part("sweep.motor_brake", Geo().cylinder(0.05, 0.025, "X", brk, segments=24), brk, motor, "motor_housing",
           collision="convex", source=R("sweep.motor_brake"),
           note="The motor's internal brake (it stops the sweep at the forward position, GS-TS p.6-11), shown as the end "
                "cap opposite the drive end: its place is a gameplay_assumption.")

    mp: Vec = (mp_x, H - 0.04, 1.41)   # middle (sweep) pulley on the gear train's pinion shaft (figure estimate, OSM Fig 4-3 via the scout)
    mp_r = 0.08
    gb_x = (-0.735, -0.69)             # sweep gear box inside the left frame (gameplay_assumption)
    out_c: YZ = (H - 0.62, 1.22)       # gear box output sprocket, forward of the arms' swing (gameplay_assumption)
    st = Geo()  # painted brackets and housings
    st.box_between((mc[0] - 0.08, mc[1] - 0.07, top_z), (mc[0] + 0.08, mc[1] + 0.07, mc[2] - mr + 0.002))  # mount plate
    st.box_between((gb_x[0], out_c[0] - 0.05, out_c[1] - 0.05), (gb_x[1], mp[1] + 0.04, mp[2] + 0.05))     # gear box
    st.box_between((-L.frame_x_c, H - 0.35, mp[2] + 0.05), (gb_x[1], H - 0.25, top_z - 0.04))              # gear box hanger
    for s in (-1.0, 1.0):
        hx0, hx1 = sorted((s * 0.575, s * 0.59))
        st.box_between((hx0, D[0] - 0.03, D[1] - 0.03), (hx1, D[0] + 0.03, top_z - 0.04))                   # drive shaft hanger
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
    dv = Geo()  # machined drive parts (static: the drive shaft has no registry ID to animate)
    dv.cylinder(0.02, 2 * (DISC_X + 0.005), "X", _xyz(0.0, D), segments=20)                                # sweep drive shaft
    for s in (-1.0, 1.0):
        dv.cylinder(DISC_R, 0.01, "X", _xyz(s * DISC_X, D), segments=40)                                  # crank discs
        dv.ring(0.025, 0.04, 0.03, "X", (s * L.frame_x_c, P[0], P[1]), segments=24)                         # pivot bearings
    dv.cylinder(0.035, 0.006, "X", (DISC_X - 0.008, D[0], D[1]), segments=20)                               # SM cam hub
    dv.box_between((DISC_X - 0.011, D[0], D[1] - 0.012), (DISC_X - 0.005, D[0] + CAM_R, D[1] + 0.012))      # SM cam lobe
    dv.cylinder(0.04, 0.012, "X", _xyz(-DISC_X, out_c), segments=24)                                        # output sprocket
    dv.cylinder(0.012, abs(gb_x[1]) - DISC_X + 0.006, "X", ((gb_x[1] - DISC_X - 0.006) / 2, out_c[0], out_c[1]), segments=12)
    _loop_tube(dv, -DISC_X, [(D, DISC_R + 0.004), (out_c, 0.044)], 0.005)                                  # drive chain
    b.extra_mesh(motor, 2, dv, "machined_steel")

    mpg = pulley_geo(mp, mp_r, 0.025, "X")
    mpg.cylinder(0.012, gb_x[0] - mp_x, "X", ((mp_x + gb_x[0]) / 2, mp[1], mp[2]), segments=12)              # pinion shaft
    mpul = b.part("sweep.middle_pulley", mpg, mp, asm, "machined_steel", collision="convex", source=R("sweep.middle_pulley"),
                  note="Large V-belt pulley of the sweep gear train, outboard of the left frame (place and size are "
                       "gameplay assumptions). Turn it by hand to move the sweep forward (GS-TS p.6-17).")
    b.pivot(mpul, pivot("rotary", "X", 0.0, 360.0, "deg", "sweep forward", M["sweep.middle_pulley"],
                        note="Gear ratio to the crank is not printed: one turn of the action is a gameplay_assumption."))
    b.action(mpul, "turn_by_hand", "rotation_euler", 0, [(1.0, 0.0), (61.0, 360.0)],
             description="Turned by hand to move the sweep manually (to fully forward, GS-TS p.6-17).",
             source=M["sweep.middle_pulley"])
    belt = Geo()
    _loop_tube(belt, mp_x, [((mp[1], mp[2]), mp_r + 0.004), ((mc[1], mc[2]), 0.034)], 0.0045)
    bel = b.part("sweep.drive_belt", belt, mp, asm, "belt_rubber", collision="convex", source=R("sweep.drive_belt"),
                 note="V-belt from the motor pulley to the middle pulley (path from the two pulleys; sizes are gameplay "
                      "assumptions).")
    b.pivot(bel, pivot("rotary", "X", 0.0, 360.0, "deg", "home", R("sweep.drive_belt"),
                       note="A loop: it circulates with the pulleys. No action (a rigid rotation would be faked); Track 3 "
                            "scrolls it."))

    # -- release, its solenoid and the pick-up chain (left) -------------------------------------------
    rh: Vec = (CHAIN_X, H - 0.78, 0.86)  # chain end / hanger at the top of the release (figure estimate: front left)
    tip_up = _rot((ax_y, ax_z - TIPPER_ARM), (ax_y, ax_z), -L.sweep_up_deg)   # tipper roller, board up
    rel = Geo()
    rel.box_between((CHAIN_X - 0.012, rh[1] - 0.02, tip_up[1] - 0.04), (CHAIN_X + 0.012, rh[1] + 0.04, rh[2]))  # body
    rel.box_between((CHAIN_X - 0.012, tip_up[0] - 0.02, tip_up[1] - 0.04),
                    (-LEG_X - LEG_W / 2 - 0.003, tip_up[0] + 0.02, tip_up[1] - 0.015))                        # tipper
    rel.cylinder(0.012, 0.03, "X", rh, segments=12)
    release = b.part("sweep.release", rel, rh, asm, "painted_steel", collision="convex", source=R("sweep.release"),
                     note="Sweep release assembly (release lever, swing lever, tipper, solenoid: OSM p.1-27 Figure 1-24; "
                          "the tipper is on the release arm, p.1-30) hanging from the pick-up chain at the front left. Its "
                          "tipper is under the tipper roller on the left leg and holds the sweep up. It sits at H-0.78, "
                          "about 0.4 m forward of the Track 2 scout's H-0.37, which corresponds to the board-down pose: in the "
                          "rest pose the board is up, so the tipper roller is forward of the hinge and the release must be "
                          "under it. Shape is a gameplay assumption.")
    b.pivot(release, pivot("rotary", "X", RELEASE_DEG, 0.0, "deg", "holding the sweep up (tipper under the roller)",
                           M["sweep.release"],
                           note="The solenoid pulls the swing lever rearward and the tipper rotates out from under the "
                                "roller (OSM p.1-27); the tipper has no registry ID, so the release swings as one. Angle: "
                                "gameplay_assumption."))
    b.action(release, "drop_sweep", "rotation_euler", 0, [(1.0, 0.0), (5.0, RELEASE_DEG), (25.0, RELEASE_DEG), (31.0, 0.0)],
             description="The tipper swings out from under the tipper roller so the sweep drops, then returns.",
             source=M["sweep.release"])
    sc = (CHAIN_X, H - 0.725, 0.80)
    sol = b.part("sweep.release_solenoid", solenoid_geo(sc, "Y", 0.015, 0.05), sc, release, "solenoid_coil",
                 collision="convex", source=R("sweep.release_solenoid"),
                 note="On the upper rear of the release; its plunger pulls the swing lever rearward (OSM p.1-27). It is "
                      "about 0.4 m forward of the scout's estimate because it rides the release (see sweep.release).")
    b.pivot(sol, pivot("linear", "Y", 0.0, 0.01, "m", "de-energised (sweep held up)", osm_p127,
                       note="Plunger stroke is a gameplay_assumption."))

    ct: Vec = (CHAIN_X, cm_y, 1.27)  # top bearing, just under table.py's table reducer housing (gameplay_assumption)
    chg = Geo().polyline_tube([ct, rh], 0.006, 6)
    chg.box((0.02, 0.03, 0.03), ct)
    chain = b.part("sweep.pickup_chain", chg, ct, asm, "machined_steel", collision="convex", source=R("sweep.pickup_chain"),
                   note="Release (lift) chain from the pivot bearing on the table drive down to the top of the sweep "
                        "release (OSM p.1-30). The table gear is inside table.py's reducer housing, so the chain ends at its "
                        "top bearing just below it; length is adjustable at the screw on its end (GS-TS p.6-17). It reaches "
                        "further forward than the scout's estimate because the release sits under the raised board's "
                        "tipper roller (see sweep.release).")
    b.pivot(chain, pivot("rotary", "X", -15.0, 15.0, "deg", "hanging (table home, sweep up)", osm_p130,
                         note="Swings with the table drive's pivot bearing; no action (the table drive moves it). Angle "
                              "range is a gameplay_assumption."))

    # -- switches, attenuator holder and stop screw ---------------------------------------------------
    smc = (DISC_X - 0.0125, D[0] + CAM_R + 0.025, D[1])
    smg = switch_geo(smc, size=(0.02, 0.04, 0.05))
    smg.cylinder(0.004, 0.007, "Y", (smc[0], D[0] + CAM_R + 0.0035, D[1]), segments=10)                   # plunger on the cam
    smg.box_between((smc[0] - 0.006, smc[1] + 0.008, D[1] + 0.025), (smc[0] + 0.006, smc[1] + 0.02, top_z - 0.04))
    b.part("sweep.switch_sm", smg, smc, asm, "switch_body", collision="box", source=R("sweep.switch_sm"),
           note="SM beside the sweep drive shaft on the right, hung from the drive frame's right motor rail; the cam on "
                "the right crank closes it with the sweep fully forward (OSM p.1-29; Figure 1-26 shows SM next to the cam "
                "at the sweep drive shaft). It is at the crank-disc station x 0.61, at the cam tip, not at the scout's "
                "x 0.80, y H-0.11, because the drive shaft and its cranks are inboard of the right guide tower here "
                "(gameplay_assumption).")

    hbx = (-L.frame_x_in + 0.008, -0.70)  # attenuator holder box, front left (gameplay_assumption)
    hy = (H - 0.84, H - 0.745)
    gc = ((hbx[0] + hbx[1]) / 2, H - 0.77, 0.985)
    g_sw = b.part("sweep.switch_g", switch_geo(gc, size=(0.03, 0.04, 0.05)), gc, asm, "switch_body", collision="box",
                  source=R("sweep.switch_g"),
                  note="Switch G in the attenuator holder at the front left; the attenuator actuates it when the sweep is "
                       "fully down (OSM p.1-27). Open with the sweep up, closed with it down (GS-TS p.6-6, Table 6-2).")
    hold = Geo()
    hold.box_between((hbx[0], hy[0], 0.64), (hbx[1], hy[0] + 0.006, 1.03))          # front mounting plate
    hold.box_between((hbx[0], hy[0], 0.64), (hbx[0] + 0.006, hy[1], 1.03))          # side plates
    hold.box_between((hbx[1] - 0.006, hy[0], 0.64), (hbx[1], hy[1], 1.03))
    hold.box_between((hbx[0], hy[0], 1.024), (hbx[1], hy[1], 1.03))                 # top
    hold.box_between((-L.frame_x_in - 0.0005, hy[0] + 0.02, 0.9), (hbx[0], hy[0] + 0.06, 0.95))  # to the side frame
    ac = ((hbx[0] + hbx[1]) / 2, H - 0.79)
    hold.cylinder(0.018, 0.2, "Z", (ac[0], ac[1], 0.84), segments=16)             # attenuator shock absorber
    hold.cylinder(0.006, hbx[1] - hbx[0] - 0.012, "X", (ac[0], ac[1], 0.96), segments=10)  # top shaft
    hold.box_between((ac[0] - 0.006, H - 0.765, 0.66), (ac[0] + 0.006, H - 0.745, 0.80))  # lower leg
    b.extra_mesh(g_sw, 1, hold, "painted_steel")
    ss = (ac[0], H - 0.80, 0.68)
    ssg = Geo().cylinder(0.005, 0.09, "Y", (ss[0], hy[0] + 0.015, ss[2]), segments=12)
    for y in (hy[0] - 0.008, hy[0] + 0.014):
        ssg.cylinder(0.009, 0.006, "Y", (ss[0], y, ss[2]), segments=6)             # lock nuts
    b.part("sweep.attenuator_stop_screw", ssg, (ss[0], hy[0], ss[2]), asm, "machined_steel", collision="box",
           source=R("sweep.attenuator_stop_screw"),
           note="Stop screw with hex nuts through the front mounting plate, by switch G and the attenuator (OSM "
                "p.5-42, Figure 5-50); 'Adjust stop screw' (GS-TS p.6-17). Its place on the plate is a gameplay_assumption.")

    ctx.notes.append(f"sweep: pivot {P}, drive {D}, link {lk.link:.3f} m, lever radius {lk.rocker:.3f} m, swing "
                     f"{lk.swing:.1f} deg, travel {travel:.3f} m, board hinge y {ax_y:.3f} z {ax_z:.3f}")
