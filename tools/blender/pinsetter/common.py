"""Shared context and part helpers for the pinsetter subsystem modules.

Every module exposes ``build(ctx: Ctx) -> None`` and only creates the components of its own
subsystem(s) (``MODULES`` in build_pinsetter.py says which). Conventions, all enforced by
validate_assets.py:

* Coordinates are Blender world coordinates in the shared lane frame (bslib/lanegeo.py): origin at
  the foul line centre, +X to the bowler's right, +Y toward the pit, +Z up, lane surface z = 0.
* Objects keep identity rotation and unit scale. A part's origin is its joint: pass the joint as
  ``world_origin``; geometry is given in world coordinates and is moved for you.
* The Blender parent of every component is the object of its registry ``parent_id``.
* A movable component gets ``ctx.b.pivot(obj, Pivot(...))``; an animation is
  ``ctx.b.action(obj, verb, ...)`` and only for a motion the manual documents.
* ``source`` on an object says where its existence/location comes from (a citation dict
  ``{"doc_id", "page", "section"}``) or ``"gameplay_assumption"``. Shapes and sizes are blockout
  assumptions unless a dimension key from assets/dimensions.json is used via ``ctx.b.dim``.
* Rotary and linear parts hold only the geometry that moves with them. Housings, brackets and
  supports go on a static parent (or a ``ctx.b.extra_mesh`` of one).
* Belts, chains and other loops that circulate get a pivot record (their documented motion) but no
  action: a rigid transform of a loop would be a faked animation. Track 3 drives them (UV scroll or
  instanced links), or they are listed for manual work.
* A movable assembly whose registry children include static parts uses the carriage pattern: the
  assembly is a static empty, ``ctx.b.pivot_empty(asm, joint)`` is the moving carriage
  (``<id>__pivot``), moving children are parented to the carriage, static ones to the assembly.
* The rest pose is the machine at home: table up, sweep forward and up (waiting for a ball), holders
  horizontal. Other poses exist only in actions.
* Citations come only from ``ref()`` (the registry's doc_refs), ``MOTIONS`` (verified motions) or a
  page you have read yourself in data/documentation or a source listed in assets/dimensions.json.
  Never guess a page.
"""

from __future__ import annotations

import math
from dataclasses import dataclass, field
from typing import Any, Sequence

import bpy

from bslib.build import AssetBuilder, Geo, Pivot, axis_vector
from bslib.lanegeo import LaneFrame

Vec = tuple[float, float, float]

GS_TS = "GS-TS-47-902739-000"
OSM = "bb_osm_47_902735_000"
PARTS = "bb_parts_47_902712_000"
PREINST = "bb_preinst_10_095400_041"
# GS-X Pinsetter with Advanced (CE) Guarding Operation Manual 47-902005-GBR (August 2019): printed page N is PDF page N.
OM = "bb_om_47_902005_gbr"
ASSUMED = "gameplay_assumption"
# One pitch plane shared by the distributor jackshaft and rear pit roller.
BAND_PULLEY_X = -0.743

# The machine series the pinsetter is built as (a build config value). Kyle's decision (2026-12-11): GS-X/CPO,
# to be confirmed on the machine's model plate. It selects which parts catalog assembly a part is cited to where the
# catalog lists the series apart (PARTS 47-902712-000 p.6F-9F: "GS-10 - GS-98" and "GS-X/CPO" Setting Table Swing
# Shafts); it changes no geometry yet.
MACHINE_SERIES = "GS-X"
MACHINE_SERIES_CHOICES = ("GS-X", "GS-10-GS-98")


def gs(page: str, section: str, pdf_page: int | None = None) -> dict[str, Any]:
    """A citation of the GS troubleshooting manual (data/documentation)."""
    c: dict[str, Any] = {"doc_id": GS_TS, "page": page, "section": section}
    if pdf_page is not None:
        c["pdf_page"] = pdf_page
    return c


SEC_ERR = "Section 6: Error Code Description and Causes"
SEC_PCA = "Section 6: Problem/Cause/Corrective Action"
SEC_STATES = "Section 6: Table 6-2. Invalid Machine States / Clearing Procedure"

