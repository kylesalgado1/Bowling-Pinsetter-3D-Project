"""Mesh-level clash check across assets: list pairs of parts whose surfaces intersect.

Every GLB shares one world frame, so loading several into one scene shows how they fit together.
Each pair of mesh objects that belong to different components is tested with a BVH overlap.
Pairs where one component is the other's registry parent are skipped by default, because a part
mounted on its parent usually touches it. Collision helpers (``__col``) are ignored.

This is a review list, not a gate: interlocking parts (a gear on its shaft, a switch in its
housing) also intersect. Read the top of the list.

At rest, from the exported GLBs:

    blender --background --factory-startup --python tools/blender/clash_check.py -- \\
        --glb assets/models/lane.glb assets/models/pinsetter.glb assets/models/environment.glb

In motion, from a build's .blend (its actions keep their names): ``--play`` activates every action
whose name ends in ``__<verb>`` for the listed verbs (all other actions are muted), samples every frame
(or ``--frames``), and reports the pairs that do not intersect at rest, plus the pairs that touch at
rest and overlap more than ``--grow`` times as much in motion. Actions play in groups, not as a
machine cycle; loops and pigtails do not move. ``--hold`` poses other verbs at their last frame first, for
a group that runs after another has finished (``--hold lower_guard --play sweep_once``).

    blender --background --factory-startup --python tools/blender/clash_check.py -- \\
        --blend assets/blender/pinsetter.blend --glb assets/models/lane.glb \\
        --play sweep_once lower_guard --where
"""

from __future__ import annotations

import argparse
import math
import sys
from itertools import combinations
from pathlib import Path

import bpy
from mathutils import Vector
from mathutils.bvhtree import BVHTree

sys.path.insert(0, str(Path(__file__).resolve().parent))
from bslib import registry as reg  # noqa: E402
from bslib.build import _action_fcurves, script_args  # noqa: E402
from bslib.cli import run  # noqa: E402


def owner_of(obj: bpy.types.Object) -> str:
    cid = obj.get("component_id") or obj.get("prop_id")
    if cid:
        return str(cid)
    return obj.name.split("__", 1)[0]


WHERE: dict[tuple[str, str], Vector] = {}


def world_bvh(obj: bpy.types.Object) -> tuple[BVHTree, Vector, Vector, list[Vector]]:
    deps = bpy.context.evaluated_depsgraph_get()
    ev = obj.evaluated_get(deps)
    mesh = ev.to_mesh()
    mw = ev.matrix_world
    verts = [mw @ v.co for v in mesh.vertices]
    polys = [tuple(p.vertices) for p in mesh.polygons]
    centers = [sum((verts[i] for i in p), Vector()) / len(p) for p in polys]
    ev.to_mesh_clear()
    lo = Vector((min(v.x for v in verts), min(v.y for v in verts), min(v.z for v in verts)))
    hi = Vector((max(v.x for v in verts), max(v.y for v in verts), max(v.z for v in verts)))
    return BVHTree.FromPolygons(verts, polys), lo, hi, centers


def clashes(meshes: list[bpy.types.Object], parents: dict[str, str | None], all_pairs: bool) -> dict[tuple[str, str], int]:
    data = {o.name: (owner_of(o),) + world_bvh(o) for o in meshes}
    hits: dict[tuple[str, str], int] = {}
    for a, b in combinations(sorted(data), 2):
        oa, ta, la, ha, ca = data[a]
        ob, tb, lb, hb, _ = data[b]
        if oa == ob:
            continue
        if not all_pairs and (parents.get(oa) == ob or parents.get(ob) == oa):
            continue
        if any(la[i] > hb[i] or lb[i] > ha[i] for i in range(3)):
            continue
        ov = ta.overlap(tb)
        if ov:
            hits[(a, b)] = len(ov)
            WHERE[(a, b)] = sum((ca[i] for i, _ in ov), Vector()) / len(ov)
    return hits


def activate(verbs: list[str]) -> list[str]:
    """Make every action ending in ``__<verb>`` the active action of its object; return their names."""
    used: list[str] = []
    for obj in bpy.data.objects:              # silence every stashed action: only the chosen ones play
        if obj.animation_data is not None:
            for t in obj.animation_data.nla_tracks:
                t.mute = True
    for act in bpy.data.actions:
        if not any(act.name.endswith(f"__{v}") for v in verbs):
            continue
        for obj in bpy.data.objects:
            ad = obj.animation_data
            if ad is None:
                continue
            if any(s.action == act for t in ad.nla_tracks for s in t.strips):
                ad.action = act
                if hasattr(ad, "action_slot") and ad.action_slot is None and len(getattr(act, "slots", [])) > 0:
                    ad.action_slot = act.slots[0]
                used.append(act.name)
    return used


