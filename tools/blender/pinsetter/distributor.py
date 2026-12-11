"""The dual feed distributor (14 registry components).

The distributor moves pins from the elevator to the ten pin stations above the setting table: a
shark assembly, four pin feed lanes, two crossover lanes, 10 pin stations and the right/left
overflow chutes (OSM p.1-13, Figure 1-8). Each lane is a pair of 12 mm green round belts (OSM
p.8-7); a pin travels along its lane until an empty station's ejector flap pushes it off the belts
onto the station's retaining bow (OSM p.1-15, Figure 1-10). Pins that find no empty station fall
through an overflow chute at the end of each outside lane back to the transport band (OSM p.1-16).
The 1/2 hp distributor motor (front left of the drive frame) drives the front distributor shaft
through a double pulley system (OSM p.1-32, Figure 1-29); the rear distributor shaft drives the
transport band through the transport drive (OSM p.5-7) and turns the elevator (GS-TS p.6-12, EJ).

Hierarchy. ``distributor.assembly`` is a static frame mesh hung from the pinsetter side frames.
Every other component is its direct child, except ``distributor.pin_slider`` (child of
``distributor.pin_station``). Rotary parts hold only what turns with them: ``rear_shaft`` carries
its pulleys and gear, ``pulley`` is the front distributor shaft line (shaft, round-belt pulleys and
the V-belt double pulley, which have no IDs of their own), the gears are separate objects on the
same axes. Bearings, pulley holders and brackets are in the static assembly (or the motor).

Heights. The scout figures (OSM Safety p.8 side view) put the distributor frame bottom at z 0.86;
this layout puts it at ``L.distributor_z`` (table top at home + 140 mm, OSM p.5-27). Distributor-level
heights are therefore taken relative to ``L.distributor_z``; the offsets are figure estimates or
gameplay assumptions, as commented. Only the rear distributor shaft turns in an animation
(``MOTIONS``); belts and loops get pivot records only.
"""

from __future__ import annotations

import math

import bmesh
from mathutils import Matrix

from bslib.build import Geo
from pinsetter.common import MOTIONS, OSM, PARTS, Ctx, Vec, doc, motor_geo, pivot, pulley_geo, ref

# -- sizes (metres) -------------------------------------------------------------------------------
PULLEY_R = 0.066        # 132 mm round belt pulley (PARTS 24J index 2, printed; not yet in dimensions.json)
TBAND_PULLEY_R = 0.081  # 162 mm round belt pulley for 15 mm polycord (PARTS 24J index 22, printed)
BELT_D = 0.012          # round belts are 12 mm in diameter when new (OSM p.8-7, printed)
TBAND_BELT_D = 0.015    # transport band drive belt: 12 or 15 mm (OSM p.5-7); the 15 mm option is used
SHAFT_R = 0.0125        # 25 mm distributor shafts (gameplay_assumption, from the 25 mm collar/retaining ring, PARTS 2J)
# -- layout (figure estimates relative to L.distributor_z unless noted) ---------------------------
SIDE_X = 0.58           # side members' centre line. Figure estimate width ~1.05 m, widened to clear
                        # table.spring (its top reaches z 1.10 at x -0.537) -- gameplay_assumption
SIDE_W = 0.03           # side member section (gameplay_assumption)
CHORD_H = 0.03          # chord depth (gameplay_assumption)
SHAFT_DZ = 0.10         # shaft axes above the frame bottom: belt top run ~0.17 above it (figure estimate,
                        # scout belt plane 0.93 vs frame bottom 0.86, raised so the belt return runs clear the stations)
STATION_DROP = 0.05     # pin stations hang this far below the frame bottom (figure estimate; clears the
                        # pinholders' release levers, top z ~0.977 at home, table.py)
STATION_W = 0.12        # station width, a lying pin's belly is 0.121 m (gameplay_assumption)
STATION_Y0 = 0.06       # station runs from spot + 0.06 ... (over the horizontal pin holder, which hinges at spot + 0.04)
STATION_Y1 = 0.36       # ... to spot + 0.36 (gameplay_assumption)
LANE_X = (0.14, 0.41)   # inner and outer lane centre lines (figure estimate, Safety p.8 plan, scout)
BELT_GAP = 0.05         # the two round belts of one lane (gameplay_assumption)
REAR_SHAFT_X = (-0.715, 0.615)  # 1.33 m rear shaft, transport-drive end on the left (figure estimate)
TBAND_X = -0.69         # 162 mm transport drive pulley on the rear shaft's left end (figure estimate)
TDRIVE_DY = 0.20        # transport band drive assembly: 0.20 behind (its V-belt hangs behind the pit curtain) and ...
TDRIVE_Z = 0.60         # ... at z 0.60, ~0.55 m below the rear shaft, from the 1.54 m loop (OSM p.5-7; derived)
VBELT_X = -0.725        # drive assembly's V-pulley plane; ball_return.transport_band_drive_belt runs from it down to the
                        # band's V-pulley (gameplay_assumption, shared with ball_return.py DRIVE_ASM_X)
