"""Draws the game's own lettering: one line of constant width with round ends, the way a pantograph
cuts a legend plate. Every glyph is a skeleton of lines and arcs, so one drawing gives all weights
and the stencil used for the large painted numerals.

Run: uv run --no-project --with shapely --with fonttools --with numpy python tools/make_typeface.py
Output: fonts/BackEnd-{Regular,Bold,Stencil}.ttf. Drawn for this project, so no licence applies.
"""

from __future__ import annotations

import math
from pathlib import Path

import numpy as np
from fontTools.feaLib.builder import addOpenTypeFeaturesFromString
from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen
from shapely import affinity
from shapely.geometry import LineString, MultiPolygon, Point, Polygon, box
from shapely.ops import unary_union

Stroke = list[tuple[float, float]]
UNIT = 100  # one drawing unit; capitals are 7 units high
CAP, XH, ASC, DESC = 7.0, 5.0, 7.0, -2.0
OUT = Path(__file__).resolve().parent.parent / "fonts"


def arc(cx: float, cy: float, rx: float, ry: float, start: float, end: float) -> Stroke:
    """From start to end in degrees, counter-clockwise when end > start."""
    n = max(3, int(abs(end - start) / 6))
    return [(cx + rx * math.cos(math.radians(a)), cy + ry * math.sin(math.radians(a))) for a in np.linspace(start, end, n)]


def cubic(a, b, c, d, n: int = 18) -> Stroke:
    t = np.linspace(0, 1, n)[:, None]
    p = (1 - t) ** 3 * np.array(a) + 3 * (1 - t) ** 2 * t * np.array(b) + 3 * (1 - t) * t**2 * np.array(c) + t**3 * np.array(d)
    return [tuple(q) for q in p]


def pill(x0: float, y0: float, x1: float, y1: float) -> Stroke:
    """A closed upright pill, the shape of every round letter."""
    r = (x1 - x0) / 2
    cx = (x0 + x1) / 2
    return arc(cx, y1 - r, r, r, 0, 180) + arc(cx, y0 + r, r, r, 180, 360) + [(x1, y1 - r)]


def ring(cx: float, cy: float, rx: float, ry: float) -> Stroke:
    return arc(cx, cy, rx, ry, 0, 360)


def flip(strokes: list, cx: float, cy: float) -> list:
    return [[(2 * cx - x, 2 * cy - y) for x, y in s] for s in strokes]


def move(strokes: list, dx: float, dy: float = 0.0, k: float = 1.0) -> list:
    return [[(x * k + dx, y * k + dy) for x, y in s] for s in strokes]


DOT = "dot"  # a stroke of one point becomes a round dot


