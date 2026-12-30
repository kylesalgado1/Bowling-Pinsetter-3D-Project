#!/usr/bin/env python3
"""Draws the centre's painted numerals, notices and legend plates in godot/materials/signs/.

    uv run --no-project --with numpy --with pillow python godot/tools/make_signs.py

paint_*.webp are stencilled in white with the wear in the alpha; the scene projects them on walls,
floors and doors in the colour it needs. The others are finished plates. The lettering is the game's own
(tools/make_typeface.py). The notices are ordinary workshop wording and come from no Brunswick
document; the numbers on the wall are distances measured in the scene. Art direction throughout.
"""
from __future__ import annotations

from pathlib import Path

import numpy as np
from make_textures import blur, even, import_settings, noise, scratches, step
from PIL import Image, ImageDraw, ImageFont

GODOT = Path(__file__).resolve().parents[1]
OUT = GODOT / "materials" / "signs"
BONE, CHARCOAL, OXBLOOD, YELLOW, GREEN = "#e3dac6", "#26282a", "#7a2a20", "#dba21c", "#6f8a75"
OVER = 3  # drawn larger, then reduced
NUMERAL_ROOM = 200  # empty border of the lane numbers; CenterFitout.NUMERAL_SHARE follows it


def face(style: str, cap_px: float) -> ImageFont.FreeTypeFont:
    """A font whose capitals are `cap_px` high."""
    return ImageFont.truetype(str(GODOT / "fonts" / f"BackEnd-{style}.ttf"), round(cap_px / 0.7))


def aged(width: int, height: int, seed: int, chips: float, rubbed: float) -> np.ndarray:
    """How much of the paint is left, from 0 to 1."""
    n = 1024
    chip = even(noise(n, seed, 1.5, 6, 300))
    thin = even(noise(n, seed + 1, 1.8, 2, 60))
    left = step(chips - 0.02, chips + 0.03, chip) * (1.0 - rubbed * step(0.45, 1.0, thin))
    left *= 1.0 - 0.75 * np.clip(blur(scratches(n, 26, seed + 2, (0.05, 0.4)), 0.7), 0.0, 1.0)
    rows = np.arange(height) % n
    cols = np.arange(width) % n
    return left[np.ix_(rows, cols)]


def save(image: Image.Image, name: str) -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    path = OUT / f"{name}.webp"
    image.save(path, quality=92, alpha_quality=95, method=6)
    import_settings(path)
    print(name, image.size)


def stencil(name: str, text: str, height: int, seed: int, style: str = "Stencil", chips: float = 0.07, rubbed: float = 0.30, room: int = 0) -> None:
    """Paint sprayed through a cut plate: a slightly soft edge, worn through where the wall stands proud.

    `room` is an empty border in pixels. Godot finds the decals of a 32-pixel screen tile by coarse samples
    and can miss a small one whose edge just reaches into the tile, which cut pieces out of far numerals.
    """
    font = face(style, height * OVER * 0.80)
    box = font.getbbox(text)
    margin = round(height * OVER * 0.05)
    size = (box[2] - box[0] + 2 * margin, height * OVER)
    mask = Image.new("L", size, 0)
    ImageDraw.Draw(mask).text((margin - box[0], (size[1] - (box[3] - box[1])) / 2 - box[1]), text, 255, font)
    width = round(size[0] / OVER / 4) * 4
    small = np.asarray(mask.resize((width, height), Image.Resampling.LANCZOS), dtype=np.float64) / 255.0
    alpha = small * aged(width, height, seed, chips, rubbed)
    alpha = np.pad(alpha, room)
    rgb = np.full((*alpha.shape, 3), 255, np.uint8)
    save(Image.fromarray(np.dstack([rgb, (alpha * 255).astype(np.uint8)]), "RGBA"), f"paint_{name}")


