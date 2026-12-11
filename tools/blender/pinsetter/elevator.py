"""The pin elevator (4 registry components).

The elevator takes pins from the transport band and lifts them to the shark. Two pin feed deflectors
at the bottom funnel pins into the opening; 14 shovels on two parallel chains rotate continuously
around the elevator, V-belt driven by the distributor motor; pin deflectors and a pair of centering
wedges position each pin; at the top a shovel guide on the right side tips the shovel so the pin
rolls onto the shark (OSM p.1-10, Figure 1-6). The EC switch on the left rear frame is pulsed by the
shovel rollers (OSM p.2-5, Figure 2-3); the status (trouble) light is on top (OSM Figures 1-6, 1-7;
GS-TS p.6-3). The chain loop is sized as the short-pit chain, 3556 mm with shovel pins (PARTS p.8A,
item 33). That variant choice is a gameplay_assumption: the Layout's elevator height fits it, while
assets/dimensions.json records the 4318 mm chain of the Elevator Drive/Lift Assembly (PARTS p.4A), which would
not fit.

Hierarchy (carriage pattern, common.py). ``elevator.assembly`` is the static frame; its
``elevator.assembly__pivot`` empty sits on the elevator drive shaft at the top, and
``elevator.shovel`` (all 14 shovels, with both chains as ``elevator.shovel__mesh_01``) rides it. The EC
switch and the trouble light are direct children of the assembly. The shovels and chains circulate:
they get pivot records and no action (a rigid transform of a loop would be a faked animation).

Positions come from the Layout (elevator_y0/y1, elevator_half_x, elevator_bottom_z, elevator_top_z,
figure estimates); everything inside the elevator is a gameplay_assumption sized from OSM Figures
1-6, 1-7 and 2-3.
"""

from __future__ import annotations

import math

from bslib.build import Geo
from pinsetter.common import MOTIONS, OSM, Ctx, Vec, actuator_geo, doc, pivot, ref, switch_geo

POST = 0.04               # frame tube (assumption)
SPROCKET_R = 0.056        # chain pitch radius: ~22 teeth of 5/8 in chain (assumption; tooth count not printed)
CHAIN_X = 0.25            # the two chains, |x| (figure estimate, Figure 1-6)
SHOVEL_HALF_X = 0.23      # shovel tray half width (Figure 1-6: a shovel spans nearly the inner frame)
SHOVEL_DEPTH = 0.10       # tray depth out from the chain line (assumption)
ROLLER_X = 0.275          # shovel shaft rollers that pulse the EC switch (Figure 2-3), |x|
SHOVELS = 14              # OSM p.1-10
CHAIN_LOOP = 3.556        # gameplay_assumption: the short-pit chain of PARTS p.8A item 33 (see the docstring)
SHOVEL_PHASE = 0.03       # arc length of shovel 01 above the start of the lifting run (assumption)


def _box(g: Geo, a: Vec, c: Vec) -> None:
    """A box between two opposite corners given in any order."""
    g.box_between(tuple(min(a[i], c[i]) for i in range(3)), tuple(max(a[i], c[i]) for i in range(3)))


def _loop_point(s: float, y_f: float, y_r: float, z_b: float, z_t: float, r: float) -> tuple[float, float, str]:
    """(y, z, segment) of arc length ``s`` around the chain loop. s = 0 is the bottom of the lifting
    (pit-facing, front) run; the loop runs up the front, over the top sprocket, down the rear and
    round the bottom sprocket."""
    straight = z_t - z_b
    arc = math.pi * r
    yc = (y_f + y_r) / 2
    s %= 2 * straight + 2 * arc
    if s < straight:
        return y_f, z_b + s, "front"
    s -= straight
    if s < arc:
        a = math.pi - s / r  # from the front (-Y side) over the top to the rear
        return yc + r * math.cos(a), z_t + r * math.sin(a), "top"
    s -= arc
    if s < straight:
        return y_r, z_t - s, "rear"
    s -= straight
    a = -s / r
    return yc + r * math.cos(a), z_b + r * math.sin(a), "bottom"


