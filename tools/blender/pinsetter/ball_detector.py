"""ball_detector.*: the ball detect photocell and its retroreflector.

OSM p.3-32 (Ball Detect - Photocell Triggering, Figures 3-13 and 3-14): the transmitter/receiver
("photocell assembly") is mounted on the ball return kickback and the reflector on the division
kickback, directly across from each other, 25 mm (1 in) above the capping. For the odd lane the ball
return side is +X. Figures 3-13/3-14 draw the 1 in from the capping to the underside of each unit, so
``L.photocell_z`` is the bottom of both units and the beam runs at their mid-height. OSM p.5-3
(Figure 5-1, plan): both units sit in the kickbacks, the photocell body running outboard through the
ball return kickback with only its face at the lane side. Figure 5-2 (face view): two lenses one above
the other, the red LED beside them (on when the beam is not received) and three aiming screws, two
vertical-adjustment screws on one side and the horizontal-adjustment screw on the LED side. Position
along the lane is ``L.photocell_y`` (gameplay_assumption: no figure fixes it; Figure 3-13 shows the unit
near the front end of the kickback).

A gutter ball's widest point (about 54 mm above the lane there) can rub the kickback face itself, and the
sweep board travels past the units, so nothing stands more than 1.5 mm proud of the kickback faces and the
colliders stop at the faces. The lane asset's kickbacks have no cut-outs, so the bodies overlap the
kickback solid there. The infrared beam itself has no geometry. Nothing here is movable.
"""

from __future__ import annotations

from bslib.build import Geo
from pinsetter.common import OSM, Ctx, doc

SEC = "Section 3 Nexgen Electronics, Ball Detect - Photocell Triggering"
UNIT_H = 0.05       # unit height (gameplay_assumption)
CELL_LEN = 0.10     # photocell face length along the lane (gameplay_assumption)
BODY_OUT = 0.04     # photocell body behind the kickback's outer face (Figure 5-1 proportions: figure estimate)
FACE_T = 0.001      # face plate and fittings proud of the kickback face (gameplay_assumption)


def build(ctx: Ctx) -> None:
    b, L = ctx.b, ctx.L
    frame = ctx.obj("pinsetter.assembly")
    kb = L.frame_x_in            # kickback inner face (USBC kickback spacing / 2)
    kb_out = L.frame_x_out       # kickback outer face (+ kickback thickness)
    y = L.photocell_y
    z0 = L.photocell_z           # 25 mm above the capping (OSM p.3-32, printed): bottom of each unit
    z1 = z0 + UNIT_H
    zc = z0 + UNIT_H / 2         # beam height
    b.use_dimension("pinsetter.photocell_above_capping")
    b.use_dimension("lane.capping_top_height")
    b.use_dimension("lane.kickback_spacing")
    b.use_dimension("lane.kickback_thickness")

    asm = b.empty("ball_detector.assembly", (0.0, y, zc), frame, size=0.08,
                  source=doc(OSM, "3-32", SEC),
                  note="Static empty on the beam line between the photocell (+X, ball return kickback) and the reflector (-X, "
                       "division kickback), OSM p.3-32. y is Layout.photocell_y, a gameplay_assumption (the registry note's "
                       "mounting TODO is answered by OSM p.3-32 except for the position along the lane).")

    # -- photocell assembly (transmitter/receiver) in the ball return kickback, +X ----------------
    xf = kb - FACE_T             # face plate front
    g = Geo().box_between((xf, y - CELL_LEN / 2, z0), (kb, y + CELL_LEN / 2, z1))           # face plate
    g.box_between((kb, y - CELL_LEN / 2 + 0.008, z0 + 0.004), (kb_out + BODY_OUT, y + CELL_LEN / 2 - 0.008, z1 - 0.004))  # body
    g.box_between((kb_out, y - CELL_LEN / 2 - 0.01, z0), (kb_out + 0.004, y + CELL_LEN / 2 + 0.01, z1))  # flange on the outer face
    # three aiming screws (Figure 5-2): two vertical-adjustment screws on one side, the horizontal one on the LED side
    for sy, sz in ((-1.0, 1.0), (-1.0, -1.0), (1.0, 0.0)):
        g.cylinder(0.003, FACE_T, "X", (xf, y + sy * 0.038, zc + sz * 0.017), segments=8)
    cell_col = Geo().box_between((kb, y - CELL_LEN / 2, z0), (kb_out + BODY_OUT, y + CELL_LEN / 2, z1))
    cell = b.part("ball_detector.photocell", g, (kb, y, zc), asm, "sensor", collision="box", collision_geo=cell_col,
                  source=doc(OSM, "3-32", SEC + ", Figure 3-13 Ball Detect"),
                  note="Transmitter/receiver in the ball return kickback, bottom 25 mm above the capping (OSM p.3-32); body runs "
                       "outboard through the kickback with the face at the lane side (OSM p.5-3 Figure 5-1). Origin on the kickback "
                       "face at beam height. Lenses (mesh_01, one above the other) and red LED (mesh_02) from OSM p.5-3 Figure 5-2; "
                       "sizes are gameplay assumptions.")
    lenses = Geo()
    for dz in (-0.011, 0.011):  # transmitter and receiver lenses, stacked (Figure 5-2): figure estimate
        lenses.cylinder(0.009, FACE_T, "X", (xf, y - 0.008, zc + dz), segments=24)
    b.extra_mesh(cell, 1, lenses, "plastic_black")
    led = Geo().cylinder(0.003, FACE_T, "X", (xf, y + 0.016, zc), segments=12)  # beside the lenses (Figure 5-2)
    b.extra_mesh(cell, 2, led, "trouble_light")

    # -- retroreflector in the division kickback, -X ----------------------------------------------
    rx = -kb
    rg = Geo().cylinder(0.022, 0.015, "X", (rx - 0.006, y, zc), segments=32)  # disc seated in the kickback, face 1.5 mm proud
    refl_col = Geo().cylinder(0.022, 0.014, "X", (rx - 0.007, y, zc), segments=16)       # stops at the kickback face
    refl = b.part("ball_detector.reflector", rg, (rx, y, zc), asm, "reflector", collision="convex", collision_geo=refl_col,
                  source=doc(OSM, "3-32", SEC + ", Figure 3-14 Reflector"),
                  note="Round retroreflector on the division kickback, directly across from the photocell, bottom 25 mm above the "
                       "capping (OSM p.3-32). Seated in the kickback with its face 1.5 mm proud (OSM p.5-3 Figure 5-1 draws it within the "
                       "kickback) so gutter balls clear it; the mounting plate is mesh_01. Size is a gameplay_assumption.")
    plate = Geo().box_between((rx, y - 0.03, z0), (rx + FACE_T, y + 0.03, z1))
    plate.ring(0.022, 0.026, FACE_T, "X", (rx + FACE_T, y, zc), segments=32)
    b.extra_mesh(refl, 1, plate, "machined_steel")

    ctx.notes.append(f"ball_detector: beam y {y:.3f} z {zc:.3f}, faces x +-{kb:.4f}")
