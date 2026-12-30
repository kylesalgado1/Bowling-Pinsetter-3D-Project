"""The pin elevator (21 registry components: the frame, the chains, the shovel group and its 14 shovels,
the EC switch, the trouble light, the top bracket and the rear guard).

What the documents say, and where:

* The elevator takes pins from the transport band and lifts them to the shark. Two pin feed deflectors at
  the bottom funnel pins into the opening; 14 shovels are carried round the elevator by two parallel
  chains, V-belt driven by the distributor motor; pin deflectors and a pair of centering wedges position
  each pin; an ejector makes the shovel wiggle; at the top a shovel guide on the right side lets the front
  of the shovel tip downward so the pin rolls onto the shark (OSM p.1-10 text). OSM p.1-11 Figure 1-6
  names the parts and draws empty, level shovels in the front opening between the deflectors; p.1-14
  Figure 1-9 draws a pin and a pin shovel at the elevator's front face beside the shark. That the front
  run is the lifting run is inferred from these: no arrow is printed.
* A shovel is a long tray on a shaft. The chains have longer pins that fit into the ends of the shovel
  shaft, and the pins of both chains must run evenly so the shovel is lifted horizontally (OSM p.8-17;
  p.5-49 note: turn both adjusting screws the same amount "to keep the pin shovels level"). Both say the
  shaft must not be skewed side to side; neither says anything about the tray's angle about its shaft.
  Each shaft end carries a Large Nylon Track Wheel, and one end a Pivoting Lever with a Small Nylon Track
  Wheel (PARTS p.8A items 35, 39 to 42, drawn on p.9A). The EC switch on the left rear frame is pulsed
  by "rollers on the pin shovel shaft" (OSM p.2-5 Figure 2-3); taking these to be the large track wheels
  is a figure reading. Figure 2-3 draws the roller in front of the chain, with the shaft coming to it
  from the middle of the elevator: the wheel is inboard of the chain (figure reading).
* The tray is level on the lifting run: figure reading, Figure 1-6 (three trays drawn level in the front
  opening). On the return run the trays hang below their shafts: figure reading, OSM p.1-12 Figure 1-7.
* The tipped shovel: OSM p.5-16 Figure 5-17 draws the shovel cam, the pin shovel guide roller on the
  cam's centre line and the shovel sloping down to its lower end, which rests on a 22 mm wood template
  lying on the pin turn wedge's top at its rear end: "the lower surface of the pin shovel is 22 mm +- 2
  above the top surface of the pin turn wedges" (printed). Scaled by that 22 mm, the figure gives the
  tray's reach from the shaft (81 mm), the lever (40 mm, 75 degrees ahead of the tray), the roller
  (18 mm), the hub (23 mm), the cam (155 mm tall, centre line 68 mm above its foot, standing ahead of
  the roller), the tip (about 35 degrees) and the lower end standing about 15 mm behind the wedge's upper
  rear corner along the template (12 to 19 mm by which point of the rounded end is taken): all figure
  estimates. The template's top slopes about 11 degrees down toward the shark (figure reading). The
  "lower surface" is taken as the lowest point of the tray's front bead; the deeper centre section is
  chamfered at its front so that nothing of the tipped end hangs lower (assumption).
* The lower chain gear is a Deflection Chain Gear drawn on its own Bearing Bolt (PARTS p.8A items 30 and
  34; p.9A draws one gear with one bolt); that no shaft crosses the bottom is a figure reading of p.9A.
  The drive shaft crosses the top (OSM Figure 1-6 item 1; PARTS p.8A item 8). A bearing plate with a
  tensioning screw sits on each side of the top (OSM p.5-49 text and Figure 5-60; PARTS p.8A items 2, 7).
* For the taller elevator the chain follows the 5/8 inch pitch (PARTS p.8A item 33). Eighteen links per
  shovel, 252 links overall and the additional headroom are gameplay assumptions. The lower bearings
  stay in the original position relative to the pit while the cam follows the raised wedges.

What they do not say (gameplay_assumption, marked on every record): the shovel's attitude round the top
gear, when the tray drops to hang on the return run and how it comes level again round the lower gears;
how far the ejector wiggles a shovel and which part of the shovel it touches; what holds a shovel level
below the cam (the guide the small track wheel runs on is not identified: TODO(UNVERIFIED)); the
sprockets' tooth count; every position inside the elevator envelope, including how far the lifting run
stands behind the elevator front (RUN_SETBACK). ``_attitude_keys`` is the single rule for the attitude:
the pieces the figures show (level on the lifting run, tipped at the cam, hanging on the return run)
joined by the simplest transitions that clear the drive shaft, the frame and the transport band in a
sweep of the whole loop.

Hierarchy. ``elevator.assembly`` is the static frame with the drive shaft, sprockets, lower gears,
shovel cam, ejector, wedges and deflectors; ``elevator.assembly__pivot`` marks the drive shaft axis and
carries nothing. ``elevator.chain`` (both chains, scroll material ``scroll_elevator_chains``) and the
group empty ``elevator.shovel`` are children of the assembly; ``elevator.shovel.01`` to ``.14`` are
children of the group, each with its origin on its own chain pin axis at x = 0 and its rest attitude
baked into the mesh. Chains and shovels circulate: they get pivot records and no action. Track 3 moves
each shovel node along the recorded path ``elevator.chain`` (``ctx.b.path``) and scrolls the chain.
A shovel's collider is a trimesh of its tray alone, so a pin lies on the tray's own surface.

Departures, all in the records:

* The tray is 81 mm deep (Figure 5-17) and a pin is 121 mm across (assets/dimensions.json), so a carried
  pin overhangs the tray's front edge; Figure 1-9 draws the carried pin overhanging the elevator's front
  face too. Here a pin rising on a level tray passes the rear ends of the shark's turn wedges (shark.py,
  10 mm ahead of the front plane, at heights the level tray passes) and the shark support bracket's
  full-width cross bar (in front of the front plane), so its front must stay behind that plane:
  RUN_SETBACK keeps it 7 mm behind with the pin against the bead (a setback of 108 mm would be
  touching). That leaves the tipped shovel's lower end about 57 mm
  behind the wedge's upper rear corner where Figure 5-17 draws about 15 mm, and no pin overhangs the
  front as in Figure 1-9. The figure estimates cannot all hold at once with this shark: Figure 1-7
  suggests a deeper tray (about half the shovel pitch), which would carry the pin further back; see
  SHOVEL_REACH.
* The sprockets and the EC switch's leaf belong to static meshes (the registry has no part that turns
  or bends them), so nothing of theirs may stand in a moving part's way: the sprockets' tooth tips end
  at the chain strip's inner face, below the shovel pins, and the leaf is modelled where a passing
  track wheel pushes it to, tangent to the wheels' path.
* The Layout runs the transport band 0.14 m into the elevator, under the lifting run, so the lower pan
  guide (Figure 1-6 item 11 at the foot of the pin opening; PARTS p.8A item 25, drawn on p.9A as a
  curved pan under the lower gear) is reduced to a plain sill behind the band's rear roller, and no tray
  passes below a pin lying on the band: the hand-over from band to shovel cannot happen by geometry
  here (path record, ``band_handover``).
* The pin count switch (shark.py) hangs from an angle bracket ahead of the elevator. Figure 1-9 draws
  that bracket from the elevator's top forward and down; here it has a foot on the top cover, crosses
  over the drive frame's rear cross tube and comes down in front of it, so nothing of it stands in the
  front opening. Its short mount arm ends above the body so only the lever reaches a rolling pin.
* OSM p.5-19 (text and Figure 5-20; the NOTE on p.5-16 repeats it) prints 135 mm +- 3 between the upper
  rear corner of each pin turn wedge and "the rear plate of the elevator". Figure 5-20 draws the
  elevator end of that dimension close behind the shark; which elevator part that plate is could not be
  identified from the figure (TODO(UNVERIFIED)) and no plate is modelled there. Here the corner
  (shark.py) stands 10 mm ahead of the elevator's front plane, 125 mm ahead of the lifting run's shaft
  line and 300 mm ahead of the rear plane (where the rear guard is mounted).
* Not modelled: the wooden chain guides (PARTS p.8A items 21, 23), the Shovel Guide Wheel on the drive
  shaft (item 9), the slide band (item 28), the damper plate (Figure 1-6 item 10), the tensioning
  screws, the slots in the shovel trays (Figure 1-6), the chain links (shown by the scroll material).
"""

from __future__ import annotations

import math
from dataclasses import dataclass

from bslib.build import UV_NAME, Geo
from pinsetter.common import ASSUMED, MOTIONS, OSM, PARTS, SCROLL_PITCH, Ctx, Vec, doc, pivot, ref, switch_geo
from pinsetter.frame import TUBE as FRAME_TUBE
from pinsetter.layout import CHAIN_LINK, CHAIN_LOOP, LINKS_PER_SHOVEL, SHARK_HALF_X, SHOVELS

POST = 0.04               # frame tube (assumption)
RUN_SETBACK = 0.115       # lifting run behind the elevator front (Layout.elevator_y0): gameplay_assumption, no figure gives
                          # it. A pin (121 mm) overhangs the 81 mm tray; this keeps a pin on a level tray behind the front plane
                          # (7 mm with the pin against the bead), so a rising pin clears the turn wedges' rear ends (shark.py)
                          # and the support bracket's cross bar. Figure 1-9 draws the pin overhanging the front: a departure.
SPROCKET_R = 0.056        # chain pitch radius: ~22 teeth of 5/8 in chain (assumption; tooth count not printed)
SPROCKET_TEETH = 22       # assumption (see SPROCKET_R)
CHAIN_X = 0.272           # the two chains, |x|: outboard of the track wheels (figure reading, OSM p.2-5 Figure 2-3; the
                          # chain pins fit into the shaft ends, OSM p.8-17). The value is an assumption inside the frame.
CHAIN_W = 0.012           # chain strip width along X (assumption)
CHAIN_T = 0.010           # chain strip thickness, centred on the pitch line (assumption)
CHAIN_PIN_R = 0.004       # the chain's long shovel pin (OSM p.8-17): assumption, inside the chain strip's thickness
SPROCKET_TIP_R = SPROCKET_R - CHAIN_T / 2  # tooth tips end at the chain strip's inner face, 1 mm below the shovel pins: the
                          # sprockets are static mesh, so a tooth on the pitch line would stand in a moving pin's way
SHOVEL_PHASE = 0.03       # arc length of shovel 01 above the start of the lifting run at rest (assumption)

