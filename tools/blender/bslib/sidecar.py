"""Build the component sidecar (``assets/models/<name>.components.json``) from a written GLB.

ASSET_CONTRACT section 3: the sidecar maps each exported node path to its component ID, so
Godot can resolve components even if glTF ``extras`` do not arrive as node metadata. It is
derived from the GLB file itself, never from the Blender scene, so it always describes what
Godot will import.
"""

from __future__ import annotations

from pathlib import Path
from typing import Any

from . import gltf as g
from . import registry as reg

GENERATOR = "tools/blender/export_glb.py"


def role_of(name: str) -> str:
    try:
        parsed = reg.parse_object_name(name)
    except ValueError:
        return "invalid"
    if parsed.suffix is None:
        return "component" if reg.COMPONENT_ID_RE.match(parsed.owner) else "prop"
    if parsed.is_collision or parsed.is_mirror_collision:
        return "collision"
    if parsed.is_pivot:
        return "pivot"
    if parsed.is_mirror:
        return "mirror"
    return "mesh_part"


def godot_name(gltf_name: str) -> str:
    """The node name Godot 4.7.2 gives a glTF node on import (observed by the round-trip test,
    tools/blender/tests/test_godot_roundtrip.py): '.' becomes '_', and a collision helper loses
    its -colonly / -convcolonly hint and becomes a StaticBody3D named ``<owner>__col``."""
    name = gltf_name
    for hint in ("-convcolonly", "-colonly"):
        if name.endswith(hint):
            name = name[: -len(hint)]
            break
    return name.replace(".", "_")


def build_sidecar(asset: str, glb_path: Path) -> dict[str, Any]:
    gltf = g.read_glb(glb_path)
    nodes = g.walk_nodes(gltf)
    entries: list[dict[str, Any]] = []
    for info in sorted(nodes.values(), key=lambda n: n.path):
        godot_path = "/".join(godot_name(part) for part in info.path.split("/"))
        entries.append({
            "path": info.path,
            "godot_path": godot_path,
            "gltf_node": info.index,
            "name": info.name,
            "role": role_of(info.name),
            "component_id": info.extras.get("component_id"),
            "prop_id": info.extras.get("prop_id"),
        })
    animations: list[dict[str, Any]] = []
    for anim in gltf.get("animations", []):
        targets = sorted({nodes[ch["target"]["node"]].path for ch in anim.get("channels", []) if ch["target"].get("node") in nodes})
        owner = reg.ANIMATION_NAME_RE.match(anim.get("name", ""))
        animations.append({
            "name": anim.get("name"),
            "godot_name": godot_name(anim.get("name", "")),
            "component_id": owner.group("owner") if owner else None,
            "target_paths": targets,
        })
    try:
        glb_rel = str(glb_path.resolve().relative_to(reg.REPO_ROOT))
    except ValueError:
        glb_rel = glb_path.name
    return {
        "asset": asset,
        "glb": glb_rel,
        "glb_sha256": g.sha256_of(glb_path),
        "generator": GENERATOR,
        "note": ("path: glTF node names joined with '/' from the scene root. godot_path: the same node after a Godot 4.7.2 "
                 "import, relative to the imported scene root ('.' -> '_', collision hints dropped; verified by "
                 "tools/blender/tests/test_godot_roundtrip.py). Godot keeps glTF extras as node metadata 'extras' "
                 "(a Dictionary), so get_meta('extras')['component_id'] is the primary lookup; never resolve by node name."),
        "nodes": entries,
        "animations": sorted(animations, key=lambda a: a["name"] or ""),
    }


def sidecar_path_for(glb_path: Path) -> Path:
    return glb_path.with_name(glb_path.stem + ".components.json")
