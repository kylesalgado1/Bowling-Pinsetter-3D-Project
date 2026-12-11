# Track 2 assets

Every GLB in `assets/models/` is generated from a Python builder in `tools/blender/`. The `.blend`
files in `assets/blender/` are build outputs too: never edit them by hand and rebuild over them.
Change the builder instead. The rules come from `docs/ASSET_CONTRACT.md`; this file records how
Track 2 meets them and what it had to decide.

## Commands

```bash
tools/blender/build_all.sh                 # rebuild, export and validate every asset, regenerate DIMENSIONS.md
tools/blender/build_all.sh pinsetter lane  # only these manifest assets
.venv/bin/python -m unittest discover -s tools/blender/tests -v   # pipeline proof, asset checks, Godot round trip
blender --background --factory-startup --python tools/blender/clash_check.py -- \
    --glb assets/models/lane.glb assets/models/pinsetter.glb assets/models/environment.glb   # review list of intersecting parts
blender --background --factory-startup --python tools/blender/clash_check.py -- \
    --blend assets/blender/pinsetter.blend --glb assets/models/lane.glb \
    --play sweep_once lower_guard --frames 10,20,30,40,50,60 --where   # new clashes while these actions play
```

`build_all.sh` needs Blender 5.3 on `PATH` (or `BLENDER=/path/to/blender`) and the repo venv. The
Godot round-trip test uses the pinned Godot 4.7.2 from `docs/ENVIRONMENT.md` and is skipped if it is
missing.

One asset by hand:

```bash
blender --background --factory-startup --python tools/blender/build_lane.py
blender --background --factory-startup --python tools/blender/export_glb.py -- --asset lane
.venv/bin/python tools/blender/validate_assets.py --asset lane
blender --background --factory-startup --python tools/blender/render_views.py -- --glb assets/models/lane.glb --out /tmp/views --views iso,front,left,top --size 1400x1000
```

A partial pinsetter build (frame plus the named subsystems, everything else deferred) goes to a
scratch folder, never into `assets/`:

```bash
blender --background --factory-startup --python tools/blender/build_pinsetter.py -- --only table,sweep --out-dir /tmp/ps
```

## Files

| Path | What it is |
|---|---|
| `models/<asset>.glb` | Exported asset (glTF binary, Y-up) |
| `models/<asset>.components.json` | Sidecar: node path to `component_id` (contract section 3) |
| `blender/<asset>.blend` | Build output, for inspection in Blender |
| `build_records/<asset>.json` | Per object: origin, parent, world bounds, material, collision, source, note; pivots, animations, deferred components, dimensions used |
| `asset_manifest.json` | Which GLB each component lives in, the props each asset may contain, the non-collidable components |
| `dimensions.json` | Every dimension with its value and source (citation or `gameplay_assumption`) |
| `DIMENSIONS.md` | Generated from `dimensions.json` and the build records (`gen_dimensions_md.py`) |
| `materials/palette.json` | The flat material palette every builder uses |
| `pinsetter_layout_basis.json` | Figure-scaled positions of the pinsetter components, the basis of `tools/blender/pinsetter/layout.py` |

## Shared world frame

All GLBs share one frame, so Godot places every one of them at the identity transform (the pin and
the balls sit at their own origin and are placed by the game). Blender coordinates:

- origin at the centre of the foul line, lane surface at z = 0;
- +Y toward the pins and the pit, +X to the bowler's right, +Z up;
- the pinsetter-area floor at z = -0.4318 (17 in below the lane, pre-installation manual p.26-27).

The modelled lane is an odd (left) lane of a pair: the ball return and capping are on +X. Godot sees
Blender `(x, y, z)` as `(x, z, -y)`.

## Conventions the validator enforces

- An object's name is its component ID; `component_id` is also a custom property, exported as glTF
  extras. Godot puts extras in node metadata under the key `"extras"` and turns `.` into `_` in node
  and animation names (verified by `tests/test_godot_roundtrip.py`).
- Identity rotation and unit scale on every object. A part's origin is its joint: the hinge axis of
  a rotary part, a reference point on the travel of a linear one.
- Each component's Blender parent is its registry `parent_id`.
- Collision: one `__col-convcolonly` (convex) or `__col-colonly` (trimesh) child per collidable
  component. The manifest lists the components that get none (cables, for example).
- Animations are actions named `<component_id>__<verb>`, linear keys, stashed on NLA tracks, rest
  pose restored. They exist only for motions the GS manual documents; each records its
  `motion_source`. A verb must not end in `_loop` or `_cycle`: Godot's importer reads that as a
  loop hint and strips it from the name.

### Carriage pattern

