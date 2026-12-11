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

Both units sit in openings of the lane asset's kickbacks (``kickback_openings`` below, used by
tools/blender/build_lane.py): the photocell in an opening right through the ball return kickback, the
reflector in a blind pocket on the lane side of the division kickback. OSM p.5-3 Figure 5-1 draws the
photocell body across the kickback's layers and the reflector inside the division kickback's thickness,
and both faces a little behind the kickback's lane-side face (about a quarter of the division kickback's
drawn thickness: figure estimate, ``RECESS``). Nothing stands proud of the kickback faces, so a gutter ball
or the sweep board cannot touch the units, and the colliders stop inside the openings. The infrared beam
itself has no geometry. Nothing here is movable.
"""

from __future__ import annotations

from dataclasses import dataclass
from typing import Any

from bslib.build import Geo
from pinsetter.common import OSM, Ctx, doc

SEC = "Section 3 Nexgen Electronics, Ball Detect - Photocell Triggering"
FIG51 = "Section 5 Adjustments, Ball Detect Adjustment, Figure 5-1 Ball Detect and Reflector"
UNIT_H = 0.05       # unit height (gameplay_assumption)
CELL_LEN = 0.10     # photocell face length along the lane (gameplay_assumption)
BODY_OUT = 0.04     # photocell body behind the kickback's outer face (Figure 5-1 proportions: figure estimate)
FACE_T = 0.001      # lenses, LED and screw heads proud of the face plate (gameplay_assumption)
RECESS = 0.25       # faces sit this fraction of the kickback thickness behind its lane-side face (Figure 5-1: figure estimate)
REFL_R = 0.022      # reflector disc radius (gameplay_assumption)
REFL_T = 0.010      # reflector disc thickness (gameplay_assumption)
CLEAR = 0.003       # gap between a unit and the walls of its opening (gameplay_assumption)


@dataclass(frozen=True)
class KickbackOpenings:
    """The two openings the ball detector needs in the kickbacks, in world coordinates (y0, y1, z0, z1).

    ``photocell`` goes right through the ball return (+X) kickback. ``reflector`` is a pocket in the
    lane-side face of the division (-X) kickback, ``reflector_depth`` deep (OSM p.5-3 Figure 5-1)."""

    photocell: tuple[float, float, float, float]
    reflector: tuple[float, float, float, float]
    reflector_depth: float


def kickback_openings(L: Any, kickback_thickness: float) -> KickbackOpenings:
    y, z0 = L.photocell_y, L.photocell_z
    zc = z0 + UNIT_H / 2
    half = REFL_R + 0.004 + CLEAR  # the disc in its retaining ring
    depth = min(RECESS * kickback_thickness + REFL_T + 0.002 + CLEAR, kickback_thickness - 0.004)
    return KickbackOpenings(
        photocell=(y - CELL_LEN / 2 - CLEAR, y + CELL_LEN / 2 + CLEAR, z0 - CLEAR, z0 + UNIT_H + CLEAR),
        reflector=(y - half, y + half, zc - half, zc + half),
        reflector_depth=depth,
    )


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

    kb_t = kb_out - kb
    rec = RECESS * kb_t
    op = kickback_openings(L, kb_t)

    # -- photocell assembly (transmitter/receiver) in the ball return kickback, +X ----------------
    xf = kb + rec                # face plate front, behind the kickback's lane-side face (Figure 5-1)
    g = Geo().box_between((xf, y - CELL_LEN / 2, z0), (xf + 0.002, y + CELL_LEN / 2, z1))   # face plate
    g.box_between((xf + 0.002, y - CELL_LEN / 2 + 0.008, z0 + 0.004), (kb_out + BODY_OUT, y + CELL_LEN / 2 - 0.008, z1 - 0.004))  # body
    # mounting flange outboard of the kickback's outer face, 1 mm off it so the two meshes never z-fight
    g.box_between((kb_out + 0.001, y - CELL_LEN / 2 - 0.012, z0 - 0.008), (kb_out + 0.005, y + CELL_LEN / 2 + 0.012, z1 + 0.008))
    # three aiming screws (Figure 5-2): two vertical-adjustment screws on one side, the horizontal one on the LED side
    for sy, sz in ((-1.0, 1.0), (-1.0, -1.0), (1.0, 0.0)):
        g.cylinder(0.003, FACE_T, "X", (xf - FACE_T / 2, y + sy * 0.038, zc + sz * 0.017), segments=8)
    cell_col = Geo().box_between((xf, y - CELL_LEN / 2, z0), (kb_out + BODY_OUT, y + CELL_LEN / 2, z1))
    cell = b.part("ball_detector.photocell", g, (kb, y, zc), asm, "sensor", collision="box", collision_geo=cell_col,
                  source=doc(OSM, "3-32", SEC + ", Figure 3-13 Ball Detect"),
                  note="Transmitter/receiver in an opening through the ball return kickback (lane.pit), bottom 25 mm above the "
                       "capping (OSM p.3-32). The body runs outboard through the kickback and the face sits a little behind the "
                       "kickback's lane-side face (OSM p.5-3 Figure 5-1: figure estimate). Origin on the kickback face at beam "
                       "height. Lenses (mesh_01, one above the other) and red LED (mesh_02) from OSM p.5-3 Figure 5-2; the "
                       "mounting flange on the outer face and every size are gameplay assumptions.")
    lenses = Geo()
    for dz in (-0.011, 0.011):  # transmitter and receiver lenses, stacked (Figure 5-2): figure estimate
        lenses.cylinder(0.009, FACE_T, "X", (xf - FACE_T / 2, y - 0.008, zc + dz), segments=24)
    b.extra_mesh(cell, 1, lenses, "plastic_black")
    led = Geo().cylinder(0.003, FACE_T, "X", (xf - FACE_T / 2, y + 0.016, zc), segments=12)  # beside the lenses (Figure 5-2)
    b.extra_mesh(cell, 2, led, "trouble_light")

    # -- retroreflector in a pocket of the division kickback, -X -----------------------------------
    rx = -kb
    rf = rx - rec                # reflector face, behind the kickback's lane-side face (Figure 5-1)
    rg = Geo().cylinder(REFL_R, REFL_T, "X", (rf - REFL_T / 2, y, zc), segments=32)
    refl_col = Geo().cylinder(REFL_R, REFL_T, "X", (rf - REFL_T / 2, y, zc), segments=16)
    refl = b.part("ball_detector.reflector", rg, (rx, y, zc), asm, "reflector", collision="convex", collision_geo=refl_col,
                  source=doc(OSM, "3-32", SEC + ", Figure 3-14 Reflector"),
                  note="Round retroreflector directly across from the photocell, bottom 25 mm above the capping (OSM p.3-32), in "
                       "a pocket of the division kickback (lane.pit) with its face a little behind the kickback's lane-side face "
                       "(OSM p.5-3 Figure 5-1 draws it inside the kickback's thickness: figure estimate). Origin on the kickback "
                       "face at beam height. The retaining ring and back plate are mesh_01. Sizes are gameplay assumptions.")
    plate = Geo().box_between((rf - REFL_T - 0.002, y - REFL_R - 0.004, zc - REFL_R - 0.004), (rf - REFL_T, y + REFL_R + 0.004, zc + REFL_R + 0.004))
    plate.ring(REFL_R, REFL_R + 0.004, REFL_T, "X", (rf - REFL_T / 2, y, zc), segments=32)
    b.extra_mesh(refl, 1, plate, "machined_steel")
    assert rx - op.reflector_depth < rf - REFL_T - 0.002, "reflector pocket must be deeper than the reflector"

    ctx.notes.append(f"ball_detector: beam y {y:.3f} z {zc:.3f}, faces x +-{kb:.4f}")
