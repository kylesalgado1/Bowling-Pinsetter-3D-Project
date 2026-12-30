"""Wiring: cables from switches, motors and solenoids to the Nexgen box (built last).

GS-TS Section 6 names each of these wires or cables (registry doc_refs) and where they run between
("switch B to Nexgen controller", "H.V. PCB to table motor and brake"), but no document draws their
route. Every route here is a gameplay_assumption: a cable leaves its part, runs out past the side frame
on its side of the machine, climbs to a trunk above the frame top (clear of the motors, the switch
cluster and the tower) and runs forward to a terminal mounted behind the pair's Nexgen controller.

A cable whose part moves (on the table carriage, a swing shaft, the ball door) cannot be a rigid
mesh all the way to the box without faking its motion, so it is modelled as the short pigtail that
moves with the part, ending in a connector. The flexible run to the harness is left to Track 3 or
manual modelling. The table harness itself rides the table carriage (cable channels along the
table's right side).
"""

from __future__ import annotations

import bpy

from bslib.build import Geo

from pinsetter.common import Ctx, Vec, ref
from pinsetter.frame import TERMINAL_DY, TERMINAL_HALF, TERMINAL_Z, TUBE as FRAME_TUBE
from pinsetter.nexgen import nexgen_box
from pinsetter.table import SHAFT_Z, TAPER_Y, WALL_H, bar, shaft_rows, tray_half_width

RADIUS = 0.006


SIGNAL_HEIGHT = 0.255   # relative to the frame top
SIGNAL_PITCH = 0.014
# Each side uses a single vertical stack. Upper sockets take the
# innermost drop. Lower sockets wrap the outside of the bend.
LEFT_STACK = ("switch_g", "sweep_motor", "table_motor", "switch_ts1", "trouble_light_cable")
RIGHT_STACK = ("switch_sm", "switch_b", "switch_c", "switch_d", "switch_a", "switch_cluster_cable",
               "switch_oor", "switch_ts2", "pin_count_switch")
SOCKET = {f"wiring.{name}": i for stack in (LEFT_STACK, RIGHT_STACK) for i, name in enumerate(stack)}


# wiring id -> registry parent (the part the cable starts at)
CABLES: tuple[str, ...] = (
    "wiring.switch_a", "wiring.switch_b", "wiring.switch_c", "wiring.switch_d",
    "wiring.switch_sm", "wiring.switch_g", "wiring.switch_st", "wiring.switch_oor",
    "wiring.switch_ts1", "wiring.switch_ts2", "wiring.pin_count_switch",
    "wiring.table_motor", "wiring.sweep_motor", "wiring.sweep_release",
    "wiring.stroke_limiter_solenoid", "wiring.switch_cluster_cable",
    "wiring.trouble_light_cable", "wiring.ball_door_cable", "wiring.ball_lift_cable",
    "wiring.foul_optical_trigger_cable",
)


# Direction of the short pigtail on a moving part (default +X), chosen so it stays clear of the
# parts around it through the part's own motion (checked with clash_check.py --play).
PIGTAIL_DIR: dict[str, tuple[float, float, float]] = {
    "wiring.switch_st": (0.0, 0.0, 1.0),                 # up out of the tray, between the main rack and the harness
    "wiring.stroke_limiter_solenoid": (-0.70, -0.70, 0.0),  # outboard of the left tower, clear of the distributor
    "wiring.ball_door_cable": (0.0, 0.0, 1.0),           # up, clear of the accelerator frame as the door swings
}


def _moves(ctx: Ctx, obj: bpy.types.Object) -> bool:
    """True if ``obj`` or an ancestor moves: a carriage (``__pivot``), or a component with its own pivot.
    An assembly whose pivot is on its carriage (``via_pivot_empty``) is itself static."""
    pivots = ctx.b.records["pivots"]
    o: bpy.types.Object | None = obj
    while o is not None:
        if o.name.endswith("__pivot"):
            return True
        rec = pivots.get(o.name)
        if rec is not None and not rec.get("via_pivot_empty"):
            return True
        o = o.parent
    return False


def _min_y(ctx: Ctx, obj: bpy.types.Object) -> float:
    """World y at the front face before Blender updates the world matrix."""
    return ctx.b.world_location(obj).y + min(v.co.y for v in obj.data.vertices)