# Motions GS-TS Section 6 describes (verified against the manual; Track 2 research). Animation and
# pivot ``motion_source`` values come from here; any other movable part cites its own registry
# doc_refs (see ``ref``), with the travel itself a gameplay_assumption.
MOTIONS: dict[str, dict[str, Any]] = {
    "table.lower_detect": gs("6-8", SEC_ERR + ", code P0 (Pin OOR)"),
    "table.lower_detect_or_set": gs("6-10", SEC_ERR + ", code 71 (B Ntfnd)"),
    "table.raise_home": gs("6-10", SEC_ERR + ", code 70 (A Ntfnd)"),
    "table.stroke": gs("6-18", SEC_PCA + ", problems 19 and 20"),
    "table.lower_release": gs("6-18", SEC_PCA + ", problem 17"),
    "table.motor_direction": gs("6-11", SEC_ERR + ", code 72 (C Ntfnd) cause 3"),
    "table.shaft_clockwise": gs("6-10", SEC_ERR + ", code 65 (G Found) cause 3"),
    "table.swing_shaft": gs("6-12", SEC_ERR + ", code J1 (TS1 Jam)"),
    "table.tongs_close": gs("6-20", SEC_PCA + ", problem 25"),
    "table.tongs_open": gs("6-11", SEC_ERR + ", code 76 (ST Ntfnd)"),
    "table.pin_load": gs("6-8", SEC_ERR + ", codes 01-10 (Pin Ld)"),
    "table.release_lever": gs("6-8", SEC_ERR + ", codes 01-10 cause 5"),
    "table.pinholder_plumb": gs("6-19", SEC_PCA + ", problem 23 cause 1"),
    "table.detector_plate": gs("6-19", SEC_PCA + ", problem 22 causes 5-6"),
    "table.pinholder_switch": gs("6-20", SEC_PCA + ", problem 24"),
    "table.switch_a_home": gs("6-6", SEC_STATES),
    "sweep.raise_waiting": gs("6-10", SEC_ERR + ", code 65 (G Found)"),
    "sweep.lower_guard": gs("6-11", SEC_ERR + ", code 75 (G Ntfnd)"),
    "sweep.forward_home": gs("6-6", "Section 6: Pinsetter Clearing Procedure After Stop, step 6"),
    "sweep.middle_pulley": gs("6-17", SEC_PCA + ", problem 16"),
    "sweep.wagon_forward": gs("6-10", SEC_ERR + ", code 65 cause 4"),
    "sweep.motor_brake": gs("6-11", SEC_ERR + ", code 74 cause 1"),
    "sweep.release": gs("6-11", SEC_ERR + ", code 75 causes 2-3"),
    "shark.flip": gs("6-16", SEC_PCA + ", problem 10"),
    "shark.pin_count": gs("6-12", SEC_ERR + ", code EL (Pin Cnt)"),
    "elevator.shovel": gs("6-12", SEC_ERR + ", code EJ (Elev Jam)"),
    "elevator.turn": gs("6-17", SEC_PCA + ", problems 13 and 14"),
    "distributor.rear_shaft": gs("6-12", SEC_ERR + ", code EJ causes 3-5"),
    "distributor.belt": gs("6-16", SEC_PCA + ", problem 9"),
    "distributor.pin_station": gs("6-8", SEC_ERR + ", codes 01-10 cause 1"),
    "distributor.motor": gs("6-12", SEC_ERR + ", code EJ causes 4-5"),
    "ball_return.ball_door": gs("6-13", SEC_PCA + ", problems 1 and 2"),
    "ball_return.transport_band": gs("6-13", SEC_PCA + ", problems 1 and 2"),
    "ball_accelerator.flat_belt": gs("6-20", SEC_PCA + ", problem 27"),
}


def ref(ctx: "Ctx", component_id: str, page: str | None = None) -> dict[str, Any]:
    """The component's own registry citation (data/components/components.json doc_refs): the first
    one, or the one on ``page``."""
    refs = ctx.b.registry[component_id]["doc_refs"]
    for r in refs:
        if page is None or r["page"] == page:
            return {k: r[k] for k in ("doc_id", "page", "section", "pdf_page") if k in r}
    raise KeyError(f"{component_id} has no doc_ref on page {page}")


def doc(doc_id: str, page: str, section: str) -> dict[str, Any]:
    """A citation of another Brunswick document listed in assets/dimensions.json sources."""
    return {"doc_id": doc_id, "page": page, "section": section}


