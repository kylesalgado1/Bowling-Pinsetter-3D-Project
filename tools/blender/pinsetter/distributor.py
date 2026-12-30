"""The dual feed distributor.

The distributor moves pins from the elevator to the ten pin stations above the setting table: a
shark assembly, four pin feed lanes, two crossover lanes, 10 pin stations and the right/left
overflow chutes (OSM p.1-13, Figure 1-8). Each lane is a pair of 12 mm green round belts (OSM
p.8-7); a pin travels along its lane until an empty station's ejector flap pushes it off the belts
onto the station's retaining bow (OSM p.1-15, Figure 1-10). Pins that find no empty station fall
through an overflow chute at the end of each outside lane back to the transport band (OSM p.1-16).
The 1/2 hp distributor motor (front left of the drive frame) drives the front distributor shaft
through a double pulley system (OSM p.1-32, Figure 1-29); the rear distributor shaft drives the
transport band through the transport drive (OSM p.5-7) and turns the elevator (GS-TS p.6-12, EJ).

Front section (OSM p.1-13 Figure 1-8; PARTS p.3J with its inset FRONT DISTRIBUTOR SECTION, p.11J). The
two inner lanes end at the middle shaft, short of the front distributor shaft. From there a crossover
lane, its own pair of 790 mm round belts (OSM p.8-7 Figure 8-4) on two pulley pairs on angled shafts,
carries the pin forward and outward to the front end of the outer lane, which takes it back toward
the overflow chute. Sheet-metal walls on both sides of each crossover form a V in plan; the long
distributor rails stand along the outside of the outer lanes and close the front corners. The middle
shaft (``distributor.middle_shaft``, five pulleys) and the four crossover pulley shafts
(``distributor.crossover_shaft.01`` to ``.04``, two pulleys each) are objects of their own, each turning
about its own axis; their bearings and carrier plates are static in ``distributor.assembly``.
Crossover shaft numbering: the left side (7 pin side) first, and on each side the shaft next to the
middle shaft first: .01 left inner end, .02 left outer end, .03 right inner end, .04 right outer end.
Senses: the middle shaft turns +X and each crossover shaft positive about its recorded axis vector, the
sense that the travel of its own belts implies (OSM p.1-13 Figure 1-8 arrows: inner lanes forward,
crossover lanes forward and outward). What drives them is TODO(UNVERIFIED): OSM p.8-7 Figure 8-4 draws
a 1.21 m belt from the front shaft toward the middle shaft (not modelled; the senses it would give do not
agree with the lanes' arrows), and PARTS p.11J draws a spur gear train from the middle shaft line to a
pulley shaft (index 14) that the p.3J inset puts at the slanted crossover pulleys, although spur gears turn
on parallel axes. Like the front shaft they get pivot records and no action: Track 3 turns them with the
belt scroll.

Pin stations (OSM p.1-15 Figure 1-10; PARTS p.8J/9J Universal Pin Station Assembly; OSM p.5-21 Figures
5-23, 5-24). ``distributor.pin_station`` is an empty that groups the ten stations. Each
``distributor.pin_station.NN`` is a static housing bolted to hangers under two station bars of the frame,
with three moving children, each on its own hinge: ``distributor.retaining_bow.NN`` (on the square
spindle, along the lane), ``distributor.ejector_flap.NN`` (on a cross shaft, reaching up between the two
round belts of the station's lane) and ``table.pin_release_lever.NN`` (on a cross pin, its foot beside the
pin holder's gripper). OSM p.1-15 states that the bow going down lowers the flap; the linkage between
them (bevel gear, bevel wheel with cam, ejector actuating lever and tension spring) is a reading of the
PARTS p.8J part names and the p.9J exploded view, and is static housing geometry; the flap's pivot names
the bow as its driver (``driven_by``, ``driver_map``). Three styles (OSM p.1-15): left-hand 2, 3, 4, 9 (and
8, PARTS p.8J), right-hand 1, 5, 6, short retaining bow flap 7 and 10. Which side the left-hand style is
mounted on and the feeding lane of each station are a reading of OSM p.1-13 Figure 1-8 (``STATION_HAND``,
``STATION_FEED``); station 4, which the figure does not outline, is built left-hand as the lists say.

Rest pose (gameplay_assumption): every station empty, so bow up, ejector flap up between the belts and
release lever down. The model holds no pins, and the documents leave a station's state at home open: the
open grippers push the release levers as the table is lifted to its raised position (OSM p.4-9, step 9),
and the retaining bows may still rest on pins loaded in the holders, with the ejector flaps down, until the
table drops a little past switch A (OSM p.3-25, Coast Past A), so at home a station can be empty, hold a
waiting pin, or rest its bow on a loaded pin.
Actions: ``receive_pin`` (bow and flap: a pin's weight forces the bow down, which lowers the flap),
``release_pin`` (bow and flap: the bow pivots down onto the pin it released, which now lies in the pin
holder, stays there until the table has lowered and returns; the flap comes back up with it) and the
release lever's ``push_up`` (GS-TS p.6-8 cause 5), which plays with ``release_pin`` on the same frames.
The bow's pivot range runs to 70 degrees for "fully downward" (no angle is printed: gameplay_assumption),
which the bow can reach only while the pin holder below is empty; with a pin in
the holder it stops at ``loaded_pin_contact_deg`` (pivot record), computed from the pin contour and
table.py, because the bow's spindle is 42 mm off the station's centre line and its arms cross over the
lying pin.

Departures from the figures (each also in the object's note): the housings hang 33 mm above the closed
grippers at home where OSM Figure 5-24 draws about 65 mm, because this frame bottom is only 68 mm above
them; the ejector flap is a 20 mm blade on a post 0.1 m above the housing where Figure 1-10 draws a broad
plate hinged on the housing's top edge, because the belt tops of this model's lanes are 0.18 m above the
housings and their belts 50 mm apart, so it cannot push a pin sideways onto the bow (TODO(UNVERIFIED));
with this model's symmetric lanes the feeding lane of stations 3, 9 and 10 lies on the side away from the
mounting side, where Figure 1-8 draws it on the mounting side, and so does that of station 4, which the
figure does not outline. No waiting-pin pose exists in this layout:
a pin lying on a bow at the holding angle would pass through the station bars, the housing's top and the
pin slider, at stations 2, 3, 7, 8, 9 and 10 through the belts' return runs as well, and at 7, 8, 9 and 10
through the belts' pulleys on the rear shaft (open issue: lane layout and stack-up, assets/README.md).

Hierarchy. ``distributor.assembly`` is a static frame mesh hung from the pinsetter side frames.
Every other component is its direct child, except the stations and ``distributor.pin_slider`` (children
of ``distributor.pin_station``) and each station's bow, flap and release lever. Rotary parts hold only
what turns with them: ``rear_shaft`` carries its pulleys and gear, ``pulley`` is the front distributor
shaft line (shaft, round-belt pulleys and the V-belt double pulley, which have no IDs of their own),
the gears are separate objects on the same axes. Bearings, brackets, rails and plates are in the static
assembly (or the motor).

Heights. The scout figures (OSM Safety p.8 side view) put the distributor frame bottom at z 0.86;
this layout puts it at ``L.distributor_z`` (swing shaft support tops at home + 140 mm, OSM p.5-27: 0.835). Distributor-level
heights are therefore taken relative to ``L.distributor_z``; the offsets are figure estimates or
gameplay assumptions, as commented. Of the shafts only the rear distributor shaft turns in an animation
(``MOTIONS``); the other shafts, belts and loops get pivot records only. The stations' bows, flaps and
release levers have actions for the motions OSM p.1-15 and GS-TS p.6-8 describe.
"""

from __future__ import annotations

import math
from dataclasses import dataclass
from typing import Callable, Sequence

import bmesh
from mathutils import Matrix

from bslib import registry as reg
from bslib.build import Geo
from pinsetter.common import BAND_PULLEY_X, MOTIONS, OSM, PARTS, SCROLL_PITCH, Ctx, Vec, doc, motor_geo, motor_grille, pivot, pulley_geo, ref
from pinsetter.layout import (DIST_BELT_D as BELT_D, DIST_PULLEY_R as PULLEY_R, DIST_REAR_GEAR_R,
                               DIST_SHAFT_DZ as SHAFT_DZ, SHARK_HALF_X)
from pinsetter.table import GRIPPER_Y, HOLDER_FRONT, HOLDER_HEAD, SHAFT_OFFSET, SHAFT_Z

Plan = tuple[float, float]  # a point or direction in plan (x, y)

# -- sizes (metres) -------------------------------------------------------------------------------
TBAND_PULLEY_R = 0.081  # 162 mm round belt pulley for 15 mm polycord (PARTS 24J index 22, printed)
TBAND_BELT_D = 0.015    # transport band drive belt: 12 or 15 mm (OSM p.5-7); the 15 mm option is used
SHAFT_R = 0.0125        # 25 mm distributor shafts (gameplay_assumption, from the 25 mm collar/retaining ring, PARTS 2J)
# -- layout (figure estimates relative to L.distributor_z unless noted) ---------------------------
SIDE_X = 0.58           # side members' centre line. Figure estimate width ~1.05 m, widened to clear
                        # the table's swing shaft supports and TS1 lever -- gameplay_assumption
SIDE_W = 0.03           # side member section (gameplay_assumption)
CHORD_H = 0.03          # chord depth (gameplay_assumption)
STATION_DROP = 0.035    # pin station housings hang this far below the frame bottom: 33 mm above the closed
                        # grippers at home. OSM p.5-21 Figure 5-24 draws about 65 mm there (figure estimate); this
                        # frame bottom is only 68 mm above the grippers and the lanes run over four stations, so the
                        # housing cannot sit higher -- gameplay_assumption
STATION_Y0 = -0.10      # station runs from spot - 0.10 ... (over the horizontal pin holder: base to the front, head to
                        # the rear, swing shaft at spot + 0.07, table.py)
STATION_Y1 = 0.28       # ... to spot + 0.28: about the pin holder's length, as OSM p.5-21 Figure 5-24 draws it
                        # (figure estimate)
LANE_X = (0.14, 0.41)   # inner and outer lane centre lines (figure estimate, Safety p.8 plan, scout)
BELT_GAP = 0.05         # the two round belts of one lane (gameplay_assumption)
INNER_LOOP_M = 3.66     # four inner cords, OSM p.8-7 Figure 8-4
RAIL_HALF_W = 0.0105    # half width of a belt rail (gameplay_assumption): 29 mm stay clear between a lane's two rails
# -- pin stations ---------------------------------------------------------------------------------
# OSM p.1-15 Figure 1-10 (perspective), p.5-21 Figures 5-23 and 5-24 (side views) and PARTS p.9J (exploded view)
# print no sizes except the 7 mm lever clearance. Station coordinates: u across the station from its centre line
# (the pin holder's) toward its mounting side, v from the pin spot toward the rear, dz up from the frame bottom.
# Every size below is fitted to the pin holder under the station (table.py) and to this model's lanes: a
# gameplay_assumption unless its comment says otherwise.
# Mounting side: +1 toward +X (the 10 pin side), -1 toward -X. OSM p.1-15 prints the styles: left-hand for pins 2, 3,
# 4 and 9, right-hand for 1, 5 and 6; PARTS p.8J puts 8 in the left-hand group (index 3: pin nos. 2, 3, 4, 8 and 9).
# OSM p.1-13 Figure 1-8 draws the outlines of stations 2, 3, 7, 8, 9 and 10 hanging from the 7 pin side edge of a lane
# (the lane on their +X side), so the left-hand style is built with its mounting side toward +X and the right-hand
# style as its mirror image, toward -X. That is a gameplay_assumption: the figure prints the numbers 1, 4, 5 and 6 next
# to the lane on their -X side, but draws no outline for 4 and 5 and only partial outlines near 1 and 6, which hang
# the same way as the others. Station 4 is built left-hand because both printed lists put it with 2, 3 and 9.
STATION_HAND = {1: -1, 2: 1, 3: 1, 4: 1, 5: -1, 6: -1, 7: 1, 8: 1, 9: 1, 10: 1}
# The lane each station's ejector flap stands in, as (side, LANE_X index), read off Figure 1-8 (where each number is
# printed): the left inner lane feeds 1, 2, 5, 8, the right inner lane 3, 6, 9, the left outer lane 4, 7, the right
# outer lane 10.
STATION_FEED = {1: (-1, 0), 2: (-1, 0), 5: (-1, 0), 8: (-1, 0), 3: (1, 0), 6: (1, 0), 9: (1, 0),
                4: (-1, 1), 7: (-1, 1), 10: (1, 1)}
SHORT_BOW_FLAP = (7, 10)  # "Short retaining bow flap - pins 7 and 10" (OSM p.1-15, printed)
ST_WALL_U = 0.058       # inner face of the housing's back wall, which carries the two slotted end plates
ST_WALL_T = 0.004       # wall thickness
ST_FAR_U = -0.056       # the housing's open side, where the retaining bow swings
ST_BRIDGE_H = 0.008     # depth of the cross bridges under the station bars
ST_BOLT_V = -0.04       # front pair of mounting slots. The rear pair is one pin row pitch behind it, so that one
                        # station bar carries the rear of one row and the front of the next; Figure 5-24 draws the
                        # pairs 0.69 station lengths apart (0.26 m of this 0.38 m station): figure estimate
SPINDLE_U = 0.042       # the square spindle (PARTS p.9J index 19), the retaining bow's hinge, runs along the station
SPINDLE_DZ = -0.017
SPINDLE_W = 0.008       # across flats
SPINDLE_V = (-0.088, 0.252)
BEVEL_V = 0.171         # the spindle's bevel gear (PARTS p.9J index 20, Bevel Gear Shaft)
CAM_U = 0.027           # the bevel wheel with the cam (PARTS p.9J index 12/13, Cam Assembly) on its cross shaft
BOW_REACH = 0.087       # spindle axis to the bow's outer bar: the bar is 0.045 beyond the pin holder's centre line
BOW_V = (-0.05, 0.15)   # the bow's two arms (Figure 1-10 draws the bow about two thirds of the station long)
BOW_HOLD_DEG = 8.0      # a waiting pin's weight holds the bow this far down (OSM p.1-15 gives no angle)
BOW_RELEASE_DEG = 70.0  # "fully downward" (OSM p.1-15 gives no angle): the pivot's limit, reachable only while the pin
                        # holder below is empty. With a pin in the holder the bow comes to rest on it (OSM p.3-25) at
                        # the contact angle that build() derives from the pin contour and table.py (_bow_contact_deg)
CONTACT_STEP_DEG = 0.05  # step of that search
CONTACT_CLEAR = 0.001    # the bow is keyed this far clear of the pin's USBC contour (pin.glb's smoothed contour may
                         # bulge a fraction of a millimetre past the straight lines between the contour rows)
GRIPPER_X = 0.052       # the pin holder's gripper shafts from its centre line (table.py literal)
GRIPPER_R = 0.006       # gripper shaft radius (table.py literal)
GRIPPER_TOP = 0.095     # top of a closed gripper above the swing shaft axis (table.py literals 0.057 + 0.076 / 2)
LEVER_GAP = 0.007       # clearance between the release lever's bottom leg and the closed gripper with the table
                        # at its highest point: 7 mm +- 2 mm (OSM p.5-21 and Figure 5-24, printed; not in
                        # dimensions.json)
