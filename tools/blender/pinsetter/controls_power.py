"""controls.* and power.* homed in the pinsetter: the mechanic's rear control box with its SET switch
and RUN/STOP toggle, and the incoming power (drop cord, L15-20 connection, P14 power-in).

* Rear control box (OSM p.2-7, Figure 2-5): mounted on the ball-return side (+X for the odd lane) of
  the elevator, at ``L.rear_box_center`` (figure estimate). Three controls top to bottom: SET, RESET,
  RUN/STOP toggle; the cable leaves from the top (it plugs into P3/P21 of the Nexgen box). The
  registry has IDs for SET (``controls.rear_set_switch``, child of the box) and the RUN/STOP toggle
  (``controls.mechanic_stop_switch``, whose registry parent is ``pinsetter.assembly``, not the box).
  RESET has no ID and is static detail on the box.
* Power (PREINST 10-095400-041 p.26, GS Pinsetter Power Outlet Information, Detail A): a customer
  drop cord from a ceiling junction box 30 in left of the ball-return centre line
  (``L.junction_box``) down to an L15-20R / L15-20P connection 40 in above the lane surface, then the
  pair's Safety Power Controller (OM p.15 items 9-10) and its output to P14 (AC power-in) on the
  Nexgen box (OSM p.3-5 Figure 3-3 item 14).

The bowler's reset button, the manager's remote and the house breaker live in the environment asset.
Nothing here is movable in the registry: no pivots, no actions (Godot owns switch state).
"""

from __future__ import annotations

from bslib.build import Geo
from pinsetter.common import OSM, PREINST, Ctx, doc, ref
from pinsetter.nexgen import nexgen_box, p14_point

# Lane surface to the L15-20R / L15-20P joint: 40 in (1016 mm), printed in PREINST p.26 Detail A.
LABEL_H = 0.004  # capital height of the lettering on the rear control box (figure estimate)
REAR_BOX = (0.05, 0.09, 0.17)  # rear control box x (depth), y, z: gameplay_assumption, Figure 2-5 proportions


