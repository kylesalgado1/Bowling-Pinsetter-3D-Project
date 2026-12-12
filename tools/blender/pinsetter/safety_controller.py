"""The GS-X Safety Power Controller (safety_controller.*, 11 registry components, Kyle approved 2026-12-11).

Source: GS-X Pinsetter with Advanced (CE) Guarding Operation Manual 47-902005-GBR (``OM``; printed page N = PDF
page N).

* p.15 Figure 'Safety Power Controller' draws the box and numbers its parts: (1) hold-to-run access hole,
  (2) blue restart button, (3) emergency stop button, (4) red Power On LED, (5) yellow Ready for Restart LED,
  (6) green Restart Photosensors LED, (7) fuse, (8) main power switch, (9) 3-phase power in and (10) power out
  to the Nexgen on the top, (11) contactors, (12) power supply, (13) control module inside, and (14) to (18) the
  connectors on the bottom (front photosensor restart, door interlock, masking unit interlock, send and receive
  photosensor). p.17 names the colours of the restart button (blue) and the LEDs.
* p.12 Figure 'Advanced (CE) Guard Packages' draws the controller (item 1) at the back of the machines, beside
  the mechanic's remote display (item 2), on the rear guarding. This build has no rear guarding or rear doors:
  the box stands on stand-off arms from the elevator's ball-return rear post (``Layout.safety_controller_center``),
  its face to the rear where the mechanic stands. Figure reading and gameplay_assumption.
* p.16 item 14: the photosensor restart button is "typically located on the back of the odd lane pinsetter, under
  the Nexgen display". This is the odd lane; taking the rear control box (OSM p.2-7) as that display is an
  inference. It is a separate small box under the rear control box, wired to the controller (registry parent).
* p.15 item 6, p.17 ("the photosensor located on the masking unit"), p.16 items 17-18 ("at the front of the
  pinsetters") and p.7 (sender to receiver at most 7 m): the sender and the receiver are on the back face of the
  masking unit (lane.glb), one at each end of this lane's masking. On a real lane pair the beam spans the pair;
  only this lane exists in the assets (gameplay_assumption).
* Deferred: ``safety_controller.rear_door_interlock`` (on the interlocked rear access doors, OM p.12 item 6, p.16
  item 15) and ``safety_controller.masking_unit_interlock`` (on the masking unit's guard frame, OM p.12 item 12):
  no asset models the rear doors or the masking unit's frame and lift, so a switch would float. The core reads
  them as switches (``switch_changed``); Track 3 needs no geometry for that.

Nothing here is movable in the registry (switches, buttons and LEDs are Godot's state): no pivots, no actions.
Sizes are gameplay_assumption (no size is printed); the face layout follows the p.15 figure's order.
"""

from __future__ import annotations

from bslib.build import Geo
from pinsetter.common import OM, Ctx, Vec, doc

FIG15 = "Safety Power Controller, Figure 'Safety Power Controller'"
WALL = 0.002          # sheet thickness of the enclosure door (assumption)
COL_DX = 0.075        # the control column's centre from the box's left edge as seen from behind (+X edge): p.15 figure
ARM = (0.03, 0.024)   # stand-off arms: height (z), depth (y)
RESTART_BOX = (0.045, 0.05, 0.06)  # photosensor restart button box (x, y, z): assumption
SENSOR = (0.035, 0.03, 0.10)       # photosensor housing (x, y, z): assumption
SENSOR_Z = 0.07       # sensor centre above the masking unit's bottom edge (assumption)
PICK = 0.012          # half size of the padded pick boxes on the small face controls (LEDs), so a pointing ray finds them


def _face_point(c: Vec, size: Vec, dx_from_left: float, z: float, out: float = 0.0) -> Vec:
    """A point on the box's rear face (+Y), ``dx_from_left`` from its +X edge (the viewer's left, behind the
    machine), at height ``z``, ``out`` proud of the face."""
    return (c[0] + size[0] / 2 - dx_from_left, c[1] + size[1] / 2 + out, z)