LEVER_OVERLAP = 0.015   # the leg's foot hangs this far below the closed gripper's top (Figure 5-24: figure estimate)
LEVER_BUTTON = (0.014, 0.045)  # the release button, along the lane and tall (Figure 5-24: figure estimate)
LEVER_T = 0.008         # lever and button thickness across the station
LEVER_REACH = 0.10      # pivot pin to the button, along the lane (Figure 5-24 draws the lever leaving the station
                        # about 0.09 m in front of the button: figure estimate)
LEVER_TAIL = 0.05       # the lever's short end in front of its pivot (PARTS p.9J index 11 pivots at about a third)
LEVER_PIVOT_DZ = -0.029
LEVER_FOOT_V = SHAFT_OFFSET + GRIPPER_Y + GRIPPER_R + LEVER_GAP + LEVER_BUTTON[0] / 2  # button centre, behind the gripper
LEVER_PIVOT_V = LEVER_FOOT_V - LEVER_REACH
LEVER_PUSH_DEG = 9.0    # lifts the foot 16 mm, to the closed gripper's top: the most an open gripper under the
                        # foot can push it (follows from LEVER_OVERLAP; the documents give no angle)
FLAP_HINGE_V = 0.185    # the ejector flap's cross shaft, at the station's rear part (Figure 1-10 draws it at the
                        # release button's end of the housing)
FLAP_HINGE_DZ = 0.095   # ... between the belts' return runs and top runs. Figure 1-10 draws the hinge on the
                        # housing's top edge and the flap beside the housing; this model's belt tops are 0.18 m above
                        # the housings, so a post lifts the hinge to the lane
FLAP_LEN = 0.18         # hinge to the flap's nose
FLAP_W = 0.020          # the flap's width: 4.5 mm clear of each belt rail (Figure 1-10 draws a broad plate)
FLAP_T = 0.008          # blade thickness
FLAP_NOSE_R = 0.006     # rounded nose
FLAP_SHAFT_R = 0.004
FLAP_UP = 0.03          # at rest the nose stands this far above the belts' top ("sticking up between the two
                        # round belts", OSM p.1-15; no height given)
FLAP_LOWER_DEG = 17.0   # lowered, the nose is under the belts' top runs (4 mm below their under side)
POST_U = 0.062          # the hinge post stands on the back wall, or on the far end of the cam bridge where a belt's
                        # return run passes over the back wall (station 7)
POST_W = 0.010
EJ_LEVER_H = 0.045      # the ejector actuating lever (PARTS p.8J index 1) stands this high on the cam bridge behind the
                        # hinge post; the ejector tension spring (index 14) runs from its top to the flap's bearing
HANGER_T = 0.003        # station hanger plate under a station bar, outside the station's tab (gameplay_assumption)
RELEASE_HOLD_FRAME = 5  # release_pin reaches the holding pose at this frame: every action starts at the rest pose
# release_pin, after the holding pose (frame numbers are a gameplay_assumption): the release lever is pushed up by
# RELEASE_PUSH_FRAME (push_up keys it up at frame 6), the bow is down on the loaded pin from RELEASE_DOWN_FRAME to
# RELEASE_CLEAR_FRAME, when the table has lowered (OSM p.3-25), back at the holding angle at RELEASE_FLAP_FRAME and up
# at RELEASE_END_FRAME. The ejector flap stays lowered until the bow is back at the holding angle and then rises with
# it, the coupling receive_pin shows (flap angle proportional to the bow's between 0 and BOW_HOLD_DEG).
RELEASE_PUSH_FRAME, RELEASE_DOWN_FRAME, RELEASE_CLEAR_FRAME = 7, 13, 27
RELEASE_FLAP_FRAME, RELEASE_END_FRAME = 33, 37
# Front section. Fractions of D, the front-to-rear shaft spacing (1.84 m here), are read off the plan OSM p.1-13
# Figure 1-8, which is drawn close to scale (its pulley symbols measure 0.072 D, 132 mm): figure estimates.
MID_SHAFT_DY = 0.45     # middle shaft behind the front shaft: 0.23 D drawn (0.43 m), plus 0.02 m so that the
                        # crossover pulleys clear the front shaft -- figure estimate
MID_PULLEY_X = 0.05     # the middle shaft's single pulley, toward the 10 pin side (0.03 D drawn) -- figure estimate
XOVER_ANGLE = 32.0      # crossover lane to the lane direction, degrees (31 to 35 drawn) -- figure estimate
XOVER_C = 0.188         # crossover pulley centre distance: a 790 mm belt (OSM p.8-7 Figure 8-4, printed) around two
                        # 132 mm pulleys. Derived, and it rests on both pairs being 132 mm, which is printed for one
                        # pair only (see build); Figure 1-8 draws about 0.11 D, 0.21 m
# The crossover belts' centre line and its inner pulley pair, in the diagonal coordinates of ``diag`` (build):
# T1 along the diagonal from the inner lane's centre at the middle shaft, Q0 across it (negative: toward the front
# and the machine centre). Chosen so that the 132 mm pulleys pass just ahead of the middle shaft's pulleys and
# just inboard of the outer lane's, which puts them about 0.05 m further forward than drawn -- gameplay_assumption
XOVER_T1 = 0.176
XOVER_Q0 = -0.048
XOVER_SHAFT_R = 0.010   # crossover pulley shafts (diameter is a gameplay_assumption)
GUIDE_DX = 0.07         # guide plates stand this far from an inner lane's centre line: a pin's belly radius plus
                        # about 1 cm (gameplay_assumption; Figure 1-8 draws 0.03 D, 0.06 m)
RAIL_DX = 0.075         # long distributor rails (outside) and guides (inside) from an outer lane's centre line
                        # (gameplay_assumption, as GUIDE_DX)
FRONT_DY = 0.095        # the long rails' front return, ahead of the front shaft: just clear of the outer lanes' front
                        # pulleys (Figure 1-8 draws the frame's front bar 0.05 to 0.07 D ahead of the shaft, the return
                        # just behind it). The model frame's front member is only 0.04 m ahead of the shaft (layout.py),
                        # so the return stands 0.055 m ahead of it -- gameplay_assumption
LONG_RAIL_DY = (0.58, 0.106)  # rear ends of the L.H. and R.H. long rails, ahead of the rear shaft. Figure 1-8 draws the
                        # L.H. one starting at the 7 pin station's front end, 0.31 D ahead of the shaft (PARTS p.3J draws
                        # item 70 ending where the wall of a Distributor Station, item 63, begins), and the R.H. one
                        # 0.07 D ahead of it, here just clear of the rear pulleys -- figure estimates
WALL_T = 0.003          # sheet thickness of rails and plates (gameplay_assumption)
WALL_DZ = 0.10          # top of rails and upper plates above the belt plane (PARTS p.3J draws the long rail about
                        # 0.08 m and the crossover walls about 0.12 m tall above the lanes, scaled by the drawn frame
                        # width) -- figure estimate
STRIP_DZ = 0.05         # top of the front rails above the belt plane (PARTS p.3J: low strips with a bent top lip)
                        # -- figure estimate
REAR_SHAFT_X = (-0.715, 0.615)  # 1.33 m rear shaft, transport-drive end on the left (figure estimate)
TBAND_X = -0.69         # 162 mm transport drive pulley on the rear shaft's left end (figure estimate)
TDRIVE_DY = 0.20        # transport band drive assembly: 0.20 behind (its V-belt hangs behind the pit curtain) and ...
TDRIVE_Z = 0.60         # ... at z 0.60 on the side frame's base rail (gameplay_assumption). The printed 1.54 m loop
                        # (OSM p.5-7) would put it ~0.54 m below the rear shaft, i.e. z ~0.40, below the base rail:
                        # the drawn loop is ~0.25 m short. Open issue (assets/README.md).
# Scroll directions (Track 3 scrolls the loop materials; U increases along the travel).
# OSM p.1-13 Figure 1-8 prints arrows: the two inner lanes run from the shark forward to the middle shaft,
# the crossover lanes run forward and outward, and the two outer lanes run back toward the overflow chutes.
LANE_TRAVEL_SOURCE = doc(OSM, "1-13", "Section 1 Operations, Distributor, Figure 1-8 (direction arrows)")
# The round belt to the transport band drive assembly follows the rear distributor shaft, taken to turn +X
# (distributor.rear_shaft). The band's top run moves rearward (OSM p.1-7), which needs the band's rear roller
# to turn -X: somewhere between the rear shaft and the roller the direction reverses. OSM p.5-7 Figure 5-5
# does not show where (a crossed belt or otherwise). TODO(UNVERIFIED): the sense of this belt.
TDRIVE_REVERSE = False
TDRIVE_TRAVEL = "follows the rear distributor shaft, taken to turn +X (top toward the front)"
TDRIVE_TRAVEL_SOURCE = "gameplay_assumption"
VPULLEY_R = 0.045       # drive assembly V-pulley radius, matches ball_return.py VPULLEY_R (gameplay_assumption)
CHUTE_X = 0.42          # overflow chutes at x +-0.42, y ~H + 1.40 (figure estimate, scout +-0.39)
SOCK_BOTTOM_Z = 0.06    # sock mouth above the lane: balls on the band pass under it (gameplay_assumption)
# motor drive (L.distributor_motor is the motor centre; the drive layout around it is a gameplay_assumption)
MOTOR_R, MOTOR_LEN = 0.065, 0.12
MOTOR_PULLEY_X = -0.54  # motor V-pulley plane (shaft points inboard)
IDLER_X = -0.525        # idler double pulley ("Front Pulley and V-Belt Tensioner") on the drive frame
IDLER_DY, IDLER_Z = 0.04, 1.40
FRONT_VPULLEY_X = -0.512  # double pulley on the front distributor shaft (PARTS 2J index 9)


def _bb(g: Geo, a: Vec, b: Vec) -> None:
    """``box_between`` with the corners in any order."""
    g.box_between(tuple(min(a[i], b[i]) for i in range(3)), tuple(max(a[i], b[i]) for i in range(3)))


def _plank(g: Geo, a: Vec, b: Vec, half_w: Vec, half_t: Vec) -> None:
    """A plate from ``a`` to ``b`` (centre line), ``half_w`` and ``half_t`` the half width and half
    thickness vectors (perpendicular to a-b and to each other)."""
    def p(base: Vec, sw: float, st: float) -> Vec:
        return tuple(base[i] + sw * half_w[i] + st * half_t[i] for i in range(3))  # type: ignore[return-value]
    g.hexahedron([p(a, -1, -1), p(b, -1, -1), p(b, 1, -1), p(a, 1, -1),
                  p(a, -1, 1), p(b, -1, 1), p(b, 1, 1), p(a, 1, 1)])


def _wall(g: Geo, pts: Sequence[Plan], z0: float, z1: float, thickness: float = WALL_T) -> None:
    """A vertical sheet from z0 to z1 along the plan polyline ``pts``."""
    zc, hz = (z0 + z1) / 2, (z1 - z0) / 2
    for (ax, ay), (bx, by) in zip(pts, pts[1:]):
        n = math.hypot(bx - ax, by - ay)
        _plank(g, (ax, ay, zc), (bx, by, zc), (0.0, 0.0, hz),
               (-(by - ay) / n * thickness / 2, (bx - ax) / n * thickness / 2, 0.0))


def _hit(p: Plan, d: Plan, a: Plan, b: Plan) -> Plan:
    """Where the plan line through ``p`` along ``d`` meets the line a-b."""
    ex, ey = b[0] - a[0], b[1] - a[1]
    k = ((a[0] - p[0]) * ey - (a[1] - p[1]) * ex) / (d[0] * ey - d[1] * ex)
    return (p[0] + k * d[0], p[1] + k * d[1])


def _pulley(g: Geo, center: Vec, axis: Vec, radius: float, width: float) -> None:
    """``pulley_geo`` about any horizontal axis (a unit vector)."""
    g.cylinder(radius, width, axis, center, segments=32)
    for k in (-1.0, 1.0):
        g.cylinder(radius * 1.12, width * 0.15, axis,
                   (center[0] + k * axis[0] * width / 2, center[1] + k * axis[1] * width / 2, center[2]), segments=32)


def _slider_centre(x: float, spot_y: float, zf: float) -> Vec:
    """Centre of the pin slider in the station over the spot at (x, spot_y): under the station's slider mount, on
    its centre line (gameplay_assumption)."""
    return (x, spot_y + STATION_Y0 + 0.15, zf - 0.010)


def _turns_along(axis: Vec, travel: Plan) -> bool:
    """True if a right-handed turn about the horizontal ``axis`` moves the top of a pulley along ``travel``."""
    return axis[1] * travel[0] - axis[0] * travel[1] > 0.0


def _pin_radius(rows: Sequence[Sequence[float]], height: float, h: float) -> float:
    """Radius of a pin ``h`` above its base from the USBC contour (assets/dimensions.json profiles.pin_contour: rows of
    height above the base and diameter). Above the last row the last radius (the crown only narrows); 0 off the pin."""
    if h < 0.0 or h > height:
        return 0.0
    for (h0, d0), (h1, d1) in zip(rows, rows[1:]):
        if h0 <= h <= h1:
            return (d0 + (d1 - d0) * (h - h0) / (h1 - h0)) / 2
    return rows[-1][1] / 2


def _bow_pieces(short_flap: bool) -> list[tuple[float, float, float, float, float, float]]:
    """The retaining bow as _bow_geo builds it, as boxes (s0, s1, n0, n1, v0, v1) in the bow's own frame: ``s`` from
    the spindle axis toward the outer bar, ``n`` normal to the bow (up when the bow is up), ``v`` along the station.
    The spindle and its bevel gear are discs about the axis (s0 = s1 = n0 = n1 = 0 and n1 the radius, see _bow_gap)."""
    ht = 0.003
    mid = (BOW_V[0] + BOW_V[1]) / 2
    half, out = (0.015, 0.010) if short_flap else (0.045, 0.027)
    pieces = [(0.0, BOW_REACH, -ht, ht, v - 0.005, v + 0.005) for v in BOW_V]                        # arms
    pieces.append((BOW_REACH - 0.004, BOW_REACH + 0.004, -ht, ht, BOW_V[0] - 0.005, BOW_V[1] + 0.005))  # outer bar
    pieces.append((BOW_REACH + 0.004, BOW_REACH + 0.004 + out, -0.0015, 0.0015, mid - half, mid + half))  # its flap
    return pieces


def _bow_gap(pin_r_at: Callable[[float], float], axis_dz: float, deg: float, short_flap: bool) -> float:
    """Smallest clearance between the retaining bow, lowered ``deg`` from up, and a pin lying along the station on its
    centre line, its axis ``axis_dz`` above the frame bottom; ``pin_r_at(v)`` is the pin's radius at station ``v``
    (0 off the pin). Negative: they overlap. Station coordinates as _Station; the bow turns about the spindle axis."""
    t = math.radians(deg)
    pu, pz = -SPINDLE_U, axis_dz - SPINDLE_DZ                       # the pin axis from the spindle axis, across the station
    s_c = -(math.cos(t) * pu + math.sin(t) * pz)                    # ... in the bow's frame
    n_c = -math.sin(t) * pu + math.cos(t) * pz

    def r_over(v0: float, v1: float) -> float:
        k = max(2, int((v1 - v0) / 0.002) + 1)
        return max(pin_r_at(v0 + (v1 - v0) * i / (k - 1)) for i in range(k))

    gaps = [math.hypot(s_c, n_c) - SPINDLE_W / math.sqrt(2.0) - r_over(*SPINDLE_V),          # the spindle
            math.hypot(s_c, n_c) - 0.011 - r_over(BEVEL_V - 0.003, BEVEL_V + 0.003)]         # its bevel gear
    for s0, s1, n0, n1, v0, v1 in _bow_pieces(short_flap):
        r = r_over(v0, v1)
        if r > 0.0:
            gaps.append(math.hypot(max(s0 - s_c, 0.0, s_c - s1), max(n0 - n_c, 0.0, n_c - n1)) - r)
    return min(gaps)