def build(ctx: Ctx) -> None:
    b, L = ctx.b, ctx.L
    frame = ctx.obj("pinsetter.assembly")
    fig25 = "Section 2 Electronics, Switches, Solenoids and Motors, Mechanic's Rear Control Switches, Figure 2-5"

    # -- mechanic's rear control box on the ball-return side of the elevator ---------------------
    cx, cy, cz = L.rear_box_center
    dx, dy, dz = REAR_BOX
    xa, xb = cx - dx / 2, cx + dx / 2          # the control face is +X (outward, ball-return side)
    g = Geo().box_between((xa, cy - dy / 2, cz - dz / 2), (xb, cy + dy / 2, cz + dz / 2))
    # stand-off bracket to the elevator's ball-return side (elevator_half_x); its shape is a gameplay_assumption
    ex = L.elevator_half_x
    for sy in (-1.0, 1.0):
        g.box_between((ex, cy + sy * (dy / 2 - 0.004) - 0.004, cz - dz / 2 + 0.01),
                      (xa, cy + sy * (dy / 2 - 0.004) + 0.004, cz + dz / 2 - 0.01))
    g.box_between((ex, cy - dy / 2, cz + dz / 2 - 0.02), (ex + 0.004, cy + dy / 2, cz + dz / 2 + 0.02))
    g.box_between((ex, cy - dy / 2, cz - dz / 2 - 0.02), (ex + 0.004, cy + dy / 2, cz - dz / 2 + 0.01))
    for z in (cz + dz / 2 - 0.015, cz - dz / 2 + 0.015):   # the four face screws of Figure 2-5
        for y in (cy - dy / 2 + 0.012, cy + dy / 2 - 0.012):
            g.cylinder(0.004, 0.003, "X", (xb + 0.0015, y, z), segments=10)
    box = b.part("controls.rear_control_box", g, (cx, cy, cz), frame, "controller_case", collision="box",
                 source=doc(OSM, "2-7", fig25),
                 note="Mounted on the ball-return side of the elevator (OSM p.2-7) at Layout.rear_box_center (figure estimate); "
                      f"a stand-off bracket reaches the elevator side at Layout.elevator_half_x (x {cx:.2f} against the scout's 0.38, so "
                      "the box clears the elevator side plate). Size is a gameplay_assumption "
                      "from Figure 2-5's proportions. Controls on the +X face, top to bottom: SET, RESET (mesh_01), RUN/STOP. "
                      "The words SET, RESET, RUN and STOP that Figure 2-5 letters on the box are mesh_03 (thin raised text; "
                      "typeface, size and colour are gameplay assumptions).")
    reset = Geo().cylinder(0.014, 0.003, "X", (xb + 0.0015, cy, cz), segments=24)
    reset.cylinder(0.011, 0.008, "X", (xb + 0.004, cy, cz), segments=24)
    b.extra_mesh(box, 1, reset, "button_grey")
    stub = Geo().polyline_tube([(cx, cy, cz + dz / 2), (cx, cy, cz + dz / 2 + 0.05),
                               (cx - 0.03, cy, cz + dz / 2 + 0.09), (ex, cy, cz + dz / 2 + 0.09)], 0.005, 8)
    stub.cylinder(0.008, 0.012, "Z", (cx, cy, cz + dz / 2 + 0.006), segments=12)
    b.extra_mesh(box, 2, stub, "wire_black")
    # Lettering on the control face, as OSM Figure 2-5 prints it on the box: SET to the right of the top
    # button, RESET to the right of the second, RUN above the toggle and STOP below it (four separate
    # words). The +X face is read from outside, so the text runs along +Y. Typeface, size and colour are
    # gameplay assumptions.
    lab = Geo()
    y_dir, z_dir = (0.0, 1.0, 0.0), (0.0, 0.0, 1.0)
    lab.text("SET", LABEL_H, (xb, cy + 0.018, cz + 0.05), y_dir, z_dir, 0.0005, "LEFT")
    lab.text("RESET", LABEL_H, (xb, cy + 0.018, cz), y_dir, z_dir, 0.0005, "LEFT")
    lab.text("RUN", LABEL_H, (xb, cy, cz - 0.030), y_dir, z_dir, 0.0005)
    lab.text("STOP", LABEL_H, (xb, cy, cz - 0.073), y_dir, z_dir, 0.0005)
    b.extra_mesh(box, 3, lab, "label_light")

    set_c = (xb, cy, cz + 0.05)  # top of the three controls (Figure 2-5): figure estimate
    sg = Geo().cylinder(0.014, 0.003, "X", (xb + 0.0015, set_c[1], set_c[2]), segments=24)
    sg.cylinder(0.011, 0.008, "X", (xb + 0.004, set_c[1], set_c[2]), segments=24)
    b.part("controls.rear_set_switch", sg, set_c, box, "button_grey", collision="convex",
           source=doc(OSM, "2-7", fig25 + ", SET (top push button)"),
           note="Top push button of the rear control box: sets the last known combination of pins (OSM p.2-7 item 1). "
                "Registry movable: false, so no pivot; Godot owns the press. Position: figure estimate (Figure 2-5 "
                "proportions on the box); size is a gameplay_assumption.")

    tog_c = (xb, cy, cz - 0.055)  # bottom control (Figure 2-5): figure estimate
    tg = Geo().cylinder(0.009, 0.006, "X", (xb + 0.003, tog_c[1], tog_c[2]), segments=16)
    tg.rod((xb + 0.006, tog_c[1], tog_c[2]), (xb + 0.024, tog_c[1], tog_c[2] + 0.007), 0.0025, 10)
    tg.sphere(0.0038, (xb + 0.024, tog_c[1], tog_c[2] + 0.007), segments=10, rings=6)
    b.part("controls.mechanic_stop_switch", tg, tog_c, frame, "switch_actuator", collision="convex",
           source=doc(OSM, "2-7", fig25 + ", item 1 RUN/STOP toggle switch"),
           note="The RUN/STOP toggle at the bottom of the mechanic's rear control box (Figure 2-5 item 1); it must be in STOP "
                "before entering the machine (OSM p.2-7). Registry parent_id is pinsetter.assembly, so it is not parented to "
                "the box although it sits on it. Shown in RUN (up, where Figure 2-5 prints RUN). Registry movable: false: no pivot. Position: figure "
                "estimate (Figure 2-5 proportions on the box); size is a gameplay_assumption.")

    # -- power: drop cord, L15-20 connection, adapter cable into P14 -----------------------------
    nb = nexgen_box(L)
    jx, jy, jz = L.junction_box
    plug_z = b.dim("pinsetter.power_connection_height")  # 40 in above the lane (PREINST p.26)
    py = nb.y0 - 0.06                      # the cord hangs in front of the Nexgen box (gameplay_assumption)
    plug_half = 0.07                       # each half of the mated L15-20 pair (gameplay_assumption)
    b.use_dimension("lane.capping_width")
    conn = Geo()
    conn.cylinder(0.028, plug_half, "Z", (jx, py, plug_z + plug_half / 2), segments=24)   # L15-20R (cord end)
    conn.cylinder(0.026, plug_half, "Z", (jx, py, plug_z - plug_half / 2), segments=24)   # L15-20P (adapter)
    conn.cylinder(0.030, 0.006, "Z", (jx, py, plug_z), segments=24)
    sup = b.part("power.supply_connections", conn, (jx, py, plug_z), frame, "connector", collision="convex",
                 source=ref(ctx, "power.supply_connections"),
                 note="GS-TS p.6-14 ('faulty power supply connections') does not say which connections it means. Modelled, as an "
                      "inference, as the incoming power connections: the LEMA L15-20R / L15-20P joint 40 in above the lane "
                      "(PREINST 10-095400-041 p.26 Detail A, printed) and, as mesh_01, the P14 AC power-in receptacle with the "
                      "adapter plug on the Nexgen box (OSM p.3-5 Figure 3-3 item 14; p.3-6 item 14; the 'P14' lettered above it "
                      "is part of the Nexgen box's lettering). The joint hangs 0.06 m in "
                      "front of the box, directly under the junction box (x = Layout.junction_box), so it sits ~0.15 m ahead of "
                      "and ~0.07 m left of the scout point at the box. Plug sizes are gameplay assumptions.")
    px, pyy, pz = p14_point(L)
    p14 = Geo().box_between((px - 0.004, pyy - 0.028, pz - 0.028), (px, pyy + 0.028, pz + 0.028))
    p14.cylinder(0.022, 0.018, "X", (px - 0.013, pyy, pz), segments=24)
    p14.cylinder(0.020, 0.045, "X", (px - 0.044, pyy, pz), segments=24)
    b.extra_mesh(sup, 1, p14, "connector")

    cord = Geo()
    jb_bottom = jz - 0.03
    # cord and adapter waypoints: gameplay_assumption (PREINST p.26 draws the cord hanging in front of the box)
    cord.polyline_tube([(jx, jy, jb_bottom), (jx, jy, jb_bottom - 0.30), (jx, (jy + py) / 2, 1.8), (jx, py, 1.25),
                        (jx, py, plug_z + plug_half)], 0.008, 8)
    p_end = px - 0.066
    # The CE controller has separate supply and output glands (OM p.15,
    # items 9 and 10). Rise from the side cabinet and follow the tray
    # above the motor bank, leaving the rear openings clear.
    sx, sy, sz = L.safety_controller_center
    stub_z = sz + L.safety_controller_size[2] / 2 + 0.082
    for i in range(2):
        x = sx + (0.020 if i == 0 else -0.050)
        trunk = -L.frame_x_c + 0.035 - i * 0.022
        high = L.frame_top_z + 0.402 + i * 0.022
        front = L.y_front + 0.020 - i * 0.025
        # Keep the two risers on opposite sides of the trouble-light lead until above it.
        riser = -L.frame_x_c + (0.025 if i == 0 else -0.050)
        path = [(x, sy, stub_z), (x, sy, stub_z + 0.04),
                (riser, sy - 0.045, stub_z + 0.10), (riser, L.y_rear + 0.05, high - 0.06),
                (trunk, L.y_rear - 0.01, high), (trunk, front + 0.04, high), (trunk + 0.04, front, high)]
        if i == 0:
            path += [(0.042, front, high), (0.008, py, 1.74), (0.008, py, plug_z - 0.10),
                     (jx - 0.10, py, plug_z - 0.16), (jx, py, plug_z - 0.13), (jx, py, plug_z - plug_half)]
        else:
            path += [(-0.04, front, high), (-0.080, pyy, high - 0.06),
                     (-0.080, pyy, pz + 0.045), (p_end - 0.040, pyy, pz), (p_end, pyy, pz)]
        cord.polyline_tube(path, 0.008, 8)
    main = b.part("power.main_cable", cord, (jx, py, plug_z), frame, "wire_black", collision=None,
                  source=doc(PREINST, "26", "GS Pinsetter Power Outlet Information, Detail A and side view"),
                  note="Customer drop cord (type S, 3 or 4 conductor + ground, 12 gauge) from the ceiling junction box 30 in left "
                       "of the ball-return centre line down to the L15-20 connection (PREINST p.26), then via the Safety Power "
                       "Controller (OM p.15 items 9, 10) to P14 of the Nexgen. The junction box (mesh_01) is at Layout.junction_box "
                       "(ceiling height is a gameplay_assumption). The cord hangs 0.06 m in front of the Nexgen box, so its origin "
                       "(the L15-20 joint) is ~0.15 m ahead of the scout point at the box. Routes are gameplay assumptions. "
                       "Non-collidable (asset_manifest).")
    jb = Geo().box((0.10, 0.10, 0.06), (jx, jy, jz))
    jb.cylinder(0.012, 0.02, "Z", (jx, jy, jb_bottom - 0.01), segments=12)
    b.extra_mesh(main, 1, jb, "machined_steel")

    ctx.notes.append(f"controls: rear box x {xa:.3f}..{xb:.3f} (elevator side {ex:.3f}); power plug at z {plug_z}")