@dataclass
class Ctx:
    b: AssetBuilder
    f: LaneFrame
    L: Any  # pinsetter.layout.Layout
    only: set[str] | None = None
    notes: list[str] = field(default_factory=list)

    def obj(self, component_id: str) -> bpy.types.Object:
        """The object of an already-built component (for parenting)."""
        o = bpy.data.objects.get(component_id)
        if o is None:
            raise KeyError(f"{component_id} has not been built yet (module order?)")
        return o

    def has(self, component_id: str) -> bool:
        return component_id in bpy.data.objects


# -- reusable shapes ------------------------------------------------------------------------------

def box_c(center: Vec, size: Vec) -> Geo:
    return Geo().box(size, center)


def switch_geo(center: Vec, facing: str = "-Y", size: Vec = (0.028, 0.018, 0.05)) -> Geo:
    """A limit-switch body: a small block with a mounting tab. ``facing`` is where its actuator points."""
    g = Geo().box(size, center)
    cx, cy, cz = center
    g.box((size[0] * 0.6, size[1] * 0.4, 0.006), (cx, cy, cz - size[2] / 2 - 0.003))
    return g


def actuator_geo(base: Vec, direction: Vec, length: float = 0.035, radius: float = 0.003) -> Geo:
    """A switch lever or roller arm from ``base`` along ``direction``."""
    n = math.sqrt(sum(c * c for c in direction))
    d = tuple(c / n for c in direction)
    tip = (base[0] + d[0] * length, base[1] + d[1] * length, base[2] + d[2] * length)
    g = Geo().rod(base, tip, radius)
    g.cylinder(radius * 2.2, radius * 2.0, "X", tip, segments=12)
    return g


def solenoid_geo(center: Vec, axis: str = "Z", radius: float = 0.018, length: float = 0.05,
                 plunger: float = 0.016) -> Geo:
    """A solenoid: coil can, frame plate and plunger stub along ``axis``."""
    ax = axis_vector(axis)
    g = Geo().cylinder(radius, length, ax, center)
    tip = tuple(center[i] + ax[i] * (length + plunger) / 2 for i in range(3))
    g.cylinder(radius * 0.3, plunger, ax, tip, segments=12)
    return g


def motor_housing(center: Vec, radius: float, length: float) -> Geo:
    """Ribbed stator with cast end flanges, within the motor's original envelope."""
    x, y, z = center
    g = Geo().cylinder(radius - 0.006, length - 0.020, "X", center, segments=32)
    for sign in (-1, 1):
        g.cylinder(radius, 0.010, "X", (x + sign * (length - 0.010) / 2, y, z), segments=32)
    # A cooling fin's cross-section in prism's local (-Z, Y) plane.
    for i in range(24):
        angle = i * math.tau / 24
        outline = [(r * math.cos(angle + a), r * math.sin(angle + a))
                   for r, a in ((radius - 0.007, -0.034), (radius, -0.021),
                                (radius, 0.021), (radius - 0.007, 0.034))]
        g.prism(outline, length - 0.022, "X", center)
    return g


def motor_grille(face: Vec, direction: int, radius: float) -> Geo:
    """Concentric fan guard and four retaining screws on the non-drive end."""
    x, y, z = face
    g = Geo()
    for ratio in (0.24, 0.39, 0.54, 0.69, 0.84):
        r = radius * ratio
        g.ring(r - 0.002, r, 0.002, "X", (x + direction * 0.001, y, z))
    for i in range(4):
        angle = i * math.pi / 2 + math.pi / 4
        dy, dz = radius * math.cos(angle), radius * math.sin(angle)
        g.rod((x + direction * 0.002, y + dy * 0.22, z + dz * 0.22),
              (x + direction * 0.002, y + dy * 0.92, z + dz * 0.92), 0.002, 6)
        g.cylinder(0.004, 0.004, "X", (x + direction * 0.002, y + dy * 0.9, z + dz * 0.9), segments=6)
    return g


def motor_geo(center: Vec, radius: float, length: float) -> Geo:
    """Distribution and table drives face inboard along +X. Sweep drive faces out."""
    x, y, z = center
    g = motor_housing(center, radius, length)
    g.cylinder(radius * 0.8, 0.02, "X", (x + length / 2 + 0.01, y, z), segments=32)
    g.cylinder(0.009, 0.05, "X", (x + length / 2 + 0.045, y, z), segments=12)
    return g


