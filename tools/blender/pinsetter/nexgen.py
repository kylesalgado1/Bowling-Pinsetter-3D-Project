"""nexgen.*: the Nexgen controller box on the front of the odd-lane (left) pinsetter.

OSM p.3-3 (Figure 3-1): one control box per lane pair, mounted on the front of the left pinsetter,
holding the CPU, I/O and High Voltage PCBs. The box is built from the Layout field
``nexgen_center`` / ``nexgen_size`` (figure estimate), and every feature on it is placed by scaling the
manual's own drawings of the box onto that size:

* top (TS p.6-4 Figure 6-1, OSM p.3-11): LCD display centred, LEFT LANE and RIGHT LANE SET/RESET
  keys either side of the MODE / ENTER / UP-DOWN keypad, one RUN/STOP toggle at each end. The
  simulator models the odd lane, so the single registry IDs (set, reset, stop/run) are the LEFT LANE
  controls; the right-lane twins are static detail on the assembly.
* lettering, as the figures print it on the hardware: on the top (TS Figure 6-1) the separate words
  RUN (behind each toggle) and STOP (in front of it), LEFT LANE and RIGHT LANE over the key groups,
  and SET, RESET, MODE and ENTER on the key faces; on the sides (OSM Figures 3-3 and 3-4) the headings
  LEFT MACHINE and RIGHT MACHINE, the number P1 to P28 above each connector, and OFF / ON at the main
  switch. "RUN/STOP" and "STOP/RUN" with a slash are callout wording only and are not modelled. The
  function captions under the connectors, CLASS 2 CIRCUITS / HAZARDOUS VOLTAGE, S2 MAIN POWER and
  POWER IN are not modelled. The LCD is its own material, ``nexgen_lcd``, for Track 3 to drive.
* left side (OSM p.3-5 Figure 3-3, "LEFT MACHINE"): connectors P1-P13, SW2 main power switch, P14
  AC power-in (P14 itself is power.supply_connections, built by controls_power.py).
* right side (OSM p.3-7 Figure 3-4, "RIGHT MACHINE"): connectors P15-P28.
* inside (OSM p.3-13 Figure 3-7): CPU PCB above the High Voltage PCB, an I/O PCB on each side,
  a ribbon between CPU and HV, a power filter low down; transformers under the box (OSM p.3-9).
* CPU fuses F1-F10 from OSM p.3-15 Figure 3-9; table motor CW/CCW (reversing) fuses F1/F3 of the
  left pinsetter from OSM p.3-18/3-19 Figure 3-10.

The housing is open at the front; its front cover is ``nexgen.assembly__mesh_01`` so the game can
remove it to reach the PCBs. Box orientation: the face drawn at the top of Figure 6-1 (mounting
bracket) is the back (+Y, toward the pit); the LEFT MACHINE side faces -X. Nothing here moves: every
nexgen.* registry entry is movable: false, so there are no pivots and no actions.
"""

from __future__ import annotations

from dataclasses import dataclass
from typing import Any

from bslib.build import Geo
from pinsetter.common import OSM, Ctx, doc, ref

Vec = tuple[float, float, float]

WALL = 0.004            # sheet-metal wall (gameplay_assumption)
PCB_T = 0.0025          # board thickness (gameplay_assumption)
STANDOFF = 0.015        # board standoff from the back wall (gameplay_assumption)
KEY_H = 0.004           # membrane key / button height above the bezel (gameplay_assumption)
BEZEL_H = 0.005         # raised keypad bezel on the top (gameplay_assumption)
TRANSFORMER_H = 0.07   # transformer height under the box (gameplay_assumption)
LABEL_T = 0.0005        # raised lettering thickness (gameplay_assumption)
P_LABEL_H = 0.005       # capital height of the P-numbers on the side faces (figure estimate, OSM Figures 3-3, 3-4)
HEADING_H = 0.008       # LEFT MACHINE / RIGHT MACHINE (figure estimate: about twice the P-numbers)
TOGGLE_LABEL_H = 0.006  # RUN and STOP on the box top (figure estimate, TS Figure 6-1)
LANE_LABEL_H = 0.002    # LEFT LANE / RIGHT LANE on the keypad (figure estimate, TS Figure 6-1)
LETTERING = (" Lettering is thin raised geometry in Blender's built-in font (materials label_light / label_dark), so it "
             "needs no texture: the wording and where each word sits come from the figure, the typeface, size and colour "
             "are gameplay assumptions.")
PLACED = (" Position: figure estimate, the manual's drawing scaled onto the Layout box envelope; size is a "
          "gameplay_assumption.")


