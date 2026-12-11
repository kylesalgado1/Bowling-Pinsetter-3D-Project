"""The right-hand guide tower (10 registry components).

OSM p.1-35 (Figure 1-32): the right-hand guide tower is bolted to the drive frame, with the sprocket
the table lift chain rides on at its top, the "OOR" switch on the beam and the TS-2 switch near the
sprocket. OSM p.2-9 (Figure 2-7): the out-of-range cam is on the right-hand table tube and passes the
OOR switch's lever as the table lowers. OSM p.2-14 (Figure 2-12): the TS-2 switch sits by an actuator
lever on the sprocket shaft; a tension spring on the lever holds it until a jam overpowers it.

What turns with what. These are figure estimates read from PARTS p.41G, the exploded view that the
p.40G index names; no text states them:

- ``tower.sprocket`` (item 17) idles on a stub of the sprocket shaft (item 13), behind a 17 mm
  retaining ring. The lift chain turns it as the table moves: stroke / chain radius,
  counter-clockwise seen from the left while the table lowers, because the chain comes from the
  crank, over the top of the sprocket and down to the tube (OSM Figure 1-32).
- ``tower.ts2_lever`` (item 11) is keyed (item 15) to the sprocket shaft's journal, which turns in
  the beam's boss between two bearings (item 22). The drawing shows the shaft as a journal, an arm
  plate and a stub set off from the journal, so the chain's load on the stub turns shaft and lever
  against the tension spring (OSM p.2-14: more torque makes sprocket and shaft overpower the
  spring). Journal, plate and stub are in the lever's mesh, and the sprocket rides the stub when the
  lever swings.
- ``tower.chain_gear`` (item 37) is keyed (item 39) to ``tower.cross_shaft`` (item 35; PARTS p.25F
  item 26 draws the same shaft long, with a break and a key at each end). Gear and shaft share one
  axis, one ratio and the same keys. They are turned by a second chain (item 34) that runs in a loop
  down to a lower chain gear (PARTS p.25F item 17) and is fastened to the table tube. That chain and
  the lower gear have no registry IDs: they are static parts of ``tower.assembly``.
- ``tower.oor_lever`` is the leaf on the OOR switch (OSM Figure 2-7 draws it with one bend). It
  hinges on the switch body and the cam pushes it aside; its action keys are computed from the two
  outlines. What returns it is not drawn (gameplay_assumption).

Hierarchy follows the registry: ``tower.assembly`` (static guide beam) under ``pinsetter.assembly``;
``tower.sprocket``, ``tower.ts2_lever``, ``tower.chain_gear``, ``tower.cross_shaft``,
``tower.switch_oor`` and ``tower.switch_ts2`` under the tower; ``tower.oor_lever`` and
``tower.oor_cam`` under the OOR switch and ``tower.ts2_spring`` under the TS-2 switch.

Contract conflict: physically the OOR cam is clamped to the moving right-hand table tube (OSM
Figure 2-7 item 1), but the registry parents it to ``tower.switch_oor``. The registry parent is kept;
the cam carries its own linear pivot and the table's lowering actions (same keys as
``table.assembly__lower_to_*``), so it tracks the table tube.

Departures (each also stated in the object's note):

- Sprocket place. OSM Figures 1-16, 1-32 and 5-32 (one drawing) put the sprocket at the beam's
  front top corner, one chain radius ahead of the table tube's centre line, so the lift chain's rear
  run drops into the top of the tube. ``table.lowering_chain`` (table.py) is a square-cornered path
  whose runs pass 50 mm from a centre over the tube, in the crank plane 35 mm outboard of it; the
  sprocket sits inside it on that centre, touching nothing, and stays there until table.py and
  tower.py move together (``FIG_*`` constants hold the figure's place).
- OOR cam, switch and leaf. OSM Figure 2-7 (drawn looking along the lane) and PARTS p.25F put the cam
  at the tube's top with the switch beside it across the lane, and Figure 1-16 puts the switch behind
  the tube. Here the cam is on the tube's front face and the leaf swings along the lane about X: the
  tube leaves 13 mm to the web on one side and the crank plane is on the other.
- TS-2 switch mount. PARTS p.41G and OSM Figures 1-16, 1-32 and 2-12 draw it on the drive frame's
  top rail where the lever passes; the modelled lever crosses no frame member, so the switch hangs
  from the web.
- TS-2 spring. It must stretch while the lever swings; the builder has no stretch channel, so it has
  no action and its pivot record says how to stretch it.
- Cross shaft height. It runs under the drive frame's motor rails. PARTS p.41G and OSM Figure 2-12
  put its bearing housing in the beam's head box, level with the sprocket shaft, and OSM Figure 1-32
  draws the chain gear about one sprocket diameter below the sprocket; both lines cross
  ``table.motor`` on the left drive frame (table.py, layout.py). The left-hand tower is two plain
  posts in the frame mesh (frame.py), so the shaft ends in a bearing block on the rear post and its
  left chain gear has no chain.
- Static chains. The lift chain and the second chain do not follow the wheels they turn.
- Short stroke. The real lift chain keeps running over the sprocket after the table has stopped on
  the stroke limiter, its slack taken up by a counterweight in the right-hand table tube (OSM p.1-21
  text; PARTS p.40G item 14); the model has neither the counterweight nor crank keys per stroke, so
  the sprocket stops with the table (pivot extra ``short_stroke_departure``).

Shafts, stub and journal turn in bores 0.5 mm clear of them (the convention of sweep.py's shaft
hangers), so they show no contact with their bearings; the chain gear's key overlaps the cross shaft.

The guide beam is a channel standing on end (PARTS p.41G item 1; p.37G and p.39G item 33 also draw
a channel with a cap plate and a shaft boss near its top): a web with a flange down each long edge, a
flat cap, a cross web closing a head box and a round boss for the sprocket shaft. Its web faces the
machine centre and its flanges point outboard. No text states the side; it is a figure estimate read
from four drawings. PARTS p.41G draws the bearing housing and the lever on the web's back and the
sprocket and chain gear on the open, flange side. OSM Figure 2-12 draws the lever, its boss and the
bearing housing together on one flat face of the tower, and the text beside it puts the switch inside
the right side frame. OSM Figure 1-32 draws the sprocket, the chains and the table tube in solid line
over the beam and the TS-2 switch dashed behind it. PARTS p.25F draws the shaft that the housing
carries running from the chain gear toward the other table tube.

The lift chain and its crank are table.py's. The tower's members are kept out of the disc the table
crank and its pivot bearing sweep (crank plane x = tower_x + 0.035, as in table.py): ``_Boxes``
checks the static box members, ``build`` checks the sprocket and the sprocket shaft's arm at rest
and at full jam swing, and the other round members are inboard of the crank band.
"""

from __future__ import annotations

import math
from typing import Sequence

from bslib.build import Geo
from pinsetter.common import MOTIONS, OSM, PARTS, Ctx, Vec, doc, pivot
from pinsetter.frame import TUBE

P2 = tuple[float, float]             # a point in the (y, z) plane: every tower joint turns about X
Keys = list[tuple[float, float]]     # action keys: (frame, offset from rest)

SEC1 = "Section 1: Operations"
SEC2 = "Section 2: Electronics, Switches, Solenoids and Motors"
TOWER_443 = "Guide Tower Assembly (Machine Series 443 and Above)"
RACK_443 = "Table Rack and Roller Assembly (Machine Series 443 and Above)"

CRANK_DX = 0.035         # crank plane = tower_x + 0.035 (mirrors table.py's crank_x; gameplay_assumption)
CRANK_BAND = 0.032       # half width of the crank arm and pivot bearing along x (table.py geometry; gameplay_assumption)
BEARING_R = 0.023        # crank arm / pivot bearing reach beyond the crank length (table.py; gameplay_assumption)
RACK_HALF_X = 0.016      # half width of table.py's right-hand table tube along x (32 mm; it is 40 mm along y)
SPROCKET_DZ = 0.12       # sprocket centre above the drive frame top: mirrors table.py's lift chain path, which is built
                         # round (crank_x, tower_y, frame_top_z + 0.12). A departure from the figures (FIG_* below)
CHAIN_R = 0.05           # lift chain centre line round the sprocket: table.py runs the chain 0.05 from that centre
                         # (gameplay_assumption)
# Where OSM p.1-20 Figure 1-16 draws the sprocket (the same drawing as p.1-35 Figure 1-32 and p.5-28 Figure 5-32, which
# prints the crank arm as 282 mm and is titled "Table in Lowest Position"; scaled by that arm). Not used for geometry:
# the modelled sprocket must sit in table.py's chain (see the sprocket's note and the shared request).
FIG_CHAIN_R = 0.037      # the lift chain's turn round the sprocket, ~37 mm (figure estimate)
FIG_SPROCKET_AHEAD = 0.037   # sprocket centre ahead of the table tube's centre line by about one chain radius, so the
                         # chain's rear run drops straight into the top of the tube (figure estimate)
FIG_SPROCKET_ABOVE = 0.23    # sprocket centre above the table shaft, ~0.23 m (figure estimate)
CHAIN_HALF = 0.006       # half thickness of table.py's lift chain (gameplay_assumption)
SPROCKET_R = CHAIN_R - CHAIN_HALF - 0.0005   # tooth tips, 0.5 mm under the chain
SPROCKET_W = 0.012       # sprocket width (gameplay_assumption)
SPROCKET_TEETH = 20      # a 5/8 in chain (PARTS p.40G item 16, printed) takes 19.8 links round a 50 mm pitch radius;
                         # the tooth count itself is not printed (gameplay_assumption)
