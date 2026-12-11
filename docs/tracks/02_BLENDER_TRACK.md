# Track 2 — Blender (3D assets and export pipeline)

Read `CLAUDE.md`, `docs/SPEC.md`, `docs/ASSET_CONTRACT.md`, and `data/components/components.json` first. Use plan mode and wait for my approval.
Stay inside `assets/` and `tools/blender/`. If the contract or registry must change, stop and ask.

Run Blender headless: `blender --background --python tools/blender/<script>.py -- <args>`.

## Scope and honesty
Use Blender Python to build **accurate blockout geometry**: correct dimensions, proportions, pivots, hierarchy, naming, and collisions, ready for me to refine by hand. Don't claim photorealism. Get dimensions from documentation; when there's no source, record it in `assets/DIMENSIONS.md` as `gameplay_assumption`. Every part must look consistent from every angle. No one-sided facades.

## Deliverables (in order)
1. **Pipeline tools** (`tools/blender/`):
   - `export_glb.py`: exports a collection to GLB with the contract settings.
   - `validate_assets.py`: checks that every object name and `component_id` property exists in the registry, that names and IDs match, scale is applied, pivots are at the documented hinge or rotation points, collision meshes exist, and there are no merged multi-component meshes. Exits non-zero on failure.
   - `stamp_ids.py`: sets the `component_id` custom properties from object names.
2. **Pipeline proof:** one simple test part → export → validate passes.
3. **Lane** (`assets/blender/lane.blend` → `assets/models/lane.glb`): approach, foul line, lane with markings, gutters, pin deck, capping, ball return, rack, masking unit, walkway. Use regulation dimensions with sources.
4. **Pins and balls:** a regulation-dimension pin with an accurate collision shape, and balls in several weights. Each is a separate GLB.
5. **Pinsetter** (`assets/blender/pinsetter.blend`), with one object or sub-hierarchy per registry component: setting table, 10 pinholders, spotting tongs, sweep, distributor, shark, elevator, ball accelerator, tower, switch cluster, motors, belts, shafts, gears, linkages, sensors, connectors, Nexgen controller. Moving parts get pivots on their real axis and hierarchy that matches the mechanical relationships.
6. **Animation data** only for motions the documentation describes, named `<component_id>__<action>`. The logic layer drives timing; animations stay simple and reusable.
7. **Environment:** customer area, mechanic area, tools and storage. Keep it simple at first.

## Done when
`validate_assets.py` passes on every exported GLB. `assets/DIMENSIONS.md` lists a source or assumption for each dimension. Report what still needs manual modeling work from me.
