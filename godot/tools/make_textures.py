#!/usr/bin/env python3
"""Draws the tileable PBR texture sets in godot/materials/textures/. Nothing is downloaded.

    uv run --no-project --with numpy --with pillow python godot/tools/make_textures.py [name ...]

The files are committed, so numpy and Pillow are only needed to change a texture. Each set is
  <name>_albedo.webp   colour; alpha is how much of the part's own paint colour applies
  <name>_normal.jpg    tangent-space normal, OpenGL green (up)
  <name>_orm.jpg       red ambient occlusion, green roughness, blue metallic
and wear.webp holds four fields used to age every set: chips, grease, dust and scratches.
A new picture also gets Godot import settings (mipmaps, GPU compression); Godot completes that file.
Everything is periodic (spectral noise and wrapped drawing), so the tiles have no seams. The same
script always gives the same pictures. All of it is art direction, not Brunswick information.
"""
from __future__ import annotations

import math
import sys
from collections.abc import Callable
from pathlib import Path

import numpy as np
from PIL import Image, ImageFile

ImageFile.MAXBLOCK = 1 << 24  # the optimised JPEG writer needs one buffer for a whole 2048 px picture

OUT = Path(__file__).resolve().parents[1] / "materials" / "textures"
Field = np.ndarray


def noise(n: int, seed: int, beta: float, low: float, high: float, along: tuple[float, float] = (1.0, 1.0)) -> Field:
    """Periodic noise with zero mean and unit deviation. Wavelengths run from n/low to n/high pixels.
    `along` stretches it: (1, 8) gives streaks along u."""
    rng = np.random.default_rng(seed)
    v = np.fft.fftfreq(n)[:, None] * n * along[0]
    u = np.fft.rfftfreq(n)[None, :] * n * along[1]
    radius = np.hypot(v, u)
    with np.errstate(divide="ignore"):
        size = np.where((radius >= low) & (radius <= high), radius ** -beta, 0.0)
    wave = size * np.exp(1j * rng.uniform(0.0, math.tau, size.shape))
    out = np.fft.irfft2(wave, s=(n, n))
    return (out - out.mean()) / max(out.std(), 1e-9)


def even(field: Field) -> Field:
    """The field's rank, 0 to 1: a threshold of 0.1 covers exactly a tenth of the tile."""
    order = np.empty(field.size, dtype=np.float64)
    order[np.argsort(field, axis=None, kind="stable")] = np.arange(field.size)
    return (order / (field.size - 1)).reshape(field.shape)


def blur(field: Field, radius: float) -> Field:
    n = field.shape[0]
    v = np.fft.fftfreq(n)[:, None]
    u = np.fft.rfftfreq(n)[None, :]
    return np.fft.irfft2(np.fft.rfft2(field) * np.exp(-2.0 * (math.pi * radius) ** 2 * (u * u + v * v)), s=field.shape)


