"""Where the pinsetter's subsystems sit, in the shared lane frame (bpy-free).

The GS manuals print almost no machine dimensions (assets/DIMENSIONS.md lists the few that exist),
so positions here are gameplay assumptions laid out from figure estimates. Track 2 scaled the OSM
figures (47-902735-000: Safety p.8 Working Areas side and top views, Figs 1-12, 1-29, 4-3, 4-4) and
the parts catalog plan views (47-902712-000) against printed references (17 in floor to lane, the
USBC pin spacing, the 140 mm table-to-distributor gap). Those estimates are about +-10 %. Printed
values come from assets/dimensions.json, never from literals here.

Where a figure estimate conflicts with physical consistency, consistency wins and the field says so
(the sweep travel, for example, is longer than the figures suggest so that the board reaches the pit edge).

Axes: +X is the bowler's right (the ball-return side of this odd lane), +Y toward the pit, +Z up from
the lane surface. "Left" and "right" in the Brunswick manuals are as seen from the foul line. Values
written ``H + n`` are n metres behind the head pin spot.
"""

from __future__ import annotations

from dataclasses import dataclass
from typing import Any

from bslib.lanegeo import LaneFrame, lane_frame

Vec = tuple[float, float, float]

# Shared belt tangents. The two shafts have different pulley radii and cord sections.
DIST_SHAFT_DZ = 0.10          # shaft axis above the distributor frame (figure estimate)
DIST_PULLEY_R = 0.066         # PARTS 24J index 2
DIST_BELT_D = 0.012           # OSM p.8-7
DIST_REAR_GEAR_R = 0.05       # model estimate
SHARK_AXLE_DROP = 0.10        # measured down from the assembly origin (gameplay_assumption)
SHARK_PULLEY_R = 0.03
SHARK_BELT_T = 0.006
SHARK_BELT_DROP = SHARK_AXLE_DROP - SHARK_PULLEY_R - SHARK_BELT_T
SHARK_HALF_X = 0.195         # rail centres outside the new inner lane idlers and their flanges

# Keep both sprockets on the same 5/8 inch pitch (PARTS p.8A item 33).
# The taller simulation uses two more links between each pair of shovels.
CHAIN_LINK = 0.015875
SHOVELS = 14                  # OSM p.1-10
LINKS_PER_SHOVEL = 18         # gameplay_assumption
CHAIN_LOOP = SHOVELS * LINKS_PER_SHOVEL * CHAIN_LINK
# Added chain is shared equally between the ascending and descending runs.
ELEVATOR_EXTENSION = (CHAIN_LOOP - 3.556) / 2

# Dimension keys this layout reads (recorded as used by the pinsetter asset).
DIMENSION_KEYS = (
    "lane.foul_line_to_headpin",
    "lane.pin_spot_spacing",
    "lane.partner_spacing",
    "lane.kickback_spacing",
    "lane.kickback_height",
    "lane.kickback_thickness",
    "lane.floor_to_lane_surface",
    "lane.pit_to_cushion_min",
    "lane.capping_top_height",
    "pinsetter.table_lowest_height",
    "pinsetter.table_raised_to_distributor",
    "pinsetter.table_crank_arm_length",
    "pinsetter.photocell_above_capping",
    "pinsetter.junction_box_left_of_ball_return",
)