SHAFT_R = 0.0125         # sprocket shaft journal and cross shaft: PARTS p.41G draws a 25 mm retaining ring (p.40G
                         # item 2, printed size) on each
STUB_R = 0.0085          # the sprocket's stub: 17 mm retaining ring (PARTS p.40G item 31, printed size)
ECC = 0.02               # stub centre ahead of the journal axis. PARTS p.41G draws the stub off-centre on the shaft's
                         # arm plate, by more than this; no dimension is printed (gameplay_assumption)
JAM_DEG = 3.0            # lever swing that makes TS-2: not printed (gameplay_assumption)
JAM_VERB = "swing_on_jam"
JAM_KEYS: Keys = [(1.0, 0.0), (11.0, JAM_DEG), (26.0, JAM_DEG), (36.0, 0.0)]   # timing: gameplay_assumption
MAX_STEP_DEG = 60.0      # largest turn between two rotation keys: they are exported as quaternions and blended the
                         # short way round, so a step must stay well under half a turn
PLATE = 0.006            # guide beam web, flange, cap and foot plate thickness (gameplay_assumption)
BEAM_DEPTH = 0.171       # beam size along the lane. OSM Fig 1-32 (the same drawing as Fig 5-32, p.5-28, which prints
                         # the crank arm as 282 mm) draws it ~0.6 of the crank arm deep. Neither figure prints a
                         # dimension on the beam, so this is a proportion read off the drawing: figure estimate
BEAM_FRONT = 0.061       # front edge ahead of the table tube centre: the same drawing has the tube about a third of
                         # the beam's depth behind its front edge (PARTS p.41G draws the sprocket shaft boss about
                         # a third of the way across the web too); 61 mm seats the OOR switch support on the front
                         # flange; figure estimate
FLANGE_X = 0.035         # channel depth, web face to flange edge: ~0.2 of the web width (PARTS p.41G); figure estimate
HEAD_H = 0.128           # beam top to the cross web: ~0.75 of the web width (PARTS p.41G); figure estimate
BOSS_R = 0.024           # sprocket shaft boss (gameplay_assumption)
LEVER_LEN = 0.34         # TS-2 actuator lever below the sprocket shaft. OSM Fig 2-12 draws it with break lines, so
                         # its length is not shown (gameplay_assumption)
LEVER_X = 0.645          # TS-2 lever plane, inboard of the tower (figure estimate, scout x 0.65)
LEVER_W = 0.03           # TS-2 lever width along the lane (gameplay_assumption)
SPRING_LEN = 0.105       # TS-2 tension spring length (gameplay_assumption)
TS2_BELOW = 0.07         # TS-2 plunger below the sprocket shaft axis: OSM Fig 2-12 draws the switch just below the
                         # lever's hub (figure estimate)
TS2_PLUNGER = 0.008      # plunger standing out of the TS-2 body (gameplay_assumption)
SHAFT2_DY = 0.064        # cross shaft axis behind the table tube centre: about three quarters of the way across the
                         # web, where PARTS p.41G draws the oval hole for the shaft; OSM Fig 1-32 draws the chain gear
                         # ~0.74 of the beam's depth behind its front edge (ty + 0.066). Figure estimate, 2 mm forward
                         # so the second chain's loop clears the rear flange
SHAFT2_DROP = 0.07       # cross shaft axis below the drive frame top, so the shaft passes under the motor rails. A
                         # departure from the figures (see the module docstring); gameplay_assumption
CHAIN2_R = 0.035         # second chain's centre line round the chain gear. OSM Fig 1-32 draws its loop about as wide
                         # as the lift chain's turn round the sprocket, ~37 mm at the scale of the beam; PARTS p.41G
                         # draws the gear a little smaller than the sprocket. Figure estimate, trimmed to 35 mm so the
                         # loop fits between the table tube's back and the rear flange
CHAIN2_HALF = 0.004      # half thickness of the second chain (gameplay_assumption)
GEAR_R = CHAIN2_R - CHAIN2_HALF - 0.0005     # chain gear tooth tips, 0.5 mm under the chain
GEAR_W = 0.008           # chain gear width (gameplay_assumption)
GEAR_TEETH = 14          # what a 5/8 in chain needs at that radius; the pitch of chain item 34 and the tooth count are
                         # not printed (gameplay_assumption)
GEAR_DX = 0.011          # chain gear plane outboard of the web: inside the channel, between the web and the table tube
KEY_W, KEY_H = 0.008, 0.007  # the chain gear's key: 8 mm x 7 mm (PARTS p.40G item 39, printed: 8 mm x 7 mm x 28 mm)
LOWER_GEAR_DZ = 0.085    # lower chain gear above the beam foot. PARTS p.25F item 17 draws it with a bearing block
                         # under the support bracket; here the table at home is 5 mm below the foot (gameplay_assumption)
CAM_PROUD = 0.012        # OOR cam standing off the table tube's front face (gameplay_assumption)
CAM_CHAMFER: P2 = (0.008, 0.02)   # the cam's chamfered corners on the switch side, (across, along the tube): OSM Fig 2-7
                         # draws them; their size is a gameplay_assumption
OOR_HINGE_GAP = 0.015    # OOR lever hinge ahead of the cam face (gameplay_assumption)
OOR_APEX: P2 = (0.020, -0.030)    # the leaf's bend from the hinge, (toward the tube, up): 5 mm inside the cam's path
                         # when free. OSM Fig 2-7 draws a leaf with one bend toward the cam; sizes are gameplay assumptions
OOR_END: P2 = (0.011, -0.050)     # the leaf's lower end, back out of the cam's path (as above)
OOR_LEAF_T = 0.0016      # leaf thickness (gameplay_assumption)
OOR_CLEAR = 0.0004       # gap kept between leaf and cam when the lever's deflection is computed
OOR_KEY_STEP = 0.125     # frames between the OOR lever's keys while the cam works it
OOR_MAX_DEG = 30.0       # a deflection beyond this means the cam and lever outlines no longer fit each other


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


def _prism_x(outline: Sequence[P2], x0: float, x1: float) -> Geo:
    """A solid from x0 to x1 with the (y, z) ``outline``, counter-clockwise seen from +X."""
    n = len(outline)
    verts = [(x0, y, z) for y, z in outline] + [(x1, y, z) for y, z in outline]
    faces = [tuple(reversed(range(n))), tuple(range(n, 2 * n))]
    faces += [(i, (i + 1) % n, n + (i + 1) % n, n + i) for i in range(n)]
    return Geo().raw(verts, faces)


def _strip(a: P2, c: P2, thickness: float, x0: float, x1: float) -> Geo:
    """A flat strip from ``a`` to ``c`` in the (y, z) plane, from x0 to x1."""
    dy, dz = c[0] - a[0], c[1] - a[1]
    n = math.hypot(dy, dz)
    oy, oz = -dz / n * thickness / 2, dy / n * thickness / 2
    return _prism_x([(a[0] - oy, a[1] - oz), (c[0] - oy, c[1] - oz), (c[0] + oy, c[1] + oz), (a[0] + oy, a[1] + oz)], x0, x1)


def _wheel(r_tip: float, r_bore: float, width: float, teeth: int, centre: Vec) -> Geo:
    """A chain wheel on an X axis with square teeth and an open bore, so a shaft passes through it without touching."""
    depth = 0.12 * r_tip
    rim: list[tuple[float, float]] = []       # (radius, angle) round the teeth
    for i in range(teeth):
        for frac, r in ((0.0, r_tip - depth), (0.25, r_tip - depth), (0.3, r_tip), (0.7, r_tip), (0.75, r_tip - depth)):
            rim.append((r, 2 * math.pi * (i + frac) / teeth))
    n = len(rim)
    x0, x1 = centre[0] - width / 2, centre[0] + width / 2
    verts: list[Vec] = []
    for x, bore in ((x0, True), (x0, False), (x1, False), (x1, True)):
        verts += [(x, centre[1] + (r_bore if bore else r) * math.cos(a), centre[2] + (r_bore if bore else r) * math.sin(a))
                  for r, a in rim]
    faces = [(k * n + i, k * n + (i + 1) % n, (k + 1) % 4 * n + (i + 1) % n, (k + 1) % 4 * n + i)
             for k in range(4) for i in range(n)]
    return Geo().raw(verts, faces)


def _chain_loop(x: float, y: float, z_top: float, z_bottom: float, radius: float, wire: float) -> Geo:
    """A chain in a loop over an upper and under a lower wheel of the same size, both on X axes at ``y``."""
    pts: list[Vec] = [(x, y - radius * math.cos(math.pi * k / 8), z_top + radius * math.sin(math.pi * k / 8)) for k in range(9)]
    pts += [(x, y + radius * math.cos(math.pi * k / 8), z_bottom - radius * math.sin(math.pi * k / 8)) for k in range(9)]
    return Geo().polyline_tube(pts + pts[:1], wire, 6)


def _table_keys(ctx: Ctx, verb: str) -> Keys | None:
    rec = ctx.b.records["animations"].get(f"table.assembly__{verb}")
    if rec is None:
        return None
    return [(float(f), float(v)) for f, v in rec["keys"]]


def _value_at(keys: Keys, frame: float) -> float:
    """Linear interpolation between action keys (the builder makes every key linear)."""
    for (f0, v0), (f1, v1) in zip(keys, keys[1:]):
        if f0 <= frame <= f1:
            return v0 + (v1 - v0) * (frame - f0) / (f1 - f0)
    return keys[0][1] if frame < keys[0][0] else keys[-1][1]