def skeletons() -> dict[str, list]:
    g: dict[str, list] = {}
    c = 2.2  # half the width of a round capital
    g["A"] = [[(0, 0), (2.3, 7), (4.6, 0)], [(0.7, 2.1), (3.9, 2.1)]]
    g["B"] = [[(0, 0), (0, 7), (2.3, 7)] + arc(2.3, 5.3, 1.7, 1.7, 90, -90) + [(0, 3.6)], [(2.3, 3.6)] + arc(2.5, 1.8, 1.8, 1.8, 90, -90) + [(0, 0)]]
    g["C"] = [arc(c, 7 - c, c, c, 14, 180) + arc(c, c, c, c, 180, 346)]
    g["D"] = [[(0, 0), (0, 7), (1.9, 7)] + arc(1.9, 4.5, 2.5, 2.5, 90, 0) + arc(1.9, 2.5, 2.5, 2.5, 0, -90) + [(0, 0)]]
    g["E"] = [[(3.8, 7), (0, 7), (0, 0), (3.8, 0)], [(0, 3.6), (3.2, 3.6)]]
    g["F"] = [[(3.8, 7), (0, 7), (0, 0)], [(0, 3.5), (3.2, 3.5)]]
    g["G"] = [arc(c, 7 - c, c, c, 14, 180) + arc(c, c, c, c, 180, 360) + [(4.4, 3.2), (2.6, 3.2)]]
    g["H"] = [[(0, 0), (0, 7)], [(4.3, 0), (4.3, 7)], [(0, 3.6), (4.3, 3.6)]]
    g["I"] = [[(0, 0), (0, 7)]]
    g["J"] = [[(3.4, 7), (3.4, 1.7)] + arc(1.7, 1.7, 1.7, 1.7, 0, -172)]
    g["K"] = [[(0, 0), (0, 7)], [(4.2, 7), (0, 2.6)], [(1.5, 4.17), (4.4, 0)]]
    g["L"] = [[(0, 7), (0, 0), (3.6, 0)]]
    g["M"] = [[(0, 0), (0, 7), (2.75, 2.0), (5.5, 7), (5.5, 0)]]
    g["N"] = [[(0, 0), (0, 7), (4.4, 0), (4.4, 7)]]
    g["O"] = [pill(0, 0, 4.6, 7)]
    g["P"] = [[(0, 0), (0, 7), (2.3, 7)] + arc(2.3, 5.1, 1.9, 1.9, 90, -90) + [(0, 3.2)]]
    g["Q"] = [pill(0, 0, 4.6, 7), [(2.7, 1.9), (4.9, -0.5)]]
    g["R"] = g["P"] + [[(2.2, 3.2), (4.3, 0)]]
    g["S"] = [arc(2.15, 5.25, 1.95, 1.75, 22, 270) + arc(2.15, 1.75, 2.05, 1.75, 90, -158)]
    g["T"] = [[(0, 7), (4.6, 7)], [(2.3, 7), (2.3, 0)]]
    g["U"] = [[(0, 7), (0, c)] + arc(c, c, c, c, 180, 360) + [(4.4, 7)]]
    g["V"] = [[(0, 7), (2.3, 0), (4.6, 7)]]
    g["W"] = [[(0, 7), (1.6, 0), (3.2, 5.6), (4.8, 0), (6.4, 7)]]
    g["X"] = [[(0, 7), (4.4, 0)], [(4.4, 7), (0, 0)]]
    g["Y"] = [[(0, 7), (2.25, 3.2), (4.5, 7)], [(2.25, 3.2), (2.25, 0)]]
    g["Z"] = [[(0.1, 7), (4.2, 7), (0, 0), (4.3, 0)]]

    # Figures share one width. A flat-topped 3 and an open 4 keep them apart when half worn away.
    g["0"] = [pill(0, 0, 4.2, 7)]
    g["1"] = [[(0.7, 5.5), (2.3, 7), (2.3, 0)]]
    g["2"] = [arc(2.1, 5.0, 2.0, 2.0, 168, -28) + [(0, 0), (4.2, 0)]]
    g["3"] = [[(0.3, 7), (4.0, 7), (1.9, 4.25)] + arc(2.05, 2.12, 2.12, 2.12, 92, -152)]
    g["4"] = [[(2.7, 7), (0, 2.0), (4.4, 2.0)], [(3.3, 4.0), (3.3, 0)]]
    g["5"] = [[(3.9, 7), (0.6, 7), (0.3, 3.75)] + arc(2.0, 2.2, 2.2, 2.2, 132, -150)]
    g["6"] = [[(3.4, 7)] + cubic((3.4, 7), (1.3, 6.4), (0, 4.6), (0, 2.2)) + arc(2.1, 2.1, 2.1, 2.1, 180, 540)]
    g["7"] = [[(0, 7), (4.1, 7), (1.4, 0)]]
    g["8"] = [ring(2.1, 5.3, 1.75, 1.7), ring(2.1, 1.8, 2.1, 1.8)]
    g["9"] = flip(g["6"], 2.1, 3.5)

    r, w = 1.85, 3.7
    top, low = XH - r, r
    bowl = [pill(0, 0, w, XH)]
    g["a"] = bowl + [[(w, XH), (w, 0)]]
    g["b"] = [[(0, ASC), (0, 0)]] + bowl
    g["c"] = [arc(r, top, r, r, 24, 180) + arc(r, low, r, r, 180, 336)]
    g["d"] = bowl + [[(w, ASC), (w, 0)]]
    g["e"] = [[(0, 2.6), (w, 2.6), (w, top)] + arc(r, top, r, r, 0, 180) + arc(r, low, r, r, 180, 326)]
    g["f"] = [[(2.7, 7)] + arc(2.2, 5.6, 1.4, 1.4, 90, 180) + [(0.8, 0)], [(0, 4.7), (2.4, 4.7)]]
    g["g"] = bowl + [[(w, XH), (w, -0.3)] + arc(r, -0.3, r, 1.7, 0, -150)]
    g["h"] = [[(0, ASC), (0, 0)], [(0, top)] + arc(r, top, r, r, 180, 0) + [(w, 0)]]
    g["i"] = [[(0, XH), (0, 0)], [(0, 6.75)]]
    g["j"] = [[(1.1, XH), (1.1, -0.7)] + arc(-0.1, -0.7, 1.2, 1.3, 0, -90) + [(-0.5, -2.0)], [(1.1, 6.75)]]
    g["k"] = [[(0, ASC), (0, 0)], [(3.4, XH), (0, 1.8)], [(1.25, 2.98), (3.6, 0)]]
    g["l"] = [[(0, ASC), (0, 1.2)] + arc(1.2, 1.2, 1.2, 1.2, 180, 270) + [(1.4, 0)]]
    m = 1.6
    g["m"] = [[(0, XH), (0, 0)], [(0, XH - m)] + arc(m, XH - m, m, m, 180, 0) + [(2 * m, 0)], [(2 * m, XH - m)] + arc(3 * m, XH - m, m, m, 180, 0) + [(4 * m, 0)]]
    g["n"] = [[(0, XH), (0, 0)], [(0, top)] + arc(r, top, r, r, 180, 0) + [(w, 0)]]
    g["o"] = bowl
    g["p"] = [[(0, XH), (0, DESC)]] + bowl
    g["q"] = bowl + [[(w, XH), (w, DESC)]]
    g["r"] = [[(0, XH), (0, 0)], [(0, top)] + arc(r, top, r, r, 180, 62)]
    g["s"] = [arc(1.7, 3.75, 1.5, 1.25, 26, 270) + arc(1.7, 1.25, 1.65, 1.25, 90, -156)]
    g["t"] = [[(0.9, 6.5), (0.9, 1.3)] + arc(2.2, 1.3, 1.3, 1.3, 180, 270) + [(2.7, 0)], [(0, 4.9), (2.6, 4.9)]]
    g["u"] = [[(0, XH), (0, r)] + arc(r, r, r, r, 180, 360) + [(w, XH)], [(w, XH), (w, 0)]]
    g["v"] = [[(0, XH), (1.9, 0), (3.8, XH)]]
    g["w"] = [[(0, XH), (1.3, 0), (2.7, 4.1), (4.1, 0), (5.4, XH)]]
    g["x"] = [[(0, XH), (3.6, 0)], [(3.6, XH), (0, 0)]]
    g["y"] = [[(0, XH), (1.95, 0.1)], [(3.8, XH), (1.95, 0.1)] + cubic((1.95, 0.1), (1.4, -1.4), (1.1, -2.0), (0, -2.0), 8)]
    g["z"] = [[(0.1, XH), (3.5, XH), (0, 0), (3.6, 0)]]

    g["."] = [[(0, 0.12)]]
    g[","] = [[(0.3, 0.15), (-0.15, -1.1)]]
    g[":"] = [[(0, 0.6)], [(0, 3.9)]]
    g[";"] = [[(0.3, 0.6), (-0.15, -0.7)], [(0.3, 3.9)]]
    g["!"] = [[(0, 7), (0, 2.3)], [(0, 0.12)]]
    g["?"] = [arc(1.8, 5.2, 1.8, 1.8, 165, -60) + [(1.8, 2.7), (1.8, 2.3)], [(1.8, 0.12)]]
    g["'"] = [[(0, 7), (0, 5.2)]]
    g['"'] = [[(0, 7), (0, 5.2)], [(1.5, 7), (1.5, 5.2)]]
    g["("] = [arc(3.3, 3.2, 3.3, 5.2, 128, 232)]
    g[")"] = [arc(-3.3, 3.2, 3.3, 5.2, 52, -52)]
    g["["] = [[(1.5, 7.6), (0, 7.6), (0, -1.2), (1.5, -1.2)]]
    g["]"] = [[(0, 7.6), (1.5, 7.6), (1.5, -1.2), (0, -1.2)]]
    g["{"] = [[(1.9, 7.6)] + cubic((1.9, 7.6), (0.2, 7.6), (1.7, 3.2), (0, 3.2)) + cubic((0, 3.2), (1.7, 3.2), (0.2, -1.2), (1.9, -1.2))]
    g["}"] = [[(-x, y) for x, y in g["{"][0]]]
    g["/"] = [[(0, -0.8), (3.0, 7.6)]]
    g["\\"] = [[(0, 7.6), (3.0, -0.8)]]
    g["|"] = [[(0, 7.8), (0, -1.6)]]
    g["-"] = [[(0, 3.2), (2.3, 3.2)]]
    g["–"] = [[(0, 3.2), (3.6, 3.2)]]
    g["—"] = [[(0, 3.2), (6.0, 3.2)]]
    g["_"] = [[(0, -1.2), (4.2, -1.2)]]
    g["+"] = [[(0, 3.3), (4.0, 3.3)], [(2.0, 5.3), (2.0, 1.3)]]
    g["="] = [[(0, 4.3), (4.0, 4.3)], [(0, 2.3), (4.0, 2.3)]]
    g["<"] = [[(3.4, 5.9), (0, 3.3), (3.4, 0.7)]]
    g[">"] = [[(0, 5.9), (3.4, 3.3), (0, 0.7)]]
    g["*"] = [[(1.6 + 1.6 * math.cos(math.radians(a)), 5.4 + 1.6 * math.sin(math.radians(a))), (1.6 - 1.6 * math.cos(math.radians(a)), 5.4 - 1.6 * math.sin(math.radians(a)))] for a in (90, 30, 150)]
    g["#"] = [[(1.1, 0), (1.9, 7)], [(3.3, 0), (4.1, 7)], [(0.2, 2.2), (4.7, 2.2)], [(0.5, 4.8), (5.0, 4.8)]]
    g["%"] = [[(0.7, 0), (4.9, 7)], ring(1.2, 5.6, 1.2, 1.4), ring(4.4, 1.4, 1.2, 1.4)]
    g["&"] = [[(4.8, 0), (1.0, 4.7)] + arc(1.95, 5.6, 1.35, 1.4, 215, -20) + [(3.0, 4.6), (1.0, 3.3)] + arc(1.8, 1.7, 1.8, 1.7, 120, 290) + [(3.4, 0.9), (4.6, 3.0)]]
    g["@"] = [arc(3.2, 2.9, 3.2, 3.6, 0, 305), ring(3.0, 2.9, 1.4, 1.7), [(4.5, 4.6), (4.5, 2.2)] + arc(5.45, 2.2, 0.95, 1.0, 180, 360) + [(6.4, 2.9)]]
    g["$"] = g["S"] + [[(2.15, 8.0), (2.15, -1.0)]]
    g["^"] = [[(0, 4.4), (1.6, 7), (3.2, 4.4)]]
    g["~"] = [cubic((0, 2.7), (1.0, 4.6), (2.6, 1.7), (3.9, 3.7))]
    g["`"] = [[(0, 7), (0.9, 5.7)]]
    g["°"] = [ring(1.05, 5.9, 1.05, 1.1)]
    g["·"] = [[(0, 3.2)]]
    g["•"] = [[(0.5, 3.2)], ring(0.5, 3.2, 0.42, 0.42)]
    g["…"] = [[(0, 0.12)], [(2.1, 0.12)], [(4.2, 0.12)]]
    g["×"] = [[(0, 5.0), (3.4, 1.6)], [(3.4, 5.0), (0, 1.6)]]
    g["÷"] = [[(0, 3.3), (4.0, 3.3)], [(2.0, 5.3)], [(2.0, 1.3)]]
    g["±"] = [[(0, 4.1), (4.0, 4.1)], [(2.0, 6.1), (2.0, 2.1)], [(0, 0.4), (4.0, 0.4)]]
    g["≥"] = [[(0, 6.6), (3.4, 4.4), (0, 2.2)], [(0, 0.4), (3.4, 0.4)]]
    g["≤"] = [[(3.4, 6.6), (0, 4.4), (3.4, 2.2)], [(0, 0.4), (3.4, 0.4)]]
    g["→"] = [[(0, 3.3), (5.4, 3.3)], [(3.4, 5.4), (5.4, 3.3), (3.4, 1.2)]]
    g["←"] = [[(5.4, 3.3), (0, 3.3)], [(2.0, 5.4), (0, 3.3), (2.0, 1.2)]]
    g["↑"] = [[(2.1, 0.3), (2.1, 6.6)], [(0, 4.5), (2.1, 6.6), (4.2, 4.5)]]
    g["↓"] = [[(2.1, 6.6), (2.1, 0.3)], [(0, 2.4), (2.1, 0.3), (4.2, 2.4)]]
    g["✓"] = [[(0, 3.0), (1.7, 0.9), (4.9, 5.9)]]
    g["✕"] = [[(0, 5.4), (4.2, 1.2)], [(4.2, 5.4), (0, 1.2)]]
    g["○"] = [ring(2.2, 3.4, 2.2, 2.2)]
    g["△"] = [[(0, 0.6), (2.6, 5.4), (5.2, 0.6), (0, 0.6)]]
    g["▷"] = [[(0, 0.9), (4.2, 3.4), (0, 5.9), (0, 0.9)]]
    g["□"] = [[(0, 1.2), (4.4, 1.2), (4.4, 5.6), (0, 5.6), (0, 1.2)]]
    g["“"] = [[(0, 5.4), (0.5, 7)], [(1.5, 5.4), (2.0, 7)]]
    g["”"] = [[(0.5, 7), (0, 5.4)], [(2.0, 7), (1.5, 5.4)]]
    g["‘"] = [[(0, 5.4), (0.5, 7)]]
    g["’"] = [[(0.5, 7), (0, 5.4)]]
    g["½"] = [*move(g["1"], -0.6, 3.6, 0.5), [(0.6, 0), (4.6, 7)], *move(g["2"], 3.4, 0, 0.5)]
    g["é"] = g["e"] + [[(1.5, 6.1), (2.6, 7.4)]]
    g["µ"] = [[(0, XH), (0, DESC)], [(0, r)] + arc(r, r, r, r, 180, 360) + [(w, XH)], [(w, XH), (w, 0)]]
    g["Ω"] = [[(0, 0), (1.3, 0)] + arc(2.4, 4.2, 2.3, 2.8, 236, -56) + [(3.5, 0), (4.8, 0)]]
    # The deck of ten, numbered from the head pin nearest the bowler. A figure for the lane plates.
    for n in range(10):
        row = 0 if n == 0 else 1 if n < 3 else 2 if n < 6 else 3
        place = n - row * (row + 1) // 2
        x, y = 3.0 + (place - row / 2) * 1.9, 0.7 + row * 1.75
        g[chr(0xE001 + n)] = [ring(x, y, 0.28, 0.28)]
    return g


