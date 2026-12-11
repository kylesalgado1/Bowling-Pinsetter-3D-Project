"""Build assets/blender/environment.blend: the customer area, the mechanic area, tools and storage.

    blender --background --python tools/blender/build_environment.py

Every GLB of the lane set shares one world frame (origin at the centre of the foul line, +Y down the
lane, +Z up, lane surface at z = 0), so Godot places them all at the identity transform. Nothing in
this file is a Brunswick dimension: the room layout is a gameplay_assumption except the floor level
behind the lane (GS pre-installation manual) and the regulation pieces it lines up with. Three registry
components live here because their homes are outside the pinsetter: the bowler's reset button, the
manager's remote control unit and the main house breaker box (GS-TS p.6-14, 6-15).
"""

from __future__ import annotations

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from bslib.build import AssetBuilder, Geo  # noqa: E402
from bslib.cli import run  # noqa: E402
from bslib.lanegeo import lane_frame  # noqa: E402

GS_TS = "GS-TS-47-902739-000"
ASSUMED = "gameplay_assumption"


def gs(page: str, section: str) -> dict[str, str]:
    return {"doc_id": GS_TS, "page": page, "section": section}


def main() -> None:
    b = AssetBuilder("environment")
    f = lane_frame(b._dimensions)
    for key in ("lane.floor_to_lane_surface",):
        b.use_dimension(key)
    approach_len = b.dim("lane.approach_length")
    floor_z = f.floor_z
    kb = f.kickback_half_spacing

    root = b.empty("environment_root", (0.0, 0.0, 0.0), size=0.5,
                   note="Shares the lane world frame: foul line centre, +Y toward the pins.")

    # -- customer area --------------------------------------------------------------------------
    # The settee area floor is level with the approach and runs 4.6 m behind it (assumption).
    c_front = -approach_len - 0.01
    c_back = c_front - 4.6
    c_half = 2.6
    b.part("customer_floor", Geo().box_between((-c_half, c_back, -0.06), (c_half, c_front, 0.0)), (0.0, c_back, 0.0), root,
           "floor_carpet", collision="box", note="Level with the approach surface (gameplay_assumption).")

    settee_y = c_back + 1.1
    seat = Geo().box_between((-1.6, settee_y - 0.28, 0.0), (1.6, settee_y + 0.28, 0.45))
    seat.box_between((-1.6, settee_y - 0.34, 0.45), (1.6, settee_y - 0.22, 0.95))  # backrest on the far side
    b.part("bowler_settee", seat, (0.0, settee_y, 0.0), root, "upholstery", collision="convex")

    console_y = c_front - 1.15
    console = Geo().box_between((-0.32, console_y - 0.25, 0.0), (0.32, console_y + 0.25, 0.78))
    console.box_between((-0.36, console_y - 0.29, 0.78), (0.36, console_y + 0.29, 0.83))
    b.part("scoring_console", console, (0.0, console_y, 0.0), root, "controller_case", collision="convex")

    # The bowler's reset button is on the side of the ball rack (OSM p.3-33); the odd (left) lane's button
    # faces that lane, so it sits on the -X face of the rack hood (lane.ball_rack, lane.glb).
    cap_w = b.dim("lane.capping_width")
    rack_x = kb + cap_w / 2 - 0.22  # the hood's -X face (build_lane.py)
    rack_back = -b.dim("lane.ball_rack_front_from_foul_line") - b.dim("lane.ball_rack_length")
    btn_c = (rack_x - 0.012, rack_back + 0.22, 0.60)
    btn = Geo().box_between((rack_x - 0.012, btn_c[1] - 0.04, 0.56), (rack_x, btn_c[1] + 0.04, 0.64))
    btn.cylinder(0.018, 0.012, "X", (rack_x - 0.018, btn_c[1], 0.60))
    b.part("controls.bowler_reset_button", btn, btn_c, root, "button_red", collision="box",
           source={"doc_id": "bb_osm_47_902735_000", "page": "3-33", "section": "Section 3 Related Electronics, Reset Button"},
           note="On the side of the ball rack (OSM p.3-33; odd/left lane button, pdf p.92). Height and size: gameplay_assumption.")

    # The manager's remote control unit (stand-alone pinsetters only): a small wall box at the side of the settee area.
    rem_x = -c_half + 0.06
    rem = Geo().box_between((rem_x - 0.06, console_y - 0.12, 1.1), (rem_x + 0.06, console_y + 0.12, 1.4))
    rem.box_between((rem_x + 0.06, console_y - 0.02, 1.3), (rem_x + 0.08, console_y + 0.02, 1.34))  # ON switch
    b.part("controls.manager_remote", rem, (rem_x, console_y, 1.1), root, "painted_steel", collision="box",
           source=gs("6-15", "Section 6: Problem/Cause/Corrective Action"),
           note="Wall position is a gameplay_assumption; the manual only says it has an on switch.")

    mon_y = -1.8
    mon = Geo().box_between((-0.62, mon_y - 0.05, 2.25), (0.62, mon_y + 0.05, 2.95))
    mon.rod((0.0, mon_y, 2.95), (0.0, mon_y, 3.6), 0.025)
    mon_obj = b.part("scoring_monitor", mon, (0.0, mon_y, 2.25), root, "plastic_black", collision="box",
                     note="Hangs above the approach, screen toward the bowlers (gameplay_assumption).")
    b.extra_mesh(mon_obj, 1, Geo().box_between((-0.58, mon_y - 0.052, 2.29), (0.58, mon_y - 0.05, 2.91)), "screen")

    # -- mechanic area --------------------------------------------------------------------------
    # Behind the pinsetter, at the floor level behind the lane (GS pre-installation manual: lane surface
    # 17 in above the floor). The room depth and furniture are gameplay assumptions.
    m_front = f.pit_edge_y + 1.10
    m_back = f.pit_edge_y + 7.4
    m_half = 3.2
    b.part("mechanic_floor", Geo().box_between((-m_half, m_front, floor_z - 0.08), (m_half, m_back, floor_z)),
           (0.0, m_front, floor_z), root, "floor_concrete", collision="box",
           note="Top at the floor level behind the lane; extends past the walkway to the back wall.")
    wall_y = m_back
    wall_obj = b.part("mechanic_area_wall", Geo().box_between((-m_half, wall_y, floor_z), (m_half, wall_y + 0.15, floor_z + 3.6)),
                      (0.0, wall_y, floor_z), root, "wall_paint", collision="box")

    bench_y = wall_y - 0.40
    bench_top = floor_z + 0.90
    bench = Geo().box_between((-0.9, bench_y - 0.38, bench_top - 0.05), (0.9, bench_y + 0.38, bench_top))
    for sx in (-0.85, 0.85):
        for sy in (-0.33, 0.33):
            bench.box_between((sx - 0.03, bench_y + sy - 0.03, floor_z), (sx + 0.03, bench_y + sy + 0.03, bench_top - 0.05))
    bench.box_between((-0.88, bench_y - 0.36, floor_z + 0.15), (0.88, bench_y + 0.36, floor_z + 0.18))
    bench_obj = b.part("workbench", bench, (0.0, bench_y, floor_z), root, "wood_bench", collision="convex")

    cab_x = 2.2
    cab = Geo().box_between((cab_x - 0.38, wall_y - 0.50, floor_z + 0.08), (cab_x + 0.38, wall_y - 0.04, floor_z + 1.05))
    for i in range(5):
        z = floor_z + 0.18 + i * 0.17
        cab.box_between((cab_x - 0.3, wall_y - 0.515, z), (cab_x + 0.3, wall_y - 0.50, z + 0.012))  # drawer pulls
    for sx in (-0.32, 0.32):
        cab.cylinder(0.04, 0.03, "X", (cab_x + sx, wall_y - 0.12, floor_z + 0.04))
        cab.cylinder(0.04, 0.03, "X", (cab_x + sx, wall_y - 0.42, floor_z + 0.04))
    b.part("tool_cabinet", cab, (cab_x, wall_y - 0.27, floor_z), root, "tool_red", collision="box")

    shelf_x = -2.2
    shelf = Geo()
    for sx in (-0.45, 0.45):
        for sy in (-0.18, 0.18):
            shelf.box_between((shelf_x + sx - 0.02, wall_y - 0.25 + sy - 0.02, floor_z),
                              (shelf_x + sx + 0.02, wall_y - 0.25 + sy + 0.02, floor_z + 1.8))
    for i in range(4):
        z = floor_z + 0.25 + i * 0.5
        shelf.box_between((shelf_x - 0.47, wall_y - 0.45, z), (shelf_x + 0.47, wall_y - 0.05, z + 0.025))
    b.part("parts_shelf", shelf, (shelf_x, wall_y - 0.25, floor_z), root, "painted_steel", collision="box")

    # Spare pins stand in two rows of five on a low rack (pin dimensions from the pin asset).
    pin_h = b.dim("pin.height")
    pin_d = b.dim("pin.max_diameter")
    rack_x = 1.0
    rack_y = wall_y - 0.9
    rack = Geo().box_between((rack_x - 0.42, rack_y - 0.17, floor_z), (rack_x + 0.42, rack_y + 0.17, floor_z + 0.25))
    rack_obj = b.part("spare_pin_rack", rack, (rack_x, rack_y, floor_z), root, "painted_steel", collision="box",
                      note="Pins themselves are instances of pin.glb placed by Godot, not geometry here.")
    marks = Geo()
    for row in (-0.075, 0.075):
        for i in range(5):
            marks.cylinder(pin_d / 2 + 0.004, 0.002, "Z", (rack_x - 0.32 + i * 0.16, rack_y + row, floor_z + 0.251))
    b.extra_mesh(rack_obj, 1, marks, "pin_white")
    b.records["objects"]["spare_pin_rack"]["note"] += f" Ten pin seats sized for a {pin_d:.4f} m pin, {pin_h:.3f} m tall."

    panel_x = -m_half + 0.4
    panel = Geo().box_between((panel_x - 0.25, wall_y - 0.10, floor_z + 1.2), (panel_x + 0.25, wall_y, floor_z + 1.9))
    panel_obj = b.part("breaker_panel", panel, (panel_x, wall_y - 0.05, floor_z + 1.2), wall_obj, "painted_steel", collision="box")
    brk = Geo()
    for i in range(6):
        z = floor_z + 1.33 + i * 0.08
        brk.box_between((panel_x - 0.12, wall_y - 0.125, z), (panel_x + 0.12, wall_y - 0.10, z + 0.05))
        brk.box_between((panel_x - 0.015, wall_y - 0.14, z + 0.015), (panel_x + 0.015, wall_y - 0.125, z + 0.035))  # toggles
    b.part("power.house_breaker", brk, (panel_x, wall_y - 0.10, floor_z + 1.33), panel_obj, "plastic_black", collision="box",
           source=gs("6-14", "Section 6: Problem/Cause/Corrective Action"),
           note="The manual says to reset the breakers here; their number and layout are a gameplay_assumption.")

    # -- hand tools on the workbench (generic shapes; tool choice per repair step is Track 1 data) --
    t = bench_top
    tools: list[tuple[str, Geo, tuple[float, float, float], str]] = []
    wx, wy = -0.6, bench_y - 0.1
    wrench = Geo().box_between((wx - 0.09, wy - 0.008, t), (wx + 0.09, wy + 0.008, t + 0.006))
    wrench.cylinder(0.018, 0.006, "Z", (wx - 0.1, wy, t + 0.003))
    wrench.cylinder(0.016, 0.006, "Z", (wx + 0.1, wy, t + 0.003))
    tools.append(("tool_wrench", wrench, (wx, wy, t), "tool_chrome"))
    sx_, sy_ = -0.3, bench_y - 0.15
    sd = Geo().cylinder(0.013, 0.10, "X", (sx_ - 0.05, sy_, t + 0.013)).cylinder(0.003, 0.12, "X", (sx_ + 0.06, sy_, t + 0.013))
    tools.append(("tool_screwdriver", sd, (sx_, sy_, t), "tool_grip"))
    nx, ny = -0.05, bench_y - 0.15
    nd = Geo().cylinder(0.014, 0.10, "X", (nx - 0.05, ny, t + 0.014)).cylinder(0.006, 0.11, "X", (nx + 0.055, ny, t + 0.014))
    tools.append(("tool_nut_driver", nd, (nx, ny, t), "tool_grip"))
    mx, my = 0.3, bench_y + 0.05
    mm = Geo().box_between((mx - 0.04, my - 0.08, t), (mx + 0.04, my + 0.08, t + 0.035))
    tools.append(("tool_multimeter", mm, (mx, my, t), "multimeter_yellow"))
    px, py = 0.55, bench_y - 0.12
    pl = Geo().box_between((px - 0.09, py - 0.006, t), (px + 0.03, py + 0.006, t + 0.01))
    pl.box_between((px - 0.09, py - 0.026, t), (px + 0.03, py - 0.014, t + 0.01))
    pl.box_between((px + 0.03, py - 0.02, t), (px + 0.08, py + 0.0, t + 0.01))
    tools.append(("tool_pliers", pl, (px, py, t), "tool_chrome"))
    fx, fy = 0.75, bench_y + 0.12
    fl = Geo().cylinder(0.016, 0.16, "X", (fx, fy, t + 0.016)).cylinder(0.022, 0.03, "X", (fx + 0.09, fy, t + 0.022))
    tools.append(("tool_flashlight", fl, (fx, fy, t), "plastic_black"))
    for name, geo, origin, mat in tools:
        b.part(name, geo, origin, bench_obj, mat, collision="convex")

    b.finish()


if __name__ == "__main__":
    run(main)