class Plate:
    """An enamelled notice, `scale` pixels to the metre."""

    def __init__(self, width_m: float, height_m: float, ground: str, scale: int = 1100) -> None:
        self.k = scale * OVER
        self.size = (round(width_m * scale / 4) * 4, round(height_m * scale / 4) * 4)
        self.image = Image.new("RGB", (self.size[0] * OVER, self.size[1] * OVER), ground)
        self.pen = ImageDraw.Draw(self.image)

    def box(self, x: float, y: float, w: float, h: float, fill: str | None, radius: float = 0.0, line: str | None = None, width: float = 0.002) -> None:
        self.pen.rounded_rectangle([x * self.k, y * self.k, (x + w) * self.k, (y + h) * self.k], radius * self.k, fill, line, max(1, round(width * self.k)))

    def disc(self, x: float, y: float, r: float, fill: str | None, line: str | None = None, width: float = 0.002) -> None:
        self.pen.ellipse([(x - r) * self.k, (y - r) * self.k, (x + r) * self.k, (y + r) * self.k], fill, line, max(1, round(width * self.k)))

    def text(self, x: float, y: float, words: str, cap: float, fill: str, style: str = "Bold", anchor: str = "ls", spread: float = 0.0) -> None:
        """`y` is the base line. `spread` opens the letters, in metres."""
        font = face(style, cap * self.k)
        if spread == 0.0:
            self.pen.text((x * self.k, y * self.k), words, fill, font, anchor)
            return
        total = sum(font.getlength(c) for c in words) + spread * self.k * (len(words) - 1)
        at = x * self.k - (total / 2 if anchor[0] == "m" else 0)
        for c in words:
            self.pen.text((at, y * self.k), c, fill, font, "ls")
            at += font.getlength(c) + spread * self.k

    def hazard(self, x: float, y: float, w: float, h: float) -> None:
        """Diagonal bars, cut off by the band."""
        band = Image.new("RGB", (round(w * self.k), round(h * self.k)), YELLOW)
        pen = ImageDraw.Draw(band)
        pitch = 1.35 * band.height
        for i in range(-2, int(band.width / pitch) + 3):
            left = i * pitch
            pen.polygon([(left, band.height), (left + band.height, 0), (left + band.height + pitch / 2, 0), (left + pitch / 2, band.height)], CHARCOAL)
        self.image.paste(band, (round(x * self.k), round(y * self.k)))

    def screws(self, inset: float = 0.011) -> None:
        w, h = self.size[0] * OVER / self.k, self.size[1] * OVER / self.k
        for x in (inset, w - inset):
            for y in (inset, h - inset):
                self.disc(x, y, 0.0042, "#8d8f8c", "#3a3c3d", 0.0008)
                self.pen.line([((x - 0.003) * self.k, (y - 0.0012) * self.k), ((x + 0.003) * self.k, (y + 0.0012) * self.k)], "#3a3c3d", round(0.001 * self.k))

    def finish(self, name: str, seed: int, under: str = "#5c5a55", chips: float = 0.0035) -> None:
        small = np.asarray(self.image.resize(self.size, Image.Resampling.LANCZOS), dtype=np.float64)
        left = aged(self.size[0], self.size[1], seed, chips, 0.10)[..., None]
        steel = np.array([int(under[i:i + 2], 16) for i in (1, 3, 5)], dtype=np.float64)
        rgb = np.clip(small * left + steel * (1.0 - left), 0, 255).astype(np.uint8)
        save(Image.fromarray(rgb, "RGB"), name)


def caution(name: str, title: str, lines: list[str], seed: int) -> None:
    w, h = 0.36, 0.26
    p = Plate(w, h, BONE)
    p.box(0.006, 0.006, w - 0.012, h - 0.012, None, 0.008, CHARCOAL, 0.0022)
    p.box(0.013, 0.013, w - 0.026, 0.070, YELLOW, 0.004)
    p.pen.polygon([(0.030 * p.k, 0.073 * p.k), (0.057 * p.k, 0.024 * p.k), (0.084 * p.k, 0.073 * p.k)], CHARCOAL)
    p.text(0.057, 0.0675, "!", 0.026, YELLOW, anchor="ms")
    p.text(0.098, 0.066, "CAUTION", 0.034, CHARCOAL, spread=0.0045)
    p.text(0.022, 0.125, title, 0.021, CHARCOAL)
    for i, line in enumerate(lines):
        p.text(0.022, 0.163 + i * 0.027, line, 0.0118, CHARCOAL, "Regular")
    p.screws(0.0115)
    p.finish(name, seed)


def label(name: str, title: str, seed: int, small: str = "", ground: str = CHARCOAL, ink: str = BONE, cap: float = 0.019) -> None:
    """A two-ply engraved plate: the letters are cut through to the light core."""
    font = face("Regular", cap * 1000)
    width = max(font.getlength(title) / 1000 + 0.0022 * len(title), face("Regular", cap * 520).getlength(small) / 1000) + 0.052
    height = cap * (3.2 if small else 2.2)
    p = Plate(width, height, ground, 1600)
    p.box(0.0035, 0.0035, width - 0.007, height - 0.007, None, 0.004, ink, 0.0008)
    p.text(width / 2, cap * 1.62, title, cap, ink, "Regular", "ms", 0.0022)
    if small:
        p.text(width / 2, cap * 2.56, small, cap * 0.52, ink, "Regular", "ms")
    p.disc(0.0125, height / 2, 0.003, "#8d8f8c", "#17181a", 0.0006)
    p.disc(width - 0.0125, height / 2, 0.003, "#8d8f8c", "#17181a", 0.0006)
    p.finish(name, seed, "#3a3b3c", 0.002)