SOLID = {"●": Point(2.3, 3.4).buffer(2.3, 24), "■": box(0, 1.1, 4.6, 5.7), "▲": Polygon([(0, 0.4), (2.7, 5.6), (5.4, 0.4)]), "▶": Polygon([(0, 0.7), (4.6, 3.4), (0, 6.1)]), "▼": Polygon([(0, 5.6), (2.7, 0.4), (5.4, 5.6)]), "◆": Polygon([(0, 3.4), (2.6, 6.2), (5.2, 3.4), (2.6, 0.6)])}
FIGURES = "0123456789"
FIGURE_WIDTH = 4.2
NAMES = {" ": "space", "&": "ampersand", "'": "quotesingle"}


def outline(strokes: list, weight: float):
    parts = []
    for stroke in strokes:
        if len(stroke) == 1:
            parts.append(Point(stroke[0]).buffer(weight * 0.68, 16))
        else:
            clean = [stroke[0]] + [p for a, p in zip(stroke, stroke[1:]) if math.dist(a, p) > 1e-6]
            parts.append(LineString(clean).buffer(weight / 2, quad_segs=10, cap_style="round", join_style="round"))
    return unary_union(parts)


def bridges(char: str, shape):
    """Ties across the closed letters, so the plate would hold together when cut out."""
    if isinstance(shape, Polygon) and shape.interiors:
        x0, _, x1, _ = shape.bounds
        middle = (x0 + x1) / 2 + (0.35 if char in "BDPR" else 0.0)
        return shape.difference(box(middle - 0.24, -3, middle + 0.24, 10))
    return shape