SHOVEL_HALF_X = 0.225     # tray half width (figure estimate, Figure 1-6: a shovel spans nearly the inner frame)
SHOVEL_REACH = 0.081      # shaft axis to the tray's lower (front) end: figure estimate, OSM p.5-16 Figure 5-17 by its 22 mm.
                          # OSM p.1-12 Figure 1-7 draws a hanging tray about half the shovel pitch deep (about 125 mm by
                          # the derived 254 mm pitch): the two figure estimates disagree; the dimensioned figure is used.
TRAY_T = 0.006            # tray plate thickness (assumption)
BEAD_R = 0.008            # rounded bead along the tray's front edge, centred on the plate: figure estimate, OSM p.1-14
                          # Figure 1-9 (round tip about 16 mm); Figure 5-17 draws the lower end plain and rounded
PAN_HALF_X = 0.060        # the deeper centre section of the tray: figure estimate, Figure 1-6 (about 0.3 of the tray's width
                          # is 0.067), kept inside the shark's turn wedges, whose inner faces are 0.069 from the centre line
PAN_DEPTH = 0.014         # how far it hangs below the plate (figure estimate, Figure 1-6)
HUB_R = 0.0115            # tray hub round the shaft: figure estimate, Figure 5-17 (23 mm)
SHAFT_R = 0.006           # shovel shaft: 12 mm, read from the 12 mm retaining rings and washers of the track wheels (PARTS p.8A
                          # items 37, 38)
WHEEL_X = 0.252           # Large Nylon Track Wheels (the shovel rollers), |x|: inboard of the chains (figure reading, Figure 2-3)
WHEEL_R = 0.026           # figure estimate, OSM p.2-5 Figure 2-3 scaled by the 5/8 in chain links (about 52 mm)
WHEEL_W = 0.014           # assumption
LEVER_X = 0.2315          # Pivoting Lever and Small Nylon Track Wheel, on the right end (shovel guide side, OSM p.1-10)
LEVER_LEN = 0.040         # shaft axis to guide roller axis: figure estimate, Figure 5-17
LEVER_LEAD_DEG = 75.0     # lever ahead of the tray, turning from the tray's front toward its top: figure estimate, Figure 5-17
GUIDE_R = 0.009           # Small Nylon Track Wheel (pin shovel guide roller): figure estimate, Figure 5-17 (18 mm)
CAM_CLEAR = 0.0002        # running clearance between that roller and the shovel cam's face (assumption): the cam is static
                          # mesh, so its face must not touch the moving roller

TIP_DEG = 35.0            # tray front down at the shovel cam's centre line: figure estimate, Figure 5-17
TIP_LEVEL = 0.08          # level again this far above the centre line (the cam's curved upper face, Figure 5-17): figure reading
CAM_BELOW, CAM_ABOVE = 0.068, 0.086  # shovel cam foot and top from its centre line: figure estimate, Figure 5-17
OVER_TOP_DEG = 50.0       # tray front up as the pin comes off the top gear, so the tray rides over the drive shaft: assumption
UPRIGHT_DEG = 80.0        # tray front up while the pin passes behind the drive shaft: assumption (it must stay above the shaft)
UPRIGHT_AT = 0.05         # pin this far down the return run when the tray stands at UPRIGHT_DEG: assumption
HANG_START, HANG_END = 0.10, 0.24  # pin this far down the return run when the tray starts to drop forward / hangs: assumption
LEVEL_START = 0.06        # pin this far above the lower gears when the hanging tray starts to swing level: assumption
SHOVEL_ABOVE_WEDGE = 0.022  # printed: OSM p.5-16 step 1, Figure 5-17 (22 mm +- 2); not in assets/dimensions.json (shared request)

# Copied from shark.py (frozen for this module; shared request: these belong in the Layout).
SHARK_WEDGE_CORNER_DZ = 0.15775  # top of the turn wedges at their upper rear corner, above Layout.shark_center: where Figure
                          # 5-17 seats the template (shark.py: WEDGE_REF_DZ + slope 0.25 x 0.071 m back from the switch rod)
SHARK_WEDGE_REAR_DY = -0.010  # that corner from Layout.elevator_y0 (shark.py y_rear)
PIN_COUNT_ARM_HALF_X = 0.012  # half width of that arm (shark.py)

SWITCH_BRACKET_X = (-0.024, -0.010)  # foot and arm of the pin count switch's angle bracket: left of the switch cable, which
                          # rises on the centre line (assumption); the leg widens to the right edge of the switch's mount arm
SWITCH_BRACKET_OVER = 0.003  # that arm's underside above the drive frame's rear cross tube (assumption)
SWITCH_BRACKET_T = 0.005  # bracket thickness (assumption)
SILL_GAP = 0.006          # lower pan guide behind the transport band's rear end (assumption)
DEFLECTOR_X_IN = 0.238   # inner faces of the centering wedges and pin deflectors, |x|: clear of the lever and its wheel (assumption)
EC_TIP_R = 0.005          # curled tip of the EC switch's leaf: figure estimate, OSM p.2-5 Figure 2-3 (about a fifth of the roller)
EC_LEAF_T = 0.0012        # leaf thickness (assumption)
EC_LEAF_W = 0.008         # leaf width along X (assumption)
EC_DEFLECT = 0.003        # how far a passing track wheel pushes the leaf's tip back (assumption): sets the pulse window only
EC_DOWN = 0.34            # EC switch this fraction of the frame height below the top: figure estimate (0.34 in Figure 1-6, 0.21 in Figure 1-7)
EJECTOR_Z = 0.475         # ejector on the right frame, just above the right pin deflector: figure estimate, Figure 1-6 item 7
TENSION_PLATE = (0.012, 0.10, 0.06, 0.085)  # bearing (side tension) plate on each side of the top: thickness, depth, reach
                          # below and above the drive shaft. Depth is a figure estimate (OSM p.5-49 Figure 5-60); the figure
                          # draws the plate reaching further down, here it ends above the rear control box's bracket
                          # (controls_power.py) on the right, and the left one matches: assumption


def _box(g: Geo, a: Vec, c: Vec) -> None:
    """A box between two opposite corners given in any order."""
    g.box_between(tuple(min(a[i], c[i]) for i in range(3)), tuple(max(a[i], c[i]) for i in range(3)))


def _prism_x(g: Geo, outline: list[tuple[float, float]], x0: float, x1: float) -> None:
    """A convex (y, z) outline extruded along X from x0 to x1."""
    n = len(outline)
    verts = [(x0, y, z) for y, z in outline] + [(x1, y, z) for y, z in outline]
    faces = [tuple(range(n)), tuple(range(n, 2 * n))] + [(i, (i + 1) % n, n + (i + 1) % n, n + i) for i in range(n)]
    g.raw(verts, faces)


@dataclass(frozen=True)
class ChainPath:
    """The pitch line of the chains, which every shovel pin follows, in the YZ plane.

    Arc length ``s`` is 0 at the bottom of the lifting (front) run and increases in the direction of
    travel: up the front run, over the top gear toward the rear, down the return run and forward under
    the lower gears."""

    y_f: float   # lifting run
    y_r: float   # return run
    z_b: float   # lower gear axis
    z_t: float   # drive shaft axis
    r: float     # pitch radius

    @property
    def straight(self) -> float:
        return self.z_t - self.z_b

    @property
    def arc(self) -> float:
        return math.pi * self.r

    @property
    def length(self) -> float:
        return 2 * self.straight + 2 * self.arc

    @property
    def y_c(self) -> float:
        return (self.y_f + self.y_r) / 2

    def point(self, s: float) -> tuple[float, float, str, tuple[float, float]]:
        """(y, z, segment, outward unit normal) at arc length ``s``."""
        s %= self.length
        if s < self.straight:
            return self.y_f, self.z_b + s, "lifting_run", (-1.0, 0.0)
        s -= self.straight
        if s < self.arc:
            a = s / self.r  # from the front over the top to the rear
            return self.y_c - self.r * math.cos(a), self.z_t + self.r * math.sin(a), "top_gear", (-math.cos(a), math.sin(a))
        s -= self.arc
        if s < self.straight:
            return self.y_r, self.z_t - s, "return_run", (1.0, 0.0)
        s -= self.straight
        a = s / self.r      # from the rear under the gear to the front
        return self.y_c + self.r * math.cos(a), self.z_b - self.r * math.sin(a), "lower_gear", (math.cos(a), -math.sin(a))


def _attitude_keys(p: ChainPath, s_cam: float) -> list[tuple[float, float, str]]:
    """The shovel attitude round the loop: (arc length s, degrees about +X, basis), linear between keys.

    0 is the lifting-run attitude (tray level, reaching toward the front); positive turns the tray's front
    edge down. ``s_cam`` is where the shaft is when the guide roller is on the shovel cam's centre line."""
    s1, s2 = p.straight, p.straight + p.arc
    s3 = s2 + p.straight
    return [
        (0.0, 0.0, "level on the lifting run: figure reading, OSM p.1-11 Figure 1-6 (trays drawn level in the front opening)"),
        (s_cam - CAM_BELOW, 0.0, "still level as the guide roller meets the shovel cam's foot: gameplay_assumption"),
        (s_cam, TIP_DEG, "guide roller on the cam's centre line, front tipped down: OSM p.1-10, p.5-16 Figure 5-17 (angle a figure estimate)"),
        (s_cam + TIP_LEVEL, 0.0, "levelled by the cam's curved upper face: figure reading, Figure 5-17"),
        (s1, 0.0, "level at the foot of the top gear: gameplay_assumption"),
        (s2, -OVER_TOP_DEG, "front up, riding over the drive shaft: gameplay_assumption"),
        (s2 + UPRIGHT_AT, -UPRIGHT_DEG, "nearly upright, passing behind the drive shaft: gameplay_assumption"),
        (s2 + HANG_START, -UPRIGHT_DEG, "held until the drive shaft is out of the tray's reach: gameplay_assumption"),
        (s2 + HANG_END, 90.0, "dropped forward to hang below its shaft: figure reading, OSM p.1-12 Figure 1-7 (when it drops: gameplay_assumption)"),
        (s3 - LEVEL_START, 90.0, "hanging down the return run: figure reading, OSM p.1-12 Figure 1-7"),
        (s3 + p.arc / 3, 0.0, "swung forward to level before the tray passes over the transport band's end: gameplay_assumption"),
        (p.length, 0.0, "level onto the lifting run: gameplay_assumption"),
    ]


def _attitude(keys: list[tuple[float, float, str]], s: float) -> float:
    for (sa, da, _), (sb, db, _) in zip(keys, keys[1:]):
        if sa <= s <= sb:
            return da if sb == sa else da + (db - da) * (s - sa) / (sb - sa)
    raise ValueError(f"arc length {s} is outside the attitude keys")