The registry hangs static parts under assemblies that move: the table motor under
`table.assembly`, the sweep motor under `sweep.assembly`. A moving parent would carry them along.
So a movable assembly with static children is a static empty, and its `<id>__pivot` empty (the
contract's pivot helper) is the moving carriage. Parts that ride the assembly are children of the
carriage; frame-fixed parts are children of the assembly itself. The pivot record has
`via_pivot_empty: true` and the actions target the carriage. The validator skips `__pivot` when it
looks for a component's nearest component ancestor.

### Rest pose

The machine at home: table fully up (switch A closed), sweep forward and raised (waiting for a
ball), pin holders horizontal, swing shafts horizontal. Other positions exist only in actions.

### Loops

Belts, chains, the elevator shovels and the transport band circulate. A rigid transform of a loop
would be a faked animation, so they get a pivot record (axis, documented motion) and no action.
Track 3 drives them (UV scroll, instanced links) or they are modelled by hand.

## Sources

`dimensions.json` lists the documents cited: USBC Equipment Specifications Manual (2026-11) and
Lane Certification Specifications, and the Brunswick GS operations and service manual
(47-902735-000), parts catalog (47-902712-000), pre-installation manual (10-095400-041) and the GS
troubleshooting manual (GS-TS-47-902739-000, in `data/documentation`). Only the GS-TS manual is
in the repo. Track 1 owns `data/documentation`; the other PDFs are public Brunswick downloads that
Track 1 may want to add the same way.

The GS manuals print very few machine dimensions. Positions inside the pinsetter are figure
estimates (about +-10 %) recorded in `pinsetter_layout_basis.json`, and they are
`gameplay_assumption` in the build records. Printed values (table lowest height, the 140 mm
table-to-distributor gap, the 282 mm crank arm, the photocell 25 mm above the capping, and so on)
come from `dimensions.json` with their page.

## The pinsetter

`tools/blender/build_pinsetter.py` builds the frame and then one module per subsystem from
`tools/blender/pinsetter/` (frame, table, tower, switch_cluster, sweep, distributor, shark,
elevator, ball_return, ball_detector, controls_power, nexgen, wiring), all positioned from
`layout.py`. Every one of the 198 pinsetter components in the registry is a separate object; none
is deferred. 42 animations cover the documented motions (table strokes, the table shaft turn,
pin holder swing and release levers, swing shaft return, sweep cycle, board lower and raise,
release drop, shark flip, ball door, cushion, distributor rear shaft).

Things Track 3 needs to know:

- Parts that the registry parents to something other than what moves them copy their driver's
  keys and must be played together with it: `tower.oor_cam__lower_to_*` with
  `table.assembly__lower_to_*`; `switch_cluster.cam__rotate_clockwise` and
  `switch_cluster.magnetic_activator__rotate_clockwise` with `table.shaft__rotate_clockwise`; the
  sweep's `sweep_once` actions (carriage, shaft, arms, crank links) together.
- Rotation sense: positive about +X is clockwise as seen from the left side (the OSM's CW/CCW
  convention, OSM p.1-4). The machine also turns the table shaft counterclockwise (cycle start,
  magnet A-B-C-D); play `table.shaft__rotate_clockwise` backwards for it.
- Loops (belts, chains, the transport band, the elevator shovels and chains, the sweep pickup chain)
  have pivot records and no actions: scroll their UVs or drive instanced links.
- Cables on moving parts are short pigtails ending in a connector; the flexible run is not modelled.

### Clash review (last run)

At rest, lane + pinsetter + environment: 164 intersecting mesh pairs. Nearly all are intended
contacts: cables bundled in the trunk and entering their switches, belts on pulleys, gears and
hubs on shafts, the racks in their tower guides, parts on their mounts.

In motion, every frame of every action group was played against the lane with `--play`: the sweep
cycle with the board lowered; both table strokes; the combined setting pose (lower to set, holders
and rear swing shaft to plumb, board down); the table shaft revolution with the cluster cam, magnet
and switch A; the release levers; the cushion, ball door and lock; the shark flip and sweep drop;
the distributor rear shaft and middle pulley. These add no new pairs, except:

- `table.pinholder.NN__swing_to_set`: plumb holders reach into the spotting tong rings and the pin
  detector plate (holder switches and actuators touch the tongs; holder 10 touches the pin detect
  switch). The vertical stack of holders, tongs and detector plate needs the real drawings.
- `sweep.board__lower_guard` and `__raise_waiting`: the board's tipper roller passes through the
  release, because the release's lift by the pick-up chain is not modelled.
- `ball_return.ball_door__open_close`: the door solenoid, parented to the door by the registry,
  swings into the accelerator's terminal box and AS cable.

Contacts that grow in motion but are expected: the arm ends on the wagon (the pusher rods are
rigid), the static lift chain on the turning crank, the cluster cam on switch A's actuator.

Not covered: the actions are played in groups, not as one timed machine cycle; loops, the lift
chain and the pigtails do not move. At rest, `lane.gutter_adapter_block` overlaps the gutters (it
belongs on the sweep board), the photocell and reflector sit in the solid kickbacks, the AS and SM
switch cables cross frame members, and `controls.rear_control_box` touches the elevator frame.

## Open issues for Kyle (contract)

Track 2 kept the registry as it is. Where the official documents disagree with
`data/components/components.json`, the build follows the registry and says so in the object's note:

- Parents that are not what carries the part: `lane.gutter_adapter_block` (bolted to the sweep board
  ends, OSM p.5-47), `tower.oor_cam` (on the moving right-hand table tube), `switch_cluster.cam` and
  `magnetic_activator` (clamped to `table.shaft`; the magnet is on the cam), `table.switch_a` (in the
  switch cluster), `table.tong_clutch` / `tong_solenoid` (left side frame), `table.pin_release_lever`
  (on the distributor pin station, OSM p.1-15), `shark.pin_count_switch` (on top of the elevator,
  OSM p.2-15), `ball_return.ball_door_solenoid` (on the frame-mounted locking bolt, not the door),
  `controls.mechanic_stop_switch` (on the rear control box), `tower.ts2_spring`.
- `movable` flags: `table.rack` (rides the table), `shark.pin_guide` (it is the part that flips) and
  `ball_accelerator.motor` (the turning rear drum) are `false`; `shark.assembly` and
  `elevator.assembly` are `true` although their frames are fixed. Every operated switch, button and
  key on the Nexgen box and rear box is `false`, so none can show a toggled position.
- Single IDs for parts there are several of: `distributor.pin_station`, `pin_slider` (ten each),
  `distributor.overflow_chute` (two), Nexgen SET/RESET/RUN-STOP (one per lane).
- No IDs for parts the faults involve or the mechanism needs: the sweep drive shaft and cranks, the
  pusher rods, the release tipper, the attenuator; the front distributor shaft; the elevator chains,
  drive shaft and deflectors; the tower sprocket and the TS-2 actuator lever.
- `table.pin_detect_switch` and `table.pinholder_switch.NN` appear to be the same switch;
  `distributor.guide_tab` is not found in the OSM or the parts catalog.
- Mechanism gaps the blockout shows: the shark drive gear does not mesh with the rear distributor
  shaft gear; the transport band's rear roller (`band_y1`, H + 1.95) sits under the elevator
  footprint, and whether this lane has a standard or short pit is not decided (the elevator uses
  the short-pit chain, `pinsetter.elevator_chain_loop_length` is the standard one and is unused).
- `sweep.shaft`: the OSM uses "sweep shaft" for the pendulum (Fig 1-25 item 2), but p.1-29 also
  calls the motor-driven crank shaft the sweep shaft. The registry's pendulum reading is kept.
- Contract gaps filled by `asset_manifest.json`: props outside the registry, the collidable list,
  and which GLB each component lives in. Godot puts extras under the metadata key `"extras"` and
  renames `.` to `_` in node and animation names (contract section 3 left both unverified).
- Only the GS troubleshooting manual is in `data/documentation`. The OSM, parts catalog and
  pre-installation manual that Track 2 cites are public Brunswick downloads that Track 1 may want
  to add the same way.

## Manual modelling still needed

The assets are blockouts with real hierarchy, pivots and documented motion. A modeller should:

- replace belts, chains and bands (solid loops) with linked or textured versions and give them
  scrolling materials; give the elevator one node per shovel;
- articulate what has no registry ID: the sweep drive shaft, cranks and SM cam, the pusher rods
  (pinned at both ends), the release tipper and its lift, the attenuator; the tower sprocket and
  TS-2 lever; the OOR lever; the shark fin linkage and return spring; the ball door button, key and
  spring; the pin station bows, flaps and release levers;
- add detail at blockout level today: the tong jaws and their linkage, pin holder internals, the
  guide beam, switch cluster drive gears, distributor crossovers and rails, the curved shark wedges,
  the accelerator frame, the Nexgen box internals, connectors and labels, an LCD material, a
  removable Nexgen front cover;
- cut the photocell and reflector openings into the kickbacks (they are recessed into the solid);
- check the figure estimates in `pinsetter_layout_basis.json` against a real machine. The largest
  deliberate departures from the figures are noted in `layout.py`: the table frame is taller so a
  plumb pin fits, the sweep travel is longer so the board reaches the pit edge, the accelerator's
  front drum sits behind the capping, the Nexgen box is at the scout height clear of the raised
  sweep board, the cushion and ball door sit 0.07 m ahead of the figure so the cushion can swing
  back clear of the elevator, and the elevator uses the short-pit chain length.