@dataclass(frozen=True)
class GearDrive:
    """Table and sweep V-belt assembly (PARTS 10G/11G). Pulley radii are estimates."""
    length: float
    width: float
    depth: float
    motor_radius: float = 0.030
    gear_radius: float = 0.080

    @classmethod
    def from_dimensions(cls, ctx: Ctx) -> "GearDrive":
        return cls(*(ctx.b.dim("pinsetter.gear_belt_" + d) for d in ("length", "width", "height")))

    def driven(self, driver: Vec, z: float) -> Vec:
        """Solve two external tangents and both arcs for shaft separation at the target belt length."""
        r, big = self.motor_radius, self.gear_radius
        delta = big - r
        lo, hi = r + big, self.length / 2
        for _ in range(40):
            c = (lo + hi) / 2
            tangent = math.sqrt(c * c - delta * delta)
            length = 2 * tangent + math.pi * (r + big) + 2 * delta * math.asin(delta / c)
            if length < self.length:
                lo = c
            else:
                hi = c
        x, y, motor_z = driver
        return (x, y - math.sqrt(hi ** 2 - (motor_z - z) ** 2), z)

    def belt(self, driver: Vec, driven: Vec, tiles: int) -> Geo:
        return Geo().loop_belt(driver, driven, self.motor_radius, self.width, self.depth, "X",
                               segments=24, tiles=tiles, radius2=self.gear_radius, inner_width=self.width * 0.6)

    def pulley(self, center: Vec, *, driven: bool) -> Geo:
        """Four open spokes on the driven pulley (PARTS 11G), solid hub at the motor."""
        x, y, z = center
        r = self.gear_radius if driven else self.motor_radius
        g = Geo()
        if driven:
            g.ring(r - 0.007, r, self.width, "X", center, segments=48)
            g.cylinder(0.018, self.width, "X", center)
            g.box((self.width * 0.75, 2 * r - 0.010, 0.012), center)
            g.box((self.width * 0.75, 0.012, 2 * r - 0.010), center)
        else:
            g.cylinder(r, self.width, "X", center, segments=32)
        for sign in (-1, 1):
            g.ring(r - 0.006, r + self.depth, 0.0007, "X",
                   (x + sign * (self.width + 0.0007) / 2, y, z), segments=48)
        return g


def pulley_geo(center: Vec, radius: float, width: float, axis: str = "X") -> Geo:
    g = Geo().cylinder(radius, width, axis, center, segments=32)
    g.cylinder(radius * 1.12, width * 0.15, axis,
               tuple(center[i] + (width / 2) * (1 if a == axis else 0) for i, a in enumerate("XYZ")), segments=32)
    g.cylinder(radius * 1.12, width * 0.15, axis,
               tuple(center[i] - (width / 2) * (1 if a == axis else 0) for i, a in enumerate("XYZ")), segments=32)
    return g


def cable_geo(points: Sequence[Vec], radius: float = 0.004) -> Geo:
    return Geo().polyline_tube(points, radius, segments=8)


# Scroll pattern tile length along a loop, metres per U unit before rounding to a whole number of tiles per
# loop (bslib Geo.tiles_for). The patterns are generic markers that make travel visible, not Brunswick artwork:
# gameplay_assumption. The roller_chain pattern is two links per tile: 1/2 inch links where the pitch is not
# printed (the sweep's 50 Link Chain, PARTS p.26G), 5/8 inch links for the elevator ('5/8" Chain w/Shovel Pins',
# PARTS p.8A item 33).
SCROLL_PITCH: dict[str, float] = {"round_belt": 0.10, "flat_belt": 0.15, "band": 0.10, "roller_chain": 0.0254,
                                  "elevator_chain": 2 * 0.015875}


def pivot(motion: str, axis: Any, lo: float, hi: float, unit: str, rest: str, source: Any, note: str = "",
          **extra: Any) -> Pivot:
    """``axis`` is "X", "-Z" ... or a direction vector for a shaft on no world axis. ``extra`` keys go into the pivot
    record as they are (``path=...``, ``driven_by=...``): see bslib.build.Pivot.extra."""
    return Pivot(motion=motion, axis=axis, travel_min=lo, travel_max=hi, unit=unit, rest=rest,
                 motion_source=source, note=note, extra=dict(extra))