def _local(pin: tuple[float, float], deg: float, f: float, u: float) -> tuple[float, float]:
    """World (y, z) of a shovel point ``f`` ahead of the shaft axis (toward the tray's front edge) and ``u``
    above the tray, for a shovel whose shaft is at ``pin`` and whose attitude is ``deg`` about +X."""
    a = math.radians(deg)
    return pin[0] - f * math.cos(a) - u * math.sin(a), pin[1] - f * math.sin(a) + u * math.cos(a)


def _guide_roller(pin: tuple[float, float], deg: float) -> tuple[float, float]:
    """World (y, z) of the Small Nylon Track Wheel's axis."""
    lead = math.radians(LEVER_LEAD_DEG)
    return _local(pin, deg, LEVER_LEN * math.cos(lead), LEVER_LEN * math.sin(lead))


def _shovel_parts(pin: tuple[float, float], deg: float) -> dict[str, Geo]:
    """The pieces of one Pin Shovel Complete (PARTS p.8A item 35, drawn on p.9A) with its shaft at ``pin``
    (y, z), turned ``deg`` about +X from the lifting-run attitude:

    * ``tray``: the Pin Shovel Only (item 40): plate, rounded front bead, deeper centre section and hub;
    * ``shaft``; ``wheel_l`` and ``wheel_r``: the Large Nylon Track Wheels (item 39), inboard of the chains;
    * ``lever`` and ``guide_roller``: the Pivoting Lever (item 41) with the Small Nylon Track Wheel (item
      42) on the right end;
    * ``chain_pin_l`` and ``chain_pin_r``: the chains' long shovel pins, which fit into the shaft ends (OSM
      p.8-17). They are chain parts (item 33) but follow this shovel's path point, so they are meshed here.
    """
    hx, t = SHOVEL_HALF_X, TRAY_T / 2
    f_bead = SHOVEL_REACH - BEAD_R   # the bead's axis; its front is the tray's lower end
    # The centre section's lower front corner ends 1 mm above the bead's lowest point when the shovel is tipped
    # TIP_DEG at the cam, so the bead is the lowest surface of the shovel's end there (the surface OSM p.5-16 sets
    # 22 mm above the wedges): its front is chamfered up to the plate under the bead (assumption).
    tip = math.radians(TIP_DEG)
    f_pan = f_bead + (BEAD_R - 0.001 - (t + PAN_DEPTH) * math.cos(tip)) / math.sin(tip)

    def quad(g: Geo, pts: list[tuple[float, float]], x0: float, x1: float) -> None:
        _prism_x(g, [_local(pin, deg, f, u) for f, u in pts], x0, x1)

    tray = Geo()
    quad(tray, [(0.004, -t), (f_bead, -t), (f_bead, t), (0.004, t)], -hx, hx)                                  # plate
    tray.cylinder(BEAD_R, 2 * hx, "X", (0.0, *_local(pin, deg, f_bead, 0.0)), segments=12)                     # front bead
    quad(tray, [(0.022, -t - PAN_DEPTH), (f_pan, -t - PAN_DEPTH), (f_bead, -t), (0.022, -t)], -PAN_HALF_X, PAN_HALF_X)  # centre section
    hub_x1 = LEVER_X + 0.0025
    tray.cylinder(HUB_R, hx + hub_x1, "X", ((hub_x1 - hx) / 2, pin[0], pin[1]), segments=14)
    shaft_end = WHEEL_X + WHEEL_W / 2 + 0.003  # the shaft ends just outboard of the track wheels, short of the chains
    parts = {"tray": tray, "shaft": Geo().cylinder(SHAFT_R, 2 * shaft_end, "X", (0.0, pin[0], pin[1]), segments=10)}
    for side, sx in (("l", -1.0), ("r", 1.0)):
        parts[f"wheel_{side}"] = Geo().cylinder(WHEEL_R, WHEEL_W, "X", (sx * WHEEL_X, pin[0], pin[1]), segments=20)
        xa, xb = shaft_end - 0.004, CHAIN_X + CHAIN_W / 2
        parts[f"chain_pin_{side}"] = Geo().cylinder(CHAIN_PIN_R, xb - xa, "X", (sx * (xa + xb) / 2, pin[0], pin[1]), segments=10)
    # pivoting lever: a flat bar from the hub to the guide roller
    ry, rz = _guide_roller(pin, deg)
    dy, dz = ry - pin[0], rz - pin[1]
    n = math.hypot(dy, dz)
    wy, wz = -dz / n * 0.006, dy / n * 0.006
    lever = Geo()
    _prism_x(lever, [(pin[0] - wy, pin[1] - wz), (ry - wy, rz - wz), (ry + wy, rz + wz), (pin[0] + wy, pin[1] + wz)],
             LEVER_X - 0.0025, LEVER_X + 0.0025)
    parts["lever"] = lever
    parts["guide_roller"] = Geo().cylinder(GUIDE_R, 0.008, "X", (LEVER_X, ry, rz), segments=14)
    return parts


def _shovel(pin: tuple[float, float], deg: float) -> Geo:
    """One whole shovel as a single mesh (see ``_shovel_parts``)."""
    g = Geo()
    for part in _shovel_parts(pin, deg).values():
        g.merge(part)
    return g


def _chain_strip(g: Geo, x: float, p: ChainPath, tiles: int, arc_segments: int = 16) -> None:
    """One chain as a closed strip centred on the pitch line. U is tiles * s / loop length, so it increases
    in the direction of travel and stays in step with the shovel pins; V runs across the strip (the same
    convention as Geo.loop_belt)."""
    s_list = [0.0]
    s_list += [p.straight + p.arc * i / arc_segments for i in range(arc_segments + 1)]
    s_list += [2 * p.straight + p.arc + p.arc * i / arc_segments for i in range(arc_segments)]
    rings = []
    for s in s_list:
        y, z, _, (ny, nz) = p.point(s)
        inner = (y - ny * CHAIN_T / 2, z - nz * CHAIN_T / 2)
        outer = (y + ny * CHAIN_T / 2, z + nz * CHAIN_T / 2)
        rings.append([g.bm.verts.new((x - CHAIN_W / 2, *inner)), g.bm.verts.new((x - CHAIN_W / 2, *outer)),
                      g.bm.verts.new((x + CHAIN_W / 2, *outer)), g.bm.verts.new((x + CHAIN_W / 2, *inner))])
    layers = g.bm.loops.layers.uv
    uv = layers.get(UV_NAME) or layers.new(UV_NAME)
    v_of = ((0.0, 0.0), (0.0, 1.0), (1.0, 1.0), (1.0, 0.0))  # per side k: V at ring vertex k and k + 1
    scale = tiles / p.length
    for i, ring in enumerate(rings):
        nxt = rings[(i + 1) % len(rings)]
        u0 = s_list[i] * scale
        u1 = (s_list[i + 1] if i + 1 < len(rings) else p.length) * scale
        for k in range(4):
            face = g.bm.faces.new((ring[k], ring[(k + 1) % 4], nxt[(k + 1) % 4], nxt[k]))
            va, vb = v_of[k]
            for loop, co in zip(face.loops, ((u0, va), (u0, vb), (u1, vb), (u1, va))):
                loop[uv].uv = co


