"""Validate exported GLBs against docs/ASSET_CONTRACT.md. Exits non-zero on any failure.

It reads the GLB files (what Godot imports), not the Blender scenes. Runs with the project venv
or with Blender's Python:

    .venv/bin/python tools/blender/validate_assets.py                 # every asset in the manifest
    .venv/bin/python tools/blender/validate_assets.py --asset pinsetter
    blender --background --python tools/blender/validate_assets.py -- --asset lane
    .venv/bin/python tools/blender/validate_assets.py --asset proof --glb x.glb --records DIR --fixture

Checks (ASSET_CONTRACT section 9, plus the Track 2 rules in assets/README.md):
  names      every node is ``<owner>`` or ``<owner>__<suffix>``; owner is a registry ID that lives
             in this asset, or a prop the manifest declares for it; no Blender ``.NNN`` names;
             extras carry the matching ``component_id`` (or ``prop_id``)
  hierarchy  a component's nearest component ancestor is its registry ``parent_id``
  scale      every node has scale (1, 1, 1) and uses TRS, not a matrix
  rotation   static components and helpers have identity rotation
  pivots     every movable component has a recorded pivot; its exported origin and axis match the
             record (Blender (x, y, z) -> glTF (x, z, -y)); the origin lies on or near the part
  collision  every mesh-bearing component or prop has exactly one ``__col`` child unless the
             manifest lists it as non-collidable
  meshes     a mesh is never shared by different components; no flat (zero-thickness) mesh;
             every visual primitive has a material
  coverage   every registry component homed in this asset is present or deferred with a reason
  animation  names are ``<component_id>__<action>``, recorded with a source, and target their owner
  export     no cameras, lights or Draco; the sidecar matches the GLB byte for byte (sha256)
"""

from __future__ import annotations

import argparse
import math
import sys
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

sys.path.insert(0, str(Path(__file__).resolve().parent))

from bslib import gltf as g  # noqa: E402
from bslib import registry as reg  # noqa: E402
from bslib import sidecar as sc  # noqa: E402
from bslib.cli import run  # noqa: E402

POS_TOL = 1e-3  # metres: exported origin vs recorded pivot
ROT_TOL = 1e-5
SCALE_TOL = 1e-5
MIN_EXTENT = 1e-5  # metres: thinner than this on any axis counts as flat
FORBIDDEN_EXTENSIONS = {"KHR_draco_mesh_compression", "KHR_lights_punctual", "EXT_meshopt_compression"}


@dataclass
class Report:
    asset: str
    errors: list[str] = field(default_factory=list)
    stats: dict[str, int] = field(default_factory=dict)

    def err(self, msg: str) -> None:
        self.errors.append(msg)


def strip_index(component_id: str) -> str:
    parts = component_id.split(".")
    return ".".join(parts[:2])


def is_identity_rotation(q: g.Quat) -> bool:
    return abs(q[0]) < ROT_TOL and abs(q[1]) < ROT_TOL and abs(q[2]) < ROT_TOL and abs(abs(q[3]) - 1.0) < ROT_TOL


def expand(lo: g.Vec3, hi: g.Vec3, margin: float) -> tuple[g.Vec3, g.Vec3]:
    return (lo[0] - margin, lo[1] - margin, lo[2] - margin), (hi[0] + margin, hi[1] + margin, hi[2] + margin)


def union(boxes: list[tuple[g.Vec3, g.Vec3]]) -> tuple[g.Vec3, g.Vec3] | None:
    if not boxes:
        return None
    lo = tuple(min(b[0][i] for b in boxes) for i in range(3))
    hi = tuple(max(b[1][i] for b in boxes) for i in range(3))
    return lo, hi  # type: ignore[return-value]


def inside(p: g.Vec3, lo: g.Vec3, hi: g.Vec3) -> bool:
    return all(lo[i] <= p[i] <= hi[i] for i in range(3))


