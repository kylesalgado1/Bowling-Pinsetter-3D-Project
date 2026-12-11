"""Blender-side building blocks shared by every Track 2 build script (runs inside Blender).

An ``AssetBuilder`` owns one asset (one collection, one GLB). It creates objects whose names
and ``component_id`` / ``prop_id`` custom properties follow docs/ASSET_CONTRACT.md, places each
object's origin on its pivot, adds collision helpers, records pivots, animations and sizes, and
writes ``assets/build_records/<asset>.json``. ``assets/DIMENSIONS.md`` is generated from those
records and from ``assets/dimensions.json``.

Geometry is described with ``Geo`` in world coordinates (``local=True`` opts out) and moved so the
object origin sits on its hinge or shaft axis while the mesh stays where the part really is.

Convention: every object is created with identity rotation and unit scale. Rotation axes are
therefore world axes, which keeps pivots and travel limits easy to read and to check.
"""

from __future__ import annotations

import math
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Sequence

import bmesh
import bpy
from mathutils import Matrix, Vector

from . import registry as reg

Vec = Sequence[float]
AXES: dict[str, tuple[float, float, float]] = {"X": (1.0, 0.0, 0.0), "Y": (0.0, 1.0, 0.0), "Z": (0.0, 0.0, 1.0)}
GENERATOR = "tools/blender/bslib/build.py"


def _rot_z_to(axis: Vec) -> Matrix:
    """Rotation that maps +Z onto ``axis``."""
    z = Vector((0.0, 0.0, 1.0))
    target = Vector(axis).normalized()
    return z.rotation_difference(target).to_matrix().to_4x4()