def _parent_of(ctx: Ctx, cid: str) -> bpy.types.Object:
    """The Blender object a cable hangs from: the registry parent, or the table carriage for the
    table harness (it rides the table; table.assembly itself is a static empty)."""
    parent_id = ctx.b.registry[cid]["parent_id"]
    if cid == "wiring.table_harness":
        return ctx.obj("table.assembly__pivot")
    return ctx.obj(parent_id)


def _trunk_route(ctx: Ctx, start: Vec, side: float, slot: int, drop_x: float | None = None,
                 outside: bool = False) -> list[Vec]:
    """Route a cable from ``start`` along the top trunk to the Nexgen harness on each frame.

    A part inside the frame rises straight up to the trunk first, so the cable stays clear of the
    turning table crank (radius ~0.3 m about the table shaft) and of the side frame tubes; a part
    outside or below the frame runs out past the side frame first and climbs outside it. ``outside``
    forces the second route for a part inside the frame with something above it (the distributor over
    switch TS1). ``slot`` spreads the cables across the bundle so they do not share one centre line."""
    L = ctx.L
    level = slot * SIGNAL_PITCH
    tz = L.frame_top_z + SIGNAL_HEIGHT + level
    x_trunk = side * L.frame_x_c
    face_x = L.nexgen_center[0] + TERMINAL_HALF * side
    rows = len(RIGHT_STACK if side > 0 else LEFT_STACK)
    bend_x = face_x + side * (0.030 + (rows - 1 - slot) * SIGNAL_PITCH)
    by = L.y_front + TERMINAL_DY
    bz = TERMINAL_Z + 0.022 + level
    x, y, z = start
    inside = not outside and abs(x) < L.frame_x_in and z > L.frame_base_z
    if inside:
        if abs(y - L.table_shaft_y) < 0.05 and z < L.table_shaft_z:  # under the table shaft (switch A): step behind it
            pts: list[Vec] = [start, (x, y + 0.096, z), (x, y + 0.096, tz), (x_trunk, y + 0.096, tz)]
        else:
            pts = [start, (x, y, tz), (x_trunk, y, tz)]
    else:
        x_out = side * (L.frame_x_c + FRAME_TUBE / 2 + RADIUS) if drop_x is None else drop_x
        pts = [start, (x, y, z + 0.03), (x_out, y, z + 0.03), (x_out, y, tz), (x_trunk, y, tz)]
    pts += [(x_trunk, by + 0.025, tz), (x_trunk - side * 0.025, by, tz),
            (bend_x + side * 0.018, by, tz), (bend_x, by, tz - 0.018),
            (bend_x, by, bz + 0.012), (bend_x - side * 0.012, by, bz), (face_x, by, bz)]
    out: list[Vec] = []
    for q in pts:  # drop zero-length segments
        if not out or sum((a - c) ** 2 for a, c in zip(q, out[-1])) > 1e-8:
            out.append(q)
    return out