@dataclass(frozen=True)
class NexgenBox:
    """The box envelope from Layout.nexgen_center / nexgen_size (figure estimate)."""

    cx: float
    cy: float
    cz: float
    w: float  # along X
    d: float  # along Y
    h: float  # along Z

    @property
    def x0(self) -> float:
        return self.cx - self.w / 2

    @property
    def x1(self) -> float:
        return self.cx + self.w / 2

    @property
    def y0(self) -> float:  # front face (toward the bowler)
        return self.cy - self.d / 2

    @property
    def y1(self) -> float:  # back face (toward the pinsetter)
        return self.cy + self.d / 2

    @property
    def z0(self) -> float:
        return self.cz - self.h / 2

    @property
    def z1(self) -> float:
        return self.cz + self.h / 2

    # -- the manual's drawings scaled onto the box (pixel coordinates of our 2.5x page renders) ---
    def top_xy(self, px: float, py: float) -> tuple[float, float]:
        """TS p.6-4 Figure 6-1 (top view; box drawn x 583-1135, y 200-450; image top = back)."""
        return (self.cx + (px - 859.0) / 552.0 * self.w, self.cy - (py - 325.0) / 250.0 * self.d)

    def left_yz(self, px: float, py: float) -> tuple[float, float]:
        """OSM p.3-5 Figure 3-3 (left side, face drawn x 630-830, y 530-1360; image left = back)."""
        return (self.y1 - (px - 630.0) / 200.0 * self.d, self.z1 - (py - 530.0) / 830.0 * self.h)

    def right_yz(self, px: float, py: float) -> tuple[float, float]:
        """OSM p.3-7 Figure 3-4 (right side, face drawn x 568-800, y 240-1335; image left = front)."""
        return (self.y0 + (px - 568.0) / 232.0 * self.d, self.z1 - (py - 240.0) / 1095.0 * self.h)

    def front_xz(self, px: float, py: float) -> tuple[float, float]:
        """OSM p.3-13 Figure 3-7 (internal front view, box drawn x 345-548, y 400-745)."""
        return (self.x0 + (px - 345.0) / 203.0 * self.w, self.z1 - (py - 400.0) / 345.0 * self.h)

    @property
    def pcb_front_y(self) -> float:
        """Component side of the boards mounted on the back wall."""
        return self.y1 - WALL - STANDOFF - PCB_T


def nexgen_box(L: Any) -> NexgenBox:
    cx, cy, cz = L.nexgen_center
    w, d, h = L.nexgen_size
    return NexgenBox(cx, cy, cz, w, d, h)


def p14_point(L: Any) -> Vec:
    """Centre of the P14 AC power-in receptacle on the left (-X) face (OSM p.3-5 Figure 3-3 item 14)."""
    bx = nexgen_box(L)
    y, z = bx.left_yz(733.0, 1305.0)
    return (bx.x0, y, z)


@dataclass(frozen=True)
class Board:
    """A PCB on the back wall: its rectangle in X/Z and the pixel frame of its own manual figure."""

    x0: float
    x1: float
    z0: float
    z1: float
    fig: tuple[float, float, float, float]  # board outline in the figure: px0, py0, px1, py1

    def at(self, px: float, py: float) -> tuple[float, float]:
        fx0, fy0, fx1, fy1 = self.fig
        return (self.x0 + (px - fx0) / (fx1 - fx0) * (self.x1 - self.x0),
                self.z1 - (py - fy0) / (fy1 - fy0) * (self.z1 - self.z0))

    def rect(self, px0: float, py0: float, px1: float, py1: float) -> tuple[float, float, float, float]:
        xa, za = self.at(px0, py0)
        xb, zb = self.at(px1, py1)
        return (min(xa, xb), min(za, zb), max(xa, xb), max(za, zb))


def _fuse(g: Geo, r: tuple[float, float, float, float], y_face: float) -> None:
    """A fuse holder on a board: base block plus the glass fuse along the holder's long axis."""
    xa, za, xb, zb = r
    g.box_between((xa, y_face - 0.005, za), (xb, y_face, zb))
    cx, cz = (xa + xb) / 2, (za + zb) / 2
    if (xb - xa) >= (zb - za):
        g.cylinder(0.0028, (xb - xa) * 0.8, "X", (cx, y_face - 0.0075, cz), segments=10)
    else:
        g.cylinder(0.0028, (zb - za) * 0.8, "Z", (cx, y_face - 0.0075, cz), segments=10)


def _block(g: Geo, r: tuple[float, float, float, float], y_face: float, depth: float, min_size: float = 0.004) -> None:
    """A component block standing ``depth`` off a board face (toward -Y)."""
    xa, za, xb, zb = r
    if xb - xa < min_size:
        m = (xa + xb) / 2
        xa, xb = m - min_size / 2, m + min_size / 2
    if zb - za < min_size:
        m = (za + zb) / 2
        za, zb = m - min_size / 2, m + min_size / 2
    g.box_between((xa, y_face - depth, za), (xb, y_face, zb))


def _side_connector(g: Geo, bx: NexgenBox, side: float, y: float, z: float, wy: float, hz: float) -> None:
    """A connector body on a side face (side -1 = left/-X, +1 = right/+X), protruding 15 mm."""
    x_face = bx.x0 if side < 0 else bx.x1
    xa, xb = (x_face - 0.015, x_face) if side < 0 else (x_face, x_face + 0.015)
    g.box_between((xa, y - max(wy, 0.008) / 2, z - max(hz, 0.008) / 2), (xb, y + max(wy, 0.008) / 2, z + max(hz, 0.008) / 2))


def _toggle(base: Vec, run_dir: float) -> tuple[Geo, Geo]:
    """A RUN/STOP toggle: plate and nut (body) and its bat leaning toward RUN (+Y back, Figure 6-1)."""
    x, y, z = base
    body = Geo().box((0.032, 0.045, 0.004), (x, y, z + 0.002))
    body.cylinder(0.007, 0.008, "Z", (x, y, z + 0.008), segments=16)
    bat = Geo().rod((x, y, z + 0.012), (x, y + run_dir * 0.007, z + 0.030), 0.0025, 10)
    bat.sphere(0.004, (x, y + run_dir * 0.007, z + 0.030), segments=10, rings=6)
    return body, bat


