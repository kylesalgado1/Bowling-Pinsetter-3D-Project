"""Wiring: cables from switches, motors and solenoids to the Nexgen box (built last).

GS-TS Section 6 names each of these wires or cables (registry doc_refs) and where they run between
("switch B to Nexgen controller", "H.V. PCB to table motor and brake"), but no document draws their
route. Every route here is a gameplay_assumption: a cable leaves its part, runs out past the side frame
on its side of the machine, climbs to a trunk above the frame top (clear of the motors, the switch
cluster and the tower) and runs forward to the Nexgen box at the front, entering its side face.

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
from pinsetter.frame import TUBE as FRAME_TUBE
from pinsetter.nexgen import nexgen_box
from pinsetter.table import SHAFT_Z, TAPER_Y, WALL_H, bar, shaft_rows, tray_half_width

RADIUS = 0.006


def TRUNK_Z(L: object) -> float:
    """Trunk height: above the frame top rails and the motors and tower sprocket on them (gameplay_assumption)."""
    return L.frame_top_z + 0.30  # type: ignore[attr-defined]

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
    "wiring.stroke_limiter_solenoid": (-1.0, 0.0, 0.0),  # outboard of the left tower, clear of the distributor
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


def _max_y(ctx: Ctx, obj: bpy.types.Object) -> float:
    """Rearmost world y of ``obj``'s own mesh. Objects keep identity rotation and scale (ASSET_CONTRACT), and
    matrix_world is not up to date during the build, so world = the summed locations + the mesh coordinates."""
    return ctx.b.world_location(obj).y + max(v.co.y for v in obj.data.vertices)


def _min_y(ctx: Ctx, obj: bpy.types.Object) -> float:
    """Frontmost world y of ``obj``'s own mesh (see ``_max_y``)."""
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
    """Route a cable from ``start`` to the Nexgen box: out of the machine on ``side`` (+1 right, -1 left),
    along the trunk above the frame top, forward, and into the box's side face.

    A part inside the frame rises straight up to the trunk first, so the cable stays clear of the
    turning table crank (radius ~0.3 m about the table shaft) and of the side frame tubes; a part
    outside or below the frame runs out past the side frame first and climbs outside it. ``outside``
    forces the second route for a part inside the frame with something above it (the distributor over
    switch TS1). ``slot`` spreads the cables across the bundle so they do not share one centre line."""
    L = ctx.L
    bx = nexgen_box(L)
    ox = side * ((slot % 4) - 1.5) * 0.014
    oz = (slot // 4 % 5) * 0.014
    tz = TRUNK_Z(L) + oz
    x_trunk = side * L.frame_x_c + ox
    face_x = bx.x1 if side > 0 else bx.x0
    by = bx.cy + ox - (0.04 if side > 0 else 0.0)  # right: forward of the AS cable, which enters at the centre
    # into the side face: near the top on the left; on the right below the connectors and their lettering
    # (nexgen.py, z0 + 0.20 and up) and above the foul cable (z0 + 0.05)
    bz = bx.z1 - 0.10 - oz if side < 0 else bx.z0 + 0.10 + oz
    x, y, z = start
    inside = not outside and abs(x) < L.frame_x_in and z > L.frame_base_z
    if inside:
        if abs(y - L.table_shaft_y) < 0.05 and z < L.table_shaft_z:  # under the table shaft (switch A): step behind it
            pts: list[Vec] = [start, (x, y + 0.08, z), (x, y + 0.08, tz), (x_trunk, y + 0.08, tz)]
        else:
            pts = [start, (x, y, tz), (x_trunk, y, tz)]
    else:
        x_out = side * (L.frame_x_out + 0.015) + ox if drop_x is None else drop_x
        pts = [start, (x, y, z + 0.03), (x_out, y, z + 0.03), (x_out, y, tz), (x_trunk, y, tz)]
    pts += [(x_trunk, by, tz), (face_x + side * 0.04, by, tz), (face_x + side * 0.04, by, bz), (face_x, by, bz)]
    out: list[Vec] = []
    for q in pts:  # drop zero-length segments
        if not out or sum((a - c) ** 2 for a, c in zip(q, out[-1])) > 1e-8:
            out.append(q)
    return out


def build(ctx: Ctx) -> None:
    b, L = ctx.b, ctx.L

    for slot, cid in enumerate(CABLES):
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
            cx = L.f.kickback_half_spacing + 0.13          # over the capping, which runs to H - 0.381
            cz = b.dim("lane.capping_top_height") + RADIUS  # lying on the capping top
            pts = [(bx.x1, bx.cy, bx.z0 + 0.05), (cx, bx.cy, bx.z0 + 0.05), (cx, bx.cy, cz), (cx, bx.cy - 0.8, cz)]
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
            # the ball lift (ball accelerator) motor is at the rear of the accelerator under the ball-return side,
            # inside ball_accelerator.box: the cable runs rearward inside the box and leaves through the box's open
            # rear end before it turns out past the side frame (straight out it would pass through the box's +x wall)
            start = (L.accel_x + 0.12, L.accel_y1, L.accel_z)
            x, y, z = start
            y_out = (_max_y(ctx, ctx.obj("ball_accelerator.box")) if ctx.has("ball_accelerator.box") else y) + 0.03
            pts = [start, (x, y, z + 0.03), (x, y_out, z + 0.03)]
            pts += _trunk_route(ctx, (x, y_out, z), 1.0, slot, drop_x=L.accel_x + 0.16)[2:]
            note = ("Ball lift cable from the ball accelerator motor, rearward inside ball_accelerator.box and out of its "
                    "open rear end, then up the outside of the machine to the Nexgen box (registry parent "
                    "ball_return.assembly); route is a gameplay_assumption.")
            moving = False
        elif cid == "wiring.switch_ts1":
            # switch TS1 is fixed to the frame under the distributor (table.switch_ts1, parent table.assembly), so
            # straight up it would pass through distributor.assembly: out past the left side frame first, then up
            pts = _trunk_route(ctx, start, -1.0, slot, drop_x=-(L.frame_x_out + 0.03), outside=True)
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
            pts += _trunk_route(ctx, (x_slot, y_past, z - 0.03), 1.0, slot, outside=True)[1:]
            note = ("Cable from the OOR switch out between the guide beam's front flange and the OOR cam, past the lift "
                    "chain and behind the side frame's middle post, out through the open side of the beam's channel, "
                    "up outside the right side frame and along a trunk above the frame top to the Nexgen box; the route "
                    "is a gameplay_assumption.")
            moving = False
        else:
            side = 1.0 if start[0] >= -0.05 else -1.0
            pts = _trunk_route(ctx, start, side, slot)
            note = ("Cable from its part out past the side frame, along a trunk above the frame top to the Nexgen box; "
                    "the route is a gameplay_assumption.")
            moving = False
        g = Geo().polyline_tube(pts, RADIUS, 6)
        end = pts[-1]
        if moving:
            g.box((0.03, 0.02, 0.02), end)  # connector
        b.part(cid, g, start, parent, "wire_black", collision=None, source=ref(ctx, cid), note=note)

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