@dataclass(frozen=True)
class Layout:
    f: LaneFrame
    H: float                 # head pin spot y
    # -- frame ------------------------------------------------------------------------------------
    frame_x_in: float        # side frames stand on the kickbacks: inner face = kickback face (Working Areas top view)
    frame_x_out: float       # outer face: kickback face + kickback thickness (USBC)
    frame_base_z: float      # kickback top (USBC kickback height)
    frame_top_z: float       # drive frame top rails (figure estimate)
    y_front: float           # front frame, H - 0.95 (Working Areas side view)
    y_rear: float            # rear of the side frames, just ahead of the elevator
    # -- setting table ----------------------------------------------------------------------------
    table_y0: float          # table frame front, 0.16 m ahead of the head pin spot (figure estimate)
    table_y1: float          # table frame rear, 0.16 m behind the back row (figure estimate)
    table_half_x: float      # half width: the 7-10 spots (USBC spacing) plus 0.13 m (figure estimate)
    table_low_z: float       # table bottom at the lowest position (OSM p.5-28: 10-15 mm, printed)
    table_home_z: float      # table bottom at home, ~0.44 (figure estimate, range 0.40-0.50)
    table_frame_h: float     # table bottom to swing shaft support top, 0.255 (figure estimate; see from_dimensions)
    distributor_z: float     # distributor frame bottom = support top at home + 140 mm (OSM p.5-27, printed)
    table_shaft_y: float     # lateral table shaft, H + 0.15 (figure estimate)
    table_shaft_z: float     # 1.45 above the lane (figure estimate)
    tower_x: float           # guide towers, x = +-0.70, y = H + 0.45 (figure estimate)
    tower_y: float           # see tower_x
    crank_arm: float         # 282 mm default (OSM p.5-28, printed)
    # -- sweep (OSM Fig 4-3 side elevation) -------------------------------------------------------
    sweep_pivot: Vec         # lateral pivot tube of the pendulum (sweep.shaft), H - 0.03, z 1.63
    sweep_drive: Vec         # sweep drive (crank) shaft, H - 0.22, z 1.32 (no registry ID)
    sweep_crank_r: float     # crank radius 0.17
    sweep_arm_len: float     # pendulum arm length 1.19
    sweep_arm_home_deg: float  # arms 32 deg forward of vertical at home
    sweep_rail_z: float      # wagon guide rails in the side frames, z 0.60
    sweep_board_y: float     # board face at home (forward), H - 0.60
    sweep_board_h: float     # board height 0.13
    sweep_travel: float      # arm-end travel; long enough for the board to clear the deck (scout 1.1-1.45 m)
    sweep_up_deg: float      # board swings forward and up ~75 deg about the wagon's front top roller
    # -- distributor, shark, elevator ---------------------------------------------------------------
    dist_y0: float           # distributor frame front, H - 0.80
    dist_y1: float           # rear, H + 1.20
    dist_rear_shaft_y: float  # H + 1.12
    dist_front_shaft_y: float  # H - 0.72
    shark_center: Vec        # (0, H + 1.49, ~distributor level)
    elevator_y0: float       # elevator front, H + 1.81
    elevator_y1: float       # elevator rear, H + 2.10
    elevator_half_x: float   # 0.34
    elevator_bottom_z: float  # stands on the pit floor
    elevator_top_z: float    # extended above the original 1.50 m envelope to keep the pickup fixed
    # -- pit, ball path -----------------------------------------------------------------------------
    band_y0: float           # transport band front roller, ~H + 0.90
    band_y1: float           # rear roller, ~H + 1.95
    band_z: float            # band top, ~-0.32
    cushion_y: float         # ball cushion, H + 1.63 (scout 1.70, moved so it can swing back clear of the elevator); >= 25 in from the lane end incl. tail plank (USBC p.44)
    accel_x: float           # centre of the paired doors, drums, track, capping and ball rack
    accel_y0: float          # front pulley; scout H - 0.59, behind the lane capping here
    accel_y1: float          # rear drum (motor), H + 1.11
    accel_z: float           # 0.03
    ball_door_y: float       # H + 1.48 (scout 1.55, moved with the cushion)
    transition_y: float      # front end of the transition track, H - 1.10, z -0.30
    # -- controls -----------------------------------------------------------------------------------
    nexgen_center: Vec       # front of the left (odd) pinsetter toward the ball-return side, H - 1.00
    nexgen_size: Vec         # 0.35 x 0.15 x 0.65 (PREINST p.26 side view, figure estimate)
    rear_box_center: Vec     # ball-return side of the elevator, H + 1.95, z 1.20
    photocell_z: float       # 25 mm above the capping (OSM p.3-32, printed)
    photocell_y: float       # on the kickbacks ahead of the head pin (assumption)
    junction_box: Vec        # ceiling box 30 in left of the ball-return centre line (PREINST p.26)
    safety_controller_center: Vec  # GS-X Safety Power Controller on the odd machine's outer side frame, facing the rear walkway (gameplay_assumption)
    safety_controller_size: Vec    # 0.28 x 0.14 x 0.50 (x, y, z): proportions of OM p.15 Figure 'Safety Power Controller' (no size printed: gameplay_assumption)
    photosensor_restart_center: Vec  # photosensor restart button under the rear control box (OM p.16 item 14: 'back of the odd lane pinsetter, under the Nexgen display'; inference that the display is the rear control box)
    # -- motors on the left drive frame (OSM p.1-33 Figure 1-29; p.2-25/2-26) --------------------------
    distributor_motor: Vec   # front left corner
    sweep_motor: Vec         # centre left
    table_motor: Vec         # rear left
    switch_cluster: Vec      # on the right end of the table shaft, inside the right frame (OSM p.2-4)

    @property
    def frame_x_c(self) -> float:
        """Centre line of the side frame tubes, |x| (on top of the kickbacks)."""
        return (self.frame_x_in + self.frame_x_out) / 2

    @property
    def pin_count_center(self) -> Vec:
        """Centre above the shark entry, with the arm high on the elevator bracket (OSM Fig 1-9)."""
        return (0.0, self.elevator_y0 - 0.085, self.shark_center[2] + 0.485)

    @property
    def table_center_y(self) -> float:
        return (self.table_y0 + self.table_y1) / 2

    @property
    def table_top_home_z(self) -> float:
        return self.table_home_z + self.table_frame_h

    @property
    def table_travel(self) -> float:
        return self.table_home_z - self.table_low_z

    # Kept for modules written against the first layout draft.
    @property
    def switch_cluster_center(self) -> Vec:
        return self.switch_cluster

    @property
    def motor_x(self) -> float:
        return self.table_motor[0]

    @property
    def motor_z(self) -> float:
        return self.table_motor[2]

    @property
    def table_motor_y(self) -> float:
        return self.table_motor[1]

    @staticmethod
    def from_dimensions(dims: dict[str, Any]) -> "Layout":
        f = lane_frame(dims)

        def v(key: str) -> float:
            return float(dims[key]["value"])

        H = f.headpin_y
        kb = f.kickback_half_spacing
        pair_axis = v("lane.partner_spacing") / 2
        home = 0.44
        # Table bottom to the top of the swing shaft supports. Figure estimates: 0.23 (OSM p.5-27 Figure 5-31,
        # scaled by its printed 140 mm arrow) to 0.27-0.28 (OSM p.1-17 Figure 1-12, p.1-18 Figure 1-14, scaled by
        # the drawn pin). The frame is a shallow tray and a plumb pin hangs through its floor (PARTS p.3F; OSM
        # p.1-24 Figure 1-21), so the supports need not be a pin tall. With the printed 140 mm this puts the
        # distributor frame bottom at 0.835, against 0.86 scaled from the OSM Safety p.8 side view.
        frame_h = 0.255
        dist_z = home + frame_h + v("pinsetter.table_raised_to_distributor")
        belt_top = dist_z + DIST_SHAFT_DZ + DIST_PULLEY_R + DIST_BELT_D
        tail = v("lane.tail_plank_thickness")
        # scout H + 1.70, moved 0.07 forward (with the ball door) so the cushion can swing back clear of the elevator
        cushion = max(H + 1.63, f.pit_edge_y + tail + v("lane.pit_to_cushion_min"))
        return Layout(
            f=f, H=H,
            frame_x_in=kb,
            frame_x_out=kb + v("lane.kickback_thickness"),
            frame_base_z=v("lane.kickback_height"),
            frame_top_z=1.52,
            y_front=H - 0.95,
            y_rear=H + 1.78,
            table_y0=H - 0.16,
            table_y1=f.spot(7)[1] + 0.16,
            table_half_x=1.5 * f.spot_spacing + 0.13,
            table_low_z=v("pinsetter.table_lowest_height"),
            table_home_z=home,
            table_frame_h=frame_h,
            distributor_z=dist_z,
            table_shaft_y=H + 0.15,
            table_shaft_z=1.45,
            tower_x=0.70,
            tower_y=H + 0.45,
            crank_arm=v("pinsetter.table_crank_arm_length"),
            sweep_pivot=(0.0, H - 0.03, 1.63),
            sweep_drive=(0.0, H - 0.22, 1.32),
            sweep_crank_r=0.17,
            sweep_arm_len=1.19,
            sweep_arm_home_deg=32.0,
            sweep_rail_z=0.60,
            sweep_board_y=H - 0.60,
            sweep_board_h=0.13,
            sweep_travel=1.52,  # the board face must pass the pit edge (H + 0.87); scout range 1.1-1.45
            sweep_up_deg=75.0,
            dist_y0=H - 0.80,
            dist_y1=H + 1.20,
            dist_rear_shaft_y=H + 1.12,
            dist_front_shaft_y=H - 0.72,
            shark_center=(0.0, H + 1.49, belt_top + SHARK_BELT_DROP),
            elevator_y0=H + 1.81,
            elevator_y1=H + 2.10,
            elevator_half_x=0.34,
            elevator_bottom_z=-v("lane.floor_to_lane_surface") + 0.01,
            elevator_top_z=1.50 + ELEVATOR_EXTENSION,
            band_y0=H + 0.90,
            band_y1=H + 1.95,
            band_z=-0.32,
            cushion_y=cushion,
            accel_x=pair_axis,
            accel_y0=H - 0.13,  # scout H-0.59, moved behind the capping end (H-0.38) and the photocell so the yoke clears them
            accel_y1=H + 1.11,
            accel_z=0.03,
            ball_door_y=H + 1.48,  # scout H + 1.55; moved with the cushion (its face sits ~5 mm ahead of the door ring)
            transition_y=H - 1.10,
            nexgen_center=(0.25, H - 1.02, 1.00),  # scout z 1.00: clear of the raised sweep board
            nexgen_size=(0.35, 0.15, 0.65),
            rear_box_center=(0.42, H + 1.95, 1.20),
            photocell_z=v("lane.capping_top_height") + v("pinsetter.photocell_above_capping"),
            photocell_y=f.deck_start_y + 0.08,
            junction_box=(pair_axis - v("pinsetter.junction_box_left_of_ball_return"), H - 1.40, 4.45 - 0.03),  # underside of CenterBuilding ceiling
            # Set the cabinet centreline just inside the outer face of the side post.
            # The two standoffs keep the case clear of the drive and leave both red deflectors,
            # the ball-return ladder and the rear stop switches clear from the grating.
            safety_controller_center=(-0.795, H + 1.925, 1.00),
            safety_controller_size=(0.28, 0.14, 0.50),
            photosensor_restart_center=(0.42, H + 1.95, 1.025),
            distributor_motor=(-0.65, H - 0.80, 1.15),
            sweep_motor=(-0.66, H + 0.14, 1.60),
            table_motor=(-0.62, H + 0.50, 1.62),
            switch_cluster=(0.65, H + 0.15, 1.45),
        )

    def record_dimensions(self, b: Any) -> None:
        for key in DIMENSION_KEYS:
            b.use_dimension(key)
