"""The shark switch assembly (5 registry components).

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
"PIN GUIDE") rides it. The solenoid, its linkage (``shark.solenoid_linkage``, Kyle's white stick: see
``_solenoid_linkage``) and the pin count switch are direct children of the assembly.

Positions are figure estimates from OSM Figures 1-9, 5-20 and the Safety Working Areas views
(scaled by Track 2), shifted with the layout's raised distributor: z is measured from
``L.shark_center``. Every size is a gameplay_assumption, except the pin turn wedges, whose shape is a
figure estimate (see ``_turn_wedge``); their length is what the Layout leaves behind the fin guide.
"""

from __future__ import annotations

import math
from typing import Any

from bslib.build import Geo
from pinsetter.common import MOTIONS, OSM, SCROLL_PITCH, Ctx, Vec, doc, pivot, ref, solenoid_geo, switch_geo
from pinsetter.layout import (DIST_REAR_GEAR_R, DIST_SHAFT_DZ, SHARK_AXLE_DROP, SHARK_BELT_DROP,
                               SHARK_BELT_T, SHARK_HALF_X, SHARK_PULLEY_R as PULLEY_R)

RAIL_T = 0.008          # side plate thickness (assumption)
# The outboard pair shares the drive and bridges the lateral step to the
# distributor's innermost cords at 115 mm (simulation addition).
BELT_XS = (-0.075, -0.035, 0.035, 0.075)
DRIVE_GEAR_R = 0.034375 # 22 teeth opposite the 32-tooth rear gear (gameplay_assumption)
FIN_LEN = 0.22          # shark fin guide length (figure estimate, Figure 1-9)
FIN_T = 0.01            # fin plate thickness (assumption)
FIN_REST_DEG = 12.0     # de-energised: fin tail held to the right (+X) by the return spring (assumption)
FIN_FLIP_DEG = 24.0     # energised: the tail swings to the left of the centre line (assumption)

# Pin turn wedges (OSM p.5-19 Figure 5-20, p.5-18 Figure 5-19, p.1-13 Figure 1-8). No size is printed.
WEDGE_X_IN = 0.069      # throat at the rear notch
# Estimated clearance for the trailing crown as the fin steers the base onto
# the outer cords. Keep the elevator end and the two prongs at their old width.
WEDGE_JOIN_X = 0.110
WEDGE_EXIT_X = 0.136
WEDGE_FLARE_LENGTH = 0.08
WEDGE_T = 0.022         # strip thickness (figure estimate, Figure 1-8 plan)
WEDGE_WALL = 0.012      # wall thickness at the flare's top edge (gameplay_assumption)
WEDGE_FIN_GAP = 0.05    # the strips' front ends stand this far behind the fin guide's tail (figure estimate, OSM p.1-14
                        # Figure 1-9: the wedge ends upstream of the fin guide by about 1/5 of the wedge's length). A
                        # pin (0.121 m, pin.max_diameter) does not fit between the fin's tail and a strip beside it.
WEDGE_LOBE_X = 0.155    # outer tip of the flare's lobe (figure estimate, Figure 1-8: span over both lobes ~1.1 x the
                        # inner lanes' centre spacing)
WEDGE_REF_DZ = 0.14     # the wedge top edge under the pin count switch rod, above L.shark_center (gameplay_assumption)
WEDGE_PEAK_DZ = 0.045   # the tall peak above that edge (figure estimate, Figures 5-19/5-20 side views)
WEDGE_TOP_DZ = -0.015   # the strip's top surface at the flare, relative to that edge (figure estimate, Figures 5-19/5-20)
WEDGE_RISE_DEG = 2.0    # the wedge tops rise toward the front (OSM p.5-20: "Approximately 2 degrees")
SWITCH_ROD_GAP = 0.02   # switch rod to the tall peak's rear corner (OSM p.5-18 Figure 5-19 prints 20 mm; the faces are a figure reading)


def _rot_z(p: Vec, c: Vec, deg: float) -> Vec:
    """``p`` rotated about the vertical axis through ``c`` by ``deg`` (right-handed, +Z up)."""
    a = math.radians(deg)
    dx, dy = p[0] - c[0], p[1] - c[1]
    return (c[0] + dx * math.cos(a) - dy * math.sin(a), c[1] + dx * math.sin(a) + dy * math.cos(a), p[2])


