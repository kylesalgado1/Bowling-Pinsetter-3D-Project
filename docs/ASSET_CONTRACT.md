# Asset Contract (Track 0)

This contract is the agreement between Blender (Track 2), Godot (Track 3) and the logic core (Track 1). Changing it requires the owner's approval. Component IDs come only from `data/components/components.json`.

## 1. Units and scale
- 1 Blender unit = 1 meter. Scene unit system Metric, unit scale 1.0.
- Every exported object has applied scale `(1, 1, 1)`. Static objects also have applied rotation.
- Dimensions come from documentation. Any dimension without a source is listed in `assets/DIMENSIONS.md` as `gameplay_assumption`.

## 2. Axes and world layout
| | Up | Forward |
|---|---|---|
| Blender | +Z | -Y |
| glTF 2.0 / Godot 4 | +Y | -Z |

- The glTF exporter does the conversion (`export_yup=True`). Never rotate the model by hand to fake Y-up.
- Blender `(x, y, z)` arrives in Godot as `(x, z, -y)`.
- Lane layout (a convention, `gameplay_assumption`): the foul line's center is at the origin, the lane surface is at Blender Z = 0, and the lane runs toward the pins along Blender +Y (Godot -Z). The approach lies at Blender -Y.

## 3. Names and IDs
- **An object's name is its component ID**, exactly, for example `sweep.switch_sm`.
- The object also has a custom property `component_id` with the same string. The exporter writes it to glTF node `extras`.
- Helper objects that belong to a component use `<component_id>__<suffix>`, and their `component_id` property is the owning component:
  - `__col-colonly` (trimesh) or `__col-convcolonly` (convex): a collision shape. The suffix after `__col` is Godot's import hint, so Godot creates the collision body.
  - `__mesh_NN`: an extra mesh piece of the same component, if one object can't hold it.
  - `__pivot`: an empty that marks a rotation axis when the mesh origin can't.
  - `__mirror`: the second half of a part made of two mirrored halves that turn opposite ways, each on its own hinge. The only use is the second arm of a spotting tong, `table.spotting_tong.01__mirror` to `table.spotting_tong.10__mirror`: one component ID covers both arms. The node is a mesh and a sibling of its owner (same parent), never its child, with its origin on its own hinge. It has no animation. Godot turns it about the owner's pivot axis by the owner's angle times the `factor` in the owner's pivot record (`mirror` entry in `assets/build_records/<asset>.json`; -1 for the tongs). Its collision shape is its own child, `__mirror_col-convcolonly` or `__mirror_col-colonly`.
- **Godot node names cannot contain `.`**, so expect Godot to replace the dots on import (`sweep.switch_sm` becomes something like `sweep_switch_sm`). Never resolve components by node name or node path. `ComponentRegistry` resolves them only by the `component_id` metadata, or by the sidecar file below.
- Godot 4 importing glTF `extras` as node metadata is **TODO(UNVERIFIED)** for the pinned Godot version. Track 2 or 3 must prove it with a round-trip test.
- **Sidecar fallback (always written):** for each GLB, `export_glb.py` also writes `assets/models/<name>.components.json`, which maps each exported node path to its `component_id`. Godot uses it when metadata is missing.

## 4. One component, its own geometry
- Each registry component that has a physical form is a separate object or sub-hierarchy. Never merge meshes from several components into one object.
- The pinsetter is never a single mesh.
- Each object's parent is its `parent_id` from the registry, unless a mechanical joint needs a `__pivot` empty in between.
- A registry ID that stands for several components has no geometry of its own. It is exported as an empty, and the build record lists what it stands for: `group_of` for a group and its numbered members (`elevator.shovel` and `elevator.shovel.01` to `elevator.shovel.14`, `distributor.pin_station`, `table.pin_detector_plate`, `table.spotting_tongs`), `alias_of` for a second name of the same parts (`table.pin_detect_switch` is the ten `table.pinholder_switch.01` to `table.pinholder_switch.10`). Godot resolves such an ID to its members.
- Geometry must look consistent from every angle: front, rear, side, overhead and internal views. No one-sided facades.

## 5. Pivots and rest pose
- **Moving parts** (`movable: true` in the registry): put the object origin on the real hinge or rotation axis, and align the rotation axis with a local axis. Record the axis, the travel limits and their source in `assets/DIMENSIONS.md`.
- **Linear sliders** (the table travel, for example): put the origin at a documented reference point and record the travel direction.
- **Rest pose:** export every moving part in the machine's home position. The manual's home positions are table up and sweep forward (GS-TS-47-902739-000, p.6-6, clearing step 6). Any position not documented there is marked `gameplay_assumption` in `DIMENSIONS.md`.

## 6. Animations
- Use animations only for motions the documentation describes.
- Name each action `<component_id>__<action>`, with a snake_case verb (for example `sweep.assembly__lower_to_guard`).
- Animations stay short and reusable. The logic layer drives timing and sequence; an animation never decides a result.

## 7. Files and paths
| Source (`assets/blender/`) | Export (`assets/models/`) | Sidecar |
|---|---|---|
| `lane.blend` | `lane.glb` | `lane.components.json` |
| `pin.blend` | `pin.glb` | `pin.components.json` |
| `ball.blend` | `ball_<weight>lb.glb` (one per weight) | `ball_<weight>lb.components.json` |
| `pinsetter.blend` | `pinsetter.glb` | `pinsetter.components.json` |
| `environment.blend` | `environment.glb` | `environment.components.json` |

File names are lowercase snake_case. Materials and textures go under `assets/materials/`. Exported animations live inside the GLB, and source clips go under `assets/animations/`.

## 8. Export settings (`tools/blender/export_glb.py`)
- Format: glTF Binary (`.glb`). Export one collection at a time.
- `export_yup=True`, `export_apply=True` (apply modifiers), `export_extras=True` (custom properties).
- Export materials as Principled BSDF, and embed textures in the GLB.
- Export animations as actions, using NLA or active actions. Don't bake animation onto objects that have no action.
- Don't export cameras or lights. Don't use Draco compression, so imports are predictable and diffs stay readable.
- Run headless: `blender --background --python tools/blender/<script>.py -- <args>`.

## 9. Validation (`tools/blender/validate_assets.py`, Track 2)
The validator exits non-zero if any of these fail:
- Every object's name, minus its `__suffix`, is in the registry, and its `component_id` property matches.
- Scale is applied.
- Pivots of moving parts are on the axis recorded in `DIMENSIONS.md`.
- Every collidable component has a `__col` child.
- No mesh mixes components.