VPULLEY_R = 0.045       # drive assembly V-pulley radius, matches ball_return.py VPULLEY_R (gameplay_assumption)
CHUTE_X = 0.42          # overflow chutes at x +-0.42, y ~H + 1.40 (figure estimate, scout +-0.39)
SOCK_BOTTOM_Z = 0.06    # sock mouth above the lane: balls on the band pass under it (gameplay_assumption)
# motor drive (L.distributor_motor is the motor centre; the drive layout around it is a gameplay_assumption)
MOTOR_R, MOTOR_LEN = 0.065, 0.12
MOTOR_PULLEY_X = -0.54  # motor V-pulley plane (shaft points inboard)
IDLER_X = -0.525        # idler double pulley ("Front Pulley and V-Belt Tensioner") on the drive frame
IDLER_DY, IDLER_Z = 0.04, 1.40
FRONT_VPULLEY_X = -0.512  # double pulley on the front distributor shaft (PARTS 2J index 9)


def _bb(g: Geo, a: Vec, b: Vec) -> None:
    """``box_between`` with the corners in any order."""
    g.box_between(tuple(min(a[i], b[i]) for i in range(3)), tuple(max(a[i], b[i]) for i in range(3)))


def _plank(g: Geo, a: Vec, b: Vec, half_w: Vec, half_t: Vec) -> None:
    """A plate from ``a`` to ``b`` (centre line), ``half_w`` and ``half_t`` the half width and half
    thickness vectors (perpendicular to a-b and to each other)."""
    def p(base: Vec, sw: float, st: float) -> Vec:
        return tuple(base[i] + sw * half_w[i] + st * half_t[i] for i in range(3))  # type: ignore[return-value]
    g.hexahedron([p(a, -1, -1), p(b, -1, -1), p(b, 1, -1), p(a, 1, -1),
                  p(a, -1, 1), p(b, -1, 1), p(b, 1, 1), p(a, 1, 1)])


def _slider_centre(x: float, spot_y: float, zf: float) -> Vec:
    """Centre of the pin slider in the station over the spot at (x, spot_y) (gameplay_assumption)."""
    return (x + 0.035, spot_y + STATION_Y0 + 0.15, zf - 0.016)


def _diag_belt(g: Geo, c1: Vec, c2: Vec, radius: float, width: float, thickness: float) -> None:
    """A closed belt around two pulleys whose (horizontal) axes are perpendicular to c1->c2 in plan."""
    dx, dy = c2[0] - c1[0], c2[1] - c1[1]
    d = math.hypot(dx, dy)
    tmp = Geo().loop_belt((0.0, 0.0, 0.0), (0.0, d, c2[2] - c1[2]), radius, width, thickness, "X")
    theta = math.atan2(-dx, dy)  # rotates +Y onto the c1->c2 direction
    bmesh.ops.rotate(tmp.bm, verts=tmp.bm.verts, cent=(0.0, 0.0, 0.0), matrix=Matrix.Rotation(theta, 3, "Z"))
    tmp.translate(c1)
    g.merge(tmp)