def _shovel(g: Geo, y: float, z: float, seg: str) -> None:
    """One pin shovel with its shaft and rollers, the shaft on the chain line at (y, z)."""
    hx = SHOVEL_HALF_X
    g.cylinder(0.008, 2 * ROLLER_X, "X", (0.0, y, z), segments=10)              # shovel shaft
    for sx in (-1.0, 1.0):
        g.cylinder(0.02, 0.016, "X", (sx * ROLLER_X, y, z), segments=16)        # shovel roller
    if seg == "front":
        # lifting run: a tray reaching forward (toward the pit) with a lip at its front edge
        g.box_between((-hx, y - SHOVEL_DEPTH, z - 0.004), (hx, y - 0.008, z + 0.004))
        g.box_between((-hx, y - SHOVEL_DEPTH, z + 0.004), (hx, y - SHOVEL_DEPTH + 0.008, z + 0.03))
        g.box_between((-hx, y - 0.012, z - 0.004), (hx, y - 0.004, z + 0.035))
        for sx in (-1.0, 1.0):  # side cheeks
            g.box_between((sx * hx - 0.004, y - SHOVEL_DEPTH, z), (sx * hx + 0.004, y - 0.008, z + 0.03))
    else:
        # return run: the tray hangs down behind the chain (pivoting lever, PARTS p.8A item 41)
        g.box_between((-hx, y + 0.012, z - SHOVEL_DEPTH), (hx, y + 0.02, z - 0.008))
        g.box_between((-hx, y + 0.02, z - SHOVEL_DEPTH), (hx, y + 0.04, z - SHOVEL_DEPTH + 0.008))
        g.box_between((-hx, y + 0.004, z - 0.012), (hx, y + 0.012, z + 0.004))


