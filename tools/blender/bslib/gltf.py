"""Read a GLB with the standard library and derive what the validator and the sidecar need.

The GLB is the source of truth for validation and for the sidecar: what Godot imports is the
file, not the Blender scene that produced it.
"""

from __future__ import annotations

import hashlib
import json
import math
import struct
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

GLB_MAGIC: int = 0x46546C67  # b"glTF"
CHUNK_JSON: int = 0x4E4F534A
CHUNK_BIN: int = 0x004E4942

Vec3 = tuple[float, float, float]
Quat = tuple[float, float, float, float]  # glTF order: x, y, z, w
Mat4 = tuple[tuple[float, float, float, float], ...]


def read_glb(path: Path) -> dict[str, Any]:
    """Return the glTF JSON chunk of a binary glTF file."""
    data = path.read_bytes()
    if len(data) < 20:
        raise ValueError(f"{path}: too short to be a GLB")
    magic, version, length = struct.unpack_from("<III", data, 0)
    if magic != GLB_MAGIC:
        raise ValueError(f"{path}: not a GLB (bad magic)")
    if version != 2:
        raise ValueError(f"{path}: glTF version {version}, expected 2")
    if length != len(data):
        raise ValueError(f"{path}: header length {length} != file size {len(data)}")
    chunk_length, chunk_type = struct.unpack_from("<II", data, 12)
    if chunk_type != CHUNK_JSON:
        raise ValueError(f"{path}: first chunk is not JSON")
    raw = data[20 : 20 + chunk_length]
    gltf: dict[str, Any] = json.loads(raw.decode("utf-8"))
    return gltf


def read_glb_bin(path: Path) -> bytes:
    """Return the binary chunk of a GLB (empty if it has none)."""
    data = path.read_bytes()
    json_length = struct.unpack_from("<I", data, 12)[0]
    offset = 20 + json_length
    if offset + 8 > len(data):
        return b""
    chunk_length, chunk_type = struct.unpack_from("<II", data, offset)
    if chunk_type != CHUNK_BIN:
        raise ValueError(f"{path}: second chunk is not BIN")
    return data[offset + 8 : offset + 8 + chunk_length]


def read_vec2_accessor(gltf: dict[str, Any], blob: bytes, accessor_index: int) -> list[tuple[float, float]]:
    """A float VEC2 accessor (texture coordinates) of a GLB whose data is in its own BIN chunk."""
    acc: dict[str, Any] = gltf["accessors"][accessor_index]
    if acc.get("type") != "VEC2" or acc.get("componentType") != 5126 or "sparse" in acc:
        raise ValueError(f"accessor {accessor_index} is not a plain float VEC2")
    view: dict[str, Any] = gltf["bufferViews"][acc["bufferView"]]
    if view.get("buffer", 0) != 0:
        raise ValueError(f"accessor {accessor_index} is not in the GLB's own buffer")
    stride = view.get("byteStride") or 8
    start = view.get("byteOffset", 0) + acc.get("byteOffset", 0)
    return [struct.unpack_from("<ff", blob, start + i * stride) for i in range(acc["count"])]


def sha256_of(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


# --- small linear algebra (column vectors, row-major tuples) ---------------------------------

def quat_to_mat3(q: Quat) -> tuple[Vec3, Vec3, Vec3]:
    x, y, z, w = q
    return (
        (1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)),
        (2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)),
        (2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)),
    )


def trs_to_mat4(t: Vec3, r: Quat, s: Vec3) -> Mat4:
    m = quat_to_mat3(r)
    return (
        (m[0][0] * s[0], m[0][1] * s[1], m[0][2] * s[2], t[0]),
        (m[1][0] * s[0], m[1][1] * s[1], m[1][2] * s[2], t[1]),
        (m[2][0] * s[0], m[2][1] * s[1], m[2][2] * s[2], t[2]),
        (0.0, 0.0, 0.0, 1.0),
    )


def mat4_mul(a: Mat4, b: Mat4) -> Mat4:
    return tuple(
        tuple(sum(a[i][k] * b[k][j] for k in range(4)) for j in range(4)) for i in range(4)
    )


IDENTITY4: Mat4 = ((1.0, 0.0, 0.0, 0.0), (0.0, 1.0, 0.0, 0.0), (0.0, 0.0, 1.0, 0.0), (0.0, 0.0, 0.0, 1.0))


def mat4_point(m: Mat4, p: Vec3) -> Vec3:
    return (
        m[0][0] * p[0] + m[0][1] * p[1] + m[0][2] * p[2] + m[0][3],
        m[1][0] * p[0] + m[1][1] * p[1] + m[1][2] * p[2] + m[1][3],
        m[2][0] * p[0] + m[2][1] * p[1] + m[2][2] * p[2] + m[2][3],
    )


