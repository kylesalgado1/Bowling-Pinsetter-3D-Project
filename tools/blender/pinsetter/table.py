"""The setting table (89 registry components).

Hierarchy. ``table.assembly`` is a static empty; its ``table.assembly__pivot`` empty is the moving
table (the carriage) that lowers and raises. Parts that ride on the table are children of the
carriage; parts fixed to the drive frame (table motor, gears, shaft and cranks, lowering chains,
spring, switch A in the switch cluster housing, stroke limiter) are direct children of
``table.assembly``. Both kinds keep ``table.assembly`` as their nearest component ancestor, as the
registry requires.

Motions come from GS-TS Section 6 (``MOTIONS`` in common.py): the table lowers to detect or set
pins and raises to home, the table shaft turns clockwise, the swing shafts rotate and the rear one
returns to horizontal, pin holders are plumb while setting, the open gripper pushes the pin release
lever up, the tongs close on standing pins and open fully, switch A is closed at home. Amplitudes,
viewpoints and every position are gameplay assumptions; object sources are the registry doc_refs.
"""

from __future__ import annotations

import math

from bslib.build import Geo
from pinsetter.common import (MOTIONS, OSM, Ctx, actuator_geo, doc, motor_geo, pivot, ref, solenoid_geo,
                              switch_geo)

PIN_HOLDER_LEN = 0.40   # cradle length, a little longer than a pin (assumption)
SHAFT_OFFSET = 0.04     # swing shafts run 0.04 m behind their row of spots (PARTS 7F, figure estimate)
CRADLE_R = 0.066        # cradle radius, clears the pin's 4.766 in belly
TONG_Z = 0.25           # tongs grip standing pins this far above the table bottom (assumption)
DETECT_Z = 0.15         # detector plate above the table bottom: table bottom ~0.23 m at detection (figure estimate)