class Geo:
    """Accumulates primitives into one bmesh (metres). ``AssetBuilder.part`` moves it to the origin."""

    def __init__(self) -> None:
        self.bm = bmesh.new()
        self.smooth = False

    # -- primitives ---------------------------------------------------------------------------
    def box(self, size: Vec, center: Vec = (0.0, 0.0, 0.0)) -> "Geo":
        if min(size) <= 0:
            raise ValueError(f"box size must be positive: {tuple(size)}")
        m = Matrix.Translation(Vector(center)) @ Matrix.Diagonal((size[0], size[1], size[2], 1.0))
        bmesh.ops.create_cube(self.bm, size=1.0, matrix=m)
        return self

    def box_between(self, lo: Vec, hi: Vec) -> "Geo":
        size = (hi[0] - lo[0], hi[1] - lo[1], hi[2] - lo[2])
        center = ((hi[0] + lo[0]) / 2, (hi[1] + lo[1]) / 2, (hi[2] + lo[2]) / 2)
        return self.box(size, center)

    def cylinder(self, radius: float, depth: float, axis: str | Vec = "Z", center: Vec = (0.0, 0.0, 0.0),
                 segments: int = 24, radius_top: float | None = None) -> "Geo":
        direction = AXES[axis] if isinstance(axis, str) else axis
        m = Matrix.Translation(Vector(center)) @ _rot_z_to(direction)
        r2 = radius if radius_top is None else radius_top
        bmesh.ops.create_cone(self.bm, cap_ends=True, cap_tris=False, segments=segments,
                              radius1=radius, radius2=r2, depth=depth, matrix=m)
        return self

    def rod(self, start: Vec, end: Vec, radius: float, segments: int = 12) -> "Geo":
        a, b = Vector(start), Vector(end)
        d = b - a
        if d.length <= 1e-9:
            raise ValueError("rod endpoints coincide")
        return self.cylinder(radius, d.length, tuple(d.normalized()), tuple((a + b) / 2), segments)

    def sphere(self, radius: float, center: Vec = (0.0, 0.0, 0.0), segments: int = 24, rings: int = 12) -> "Geo":
        m = Matrix.Translation(Vector(center))
        bmesh.ops.create_uvsphere(self.bm, u_segments=segments, v_segments=rings, radius=radius, matrix=m)
        return self

    def polyline_tube(self, points: Sequence[Vec], radius: float, segments: int = 8) -> "Geo":
        """A cable: rods between consecutive points plus a ball at every joint."""
        for a, b in zip(points, points[1:]):
            self.rod(a, b, radius, segments)
        for p in points[1:-1]:
            self.sphere(radius, p, segments=segments, rings=max(4, segments // 2))
        return self

    def lathe(self, profile: Sequence[tuple[float, float]], segments: int = 48, center: Vec = (0.0, 0.0, 0.0)) -> "Geo":
        """Surface of revolution about local +Z. ``profile`` is (radius, z) from bottom to top.

        A first or last point with radius 0 closes the pole; otherwise the end is capped flat.
        """
        rings: list[list[Any]] = []
        cx, cy, cz = center
        for r, z in profile:
            if r <= 1e-9:
                rings.append([self.bm.verts.new((cx, cy, cz + z))])
                continue
            ring = []
            for i in range(segments):
                a = 2 * math.pi * i / segments
                ring.append(self.bm.verts.new((cx + r * math.cos(a), cy + r * math.sin(a), cz + z)))
            rings.append(ring)
        for lower, upper in zip(rings, rings[1:]):
            if len(lower) == 1 and len(upper) == 1:
                continue
            if len(lower) == 1:
                for i in range(segments):
                    self.bm.faces.new((lower[0], upper[i], upper[(i + 1) % segments]))
            elif len(upper) == 1:
                for i in range(segments):
                    self.bm.faces.new((lower[i], upper[0], lower[(i + 1) % segments]))
            else:
                for i in range(segments):
                    j = (i + 1) % segments
                    self.bm.faces.new((lower[i], lower[j], upper[j], upper[i]))
        if len(rings[0]) > 1:
            self.bm.faces.new(list(reversed(rings[0])))
        if len(rings[-1]) > 1:
            self.bm.faces.new(rings[-1])
        self.smooth = True
        return self

    def loop_belt(self, c1: Vec, c2: Vec, radius: float, width: float, thickness: float,
                  axis: str = "X", segments: int = 16) -> "Geo":
        """A closed belt (or chain) around two pulleys whose shafts run along ``axis``.

        c1 and c2 are the pulley centres; the belt wraps both at ``radius`` (to its inner face).
        """
        a = Vector(AXES[axis])
        p1, p2 = Vector(c1), Vector(c2)
        span = p2 - p1
        if span.length <= 1e-9:
            raise ValueError("belt pulleys coincide")
        u = span.normalized()
        n = a.cross(u).normalized()  # perpendicular to the belt run, in the belt plane
        path: list[Vector] = []
        for i in range(segments + 1):
            t = math.pi / 2 + math.pi * i / segments
            path.append(p1 + u * (radius * math.cos(t)) + n * (radius * math.sin(t)))
        for i in range(segments + 1):
            t = -math.pi / 2 + math.pi * i / segments
            path.append(p2 + u * (radius * math.cos(t)) + n * (radius * math.sin(t)))
        centre = (p1 + p2) / 2
        rings = []
        for p in path:
            radial = (p - centre)
            radial -= a * radial.dot(a)
            outward = (p - (p1 if (p - p1).dot(u) < span.length / 2 else p2))
            outward -= a * outward.dot(a)
            outward = outward.normalized() if outward.length > 1e-9 else radial.normalized()
            inner, outer = p, p + outward * thickness
            hw = a * (width / 2)
            rings.append([self.bm.verts.new(inner - hw), self.bm.verts.new(outer - hw),
                          self.bm.verts.new(outer + hw), self.bm.verts.new(inner + hw)])
        count = len(rings)
        for i in range(count):
            r0, r1 = rings[i], rings[(i + 1) % count]
            for k in range(4):
                self.bm.faces.new((r0[k], r0[(k + 1) % 4], r1[(k + 1) % 4], r1[k]))
        return self

    def gear(self, radius: float, width: float, teeth: int, axis: str = "X", center: Vec = (0.0, 0.0, 0.0),
             tooth_depth: float | None = None, bore: float = 0.0) -> "Geo":
        """A spur gear blank with square teeth (solid unless ``bore`` > 0 is ignored: kept solid for clean hulls)."""
        depth = tooth_depth if tooth_depth is not None else radius * 0.12
        pts: list[tuple[float, float]] = []
        for i in range(teeth):
            a0 = 2 * math.pi * i / teeth
            step = 2 * math.pi / teeth
            for frac, r in ((0.0, radius - depth), (0.25, radius - depth), (0.3, radius), (0.7, radius), (0.75, radius - depth)):
                a = a0 + frac * step
                pts.append((r * math.cos(a), r * math.sin(a)))
        return self.prism(pts, width, axis, center)

    def prism(self, outline: Sequence[tuple[float, float]], depth: float, axis: str = "Z",
              center: Vec = (0.0, 0.0, 0.0)) -> "Geo":
        """Extrude a closed 2D outline (in the plane normal to ``axis``) symmetrically by ``depth``."""
        m = Matrix.Translation(Vector(center)) @ _rot_z_to(AXES[axis])
        bottom = [self.bm.verts.new(m @ Vector((x, y, -depth / 2))) for x, y in outline]
        top = [self.bm.verts.new(m @ Vector((x, y, depth / 2))) for x, y in outline]
        n = len(outline)
        self.bm.faces.new(list(reversed(bottom)))
        self.bm.faces.new(top)
        for i in range(n):
            j = (i + 1) % n
            self.bm.faces.new((bottom[i], bottom[j], top[j], top[i]))
        return self

    def channel(self, length: float, width: float, depth: float, wall: float, axis_y_start: float,
                segments: int = 12, center_x: float = 0.0, top_z: float = 0.0) -> "Geo":
        """A semicircular channel (gutter) running along +Y, open at the top. Concave: use trimesh collision."""
        r_in = width / 2
        r_out = r_in + wall
        sy = depth / r_in  # squash the half circle to the requested depth
        y0, y1 = axis_y_start, axis_y_start + length

        def arc(r: float, squash_r: float) -> list[tuple[float, float]]:
            out = []
            for i in range(segments + 1):
                t = math.pi + math.pi * i / segments  # pi..2pi, the lower half
                out.append((center_x + r * math.cos(t), top_z + squash_r * math.sin(t)))
            return out

        inner = arc(r_in, r_in * sy)
        outer = arc(r_out, r_in * sy + wall)
        profile = inner + list(reversed(outer))
        v0 = [self.bm.verts.new((x, y0, z)) for x, z in profile]
        v1 = [self.bm.verts.new((x, y1, z)) for x, z in profile]
        n = len(profile)
        for i in range(n):
            j = (i + 1) % n
            self.bm.faces.new((v0[i], v0[j], v1[j], v1[i]))
        self.bm.faces.new(list(reversed(v0)))
        self.bm.faces.new(v1)
        return self

    def ring(self, r_in: float, r_out: float, depth: float, axis: str = "Z", center: Vec = (0.0, 0.0, 0.0),
             segments: int = 32) -> "Geo":
        """A washer / tube: an annulus of ``depth`` along ``axis`` (a hole you can see through)."""
        if not 0 < r_in < r_out:
            raise ValueError("ring needs 0 < r_in < r_out")
        m = Matrix.Translation(Vector(center)) @ _rot_z_to(AXES[axis])
        rings: list[list[Any]] = []
        for r, z in ((r_in, -depth / 2), (r_out, -depth / 2), (r_out, depth / 2), (r_in, depth / 2)):
            ring = []
            for i in range(segments):
                a = 2 * math.pi * i / segments
                ring.append(self.bm.verts.new(m @ Vector((r * math.cos(a), r * math.sin(a), z))))
            rings.append(ring)
        for k in range(4):
            lo, hi = rings[k], rings[(k + 1) % 4]
            for i in range(segments):
                j = (i + 1) % segments
                self.bm.faces.new((lo[i], lo[j], hi[j], hi[i]))
        return self

    def merge(self, other: "Geo") -> "Geo":
        """Append another Geo's geometry (``other`` is consumed)."""
        tmp = bpy.data.meshes.new("_geo_merge")
        other.bm.to_mesh(tmp)
        other.bm.free()
        self.bm.from_mesh(tmp)
        bpy.data.meshes.remove(tmp)
        self.smooth = self.smooth or other.smooth
        return self

    def raw(self, verts: Sequence[Vec], faces: Sequence[Sequence[int]]) -> "Geo":
        """Arbitrary polygons: vertex coordinates and faces as index lists (counter-clockwise outward)."""
        new = [self.bm.verts.new(tuple(v)) for v in verts]
        for f in faces:
            self.bm.faces.new([new[i] for i in f])
        return self

    def hexahedron(self, corners: Sequence[Vec]) -> "Geo":
        """A closed six-faced solid from 8 corners: bottom 4 (counter-clockwise from above), then top 4."""
        return self.raw(corners, [(3, 2, 1, 0), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)])

    # -- output -------------------------------------------------------------------------------
    def translate(self, offset: Vec) -> "Geo":
        bmesh.ops.translate(self.bm, vec=Vector(offset), verts=self.bm.verts)
        return self

    def to_mesh(self, name: str) -> bpy.types.Mesh:
        bmesh.ops.remove_doubles(self.bm, verts=self.bm.verts, dist=1e-7)
        bmesh.ops.recalc_face_normals(self.bm, faces=self.bm.faces)
        mesh = bpy.data.meshes.new(name)
        self.bm.to_mesh(mesh)
        self.bm.free()
        if self.smooth:
            for poly in mesh.polygons:
                poly.use_smooth = True
        mesh.update()
        return mesh


@dataclass
class Pivot:
    """A moving part's joint, in Blender world coordinates at the rest pose."""

    motion: str  # "rotary" or "linear"
    axis: str  # "X", "Y", "Z", "-X", "-Y" or "-Z": the positive direction of travel / rotation
    travel_min: float
    travel_max: float
    unit: str  # "deg" or "m"
    rest: str
    motion_source: Any  # citation dict or "gameplay_assumption"
    note: str = ""


def axis_vector(axis: str) -> tuple[float, float, float]:
    sign = -1.0 if axis.startswith("-") else 1.0
    base = AXES[axis.lstrip("-")]
    return (base[0] * sign, base[1] * sign, base[2] * sign)


def _action_fcurves(action: bpy.types.Action) -> list[bpy.types.FCurve]:
    """F-curves of an action, for both slotted (Blender 4.4+) and legacy actions."""
    curves: list[bpy.types.FCurve] = []
    layers = getattr(action, "layers", None)
    if layers:
        for layer in layers:
            for strip in layer.strips:
                for bag in strip.channelbags:
                    curves.extend(bag.fcurves)
        return curves
    return list(action.fcurves)


class AssetBuilder:
    """Builds one asset's collection and its build record."""

    def __init__(self, asset: str, *, fresh_file: bool = True, out_blend: Path | None = None,
                 records_dir: Path | None = None) -> None:
        self.asset = asset
        self.manifest = reg.load_manifest()
        self.registry = reg.load_registry()
        self.palette: dict[str, Any] = reg.load_json(reg.PALETTE_PATH)["materials"]
        spec = self.manifest["assets"].get(asset)
        self.collection_name: str = spec["collection"] if spec else asset
        self.blend_path: Path = out_blend if out_blend else (reg.REPO_ROOT / spec["blend"])
        self.records_dir: Path = records_dir if records_dir else reg.BUILD_RECORDS_DIR
        self.props: dict[str, Any] = dict(spec["props"]) if spec else {}
        if fresh_file:
            bpy.ops.wm.read_factory_settings(use_empty=True)
        scene = bpy.context.scene
        scene.unit_settings.system = "METRIC"
        scene.unit_settings.scale_length = 1.0
        scene.render.fps = 30
        self.collection = bpy.data.collections.new(self.collection_name)
        scene.collection.children.link(self.collection)
        self._materials: dict[str, bpy.types.Material] = {}
        self._dimensions: dict[str, Any] = reg.load_json(reg.DIMENSIONS_PATH)["dimensions"] if reg.DIMENSIONS_PATH.exists() else {}
        self.records: dict[str, Any] = {
            "asset": asset,
            "generator": GENERATOR,
            "note": "Generated by the build script. Do not edit by hand: rebuild instead. Pivots here are the reference the validator checks exported GLBs against.",
            "objects": {},
            "pivots": {},
            "animations": {},
            "deferred": {},
            "dimensions_used": [],
        }

    # -- materials ----------------------------------------------------------------------------
    def material(self, name: str) -> bpy.types.Material:
        if name in self._materials:
            return self._materials[name]
        spec = self.palette[name]
        mat = bpy.data.materials.new(name)
        mat.use_nodes = True
        bsdf = mat.node_tree.nodes.get("Principled BSDF")
        bsdf.inputs["Base Color"].default_value = spec["base_color"]
        bsdf.inputs["Metallic"].default_value = spec["metallic"]
        bsdf.inputs["Roughness"].default_value = spec["roughness"]
        mat.diffuse_color = spec["base_color"]
        self._materials[name] = mat
        return mat

    # -- naming -------------------------------------------------------------------------------
    def _check_owner(self, owner: str) -> str:
        if reg.COMPONENT_ID_RE.match(owner):
            if owner not in self.registry:
                raise KeyError(f"{owner} is not in data/components/components.json")
            return "component_id"
        if reg.PROP_ID_RE.match(owner):
            if owner not in self.props:
                raise KeyError(f"prop {owner} is not declared for asset {self.asset} in assets/asset_manifest.json")
            return "prop_id"
        raise ValueError(f"{owner!r} is neither a component ID nor a prop name")

    def _new_object(self, name: str, data: Any, owner: str, parent: bpy.types.Object | None,
                    world_location: Vec) -> bpy.types.Object:
        if name in bpy.data.objects:
            raise ValueError(f"object {name} already exists: one object per name, never .001 copies")
        key = self._check_owner(owner)
        obj = bpy.data.objects.new(name, data)
        self.collection.objects.link(obj)
        obj[key] = owner
        if parent is not None:
            obj.parent = parent
            obj.matrix_parent_inverse = Matrix.Identity(4)
            parent_world = self.world_location(parent)
            obj.location = Vector(world_location) - parent_world
        else:
            obj.location = Vector(world_location)
        if obj.name != name:
            raise ValueError(f"Blender renamed {name} to {obj.name}")
        return obj

    @staticmethod
    def world_location(obj: bpy.types.Object) -> Vector:
        loc = Vector((0.0, 0.0, 0.0))
        cur: bpy.types.Object | None = obj
        while cur is not None:
            loc += cur.location
            cur = cur.parent
        return loc

    # -- objects ------------------------------------------------------------------------------
    def empty(self, owner: str, world_location: Vec, parent: bpy.types.Object | None = None, *,
              size: float = 0.1, source: Any = "gameplay_assumption", note: str = "") -> bpy.types.Object:
        obj = self._new_object(owner, None, owner, parent, world_location)
        obj.empty_display_type = "PLAIN_AXES"
        obj.empty_display_size = size
        self._record(owner, obj, None, None, source, note)
        return obj

    def part(self, owner: str, geo: Geo, world_origin: Vec, parent: bpy.types.Object | None, material: str, *,
             collision: str | None = "convex", collision_geo: Geo | None = None, local: bool = False,
             source: Any = "gameplay_assumption", note: str = "") -> bpy.types.Object:
        """A component (or prop) object with its own mesh. ``collision``: convex, box, trimesh or None.

        Geometry (and ``collision_geo``) is given in world coordinates and moved so that
        ``world_origin`` becomes the object origin (the pivot). Pass ``local=True`` if the geometry
        is already relative to the origin."""
        if not local:
            geo.translate(tuple(-c for c in world_origin))
            if collision_geo is not None:
                collision_geo.translate(tuple(-c for c in world_origin))
        mesh = geo.to_mesh(owner)
        mesh.materials.append(self.material(material))
        obj = self._new_object(owner, mesh, owner, parent, world_origin)
        if collision is not None:
            self.collision(obj, collision, collision_geo)
        self._record(owner, obj, material, collision, source, note)
        return obj

    def extra_mesh(self, owner_obj: bpy.types.Object, index: int, geo: Geo, material: str, *,
                   local: bool = False) -> bpy.types.Object:
        """``<id>__mesh_NN``: another mesh piece of the same component (for example a second material).
        Geometry is in world coordinates unless ``local``."""
        owner = self._owner_of(owner_obj)
        if not local:
            geo.translate(tuple(-c for c in self.world_location(owner_obj)))
        name = f"{owner}__mesh_{index:02d}"
        mesh = geo.to_mesh(name)
        mesh.materials.append(self.material(material))
        obj = self._new_object(name, mesh, owner, owner_obj, self.world_location(owner_obj))
        return obj

    def pivot_empty(self, owner_obj: bpy.types.Object, world_location: Vec) -> bpy.types.Object:
        owner = self._owner_of(owner_obj)
        obj = self._new_object(f"{owner}__pivot", None, owner, owner_obj, world_location)
        obj.empty_display_type = "ARROWS"
        obj.empty_display_size = 0.05
        return obj

    def collision(self, owner_obj: bpy.types.Object, kind: str, geo: Geo | None = None) -> bpy.types.Object:
        owner = self._owner_of(owner_obj)
        if kind == "trimesh":
            suffix = "col-colonly"
        elif kind in ("convex", "box"):
            suffix = "col-convcolonly"
        else:
            raise ValueError(f"unknown collision kind {kind}")
        name = f"{owner}__{suffix}"
        if geo is not None:
            mesh = geo.to_mesh(name)
        else:
            src: bpy.types.Mesh = owner_obj.data
            bm = bmesh.new()
            bm.from_mesh(src)
            if kind == "convex":
                hull = bmesh.ops.convex_hull(bm, input=bm.verts)
                # Drop everything that is not on the hull.
                bmesh.ops.delete(bm, geom=hull["geom_interior"] + hull["geom_unused"], context="VERTS")
            elif kind == "box":
                xs = [v.co.x for v in bm.verts]
                ys = [v.co.y for v in bm.verts]
                zs = [v.co.z for v in bm.verts]
                bm.clear()
                lo, hi = (min(xs), min(ys), min(zs)), (max(xs), max(ys), max(zs))
                size = [max(hi[i] - lo[i], 1e-4) for i in range(3)]
                ctr = [(hi[i] + lo[i]) / 2 for i in range(3)]
                bmesh.ops.create_cube(bm, size=1.0, matrix=Matrix.Translation(Vector(ctr)) @ Matrix.Diagonal((*size, 1.0)))
            bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
            mesh = bpy.data.meshes.new(name)
            bm.to_mesh(mesh)
            bm.free()
        obj = self._new_object(name, mesh, owner, owner_obj, self.world_location(owner_obj))
        obj.display_type = "WIRE"
        obj.hide_render = True
        return obj

    def _owner_of(self, obj: bpy.types.Object) -> str:
        return obj.get("component_id") or obj.get("prop_id")

    # -- records ------------------------------------------------------------------------------
    def _record(self, owner: str, obj: bpy.types.Object, material: str | None, collision: str | None,
                source: Any, note: str) -> None:
        bounds = None
        if obj.type == "MESH":
            loc = self.world_location(obj)
            xs = [v.co.x + loc.x for v in obj.data.vertices]
            ys = [v.co.y + loc.y for v in obj.data.vertices]
            zs = [v.co.z + loc.z for v in obj.data.vertices]
            bounds = {"min": [round(min(xs), 5), round(min(ys), 5), round(min(zs), 5)],
                      "max": [round(max(xs), 5), round(max(ys), 5), round(max(zs), 5)]}
        entry: dict[str, Any] = {
            "origin": [round(c, 5) for c in self.world_location(obj)],
            "parent": self._owner_of(obj.parent) if obj.parent else None,
            "bounds": bounds,
            "material": material,
            "collision": collision,
            "source": source,
        }
        if note:
            entry["note"] = note
        self.records["objects"][owner] = entry

    def pivot(self, obj: bpy.types.Object, pivot: Pivot) -> None:
        owner = self._owner_of(obj)
        target = obj
        pivot_children = [c for c in obj.children if c.name == f"{owner}__pivot"]
        if pivot_children:
            target = pivot_children[0]
        self.records["pivots"][owner] = {
            "motion": pivot.motion,
            "origin": [round(c, 5) for c in self.world_location(target)],
            "via_pivot_empty": bool(pivot_children),
            "axis": pivot.axis,
            "axis_vector": list(axis_vector(pivot.axis)),
            "travel": {"min": pivot.travel_min, "max": pivot.travel_max, "unit": pivot.unit},
            "rest": pivot.rest,
            "motion_source": pivot.motion_source,
            "geometry_source": "gameplay_assumption",
            "note": pivot.note,
        }

    def dim(self, key: str) -> float:
        """A value (metres, kg or degrees) from assets/dimensions.json, recorded as used by this asset."""
        if key not in self._dimensions:
            raise KeyError(f"{key} is not in assets/dimensions.json")
        self.use_dimension(key)
        return float(self._dimensions[key]["value"])

    def use_dimension(self, key: str) -> None:
        if key not in self.records["dimensions_used"]:
            self.records["dimensions_used"].append(key)

    def defer(self, component_id: str, reason: str) -> None:
        if component_id not in self.registry:
            raise KeyError(component_id)
        self.records["deferred"][component_id] = reason

    # -- animation ----------------------------------------------------------------------------
    def action(self, obj: bpy.types.Object, verb: str, channel: str, axis_index: int,
               keys: Sequence[tuple[float, float]], *, description: str, source: Any,
               amplitude_note: str = "gameplay_assumption") -> str:
        """Keyframe one transform channel (``location`` metres or ``rotation_euler`` degrees, as
        offsets from the rest value) into an action named ``<owner>__<verb>``, stash it on an NLA
        track and restore the rest pose, so the exported node keeps its rest transform."""
        owner = self._owner_of(obj)
        name = f"{owner}__{verb}"
        if not reg.ANIMATION_NAME_RE.match(name):
            raise ValueError(f"bad action name {name}")
        if reg.GODOT_LOOP_SUFFIX_RE.search(name):
            raise ValueError(f"action {name}: Godot strips a _loop/_cycle suffix on import; pick another verb")
        if name in bpy.data.actions:
            raise ValueError(f"action {name} already exists")
        prop = getattr(obj, channel)
        rest_value = prop[axis_index]
        for frame, offset in keys:
            value = rest_value + (math.radians(offset) if channel == "rotation_euler" else offset)
            prop[axis_index] = value
            obj.keyframe_insert(data_path=channel, index=axis_index, frame=frame)
        prop[axis_index] = rest_value
        act = obj.animation_data.action
        for fcurve in _action_fcurves(act):
            for point in fcurve.keyframe_points:
                point.interpolation = "LINEAR"
        act.name = name
        if act.name != name:
            raise ValueError(f"Blender renamed action {name} to {act.name}")
        track = obj.animation_data.nla_tracks.new()
        track.name = name
        strip = track.strips.new(name, int(keys[0][0]), act)
        strip.name = name
        obj.animation_data.action = None
        getattr(obj, channel)[axis_index] = rest_value
        self.records["animations"][name] = {
            "component_id": owner,
            "channel": channel,
            "axis_index": axis_index,
            "keys": [[k[0], k[1]] for k in keys],
            "description": description,
            "motion_source": source,
            "amplitude_source": amplitude_note,
        }
        return name

    # -- output -------------------------------------------------------------------------------
    def check_identity_transforms(self) -> None:
        for obj in self.collection.all_objects:
            if any(abs(v) > 1e-9 for v in obj.rotation_euler) or any(abs(v - 1.0) > 1e-9 for v in obj.scale):
                raise ValueError(f"{obj.name}: build objects must have identity rotation and unit scale")

    def finish(self, write_records: bool = True) -> None:
        self.check_identity_transforms()
        self.blend_path.parent.mkdir(parents=True, exist_ok=True)
        bpy.context.scene.frame_set(1)
        bpy.context.preferences.filepaths.save_version = 0  # no .blend1 backups next to the sources
        bpy.ops.wm.save_as_mainfile(filepath=str(self.blend_path), check_existing=False, compress=False)
        if write_records:
            self.records["objects"] = dict(sorted(self.records["objects"].items()))
            self.records["pivots"] = dict(sorted(self.records["pivots"].items()))
            self.records["animations"] = dict(sorted(self.records["animations"].items()))
            self.records["deferred"] = dict(sorted(self.records["deferred"].items()))
            reg.write_json(self.records_dir / f"{self.asset}.json", self.records)


def script_args() -> list[str]:
    """Arguments after ``--`` on the Blender command line."""
    import sys

    argv = sys.argv
    return argv[argv.index("--") + 1 :] if "--" in argv else []
