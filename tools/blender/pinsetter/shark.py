"""The shark switch assembly (4 registry components).

Pins tipped off the elevator shovels land on the shark's pin turn wedges, which turn them so they go
onto the round belts bottom first (OSM p.1-13). The pin count switch on top of the elevator counts
each pin, and the electronics energise the shark solenoid as needed so that the shark fin guide sends
the pin to the right side of the distributor (OSM p.1-14, Figure 1-9). Energised, the solenoid flips
the pin guide left; de-energised, a return spring pulls it back so pins go to the left lanes (OSM
p.2-24, Figure 2-21). The turn wedges sit 135 mm from the elevator's rear plate and the shark is
levelled on the elevator support bracket (OSM p.5-19/5-20, Figures 5-20 to 5-22).

Hierarchy (carriage pattern, common.py). The registry makes ``shark.assembly`` movable ("flips to load
pins on the right pin side", GS-TS p.6-16) and its children static. ``shark.assembly`` is the static
shark body (side rails, turn wedges, round-belt pulleys and belts); its ``shark.assembly__pivot``
empty is the fin hinge, and ``shark.pin_guide`` (the shark fin guide: Figure 5-22 labels the fin
"PIN GUIDE") rides it. The solenoid and the pin count switch are direct children of the assembly.

Positions are figure estimates from OSM Figures 1-9, 5-20 and the Safety Working Areas views
(scaled by Track 2), shifted with the layout's raised distributor: z is measured from
``L.shark_center``. Every size is a gameplay_assumption.
"""

from __future__ import annotations

import math

from bslib.build import Geo
from pinsetter.common import MOTIONS, OSM, Ctx, Vec, doc, pivot, ref, solenoid_geo, switch_geo

SHARK_HALF_X = 0.17     # side rails, half width (figure estimate: plan wedge span ~0.35 m)
RAIL_T = 0.008          # side plate thickness (assumption)
BELT_X = 0.035          # the two round belts, either side of the centre line (figure estimate)
PULLEY_R = 0.03         # round-belt pulleys (assumption)
FIN_LEN = 0.22          # shark fin guide length (figure estimate, Figure 1-9)
FIN_T = 0.01            # fin plate thickness (assumption)
FIN_REST_DEG = 12.0     # de-energised: fin tail held to the right (+X) by the return spring (assumption)
FIN_FLIP_DEG = 24.0     # energised: the tail swings to the left of the centre line (assumption)


def _rot_z(p: Vec, c: Vec, deg: float) -> Vec:
    """``p`` rotated about the vertical axis through ``c`` by ``deg`` (right-handed, +Z up)."""
    a = math.radians(deg)
    dx, dy = p[0] - c[0], p[1] - c[1]
    return (c[0] + dx * math.cos(a) - dy * math.sin(a), c[1] + dx * math.sin(a) + dy * math.cos(a), p[2])


