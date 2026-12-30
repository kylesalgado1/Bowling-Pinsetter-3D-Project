"""Build assets/blender/ball.blend: one collection per ball weight (6 to 16 lb).

    blender --background --python tools/blender/build_ball.py

USBC gives every ball the same diameter range whatever its weight (ES Manual p.6), so the balls
differ only in colour and in the mass Godot assigns (assets/dimensions.json ball.weight_<n>lb).
The thumb and finger holes are drilled and lined with inserts. The collision sphere stays whole, so
nothing in the simulation depends on how the holes are turned.
"""

from __future__ import annotations

import math
import sys
from pathlib import Path

import bmesh
import bpy
from mathutils import Matrix, Vector

sys.path.insert(0, str(Path(__file__).resolve().parent))

from bslib.build import AssetBuilder, Geo  # noqa: E402
from bslib.cli import run  # noqa: E402

WEIGHTS = (6, 8, 10, 12, 14, 16)
USBC_P6 = {"source_id": "usbc_esm_2026_11", "page": "6", "section": "Ball Manufacturing Specifications > Physical Specifications"}


# Grip layout (gameplay_assumption): direction of the hole from the centre as azimuth and polar angle in
# degrees, and its depth in metres. Thumb toward -Y, fingers toward +Y. The pin of the weight block is +Z.
HOLES = ((-90.0, 28.0, 0.062), (72.0, 27.0, 0.042), (108.0, 27.0, 0.042))
BEVEL = 0.0022
SLEEVE = 0.0016


def hole_frame(azimuth: float, polar: float) -> Matrix:
    """Turns +Z to the axis of the hole."""
    a, p = math.radians(azimuth), math.radians(polar)
    n = Vector((math.sin(p) * math.cos(a), math.sin(p) * math.sin(a), math.cos(p)))
    return n.to_track_quat("Z", "Y").to_matrix().to_4x4()


def lathed(profile: list[tuple[float, float]], frame: Matrix, segments: int = 40) -> Geo:
    """A closed or open turned shape from (radius, height) pairs, on the axis of a hole."""
    geo = Geo().lathe(profile, segments=segments)
    geo.bm.transform(frame)
    return geo


def drill(ball: bpy.types.Object, radius: float, hole_d: float) -> None:
    """Cuts the holes with a bevelled rim out of the visible sphere."""
    r = hole_d / 2
    for azimuth, polar, depth in HOLES:
        rim = math.sqrt(radius * radius - (r + BEVEL) ** 2)
        low = math.sqrt(radius * radius - r * r) - BEVEL
        top = radius + 0.01
        slope = (r + BEVEL - r) / (rim - low)
        cutter_mesh = lathed([(0.0, radius - depth), (r, radius - depth), (r, low), (r + slope * (top - low), top), (0.0, top)],
                             hole_frame(azimuth, polar)).to_mesh("_drill")
        cutter = bpy.data.objects.new("_drill", cutter_mesh)
        bpy.context.scene.collection.objects.link(cutter)
        cut = ball.modifiers.new("drill", "BOOLEAN")
        cut.operation, cut.solver, cut.object = "DIFFERENCE", "EXACT", cutter
        bpy.context.view_layer.update()
        done = bpy.data.meshes.new_from_object(ball.evaluated_get(bpy.context.evaluated_depsgraph_get()))
        ball.modifiers.remove(cut)
        old, ball.data = ball.data, done
        name = old.name
        bpy.data.meshes.remove(old)
        done.name = name
        bpy.data.objects.remove(cutter)
        bpy.data.meshes.remove(cutter_mesh)


def inserts(radius: float, hole_d: float) -> Geo:
    """The sleeve and the floor of every hole, a little below the bevel."""
    r = hole_d / 2 - 0.0002
    geo = Geo()
    for azimuth, polar, depth in HOLES:
        top = math.sqrt(radius * radius - hole_d * hole_d / 4) - BEVEL - 0.0008
        floor = radius - depth + 0.0003
        geo.merge(lathed([(0.0, floor), (r, floor), (r, top), (r - SLEEVE, top), (r - SLEEVE, floor + 0.001), (0.0, floor + 0.001)],
                         hole_frame(azimuth, polar)))
    return geo


def engraving(radius: float, weight: int) -> Geo:
    """The weight, filled with paint, beyond the finger holes. It follows the surface."""
    polar = math.radians(50.0)
    out = Vector((0.0, math.sin(polar), math.cos(polar)))
    up = Vector((0.0, math.cos(polar), -math.sin(polar)))
    geo = Geo().text(str(weight), 0.013, tuple(out * radius), tuple(up.cross(out)), tuple(up), depth=0.0004)
    bmesh.ops.triangulate(geo.bm, faces=geo.bm.faces)
    for _ in range(3):
        long = [e for e in geo.bm.edges if e.calc_length() > 0.004]
        bmesh.ops.subdivide_edges(geo.bm, edges=long, cuts=1)
        bmesh.ops.triangulate(geo.bm, faces=[f for f in geo.bm.faces if len(f.verts) > 3])
    for v in geo.bm.verts:
        height = v.co.dot(out) - radius
        flat = v.co - out * height
        v.co = flat.normalized() * (radius - 0.0003 + height)
    return geo


def main() -> None:
    first = True
    for weight in WEIGHTS:
        name = f"ball_{weight}lb"
        b = AssetBuilder(name, fresh_file=first)
        first = False
        radius = b.dim("ball.diameter") / 2
        b.dim(f"ball.weight_{weight}lb")
        hole_d = b.dim("ball.finger_hole_diameter")
        ball = b.part(name, Geo().sphere(radius, segments=96, rings=48), (0.0, 0.0, 0.0), None, name,
                      collision="convex", collision_geo=Geo().sphere(radius, segments=24, rings=12), source=USBC_P6,
                      note="Origin at the centre. Mass for Godot: assets/dimensions.json ball.weight_%dlb." % weight)
        drill(ball, radius, hole_d)
        ball.data.polygons.foreach_set("use_smooth", [True] * len(ball.data.polygons))
        ball.data.set_sharp_from_angle(angle=math.radians(25))
        b.extra_mesh(ball, 1, inserts(radius, hole_d), "ball_hole")
        b.extra_mesh(ball, 2, engraving(radius, weight), "ball_mark")
        b.finish()


if __name__ == "__main__":
    run(main)