def name_of(char: str) -> str:
    return NAMES.get(char, "uni%04X" % ord(char))


def draw(shape, lift: float = 0.0):
    pen = TTGlyphPen(None)
    polygons = list(shape.geoms) if isinstance(shape, MultiPolygon) else [shape]
    for polygon in polygons:
        if polygon.is_empty:
            continue
        for i, loop in enumerate([polygon.exterior, *polygon.interiors]):
            points = [(round(x * UNIT), round(y * UNIT + lift)) for x, y in loop.coords[:-1]]
            area = sum(a[0] * b[1] - b[0] * a[1] for a, b in zip(points, points[1:] + points[:1]))
            if (area > 0) == (i == 0):  # TrueType: outer loops run clockwise
                points.reverse()
            pen.moveTo(points[0])
            for p in points[1:]:
                pen.lineTo(p)
            pen.closePath()
    return pen.glyph()


def profile(shape, right: bool, levels: np.ndarray) -> np.ndarray:
    """How far the ink stays from the glyph's side at each height."""
    x0, _, x1, _ = shape.bounds
    out = np.full(len(levels), 2.4)
    for i, y in enumerate(levels):
        cut = shape.intersection(LineString([(x0 - 1, y), (x1 + 1, y)]))
        if not cut.is_empty:
            a, _, b, _ = cut.bounds
            out[i] = min(2.4, x1 - b if right else a - x0)
    return out