def _bow_contact_deg(pin_r_at: Callable[[float], float], axis_dz: float, short_flap: bool) -> float:
    """The largest angle, in CONTACT_STEP_DEG steps, that the bow can be lowered from up and still stay CONTACT_CLEAR
    clear of the pin lying in the pin holder below (``axis_dz``, ``pin_r_at`` as _bow_gap)."""
    if _bow_gap(pin_r_at, axis_dz, 0.0, short_flap) <= CONTACT_CLEAR:
        raise ValueError("retaining bow: up, it already touches a pin lying in the pin holder")
    k = 0
    while _bow_gap(pin_r_at, axis_dz, (k + 1) * CONTACT_STEP_DEG, short_flap) > CONTACT_CLEAR:
        k += 1
        if k * CONTACT_STEP_DEG >= BOW_RELEASE_DEG:
            raise ValueError("retaining bow: does not meet a pin lying in the pin holder before it is fully down")
    return k * CONTACT_STEP_DEG


@dataclass(frozen=True)
class _Station:
    """Where one pin station stands. Station coordinates: ``u`` across it from its centre line toward its mounting
    side, ``v`` from the pin spot toward the rear, ``dz`` up from the frame bottom."""

    x: float      # centre line, the pin holder's
    y: float      # pin spot
    hand: float   # +1: mounting side toward +X, -1: toward -X (STATION_HAND)
    zf: float     # frame bottom

    def at(self, u: float, v: float, dz: float) -> Vec:
        return (self.x + self.hand * u, self.y + v, self.zf + dz)

    def box(self, g: Geo, u: tuple[float, float], v: tuple[float, float], dz: tuple[float, float]) -> None:
        _bb(g, self.at(u[0], v[0], dz[0]), self.at(u[1], v[1], dz[1]))


def _housing_geo(st: _Station, bolt_vs: Sequence[float], post_u: float) -> Geo:
    """The static housing of one station: back wall with the two slotted end plates and their hanger tabs, end
    walls, the bridges under the station bars, the slider mount, the bearings of the spindle, the release lever's
    pivot pin, the bevel wheel with the cam, the post that carries the ejector flap's hinge, and the ejector
    actuating lever with its tension spring (static: the frame's hanger plates are in ``_hanger_geo``)."""
    g = Geo()
    lo = -STATION_DROP
    w0, w1 = ST_WALL_U, ST_WALL_U + ST_WALL_T
    st.box(g, (w0, w1), (STATION_Y0, STATION_Y1), (lo, 0.0))                              # back wall
    for v0 in (STATION_Y0, STATION_Y1 - ST_WALL_T):                                        # end walls
        st.box(g, (ST_FAR_U, w0), (v0, v0 + ST_WALL_T), (lo, 0.0))
    for k in range(3):                                                                      # ribs at the front end
        st.box(g, (w1, w1 + 0.007), (STATION_Y0, STATION_Y0 + 0.028), (lo + 0.006 + 0.010 * k, lo + 0.009 + 0.010 * k))
    for bv in bolt_vs:
        st.box(g, (w1, w1 + 0.003), (bv - 0.025, bv + 0.025), (lo, 0.0))                   # slotted end plate
        # tab against the frame's hanger plate (_hanger_geo); the two bolts' nuts are on the hanger
        st.box(g, (w1 + 0.003, w1 + 0.006), (bv - 0.015, bv + 0.015), (lo + 0.004, 0.0))
        st.box(g, (ST_FAR_U, w0), (bv - 0.012, bv + 0.012), (-ST_BRIDGE_H, 0.0))           # bridge under the bar
    st.box(g, (-0.008, 0.008), (bolt_vs[0], FLAP_HINGE_V), (-0.004, 0.0))                  # slider mount
    for v in (SPINDLE_V[0] + 0.004, SPINDLE_V[1] - 0.004):                                  # spindle bearings
        g.ring(0.0062, 0.010, 0.006, "Y", st.at(SPINDLE_U, v, SPINDLE_DZ), segments=16)
        st.box(g, (SPINDLE_U + 0.009, w0), (v - 0.003, v + 0.003), (SPINDLE_DZ - 0.004, SPINDLE_DZ + 0.004))
    g.ring(0.0062, 0.009, 0.016, "Y", st.at(SPINDLE_U, SPINDLE_V[0] + 0.018, SPINDLE_DZ), segments=16)  # torsion spring
    pin_u0 = SPINDLE_U + SPINDLE_W / 2 + 0.001                                              # release lever pivot pin
    g.cylinder(0.003, w0 - pin_u0, "X", st.at((pin_u0 + w0) / 2, LEVER_PIVOT_V, LEVER_PIVOT_DZ), segments=12)
    # cam bridge with the bevel wheel and cam on their cross shaft, at right angles to the spindle's bevel gear
    st.box(g, (min(ST_FAR_U, post_u - POST_W / 2), w0), (FLAP_HINGE_V - 0.008, FLAP_HINGE_V + 0.008), (-ST_BRIDGE_H, 0.0))
    g.gear(0.011, 0.006, 14, "X", st.at(CAM_U, FLAP_HINGE_V, SPINDLE_DZ))
    g.cylinder(0.003, 0.026, "X", st.at(CAM_U - 0.010, FLAP_HINGE_V, SPINDLE_DZ), segments=12)
    st.box(g, (CAM_U - 0.009, CAM_U - 0.004), (FLAP_HINGE_V - 0.004, FLAP_HINGE_V + 0.011), (SPINDLE_DZ - 0.004, SPINDLE_DZ + 0.004))
    st.box(g, (CAM_U - 0.023, CAM_U - 0.017), (FLAP_HINGE_V - 0.004, FLAP_HINGE_V + 0.004), (SPINDLE_DZ - 0.005, -ST_BRIDGE_H))
    # hinge post and the bearing of the ejector flap's cross shaft
    st.box(g, (post_u - POST_W / 2, post_u + POST_W / 2), (FLAP_HINGE_V - 0.006, FLAP_HINGE_V + 0.006), (0.0, FLAP_HINGE_DZ - 0.008))
    g.ring(FLAP_SHAFT_R + 0.0008, 0.009, POST_W, "X", st.at(post_u, FLAP_HINGE_V, FLAP_HINGE_DZ), segments=16)
    # the ejector actuating lever on the cam bridge, against the post's rear face, and the ejector tension spring from its
    # top to the flap's bearing: static here (they move in the machine)
    st.box(g, (post_u - 0.0025, post_u + 0.0025), (FLAP_HINGE_V + 0.006, FLAP_HINGE_V + 0.012), (0.0, EJ_LEVER_H))
    z0, z1 = EJ_LEVER_H, FLAP_HINGE_DZ - 0.004
    g.cylinder(0.003, z1 - z0, "Z", st.at(post_u, FLAP_HINGE_V + 0.008, (z0 + z1) / 2), segments=12)
    return g


def _hanger_geo(g: Geo, st: _Station, bv: float) -> None:
    """A station hanger: a plate under the station bar at ``bv`` on the station's mounting side, outside the tab of its
    slotted end plate, with the nuts of the two mounting bolts on its outer face (gameplay_assumption)."""
    u0 = ST_WALL_U + ST_WALL_T + 0.006
    st.box(g, (u0, u0 + HANGER_T), (bv - 0.015, bv + 0.015), (-STATION_DROP + 0.004, 0.0))
    for dz in (-STATION_DROP + 0.011, -0.009):
        g.cylinder(0.0055, 0.003, "X", st.at(u0 + HANGER_T + 0.0015, bv, dz), segments=6)


def _bow_geo(st: _Station, short_flap: bool, gear: bool = True) -> Geo:
    """The retaining bow on its square spindle, up (station empty): spindle with its bevel gear, two arms, the outer
    bar and the triangular flap on it (_bow_pieces lists the same boxes). ``gear=False``: without the bevel gear, the
    bow's collision shape."""
    g = Geo()
    hw, ht = SPINDLE_W / 2, 0.003
    st.box(g, (SPINDLE_U - hw, SPINDLE_U + hw), SPINDLE_V, (SPINDLE_DZ - hw, SPINDLE_DZ + hw))
    if gear:
        g.gear(0.011, 0.006, 14, "Y", st.at(SPINDLE_U, BEVEL_V, SPINDLE_DZ))
    u_bar = SPINDLE_U - BOW_REACH
    for v in BOW_V:
        st.box(g, (u_bar, SPINDLE_U), (v - 0.005, v + 0.005), (SPINDLE_DZ - ht, SPINDLE_DZ + ht))
    st.box(g, (u_bar - 0.004, u_bar + 0.004), (BOW_V[0] - 0.005, BOW_V[1] + 0.005), (SPINDLE_DZ - ht, SPINDLE_DZ + ht))
    mid = (BOW_V[0] + BOW_V[1]) / 2
    half, out = (0.015, 0.010) if short_flap else (0.045, 0.027)
    plan = ((u_bar - 0.004, mid - half), (u_bar - 0.004, mid + half), (u_bar - 0.004 - out, mid))
    g.raw([st.at(u, v, SPINDLE_DZ + dz) for dz in (-0.0015, 0.0015) for u, v in plan],
          [(0, 2, 1), (3, 4, 5), (0, 1, 4, 3), (1, 2, 5, 4), (2, 0, 3, 5)])
    return g


def _lever_geo(st: _Station, grip_dz: float) -> Geo:
    """The pin release lever, down: boss on its pivot pin, short tail, the arm sloping down to the rear and the
    release button, whose foot hangs LEVER_OVERLAP below the closed gripper's top (``grip_dz``). Its collision shape is
    this mesh as a trimesh, so that the clearance under the arm to the gripper stays open."""
    g = Geo()
    u = (GRIPPER_X - LEVER_T / 2, GRIPPER_X + LEVER_T / 2)
    foot = grip_dz - LEVER_OVERLAP
    g.ring(0.0036, 0.007, LEVER_T, "X", st.at(GRIPPER_X, LEVER_PIVOT_V, LEVER_PIVOT_DZ), segments=16)
    st.box(g, u, (LEVER_PIVOT_V - LEVER_TAIL, LEVER_PIVOT_V - 0.006), (LEVER_PIVOT_DZ - 0.003, LEVER_PIVOT_DZ + 0.003))
    a = (LEVER_PIVOT_V + 0.006, LEVER_PIVOT_DZ - 0.001)       # arm centre line in (v, dz): boss ...
    e = (LEVER_FOOT_V, foot + LEVER_BUTTON[1] / 2)            # ... to the middle of the button
    n = math.hypot(e[0] - a[0], e[1] - a[1])
    _plank(g, st.at(GRIPPER_X, a[0], a[1]), st.at(GRIPPER_X, e[0], e[1]), (LEVER_T / 2, 0.0, 0.0),
           (0.0, -(e[1] - a[1]) / n * 0.004, (e[0] - a[0]) / n * 0.004))
    st.box(g, u, (LEVER_FOOT_V - LEVER_BUTTON[0] / 2, LEVER_FOOT_V + LEVER_BUTTON[0] / 2), (foot, foot + LEVER_BUTTON[1]))
    return g


def _flap_geo(st: _Station, lane_x: float, post_x: float, angle: float) -> Geo:
    """The ejector flap, up: its cross shaft from the hinge post to the lane's centre line, the hub and the blade,
    which rises forward at ``angle`` (radians) between the lane's two belts. Its collision shape is this mesh as a
    trimesh: the blade and the shaft each keep their own volume, clear of the belts and rails."""
    g = Geo()
    y, z = st.y + FLAP_HINGE_V, st.zf + FLAP_HINGE_DZ
    e = 1.0 if post_x > lane_x else -1.0
    g.rod((lane_x - e * (FLAP_W / 2 + 0.002), y, z), (post_x + e * (POST_W / 2 + 0.003), y, z), FLAP_SHAFT_R)
    g.cylinder(0.008, FLAP_W, "X", (lane_x, y, z), segments=16)
    tip = (lane_x, y - FLAP_LEN * math.cos(angle), z + FLAP_LEN * math.sin(angle))
    _plank(g, (lane_x, y, z), tip, (FLAP_W / 2, 0.0, 0.0),
           (0.0, math.sin(angle) * FLAP_T / 2, math.cos(angle) * FLAP_T / 2))
    g.cylinder(FLAP_NOSE_R, FLAP_W, "X", tip, segments=16)
    return g


def _diag_belt(g: Geo, c1: Vec, c2: Vec, radius: float, width: float, thickness: float, *,
               tiles: int | None = None, reverse: bool = False) -> None:
    """A closed belt around two pulleys whose (horizontal) axes are perpendicular to c1->c2 in plan.
    UVs as Geo.loop_belt: by default the top run's U increases from c2 to c1."""
    dx, dy = c2[0] - c1[0], c2[1] - c1[1]
    d = math.hypot(dx, dy)
    tmp = Geo().loop_belt((0.0, 0.0, 0.0), (0.0, d, c2[2] - c1[2]), radius, width, thickness, "X",
                          tiles=tiles, reverse=reverse)
    theta = math.atan2(-dx, dy)  # rotates +Y onto the c1->c2 direction
    bmesh.ops.rotate(tmp.bm, verts=tmp.bm.verts, cent=(0.0, 0.0, 0.0), matrix=Matrix.Rotation(theta, 3, "Z"))
    tmp.translate(c1)
    g.merge(tmp)


