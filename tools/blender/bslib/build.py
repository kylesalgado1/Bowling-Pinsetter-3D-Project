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

import dataclasses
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
UV_NAME = "UVMap"  # one UV layer name everywhere, so merged pieces share it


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

    # -- UVs ----------------------------------------------------------------------------------
    def _uv(self) -> Any:
        """The UV layer (created on first use). Faces that never set UVs keep (0, 0)."""
        layers = self.bm.loops.layers.uv
        return layers.get(UV_NAME) or layers.new(UV_NAME)

    @staticmethod
    def loop_length(c1: Vec, c2: Vec, radius: float) -> float:
        """Length of the inner face of a ``loop_belt`` around two pulleys of ``radius``."""
        return 2 * (Vector(c2) - Vector(c1)).length + 2 * math.pi * radius

    @staticmethod
    def tiles_for(length: float, pitch: float) -> int:
        """Whole number of texture tiles of about ``pitch`` metres that closes a loop of ``length`` seamlessly."""
        return max(1, round(length / pitch))

    def loop_belt(self, c1: Vec, c2: Vec, radius: float, width: float, thickness: float,
                  axis: str = "X", segments: int = 16, *, tiles: int | None = None, reverse: bool = False) -> "Geo":
        """A closed belt (or chain) around two pulleys whose shafts run along ``axis``.

        c1 and c2 are the pulley centres; the belt wraps both at ``radius`` (to its inner face).

        UVs for scrolling: U runs along the loop, V across it (0 to 1 over the width, on the outer and
        the inner face alike; the two edges sample V = 0 and V = 1). With ``tiles`` U goes from 0 to
        ``tiles`` once round the loop, so a repeating texture closes without a seam; without it U is
        the distance in metres. U increases along the build path: with n = axis x (c2 - c1), the run on
        the +n side goes from c2 to c1 and the run on the -n side from c1 to c2. ``reverse`` flips that.
        Builders pick it so that U increases in the direction the belt travels.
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
        # distance along the loop at every ring; the arcs use the exact arc length, not the chord
        arc = math.pi * radius / segments
        dist = [0.0]
        for i in range(1, count + 1):
            step = (path[i % count] - path[i - 1]).length
            on_arc = (i <= segments) or (segments + 1 < i <= 2 * segments + 1)
            dist.append(dist[-1] + (arc if on_arc else step))
        total = dist[-1]
        scale = (tiles / total) if tiles else 1.0
        uv = self._uv()
        v_of = ((0.0, 0.0), (0.0, 1.0), (1.0, 1.0), (1.0, 0.0))  # per side k: V at ring vertex k and k + 1
        for i in range(count):
            r0, r1 = rings[i], rings[(i + 1) % count]
            u0, u1 = dist[i] * scale, dist[i + 1] * scale
            if reverse:
                u0, u1 = (total - dist[i]) * scale, (total - dist[i + 1]) * scale
            for k in range(4):
                face = self.bm.faces.new((r0[k], r0[(k + 1) % 4], r1[(k + 1) % 4], r1[k]))
                va, vb = v_of[k]
                for loop, co in zip(face.loops, ((u0, va), (u0, vb), (u1, vb), (u1, va))):
                    loop[uv].uv = co
        return self

    def tube_path(self, points: Sequence[Vec], radius: float, segments: int = 8, *, closed: bool = False,
                  tiles: int | None = None, reverse: bool = False) -> "Geo":
        """One continuous tube along a path (a chain or cable run), mitred at every corner.

        UVs for scrolling: U runs along the path (metres, or 0 to ``tiles`` over the whole path when
        ``tiles`` is given), increasing from the first point to the last (``reverse`` flips it); V
        runs once around the tube. An open path gets flat end caps. A closed path must be planar.
        """
        pts = [Vector(p) for p in points]
        if closed and (pts[0] - pts[-1]).length < 1e-9:
            pts.pop()
        n = len(pts)
        if n < 2 or (closed and n < 3):
            raise ValueError("tube_path needs at least two points (three when closed)")

        def tangent(i: int) -> Vector:
            d = pts[(i + 1) % n] - pts[i]
            if d.length <= 1e-9:
                raise ValueError("tube_path points coincide")
            return d.normalized()

        t0 = tangent(n - 1) if closed else tangent(0)  # the frame starts on the segment that arrives at point 0
        helper = Vector((0.0, 0.0, 1.0)) if abs(t0.z) < 0.9 else Vector((1.0, 0.0, 0.0))
        e1 = t0.cross(helper).normalized()
        e2 = t0.cross(e1).normalized()
        offsets = [e1 * (radius * math.cos(2 * math.pi * k / segments)) + e2 * (radius * math.sin(2 * math.pi * k / segments))
                   for k in range(segments)]
        rings: list[list[Any]] = []
        last = n if closed else n - 1
        for i in range(n):
            if not closed and i in (0, n - 1):
                ring_pts = [pts[i] + o for o in offsets]
            else:
                t_in = tangent(i - 1) if i > 0 else tangent(n - 1)
                t_out = tangent(i)
                bis = t_in + t_out
                if bis.length <= 1e-6:
                    raise ValueError("tube_path folds back on itself")
                bis.normalize()
                ring_pts = [pts[i] + o - t_in * (o.dot(bis) / t_in.dot(bis)) for o in offsets]
                offsets = [(q - pts[i]) - t_out * (q - pts[i]).dot(t_out) for q in ring_pts]
            rings.append([self.bm.verts.new(q) for q in ring_pts])
        dist = [0.0]
        for i in range(1, last + 1):
            dist.append(dist[-1] + (pts[i % n] - pts[i - 1]).length)
        total = dist[-1]
        scale = (tiles / total) if tiles else 1.0
        uv = self._uv()
        for i in range(last):
            r0, r1 = rings[i], rings[(i + 1) % n]
            u0, u1 = dist[i] * scale, dist[i + 1] * scale
            if reverse:
                u0, u1 = (total - dist[i]) * scale, (total - dist[i + 1]) * scale
            for k in range(segments):
                j = (k + 1) % segments
                face = self.bm.faces.new((r0[k], r0[j], r1[j], r1[k]))
                va, vb = k / segments, (k + 1) / segments
                for loop, co in zip(face.loops, ((u0, va), (u0, vb), (u1, vb), (u1, va))):
                    loop[uv].uv = co
        if not closed:
            self.bm.faces.new(list(reversed(rings[0])))
            self.bm.faces.new(rings[-1])
        return self

    def panel(self, center: Vec, right: Vec, up: Vec, width: float, height: float, depth: float) -> "Geo":
        """A thin slab whose front face (normal = right x up, through ``center``) carries UVs 0-1:
        U along ``right``, V along ``up``. For a screen or label plate that takes a texture."""
        r, u = Vector(right).normalized(), Vector(up).normalized()
        nrm = r.cross(u).normalized()
        c = Vector(center)
        front = [c + r * (sx * width / 2) + u * (sy * height / 2) for sx, sy in ((-1, -1), (1, -1), (1, 1), (-1, 1))]
        back = [q - nrm * depth for q in front]
        vf = [self.bm.verts.new(q) for q in front]
        vb = [self.bm.verts.new(q) for q in back]
        uv = self._uv()
        face = self.bm.faces.new(vf)
        for loop, co in zip(face.loops, ((0.0, 0.0), (1.0, 0.0), (1.0, 1.0), (0.0, 1.0))):
            loop[uv].uv = co
        self.bm.faces.new(list(reversed(vb)))
        for i in range(4):
            j = (i + 1) % 4
            self.bm.faces.new((vf[j], vf[i], vb[i], vb[j]))
        return self

    def text(self, body: str, height: float, center: Vec, right: Vec, up: Vec, depth: float = 0.0006,
             align: str = "CENTER") -> "Geo":
        """Raised lettering (Blender's built-in font, converted to mesh): capital letters about
        ``height`` tall, reading along ``right`` with ``up`` as the top of the letters, standing
        ``depth`` proud of the plane through ``center``. Pass right x up = the surface's outward normal,
        or the text is mirrored. ``align``: LEFT, CENTER or RIGHT of ``center`` along ``right``."""
        if not body.strip():
            raise ValueError("text body is empty")
        curve = bpy.data.curves.new("_geo_text", "FONT")
        curve.body = body
        curve.size = height / 0.69      # the built-in font's capitals are ~0.69 of its size
        curve.align_x = align
        curve.align_y = "CENTER"
        curve.extrude = depth / 2
        curve.resolution_u = 2
        obj = bpy.data.objects.new("_geo_text", curve)
        bpy.context.scene.collection.objects.link(obj)
        deps = bpy.context.evaluated_depsgraph_get()
        deps.update()
        mesh = bpy.data.meshes.new_from_object(obj.evaluated_get(deps))
        r, u = Vector(right).normalized(), Vector(up).normalized()
        nrm = r.cross(u).normalized()
        c = Vector(center) + nrm * (depth / 2)
        m = Matrix(((r.x, u.x, nrm.x, c.x), (r.y, u.y, nrm.y, c.y), (r.z, u.z, nrm.z, c.z), (0.0, 0.0, 0.0, 1.0)))
        mesh.transform(m)
        if not mesh.polygons:
            raise ValueError(f"text {body!r} produced no geometry (is the built-in font available?)")
        while mesh.uv_layers:
            mesh.uv_layers.remove(mesh.uv_layers[0])
        self.bm.from_mesh(mesh)
        bpy.data.meshes.remove(mesh)
        bpy.data.objects.remove(obj)
        bpy.data.curves.remove(curve)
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
    # "X", "Y", "Z", "-X", "-Y" or "-Z": the positive direction of travel / rotation. A shaft that lies on
    # none of them (the distributor crossover shafts) gives its direction as a vector in Blender world
    # coordinates; the record then says axis "vector" and the unit vector is axis_vector.
    axis: Any
    travel_min: float
    travel_max: float
    unit: str  # "deg" or "m"
    rest: str
    motion_source: Any  # citation dict or "gameplay_assumption"
    note: str = ""
    # More keys for the pivot record, for what Track 3 needs beyond axis and travel: "path" (a part that
    # follows a loop, see AssetBuilder.path), "driven_by", "ratio" and the like. Never "mirror": that key is
    # written by AssetBuilder.mirror_part.
    extra: dict[str, Any] = dataclasses.field(default_factory=dict)


def axis_vector(axis: Any) -> tuple[float, float, float]:
    if not isinstance(axis, str):
        v = Vector(axis)
        if v.length < 1e-9:
            raise ValueError("a pivot axis vector must not be zero")
        v.normalize()
        return (round(v.x, 6), round(v.y, 6), round(v.z, 6))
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
            "driven_materials": {},
            "paths": {},
        }
        self._mirrors: dict[str, dict[str, Any]] = {}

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
        if "pattern" in spec:
            # A small repeating base-colour texture (one tile = one U unit), so that scrolling the UVs
            # along U shows the surface moving. Exported inside the GLB with a repeating sampler.
            tex = mat.node_tree.nodes.new("ShaderNodeTexImage")
            tex.image = self._pattern_image(spec["pattern"], spec["base_color"], spec["accent_color"])
            tex.interpolation = "Closest"
            tex.extension = "REPEAT"
            mat.node_tree.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])
        self._materials[name] = mat
        return mat

    def _pattern_image(self, pattern: str, base: Sequence[float], accent: Sequence[float]) -> bpy.types.Image:
        """One tile of a scroll pattern, U (image x) along the travel. Palette colours are linear;
        the image is stored as sRGB, as glTF base-colour textures are."""
        name = f"pattern_{pattern}_" + "".join(f"{int(round(c * 255)):02x}" for c in (*base[:3], *accent[:3]))
        if name in bpy.data.images:
            return bpy.data.images[name]
        w, h = 32, 8

        def srgb(c: float) -> float:
            return 12.92 * c if c <= 0.0031308 else 1.055 * c ** (1 / 2.4) - 0.055

        b_px = [srgb(c) for c in base[:3]] + [1.0]
        a_px = [srgb(c) for c in accent[:3]] + [1.0]

        def accent_at(x: int, y: int) -> bool:
            if pattern == "roller_chain":   # two link plates per tile with a roller between them
                return (x % 16) < 3 or (y in (0, 1, h - 2, h - 1) and (x % 16) >= 3)
            if pattern == "round_belt":     # one witness mark per tile across the belt
                return x < 4
            if pattern == "flat_belt":      # a lacing stripe per tile
                return x < 3 or (x < 6 and y % 2 == 0)
            if pattern == "band":           # a wide carpet rib per tile
                return x < 8 and 0 < y < h - 1
            raise ValueError(f"unknown scroll pattern {pattern!r}")

        pixels: list[float] = []
        for y in range(h):
            for x in range(w):
                pixels.extend(a_px if accent_at(x, y) else b_px)
        img = bpy.data.images.new(name, w, h, alpha=False)
        img.colorspace_settings.name = "sRGB"
        img.pixels = pixels
        img.pack()
        return img

    def drive_material(self, material: str, obj: bpy.types.Object, kind: str, **info: Any) -> None:
        """Record a material Track 3 drives at run time (a scrolling loop, a screen): which node
        carries it and what its UVs mean. The validator checks the GLB against this record."""
        if material not in self._materials:
            raise KeyError(f"{material} is not used in this asset")
        if material in self.records["driven_materials"]:
            raise ValueError(f"{material} is already recorded: one driven material per surface")
        if not any(slot.material is self._materials[material] for slot in obj.material_slots):
            raise ValueError(f"{obj.name} does not use material {material}")
        self.records["driven_materials"][material] = {"node": obj.name, "component_id": self._owner_of(obj), "kind": kind, **info}

    def scroll_loop(self, material: str, obj: bpy.types.Object, *, length: float, tiles: int, travel: str,
                    travel_source: Any, loops: int = 1, note: str = "") -> None:
        """Record a circulating loop (belt, chain, band) whose material scrolls along U.

        ``length`` is one loop's length in metres and ``tiles`` the U span once round it, so
        ``u_per_metre`` = tiles / length. U increases in the direction of ``travel``; to show the loop
        having moved d metres, Godot subtracts d * u_per_metre from the material's UV offset x."""
        entry: dict[str, Any] = {"loop_length_m": round(length, 5), "tiles": tiles,
                                 "u_per_metre": round(tiles / length, 5), "loops_in_mesh": loops,
                                 "travel": travel, "travel_source": travel_source,
                                 "pattern": self.palette[material].get("pattern")}
        if note:
            entry["note"] = note
        self.drive_material(material, obj, "scroll_loop", **entry)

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
              size: float = 0.1, source: Any = "gameplay_assumption", note: str = "",
              group_of: Sequence[str] | None = None, alias_of: Sequence[str] | None = None) -> bpy.types.Object:
        """An object with no mesh: an assembly, or a registry ID that stands for other components.

        ``group_of``: this ID is the group of these member components (``elevator.shovel`` for
        ``elevator.shovel.01`` to ``.14``); the members carry the geometry. ``alias_of``: this ID is another
        name for these components and has no part of its own (``table.pin_detect_switch``). Both lists go into
        the build record so that Track 3 can resolve the ID to the nodes that show it, and the validator checks
        that every member is modelled."""
        obj = self._new_object(owner, None, owner, parent, world_location)
        obj.empty_display_type = "PLAIN_AXES"
        obj.empty_display_size = size
        self._record(owner, obj, None, None, source, note)
        self.stands_for(obj, group_of=group_of, alias_of=alias_of)
        return obj

    def stands_for(self, obj: bpy.types.Object, *, group_of: Sequence[str] | None = None,
                   alias_of: Sequence[str] | None = None) -> None:
        """Mark a component as a group (``group_of``) or a second name (``alias_of``) of other components, on an
        empty or on a part that keeps the group's shared static hardware. See ``empty``."""
        owner = self._owner_of(obj)
        for key, members in (("group_of", group_of), ("alias_of", alias_of)):
            if members is None:
                continue
            for m in members:
                if m not in self.registry:
                    raise KeyError(f"{owner} {key} {m}: not in data/components/components.json")
            self.records["objects"][owner][key] = list(members)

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

    def mirror_part(self, owner_obj: bpy.types.Object, geo: Geo, world_origin: Vec, material: str, *,
                    collision: str | None = "convex", collision_geo: Geo | None = None,
                    factor: float = -1.0, note: str = "") -> bpy.types.Object:
        """``<id>__mirror``: the second half of a part made of two mirrored halves that turn opposite ways, each
        on its own hinge (the two arms of a spotting tong). ASSET_CONTRACT section 3.

        It is a sibling of ``owner_obj`` (same parent), with its origin on its own hinge at ``world_origin``;
        geometry is in world coordinates. It gets no action. The owner's pivot record gains a ``mirror`` entry:
        Track 3 turns the mirror node about the owner's pivot axis by ``factor`` times the owner's angle. Its
        collision shape is its own child ``<id>__mirror_col-convcolonly`` (or ``-colonly``)."""
        owner = self._owner_of(owner_obj)
        if owner_obj.name != owner:
            raise ValueError(f"mirror_part needs the component object itself, not {owner_obj.name}")
        if owner in self._mirrors:
            raise ValueError(f"{owner} already has a mirror")
        geo.translate(tuple(-c for c in world_origin))
        if collision_geo is not None:
            collision_geo.translate(tuple(-c for c in world_origin))
        name = f"{owner}__{reg.MIRROR_SUFFIX}"
        mesh = geo.to_mesh(name)
        mesh.materials.append(self.material(material))
        obj = self._new_object(name, mesh, owner, owner_obj.parent, world_origin)
        if collision is not None:
            if collision == "trimesh":
                col_name, src = f"{name}_col-colonly", None
            elif collision == "convex":
                col_name, src = f"{name}_col-convcolonly", None
            else:
                raise ValueError(f"mirror collision must be convex or trimesh, not {collision}")
            if collision_geo is not None:
                col_mesh = collision_geo.to_mesh(col_name)
            else:
                bm = bmesh.new()
                bm.from_mesh(mesh)
                if collision == "convex":
                    hull = bmesh.ops.convex_hull(bm, input=bm.verts)
                    bmesh.ops.delete(bm, geom=hull["geom_interior"] + hull["geom_unused"], context="VERTS")
                bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
                col_mesh = bpy.data.meshes.new(col_name)
                bm.to_mesh(col_mesh)
                bm.free()
            col = self._new_object(col_name, col_mesh, owner, obj, world_origin)
            col.display_type = "WIRE"
            col.hide_render = True
        info: dict[str, Any] = {"node": name, "origin": [round(c, 5) for c in world_origin], "factor": factor,
                                "collision": collision}
        if note:
            info["note"] = note
        self._mirrors[owner] = info
        if owner in self.records["pivots"]:
            self.records["pivots"][owner]["mirror"] = info
        return obj

    def path(self, name: str, **data: Any) -> None:
        """Record a closed loop that parts travel along (the elevator chain path), under ``paths`` in the build
        record. Pivot records of the parts that follow it refer to it by ``name`` (``Pivot.extra["path"]``).
        ``data`` must say how the loop is built (for a two-sprocket loop: both centres, the radius, the plane and
        the direction of travel), its ``length_m`` and a ``source``."""
        if name in self.records["paths"]:
            raise ValueError(f"path {name} already recorded")
        for key in ("length_m", "source"):
            if key not in data:
                raise ValueError(f"path {name} needs {key}")
        self.records["paths"][name] = data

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
            "axis": pivot.axis if isinstance(pivot.axis, str) else "vector",
            "axis_vector": list(axis_vector(pivot.axis)),
            "travel": {"min": pivot.travel_min, "max": pivot.travel_max, "unit": pivot.unit},
            "rest": pivot.rest,
            "motion_source": pivot.motion_source,
            "geometry_source": "gameplay_assumption",
            "note": pivot.note,
        }
        if "mirror" in pivot.extra:
            raise ValueError(f"{owner}: the mirror entry is written by mirror_part, not by Pivot.extra")
        for key, value in pivot.extra.items():
            if key in self.records["pivots"][owner]:
                raise ValueError(f"{owner}: Pivot.extra must not replace the pivot record's own key {key!r}")
            self.records["pivots"][owner][key] = value
        if owner in self._mirrors:
            self.records["pivots"][owner]["mirror"] = self._mirrors[owner]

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
               amplitude_note: str = "gameplay_assumption",
               also: Sequence[tuple[str, int, Sequence[tuple[float, float]]]] = ()) -> str:
        """Keyframe one transform channel (``location`` metres or ``rotation_euler`` degrees, as
        offsets from the rest value) into an action named ``<owner>__<verb>``, stash it on an NLA
        track and restore the rest pose, so the exported node keeps its rest transform.

        ``also``: more channels of the same object in the same action, each ``(channel, axis_index, keys)``,
        for a motion one channel cannot describe (a slide along a slanted axis, a link whose pin both
        moves and turns)."""
        owner = self._owner_of(obj)
        name = f"{owner}__{verb}"
        if not reg.ANIMATION_NAME_RE.match(name):
            raise ValueError(f"bad action name {name}")
        if reg.GODOT_LOOP_SUFFIX_RE.search(name):
            raise ValueError(f"action {name}: Godot strips a _loop/_cycle suffix on import; pick another verb")
        if name in bpy.data.actions:
            raise ValueError(f"action {name} already exists")
        tracks = [(channel, axis_index, keys), *also]
        if len({(c, i) for c, i, _ in tracks}) != len(tracks):
            raise ValueError(f"action {name}: a channel is keyed twice")
        for ch, idx, ch_keys in tracks:
            prop = getattr(obj, ch)
            rest_value = prop[idx]
            for frame, offset in ch_keys:
                prop[idx] = rest_value + (math.radians(offset) if ch == "rotation_euler" else offset)
                obj.keyframe_insert(data_path=ch, index=idx, frame=frame)
            prop[idx] = rest_value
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
        self.records["animations"][name] = {
            "component_id": owner,
            "channel": channel,
            "axis_index": axis_index,
            "keys": [[k[0], k[1]] for k in keys],
            "description": description,
            "motion_source": source,
            "amplitude_source": amplitude_note,
        }
        if also:
            self.records["animations"][name]["also"] = [
                {"channel": c, "axis_index": i, "keys": [[k[0], k[1]] for k in ks]} for c, i, ks in also]
        return name

    # -- output -------------------------------------------------------------------------------
    def check_identity_transforms(self) -> None:
        for obj in self.collection.all_objects:
            if any(abs(v) > 1e-9 for v in obj.rotation_euler) or any(abs(v - 1.0) > 1e-9 for v in obj.scale):
                raise ValueError(f"{obj.name}: build objects must have identity rotation and unit scale")

    def finish(self, write_records: bool = True) -> None:
        self.check_identity_transforms()
        for owner in self._mirrors:
            if owner not in self.records["pivots"]:
                raise ValueError(f"{owner} has a __mirror but no pivot record: call pivot() for it")
        for owner, piv in self.records["pivots"].items():
            if "path" in piv and piv["path"] not in self.records["paths"]:
                raise ValueError(f"{owner}: pivot refers to path {piv['path']!r}, which was not recorded")
        self.blend_path.parent.mkdir(parents=True, exist_ok=True)
        bpy.context.scene.frame_set(1)
        bpy.context.preferences.filepaths.save_version = 0  # no .blend1 backups next to the sources
        bpy.ops.wm.save_as_mainfile(filepath=str(self.blend_path), check_existing=False, compress=False)
        if write_records:
            self.records["objects"] = dict(sorted(self.records["objects"].items()))
            self.records["pivots"] = dict(sorted(self.records["pivots"].items()))
            self.records["animations"] = dict(sorted(self.records["animations"].items()))
            self.records["deferred"] = dict(sorted(self.records["deferred"].items()))
            self.records["driven_materials"] = dict(sorted(self.records["driven_materials"].items()))
            self.records["paths"] = dict(sorted(self.records["paths"].items()))
            reg.write_json(self.records_dir / f"{self.asset}.json", self.records)


def script_args() -> list[str]:
    """Arguments after ``--`` on the Blender command line."""
    import sys

    argv = sys.argv
    return argv[argv.index("--") + 1 :] if "--" in argv else []