def build(style: str, weight: float, stencil: bool, tracking: float) -> Path:
    shapes = {ch: outline(s, weight) for ch, s in skeletons().items()} | SOLID
    if stencil:
        shapes = {ch: bridges(ch, s) for ch, s in shapes.items()}
    side = 0.42 + tracking
    glyphs, metrics, order, cmap = {}, {}, [".notdef", "space"], {32: "space", 0xA0: "space"}
    pen = TTGlyphPen(None)
    glyphs[".notdef"] = glyphs["space"] = pen.glyph()
    metrics[".notdef"] = metrics["space"] = (int((2.3 + tracking) * UNIT), 0)
    levels = np.linspace(-1.6, 7.0, 44)
    sides: dict[str, tuple[np.ndarray, np.ndarray]] = {}
    for ch, shape in shapes.items():
        x0, _, x1, _ = shape.bounds
        if ch in FIGURES or 0xE001 <= ord(ch) <= 0xE00A:
            width = (FIGURE_WIDTH if ch in FIGURES else 6.0) + weight
            shift = side + (width - (x1 - x0)) / 2 - x0 if ch in FIGURES else side
            advance = width + 2 * side
        else:
            shift, advance = side - x0, x1 - x0 + 2 * side
        placed = affinity.translate(shape, shift, 0)
        name = name_of(ch)
        glyphs[name] = draw(placed)
        metrics[name] = (round(advance * UNIT), round(placed.bounds[0] * UNIT))
        order.append(name)
        cmap[ord(ch)] = name
        if ch.isalpha() and ord(ch) < 128 or ch in ".,-/'":
            sides[name] = (profile(shape, True, levels), profile(shape, False, levels))
    # Close the holes that pairs such as AV and To leave, by the space between their outlines.
    rules = []
    for a, (right, _) in sides.items():
        for b, (_, left) in sides.items():
            gap = right + left
            slack = min(float(np.mean(np.minimum(gap, 2.0))) - 0.95, float(gap.min()) + 0.12)
            if slack > 0.12:
                rules.append(f"pos {a} {b} {-round(min(slack, 1.25) * 0.8 * UNIT)};")
    font = FontBuilder(1000, isTTF=True)
    font.setupGlyphOrder(order)
    font.setupCharacterMap(cmap)
    font.setupGlyf(glyphs)
    font.setupHorizontalMetrics(metrics)
    font.setupHorizontalHeader(ascent=960, descent=-260)
    font.setupOS2(sTypoAscender=960, sTypoDescender=-260, sTypoLineGap=0, usWinAscent=1000, usWinDescent=300, sxHeight=round(XH * UNIT), sCapHeight=round(CAP * UNIT), usWeightClass={"Regular": 400, "Bold": 700}.get(style, 500))
    font.setupNameTable({"familyName": "Back End", "styleName": style, "uniqueFontIdentifier": f"BackEnd-{style}", "fullName": f"Back End {style}", "psName": f"BackEnd-{style}", "version": "Version 1.000", "description": "Drawn for BowlingSim2027 by tools/make_typeface.py."})
    font.setupPost()
    addOpenTypeFeaturesFromString(font.font, "languagesystem DFLT dflt;\nlanguagesystem latn dflt;\nfeature kern {\n" + "\n".join(rules) + "\n} kern;")
    font.font["head"].created = font.font["head"].modified = 0  # the same drawing gives the same file
    path = OUT / f"BackEnd-{style}.ttf"
    font.save(path)
    print(path.name, len(order), "glyphs", len(rules), "kerning pairs", path.stat().st_size, "bytes")
    return path


def main() -> None:
    OUT.mkdir(exist_ok=True)
    build("Regular", 0.80, False, 0.10)
    build("Bold", 1.22, False, 0.12)
    build("Stencil", 1.30, True, 0.14)


if __name__ == "__main__":
    main()