def build(ctx: Ctx) -> None:
    b, L = ctx.b, ctx.L
    M = MOTIONS

    def R(cid: str, page: str | None = None) -> dict[str, object]:
        return ref(ctx, cid, page)

    osm_elev = doc(OSM, "1-10", "Section 1 Operations, Pin Elevator")
    hx = L.elevator_half_x
    y0, y1 = L.elevator_y0, L.elevator_y1
    zb, zt = L.elevator_bottom_z, L.elevator_top_z
    yc_frame = (y0 + y1) / 2
    z_open = L.band_z + 0.08  # the lower front stays open above the transport band (pins enter here)
    px = hx - POST / 2
    x_in = px - POST / 2      # inner faces of the posts and side sheets

    # chain loop: lifting run at the front, return run at the rear
    r = SPROCKET_R
    z_ts = zt - 0.13                                    # elevator drive shaft (OSM p.1-11 Figure 1-6 item 1)
    path = ChainPath(y_f=y0 + RUN_SETBACK, y_r=y0 + RUN_SETBACK + 2 * r, z_b=z_ts - (CHAIN_LOOP - 2 * math.pi * r) / 2,
                     z_t=z_ts, r=r)
    y_f, y_r, y_c, z_bs = path.y_f, path.y_r, path.y_c, path.z_b
    shaft = (0.0, y_c, z_ts)
    pitch = CHAIN_LOOP / SHOVELS
    s_top, s_rear, s_bottom = path.straight, path.straight + path.arc, 2 * path.straight + path.arc

    # The shovel cam's centre line: where the tipped shovel's lower surface (the lowest point of its front bead, which
    # is the lowest point of the shovel's end: the centre section is chamfered short of it) is the printed 22 mm
    # above the top of the shark's turn wedges at their upper rear corner, where OSM p.5-16 Figure 5-17 seats the wood
    # template. Measured vertically; the template's slope (about 11 degrees) is ignored, which changes it by less than
    # 0.5 mm. The end stands behind that corner by end_gap; the figure draws about 15 mm (see RUN_SETBACK).
    tip = math.radians(TIP_DEG)
    f_bead = SHOVEL_REACH - BEAD_R
    z_wedge_corner = L.shark_center[2] + SHARK_WEDGE_CORNER_DZ
    z_cam_shaft = z_wedge_corner + SHOVEL_ABOVE_WEDGE + BEAD_R + f_bead * math.sin(tip)
    y_wedge_corner = y0 + SHARK_WEDGE_REAR_DY
    end_gap = (y_f - f_bead * math.cos(tip) - BEAD_R) - y_wedge_corner
    wedge_to_run, wedge_to_rear = y_f - y_wedge_corner, y1 - y_wedge_corner  # compare the printed 135 mm of OSM p.5-19
    s_cam = z_cam_shaft - z_bs
    keys = _attitude_keys(path, s_cam)
    if not all(a[0] < c[0] for a, c in zip(keys, keys[1:])):
        raise ValueError("elevator attitude keys are out of order: the shovel cam does not fit below the top gear")

    def pin_of(s: float) -> tuple[float, float]:
        y, z, _, _ = path.point(s)
        return y, z

    # -- elevator.assembly: the static frame --------------------------------------------------
    g = Geo()
    for sx in (-1.0, 1.0):
        x = sx * px
        g.box_between((x - POST / 2, y0, z_open), (x + POST / 2, y0 + POST, zt))          # front post
        g.box_between((x - POST / 2, y1 - POST, zb), (x + POST / 2, y1, zt))             # rear post
        for z in (z_open, 0.45, zt - 0.34):                                                # side ties
            g.box_between((x - POST / 2, y0 + POST, z), (x + POST / 2, y1 - POST, z + 0.03))
        g.box_between((x - POST / 2, y0, zt - 0.32), (x + POST / 2, y1, zt - 0.003))      # top side sheet
        _box(g, (sx * (hx - 0.11), y1 - 0.07, zb), (sx * hx, y1, zb + 0.008))      # foot plate
        _box(g, (sx * (hx - 0.11), y1 - 0.012, zb), (sx * (hx - 0.1), y1, zb + 0.12))  # foot gusset
    g.box_between((-hx, y0, zt - 0.006), (hx, y1, zt))                                    # top cover
    # No static rear sheet: the whole rear is the removable elevator.rear_guard (GS-X OM p.38 step 2; see _rear_guard).
    for z in (zb + 0.10, 0.20, 0.78):                                                      # rear ties, behind the shovels, clear of EC
        g.box_between((-px, y1 - 0.02, z), (px, y1, z + 0.03))
    # lower pan guide (Figure 1-6 item 11, at the foot of the pin opening; PARTS p.9A item 25 draws a curved pan under
    # the lower gears). The Layout runs the transport band 0.14 m into the elevator, so only a sill is modelled,
    # standing on the pit floor just behind the band's rear roller and below the level trays.
    sill_y0, sill_top = L.band_y1 + SILL_GAP, L.band_z - 0.005
    g.box_between((-px, sill_y0, zb), (px, sill_y0 + 0.02, sill_top))
    for sx in (-1.0, 1.0):  # its end uprights to the lowest side ties, outboard of the shovel shafts (assumption)
        _box(g, (sx * x_in, sill_y0, sill_top), (sx * hx, sill_y0 + 0.02, z_open))
    # drive shaft with the upper chain sprockets (PARTS p.8A items 8, 10); the lower Deflection Chain Gears,
    # each on its own Bearing Bolt in the lowest side tie (items 30, 34): no shaft crosses the bottom. The teeth
    # end at the chain strips' inner faces (SPROCKET_TIP_R), so the shovel pins pass over them.
    g.cylinder(0.015, 2 * hx, "X", shaft, segments=16)
    for sx in (-1.0, 1.0):
        g.gear(SPROCKET_TIP_R, 0.01, SPROCKET_TEETH, "X", (sx * CHAIN_X, y_c, z_ts))
        g.gear(SPROCKET_TIP_R, 0.01, SPROCKET_TEETH, "X", (sx * CHAIN_X, y_c, z_bs))
        xa, xb = CHAIN_X - 0.006, x_in
        g.cylinder(0.012, xb - xa, "X", (sx * (xa + xb) / 2, y_c, z_bs), segments=16)
        # bearing (side tension) plate at each end of the drive shaft (OSM p.5-49 text and Figure 5-60; PARTS p.8A
        # item 2; Figure 1-6 item 16 points at the left one). The tensioning screws are not modelled.
        tp_t, tp_d, tp_below, tp_above = TENSION_PLATE
        _box(g, (sx * hx, y_c - tp_d / 2, z_ts - tp_below), (sx * (hx + tp_t), y_c + tp_d / 2, z_ts + tp_above))
    # shovel cam (OSM p.5-16 Figure 5-17 item 7; the Shovel Guide of OSM p.1-10 and Figure 1-6 item 4, PARTS
    # p.8A item 16) on the right: a ribbed plate whose rear face the guide roller runs up. The face is the
    # roller's own path under the attitude rule, offset along the path's normal by the roller's radius plus a
    # running clearance. The path is sampled stretch by stretch between the attitude keys, so its kinks (the
    # cam's foot, the centre line, where the tray is level again) are vertices and no chord cuts one.
    cam_keys = [s_cam - CAM_BELOW, s_cam, s_cam + TIP_LEVEL, s_cam + CAM_ABOVE]
    cam_s = [a + (c - a) * i / steps for (a, c), steps in zip(zip(cam_keys, cam_keys[1:]), (10, 10, 1)) for i in range(steps)]
    roll = [_guide_roller(pin_of(s), _attitude(keys, s)) for s in (*cam_s, cam_keys[-1])]
    normals = [(-1.0, 0.0)]  # below the cam the roller rises straight up the lifting run: its path's normal points to the front
    for (ya, za), (yb, zb2) in zip(roll, roll[1:]):
        tn = math.hypot(yb - ya, zb2 - za)
        normals.append((-(zb2 - za) / tn, (yb - ya) / tn))
    normals.append(normals[-1])
    cam_off = GUIDE_R + CAM_CLEAR
    cam_gap_max = CAM_CLEAR
    face: list[tuple[float, float]] = []
    for (ry, rz), (n1y, n1z), (n2y, n2z) in zip(roll, normals, normals[1:]):
        k = cam_off / (1.0 + n1y * n2y + n1z * n2z)  # mitre: the corner of the two offset lines, so no kink of the path cuts in
        face.append((ry + (n1y + n2y) * k, rz + (n1z + n2z) * k))
        cam_gap_max = max(cam_gap_max, math.hypot(n1y + n2y, n1z + n2z) * k - GUIDE_R)  # the roller's gap at this vertex
    cam_front = min(fy for fy, _ in face) - 0.022       # body 22 mm deep at the centre line (figure estimate, Figure 5-17)
    cam_x0, cam_x1 = LEVER_X - 0.004, LEVER_X + 0.004
    for (ya, za), (yb, zb2) in zip(face, face[1:]):
        _prism_x(g, [(cam_front, za), (ya, za), (yb, zb2), (cam_front, zb2)], cam_x0, cam_x1)
    z_att = max(face[-1][1] - 0.045, zt - 0.32 + 0.005)  # attaching hardware near the cam's top (Figure 5-17 item 1), on the side sheet
    g.box_between((cam_x1, cam_front, z_att), (x_in, cam_front + 0.014, z_att + 0.02))
    # ejector (OSM p.1-10; Figure 1-6 item 7; PARTS p.8A item 52) on the right frame, bolted to the middle side
    # tie: a block with a nub that stands 1 mm ahead of the guide rollers' path (its bump is not modelled). That it
    # acts on the guide roller is a figure reading: PARTS p.9A draws it on the same upright as the shovel guide.
    ej_face = _guide_roller((y_f, 0.0), 0.0)[0] - GUIDE_R - 0.001
    g.box_between((cam_x0, y_f - 0.052, EJECTOR_Z - 0.02), (x_in, y_f - 0.030, EJECTOR_Z + 0.02))
    g.box_between((cam_x0, y_f - 0.030, EJECTOR_Z - 0.012), (cam_x1, ej_face, EJECTOR_Z + 0.012))
    g.box_between((x_in - 0.006, y0 + POST, 0.45), (x_in, y_f - 0.030, 0.48))  # its foot along the side tie
    # pin centering wedges (upper) and pin deflectors (lower), beside the shovel trays on the front
    for sx in (-1.0, 1.0):
        xi, xo = sx * DEFLECTOR_X_IN, sx * x_in
        lo_x, hi_x = min(xi, xo), max(xi, xo)
        g.hexahedron([(lo_x, y0 + 0.02, 0.75), (hi_x, y0 + 0.02, 0.75), (hi_x, y_f - 0.03, 0.75), (lo_x, y_f - 0.03, 0.75),
                      (lo_x, y0 + 0.02, 0.92), (hi_x, y0 + 0.02, 0.92), (hi_x, y_f - 0.03, 0.82), (lo_x, y_f - 0.03, 0.82)])
        g.box_between((lo_x, y0 + 0.01, -0.08), (hi_x, y_f - 0.03, 0.42))
    # pin feed deflectors at the bottom: flared plates from the elevator mouth out over the band
    z_fd0, z_fd1 = L.band_z + 0.006, z_open + 0.12
    for sx in (-1.0, 1.0):
        ax, ay = sx * hx, y0 + 0.02
        bx, by = sx * (hx + 0.28), y0 - 0.06
        t = 0.006
        nx, ny = -(by - ay), (bx - ax)
        n = math.hypot(nx, ny)
        nx, ny = nx / n * t / 2, ny / n * t / 2
        quad = [(ax - nx, ay - ny), (bx - nx, by - ny), (bx + nx, by + ny), (ax + nx, ay + ny)]
        if sx > 0:
            quad.reverse()
        g.hexahedron([(qx, qy, z_fd0) for qx, qy in quad] + [(qx, qy, z_fd1) for qx, qy in quad])
    # elevator support bracket for the shark (OSM p.5-19 Figure 5-20 item 7; PARTS p.8A item 75 Elevator Z
    # Bracket, which PARTS p.26J item 7 lists with the shark, 321 mm long), and lateral ties from the top
    # housing to the drive frame's rear posts (gameplay_assumption), all ahead of the elevator front
    support_z = L.shark_center[2] - 0.167
    g.box_between((-hx, y0 - 0.02, support_z - 0.010), (hx, y0, support_z + 0.010))  # 2 mm under the shark's lowest part
    for sx in (-1.0, 1.0):
        x = sx * SHARK_HALF_X
        g.box_between((x - 0.015, y0 - 0.14, support_z - 0.010), (x + 0.015, y0 - 0.02, support_z + 0.010))
        xa, xb = sorted((sx * hx, sx * L.frame_x_c))  # ends on the rear face of the frame's rear post
        tie_top = min(zt - 0.15, L.frame_top_z - FRAME_TUBE)
        g.box_between((xa, y0 - 0.03, tie_top - 0.02), (xb, y0, tie_top))
    # Angle bracket for the pin count switch (OSM p.1-14 Figure 1-9 draws an angle bracket from the elevator's top
    # forward and down to the switch). A foot on the top cover, an arm forward over the drive frame's rear cross
    # tube (frame.py) and a leg down in front of that tube onto the front end of the switch's mount arm (shark.py).
    # Nothing of it stands in the elevator's front opening, where a shovel carries a pin. Its sizes, and its place
    # left of the centre line beside the switch's cable (wiring.py, which rises on the centre line), are assumptions.
    bx0, bx1 = SWITCH_BRACKET_X
    z_arm = max(zt, L.frame_top_z) + SWITCH_BRACKET_OVER
    y_leg, y_foot = L.pin_count_center[1] - 0.020, y0 + 0.034
    g.box_between((bx0, y0 + 0.004, zt), (bx1, y_foot, z_arm))
    g.box_between((bx0, y_leg, z_arm), (bx1, y_foot, z_arm + SWITCH_BRACKET_T))
    g.box_between((bx0, y_leg, L.pin_count_center[2] + 0.036), (PIN_COUNT_ARM_HALF_X, y_leg + SWITCH_BRACKET_T, z_arm + SWITCH_BRACKET_T))
    if y_leg + SWITCH_BRACKET_T > L.y_rear - FRAME_TUBE:
        raise ValueError("the pin count switch bracket's leg does not pass in front of the frame's rear cross tube")
    asm = b.part("elevator.assembly", g, (0.0, yc_frame, zb), ctx.obj("pinsetter.assembly"), "painted_steel",
                 collision="trimesh", source=R("elevator.assembly"),
                 note="Static elevator frame (OSM p.1-10; p.1-11 Figure 1-6; p.1-12 Figure 1-7): posts, top housing, drive "
                      "shaft with the upper chain sprockets (Figure 1-6 item 1; PARTS p.8A items 8, 10), the lower Deflection "
                      "Chain Gears on Bearing Bolts with no shaft between them (PARTS p.8A items 30, 34; figure reading, p.9A, "
                      "which draws one gear on its bolt). The sprockets are static mesh, so their tooth tips end at the chain "
                      f"strips' inner faces (radius {SPROCKET_TIP_R * 1000:.0f} mm), 1 mm below the moving shovel pins: no tooth "
                      "reaches the pitch line (gameplay_assumption). A bearing (side tension) plate on each side of the top "
                      "(OSM p.5-49 text and Figure 5-60; PARTS p.8A item 2; Figure 1-6 item 16; size a figure estimate, screws "
                      "not modelled). The shovel cam on the right (OSM p.5-16 Figure 5-17 item 7; called shovel guide in OSM "
                      "p.1-10 and Figure 1-6 item 4): 155 mm tall with its centre line 68 mm above its foot, figure estimates "
                      "from Figure 5-17 scaled by its printed 22 mm; its rear face is the guide roller's path under the "
                      f"attitude rule offset by the roller's radius plus a {CAM_CLEAR * 1000:.1f} mm running clearance "
                      f"(assumption), so the roller runs {CAM_CLEAR * 1000:.1f} to {cam_gap_max * 1000:.1f} mm off it (most at "
                      "the mitred kink on the centre line) and never through it; the face curves rearward above the centre "
                      "line as drawn (the tray levels); its lean below the centre line follows from the assumed tipping "
                      "ramp. The ejector on the right "
                      "frame (OSM p.1-10; Figure 1-6 item 7; PARTS p.8A item 52; height a figure estimate; its nub stands 1 mm "
                      "ahead of the guide rollers' path: that it acts on the guide roller is a figure reading of PARTS p.9A, "
                      "which draws it on the same upright as the shovel guide), centering wedges and pin deflectors, pin feed "
                      "deflectors, the lower pan guide (Figure 1-6 item 11; PARTS p.8A item 25, a curved pan on p.9A) reduced to "
                      "a plain sill on the pit floor behind the transport band's rear roller (the Layout runs the band into "
                      "the elevator: gameplay_assumption), the shark support bracket (OSM p.5-19 Figure 5-20 item 7; Z "
                      "bracket, PARTS p.8A item 75), lateral ties to the drive frame (gameplay_assumption) and the pin count "
                      "switch's angle bracket (OSM p.1-14 Figure 1-9 draws an angle bracket from the elevator's top forward "
                      "and down to the switch; here a foot on the top cover, an arm forward over the drive frame's rear cross "
                      "tube and a leg down in front of that tube onto the switch's mount arm, nothing of it in the front "
                      "opening: sizes and route are a gameplay_assumption). Origin on the foot centre. Envelope from the "
                      "Layout (figure estimates); every "
                      "position and size inside it is a figure estimate or a gameplay_assumption (sprocket pitch radius "
                      f"{r * 1000:.0f} mm = {SPROCKET_TEETH} teeth assumed; lifting run {RUN_SETBACK * 1000:.0f} mm behind the "
                      "front: gameplay_assumption). The front is open above the transport band. OSM p.5-19 (text and Figure "
                      "5-20) prints 135 mm +- 3 from the pin turn wedges' upper rear corner to 'the rear plate of the "
                      "elevator' and draws that plate close behind the shark: which part it is could not be identified "
                      f"(TODO(UNVERIFIED)) and none is modelled there; here that corner stands {wedge_to_run * 1000:.0f} mm "
                      f"ahead of the lifting run's shaft line and {wedge_to_rear * 1000:.0f} mm ahead of the rear plane. Not "
                      "modelled: the wooden chain guides, the Shovel Guide Wheel on the drive shaft (PARTS p.8A item 9), the "
                      "slide band, the damper plate; what holds a shovel level below the cam is TODO(UNVERIFIED).")
    b.pivot_empty(asm, shaft)
    deg_per_m = 360.0 / (2 * math.pi * r)
    b.pivot(asm, pivot("rotary", "-X", 0.0, 360.0, "deg", "home (distributor motor off)", M["elevator.turn"],
                       note="elevator.assembly__pivot marks the elevator drive shaft axis (OSM p.1-11 Figure 1-6 item 1) and "
                            "carries nothing: the frame, the shaft and the sprockets are one static mesh. Rotation about -X "
                            "lifts the front run (inferred from OSM p.1-10 with p.1-11 Figure 1-6 and p.1-14 Figure 1-9; no "
                            "arrow is printed). What turns is shown by elevator.chain (scroll) and elevator.shovel.01 to .14 "
                            "(path elevator.chain): never rotate this carriage with parts on it. Drive shaft angle = "
                            f"{deg_per_m:.1f} deg per metre of chain travel (pitch radius assumed). The shovels turn whenever "
                            "the distributor motor runs and the EC switch is actuated about every 2.5 s (OSM p.1-10). GS-TS "
                            "p.6-17 lists the faults: problem 13 (pin elevator turns continuously) and problem 14 (pinsetter "
                            "runs for six seconds then turns off).",
                       drives=["elevator.chain", "elevator.shovel"], deg_per_m_of_chain=round(deg_per_m, 3)))

    # -- elevator.chain: the two parallel chains, one scrolling mesh --------------------------------
    links = CHAIN_LOOP / CHAIN_LINK
    ch_tiles = Geo.tiles_for(CHAIN_LOOP, SCROLL_PITCH["elevator_chain"])
    if abs(links - round(links)) > 1e-6 or ch_tiles % SHOVELS:
        raise ValueError("the elevator chain must be a whole number of links and of scroll tiles per shovel")
    chains = Geo()
    for sx in (-1.0, 1.0):
        _chain_strip(chains, sx * CHAIN_X, path, ch_tiles)
    travel = "front (lifting) run upward, over the drive shaft toward the rear, down the return run, forward under the lower gears"
    chain = b.part("elevator.chain", chains, shaft, asm, "scroll_elevator_chains", collision="trimesh", source=osm_elev,
                   note="The two parallel chains that carry the shovels (OSM p.1-10; p.1-11 Figure 1-6 item 5; p.2-5 Figure "
                        "2-3), 5/8 inch pitch with long shovel pins (PARTS p.8A item 33; OSM p.8-17). Modelled as two "
                        f"strips centred on the pitch line at x = +-{CHAIN_X}, outboard of the shovels' track wheels (figure "
                        "reading, Figure 2-3: the roller is drawn in front of the chain; the value is an assumption), "
                        f"{CHAIN_LOOP * 1000:.1f} mm = {round(links)} links round (extended lift, gameplay_assumption). "
                        "Origin on the drive shaft axis. Links are not modelled: the scroll material shows the travel. The "
                        "long shovel pins are meshed with each shovel node, because they follow its path point. Trimesh "
                        "collision: a hull would fill the elevator.")
    b.scroll_loop("scroll_elevator_chains", chain, length=CHAIN_LOOP, tiles=ch_tiles, loops=2, travel=travel,
                  travel_source=osm_elev,
                  note="One tile is two links. U is measured along the pitch line (the path elevator.chain), so "
                       f"u_per_metre times the shovels' advance keeps the chain in step with the shovel pins: one shovel pitch "
                       f"({pitch * 1000:.0f} mm) is {ch_tiles // SHOVELS} tiles. That the front run lifts is read from OSM p.1-10 "
                       "(pin deflectors and centering wedges act as the shovels lift the pins; the pin rolls off onto the "
                       "shark) with p.1-11 Figure 1-6 (those parts stand in the front opening) and p.1-14 Figure 1-9 (a pin "
                       "and a pin shovel at the front face beside the shark): an inference, no arrow is printed.")
    b.pivot(chain, pivot("linear", "Z", 0.0, CHAIN_LOOP, "m", "home (distributor motor off)", osm_elev,
                         note="A loop, not a slide: the chains run round the path elevator.chain; the axis is the direction of "
                              "the lifting run. No action. Track 3 scrolls scroll_elevator_chains by the same advance (metres "
                              "along the pitch line) that it moves the shovels by. Travel = one loop.",
                         path="elevator.chain", scroll_material="scroll_elevator_chains"))

    # -- the path the shovel pins follow -----------------------------------------------------------
    z_ec_target = zt - EC_DOWN * (zt - zb)
    rest_s = [SHOVEL_PHASE + k * pitch for k in range(SHOVELS)]
    rear_z = sorted(pin_of(s)[1] for s in rest_s if path.point(s)[2] == "return_run")
    mids = [(a + c) / 2 for a, c in zip(rear_z, rear_z[1:])]
    z_ec = min(mids, key=lambda z: abs(z - z_ec_target))  # midway between two resting shovels: none rests on the switch
    s_ec = s_rear + (z_ts - z_ec)
    # the stretch over which a leaf that springs EC_DEFLECT into the wheels' path would be touched by a wheel
    ec_half = math.sqrt((WHEEL_R + EC_TIP_R) ** 2 - (WHEEL_R + EC_TIP_R - EC_DEFLECT) ** 2)
    ec_from, ec_to = s_ec - ec_half, s_ec + ec_half
    s_ej = EJECTOR_Z - _guide_roller((0.0, 0.0), 0.0)[1] - z_bs  # shaft position when the guide roller is level with the nub
    # the lowest a tray comes over the transport band: level under the lower gears, the centre section lowest
    band_gap = (z_bs - r - TRAY_T / 2 - PAN_DEPTH) - L.band_z
    s_level = s_bottom + path.arc / 3
    # the chains' lower bends (and the lower gears inside them) over the band's rear end: the lowest point of the chain
    # strip's outer face that still stands over the band
    r_out = r + CHAIN_T / 2
    cos_end = max(-1.0, min(1.0, (L.band_y1 - y_c) / r_out))
    chain_over_band = (z_bs - r_out * math.sqrt(1.0 - cos_end ** 2)) - L.band_z
    chain_over_band_y = L.band_y1 - (y_f - CHAIN_T / 2)

    def advance_window(a: float, c: float) -> list[float]:
        """Chain advance from rest, modulo one shovel pitch, during which some shovel is between a and c."""
        return [round((a - SHOVEL_PHASE) % pitch, 5), round((c - SHOVEL_PHASE) % pitch, 5)]

    b.path("elevator.chain",
           length_m=CHAIN_LOOP,
           source=osm_elev,
           length_source=ASSUMED,
           geometry_source=ASSUMED,
           kind="two_gear_loop",
           plane="YZ (Blender): every shovel pin axis is parallel to X; a shovel node stays at x = 0",
           chain_x=[-CHAIN_X, CHAIN_X],
           upper_gear={"centre": [0.0, round(y_c, 5), round(z_ts, 5)], "pitch_radius_m": r},
           lower_gear={"centre": [0.0, round(y_c, 5), round(z_bs, 5)], "pitch_radius_m": r},
           s_origin=[0.0, round(y_f, 5), round(z_bs, 5)],
           s_definition="arc length in metres along the pitch line from s_origin (the bottom of the lifting run, level "
                        "with the lower gear axis), increasing in the direction of travel; s wraps at length_m",
           direction_of_travel=travel,
           direction_source=osm_elev,
           direction_note="Rotation about -X. Read from OSM p.1-10 (deflectors and centering wedges act as the shovels "
                          "lift the pins; the pin rolls off onto the shark) with p.1-11 Figure 1-6 (those parts stand in "
                          "the front opening) and p.1-14 Figure 1-9 (a pin and a pin shovel at the front face beside the "
                          "shark): an inference, no arrow is printed.",
           shark_support_z_m=round(support_z, 5),
           lifting_run_setback_m=RUN_SETBACK,
           lifting_run_setback_note="The lifting run stands this far behind the elevator front (Layout.elevator_y0): a "
                                    "gameplay_assumption, no figure gives it. A pin (121 mm) overhangs the 81 mm tray; "
                                    "this value keeps a pin carried on a level tray behind the elevator's front plane "
                                    "(by 7 mm with the pin against the tray's bead; 0.108 m would be touching), so a "
                                    "rising pin clears the rear ends of the shark's turn wedges (10 mm ahead of that "
                                    "plane) and the shark support bracket's cross bar. Departures it causes: OSM p.1-14 "
                                    "Figure 1-9 draws the carried pin overhanging the elevator's front face, and the "
                                    "tipped shovel's end stands further behind the wedges than Figure 5-17 draws "
                                    "(shovel_cam).",
           segments=[
               {"name": "lifting_run", "s_from": 0.0, "s_to": round(s_top, 5), "y": round(y_f, 5),
                "z_from": round(z_bs, 5), "z_to": round(z_ts, 5), "point": "(y, z_from + s)"},
               {"name": "top_gear", "s_from": round(s_top, 5), "s_to": round(s_rear, 5),
                "point": "a = (s - s_from) / r: (yc - r cos a, zc + r sin a) about upper_gear.centre"},
               {"name": "return_run", "s_from": round(s_rear, 5), "s_to": round(s_bottom, 5), "y": round(y_r, 5),
                "z_from": round(z_ts, 5), "z_to": round(z_bs, 5), "point": "(y, z_from - (s - s_from))"},
               {"name": "lower_gear", "s_from": round(s_bottom, 5), "s_to": CHAIN_LOOP,
                "point": "a = (s - s_from) / r: (yc + r cos a, zc - r sin a) about lower_gear.centre"},
           ],
           shovels=SHOVELS,
           pitch_m=round(pitch, 5),
           links_per_pitch=round(links) // SHOVELS,
           rest_phase_m=SHOVEL_PHASE,
           advance="shovel k (1 to 14) is at s = path_rest_s_m + advance (mod length_m); advance = metres of chain travel "
                   "from the rest pose, the same number that scrolls scroll_elevator_chains",
           attitude={
               "axis": "X",
               "unit": "deg",
               "sign": "angle about +X (Blender and Godot alike); positive turns the tray's front edge down. 0 is the "
                       "lifting-run attitude: tray level, reaching toward the front (-Y)",
               "keys": [[round(s, 5), d] for s, d, _ in keys],
               "key_basis": [basis for _, _, basis in keys],
               "interpolation": "linear in s between keys",
               "node_rotation": "a shovel node's rotation about X = attitude(s) - its path_rest_angle_deg (the rest "
                                "attitude is baked into the mesh; the node rests at identity rotation)",
               "source": "Stated: the front of the shovel tips downward at the shovel guide (OSM p.1-10; drawn on p.5-16 "
                         "Figure 5-17). Figure readings: level on the lifting run (OSM p.1-11 Figure 1-6), hanging on the "
                         "return run (OSM p.1-12 Figure 1-7). Every angle and every key position is a figure estimate or "
                         "a gameplay_assumption, as key_basis says key by key.",
           },
           shovel_cam={"s_centre_line_m": round(s_cam, 5), "tip_deg": TIP_DEG,
                       "end_above_wedge_m": SHOVEL_ABOVE_WEDGE, "end_behind_wedge_corner_m": round(end_gap, 4),
                       "note": "Shaft position when the guide roller is on the cam's centre line. There the tipped "
                               "shovel's lower surface is 22 mm (printed, OSM p.5-16 step 1: 'the lower surface of the pin "
                               "shovel' above 'the top surface of the pin turn wedges') above the top of the shark's turn "
                               "wedges at their upper rear corner, where Figure 5-17 seats the wood template (figure "
                               "reading). The surface taken is the lowest point of the front bead, which is the lowest "
                               "point of the shovel's end there (the centre section is chamfered 1 mm above it: "
                               "assumption); measured vertically, ignoring the template's slope of about 11 degrees "
                               "(under 0.5 mm). The end "
                               f"stands {end_gap * 1000:.0f} mm behind that corner (to the bead's front); Figure 5-17 "
                               "draws about 15 mm (figure estimate, 12 to 19 mm). The difference follows from "
                               "lifting_run_setback_m. The pin rolls off toward the shark here (OSM p.1-10) and has that "
                               "gap to cross."},
           ec_switch={"component_id": "elevator.switch_ec", "s_m": round(s_ec, 5),
                      "s_window_m": [round(ec_from, 5), round(ec_to, 5)],
                      "advance_window_mod_pitch_m": advance_window(ec_from, ec_to),
                      "note": "The curled tip of the switch's leaf is tangent to the path of the shovels' left Large Nylon "
                              "Track Wheels on the return run (OSM p.2-5 Figure 2-3): a wheel touches it when its pin is "
                              "at s_m. The leaf is static (no registry part), modelled where a passing wheel pushes it "
                              f"to. s_window_m is the stretch over which a leaf that springs {EC_DEFLECT * 1000:.0f} mm "
                              "into the wheels' path would be touched: a gameplay_assumption for the length of the pulse. "
                              "Every shovel passes once per loop, so the switch is actuated once per pitch of chain "
                              "travel: about every 2.5 s (OSM p.1-10), which makes the chain speed about "
                              f"{pitch / 2.5:.3f} m/s (derived from the assumed loop length)."},
           ejector={"s_m": round(s_ej, 5), "advance_mod_pitch_m": round((s_ej - SHOVEL_PHASE) % pitch, 5),
                    "note": "Shaft position when the guide roller passes the ejector, which makes the shovel wiggle (OSM "
                            "p.1-10). That the ejector acts on the guide roller is a figure reading (PARTS p.9A draws it on "
                            "the same upright as the shovel guide). No amplitude is documented and none is in the attitude "
                            "keys: a wiggle added here is a gameplay_assumption."},
           band_handover={"s_from_m": round(s_level, 5), "s_to_m": CHAIN_LOOP,
                          "tray_above_band_m": round(band_gap, 4),
                          "chains_over_band_end": {"x_abs_from_m": round(CHAIN_X - CHAIN_W / 2, 4),
                                                   "y_depth_m": round(chain_over_band_y, 4),
                                                   "lowest_above_band_m": round(chain_over_band, 4),
                                                   "note": "The chains' lower bends and the lower gears stand over the "
                                                           "band's last y_depth_m at |x| from x_abs_from_m, as low as "
                                                           "lowest_above_band_m above the band top: a pin lying across "
                                                           "the band (121 mm thick) that reaches that far out at the "
                                                           "band's end meets them. Their colliders (elevator.chain, "
                                                           "elevator.assembly: trimesh) stop it."},
                          "note": "No tray passes below a pin lying on the transport band: the Layout runs the band "
                                  "under the lifting run, and the lowest a level tray comes over it is tray_above_band_m "
                                  "(the centre section, under the lower gears). The documents show a curved lower pan "
                                  "guide under the lower gear (PARTS p.9A item 25) that this Layout leaves no room for. "
                                  "Getting a pin from the band onto a shovel is therefore not possible by geometry here: "
                                  "Track 3 has to place the pin on a tray while that tray's pin is between s_from_m "
                                  "(tray level again under the lower gears) and s_to_m (the foot of the lifting run: "
                                  "s = length_m, which is s = 0): a gameplay_assumption."},
           note="The pitch line of both chains, which the shovel pins follow. Gear centres, radius and run positions are "
                "gameplay assumptions. The extended loop keeps the lower pickup fixed and provides clearance "
                "above the cam for a level transfer from the shark to the distributor.")

    # -- elevator.shovel: the group; elevator.shovel.01 to .14: one node per shovel -----------------
    ids = [f"elevator.shovel.{k + 1:02d}" for k in range(SHOVELS)]
    group = b.empty("elevator.shovel", (0.0, y_f, z_bs), asm, source=R("elevator.shovel"), group_of=ids,
                    note="Group of the 14 pin shovels elevator.shovel.01 to .14 (OSM p.1-10; p.1-11 Figure 1-6 item 6). An "
                         "empty at the path origin (s = 0, the bottom of the lifting run); it has no hardware of its own.")
    b.pivot(group, pivot("linear", "Z", 0.0, CHAIN_LOOP, "m", "home: shovels evenly spaced, none on a gear",
                         M["elevator.shovel"],
                         note="Stands for each member's travel round the path elevator.chain: do not move this node. Advance "
                              f"every member by the same arc length. One pitch ({pitch:.5f} m = {LINKS_PER_SHOVEL} links, "
                              "gameplay_assumption) restores the rest pose with the members "
                              "renumbered. The shovels turn whenever the distributor motor runs; a shovel pulses the EC switch "
                              "at least every 6 s or the machine stops with EJ (GS-TS p.6-12).",
                         path="elevator.chain", pitch_m=round(pitch, 5)))
    for k, cid in enumerate(ids):
        s = rest_s[k]
        py, pz, seg, _ = path.point(s)
        if seg not in ("lifting_run", "return_run"):
            raise ValueError(f"{cid} rests on a gear; change SHOVEL_PHASE")
        deg = _attitude(keys, s)
        obj = b.part(cid, _shovel((py, pz), deg), (0.0, py, pz), group, "machined_steel", collision="trimesh",
                     collision_geo=_shovel_parts((py, pz), deg)["tray"], source=R(cid),
                     note=f"Pin shovel {k + 1} of 14 (OSM p.1-10; p.1-11 Figure 1-6 item 6; PARTS p.8A item 35 Pin Shovel "
                          "Complete, drawn on p.9A). Origin on its shaft axis at x = 0. The shaft (12 mm: PARTS p.8A items "
                          "37, 38) ends outboard of the track wheels; the chains' long shovel pins fit into the shaft ends "
                          "(OSM p.8-17) and are meshed with this node, through the chain strips. Tray reach 81 mm, hub, "
                          "Pivoting Lever 40 mm long 75 deg ahead of the tray and the 18 mm guide roller on the right end: "
                          "figure estimates, OSM p.5-16 Figure 5-17 scaled by its printed 22 mm (OSM p.1-12 Figure 1-7 "
                          "suggests a deeper tray, about half the shovel pitch). Large Nylon Track Wheels (shovel rollers) "
                          "52 mm, inboard of the chains: figure estimate and figure reading, OSM p.2-5 Figure 2-3. Rounded "
                          "bead along the front edge, 16 mm: figure estimate, OSM p.1-14 Figure 1-9 (Figure 5-17 draws the "
                          "lower end plain). Width and centre section: figure estimates, Figure 1-6; the centre section "
                          "stays inside the shark's turn wedges in x and its front is chamfered so that, tipped at the "
                          "cam, the bead is the lowest surface of the shovel's end (assumption; OSM p.5-16 step 1 and "
                          "Figure 5-17 set that surface 22 mm above the wedges). "
                          f"Rest: s = {s:.3f} m on the {seg.replace('_', ' ')}, attitude {deg:.1f} deg baked into the mesh "
                          "(numbering and rest phase: gameplay_assumption). Tray slots are not modelled. Collision: a "
                          "trimesh of the tray alone (plate, bead, centre section, hub), so a pin rests on the tray's own "
                          "surface and the wheels, lever and pins add no shape.")
        b.pivot(obj, pivot("linear", "Z" if seg == "lifting_run" else "-Z", 0.0, CHAIN_LOOP, "m",
                           f"home (distributor motor off): s = {s:.3f} m", M["elevator.shovel"],
                           note="Follows the path elevator.chain (build record, paths): position = the path point at "
                                "s = path_rest_s_m + advance; rotation about X = attitude(s) - path_rest_angle_deg. The axis "
                                "here is only the direction of travel at rest. No action: the loop is driven by Track 3. "
                                "That the front tips down at the shovel guide is stated (OSM p.1-10; p.5-16 Figure 5-17); "
                                "level on the lifting run and hanging on the return run are figure readings (OSM p.1-11 "
                                "Figure 1-6; p.1-12 Figure 1-7); the rest of the attitude rule is a gameplay_assumption "
                                "(paths, attitude.key_basis).",
                           path="elevator.chain", path_rest_s_m=round(s, 5), path_rest_angle_deg=round(deg, 4), index=k + 1))

    # -- EC switch: left rear frame, pulsed by the shovel rollers (OSM p.2-5, Figure 2-3) --------
    # Figure 2-3 draws the switch on a slotted plate behind the return run, its leaf hanging down to a curled tip
    # that rests on the rim of the shovel roller. Here the body stands in line with the left track wheels, 4 mm
    # behind their path, on a switch plate that reaches the left rear post (how the plate is fixed: assumption).
    x_w = -WHEEL_X
    tip_c = (y_r + WHEEL_R + EC_TIP_R, z_ec)             # axis of the curl: its front is tangent to the wheels' path
    body = (x_w, y_r + WHEEL_R + 0.004 + 0.015, z_ec + 0.06)
    eg = switch_geo(body, "-Y", size=(0.014, 0.03, 0.05))
    plate_lo = (-x_in, body[1] + 0.015, body[2] - 0.07)
    plate_hi = (x_w + 0.012, min(body[1] + 0.018, y1 - 0.0005), body[2] + 0.07)
    eg.box_between(plate_lo, plate_hi)                   # Switch Plate (PARTS p.8A item 57); its slots are not modelled
    # leaf: straight from under the body to the curl, then round the curl's wheel-facing side to a tip turned away
    lx0, lx1 = x_w - EC_LEAF_W / 2, x_w + EC_LEAF_W / 2
    top = (body[1] - 0.012, body[2] - 0.023)             # 2 mm inside the body's underside
    dy, dz = top[0] - tip_c[0], top[1] - tip_c[1]
    a0 = math.atan2(dz, dy) + math.acos(EC_TIP_R / math.hypot(dy, dz))   # where the straight part meets the curl
    a1 = math.radians(290.0)

    def curl(a: float, rad: float) -> tuple[float, float]:
        return tip_c[0] + rad * math.cos(a), tip_c[1] + rad * math.sin(a)

    inward = (-math.cos(a0) * EC_LEAF_T, -math.sin(a0) * EC_LEAF_T)
    _prism_x(eg, [top, curl(a0, EC_TIP_R), curl(a0, EC_TIP_R - EC_LEAF_T), (top[0] + inward[0], top[1] + inward[1])], lx0, lx1)
    n_curl = 8
    for i in range(n_curl):
        aa, ab = a0 + (a1 - a0) * i / n_curl, a0 + (a1 - a0) * (i + 1) / n_curl
        _prism_x(eg, [curl(aa, EC_TIP_R), curl(ab, EC_TIP_R), curl(ab, EC_TIP_R - EC_LEAF_T), curl(aa, EC_TIP_R - EC_LEAF_T)], lx0, lx1)
    ec_col = Geo().box_between((plate_lo[0], body[1] - 0.015, plate_lo[2]), plate_hi)
    b.part("elevator.switch_ec", eg, body, asm, "switch_body", collision="box", collision_geo=ec_col,
           source=doc(OSM, "2-5", "Section 2 Elevator Control Switch (EC), Figure 2-3"),
           note="On the left rear frame of the elevator, pulsed by rollers on the pin shovel shaft (OSM p.2-5 text; taken "
                "to be the left Large Nylon Track Wheels: figure reading). As Figure 2-3 draws it: body on a slotted "
                "Switch Plate (PARTS p.8A items 56, 57) behind the return run, a leaf hanging down to a curled tip on the "
                "rim of the passing roller. The switch has no moving part in the registry, so the leaf is static and "
                "modelled where a passing wheel pushes it to: the curl is tangent to the wheels' path and no wheel "
                "passes through it (the build record's path gives the contact position and an assumed pulse window). "
                "Leaf and curl sizes are figure estimates or assumptions; the plate reaching the left rear post is an "
                "assumption. Must be pulsed at least once every six seconds while the distributor motor runs, or EJ "
                "(GS-TS p.6-12). Height is a figure estimate (OSM p.1-11 Figure 1-6 item 15 and p.1-12 Figure 1-7 item 2 "
                "disagree: 0.34 and 0.21 of the height below the top), moved to the nearest point midway between two "
                "resting shovels. Collision: body and plate only, 4 mm behind the wheels' path.")

    # -- trouble (status) light: on top of the elevator, toward the left rear --------------------
    tl = (-0.23, y1 - 0.05, zt)
    lg = Geo().cylinder(0.035, 0.016, "Z", (tl[0], tl[1], tl[2] + 0.008), segments=24)
    lg.lathe([(0.03, 0.016), (0.03, 0.035), (0.024, 0.052), (0.012, 0.062), (0.0, 0.065)], segments=24,
             center=tl)
    b.part("elevator.trouble_light", lg, tl, asm, "trouble_light", collision="convex",
           source=R("elevator.trouble_light"),
           note="Flashing red trouble light on top of the elevator assembly, on at a stop (GS-TS p.6-3). OSM calls it the "
                "status light (p.1-11 Figure 1-6 item 17; p.1-12 Figure 1-7 item 1); PARTS p.8A item 90 Trouble Light "
                "Assembly. Position is a figure estimate.")
    _top_bracket(ctx, asm)
    _rear_guard(ctx, asm)
    ctx.notes.append(f"elevator: x +-{hx:.2f}, y {y0:.3f}..{y1:.3f}, z {zb:.3f}..{zt:.3f}; chain gears z {z_bs:.3f} "
                     f"and {z_ts:.3f}, runs y {y_f:.3f} / {y_r:.3f}, pitch {pitch:.3f}; cam centre line s {s_cam:.3f} (shaft z "
                     f"{z_cam_shaft:.4f}, shovel end {end_gap * 1000:.0f} mm behind the wedge corner, roller gap to the cam "
                     f"{CAM_CLEAR * 1000:.1f}..{cam_gap_max * 1000:.2f} mm), EC switch s {s_ec:.3f} (z {z_ec:.3f}), ejector s "
                     f"{s_ej:.3f}, lowest tray {band_gap * 1000:.1f} mm above the band")