def build(ctx: Ctx) -> None:
    b, L, f = ctx.b, ctx.L, ctx.f
    M = MOTIONS

    def R(cid: str, page: str | None = None) -> dict[str, object]:
        return ref(ctx, cid, page)

    pins = range(1, 11)
    spots = {n: f.spot(n) for n in pins}
    pin_h = b.dim("pin.height")
    z0 = L.table_home_z            # deck rack bottom at home
    zt = L.table_top_home_z        # table frame top at home
    hx = L.table_half_x
    ya, yb = L.table_y0, L.table_y1
    yc = L.table_center_y

    # -- table.assembly and its carriage --------------------------------------------------------
    asm = b.empty("table.assembly", (0.0, yc, z0), ctx.obj("pinsetter.assembly"), size=0.2,
                  source=R("table.assembly"),
                  note="Static empty; the moving table is table.assembly__pivot (the carriage).")
    car = b.pivot_empty(asm, (0.0, yc, z0))
    b.pivot(asm, pivot("linear", "-Z", 0.0, L.table_travel, "m",
                       "home: fully raised, switch A closed (GS-TS p.6-10, Table 6-2)", M["table.raise_home"],
                       note="Carriage = table.assembly__pivot, origin on the deck rack bottom. Travel runs from home down "
                            "to the lowest position, 10-15 mm above the lane (OSM p.5-28). Home height is a gameplay_assumption."))
    for key in ("pinsetter.table_lowest_height", "pinsetter.table_raised_to_distributor"):
        b.use_dimension(key)
    t = L.table_travel
    b.action(car, "lower_to_set", "location", 2, [(1, 0.0), (31, -t), (46, -t), (76, 0.0)],
             description="Long stroke: lower to the lowest position and release the pins, then raise to home.",
             source=M["table.lower_release"])
    detect = min(max(z0 + DETECT_Z - pin_h, 0.05), t)
    b.action(car, "lower_to_detect", "location", 2, [(1, 0.0), (25, -detect), (35, -detect), (60, 0.0)],
             description="Short stroke: lower until the detector plate rests on standing pins, then raise to home.",
             source=M["table.lower_detect"])

    # -- the table frame and deck rack (ride on the carriage) ----------------------------------
    rack = Geo()
    for n in pins:
        x, y = spots[n]
        rack.ring(0.074, 0.088, 0.03, "Z", (x, y, z0 + 0.015))
    for n in pins:
        x, y = spots[n]
        for m in pins:
            x2, y2 = spots[m]
            if m > n and abs(math.dist((x, y), (x2, y2)) - f.spot_spacing) < 1e-3:
                d = math.dist((x, y), (x2, y2))
                ux, uy = (x2 - x) / d, (y2 - y) / d
                rack.rod((x + ux * 0.085, y + uy * 0.085, z0 + 0.015), (x2 - ux * 0.085, y2 - uy * 0.085, z0 + 0.015), 0.009)
    for z in (z0 + 0.015, zt - 0.02):
        rack.box_between((-hx, ya, z - 0.015), (hx, ya + 0.03, z + 0.015))
        if z < zt - 0.1:  # rear bar at the bottom only: at the top it would sit in the back row's swing
            rack.box_between((-hx, yb - 0.03, z - 0.015), (hx, yb, z + 0.015))
        rack.box_between((-hx, ya, z - 0.015), (-hx + 0.03, yb, z + 0.015))
        rack.box_between((hx - 0.03, ya, z - 0.015), (hx, yb, z + 0.015))
    for x in (-hx + 0.015, hx - 0.015):
        for y in (ya + 0.015, yb - 0.015):
            rack.box_between((x - 0.015, y - 0.015, z0), (x + 0.015, y + 0.015, zt))
    # the corner rings sit outside the frame rectangle's ends; tie them in
    for n in (1, 7, 10):
        x, y = spots[n]
        rack.rod((x, y, z0 + 0.015), (max(-hx + 0.02, min(hx - 0.02, x * 1.3)), yb - 0.02 if n != 1 else ya + 0.02, z0 + 0.015), 0.008)
    rows_y = sorted({round(spots[n][1], 6) for n in pins})
    zp_rows = z0 + pin_h + 0.07
    for ry in rows_y[:-1]:  # swing shafts No.1-3 (the rear one, No.4, is table.swing_shaft)
        rack.cylinder(0.012, 2 * hx - 0.06, "X", (0.0, ry + SHAFT_OFFSET, zp_rows))
    for ry in rows_y:  # swing shaft supports
        for sx in (-1.0, 1.0):
            rack.box_between((sx * (hx - 0.03) - 0.015, ry + SHAFT_OFFSET - 0.02, zp_rows - 0.02),
                             (sx * (hx - 0.03) + 0.015, ry + SHAFT_OFFSET + 0.02, zt))
    # the two vertical racks (deck-rack tubes with toothed racks) rise through the guide towers
    rack_top = L.frame_top_z - 0.02  # stays below the motors on the drive frame
    for sx in (-1.0, 1.0):
        rx = sx * L.tower_x
        # 32 mm wide in x, so it passes the wagon guide rail (inner face ~0.7186) as the table lowers
        rack.box_between((rx - 0.016, L.tower_y - 0.02, zt - 0.085), (rx + 0.016, L.tower_y + 0.02, rack_top))
        rack.box_between((rx - 0.003 * sx - 0.003, L.tower_y + 0.02, zt + 0.05), (rx - 0.003 * sx + 0.003, L.tower_y + 0.045, rack_top - 0.05))
        # tie to the table frame at its rear corner, then forward outboard of the sweep arms' swing plane
        # (|x| 0.63-0.67): straight across at the tower it would sit in the arms' path (gameplay_assumption)
        # (just behind the frame's rear posts, clear of TS1 as the rear swing shaft turns)
        # (z just under the guide towers' feet, which start 0.05 below the table top)
        rack.box_between((min(rx, sx * (hx - 0.03)) - 0.016, yb, zt - 0.085), (max(rx, sx * (hx - 0.03)) + 0.016, yb + 0.03, zt - 0.055))
        rack.box_between((rx - 0.016, L.tower_y - 0.02, zt - 0.085), (rx + 0.016, yb + 0.03, zt - 0.055))
    b.use_dimension("pinsetter.table_stud_default")
    b.part("table.rack", rack, (0.0, yc, z0), car, "table_steel", collision="trimesh", source=R("table.rack"),
           note="Setting table frame with its ten pin rings (USBC spacing), swing shafts No.1-3 and the two vertical "
                "racks that rise through the guide towers (OSM p.1-21; PARTS 22F). The registry has movable: false, but the "
                "racks ride the table. Frame height and bar sizes are gameplay assumptions.")

    # -- table angle adjustment: two stop screws at the right crank, one per direction -----------
    crank_x = L.tower_x + 0.035
    for i, dy in ((1, 0.12), (2, 0.18)):
        cid = f"table.angle_adjustment.{i:02d}"
        c = (crank_x - 0.04, L.table_shaft_y + dy, L.table_shaft_z + 0.10)  # inboard of the crank's swept disc
        g = Geo().cylinder(0.006, 0.07, "Y", c).cylinder(0.011, 0.012, "Y", (c[0], c[1] - 0.03, c[2]))
        g.box_between((c[0] - 0.02, c[1] - 0.005, c[2] - 0.03), (c[0] + 0.02, c[1] + 0.005, c[2] + 0.02))
        o = b.part(cid, g, c, asm, "machined_steel", collision="box", source=R(cid),
                   note="The chain-to-crank angle at the switch A stop, set for each direction of rotation (OSM Table "
                        "Height Adjustment). Shown as two stop screws by the right crank; shape and place are gameplay assumptions.")
        b.pivot(o, pivot("linear", "-Y", -0.01, 0.01, "m", "factory setting", R(cid),
                         note="Adjustment travel is a gameplay_assumption."))

    # -- pin holders: one per spot, hinged near the top of the table -----------------------------
    # Each holder hangs from its row's swing shaft 0.04 m behind the spot; the cradle axis is 0.04 m
    # below the shaft, so swinging -90 deg about X brings the pin plumb over its spot (OSM Figs 1-19, 5-38).
    zp = z0 + pin_h + 0.07       # swing shaft height: a plumb pin clears the table bottom
    za = zp - SHAFT_OFFSET       # cradle axis
    for n in pins:
        x, y_spot = spots[n]
        y = y_spot + SHAFT_OFFSET  # hinge
        cid = f"table.pinholder.{n:02d}"
        g = Geo()
        for ang in (200, 250, 290, 340):  # a trough of four bars running rearward from the hinge
            a = math.radians(ang)
            ox, oz = CRADLE_R * math.cos(a), CRADLE_R * math.sin(a)
            g.box_between((x + ox - 0.006, y + 0.02, za + oz - 0.004), (x + ox + 0.006, y + PIN_HOLDER_LEN, za + oz + 0.004))
        g.ring(CRADLE_R - 0.004, CRADLE_R + 0.006, 0.012, "Y", (x, y + 0.03, za))
        g.ring(CRADLE_R - 0.004, CRADLE_R + 0.006, 0.012, "Y", (x, y + PIN_HOLDER_LEN - 0.01, za))
        g.cylinder(0.034, 0.012, "Y", (x, y + PIN_HOLDER_LEN, za))  # base cup
        g.box_between((x - 0.02, y - 0.015, za), (x + 0.02, y + 0.015, zp))  # hanger to the shaft
        g.cylinder(0.014, 0.08, "X", (x, y, zp))                     # hinge boss on the swing shaft
        ph = b.part(cid, g, (x, y, zp), car, "table_steel", collision="convex", source=R(cid),
                    note="Cradle shown horizontal (loading, rest); it swings down to plumb over its spot to set.")
        b.pivot(ph, pivot("rotary", "X", -90.0, 0.0, "deg", "horizontal (loading); -90 is plumb, setting",
                          M["table.swing_shaft"], note="Plumb while setting: GS-TS p.6-19. The angle is a gameplay_assumption."))
        b.action(ph, "swing_to_set", "rotation_euler", 0, [(1, 0.0), (16, -90.0), (46, -90.0), (61, 0.0)],
                 description="Swing from horizontal to plumb to set the pin, then return to horizontal.",
                 source=M["table.pinholder_plumb"])
        sw_id = f"table.pinholder_switch.{n:02d}"
        sw_c = (x + CRADLE_R + 0.022, y + 0.22, za)
        sw = b.part(sw_id, switch_geo(sw_c, size=(0.018, 0.045, 0.026)), sw_c, ph, "switch_body", collision="box",
                    source=R(sw_id), note="Made when a pin drops into the holder (p.6-8).")
        act_id = f"table.pinholder_switch_actuator.{n:02d}"
        act_base = (x + CRADLE_R + 0.012, y + 0.20, za + 0.008)
        act = b.part(act_id, actuator_geo(act_base, (-1.0, 0.0, -0.2), 0.03, 0.0025), act_base, sw, "switch_actuator",
                     collision="box", source=R(act_id))
        b.pivot(act, pivot("rotary", "Y", 0.0, 15.0, "deg", "released (no pin)", M["table.pinholder_switch"],
                           note="A loaded pin presses the actuator; the angle is a gameplay_assumption."))
        fin_id = f"table.pinholder_switch_finger.{n:02d}"
        fin_base = (x + CRADLE_R + 0.012, y + 0.245, za - 0.006)
        fin = b.part(fin_id, actuator_geo(fin_base, (-1.0, 0.0, 0.0), 0.022, 0.002), fin_base, sw, "switch_actuator",
                     collision="box", source=R(fin_id))
        b.pivot(fin, pivot("rotary", "Y", 0.0, 12.0, "deg", "released", M["table.pinholder_switch"]))
        so_id = f"table.pinholder_solenoid.{n:02d}"
        so_c = (x, y + 0.07, za + CRADLE_R + 0.026)  # on top of the cradle, clear of the neighbouring columns
        so = b.part(so_id, solenoid_geo(so_c, "Y", 0.014, 0.045), so_c, ph, "solenoid_coil", collision="convex",
                    source=R(so_id))
        b.pivot(so, pivot("linear", "-Y", 0.0, 0.008, "m", "de-energised", R(so_id),
                          note="Plunger stroke is a gameplay_assumption."))
        lv_id = f"table.pin_release_lever.{n:02d}"
        lv_c = (x, y + PIN_HOLDER_LEN - 0.03, za + CRADLE_R + 0.01)
        lv = Geo().box_between((x - 0.006, lv_c[1] - 0.004, lv_c[2]), (x + 0.006, lv_c[1] + 0.004, lv_c[2] + 0.05))
        lv.cylinder(0.006, 0.02, "X", lv_c)
        lev = b.part(lv_id, lv, lv_c, ph, "machined_steel", collision="box", source=R(lv_id))
        b.pivot(lev, pivot("rotary", "X", 0.0, 20.0, "deg", "down (holding the pin)", M["table.release_lever"]))
        b.action(lev, "push_up", "rotation_euler", 0, [(1, 0.0), (6, 20.0), (16, 20.0), (21, 0.0)],
                 description="The open gripper pushes the pin release lever up, which drops the pin.",
                 source=M["table.release_lever"])

    # -- rear swing shaft, TS1 mechanism and switch ---------------------------------------------
    back_y = rows_y[-1] + SHAFT_OFFSET
    ssh = Geo().cylinder(0.014, 2 * hx - 0.04, "X", (0.0, back_y, zp))  # supports are in table.rack (they do not turn)
    sws = b.part("table.swing_shaft", ssh, (0.0, back_y, zp), car, "machined_steel", collision="convex",
                 source=R("table.swing_shaft"), note="Swing shaft No.4, the rear (7-10) row hinge line.")
    b.pivot(sws, pivot("rotary", "X", -90.0, 0.0, "deg", "horizontal (must return here after setting, J1)",
                       M["table.swing_shaft"]))
    b.action(sws, "swing_and_return", "rotation_euler", 0, [(1, 0.0), (16, -90.0), (46, -90.0), (61, 0.0)],
             description="Rotate to set the back row, then return to horizontal (TS1 is made if it cannot).",
             source=M["table.swing_shaft"])
    ts1_c = (-hx - 0.02, back_y + 0.04, zp + 0.03)  # the '7-10 pin' roller lever, outboard of the left end (clears the frame as it swings)
    ts1g = Geo().box_between((ts1_c[0] - 0.01, ts1_c[1] - 0.005, ts1_c[2] - 0.03), (ts1_c[0] + 0.01, ts1_c[1] + 0.005, ts1_c[2] + 0.03))
    ts1g.cylinder(0.012, 0.02, "X", ts1_c)
    ts1 = b.part("table.ts1_mechanism", ts1g, ts1_c, sws, "machined_steel", collision="box", source=R("table.ts1_mechanism"),
                 note="Linkage that makes TS1 if the rear swing shaft does not return to horizontal.")
    b.pivot(ts1, pivot("rotary", "X", 0.0, 25.0, "deg", "shaft horizontal: TS1 open", M["table.swing_shaft"]))
    s1c = (ts1_c[0] - 0.03, ts1_c[1] + 0.02, ts1_c[2] + 0.02)
    b.part("table.switch_ts1", switch_geo(s1c), s1c, ts1, "switch_body", collision="box", source=R("table.switch_ts1"))

    latch_c = (-hx + 0.035, back_y - 0.06, zp)
    lg = Geo().box_between((latch_c[0] - 0.02, latch_c[1] - 0.006, latch_c[2] - 0.035), (latch_c[0] + 0.02, latch_c[1] + 0.006, latch_c[2] + 0.01))
    lg.cylinder(0.008, 0.03, "X", latch_c)
    lat = b.part("table.pinholder_shaft_latch", lg, latch_c, car, "machined_steel", collision="box",
                 source=R("table.pinholder_shaft_latch"), note="Shape and place are gameplay assumptions.")
    b.pivot(lat, pivot("rotary", "X", 0.0, 30.0, "deg", "latched", R("table.pinholder_shaft_latch"),
                       note="Swing angle is a gameplay_assumption."))

    # -- spotting tongs -------------------------------------------------------------------------
    zg = z0 + TONG_Z
    tg = Geo()
    for n in pins:
        x, y = spots[n]
        tg.ring(0.068, 0.078, 0.025, "Z", (x, y, zg))
        for ang in (0, 120, 240):
            a = math.radians(ang)
            tg.box_between((x + 0.08 * math.cos(a) - 0.006, y + 0.08 * math.sin(a) - 0.006, zg - 0.012),
                           (x + 0.08 * math.cos(a) + 0.006, y + 0.08 * math.sin(a) + 0.006, zt - 0.06))
    tongs = b.part("table.spotting_tongs", tg, (0.0, yc, zg), car, "table_steel", collision="trimesh",
                   source=R("table.spotting_tongs"),
                   note="Ten tong sets, one per spot, shown fully open (switch ST made). One registry component, so one "
                        "mesh: the jaws are not articulated (manual modelling item).")
    b.pivot(tongs, pivot("rotary", "Z", 0.0, 30.0, "deg", "fully open (ST made)", M["table.tongs_open"],
                         note="Stands for the jaws' closing travel (close: GS-TS p.6-20); per-jaw articulation is manual work."))
    ins = Geo()
    for n in pins:
        x, y = spots[n]
        for ang in (60, 180, 300):
            a = math.radians(ang)
            ins.box_between((x + 0.064 * math.cos(a) - 0.006, y + 0.064 * math.sin(a) - 0.006, zg - 0.01),
                            (x + 0.064 * math.cos(a) + 0.006, y + 0.064 * math.sin(a) + 0.006, zg + 0.01))
    b.part("table.tong_insert", ins, (0.0, yc, zg), tongs, "rubber", collision="trimesh", source=R("table.tong_insert"),
           note="Gripping inserts on the tong jaws.")
    sqx, sqy = 0.39, L.H + 0.20  # right-hand square shaft (PARTS 45G), figure estimate
    sq = Geo().box_between((sqx - 0.009, sqy - 0.009, zg - 0.02), (sqx + 0.009, sqy + 0.009, zt + 0.04))
    sqs = b.part("table.square_shaft", sq, (sqx, sqy, zg), tongs, "machined_steel", collision="box",
                 source=R("table.square_shaft"),
                 note="Vertical square shaft on the right of the table that turns the tong gears. OSM shows it fixed in the "
                      "frame with the table gear sliding on it; the registry parents it to the tongs, so here it rides the table.")
    b.pivot(sqs, pivot("rotary", "Z", 0.0, 90.0, "deg", "tongs open", M["table.tongs_close"]))
    gc = (sqx, sqy + 0.06, zg)
    gg = Geo().gear(0.035, 0.015, 18, "Z", (sqx, sqy, zg)).gear(0.05, 0.015, 24, "Z", gc)
    gears = b.part("table.tong_drive_gears", gg, gc, sqs, "machined_steel", collision="convex",
                   source=R("table.tong_drive_gears"), note="Square-shaft gear meshing with the large tong gear (right side of the table).")
    b.pivot(gears, pivot("rotary", "Z", 0.0, 360.0, "deg", "tongs open", M["table.tongs_close"]))
    sq_y = ya + 0.06
    cc = (-hx + 0.05, sq_y, zg + 0.06)
    clu = b.part("table.tong_clutch", Geo().cylinder(0.03, 0.03, "X", cc), cc, tongs, "machined_steel", collision="convex",
                 source=R("table.tong_clutch"), note="Tong drive clutch (dirty or lubricated: tongs will not close).")
    b.pivot(clu, pivot("rotary", "X", 0.0, 90.0, "deg", "disengaged", M["table.tongs_close"],
                       note="OSM puts the clutch and tong solenoid on the left side frame at the table drive; the registry "
                            "parents them to the tongs, so they ride the table here (front left)."))
    soc = (-hx + 0.05, sq_y + 0.06, zg + 0.11)
    sol = b.part("table.tong_solenoid", solenoid_geo(soc, "Z", 0.018, 0.05), soc, tongs, "solenoid_coil",
                 collision="convex", source=R("table.tong_solenoid"))
    b.pivot(sol, pivot("linear", "-Z", 0.0, 0.01, "m", "de-energised", R("table.tong_solenoid"),
                       note="Plunger stroke is a gameplay_assumption."))
    stc = (hx - 0.08, L.H + 0.43, zg + 0.05)  # right side, by the tong gear rack (figure estimate)
    b.part("table.switch_st", switch_geo(stc), stc, car, "switch_body", collision="box", source=R("table.switch_st"),
           note="Switch ST: made with the tongs fully open (Table 6-2).")

    # -- pin detector plate and switch ---------------------------------------------------------
    zd = z0 + DETECT_Z
    dg = Geo()
    for n in pins:
        x, y = spots[n]
        dg.ring(0.075, 0.09, 0.006, "Z", (x, y, zd))
    for ry in rows_y:
        dg.box_between((-hx + 0.04, ry + 0.09, zd - 0.004), (hx - 0.04, ry + 0.105, zd + 0.004))
    dg.box_between((-hx + 0.04, ya + 0.12, zd - 0.004), (-hx + 0.055, yb - 0.04, zd + 0.004))
    dg.box_between((hx - 0.055, ya + 0.12, zd - 0.004), (hx - 0.04, yb - 0.04, zd + 0.004))
    det = b.part("table.pin_detector_plate", dg, (0.0, yc, zd), car, "painted_steel", collision="trimesh",
                 source=R("table.pin_detector_plate"), note="Must hang level left to right (p.6-9) and move freely (p.6-19).")
    b.pivot(det, pivot("linear", "Z", 0.0, 0.015, "m", "down (no pin under it)", M["table.detector_plate"],
                       note="Pushed up by standing pins as the table lowers to detect; travel is a gameplay_assumption."))
    pdc = (hx - 0.08, yb - 0.1, zd + 0.03)
    b.part("table.pin_detect_switch", switch_geo(pdc), pdc, det, "switch_body", collision="box",
           source=R("table.pin_detect_switch"))

    # -- drive, fixed to the frame: motor, gears, shaft with cranks, chains, spring --------------
    mc = (L.motor_x, L.table_motor_y, L.motor_z)
    mot = b.part("table.motor", motor_geo(mc, "X", 0.075, 0.20), mc, asm, "motor_housing", collision="convex",
                 source=doc(OSM, "1-33", "Section 1 Operations, Figure 1-29 Drive Frame Assemblies, item 4"),
                 note="1/2 hp with brake, rear left of the drive frame (OSM Figure 1-29).")
    bc = (mc[0] - 0.115, mc[1], mc[2])
    b.part("table.motor_brake", Geo().cylinder(0.065, 0.03, "X", bc), bc, mot, "motor_housing", collision="convex",
           source=R("table.motor_brake"))
    tb = (mc[0], mc[1], mc[2] + 0.085)
    b.part("table.motor_terminal_block", Geo().box((0.07, 0.06, 0.04), tb), tb, mot, "connector", collision="box",
           source=R("table.motor_terminal_block"), note="Reverse two hot leads here to reverse the motor (p.6-11).")
    gc2 = (-L.frame_x_in + 0.06, L.table_shaft_y, L.table_shaft_z - 0.05)  # left drive frame, figure estimate
    gear_c = (gc2[0] + 0.05, gc2[1], gc2[2])
    # Rotary meshes hold only what turns: the reducer housing and the (static) drive belt go on the motor.
    housing = Geo().box((0.08, 0.20, 0.22), gc2)
    housing.loop_belt((mc[0] + 0.15, mc[1], mc[2]), (gear_c[0], gear_c[1], gear_c[2] + 0.03), 0.04, 0.02, 0.006, "X")
    b.extra_mesh(mot, 1, housing, "motor_housing")
    gbox = Geo().gear(0.11, 0.02, 40, "X", gear_c)
    gears_t = b.part("table.gears", gbox, gear_c, asm, "machined_steel", collision="convex", source=R("table.gears"),
                     note="Reducer and drive between the table motor and the table shaft; layout is a gameplay_assumption.")
    b.pivot(gears_t, pivot("rotary", "X", 0.0, 360.0, "deg", "home", M["table.motor_direction"]))

    crank = L.crank_arm
    b.use_dimension("pinsetter.table_crank_arm_length")
    shg = Geo().cylinder(0.02, 2 * L.frame_x_in - 0.06, "X", (0.0, L.table_shaft_y, L.table_shaft_z))
    shg.box_between((crank_x - 0.012, L.table_shaft_y - 0.02, L.table_shaft_z - crank - 0.02),
                    (crank_x + 0.012, L.table_shaft_y + 0.02, L.table_shaft_z))  # crank arm, pointing down at home
    sh = b.part("table.shaft", shg, (0.0, L.table_shaft_y, L.table_shaft_z), asm, "machined_steel", collision="convex",
                source=R("table.shaft"), note="Lateral table shaft with the crank arm at its right end (282 mm default, OSM p.5-28 Figure 5-32).")
    b.pivot(sh, pivot("rotary", "X", -360.0, 360.0, "deg", "home (cranks down, table raised)", M["table.shaft_clockwise"],
                      note="Positive = clockwise as seen from the left side, the OSM's CW/CCW convention (OSM p.1-4); "
                           "GS-TS p.6-10 names the clockwise rotation. The machine also turns the shaft counterclockwise "
                           "(negative), which has no action here."))
    b.action(sh, "rotate_clockwise", "rotation_euler", 0, [(1, 0.0), (76, 360.0)],
             description="One full revolution of the table shaft, clockwise as seen from the left (OSM p.1-4); GS-TS p.6-10 names this rotation.", source=M["table.shaft_clockwise"])

    hc = (crank_x, L.table_shaft_y, L.table_shaft_z - crank)
    hg = Geo().cylinder(0.018, 0.03, "X", hc).cylinder(0.006, 0.04, "X", hc)  # stays inside the side frame (x < 0.756) as the crank turns
    hadj = b.part("table.height_adjustment", hg, hc, asm, "machined_steel", collision="convex",
                  source=R("table.height_adjustment"),
                  note="Chain length pivot bearing on the right crank arm, hole 3 by default (OSM p.5-28, Figure 5-32).")
    b.pivot(hadj, pivot("linear", "Z", -0.03, 0.03, "m", "hole 3 (default)",
                        doc(OSM, "5-28", "Section 5 Adjustments, Lower Position Measurement, Figure 5-32"),
                        note="Moving the bearing between crank holes changes table height; hole spacing is a gameplay_assumption."))

    # Lift chain: from the chain-length pivot bearing on the crank, up over the sprocket at the top of
    # the right guide tower and down to the right-hand rack (OSM p.1-21; figure estimate).
    sprocket = (crank_x, L.tower_y, L.frame_top_z + 0.12)
    ch = Geo().polyline_tube([hc, (crank_x, L.tower_y - 0.05, sprocket[2] + 0.05), (crank_x, L.tower_y + 0.05, sprocket[2] + 0.05),
                              (L.tower_x, L.tower_y + 0.05, L.frame_top_z - 0.02)], 0.006, 6)
    chain = b.part("table.lowering_chain", ch, hc, asm, "machined_steel", collision="convex",
                   source=R("table.lowering_chain"),
                   note="Lift chain from the crank's pivot bearing over the right tower sprocket to the right-hand rack.")
    b.pivot(chain, pivot("rotary", "X", -30.0, 30.0, "deg", "hanging (table at home)", R("table.lowering_chain"),
                         note="Swings about the crank bearing as the cranks turn; the angle is a gameplay_assumption."))

    spc = (-hx + 0.05, rows_y[0] + SHAFT_OFFSET + 0.02, zt + 0.20)  # vertical drive spring, left, on swing shaft No.1
    pts = []
    turns, r, length = 10, 0.02, 0.22
    for k in range(turns * 8 + 1):
        a = 2 * math.pi * k / 8
        pts.append((spc[0] + r * math.cos(a), spc[1] + r * math.sin(a), spc[2] - length * k / (turns * 8)))
    spr = b.part("table.spring", Geo().polyline_tube(pts, 0.003, 6), spc, car, "machined_steel", collision="convex",
                 source=R("table.spring"),
                 note="Shown as the vertical drive spring on the left of the table, which turns the swing shafts toward "
                      "vertical (OSM, PARTS 7F/9F). No document ties the TS 'table spring' (p.6-19) to one part.")
    b.pivot(spr, pivot("linear", "-Z", 0.0, 0.06, "m", "holders horizontal", R("table.spring"),
                       note="Spring stretch is a gameplay_assumption."))

    # -- switch A, in the switch cluster housing inside the right frame --------------------------
    scx, scy, scz = L.switch_cluster_center
    ac = (scx + 0.01, scy, scz - 0.09)  # under the switch cluster cam (x + 0.01, switch_cluster.CAM_DX; OSM p.2-4 Fig 2-2, p.5-26 Fig 5-29)
    swa = b.part("table.switch_a", switch_geo(ac), ac, asm, "switch_body", collision="box",
                 source=doc(OSM, "2-4", "Section 2 Switches, Figure 2-2 Switch Cluster"),
                 note="Closed with the table at home (GS-TS Table 6-2). In the switch cluster housing (OSM p.1-33, item 5).")
    aac = (ac[0], ac[1], ac[2] + 0.027)
    aa = b.part("table.switch_a_actuator", actuator_geo(aac, (0.0, 0.0, 1.0), 0.012), aac, swa, "switch_actuator",
                collision="box", source=R("table.switch_a_actuator"),
                note="Arm of switch A reaching up to the switch cluster cam (switch_cluster.cam); the cam holds A closed "
                     "at home (OSM p.2-4, GS-TS Table 6-2).")
    b.pivot(aa, pivot("rotary", "Y", 0.0, 20.0, "deg", "pressed: table at home, A closed", M["table.switch_a_home"]))
    b.action(aa, "release", "rotation_euler", 1, [(1, 0.0), (6, 20.0), (71, 20.0), (76, 0.0)],
             description="Switch A opens as the table leaves home and closes again when it returns.",
             source=M["table.switch_a_home"])

    # -- stroke limiter (frame side, right guide) -----------------------------------------------
    slc = (-L.tower_x - 0.02, L.tower_y + 0.01 - 0.07, 1.09)  # frame-mounted beside the left table tube
    slg = Geo().box_between((slc[0] - 0.015, slc[1] - 0.06, slc[2] - 0.02), (slc[0] + 0.015, slc[1] + 0.02, slc[2] + 0.02))
    slg.cylinder(0.01, 0.04, "X", slc)
    sl = b.part("table.stroke_limiter", slg, slc, asm, "machined_steel", collision="box", source=R("table.stroke_limiter"),
                note="Sets long or short stroke (pin detection height); place and shape are gameplay assumptions.")
    b.pivot(sl, pivot("rotary", "X", 0.0, 25.0, "deg", "long stroke position", M["table.stroke"]))
    ssc = (slc[0] + 0.05, L.H + 0.97, 1.19)
    sls = b.part("table.stroke_limiter_solenoid", solenoid_geo(ssc, "Z", 0.016, 0.045), ssc, sl, "solenoid_coil",
                 collision="convex", source=R("table.stroke_limiter_solenoid"))
    b.pivot(sls, pivot("linear", "-Z", 0.0, 0.008, "m", "de-energised", M["table.stroke"],
                       note="Plunger stroke is a gameplay_assumption."))