def _lerp(a: Vec, c: Vec, t: float) -> Vec:
    return (a[0] + (c[0] - a[0]) * t, a[1] + (c[1] - a[1]) * t, a[2] + (c[2] - a[2]) * t)


def _loft(g: Geo, sections: list[list[Vec]]) -> None:
    """A closed solid through four-cornered cross-sections (each: inner bottom, outer bottom, outer top,
    inner top). The side faces are triangles, so a section may twist against the next."""
    verts = [p for sec in sections for p in sec]
    faces: list[tuple[int, ...]] = [(3, 2, 1, 0)]
    for i in range(len(sections) - 1):
        a, c = 4 * i, 4 * (i + 1)
        for k in range(4):
            k2 = (k + 1) % 4
            faces += [(a + k, a + k2, c + k2), (a + k, c + k2, c + k)]
    last = 4 * (len(sections) - 1)
    faces.append((last, last + 1, last + 2, last + 3))
    g.raw(verts, faces)


def _turn_wedge(g: Geo, sx: float, y_front: float, y_rear: float, rod_y: float, z_bottom: float, z_ref: float) -> None:
    """One pin turn wedge on the ``sx`` side of the centre line. The two are drawn symmetric about the
    centre line (OSM p.5-18 Figure 5-19 top view, p.1-13 Figure 1-8; PARTS p.27J, p.26J "L.H./R.H. Pin
    Guide Wedge").

    Three joined pieces, all figure estimates:
    - a strip beside the round belts, narrow in plan (Figure 1-8, Figure 5-19 top view) and with a level
      top (side: Figures 5-19/5-20), which rises about 2 degrees toward the front (OSM p.5-20);
    - the flare's tall part behind the strip: its peak is at the rear and its top edge falls toward the
      front (side: Figures 1-9, 5-19, 5-20), and in plan the wedge has an outward lobe there (Figures
      1-8, 5-19 top view). Built as one wall leaning from the strip's foot line out to the lobe, which
      is an inference: no figure shows the lean;
    - the flare's rear part: a lower prong running back to the upper rear corner (Figure 5-20 item 2),
      its top edge dropping toward the tall peak so the two leave a V notch (Figures 5-21/5-22, PARTS
      p.27J inset).
    That the tall peak is the outward lobe is likewise an inference from comparing the side and plan views.
    ``z_ref`` is the prong's top edge under the pin count switch rod (``rod_y``); the tall peak's rear
    corner is SWITCH_ROD_GAP ahead of the rod (Figure 5-19).
    """
    def P(x: float, y: float, z: float) -> Vec:
        return (sx * x, y, z)

    def section(y: float, zb: float, x_top_in: float, z_top: float, x_bot_in: float = WEDGE_X_IN,
                wall: float = WEDGE_WALL) -> list[Vec]:
        pts = [P(x_bot_in, y, zb), P(x_bot_in + WEDGE_T, y, zb), P(x_top_in + wall, y, z_top), P(x_top_in, y, z_top)]
        return pts if sx > 0 else [pts[1], pts[0], pts[3], pts[2]]

    y_notch = rod_y - SWITCH_ROD_GAP          # the tall peak's upper rear corner
    y_join = y_notch - WEDGE_FLARE_LENGTH
    z_tall_front = z_ref + 0.005              # the tall part's top edge at its front end (figure estimate, Figure 5-20)
    z_top = z_ref + WEDGE_TOP_DZ              # strip top at the flare
    rise = math.tan(math.radians(WEDGE_RISE_DEG)) * (y_join - y_front)
    xi = WEDGE_X_IN
    # strip
    _loft(g, [section(y_front, z_bottom, WEDGE_EXIT_X, z_top + rise, WEDGE_EXIT_X, WEDGE_T),
              section(y_join, z_bottom, WEDGE_JOIN_X, z_top, WEDGE_JOIN_X, WEDGE_T)])
    # tall part: leans out from the strip's foot line to the lobe; peak at the rear, top edge falling toward the front
    x_lobe_in = WEDGE_LOBE_X - WEDGE_WALL
    z_peak = z_ref + WEDGE_PEAK_DZ
    tall_rear = section(y_notch, z_bottom, x_lobe_in, z_peak)
    _loft(g, [section(y_join - 0.002, z_bottom, WEDGE_JOIN_X, z_tall_front, WEDGE_JOIN_X), tall_rear])
    # rear prong: starts on the tall part's rear face, cut at the notch height, and runs back to the upper rear corner
    slope = 0.25                              # top edge rise toward the rear (figure estimate, Figure 5-19 side view)
    z_notch = z_ref - slope * SWITCH_ROD_GAP
    z_corner = z_notch + slope * (y_rear - y_notch)
    f = (z_notch - z_bottom) / (z_peak - z_bottom)
    front = [_lerp(tall_rear[0], tall_rear[3], f), _lerp(tall_rear[1], tall_rear[2], f)]
    if sx < 0:
        front.reverse()
    x_n = abs(front[0][0])                    # inner top corner of the prong at the notch
    x_c = xi + 0.015                          # and at the upper rear corner (figure estimate, Figure 5-19 top view)
    y_mid = y_notch + 0.04                    # behind here the prong's lower edge climbs to the corner (figure estimate, Figure 5-20)
    tip_h = 0.035                             # depth of the prong's blunt rear end (figure estimate, Figure 5-20)
    tip_in = 0.004                            # the rear end's foot stands this far inboard of its top (gameplay_assumption)
    t = (y_mid - y_notch) / (y_rear - y_notch)
    _loft(g, [section(y_notch - 0.002, z_bottom, x_n, z_notch, wall=abs(front[1][0]) - x_n),
              section(y_mid, z_bottom, x_n + (x_c - x_n) * t, z_notch + (z_corner - z_notch) * t),
              section(y_rear, z_corner - tip_h, x_c, z_corner, x_bot_in=x_c - tip_in, wall=WEDGE_WALL)])