# -- GS-X additions (2026-12-11, Kyle approved registry entries) -----------------------------------------------------
# elevator.top_bracket: Kyle (field experience): "a pin sticks at the top of the elevator against the gray metal bracket
# with the green circle sticker, so the elevator cannot move" (EJ variant pin_at_top_bracket). No manual names it; the
# candidates (OSM p.5-19 Figure 5-20 item 7 'Elevator Support Bracket', parts 26J item 7) are the shark support bracket,
# which stays in elevator.assembly's mesh. Built as an angle bracket across the top of the front opening, under the top
# cover, between the front posts: a level tray carries its pin with the pin's front 7 mm behind the front plane
# (RUN_SETBACK), so a pin that is not tipped at the cam rides up into this flange (the jam Kyle describes), while the
# empty trays and a tipped pin stay clear of it. Every size and the place are gameplay_assumption.
TOP_BRACKET_FLANGE_Y = (0.009, 0.012)  # vertical flange, from Layout.elevator_y0 (the trays' front stays >= 0.026 behind y0)
TOP_BRACKET_DEPTH = 0.045              # top flange under the cover, from y0
TOP_BRACKET_DROP = 0.11                # flange bottom below the elevator top (above the cam, where pins tip out)
TOP_BRACKET_TAB_X = 0.015              # end tabs on the front posts' inner faces
STICKER_R = 0.025                      # the green circle sticker (Kyle); size and place on the bracket: gameplay_assumption
STICKER_T = 0.0006

