"""Export one collection of a .blend file to GLB with the contract settings, then write its sidecar.

ASSET_CONTRACT section 8. Run headless:

    blender --background --python tools/blender/export_glb.py -- --asset pinsetter
    blender --background --python tools/blender/export_glb.py -- --blend x.blend --collection x --out x.glb

``--asset`` reads the blend, collection and GLB path from assets/asset_manifest.json.
The sidecar (``<glb stem>.components.json``) is generated from the written GLB.
"""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import bpy  # noqa: E402

from bslib import registry as reg  # noqa: E402
from bslib import sidecar  # noqa: E402
from bslib.build import script_args  # noqa: E402
from bslib.cli import run  # noqa: E402


def find_layer_collection(layer: bpy.types.LayerCollection, name: str) -> bpy.types.LayerCollection | None:
    if layer.collection.name == name:
        return layer
    for child in layer.children:
        found = find_layer_collection(child, name)
        if found is not None:
            return found
    return None


def export_collection(blend: Path, collection: str, out: Path, asset: str) -> Path:
    bpy.ops.wm.open_mainfile(filepath=str(blend))
    layer = find_layer_collection(bpy.context.view_layer.layer_collection, collection)
    if layer is None:
        raise SystemExit(f"collection {collection!r} not found in {blend}")
    bpy.context.view_layer.active_layer_collection = layer
    for obj in layer.collection.all_objects:
        if obj.type in {"CAMERA", "LIGHT"}:
            raise SystemExit(f"{obj.name}: cameras and lights are not exported (ASSET_CONTRACT section 8)")
        if obj.animation_data is not None and obj.animation_data.action is not None:
            raise SystemExit(f"{obj.name}: has an active action; stash it on an NLA track so the rest pose exports")
    bpy.context.scene.frame_set(1)
    out.parent.mkdir(parents=True, exist_ok=True)
    bpy.ops.export_scene.gltf(
        filepath=str(out),
        export_format="GLB",
        use_active_collection=True,
        use_active_collection_with_nested=True,
        use_selection=False,
        use_visible=False,
        export_yup=True,
        export_apply=True,
        export_extras=True,
        export_cameras=False,
        export_lights=False,
        export_draco_mesh_compression_enable=False,
        export_materials="EXPORT",
        export_image_format="AUTO",
        export_animations=True,
        export_animation_mode="ACTIONS",
        export_nla_strips=True,
        export_bake_animation=False,
        export_anim_slide_to_zero=False,
        export_optimize_animation_size=False,
        export_force_sampling=False,
        export_hierarchy_full_collections=False,
    )
    side = sidecar.build_sidecar(asset, out)
    reg.write_json(sidecar.sidecar_path_for(out), side)
    return out


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--asset", help="asset name in assets/asset_manifest.json")
    parser.add_argument("--blend", type=Path)
    parser.add_argument("--collection")
    parser.add_argument("--out", type=Path)
    args = parser.parse_args(script_args())
    manifest = reg.load_manifest()
    spec = manifest["assets"].get(args.asset) if args.asset else None
    if args.asset and spec is None and not (args.blend and args.collection and args.out):
        raise SystemExit(f"unknown asset {args.asset}")
    blend = args.blend or reg.REPO_ROOT / spec["blend"]
    collection = args.collection or spec["collection"]
    out = args.out or reg.REPO_ROOT / spec["glb"]
    asset = args.asset or collection
    written = export_collection(Path(blend), collection, Path(out), asset)
    print(f"exported {written}")


if __name__ == "__main__":
    run(main)