# -- shark.solenoid_linkage: the white stick (Kyle, field experience) ------------------------------------------
# Registry (2026-12-11, Kyle approved): the "solenoid linkage" of OSM p.7-5 ("Check the smart shark solenoid and solenoid
# linkage"), parts 28J item 4 "Solenoid Link" (GS-96 Smart Shark, drawn on 29J between the solenoid plunger and the see-saw
# on the fin guide's shaft). The GS-X Smart Shark (parts 30J, drawn on 31J) lists no link; its exploded view draws the solenoid plunger (item 13)
# in line with a Slide (item 7) beside the fin switch (figure reading). This build keeps the solenoid lying along X and
# puts the link where the old link bar of shark.solenoid was: from the coil's -X end toward the fin hinge.
# Whether Kyle's white stick is this link or the pin count switch's actuator (OSM p.5-18 Figure 5-19 item 3, a rod inside
# shark.pin_count_switch's mesh) is an open question (docs/VERIFICATION_LOG.md, conflict 5). Every value below is a
# gameplay_assumption; one block so the part can be moved when Kyle answers.
LINK_X0 = -0.085          # free (fin) end of the stick, from the solenoid centre along X
LINK_X1 = -0.031          # plunger end, 1 mm off the coil's -X face (the coil spans +-0.03)
LINK_W = 0.008            # square section of the stick
LINK_EYE_R = 0.006        # end eyes (pins through them, vertical)
LINK_STROKE = 0.012       # = the solenoid's plunger stroke (shark.solenoid pivot record)
LINK_PICK_PAD = 0.012     # collision box half depth in y, so a ray from the rear finds the thin stick