# elevator.rear_guard: "Remove the guard from the back of the elevator assembly" (GS-X OM p.38 step 2; re-installed at
# step 5); OM p.12 item 3 'Elevator Guard'; parts 36N item 7 'Elevator Guard', 4N item 7 'Elevator Rear Guard Assembly'.
# Not interlocked (no page says so: registry note). One sheet over the whole rear of the elevator (OM p.12 draws one tall
# panel), held by quick-lock fasteners (parts 36N items 8, 9 and 11) on the rear posts, with two handles. Size, fasteners and
# handles: gameplay_assumption.
GUARD_GAP = 0.0005                     # off the rear posts and ties
GUARD_T = 0.003
GUARD_FLANGE = 0.008                   # side and top return flanges reach this far forward round the posts
GUARD_BOTTOM_DZ = 0.14                 # bottom edge above the elevator foot (clear of the foot gussets, 0.12)
GUARD_LIFT_OFF = 0.10                  # travel straight back before the guard is free of its fasteners (Godot detaches it)
GUARD_HANDLE_X = 0.20
GUARD_HANDLE_Z = (0.90, 1.00)


def _top_bracket(ctx: Ctx, asm: object) -> None:
    b, L = ctx.b, ctx.L
    y0, zt = L.elevator_y0, L.elevator_top_z
    x_in = L.elevator_half_x - POST            # inner faces of the front posts
    fy0, fy1 = y0 + TOP_BRACKET_FLANGE_Y[0], y0 + TOP_BRACKET_FLANGE_Y[1]
    z_lo, z_hi = zt - TOP_BRACKET_DROP, zt - 0.006  # up to the top cover's underside
    g = Geo()
    g.box_between((-x_in, fy0, z_lo), (x_in, fy1, z_hi))                         # vertical flange
    g.box_between((-x_in, fy0, z_hi - 0.003), (x_in, y0 + TOP_BRACKET_DEPTH, z_hi))  # top flange under the cover
    for sx in (-1.0, 1.0):                                                        # end tabs bolted to the posts
        xa, xb = sorted((sx * x_in, sx * (x_in - TOP_BRACKET_TAB_X)))
        g.box_between((xa, fy1, z_lo + 0.02), (xb, y0 + POST - 0.004, z_hi - 0.003))
        for z in (z_lo + 0.035, z_hi - 0.025):
            g.cylinder(0.005, 0.004, "X", (sx * (x_in - TOP_BRACKET_TAB_X - 0.002), y0 + 0.026, z), segments=12)
    zc = (z_lo + z_hi) / 2
    origin = (0.0, fy1, zc)
    br = b.part("elevator.top_bracket", g, origin, asm, "bracket_grey", collision="trimesh", source=ASSUMED,
                note="Kyle's 'gray metal bracket with the green circle sticker' at the top of the elevator, against which a "
                     "pin sticks so the elevator cannot move (field experience, 2026-12-11; registry status field_experience, "
                     "EJ variant pin_at_top_bracket). No manual page names it. Candidates, unconfirmed: OSM p.5-19 Figure 5-20 "
                     "item 7 'Elevator Support Bracket' and parts 26J item 7, which is the shark support bracket already in "
                     "elevator.assembly's mesh. Built as an angle bracket across the top of the front opening, under the top "
                     "cover, bolted to the front posts' inner faces: a pin that is not tipped at the shovel cam rides up into "
                     f"its flange ({TOP_BRACKET_FLANGE_Y[0] * 1000:.0f} mm behind the front plane; a carried pin's front is 7 mm "
                     "behind it), while empty trays and tipped pins stay clear. The green circle sticker (mesh_01) is on the "
                     "flange's rear face, seen from the back of the machine with the rear guard removed. Place, shape and "
                     "sizes are gameplay_assumption.")
    sticker = Geo().cylinder(STICKER_R, STICKER_T, "Y", (0.0, fy1 + STICKER_T / 2, zc), segments=32)
    b.extra_mesh(br, 1, sticker, "sticker_green")