def _thin(keys: Keys) -> Keys:
    """Drop the keys inside a run of equal values."""
    inner = [cur for prev, cur, nxt in zip(keys, keys[1:], keys[2:])
             if abs(cur[1] - prev[1]) > 1e-9 or abs(cur[1] - nxt[1]) > 1e-9]
    return [keys[0], *inner, keys[-1]]


def _driven_keys(keys: Keys, deg_per_m: float) -> Keys:
    """Rotation keys (degrees) of a wheel that a chain turns as the table moves through ``keys`` (metres): a key
    on every frame, and more where one frame would turn it further than MAX_STEP_DEG."""
    out: Keys = []
    for (f0, v0), (f1, v1) in zip(keys, keys[1:]):
        n = max(1, round(f1 - f0), math.ceil(abs(v1 - v0) * abs(deg_per_m) / MAX_STEP_DEG))
        out += [(f0 + (f1 - f0) * k / n, deg_per_m * (v0 + (v1 - v0) * k / n)) for k in range(n)]
    out.append((keys[-1][0], deg_per_m * keys[-1][1]))
    return _thin(out)


def _point_to_segment(p: P2, a: P2, c: P2) -> float:
    dy, dz = c[0] - a[0], c[1] - a[1]
    t = max(0.0, min(1.0, ((p[0] - a[0]) * dy + (p[1] - a[1]) * dz) / (dy * dy + dz * dz)))
    return math.hypot(p[0] - a[0] - t * dy, p[1] - a[1] - t * dz)


def _side(o: P2, a: P2, p: P2) -> float:
    """Positive if ``p`` is to the left of the line from ``o`` to ``a``."""
    return (a[0] - o[0]) * (p[1] - o[1]) - (a[1] - o[1]) * (p[0] - o[0])


def _segment_to_polygon(p: P2, q: P2, poly: Sequence[P2]) -> float:
    """Distance from the segment pq to a convex polygon (counter-clockwise); 0 where they touch or overlap."""
    edges = list(zip(poly, [*poly[1:], poly[0]]))
    if all(_side(a, c, p) >= 0 for a, c in edges):
        return 0.0
    best = math.inf
    for a, c in edges:
        if _side(p, q, a) * _side(p, q, c) < 0 and _side(a, c, p) * _side(a, c, q) < 0:
            return 0.0
        best = min(best, _point_to_segment(p, a, c), _point_to_segment(q, a, c),
                   _point_to_segment(a, p, q), _point_to_segment(c, p, q))
    return best


class _OorLever:
    """The OOR switch's leaf lever against the cam, in the (y, z) plane: the leaf is two straight legs from the
    hinge, the cam a convex outline that moves along z with the table tube."""

    def __init__(self, hinge: P2, cam: Sequence[P2]) -> None:
        self.hinge = hinge
        self.cam = cam

    def leaf(self, deflection: float) -> list[P2]:
        """Hinge, bend and lower end with the lever turned ``deflection`` degrees away from the tube."""
        c, s = math.cos(math.radians(deflection)), math.sin(math.radians(deflection))
        return [(self.hinge[0] + y * c + z * s, self.hinge[1] - y * s + z * c) for y, z in ((0.0, 0.0), OOR_APEX, OOR_END)]

    def gap(self, deflection: float, cam_dz: float) -> float:
        """Clear distance between the leaf's surface and the cam moved ``cam_dz`` along z (0: touching or overlapping)."""
        pts = self.leaf(deflection)
        cam = [(y, z + cam_dz) for y, z in self.cam]
        return min(_segment_to_polygon(p, q, cam) for p, q in zip(pts, pts[1:])) - OOR_LEAF_T / 2

    def deflection(self, cam_dz: float) -> float:
        """The smallest deflection that leaves OOR_CLEAR between the leaf and the cam: where the cam holds the lever."""
        if self.gap(0.0, cam_dz) >= OOR_CLEAR:
            return 0.0
        lo, hi = 0.0, 0.0
        while self.gap(hi, cam_dz) < OOR_CLEAR:
            lo, hi = hi, hi + 0.5
            if hi > OOR_MAX_DEG:
                raise ValueError("tower.oor_lever: the cam cannot push the lever clear of its path")
        for _ in range(30):
            mid = (lo + hi) / 2
            lo, hi = (lo, mid) if self.gap(mid, cam_dz) >= OOR_CLEAR else (mid, hi)
        return hi

    def keys(self, cam_keys: Keys) -> Keys:
        """Rotation keys (degrees about +X, so negative) that keep the lever on the cam as the cam moves through
        ``cam_keys``. Checked between the keys too: both parts move linearly from key to key."""
        first, last = cam_keys[0][0], cam_keys[-1][0]
        n = math.ceil((last - first) / OOR_KEY_STEP)
        frames = [min(first + k * OOR_KEY_STEP, last) for k in range(n + 1)]
        keys = _thin([(f, -self.deflection(_value_at(cam_keys, f))) for f in frames])
        for k in range(4 * n + 1):
            f = min(first + k * OOR_KEY_STEP / 4, last)
            if self.gap(-_value_at(keys, f), _value_at(cam_keys, f)) <= 0.0:
                raise ValueError(f"tower.oor_lever: the cam passes through the lever at frame {f:.3f}")
        return keys


