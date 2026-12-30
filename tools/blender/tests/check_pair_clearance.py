"""Blender-side probe used by test_pair_geometry.py. Run from repository root."""

import sys
from pathlib import Path

import bpy
from mathutils import Vector
from mathutils.bvhtree import BVHTree

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from bslib import registry as reg
from clash_check import activate
from pinsetter.layout import Layout


def tree(obj, mirror_x=None):
    points = [obj.matrix_world @ v.co for v in obj.data.vertices]
    if mirror_x is not None:
        for point in points:
            point.x = 2 * mirror_x - point.x
    return BVHTree.FromPolygons(points, [tuple(p.vertices) for p in obj.data.polygons])


def check():
    dims = reg.load_json(reg.DIMENSIONS_PATH)["dimensions"]
    layout = Layout.from_dimensions(dims)
    radius = dims["ball.diameter"]["value"] / 2
    bpy.ops.wm.open_mainfile(filepath="assets/blender/pinsetter.blend")
    bpy.ops.import_scene.gltf(filepath="assets/models/lane.glb")
    activate(["open_close"])
    scene = bpy.context.scene
    scene.frame_set(1)
    # The frame carries one common box. The even kickback and door face it.
    objects = [obj for obj in scene.objects if obj.type == "MESH"]
    handed = ("ball_return.ball_door", "lane.pit", "ball_return.ball_cushion", "wiring.ball_door")
    partner = {"even." + obj.name: tree(obj, layout.accel_x) for obj in objects if obj.name.startswith(handed)}
    door = bpy.data.objects["ball_return.ball_door"]
    blocked = tree(door).find_nearest(Vector((0.790, layout.ball_door_y, -0.200)))
    assert blocked[3] < radius, "closed door must block the test ball"
    # The shaft passes through its two fixed brackets. No new fixed surface
    # (in particular the far track rod) should touch the swinging leaf.
    assembly = tree(bpy.data.objects["ball_accelerator.assembly"])
    mounts = {i for i, _ in assembly.overlap(tree(door))}
    for frame in range(1, 41):
        scene.frame_set(frame)
        assert {i for i, _ in assembly.overlap(tree(door))} <= mounts, frame
    scene.frame_set(16)
    relevant = ("ball_accelerator.", "ball_return.", "lane.pit", "wiring.ball_door", "wiring.ball_lift")
    open_side = {obj.name: tree(obj) for obj in objects if obj.name.startswith(relevant)}
    assert "ball_accelerator.box" in open_side and "even.ball_return.ball_door" in partner
    # Witness curve in the local frame. The turn ends just short of the rear
    # drum. This probe checks the opening, not the subsequent powered run.
    path = [(0.615, 1.480), (0.790, 1.480), (0.855, 1.447), (0.900, 1.375),
            (layout.accel_x, 1.335), (layout.accel_x, 1.200)]
    points = [Vector((x, layout.H + y, -0.200)) for x, y in path]
    samples = [p.lerp(q, step / 100) for p, q in zip(points, points[1:]) for step in range(101)]
    worst = min((min(t.find_nearest(v)[3] for v in samples) - radius, name)
                for name, t in {**open_side, **partner}.items())
    # Sampling interval <= 1.75 mm. Distance to a surface can drop at most
    # 0.875 mm between nearest samples. Require additional headroom.
    assert worst[0] > 0.001, worst
    print(f"Paired entry clear, minimum sampled margin {1000 * worst[0]:.3f} mm at {worst[1]}")


check()