def hold(verbs: list[str]) -> list[str]:
    """Pose every object that has an action ending in ``__<verb>`` at that action's last frame and leave it there
    (no active action), so another group can play from that state: ``--hold lower_guard --play sweep_once`` is the
    sweep running after the board has dropped (OSM p.1-29), where ``--play sweep_once lower_guard`` starts both on
    frame 1. An object that also has a played action keeps the played one. Returns the held actions' names."""
    held: list[str] = []
    for act in bpy.data.actions:
        if not any(act.name.endswith(f"__{v}") for v in verbs):
            continue
        end = act.frame_range[1]
        for obj in bpy.data.objects:
            ad = obj.animation_data
            if ad is None or ad.action is not None or not any(s.action == act for t in ad.nla_tracks for s in t.strips):
                continue
            for fc in _action_fcurves(act):
                getattr(obj, fc.data_path)[fc.array_index] = fc.evaluate(end)
            held.append(act.name)
    return held


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--glb", type=Path, nargs="*", default=[])
    ap.add_argument("--blend", type=Path, help="open this build output first (needed for --play)")
    ap.add_argument("--play", nargs="*", default=[], help="action verbs to play (with --blend)")
    ap.add_argument("--hold", nargs="*", default=[],
                    help="action verbs posed at their last frame while --play runs (with --blend and --play)")
    ap.add_argument("--frames", default="", help="comma-separated frames to sample with --play (default: every frame)")
    ap.add_argument("--grow", type=float, default=1.5, help="report rest-touching pairs whose overlap grows by this factor")
    ap.add_argument("--top", type=int, default=80)
    ap.add_argument("--where", action="store_true", help="print the mean position of each overlap")
    ap.add_argument("--all-pairs", action="store_true", help="also report parent/child component pairs")
    args = ap.parse_args(script_args())

    if args.blend:
        bpy.ops.wm.open_mainfile(filepath=str(args.blend))
    else:
        bpy.ops.wm.read_factory_settings(use_empty=True)
    for glb in args.glb:
        bpy.ops.import_scene.gltf(filepath=str(glb))
    parents = {cid: c.get("parent_id") for cid, c in reg.load_registry().items()}
    meshes = [o for o in bpy.context.scene.objects
              if o.type == "MESH" and "__col" not in o.name and "colonly" not in o.name and o.data.polygons]

    used = activate(args.play) if args.play else []
    bpy.context.scene.frame_set(0)             # keys start at frame 1 with zero offset: frame 0 is the rest pose
    rest = clashes(meshes, parents, args.all_pairs)
    if args.hold:                              # after the rest list, so pairs are still judged against the true rest
        if not args.play:
            raise SystemExit("--hold needs --play")
        held = hold(args.hold)
        print(f"holding {len(held)} actions at their last frame: {', '.join(sorted(held))}")
    if not args.play:
        hits = sorted(((n, a, b) for (a, b), n in rest.items()), reverse=True)
        print(f"{len(meshes)} meshes, {len(hits)} intersecting pairs at rest "
              f"(parent/child pairs {'included' if args.all_pairs else 'skipped'})")
        for n, a, b in hits[: args.top]:
            at = f"  at ({WHERE[(a, b)].x:.3f}, {WHERE[(a, b)].y:.3f}, {WHERE[(a, b)].z:.3f})" if args.where else ""
            print(f"{n:6d}  {a}  x  {b}{at}")
        if len(hits) > args.top:
            print(f"... {len(hits) - args.top} more (raise --top)")
        return 0

    if not args.blend:
        raise SystemExit("--play needs --blend (imported GLBs rename their actions)")
    print(f"playing {len(used)} actions: {', '.join(sorted(used))}")
    scene = bpy.context.scene
    if args.frames:
        frames = [int(f) for f in args.frames.split(",") if f.strip()]
    else:  # every frame of the played actions
        last = max((int(math.ceil(a.frame_range[1])) for a in bpy.data.actions if a.name in used), default=1)
        frames = list(range(1, last + 1))
    worst: dict[tuple[str, str], tuple[int, int]] = {}
    where_at: dict[tuple[str, str], Vector] = {}
    for frame in frames:
        scene.frame_set(frame)
        for pair, n in clashes(meshes, parents, args.all_pairs).items():
            if n > worst.get(pair, (0, 0))[0]:
                worst[pair] = (n, frame)
                where_at[pair] = WHERE[pair].copy()
    new = sorted(((n, f, a, b) for (a, b), (n, f) in worst.items() if (a, b) not in rest), reverse=True)
    grown = sorted(((n, f, a, b) for (a, b), (n, f) in worst.items()
                    if (a, b) in rest and n > args.grow * rest[(a, b)]), reverse=True)

    def show(rows: list[tuple[int, int, str, str]], base: bool) -> None:
        for n, f, a, b in rows[: args.top]:
            at = f"  at ({where_at[(a, b)].x:.3f}, {where_at[(a, b)].y:.3f}, {where_at[(a, b)].z:.3f})" if args.where else ""
            was = f" (rest {rest[(a, b)]})" if base else ""
            print(f"{n:6d}  frame {f:3d}  {a}  x  {b}{was}{at}")

    print(f"{len(frames)} frames sampled; {len(new)} pairs intersect in motion but not at rest")
    show(new, False)
    print(f"{len(grown)} pairs that touch at rest overlap more than {args.grow:g}x as much in motion")
    show(grown, True)
    return 0


if __name__ == "__main__":
    run(main)
