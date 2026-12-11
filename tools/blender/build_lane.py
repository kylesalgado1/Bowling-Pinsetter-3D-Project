"""Build assets/blender/lane.blend: one regulation lane from the approach to the pit.

    blender --background --python tools/blender/build_lane.py

Regulation sizes come from the USBC Equipment Specifications Manual (assets/dimensions.json);
the GS installation layout gives the approach length, the floor level behind the lane and the
masking wall height. Everything else is a gameplay_assumption, recorded in assets/DIMENSIONS.md.
Kickbacks are part of lane.pit (they bound it); the ball return track that runs under the
capping is not a registry component and is not modelled.
"""

from __future__ import annotations

import math
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from bslib.build import AssetBuilder, Geo, Pivot  # noqa: E402
from bslib.cli import run  # noqa: E402
from bslib.lanegeo import lane_frame  # noqa: E402

GS_TS = "GS-TS-47-902739-000"
MARK_T = 0.0003  # markings stand 0.3 mm proud of the surface so they never z-fight with it
USBC = "usbc_esm_2026_11"


def cite(page: str, section: str, source: str = USBC) -> dict[str, str]:
    return {"source_id": source, "page": page, "section": section}


def board_x(frame_half: float, board: int, board_w: float) -> float:
    """Centre of a board counted from the right edge (board 1 is the rightmost), as bowlers count."""
    return frame_half - (board - 0.5) * board_w


def arrow(geo: Geo, x: float, y: float, width: float, length: float) -> None:
    """A thin arrow pointing toward the pins (+Y), its tip at y + length."""
    outline = [(x - width / 2, y), (x + width / 2, y), (x, y + length)]
    geo.prism(outline, MARK_T, "Z", (0.0, 0.0, MARK_T / 2))


def dot(geo: Geo, x: float, y: float, diameter: float) -> None:
    geo.cylinder(diameter / 2, MARK_T, "Z", (x, y, MARK_T / 2), segments=16)


def flat_gutter(x_in: float, x_out: float, y0: float, y_rear: float, y1: float, d0: float, d1: float,
                wall: float) -> Geo:
    """Square-bottomed gutter from y0 to y1; its depth grows from d0 to d1 at y_rear, then stays (USBC p.40)."""
    geo = Geo()
    lo_x, hi_x = min(x_in, x_out), max(x_in, x_out)
    stations = [(y0, d0), (y_rear, d1), (y1, d1)]
    for (ya, da), (yb, db) in zip(stations, stations[1:]):
        if yb - ya <= 1e-6:
            continue
        # Bottom slab under the channel, top surface at -depth.
        geo.hexahedron([(lo_x, ya, -da - wall), (hi_x, ya, -da - wall), (hi_x, yb, -db - wall), (lo_x, yb, -db - wall),
                        (lo_x, ya, -da), (hi_x, ya, -da), (hi_x, yb, -db), (lo_x, yb, -db)])
    return geo


def kickback(geo: Geo, x0: float, x1: float, y0: float, y1: float, z0: float, z1: float,
             openings: list[tuple[float, float, float, float, tuple[float, float] | None]]) -> None:
    """A kickback panel from boxes, with rectangular openings (ya, yb, za, zb, keep).

    ``keep`` is None for an opening right through the panel, or the (xa, xb) part of the panel's
    thickness that stays solid behind a blind pocket. Openings must not overlap along y."""
    y = y0
    for ya, yb, za, zb, keep in sorted(openings):
        if not (y <= ya < yb <= y1 and z0 < za < zb < z1):
            raise ValueError(f"kickback opening {(ya, yb, za, zb)} is outside the panel or overlaps another")
        if ya - y > 1e-6:
            geo.box_between((x0, y, z0), (x1, ya, z1))   # solid panel up to the opening
        geo.box_between((x0, ya, z0), (x1, yb, za))      # below the opening
        geo.box_between((x0, ya, zb), (x1, yb, z1))      # above it
        if keep is not None:
            geo.box_between((keep[0], ya, za), (keep[1], yb, zb))  # the pocket's back wall
        y = yb
    if y1 - y > 1e-6:
        geo.box_between((x0, y, z0), (x1, y1, z1))