def validate(asset: str, glb: Path, records_path: Path, *, fixture: bool, manifest: dict[str, Any],
             registry: dict[str, dict[str, Any]]) -> Report:
    rep = Report(asset)
    spec = manifest["assets"].get(asset, {"props": {}})
    props: dict[str, Any] = spec.get("props", {})
    non_collidable: dict[str, str] = manifest["non_collidable"]
    if not glb.exists():
        rep.err(f"missing GLB {glb}")
        return rep
    try:
        gltf = g.read_glb(glb)
    except ValueError as exc:
        rep.err(str(exc))
        return rep
    if not records_path.exists():
        rep.err(f"missing build record {records_path} (run the asset's build script)")
        records: dict[str, Any] = {"objects": {}, "pivots": {}, "animations": {}, "deferred": {}}
    else:
        records = reg.load_json(records_path)

    # -- export-level -------------------------------------------------------------------------
    used = set(gltf.get("extensionsUsed", [])) | set(gltf.get("extensionsRequired", []))
    for ext in sorted(used & FORBIDDEN_EXTENSIONS):
        rep.err(f"forbidden extension {ext} (ASSET_CONTRACT section 8)")
    if gltf.get("cameras"):
        rep.err("GLB contains cameras")

    nodes = g.walk_nodes(gltf)
    all_node_count = len(gltf.get("nodes", []))
    if len(nodes) != all_node_count:
        rep.err(f"{all_node_count - len(nodes)} node(s) are not reachable from the default scene")
    rep.stats["nodes"] = len(nodes)

    parsed: dict[int, reg.ParsedName] = {}
    by_name: dict[str, g.NodeInfo] = {}
    for info in nodes.values():
        if info.name in by_name:
            rep.err(f"{info.name}: duplicate node name")
        by_name[info.name] = info
        if reg.BLENDER_DUPLICATE_RE.search(info.name):
            rep.err(f"{info.name}: Blender duplicate suffix (.NNN); rename the object")
            continue
        try:
            p = reg.parse_object_name(info.name)
        except ValueError as exc:
            rep.err(str(exc))
            continue
        parsed[info.index] = p
        is_component = bool(reg.COMPONENT_ID_RE.match(p.owner))
        if is_component:
            if p.owner not in registry:
                rep.err(f"{info.name}: {p.owner} is not in data/components/components.json")
                continue
            if not fixture:
                home = reg.home_asset_of(p.owner, registry, manifest)
                if home != asset:
                    rep.err(f"{info.name}: {p.owner} lives in {home}.glb, not {asset}.glb")
            if info.extras.get("component_id") != p.owner:
                rep.err(f"{info.name}: extras.component_id is {info.extras.get('component_id')!r}, expected {p.owner!r}")
            if "prop_id" in info.extras:
                rep.err(f"{info.name}: a component node must not carry prop_id")
        elif reg.PROP_ID_RE.match(p.owner):
            if p.owner not in props:
                rep.err(f"{info.name}: {p.owner} is neither a registry component nor a prop declared for {asset}")
                continue
            if info.extras.get("prop_id") != p.owner:
                rep.err(f"{info.name}: extras.prop_id is {info.extras.get('prop_id')!r}, expected {p.owner!r}")
            if "component_id" in info.extras:
                rep.err(f"{info.name}: a prop node must not carry component_id")
        else:
            rep.err(f"{info.name}: not a component ID or prop name")

    # Godot renames on import ('.' -> '_'); two siblings must not end up with the same name.
    seen_godot: dict[tuple[int | None, str], str] = {}
    for info in nodes.values():
        key = (info.parent, sc.godot_name(info.name))
        if key in seen_godot:
            rep.err(f"{info.name} and {seen_godot[key]} get the same Godot node name {key[1]!r}")
        seen_godot[key] = info.name

    # -- transforms ---------------------------------------------------------------------------
    for info in nodes.values():
        if info.has_matrix:
            rep.err(f"{info.name}: uses a matrix; export TRS")
        if any(abs(s - 1.0) > SCALE_TOL for s in info.scale):
            rep.err(f"{info.name}: scale {info.scale} is not applied")
        p = parsed.get(info.index)
        if p is None:
            continue
        movable = (p.owner in registry and registry[p.owner].get("movable")) and p.suffix in (None, "pivot")
        if not movable and not is_identity_rotation(info.rotation):
            rep.err(f"{info.name}: static node has rotation {info.rotation}; apply rotation")
        if p.suffix and p.suffix != "pivot":
            if any(abs(t) > 1e-6 for t in info.translation) or not is_identity_rotation(info.rotation):
                rep.err(f"{info.name}: helper must sit at its owner's origin (identity local transform)")

    # -- hierarchy and helpers ------------------------------------------------------------------
    def nearest_component_ancestor(info: g.NodeInfo) -> str | None:
        cur = info.parent
        while cur is not None:
            p = parsed.get(cur)
            if p is not None and p.suffix is None and reg.COMPONENT_ID_RE.match(p.owner):
                return p.owner
            if p is not None and p.suffix not in (None, "pivot"):
                rep.err(f"{info.name}: parented under helper {nodes[cur].name}")
            cur = nodes[cur].parent
        return None

    owner_nodes: dict[str, g.NodeInfo] = {}
    for info in nodes.values():
        p = parsed.get(info.index)
        if p is None:
            continue
        if p.suffix is None:
            owner_nodes[p.owner] = info
            if p.owner in registry:
                expected_parent = registry[p.owner].get("parent_id")
                actual = nearest_component_ancestor(info)
                if fixture and expected_parent is not None and actual is None:
                    continue  # a fixture may contain a sub-tree without its registry ancestors
                if actual != expected_parent:
                    rep.err(f"{info.name}: nearest component ancestor is {actual}, registry parent_id is {expected_parent}")
        else:
            parent = nodes[info.parent] if info.parent is not None else None
            parent_p = parsed.get(parent.index) if parent else None
            if parent_p is None or parent_p.owner != p.owner or parent_p.suffix is not None:
                rep.err(f"{info.name}: a helper must be a direct child of its owner {p.owner}")

    # -- meshes ---------------------------------------------------------------------------------
    mesh_owners: dict[int, set[str]] = {}
    has_geometry: set[str] = set()
    owner_boxes: dict[str, list[tuple[g.Vec3, g.Vec3]]] = {}
    for info in nodes.values():
        p = parsed.get(info.index)
        if p is None or info.mesh is None:
            continue
        mesh_owners.setdefault(info.mesh, set()).add(p.owner)
        lo, hi = g.mesh_local_bounds(gltf, info.mesh)
        extents = [hi[i] - lo[i] for i in range(3)]
        if min(extents) < MIN_EXTENT:
            rep.err(f"{info.name}: mesh is flat (extents {tuple(round(e, 6) for e in extents)} m)")
        if p.suffix in (None, ) or (p.suffix or "").startswith("mesh_"):
            has_geometry.add(p.owner)
            box = g.world_bounds(gltf, info)
            if box:
                owner_boxes.setdefault(p.owner, []).append(box)
            for prim in gltf["meshes"][info.mesh]["primitives"]:
                if "material" not in prim:
                    rep.err(f"{info.name}: a visual primitive has no material")
        if p.suffix == "pivot":
            rep.err(f"{info.name}: a __pivot helper must be an empty")
    for mesh_index, owners in mesh_owners.items():
        bases = {strip_index(o) for o in owners}
        if len(bases) > 1:
            rep.err(f"mesh {mesh_index} is shared by different components: {sorted(owners)}")
    rep.stats["meshes"] = len(mesh_owners)

    # -- collision ------------------------------------------------------------------------------
    col_children: dict[str, list[str]] = {}
    for info in nodes.values():
        p = parsed.get(info.index)
        if p is not None and p.is_collision:
            col_children.setdefault(p.owner, []).append(info.name)
            if info.mesh is None:
                rep.err(f"{info.name}: collision helper has no mesh")
    for owner in sorted(has_geometry):
        cols = col_children.get(owner, [])
        if owner in non_collidable:
            if cols:
                rep.err(f"{owner}: listed as non_collidable but has {cols}")
        elif len(cols) != 1:
            rep.err(f"{owner}: needs exactly one __col-colonly or __col-convcolonly child, has {len(cols)}")
    for owner in col_children:
        if owner not in has_geometry:
            rep.err(f"{owner}: has a collision helper but no visual mesh")
    rep.stats["collision_shapes"] = sum(len(v) for v in col_children.values())

    # -- descendants' boxes, for movable assemblies without their own mesh -----------------------
    def subtree_boxes(info: g.NodeInfo) -> list[tuple[g.Vec3, g.Vec3]]:
        out: list[tuple[g.Vec3, g.Vec3]] = []
        stack = [info.index]
        while stack:
            idx = stack.pop()
            n = nodes[idx]
            p = parsed.get(idx)
            if n.mesh is not None and p is not None and not p.is_collision:
                box = g.world_bounds(gltf, n)
                if box:
                    out.append(box)
            stack.extend(n.children)
        return out

    # -- pivots ---------------------------------------------------------------------------------
    pivots: dict[str, Any] = records.get("pivots", {})
    for owner, info in sorted(owner_nodes.items()):
        if owner not in registry or not registry[owner].get("movable"):
            if owner in pivots:
                rep.err(f"{owner}: has a pivot record but the registry says movable: false")
            continue
        rec = pivots.get(owner)
        if rec is None:
            rep.err(f"{owner}: movable component without a pivot record (axis, travel, source)")
            continue
        target = by_name.get(f"{owner}__pivot") if rec.get("via_pivot_empty") else info
        if target is None:
            rep.err(f"{owner}: pivot record says __pivot empty, but none was exported")
            continue
        origin = (target.world[0][3], target.world[1][3], target.world[2][3])
        expected = g.blender_to_gltf(tuple(rec["origin"]))  # type: ignore[arg-type]
        dist = math.dist(origin, expected)
        if dist > POS_TOL:
            rep.err(f"{owner}: exported pivot {tuple(round(c, 4) for c in origin)} is {dist:.4f} m from the recorded "
                    f"{tuple(round(c, 4) for c in expected)} (glTF axes)")
        axis_expected = g.normalize(g.blender_to_gltf(tuple(rec["axis_vector"])))  # type: ignore[arg-type]
        # The record's axis is the part's local axis at rest; it must still point the same way.
        axis_world = g.normalize(g.mat4_dir(target.world, axis_expected))
        if sum(a * b for a, b in zip(axis_world, axis_expected)) < 0.9999:
            rep.err(f"{owner}: rotation axis now points {axis_world}, recorded {axis_expected}")
        if rec["motion"] not in ("rotary", "linear"):
            rep.err(f"{owner}: pivot motion {rec['motion']!r} is not rotary or linear")
        travel = rec.get("travel", {})
        if not (isinstance(travel.get("min"), (int, float)) and isinstance(travel.get("max"), (int, float))
                and travel["min"] <= travel["max"] and travel.get("unit") in ("deg", "m")):
            rep.err(f"{owner}: travel limits must be numbers with min <= max and unit deg or m")
        if not rec.get("motion_source"):
            rep.err(f"{owner}: pivot has no motion source (citation or gameplay_assumption)")
        # Independent check: the joint must be on or next to the part it moves.
        boxes = subtree_boxes(info)
        box = union(boxes)
        if box is None:
            rep.err(f"{owner}: movable component has no geometry to check its pivot against")
            continue
        size = max(box[1][i] - box[0][i] for i in range(3))
        lo, hi = expand(box[0], box[1], max(0.03, 0.05 * size))
        if not inside(origin, lo, hi):
            rep.err(f"{owner}: pivot {tuple(round(c, 3) for c in origin)} is away from the part's geometry")
    rep.stats["pivots_checked"] = sum(1 for o in owner_nodes if o in registry and registry[o].get("movable"))

    # -- records vs GLB -------------------------------------------------------------------------
    for owner in records.get("objects", {}):
        if owner not in owner_nodes:
            rep.err(f"{owner}: in the build record but not in the GLB (rebuild, or re-export after editing)")

    # -- coverage -------------------------------------------------------------------------------
    if not fixture:
        deferred: dict[str, str] = records.get("deferred", {})
        for cid in reg.components_for_asset(asset, registry, manifest):
            if cid in owner_nodes:
                if cid in deferred:
                    rep.err(f"{cid}: modelled but also listed as deferred")
                continue
            if cid not in deferred or not str(deferred[cid]).strip():
                rep.err(f"{cid}: lives in {asset}.glb but is neither modelled nor deferred with a reason")
        rep.stats["components"] = sum(1 for o in owner_nodes if o in registry)
        rep.stats["deferred"] = len(deferred)

    # -- animations -----------------------------------------------------------------------------
    anim_records: dict[str, Any] = records.get("animations", {})
    exported_names: set[str] = set()
    for anim in gltf.get("animations", []):
        name = anim.get("name", "")
        exported_names.add(name)
        m = reg.ANIMATION_NAME_RE.match(name)
        if not m or not reg.COMPONENT_ID_RE.match(m.group("owner")):
            rep.err(f"animation {name!r}: name must be <component_id>__<action>")
            continue
        owner = m.group("owner")
        if reg.GODOT_LOOP_SUFFIX_RE.search(name):
            rep.err(f"animation {name}: Godot strips a _loop/_cycle suffix from animation names on import (loop hint)")
        if owner not in owner_nodes:
            rep.err(f"animation {name}: {owner} is not in this GLB")
        rec = anim_records.get(name)
        if rec is None or not rec.get("motion_source"):
            rep.err(f"animation {name}: not recorded with a motion source")
        for ch in anim.get("channels", []):
            target = nodes.get(ch["target"].get("node"))
            if target is None:
                rep.err(f"animation {name}: targets a node outside the scene")
                continue
            p = parsed.get(target.index)
            if p is None or p.owner != owner or p.suffix not in (None, "pivot"):
                rep.err(f"animation {name}: animates {target.name}, not its owner {owner}")
    for name in anim_records:
        if name not in exported_names:
            rep.err(f"animation {name}: recorded but not exported")
    rep.stats["animations"] = len(exported_names)

    # -- sidecar --------------------------------------------------------------------------------
    side_path = sc.sidecar_path_for(glb)
    if not side_path.exists():
        rep.err(f"missing sidecar {side_path.name}")
    else:
        current = reg.load_json(side_path)
        expected = sc.build_sidecar(asset, glb)
        if current.get("glb_sha256") != expected["glb_sha256"]:
            rep.err(f"{side_path.name} was written for a different GLB (sha256 mismatch); re-export")
        elif current != expected:
            rep.err(f"{side_path.name} does not match the GLB; re-export")
    return rep