def build(ctx: Ctx) -> None:
    b, L = ctx.b, ctx.L
    c, size = L.safety_controller_center, L.safety_controller_size
    x0, x1 = c[0] - size[0] / 2, c[0] + size[0] / 2
    y0, y1 = c[1] - size[1] / 2, c[1] + size[1] / 2
    z0, z1 = c[2] - size[2] / 2, c[2] + size[2] / 2
    face = y1
    right_dir, up_dir = (-1.0, 0.0, 0.0), (0.0, 0.0, 1.0)   # lettering read from behind the machine (normal +Y)

    # -- the enclosure ------------------------------------------------------------------------------------------
    g = Geo()
    g.box_between((x0, y0, z0), (x1, y1 - WALL, z1))                       # body
    g.box_between((x0 + 0.004, y1 - WALL, z0 + 0.004), (x1 - 0.004, y1, z1 - 0.004))  # door (closed)
    for z in (z0 + 0.02, z1 - 0.02):                                        # door screws
        for x in (x0 + 0.015, x1 - 0.015):
            g.cylinder(0.004, 0.003, "Y", (x, face + 0.0015, z), segments=10)
    # (9) 3-phase power in and (10) power out to the Nexgen: cable glands on the top (p.15)
    for i, x in enumerate((c[0] + 0.02, c[0] - 0.05)):
        g.cylinder(0.014, 0.022, "Z", (x, c[1], z1 + 0.011), segments=16)
        g.cylinder(0.009, 0.06, "Z", (x, c[1], z1 + 0.052), segments=12)    # cable stub
    # (14)-(18): five connectors on the bottom (p.15 bottom view)
    for i in range(5):
        x = x1 - 0.04 - i * 0.045
        g.cylinder(0.009, 0.018, "Z", (x, c[1] + 0.02, z0 - 0.009), segments=12)
    # name plate (p.15 figure: a label at the top of the box; its text is not modelled)
    g.box_between((c[0] - 0.09, face, z1 - 0.07), (c[0] + 0.01, face + 0.001, z1 - 0.03))
    # (7) fuse holder, (1) hold-to-run access hole cover plate
    fz = z1 - 0.215
    g.cylinder(0.007, 0.012, "Y", _face_point(c, size, COL_DX + 0.03, fz, 0.006), segments=12)
    g.box_between(_face_point(c, size, COL_DX + 0.025, z0 + 0.02, 0.0), _face_point(c, size, COL_DX - 0.025, z0 + 0.06, 0.002))
    for dx in (COL_DX - 0.018, COL_DX + 0.018):
        for dz in (0.027, 0.053):
            g.cylinder(0.0025, 0.002, "Y", _face_point(c, size, dx, z0 + dz, 0.003), segments=8)
    # stand-off arms to the elevator's ball-return rear post (assumption: OM p.12 mounts it on rear guarding)
    post_x = L.elevator_half_x
    arm_y = (L.elevator_y1 - 0.014 - ARM[1], L.elevator_y1 - 0.014)
    for z in (z0 + 0.06, z1 - 0.06):
        g.box_between((post_x, arm_y[0], z - ARM[0] / 2), (x0, arm_y[1], z + ARM[0] / 2))
        g.box_between((post_x, arm_y[0] - 0.006, z - ARM[0] / 2), (post_x + 0.004, arm_y[1], z + ARM[0] / 2))  # foot on the post
    body = Geo().box_between((x0, y0, z0), (x1, y1, z1))   # collider: the enclosure only, so face controls stay pickable
    asm = b.part("safety_controller.assembly", g, c, None, "controller_case", collision="convex", collision_geo=body,
                 source=doc(OM, "15", FIG15),
                 note="GS-X Safety Power Controller, one per lane pair (OM p.15 item 3: the emergency stop shuts down power to "
                      "both pinsetters of the lane pair). Box, door, top cable glands (items 9, 10), bottom connectors (items 14-18), fuse (7), "
                      "hold-to-run access cover (1) and a name plate, from the OM p.15 figure (proportions; no size printed). "
                      "The lettering MAIN POWER and RESTART (mesh_01, mesh_02) is gameplay_assumption, not the figure's text. "
                      "Contactors, power supply and control module (items 11-13) are inside the closed door and not modelled. "
                      "OM p.12 draws it at the back of the machines beside the mechanic's remote display, on rear guarding this "
                      "build does not have, so it stands on two stand-off arms from the elevator's ball-return rear post, its "
                      "face to the rear (Layout.safety_controller_center: figure reading and gameplay_assumption). It is a "
                      "registry root homed in pinsetter.glb: a copy of that GLB used as an even lane carries a controller "
                      "its pair does not have.")

    # -- controls on the face (OM p.15 figure order, top to bottom in one column) ---------------------------------
    sw_z = z1 - 0.15
    sw_c = _face_point(c, size, COL_DX, sw_z)
    sg = Geo().cylinder(0.034, 0.008, "Y", (sw_c[0], face + 0.004, sw_z), segments=32)       # switch face plate
    sg.cylinder(0.022, 0.012, "Y", (sw_c[0], face + 0.014, sw_z), segments=24)                # hub
    sg.box_between((sw_c[0] - 0.008, face + 0.012, sw_z - 0.036), (sw_c[0] + 0.008, face + 0.034, sw_z + 0.036))  # handle
    b.part("safety_controller.main_power_switch", sg, sw_c, asm, "button_red", collision="convex",
           source=doc(OM, "16", "Safety Power Controller, item 8 Main Power Switch"),
           note="Item 8 (OM p.15 figure, p.16): a rotary switch with a handle, upper left of the face as seen from behind. "
                "Off disconnects power to the Nexgen box and disables both pinsetters and the ball accelerator (p.16); "
                "locked off with a lockout device for service (p.35, p.38 step 1). Registry movable: false, so no pivot: the "
                "handle is shown vertical (gameplay_assumption for 'on'); Godot turns the node about its local Y "
                "(Blender +Y, the face normal; glTF -Z) through the node origin, the switch centre, to show off.")
    lb = Geo()
    lb.text("MAIN POWER", 0.008, (sw_c[0], face + 0.001, sw_z + 0.05), right_dir, up_dir, 0.0006)
    b.extra_mesh(asm, 1, lb, "label_light")

    led_z = z1 - 0.255
    for cid, dx, mat, item, colour in (
            ("safety_controller.restart_photosensors_led", COL_DX - 0.03, "led_green", "6", "green"),
            ("safety_controller.ready_for_restart_led", COL_DX, "led_yellow", "5", "yellow"),
            ("safety_controller.power_on_led", COL_DX + 0.03, "led_red", "4", "red")):
        p = _face_point(c, size, dx, led_z)
        lg = Geo().cylinder(0.007, 0.004, "Y", (p[0], face + 0.002, led_z), segments=16)
        lg.sphere(0.005, (p[0], face + 0.004, led_z), segments=12, rings=6)
        pick = Geo().box_between((p[0] - PICK, face, led_z - PICK), (p[0] + PICK, face + 0.012, led_z + PICK))
        b.part(cid, lg, p, asm, mat, collision="convex", collision_geo=pick,
               source=doc(OM, "15", f"Safety Power Controller, item {item}"),
               note=f"Item {item}, the {colour} LED (OM p.15 figure; colour p.15, p.17), in a row of three with green, yellow "
                    "and red from left to right as seen from behind (figure order). Its material is used by this node only and "
                    "is shown unlit: Godot lights it with an emissive material override (safety_controller_changed). Size: "
                    f"gameplay_assumption. Collision: a {2 * PICK * 1000:.0f} mm box (the three LED pick boxes do not "
                    "overlap) so a pointing ray finds the small lens.")

    es_z = z0 + 0.19
    es_c = _face_point(c, size, COL_DX, es_z)
    eg = Geo().cylinder(0.020, 0.016, "Y", (es_c[0], face + 0.010, es_z), segments=24)       # collar
    eg.cylinder(0.026, 0.012, "Y", (es_c[0], face + 0.024, es_z), segments=32, radius_top=0.024)  # red mushroom head
    es = b.part("safety_controller.emergency_stop_button", eg, es_c, asm, "button_red", collision="convex",
                source=doc(OM, "15", "Safety Power Controller, item 3 Emergency Stop Switch"),
                note="Item 3 (OM p.15): push to remove power from the Nexgen box and both pinsetters of the pair; twist to "
                     "deactivate (p.17). A red mushroom head on a yellow 'EMERGENCY-STOP' disc (mesh_01; the figure letters "
                     "EMERGENCY-STOP round it; parts 56N item 4 Emergency Stop Decal). Shown released. Registry movable: false, "
                     "no pivot: Godot pushes the node along its local -Y (Blender), into the face, to show it pressed.")
    disc = Geo().cylinder(0.040, 0.002, "Y", (es_c[0], face + 0.001, es_z), segments=40)
    b.extra_mesh(es, 1, disc, "estop_yellow")

    rs_z = z0 + 0.10   # far enough below the e-stop head that a mechanic looking down still sees it
    rs_c = _face_point(c, size, COL_DX, rs_z)
    rg = Geo().cylinder(0.019, 0.004, "Y", (rs_c[0], face + 0.002, rs_z), segments=24)
    rg.cylinder(0.014, 0.010, "Y", (rs_c[0], face + 0.009, rs_z), segments=24)
    b.part("safety_controller.restart_button", rg, rs_c, asm, "button_blue", collision="convex",
           source=doc(OM, "17", "Pinsetter Power-up Procedure - Safety Controller, step 3 (the blue 'Restart' button)"),
           note="Item 2 (OM p.15 figure, below the emergency stop): restarts the controller when the yellow LED is on "
                "(p.15, p.17). Blue (p.17). Registry movable: false: Godot shows the press.")
    lr = Geo()
    lr.text("RESTART", 0.007, (rs_c[0], face + 0.001, rs_z - 0.03), right_dir, up_dir, 0.0006)
    b.extra_mesh(asm, 2, lr, "label_light")

    # -- photosensor restart button, under the rear control box (OM p.16 item 14) ---------------------------------
    pc = L.photosensor_restart_center
    bx, by, bz = RESTART_BOX
    ex = L.elevator_half_x
    pg = Geo().box_between((pc[0] - bx / 2, pc[1] - by / 2, pc[2] - bz / 2), (pc[0] + bx / 2, pc[1] + by / 2, pc[2] + bz / 2))
    face_x = pc[0] + bx / 2
    pg.box_between((ex, pc[1] - 0.006, pc[2] - 0.015), (pc[0] - bx / 2, pc[1] + 0.006, pc[2] + 0.015))   # stand-off
    pg.box_between((ex, pc[1] - 0.02, pc[2] - 0.02), (ex + 0.004, pc[1] + 0.02, pc[2] + 0.02))          # foot
    pb = b.part("safety_controller.photosensor_restart_button", pg, (face_x, pc[1], pc[2]), asm, "controller_case",
                collision="box", source=doc(OM, "16", "Safety Power Controller, item 14 Front Photosensor Restart"),
                note="The photosensor restart button (OM p.16 item 14: 'typically located on the back of the odd lane "
                     "pinsetter, under the Nexgen display'; pressing it re-activates the photo sensors, p.17). This is the "
                     "odd lane; that the display meant is the mechanic's rear control box (OSM p.2-7) is an inference, so the "
                     "button sits in a small box under it, facing the same way (+X), on a stand-off from the elevator side. "
                     "Wired to the controller's item 14 connector, so its registry parent is the controller although it is "
                     "not on the box. Box, button (mesh_01) and the lettering PHOTO RESTART (mesh_02) are gameplay_assumption.")
    btn = Geo().cylinder(0.013, 0.004, "X", (face_x + 0.002, pc[1], pc[2]), segments=24)
    btn.cylinder(0.010, 0.008, "X", (face_x + 0.006, pc[1], pc[2]), segments=24)
    b.extra_mesh(pb, 1, btn, "button_grey")
    pl = Geo()
    pl.text("PHOTO RESTART", 0.004, (face_x, pc[1], pc[2] + 0.022), (0.0, 1.0, 0.0), (0.0, 0.0, 1.0), 0.0005)
    b.extra_mesh(pb, 2, pl, "label_light")

    # -- safety photo sensor: sender and receiver on the masking unit's back face ---------------------------------
    f = ctx.f
    m_bot = b.dim("lane.masking_bottom_height")
    m_back = f.headpin_y - b.dim("lane.masking_back_to_headpin")
    kb = f.kickback_half_spacing
    x_send = -kb - b.dim("lane.kickback_thickness") + 0.03          # the masking unit's -X end (build_lane.py)
    x_recv = kb + b.dim("lane.capping_width") - 0.03                # its +X end
    spacing = x_recv - x_send
    max_spacing = b.dim("safety_controller.photosensor_max_spacing")
    if spacing > max_spacing:
        raise ValueError(f"photosensor sender and receiver are {spacing:.2f} m apart (OM p.7: at most {max_spacing} m)")
    sx, sy, sz = SENSOR
    z = m_bot + SENSOR_Z
    yc = m_back + sy / 2 + 0.004                                     # 4 mm bracket off the masking back face

    def housing(g: Geo, x: float, lens_dir: float) -> None:
        g.box_between((x - sx / 2, yc - sy / 2, z - sz / 2), (x + sx / 2, yc + sy / 2, z + sz / 2))
        g.box_between((x - sx / 2, m_back, z - sz / 2 + 0.01), (x + sx / 2, yc - sy / 2, z + sz / 2 - 0.01))  # bracket
        g.cylinder(0.008, 0.003, "X", (x + lens_dir * (sx / 2 + 0.0015), yc, z), segments=16)  # lens window

    sg2 = Geo()
    housing(sg2, x_send, 1.0)
    recv = Geo()
    housing(recv, x_recv, -1.0)
    col = Geo()
    for x in (x_send, x_recv):
        col.box_between((x - sx / 2, m_back, z - sz / 2), (x + sx / 2, yc + sy / 2, z + sz / 2))
    ps = b.part("safety_controller.safety_photosensor", sg2, (x_send + sx / 2, yc, z), asm, "sensor",
                collision="trimesh", collision_geo=col,
                source=doc(OM, "16", "Safety Power Controller, items 17 Send Photo Sensor and 18 Receive Photo Sensor"),
                note="The safety photo sensor: sender (this mesh, origin on its lens) and receiver (mesh_01), at the front of "
                     "the pinsetters (OM p.16 items 17, 18), on the masking unit (p.15 item 6, p.17), at most 7 m apart (p.7; "
                     f"here {spacing:.2f} m). Mounted on the masking unit's back face (lane.masking_unit, lane.glb) near its "
                     "bottom edge, one at each end of this lane's masking, lenses facing each other across the lane; on a real "
                     "lane pair the beam spans both lanes, and only this lane exists in the assets (gameplay_assumption). The "
                     "beam is the line between the two lenses. They do not follow the masking unit if Godot lifts it. One "
                     "trimesh collider holds both housings. Housing sizes and heights: gameplay_assumption.")
    b.extra_mesh(ps, 1, recv, "sensor")

    for cid, reason in (
            ("safety_controller.rear_door_interlock",
             "The door interlock switch is on the interlocked rear access doors of the Advanced (CE) guarding (OM p.12 item 6, "
             "p.16 item 15; p.17 names the 'ball return door interlocks switches'); no asset models the rear doors or guarding, so a switch would "
             "float. The core reads it through switch_changed; it needs no geometry."),
            ("safety_controller.masking_unit_interlock",
             "The masking unit interlock switch is on the masking unit's guard frame (OM p.12 item 12, p.16 item 16) and is "
             "actuated with the masking unit down (p.8 b); no asset models that frame or the masking unit's lift, so a "
             "switch would float. The core reads it through switch_changed; it needs no geometry.")):
        b.defer(cid, reason)
    ctx.notes.append(f"safety_controller: box x {x0:.3f}..{x1:.3f}, y {y0:.3f}..{y1:.3f}, z {z0:.3f}..{z1:.3f}; "
                     f"photosensor {x_send:.3f} to {x_recv:.3f} at y {yc:.3f}, z {z:.3f}")