def rack_chart() -> None:
    """The ten positions as the bowler sees them, with the names used on the machine room side."""
    w, h = 0.62, 0.82
    p = Plate(w, h, BONE, 900)
    p.box(0.012, 0.012, w - 0.024, h - 0.024, None, 0.0, CHARCOAL, 0.003)
    p.text(0.036, 0.082, "THE DECK OF TEN", 0.034, OXBLOOD)
    p.text(0.036, 0.112, "Pin numbers as the bowler sees them", 0.0125, CHARCOAL, "Regular")
    p.pen.line([(0.036 * p.k, 0.134 * p.k), ((w - 0.036) * p.k, 0.134 * p.k)], CHARCOAL, round(0.0015 * p.k))
    for n in range(10):
        row = 0 if n == 0 else 1 if n < 3 else 2 if n < 6 else 3
        place = n - row * (row + 1) // 2
        x, y = w / 2 + (place - row / 2) * 0.140, 0.615 - row * 0.1212
        p.disc(x, y, 0.052, OXBLOOD if n == 0 else CHARCOAL)
        p.text(x, y + 0.0165, str(n + 1), 0.033, BONE, "Bold", "ms")
    p.text(w / 2, 0.712, "BOWLER", 0.016, CHARCOAL, "Regular", "ms", 0.004)
    p.text(w / 2, 0.688, "↓", 0.020, CHARCOAL, "Regular", "ms")
    p.text(0.036, 0.782, "From the machine room the rack is mirrored: 7 is on your right.", 0.0112, CHARCOAL, "Regular")
    p.finish("rack_chart", 71, "#cfc6b2", 0.002)


def main() -> None:
    for lane in range(1, 5):
        stencil(f"{lane:02d}", f"{lane:02d}", 512, 100 + lane, room=NUMERAL_ROOM)
    for feet in range(10, 60, 10):
        stencil(f"{feet}ft", str(feet), 512, 120 + feet, chips=0.05, rubbed=0.22)
    stencil("feet", "FEET FROM THE FOUL LINE", 64, 190, "Bold", 0.03, 0.15)
    stencil("keep_clear", "KEEP CLEAR", 128, 191)
    stencil("service", "SERVICE", 160, 192, chips=0.03, rubbed=0.12)
    stencil("machine_room", "MACHINE ROOM", 160, 193, chips=0.03, rubbed=0.12)
    stencil("arrow", "→", 256, 194, chips=0.06)
    stencil("lanes", "LANES 01 – 04", 160, 195, chips=0.02, rubbed=0.10)
    caution("caution_moving", "MOVING MACHINERY", ["Belts and chains start by themselves.", "Stop the machine before you reach in."], 31)
    caution("caution_drop", "OPEN EDGE", ["The walkway ends here on purpose.", "Look down before you step off."], 32)
    caution("caution_narrow", "NARROW PASSAGE", ["Turn sideways between the machines.", "Keep sleeves clear of the belts."], 33)
    p = Plate(0.62, 0.30, OXBLOOD, 900)
    p.box(0.010, 0.010, 0.600, 0.280, None, 0.010, BONE, 0.0028)
    p.text(0.31, 0.112, "MACHINE ROOM", 0.044, BONE, "Bold", "ms", 0.004)
    p.text(0.31, 0.182, "MECHANICS ONLY", 0.029, BONE, "Regular", "ms", 0.006)
    p.text(0.31, 0.236, "Wear hearing protection while the lanes run.", 0.0135, BONE, "Regular", "ms")
    p.screws(0.018)
    p.finish("mechanics_only", 41)
    label("plate_bench", "WORKBENCH", 51)
    label("plate_12", "LANES 01 + 02", 52, "one ball accelerator between them", GREEN, CHARCOAL)
    label("plate_34", "LANES 03 + 04", 53, "one ball accelerator between them", GREEN, CHARCOAL)
    for i, words in enumerate(["ELEVATOR", "SHARK", "DISTRIBUTOR", "SETTING TABLE", "SWEEP", "BALL ACCELERATOR", "PIT"]):
        label("plate_" + words.lower().replace(" ", "_"), words, 60 + i, cap=0.013)
    rack_chart()


if __name__ == "__main__":
    main()
