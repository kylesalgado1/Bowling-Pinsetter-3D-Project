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
from pinsetter.nexgen import nexgen_box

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
    "wiring.switch_ts1": (0.0, -1.0, 0.0),               # forward: stays near the rear swing shaft as it turns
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


def _parent_of(ctx: Ctx, cid: str) -> bpy.types.Object:
    """The Blender object a cable hangs from: the registry parent, or the table carriage for the
    table harness (it rides the table; table.assembly itself is a static empty)."""
    parent_id = ctx.b.registry[cid]["parent_id"]
    if cid == "wiring.table_harness":
        return ctx.obj("table.assembly__pivot")
    return ctx.obj(parent_id)


def _trunk_route(ctx: Ctx, start: Vec, side: float, slot: int, drop_x: float | None = None) -> list[Vec]:
    """Route a cable from ``start`` to the Nexgen box: out of the machine on ``side`` (+1 right, -1 left),
    along the trunk above the frame top, forward, and into the box's side face.

    A part inside the frame rises straight up to the trunk first, so the cable stays clear of the
    turning table crank (radius ~0.3 m about the table shaft) and of the side frame tubes; a part
    outside or below the frame runs out past the side frame first and climbs outside it. ``slot``
    spreads the cables across the bundle so they do not share one centre line."""
    L = ctx.L
    bx = nexgen_box(L)
    ox = side * ((slot % 4) - 1.5) * 0.014
    oz = (slot // 4 % 5) * 0.014
    tz = TRUNK_Z(L) + oz
    x_trunk = side * L.frame_x_c + ox
    face_x = bx.x1 if side > 0 else bx.x0
    by = bx.cy + ox
    bz = bx.z1 - 0.10 - oz
    x, y, z = start
    inside = abs(x) < L.frame_x_in and z > L.frame_base_z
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
            moving = True
        elif cid == "wiring.ball_lift_cable":
            # the ball lift (ball accelerator) motor is at the rear of the accelerator under the ball-return side
            start = (L.accel_x + 0.12, L.accel_y1, L.accel_z)
            pts = _trunk_route(ctx, start, 1.0, slot, drop_x=L.accel_x + 0.16)
            note = ("Ball lift cable from the ball accelerator motor up the outside of the machine to the Nexgen box "
                    "(registry parent ball_return.assembly); route is a gameplay_assumption.")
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
    hx = L.table_half_x
    zt = L.table_top_home_z
    y0, y1 = L.table_y0 + 0.05, L.table_y1 - 0.05
    x = hx - 0.02
    g = Geo().box_between((x - 0.02, y0, zt + 0.01), (x + 0.02, y1, zt + 0.04))  # channel (clear of the turning rear swing shaft)
    for k in range(4):  # drops toward the pin holder switch rows
        yk = y0 + (y1 - y0) * (k + 0.5) / 4
        g.rod((x, yk, zt + 0.025), (x - 0.25, yk, zt + 0.025), RADIUS * 0.8, 6)
    g.polyline_tube([(x, y1, zt + 0.02), (x, y1 + 0.06, zt + 0.05), (x + 0.04, y1 + 0.10, zt + 0.07)], RADIUS * 1.5, 6)
    origin = (x, (y0 + y1) / 2, zt + 0.02)
    b.part(cid, g, origin, car, "wire_grey", collision=None, source=ref(ctx, cid),
           note="Table harness in its cable channel along the right side of the table (OSM PARTS 5F), with drops to "
                "the pin holder switches. Registry parent is table.assembly; it rides the table carriage "
                "(table.assembly__pivot). The flexible loop up to the frame is not modelled.")