def build(ctx: Ctx) -> None:
    b, L = ctx.b, ctx.L
    M = MOTIONS
    H = L.H

    def R(cid: str, page: str | None = None) -> dict[str, object]:
        return ref(ctx, cid, page)

    cx, cy, zc = L.shark_center
    hx = SHARK_HALF_X
    y_front = H + 1.22            # just behind the distributor frame's rear end (L.dist_y1 = H + 1.20)
    y_rear = L.elevator_y0 - 0.01  # the turn wedges' upper rear corners, just ahead of the elevator
    z_pulley = zc - 0.10          # round-belt pulley axes; belt tops at zc - 0.07 (figure estimate)
    z_rail0, z_rail1 = zc - 0.14, zc - 0.02
    y_pf, y_pr = y_front + 0.035, H + 1.66  # front and rear round-belt pulleys

    # -- shark.assembly: the static shark body -------------------------------------------------
    g = Geo()
    for sx in (-1.0, 1.0):
        x = sx * hx
        g.box_between((x - RAIL_T / 2, y_front, z_rail0), (x + RAIL_T / 2, y_rear - 0.02, z_rail1))  # side plate
        g.box_between((x - 0.015, y_front, z_rail0 - 0.015), (x + 0.015, y_rear - 0.02, z_rail0))   # bottom flange
    for y in (y_front + 0.01, H + 1.45, y_rear - 0.03):   # cross members under the belts
        g.box_between((-hx, y - 0.01, z_rail0 - 0.015), (hx, y + 0.01, z_rail0 + 0.01))
    for y in (y_pf, y_pr):                                 # pulley shafts and the round-belt pulleys
        g.cylinder(0.008, 2 * hx, "X", (0.0, y, z_pulley), segments=12)
        for sx in (-1.0, 1.0):
            g.cylinder(PULLEY_R, 0.016, "X", (sx * BELT_X, y, z_pulley), segments=20)
    # Pin turn wedges, one either side of the centre line (OSM Figures 5-20/5-21): a plate whose top
    # slopes up toward the upper rear corner by the elevator.
    for sx in (-1.0, 1.0):
        x0, x1 = sx * 0.075 - 0.006, sx * 0.075 + 0.006
        ya, yb = H + 1.67, y_rear
        za = zc - 0.06
        g.hexahedron([(x0, ya, za), (x1, ya, za), (x1, yb, za), (x0, yb, za),
                      (x0, ya, zc + 0.06), (x1, ya, zc + 0.06), (x1, yb, zc + 0.14), (x0, yb, zc + 0.14)])
        g.box_between((sx * 0.075 - 0.03, ya, za - 0.012), (sx * 0.075 + 0.03, yb, za))  # wedge foot
        g.box_between((min(sx * 0.075, sx * hx), yb - 0.03, za - 0.012), (max(sx * 0.075, sx * hx), yb - 0.01, za))  # tie to rail
    sc = (0.07, y_front + 0.05, zc - 0.17)  # shark solenoid centre (see below)
    # Fin hinge support: a bar from the left rail under the belts' lower runs, and the vertical hinge pin
    # rising between the two belts to the fin's boss (hinge position is a gameplay_assumption).
    hy0 = y_front + 0.065
    g.box_between((-hx, hy0 - 0.01, z_rail0 - 0.02), (0.012, hy0 + 0.01, z_rail0 + 0.002))
    g.cylinder(0.005, (zc - 0.05) - (z_rail0 + 0.002), "Z", (0.0, hy0, ((zc - 0.05) + (z_rail0 + 0.002)) / 2), segments=12)
    g.box_between((sc[0] - 0.03, sc[1] - 0.025, sc[2] - 0.03), (sc[0] + 0.03, sc[1] + 0.025, sc[2] - 0.022))  # its plate
    g.box_between((sc[0] + 0.024, y_front, sc[2] - 0.03), (sc[0] + 0.03, sc[1] + 0.006, z_rail0 - 0.015))  # hanger
    # Shark drive gear on the front pulley shaft. In the machine it meshes with the rear distributor
    # shaft gear with a 1-2 mm tooth gap (OSM p.5-19, Figure 5-20 items 8 and 9). In this build it does
    # NOT reach that gear: the Layout's shark_center puts the round belts ~0.12 m below the distributor's
    # rear shaft (distributor.py SHAFT_DZ), a cross-module layout issue. Side and size are gameplay assumptions.
    g.gear(0.04, 0.014, 16, "X", (hx - 0.03, y_pf, z_pulley))
    asm = b.part("shark.assembly", g, (cx, cy, zc), ctx.obj("pinsetter.assembly"), "painted_steel",
                 collision="trimesh", source=R("shark.assembly"),
                 note="Static shark body: side rails, pin turn wedges (OSM p.1-13, p.5-19 Figure 5-20), round-belt "
                      "pulleys and the shark drive gear. The drive gear does not reach the rear distributor shaft gear in "
                      "this build (round belts ~0.12 m below the rear shaft; Layout issue). Origin on L.shark_center. The moving part is the fin guide, on "
                      "the carriage shark.assembly__pivot. Every size and position is a gameplay_assumption from figure "
                      "estimates (OSM Figures 1-9, 5-20).")
    belts = Geo()
    for sx in (-1.0, 1.0):
        belts.loop_belt((sx * BELT_X, y_pf, z_pulley), (sx * BELT_X, y_pr, z_pulley), PULLEY_R, 0.012, 0.006, "X")
    b.extra_mesh(asm, 1, belts, "belt_rubber")

    # -- the fin guide hinge (carriage) and the fin ---------------------------------------------
    # The fin stands between the two round belts. Its hinge is at its front (downstream) end and its
    # tail points rearward at the incoming pins: with the tail held right (rest) a pin passes on its
    # left and goes to the left lanes; flipped left, pins pass on its right (OSM p.2-24).
    hinge = (0.0, y_front + 0.065, zc - 0.055)  # fin bottom clears the belt tops (zc - 0.064); behind the pulley shaft
    car = b.pivot_empty(asm, hinge)
    b.pivot(asm, pivot("rotary", "Z", 0.0, FIN_FLIP_DEG, "deg",
                       "de-energised: return spring holds the fin guide so pins go to the left lanes (OSM p.2-24)",
                       M["shark.flip"],
                       note="Carriage = shark.assembly__pivot, the shark fin guide's hinge. Positive rotation about +Z "
                            "swings the fin's tail to the left (-X), the energised 'flip left' that sends a pin to the "
                            "right (10 pin) side (OSM p.2-24). Hinge position, rest angle and travel are gameplay "
                            "assumptions."))
    b.action(car, "flip_left", "rotation_euler", 2, [(1, 0.0), (5, FIN_FLIP_DEG), (20, FIN_FLIP_DEG), (26, 0.0)],
             description="Shark solenoid energised: the fin guide flips left to send a pin to the right side of the "
                         "distributor, then the return spring pulls it back (L-R-L-L-R pattern).",
             source=M["shark.flip"])
    hy = hinge[1]
    tail_y = hy + FIN_LEN
    zb = hinge[2]
    corners: list[Vec] = []
    for z_top_front, z_top_tail, level in ((None, None, "bottom"), (zc + 0.06, zc - 0.02, "top")):
        zf = zb if level == "bottom" else z_top_front
        zt = zb if level == "bottom" else z_top_tail
        assert zf is not None and zt is not None
        for p in ((-FIN_T / 2, hy, zf), (FIN_T / 2, hy, zf), (FIN_T / 2, tail_y, zt), (-FIN_T / 2, tail_y, zt)):
            corners.append(_rot_z(p, hinge, -FIN_REST_DEG))
    fin = Geo().hexahedron(corners)
    fin.cylinder(0.012, 0.05, "Z", (hinge[0], hinge[1], hinge[2] + 0.02), segments=16)  # hinge boss
    b.part("shark.pin_guide", fin, hinge, car, "machined_steel", collision="convex",
           source=doc(OSM, "2-24", "Section 2 Shark Solenoid, Figure 2-21 item 2 Shark Fin Guide"),
           note="The shark fin guide (OSM Figure 1-9 item 2; Figure 5-22 labels the fin 'PIN GUIDE'). Registry movable is "
                "false: it does not move relative to the carriage, which is the assembly's moving part. The mapping rests on "
                "OSM p.2-24 ('Energizing the solenoid will cause the pin guide to flip left', of the Shark Fin guide) and the "
                "Figure 5-22 callout; the fin must be a component because the validator allows no helper mesh under a "
                "__pivot. The static pin guide wedges (Figs 5-21/5-22 item 1, the scout's position H+1.74) are in the "
                "shark.assembly mesh. Shown at rest, tail angled to the right. GS-TS p.6-12 (EL cause 1) names pin jams at "
                "the shark pin guides. Shape is a gameplay_assumption.")

    # -- shark solenoid: under the belts below the fin guide (OSM Figures 1-9, 2-21) -------------
    so = b.part("shark.solenoid", solenoid_geo(sc, "X", 0.022, 0.06), sc, asm, "solenoid_coil", collision="convex",
                source=R("shark.solenoid"),
                note="Shark solenoid below the green belts under the fin guide (OSM p.2-24, Figure 2-21 item 3). Its "
                     "plunger and link pull the fin guide left. Placement is a figure estimate.")
    b.pivot(so, pivot("linear", "-X", 0.0, 0.012, "m", "de-energised (return spring holds the guide)",
                      doc(OSM, "2-24", "Section 2 Shark Solenoid"),
                      note="Energising flips the pin guide left (OSM p.2-24); plunger stroke is a gameplay_assumption."))
    # The solenoid link (it moves with the plunger) runs toward the fin hinge.
    link = Geo().box_between((sc[0] - 0.085, sc[1] - 0.005, sc[2] - 0.005), (sc[0] - 0.035, sc[1] + 0.005, sc[2] + 0.005))
    b.extra_mesh(so, 1, link, "machined_steel")

    # -- pin count switch: on the top of the elevator, centred over the shark entry ---------------
    # It hangs from a bracket on the elevator front (elevator.py) under the drive frame's rear cross
    # tube; the actuator rod reaches down between the pin guide wedges (OSM p.5-18, Figure 5-19).
    pc = (0.0, L.elevator_y0 - 0.085, zc + 0.28)
    sw = switch_geo(pc, "-Z", size=(0.03, 0.04, 0.06))
    sw.box_between((pc[0] - 0.012, pc[1] - 0.004, pc[2] - 0.045), (pc[0] + 0.012, pc[1] + 0.012, pc[2] - 0.035))  # clamp
    sw.rod((pc[0], pc[1] + 0.004, pc[2] - 0.04), (pc[0], pc[1] + 0.004, zc + 0.14 + 0.078), 0.0025)  # actuator rod
    sw.box_between((pc[0] - 0.012, pc[1] - 0.02, pc[2] + 0.03), (pc[0] + 0.012, L.elevator_y0, pc[2] + 0.036))  # mount arm
    b.part("shark.pin_count_switch", sw, pc, asm, "switch_body", collision="box",
           source=doc(OSM, "2-15", "Section 2 Pin Count Switch, Figure 2-13"),
           note="Mounted on the top of the elevator (OSM p.2-15; p.1-14) but parented to shark.assembly as the registry "
                "requires. Actuator rod tip ~78 mm above the turn wedge tops (OSM Figure 5-19 prints 75-80 mm; the "
                "reference faces are a figure reading). It counts each pin as it leaves the elevator (OSM p.2-15); held "
                "closed it gives EL (GS-TS p.6-5 Table 6-1, p.6-12).")
    ctx.notes.append(f"shark: x +-{hx:.2f}, y {y_front:.3f}..{y_rear:.3f}, z {z_rail0 - 0.015:.3f}..{zc + 0.14:.3f}; "
                     f"fin hinge {tuple(round(c, 3) for c in hinge)}")