def mat4_dir(m: Mat4, d: Vec3) -> Vec3:
    return (
        m[0][0] * d[0] + m[0][1] * d[1] + m[0][2] * d[2],
        m[1][0] * d[0] + m[1][1] * d[1] + m[1][2] * d[2],
        m[2][0] * d[0] + m[2][1] * d[1] + m[2][2] * d[2],
    )


def normalize(v: Vec3) -> Vec3:
    n = math.sqrt(v[0] ** 2 + v[1] ** 2 + v[2] ** 2)
    if n == 0:
        return (0.0, 0.0, 0.0)
    return (v[0] / n, v[1] / n, v[2] / n)


def blender_to_gltf(v: Vec3) -> Vec3:
    """Blender (x, y, z), Z-up, maps to glTF/Godot (x, z, -y) (ASSET_CONTRACT section 2)."""
    return (v[0], v[2], -v[1])


def gltf_to_blender(v: Vec3) -> Vec3:
    return (v[0], -v[2], v[1])


# --- scene walk -------------------------------------------------------------------------------

@dataclass
class NodeInfo:
    index: int
    name: str
    parent: int | None
    path: str
    translation: Vec3
    rotation: Quat
    scale: Vec3
    has_matrix: bool
    world: Mat4
    mesh: int | None
    extras: dict[str, Any]
    children: list[int] = field(default_factory=list)


def walk_nodes(gltf: dict[str, Any]) -> dict[int, NodeInfo]:
    """Every node reachable from the default scene, with its world matrix and slash path."""
    nodes: list[dict[str, Any]] = gltf.get("nodes", [])
    scenes: list[dict[str, Any]] = gltf.get("scenes", [])
    scene_index: int = gltf.get("scene", 0)
    roots: list[int] = scenes[scene_index].get("nodes", []) if scenes else []
    out: dict[int, NodeInfo] = {}

    def visit(index: int, parent: int | None, parent_world: Mat4, parent_path: str) -> None:
        node = nodes[index]
        name: str = node.get("name", f"node_{index}")
        t: Vec3 = tuple(node.get("translation", (0.0, 0.0, 0.0)))  # type: ignore[assignment]
        r: Quat = tuple(node.get("rotation", (0.0, 0.0, 0.0, 1.0)))  # type: ignore[assignment]
        s: Vec3 = tuple(node.get("scale", (1.0, 1.0, 1.0)))  # type: ignore[assignment]
        has_matrix = "matrix" in node
        if has_matrix:
            flat: list[float] = node["matrix"]  # column-major
            local: Mat4 = tuple(tuple(flat[c * 4 + r_] for c in range(4)) for r_ in range(4))  # type: ignore[assignment]
        else:
            local = trs_to_mat4(t, r, s)
        world = mat4_mul(parent_world, local)
        path = f"{parent_path}/{name}" if parent_path else name
        info = NodeInfo(
            index=index,
            name=name,
            parent=parent,
            path=path,
            translation=t,
            rotation=r,
            scale=s,
            has_matrix=has_matrix,
            world=world,
            mesh=node.get("mesh"),
            extras=dict(node.get("extras", {}) or {}),
            children=list(node.get("children", [])),
        )
        out[index] = info
        for child in info.children:
            visit(child, index, world, path)

    for root in roots:
        visit(root, None, IDENTITY4, "")
    return out


def mesh_local_bounds(gltf: dict[str, Any], mesh_index: int) -> tuple[Vec3, Vec3]:
    """Min and max of every POSITION accessor of a mesh, in the node's local (glTF) space."""
    accessors: list[dict[str, Any]] = gltf["accessors"]
    lo = [math.inf, math.inf, math.inf]
    hi = [-math.inf, -math.inf, -math.inf]
    for prim in gltf["meshes"][mesh_index]["primitives"]:
        acc = accessors[prim["attributes"]["POSITION"]]
        for axis in range(3):
            lo[axis] = min(lo[axis], acc["min"][axis])
            hi[axis] = max(hi[axis], acc["max"][axis])
    return (lo[0], lo[1], lo[2]), (hi[0], hi[1], hi[2])


def bounds_corners(lo: Vec3, hi: Vec3) -> list[Vec3]:
    return [(x, y, z) for x in (lo[0], hi[0]) for y in (lo[1], hi[1]) for z in (lo[2], hi[2])]


def world_bounds(gltf: dict[str, Any], info: NodeInfo) -> tuple[Vec3, Vec3] | None:
    if info.mesh is None:
        return None
    lo, hi = mesh_local_bounds(gltf, info.mesh)
    pts = [mat4_point(info.world, c) for c in bounds_corners(lo, hi)]
    return (
        (min(p[0] for p in pts), min(p[1] for p in pts), min(p[2] for p in pts)),
        (max(p[0] for p in pts), max(p[1] for p in pts), max(p[2] for p in pts)),
    )
