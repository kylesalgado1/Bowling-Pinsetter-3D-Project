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
  driven     every material the build record lists under ``driven_materials`` (scrolling loops,
             screens) is on the recorded node and nowhere else, with texture coordinates; a
             scrolling loop has a repeating base-colour texture and its U spans the recorded
             whole number of tiles; a screen's UVs fill 0 to 1; a ``scroll_*`` material is recorded
  export     no cameras, lights or Draco; the sidecar matches the GLB byte for byte (sha256)
"""

from __future__ import annotations

import argparse
import math
import sys
from struct import error as struct_error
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
        if p.is_mirror:
            pass  # a sibling of its owner with its own hinge origin; its rest rotation is checked just above
        elif p.is_mirror_collision:
            if any(abs(t) > 1e-6 for t in info.translation) or not is_identity_rotation(info.rotation):
                rep.err(f"{info.name}: a mirror's collision shape must sit at the mirror's origin (identity local transform)")
        elif p.suffix and p.suffix != "pivot":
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
        elif p.is_mirror or p.is_mirror_collision:
            continue  # checked below, once every owner node is known
        else:
            parent = nodes[info.parent] if info.parent is not None else None
            parent_p = parsed.get(parent.index) if parent else None
            if parent_p is None or parent_p.owner != p.owner or parent_p.suffix is not None:
                rep.err(f"{info.name}: a helper must be a direct child of its owner {p.owner}")

    # A __mirror is the owner's twin: a sibling with its own hinge, never a child (it would inherit the owner's
    # turn). Only a movable component can have one, and its collision shape is its own child.
    mirror_nodes: dict[str, g.NodeInfo] = {}
    for info in nodes.values():
        p = parsed.get(info.index)
        if p is None or not p.is_mirror:
            continue
        if p.owner in mirror_nodes:
            rep.err(f"{info.name}: {p.owner} has more than one __mirror")
        mirror_nodes[p.owner] = info
        owner_info = owner_nodes.get(p.owner)
        if owner_info is None:
            rep.err(f"{info.name}: its owner {p.owner} is not in this GLB")
        elif info.parent != owner_info.parent:
            rep.err(f"{info.name}: a __mirror must be a sibling of its owner {p.owner} (same parent node)")
        if not (p.owner in registry and registry[p.owner].get("movable")):
            rep.err(f"{info.name}: only a movable component can have a __mirror")
        if info.mesh is None:
            rep.err(f"{info.name}: a __mirror must have a mesh")
    for info in nodes.values():
        p = parsed.get(info.index)
        if p is None or not p.is_mirror_collision:
            continue
        parent_p = parsed.get(info.parent) if info.parent is not None else None
        if parent_p is None or parent_p.owner != p.owner or not parent_p.is_mirror:
            rep.err(f"{info.name}: a mirror's collision shape must be a direct child of {p.owner}__mirror")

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
        if p.suffix in (None, ) or (p.suffix or "").startswith("mesh_") or p.is_mirror:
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
    mirror_cols: dict[str, list[str]] = {}
    for info in nodes.values():
        p = parsed.get(info.index)
        if p is not None and p.is_mirror_collision:
            mirror_cols.setdefault(p.owner, []).append(info.name)
            if info.mesh is None:
                rep.err(f"{info.name}: collision helper has no mesh")
    for owner in sorted(set(mirror_nodes) | set(mirror_cols)):
        cols = mirror_cols.get(owner, [])
        if owner not in mirror_nodes:
            rep.err(f"{owner}: has {cols} but no __mirror")
        elif owner in non_collidable:
            if cols:
                rep.err(f"{owner}: listed as non_collidable but its mirror has {cols}")
        elif len(cols) != 1:
            rep.err(f"{owner}__mirror: needs exactly one __mirror_col-colonly or __mirror_col-convcolonly child, has {len(cols)}")
    rep.stats["collision_shapes"] = sum(len(v) for v in col_children.values()) + sum(len(v) for v in mirror_cols.values())

    # -- descendants' boxes, for movable assemblies without their own mesh -----------------------
    def subtree_boxes(info: g.NodeInfo) -> list[tuple[g.Vec3, g.Vec3]]:
        out: list[tuple[g.Vec3, g.Vec3]] = []
        stack = [info.index]
        while stack:
            idx = stack.pop()
            n = nodes[idx]
            p = parsed.get(idx)
            if n.mesh is not None and p is not None and not p.is_collision and not p.is_mirror_collision:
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
        if abs(math.sqrt(sum(c * c for c in rec["axis_vector"])) - 1.0) > 1e-4:
            rep.err(f"{owner}: axis_vector {rec['axis_vector']} is not a unit vector")
        if rec["motion"] not in ("rotary", "linear"):
            rep.err(f"{owner}: pivot motion {rec['motion']!r} is not rotary or linear")
        if "path" in rec and rec["path"] not in records.get("paths", {}):
            rep.err(f"{owner}: pivot refers to path {rec['path']!r}, which the build record does not have")
        mirror = mirror_nodes.get(owner)
        mirror_rec = rec.get("mirror")
        if (mirror is None) != (mirror_rec is None):
            rep.err(f"{owner}: a __mirror node and the pivot record's mirror entry must come together")
        elif mirror is not None and mirror_rec is not None:
            if mirror_rec.get("node") != mirror.name:
                rep.err(f"{owner}: mirror entry names {mirror_rec.get('node')!r}, the node is {mirror.name}")
            if not isinstance(mirror_rec.get("factor"), (int, float)) or mirror_rec["factor"] == 0:
                rep.err(f"{owner}: mirror entry needs a non-zero factor")
            m_origin = (mirror.world[0][3], mirror.world[1][3], mirror.world[2][3])
            m_expected = g.blender_to_gltf(tuple(mirror_rec["origin"]))  # type: ignore[arg-type]
            if math.dist(m_origin, m_expected) > POS_TOL:
                rep.err(f"{owner}: exported mirror hinge {tuple(round(c, 4) for c in m_origin)} is not the recorded "
                        f"{tuple(round(c, 4) for c in m_expected)} (glTF axes)")
            m_box = union(subtree_boxes(mirror))
            if m_box is not None:
                m_size = max(m_box[1][i] - m_box[0][i] for i in range(3))
                m_lo, m_hi = expand(m_box[0], m_box[1], max(0.03, 0.05 * m_size))
                if not inside(m_origin, m_lo, m_hi):
                    rep.err(f"{owner}: mirror hinge {tuple(round(c, 3) for c in m_origin)} is away from the mirror's geometry")
        travel = rec.get("travel", {})
        if not (isinstance(travel.get("min"), (int, float)) and isinstance(travel.get("max"), (int, float))
                and travel["min"] <= travel["max"] and travel.get("unit") in ("deg", "m")):
            rep.err(f"{owner}: travel limits must be numbers with min <= max and unit deg or m")
        if not rec.get("motion_source"):
            rep.err(f"{owner}: pivot has no motion source (citation or gameplay_assumption)")
        # Independent check: the joint must be on or next to the part it moves.
        boxes = subtree_boxes(info)
        if not boxes:  # a group ID: its members carry the geometry, wherever the registry parents them
            for member in records.get("objects", {}).get(owner, {}).get("group_of", []):
                if member in owner_nodes:
                    boxes.extend(subtree_boxes(owner_nodes[member]))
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
    for owner, obj_rec in records.get("objects", {}).items():
        if owner not in owner_nodes:
            rep.err(f"{owner}: in the build record but not in the GLB (rebuild, or re-export after editing)")
        for key in ("group_of", "alias_of"):
            members = obj_rec.get(key)
            if members is None:
                continue
            if not members:
                rep.err(f"{owner}: {key} is empty")
            if key == "alias_of" and owner in has_geometry:
                rep.err(f"{owner}: an alias has no part of its own; it must be an empty")
            for member in members:
                if member not in registry:
                    rep.err(f"{owner}: {key} member {member} is not in data/components/components.json")
                elif member not in owner_nodes:
                    rep.err(f"{owner}: {key} member {member} is not modelled in this GLB")
    for name, path_rec in records.get("paths", {}).items():
        if not isinstance(path_rec.get("length_m"), (int, float)) or path_rec["length_m"] <= 0:
            rep.err(f"path {name}: needs a positive length_m")
        if not path_rec.get("source"):
            rep.err(f"path {name}: needs a source (citation or gameplay_assumption)")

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

    # -- driven materials -----------------------------------------------------------------------
    check_driven_materials(rep, gltf, glb, records, by_name)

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


UV_TOL = 1e-3
WRAP_REPEAT = 10497  # glTF sampler wrap mode; also the default when a sampler does not name one


def check_driven_materials(rep: Report, gltf: dict[str, Any], glb: Path, records: dict[str, Any],
                           by_name: dict[str, g.NodeInfo]) -> None:
    """Materials Track 3 drives at run time: the GLB must carry what the build record promises."""
    driven: dict[str, dict[str, Any]] = records.get("driven_materials", {})
    materials: list[dict[str, Any]] = gltf.get("materials", [])
    index_of = {m.get("name", ""): i for i, m in enumerate(materials)}
    for name in sorted(index_of):
        if name.startswith("scroll_") and name not in driven:
            rep.err(f"material {name}: a scroll material with no driven_materials record")
    if not driven:
        return
    blob = g.read_glb_bin(glb)
    users: dict[int, set[str]] = {}
    for info in by_name.values():
        if info.mesh is None:
            continue
        for prim in gltf["meshes"][info.mesh]["primitives"]:
            if "material" in prim:
                users.setdefault(prim["material"], set()).add(info.name)
    for name, rec in sorted(driven.items()):
        node = by_name.get(rec.get("node", ""))
        if name not in index_of:
            rep.err(f"driven material {name}: recorded but not in the GLB")
            continue
        if node is None or node.mesh is None:
            rep.err(f"driven material {name}: node {rec.get('node')!r} is not a mesh node of this GLB")
            continue
        mat_index = index_of[name]
        others = sorted(users.get(mat_index, set()) - {node.name})
        if others:
            rep.err(f"driven material {name}: also used by {others}; one node per driven material")
        prims = [p for p in gltf["meshes"][node.mesh]["primitives"] if p.get("material") == mat_index]
        if not prims:
            rep.err(f"driven material {name}: {node.name} does not use it")
            continue
        uvs: list[tuple[float, float]] = []
        for prim in prims:
            if "TEXCOORD_0" not in prim["attributes"]:
                rep.err(f"driven material {name}: {node.name} has no texture coordinates")
                continue
            try:
                uvs.extend(g.read_vec2_accessor(gltf, blob, prim["attributes"]["TEXCOORD_0"]))
            except (ValueError, struct_error) as exc:
                rep.err(f"driven material {name}: {exc}")
        if not uvs:
            continue
        u_lo, u_hi = min(u for u, _ in uvs), max(u for u, _ in uvs)
        v_lo, v_hi = min(v for _, v in uvs), max(v for _, v in uvs)
        kind = rec.get("kind")
        if kind == "scroll_loop":
            tex = materials[mat_index].get("pbrMetallicRoughness", {}).get("baseColorTexture")
            if tex is None:
                rep.err(f"driven material {name}: a scrolling loop needs a base-colour texture")
            else:
                texture = gltf["textures"][tex["index"]]
                sampler = gltf.get("samplers", [{}])[texture["sampler"]] if "sampler" in texture else {}
                if sampler.get("wrapS", WRAP_REPEAT) != WRAP_REPEAT:
                    rep.err(f"driven material {name}: its texture must repeat along U")
            tiles = rec.get("tiles")
            if not isinstance(tiles, int) or tiles < 1:
                rep.err(f"driven material {name}: recorded tiles must be a whole number")
            elif abs(u_lo) > UV_TOL or abs(u_hi - tiles) > UV_TOL:
                rep.err(f"driven material {name}: U spans {u_lo:.3f}..{u_hi:.3f}, recorded tiles {tiles}")
            length = rec.get("loop_length_m") or 0.0
            if length <= 0 or abs(rec.get("u_per_metre", 0.0) * length - (tiles or 0)) > 1e-2:
                rep.err(f"driven material {name}: u_per_metre does not match tiles / loop_length_m")
            if not rec.get("travel") or not rec.get("travel_source"):
                rep.err(f"driven material {name}: travel direction needs a source (a citation or gameplay_assumption)")
        elif kind == "screen":
            if min(u_lo, v_lo) < -UV_TOL or max(u_hi, v_hi) > 1 + UV_TOL or u_hi - u_lo < 0.9 or v_hi - v_lo < 0.9:
                rep.err(f"driven material {name}: a screen's UVs must fill 0..1 "
                        f"(U {u_lo:.3f}..{u_hi:.3f}, V {v_lo:.3f}..{v_hi:.3f})")
        else:
            rep.err(f"driven material {name}: unknown kind {kind!r}")
    rep.stats["driven_materials"] = len(driven)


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
