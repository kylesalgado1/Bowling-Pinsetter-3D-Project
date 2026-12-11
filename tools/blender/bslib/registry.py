"""Shared, bpy-free helpers for the Track 2 asset pipeline.

Everything here uses only the Python standard library, so the validator and the tests can
import it from Blender's bundled Python and from the project venv alike.

Naming rules come from docs/ASSET_CONTRACT.md section 3:
  * a component object is named exactly its component ID (``sweep.switch_sm``);
  * a helper object is ``<component_id>__<suffix>`` with suffix ``col-colonly``,
    ``col-convcolonly``, ``mesh_NN``, ``pivot`` or ``mirror`` (and ``mirror_col-convcolonly`` /
    ``mirror_col-colonly``, the collision shape of a ``mirror``).
Non-registry assets (pins, balls, environment props) use prop names from
``assets/asset_manifest.json``. A prop name has no dot, so it can never be mistaken for a
component ID.
"""

from __future__ import annotations

import json
import re
from dataclasses import dataclass
from pathlib import Path
from typing import Any

REPO_ROOT: Path = Path(__file__).resolve().parents[3]
REGISTRY_PATH: Path = REPO_ROOT / "data" / "components" / "components.json"
ASSETS_DIR: Path = REPO_ROOT / "assets"
MANIFEST_PATH: Path = ASSETS_DIR / "asset_manifest.json"
DIMENSIONS_PATH: Path = ASSETS_DIR / "dimensions.json"
BUILD_RECORDS_DIR: Path = ASSETS_DIR / "build_records"
MODELS_DIR: Path = ASSETS_DIR / "models"
BLEND_DIR: Path = ASSETS_DIR / "blender"
PALETTE_PATH: Path = ASSETS_DIR / "materials" / "palette.json"

COMPONENT_ID_RE: re.Pattern[str] = re.compile(r"^[a-z][a-z0-9_]*\.[a-z][a-z0-9_]*(\.[0-9]{2})?$")
PROP_ID_RE: re.Pattern[str] = re.compile(r"^[a-z][a-z0-9_]*$")
HELPER_SUFFIX_RE: re.Pattern[str] = re.compile(
    r"^(col-colonly|col-convcolonly|mesh_[0-9]{2}|pivot|mirror|mirror_col-colonly|mirror_col-convcolonly)$")
COLLISION_SUFFIXES: frozenset[str] = frozenset({"col-colonly", "col-convcolonly"})
# ``<id>__mirror`` is the second half of a part made of two mirrored halves that turn opposite ways on their own
# hinges (ASSET_CONTRACT section 3). Its collision shape is its own child, so it moves with it.
MIRROR_SUFFIX = "mirror"
MIRROR_COLLISION_SUFFIXES: frozenset[str] = frozenset({"mirror_col-colonly", "mirror_col-convcolonly"})
ANIMATION_NAME_RE: re.Pattern[str] = re.compile(r"^(?P<owner>[a-z][a-z0-9_.]*)__(?P<action>[a-z][a-z0-9_]*)$")
# Godot's glTF importer reads these action-name suffixes as a loop hint and removes them
# (verified: sweep.arms__sweep_cycle imported as sweep_arms__sweep).
GODOT_LOOP_SUFFIX_RE: re.Pattern[str] = re.compile(r"(_|-)(loop|cycle)$")
# Blender appends .001, .002 ... when a name is already taken. Such a name is always a mistake.
BLENDER_DUPLICATE_RE: re.Pattern[str] = re.compile(r"\.[0-9]{3}$")


@dataclass(frozen=True)
class ParsedName:
    """An object name split into its owner (component or prop ID) and optional helper suffix."""

    owner: str
    suffix: str | None

    @property
    def is_helper(self) -> bool:
        return self.suffix is not None

    @property
    def is_collision(self) -> bool:
        return self.suffix in COLLISION_SUFFIXES

    @property
    def is_pivot(self) -> bool:
        return self.suffix == "pivot"

    @property
    def is_mirror(self) -> bool:
        return self.suffix == MIRROR_SUFFIX

    @property
    def is_mirror_collision(self) -> bool:
        return self.suffix in MIRROR_COLLISION_SUFFIXES


def parse_object_name(name: str) -> ParsedName:
    """Split ``owner__suffix``. Raises ValueError for a malformed helper name."""
    if "__" not in name:
        return ParsedName(owner=name, suffix=None)
    owner, _, suffix = name.partition("__")
    if not HELPER_SUFFIX_RE.match(suffix):
        raise ValueError(f"{name!r}: helper suffix {suffix!r} is not one of col-colonly, col-convcolonly, mesh_NN, pivot, "
                         "mirror, mirror_col-colonly, mirror_col-convcolonly")
    return ParsedName(owner=owner, suffix=suffix)


def load_json(path: Path) -> Any:
    with path.open(encoding="utf-8") as handle:
        return json.load(handle)


def write_json(path: Path, data: Any) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    text = json.dumps(data, indent=2, ensure_ascii=False, sort_keys=False) + "\n"
    path.write_text(text, encoding="utf-8")


def load_registry() -> dict[str, dict[str, Any]]:
    """Component entries keyed by ID, in registry order."""
    data = load_json(REGISTRY_PATH)
    return {entry["id"]: entry for entry in data["components"]}


def root_of(component_id: str, registry: dict[str, dict[str, Any]]) -> str:
    """The top ancestor (parent_id null) of a component."""
    current = component_id
    seen: set[str] = set()
    while True:
        parent = registry[current].get("parent_id")
        if parent is None:
            return current
        if current in seen:
            raise ValueError(f"parent cycle at {current}")
        seen.add(current)
        current = parent


def load_manifest() -> dict[str, Any]:
    return load_json(MANIFEST_PATH)


def home_asset_of(component_id: str, registry: dict[str, dict[str, Any]], manifest: dict[str, Any]) -> str:
    """The one GLB a registry component lives in, from its root ancestor (assets/asset_manifest.json)."""
    root = root_of(component_id, registry)
    homes: dict[str, str] = manifest["component_roots"]
    if root not in homes:
        raise KeyError(f"{component_id}: root {root} has no home asset in asset_manifest.json component_roots")
    return homes[root]


def components_for_asset(asset: str, registry: dict[str, dict[str, Any]], manifest: dict[str, Any]) -> list[str]:
    return [cid for cid in registry if home_asset_of(cid, registry, manifest) == asset]