def build(ctx: Ctx) -> None:
    b, L = ctx.b, ctx.L
    M = MOTIONS

    def R(cid: str, page: str | None = None) -> dict[str, object]:
        return ref(ctx, cid, page)

    hx = L.elevator_half_x
    y0, y1 = L.elevator_y0, L.elevator_y1
    zb, zt = L.elevator_bottom_z, L.elevator_top_z
    yc_frame = (y0 + y1) / 2
    z_open = L.band_z + 0.08  # the lower front stays open above the transport band (pins enter here)

    # chain loop: lifting run at the front, return run at the rear
    r = SPROCKET_R
    y_f = y0 + 0.115
    y_r = y_f + 2 * r
    y_c = (y_f + y_r) / 2
    z_ts = zt - 0.13                                    # elevator drive shaft (OSM Figure 1-6 item 1)
    z_bs = z_ts - (CHAIN_LOOP - 2 * math.pi * r) / 2    # lower (deflection) chain gear
    shaft = (0.0, y_c, z_ts)

    # -- elevator.assembly: the static frame --------------------------------------------------
    g = Geo()
    px = hx - POST / 2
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
    g.box_between((-hx, y1 - 0.006, zt - 0.32), (hx, y1, zt))                             # rear top sheet
    for z in (zb + 0.10, 0.20, 0.78):                                                      # rear ties, behind the shovels, clear of EC
        g.box_between((-px, y1 - 0.02, z), (px, y1, z + 0.03))
    g.box_between((-px, y0, z_open), (px, y0 + 0.02, z_open + 0.02))                      # lower pan guide
    # drive shaft with the upper chain sprockets; the lower (deflection) chain gears
    g.cylinder(0.015, 2 * hx, "X", shaft, segments=16)
    g.cylinder(0.012, 2 * px, "X", (0.0, y_c, z_bs), segments=16)
    for sx in (-1.0, 1.0):
        g.gear(r, 0.01, 22, "X", (sx * CHAIN_X, y_c, z_ts))
        g.gear(r, 0.01, 22, "X", (sx * CHAIN_X, y_c, z_bs))
    # chain tensioner on the left top (Figure 1-6 item 16)
    g.box_between((-hx - 0.012, y_c - 0.05, z_ts - 0.12), (-hx, y_c + 0.05, z_ts + 0.08))
    # shovel guide on the right side at the top (OSM p.1-10; Figure 1-6 item 4): a curved cam strip
    # that the shovel rollers run against where the shovels tip toward the shark
    guide = [(y_f - 0.03, z_ts - 0.30), (y_f - 0.03, z_ts - 0.12), (y_f - 0.005, z_ts - 0.02), (y_c, z_ts + r + 0.03)]
    for (ya, za), (yb, zb2) in zip(guide, guide[1:]):
        g.rod((0.292, ya, za), (0.292, yb, zb2), 0.006, segments=8)
    g.box_between((0.287, y_f - 0.04, z_ts - 0.30), (px - POST / 2, y_f - 0.02, z_ts - 0.27))
    # pin centering wedges (upper) and pin deflectors (lower), beside the shovel trays on the front
    for sx in (-1.0, 1.0):
        xi, xo = sx * (SHOVEL_HALF_X + 0.008), sx * (px - POST / 2)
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
    zc = L.shark_center[2]
    g.box_between((-hx, y0 - 0.02, zc - 0.175), (hx, y0, zc - 0.155))
    for sx in (-1.0, 1.0):
        g.box_between((sx * 0.17 - 0.015, y0 - 0.14, zc - 0.175), (sx * 0.17 + 0.015, y0 - 0.02, zc - 0.155))
        xa, xb = sorted((sx * hx, sx * L.frame_x_c))  # ends on the rear face of the frame's rear post
        g.box_between((xa, y0 - 0.03, zt - 0.17), (xb, y0, zt - 0.15))
    # strap down the front of the top housing that carries the pin count switch arm (shark.py)
    g.box_between((-0.015, y0, zc + 0.30), (0.015, y0 + 0.006, zt))  # stays ahead of the shovel lips (y0 + 0.015)
    asm = b.part("elevator.assembly", g, (0.0, yc_frame, zb), ctx.obj("pinsetter.assembly"), "painted_steel",
                 collision="trimesh", source=R("elevator.assembly"),
                 note="Static elevator frame (OSM p.1-10, Figures 1-6 and 1-7): posts, top housing, drive shaft and chain "
                      "sprockets, shovel guide (right, top), centering wedges and pin deflectors, pin feed deflectors, the "
                      "shark support bracket (Z bracket, PARTS p.8A item 75) and lateral ties to the drive frame "
                      "(gameplay_assumption). Origin on the foot centre. Envelope from the Layout (figure estimates); every detail is a gameplay_assumption. The lower front is open above "
                      "the transport band.")
    car = b.pivot_empty(asm, shaft)
    b.pivot(asm, pivot("rotary", "-X", 0.0, 360.0, "deg", "home (distributor motor off)", M["elevator.turn"],
                       note="Carriage = elevator.assembly__pivot on the elevator drive shaft. Rotation about -X lifts the "
                            "pit-facing run (pins enter at the front and leave at the top front onto the shark, OSM p.1-10). "
                            "The shovels and chains circulate on a loop: do not rotate this carriage rigidly; drive "
                            "elevator.shovel along its chain path instead. The EC switch is pulsed about every 2.5 s "
                            "(OSM p.1-10)."))

    # -- elevator.shovel: the 14 shovels on the carriage, chains as an extra mesh ----------------
    pitch = CHAIN_LOOP / SHOVELS
    sg = Geo()
    first: Vec = (0.0, y_f, z_bs + SHOVEL_PHASE)
    for k in range(SHOVELS):
        sy, sz, seg = _loop_point(SHOVEL_PHASE + k * pitch, y_f, y_r, z_bs, z_ts, r)
        if seg not in ("front", "rear"):
            raise ValueError(f"shovel {k + 1} lands on a sprocket arc; change SHOVEL_PHASE")
        _shovel(sg, sy, sz, seg)
    sh = b.part("elevator.shovel", sg, first, car, "machined_steel", collision="trimesh",
                source=R("elevator.shovel"),
                note="All 14 pin shovels (OSM p.1-10; PARTS p.8A item 35 Pin Shovel Complete), evenly spaced on the "
                     f"{CHAIN_LOOP * 1000:.0f} mm chain ({pitch * 1000:.0f} mm pitch, derived; the short-pit chain length is a "
                     "gameplay_assumption). Origin on shovel 01's shaft at "
                     "the bottom of the lifting run. Lifting-run trays reach toward the pit; return-run trays hang. The "
                     "chains are elevator.shovel__mesh_01. Shapes are gameplay assumptions. Trimesh collision: a hull "
                     "would fill the elevator.")
    chains = Geo()
    for sx in (-1.0, 1.0):
        chains.loop_belt((sx * CHAIN_X, y_c, z_bs), (sx * CHAIN_X, y_c, z_ts), r - 0.005, 0.012, 0.01, "X", segments=12)
    b.extra_mesh(sh, 1, chains, "machined_steel")
    b.pivot(sh, pivot("linear", "Z", 0.0, pitch, "m", "home: shovels evenly spaced, none on a sprocket",
                      M["elevator.shovel"],
                      note="Loop motion, not a rigid one: each shovel follows the chain path (up the pit-facing run, over the "
                           f"drive shaft, down the rear, round the lower gear). Advancing every shovel by one pitch ({pitch:.3f} m, "
                           "derived from the assumed short-pit chain, PARTS p.8A item 33, and OSM p.1-10) restores the rest pose. "
                           "Over the top the shovel guide tips each tray front down (OSM p.1-10); a rigid tray would reach the "
                           "top cover there. A shovel roller pulses the "
                           "EC switch about every 2.5 s (OSM p.1-10). Track 3 drives the shovels and the chain "
                           "(elevator.shovel__mesh_01) along this path; no action is exported."))

    # -- EC switch: left rear frame, pulsed by the shovel rollers (OSM p.2-5, Figure 2-3) --------
    z_ec = zt - 0.34 * (zt - zb)  # about a third of the frame height down from the top (Figure 1-6)
    ec = (-(px - POST / 2 - 0.02), y_r + 0.04, z_ec)  # plate on the inner face of the left rear post
    eg = switch_geo(ec, "-Y", size=(0.02, 0.035, 0.06))
    eg.box_between((ec[0] - 0.02, ec[1] - 0.005, ec[2] - 0.05), (ec[0] - 0.008, ec[1] + 0.005, ec[2] + 0.05))  # switch plate
    eg.merge(actuator_geo((ec[0] + 0.006, ec[1] - 0.0175, ec[2] - 0.02), (0.5, -1.0, -0.2), 0.025, 0.0025))
    b.part("elevator.switch_ec", eg, ec, asm, "switch_body", collision="box",
           source=doc(OSM, "2-5", "Section 2 Elevator Control Switch (EC), Figure 2-3"),
           note="On the left rear frame of the elevator, its lever in the path of the shovel rollers (OSM p.2-5). Must be "
                "pulsed at least once every six seconds while the distributor motor runs, or EJ (GS-TS p.6-12). Height is "
                "a figure estimate (OSM Figures 1-6, 1-7).")

    # -- trouble (status) light: on top of the elevator, toward the left rear --------------------
    tl = (-0.23, y1 - 0.05, zt)
    lg = Geo().cylinder(0.035, 0.016, "Z", (tl[0], tl[1], tl[2] + 0.008), segments=24)
    lg.lathe([(0.03, 0.016), (0.03, 0.035), (0.024, 0.052), (0.012, 0.062), (0.0, 0.065)], segments=24,
             center=tl)
    b.part("elevator.trouble_light", lg, tl, asm, "trouble_light", collision="convex",
           source=R("elevator.trouble_light"),
           note="Flashing red trouble light on top of the elevator assembly, on at a stop (GS-TS p.6-3). OSM calls it the "
                "status light (Figure 1-6 item 17, Figure 1-7 item 1); PARTS p.8A item 90 Trouble Light Assembly. Position "
                "is a figure estimate.")
    ctx.notes.append(f"elevator: x +-{hx:.2f}, y {y0:.3f}..{y1:.3f}, z {zb:.3f}..{zt:.3f}; chain sprockets z {z_bs:.3f} "
                     f"and {z_ts:.3f}, pitch {pitch:.3f}")