def step(low: float, high: float, field: Field) -> Field:
    t = np.clip((field - low) / (high - low), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def cells(n: int, count: int, seed: int) -> tuple[Field, Field, Field]:
    """Periodic Voronoi cells: distance to the nearest point, to the second nearest, and an id."""
    rng = np.random.default_rng(seed)
    points = rng.uniform(0.0, 1.0, (count, count, 2))
    ids = rng.uniform(0.0, 1.0, (count, count))
    axis = (np.arange(n) + 0.5) / n * count
    y, x = np.meshgrid(axis, axis, indexing="ij")
    cy, cx = np.floor(y).astype(int), np.floor(x).astype(int)
    first = np.full((n, n), 9.0)
    second = np.full((n, n), 9.0)
    owner = np.zeros((n, n))
    for dy in (-1, 0, 1):
        for dx in (-1, 0, 1):
            gy, gx = cy + dy, cx + dx
            p = points[gy % count, gx % count]
            d = np.hypot(gy + p[..., 0] - y, gx + p[..., 1] - x)
            nearer = d < first
            second = np.where(nearer, first, np.minimum(second, d))
            owner = np.where(nearer, ids[gy % count, gx % count], owner)
            first = np.where(nearer, d, first)
    return first, second, owner


def scratches(n: int, count: int, seed: int, length: tuple[float, float], angle: tuple[float, float] | None = None, bend: float = 0.4) -> Field:
    """Fine lines, wrapped round the tile. Lengths are fractions of the tile."""
    rng = np.random.default_rng(seed)
    out = np.zeros((n, n))
    for _ in range(count):
        size = rng.uniform(*length) * n
        heading = rng.uniform(0.0, math.tau) if angle is None else rng.normal(*angle)
        steps = max(4, int(size * 1.6))
        t = np.linspace(0.0, 1.0, steps)
        turn = heading + rng.normal(0.0, bend) * (t - 0.5)
        x = rng.uniform(0, n) + np.cumsum(np.cos(turn)) * size / steps
        y = rng.uniform(0, n) + np.cumsum(np.sin(turn)) * size / steps
        force = rng.uniform(0.25, 1.0) * np.sin(np.pi * t) ** 0.5
        ix, iy = np.floor(x).astype(int), np.floor(y).astype(int)
        fx, fy = x - ix, y - iy
        for ox, oy, share in ((0, 0, (1 - fx) * (1 - fy)), (1, 0, fx * (1 - fy)), (0, 1, (1 - fx) * fy), (1, 1, fx * fy)):
            np.maximum.at(out, ((iy + oy) % n, (ix + ox) % n), force * share)
    return out


def srgb(linear: Field) -> Field:
    linear = np.clip(linear, 0.0, 1.0)
    return np.where(linear <= 0.0031308, linear * 12.92, 1.055 * linear ** (1 / 2.4) - 0.055)


def gray(value: Field, tint: tuple[float, float, float] = (1.0, 1.0, 1.0)) -> Field:
    return value[..., None] * np.array(tint)


def lerp(a: Field, b: Field, t: Field) -> Field:
    if a.ndim == 3 and t.ndim == 2:
        t = t[..., None]
    return a + (b - a) * t


def import_settings(path: Path) -> None:
    """Godot's defaults keep a picture uncompressed and without mipmaps until an editor has seen it in 3D."""
    target = path.with_name(path.name + ".import")
    if target.exists():
        return
    normal = 1 if path.stem.endswith("_normal") else 2
    target.write_text(f"""[remap]

importer="texture"
type="CompressedTexture2D"

[deps]

source_file="res://{path.relative_to(OUT.parents[1]).as_posix()}"

[params]

compress/mode=2
compress/high_quality={str(normal == 2).lower()}
compress/normal_map={normal}
mipmaps/generate=true
mipmaps/limit=-1
detect_3d/compress_to=0
""", encoding="utf-8")


def byte(field: Field) -> np.ndarray:
    return (np.clip(field, 0.0, 1.0) * 255.0 + 0.5).astype(np.uint8)


def save(name: str, color: Field, height_m: Field, tile_m: float, rough: Field, metal: Field | float = 0.0,
         paint: Field | float = 1.0, cavity: float = 1.0, shade_m: float = 0.004) -> None:
    """`color` is linear; `height_m` is the relief in metres over a tile `tile_m` wide."""
    n = height_m.shape[0]
    pixel = tile_m / n
    du = (np.roll(height_m, -1, 1) - np.roll(height_m, 1, 1)) / (2.0 * pixel)
    dv = (np.roll(height_m, -1, 0) - np.roll(height_m, 1, 0)) / (2.0 * pixel)
    size = np.sqrt(du * du + dv * dv + 1.0)
    # OpenGL green points up the picture, against the rows.
    normal = np.stack([-du / size, dv / size, 1.0 / size], -1) * 0.5 + 0.5
    sunk = np.maximum(blur(height_m, shade_m / pixel) - height_m, 0.0)
    ao = np.clip(1.0 - cavity * sunk / (shade_m * 0.5), 0.0, 1.0)
    full = np.ones((n, n))
    rgba = np.concatenate([srgb(color), (full * paint)[..., None]], -1)
    OUT.mkdir(parents=True, exist_ok=True)
    Image.fromarray(byte(rgba), "RGBA").save(OUT / f"{name}_albedo.webp", quality=90, alpha_quality=90, method=6)
    Image.fromarray(byte(normal), "RGB").save(OUT / f"{name}_normal.jpg", quality=93, subsampling=0, optimize=True)
    orm = np.stack([ao, np.clip(rough, 0.03, 1.0), full * metal], -1)
    Image.fromarray(byte(orm), "RGB").save(OUT / f"{name}_orm.jpg", quality=92, subsampling=0, optimize=True)


# --- the sets -------------------------------------------------------------------------------------

def enamel() -> None:
    """Sprayed machine enamel, half a metre to the tile: orange peel, small dents, dulled handling."""
    n, tile = 1024, 0.5
    peel = noise(n, 11, 0.2, 90, 260)
    dents = -np.clip(noise(n, 12, 1.2, 3, 22) - 1.6, 0.0, 2.0)
    marks = scratches(n, 150, 13, (0.02, 0.16))
    fade = noise(n, 14, 1.5, 1, 14)
    specks = step(2.4, 3.2, noise(n, 15, 0.1, 80, 420))
    tone = 0.90 + 0.035 * fade - 0.05 * marks - 0.22 * specks + 0.008 * peel
    rough = 0.36 + 0.055 * noise(n, 16, 1.3, 2, 40) + 0.24 * marks + 0.2 * specks
    save("enamel", gray(tone), 3.2e-6 * peel + 1.1e-4 * dents - 7e-6 * marks, tile, rough)


def machined() -> None:
    """Ground steel, a quarter metre to the tile: fine lines along u, brown stain in patches."""
    n, tile = 1024, 0.25
    lines = noise(n, 21, 0.35, 60, 512, (1.0, 42.0))
    broad = noise(n, 22, 1.2, 4, 60, (1.0, 9.0))
    stain = step(0.72, 0.98, even(noise(n, 23, 1.5, 2, 60)))
    pits = step(2.6, 3.6, noise(n, 24, 0.2, 90, 400))
    marks = scratches(n, 90, 25, (0.05, 0.3))
    base = gray(0.60 + 0.045 * lines + 0.03 * broad + 0.08 * marks, (0.985, 0.99, 1.0))
    color = lerp(base, gray(0.26 + 0.03 * broad, (1.0, 0.76, 0.55)), 0.46 * stain)
    color = lerp(color, gray(np.full((n, n), 0.10), (1.0, 0.62, 0.42)), 0.8 * pits)
    rough = 0.33 + 0.035 * lines + 0.035 * broad + 0.22 * stain + 0.4 * pits - 0.05 * marks
    save("machined", color, 1.6e-6 * lines - 1.4e-5 * pits - 5e-6 * marks, tile, rough, 1.0 - 0.45 * stain - 0.8 * pits, 1.0)


def mill() -> None:
    """Hot-rolled frame steel: blue-black scale, broken by rust freckles and handling."""
    n, tile = 1024, 0.5
    scale = even(noise(n, 31, 1.35, 3, 120))
    rust = step(0.86, 0.985, even(noise(n, 32, 1.1, 5, 240) + 0.35 * noise(n, 33, 0.4, 60, 400)))
    fine = noise(n, 34, 0.5, 40, 420)
    marks = scratches(n, 160, 35, (0.03, 0.2))
    color = lerp(gray(0.40 + 0.03 * fine, (0.95, 0.98, 1.04)), gray(0.24 + 0.02 * fine, (0.92, 0.98, 1.08)), step(0.35, 0.7, scale))
    color = lerp(color, gray(0.23 + 0.05 * fine, (1.0, 0.50, 0.26)), 0.75 * rust)
    color = color + gray(0.16 * marks)
    rough = 0.50 + 0.05 * fine + 0.10 * scale + 0.3 * rust - 0.12 * marks
    save("mill", color, 7e-6 * fine + 1.6e-5 * rust * (1.0 + 0.5 * fine) + 9e-6 * scale, tile, rough, 0.92 - 0.75 * rust, 1.0)


def zinc() -> None:
    """Hot-dip galvanising with its frosted spangle and a bloom of white rust."""
    n, tile = 1024, 0.4
    near, far, who = cells(n, 22, 41)
    edge = 1.0 - step(0.0, 0.06, far - near)
    angle = who * math.tau * 7.0
    axis = np.arange(n) / n * math.tau
    v, u = np.meshgrid(axis, axis, indexing="ij")
    feather = np.sin(150.0 * (np.round(np.cos(angle)) * u + np.round(np.sin(angle)) * v)) * 0.5
    bloom = step(0.8, 0.99, even(noise(n, 43, 1.4, 2, 90)))
    fine = noise(n, 44, 0.4, 50, 400)
    tone = 0.46 + 0.16 * (who - 0.5) + 0.015 * feather + 0.014 * fine - 0.03 * edge
    color = lerp(gray(tone, (0.97, 0.99, 1.02)), gray(0.62 + 0.02 * fine), 0.4 * bloom)
    rough = 0.44 + 0.16 * (who - 0.5) + 0.03 * feather + 0.3 * bloom
    save("zinc", color, 2.4e-6 * feather - 3e-6 * edge + 3e-6 * fine + 6e-6 * bloom, tile, rough, 0.95 - 0.55 * bloom, 1.0)


def rubber() -> None:
    """Moulded rubber and matt black parts, scuffed grey where things have rubbed."""
    n, tile = 512, 0.2
    grain = noise(n, 51, 0.3, 60, 256)
    scuff = step(0.80, 1.0, even(noise(n, 52, 1.1, 3, 90, (1.0, 3.0)))) * (0.5 + 0.5 * even(grain))
    marks = scratches(n, 60, 53, (0.05, 0.3))
    color = gray(0.80 + 0.09 * grain) + gray(0.55 * scuff + 0.4 * marks, (1.0, 0.98, 0.94))
    rough = 0.78 + 0.04 * grain + 0.1 * scuff - 0.12 * step(0.2, 0.0, even(noise(n, 54, 1.4, 2, 20)))
    save("rubber", color, 1.1e-5 * grain - 1.4e-5 * marks, tile, rough)


def plastic() -> None:
    """Injection-moulded housings: a fine spark-eroded grain, polished by hands."""
    n, tile = 512, 0.12
    grain = noise(n, 61, 0.15, 70, 256)
    worn = step(0.55, 0.95, even(noise(n, 62, 1.4, 1, 14)))
    marks = scratches(n, 45, 63, (0.05, 0.35))
    tone = 0.90 + 0.02 * grain - 0.05 * worn + 0.05 * marks
    save("plastic", gray(tone), 3.0e-6 * grain * (1.0 - 0.7 * worn) - 5e-6 * marks, tile, 0.50 + 0.03 * grain - 0.13 * worn + 0.14 * marks)


def concrete() -> None:
    """A power-trowelled slab, 2.4 m to the tile: mottled, sealed, finely cracked and pitted."""
    n, tile = 2048, 2.4
    cloud = noise(n, 71, 1.55, 2, 60)
    blotch = noise(n, 72, 1.1, 8, 300)
    sand = noise(n, 73, 0.2, 220, 1000)
    warp = 26.0 * noise(n, 74, 1.6, 2, 30)
    near, far, _ = cells(n, 4, 75)
    line = far - near
    index = np.arange(n)
    line = line[(index[:, None] + warp.astype(int)) % n, (index[None, :] + np.roll(warp, n // 3, 0).astype(int)) % n]
    crack = (1.0 - step(0.0008, 0.0042, line)) * step(0.62, 0.72, even(noise(n, 76, 1.4, 1, 6)))
    pores = step(3.0, 3.7, noise(n, 77, 0.1, 160, 800))
    trowel = noise(n, 78, 0.8, 10, 200, (1.0, 7.0)) + noise(n, 79, 0.8, 10, 200, (7.0, 1.0))
    tone = 0.335 + 0.030 * cloud + 0.018 * blotch + 0.012 * sand + 0.008 * trowel
    color = gray(tone, (1.02, 1.0, 0.955))
    color = lerp(color, gray(np.full((n, n), 0.10), (1.0, 0.95, 0.88)), np.clip(0.85 * crack + 0.7 * pores, 0.0, 1.0))
    rough = 0.52 - 0.055 * cloud + 0.03 * sand + 0.03 * trowel + 0.3 * crack + 0.25 * pores
    save("concrete", color, 2.2e-5 * sand + 7e-5 * blotch + 3e-5 * trowel - 1.2e-3 * crack - 7e-4 * pores, tile, rough, cavity=0.5, shade_m=0.006)


def block() -> None:
    """Painted concrete masonry, 1.6 m to the tile: four 400 mm blocks by eight 200 mm courses."""
    n, tile = 2048, 1.6
    axis = (np.arange(n) + 0.5) / n * tile
    v, u = np.meshgrid(axis, axis, indexing="ij")
    course = np.floor(v / 0.2).astype(int)
    shift = u + (course % 2) * 0.2
    column = np.floor(shift / 0.4).astype(int) % 4
    ragged = 0.0009 * noise(n, 81, 0.9, 10, 200)
    to_bed = np.minimum(v % 0.2, 0.2 - v % 0.2) + ragged
    to_head = np.minimum(shift % 0.4, 0.4 - shift % 0.4) + ragged
    joint = 1.0 - step(0.0035, 0.0072, np.minimum(to_bed, to_head))
    rng = np.random.default_rng(82)
    lot = rng.uniform(-1.0, 1.0, (8, 4))[course, column]
    lean = rng.uniform(-1.0, 1.0, (8, 4))[course, column]
    open_face = np.clip(noise(n, 83, 0.45, 70, 700) - 0.75, 0.0, 3.0) * (1.0 - joint)
    face = noise(n, 84, 0.6, 30, 500)
    roller = noise(n, 85, 0.3, 200, 700)
    drip = step(0.93, 1.0, even(noise(n, 86, 0.9, 4, 80, (5.0, 1.0))))
    height = -2.6e-3 * joint - 2.6e-4 * open_face + 4.5e-5 * face + 1.5e-5 * roller + 2.5e-4 * lean * (shift % 0.4 - 0.2) / 0.2 * (1.0 - joint)
    tone = 0.90 + 0.022 * lot + 0.012 * face - 0.10 * joint - 0.055 * open_face - 0.05 * drip
    save("block", gray(tone), height, tile, 0.60 + 0.03 * face + 0.06 * open_face + 0.1 * joint + 0.12 * drip, cavity=0.9, shade_m=0.008)


def chequer() -> None:
    """Raised-lozenge tread plate: paint survives in the valleys, the lozenges are walked bright."""
    n, tile = 512, 0.12
    axis = (np.arange(n) + 0.5) / n * 4.0
    v, u = np.meshgrid(axis, axis, indexing="ij")
    flip = ((np.floor(u) + np.floor(v)) % 2) * 2.0 - 1.0
    x, y = u % 1.0 - 0.5, v % 1.0 - 0.5
    along, across = (x + flip * y) * 0.7071, (flip * x - y) * 0.7071
    shape = np.hypot(along / 0.46, across / 0.125)
    lug = 1.0 - step(0.72, 1.0, shape)
    top = 1.0 - step(0.45, 0.8, shape)
    grit = noise(n, 91, 0.6, 20, 256)
    bright = np.clip(top * (0.55 + 0.5 * even(noise(n, 92, 1.0, 3, 120))), 0.0, 1.0)
    soil = step(0.25, 0.9, even(noise(n, 93, 1.1, 3, 80))) * (1.0 - lug)
    paint = gray(0.86 + 0.03 * grit) * (1.0 - 0.45 * soil[..., None])
    color = lerp(paint, gray(0.56 + 0.05 * grit), bright)
    save("chequer", color, 1.5e-3 * lug + 1.2e-5 * grit, tile, 0.56 + 0.05 * grit + 0.2 * soil - 0.24 * bright, 0.95 * bright, 1.0 - bright, cavity=0.7, shade_m=0.004)


def deck() -> None:
    """Painted steel roof deck seen from below: a flute every 152 mm, dusty in the corners."""
    n, tile = 1024, 0.608
    u = (np.arange(n) + 0.5) / n * 4.0
    rib = np.abs(u % 1.0 - 0.5) * 2.0
    profile = np.tile(step(0.34, 0.66, rib), (n, 1))
    mottled = noise(n, 95, 1.2, 2, 60)
    fine = noise(n, 96, 0.4, 40, 400)
    streak = step(0.85, 1.0, even(noise(n, 97, 1.0, 4, 120, (8.0, 1.0))))
    tone = 0.84 + 0.025 * mottled + 0.012 * fine - 0.14 * streak
    color = lerp(gray(tone), gray(np.full((n, n), 0.42), (1.0, 0.72, 0.5)), 0.5 * streak * step(0.9, 1.0, even(noise(n, 98, 1.0, 6, 200))))
    save("deck", color, 0.012 * profile + 6e-6 * fine, tile, 0.58 + 0.04 * mottled + 0.15 * streak, cavity=0.55, shade_m=0.03)


def acoustic() -> None:
    """Perforated acoustic board: 5 mm holes on a 25 mm grid."""
    n, tile = 1024, 0.6
    axis = (np.arange(n) + 0.5) / n * 24.0
    v, u = np.meshgrid(axis, axis, indexing="ij")
    hole = 1.0 - step(0.085, 0.125, np.hypot(u % 1.0 - 0.5, v % 1.0 - 0.5))
    skin = noise(n, 101, 0.4, 60, 400)
    age = noise(n, 102, 1.4, 1, 18)
    color = gray((0.88 + 0.012 * skin + 0.02 * age) * (1.0 - 0.93 * hole))
    save("acoustic", color, -2.0e-3 * hole + 8e-6 * skin, tile, 0.72 + 0.02 * skin + 0.25 * hole, cavity=0.7, shade_m=0.003)


def vinyl() -> None:
    """Seat vinyl with an embossed hide grain and a few creases."""
    n, tile = 512, 0.16
    near, far, who = cells(n, 46, 111)
    groove = 1.0 - step(0.02, 0.22, far - near)
    crease = scratches(n, 14, 112, (0.3, 0.9), bend=1.1)
    shine = noise(n, 113, 1.4, 1, 16)
    color = gray(0.90 - 0.10 * groove + 0.03 * (who - 0.5) - 0.2 * crease)
    save("vinyl", color, -5.5e-5 * groove - 1.2e-4 * blur(crease, 1.2), tile, 0.46 + 0.16 * groove - 0.04 * shine)


def carpet() -> None:
    """Loop-pile contract carpet, half a metre to the tile. The pattern is drawn by the shader."""
    n, tile = 1024, 0.5
    axis = (np.arange(n) + 0.5) / n
    v, u = np.meshgrid(axis, axis, indexing="ij")
    rows = 116
    row = np.floor(u * rows)
    loops = np.abs(np.sin(math.pi * (u * rows))) * (0.55 + 0.45 * np.abs(np.sin(math.pi * (v * 96 + 0.5 * (row % 2)))))
    yarn = noise(n, 121, 0.3, 90, 500)
    trodden = noise(n, 122, 1.4, 1, 12)
    color = gray(0.52 + 0.40 * loops + 0.05 * yarn + 0.02 * trodden)
    save("carpet", color, 1.6e-3 * loops + 1.2e-4 * yarn, tile, 0.94 + 0.02 * yarn, cavity=0.8, shade_m=0.003)


def bench() -> None:
    """A maple bench top: straight grain along u, oil rings and knife marks."""
    n, tile = 1024, 1.0
    board = np.floor((np.arange(n) + 0.5) / n * 9.0).astype(int)
    rng = np.random.default_rng(131)
    lot = rng.uniform(-1.0, 1.0, 9)[board][:, None]
    grain = noise(n, 132, 0.7, 20, 512, (1.0, 26.0))
    rings = noise(n, 133, 1.2, 3, 40, (1.0, 10.0))
    seam = np.zeros((n, 1))
    seam[np.flatnonzero(np.diff(board, append=board[:1]))] = 1.0
    stain = step(0.82, 0.97, even(noise(n, 134, 1.5, 2, 70)))
    marks = scratches(n, 120, 135, (0.03, 0.2))
    tone = 0.80 + 0.05 * lot + 0.045 * grain + 0.04 * rings
    color = gray(tone) * (1.0 - 0.5 * seam[..., None])
    color = lerp(color, gray(np.full((n, n), 0.20)), 0.55 * stain) + gray(0.10 * marks)
    save("bench", color, 1.4e-5 * grain - 6e-5 * marks - 2e-4 * seam, tile, 0.50 + 0.04 * grain - 0.12 * stain + 0.2 * marks)


def wear() -> None:
    """Four fields for ageing any set: chips, grease, dust and scratches (red, green, blue, alpha)."""
    n = 1024
    chips = even(0.75 * noise(n, 141, 1.15, 5, 200) + 0.45 * noise(n, 142, 0.5, 40, 400))
    grease = even(noise(n, 143, 1.55, 1, 90) + 0.12 * noise(n, 144, 0.6, 30, 300))
    dust = even(0.8 * noise(n, 145, 1.25, 2, 160) + 0.35 * noise(n, 146, 0.2, 120, 500))
    lines = np.clip(scratches(n, 420, 147, (0.02, 0.22)) + 0.8 * scratches(n, 60, 148, (0.2, 0.6), bend=0.2), 0.0, 1.0)
    OUT.mkdir(parents=True, exist_ok=True)
    Image.fromarray(byte(np.stack([chips, grease, dust, lines], -1)), "RGBA").save(OUT / "wear.webp", quality=92, alpha_quality=92, method=6, exact=True)


SETS: dict[str, Callable[[], None]] = {f.__name__: f for f in (
    enamel, machined, mill, zinc, rubber, plastic, concrete, block, chequer, deck, acoustic, vinyl, carpet, bench, wear)}


def main() -> int:
    wanted = sys.argv[1:] or list(SETS)
    unknown = [name for name in wanted if name not in SETS]
    if unknown:
        print(f"Unknown: {', '.join(unknown)}. Sets: {', '.join(SETS)}")
        return 2
    for name in wanted:
        SETS[name]()
        for path in sorted(OUT.glob(f"{name}*")):
            if path.suffix in (".webp", ".jpg"):
                import_settings(path)
        size = sum(path.stat().st_size for path in OUT.glob(f"{name}*") if path.suffix in (".webp", ".jpg"))
        print(f"{name:10s} {size / 1024:7.0f} KB")
    return 0


if __name__ == "__main__":
    sys.exit(main())
