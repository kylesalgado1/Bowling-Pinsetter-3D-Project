"""Render an exported GLB from several angles, for a visual check of the blockout.

    blender --background --python tools/blender/render_views.py -- --glb assets/models/pinsetter.glb --out /tmp/views
        [--views front,rear,left,right,top,iso,iso_rear] [--focus xmin,ymin,zmin,xmax,ymax,zmax] [--hide-prefix wiring.]
        [--size 1400x900] [--section-x 0.0]

It imports the GLB (what Godot will see), hides collision helpers, and renders orthographic
Workbench views coloured by material. ``--focus`` frames a Blender-space box instead of the whole
model. ``--section-x`` hides everything whose centre is at x < value, for an internal view.

In motion, from a build's .blend (an imported GLB renames its actions): ``--blend`` opens the build
output instead of a GLB, ``--play`` activates every action ending in ``__<verb>`` (as clash_check.py
does) and ``--frame`` picks the frame to render. ``--only-prefix`` shows only the objects whose names
start with one of the prefixes, to look at one part without its neighbours.

    blender --background --python tools/blender/render_views.py -- --blend assets/blender/pinsetter.blend \
        --play lower_to_set swing_to_set --frame 30 --out /tmp/views --views left,iso
"""

from __future__ import annotations

import argparse
import math
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import bpy  # noqa: E402
from mathutils import Vector  # noqa: E402

from bslib.build import script_args  # noqa: E402
from bslib.cli import run  # noqa: E402

VIEWS: dict[str, tuple[tuple[float, float, float], tuple[float, float, float]]] = {
    # name: (direction from target to camera, up vector)
    "front": ((0.0, -1.0, 0.0), (0.0, 0.0, 1.0)),
    "rear": ((0.0, 1.0, 0.0), (0.0, 0.0, 1.0)),
    "left": ((-1.0, 0.0, 0.0), (0.0, 0.0, 1.0)),
    "right": ((1.0, 0.0, 0.0), (0.0, 0.0, 1.0)),
    "top": ((0.0, 0.0, 1.0), (0.0, 1.0, 0.0)),
    "bottom": ((0.0, 0.0, -1.0), (0.0, 1.0, 0.0)),
    "iso": ((-1.0, -1.2, 0.9), (0.0, 0.0, 1.0)),
    "iso_rear": ((1.0, 1.2, 0.9), (0.0, 0.0, 1.0)),
}


def main() -> None:
    p = argparse.ArgumentParser()
    p.add_argument("--glb", type=Path)
    p.add_argument("--blend", type=Path, help="open this build output instead of importing a GLB")
    p.add_argument("--play", nargs="*", default=[], help="action verbs to pose (with --blend)")
    p.add_argument("--frame", type=int, default=0, help="frame to render with --play (0 is the rest pose)")
    p.add_argument("--only-prefix", default="", help="comma-separated name prefixes: show nothing else")
    p.add_argument("--out", type=Path, required=True)
    p.add_argument("--views", default="front,rear,left,top,iso,iso_rear")
    p.add_argument("--focus", default="")
    p.add_argument("--hide-prefix", default="")
    p.add_argument("--section-x", type=float, default=None)
    p.add_argument("--size", default="1400x900")
    p.add_argument("--prefix", default="")
    a = p.parse_args(script_args())
    if (a.glb is None) == (a.blend is None):
        raise SystemExit("give exactly one of --glb and --blend")
    if a.play and a.blend is None:
        raise SystemExit("--play needs --blend (imported GLBs rename their actions)")
    if a.blend is not None:
        bpy.ops.wm.open_mainfile(filepath=str(a.blend.resolve()))
        if a.play:
            from clash_check import activate
            used = activate(a.play)
            print(f"posing {len(used)} actions at frame {a.frame}: {', '.join(sorted(used))}")
        bpy.context.scene.frame_set(a.frame)
    else:
        bpy.ops.wm.read_factory_settings(use_empty=True)
        bpy.ops.import_scene.gltf(filepath=str(a.glb.resolve()))
    hide = tuple(x for x in a.hide_prefix.split(",") if x)
    only = tuple(x for x in a.only_prefix.split(",") if x)
    shown = []
    for obj in bpy.context.scene.objects:
        if obj.type != "MESH":
            continue
        name = obj.name
        hidden = "__col" in name or "colonly" in name or bool(hide and name.startswith(hide))
        if only and not name.startswith(only):
            hidden = True
        if not hidden and a.section_x is not None:
            centre = sum((obj.matrix_world @ Vector(c) for c in obj.bound_box), Vector()) / 8
            hidden = centre.x < a.section_x
        obj.hide_render = hidden
        if not hidden:
            shown.append(obj)
    if a.focus:
        v = [float(x) for x in a.focus.split(",")]
        lo, hi = Vector(v[:3]), Vector(v[3:])
    else:
        pts = [o.matrix_world @ Vector(c) for o in shown for c in o.bound_box]
        lo = Vector((min(p.x for p in pts), min(p.y for p in pts), min(p.z for p in pts)))
        hi = Vector((max(p.x for p in pts), max(p.y for p in pts), max(p.z for p in pts)))
    centre = (lo + hi) / 2
    radius = (hi - lo).length / 2
    scene = bpy.context.scene
    scene.render.engine = "BLENDER_WORKBENCH"
    shading = scene.display.shading
    shading.light = "STUDIO"
    shading.color_type = "MATERIAL"
    shading.show_object_outline = True
    shading.show_cavity = True
    scene.display.shading.show_shadows = False
    w, h = (int(x) for x in a.size.split("x"))
    scene.render.resolution_x, scene.render.resolution_y = w, h
    scene.render.image_settings.file_format = "PNG"
    world = bpy.data.worlds.new("w")
    scene.world = world
    cam_data = bpy.data.cameras.new("cam")
    cam_data.type = "ORTHO"
    cam = bpy.data.objects.new("cam", cam_data)
    scene.collection.objects.link(cam)
    scene.camera = cam
    a.out.mkdir(parents=True, exist_ok=True)
    for view in [v for v in a.views.split(",") if v]:
        direction, up = VIEWS[view]
        d = Vector(direction).normalized()
        cam.location = centre + d * (radius * 4 + 1.0)
        forward = -d
        right = forward.cross(Vector(up)).normalized()
        true_up = right.cross(forward).normalized()
        from mathutils import Matrix
        rot = Matrix((right, true_up, -forward)).transposed()
        cam.rotation_euler = rot.to_euler()
        # Fit the box: project its corners on the camera plane.
        corners = [Vector((x, y, z)) for x in (lo.x, hi.x) for y in (lo.y, hi.y) for z in (lo.z, hi.z)]
        xs = [(c - centre).dot(right) for c in corners]
        ys = [(c - centre).dot(true_up) for c in corners]
        span_x, span_y = max(xs) - min(xs), max(ys) - min(ys)
        cam_data.ortho_scale = max(span_x, span_y * w / h) * 1.08
        cam_data.clip_start = 0.01
        cam_data.clip_end = radius * 10 + 10
        scene.render.filepath = str(a.out / f"{a.prefix}{view}.png")
        bpy.ops.render.render(write_still=True)
        print(f"rendered {scene.render.filepath}")


if __name__ == "__main__":
    run(main)