def _solenoid_linkage(ctx: Ctx, asm: Any, sc: Vec) -> None:
    b = ctx.b
    x0, x1 = sc[0] + LINK_X0, sc[0] + LINK_X1
    eye1 = (x1 - LINK_EYE_R, sc[1], sc[2])          # the plunger end: the link's origin (a point on its travel)
    eye0 = (x0 + LINK_EYE_R, sc[1], sc[2])
    g = Geo().box_between((x0 + LINK_EYE_R, sc[1] - LINK_W / 2, sc[2] - LINK_W / 2),
                          (x1 - LINK_EYE_R, sc[1] + LINK_W / 2, sc[2] + LINK_W / 2))
    for e in (eye0, eye1):
        g.cylinder(LINK_EYE_R, LINK_W + 0.002, "Z", e, segments=16)
    col = Geo().box_between((x0, sc[1] - LINK_PICK_PAD, sc[2] - 0.008), (x1, sc[1] + LINK_PICK_PAD, sc[2] + 0.008))
    lk = b.part("shark.solenoid_linkage", g, eye1, asm, "plastic_white", collision="convex", collision_geo=col,
                source=doc(OSM, "7-5", "Section 7 Preventative Maintenance, Sub-Assembly Preventive Maintenance Inspection, "
                                       "Elevator Assembly ('the smart shark solenoid and solenoid linkage')"),
                note="The shark solenoid linkage (OSM p.7-5; parts 28J item 4 'Solenoid Link', GS-96 Smart Shark, drawn on 29J "
                     "from the solenoid plunger to the see-saw on the fin guide's shaft). The GS-X Smart Shark page (parts 30J, "
                     "drawn on 31J) lists no link; 31J draws the plunger (item 13) in line with a Slide (item 7) (figure reading), so "
                     "the link here lies along X from the plunger end of shark.solenoid toward the fin hinge, where the old link bar "
                     "(shark.solenoid__mesh_01, now removed) was. White plastic and 'pins jam and hold it up' are Kyle's field "
                     "experience (2026-12-11; EL variant pins_hold_solenoid_linkage); whether his white stick is this link or "
                     "the pin count switch's actuator rod (OSM p.5-18 Figure 5-19 item 3, static inside shark.pin_count_switch) "
                     "is open (docs/VERIFICATION_LOG.md conflict 5). The see-saw / slide it drives has no registry ID and is "
                     "not modelled. Size, section and place are gameplay_assumption. Collision: a box padded to "
                     f"{2 * LINK_PICK_PAD * 1000:.0f} mm deep so a pointing ray finds the {LINK_W * 1000:.0f} mm stick.")
    b.pivot(lk, pivot("linear", "-X", 0.0, LINK_STROKE, "m",
                      "de-energised: the return spring holds the guide in its original position, deflecting pins to the left "
                      "distributor lanes (OSM p.2-24)",
                      doc(OSM, "2-24", "Section 2 Shark Solenoid ('Energizing the solenoid will cause the pin guide to flip "
                                       "left'; a return spring pulls it back)"),
                      note="Moves with the shark solenoid's plunger: -X by up to the plunger stroke while the solenoid is "
                           "energised (the fin guide flipped left), back to 0 when the return spring pulls the guide back. "
                           "Travel and direction are gameplay_assumption (the solenoid's own record). No action: play it "
                           "from shark.assembly__flip_left (keyed_from).",
                      driven_by="shark.solenoid",
                      keyed_from={"action": "shark.assembly__flip_left", "rule": "travel_m = stroke_m * fin_angle_deg / flip_deg",
                                  "stroke_m": LINK_STROKE, "flip_deg": FIN_FLIP_DEG},
                      held_by_pins={"variant_id": "pins_hold_solenoid_linkage", "code": "EL",
                                    "hold_travel_m": 0.0,
                                    "source_tag": "field_experience",
                                    "note": "Kyle (2026-12-11): pins jam and hold the white stick up, which keeps the switch "
                                            "closed. Here 'held' only means the travel is clamped at 0 while the solenoid is "
                                            "energised. At this place (under the hinge support bar and the belts' lower runs) no "
                                            "pin can reach the link, and 'up' has no meaning on a part that travels along X, so "
                                            "pin contact cannot be shown on it: open with docs/VERIFICATION_LOG.md conflict 5 "
                                            "(gameplay_assumption)."},
                      open_question="docs/VERIFICATION_LOG.md conflict 5: the white stick may be the pin count switch actuator "
                                    "(OSM p.5-18 Figure 5-19 item 3) instead"))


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
    z_pulley = zc - SHARK_AXLE_DROP
    z_surface = zc - SHARK_BELT_DROP
    z_rail0, z_rail1 = zc - 0.14, z_surface - 0.008
    # Bring the smaller pulley forward between the distributor cords. Locate its shaft
    # by the centreline gears, allowing 1.5 mm tip clearance (OSM p.5-19, Fig 5-20).
    gear_spacing = DIST_REAR_GEAR_R + DRIVE_GEAR_R + 0.0015
    gear_rise = z_pulley - (L.distributor_z + DIST_SHAFT_DZ)
    y_pf = L.dist_rear_shaft_y + math.sqrt(gear_spacing**2 - gear_rise**2)
    y_pr = H + 1.66
    y_hinge = y_front + 0.065               # fin guide hinge; the fin's tail reaches back to y_hinge + FIN_LEN
    z_wedge_ref = zc + WEDGE_REF_DZ         # wedge top edge under the pin count switch rod
    pc_y = L.pin_count_center[1]            # pin count switch body; its actuator rod hangs 4 mm behind
    rod_y = pc_y + 0.004

    # -- shark.assembly: the static shark body -------------------------------------------------
    g = Geo()
    for sx in (-1.0, 1.0):
        x = sx * hx
        g.box_between((x - RAIL_T / 2, y_front, z_rail0), (x + RAIL_T / 2, y_rear - 0.02, z_rail1))  # side plate
        g.box_between((x - 0.015, y_front, z_rail0 - 0.015), (x + 0.015, y_rear - 0.02, z_rail0))   # bottom flange
    for y in (y_front + 0.01, H + 1.45, y_rear - 0.03):   # cross members under the belts
        g.box_between((-hx, y - 0.01, z_rail0 - 0.015), (hx, y + 0.01, z_rail0))
    # The short nose shaft is carried inboard of the distributor's inner pulleys.
    bearing_x = 0.055  # between the two pulleys on each side
    for sx in (-1.0, 1.0):
        g.box_between((sx * bearing_x - 0.005, y_pf - 0.012, z_rail0),
                      (sx * bearing_x + 0.005, y_front + 0.020, z_pulley + 0.013))
    for y, reach in ((y_pf, max(BELT_XS) + 0.012), (y_pr, hx)):
        g.cylinder(0.008, 2 * reach, "X", (0.0, y, z_pulley), segments=12)
        for x in BELT_XS:
            g.cylinder(PULLEY_R, 0.016, "X", (x, y, z_pulley), segments=20)
    # Pin turn wedges, one either side of the centre line (OSM p.1-13 Figure 1-8). Their
    # upper rear corners are at y_rear (OSM p.5-19 Figure 5-20 item 2) and their strips end behind the
    # fin guide's tail (OSM p.1-14 Figure 1-9), so their length is what the Layout leaves between the
    # two. Each stands on a foot tied to the side rail; the foot, the ties and the wedge's bottom level
    # (just above the belt tops) are gameplay assumptions.
    ya = y_hinge + FIN_LEN + WEDGE_FIN_GAP
    wedge_len = y_rear - ya
    za = z_surface + 0.004
    # Leave the moving outer cord and its pulley free below the wedge.
    xf0, xf1 = max(BELT_XS) + 0.010, WEDGE_X_IN + WEDGE_T + 0.01
    for sx in (-1.0, 1.0):
        _turn_wedge(g, sx, ya, y_rear, rod_y, za, z_wedge_ref)
        # Extend the foot outwards with the widened strip. Its inner edge
        # stays outside the rollers underneath.
        def foot(y: float, reach: float) -> list[Vec]:
            lo, hi = sorted((sx * xf0, sx * reach))
            return [(lo, y, za - 0.012), (hi, y, za - 0.012), (hi, y, za), (lo, y, za)]

        notch = rod_y - SWITCH_ROD_GAP
        _loft(g, [foot(ya, WEDGE_EXIT_X + WEDGE_T), foot(notch - WEDGE_FLARE_LENGTH, WEDGE_JOIN_X + WEDGE_T),
                  foot(notch, xf1), foot(y_rear - 0.05, xf1)])
        for yt in (ya + 0.02, y_rear - 0.07):                                                             # ties to the rail
            g.box_between((min(sx * xf1, sx * hx), yt - 0.01, za - 0.012), (max(sx * xf1, sx * hx), yt + 0.01, za))
    sc = (0.07, y_front + 0.05, zc - 0.17)  # shark solenoid centre (see below)
    # The front cross member carries the hinge between the large pulleys.
    # Its pin rises between the two central cords to the fin's boss.
    g.box_between((-0.012, y_front, z_rail0 - 0.02), (0.012, y_hinge + 0.01, z_rail0 + 0.002))
    g.cylinder(0.005, (zc - 0.05) - (z_rail0 + 0.002), "Z", (0.0, y_hinge, ((zc - 0.05) + (z_rail0 + 0.002)) / 2), segments=12)
    g.box_between((sc[0] - 0.03, sc[1] - 0.025, sc[2] - 0.03), (sc[0] + 0.03, sc[1] + 0.025, sc[2] - 0.022))  # its plate
    g.box_between((sc[0] + 0.024, y_front, sc[2] - 0.03), (sc[0] + 0.03, sc[1] + 0.006, z_rail0 - 0.015))  # hanger
    g.gear(DRIVE_GEAR_R, 0.014, 22, "X", (0.0, y_pf, z_pulley))
    asm = b.part("shark.assembly", g, (cx, cy, zc), ctx.obj("pinsetter.assembly"), "painted_steel",
                 collision="trimesh", source=R("shark.assembly"),
                 note="Static shark body: side rails, pin turn wedges, round-belt pulleys and the shark drive gear. "
                      "Pin turn wedges (OSM p.1-13 Figure 1-8 item 9; PARTS p.26J L.H./R.H. Pin Guide Wedge, drawn on "
                      "p.27J): drawn symmetric about the centre line (OSM p.5-18 Figure 5-19 top view), each a strip beside the "
                      "round belts, narrow in plan (OSM p.1-13 Figure 1-8, p.5-18 Figure 5-19 top view) and with a level "
                      "top (p.5-19 Figure 5-20), and a flare at the elevator end: a tall part with its peak at the rear "
                      "(side views: p.5-18 Figure 5-19, p.5-19 Figure 5-20), an outward lobe in plan (p.1-13 Figure 1-8, "
                      "p.5-18 Figure 5-19 top view) and a lower rear prong ending in the upper rear corner (p.5-19 Figure "
                      "5-20 item 2), with a V notch between prong and peak (p.5-18 Figure 5-19; p.5-20 Figures 5-21/5-22). "
                      "Inferences from those views, shown by no figure: the tall part is built as one wall leaning out "
                      "from the strip's foot line, and its peak is the outward lobe. Strip top "
                      "rising 2 degrees toward the front: printed, OSM p.5-20 (set there by tilting the whole shark, which "
                      "is level here). Tall peak's rear corner 20 mm ahead of the pin count switch rod: OSM p.5-18 Figure "
                      "5-19 prints 20 mm, and which faces it spans is a figure reading. The strips end "
                      f"{WEDGE_FIN_GAP} m behind the fin guide's tail (figure estimate: OSM p.1-14 Figure 1-9 draws the "
                      "wedge ending upstream of the fin guide). "
                      f"Wedge length {wedge_len:.3f} m is what the Layout leaves between the elevator front (figure "
                      "estimate) and the fin guide's tail (fin length a figure estimate, hinge position a "
                      "gameplay_assumption): shorter than the figures give (~0.32 m from Figure 1-8 scaled by this "
                      "build's inner lane spacing, ~0.45 m from Figure 5-20 scaled by its printed 135 mm), so the strip "
                      "is under a third of the wedge where the figures draw more than half. "
                      f"Figure estimates: strip thickness {WEDGE_T} m, lobe tip {WEDGE_LOBE_X} m from the centre line, "
                      "the lengths of the tall part and the prong, peak and strip top "
                      "relative to the top edge under the switch rod, the prong's slope. Gameplay assumptions: the inner "
                      f"face opens from {WEDGE_X_IN} m to {WEDGE_EXIT_X} m from the centre line for crown clearance. "
                      "Other estimated sizes include wall thickness, the height of that top edge above "
                      "L.shark_center (layout: more of the strip stands above the round belts than drawn), the wedge's bottom level, its foot "
                      "and the ties to the side rails. PARTS p.27J (exploded view, a figure reading) draws each wedge "
                      "bolted through spacers to a side plate (p.26J R.H./L.H. Side Plate) that stands beside the belts; "
                      "here the wedges stand inside the wider side rails. The upper rear corner is "
                      "just ahead of the elevator front, not 135 mm from the elevator's rear plate (OSM p.5-19). "
                      "The central pair of round belts and two auxiliary cords run level with the distributor. "
                      "The outboard cords support the turning pin on its way to either inner lane (gameplay assumption). "
                      "The drive gear faces the rear shaft "
                      "gear on the centre line. Origin on L.shark_center. The moving part is the fin guide, on "
                      "the carriage shark.assembly__pivot. Every other size and position is a gameplay_assumption from "
                      "figure estimates (OSM Figures 1-9, 5-20).")
    # Scroll UVs: the top runs carry pins forward from the elevator to the distributor lanes (OSM p.1-13
    # Figure 1-8 arrow), Geo.loop_belt's default direction with c1 the front pulley.
    sb_len = Geo.loop_length((0.0, y_pf, z_pulley), (0.0, y_pr, z_pulley), PULLEY_R)
    sb_tiles = Geo.tiles_for(sb_len, SCROLL_PITCH["round_belt"])
    belts = Geo()
    for x in BELT_XS:
        belts.loop_belt((x, y_pf, z_pulley), (x, y_pr, z_pulley), PULLEY_R, 0.012, SHARK_BELT_T, "X",
                        tiles=sb_tiles)
    sbo = b.extra_mesh(asm, 1, belts, "scroll_shark_belts")
    b.scroll_loop("scroll_shark_belts", sbo, length=sb_len, tiles=sb_tiles, loops=len(BELT_XS),
                  travel="top runs toward the front (-Y), from the elevator to the distributor lanes",
                  travel_source=doc(OSM, "1-13", "Section 1 Operations, Distributor, Figure 1-8 (direction arrows)"),
                  note="Two centre belts and two auxiliary cords on the same shafts (shark.assembly__mesh_01).")

    # -- the fin guide hinge (carriage) and the fin ---------------------------------------------
    # The fin stands between the two central belts. Its hinge is at its front (downstream) end and its
    # tail points rearward at the incoming pins: with the tail held right (rest) a pin passes on its
    # left and goes to the left lanes; flipped left, pins pass on its right (OSM p.2-24).
    hinge = (0.0, y_hinge, z_surface + 0.009)  # fin bottom clears the belt tops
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
    # The plunger meets the inboard linkage eye, clear of the new idler.
    coil_length = 0.06
    plunger = abs(LINK_X1 - LINK_EYE_R) - coil_length / 2
    coil = solenoid_geo(sc, "-X", 0.022, coil_length, plunger)
    so = b.part("shark.solenoid", coil, sc, asm, "solenoid_coil", collision="convex",
                source=R("shark.solenoid"),
                note="Shark solenoid below the green belts under the fin guide (OSM p.2-24, Figure 2-21 item 3). Its "
                     "plunger and link (shark.solenoid_linkage) pull the fin guide left. Placement is a figure estimate; "
                     "the solenoid lies along X, in line with the GS-X Smart Shark exploded view (parts 31J items 6, 13, 7: figure "
                     "reading).")
    b.pivot(so, pivot("linear", "-X", 0.0, 0.012, "m", "de-energised (return spring holds the guide)",
                      doc(OSM, "2-24", "Section 2 Shark Solenoid"),
                      note="Energising flips the pin guide left (OSM p.2-24); plunger stroke is a gameplay_assumption."))
    _solenoid_linkage(ctx, asm, sc)

    # -- pin count switch: on the top of the elevator, centred over the shark entry ---------------
    # It hangs from a bracket on the elevator front (elevator.py),
    # centred between the pin guide wedges in plan (OSM p.5-18 Figure 5-19 top view). The actuator
    # rod hangs straight down and ends above the wedges' tall peaks here; Figure 5-19 draws its tip
    # below their tops.
    pc = L.pin_count_center
    sw = switch_geo(pc, "-Z", size=(0.03, 0.04, 0.06))
    sw.box_between((pc[0] - 0.012, pc[1] - 0.004, pc[2] - 0.045), (pc[0] + 0.012, pc[1] + 0.012, pc[2] - 0.035))  # clamp
    sw.rod((pc[0], rod_y, pc[2] - 0.04), (pc[0], rod_y, z_wedge_ref + 0.078), 0.0025)  # actuator rod
    sw.box_between((pc[0] - 0.012, pc[1] - 0.02, pc[2] + 0.03), (pc[0] + 0.012, pc[1] + 0.020, pc[2] + 0.036))  # mount arm
    b.part("shark.pin_count_switch", sw, pc, asm, "switch_body", collision="trimesh",
           source=doc(OSM, "2-15", "Section 2 Pin Count Switch, Figure 2-13"),
           note="Mounted on the top of the elevator (OSM p.2-15; p.1-14) but parented to shark.assembly as the registry "
                "requires. Actuator rod tip ~78 mm above the turn wedges' top edge below it and 20 mm behind the "
                "tall peak's rear corner (OSM p.5-18 Figure 5-19 prints 75-80 mm and 20 mm; the "
                "reference faces are a figure reading). The rod tip is 33 mm above the wedges' tall peaks here; Figure "
                "5-19 draws it below their tops. It counts each pin as it leaves the elevator (OSM p.2-15); held "
                "closed it gives EL (GS-TS p.6-5 Table 6-1, p.6-12).")
    ctx.notes.append(f"shark: x +-{hx:.2f}, y {y_front:.3f}..{y_rear:.3f}, z {z_rail0 - 0.015:.3f}..{z_wedge_ref + WEDGE_PEAK_DZ:.3f}; "
                     f"fin hinge {tuple(round(c, 3) for c in hinge)}")