def build(ctx: Ctx) -> None:
    b, L, M = ctx.b, ctx.L, MOTIONS
    tx, ty = L.tower_x, L.tower_y
    zb = L.table_top_home_z + 0.005         # beam bottom: same as the left tower in frame.py, just above the
                                            # table tubes' tie pieces at home (table.py)
    spz = L.frame_top_z + SPROCKET_DZ       # sprocket / sprocket shaft height
    crank_x = tx + CRANK_DX
    jy = ty + ECC                           # sprocket shaft journal (the TS-2 lever's pivot), behind the sprocket's stub
    hy = ty + SHAFT2_DY                     # cross shaft and chain gear axis
    hz = L.frame_top_z - SHAFT2_DROP
    gx = tx - FLANGE_X + PLATE + GEAR_DX    # chain gear and second chain plane
    disc = (L.table_shaft_y, L.table_shaft_z)
    disc_r = L.crank_arm + BEARING_R        # the table crank's swept disc
    zt_top = spz + 0.04                     # beam top (cap plate)
    xi = tx - FLANGE_X                      # web, inboard face: outboard of the sweep arms (sweep.py, to x 0.662)
    xw = xi + PLATE                         # web, outboard face: inboard of the OOR cam holder on the tube
    xf = tx                                 # flange edges, inboard of the crank band
    xo = L.frame_x_c - TUBE / 2             # side frame tubes' inner face (frame.py)
    yf0 = ty - BEAM_FRONT                   # front flange
    yf1 = yf0 + PLATE
    yr1 = yf0 + BEAM_DEPTH                  # rear flange (behind the lift chain's rear run at ty + 0.05)
    yr0 = yr1 - PLATE
    z_head = zt_top - HEAD_H                # cross web, top face

    # -- tower.assembly: the guide beam --------------------------------------------------------
    g = Geo()
    m = _Boxes(g, crank_x, disc, disc_r)
    hole = SHAFT_R + 0.0035                                   # half the square opening in the web for the cross shaft
    jh = SHAFT_R + 0.0025                                     # half the square hole for the journal, inside the boss
    m.add((xi, yf0, zb), (xw, yr1, hz - hole))                # web, below the opening
    m.add((xi, yf0, hz + hole), (xw, yr1, spz - jh))          # web, between the opening and the journal's hole
    m.add((xi, yf0, spz + jh), (xw, yr1, zt_top))             # web, above the journal's hole
    m.add((xi, yf0, spz - jh), (xw, jy - jh, spz + jh))       # web, ahead of the journal's hole
    m.add((xi, jy + jh, spz - jh), (xw, yr1, spz + jh))       # web, behind it
    m.add((xi, yf0, hz - hole), (xw, hy - hole, hz + hole))   # web, ahead of the opening
    m.add((xi, hy + hole, hz - hole), (xw, yr1, hz + hole))   # web, behind it
    m.add((xw, yf0, zb), (xf, yf1, zt_top))                   # front flange
    m.add((xw, yr0, zb), (xf, yr1, zt_top))                   # rear flange
    m.add((xw, yf1, zt_top - PLATE), (xf, yr0, zt_top))       # cap
    m.add((xw, yf1, z_head - PLATE), (xf, yr0, z_head))       # cross web under the head box
    # sprocket shaft boss through the web, inside the head box (PARTS p.41G; OSM Fig 2-12), on the journal's
    # axis. PARTS p.41G draws it in the lower part of the head box; here it is near the cap, because the beam top
    # stays just above the sprocket (OSM Fig 1-32 draws the sprocket at the beam's top corner).
    boss_x0 = LEVER_X + 0.009               # 2 mm outboard of the lever's hub
    bore = SHAFT_R + 0.0005                 # bores for the journal and the cross shaft: 0.5 mm clear of the shaft
    g.ring(bore, BOSS_R, xf - boss_x0, "X", ((boss_x0 + xf) / 2, jy, spz))
    # bearing housing for the cross shaft on the web's inboard face (PARTS p.41G item 12; OSM Fig 2-12): a square
    # block with a round hub and four screws, about three quarters of the way across the web. The figures put it
    # level with the boss; here it is SHAFT2_DROP below the drive frame top, with the shaft.
    hh, sq, ring_r = 0.0275, 0.018, 0.026   # block half size; its square hole, filled by a bored ring
    hx0 = xi - 0.010
    m.add((hx0, hy - hh, hz - hh), (xi, hy + hh, hz - sq))
    m.add((hx0, hy - hh, hz + sq), (xi, hy + hh, hz + hh))
    m.add((hx0, hy - hh, hz - sq), (xi, hy - sq, hz + sq))
    m.add((hx0, hy + sq, hz - sq), (xi, hy + hh, hz + sq))
    g.ring(bore, ring_r, xi - hx0, "X", ((hx0 + xi) / 2, hy, hz))
    g.ring(bore, 0.017, 0.006, "X", (xi - 0.012, hy, hz))                 # the housing's round hub
    for dy in (-0.019, 0.019):
        for dz in (-0.019, 0.019):
            g.cylinder(0.004, 0.004, "X", (xi - 0.011, hy + dy, hz + dz), segments=6)
    # the cross shaft's left end: a bearing block on the inboard face of the left tower's rear post (frame.py:
    # 30 mm posts at x = -tower_x, y = tower_y +- 0.06), bored blind: the shaft ends 3 mm short of its end plate.
    # No figure shows this block: gameplay_assumption.
    post_x = -tx + 0.015
    g.box_between((post_x, hy - hh, hz - hh), (post_x + 0.003, hy + hh, hz + hh))
    bx0, bx1 = post_x + 0.003, post_x + 0.012
    g.box_between((bx0, hy - hh, hz - hh), (bx1, hy + hh, hz - sq))
    g.box_between((bx0, hy - hh, hz + sq), (bx1, hy + hh, hz + hh))
    g.box_between((bx0, hy - hh, hz - sq), (bx1, hy - sq, hz + sq))
    g.box_between((bx0, hy + sq, hz - sq), (bx1, hy + hh, hz + sq))
    g.ring(bore, ring_r, bx1 - bx0, "X", ((bx0 + bx1) / 2, hy, hz))
    # block on the web that carries the lower chain gear's pin (PARTS p.25F item 17 has a bearing block)
    zl = zb + LOWER_GEAR_DZ
    g.box_between((xw, hy - 0.012, zl - 0.012), (gx - GEAR_W / 2 - 0.001, hy + 0.012, zl + 0.012))
    # two spacers with a screw each from the web to the drive frame's right motor rail (frame.py)
    rail_x = L.frame_x_c - 0.18 + TUBE / 2  # the rail's outboard face
    rail_z = L.frame_top_z - TUBE / 2
    for dy in (-0.045, 0.085):              # either side of the lever, above the cross shaft's bearing housing
        g.cylinder(0.010, xi - rail_x, "X", ((xi + rail_x) / 2, ty + dy, rail_z), segments=16)
        g.cylinder(0.010, 0.006, "X", (xw + 0.002, ty + dy, rail_z), segments=6)
    # foot: a plate slotted from the front for the table tube and its toothed strip, out to the side frame's
    # middle post (gameplay_assumption), and a guide block round the tube (OSM Fig 1-32 item 10; PARTS p.41G item 4)
    sx0, sx1 = tx - 0.021, tx + 0.021       # slot: the 32 mm tube with 5 mm each side
    sy0, sy1 = ty - 0.025, ty + 0.05        # tube front face - 5 mm; toothed strip's back (ty + 0.045) + 5 mm
    zp, zg = zb + PLATE, zb + 0.042
    m.add((xw, yf1, zb), (sx0, yr0, zp))                      # plate, inboard of the slot
    m.add((sx1, yf1, zb), (xo, yr0, zp))                      # plate, outboard of the slot
    m.add((sx0, sy1, zb), (sx1, yr0, zp))                     # plate, behind the slot
    m.add((xw, sy0 - 0.01, zp), (sx1 + 0.01, sy0, zg))        # guide block: front bar, across the slot mouth
    m.add((xw, sy1, zp), (sx1 + 0.01, sy1 + 0.01, zg))        # rear bar
    m.add((sx1, sy0, zp), (sx1 + 0.01, sy1, zg))              # outboard bar
    m.add((xw, sy0, zp), (sx0, sy1, zg))                      # inboard bar, against the web
    post_y = (L.y_front + L.y_rear) / 2     # the side frame's middle post (frame.py)
    m.add((xo - PLATE, post_y - TUBE / 2, zb), (xo, post_y + TUBE / 2, zb + 0.05))   # tab onto the post
    # TS-2 spring bracket (PARTS p.41G item 10): an L forward of the front flange, across the lever plane
    sp_z = spz - LEVER_LEN + 0.02           # spring height, near the lever's lower end
    anchor_y = jy - LEVER_W / 2 - SPRING_LEN    # the bracket face the spring's fixed end is on
    m.add((LEVER_X - 0.01, anchor_y - 0.015, sp_z - 0.015), (xi + 0.015, anchor_y, sp_z + 0.015))
    m.add((xi, anchor_y, sp_z - 0.015), (xi + 0.015, yf0, sp_z + 0.015))
    tower = b.part("tower.assembly", g, (tx, ty, zb), ctx.obj("pinsetter.assembly"), "frame_steel",
                   collision="trimesh",
                   source=doc(OSM, "1-35", SEC1 + ", Figure 1-32 Right-Hand Guide Tower Assembly"),
                   note="Guide beam bolted onto the drive frame (OSM p.1-35): a channel standing on end with its web "
                        "toward the machine centre and both flanges turned outboard, a flat cap, a cross web closing a "
                        "head box and a round boss through the web for the sprocket shaft (PARTS p.41G item 1, Guide Beam "
                        "in the p.40G index; PARTS p.37G and p.39G item 33 also draw a channel with a cap plate and a "
                        "shaft boss near its top; shape is a figure estimate). Web side (figure estimate, not stated in "
                        "text): PARTS p.41G draws the bearing housing and lever on the web's back and the sprocket and "
                        "chain gear on the open flange side; OSM p.2-14 Figure 2-12 draws the lever, its boss and the "
                        "bearing housing together on one flat face of the tower, and its text puts the switch inside the "
                        "right side frame; OSM p.1-35 Figure 1-32 draws the sprocket, chains and table tube in solid line "
                        "over the beam and the TS-2 switch dashed behind it; PARTS p.25F draws the shaft from the chain "
                        "gear running toward the other table tube. "
                        "Bearing housing for the cross shaft on the web: PARTS p.41G item 12 and OSM p.2-14 Figure 2-12; "
                        "about three quarters of the way across the web, where PARTS p.41G draws the oval hole for the "
                        "shaft (figure estimate). Departure: both figures put it in the head box, level with the sprocket "
                        "shaft, and OSM p.1-35 Figure 1-32 draws the chain gear about one sprocket diameter below the "
                        f"sprocket; here housing, shaft and gear are {SHAFT2_DROP:.2f} m below the drive frame top, under "
                        "the motor rails, because either drawn line crosses table.motor on the left drive frame "
                        "(gameplay_assumption). The web has a square opening for the cross shaft and a hole for the "
                        "sprocket shaft's journal; the boss, the bearings, the housing and the left block are bored 0.5 "
                        "mm clear of their shafts, the left block blind: the shafts are carried concentrically in "
                        "clearance bores, the convention of the sweep drive shaft's hangers in sweep.py (gameplay_assumption), "
                        "so they show no contact with their bearings. Foot: a plate "
                        "slotted for the table tube with a guide block round the tube (OSM Figure 1-32 item 10 draws a "
                        "block on a plate; PARTS p.41G item 4, R.H. Guide Support Bracket in the p.40G index, has the "
                        "slotted plate; the slot opening to the front and the plate reaching the side frame post are "
                        "gameplay assumptions). The flanged conical tube guide of "
                        "OSM p.5-23 Figure 5-26 and the bracket's skirt below the plate are not modelled: table.py's tube "
                        "is a box 13 mm from the web, and its ties are 5 mm below the foot at home. Spring bracket: an L "
                        "forward of the front flange (PARTS p.41G item 10; there it stands on a frame member, here on the "
                        "flange: gameplay_assumption). Two blocks no figure shows (gameplay assumptions): one on the web "
                        "for the lower chain gear's pin, and one on the inboard face of the left tower's rear post "
                        "(frame mesh), where the cross shaft ends. Figure estimates: depth along the lane "
                        f"{BEAM_DEPTH:.3f} m and the tube {BEAM_FRONT:.3f} m behind the front edge (proportions of OSM "
                        "p.1-35 Figure 1-32: the beam about 0.6 of the crank arm deep, which the same drawing on OSM "
                        "p.5-28 Figure 5-32 prints as 282 mm, and the tube about a third of the way back; neither "
                        "figure prints a dimension on the beam), channel depth "
                        f"{FLANGE_X:.3f} m and head box height {HEAD_H:.3f} m (PARTS p.41G proportions: about 0.2 and "
                        "0.75 of the web width). PARTS p.41G draws the boss low in the head box; here it is near the cap, "
                        "because the beam top stays just above the sprocket (OSM Figure 1-32 draws the sprocket at the "
                        "beam's top corner). Gameplay "
                        "assumptions: the height (foot just above the table at home), x = tower_x, y = tower_y, plate "
                        "thickness, boss and housing sizes, the guide block, the two spacers to the drive frame's right "
                        "motor rail and the tab onto the side frame post. __mesh_01, static steel parts without registry "
                        "IDs: the two bearings of the sprocket shaft at the ends of the boss (PARTS p.41G item 22); the "
                        "spring's adjustment screw through the spring bracket (PARTS p.41G item 9); the second chain in "
                        "a loop from the chain gear down to a lower chain gear on a pin (PARTS p.41G item 34 and p.25F "
                        "item 17; OSM p.1-35 Figure 1-32 draws the loop beside the tube). The second chain does not "
                        "move when tower.chain_gear turns, its fastening to the table tube is table.py's and is not "
                        "modelled, and the lower gear's place above the foot is a gameplay_assumption (PARTS p.25F draws "
                        "it under the support bracket). Members stay clear of the table crank's swept disc. Origin at "
                        "the beam foot.")
    # sprocket shaft bearings, one on each face of the boss (the inboard one 0.1 mm into the boss face, clear of the
    # lever's hub)
    st = Geo().ring(SHAFT_R + 0.0005, 0.019, 0.0016, "X", (boss_x0 - 0.0007, jy, spz))
    st.ring(SHAFT_R + 0.0005, 0.019, 0.003, "X", (xf + 0.0015, jy, spz))
    st.cylinder(0.003, 0.04, "Y", (LEVER_X, anchor_y - 0.016, sp_z), segments=8)           # adjustment screw
    st.cylinder(0.006, 0.005, "Y", (LEVER_X, anchor_y - 0.0175, sp_z), segments=6)         # and its nut
    st.merge(_chain_loop(gx, hy, hz, zl, CHAIN2_R, CHAIN2_HALF))
    st.merge(_wheel(GEAR_R, 0.005, GEAR_W, GEAR_TEETH, (gx, hy, zl)))                      # lower chain gear
    st.cylinder(0.005, gx + GEAR_W / 2 + 0.002 - xw, "X", ((xw + gx + GEAR_W / 2 + 0.002) / 2, hy, zl), segments=12)
    st.ring(SHAFT_R + 0.0005, 0.017, 0.002, "X", (post_x + 0.013, hy, hz))                 # left bearing's face
    b.extra_mesh(tower, 1, st, "machined_steel")

    # The table's two strokes drive the sprocket, the chain gear and cross shaft, the OOR cam and the OOR lever:
    # their actions take the table's verbs, frames and motion sources, and their keys are worked out from the
    # table's keys. Same order as table.py, so the stashed NLA tracks stack the same way in the blend.
    set_keys, detect_keys = _table_keys(ctx, "lower_to_set"), _table_keys(ctx, "lower_to_detect")
    if set_keys is None or detect_keys is None:  # table module not run (--only): same strokes as table.py
        from pinsetter.table import DETECT_Z
        d = min(max(L.table_home_z + DETECT_Z - b.dim("pin.height"), 0.05), L.table_travel)
        set_keys = [(1.0, 0.0), (31.0, -L.table_travel), (46.0, -L.table_travel), (76.0, 0.0)]
        detect_keys = [(1.0, 0.0), (25.0, -d), (35.0, -d), (60.0, 0.0)]
    strokes: list[tuple[str, Keys, dict[str, object]]] = [("lower_to_set", set_keys, M["table.lower_release"]),
                                                          ("lower_to_detect", detect_keys, M["table.lower_detect"])]
    detect = -min(v for _, v in detect_keys)

    # -- tower.ts2_lever: the sprocket shaft with its actuator lever -------------------------------
    # The shaft's arm plate and stub are outboard of the flanges, in the band the table crank sweeps: they and
    # the sprocket must stay outside the crank's disc at rest and at full jam swing.
    px0, px1 = xf + 0.014, xf + 0.022       # arm plate, between the outboard bearing and the sprocket
    plate_yz = [(ty - 0.012 - jy, -0.014), (0.014, -0.014), (0.014, 0.014), (ty - 0.012 - jy, 0.014)]   # from the journal
    for deg in (0.0, JAM_DEG):
        c, s = math.cos(math.radians(deg)), math.sin(math.radians(deg))
        near = min(math.hypot(jy + y * c - z * s - disc[0], spz + y * s + z * c - disc[1]) for y, z in plate_yz)
        near = min(near, math.hypot(jy - ECC * c - disc[0], spz - ECC * s - disc[1]) - SPROCKET_R)
        if near <= disc_r:
            raise ValueError("tower: the sprocket or the sprocket shaft's arm is inside the table crank's swept disc")
    lever_o = (LEVER_X, jy, spz)
    bar_lo, bar_hi = (LEVER_X - 0.004, jy - LEVER_W / 2, spz - LEVER_LEN), (LEVER_X + 0.004, jy + LEVER_W / 2, spz + 0.012)
    lv = Geo().box_between(bar_lo, bar_hi)
    lv.cylinder(0.02, 0.014, "X", lever_o)                                                 # hub
    sh0 = LEVER_X - 0.012
    lv.cylinder(SHAFT_R, px1 - sh0, "X", ((sh0 + px1) / 2, jy, spz), segments=16)          # journal
    lv.cylinder(0.016, 0.002, "X", (LEVER_X - 0.009, jy, spz))                             # 25 mm retaining ring
    lv.box_between((px0, ty - 0.012, spz - 0.014), (px1, jy + 0.014, spz + 0.014))         # arm plate
    stub_x1 = crank_x + SPROCKET_W / 2 + 0.004
    lv.cylinder(STUB_R, stub_x1 - px1, "X", ((px1 + stub_x1) / 2, ty, spz), segments=16)   # the sprocket's stub
    lv.cylinder(0.012, 0.002, "X", (crank_x + SPROCKET_W / 2 + 0.002, ty, spz))            # 17 mm retaining ring
    lever = b.part("tower.ts2_lever", lv, lever_o, tower, "painted_steel", collision="convex",
                   collision_geo=Geo().box_between(bar_lo, bar_hi),
                   source=doc(OSM, "2-14", SEC2 + ", TS-2 Switch, Figure 2-12 item 3"),
                   note="Actuator lever on the inboard end of the sprocket shaft, hanging down beside the tower's flat "
                        "face with the tension spring at its lower end (OSM p.2-14 Figure 2-12 item 3; PARTS p.41G item "
                        "11, Lever in the p.40G index). The mesh is the lever with the whole sprocket shaft (PARTS p.41G "
                        "item 13): the journal in the beam's boss, with the lever's hub keyed to it (item 15) behind a "
                        "25 mm retaining ring (item 2), an arm plate outboard of the flanges and the stub the sprocket "
                        "turns on, set off from the journal. That the stub is off the journal's axis is a figure "
                        "estimate from PARTS p.41G; it is what lets the chain's load turn shaft and lever against the "
                        "spring (OSM p.2-14 text). Figure estimates: the lever plane and the switch side. Gameplay "
                        f"assumptions: the offset ({ECC * 1000:.0f} mm, drawn larger), the stub being level with and "
                        f"ahead of the journal, the lever's length ({LEVER_LEN:.2f} m; Figure 2-12 draws it with break "
                        "lines), width and thickness, the plate's size. Journal 25 mm and stub 17 mm follow the "
                        "retaining ring sizes printed in the PARTS p.40G index (items 2 and 31). Origin on the journal "
                        "axis in the lever's plane. Collision: the lever bar only.")
    # the tension spring's hook on the lever's front edge (at sp_z), and how far a full jam swing takes it
    hook_y = jy - LEVER_W / 2               # the lever's front edge, where the spring hooks on
    hook_arm = spz - sp_z                   # hook below the lever's pivot
    jc, js = math.cos(math.radians(JAM_DEG)), math.sin(math.radians(JAM_DEG))
    stretch = LEVER_W / 2 * (1 - jc) + hook_arm * js                             # hook travel along +Y at full swing
    b.pivot(lever, pivot("rotary", "X", 0.0, JAM_DEG, "deg", "held by the tension spring (no jam)",
                         doc(OSM, "2-14", SEC2 + ", TS-2 Switch, Figure 2-12"),
                         note="Turns with the sprocket shaft in the beam's boss. Positive (clockwise seen from the "
                              "left) swings the lower end rearward, away from the spring and onto the TS-2 plunger: the "
                              "direction of the arrow in OSM p.2-14 Figure 2-12 (away from the spring). The swing that "
                              f"makes the switch ({JAM_DEG:.0f} deg) is a gameplay_assumption. tower.sprocket rides the "
                              f"stub {ECC * 1000:.0f} mm from this axis and tower.ts2_spring is hooked "
                              f"{hook_arm:.2f} m below it: move both with the lever.",
                         carries=["tower.sprocket"], stretches="tower.ts2_spring"))
    b.action(lever, JAM_VERB, "rotation_euler", 0, JAM_KEYS,
             description="A jam while the table is raised: the chain's extra pull on the sprocket turns the sprocket "
                         "shaft against the tension spring, the lever's lower end swings rearward onto the TS-2 "
                         "plunger (OSM p.2-14; J2, GS-TS p.6-12), and it swings back when the pull is gone. Play with "
                         f"tower.sprocket__{JAM_VERB}. tower.ts2_spring has no action (the builder has no stretch "
                         "channel): while this plays its hook stays where it was at rest, up to "
                         f"{stretch * 1000:.0f} mm in front of the lever at full swing, unless the engine stretches the "
                         "spring along +Y from its fixed end (tower.ts2_spring's pivot record).",
             source=doc(OSM, "2-14", SEC2 + ", TS-2 Switch"))

    # -- tower.sprocket: idles on the sprocket shaft's stub, in the lift chain's plane ------------
    # Centred over the table tube in the crank plane, where table.py's lift chain wraps it; the figures put it one
    # chain radius further forward and higher (FIG_* constants, sprocket note).
    sp_o = (crank_x, ty, spz)
    fig_z = L.table_shaft_z + FIG_SPROCKET_ABOVE
    sprocket = b.part("tower.sprocket", _wheel(SPROCKET_R, STUB_R + 0.0005, SPROCKET_W, SPROCKET_TEETH, sp_o), sp_o, tower,
                      "machined_steel", collision="convex",
                      source=doc(OSM, "1-35", SEC1 + ", Figure 1-32 Right-Hand Guide Tower Assembly item 1"),
                      note="Sprocket at the top of the right-hand guide tower that the table lift chain rides on as the "
                           "table is raised and lowered (OSM p.1-35 Figure 1-32 item 1; PARTS p.41G item 17, Sprocket in "
                           "the p.40G index). It turns freely on the sprocket shaft's stub behind a 17 mm retaining ring "
                           "(figure estimate from PARTS p.41G; ring size printed in the p.40G index, item 31), in a bore "
                           "0.5 mm clear of the stub, like the guide beam's bores (gameplay_assumption). Place: a "
                           "departure from the figures. OSM p.1-20 Figure 1-16 (the same drawing as p.1-35 Figure 1-32 "
                           "and p.5-28 Figure 5-32) draws the sprocket at the guide beam's front top corner, its centre "
                           f"about {FIG_SPROCKET_AHEAD * 1000:.0f} mm (one chain radius) ahead of the right-hand table "
                           f"tube's centre line and about {FIG_SPROCKET_ABOVE:.2f} m above the table shaft, the chain's "
                           f"turn about {FIG_CHAIN_R * 1000:.0f} mm in radius and its rear run dropping straight into the "
                           "top of the tube (figure estimates, scaled by the 282 mm crank arm printed in Figure 5-32). "
                           "Here the centre is over the tube's centre line, "
                           f"{(fig_z - spz) * 1000:.0f} mm lower than that and in the table crank's plane "
                           f"{CRANK_DX * 1000:.0f} mm outboard of the tube's centre, with a {CHAIN_R * 1000:.0f} mm chain "
                           "radius, so that it sits inside table.lowering_chain as table.py builds it (gameplay_assumption): "
                           f"a square-cornered path whose front run, flat top and rear run each pass {CHAIN_R * 1000:.0f} mm "
                           "from this centre, so the tooth tips stay 0.5 mm clear of the chain and touch nothing; the rear "
                           f"run comes down {CHAIN_R * 1000:.0f} mm behind the tube's centre line, slanting from the crank "
                           "plane to the tube's, and ends behind the tube's top at home, not in the tube. "
                           f"{SPROCKET_TEETH} teeth: what a 5/8 in chain (PARTS p.40G item 16, printed) needs at that "
                           "radius; the count is not printed. Width is a gameplay_assumption. table.lowering_chain is "
                           "static: it does not run over the sprocket when the sprocket turns.")
    sp_ratio = math.degrees(1.0 / CHAIN_R)
    b.pivot(sprocket, pivot("rotary", "-X", 0.0, round(sp_ratio * L.table_travel, 1), "deg", "table at home",
                            doc(OSM, "1-35", SEC1 + ", Right-Hand Guide Tower Assembly, Figure 1-32"),
                            note="Turned by the lift chain: angle = table stroke / chain radius "
                                 f"({CHAIN_R * 1000:.0f} mm, gameplay_assumption). Positive (counter-clockwise seen from "
                                 "the left) as the table lowers: the chain comes from the crank at the front, over the "
                                 "top of the sprocket and down to the table tube behind it (OSM p.1-35 Figure 1-32, a "
                                 "view from the right with the crank on the left). The axis is the sprocket shaft's "
                                 "stub, which moves with tower.ts2_lever. Departure on the short stroke: the lift "
                                 "chain ends in a counterweight inside the right-hand table tube that takes up the "
                                 "slack while the crank keeps turning after the table has stopped on the stroke "
                                 "limiter (OSM p.1-21 text; PARTS p.40G item 14 Counter Weight), so the real sprocket "
                                 "keeps turning while the table rests at detecting height. The model has no crank "
                                 "keys per stroke and no counterweight, so the sprocket follows the table stroke on "
                                 "both strokes (short_stroke_departure): on lower_to_detect the stop at detecting "
                                 "height is the model's, not the machine's.",
                            driven_by="table.assembly", ratio_deg_per_m=round(sp_ratio, 2), rides="tower.ts2_lever",
                            short_stroke_departure=True))
    sp_text = {"lower_to_set": "",
               "lower_to_detect": " Simplified: the real lift chain keeps running over the sprocket while the table "
                                  "rests on the stroke limiter, its slack taken up by the counterweight in the tube "
                                  "(OSM p.1-21); here the sprocket stops with the table."}
    for verb, keys, src in strokes:
        b.action(sprocket, verb, "rotation_euler", 0, _driven_keys(keys, sp_ratio),
                 description=f"Turned by the lift chain as the table lowers and rises (table.assembly__{verb}): "
                             f"{sp_ratio:.0f} deg per metre of table travel, a key on every frame." + sp_text[verb],
                 source=src)
    swing = [(float(f), _value_at(JAM_KEYS, f)) for f in range(int(JAM_KEYS[0][0]), int(JAM_KEYS[-1][0]) + 1)]
    b.action(sprocket, JAM_VERB, "location", 2, _thin([(f, -ECC * math.sin(math.radians(a))) for f, a in swing]),
             also=[("location", 1, _thin([(f, ECC * (1 - math.cos(math.radians(a)))) for f, a in swing]))],
             description="Stays on the sprocket shaft's stub while the shaft and tower.ts2_lever swing on a jam "
                         f"(tower.ts2_lever__{JAM_VERB}): the stub moves on a {ECC * 1000:.0f} mm arc about the journal.",
             source=doc(OSM, "2-14", SEC2 + ", TS-2 Switch"))

    # -- tower.chain_gear and tower.cross_shaft: one axis, turned by the second chain --------------
    gear_o = (gx, hy, hz)
    gg = _wheel(GEAR_R, SHAFT_R + 0.0003, GEAR_W, GEAR_TEETH, gear_o)
    # its key (item 39) at the top of the bore, half in the gear and half in the shaft, whose keyway is not cut
    gg.box_between((gx - GEAR_W / 2, hy - KEY_W / 2, hz + SHAFT_R - KEY_H / 2),
                   (gx + GEAR_W / 2, hy + KEY_W / 2, hz + SHAFT_R + KEY_H / 2))
    gear = b.part("tower.chain_gear", gg, gear_o, tower, "machined_steel", collision="convex",
                  source=doc(PARTS, "40G", TOWER_443 + ", item 37 Chain Gear"),
                  note="Chain gear on the right-hand end of the cross shaft, keyed to it (PARTS p.41G items 37 and 39, "
                       "Chain Gear and Key in the p.40G index; p.25F item 1), inside the guide beam's channel beside "
                       "the table tube. The second chain runs over it (PARTS p.41G item 34; OSM p.1-35 Figure 1-32 "
                       "draws the second wheel and its chain loop behind the tube). Figure estimates: the chain's turn "
                       f"round it {CHAIN2_R * 1000:.0f} mm in radius (OSM Figure 1-32 draws it about as wide as the "
                       "lift chain's turn round the sprocket, ~37 mm at the beam's scale; PARTS p.41G draws the gear a "
                       "little smaller than the sprocket) and about three quarters of the way across the web (PARTS "
                       "p.41G; Figure 1-32). Departure: "
                       f"{SHAFT2_DROP:.2f} m below the drive frame top with the shaft, lower than OSM Figure 1-32 draws "
                       "it (see tower.cross_shaft). Tooth count, width and the plane in the channel are gameplay "
                       "assumptions. The mesh includes the key, 8 mm x 7 mm as printed in the p.40G index (item 39, 8 mm "
                       "x 7 mm x 28 mm) but only as long as the gear is wide, because the gear's hub is not modelled "
                       "(gameplay_assumption); it sits half in the gear and half in the cross shaft, whose keyway is not "
                       "cut. The second chain is static in tower.assembly__mesh_01.")
    g_ratio = math.degrees(1.0 / CHAIN2_R)
    gear_note = ("Turned by the second chain: angle = table stroke / chain radius "
                 f"({CHAIN2_R * 1000:.0f} mm, figure estimate). Positive (clockwise seen from the left) as the table "
                 "lowers, because the tube is fastened to the chain's front run, the one next to it: PARTS p.25F draws "
                 "an assembly line from the chain to the top of the right-hand tube and OSM p.1-35 Figure 1-32 draws "
                 "the run in front of the wheel fastened beside the tube (figure estimate). Unlike the lift chain, this "
                 "chain is fastened to the tube, so the wheel follows the table on both strokes. tower.chain_gear and "
                 "tower.cross_shaft are keyed together: same axis, ratio and keys.")
    gear_src = doc(PARTS, "25F", RACK_443 + ", items 1 Chain Gear, 25 Key and 26 Shaft (names from the p.24F index)")
    b.pivot(gear, pivot("rotary", "X", 0.0, round(g_ratio * L.table_travel, 1), "deg", "table at home", gear_src,
                        note=gear_note, driven_by="table.assembly", ratio_deg_per_m=round(g_ratio, 2),
                        rigid_with="tower.cross_shaft"))
    x_right = gx + GEAR_W / 2 + 0.004       # just outboard of the chain gear
    x_left = post_x + 0.006                 # inside the bearing block on the left post
    lgx = post_x + 0.021                    # left chain gear, inboard of that block
    cs = Geo().cylinder(SHAFT_R, x_right - x_left, "X", ((x_left + x_right) / 2, hy, hz), segments=16)
    cs.cylinder(0.016, 0.002, "X", (gx + GEAR_W / 2 + 0.002, hy, hz))                      # 25 mm retaining ring
    cs.gear(GEAR_R, GEAR_W, GEAR_TEETH, "X", (lgx, hy, hz))                                # left chain gear
    cs.cylinder(0.016, 0.002, "X", (lgx + GEAR_W / 2 + 0.002, hy, hz))
    shaft_o = (xi - 0.005, hy, hz)
    shaft = b.part("tower.cross_shaft", cs, shaft_o, tower, "machined_steel", collision="convex",
                   collision_geo=Geo().cylinder(SHAFT_R, x_right - x_left, "X", ((x_left + x_right) / 2, hy, hz), segments=8),
                   source=doc(PARTS, "40G", TOWER_443 + ", item 35 Shaft"),
                   note="Shaft from the right-hand tower's chain gear across the machine to the left-hand tower (PARTS "
                        "p.41G item 35, Shaft in the p.40G index, in bearing housing item 12; PARTS p.25F item 26 draws "
                        "the same part number long, with a break and a key at each end). It turns with the chain gear "
                        "keyed to its right end. The mesh includes a chain gear on the left end: the second key in "
                        "PARTS p.25F and the chain gear and loop on the left tower in OSM p.1-21 Figure 1-17 show one, "
                        "but the left tower is two plain posts in the frame mesh, so that gear has no chain here and the "
                        "shaft ends in a bearing block on the rear post (gameplay_assumption). Diameter 25 mm: the "
                        "retaining ring size printed in the PARTS p.40G index (item 2). Departure: PARTS p.41G and OSM "
                        "p.2-14 Figure 2-12 put the bearing housing level with the sprocket shaft and OSM p.1-35 Figure "
                        "1-32 draws the chain gear about one sprocket diameter below the sprocket; both lines cross "
                        f"table.motor on the left drive frame, so the shaft is {SHAFT2_DROP:.2f} m below the drive frame "
                        "top, under the motor rails (gameplay_assumption). Origin on the axis in the right-hand bearing "
                        "housing. Collision: the plain shaft.")
    b.pivot(shaft, pivot("rotary", "X", 0.0, round(g_ratio * L.table_travel, 1), "deg", "table at home", gear_src,
                         note=gear_note, driven_by="table.assembly", ratio_deg_per_m=round(g_ratio, 2),
                         rigid_with="tower.chain_gear"))
    for verb, keys, src in strokes:
        for obj in (gear, shaft):
            b.action(obj, verb, "rotation_euler", 0, _driven_keys(keys, -g_ratio),
                     description=f"Turned by the second chain as the table lowers and rises (table.assembly__{verb}): "
                                 f"{g_ratio:.0f} deg per metre of table travel, a key on every frame. Chain gear and "
                                 "cross shaft have the same keys. The table stroke is the documented motion; that it "
                                 "turns this gear and shaft is inferred from the drawn assembly (figure estimate: PARTS "
                                 "p.25F and p.41G draw the second chain fastened to the table tube and the gear keyed "
                                 "to the shaft). No OSM or GS-TS text describes the second chain, its gear or the cross "
                                 "shaft turning.",
                     source=src)

    # -- OOR switch and its cam -----------------------------------------------------------------
    # The cam is clamped near the top of the right-hand table tube (tube: x tx +-0.016, y ty +-0.02, top at
    # frame_top_z - 0.02 at home; table.py) on its front face, and the switch's leaf swings along the lane. A
    # departure (gameplay_assumption): OSM Fig 2-7 and PARTS p.25F put the cam at the tube's top with the switch
    # beside it across the lane, but the tube leaves only `room` to the guide beam's web on one side and the table
    # crank's plane is on the other (see tower.oor_lever's pivot note).
    tube_front = ty - 0.02
    tube_top = L.frame_top_z - 0.02
    room = (tx - RACK_HALF_X) - xw                 # table tube's inboard face to the web's outboard face
    cx0, cx1 = tx - 0.016, tx                      # cam width, inboard of the crank plane
    cz0, cz1 = tube_top - 0.11, tube_top - 0.03    # cam base on the tube
    cam_face_y = tube_front - CAM_PROUD
    chy, chz = CAM_CHAMFER
    cam_yz = [(tube_front, cz0), (tube_front, cz1), (cam_face_y + chy, cz1), (cam_face_y, cz1 - chz),
              (cam_face_y, cz0 + chz), (cam_face_y + chy, cz0)]
    # The lever hinges on the lower end of the switch body, ahead of the cam's path, and its bend reaches into
    # that path where the middle of the cam face is when the table has lowered to detecting height (OSM p.2-9).
    hinge = (cam_face_y - OOR_HINGE_GAP, (cz0 + cz1) / 2 - detect - OOR_APEX[1])
    oor_lever = _OorLever(hinge, cam_yz)
    body_c = (tx - 0.012, hinge[0] - 0.003, hinge[1] + 0.0225)
    sw = Geo().box((0.026, 0.010, 0.045), body_c)
    sw.box((0.024, 0.006, 0.06), (body_c[0], yf1 + 0.002, body_c[2]))   # switch support (PARTS 40G item 3) on the front flange
    oor = b.part("tower.switch_oor", sw, body_c, tower, "switch_body", collision="box",
                 source=doc(OSM, "2-9", SEC2 + ", Out-Of-Range Switch, Figure 2-7"),
                 note="On the right-hand guide tower beside the table tube (OSM p.2-9 text and Figure 2-7 item 2; GS-TS "
                      "p.6-10 code 67, 'located on the tower'; the PARTS p.40G index to the p.41G drawing lists items 18 "
                      "O.O.R. Switch and 3 Switch Support). Body and support only: the lever is tower.oor_lever. Place "
                      "along and across the lane: a departure (gameplay_assumption). OSM p.1-20 Figure 1-16 and p.1-35 "
                      "Figure 1-32 draw the switch just behind the table tube's rear face, over the second chain's front "
                      "run, with an unlabelled slanted bracket running back to it from the beam's front edge, and OSM "
                      "Figure 2-7 draws it beside the cam across the lane (see tower.oor_lever); here it "
                      "is ahead of the tube's front face, facing the cam there, on a support on the beam's front "
                      "flange. Height: placed so the lever's bend is on the middle of the cam face when the table has "
                      "lowered to detecting height; z follows from the table's detect stroke (gameplay_assumption); "
                      f"the body is {spz - body_c[2]:.2f} m below the sprocket (Track 2 figure estimate scaled from OSM "
                      "p.1-35 Figure 1-32: 0.33-0.39 m). Body size and the support are gameplay assumptions.")
    lx0, lx1 = tx - 0.015, tx - 0.005              # leaf width, inside the cam's width
    free = oor_lever.leaf(0.0)
    lg = _strip(free[0], free[1], OOR_LEAF_T, lx0, lx1).merge(_strip(free[1], free[2], OOR_LEAF_T, lx0, lx1))
    for y, z in free[1:]:                          # round the bend and the lower end
        lg.cylinder(OOR_LEAF_T / 2, lx1 - lx0, "X", ((lx0 + lx1) / 2, y, z), segments=12)
    lg.cylinder(0.002, lx1 - lx0 + 0.004, "X", ((lx0 + lx1) / 2, hinge[0], hinge[1]), segments=12)   # hinge pin
    held = oor_lever.deflection(-detect)           # deflection with the bend on the cam face
    leaf = b.part("tower.oor_lever", lg, ((lx0 + lx1) / 2, hinge[0], hinge[1]), oor, "switch_actuator", collision="convex",
                  source=doc(OSM, "2-9", SEC2 + ", Out-Of-Range Switch, Figure 2-7"),
                  note="The OOR switch's leaf lever: hinged at the lower end of the switch body, running down and toward "
                       "the table tube to a bend, then back away from the tube (OSM p.2-9 Figure 2-7 draws the leaf with "
                       "one bend toward the cam; figure estimate). Free, the bend is "
                       f"{(OOR_APEX[0] - OOR_HINGE_GAP) * 1000:.0f} mm inside the cam's path; the cam's chamfers push "
                       f"it out and it rides the cam face turned {held:.1f} deg. Lengths, angles, thickness and the "
                       "hinge pin are gameplay assumptions; the plane it swings in is a departure (see the pivot "
                       "note). Origin on the hinge.")
    b.pivot(leaf, pivot("rotary", "-X", 0.0, math.ceil(held * 10) / 10, "deg",
                        "free: the bend reaches into the OOR cam's path (switch open)",
                        doc(OSM, "2-9", SEC2 + ", Out-Of-Range Switch"),
                        note="Hinged on the switch body. Positive turns the leaf away from the table tube, as the OOR cam "
                             "pushes it; full travel is the bend on the cam face (switch closed). The motion is "
                             "documented: the cam on the table tube works the switch when the table reaches detecting "
                             "height (OSM p.2-9 text; OSM p.4-9, strike cycle step 4). The hinge axis is a departure "
                             "(gameplay_assumption). OSM p.2-9 Figure 2-7 is drawn looking along the lane (its lift chain "
                             "is drawn as a ladder, which is how a roller chain looks across its width; no axis is "
                             "printed) and puts the cam beside the tube and the switch beside the cam across the lane, "
                             "so its leaf swings across the lane on a hinge running along it; OSM p.1-20 Figure 1-16 "
                             "draws the switch behind the tube's rear face. Here the cam is on the tube's front face and "
                             "the leaf swings along the lane about X, because table.py's tube leaves "
                             f"{room * 1000:.0f} mm to the guide beam's web on its inboard side (the web stands just "
                             "outboard of the sweep arms, sweep.py) and the table crank's plane is on its outboard "
                             "side. The leaf returns when the cam has passed "
                             "(gameplay_assumption: no figure shows a return spring). Hinge place and travel are "
                             "gameplay assumptions.",
                        driven_by="tower.oor_cam"))
    cg = _prism_x(cam_yz, cx0, cx1)
    col = Geo().box_between((cx0, cam_face_y, cz0), (cx1, tube_front, cz1))
    # a clamp band round the tube holds the cam, above the toothed rack's end (gameplay_assumption): on all four faces
    # of the 32 x 40 mm tube, 3 mm thick front and back and 1.5 mm on the sides, so it clears the table crank's plane
    # (x >= tower_x + 0.023)
    hz0, hz1 = tube_top - 0.04, tube_top - 0.025
    bx = RACK_HALF_X + 0.0015
    cg.box_between((tx - bx, tube_front - 0.003, hz0), (tx + bx, tube_front, hz1))
    cg.box_between((tx - bx, ty + 0.02, hz0), (tx + bx, ty + 0.023, hz1))
    cg.box_between((tx - bx, tube_front, hz0), (tx - RACK_HALF_X, ty + 0.02, hz1))
    cg.box_between((tx + RACK_HALF_X, tube_front, hz0), (tx + bx, ty + 0.02, hz1))
    cam_o = ((cx0 + cx1) / 2, (tube_front + cam_face_y) / 2, (cz0 + cz1) / 2)
    cam = b.part("tower.oor_cam", cg, cam_o, oor, "machined_steel", collision="convex", collision_geo=col,
                 source=doc(OSM, "2-9", SEC2 + ", Out-Of-Range Switch, Figure 2-7 item 1"),
                 note="Out-of-range cam near the top of the right-hand table tube: a plate standing off the tube with "
                      "its two corners on the switch side chamfered (OSM p.2-9 Figure 2-7 item 1; PARTS p.25F item 24, "
                      f"Out of Range Cam in the p.24F index). At home it is at z {cam_o[2]:.2f}, below Track 2's figure "
                      f"estimate of ~1.6: table.py ends the tube at z {tube_top:.2f}, below the drive-frame motors, and "
                      "the cam is kept on the tube. Place: a departure (gameplay_assumption). PARTS p.25F draws the cam "
                      "(item 24) at the very top of the right-hand tube by its threaded cap (item 19), and OSM Figure "
                      "2-7 draws it standing up from the tube's top beside the lift chain, with the switch beside it "
                      "across the lane; here it is a plate on the tube's front face, 30-110 mm below the top, facing a "
                      "switch ahead of the tube (see tower.oor_lever's pivot note for why). Its size, the chamfers' "
                      "size and the clamp band that holds it are gameplay assumptions. Contract "
                      "conflict: it rides the table tube, but the registry parents it to tower.switch_oor, so it is "
                      "parented there and moved by its own linear pivot and actions (same keys as the table's).")
    b.pivot(cam, pivot("linear", "-Z", 0.0, L.table_travel, "m", "table at home (cam above the OOR switch)",
                       M["table.lower_detect"],
                       note="Rides the right-hand table tube: travel equals the table's (table.assembly__pivot)."))
    cam_text = {"lower_to_set": "Moves down past the OOR switch with the table tube on the long stroke, and back home.",
                "lower_to_detect": "Moves down with the table tube to detecting height, closing the OOR switch (OSM "
                                   "p.4-9, strike cycle step 4), and back home."}
    leaf_text = {"lower_to_set": "Long stroke: the cam's lower chamfer pushes the leaf away from the tube, the leaf rides "
                                 "the cam face and returns when the cam has passed below it; the same again as the cam "
                                 "comes back up.",
                 "lower_to_detect": "Short stroke: the cam's lower chamfer pushes the leaf away from the tube and the "
                                    "cam stops with its face on the leaf's bend, holding the OOR switch closed (OSM "
                                    "p.4-9, strike cycle step 4); the leaf returns as the cam rises."}
    for verb, keys, src in strokes:
        b.action(cam, verb, "location", 2, keys, description=cam_text[verb], source=src)
        b.action(leaf, verb, "rotation_euler", 0, oor_lever.keys(keys),
                 description=leaf_text[verb] + f" Plays with tower.oor_cam__{verb}; the keys are computed from the cam "
                                               "and leaf outlines, with more keys than frames while they touch. What "
                                               "returns the leaf is not shown in any figure (gameplay_assumption).",
                 source=src)

    # -- TS-2 switch and spring -----------------------------------------------------------------
    # The switch is behind the lever (OSM Fig 2-12 draws it toward the rear of the lever, just below the hub) with
    # its plunger where the lever's rear edge arrives at full jam swing: the lever reaches it and stops on it.
    plunger_r = 0.003
    made_y = jy + (LEVER_W / 2 + (TS2_BELOW + plunger_r) * js) / jc + 0.0002   # 0.2 mm short of touching
    ts_c = (LEVER_X, made_y + TS2_PLUNGER + 0.013, spz - TS2_BELOW - 0.01)
    tg = Geo().box((0.018, 0.026, 0.045), ts_c)
    tg.cylinder(plunger_r, TS2_PLUNGER, "Y", (LEVER_X, made_y + TS2_PLUNGER / 2, spz - TS2_BELOW), segments=12)
    tg.box_between((LEVER_X + 0.009, ts_c[1] - 0.010, ts_c[2] - 0.015), (xi + 0.003, ts_c[1] + 0.010, ts_c[2] + 0.015))
    ts2 = b.part("tower.switch_ts2", tg, ts_c, tower, "switch_body", collision="box",
                 source=doc(OSM, "2-14", SEC2 + ", TS-2 Switch, Figure 2-12"),
                 note="Beside the actuator lever just below the sprocket shaft, inside the right side frame near the "
                      "switch cluster (OSM p.2-14 Figure 2-12 item 1; OSM p.1-35 Figure 1-32 item 2; the PARTS p.40G "
                      "index to the p.41G drawing lists item 38 TS-2 Switch). Made when a jam overpowers the lever's "
                      "spring (J2, GS-TS p.6-12). It is behind the lever, the side the lever's lower end swings to in "
                      f"Figure 2-12 (figure estimate), with its plunger {(made_y - jy - LEVER_W / 2) * 1000:.1f} mm from the "
                      f"lever's rear edge: the lever meets it at full jam swing ({JAM_DEG:.0f} deg, "
                      "gameplay_assumption). Mount: a departure (gameplay_assumption). PARTS p.41G draws item 38 on the "
                      "dashed frame member, OSM p.1-20 Figure 1-16 and p.1-35 Figure 1-32 draw it dashed on the drive "
                      "frame's top-rail line, and OSM p.2-14 Figure 2-12 at the top rail where the lever passes it; "
                      "here the lever hangs "
                      f"{(LEVER_X - 0.004 - rail_x) * 1000:.0f} mm outboard of the drive frame's right motor rail "
                      "(frame.py) and crosses no frame member, so the switch hangs from the guide beam's web on a "
                      "bracket. Body size, the plunger and the bracket are gameplay assumptions.")
    hook = (LEVER_X, hook_y, sp_z)
    spring = b.part("tower.ts2_spring", _helix(hook, SPRING_LEN, 0.008, 10, 0.0015), (LEVER_X, anchor_y, sp_z), ts2,
                    "machined_steel", collision="convex",
                    source=doc(OSM, "2-14", SEC2 + ", TS-2 Switch, Figure 2-12 item 4"),
                    note="Tension spring from the lever's lower end forward to the adjustment screw on the spring bracket "
                         "(OSM p.2-14 Figure 2-12 item 4; PARTS p.41G items 8, 9 and 10, Tension Spring, Adjustment Screw "
                         "and Spring Bracket in the p.40G index). The two figures draw it differently; Figure 2-12's "
                         "place at the lever's lower end is used (figure estimate). Length, coil size and the bracket's "
                         "place on the tower are gameplay assumptions. Origin at the fixed end, on the adjustment screw; "
                         "the other end is hooked on tower.ts2_lever's front edge.")
    b.pivot(spring, pivot("linear", "Y", 0.0, round(stretch, 4), "m", "lever held by the spring (no jam)",
                          doc(OSM, "2-14", SEC2 + ", TS-2 Switch, Figure 2-12"),
                          note="A jam makes the sprocket shaft overpower the spring (OSM p.2-14). Not a rigid slide: "
                               "the spring stretches. The fixed end (the origin, on the adjustment screw) never moves; "
                               "the travel is that of the hooked end, which follows tower.ts2_lever "
                               f"{hook_arm:.2f} m below the lever's pivot, {stretch * 1000:.1f} mm along +Y at full "
                               "jam swing (gameplay_assumption). Drive it as a stretch along +Y about the origin, by "
                               "(rest_length_m + hook travel) / rest_length_m, with hook travel = hook_arm_m * "
                               "sin(lever angle) (extras). No action: the builder has no stretch channel and a rigid "
                               "move cannot stretch a coil, so while tower.ts2_lever__" + JAM_VERB + " plays the baked "
                               f"hook is up to {stretch * 1000:.0f} mm off the lever.",
                          driven_by="tower.ts2_lever", deform="stretch", stretch_axis="Y", anchor="origin",
                          hook_on="tower.ts2_lever", hook_point=[round(v, 5) for v in hook],
                          rest_length_m=SPRING_LEN, hook_arm_m=round(hook_arm, 4)))

    ctx.notes.append(f"tower: x {tx:.3f}, y {ty:.3f}, z {zb:.3f}..{zt_top:.3f}; sprocket z {spz:.3f}; cross shaft z "
                     f"{hz:.3f}; OOR lever hinge z {hinge[1]:.3f}, held at {held:.1f} deg (detect stroke {detect:.3f} m)")
