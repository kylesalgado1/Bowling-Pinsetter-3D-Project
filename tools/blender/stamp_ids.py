"""Set each object's ``component_id`` (or ``prop_id``) custom property from its name.

Use it after renaming or adding objects by hand. Run headless:

    blender --background --python tools/blender/stamp_ids.py -- --asset pinsetter [--dry-run]
    blender --background --python tools/blender/stamp_ids.py -- --blend path.blend --collection x [--props a,b]

For ``<component_id>__<suffix>`` helpers the property is the owning component (ASSET_CONTRACT
section 3). A name that is neither a registry ID nor a declared prop is reported and the script
exits non-zero without saving. A stale property of the other kind is removed.
"""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import bpy  # noqa: E402

from bslib import registry as reg  # noqa: E402
from bslib.build import script_args  # noqa: E402
from bslib.cli import run  # noqa: E402


def stamp(collection: bpy.types.Collection, props: set[str], registry: dict[str, object]) -> tuple[int, list[str]]:
    changed = 0
    errors: list[str] = []
    for obj in collection.all_objects:
        if reg.BLENDER_DUPLICATE_RE.search(obj.name):
            errors.append(f"{obj.name}: Blender duplicate name (.NNN); rename it")
            continue
        try:
            parsed = reg.parse_object_name(obj.name)
        except ValueError as exc:
            errors.append(str(exc))
            continue
        if reg.COMPONENT_ID_RE.match(parsed.owner) and parsed.owner in registry:
            key, other = "component_id", "prop_id"
        elif reg.PROP_ID_RE.match(parsed.owner) and parsed.owner in props:
            key, other = "prop_id", "component_id"
        else:
            errors.append(f"{obj.name}: {parsed.owner!r} is not a registry component or a declared prop")
            continue
        if obj.get(key) != parsed.owner:
            obj[key] = parsed.owner
            changed += 1
        if other in obj.keys():
            del obj[other]
            changed += 1
    return changed, errors


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--asset")
    parser.add_argument("--blend", type=Path)
    parser.add_argument("--collection")
    parser.add_argument("--props", default="", help="comma-separated prop names (with --blend)")
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args(script_args())
    manifest = reg.load_manifest()
    spec = manifest["assets"].get(args.asset) if args.asset else None
    blend = args.blend or (reg.REPO_ROOT / spec["blend"] if spec else None)
    collection_name = args.collection or (spec["collection"] if spec else None)
    if blend is None or collection_name is None:
        raise SystemExit("give --asset, or --blend and --collection")
    props = set(spec["props"]) if spec else {p for p in args.props.split(",") if p}
    bpy.ops.wm.open_mainfile(filepath=str(blend))
    collection = bpy.data.collections.get(collection_name)
    if collection is None:
        raise SystemExit(f"collection {collection_name!r} not found in {blend}")
    changed, errors = stamp(collection, props, reg.load_registry())
    for err in errors:
        print(f"ERROR {err}")
    if errors:
        raise SystemExit(1)
    print(f"{changed} property change(s) in {collection_name}")
    if changed and not args.dry_run:
        bpy.ops.wm.save_mainfile(compress=False)


if __name__ == "__main__":
    run(main)