def main() -> None:
    b = AssetBuilder("lane")
    f = lane_frame()
    for key in ("lane.foul_line_width", "lane.foul_line_to_headpin", "lane.foul_line_to_pit_edge", "lane.flat_gutter_lead",
                "lane.width", "lane.gutter_width", "lane.kickback_spacing", "lane.pin_spot_spacing", "lane.floor_to_lane_surface"):
        b.use_dimension(key)
    t = b.dim("lane.surface_thickness")
    hw = f.lane_half_width
    kb = f.kickback_half_spacing
    fw = f.foul_line_width
    board_w = 2 * hw / b.dim("lane.board_count")
    b.dim("lane.board_width")

    root = b.empty("lane.assembly", (0.0, 0.0, 0.0), size=0.5,
                   source={"doc_id": GS_TS, "page": "6-8", "section": "Section 6: Error Code Description and Causes"},
                   note="Origin: centre of the foul line on the lane surface (ASSET_CONTRACT section 2).")

    # Approach: from the foul line back, as wide as lane plus gutters.
    app_len = b.dim("lane.approach_length")
    approach = b.part("lane.approach", Geo().box_between((-kb, -app_len - fw / 2, -t), (kb, -fw / 2, 0.0)),
                      (0.0, -fw / 2, 0.0), root, "lane_pine", collision="box",
                      source=cite("25", "Summary of Electrical Information (lane layout plan)", "bb_preinst_10_095400_041"),
                      note="Origin: lane-side edge, centre. Width spans lane and gutters (USBC p.31: at least the lane width).")
    dots = Geo()
    dot_d = b.dim("lane.marking_dot_diameter")
    farthest = b.dim("lane.approach_dot_rows")
    for row_y in (-fw / 2 - 0.1016, -fw / 2 - 12 * 12 * 0.0254, -fw / 2 - farthest):
        for board in (5, 10, 15, 20, 25, 30, 35):
            dot(dots, board_x(hw, board, board_w), row_y + fw / 2, dot_d)
    b.extra_mesh(approach, 1, dots, "lane_marking")

    # Foul line: a painted strip centred on the origin, spanning the lane (USBC p.31).
    b.part("lane.foul_line", Geo().box_between((-hw, -fw / 2, 0.0), (hw, fw / 2, MARK_T)), (0.0, 0.0, 0.0), root,
           "foul_line", collision=None,
           note="Width chosen inside the USBC 3/8-1 in range (p.31). Not collidable: the surfaces under it are.")

    # Playing surface: lane side of the foul line to the start of the pin deck.
    surface = b.part("lane.playing_surface", Geo().box_between((-hw, -fw / 2, -t), (hw, f.deck_start_y, 0.0)),
                     (0.0, 0.0, 0.0), root, "lane_maple", collision="box",
                     source=cite("32", "Regulation Bowling Lane > Width"),
                     note="39 boards; the boards are not split into separate meshes.")
    marks = Geo()
    arrow_w, arrow_l = b.dim("lane.arrow_width"), b.dim("lane.arrow_length")
    front = b.dim("lane.arrow_distance_front")
    centre_d = 15 * 12 * 0.0254
    for i, board in enumerate((5, 10, 15, 20, 25, 30, 35)):
        steps = abs(i - 3)
        dist = centre_d - (centre_d - front) * steps / 3
        arrow(marks, board_x(hw, board, board_w), fw / 2 + dist, arrow_w, arrow_l)
    lane_dot = b.dim("lane.lane_dot_distance")
    for board in (3, 5, 8, 11, 14, 26, 29, 32, 35, 37):
        dot(marks, board_x(hw, board, board_w), fw / 2 + lane_dot, dot_d)
    b.extra_mesh(surface, 1, marks, "lane_marking")

    # Pin deck with its 10 spots and the tail plank at the pit edge (USBC p.38-39).
    tail = b.dim("lane.tail_plank_thickness")
    b.dim("lane.headpin_to_back_row")
    b.dim("lane.back_row_to_pit_edge")
    b.dim("lane.pin_deck_length")
    deck = b.part("lane.pin_deck",
                  Geo().box_between((-hw, f.deck_start_y, -t), (hw, f.pit_edge_y, 0.0))
                       .box_between((-hw, f.pit_edge_y, -0.20), (hw, f.pit_edge_y + tail, 0.0)),
                  (0.0, f.headpin_y, 0.0), root, "lane_maple", collision="box",
                  source=cite("31", "Regulation Bowling Lane > Length, items 1-3"),
                  note="Origin: the No. 1 pin spot. The deck starts where the flat gutters may start (15 in ahead of the head pin): gameplay_assumption.")
    spots = Geo()
    spot_d = b.dim("lane.pin_spot_diameter")
    for pin in range(1, 11):
        x, y = f.spot(pin)
        dot(spots, x, y, spot_d)
    b.extra_mesh(deck, 1, spots, "lane_marking")

    # Gutters: round (concave) along the lane, flat and square-bottomed from 15 in ahead of the head pin.
    g = f.gutter_width
    d_round = b.dim("lane.gutter_depth_round")
    d_rear = b.dim("lane.gutter_depth_flat_rear_row")
    back_row_y = f.spot(7)[1]
    for idx, side in (("01", -1.0), ("02", 1.0)):
        x_in, x_out = side * hw, side * (hw + g)
        cx = (x_in + x_out) / 2
        combined = Geo().channel(f.deck_start_y + fw / 2, g, d_round, 0.006, -fw / 2, segments=16, center_x=cx, top_z=0.0)
        combined.merge(flat_gutter(x_in, x_out, f.deck_start_y, back_row_y, f.pit_edge_y, d_round, d_rear, 0.012))
        b.part(f"lane.gutter.{idx}", combined, (cx, 0.0, 0.0), root, "gutter_composite", collision="trimesh",
               source=cite("40", "Other Pit Area Specifications > Round Gutters; Flat Gutters"),
               note=("Left" if side < 0 else "Right") + " gutter (bowler's view). Round to the pin deck, then flat; the flat-gutter molding strip (p.41) is not modelled.")

    # Gutter adapter blocks: the sweep board must clear them (GS-TS p.6-17; OSM p.5-47, at most 5 mm).
    blocks = Geo()
    block_len = 0.30
    for side in (-1.0, 1.0):
        x0, x1 = side * (hw + 0.004), side * (hw + g - 0.004)
        blocks.box_between((min(x0, x1), f.headpin_y - 0.55, -d_round), (max(x0, x1), f.headpin_y - 0.55 + block_len, -0.004))
    b.part("lane.gutter_adapter_block", blocks, (0.0, f.headpin_y - 0.55, 0.0), root, "gutter_composite", collision="trimesh",
           source={"doc_id": GS_TS, "page": "6-17", "section": "Section 6: Problem/Cause/Corrective Action"},
           note="Two blocks, one in each gutter, under the sweep's forward position. Position and size: gameplay_assumption.")

    # Pit: kickbacks, side walls, back wall and floor; the curtain hangs at the GS-10 distance (USBC p.45).
    kb_t = b.dim("lane.kickback_thickness")
    kb_h = b.dim("lane.kickback_height")
    kb_lead = b.dim("lane.kickback_lead")
    floor = f.floor_z
    back = f.pit_edge_y + b.dim("lane.pit_back_wall_offset")
    b.dim("lane.pit_to_cushion_min")
    pit = Geo()
    # Openings in the kickbacks, all placed from the pinsetter layout:
    # * the ball door opening in the ball-return (+X) kickback: the door disc of ball_return.ball_door
    #   (tools/blender/pinsetter/ball_return.py), centred at the layout's ball door y, on the band;
    # * the ball detector's photocell, right through the ball-return kickback, and its reflector, in a
    #   pocket on the lane side of the division (-X) kickback (tools/blender/pinsetter/ball_detector.py,
    #   Layout.photocell_y / photocell_z; OSM p.3-32 and p.5-3 Figure 5-1).
    from pinsetter.ball_detector import kickback_openings
    from pinsetter.ball_return import DOOR_R, DOOR_FLAT, DOOR_Z_ABOVE_BAND
    from pinsetter.layout import Layout
    PL = Layout.from_dimensions(b._dimensions)
    door_zc = PL.band_z + DOOR_Z_ABOVE_BAND
    door = (PL.ball_door_y - DOOR_R - 0.01, PL.ball_door_y + DOOR_R + 0.01, door_zc - DOOR_FLAT - 0.01, door_zc + DOOR_R + 0.01)
    det = kickback_openings(PL, kb_t)
    for key in ("pinsetter.photocell_above_capping", "lane.capping_top_height"):
        b.use_dimension(key)
    y0 = f.headpin_y - kb_lead
    # division kickback: its lane-side face is x = -kb; the pocket leaves the outer part of the panel solid
    kickback(pit, -kb - kb_t, -kb, y0, back, floor, kb_h, [(*det.reflector, (-kb - kb_t, -kb - det.reflector_depth))])
    # ball-return kickback: both openings go right through
    kickback(pit, kb, kb + kb_t, y0, back, floor, kb_h, [(*det.photocell, None), (*door, None)])
    pit.box_between((-kb, f.pit_edge_y + tail, floor - 0.05), (kb, back, floor))  # pit floor slab
    # the same floor outboard of the ball-return kickback, under the ball return channel: the ball accelerator box, the
    # bottom accelerator plate's feet and the transition track's stands stand on it (tools/blender/pinsetter/
    # ball_return.py), from the transition track's front end to the pit's back and to just past the box's outer
    # flange (x 1.13). Its height is the pinsetter-area floor's (17 in below the lane, 10-095400-041 p.26-27); that
    # it reaches under the ball return, and how far, is a gameplay_assumption.
    pit.box_between((kb + kb_t, PL.transition_y - 0.05, floor - 0.05), (PL.accel_x + 0.24, back, floor))
    pit.box_between((-kb, f.pit_edge_y + tail, floor), (kb, f.pit_edge_y + tail + 0.02, -0.20))  # pit front face under the tail plank
    pit_obj = b.part("lane.pit", pit, (0.0, f.pit_edge_y, floor), root, "kickback_panel", collision="trimesh",
                     source=cite("42", "Kickbacks items 1-3; Pit (p.43-45)"),
                     note="Kickbacks bound the pit, so they are part of lane.pit; the ball-return kickback has the ball door opening (OSM p.5-11) and the opening for the ball detector's photocell, the division kickback the pocket for its reflector (OSM p.3-32, p.5-3 Figure 5-1; sizes from tools/blender/pinsetter/ball_detector.py). No back wall: the ball cushion and elevator close it. Floor at the GS pinsetter-area floor (17 in below the lane, Brunswick 10-095400-041 p.26-27), also under the ball return channel outboard of the ball-return kickback (extent a gameplay_assumption).")
    curtain_y = f.pit_edge_y + b.dim("lane.gs_pit_curtain_distance")
    curtain = Geo().box_between((-kb + 0.01, curtain_y, 0.10), (kb - 0.01, curtain_y + 0.012, kb_h))
    b.extra_mesh(pit_obj, 1, curtain, "pit_curtain")

    # Capping over the ball return, right of the right gutter; removable (GS-TS p.6-13).
    cap_w = b.dim("lane.capping_width")
    cap_top = b.dim("lane.capping_top_height")
    cap_t = b.dim("lane.capping_thickness")
    cap_end = f.headpin_y - kb_lead
    capping = b.part("lane.capping", Geo().box_between((kb, 0.0, cap_top - cap_t), (kb + cap_w, cap_end, cap_top)),
                     (kb + cap_w / 2, cap_end, cap_top), root, "capping", collision="box",
                     source={"doc_id": GS_TS, "page": "6-13", "section": "Section 6: Problem/Cause/Corrective Action"},
                     note="Origin: the pit end of the capping, top centre. Width from the GS layout's 10 1/2 in ball return basis.")
    b.pivot(capping, Pivot("linear", "Z", 0.0, 0.30, "m", "installed",
                           {"doc_id": GS_TS, "page": "6-13", "section": "Section 6: Problem/Cause/Corrective Action"},
                           "Lifted off to retrieve a ball from the transition track; the lift height is a gameplay_assumption."))

    # Masking unit: a wall across the lane in front of the pinsetter (bottom height from the GS pre-install side view).
    m_bot, m_top = b.dim("lane.masking_bottom_height"), b.dim("lane.masking_top_height")
    m_t = b.dim("lane.masking_thickness")
    m_back = f.headpin_y - b.dim("lane.masking_back_to_headpin")
    b.part("lane.masking_unit", Geo().box_between((-kb - kb_t, m_back - m_t, m_bot), (kb + cap_w, m_back, m_top)),
           (0.0, m_back, m_bot), root, "masking_panel", collision="box",
           source=cite("27", "Base Guarding without Safety Controller - Masking Wall (side view)", "bb_preinst_10_095400_041"),
           note="Bottom height is sourced; depth position, top height and thickness are gameplay_assumption.")

    # Mechanic walkway behind the pinsetter, at the pinsetter-area floor.
    walk_half = b.dim("lane.walkway_length_lane_pair") / 2
    walk_y0 = f.pit_edge_y + b.dim("lane.walkway_gap_behind_machine")
    walk_d = b.dim("lane.walkway_depth")
    b.part("lane.mechanic_walkway", Geo().box_between((-walk_half, walk_y0, floor), (walk_half, walk_y0 + walk_d, floor + 0.04)),
           (0.0, walk_y0, floor + 0.04), root, "walkway_grating", collision="box",
           source="gameplay_assumption",
           note="Mechanic walkway behind the elevator, at the pinsetter-area floor. Every dimension is a gameplay_assumption.")

    # Ball rack (ball return hood) on the approach, over the ball return line to the right.
    r_len, r_h = b.dim("lane.ball_rack_length"), b.dim("lane.ball_rack_height")
    r_front = -b.dim("lane.ball_rack_front_from_foul_line")
    rx = kb + cap_w / 2
    rack = Geo()
    rack.box_between((rx - 0.20, r_front - r_len, -0.0), (rx + 0.20, r_front, 0.30))                       # base
    for side in (-1.0, 1.0):                                                                            # two ball rails
        rack.rod((rx + side * 0.075, r_front - r_len + 0.05, 0.34), (rx + side * 0.075, r_front - 0.05, 0.36), 0.012)
    rack.box_between((rx - 0.22, r_front - r_len, r_h - 0.04), (rx + 0.22, r_front - r_len + 0.45, r_h))  # hood top
    rack.box_between((rx - 0.22, r_front - r_len, 0.30), (rx - 0.18, r_front - r_len + 0.45, r_h))         # hood sides
    rack.box_between((rx + 0.18, r_front - r_len, 0.30), (rx + 0.22, r_front - r_len + 0.45, r_h))
    b.part("lane.ball_rack", rack, (rx, r_front, 0.0), root, "ball_return_hood", collision="trimesh",
           note="Hood over the ball exit and two rails where balls wait. Every size: gameplay_assumption.")
    b.finish()


if __name__ == "__main__":
    run(main)