def build(ctx: Ctx) -> None:
    b, L = ctx.b, ctx.L

    for cid in CABLES:
        parent_id = b.registry[cid]["parent_id"]
        if not ctx.has(parent_id):
            b.defer(cid, f"its part {parent_id} is not in this partial build")
            continue
        parent = ctx.obj(parent_id)
        start = tuple(b.world_location(parent))
        if cid == "wiring.switch_cluster_cable":  # the assembly origin is on the shaft axis: leave from the housing top
            start = (start[0] + 0.03, start[1] + 0.07, start[2] + 0.06)
        if cid == "wiring.foul_optical_trigger_cable":
            # out of the box's right face, over and down onto the ball-return capping, and forward along it
            # (behind the masking unit) toward the foul line sensors; the run to the foul line belongs to the
            # lane installation
            bx = nexgen_box(L)
            cx = L.frame_x_c + FRAME_TUBE / 2             # front drop on the frame, just beside the capping
            cz = b.dim("lane.capping_top_height") + RADIUS  # lying on the capping top
            pts = [(bx.x1, bx.cy, bx.z0 + 0.05), (cx, bx.cy, bx.z0 + 0.05),
                   (cx, bx.cy, cz + 0.04), (cx + 0.04, bx.cy, cz), (cx + 0.04, bx.cy - 0.8, cz)]
            start = pts[0]
            note = ("Foul and optical trigger cable leaving the Nexgen box down onto the ball-return capping and forward "
                    "along it toward the foul line; route is a gameplay_assumption.")
            moving = False
        elif _moves(ctx, parent):
            x, y, z = start
            dx, dy, dz = PIGTAIL_DIR.get(cid, (1.0, 0.0, 0.0))
            pts = [start, (x + dx * 0.06, y + dy * 0.06, z + dz * 0.06 + 0.01), (x + dx * 0.10, y + dy * 0.10, z + dz * 0.10 + 0.02)]
            note = ("Pigtail that moves with its part, ending in a connector; the flexible run to the harness "
                    "is not modelled (route is a gameplay_assumption).")
            if cid == "wiring.ball_door_cable":
                note += (" Its registry parent is the ball door, but the ball door solenoid it feeds is fixed to the "
                         "accelerator frame (ball_return.ball_door_solenoid, parent ball_accelerator.assembly; OSM "
                         "p.5-12 Figure 5-13), so this pigtail does not reach the solenoid. Re-parenting the cable to "
                         "ball_accelerator.assembly is a registry proposal (assets/README.md, Contract proposals).")
            moving = True
        elif cid == "wiring.ball_lift_cable":
            # Follow the beam below the shared plate instead of climbing through the
            # platform. Keep this feed separate from the AS lead on the beam's other side.
            bx = nexgen_box(L)
            start = (L.accel_x - 0.098, L.accel_y1, L.accel_z)
            beam_x = L.accel_x - 0.030
            ex = L.frame_x_in - 0.014
            pts = [start, (start[0] - 0.012, start[1], start[2]),
                   (start[0] - 0.012, start[1], 0.30), (beam_x, start[1], 0.30),
                   (beam_x, L.y_front + 0.08, 0.30), (ex, bx.cy - 0.026, 0.30),
                   (ex, bx.cy - 0.026, bx.z0 + 0.18), (bx.x1, bx.cy - 0.026, bx.z0 + 0.18)]
            note = ("Motor lead from the rear drum along the left side of the shared accelerator beam to "
                    "the Nexgen enclosure. Routing and clips are gameplay assumptions.")
            moving = False
        elif cid == "wiring.switch_ts1":
            # switch TS1 is fixed to the frame under the distributor (table.switch_ts1, parent table.assembly), so
            # straight up it would pass through distributor.assembly: out past the left side frame first, then up
            pts = _trunk_route(ctx, start, -1.0, SOCKET[cid], outside=True)
            note = ("Cable from switch TS1 out past the left side frame, up outside it and along a trunk above the frame "
                    "top to the Nexgen box (it would pass through the distributor straight up); the route is a "
                    "gameplay_assumption.")
            moving = False
        elif cid == "wiring.switch_oor" and ctx.has("tower.oor_cam"):
            # the OOR switch sits in the guide beam's channel against its front flange, with the OOR cam riding the
            # table tube just behind it, the lift chain's plane outboard of the tube, and the side frame's middle post
            # (frame.py) outboard at the switch's own y (tower.py). Straight up it would pass through the beam's cap.
            # So: out of the switch in the gap between flange and cam face, outboard past the lift chain to the slot
            # inside the side frame, rearward past the post, out through the channel's open side, then up outside.
            x, y, z = start
            y_gap = _min_y(ctx, ctx.obj("tower.oor_cam")) - RADIUS - 0.0055
            x_slot = L.frame_x_c - FRAME_TUBE / 2 - RADIUS - 0.002
            y_past = (L.y_front + L.y_rear) / 2 + FRAME_TUBE / 2 + RADIUS + 0.005
            pts = [start, (x, y_gap, z), (x_slot, y_gap, z)]
            pts += _trunk_route(ctx, (x_slot, y_past, z - 0.03), 1.0, SOCKET[cid], outside=True)[1:]
            note = ("Cable from the OOR switch out between the guide beam's front flange and the OOR cam, past the lift "
                    "chain and behind the side frame's middle post, out through the open side of the beam's channel, "
                    "up outside the right side frame and along a trunk above the frame top to the Nexgen box; the route "
                    "is a gameplay_assumption.")
            moving = False
        else:
            side = 1.0 if start[0] >= -0.05 else -1.0
            pts = _trunk_route(ctx, start, side, SOCKET[cid])
            note = ("Cable from its part out past the side frame, along a trunk above the frame top to the Nexgen box; "
                    "the route is a gameplay_assumption.")
            moving = False
        g = Geo().polyline_tube(pts, RADIUS, 6)
        end = pts[-1]
        if moving:
            g.box((0.03, 0.02, 0.02), end)  # connector
        wire = b.part(cid, g, start, parent, "wire_black", collision=None, source=ref(ctx, cid), note=note)
        if cid in SOCKET:
            # Moulded strain relief at the side of the loom terminal.
            dx = 0.0075 if end[0] > L.nexgen_center[0] else -0.0075
            gland = Geo().cylinder(0.0068, 0.015, "X", (end[0] + dx, end[1], end[2]), segments=8)
            b.extra_mesh(wire, 1, gland, "brass")
        if cid in ("wiring.trouble_light_cable", "wiring.pin_count_switch"):
            # The longest run on each side owns the shared folded channel. Keep
            # this non-collidable, independent of the load-bearing frame datum.
            side = 1 if cid == "wiring.pin_count_switch" else -1
            x = side * L.frame_x_c
            bottom = L.frame_top_z + SIGNAL_HEIGHT - RADIUS
            top = bottom + SOCKET[cid] * SIGNAL_PITCH + 2 * RADIUS
            front, back = L.y_front + 0.12, L.y_rear - 0.02
            tray = Geo().box_between((x - 0.016, front, bottom - 0.004), (x + 0.016, back, bottom))
            for fraction in (0.0, 0.22, 0.47, 0.68, 0.86, 1.0):
                y = front + (back - front) * fraction
                tray.box_between((x - 0.010, y - 0.013, L.frame_top_z), (x + 0.010, y + 0.013, bottom - 0.004))
                for dx in (-0.010, 0.010):
                    tray.box_between((x + dx - 0.002, y - 0.008, bottom), (x + dx + 0.002, y + 0.008, top))
                tray.box((0.024, 0.016, 0.003), (x, y, top + 0.0015))
            b.extra_mesh(wire, 2, tray, "bracket_grey")

    # -- table harness: cable channel along the right side of the table, riding the carriage ------
    cid = "wiring.table_harness"
    if not ctx.has("table.assembly__pivot"):
        b.defer(cid, "the table is not in this partial build")
        return
    car = _parent_of(ctx, cid)
    # along the inside of the tray's right wall, clipped to the right-hand swing shaft supports just above
    # the wall top (outside the wall it would sit in the sweep legs' path, |x| 0.59-0.61), with a drop up
    # to each of swing shafts No.2-4
    z0 = L.table_home_z
    zc0, zc1 = z0 + WALL_H + 0.02, z0 + WALL_H + 0.045
    y_rear, y_knee, y_front = L.table_y1 - 0.05, L.H + TAPER_Y, L.H + 0.22  # ends behind the square shaft gears

    def at(y: float) -> tuple[float, float]:
        # 42 mm inside the straight wall; 70 mm inside the tapered wall, where the supports' plates (square to
        # the machine, not to the wall) reach further in
        return (tray_half_width(L, y) - (0.042 if y >= y_knee else 0.07), y)

    g = Geo()
    bar(g, at(y_rear), at(y_knee + 0.01), 0.016, zc0, zc1)
    bar(g, at(y_knee + 0.01), at(y_knee - 0.04), 0.016, zc0, zc1)
    bar(g, at(y_knee - 0.04), at(y_front), 0.016, zc0, zc1)
    for sy in shaft_rows(L)[1:]:
        # each riser ends at its top: an inboard hook at shaft No.4 would reach into the swing of pin detector
        # plate 10 (x 0.537 at the disc edge), which turns about X only, so the riser at x 0.54-0.55 stays clear
        px, py = at(sy + 0.03)
        g.polyline_tube([(px, py, zc1), (px, py, z0 + SHAFT_Z - 0.03)], RADIUS * 0.8, 6)
    rx_, ry_ = at(y_rear)
    g.polyline_tube([(rx_, ry_, zc1), (rx_, ry_ + 0.005, z0 + 0.14), (rx_ + 0.005, ry_ + 0.01, z0 + 0.18)], RADIUS * 1.5, 6)
    origin = (rx_, (y_rear + y_front) / 2, (zc0 + zc1) / 2)
    b.part(cid, g, origin, car, "wire_grey", collision=None, source=ref(ctx, cid),
           note="Table harness in its cable channel along the right side of the table (OSM PARTS 5F), here just inside "
                "the tray wall at the right-hand swing shaft supports, with a drop up to each of swing shafts No.2-4; "
                "the runs along the shafts to each holder's switch and solenoid are not modelled. Registry parent is table.assembly; it rides the table carriage "
                "(table.assembly__pivot). The flexible loop up to the frame is not modelled.")