def build(ctx: Ctx) -> None:
    b, L, f = ctx.b, ctx.L, ctx.f
    M = MOTIONS

    def R(cid: str, page: str | None = None) -> dict[str, object]:
        return ref(ctx, cid, page)

    H = L.H
    zf = L.distributor_z                 # frame bottom
    zs = zf + SHAFT_DZ                    # front and rear shaft axes
    z_top = zs + PULLEY_R                 # belt top run (inner face)
    z_station = zf - STATION_DROP         # station underside
    yf, yr = L.dist_front_shaft_y, L.dist_rear_shaft_y
    ys0 = L.dist_y0 + 0.04                # side members start just behind the motor's footprint
    ys1 = L.dist_y1
    pin_r = b.dim("pin.max_diameter") / 2
    pins = range(1, 11)
    spots = {n: f.spot(n) for n in pins}
    rows_y = sorted({round(spots[n][1], 6) for n in pins})
    belt_xs = sorted(s * (lx + o * BELT_GAP / 2) for lx in LANE_X for s in (-1.0, 1.0) for o in (-1.0, 1.0))
    xo = SIDE_X + SIDE_W / 2              # outer face of the side members

    # -- distributor.assembly: the static frame ---------------------------------------------------
    fr = Geo()
    for s in (-1.0, 1.0):
        x0, x1 = s * SIDE_X - SIDE_W / 2, s * SIDE_X + SIDE_W / 2
        _bb(fr, (x0, ys0, zf), (x1, ys1, zf + CHORD_H))                          # bottom chord
        _bb(fr, (x0, ys0, z_top + 0.014), (x1, ys1, z_top + 0.014 + CHORD_H))    # top chord, above the belts
        for y in (H - 0.70, H - 0.25, H + 0.20, H + 0.65, H + 0.90, ys1 - 0.015):       # posts (clear of the motor)
            _bb(fr, (x0, y - 0.015, zf), (x1, y + 0.015, z_top + 0.014 + CHORD_H))
        for y in (yf, yr):  # shaft bearing blocks on the inside faces
            _bb(fr, (s * (SIDE_X - 0.01) - 0.015, y - 0.02, zs - 0.025),
                           (s * (SIDE_X - 0.01) + 0.015, y + 0.02, zs + 0.025))
        # hangers onto the side frames' distributor rails (frame.py, top at L.distributor_z - 0.03)
        for y in (H - 0.70, H + 0.90):
            lo, hi = sorted((s * xo, s * (L.frame_x_c + 0.015)))
            fr.box_between((lo, y - 0.02, zf - 0.03), (hi, y + 0.02, zf))
            _bb(fr, (x0, y - 0.02, zf - 0.03), (x1, y + 0.02, zf))
    # bottom cross members: front, idler bracket, crossover holders, one station bar per row, rear
    bar_ys = [ys0 + 0.015, yf + 0.06, H - 0.55] + [ry + (STATION_Y0 + STATION_Y1) / 2 for ry in rows_y] + [ys1 - 0.015]
    for y in bar_ys:
        fr.box_between((-xo, y - 0.015, zf), (xo, y + 0.015, zf + 0.015))
    # rail supports between the belt runs (inside every lane loop)
    for y in (H - 0.30, H + 0.35, H + 0.86):
        fr.box_between((-SIDE_X, y - 0.015, z_top - 0.036), (SIDE_X, y + 0.015, z_top - 0.016))
    # idler gear bracket, rising from the cross member behind the front shaft
    fr.box_between((0.014, yf + 0.04, zf), (0.022, yf + 0.08, zs + 0.07))
    # crossover lanes: pulley holders (left-hand / right-hand, PARTS 2J index 15/16) with pulleys on bearings
    # (index 31). The pulleys turn but have no registry ID, so they sit here, static (manual modelling item).
    xover: list[tuple[Vec, Vec]] = []
    zx = z_top - 0.035  # crossover pulley axes: their belts' top run is level with the lanes
    for s in (-1.0, 1.0):
        xa: Vec = (s * 0.23, H - 0.52, zx)
        xc: Vec = (s * 0.32, H - 0.58, zx)
        xover.append((xa, xc))
        dx, dy = xc[0] - xa[0], xc[1] - xa[1]
        n = math.hypot(dx, dy)
        w = (-dy / n, dx / n, 0.0)
        fr.box_between((min(s * 0.18, s * 0.37), H - 0.62, zf), (max(s * 0.18, s * 0.37), H - 0.46, zf + 0.01))
        for p in (xa, xc):
            fr.cylinder(0.035, 0.06, w, p, segments=20)
            for k in (-1.0, 1.0):
                e = (p[0] + k * w[0] * 0.04, p[1] + k * w[1] * 0.04, p[2])
                fr.rod((e[0], e[1], zf + 0.01), e, 0.006)
            fr.rod((p[0] - w[0] * 0.04, p[1] - w[1] * 0.04, zx), (p[0] + w[0] * 0.04, p[1] + w[1] * 0.04, zx), 0.006)
    asm = b.part("distributor.assembly", fr, (0.0, (ys0 + ys1) / 2, zf), ctx.obj("pinsetter.assembly"), "painted_steel",
                 collision="trimesh", source=doc(OSM, "1-13", "Section 1 Operations, Distributor, Figure 1-8"),
                 note="Static frame: side members, cross members, rail supports, shaft bearings, crossover pulley holders and "
                      "hangers onto the side frames' distributor rails. Origin at the frame bottom (table top at home + 140 mm, "
                      "OSM p.5-27). Sizes and positions are figure estimates (OSM Safety p.8 Working Areas) or gameplay "
                      "assumptions; the width is set to clear table.spring.")
    # transport band drive assembly bracket, bolted to the left side frame's base rail (static, figure estimate)
    ty, tz = yr + TDRIVE_DY, TDRIVE_Z
    br = Geo().box_between((-L.frame_x_in, ty - 0.05, L.frame_base_z), (-L.frame_x_in + 0.012, ty + 0.05, tz + 0.06))
    br.box_between((-L.frame_x_in, ty - 0.02, tz - 0.02), (VBELT_X - 0.012, ty + 0.02, tz + 0.02))
    br.cylinder(0.006, 0.08, "Z", (-L.frame_x_in + 0.02, ty + 0.035, tz + 0.06))  # tension adjusting screw (OSM Fig 5-5)
    b.extra_mesh(asm, 1, br, "frame_steel")

    # -- distributor.motor (static) with the idler double pulley on the drive frame ----------------
    mx, my, mz = L.distributor_motor
    mot = motor_geo((mx, my, mz), "X", MOTOR_R, MOTOR_LEN)  # shaft stub toward +X (inboard)
    mot.cylinder(0.009, MOTOR_PULLEY_X + 0.01 - (mx + MOTOR_LEN / 2), "X",
                 ((mx + MOTOR_LEN / 2 + MOTOR_PULLEY_X + 0.01) / 2, my, mz), segments=12)
    mot.cylinder(0.035, 0.016, "X", (MOTOR_PULLEY_X, my, mz))                  # V-belt pulley
    mot.box((0.05, 0.05, 0.035), (mx - 0.035, my, mz + MOTOR_R + 0.017))       # terminal box
    rail_x = -(L.frame_x_c - 0.18)  # the drive frame's left motor rail (frame.py)
    mot.box_between((rail_x - 0.025, my - 0.06, mz + MOTOR_R - 0.01), (rail_x, my, L.frame_top_z - 0.04))  # mount strap
    motor = b.part("distributor.motor", mot, (mx, my, mz), asm, "motor_housing", collision="convex",
                   source=doc(OSM, "1-33", "Section 1 Operations, Figure 1-29 Drive Frame Assemblies, item 1"),
                   note="1/2 hp without brake, the front motor of the left drive frame (OSM p.1-32). It drives the front "
                        "distributor shaft through a double pulley system (OSM p.1-32). Shaft direction, mount strap and the "
                        "size are gameplay assumptions; the centre is L.distributor_motor.")
    iy = my + IDLER_DY
    idl = Geo().cylinder(0.045, 0.05, "X", (IDLER_X, iy, IDLER_Z))
    idl.cylinder(0.008, 0.07, "X", (IDLER_X - 0.045, iy, IDLER_Z), segments=12)
    idl.box_between((rail_x - 0.01, iy - 0.03, IDLER_Z - 0.03), (rail_x, iy + 0.03, L.frame_top_z - 0.04))
    b.extra_mesh(motor, 1, idl, "machined_steel")

    # -- distributor.motor_belt: motor -> idler (one V-belt), idler -> front shaft (two V-belts) ---
    mb = Geo().loop_belt((MOTOR_PULLEY_X, my, mz), (MOTOR_PULLEY_X, iy, IDLER_Z), 0.04, 0.010, 0.006, "X")
    for bx in (FRONT_VPULLEY_X - 0.007, FRONT_VPULLEY_X + 0.007):
        mb.loop_belt((bx, iy, IDLER_Z), (bx, yf, zs), 0.045, 0.010, 0.006, "X")
    mbo = b.part("distributor.motor_belt", mb, (IDLER_X, iy, IDLER_Z), asm, "belt_rubber", collision="convex",
                 source=doc(OSM, "5-47", "Section 5 Adjustments, Distributor Drive Belt Adjustment, Figure 5-56"),
                 note="Motor V-belt to the idler double pulley, then the two distributor V-belts (replace as a pair, "
                      "10-15 mm free play, OSM p.5-47; 13 x 8 x 1375 mm, PARTS 2J index 10) to the double pulley on the "
                      "front distributor shaft. Pulley positions are gameplay assumptions.")
    b.pivot(mbo, pivot("linear", "Z", 0.0, 1.375, "m", "stopped", R("distributor.motor_belt"),
                       note="Loops: Track 3 scrolls them, no action. Travel is one V-belt length (PARTS 2J index 10); "
                            "too loose a belt drive causes EJ (GS-TS p.6-12)."))

    # -- distributor.pulley: the front distributor shaft line ------------------------------------
    fs = Geo().cylinder(SHAFT_R, 2 * (SIDE_X - 0.005), "X", (0.0, yf, zs))
    fs.cylinder(0.045, 0.028, "X", (FRONT_VPULLEY_X, yf, zs))      # double V-belt pulley (PARTS 2J index 9)
    fp = b.part("distributor.pulley", fs, (0.0, yf, zs), asm, "machined_steel", collision="convex",
                source=doc(PARTS, "2J", "Dual Feed Distributor, index 54 Front Shaft Assembly, 46 Round Belt Pulley, 9 Double Pulley"),
                note="The front distributor shaft (no registry ID) with its round-belt pulleys and the V-belt double "
                     "pulley, which turn together. The rear shaft's pulleys are part of distributor.rear_shaft; crossover "
                     "pulleys are static in the assembly. One ID covers all distributor pulleys (GS-TS p.6-16). Positions "
                     "are figure estimates or gameplay assumptions.")
    rp = Geo()
    for bx in belt_xs:
        rp.merge(pulley_geo((bx, yf, zs), PULLEY_R, 0.02))
    b.extra_mesh(fp, 1, rp, "plastic_white")
    b.pivot(fp, pivot("rotary", "X", 0.0, 360.0, "deg", "stopped", R("distributor.pulley"),
                      note="Turns when the distributor motor runs (OSM p.1-32). Direction (+X turns the top of the pulleys "
                           "forward, inner lanes toward the front) is a gameplay_assumption."))

    # -- front and idler gears (TS pairs them for tooth gap, p.6-16 problem 9 cause 5) -------------
    fg = Geo().gear(0.045, 0.02, 30, "X", (0.0, yf, zs)).cylinder(0.022, 0.03, "X", (0.0, yf, zs))
    fgo = b.part("distributor.front_gear", fg, (0.0, yf, zs), asm, "machined_steel", collision="convex",
                 source=doc(PARTS, "2J", "Dual Feed Distributor, index 5 Spur Gear w/25 mm Collar"),
                 note="On the front distributor shaft; its mid-shaft position is a figure estimate.")
    b.pivot(fgo, pivot("rotary", "X", 0.0, 360.0, "deg", "stopped", R("distributor.front_gear"),
                       note="Turns with the front shaft; direction is a gameplay_assumption."))
    ig_c = (0.0, yf + 0.06, zs + 0.06)  # meshes with the front gear: centre distance 0.085 = 0.045 + 0.04
    ig = Geo().gear(0.04, 0.02, 26, "X", ig_c).cylinder(0.006, 0.028, "X", (0.004, ig_c[1], ig_c[2]), segments=12)
    igo = b.part("distributor.idler_gear", ig, ig_c, asm, "machined_steel", collision="convex",
                 source=R("distributor.idler_gear"),
                 note="Idler gear meshing with the front gear (GS-TS p.6-16 problem 9 cause 5). The catalogue does not "
                      "name an idler gear; its place just behind and above the front gear is a gameplay_assumption.")
    b.pivot(igo, pivot("rotary", "-X", 0.0, 360.0, "deg", "stopped", R("distributor.idler_gear"),
                       note="Counter-rotates against the front gear; travel and direction are gameplay assumptions."))

    # -- distributor.rear_shaft: shaft, 132 mm lane pulleys, shark gear, 162 mm transport pulley ---
    rs = Geo().cylinder(SHAFT_R, REAR_SHAFT_X[1] - REAR_SHAFT_X[0], "X", ((REAR_SHAFT_X[0] + REAR_SHAFT_X[1]) / 2, yr, zs))
    rs.gear(0.05, 0.02, 32, "X", (0.0, yr, zs))                           # rear distributor shaft gear (OSM Fig 5-20 item 9)
    rsp = Geo().merge(pulley_geo((TBAND_X, yr, zs), TBAND_PULLEY_R, 0.03))  # transport band drive pulley (Fig 1-8 item 1)
    for bx in belt_xs:
        rsp.merge(pulley_geo((bx, yr, zs), PULLEY_R, 0.02))
    rso = b.part("distributor.rear_shaft", rs, ((REAR_SHAFT_X[0] + REAR_SHAFT_X[1]) / 2, yr, zs), asm, "machined_steel",
                 collision="convex", source=doc(OSM, "1-13", "Section 1 Operations, Figure 1-8 item 5 Rear Distributor Shaft"),
                 note="Rear distributor shaft with its gear, which meshes with the shark drive gear at a 1-2 mm tooth gap "
                      "(OSM p.5-19, Figure 5-20 items 8-9), and (extra mesh) the 132 mm lane pulleys and the 162 mm "
                      "transport band drive pulley (PARTS 24J index 2 and 22). Gear place (x 0) and shaft length are figure "
                      "estimates; the shark drive gear belongs to shark.py.")
    b.extra_mesh(rso, 1, rsp, "plastic_white")
    b.pivot(rso, pivot("rotary", "X", 0.0, 360.0, "deg", "stopped", M["distributor.rear_shaft"],
                       note="Turns the elevator; a bind in the transport drive keeps it from turning the elevator fast enough "
                            "(GS-TS p.6-12, EJ cause 3). Direction is a gameplay_assumption."))
    b.action(rso, "rotate", "rotation_euler", 0, [(1, 0.0), (61, 360.0)],
             description="The rear distributor shaft turns while the distributor motor runs (one revolution).",
             source=M["distributor.rear_shaft"])

    # -- distributor.belt: four lanes (two round belts each) and two crossover lanes -------------
    bg = Geo()
    for bx in belt_xs:
        bg.loop_belt((bx, yf, zs), (bx, yr, zs), PULLEY_R, BELT_D, BELT_D, "X", segments=12)
    for xa, xc in xover:
        dx, dy = xc[0] - xa[0], xc[1] - xa[1]
        n = math.hypot(dx, dy)
        wx, wy = -dy / n, dx / n
        for k in (-0.02, 0.02):
            _diag_belt(bg, (xa[0] + wx * k, xa[1] + wy * k, xa[2]), (xc[0] + wx * k, xc[1] + wy * k, xc[2]),
                       0.035, BELT_D, BELT_D)
    bo = b.part("distributor.belt", bg, (0.0, (yf + yr) / 2, zs), asm, "belt_rubber", collision="trimesh",
                source=doc(OSM, "1-15", "Section 1 Operations, Distributor, Figure 1-10 Pin Station"),
                note="Green 12 mm polycord round belts (OSM p.8-7), two per lane: inner lanes (fed by the shark) run "
                     "forward, outer lanes rearward to the overflow chutes, crossover lanes at the front (the research "
                     "scout's reading of the OSM Figure 1-8 arrows; outer lanes end at the overflow chutes, OSM p.1-16). "
                     "All lane belts are drawn on the front and rear shaft pulleys; the reversed outer lanes' own drive "
                     "(through the idler gear) is a manual modelling item. Lane positions are figure estimates.")
    b.pivot(bo, pivot("linear", "-Y", 0.0, 1.0, "m", "stopped", M["distributor.belt"],
                      note="Loops: Track 3 scrolls them (inner lanes forward, outer lanes rearward), no action. Travel per "
                           "step is a gameplay_assumption."))

    # -- distributor.belt_rail: a grooved rail under the top run of every lane belt ---------------
    rl = Geo()
    ry0, ry1 = yf + PULLEY_R + 0.04, yr - PULLEY_R - 0.04
    for bx in belt_xs:
        rl.box_between((bx - 0.0105, ry0, z_top - 0.016), (bx + 0.0105, ry1, z_top - 0.001))
        for side in (-1.0, 1.0):
            lx0, lx1 = sorted((bx + side * 0.0075, bx + side * 0.0105))
            rl.box_between((lx0, ry0, z_top - 0.001), (lx1, ry1, z_top + 0.006))
    b.part("distributor.belt_rail", rl, (0.0, (ry0 + ry1) / 2, z_top - 0.016), asm, "plastic_black", collision="trimesh",
           source=R("distributor.belt_rail"),
           note="Belts must ride in the rail, not on top of it (GS-TS p.6-16 problem 9 cause 6). The catalogue lists long "
                "L.H./R.H. distributor rails and front rails (PARTS 2J index 69, 70, 72, 80, 81). Section is a gameplay_assumption.")

    # -- distributor.pin_station: ten stations over the ten pin holders ----------------------------
    st = Geo()
    for n in pins:
        x, sy = spots[n]
        y0, y1 = sy + STATION_Y0, sy + STATION_Y1
        hw = STATION_W / 2
        st.box_between((x - hw, y0, z_station), (x + hw, y1, z_station + 0.005))                       # retaining bow floor
        for side in (-1.0, 1.0):
            _bb(st, (x + side * hw - 0.002, y0, z_station), (x + side * hw + 0.002, y1, zf))    # housing sides
            _bb(st, (x + side * hw, y0, zf - 0.005), (x + side * (hw + 0.012), y1, zf))         # mounting flanges
        st.box_between((x - hw, y1 - 0.004, z_station), (x + hw, y1, zf))                                # pin stop at the base end
        st.box_between((x - 0.003, y0 + 0.05, z_station + 0.005), (x + 0.003, y0 + 0.10, zf - 0.008))    # ejector flap
        sc = _slider_centre(x, sy, zf)
        st.box_between((sc[0] - 0.008, sc[1] - 0.05, sc[2] - 0.010), (x + hw + 0.001, sc[1] + 0.05, sc[2] - 0.006))  # slider mount
    pso = b.part("distributor.pin_station", st, (0.0, (rows_y[0] + rows_y[-1]) / 2 + STATION_Y0, zf), asm, "painted_steel",
                 collision="trimesh", source=doc(OSM, "1-13", "Section 1 Operations, Distributor (10 pin stations)"),
                 note="Ten steel stations (PARTS 2J index 63), one per pin holder, hung from the station bars; each has an "
                      "ejector flap, a retaining bow and a pin stop (OSM p.1-15, Figure 1-10) and slots for fore/aft "
                      "adjustment (OSM p.5-21), and the slider mounts (PARTS 2J index 18). One registry ID, so one mesh. The "
                      "station's own pin release lever and the pivoting bow are not articulated (manual modelling). The "
                      "stations hang below the belt return runs (the back row runs under the rear shaft); sizes and positions "
                      "are gameplay assumptions. Each station sits over its horizontal pin holder as table.py builds it (hinge "
                      "0.04 m behind the spot, cradle running rearward), spot + 0.06..0.36 m: about 0.25 m further back than "
                      "the scout's figure estimate (5-pin station at H + 0.49 from the schematic OSM Fig 1-8, whose rows are "
                      "compressed); consistency with the table wins.")
    ctx.notes.append(f"distributor: stations z {z_station:.3f}..{zf:.3f}, belts {zs - PULLEY_R - BELT_D:.3f}..{z_top + BELT_D:.3f}, "
                     f"lying pins reach {z_top + BELT_D + 2 * pin_r:.3f}")

    # -- distributor.pin_slider: one slider in each station ---------------------------------------
    sl = Geo()
    for n in pins:
        x, sy = spots[n]
        c = _slider_centre(x, sy, zf)
        sl.box((0.016, 0.10, 0.012), c)
        sl.box((0.006, 0.02, 0.008), (c[0] + 0.011, c[1] - 0.035, c[2]))
    sx5, sy5 = spots[5]
    slo = b.part("distributor.pin_slider", sl, _slider_centre(sx5, sy5, zf), pso, "plastic_white",
                 collision="trimesh", source=doc(PARTS, "2J", "Dual Feed Distributor, index 20 Slider Assembly Complete, 58 Slider Only"),
                 note="Ten pin sliders, one per station, each riding on its slider mount (PARTS 2J index 18, static, in "
                      "distributor.pin_station); one registry ID, so one mesh (per-slider articulation is manual work). Check "
                      "for free operation and cracks (OSM p.7-9); a broken slider jams pins (GS-TS p.6-16). Origin on the "
                      "5-pin station's slider. Shape and place are gameplay assumptions.")
    b.pivot(slo, pivot("linear", "Y", 0.0, 0.02, "m", "home", R("distributor.pin_slider"),
                       note="The documents give no slider motion; a short fore/aft slide is a gameplay_assumption."))

    # -- distributor.guide_tab: TODO(UNVERIFIED) minimal tabs at the station inlets ----------------
    gt = Geo()
    for n in pins:
        x, sy = spots[n]
        y0 = sy + STATION_Y0
        # a lip rising from the front edge of the station floor and flaring forward
        _plank(gt, (x, y0 + 0.002, z_station + 0.003), (x, y0 - 0.010, zf - 0.004), (0.03, 0.0, 0.0), (0.0, 0.0015, 0.0))
    b.part("distributor.guide_tab", gt, (spots[5][0], spots[5][1] + STATION_Y0 + 0.002, z_station + 0.003), asm, "painted_steel",
           collision="trimesh", source=R("distributor.guide_tab"),
           note="TODO(UNVERIFIED): only GS-TS p.6-19 (problem 21 cause 2, 'pin distributor guide tabs are bent') names "
                "these; OSM and PARTS neither name nor locate them. Shown as one small bent tab at each station inlet so a "
                "player can inspect them. Location, count and shape are gameplay assumptions.")

    # -- distributor.overflow_chute: one at the end of each outside lane, with its sock -------------
    ch = Geo()
    sock = Geo()
    y_in, z_in = yr + PULLEY_R + 0.025, z_top - 0.08   # inlet just behind the rear pulleys, below the top run
    y_out, z_out = yr + 0.38, zf - 0.16                 # outlet (figure estimate: chute centred near H + 1.40)
    run = math.hypot(y_out - y_in, z_out - z_in)
    t = ((y_out - y_in) / run, (z_out - z_in) / run)      # along the chute, in the YZ plane
    nrm = (0.0, -t[1], t[0])                              # up out of the chute floor
    for s in (-1.0, 1.0):
        x0 = s * CHUTE_X
        ca: Vec = (x0, y_in, z_in)
        c2: Vec = (x0, y_out, z_out)
        _plank(ch, ca, c2, (0.065, 0.0, 0.0), (0.0, nrm[1] * 0.002, nrm[2] * 0.002))  # floor
        for side in (-1.0, 1.0):  # walls
            off = (x0 + side * 0.065, 0.0, 0.0)
            _plank(ch, (off[0], ca[1] + nrm[1] * 0.05, ca[2] + nrm[2] * 0.05), (off[0], c2[1] + nrm[1] * 0.05, c2[2] + nrm[2] * 0.05),
                   (0.0, nrm[1] * 0.05, nrm[2] * 0.05), (0.002, 0.0, 0.0))
        ch.box((0.04, 0.02, 0.07), (x0, ys1 + 0.008, zf + 0.05))  # shock mount to the rear cross member
        ch.ring(0.062, 0.072, 0.03, "Z", (x0, y_out + 0.03, z_out - 0.02))  # sock clamp
        top = (x0, y_out + 0.03, z_out - 0.03)
        bot = (s * (CHUTE_X - 0.11), y_out + 0.08, SOCK_BOTTOM_Z)
        d = tuple(bot[i] - top[i] for i in range(3))
        dl = math.sqrt(sum(v * v for v in d))
        sock.cylinder(0.064, dl, tuple(v / dl for v in d), tuple((top[i] + bot[i]) / 2 for i in range(3)),
                      segments=20, radius_top=0.05)
    cho = b.part("distributor.overflow_chute", ch, (0.0, y_in, z_in), asm, "painted_steel", collision="trimesh",
                 source=doc(OSM, "1-16", "Section 1 Operations, Figure 1-11 Pin Overflow Area"),
                 note="Right and left overflow chutes (one registry ID, so one mesh) at the ends of the outside lanes; the "
                      "socks face each other so pins land on the transport band (OSM p.5-22 says at least 25 mm of sock above "
                      "the clamp). Pins jam here when dirty (GS-TS p.6-17). Positions and the sock path are figure estimates "
                      "or gameplay assumptions.")
    b.extra_mesh(cho, 1, sock, "pit_curtain")

    # -- distributor.transport_drive: round belt down to the transport band drive assembly ----------
    # The V-belt from the drive assembly to the band is ball_return.transport_band_drive_belt and the band's
    # V-pulley is in ball_return.assembly (ball_return.py), so neither is drawn here.
    tdg = Geo().loop_belt((TBAND_X, yr, zs), (TBAND_X, ty, tz), TBAND_PULLEY_R, TBAND_BELT_D, TBAND_BELT_D, "X")
    tdo = b.part("distributor.transport_drive", tdg, (TBAND_X, ty, tz), asm, "belt_rubber", collision="convex",
                 source=doc(OSM, "5-7", "Section 5 Adjustments, Transport Band Drive Belt Tension Adjustment, Figure 5-5"),
                 note="Green round belt (1.54 m for 12 mm or 1.6 m for 15 mm belts, OSM p.5-7) from the rear shaft's "
                      "transport pulley to the transport band drive assembly (extra mesh: round-belt pulley, jackshaft and the "
                      "V-pulley that ball_return.transport_band_drive_belt wraps). The registry note places it under the "
                      "distributor; the figures put it at the outboard (left) end of the rear shaft. The drive assembly sits "
                      "behind the pit curtain; its height and place are gameplay assumptions.")
    tp = Geo().merge(pulley_geo((TBAND_X, ty, tz), TBAND_PULLEY_R, 0.03))
    tp.cylinder(VPULLEY_R, 0.016, "X", (VBELT_X, ty, tz))
    tp.cylinder(0.01, abs(VBELT_X - TBAND_X) + 0.03, "X", ((VBELT_X + TBAND_X) / 2, ty, tz), segments=12)
    b.extra_mesh(tdo, 1, tp, "machined_steel")
    b.pivot(tdo, pivot("linear", "Z", 0.0, 1.6, "m", "stopped", R("distributor.transport_drive"),
                       note="A loop and its pulleys: Track 3 scrolls the belt, no action. Travel is one 15 mm round-belt length "
                            "(1.6 m, OSM p.5-7). A bind here keeps the rear shaft from turning the elevator (GS-TS p.6-12, EJ cause 3)."))
