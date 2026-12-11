"""Lane reference geometry shared by the lane and pinsetter builders (bpy-free).

Blender world frame (ASSET_CONTRACT section 2): the foul line's centre is the origin, the lane
surface is Z = 0 and the lane runs along +Y. USBC measures 60 ft from the *lane side* of the foul
line to the No. 1 pin spot (ES Manual p.31), so the head pin sits half a foul-line width further.
Pins are numbered as on every pin deck: 1 at the front, 2-3, 4-6, 7-10, left (-X) to right (+X).
"""

from __future__ import annotations

import math
from dataclasses import dataclass
from typing import Any

from . import registry as reg


@dataclass(frozen=True)
class LaneFrame:
    foul_line_width: float
    headpin_y: float
    pit_edge_y: float
    deck_start_y: float
    lane_half_width: float
    gutter_width: float
    kickback_half_spacing: float
    spot_spacing: float
    floor_z: float

    @property
    def row_spacing(self) -> float:
        return self.spot_spacing * math.sqrt(3) / 2

    def spot(self, pin: int) -> tuple[float, float]:
        """(x, y) of a pin spot centre, pin 1-10."""
        rows = {1: (0, 0), 2: (1, 0), 3: (1, 1), 4: (2, 0), 5: (2, 1), 6: (2, 2), 7: (3, 0), 8: (3, 1), 9: (3, 2), 10: (3, 3)}
        row, k = rows[pin]
        x = (k - row / 2) * self.spot_spacing
        return (x, self.headpin_y + row * self.row_spacing)


def lane_frame(dims: dict[str, Any] | None = None) -> LaneFrame:
    d = dims if dims is not None else reg.load_json(reg.DIMENSIONS_PATH)["dimensions"]

    def v(key: str) -> float:
        return float(d[key]["value"])

    fw = v("lane.foul_line_width")
    headpin = fw / 2 + v("lane.foul_line_to_headpin")
    return LaneFrame(
        foul_line_width=fw,
        headpin_y=headpin,
        pit_edge_y=fw / 2 + v("lane.foul_line_to_pit_edge"),
        deck_start_y=headpin - v("lane.flat_gutter_lead"),
        lane_half_width=v("lane.width") / 2,
        gutter_width=v("lane.gutter_width"),
        kickback_half_spacing=v("lane.kickback_spacing") / 2,
        spot_spacing=v("lane.pin_spot_spacing"),
        floor_z=-v("lane.floor_to_lane_surface"),
    )