def build(ctx: Ctx) -> None:
    b, L, f = ctx.b, ctx.L, ctx.f
    M = MOTIONS

    def R(cid: str, page: str | None = None) -> dict[str, object]:
        return ref(ctx, cid, page)

    H = L.H
    zf = L.distributor_z                 # frame bottom
    zs = zf + SHAFT_DZ                    # front and rear shaft axes
    z_top = zs + PULLEY_R                 # belt top run (inner face)
    z_station = zf - STATION_DROP         # station underside
    yf, yr = L.dist_front_shaft_y, L.dist_rear_shaft_y
    ys0 = L.dist_y0 + 0.04                # side members start just behind the motor's footprint
    ys1 = L.dist_y1
    pin_r = b.dim("pin.max_diameter") / 2
    pins = range(1, 11)
    spots = {n: f.spot(n) for n in pins}
    rows_y = sorted({round(spots[n][1], 6) for n in pins})
    belt_xs = sorted(s * (lx + o * BELT_GAP / 2) for lx in LANE_X for s in (-1.0, 1.0) for o in (-1.0, 1.0))
    lane_mid = (LANE_X[0] + LANE_X[1]) / 2
    inner_xs = [bx for bx in belt_xs if abs(bx) < lane_mid]
    outer_xs = [bx for bx in belt_xs if abs(bx) > lane_mid]
    xo = SIDE_X + SIDE_W / 2              # outer face of the side members
    ym = yf + MID_SHAFT_DY                # middle shaft: the inner lanes' front end
    # Both inner pairs pass over the rear shaft and turn beside the fin
    # (OSM Figure 1-8). Subtract the two half wraps to get the straight runs.
    yi = ym + (INNER_LOOP_M - math.tau * PULLEY_R) * 0.5
    z_sill = z_top - 0.016                # top of the rail supports: rails and guide strips stand on them
    z_split = zs + 0.03                   # lower plates (shaft carriers) end here, below the pins' path
    z_wall = z_top + WALL_DZ              # top of the long rails and the upper plates
    # Station bars: cross members of the frame bottom that the pin stations hang from. OSM p.5-21 Figures 5-23 and
    # 5-24 draw each station bolted at both ends (four slots); what it is bolted to is not drawn. Here the rear
    # slots of one row and the front slots of the next share a bar (gameplay_assumption).
    row_pitch = rows_y[1] - rows_y[0]
    station_bar_ys = [rows_y[0] + ST_BOLT_V + k * row_pitch for k in range(len(rows_y) + 1)]
    # Rail supports. Figure 1-8 draws a cross member 0.06 D behind the middle shaft, where the front rails start
    # (figure estimate). The others stand over the station bars, where no ejector flap swings (gameplay_assumption).
    sup_ys = (ym + 0.13, *station_bar_ys)
    # side member posts (gameplay_assumption): clear of the motor, the first one behind the front shaft and its
    # bearing blocks, standing on the front hanger
    post_ys = (H - 0.67, H - 0.25, H + 0.20, H + 0.65, H + 0.90, ys1 - 0.015)
    d_shafts = yr - yf                    # D, the shaft spacing that Figure 1-8 fractions are scaled by
    xo_sin, xo_cos = math.sin(math.radians(XOVER_ANGLE)), math.cos(math.radians(XOVER_ANGLE))

    def diag(s: float, t: float, q: float) -> Plan:
        """Plan point of the crossover on side ``s``: ``t`` along the diagonal from the inner lane's centre at the
        middle shaft (forward and outward), ``q`` across it (positive toward the rear and the outside)."""
        return (s * (LANE_X[0] + t * xo_sin + q * xo_cos), ym - t * xo_cos + q * xo_sin)

    # -- distributor.assembly: the static frame ---------------------------------------------------
    fr = Geo()
    # A separate stub axle on each side leaves the space below the fin
    # open for the linkage and for the return flights of the shark belts.
    idlers = Geo()
    inboard = min(abs(x) for x in inner_xs) - 0.016
    for s in (-1.0, 1.0):
        fr.cylinder(0.008, SHARK_HALF_X - inboard, "X", (s * (SHARK_HALF_X + inboard) / 2, yi, zs))
        fr.cylinder(0.016, 0.012, "X", (s * SHARK_HALF_X, yi, zs))
    for bx in inner_xs:
        idlers.merge(pulley_geo((bx, yi, zs), PULLEY_R, 0.02))
    for s in (-1.0, 1.0):
        x0, x1 = s * SIDE_X - SIDE_W / 2, s * SIDE_X + SIDE_W / 2
        _bb(fr, (x0, ys0, zf), (x1, ys1, zf + CHORD_H))                          # bottom chord
        _bb(fr, (x0, ys0, z_top + 0.014), (x1, ys1, z_top + 0.014 + CHORD_H))    # top chord, above the belts
        for y in post_ys:
            _bb(fr, (x0, y - 0.015, zf), (x1, y + 0.015, z_top + 0.014 + CHORD_H))
        for y in sup_ys:  # a short upright under the top chord holds each rail support's end, unless a post does
            if all(abs(y - py) > 0.015 for py in post_ys):
                _bb(fr, (x0, y - 0.015, z_sill - 0.02), (x1, y + 0.015, z_top + 0.014))
        for y in (yf, yr):  # shaft bearing blocks on the inside faces
            _bb(fr, (s * (SIDE_X - 0.01) - 0.015, y - 0.02, zs - 0.025),
                           (s * (SIDE_X - 0.01) + 0.015, y + 0.02, zs + 0.025))
        # hangers onto the side frames' distributor rails (frame.py, top at L.distributor_z - 0.03)
        # the front pair sits over the sweep attenuator's holder and lever (sweep.py, the attenuator shaft at
        # H - 0.670, z 0.775), behind the sweep release's column (H - 0.815), about 0.1 m above the release solenoid
        # on the release's cheek (H - 0.637, z 0.695-0.719), and ahead of the sweep arms, which cross this height at
        # H - 0.62 in the rest pose and swing rearward from there
        for y, hw_ in ((H - 0.6525, 0.012), (H + 0.90, 0.02)):
            lo, hi = sorted((s * xo, s * (L.frame_x_c + 0.015)))
            fr.box_between((lo, y - hw_, zf - 0.03), (hi, y + hw_, zf))
            _bb(fr, (x0, y - hw_, zf - 0.03), (x1, y + hw_, zf))
    # bottom cross members: front, idler bracket, crossover plates, the station bars, rear
    bar_ys = [ys0 + 0.015, yf + 0.06, H - 0.55] + station_bar_ys + [ys1 - 0.015]
    for y in bar_ys:
        fr.box_between((-xo, y - 0.015, zf), (xo, y + 0.015, zf + 0.015))
    # Station hangers: each pin station's slotted end plates bolt to a plate welded under its two station bars
    for n in pins:
        st_n = _Station(spots[n][0], spots[n][1], float(STATION_HAND[n]), zf)
        row = rows_y.index(round(spots[n][1], 6))
        for bar_y in station_bar_ys[row:row + 2]:
            _hanger_geo(fr, st_n, bar_y - spots[n][1])
    # rail supports between the belt runs (inside every lane loop; the first is just behind the middle shaft);
    # their ends meet a post or a short upright of the side members (gameplay_assumption)
    for y in sup_ys:
        fr.box_between((-SIDE_X, y - 0.015, z_sill - 0.02), (SIDE_X, y + 0.015, z_sill))
    # idler gear bracket, rising from the cross member behind the front shaft
    fr.box_between((0.014, yf + 0.04, zf), (0.022, yf + 0.08, zs + 0.07))

    # -- front section (OSM p.1-13 Figure 1-8; PARTS p.3J and its inset, p.11J) -----------------------------
    # The middle shaft and the crossover pulley shafts are objects of their own (below); their bearings and the
    # plates that carry them are part of this static frame.
    guide_in, guide_out = LANE_X[0] - GUIDE_DX, LANE_X[0] + GUIDE_DX   # plates beside an inner lane
    edge_x, long_x = LANE_X[1] - RAIL_DX, LANE_X[1] + RAIL_DX          # guides beside an outer lane
    y_plate = sup_ys[0] - 0.015                                        # the plates' rear ends meet the first rail support
    xover: list[tuple[Vec, Vec]] = []  # crossover pulley pair centres, inner end then outer end
    xshafts: list[tuple[float, Plan, Plan, Plan]] = []  # crossover shafts: side, pulley pair centre, the two shaft ends
    for s in (-1.0, 1.0):
        # Walls on both sides of the crossover (Figure 1-8; PARTS p.3J). The inboard one starts beside the inner
        # lane at the middle shaft and runs out to the front corner: the 3J inset labels the pair flanking the
        # middle shaft L.H./R.H. Plate - upper and - lower (items 73/74, 77/78). The outboard one ends at the outer
        # lane's inboard edge; no item number is read for it. Each wall is built as a lower sheet that carries the
        # shafts and an upper sheet that guides the pins, split at z_split: a reading of "upper"/"lower", not a
        # catalogue fact (gameplay_assumption).
        i0, i1, i2 = (s * guide_in, y_plate), (s * guide_in, ym - 0.11), (s * edge_x, yf - FRONT_DY)
        q_out = XOVER_Q0 + GUIDE_DX + 0.008
        o0, o1 = (s * guide_out, y_plate), (s * guide_out, ym - 0.02)
        o2 = diag(s, (edge_x - LANE_X[0] - q_out * xo_cos) / xo_sin, q_out)
        # Crossover pulley pairs on angled shafts. One pair per side sits on the shaft the catalogue lists as
        # PARTS p.3J item 75 (its part number is the Clamped Pulley Shaft of p.10J item 14, which p.11J draws
        # gear-driven from the middle shaft's end with two item 12 pulleys, the 132 mm part of p.24J item 2); it is
        # taken to be the pair next to the middle shaft. The other pair's size is not printed (Figure 1-8 draws the
        # same symbol length): 132 mm there is a figure estimate.
        w: Plan = (s * xo_cos, xo_sin)   # shaft direction, toward the outside
        ci, co = diag(s, XOVER_T1, XOVER_Q0), diag(s, XOVER_T1 + XOVER_C, XOVER_Q0)
        xover.append(((ci[0], ci[1], zs), (co[0], co[1], zs)))
        end_out: Plan = o2
        for c in (ci, co):
            end_in, end_out = _hit(c, w, i1, i2), _hit(c, w, o1, o2)
            xshafts.append((s, c, end_in, end_out))
            for e in (end_in, end_out):  # bearing bosses on the lower plates
                fr.cylinder(0.018, 0.012, (w[0], w[1], 0.0), (e[0], e[1], zs), segments=16)
        # The outboard lower plate runs on past the upper one, under the pins' path, to carry the outer shaft.
        on = math.hypot(o2[0] - o1[0], o2[1] - o1[1])
        o3 = (end_out[0] + (o2[0] - o1[0]) / on * 0.025, end_out[1] + (o2[1] - o1[1]) / on * 0.025)
        _wall(fr, [o0, o1, o3], zf, z_split, WALL_T + 0.001)
        _wall(fr, [o0, o1, o2], z_split, z_wall)
        # The inboard lower plate has a slot where the front distributor shaft passes through it and ends on the
        # frame's front cross member; the upper plate runs on to the front corner.
        def on_i(y: float, along: float = 0.0) -> Plan:
            """The point of the diagonal i1-i2 at ``y``, moved ``along`` metres toward i2."""
            k = (i1[1] - y) / (i1[1] - i2[1]) + along / math.hypot(i2[0] - i1[0], i2[1] - i1[1])
            return (i1[0] + (i2[0] - i1[0]) * k, i1[1] + (i2[1] - i1[1]) * k)

        _wall(fr, [i0, i1, on_i(yf, -0.025)], zf, z_split, WALL_T + 0.001)
        _wall(fr, [on_i(yf, -0.025), on_i(yf, 0.025)], zf, zs - 0.02, WALL_T + 0.001)
        _wall(fr, [on_i(yf, 0.025), on_i(ys0)], zf, z_split, WALL_T + 0.001)
        _wall(fr, [i0, i1, i2], z_split, z_wall)
        for x in (s * guide_in, s * guide_out):  # middle shaft bearings in the lower plates
            fr.cylinder(0.02, 0.012, "X", (x, ym, zs), segments=16)
        # Long distributor rail (PARTS p.3J items 69 R.H. and 70 L.H.): a sheet wall along the outside of the outer
        # lane, returning across the lane's front end to the inboard crossover plate at the front corner. The L.H.
        # one is the shorter: behind it Figure 1-8 draws the 7 pin station (not modelled as a wall).
        y_rail = yr - LONG_RAIL_DY[0 if s < 0 else 1]
        _wall(fr, [(s * long_x, y_rail), (s * long_x, yf - FRONT_DY), i2], z_sill, z_wall)

    def strip(x: float, y0: float, y1: float, away: float) -> None:
        """A low guide strip beside a lane, its top lip bent ``away`` (+-1 along X) from the lane."""
        zt = z_top + STRIP_DZ
        _wall(fr, [(x, y0), (x, y1)], z_sill, zt)
        h = 0.707 * WALL_T / 2
        _plank(fr, (x + away * 0.004, y0, zt + 0.004), (x + away * 0.004, y1, zt + 0.004),
               (away * 0.005, 0.0, 0.005), (h, 0.0, -away * h))

    # Guide strips behind the front section, starting on the first rail support. OSM p.1-13 Figure 1-8 draws five
    # thin strips against lane edges, unlabelled; PARTS p.3J names three by leader (80, 81, 72). Which drawn strip a
    # name belongs to and every length are figure estimates: the rear ends are where Figure 1-8 draws them, as
    # fractions of D behind the middle shaft (the L.H. Front Rail ends on the third rail support, 0.28 D as
    # drawn). The lips' direction is a gameplay_assumption.
    strip(-edge_x, y_plate, sup_ys[2] + 0.015, 1.0)              # L.H. Front Rail (80): left outer lane, inboard edge
    strip(edge_x, y_plate, ym + 0.42 * d_shafts, -1.0)           # R.H. Front Rail (81): right outer lane, inboard edge
    strip(guide_in, y_plate, ym + 0.14 * d_shafts, -1.0)         # Rail - short (front) (72): right inner lane, inboard edge
    strip(guide_out, y_plate, ym + 0.32 * d_shafts, 1.0)         # no item number read: right inner lane, outboard edge
    strip(-guide_out, y_plate, ym + 0.16 * d_shafts, -1.0)       # no item number read: left inner lane, outboard edge
    asm = b.part("distributor.assembly", fr, (0.0, (ys0 + ys1) / 2, zf), ctx.obj("pinsetter.assembly"), "painted_steel",
                 collision="trimesh", source=doc(OSM, "1-13", "Section 1 Operations, Distributor, Figure 1-8"),
                 note="Static frame: side members, cross members, rail supports, shaft bearings and hangers onto the side "
                      "frames' distributor rails. Origin at the frame bottom (table top at home + 140 mm, OSM p.5-27). Frame "
                      "sizes and positions are figure estimates (OSM Safety p.8 Working Areas) or gameplay assumptions; the "
                      "width is set to clear table.spring. Station bars: five cross members of the frame bottom that the "
                      "pin stations hang from, the rear mounting slots of one pin row and the front slots of the next on "
                      "the same bar, with a hanger plate welded under the bar at each station end that the station's "
                      "slotted end plate is bolted to (nuts on its outer face). OSM p.5-21 Figures 5-23 and 5-24 draw "
                      "each station bolted at both ends and not what it is bolted to, so bars and hangers are a "
                      "gameplay_assumption. Rail supports between the belt runs: the "
                      "first where OSM p.1-13 Figure 1-8 draws a cross member behind the middle shaft (figure estimate), "
                      "the others over the station bars, clear of the ejector flaps (gameplay_assumption). Front section, "
                      "from OSM p.1-13 Figure 1-8 (plan) and PARTS p.3J "
                      "with its inset FRONT DISTRIBUTOR SECTION: (1) the bearings of the middle shaft "
                      "(distributor.middle_shaft, 3J item 76), which lies about a quarter of the "
                      "shaft spacing behind the front shaft, where the inner lanes end; (2) per side a crossover of two "
                      "pulley pairs on angled shafts (distributor.crossover_shaft.01 to .04, with their bearing bosses "
                      "here) at about 32 degrees to the lanes, between two sheet walls that form a V "
                      "in plan: the inboard wall runs from the middle shaft to the front corner (the 3J inset labels the "
                      "pair flanking the middle shaft L.H./R.H. Plate - upper and - lower, items 73/74 and 77/78), the "
                      "outboard wall ends at the outer lane's inboard edge (drawn in both figures, no item number read); "
                      "(3) the long distributor rails (3J items 69 R.H., 70 L.H.), sheet walls along the outside of the "
                      "outer lanes that return across the front corners; the R.H. one runs back almost to the rear shaft, "
                      "the L.H. one only as far as Figure 1-8 draws the 7 pin station's front end (3J draws item 70 ending "
                      "where the wall of a Distributor Station, item 63, begins; that wall is not modelled); (4) behind "
                      "the front section, five low strips against lane edges, which Figure 1-8 draws unlabelled: the L.H. "
                      "and R.H. Front Rail (3J items 80, 81) on the inboard edge of the left and right outer lane, the "
                      "Rail - short (front) (72) on the inboard edge of the right inner lane, and one more on the "
                      "outboard edge of each inner lane (no item number read). Printed: the 132 mm pulley diameter for "
                      "the middle shaft and for one pair "
                      "per crossover, the one on the shaft listed as 3J item 75 (PARTS p.10J item 12 on p.11J carries the "
                      "part number that p.24J item 2 lists as 132 mm), and the 790 mm crossover belt (OSM p.8-7 Figure "
                      "8-4). Figure estimates: the other crossover pair's 132 mm "
                      "(Figure 1-8 draws the same symbol), hence the crossover centre distance; every position, angle and "
                      "length, including where each rail and strip ends; the wall and rail heights (3J scaled by the drawn "
                      "frame width); which drawn strip each name belongs to (read from where its 3J leader lands; item 81 "
                      "could also be the strip on the right inner lane's outboard edge). Gameplay assumptions: the walls' "
                      "distance from the lanes, the split of each wall into a lower sheet carrying the shafts and an upper "
                      "sheet guiding "
                      "the pins, sheet thickness, the strips' lip direction, the short "
                      "uprights of the side members that hold the rail supports' ends, the crossover running level with "
                      "the lanes, the place of the crossover pulleys within their channel (about 0.05 m forward of the "
                      "drawing so that they clear the neighbouring pulleys), and the long rails' front returns standing "
                      "0.055 m ahead of the frame's front member (Figure 1-8 draws them just behind it; this frame's front "
                      "is closer to the front shaft than drawn). No holes are cut: the middle shaft and the crossover "
                      "shafts pass through their bearings and carrier plates. Not modelled: the gears "
                      "between the middle shaft and the crossover shafts (PARTS p.11J), the round belt on the middle "
                      "shaft's single pulley, and the turn plates, pin turn devices and felt pads (3J items 2, 13, 56, "
                      "57, 43).")
    # transport band drive assembly bracket, bolted to the left side frame's base rail (static, figure estimate)
    ty, tz = yr + TDRIVE_DY, TDRIVE_Z
    br = Geo().box_between((-L.frame_x_in, ty - 0.05, L.frame_base_z), (-L.frame_x_in + 0.004, ty + 0.05, tz + 0.06))
    br.box_between((-L.frame_x_in, ty - 0.02, tz - 0.02), (BAND_PULLEY_X - 0.012, ty + 0.02, tz + 0.02))
    br.cylinder(0.006, 0.08, "Z", (-L.frame_x_in, ty + 0.035, tz + 0.06))  # tension adjusting screw (OSM Fig 5-5)
    b.extra_mesh(asm, 1, br, "frame_steel")
    b.extra_mesh(asm, 2, idlers, "plastic_white")

    # -- distributor.middle_shaft: the inner lanes' front shaft, with its five pulleys --------------
    # Sense of rotation. Positive about +X turns the top of a pulley toward the front (-Y). The inner lanes'
    # belts, which run on this shaft's four lane pulleys, travel forward on top (LANE_TRAVEL_SOURCE), so the shaft
    # turns +X whatever drives it.
    if not _turns_along((1.0, 0.0, 0.0), (0.0, -1.0)):
        raise ValueError("distributor.middle_shaft: +X does not turn the pulley tops toward the front")
    mso = b.part("distributor.middle_shaft", Geo().cylinder(SHAFT_R, 2 * guide_out + 0.016, "X", (0.0, ym, zs)),
                 (0.0, ym, zs), asm, "machined_steel", collision="convex",
                 source=doc(PARTS, "11J", "Dual Feed Distributor Pulley Shaft Assemblies, index 28 Middle Shaft Assembly"),
                 note="The middle shaft (PARTS p.3J item 76 in the inset FRONT DISTRIBUTOR SECTION; p.10J/11J index 28 "
                      "Middle Shaft Assembly, index 22 the shaft) with its five round belt pulleys (extra mesh): two per "
                      "inner lane and a single one toward the 10 pin side, as p.11J draws the assembly (2 + 1 + 2) and "
                      "OSM p.1-13 Figure 1-8 draws the plan. The pulleys carry the part number of the front shaft's "
                      "(p.10J index 12 and p.2J index 46, Round Belt Pulley), so they get the same material. It lies about "
                      "a quarter of the shaft spacing behind the front shaft, where the inner lanes end (Figure 1-8: "
                      "figure estimate). Its bearings are in distributor.assembly; no holes are cut for it. The 25 mm "
                      "shaft diameter and the length are gameplay assumptions. Not modelled: the 1.21 m round belt that "
                      "OSM p.8-7 Figure 8-4 draws toward this shaft, taken to run on the single pulley (see the pivot "
                      "note), and the spur gears that p.11J draws at the ends of the shaft line (index 3).")
    msp = Geo()
    for bx in inner_xs + [MID_PULLEY_X]:
        msp.merge(pulley_geo((bx, ym, zs), PULLEY_R, 0.02))
    b.extra_mesh(mso, 1, msp, "plastic_white")
    b.pivot(mso, pivot("rotary", "X", 0.0, 360.0, "deg", "stopped", LANE_TRAVEL_SOURCE,
                       note="Turns while the distributor belts run; no action, Track 3 spins it with the belt scroll. "
                            "Sense: the inner lanes' belts on its four lane pulleys travel forward on top (OSM p.1-13 "
                            "Figure 1-8 arrows), which is positive about +X (top of the pulleys toward the front). "
                            "TODO(UNVERIFIED): what drives it. OSM p.8-7 Figure 8-4 draws a 1.21 m belt between the "
                            "inner lanes' pairs, from about where the outer lanes' 3.93 m belts start (the front shaft) to "
                            "where the inner lanes' 3.66 m belts start (this shaft), and OSM p.1-13 Figure 1-8 draws a "
                            "pulley on the front shaft in line with this shaft's single pulley, so that belt is taken to "
                            "run from the front shaft to the single pulley (not modelled). No document read says which "
                            "of the two shafts drives the other, and an open belt would turn both the same way while the "
                            "lanes' arrows ask for opposite senses (front shaft -X, see distributor.pulley; this shaft "
                            "+X): not resolved. Speed is not given. The recorded sense is the one this shaft's own inner "
                            "lane belts imply."))

    # -- distributor.crossover_shaft.01 to .04: two pulleys each, on an axis across the crossover lane --
    # Numbering: left side (7 pin side) first, and on each side the shaft next to the middle shaft first.
    # Sense of rotation: the crossover belts' top runs travel from the inner pair out to the outer pair (forward
    # and outward, LANE_TRAVEL_SOURCE). The axis vector is chosen so that positive turns the pulley tops that way;
    # it points toward +X on both sides (and forward on the left side, rearward on the right).
    for i, (s, c, end_in, end_out) in enumerate(xshafts, start=1):
        cid = f"distributor.crossover_shaft.{i:02d}"
        inner_end = i % 2 == 1
        axis: Vec = (xo_cos, s * xo_sin, 0.0)
        if not _turns_along(axis, (s * xo_sin, -xo_cos)):
            raise ValueError(f"{cid}: its axis does not turn the pulley tops along the crossover lane's travel")
        xs = Geo().rod((end_in[0], end_in[1], zs), (end_out[0], end_out[1], zs), XOVER_SHAFT_R)
        xp = Geo()
        for k in (-1.0, 1.0):
            _pulley(xp, (c[0] + k * s * xo_cos * BELT_GAP / 2, c[1] + k * xo_sin * BELT_GAP / 2, zs),
                    (s * xo_cos, xo_sin, 0.0), PULLEY_R, 0.02)
        side = "left (7 pin side)" if s < 0 else "right (10 pin side)"
        src = doc(OSM, "1-13", "Section 1 Operations, Distributor, Figure 1-8 item 3 Crossover Lanes")
        if inner_end:
            which = (f"The crossover pulley shaft next to the middle shaft on the {side}, under the first pulley pair "
                     "of the crossover lane that OSM p.1-13 Figure 1-8 draws. The inset FRONT DISTRIBUTOR SECTION of "
                     "PARTS p.3J labels this slanted pulley pair item 75 (Shaft, p.2J), whose part number p.10J gives "
                     "to index 14, the Clamped Pulley Shaft; p.11J draws index 14 with two round belt pulleys (index "
                     "12) and a spur gear (index 3) that meets a spur gear at the end of the middle shaft line through a "
                     "third (index 4) on an intermediate shaft (index 5). Spur gears turn on parallel axes, while "
                     "Figure 1-8 and the 3J inset draw this pulley pair slanted to the middle shaft, so how it is "
                     "driven is TODO(UNVERIFIED) and no gear is modelled.")
        else:
            which = (f"The crossover pulley shaft at the outer lane's front end on the {side}. OSM p.1-13 Figure 1-8 "
                     "draws this second pulley pair of the crossover lane; no catalogue item was matched to its shaft, "
                     "and its 132 mm pulleys are a figure estimate (the figure draws the same symbol as for the other "
                     "pair). Taken to be turned by the two crossover belts (gameplay_assumption).")
        xso = b.part(cid, xs, (c[0], c[1], zs), asm, "machined_steel", collision="convex", source=src,
                     note=which + " The object keeps identity rotation; the mesh is built slanted, the shaft at about "
                          "32 degrees to the cross direction (OSM p.1-13 Figure 1-8: figure estimate), and the pivot "
                          "axis is a vector along the shaft. Origin on the axis, midway between the two pulleys (extra "
                          "mesh). Its bearing bosses are on the lower plates of distributor.assembly; no holes are cut. "
                          "The shaft diameter and the pulleys' place along the crossover are gameplay assumptions "
                          "(distributor.assembly).")
        b.extra_mesh(xso, 1, xp, "plastic_white")
        b.pivot(xso, pivot("rotary", axis, 0.0, 360.0, "deg", "stopped", LANE_TRAVEL_SOURCE,
                           note="Turns while the distributor belts run; no action, Track 3 spins it with the belt scroll. "
                                "Sense: positive about the recorded axis vector turns the top of the pulleys forward and "
                                "outward, the way the crossover belts' top runs travel (OSM p.1-13 Figure 1-8 arrows). "
                                + ("TODO(UNVERIFIED): what turns it (PARTS p.11J draws a spur gear train from the "
                                   "middle shaft line to index 14, which does not fit this slanted shaft, see the part "
                                   "note); the recorded sense is only the one its belts' travel implies, and speed is "
                                   "not given." if inner_end else
                                   "Taken to be turned by its belts (gameplay_assumption); speed is not given.")))

    # -- distributor.motor (static) with the idler double pulley on the drive frame ----------------
    mx, my, mz = L.distributor_motor
    mot = motor_geo((mx, my, mz), MOTOR_R, MOTOR_LEN)  # shaft stub toward +X (inboard)
    mot.cylinder(0.009, MOTOR_PULLEY_X + 0.01 - (mx + MOTOR_LEN / 2), "X",
                 ((mx + MOTOR_LEN / 2 + MOTOR_PULLEY_X + 0.01) / 2, my, mz), segments=12)
    mot.cylinder(0.040, 0.016, "X", (MOTOR_PULLEY_X, my, mz))                  # V-belt pulley
    mot.box((0.05, 0.05, 0.035), (mx - 0.035, my, mz + MOTOR_R + 0.017))       # terminal box
    rail_x = -(L.frame_x_c - 0.18)  # the drive frame's left motor rail (frame.py)
    mot.box_between((rail_x - 0.025, my - 0.06, mz + MOTOR_R - 0.01), (rail_x, my, L.frame_top_z - 0.04))  # mount strap
    motor = b.part("distributor.motor", mot, (mx, my, mz), asm, "motor_housing", collision="convex",
                   source=doc(OSM, "1-33", "Section 1 Operations, Figure 1-29 Drive Frame Assemblies, item 1"),
                   note="1/2 hp without brake, the front motor of the left drive frame (OSM p.1-32). It drives the front "
                        "distributor shaft through a double pulley system (OSM p.1-32). Shaft direction, mount strap and the "
                        "size are gameplay assumptions; the centre is L.distributor_motor.")
    iy = my + IDLER_DY
    idl = Geo().cylinder(0.040, 0.020, "X", (MOTOR_PULLEY_X, iy, IDLER_Z))
    idl.cylinder(0.045, 0.030, "X", (IDLER_X + 0.010, iy, IDLER_Z))
    idl.cylinder(0.008, 0.07, "X", (IDLER_X - 0.045, iy, IDLER_Z), segments=12)
    idl.box_between((rail_x - 0.01, iy - 0.03, IDLER_Z - 0.03), (rail_x, iy + 0.03, L.frame_top_z - 0.04))
    idl.merge(motor_grille((mx - MOTOR_LEN / 2, my, mz), -1, MOTOR_R))
    b.extra_mesh(motor, 1, idl, "machined_steel")

    # -- distributor.motor_belt: motor -> idler (one V-belt), idler -> front shaft (two V-belts) ---
    # Scroll UVs (Track 3): every pulley of this drive is taken to turn +X like the front shaft (see
    # distributor.pulley), so U increases along Geo.loop_belt's default direction.
    m_c1, m_c2 = (MOTOR_PULLEY_X, my, mz), (MOTOR_PULLEY_X, iy, IDLER_Z)
    m_len = Geo.loop_length(m_c1, m_c2, 0.04)
    m_tiles = Geo.tiles_for(m_len, SCROLL_PITCH["round_belt"])
    mb = Geo().loop_belt(m_c1, m_c2, 0.04, 0.010, 0.006, "X", tiles=m_tiles)
    v_len = Geo.loop_length((0.0, iy, IDLER_Z), (0.0, yf, zs), 0.045)
    v_tiles = Geo.tiles_for(v_len, SCROLL_PITCH["round_belt"])
    vb = Geo()
    for bx in (FRONT_VPULLEY_X - 0.007, FRONT_VPULLEY_X + 0.007):
        vb.loop_belt((bx, iy, IDLER_Z), (bx, yf, zs), 0.045, 0.010, 0.006, "X", tiles=v_tiles)
    mbo = b.part("distributor.motor_belt", mb, (IDLER_X, iy, IDLER_Z), asm, "scroll_distributor_motor_belt", collision="convex",
                 source=doc(OSM, "5-47", "Section 5 Adjustments, Distributor Drive Belt Adjustment, Figure 5-56"),
                 note="Motor V-belt to the idler double pulley, then the two distributor V-belts (replace as a pair, "
                      "10-15 mm free play, OSM p.5-47; 13 x 8 x 1375 mm, PARTS 2J index 10) to the double pulley on the "
                      "front distributor shaft (distributor.motor_belt__mesh_01). Pulley positions are gameplay assumptions.")
    vbo = b.extra_mesh(mbo, 1, vb, "scroll_distributor_v_belts")
    turn = "every pulley of the distributor drive turns +X (top toward the front), as distributor.pulley"
    b.scroll_loop("scroll_distributor_motor_belt", mbo, length=m_len, tiles=m_tiles, travel=turn,
                  travel_source="gameplay_assumption",
                  note="Motor V-belt to the idler double pulley. The modelled loop is shorter than a real belt.")
    b.scroll_loop("scroll_distributor_v_belts", vbo, length=v_len, tiles=v_tiles, loops=2, travel=turn,
                  travel_source="gameplay_assumption",
                  note="The two distributor V-belts (13 x 8 x 1375 mm, PARTS 2J index 10); the modelled loops are shorter.")
    b.pivot(mbo, pivot("linear", "Z", 0.0, 1.375, "m", "stopped", R("distributor.motor_belt"),
                       note="Loops: Track 3 scrolls them, no action. Travel is one V-belt length (PARTS 2J index 10); "
                            "too loose a belt drive causes EJ (GS-TS p.6-12)."))

    # -- distributor.pulley: the front distributor shaft line ------------------------------------
    fs = Geo().cylinder(SHAFT_R, 2 * (SIDE_X - 0.005), "X", (0.0, yf, zs))
    fs.cylinder(0.045, 0.028, "X", (FRONT_VPULLEY_X, yf, zs))      # double V-belt pulley (PARTS 2J index 9)
    fp = b.part("distributor.pulley", fs, (0.0, yf, zs), asm, "machined_steel", collision="convex",
                source=doc(PARTS, "2J", "Dual Feed Distributor, index 54 Front Shaft Assembly, 46 Round Belt Pulley, 9 Double Pulley"),
                note="The front distributor shaft (no registry ID) with its four round-belt pulleys, two per outer lane "
                     "(PARTS p.3J item 54 Front Shaft Assembly: four item 46 pulleys; OSM p.1-13 Figure 1-8), and the V-belt "
                     "double pulley, which turn together. The rear shaft's pulleys are part of distributor.rear_shaft, the "
                     "middle shaft's of distributor.middle_shaft and the crossover pulleys of "
                     "distributor.crossover_shaft.01 to .04. GS-TS p.6-16 (problem 9, corrective action 6) speaks of "
                     "adjusting the distributor pulleys without telling them apart; this ID is shown on the front shaft "
                     "line. Positions are figure estimates or gameplay assumptions.")
    rp = Geo()
    for bx in outer_xs:
        rp.merge(pulley_geo((bx, yf, zs), PULLEY_R, 0.02))
    b.extra_mesh(fp, 1, rp, "plastic_white")
    b.pivot(fp, pivot("rotary", "X", 0.0, 360.0, "deg", "stopped", R("distributor.pulley"),
                      note="Turns when the distributor motor runs (OSM p.1-32). Direction (+X turns the top of the pulleys "
                           "forward) is a gameplay_assumption; the outer lanes' belts on this shaft travel rearward on top "
                           "(OSM p.1-13 Figure 1-8 arrows), which asks for -X: open issue."))

    # -- front and idler gears (TS pairs them for tooth gap, p.6-16 problem 9 cause 5) -------------
    fg = Geo().gear(0.045, 0.02, 30, "X", (0.0, yf, zs)).cylinder(0.022, 0.03, "X", (0.0, yf, zs))
    fgo = b.part("distributor.front_gear", fg, (0.0, yf, zs), asm, "machined_steel", collision="convex",
                 source=doc(PARTS, "2J", "Dual Feed Distributor, index 5 Spur Gear w/25 mm Collar"),
                 note="On the front distributor shaft; its mid-shaft position is a figure estimate.")
    b.pivot(fgo, pivot("rotary", "X", 0.0, 360.0, "deg", "stopped", R("distributor.front_gear"),
                       note="Turns with the front shaft; direction is a gameplay_assumption."))
    ig_c = (0.0, yf + 0.06, zs + 0.06)  # meshes with the front gear: centre distance 0.085 = 0.045 + 0.04
    ig = Geo().gear(0.04, 0.02, 26, "X", ig_c).cylinder(0.006, 0.028, "X", (0.004, ig_c[1], ig_c[2]), segments=12)
    igo = b.part("distributor.idler_gear", ig, ig_c, asm, "machined_steel", collision="convex",
                 source=R("distributor.idler_gear"),
                 note="Idler gear meshing with the front gear (GS-TS p.6-16 problem 9 cause 5). The catalogue does not "
                      "name an idler gear; its place just behind and above the front gear is a gameplay_assumption.")
    b.pivot(igo, pivot("rotary", "-X", 0.0, 360.0, "deg", "stopped", R("distributor.idler_gear"),
                       note="Counter-rotates against the front gear; travel and direction are gameplay assumptions."))

    # -- distributor.rear_shaft: shaft, 132 mm lane pulleys, shark gear, 162 mm transport pulley ---
    rs = Geo().cylinder(SHAFT_R, REAR_SHAFT_X[1] - REAR_SHAFT_X[0], "X", ((REAR_SHAFT_X[0] + REAR_SHAFT_X[1]) / 2, yr, zs))
    rs.gear(DIST_REAR_GEAR_R, 0.02, 32, "X", (0.0, yr, zs))                           # rear distributor shaft gear (OSM Fig 5-20 item 9)
    rsp = Geo().merge(pulley_geo((TBAND_X, yr, zs), TBAND_PULLEY_R, 0.03))  # transport band drive pulley (Fig 1-8 item 1)
    for bx in belt_xs:
        rsp.merge(pulley_geo((bx, yr, zs), PULLEY_R, 0.02))
    rso = b.part("distributor.rear_shaft", rs, ((REAR_SHAFT_X[0] + REAR_SHAFT_X[1]) / 2, yr, zs), asm, "machined_steel",
                 collision="convex", source=doc(OSM, "1-13", "Section 1 Operations, Figure 1-8 item 5 Rear Distributor Shaft"),
                 note="Rear distributor shaft with its gear, which meshes with the shark drive gear at a 1-2 mm tooth gap "
                      "(OSM p.5-19, Figure 5-20 items 8-9), and (extra mesh) the 132 mm lane pulleys and the 162 mm "
                      "transport band drive pulley (PARTS 24J index 2 and 22). Gear place (x 0) and shaft length are figure "
                      "estimates; the shark drive gear belongs to shark.py.")
    b.extra_mesh(rso, 1, rsp, "plastic_white")
    b.pivot(rso, pivot("rotary", "X", 0.0, 360.0, "deg", "stopped", M["distributor.rear_shaft"],
                       note="Turns the elevator; a bind in the transport drive keeps it from turning the elevator fast enough "
                            "(GS-TS p.6-12, EJ cause 3). Direction is a gameplay_assumption."))
    b.action(rso, "rotate", "rotation_euler", 0, [(1, 0.0), (61, 360.0)],
             description="The rear distributor shaft turns while the distributor motor runs (one revolution).",
             source=M["distributor.rear_shaft"])

    # -- distributor.belt: four lanes (two round belts each) and two crossover lanes -------------
    # Outer lanes run front shaft to rear shaft, inner lanes middle shaft to shark idlers, crossover belts around
    # their own pulley pairs. Scroll UVs: U increases the way each belt's top run carries pins. Inner lanes:
    # forward (toward the middle shaft), Geo.loop_belt's default with c1 the front pulley. Outer lanes: rearward
    # (reverse). Crossover lanes: from the inner pair out to the outer pair.
    pitch = SCROLL_PITCH["round_belt"]
    lane_len = Geo.loop_length((0.0, yf, zs), (0.0, yr, zs), PULLEY_R)
    lane_tiles = Geo.tiles_for(lane_len, pitch)
    inner_len = Geo.loop_length((0.0, ym, zs), (0.0, yi, zs), PULLEY_R)
    inner_tiles = Geo.tiles_for(inner_len, pitch)
    bg = Geo()
    for bx in outer_xs:
        bg.loop_belt((bx, yf, zs), (bx, yr, zs), PULLEY_R, BELT_D, BELT_D, "X", segments=12, tiles=lane_tiles, reverse=True)
    for bx in inner_xs:
        bg.loop_belt((bx, ym, zs), (bx, yi, zs), PULLEY_R, BELT_D, BELT_D, "X", segments=12, tiles=inner_tiles)
    x_len = Geo.loop_length(xover[0][0], xover[0][1], PULLEY_R)
    x_tiles = Geo.tiles_for(x_len, pitch)
    for xa, xc in xover:
        dx, dy = xc[0] - xa[0], xc[1] - xa[1]
        n = math.hypot(dx, dy)
        wx, wy = -dy / n, dx / n
        for k in (-BELT_GAP / 2, BELT_GAP / 2):
            _diag_belt(bg, (xa[0] + wx * k, xa[1] + wy * k, xa[2]), (xc[0] + wx * k, xc[1] + wy * k, xc[2]),
                       PULLEY_R, BELT_D, BELT_D, tiles=x_tiles, reverse=True)
    bo = b.part("distributor.belt", bg, (0.0, (yf + yr) / 2, zs), asm, "scroll_distributor_belt", collision="trimesh",
                source=doc(OSM, "1-13", "Section 1 Operations, Distributor, Figure 1-8"),
                note="Green 12 mm polycord round belts (OSM p.8-7), two per lane. OSM p.1-13 Figure 1-8 (plan with "
                     "direction arrows): the inner lanes, fed by the shark, run forward and end at the middle shaft; a "
                     "crossover lane on each side, at about 32 degrees to the lanes, carries on forward and outward to the "
                     "front end of the outer lane; the outer lanes run from the front distributor shaft rearward to the "
                     "overflow chutes (OSM p.1-16). OSM p.8-7 Figure 8-4 prints the lengths: 3.93 m four times (drawn as "
                     f"the outer pairs; modelled {lane_len:.2f} m), 3.66 m four times (the inner pairs; modelled "
                     f"{inner_len:.2f} m) and 790 mm four times (the diagonal pairs; modelled {x_len * 1000:.0f} mm). The "
                     "inner lanes pass over the rear shaft to idler pairs beside the shark (Figure 1-8). Their stub "
                     "axles are a gameplay assumption. The two 1.39 m "
                     "belts and the 1.21 m belt of Figure 8-4 are not modelled. Lane positions, the middle shaft's place "
                     "and the crossover angle are figure estimates; the crossover belts' place within their channel is a "
                     "gameplay_assumption (distributor.assembly).")
    b.pivot(bo, pivot("linear", "-Y", 0.0, 1.0, "m", "stopped", M["distributor.belt"],
                      note="Loops: Track 3 scrolls them (inner lanes forward, outer lanes rearward), no action. Travel per "
                           "step is a gameplay_assumption."))
    b.scroll_loop("scroll_distributor_belt", bo, length=lane_len, tiles=lane_tiles, loops=len(belt_xs) + 2 * len(xover),
                  travel="top runs: inner lanes toward the front (-Y), outer lanes toward the rear (+Y), crossover "
                         "lanes from the inner lane out to the outer lane",
                  travel_source=LANE_TRAVEL_SOURCE,
                  note=f"The recorded length and tiles are an outer lane belt's (four loops). The four inner lane belts "
                       f"({inner_len:.3f} m, {inner_tiles} tiles) and the four crossover belts ({x_len:.3f} m, {x_tiles} "
                       "tiles) share the material and each close on their own whole number of tiles, so their U scale "
                       "differs by up to 1 per cent. U increases along each belt's own travel.")

    # -- distributor.belt_rail: a grooved rail under the top run of every lane belt ---------------
    rl = Geo()
    ry0, ry1 = yf + PULLEY_R + 0.04, yr - PULLEY_R - 0.04
    ry0_inner = ym + PULLEY_R + 0.04  # the inner lanes start at the middle shaft
    for bx in belt_xs:
        y0 = ry0 if bx in outer_xs else ry0_inner
        rl.box_between((bx - RAIL_HALF_W, y0, z_sill), (bx + RAIL_HALF_W, ry1, z_top - 0.001))
        for side in (-1.0, 1.0):
            lx0, lx1 = sorted((bx + side * 0.0075, bx + side * RAIL_HALF_W))
            rl.box_between((lx0, y0, z_top - 0.001), (lx1, ry1, z_top + 0.006))
    b.part("distributor.belt_rail", rl, (0.0, (ry0 + ry1) / 2, z_sill), asm, "plastic_black", collision="trimesh",
           source=R("distributor.belt_rail"),
           note="Belts must ride in the rail, not on top of it (GS-TS p.6-16 problem 9 cause 6). One rail under the top "
                "run of each of the eight lane belts, resting on the frame's rail supports; the inner lanes' rails start "
                "behind the middle shaft, where those lanes end (OSM p.1-13 Figure 1-8). PARTS p.3J draws each lane as a "
                "pair of narrow parallel members and no cross-section, so the grooved section is a gameplay_assumption. "
                "The catalogue's L.H./R.H. Distributor Rail - long, L.H./R.H. Front Rail and Rail - short (front) (PARTS "
                "p.2J index 69, 70, 80, 81, 72) are drawn on PARTS p.3J as sheet-metal walls and strips beside the lanes; "
                "they are part of distributor.assembly.")

    # -- pin stations: the group, ten housings, and each station's bow, ejector flap and release lever --------
    # Rest pose (gameplay_assumption): every station empty, so the bow is up, the ejector flap is up between its
    # lane's belts (OSM p.1-15) and the release lever is down. The pinsetter model holds no pins.
    fig_station = doc(OSM, "1-15", "Section 1 Operations, Distributor, Figure 1-10 Pin Station")
    z_grip = L.table_home_z + SHAFT_Z + GRIPPER_TOP        # top of a closed gripper with the table at home
    z_hinge = zf + FLAP_HINGE_DZ
    lane_rise = z_top + BELT_D - zf             # belt tops above the housings' top (the frame bottom)
    # The flap's blade at rest: the nose FLAP_UP above the belts' top. Lowered, the nose is under the top runs.
    flap_up = math.asin((z_top + BELT_D + FLAP_UP - FLAP_NOSE_R - z_hinge) / FLAP_LEN)
    flap_low = flap_up - math.radians(FLAP_LOWER_DEG)
    if z_hinge + FLAP_LEN * math.sin(flap_low) + FLAP_NOSE_R > z_top:
        raise ValueError("ejector flap: lowered, its nose is not under the belts' top runs")
    if FLAP_W / 2 + 0.003 > BELT_GAP / 2 - RAIL_HALF_W:
        raise ValueError("ejector flap: too wide for the gap between a lane's two belt rails")
    flap_v = (FLAP_HINGE_V - FLAP_LEN * math.cos(flap_low) - FLAP_NOSE_R, FLAP_HINGE_V + 0.008)  # a blade's swing
    if any(ry + flap_v[0] - 0.015 < y < ry + flap_v[1] + 0.015 for ry in rows_y for y in sup_ys):
        raise ValueError("ejector flap: a rail support crosses a blade's swing")
    # The pin a station has released lies in the pin holder below it until the table lowers (OSM p.3-25). With the table
    # at home (table.py: swing shaft SHAFT_OFFSET behind the spot, pin axis SHAFT_OFFSET above the shaft, base toward
    # the front) the pin lies with its base at the holder's front end or its head at the head end, on the station's
    # centre line. The bow can go down only until it touches that pin: its keyed angle with a pin below.
    contour = reg.load_json(reg.DIMENSIONS_PATH)["profiles"]["pin_contour"]["rows"]
    pin_h = b.dim("pin.height")
    pin_axis_dz = L.table_home_z + SHAFT_Z + SHAFT_OFFSET - zf
    pin_bases = (SHAFT_OFFSET - HOLDER_FRONT, SHAFT_OFFSET + HOLDER_HEAD - pin_h)   # station v of the pin's base

    def lying_pin(base_v: float) -> Callable[[float], float]:
        return lambda v: _pin_radius(contour, pin_h, v - base_v)

    bow_contact = {short: min(_bow_contact_deg(lying_pin(bv), pin_axis_dz, short) for bv in pin_bases)
                   for short in (False, True)}
    if min(bow_contact.values()) <= BOW_HOLD_DEG:
        raise ValueError("retaining bow: a pin lying in the pin holder stops it before the holding angle")
    station_ids = [f"distributor.pin_station.{n:02d}" for n in pins]
    pso = b.empty("distributor.pin_station", (0.0, (rows_y[0] + rows_y[-1]) / 2 + STATION_Y0, zf), asm, source=fig_station,
                  group_of=station_ids,
                  note="Group of the ten pin stations, distributor.pin_station.01 to .10, which carry the geometry: no "
                       "mesh and no pivot of its own. distributor.pin_slider is its child. The stations are modelled on "
                       "the Universal Pin Station (OSM p.1-15 Figure 1-10; PARTS p.8J and 9J), which PARTS p.4J names as "
                       "the replacement for the Pin Station Assembly of machine series 54 and below (p.5J). PARTS p.2J "
                       "index 63 also lists steel Distributor Stations for pin nos. 7, for 2, 3, 8, 9 and 10 and for 1 and "
                       "6, which p.3J draws as sheet-metal pockets beside the lanes; whether the pin station assemblies "
                       "bolt to those is not stated (TODO(UNVERIFIED)) and they are not modelled. Each station sits over "
                       "its horizontal pin holder as table.py builds it (base to the front, head to the rear, swing shaft "
                       "0.07 m behind the spot): spot - 0.10 to spot + 0.28 m. OSM p.1-13 Figure 1-8 is a schematic whose "
                       "rows are not to scale; consistency with the table wins.")
    lane_names = {(-1, 0): "left inner", (1, 0): "right inner", (-1, 1): "left outer", (1, 1): "right outer"}
    for n in pins:
        x, sy = spots[n]
        st = _Station(x, sy, float(STATION_HAND[n]), zf)
        row = rows_y.index(round(sy, 6))
        bolt_vs = (station_bar_ys[row] - sy, station_bar_ys[row + 1] - sy)
        feed = STATION_FEED[n]
        lane_x = feed[0] * LANE_X[feed[1]]
        # The hinge post stands on the back wall, unless a belt's return run passes over it there.
        clear = [pu for pu in (POST_U, -POST_U)
                 if all(abs(x + st.hand * pu - bx) > POST_W / 2 + BELT_D / 2 + 0.004 for bx in belt_xs)]
        if not clear:
            raise ValueError(f"pin station {n}: no place for the hinge post between the belts' return runs")
        post_u = clear[0]
        post_x = x + st.hand * post_u
        sid = station_ids[n - 1]
        bid, fid, lid = (f"distributor.retaining_bow.{n:02d}", f"distributor.ejector_flap.{n:02d}",
                         f"table.pin_release_lever.{n:02d}")
        side_txt = "+X (the 10 pin side)" if st.hand > 0 else "-X (the 7 pin side)"
        if n in SHORT_BOW_FLAP:
            style = ("Style: OSM p.1-15 lists pins 7 and 10 as the 'short retaining bow flap' style, PARTS p.8J as its own "
                     "assembly (index 4). The hand of this style is not printed: TODO(UNVERIFIED).")
        elif n in (1, 5, 6):
            style = ("Style: right-hand (OSM p.1-15: pins 1, 5, 6; PARTS p.8J index 5, which takes the parts the "
                     "catalogue calls L.H.).")
        elif n == 8:
            style = ("Style: OSM p.1-15 lists none for pin 8; PARTS p.8J index 3 groups it with pins 2, 3, 4 and 9, the "
                     "OSM's left-hand style, so it is built like those.")
        else:
            style = ("Style: left-hand (OSM p.1-15: pins 2, 3, 4 and 9; PARTS p.8J index 3, which takes the parts the "
                     "catalogue calls R.H.).")
        if n == 4:
            style += (" PARTS p.8J footnotes the R.H. parts as for 'Pin Stations 2,3 and 4 (reversed release lever), 8 "
                      "and 9'. The older Pin Station Assemblies (PARTS p.4J, machine series 54 and below, and p.6J, series "
                      "55 to 333) list a separate assembly for pin 4 and group its release lever pin with those of 1, 5 "
                      "and 6, so the reversed release lever is taken to be station 4's alone (a reading of those pages). "
                      "None of them shows how it is reversed: station 4's lever is built like those of 2, 3, 8 and 9, "
                      "TODO(UNVERIFIED).")
        if n in SHORT_BOW_FLAP:
            hand_txt = ("this style's hand is not printed; built like the left-hand style because OSM p.1-13 Figure 1-8 "
                        "draws this station's outline hanging from the lane on its +X side (a reading)")
        elif st.hand < 0:
            hand_txt = ("right-hand is printed; mounting it toward -X, as the mirror image of the left-hand style, is a "
                        "gameplay_assumption: the partial outlines OSM p.1-13 Figure 1-8 draws near 1 and 6 hang from "
                        "the lane on their +X side, as the left-hand ones do")
        else:
            hand_txt = ("left-hand per the printed lists; that it means the +X side is a reading of OSM p.1-13 Figure "
                        "1-8, which draws the outlines of 2, 3, 8 and 9 hanging from the lane on their +X side")
        lane_txt = (f"Mounting side toward {side_txt} (see STATION_HAND: {hand_txt}) and ejector flap in the "
                    f"{lane_names[feed]} lane (where Figure 1-8 prints the station's number, see STATION_FEED), not a "
                    "printed fact. In this model that lane's "
                    f"centre line is {abs(lane_x - x) * 1000:.0f} mm to the {'+X' if lane_x > x else '-X'} side of the "
                    "station's.")
        if (lane_x - x) * st.hand < 0 and n == 4:
            lane_txt += (" Figure 1-8 draws no outline for station 4, only its number beside this lane; in this model the "
                         "lane is on the side away from the mounting side, so the flap's cross shaft runs back over the "
                         "station (open issue: lane layout).")
        elif (lane_x - x) * st.hand < 0:
            lane_txt += (" The figure draws the lane on the mounting side; this model's symmetric lanes put it on the "
                         "other side, so the flap's cross shaft runs back over the station (open issue: lane layout).")
        belts_over = [bx for bx in belt_xs if abs(bx - x) < pin_r + BELT_D / 2]
        waiting_txt = ("No waiting-pin pose exists in this layout (open issue: lane layout and stack-up): a pin lying "
                       "on the bow at the holding angle would pass through the station bars of distributor.assembly, "
                       "the housing's top and the pin slider"
                       + (", and through the return runs of the belts over this station" if belts_over else "")
                       + (" and their pulleys on the rear distributor shaft." if belts_over and row == len(rows_y) - 1
                          else "."))
        if post_u < 0:
            lane_txt += (" The hinge post stands on the far end of the cam bridge, because a belt's return run passes "
                         "over the back wall.")
        so = b.part(sid, _housing_geo(st, bolt_vs, post_u), st.at(0.0, (STATION_Y0 + STATION_Y1) / 2, 0.0), pso,
                    "plastic_black", collision="trimesh", source=fig_station,
                    note="Universal pin station housing (OSM p.1-15 Figure 1-10; PARTS p.8J/9J index 21), static: a back "
                         "wall with the two slotted end plates, each bolted through a tab to a hanger plate under a station "
                         "bar of distributor.assembly (four mounting slots for rearward and forward adjustment, OSM p.5-21 "
                         "Figure 5-23; the slots are not cut; tabs and hangers are a gameplay_assumption), end walls, a "
                         "bridge under each bar, the slider mount (PARTS p.2J index 18), the two bearings of the square "
                         "spindle and its torsion spring (8J/9J index 9/10), the release lever's pivot pin (index 28), the "
                         "bevel wheel with its cam on a cross shaft (index 12/13 Cam Assembly), at right angles to the "
                         "spindle's bevel gear, the post that carries the ejector flap's hinge, and behind the post the "
                         "ejector actuating lever (index 1) with the ejector tension spring (index 14) from its top to the "
                         "flap's bearing. OSM p.1-15 states that the bow going down lowers the flap; the path from one to "
                         "the other (spindle, bevel gear, bevel wheel, cam, actuating lever) is taken from the PARTS p.8J "
                         "part names and the p.9J exploded view, which draws no linkage (a reading, gameplay_assumption). "
                         "Of these only the bow (with spindle and bevel gear) and the flap have registry IDs. The torsion spring, the bevel wheel, the "
                         "cam, the actuating lever and the tension spring move in the machine but are part of this static "
                         "housing and do not move in the model; the flap's pivot record names the bow as its driver. The "
                         "post, the actuating lever's shape and place and the spring's path are gameplay assumptions: "
                         "Figure 1-10 draws the ejector's hinge on the housing's top edge, and this model's belt tops are "
                         f"{lane_rise:.2f} m above the housings. " + style + " " + lane_txt + " Sizes are fitted to the pin "
                         "holder under the station (gameplay_assumption); OSM p.5-21 Figure 5-24 draws the station about "
                         "as long as the pin holder and its underside about 65 mm above the closed gripper (figure "
                         f"estimate; {(z_station - z_grip) * 1000:.0f} mm here, see STATION_DROP). " + waiting_txt
                         + " Material and colour "
                         "are gameplay assumptions. A jam in a lane keeps the station from receiving a pin (GS-TS p.6-8 "
                         "cause 1); a broken station leaves the table short of pins (GS-TS p.6-19 problem 21 cause 5).")

        # retaining bow: turns on the square spindle, which runs along the station
        short = n in SHORT_BOW_FLAP
        contact = bow_contact[short]
        bow = b.part(bid, _bow_geo(st, short), st.at(SPINDLE_U, (BOW_V[0] + BOW_V[1]) / 2, SPINDLE_DZ), so, "plastic_white",
                     collision="trimesh", collision_geo=_bow_geo(st, short, gear=False), source=fig_station,
                     note="Retaining bow with flap (OSM p.1-15 Figure 1-10 item 3; PARTS p.9J index 8) on the square "
                          "spindle (9J index 19) with the spindle's bevel gear (9J index 20), which all turn together: "
                          "two arms and an outer bar along the station, with a triangular flap on the bar. Origin on the "
                          "spindle axis. Up: the station is empty. "
                          + ("Short flap: OSM p.1-15 prints 'Short retaining bow flap - pins 7 and 10', while PARTS p.8J "
                             "index 7 calls the part 'Retaining Bow w/o Flap (Pin Nos. 7 and 10)'; the model follows "
                             "the OSM wording and the flap's size is a gameplay_assumption. " if short else "")
                          + "Shape and sizes are read off Figure 1-10, which has no scale, and fitted to the pin holder: "
                            "the outer bar is 45 mm beyond the holder's centre line (gameplay_assumption). The spindle "
                            f"is {SPINDLE_U * 1000:.0f} mm off the station's centre line, so the arms cross over a pin "
                            "lying in the pin holder: with a pin below, the bow stops on it "
                            f"{contact:.1f} degrees down (pivot note). Collision shape: the same boxes without the bevel "
                            "gear, as a trimesh, so that the space between the arms and under the bar stays open.")
        k = -st.hand  # world Y angle that lowers the bow's outer bar
        b.pivot(bow, pivot("rotary", "-Y" if st.hand > 0 else "Y", 0.0, BOW_RELEASE_DEG, "deg", "up (station empty)",
                           fig_station,
                           note="Hinge: the square spindle, along the lane (OSM p.1-15 Figure 1-10). Positive lowers the "
                                f"outer bar. 0: up, the station is empty. {BOW_HOLD_DEG:.0f}: a waiting pin's weight has "
                                "forced the bow down, which lowers the ejector flap (gameplay_assumption: no angle is "
                                f"printed). {waiting_txt} {BOW_RELEASE_DEG:.0f}: fully down (OSM p.1-15: the release "
                                "lever pushed up lets the bow pivot fully downward, releasing the pin); the angle is a "
                                "gameplay_assumption, and in this layout the bow can reach it only while the pin holder "
                                "below is empty. Once the released pin lies in the holder the bow comes down on it and "
                                "stays there until the table has lowered "
                                f"(OSM p.3-25, Coast Past A): loaded_pin_contact_deg = {contact:.2f} is where it stops, "
                                f"{CONTACT_CLEAR * 1000:.0f} mm clear of the pin's USBC contour lying in the holder with "
                                "the table at home (computed from the contour and table.py; base at the holder's front "
                                "end or head at its head end, whichever stops the bow first). Beyond that angle, in this "
                                "layout, the arms pass through a loaded pin. Since no pin can rest on the bow here and "
                                "the bow down at the contact angle opens no path for a pin from the station into the "
                                "holder, the pin's drop is not modelled: Track 3 must script the transfer from station "
                                "to holder. Action keys are world Y angles"
                                + (", negative for this -Y pivot." if st.hand > 0 else "."),
                           loaded_pin_contact_deg=round(contact, 2)))
        hold, down = k * BOW_HOLD_DEG, k * contact
        b.action(bow, "receive_pin", "rotation_euler", 1, [(1, 0.0), (9, hold)],
                 description="A pin forced off the belts lands on the retaining bow; its weight forces the bow down, which "
                             f"lowers the ejector flap ({fid} receive_pin). Ends in the holding pose; the frame numbers "
                             "are a gameplay_assumption.",
                 source=fig_station,
                 amplitude_note=f"gameplay_assumption: {BOW_HOLD_DEG:.0f} degrees; OSM p.1-15 gives no angle")
        b.action(bow, "release_pin", "rotation_euler", 1,
                 [(1, 0.0), (RELEASE_HOLD_FRAME, hold), (RELEASE_PUSH_FRAME, hold), (RELEASE_DOWN_FRAME, down),
                  (RELEASE_CLEAR_FRAME, down), (RELEASE_FLAP_FRAME, hold), (RELEASE_END_FRAME, 0.0)],
                 description=f"Frames 1 to {RELEASE_HOLD_FRAME} bring the bow from the rest pose to the holding pose, as "
                             f"receive_pin does (every action starts at rest; after receive_pin, start at frame "
                             f"{RELEASE_HOLD_FRAME}). Then the pin holder's open gripper pushes the pin release lever up "
                             f"({lid} push_up), which lets the bow pivot down and release the pin into the pin holder "
                             "(OSM p.1-15; the drop itself is not modelled in this layout, see the pivot note). The bow "
                             f"comes down on the released pin ({contact:.1f} degrees, "
                             f"loaded_pin_contact_deg) and stays there until frame {RELEASE_CLEAR_FRAME}, when the table "
                             "has lowered, then returns up; the ejector flap rises with it from the holding angle "
                             f"({fid} release_pin; OSM p.3-25). The frame numbers are a gameplay_assumption.",
                 source=fig_station,
                 amplitude_note=f"computed: {contact:.1f} degrees, where the bow stops on the pin it released (pin "
                                "contour and table.py, see the pivot note); OSM p.1-15 gives no angle")

        # ejector flap: turns on its cross shaft, which reaches from the hinge post to the lane's centre line
        if feed[1] == 0:
            meets = ("The inner lanes run forward (LANE_TRAVEL_SOURCE), so oncoming pins meet the hinge end first and the "
                     "blade rises along their travel, a ramp.")
        else:
            meets = ("The outer lanes run rearward (LANE_TRAVEL_SOURCE), so oncoming pins meet the nose first, a stop "
                     "across their travel.")
        fl = b.part(fid, _flap_geo(st, lane_x, post_x, flap_up), (lane_x, sy + FLAP_HINGE_V, z_hinge), so, "plastic_white",
                    collision="trimesh", collision_geo=_flap_geo(st, lane_x, post_x, flap_up), source=fig_station,
                    note="Ejector flap (OSM p.1-15 Figure 1-10 item 1; PARTS p.9J index 15/16) with its cross shaft. Figure "
                         "1-10 draws a broad curved plate hinged at one end on a cross shaft at the top of the housing's "
                         "mounting side. Here: a cross shaft from the hinge post to the centre line of the "
                         f"{lane_names[feed]} lane and a {FLAP_W * 1000:.0f} mm wide blade that rises forward between the "
                         f"lane's two round belts, its nose {FLAP_UP * 1000:.0f} mm above their top at rest ('sticking up "
                         "between the two round belts', OSM p.1-15; no height is given). The narrow blade, its length, "
                         "the hinge height and the cross shaft's length are gameplay assumptions forced by this model's "
                         f"lanes (belts 50 mm apart, their tops {lane_rise:.2f} m above the housings). The hinge is at the station's rear part "
                         "for all ten stations, as Figure 1-10 draws it at the release button's end. " + meets + " A "
                         "blade this narrow cannot push a pin sideways off the belts onto the retaining bow as the broad "
                         "plate of Figure 1-10 does (OSM p.1-15: the flap forces the pin off the belts and onto the "
                         "bow): how the pin reaches the "
                         "bow is TODO(UNVERIFIED) in this layout (open issue: lane layout). Origin on the hinge axis, on "
                         "the lane's centre line. Collision shape: the same mesh as a trimesh, so that the blade and the "
                         "cross shaft each keep their own volume, clear of the belts and rails.")
        b.pivot(fl, pivot("rotary", "X", 0.0, FLAP_LOWER_DEG, "deg", "up between the belts (station empty)", fig_station,
                          note="Hinge: its cross shaft (OSM p.1-15 Figure 1-10). Positive (+X) lowers the nose. 0: up, it "
                               "forces the next pin off the belts onto the retaining bow. "
                               f"{FLAP_LOWER_DEG:.0f}: lowered under the belts' top runs, pins pass by the occupied station "
                               "(OSM p.1-15). Driven by the retaining bow: OSM p.1-15 states that the bow going down "
                               "lowers the flap. The path between them (the spindle's bevel gear, the bevel wheel with "
                               "the cam and the ejector actuating lever, PARTS p.8J index 20, 12/13, 1) is a reading of "
                               "the p.8J part names and the p.9J exploded view (gameplay_assumption); those parts are "
                               "static in the housing. Coupling (gameplay_assumption), recorded as driver_map: the flap "
                               f"angle follows the bow's in proportion between 0 and {BOW_HOLD_DEG:.0f} degrees of bow "
                               f"(0 to {FLAP_LOWER_DEG:.0f} of flap) and stays at {FLAP_LOWER_DEG:.0f} for any bow angle "
                               "beyond; both actions keep to it. The angle is a gameplay_assumption.",
                          driven_by=bid, driver_map=[[0.0, 0.0], [BOW_HOLD_DEG, FLAP_LOWER_DEG]]))
        b.action(fl, "receive_pin", "rotation_euler", 0, [(1, 0.0), (9, FLAP_LOWER_DEG)],
                 description="The pin's weight on the retaining bow lowers the ejector flap, so that further pins pass by "
                             f"the occupied station ({bid} receive_pin). Ends lowered; the frame numbers are a "
                             "gameplay_assumption.",
                 source=fig_station,
                 amplitude_note=f"gameplay_assumption: {FLAP_LOWER_DEG:.0f} degrees, which puts the nose under the belts' "
                                "top runs; OSM p.1-15 gives no angle")
        b.action(fl, "release_pin", "rotation_euler", 0,
                 [(1, 0.0), (RELEASE_HOLD_FRAME, FLAP_LOWER_DEG), (RELEASE_FLAP_FRAME, FLAP_LOWER_DEG),
                  (RELEASE_END_FRAME, 0.0)],
                 description=f"Frames 1 to {RELEASE_HOLD_FRAME} lower the flap as receive_pin does (every action starts at "
                             f"rest; after receive_pin, start at frame {RELEASE_HOLD_FRAME}). The flap stays lowered "
                             f"while the retaining bow is at or beyond the holding angle ({bid} release_pin) and rises "
                             f"with the bow from frame {RELEASE_FLAP_FRAME}, after the bow has cleared the pin in the pin "
                             "holder, so that the station collects the next pin (OSM p.3-25). The coupling is the pivot's "
                             "driver_map; the frame numbers are a gameplay_assumption.",
                 source=doc(OSM, "3-25", "Section 3 Nexgen Electronics, Coast Past A"),
                 amplitude_note=f"gameplay_assumption: {FLAP_LOWER_DEG:.0f} degrees; the documents give no angle")

        # pin release lever: turns on a cross pin in the housing; its button stands beside the holder's gripper
        lev = b.part(lid, _lever_geo(st, z_grip - zf), st.at(GRIPPER_X, LEVER_PIVOT_V, LEVER_PIVOT_DZ), so, "machined_steel",
                     collision="trimesh", collision_geo=_lever_geo(st, z_grip - zf), source=R(lid),
                     note="Pin release lever with its release button (OSM p.1-15 Figure 1-10 item 2; OSM p.5-21 Figure "
                          "5-24 item 2; PARTS p.9J index 11 and 22), on a cross pin in the station housing (9J index 28), "
                          "under the spindle. The arm slopes down to the rear to the button, whose bottom leg stands "
                          f"{LEVER_GAP * 1000:.0f} mm behind the top of the pin holder's closed gripper (printed: 7 mm +- "
                          "2 mm with the table at its highest point, OSM p.5-21 and Figure 5-24) and reaches "
                          f"{LEVER_OVERLAP * 1000:.0f} mm below the gripper's top (Figure 5-24: figure estimate). It "
                          "meets the gripper on the station's mounting side (gameplay_assumption: Figure 1-10 draws the "
                          "lever under the spindle). The lever's length, its pivot's place and the button's size are "
                          "figure estimates from Figure 5-24, which has no scale. Collision shape: the same mesh as a "
                          "trimesh, so that the gap between the button and the gripper stays open."
                          + (" Station 4's 'reversed release lever' (PARTS p.8J footnote; see the station's note) is not "
                             "modelled: TODO(UNVERIFIED)." if n == 4 else ""))
        b.pivot(lev, pivot("rotary", "X", 0.0, LEVER_PUSH_DEG, "deg", "down", M["table.release_lever"],
                           note="Hinge: its cross pin in the station housing. Positive (+X) lifts the button. "
                                f"{LEVER_PUSH_DEG:.0f} degrees lifts the button's foot to the level of the closed gripper's "
                                "top: the pin holder's open gripper pushes the lever up (OSM p.1-15; GS-TS p.6-8 cause 5) "
                                "as the table is lifted to its raised position (OSM p.4-9, strike cycle step 9). The angle "
                                "follows from the figure estimate of the foot's height (LEVER_OVERLAP)."))
        b.action(lev, "push_up", "rotation_euler", 0, [(1, 0.0), (6, LEVER_PUSH_DEG), (16, LEVER_PUSH_DEG), (21, 0.0)],
                 description="The pin holder's open gripper pushes the pin release lever up, which lets the retaining bow "
                             f"pivot fully down and drop the pin ({bid} release_pin). The frame numbers are a "
                             "gameplay_assumption.",
                 source=M["table.release_lever"],
                 amplitude_note=f"figure estimate: {LEVER_PUSH_DEG:.0f} degrees lifts the foot the "
                                f"{LEVER_OVERLAP * 1000:.0f} mm that OSM p.5-21 Figure 5-24 draws it below the gripper's top")
    ctx.notes.append(f"distributor: station housings z {z_station:.3f}..{zf:.3f}, closed grippers at home {z_grip:.3f}, "
                     f"belts {zs - PULLEY_R - BELT_D:.3f}..{z_top + BELT_D:.3f}, lying pins reach "
                     f"{z_top + BELT_D + 2 * pin_r:.3f}; a pin lying in a pin holder at home has its axis at "
                     f"{zf + pin_axis_dz:.3f} and stops the retaining bows at {bow_contact[False]:.2f} deg "
                     f"({bow_contact[True]:.2f} deg with the short flap)")

    # -- distributor.pin_slider: one slider in each station ---------------------------------------
    sl = Geo()
    for n in pins:
        x, sy = spots[n]
        c = _slider_centre(x, sy, zf)
        sl.box((0.016, 0.10, 0.012), c)
        sl.box((0.006, 0.02, 0.008), (c[0] + 0.011, c[1] - 0.035, c[2]))
    sx5, sy5 = spots[5]
    slo = b.part("distributor.pin_slider", sl, _slider_centre(sx5, sy5, zf), pso, "plastic_white",
                 collision="trimesh", source=doc(PARTS, "2J", "Dual Feed Distributor, index 20 Slider Assembly Complete, 58 Slider Only"),
                 note="Ten pin sliders, one per station, each riding under its station's slider mount (PARTS 2J index 18, "
                      "static, in distributor.pin_station.NN); one registry ID, so one mesh (per-slider articulation is "
                      "manual work). Check for free operation and cracks (OSM p.7-9); a broken slider jams pins (GS-TS "
                      "p.6-16). Origin on the 5-pin station's slider. Shape and place are gameplay assumptions.")
    b.pivot(slo, pivot("linear", "Y", 0.0, 0.02, "m", "home", R("distributor.pin_slider"),
                       note="The documents give no slider motion; a short fore/aft slide is a gameplay_assumption."))

    # -- distributor.guide_tab: TODO(UNVERIFIED) minimal tabs at the station inlets ----------------
    gt = Geo()
    for n in pins:
        x, sy = spots[n]
        y0 = sy + STATION_Y0
        # a lip rising from the front edge of the station floor and flaring forward
        _plank(gt, (x, y0 + 0.002, z_station + 0.003), (x, y0 - 0.010, zf - 0.004), (0.03, 0.0, 0.0), (0.0, 0.0015, 0.0))
    b.part("distributor.guide_tab", gt, (spots[5][0], spots[5][1] + STATION_Y0 + 0.002, z_station + 0.003), asm, "painted_steel",
           collision="trimesh", source=R("distributor.guide_tab"),
           note="TODO(UNVERIFIED): only GS-TS p.6-19 (problem 21 cause 2, 'Bent pin distributor guide tabs') names "
                "these; OSM and PARTS neither name nor locate them. Shown as one small bent tab at each station inlet so a "
                "player can inspect them. Location, count and shape are gameplay assumptions.")

    # -- distributor.overflow_chute: one at the end of each outside lane, with its sock -------------
    ch = Geo()
    sock = Geo()
    y_in, z_in = yr + PULLEY_R + 0.025, z_top - 0.08   # inlet just behind the rear pulleys, below the top run
    y_out, z_out = yr + 0.38, zf - 0.16                 # outlet (figure estimate: chute centred near H + 1.40)
    run = math.hypot(y_out - y_in, z_out - z_in)
    t = ((y_out - y_in) / run, (z_out - z_in) / run)      # along the chute, in the YZ plane
    nrm = (0.0, -t[1], t[0])                              # up out of the chute floor
    for s in (-1.0, 1.0):
        x0 = s * CHUTE_X
        ca: Vec = (x0, y_in, z_in)
        c2: Vec = (x0, y_out, z_out)
        _plank(ch, ca, c2, (0.065, 0.0, 0.0), (0.0, nrm[1] * 0.002, nrm[2] * 0.002))  # floor
        for side in (-1.0, 1.0):  # walls
            off = (x0 + side * 0.065, 0.0, 0.0)
            _plank(ch, (off[0], ca[1] + nrm[1] * 0.05, ca[2] + nrm[2] * 0.05), (off[0], c2[1] + nrm[1] * 0.05, c2[2] + nrm[2] * 0.05),
                   (0.0, nrm[1] * 0.05, nrm[2] * 0.05), (0.002, 0.0, 0.0))
        ch.box((0.04, 0.02, 0.07), (x0, ys1 + 0.008, zf + 0.05))  # shock mount to the rear cross member
        ch.ring(0.062, 0.072, 0.03, "Z", (x0, y_out + 0.03, z_out - 0.02))  # sock clamp
        top = (x0, y_out + 0.03, z_out - 0.03)
        bot = (s * (CHUTE_X - 0.11), y_out + 0.08, SOCK_BOTTOM_Z)
        d = tuple(bot[i] - top[i] for i in range(3))
        dl = math.sqrt(sum(v * v for v in d))
        sock.cylinder(0.064, dl, tuple(v / dl for v in d), tuple((top[i] + bot[i]) / 2 for i in range(3)),
                      segments=20, radius_top=0.05)
    cho = b.part("distributor.overflow_chute", ch, (0.0, y_in, z_in), asm, "painted_steel", collision="trimesh",
                 source=doc(OSM, "1-16", "Section 1 Operations, Figure 1-11 Pin Overflow Area"),
                 note="Right and left overflow chutes (one registry ID, so one mesh) at the ends of the outside lanes; the "
                      "socks face each other so pins land on the transport band (OSM p.5-22 says at least 25 mm of sock above "
                      "the clamp). Pins jam here when dirty (GS-TS p.6-17). Positions and the sock path are figure estimates "
                      "or gameplay assumptions.")
    b.extra_mesh(cho, 1, sock, "pit_curtain")

    # -- distributor.transport_drive: round belt down to the transport band drive assembly ----------
    # The V-belt from the drive assembly to the band is ball_return.transport_band_drive_belt and the band's
    # V-pulley is in ball_return.assembly (ball_return.py), so neither is drawn here.
    td_len = Geo.loop_length((TBAND_X, yr, zs), (TBAND_X, ty, tz), TBAND_PULLEY_R)
    td_tiles = Geo.tiles_for(td_len, SCROLL_PITCH["round_belt"])
    tdg = Geo().loop_belt((TBAND_X, yr, zs), (TBAND_X, ty, tz), TBAND_PULLEY_R, TBAND_BELT_D, TBAND_BELT_D, "X",
                          tiles=td_tiles, reverse=TDRIVE_REVERSE)
    tdo = b.part("distributor.transport_drive", tdg, (TBAND_X, ty, tz), asm, "scroll_distributor_transport_drive", collision="convex",
                 source=doc(OSM, "5-7", "Section 5 Adjustments, Transport Band Drive Belt Tension Adjustment, Figure 5-5"),
                 note="Green round belt (1.54 m for 12 mm or 1.6 m for 15 mm belts, OSM p.5-7) from the rear shaft's "
                      "transport pulley to the transport band drive assembly (extra mesh: round-belt pulley, jackshaft and the "
                      "V-pulley that ball_return.transport_band_drive_belt wraps). The registry note places it under the "
                      "distributor; the figures put it at the outboard (left) end of the rear shaft. The drive assembly sits "
                      "behind the pit curtain; its height and place are gameplay assumptions.")
    tp = Geo().merge(pulley_geo((TBAND_X, ty, tz), TBAND_PULLEY_R, 0.03))
    tp.cylinder(VPULLEY_R, 0.016, "X", (BAND_PULLEY_X, ty, tz))
    tp.cylinder(0.01, abs(BAND_PULLEY_X - TBAND_X) + 0.022, "X", ((BAND_PULLEY_X + TBAND_X) / 2, ty, tz), segments=12)
    b.extra_mesh(tdo, 1, tp, "machined_steel")
    b.pivot(tdo, pivot("linear", "Z", 0.0, 1.6, "m", "stopped", R("distributor.transport_drive"),
                       note="A loop and its pulleys: Track 3 scrolls the belt, no action. Travel is one 15 mm round-belt length "
                            "(1.6 m, OSM p.5-7). A bind here keeps the rear shaft from turning the elevator (GS-TS p.6-12, EJ cause 3)."))
    b.scroll_loop("scroll_distributor_transport_drive", tdo, length=td_len, tiles=td_tiles,
                  travel=TDRIVE_TRAVEL, travel_source=TDRIVE_TRAVEL_SOURCE,
                  note="Green round belt, 1.54 m (12 mm) or 1.6 m (15 mm) when real (OSM p.5-7); the modelled loop differs.")