def main() -> int:
    argv = sys.argv[sys.argv.index("--") + 1 :] if "--" in sys.argv else sys.argv[1:]
    parser = argparse.ArgumentParser(description="Validate exported GLBs against the asset contract.")
    parser.add_argument("--asset", action="append", help="asset name (repeatable); default: every manifest asset")
    parser.add_argument("--glb", type=Path, help="validate this file instead of the manifest path (one --asset)")
    parser.add_argument("--records", type=Path, help="build_records directory (default assets/build_records)")
    parser.add_argument("--fixture", action="store_true", help="test fixture: skip home-asset and coverage checks")
    args = parser.parse_args(argv)
    manifest = reg.load_manifest()
    registry = reg.load_registry()
    assets = args.asset or list(manifest["assets"])
    if args.glb and len(assets) != 1:
        raise SystemExit("--glb needs exactly one --asset")
    records_dir = args.records or reg.BUILD_RECORDS_DIR
    failed = 0
    for asset in assets:
        if args.glb:
            glb = args.glb
        elif asset in manifest["assets"]:
            glb = reg.REPO_ROOT / manifest["assets"][asset]["glb"]
        else:
            raise SystemExit(f"unknown asset {asset}")
        rep = validate(asset, glb, records_dir / f"{asset}.json", fixture=args.fixture,
                       manifest=manifest, registry=registry)
        stats = ", ".join(f"{k}={v}" for k, v in rep.stats.items())
        if rep.errors:
            failed += 1
            print(f"FAIL {asset} ({stats}): {len(rep.errors)} error(s)")
            for e in rep.errors:
                print(f"  - {e}")
        else:
            print(f"ok   {asset} ({stats})")
    return 1 if failed else 0


if __name__ == "__main__":
    run(main)