def build(ctx: Ctx) -> None:
    b, L = ctx.b, ctx.L
    bx = nexgen_box(L)
    x0, x1, y0, y1, z0, z1 = bx.x0, bx.x1, bx.y0, bx.y1, bx.z0, bx.z1
    cx, cy = bx.cx, bx.cy

    def R(cid: str, page: str | None = None) -> dict[str, object]:
        return ref(ctx, cid, page)

    fig61 = R("nexgen.diagnostic_display", "6-4")  # TS p.6-4 Figure 6-1, Top of Nexgen Controller

    # -- the housing: open-fronted box, mounting bracket and hangers -----------------------------
    g = Geo()
    g.box_between((x0, y1 - WALL, z0), (x1, y1, z1))                  # back wall
    g.box_between((x0, y0, z0), (x0 + WALL, y1, z1))                  # left (LEFT MACHINE) side
    g.box_between((x1 - WALL, y0, z0), (x1, y1, z1))                  # right (RIGHT MACHINE) side
    g.box_between((x0, y0, z1 - WALL), (x1, y1, z1))                  # top
    g.box_between((x0, y0, z0), (x1, y1, z0 + WALL))                  # bottom
    for x in (x0 + 0.006, x1 - 0.006):                                # front flanges the cover screws to
        g.box_between((x - 0.006, y0, z0), (x + 0.006, y0 + 0.008, z1))
    # Mounting channel behind the box, wider than it, as drawn at the back in Figure 6-1.
    g.box_between((x0 - 0.035, y1, z1 - 0.12), (x1 + 0.035, y1 + 0.005, z1 - 0.02))
    for x in (x0 - 0.035, x1 + 0.030):
        g.box_between((x, y1, z1 - 0.12), (x + 0.005, y1 + 0.035, z1 - 0.02))
    # Hanger straps up to the drive frame's front cross member (how the box is held is a
    # gameplay_assumption: the frame members in front of the machine at box height are not modelled).
    # They run up behind the channel and end in a tab bolted under the front cross member
    # (frame.py: y_front .. y_front + 0.04, top at frame_top_z, 0.04 tube).
    yf = L.y_front
    z_under = L.frame_top_z - 0.04
    for x in (cx - 0.12, cx + 0.12):  # strap spacing: gameplay_assumption
        g.box_between((x - 0.015, y1 + 0.005, z1 - 0.11), (x + 0.015, y1 + 0.010, z_under))
        g.box_between((x - 0.015, yf + 0.002, z_under - 0.005), (x + 0.015, yf + 0.038, z_under))
    # Height check against the manual's side view (kept in the note until Layout and the figures agree).
    tr_bottom = z0 - TRANSFORMER_H
    gap = tr_bottom - b.dim("ball.diameter")
    height_note = (f"Box height from Layout.nexgen_center/nexgen_size: z {z0:.3f}-{z1:.3f}, transformers down to z {tr_bottom:.3f} "
                   f"over the lane ({gap * 1000:.0f} mm above a ball). PREINST 10-095400-041 p.26 side view, scaled by its "
                   "printed 66 in and 17 in, gives roughly z 0.57-0.66 to 1.30-1.31 (figure estimate, two measurements) with "
                   "the 40 in L15-20 joint at mid-box; Detail A on the same page draws the joint above the box top. The two "
                   "drawings disagree; the side view also agrees with its own printed 66 in, 17 in and 40 in.")
    asm = b.part("nexgen.assembly", g, (cx, cy, z0), None, "controller_case", collision="trimesh",
                 source=doc(OSM, "3-3", "Section 3 Nexgen Electronics, General Information, Figure 3-1 Nexgen Controller Box Layout"),
                 note="Root of the Nexgen controller (registry parent_id null). One box per lane pair, on the front of the odd "
                      "(left) pinsetter (OSM p.3-3). Origin: bottom centre. Box envelope = Layout.nexgen_center/nexgen_size "
                      "(figure estimate); proportions of the top and sides follow TS Figure 6-1 and OSM Figures 3-3/3-4. "
                      "Open at the front: the cover is nexgen.assembly__mesh_01. Hanger straps to the drive frame and wall "
                      "thickness are gameplay assumptions. Lettering on the case (mesh_09, mesh_10): RUN and STOP at both "
                      "toggles, LEFT LANE / RIGHT LANE and the right-lane SET / RESET (TS p.6-4 Figure 6-1); LEFT MACHINE with "
                      "P2-P14 and OFF / ON (OSM p.3-5 Figure 3-3); RIGHT MACHINE with P15-P22 and P24-P28 (OSM p.3-7 "
                      "Figure 3-4)." + LETTERING + " " + height_note)

    # 01: front cover (removable by the game to reach the PCBs)
    cover = Geo().box_between((x0, y0 - WALL, z0), (x1, y0, z1))
    for z in (z0 + 0.03, z1 - 0.03):
        for x in (x0 + 0.006, x1 - 0.006):
            cover.cylinder(0.004, 0.003, "Y", (x, y0 - WALL - 0.0015, z), segments=10)
    b.extra_mesh(asm, 1, cover, "controller_case")

    # 02: raised keypad bezel on the top (Figure 6-1: x 720-995, y 240-440)
    bxa, bya = bx.top_xy(720, 440)
    bxb, byb = bx.top_xy(995, 240)
    bezel = Geo().box_between((bxa, bya, z1), (bxb, byb, z1 + BEZEL_H))
    b.extra_mesh(asm, 2, bezel, "plastic_black")
    zb = z1 + BEZEL_H

    # Lettering. Top face: reads left to right along +X with the letter tops toward the back (+Y), as
    # in TS Figure 6-1. Left (-X) face: reads toward the front (-Y); right (+X) face: toward the back.
    X_AXIS, Y_AXIS, Z_AXIS = (1.0, 0.0, 0.0), (0.0, 1.0, 0.0), (0.0, 0.0, 1.0)
    light = Geo()   # 09: light lettering on the case and the bezel (no registry owner of its own)
    dark = Geo()    # 10: dark lettering on the right-lane key faces

    def top_text(g: Geo, body: str, height: float, px: float, py: float, z: float) -> None:
        x, y = bx.top_xy(px, py)
        g.text(body, height, (x, y, z), X_AXIS, Y_AXIS, LABEL_T)

    def key_text_height(body: str, key_width: float) -> float:
        """Capital height that keeps the word inside the key face (built-in font: ~0.72 of the height per letter)."""
        return min(0.0032, 0.78 * key_width / (0.72 * len(body)))

    def side_text(g: Geo, side: float, body: str, height: float, y: float, z: float, align: str = "CENTER") -> None:
        if side < 0:
            g.text(body, height, (x0, y, z), (0.0, -1.0, 0.0), Z_AXIS, LABEL_T, align)
        else:
            g.text(body, height, (x1, y, z), Y_AXIS, Z_AXIS, LABEL_T, align)

    def p_label(g: Geo, side: float, number: int, pxa: float, pxb: float, pya: float) -> None:
        """'Pnn' centred just above a connector, as lettered on the box in OSM Figures 3-3 / 3-4."""
        ya, za = (bx.left_yz if side < 0 else bx.right_yz)(pxa, pya)
        yb, _ = (bx.left_yz if side < 0 else bx.right_yz)(pxb, pya)
        side_text(g, side, f"P{number}", P_LABEL_H, (ya + yb) / 2, za + 0.002 + P_LABEL_H / 2)

    # 03: right-lane SET and RESET keys (not registry components: the simulator models the odd lane)
    rk = Geo()
    for (px, py), word in zip(((940, 345), (940, 400)), ("SET", "RESET")):
        x, y = bx.top_xy(px, py)
        rk.cylinder(0.008, KEY_H, "Z", (x, y, zb + KEY_H / 2), segments=20)
        top_text(dark, word, key_text_height(word, 0.016), px, py, zb + KEY_H)
    b.extra_mesh(asm, 3, rk, "button_grey")
    # RUN behind and STOP in front of each toggle (two separate words, on the box top); LEFT LANE and
    # RIGHT LANE at the back of each key group, between the LCD and the SET key (on the bezel).
    for tpx in (677, 1037):
        top_text(light, "RUN", TOGGLE_LABEL_H, tpx, 288, z1)
        top_text(light, "STOP", TOGGLE_LABEL_H, tpx, 401, z1)
    top_text(light, "LEFT LANE", LANE_LABEL_H, 773, 327, zb)
    top_text(light, "RIGHT LANE", LANE_LABEL_H, 940, 327, zb)

    # 04/05: right-lane RUN/STOP toggle (plate and bat)
    rx, ry = bx.top_xy(1037, 340)
    rbody, rbat = _toggle((rx, ry, z1), 1.0)
    b.extra_mesh(asm, 4, rbody, "switch_body")
    b.extra_mesh(asm, 5, rbat, "switch_actuator")

    # 06: side connectors other than P1, P23 (registry components) and P14 (power.supply_connections)
    con = Geo()
    hy, hz = bx.left_yz(744, 563)
    side_text(light, -1.0, "LEFT MACHINE", HEADING_H, hy, hz)
    hy, hz = bx.right_yz(672, 273)
    side_text(light, 1.0, "RIGHT MACHINE", HEADING_H, hy, hz)
    left = [(793, 810, 590, 610), (725, 745, 662, 680), (783, 803, 662, 680), (705, 775, 740, 757),  # P2 P3 P4 P5
            (723, 763, 810, 825), (783, 810, 810, 825), (712, 752, 862, 878), (773, 810, 862, 878),  # P6 P7 P8 P9
            (668, 718, 993, 1010), (745, 795, 993, 1010), (673, 713, 1040, 1055), (712, 752, 1090, 1120)]  # P10-P13
    for number, (pxa, pxb, pya, pyb) in zip(range(2, 14), left):
        ya, za = bx.left_yz(pxa, pya)
        yb, zb2 = bx.left_yz(pxb, pyb)
        _side_connector(con, bx, -1.0, (ya + yb) / 2, (za + zb2) / 2, abs(ya - yb), abs(za - zb2))
        p_label(light, -1.0, number, pxa, pxb, pya)
    right = [(575, 620, 345, 362), (648, 692, 345, 362), (575, 620, 410, 425), (636, 690, 410, 425),   # P15-P18
             (617, 688, 480, 497), (577, 615, 595, 612), (654, 686, 595, 612), (577, 595, 672, 692),   # P19-P22
             (592, 655, 838, 852), (686, 752, 838, 852), (607, 645, 893, 915), (696, 745, 895, 912),   # P24-P27
             (648, 700, 960, 998)]                                                                      # P28
    right_numbers = (15, 16, 17, 18, 19, 20, 21, 22, 24, 25, 26, 27, 28)   # P23 is a registry component, below
    for number, (pxa, pxb, pya, pyb) in zip(right_numbers, right, strict=True):
        ya, za = bx.right_yz(pxa, pya)
        yb, zb2 = bx.right_yz(pxb, pyb)
        _side_connector(con, bx, 1.0, (ya + yb) / 2, (za + zb2) / 2, abs(ya - yb), abs(za - zb2))
        p_label(light, 1.0, number, pxa, pxb, pya)
    b.extra_mesh(asm, 6, con, "connector")

    # 07: the two I/O PCBs, on the inside of the side walls (OSM Figure 3-7 item 1)
    _, io_z1 = bx.front_xz(0, 420)
    _, io_z0 = bx.front_xz(0, 552)
    io = Geo()
    for x in (x0 + WALL + 0.010, x1 - WALL - 0.010 - PCB_T):
        io.box_between((x, y0 + 0.02, io_z0), (x + PCB_T, y1 - WALL - 0.02, io_z1))
    for x in (x0 + WALL, x1 - WALL - 0.010):  # standoffs
        for z in (io_z0 + 0.02, io_z1 - 0.02):
            io.box_between((x, cy - 0.004, z - 0.004), (x + 0.010, cy + 0.004, z + 0.004))
    b.extra_mesh(asm, 7, io, "pcb_green")

    # 08: two transformers under the box (OSM p.3-9) and the power filter (OSM Figure 3-7 item 5)
    tr = Geo()
    # Size and spacing are gameplay assumptions; the outer faces stay inside cx +- 0.10 so wiring.py's
    # foul/optical trigger cable (dropping from cx + 0.12) runs clear of them.
    for dx in (-0.055, 0.055):
        tr.box_between((cx + dx - 0.04, cy - 0.035, z0 - TRANSFORMER_H), (cx + dx + 0.04, cy + 0.045, z0))
    fxa, fza = bx.front_xz(492, 740)
    fxb, fzb = bx.front_xz(525, 727)
    tr.box_between((fxa, bx.pcb_front_y - 0.02, fza), (fxb, y1 - WALL, fzb + 0.01))
    b.extra_mesh(asm, 8, tr, "motor_housing")

    # -- top controls (TS Figure 6-1) -------------------------------------------------------------
    dxa, dya = bx.top_xy(770, 322)
    dxb, dyb = bx.top_xy(945, 262)
    dc = ((dxa + dxb) / 2, (dya + dyb) / 2, zb)
    lcd_w, lcd_d = abs(dxb - dxa), abs(dyb - dya)
    # The screen is one slab whose top face carries UVs 0-1 (U along +X, V toward the back), so a texture
    # reads the way TS Figure 6-1 prints the LCD text: left to right, tops of the letters toward the back.
    disp = Geo().panel((dc[0], dc[1], zb + 0.004), X_AXIS, Y_AXIS, lcd_w - 0.004, lcd_d - 0.004, 0.004)
    dsp = b.part("nexgen.diagnostic_display", disp, dc, asm, "nexgen_lcd", collision="box", source=fig61,
                 note="LCD on top of the box, centred between the LEFT LANE and RIGHT LANE keys (TS Figure 6-1; OSM p.3-12 item 7: "
                      "it shows the frame count, error codes and setup information for both pinsetters). Its screen is the only "
                      "user of the material nexgen_lcd, with UVs 0-1 across the window, so Track 3 can swap the texture or "
                      "the emission to show text; the figures draw two lines of text. The frame is mesh_01." + PLACED)
    frame_g = Geo()
    for (xa_, ya_, xb_, yb_) in ((dxa, dya, dxb, dya + 0.002), (dxa, dyb - 0.002, dxb, dyb),
                                 (dxa, dya + 0.002, dxa + 0.002, dyb - 0.002), (dxb - 0.002, dya + 0.002, dxb, dyb - 0.002)):
        frame_g.box_between((xa_, ya_, zb), (xb_, yb_, zb + 0.0045))
    b.extra_mesh(dsp, 1, frame_g, "plastic_black")
    b.drive_material("nexgen_lcd", dsp, "screen",
                     uv="U 0 to 1 left to right along +X, V 0 to 1 from the front edge to the back edge: a texture's top "
                        "edge is at the back of the box, as TS Figure 6-1 prints the LCD text",
                     size_m=[round(lcd_w - 0.004, 4), round(lcd_d - 0.004, 4)],
                     source=fig61,
                     note="Two lines of text in the figures (TS Figure 6-1 'FRMWRX < FRMWRX' over '0000000  0000000'); the "
                          "parts catalog LCD module inset (PARTS p.13M) draws 2 rows of 16 character cells, counted by eye "
                          "(figure estimate). Track 3 owns what it shows; the base colour is a gameplay_assumption.")

    def key(cid: str, word: str, px: float, py: float, mat: str, shape: str = "round") -> None:
        x, y = bx.top_xy(px, py)
        c = (x, y, zb)
        if shape == "round":
            kg = Geo().cylinder(0.008, KEY_H, "Z", (x, y, zb + KEY_H / 2), segments=20)
            face = 0.016
        else:
            kg = Geo().box((0.014, 0.014, KEY_H), (x, y, zb + KEY_H / 2))
            face = 0.014
        ko = b.part(cid, kg, c, asm, mat, collision="box", source=R(cid, "6-4"),
                    note=f"Membrane key on the keypad bezel, lettered {word} on its face (TS Figure 6-1; the lettering is "
                         "mesh_01)." + PLACED + LETTERING)
        lg = Geo()
        top_text(lg, word, key_text_height(word, face), px, py, zb + KEY_H)
        b.extra_mesh(ko, 1, lg, "label_dark")

    key("nexgen.set_button", "SET", 773, 345, "button_grey")
    key("nexgen.reset_button", "RESET", 773, 400, "button_grey")
    key("nexgen.mode_key", "MODE", 820, 372, "button_grey", "square")
    key("nexgen.enter_key", "ENTER", 895, 372, "button_grey", "square")
    ax, ay_up = bx.top_xy(858, 347)
    _, ay_dn = bx.top_xy(858, 395)
    arrows = Geo()
    arrows.prism([(-0.008, -0.006), (0.008, -0.006), (0.0, 0.008)], KEY_H, "Z", (ax, ay_up, zb + KEY_H / 2))
    arrows.prism([(-0.008, 0.006), (0.0, -0.008), (0.008, 0.006)], KEY_H, "Z", (ax, ay_dn, zb + KEY_H / 2))
    b.part("nexgen.arrow_keys", arrows, (ax, (ay_up + ay_dn) / 2, zb), asm, "button_grey", collision="box",
           source=R("nexgen.arrow_keys", "6-4"), note="UP and DOWN arrow keys (one registry component), TS Figure 6-1 item 3." + PLACED)

    sx, sy = bx.top_xy(677, 340)
    sbody, sbat = _toggle((sx, sy, z1), 1.0)
    srs = b.part("nexgen.stop_run_switch", sbody, (sx, sy, z1), asm, "switch_body", collision="convex",
                 source=R("nexgen.stop_run_switch", "6-4"),
                 note="LEFT LANE (odd) RUN/STOP toggle at the left end of the top (TS Figure 6-1; OSM p.3-12 item 5). Shown in RUN "
                      "(toward the back, where Figure 6-1 prints RUN). Registry movable: false, so no pivot: Godot switches state." + PLACED)
    b.extra_mesh(srs, 1, sbat, "switch_actuator")

    # -- left (LEFT MACHINE) side: P1, SW2 main switch --------------------------------------------
    p1ya, p1za = bx.left_yz(715, 600)
    p1yb, p1zb = bx.left_yz(790, 618)
    p1 = Geo()
    _side_connector(p1, bx, -1.0, (p1ya + p1yb) / 2, (p1za + p1zb) / 2, abs(p1ya - p1yb), abs(p1za - p1zb))
    p1c = (x0, (p1ya + p1yb) / 2, (p1za + p1zb) / 2)
    p1o = b.part("nexgen.connector_p1", p1, p1c, asm, "connector", collision="box",
           source=doc(OSM, "3-5", "Section 3 Nexgen Electronics, Nexgen Controller Box, Figure 3-3 Left Side View, item 1"),
           note="P1 (right side function switches, trouble light and ball door of the odd-lane pinsetter), top of the LEFT "
                "MACHINE side (OSM p.3-6 item 1). GS-TS names 'P-1/P-23 on the Nexgen Controller' for the OOR switch wiring "
                "(p.6-8, code P0 cause 2) and the A switch wiring (p.6-9, code 60 cause 2), which matches OSM P1/P23. "
                "The 'P1' lettered above it on the box (Figure 3-3) is mesh_01." + PLACED + LETTERING)
    p1l = Geo()
    p_label(p1l, -1.0, 1, 715, 790, 600)
    b.extra_mesh(p1o, 1, p1l, "label_light")

    swy, swz = bx.left_yz(733, 1190)
    sw = Geo().box_between((x0 - 0.006, swy - 0.040, swz - 0.040), (x0, swy + 0.040, swz + 0.040))
    sw.cylinder(0.030, 0.020, "X", (x0 - 0.016, swy, swz), segments=32)
    msw = b.part("nexgen.main_switch", sw, (x0, swy, swz), asm, "switch_body", collision="convex",
                 source=doc(OSM, "3-5", "Section 3 Nexgen Electronics, Nexgen Controller Box, Figure 3-3 Left Side View, item 15 SW2"),
                 note="SW2 Main Power Switch (the TS p.6-14 'Nexgen Controller main switch'), rotary, low on the LEFT MACHINE side "
                      "(OSM p.3-6 item 15: off disables both pinsetters "
                      "and the ball accelerator). Handle (mesh_01) shown at ON, toward the front (Figure 3-3 prints ON on that side). "
                      "Registry movable: false, so no pivot: Godot switches state." + PLACED)
    handle = Geo().box_between((x0 - 0.034, swy - 0.034, swz - 0.007), (x0 - 0.026, swy + 0.004, swz + 0.007))
    b.extra_mesh(msw, 1, handle, "switch_actuator")
    # OFF above the switch plate and ON on its front side, as lettered on the box in OSM Figure 3-3
    side_text(light, -1.0, "OFF", 0.004, swy, swz + 0.040 + 0.003 + 0.002)
    side_text(light, -1.0, "ON", 0.004, swy - 0.040 - 0.004, swz, "LEFT")
    # P14 above the AC power-in inlet (the inlet itself is power.supply_connections__mesh_01, controls_power.py)
    _, p14y, p14z = p14_point(L)
    side_text(light, -1.0, "P14", P_LABEL_H, p14y, p14z + 0.028 + 0.002 + P_LABEL_H / 2)

    # -- right (RIGHT MACHINE) side: P23 --------------------------------------------------------
    p23ya, p23za = bx.right_yz(622, 672)
    p23yb, p23zb = bx.right_yz(688, 692)
    p23 = Geo()
    _side_connector(p23, bx, 1.0, (p23ya + p23yb) / 2, (p23za + p23zb) / 2, abs(p23ya - p23yb), abs(p23za - p23zb))
    p23o = b.part("nexgen.connector_p23", p23, (x1, (p23ya + p23yb) / 2, (p23za + p23zb) / 2), asm, "connector", collision="box",
           source=doc(OSM, "3-7", "Section 3 Nexgen Electronics, Nexgen Controller Box, Figure 3-4 Right Side View, item 9"),
           note="P23 (right side function solenoids and switches of the even-lane pinsetter), RIGHT MACHINE side (OSM p.3-8 item 9). "
                "The 'P23' lettered above it on the box (Figure 3-4) is mesh_01." + PLACED + LETTERING)
    p23l = Geo()
    p_label(p23l, 1.0, 23, 622, 688, 672)
    b.extra_mesh(p23o, 1, p23l, "label_light")

    # -- CPU PCB (upper) with its fuses and cables ----------------------------------------------
    yf_pcb = bx.pcb_front_y
    cxa, cza = bx.front_xz(380, 552)
    cxb, czb = bx.front_xz(510, 420)
    cpu_b = Board(cxa, cxb, cza, czb, (350.0, 505.0, 1038.0, 1192.0))  # OSM Figure 3-9 board outline
    cpu = Geo().box_between((cxa, yf_pcb, cza), (cxb, yf_pcb + PCB_T, czb))
    for x in (cxa + 0.01, cxb - 0.01):
        for z in (cza + 0.01, czb - 0.01):
            cpu.cylinder(0.003, STANDOFF, "Y", (x, yf_pcb + PCB_T + STANDOFF / 2, z), segments=8)
    cpu_c = ((cxa + cxb) / 2, yf_pcb, (cza + czb) / 2)
    cpu_o = b.part("nexgen.cpu_pcb", cpu, cpu_c, asm, "pcb_green", collision="box",
                   source=doc(OSM, "3-13", "Section 3 Nexgen Electronics, Internal, Figure 3-7 item 3"),
                   note="CPU PCB on the back wall, upper part of the box (OSM Figure 3-7); component layout from Figure 3-9." + PLACED)
    jc = Geo()
    cpu_conns = {"J1": (573, 508, 665, 515), "J2": (670, 508, 727, 515), "J3": (750, 510, 785, 527),
                 "J4": (352, 560, 375, 722), "J8": (352, 765, 377, 930), "J13": (352, 970, 377, 1135),
                 "J5": (1013, 560, 1038, 722), "J9": (1015, 767, 1038, 928), "J14": (1015, 970, 1038, 1132),
                 "J11": (633, 1015, 753, 1035), "J15": (647, 1160, 745, 1170)}
    for r in cpu_conns.values():
        _block(jc, cpu_b.rect(*r), yf_pcb, 0.008)
    b.extra_mesh(cpu_o, 1, jc, "connector")

    fz = Geo()
    cpu_fuses = [(800, 515, 818, 572), (800, 615, 817, 672), (800, 683, 817, 740), (580, 777, 595, 835),  # F1-F4
                 (800, 777, 817, 835), (582, 862, 597, 920), (582, 953, 597, 1010), (632, 968, 690, 985),  # F5-F8
                 (582, 1018, 597, 1077), (582, 1127, 597, 1185)]                                          # F9-F10
    for r in cpu_fuses:
        _fuse(fz, cpu_b.rect(*r), yf_pcb)
    fc = cpu_b.at(700, 850)
    b.part("nexgen.cpu_fuse", fz, (fc[0], yf_pcb, fc[1]), cpu_o, "fuse", collision="convex",
           source=doc(OSM, "3-15", "Section 3 Nexgen Electronics, CPU PCB, Figure 3-9 (F1-F10)"),
           note="The ten DC/AC supply fuses F1-F10 in their holders, placed from OSM Figure 3-9 (all 250 V 3.15 A fast blow, "
                "OSM p.3-15). One registry component, one object; which fuse protects what is in OSM p.3-17 Table 2." + PLACED)

    # -- High Voltage PCB (lower) with the reversing fuses ---------------------------------------
    hxa, hza = bx.front_xz(372, 720)
    hxb, hzb = bx.front_xz(522, 588)
    hv_b = Board(hxa, hxb, hza, hzb, (298.0, 373.0, 988.0, 1146.0))  # OSM Figure 3-10 board outline
    hv = Geo().box_between((hxa, yf_pcb, hza), (hxb, yf_pcb + PCB_T, hzb))
    for x in (hxa + 0.01, hxb - 0.01):
        for z in (hza + 0.01, hzb - 0.01):
            hv.cylinder(0.003, STANDOFF, "Y", (x, yf_pcb + PCB_T + STANDOFF / 2, z), segments=8)
    hv_c = ((hxa + hxb) / 2, yf_pcb, (hza + hzb) / 2)
    hv_o = b.part("nexgen.hv_pcb", hv, hv_c, asm, "pcb_green", collision="box",
                  source=doc(OSM, "3-13", "Section 3 Nexgen Electronics, Internal, Figure 3-7 item 4"),
                  note="High Voltage PCB below the CPU (OSM Figure 3-7): 3-phase entry, motor and pin light power relays "
                       "(OSM p.3-18/3-19). Component layout from Figure 3-10." + PLACED)
    relays = Geo()
    for r in ((537, 573, 610, 605), (667, 573, 745, 605), (537, 760, 610, 792), (668, 778, 748, 808),  # LS1-LS4
              (523, 948, 603, 978), (674, 975, 750, 1010),                                              # LS5-LS6
              (550, 640, 580, 712), (690, 620, 718, 690), (546, 832, 576, 902), (690, 820, 716, 892),   # L1-L4
              (580, 995, 605, 1063), (685, 1032, 713, 1098)):                                           # L5-L6
        _block(relays, hv_b.rect(*r), yf_pcb, 0.018)
    b.extra_mesh(hv_o, 1, relays, "plastic_black")
    hvc = Geo()
    for r in ((583, 427, 700, 445),                                                  # J3 motor/pin light control
              (338, 420, 357, 432), (325, 486, 345, 498), (328, 543, 345, 572),     # left power connectors
              (935, 388, 957, 400), (950, 446, 970, 458), (950, 500, 970, 527),     # right power connectors
              (333, 868, 355, 880), (333, 938, 355, 950), (327, 1000, 349, 1035), (326, 1103, 347, 1115),
              (947, 815, 970, 827), (935, 866, 957, 878), (947, 942, 969, 980), (938, 1058, 962, 1070),
              (545, 1000, 572, 1052), (565, 1085, 620, 1137), (715, 1130, 773, 1142)):
        _block(hvc, hv_b.rect(*r), yf_pcb, 0.012)
    b.extra_mesh(hv_o, 2, hvc, "connector")
    other = Geo()
    for r in ((857, 668, 948, 683), (858, 712, 948, 729), (407, 1105, 466, 1122), (815, 1104, 875, 1121)):  # F2 F4 F5 F6
        _fuse(other, hv_b.rect(*r), yf_pcb)
    b.extra_mesh(hv_o, 3, other, "fuse")

    rf = Geo()
    for r in ((328, 656, 420, 673), (330, 705, 418, 722)):  # F1 (CW) and F3 (CCW) of the left pinsetter
        _fuse(rf, hv_b.rect(*r), yf_pcb)
    rfc = hv_b.at(374, 689)
    b.part("nexgen.reversing_fuse", rf, (rfc[0], yf_pcb, rfc[1]), hv_o, "fuse", collision="convex",
           source=R("nexgen.reversing_fuse", "6-10"),
           note="GS-TS p.6-10 (codes 70/71): 'Reversing fuses on Nexgen High Voltage PCB'. Modelled as the table motor CW fuse "
                "F1 and CCW fuse F3 of the left (odd-lane) pinsetter, 250 V 8.0 A fast blow, on the left of "
                "the HV PCB (OSM p.3-19 items 4-5, Figure 3-10). The right pinsetter's F2/F4 and the pin light fuses F5/F6 are "
                "static detail on nexgen.hv_pcb__mesh_03. Mapping the TS 'reversing fuses' (p.6-10, causes of codes 70/71, with "
                "the table motor) to these table motor CW/CCW fuses is an inference." + PLACED)

    # -- CPU PCB cables: ribbons to the HV PCB, both I/O PCBs and the top panel -------------------
    yc = yf_pcb - 0.012

    def cpu_pt(px: float, py: float) -> Vec:
        x, z = cpu_b.at(px, py)
        return (x, yc, z)

    j15 = cpu_pt(696, 1165)
    j3x, j3z = hv_b.at(641, 436)
    cab = Geo()
    cab.polyline_tube([(j15[0], yf_pcb - 0.008, j15[2]), j15, (j15[0], yc, (j15[2] + j3z) / 2 + 0.01), (j3x, yc, j3z + 0.01),
                       (j3x, yf_pcb - 0.012, j3z)], 0.004, 8)
    io_left_x = x0 + WALL + 0.010 - 0.004
    io_right_x = x1 - WALL - 0.010 - PCB_T + 0.004
    for (px, py), xt in (((364, 640), io_left_x), ((364, 848), io_left_x), ((364, 1052), io_left_x),
                         ((1026, 640), io_right_x), ((1026, 848), io_right_x), ((1026, 1050), io_right_x)):
        p = cpu_pt(px, py)
        cab.polyline_tube([(p[0], yf_pcb - 0.008, p[2]), p, (xt, yc, p[2])], 0.003, 8)
    for px in (619, 698, 767):
        p = cpu_pt(px, 512)
        cab.polyline_tube([(p[0], yf_pcb - 0.008, p[2]), p, (p[0], yc, z1 - WALL - 0.004)], 0.003, 8)
    b.part("nexgen.cables", cab, cpu_c, cpu_o, "wire_grey", collision=None,
           source=doc(OSM, "3-16", "Section 3 Nexgen Electronics, CPU PCB, items 1-6 and 14 (J1-J5, J8, J9, J13-J15)"),
           note="Interconnecting cables from the CPU PCB: J15 to the HV PCB J3 (motor/pin light control), J4/J8/J13 and "
                "J5/J9/J14 to the two I/O PCBs, J1-J3 up to the LCD, keypad and stop/run switches on the top (OSM p.3-16, "
                "p.3-19 item 1). Routes are gameplay assumptions. Non-collidable (asset_manifest).")

    # 09 / 10: the lettering that sits on the case, the bezel and the right-lane keys
    b.extra_mesh(asm, 9, light, "label_light")
    b.extra_mesh(asm, 10, dark, "label_dark")

    ctx.notes.append(f"nexgen: box x {x0:.3f}..{x1:.3f}, y {y0:.3f}..{y1:.3f}, z {z0:.3f}..{z1:.3f}")