def _rear_guard(ctx: Ctx, asm: object) -> None:
    b, L = ctx.b, ctx.L
    hx, y1 = L.elevator_half_x, L.elevator_y1
    zb, zt = L.elevator_bottom_z, L.elevator_top_z
    px = hx - POST / 2
    ya, yb = y1 + GUARD_GAP, y1 + GUARD_GAP + GUARD_T             # the sheet
    xo = hx + GUARD_GAP + GUARD_T                                 # outer face of the side flanges
    z0, z1 = zb + GUARD_BOTTOM_DZ, zt + GUARD_GAP + GUARD_T
    g, trim, grips = Geo(), Geo(), Geo()
    # PARTS 5N items 6-7 show a mesh upper guard over a separate lower
    # panel. Keep the simulation's single detachable unit and collision
    # envelope, with a real wire opening to see the return run through.
    wx, wz0, wz1 = 0.259, 1.095, z1 - 0.075
    g.box_between((-xo, ya, z0), (xo, yb, wz0))
    g.box_between((-xo, ya, wz1), (xo, yb, z1))
    for sx in (-1, 1):
        xa, xb = sorted((sx * wx, sx * xo))
        g.box_between((xa, ya, wz0), (xb, yb, wz1))
        trim.box((0.018, 0.006, wz1 - wz0), (sx * (wx + 0.009), yb + 0.003, (wz0 + wz1) / 2))
        trim.box((0.012, 0.005, wz0 - z0 - 0.10), (sx * (wx + 0.009), yb + 0.0025, (wz0 + z0) / 2))
    for z in (wz0 - 0.009, wz1 + 0.009):
        trim.box((wx * 2 + 0.036, 0.006, 0.018), (0, yb + 0.003, z))
    for i in range(-13, 14):
        grips.box((0.003, 0.002, wz1 - wz0 + 0.004), (i * wx / 14, yb + 0.002, (wz0 + wz1) / 2))
    for i in range(1, 18):
        grips.box((2 * wx + 0.006, 0.002, 0.003), (0, yb + 0.004, wz0 + i * (wz1 - wz0) / 18))
    for sx in (-1.0, 1.0):                                                           # side return flanges
        xa, xb = sorted((sx * (hx + GUARD_GAP), sx * xo))
        g.box_between((xa, y1 - GUARD_FLANGE, z0), (xb, yb, z1))
    g.box_between((-xo, y1 - GUARD_FLANGE, zt + GUARD_GAP), (xo, yb, z1))           # top return flange
    fasteners = [(sx * px, z) for sx in (-1.0, 1.0) for z in (z0 + 0.06, (z0 + z1) / 2, z1 - 0.06)]
    for x, z in fasteners:                                                           # quick-lock fastener heads
        trim.cylinder(0.013, 0.002, "Y", (x, yb + 0.001, z), segments=16)
        trim.cylinder(0.009, 0.005, "Y", (x, yb + 0.0045, z), segments=16)
        grips.box((0.003, 0.001, 0.012), (x, yb + 0.0075, z))
    handles = []
    for sx in (-1.0, 1.0):                                                           # two handles
        x = sx * GUARD_HANDLE_X
        zl, zh = GUARD_HANDLE_Z
        g.polyline_tube([(x, yb, zl), (x, yb + 0.035, zl), (x, yb + 0.035, zh), (x, yb, zh)], 0.006, 10)
        grips.cylinder(0.010, zh - zl - 0.01, "Z", (x, yb + 0.035, (zh + zl) / 2), segments=12)
        for z in (zl, zh):
            trim.cylinder(0.015, 0.005, "Y", (x, yb + 0.0025, z), segments=12)
        handles.append([round(x, 4), round(yb + 0.035, 5), round((zl + zh) / 2, 4)])
    origin = (0.0, ya, (z0 + z1) / 2)
    gd = b.part("elevator.rear_guard", g, origin, asm, "guard_steel", collision="box",
                source=ref(ctx, "elevator.rear_guard", "38"),
                note="The guard on the back of the elevator assembly, removed at step 2 and re-installed at step 5 of 'Clearing "
                     "an Elevator Jam' (GS-X OM p.38); OM p.12 item 3 'Elevator Guard' (Advanced (CE) guards); parts 36N item 7 "
                     "'Elevator Guard', 4N item 7 'Elevator Rear Guard Assembly'. Not interlocked: no page says so (OM p.12 and "
                     "p.28 name the rear doors, the masking unit and the photo sensors). One removable panel combining "
                     "a mesh upper and sheet lower section (adapted from PARTS 5N items 6, 7), from "
                     f"{GUARD_BOTTOM_DZ:.2f} m above the elevator foot to the top cover, with side and top return flanges round "
                     "the rear posts, six quick-lock fasteners on the posts (parts 36N items 8, 9 and 11: Quick Lock Assembly, Retainer, Pan Head) and two handles. It "
                     "replaces the static rear top sheet the frame had, so with it removed the return run, the drive shaft and "
                     "elevator.top_bracket are open to view and reach from behind. Sizes, fasteners and handles are "
                     "gameplay_assumption. A separate body (its own convex collider) so Godot can lift it off and put it back.")
    b.extra_mesh(gd, 1, trim, "machined_steel")
    b.extra_mesh(gd, 2, grips, "plastic_black")
    b.pivot(gd, pivot("linear", "Y", 0.0, GUARD_LIFT_OFF, "m",
                      "installed on the rear posts (registry: connection_status 'connected'); OM p.38 step 5 'Re-install all guards'",
                      ref(ctx, "elevator.rear_guard", "38"),
                      note="Removal: straight back (+Y, toward the mechanic) off the quick-lock fasteners; past travel max "
                           "the guard is free and Godot detaches it (connection_status 'disconnected', EJ.json), carries or "
                           "sets it down, and re-installs it by the reverse move. The removal is OM p.38 step 2 / step 5; "
                           "direction and travel are gameplay_assumption. No action: Godot drives it.",
                      removable=True, detach_after_m=GUARD_LIFT_OFF,
                      state_field="connection_status", installed_value="connected", removed_value="disconnected",
                      handles=handles, interlocked=False))
