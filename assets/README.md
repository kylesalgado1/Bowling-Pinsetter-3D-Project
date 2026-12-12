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
blender --background --factory-startup --python tools/blender/clash_check.py -- \
    --blend assets/blender/pinsetter.blend --glb assets/models/lane.glb \
    --hold lower_guard --play sweep_once --where   # one group posed at its end while the next plays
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
ball), pin holders horizontal (lying over their swing shafts, pin head to the rear), swing shafts
horizontal. Other positions exist only in actions.

### Loops

Belts, chains, the elevator shovels and the transport band circulate. A rigid transform of a loop
would be a faked animation, so they get a pivot record (axis, documented motion) and no action.
Every belt, chain and band mesh has its own `scroll_*` material and UVs that run along the loop, so
Track 3 moves it by scrolling the material (next section). The 14 elevator shovels are separate
nodes that Track 3 drives along the path in `build_records/pinsetter.json` under
`paths["elevator.chain"]` (The pinsetter, below). The sweep pick-up chain and the table's lift
chain are static.

### Driven materials

Materials that Track 3 changes at run time are listed in `build_records/pinsetter.json` under
`driven_materials`, keyed by material name. The validator checks every entry against the GLB (the
material exists, only the named mesh uses it, the UVs match the record) and
`tests/test_godot_roundtrip.py` checks that they arrive in Godot. Only the pinsetter has any.

Scroll loops (`kind: "scroll_loop"`). U runs along the loop and increases in the direction of
travel; one loop is a whole number of texture tiles (`tiles`), so adding to the material's U offset
moves the belt with no seam. V runs across the belt. `loop_length_m` and `u_per_metre` turn a surface
speed into an offset rate. `travel` says which way the loop runs and `travel_source` is a citation
or `gameplay_assumption`. Each material carries a small generated pattern texture (`pattern`:
`round_belt`, `flat_belt`, `band` or `roller_chain`) so the motion is visible.

| Material | Mesh | Loop (m) | Direction of travel from |
|---|---|---|---|
| `scroll_transport_band` | `ball_return.transport_band` | 2.107 | OSM p.1-7 |
| `scroll_transport_band_drive_belt` | `ball_return.transport_band_drive_belt` | 2.512 | assumption (derived from the band) |
| `scroll_accelerator_flat_belt` | `ball_accelerator.flat_belt` | 3.140 | OSM p.1-8 |
| `scroll_distributor_belt` | `distributor.belt` (twelve belts, see below) | 4.095 | OSM p.1-13 Figure 1-8 |
| `scroll_distributor_motor_belt` | `distributor.motor_belt` | 0.758 | assumption |
| `scroll_distributor_v_belts` | `distributor.motor_belt__mesh_01` (two belts) | 1.216 | assumption |
| `scroll_distributor_transport_drive` | `distributor.transport_drive` | 1.289 | assumption, `TODO(UNVERIFIED)` |
| `scroll_shark_belts` | `shark.assembly__mesh_01` (two belts) | 0.999 | OSM p.1-13 |
| `scroll_elevator_chains` | `elevator.chain` (two chains) | 3.556 | OSM p.1-10 (front run lifts: inferred with Figures 1-6 and 1-9) |
| `scroll_sweep_drive_belt` | `sweep.drive_belt` | 0.903 | assumption |
| `scroll_sweep_drive_chain` | `sweep.motor__mesh_03` | 1.656 | OSM p.1-29 |
| `scroll_table_drive_belt` | `table.motor__mesh_02` | 1.128 | assumption (the table shaft turns both ways) |

The loop lengths are those of the modelled loops, which differ from the real belts where the pulley
positions are assumptions; each record's `note` says so. A mesh that holds several belts records
`loops_in_mesh`. `distributor.belt` holds belts of three lengths under one material: four outer
lane belts (4.095 m, 41 tiles, the recorded figures), four inner lane belts that end at the middle
shaft (3.195 m, 32 tiles) and four crossover belts (0.791 m, 8 tiles). Each closes on its own whole
number of tiles, so one offset rate moves them all with no seam and their surface speeds agree to
about 1 %. Each belt's U increases along its own direction of travel (inner lanes forward, outer
lanes rearward, crossovers forward and outward); this was measured on the top run of all twelve
loops in the built file.

Screen (`kind: "screen"`). `nexgen_lcd` is used only by `nexgen.diagnostic_display`, with UVs 0 to 1
across the 107 x 32 mm window (U left to right, V from the front edge to the back edge), so Track 3
can swap its texture or render text into it. What it shows is Track 3's; the manuals show two lines
of text (GS-TS Figure 6-1).

Lettering is not driven. It is thin raised geometry in the materials `label_light` and `label_dark`,
so it needs no texture: on the Nexgen box top RUN and STOP at each toggle, LEFT LANE and RIGHT LANE,
and SET, RESET, MODE and ENTER on the key faces (GS-TS Figure 6-1); on its sides LEFT MACHINE and
RIGHT MACHINE, P1 to P28 above the connectors and OFF / ON at the main switch (OSM Figures 3-3 and
3-4); SET, RESET, RUN and STOP on the rear control box (OSM Figure 2-5). The wording and where each
word sits come from the figures; typeface, size and colour are gameplay assumptions. The function
captions under the connectors are not modelled. One of them is in doubt: OSM Figure 3-4 letters
"PIN SWITCHES" under both P17 and P18, while its callout and the list on p.3-8 call P18 "Pin
Solenoids".

## Sources

`dimensions.json` lists the documents cited: USBC Equipment Specifications Manual (2026-11) and
Lane Certification Specifications, and the Brunswick GS operations and service manual
(47-902735-000), parts catalog (47-902712-000), pre-installation manual (10-095400-041) and the GS
troubleshooting manual (GS-TS-47-902739-000, in `data/documentation`). Only the GS-TS manual is
in the repo. Track 1 owns `data/documentation`; the other PDFs are public Brunswick downloads that
Track 1 may want to add the same way.

The GS manuals print very few machine dimensions. Positions inside the pinsetter are figure
estimates (about +-10 %) recorded in `pinsetter_layout_basis.json`, and they are
`gameplay_assumption` in the build records. Printed values (table lowest height, the 140 mm from
the swing shaft supports to the distributor frame, the 282 mm crank arm, the photocell 25 mm above
the capping, and so on) come from `dimensions.json` with their page.

## The pinsetter

`tools/blender/build_pinsetter.py` builds the frame and then one module per subsystem from
`tools/blender/pinsetter/` (frame, table, tower, switch_cluster, sweep, distributor, shark,
elevator, ball_return, ball_detector, controls_power, nexgen, safety_controller, wiring), all
positioned from `layout.py`. 294 of the 296 registry components homed in `pinsetter.glb` are separate
objects; two GS-X interlock switches are deferred with a reason (GS-X parts, below). 134 animations cover the documented motions: the table strokes, the table shaft turn,
the pin holder swing and the rear swing shaft, a J1 jam (rear swing shaft and TS1 actuator arm),
the detector plates and switch fingers, the spotting
tongs, the sweep cycle (carriage, drive shaft, crank links, pusher rods), the board lowered and
raised with the attenuator, release and tipper, the tower's sprocket, chain gear, cross shaft and
OOR and TS-2 levers, the distributor's retaining bows, ejector flaps and pin release levers, the
shark flip, the ball door, its locking bolt and the cushion, and the distributor rear shaft.

Things Track 3 needs to know:

- Parts that the registry parents to something other than what moves them copy their driver's
  keys and must be played together with it: `tower.*__lower_to_*` with
  `table.assembly__lower_to_*`; `switch_cluster.cam__rotate_clockwise` and
  `switch_cluster.magnetic_activator__rotate_clockwise` with `table.shaft__rotate_clockwise`. A
  pivot record names the driver in `driven_by`, with a ratio or map when the engine can compute
  the angle itself (`ratio_deg_per_m`, `driver_map`, `keyed_from`).
- Rotation sense: positive about +X is clockwise as seen from the left side (the OSM's CW/CCW
  convention, OSM p.1-4). The machine also turns the table shaft counterclockwise (cycle start,
  magnet A-B-C-D); play `table.shaft__rotate_clockwise` backwards for it.
- Loops (belts, chains, the transport band) have pivot records and no actions: scroll the
  `scroll_*` materials (Driven materials, above). The elevator shovels follow a path (below).
- A pivot record can carry extras beyond the contract's fields (`driven_by`, `rigid_with`,
  `carries`, `path`, `clear_when`, `loaded_pin_contact_deg`, `deform`, and others). Each module's
  extras are described in its object notes and below.
- `lane.pit` has openings through both kickbacks for `ball_detector.photocell` and
  `ball_detector.reflector` (positions from `Layout.photocell_y` / `photocell_z`), cut the same way
  as the ball door opening. Its floor also runs under the ball return channel outboard of the
  ball-return kickback, where the accelerator box and the transition track stand.
- Cables on moving parts are short pigtails ending in a connector; the flexible run is not modelled.
  The TS1 and OOR switch cables leave their switches outboard and climb outside the side frames.

### GS-X parts (2026-12-11)

Kyle approved simulating the GS-X with its Safety Power Controller and added 14 component IDs (Stage 1
of the GS-X work). Track 2 built 12 of them and deferred 2. Sources: the GS-X Operation Manual
47-902005-GBR (`OM`, now a source in `assets/dimensions.json`), the OSM and the parts catalogue.
Every size and every place not printed is a gameplay_assumption; the notes in the build record say
which. The new materials are `led_red`, `led_yellow`, `led_green`, `button_blue`, `estop_yellow`,
`sticker_green`, `bracket_grey` and `guard_steel`.

- `shark.solenoid_linkage` (`shark.py`, `_solenoid_linkage`): Kyle's white stick. The solenoid
  linkage of OSM p.7-5 and the Solenoid Link of parts 28J item 4. The GS-X Smart Shark (parts 30J/31J)
  lists no link, so the stick lies along X from the solenoid toward the fin hinge, where the
  solenoid's old link bar (`shark.solenoid__mesh_01`, removed) was. It is white plastic, 54 mm long,
  8 mm square, with end eyes. Pivot: linear `-X`, 0 to 12 mm, with the solenoid's plunger. Extras:
  `driven_by: shark.solenoid`; `keyed_from` with `shark.assembly__flip_left` and the rule
  `travel_m = stroke_m * fin_angle_deg / flip_deg`; `held_by_pins` (EL variant
  `pins_hold_solenoid_linkage`, `hold_travel_m` 0.0: held means the travel is clamped at 0 while the
  solenoid is energised). No pin can reach the link where it is (under the hinge support bar and the
  belts' lower runs), so pin contact cannot be shown on it; that is part of conflict 5. It has no action. The collision box is padded
  to 24 mm deep so a ray can find the stick. Whether the white stick is this link or the pin count
  switch's actuator rod (OSM Figure 5-19 item 3) is still open (VERIFICATION_LOG conflict 5).
- `elevator.top_bracket` (`elevator.py`, `_top_bracket`): Kyle's gray bracket with the green circle
  sticker. No manual names it. It is a grey angle bracket across the top of the front opening,
  under the top cover and between the front posts (x ±0.30, z 1.39 to 1.494). Its vertical flange
  is 9 to 12 mm behind the elevator front. A pin that was not tipped at the cam rides up into it,
  because a carried pin's front is 7 mm behind that plane; empty shovels and tipped pins stay
  clear. The sticker is `__mesh_01`, a 50 mm disc on the flange's rear face (+Y), which you see
  from behind with the rear guard off. It is static.
- `elevator.rear_guard` (`elevator.py`, `_rear_guard`): the guard removed in step 2 of "Clearing
  an Elevator Jam" (OM p.38) and re-installed in step 5; OM p.12 item 3; parts 36N item 7 and 4N
  item 7. It is one steel sheet over the whole rear of the elevator (x ±0.3435, z -0.28 to 1.50),
  with return flanges, six quick-lock heads (parts 36N items 8, 9, 11) and two handles. It replaces the frame's old static
  rear top sheet, so removing it opens the return run, the drive shaft and the top bracket. Pivot:
  linear `+Y` (toward the mechanic), 0 to 0.10 m. Extras: `removable`, `detach_after_m` 0.10,
  `state_field` connection_status (`connected`/`disconnected`), `handles` and `interlocked` false.
  It has no action and its own convex collider.
- `safety_controller.*` (`safety_controller.py`; a new root in `asset_manifest.json`, homed in
  `pinsetter.glb`). The Safety Power Controller box follows the OM p.15 figure: 0.28 × 0.14 × 0.50 m
  with its face to the rear. Its control column holds the main power rotary switch, the three LEDs
  (green, yellow, red, left to right as seen from behind), the e-stop on a yellow disc, the blue
  restart button and the hold-to-run cover. Cable glands are on top and five connectors are below.
  It stands on two arms from the elevator's ball-return rear post (x 0.46 to 0.74, z 0.25 to 0.75),
  below the rear control box so it does not cover that box's face. OM p.12 draws it on rear
  guarding, which this build does not have.
  - The photosensor restart button sits in a small box under the rear control box (OM p.16 item 14).
  - The safety photosensor's sender and receiver (`__mesh_01`) are on the masking unit's back face
    at both ends of this lane's masking, 1.76 m apart (OM p.7 allows up to 7 m).
  - Switches, buttons and LEDs are not movable in the registry, so they have no pivots. Godot
    shows presses and LED states itself (an emissive override; each LED has its own material).
  - Deferred: `safety_controller.rear_door_interlock` and `safety_controller.masking_unit_interlock`.
    No asset models the rear doors or the masking unit's guard frame, so those switches would float.
- Track 3: `center_building.gd` copies `pinsetter.glb` to the neighbour lanes. Those copies should
  free `safety_controller_assembly`, because a lane pair has one controller and the beam spans the
  pair.

Checked: one shovel swept round the whole chain loop at 4 mm steps does not touch the top bracket,
the rear guard or any controller part. The linkage at full travel and the guard at 0.02 m and
0.10 m of travel touch nothing. The fin flip adds no clashes. At rest the only new contacts are
mounts: the controller arms on the elevator post and the photosensor brackets on the masking unit.

### Articulated parts

The 83 component IDs Kyle approved from the earlier contract proposals are all built. Group IDs
(`elevator.shovel`, `distributor.pin_station`, `table.pin_detector_plate`, `table.spotting_tongs`)
are empty nodes whose members carry the geometry; `table.pin_detect_switch` is an alias of the
ten `table.pinholder_switch.NN`; the second arm of each spotting tong is a `__mirror` helper
(`docs/ASSET_CONTRACT.md` sections 3 and 4).

Elevator (`elevator.py`):

- `elevator.chain` holds the two chains and the scroll material. `elevator.shovel.01` to `.14`
  ride the chain, 0.254 m apart on a 3.556 m loop (the short-pit chain, PARTS p.8A item 33).
  Drive them with one number, the chain travel since rest: shovel k is at
  `s = path_rest_s_m + advance` (mod 3.556), its rotation about X is `attitude(s) -
  path_rest_angle_deg`, and the chain's U offset is `advance * u_per_metre`.
  `paths["elevator.chain"]` holds the segments, the attitude keys, and the places of the shovel
  cam, the EC switch (pulse while a shovel's s is in [2.1757, 2.2023]) and the ejector.
- `elevator.assembly__pivot` only marks the drive shaft; it carries nothing. Do not rotate it.
- No tray passes below a pin lying on the transport band (the lowest is 14.9 mm above the band
  top), so the pick-up must be scripted while a tray's s is in `band_handover`'s window.
- Shovel collision is a trimesh of the tray alone. Each tray tips to 35 degrees at the cam, and its
  end is then 22 mm above the shark turn wedges' upper rear corner (the printed 22 +- 2 mm, OSM
  p.5-16 Figure 5-17) and 57 mm behind it.

Sweep (`sweep.py`):

- Order: `lower_guard` (13 frames), then `sweep_once` (61 frames, one drive shaft turn), then
  `raise_waiting` from frame 13. Its frames 1 to 13 repeat `lower_guard`. `drop_sweep` now has the
  same three objects and keys as `lower_guard` (board, attenuator, tipper): use one or the other.
- `sweep_once` is seven actions on one clock: the carriage, `sweep.shaft`, `sweep.arms`,
  `sweep.crank_links`, `sweep.drive_shaft` (the cranks are rigid children; the right one carries
  the SM cam) and the two pusher rods. Their keys are on every frame; never retime one alone.
- `sweep.release` is now a linear Z lift (down 0.186 m and back up with the table), and
  `sweep.release_tipper` turns 0 to +85 degrees under the board's tipper roller (OSM p.1-27,
  p.1-30, Figures 1-24, 1-27, 1-28). `raise_waiting` frames 21 to 25, the tipper swinging back under
  the lowered roller on its own pin, stand in for the pivot link, which has no ID.
- `sweep.pickup_chain` is static, drawn for the release up. Hide it or stretch it from its top
  bearing to the release's origin while the release is off its rest pose.

Table (`table.py`):

- Set stroke: play `table.assembly__lower_to_set`, the ten `table.pinholder.NN__swing_to_set` and
  `table.swing_shaft__swing_and_return` on one 76-frame clock. The holders follow the table's
  descent through the roller under the TS1 actuator arm, held at its home height: angle = 45.84 +
  asin((d - 0.173) / 0.2411) degrees for a depth d of 0 to 0.341 m below home, 90 below that
  (`swing_angle`). They are plumb from frame 24.93 to 52.07. The keys are fractional; interpolate.
- Detection: for each spot with a standing pin, play `table.pin_detector_plate.NN__lift_on_pin`
  and `table.pinholder_switch_finger.NN__push_by_plate` with `table.assembly__lower_to_detect`.
  The plate turns to -9.3 degrees on the pin head and the finger follows it (OSM p.2-10 Figure
  2-8); without the finger the plate runs into it.
- Tongs: `table.spotting_tong.NN` is one arm and `__mirror` takes minus its Z angle on the same
  centre post (PARTS p.13F, p.15F). `close` turns the arms 20 degrees. Attach a pin to the table
  while its tong is closed. `clash_check.py` and `render_views.py` move only the owner arm.
- `table.pinholder.NN` collides as a trimesh, so a pin lying in the trough, the release lever and
  a lowered bow are not inside it. The switch actuator's box still overlaps a lying pin's hull
  slightly: it is the switch a loaded pin presses (OSM p.1-19 Figure 1-15).
- J1 (TS1 Jam): play `table.swing_shaft__jam_ts1` and `table.ts1_actuator_arm__jam_ts1` together
  on one 36-frame clock, with the table at home. The shaft turns to 3 degrees and the roller lifts
  the arm 9.03 mm along +Z until its stem top meets the plunger of `table.switch_ts1` (frames 11
  to 26), then both return. Lift = 0.24115 sin(theta - 45.84 deg) + 0.173 m for a shaft angle
  theta (`ts1_lift`; pivot extras `lift_formula`, `makes_switch_at_m`, `contact_point`). Angle,
  lift and timing are gameplay assumptions. The holders are not keyed: pose `table.pinholder.NN`
  to the shaft's angle. Take "TS1 made" from the arm's lift reaching `makes_switch_at_m`, never
  from collider overlap: the switch's trimesh holds the springs, whose upper hooks sit on the arm's
  spring bracket at rest. `table.switch_ts1` stays fixed to the frame; the arm is
  `table.ts1_actuator_arm`, a child of `table.assembly` (it does not ride the table).
- The arm has no action on `lower_to_set` or `lower_to_detect` and stays at its home height
  (`TS1_ARM_FOLLOW` = 0.0 in `table.py`, pivot extra `follow_down_m`; Kyle's decision of 2026-12-11,
  a gameplay_assumption): it is frame-mounted and meets the roller only as the table nears home. On
  the set stroke the roller rides under it until the holders are plumb and comes back to it on the
  way up; on the detect stroke the roller drops away with the table. Only 0.0 builds: a non-zero
  value would move the arm on the strokes, and the holders' swing timing (`swing_angle`) would have
  to follow from it.
- J1 causes for Track 3 (`data/repair_procedures/J1.json`): `foreign_object` is the jammed pose
  (shaft held, arm up, switch made: `jam_ts1` held at frame 11 to 26); `ts1_adjust` is the arm
  mis-set with the shafts normal (no action: offset the arm's Z within its travel, -0.020 to 0.009
  m; J1.json still targets `table.ts1_mechanism` for this cause, which `fault_effects.gd` and
  `sensor_model.gd` name; the step now gives the OSM p.5-39 target);
  `ts1_short` is the normal pose. After the repair the scene must send `switch_changed` with
  `{component_id: table.switch_ts1, closed: false}`, or J1 is derived again on the restart
  (`godot/tests/core/test_j1_end_to_end.gd`).
- The arm's two tension springs have no ID: they are static in `table.switch_ts1__mesh_01` at their
  home length, from fixed stub pins low on the switch plate up to the spring bracket on the arm's
  top, so they pull the arm down onto the roller (which end is fixed is a gameplay_assumption,
  Kyle's decision of 2026-12-11). While `jam_ts1` plays the bracket rises up to 9 mm above their
  upper ends. End points (lower end first) and lengths, 0.074 m at home and 0.083 m at the switch
  lift, are in the arm's pivot record (`spring_fixed_end`, `spring_ends`,
  `spring_length_home_jam_m`).
- Known fault: on the set stroke, holders, switch actuators and plates pass through pins standing
  on the deck from frame 47.4 to 66.0 (Open issues). Until it is fixed, exclude set pins from
  collision with them in that window.

Tower (`tower.py`):

- `tower.sprocket`, `tower.chain_gear` and `tower.cross_shaft` turn with the table stroke
  (1145.92 and 1637.02 degrees per metre of table travel, pivot extras), and `tower.oor_cam` rides
  the table tube. Their `__lower_to_set` and `__lower_to_detect` actions match the table's frames.
  The chain gear and cross shaft are rigid together.
- `tower.oor_lever`'s keys come from the cam and leaf outlines. Use lever deflection > 0 as the
  OOR switch state.
- TS-2 jam (J2): play `tower.ts2_lever__swing_on_jam` and `tower.sprocket__swing_on_jam` together (3
  degrees onto the TS-2 plunger). The TS1 jam (J1) is `jam_ts1`, under Table. `tower.ts2_spring` has
  no action: its pivot says `deform: stretch`, so scale it along its axis by (0.105 + 0.32 sin(lever
  angle)) / 0.105 or its hook leaves the lever by up to 17 mm.

Distributor (`distributor.py`):

- Each `distributor.pin_station.NN` is a static housing carrying `distributor.retaining_bow.NN`,
  `distributor.ejector_flap.NN` and `table.pin_release_lever.NN`. Bows on stations 2, 3, 4, 7, 8, 9
  and 10 turn about -Y, on 1, 5 and 6 about +Y.
- Verbs: `receive_pin` (bow and flap, 9 frames), `release_pin` (bow and flap, 37 frames) with
  `push_up` (release levers) on the same frames. Start `release_pin` at frame 5 if `receive_pin`
  has played.
- With a pin lying in its holder the bow must stop at `loaded_pin_contact_deg` (16.6 degrees):
  `release_pin` already does. The flap follows the bow by `driver_map` [[0,0],[8,17]].
- No waiting-pin pose exists in this layout, and the narrow flap cannot push a pin onto the bow:
  script the pin's moves from belts to station and from station to holder (Open issues).
- `distributor.middle_shaft` and `distributor.crossover_shaft.01` to `.04` (.01 left inner, .02
  left outer, .03 right inner, .04 right outer) have no actions: spin them from the belt scroll.
- The bows, flaps and levers collide as trimeshes: use them as kinematic or static shapes.

Ball return (`ball_return.py`):

- `ball_accelerator.box` is static; the accelerator frame hangs in it and six EJOT screws hold it
  through the kickback (PARTS p.4D/5D).
- `ball_return.ball_door_solenoid` is the locking bolt, on `ball_accelerator.assembly`: linear -Z,
  0 to 0.01 m. `ball_return.ball_door` turns 0 to 20 degrees about +Z into the accelerator (OSM
  p.1-9). The interlock (door held while the bolt is down) is logic, not physics.
- A rigid 217 mm ball cannot pass the door at 20 degrees: carry the ball on a path from the band,
  over the sill, onto the rods at x 0.904 (Open issues).

### Table stack-up

The pin holders, spotting tongs and pin detector plate used to sit at one height, so a holder going
plumb passed through the tong rings. The documents settle the order, bottom to top:

1. The table frame is a shallow tray: a floor with ten holes and a low wall, its sides tapering
   toward the front (PARTS p.3F item 30; OSM p.1-24 Figure 1-21). A plumb pin hangs through its hole.
2. The spotting tongs lie on the tray floor: two arms for each pin, both turning on the tong's one
   centre post (PARTS p.13F, p.15F), the hubs geared to a front and a centre toothed rack, a
   diagonal main gear rack on the right (OSM p.1-22 Figures 1-18 and 1-19; OSM p.1-24 Figure 1-21,
   p.1-26 Figure 1-23). The deck plate's wide edge and screws are on the pin side. Tongs 1, 4, 5 and
   6 face front, the others rear (OSM p.1-26).
3. Swing shaft supports stand at the tray's side edges and carry the four swing shafts (OSM p.5-27
   Figure 5-31; PARTS p.3F).
4. The pin holders lie over the shafts, head to the rear and base to the front, and go plumb by
   turning +90 degrees about the shaft (OSM p.1-18 Figure 1-14, p.1-22 Figure 1-19). One pin detector
   plate hangs under each holder; with a standing pin pushing it up at detecting height it is 3 to
   5 mm under the holder (OSM p.5-36; p.5-33 only says to check its clearance to the holders in
   front). Each holder has one switch, worked by its gripper and by its plate through the upper
   switch finger (OSM p.2-10 Figure 2-8; `push_by_plate` next to `lift_on_pin`).
5. The printed 140 mm +- 2 is measured from the top of the swing shaft supports to the bottom of the
   distributor frame (OSM p.5-27), and the printed 10 to 15 mm from the table bottom to the lane
   (OSM p.5-28).

What changed in the build:

- `Layout.table_frame_h` (table bottom to support tops) went from 0.46 to 0.255, a figure estimate
  (0.23 from OSM Figure 5-31 scaled by its 140 mm arrow, 0.27 to 0.28 from Figures 1-12 and 1-14
  scaled by the drawn pin). The old value made the frame a pin tall, which the tray does not need.
  The distributor frame bottom therefore moved from 1.04 to 0.835 (the OSM Safety p.8 side view
  scales to 0.86), and the shark, the pin stations and the distributor drive moved with it. The
  elevator top no longer follows the distributor: it is 1.50 (figure 1.49 to 1.54).
- `table.rack` is now the tray, the eight supports, swing shafts No.1 to 3, the table tubes and
  their ties. Holders, tongs, tong inserts, detector plates, the TS1 lever, the latch, the spring
  and the table harness were rebuilt to this arrangement in `tools/blender/pinsetter/table.py`.
  The TS1 actuator arm, once part of the static switch, is now `table.ts1_actuator_arm`.
- A plumb holder's base end stops above the tray wall, so it never reaches the tongs.
- The pin stations hang over the holders' new position (spot - 0.10 to spot + 0.28 m). Each carries
  its pin release lever, whose foot is 7 mm behind and 15 mm below the closed gripper's top with
  the table at home (OSM p.5-21 prints 7 +- 2 mm).

Not settled by the documents. The values used are constants in `table.py`, each marked:

- How far the pin axis is from the swing shaft: 0.02 to 0.03 m in the PARTS p.5F plan, 0.07 to
  0.11 m in the OSM side views. 0.07 is used.
- Where the shaft crosses the holder (0.53 to 0.71 of its length from the head end in the figures;
  0.56 is used).
- How each part is fastened: the saddle pads and bolt shanks that clamp a holder to its shaft, the
  1 mm seat of each shaft in its support notch and the pedestal under the pin holder shaft latch
  are gameplay assumptions, added so that nothing floats.
- `assets/pinsetter_layout_basis.json` was not regenerated: its figure-scaled heights for parts
  above the table (the stroke limiter and its solenoid) predate the 140 mm correction.
- How the pin sits along the holder: OSM Figure 1-15 draws a loaded pin's head flush with the
  holder's head end, Figure 1-14 draws the plumb pin's head about 0.2 pin below it.
- The height of the tongs relative to the tray wall top: no side view shows the tongs.
- The links and levers that turn swing shafts No.1 to 3 with No.4 are not modelled.

### Parts rebuilt from figures

Blockout parts were rebuilt where an official figure shows more than the blockout did. Each
object's note cites page and figure and marks every size as a figure estimate or a
`gameplay_assumption`.

- Guide beam (`tower.assembly`, `tower.py`): a channel with its web inboard and both flanges turned
  outboard, a cap, a cross web closing a head box, a boss for the sprocket shaft and a square
  bearing housing (PARTS p.40G/41G item 1 Guide Beam and item 12 Bearing Housing; OSM p.1-35 Figure
  1-32, p.2-14 Figure 2-12). The foot is a slotted plate with a guide block round the table tube.
  Which side the web is on is read from four drawings, not printed. The spacers to the motor rail
  and the foot plate's reach to the side frame post are assumptions: `frame.py` has no member where
  PARTS p.41G bolts the web. Now also modelled: the static second chain loop and lower chain gear,
  the turning chain gear (keyed, PARTS p.40G item 39) and cross shaft, the TS-2 lever on the
  sprocket shaft's journal, the spring bracket and adjustment screw, the OOR switch on a support
  on the front flange. Departures recorded in the notes: the sprocket sits over the tube's centre
  line where Figures 1-16 and 1-32 draw it at the beam's front top corner (`table.lowering_chain`
  would have to move with it); the OOR switch and leaf are turned from Figure 2-7's layout for
  lack of room (13 mm between the tube and the web); the cross shaft is lower than drawn because
  `table.motor` is on the drawn line. Not modelled: the roller guides on the table tubes, the
  counterweight. The left tower in `frame.py` is still two plain posts.
- Shark turn wedges (`shark.assembly`, `shark.py`): each wedge is a strip beside the round belts, a
  tall part with its peak at the rear and a lower rear prong with a V notch between them (OSM
  p.5-18 Figure 5-19, p.5-19 Figure 5-20, p.1-13 Figure 1-8; PARTS p.27J). The wedge is 0.245 m
  long, shorter than either figure reading (0.32 to 0.45 m), because the fin guide's assumed place
  leaves no more room. Known departures: the upper rear corner is 10 mm ahead of the elevator
  front, not the printed 135 mm from the elevator's rear plate (OSM p.5-19); the pin count switch
  rod tip is 33 mm above the peaks where Figure 5-19 draws it below their tops; the side rails
  stay at half width 0.17 m although the figures draw side plates close beside the belts.
- Distributor front section (`distributor.assembly`, `distributor.py`): the two inner lanes end at
  a middle shaft about a quarter of the shaft spacing behind the front shaft, and each crossover is
  two diagonal pulley pairs with their own belt pair between sheet walls that form a V in plan
  (OSM p.1-13 Figure 1-8; PARTS p.3J, p.11J; the 790 mm crossover belt is printed in OSM p.8-7
  Figure 8-4). Long distributor rails stand along the outside of the outer lanes (PARTS p.3J
  items 69, 70; the L.H. one is shorter, as drawn) with front rails and guide strips behind the
  front section. The middle shaft and the four crossover shafts are now their own components
  with pivot records (`distributor.middle_shaft`, `distributor.crossover_shaft.01` to `.04`).
  What drives them is `TODO(UNVERIFIED)`: OSM p.8-7 Figure 8-4 draws a 1.21 m belt whose senses
  conflict with Figure 1-8's arrows, and PARTS p.11J's spur gears cannot drive slanted shafts. Not
  modelled: that belt, any gear train to the crossover shafts, the turn plates and pin turn
  devices. The catalogue's Pulley Holders (PARTS p.2J items 15, 16) carry the idler gear and
  pulley under the front centre, not the crossover pulleys.
- Pin stations (`distributor.pin_station.NN`, `distributor.py`): a housing per station with the
  retaining bow on its square spindle, the ejector flap on its cross shaft and the pin release
  lever on its cross pin (OSM p.1-15 Figure 1-10; PARTS p.8J/9J). Stations 2, 3, 4, 8 and 9 are
  the printed left-hand style (OSM p.1-15, PARTS p.8J), mounted toward +X; 1, 5 and 6 are the
  right-hand style, mounted toward -X as its mirror (assumption); the hand of 7 and 10 is not
  printed. Station 4's reversed release lever is `TODO(UNVERIFIED)` and built like the others.
- Accelerator frame (`ball_accelerator.assembly`, `ball_return.py`): one centre beam above both
  drums carrying the Holder for Roll Lever, Motor Support Bracket, Front and Rear Brackets, the
  tension rod bracket and the locking mechanism bracket, over a tray-shaped bottom plate (PARTS
  p.8D/9D; OSM p.1-8 Figure 1-4, Figures 5-14 and 5-15). The motor's end bells and axle and
  the front yoke's levers were reshaped to fit. The frame hangs in `ball_accelerator.box` (PARTS
  p.4D/5D) by the Front Accelerator Mount Brackets with pins on the Front Supports and the Rear
  Bracket and Mount Bracket screwed to the walls; the Bottom Accelerator Plate is bolted to the
  box's front cross channel and pinned by the Rear Ball Rod Assembly Mount; the box is held by six
  EJOT screws through the kickback and stands on the pit floor. The locking bolt has a fork round
  the cross pin of a static plunger. Departures: the box is narrower and longer than drawn, its
  door opening larger, its +x wall closed; the protector plates are absent; the mounts sit 0.10 to
  0.16 m higher on the walls than drawn; the lock's toggle is replaced by the pin in a slotted
  fork; one locking unit where OSM p.5-12 Figure 5-13 draws two; a solid beam where PARTS p.9D
  draws a hollow section; the drums are about 6 drum diameters apart against 8 to 9 in Figure 1-4;
  the ball track is 4 mm to +x of `Layout.accel_x`; the sloped Accelerator Plate under the door
  (PARTS p.9D item 34) is absent.

One finding changes an earlier assumption and is not resolved: the front distributor shaft now
carries only the outer lanes, whose top runs travel rearward (OSM Figure 1-8 arrows), yet
`distributor.pulley`'s pivot and the distributor drive's scroll records take every pulley to turn
+X (top toward the front). The sense of the front shaft, the rear shaft and the drive belts is
`TODO(UNVERIFIED)`.

### Clash review (last run)

At rest, lane + pinsetter + environment: 198 intersecting pairs by owning component on 2026-12-11
(144 before the articulated parts; three are the GS-X mounts, see GS-X parts above). Nearly all are intended contacts: cables bundled in the trunk and entering their
switches, belts on pulleys, gears and hubs on shafts, the racks in their tower guides, parts on
their mounts.

Compared with the 144-pair list, by owning component (a mesh split off a node is not a new pair),
every added pair is an intended contact:

- `ball_accelerator.box` x `lane.pit`: the six EJOT screws through the kickback, and the box
  standing on the pit floor.
  `ball_return.transition_track` x `lane.pit`: its stands on the pit floor.
- `distributor.assembly` and `distributor.guide_tab` x `distributor.pin_station.01` to `.10`: the
  housings on their bars and tabs. One `distributor.pin_station` node used to hold all ten as the
  assembly's child, so the check skipped it.
- `distributor.belt` x `distributor.middle_shaft` and x `distributor.crossover_shaft.01` to `.04`:
  belts on their pulleys (the shafts used to be part of the assembly's mesh).
- `elevator.chain` x `elevator.shovel.01` to `.14`: the chain's long shovel pins inside the chain
  strips (OSM p.8-17).
- `pinsetter.assembly` x `sweep.switch_g`: the attenuator holder's tab on the middle rail.
- `table.rack` x `table.spotting_tongs`: the racks, pinions and tong gears lying on the tray floor;
  `table.spotting_tongs` x `table.tong_drive_gears`: the drive gear meshing the main rack.
- `table.ts1_actuator_arm` x `table.ts1_mechanism`: the roller under the TS1 arm's foot at home
  (OSM p.5-39), tangent (0 to 0.19 mm off on the 32-sided roller); `table.ts1_actuator_arm` x
  `table.switch_ts1__mesh_01`: the two springs' upper hooks, which end on the axis of the arm's
  spring bracket rod (3 mm inside it). These replace `table.switch_ts1__mesh_01` x `table.ts1_mechanism`, from when
  the arm was part of the switch.
- `tower.chain_gear` x `tower.cross_shaft`: the gear's key; `tower.ts2_lever` x
  `tower.ts2_spring`: the spring's hook.
- `wiring.switch_ts1` x `wiring.sweep_motor`, `wiring.trouble_light_cable` and
  `wiring.table_motor`: the TS1 cable now runs in the trunk bundle (it was a pigtail on the moving
  lever), the same kind of contact as the other bundled cables.

Removed: `ball_accelerator.assembly` x `ball_return.ball_door_solenoid` (the locking bolt is now
the frame's child) and x `pinsetter.assembly` (the assumed strap is gone); `distributor.guide_tab`
x `distributor.pin_station` (now one pair per station); `sweep.arms` x `sweep.wagon` and
`sweep.motor` x `sweep.switch_sm` (fixed in `sweep.py`); `tower.assembly` x `wiring.switch_oor`
(the OOR cable now leaves the beam's channel through its open side instead of rising through the
cap).

In motion, every frame of every action group was played against the lane with `--play`: the 13
groups of the last review and seven for the new verbs (detection with `lift_on_pin` and
`push_by_plate`, `close`, `release_pin` with `push_up`, `receive_pin`, `swing_on_jam`, and
`raise_waiting` with each table stroke), and since then `jam_ts1`.

- The three pairs the last review left are gone: the ten `table.pin_detector_plate` x
  `table.pinholder.NN` pairs in the setting pose, `sweep.board` x `sweep.release` (lower_guard,
  raise_waiting, the setting pose and the sweep group), and both `ball_return.ball_door__open_close`
  pairs.
- None of those seven new groups has a pair that does not intersect at rest.
- Apart from `jam_ts1` (next item), only one group has pairs that appear in motion: `--play
  sweep_once lower_guard` shows `sweep.attenuator` x `sweep.board` (frame 3) and `sweep.board` x
  `sweep.release_tipper` (frame 5). That run starts the sweep and the board's drop on the same
  frame, which the machine never does (OSM p.1-29: the sweep runs once the board is down). `--hold
  lower_guard --play sweep_once` shows none.
- `--play jam_ts1`: `table.switch_ts1` x `table.ts1_actuator_arm` from frame 11 to 26, the stem
  top on the plunger's underside (0.47 micrometres, the key's rounding); and
  `table.switch_ts1__mesh_01` x `table.ts1_actuator_arm` grows as the arm's pin rises up to 9 mm
  along the static springs' lower ends (the springs have no ID and no action).
- Contacts that grow in motion but are expected: the sweep's pivot tube in its bearing rings, the
  static lift chain on the turning table shaft and the cluster cam on switch A's actuator. The
  growth the set stroke used to show on the TS1 pair was not the roller (it stays within 0.14 mm
  of the foot) but the roller lever's rod sinking about 1.7 mm into the foot's front edge around
  frames 3 to 6 and 71 to 74. The arm's foot now starts flush with its stem, 6 mm further back,
  and the rod passes 1.2 mm under it; `--play lower_to_set ...` shows no TS1 pair.

Checked outside `clash_check.py`, by the module builds' own scripts: one elevator shovel swept
round the whole loop at 2 mm steps (only the chain pins inside the chain strips overlap; the
closest shovels are 21.5 mm apart; the EC switch leaf is touched without overlap); the tong arms
and their mirrors swept 0 to 20 degrees (only the hubs on their posts); pins (`pin.glb`) lying in
the holders under the bows (first overlap at 17.4 degrees, the bow stops at 16.6) and standing on
the deck during both table strokes (the set-stroke fault in Open issues).

Not covered: the actions are played in groups, not as one timed machine cycle; loops, the lift
chain and the pigtails do not move; `clash_check.py` moves only the owner arm of a mirrored pair.
At rest, `lane.gutter_adapter_block` overlaps the gutters (it belongs on the sweep board), the AS
and SM switch cables cross frame members, and `controls.rear_control_box` touches the elevator
frame. Pairs between a component and its registry parent or child are skipped by the check.

## Open issues for Kyle

Four things in the assets are interim workarounds that wait on the decisions below. Track 3 should
treat them as such, not as settled design:

- The TS1 actuator arm stays at its home height on both table strokes (`TS1_ARM_FOLLOW` = 0.0, Kyle's
  decision); the real arm may follow the roller down by up to 20 mm, depending on a stop the
  documents do not show (item 9).
- `raise_waiting` frames 21 to 25 (the release relatching) are a stand-in: the documented linkage
  (pivot link, swing lever) has no IDs.
- Four transfers cannot be done by rigid bodies in this layout and must be carried on a path in
  Godot: band to shovel (item 4), the belts to a pin station (item 2), station to holder (item 2),
  and the ball past the door (item 3).
- The set stroke passes through standing pins (item 1).

### Decisions the documents do not settle

Each of these needs a change outside the module that found it (a layout value, another asset or
another module), or a choice between documented readings. Track 2 has not made them.

1. Set pins (table). With `pin.glb` on the ten spots, the returning holders, switch actuators and
   detector plates pass through the standing pins during `lower_to_set` (whole frames 48 to 66;
   the table module's finer sampling starts at 47.4). The model before the articulated parts had
   the same fault, measured the same way on its own actions: holders in frames 48 to 60 (up to
   2960 face pairs over the ten pins), detector plates 46 to 61, release levers 48 to 52, switch
   actuators 49 to 51. Now: holders 48 to 62 (up to 2440), detector plates 63 to 66 (up to 920),
   switch actuators 49 to 52, release levers none. With the figure-sized roller lever (a rise of
   0.341 m, OSM Figures 1-18 and 1-19) the return needs about 0.58 m of table travel; the stroke
   is 0.4275 m. Either raise the table's home
   height in `layout.py` from 0.44 to about 0.59 m (outside the 0.40 to 0.50 figure estimate, and
   the distributor rises with it), or use a lever with a rise of about 0.19 m or less (against the
   figures). The plumb part (frames 47.4 to 52.0) also needs the gripper jaws moved 2 mm outward
   and the switch actuators given a motion.
2. Pin stations (distributor). No pose exists for a pin waiting on a bow: it would pass through
   the full-width station bars, the housings and the pin slider, and on some stations the belts'
   return runs and the rear shaft pulleys. The options are to move the four lanes so the stations
   hang beside them (OSM Figure 1-8, the PARTS p.3J inset) with end supports between lanes, to
   raise the distributor so the station underside is about 65 mm above the closed gripper (33 mm
   now, OSM Figure 5-24 estimate), and to settle `table.py`'s pin axis offset (0.07 m used; 0.02 to
   0.03 m in the PARTS p.5F plan).
3. Ball door (ball return). A rigid 217 mm ball cannot pass the 0.30 m door opened 20 degrees: it
   stops about 72 mm short of the track, with 222.8 mm between the kickback faces. Widen the
   channel by about 75 mm (capping width, kickback pair and `Layout.accel_x` together), make the
   door the size OSM Figure 5-12 draws (about the ball's height), or keep carrying the ball on a
   path.
4. Band to shovel (elevator). No tray passes below a pin lying on the transport band (the lowest
   is 14.9 mm above it). End the band ahead of the lifting run (`band_y1`, leaving room for the
   curved lower pan guide, PARTS p.8A item 25) or lower the chain loop.
5. Pin count switch (`shark.py`). Its body and mount arm stand where a pin rolls from the tipped
   tray to the turn wedges. Raise them and lengthen the actuator rod (Figure 1-9 draws the switch
   high, with a long actuator).
6. Sweep release. The release's body and chain should hang behind the wagon leg from a pivot
   bearing at the table shaft (OSM Figures 1-24, 1-27, 1-28, 2-17), and the cranks should point
   forward at home (Figure 1-26). The sweep arms at home, the distributor's front hanger and
   `table.py`'s lateral table shaft leave no room for either.
7. Tower lift chain. Figures 1-16 and 1-32 put the sprocket at the beam's front top corner with the
   chain's rear run dropping into the table tube. That needs `table.lowering_chain` and `tower.py`
   moved together and one chain plane in `layout.py`. Figure 2-7's OOR layout needs about 50 mm
   between the tube and the beam's web (13 mm now).
8. TS-2 spring. A spring hooked on a swinging lever stretches, but the contract requires unit
   scale, so the spring has no action (its pivot says `deform: stretch`). Allowing an animated
   stretch along one axis would let Track 2 bake it.
9. TS1 actuator arm (`table.py`). Read from the figures, not printed:
   - Motion: a straight slide along +Z. OSM p.5-39 Figure 5-45 (the same drawing as p.2-13
     Figure 2-11) draws a straight stem standing on the roller and running up between the two
     springs, parallel to them, with the 20 mm callout at its top, and PARTS p.7F/p.6F list no
     pivot part for item 39. The earlier proposal said rotary; nothing printed supports a hinge.
   - Spring direction (Kyle's decision, 2026-12-11; gameplay_assumption). The springs run from fixed
     stub pins low on the plate up to the spring bracket on the arm's top (catalog item 42, "Table
     Jam Switch Actuator Spring Bracket"), so they stretch (0.074 to 0.083 m) as the roller lifts
     the arm and pull it back down onto the roller, matching "overpowers a spring tensioned actuator
     arm" (OSM p.2-13) and "forces the roller down" (OSM p.1-23). No page prints which end is fixed;
     the adjustment bolt leaders in Figure 5-45 point at the upper bracket, which could mean it is
     fixed to the plate instead. Figure 5-45 also draws the roller in a fork at the arm's lower end,
     while p.2-13 and the catalog put it on the rear swing shaft; the model follows p.2-13.
   - The 20 mm. At home the arm "should push upward approximately 20 mm, and be located squarely on
     the table roller" (OSM p.5-39, a target setting with no steps). The model keeps the arm at that
     height on both strokes (`TS1_ARM_FOLLOW` = 0.0, Kyle's decision). Letting it follow the roller
     down needs the arm's stop (not printed) and changes the swing timing (`swing_angle`) with it.
   - Switch made: the stem top meets the switch plunger at a 3 degree shaft angle (9.03 mm of lift).
     The switch is drawn on the plate's outboard face beside the arm's top with a plunger through
     the plate; Figure 5-45 draws it on the arm's face. Travel, contact point and plunger are
     gameplay assumptions.
   - Series. `MACHINE_SERIES` (`pinsetter/common.py`) is GS-X (Kyle's decision, 2026-12-11, to be
     confirmed on the model plate). The parts catalog lists the TS1 switch, arm, switch plate,
     spring bracket and springs only on the GS-10 - GS-98 swing shaft pages (6F/7F, an inset marked
     "FOR UNITS SO EQUIPPED"); the GS-X/CPO swing shaft pages (8F/9F) and the rest of the catalog
     list none of them. The GS-X/CPO pages do list the same Roller (item 15, on lever 24 "Lever
     (7-10 pin)" of shaft assembly 4). So for GS-X the arm and switch are cited to the service
     manual, which draws them with no series restriction; whether a GS-X carries them is what the
     model plate check has to settle. The swing shafts themselves are not yet reshaped to the
     GS-X/CPO drawing (square tubes, plastic levers, link assemblies); that is separate work.

### Registry and contract

Track 2 kept the registry as it is, apart from the `table.ts1_actuator_arm` entry Kyle approved
(an 11-line insertion after `table.switch_ts1`). Where the official documents disagree with
`data/components/components.json`, the build follows the registry and says so in the object's note:

- Parents that are not what carries the part: `lane.gutter_adapter_block` (bolted to the sweep board
  ends, OSM p.5-47), `tower.oor_cam` (on the moving right-hand table tube), `switch_cluster.cam` and
  `magnetic_activator` (clamped to `table.shaft`; the magnet is on the cam), `table.switch_a` (in the
  switch cluster), `table.tong_clutch` / `tong_solenoid` (left side frame), `shark.pin_count_switch`
  (on top of the elevator, OSM p.2-15), `controls.mechanic_stop_switch` (on the rear control box),
  `tower.ts2_spring`, and `wiring.ball_door_cable`: its parent is the ball door, but the solenoid it
  feeds is now on the accelerator frame, so the cable is a pigtail on the door that does not reach
  the coil.
- `movable` flags: `table.rack` (rides the table), `shark.pin_guide` (it is the part that flips) and
  `ball_accelerator.motor` (the turning rear drum) are `false`; `shark.assembly` and
  `elevator.assembly` are `true` although their frames are fixed (the elevator's pivot now carries
  nothing: the chain and the shovels move). Every operated switch, button and key on the Nexgen box
  and rear box is `false`, so none can show a toggled position.
- Single IDs for parts there are several of: `distributor.pin_slider` (ten),
  `distributor.overflow_chute` (two), `table.tong_insert` (one static part, but the inserts ride
  the ten tong arms), Nexgen SET/RESET/RUN-STOP (one per lane).
- No IDs for parts the faults or the mechanism need: the TS1 actuator arm's two tension springs
  (static, at home length, in `table.switch_ts1__mesh_01`), the spotting tongs' connecting links
  (static, drawn for open tongs), the sweep release's pivot link, pivot bearing and swing lever and
  the tipper's spring (so `raise_waiting` frames 21 to 25 are a stand-in), the attenuator's shock
  absorber and holder, the tower's second chain, lower chain gear and lift-chain counterweight, the
  ball door button and lever, the lock's plunger and toggle links, and the ball door protector
  plates.
- New IDs without `doc_refs`, so their notes cite the OSM and parts catalog directly: the sweep
  drive shaft, cranks, pusher rods and release tipper, the tower sprocket, TS-2 lever, chain gear,
  cross shaft and OOR lever, the distributor's pin stations, retaining bows, ejector flaps, middle
  shaft and crossover shafts, `elevator.chain` and `table.ts1_actuator_arm` (status
  TODO(UNVERIFIED), its citations in `notes`). They need the OSM and the parts catalog
  registered as documents first (Track 1).
- `docs/ASSET_CONTRACT.md` section 3 says each `__mirror` arm turns on its own hinge; the two arms
  of a spotting tong share the tong's centre post (PARTS p.13F, p.15F). The pivot extras Track 3
  needs (`driven_by`, `path`, `loaded_pin_contact_deg`, `deform` and the rest) are not in the
  contract.
- `table.pin_detect_switch` and `table.pinholder_switch.NN` are the same switch: each holder has one
  switch, worked by its gripper and by its detector plate (OSM p.2-10 Figure 2-8). It is built as an
  alias. `distributor.guide_tab` is not found in the OSM or the parts catalog.
- Mechanism gaps the blockout shows: the shark drive gear does not mesh with the rear distributor
  shaft gear; the transport band's rear roller (`band_y1`, H + 1.95) sits under the elevator
  footprint (item 4 above), and whether this lane has a standard or short pit is not decided (the
  elevator uses the short-pit chain, `pinsetter.elevator_chain_loop_length` is the standard one and
  is unused). The transport band drive assembly sits on the side frame's base rail at z 0.60, which
  leaves its round belt about 0.25 m shorter than the printed 1.54 m (OSM p.5-7). Where the belt
  reverses direction between the rear shaft and the band roller is `TODO(UNVERIFIED)`.
- `sweep.shaft`: the OSM uses "sweep shaft" for the pendulum (Fig 1-25 item 2), but p.1-29 also
  calls the motor-driven crank shaft the sweep shaft. The registry's pendulum reading is kept, and
  the crank shaft is `sweep.drive_shaft`.
- Contract gaps filled by `asset_manifest.json`: props outside the registry, the collidable list,
  and which GLB each component lives in. Godot puts extras under the metadata key `"extras"` and
  renames `.` to `_` in node and animation names (contract section 3 left both unverified).
- Only the GS troubleshooting manual is in `data/documentation`. The OSM, parts catalog and
  pre-installation manual that Track 2 cites are public Brunswick downloads that Track 1 may want
  to add the same way.

### Contract proposals (not applied)

The proposals of the last review are built. Applied on Kyle's instruction (2026-12-11), outside
Track 2: the OSM and the parts catalog are registered documents (`other_documents` in
`error_codes.json`, listed in `data/documentation/SOURCES.md`), `table.ts1_actuator_arm` is
documented (OSM p.5-39, 2-13), `table.switch_ts1`'s notes name the arm, and J1 carries the TS1
location, response, arm check, cable and the p.7-7 and p.5-40 items. The rest below would need new
component IDs or changed fields
in `data/components/components.json` (or `docs/ASSET_CONTRACT.md`), so Track 2 has not made them.
Motions cite the page that documents them; every angle or stroke not printed would be a
`gameplay_assumption`.

| ID or field | Parent | Why |
|---|---|---|
| `wiring.ball_door_cable` (parent changed) | `ball_accelerator.assembly` | a fixed cable from the solenoid coil, which is on the accelerator frame (OSM p.5-12 Figure 5-13) |
| `table.ts1_spring` (or `.01`, `.02`) | `table.switch_ts1` | the arm's two tension springs (PARTS p.7F item 33, OSM p.5-39 Figure 5-45); needs a stretch like `tower.ts2_spring` (end points and lengths in `table.ts1_actuator_arm`'s pivot record) |
| `table.tong_insert.01` to `.10` | its `table.spotting_tong.NN` | the inserts ride the arms |
| spotting tong connecting links | the tong group | follow the arms when the tongs close |
| `sweep.pivot_link`, `sweep.pivot_bearing`, `sweep.swing_lever` | `sweep.assembly` | position the tipper during the table's clockwise run (OSM p.1-30 Figure 1-27 items 1, 2; Figure 1-24 items 4, 5); replaces the stand-in |
| tipper spring | `sweep.release_tipper` | PARTS p.6E item 26 |
| attenuator shock absorber, attenuator holder | `sweep.assembly` | OSM p.1-27 Figure 1-24 item 1; p.5-42 Figure 5-50 (the holder is now an extra mesh of `sweep.switch_g`) |
| `sweep.pickup_chain` | (representation) | a chain rig with two ends, or upper and lower parts, so it can follow the release |
| second chain, lower chain gear, lift-chain counterweight | `tower.assembly` / `table.assembly` | PARTS p.41G item 34, p.25F item 17, p.40G item 14 |
| `tower.oor_cam` (parent changed) | `table.assembly` | it is clamped to the table tube |
| `distributor.pin_slider.01` to `.10` | its station | one slider per station (OSM p.7-9) |
| ball door button and lever | `ball_return.ball_door` | OSM p.1-9 Figure 1-5 items 4, 5 |
| lock plunger and toggle links | `ball_accelerator.assembly` | OSM p.1-9 Figure 1-5, to animate the lock's linkage |
| ball door protector plates | `lane.pit` or the box | PARTS p.4D items 2, 3, on the kickback's pit face where the screw heads now sit bare |
| `elevator.assembly` `movable` | | `false`: its pivot carries nothing now |
| ASSET_CONTRACT section 1 | | allow an animated stretch along one local axis for a part whose pivot says `deform: stretch` (`tower.ts2_spring`) |
| ASSET_CONTRACT section 3 | | a `__mirror`'s origin may coincide with its owner's; list the pivot extras |

## Manual modelling still needed

The assets are blockouts with real hierarchy, pivots and documented motion. Done since the last
review: one node per elevator shovel on a recorded path; the sweep drive shaft, cranks, pusher rods,
release lift and tipper and attenuator; the tower sprocket, TS-2 lever, OOR lever, chain gear and
cross shaft; the pin station bows, flaps and release levers; one detector plate and switch finger
per holder; the tong arms; the accelerator box; the floor under the ball return. A modeller should
still:

- model what has no registry ID (Contract proposals, above): the TS1 springs, the sweep pivot
  link and swing lever, the tong connecting links, the lock's toggle, the counterweight.
  `table.stroke_limiter_solenoid` hangs in space at its figure-scaled place: its mount and the rod
  to the limiter plate (OSM Figure 1-17) are not modelled. Without IDs: the shark fin linkage and
  return spring, the links between the swing shafts;
- replace the solid belt and chain loops with linked geometry where a close view needs it (the
  scroll materials carry a pattern only), including the table drive's roller chain (PARTS p.28G
  lists a 77 link chain) and the lift chain, which is static and does not wrap the sprocket;
- add detail still at blockout level: pin holder internals, switch cluster drive gears, the Nexgen
  box internals and a removable front cover, the connector function captions, the guards at the
  Nexgen toggles (PARTS p.13M item 7) and the guard plates either side of the rear control box's
  controls (OSM Figure 1-7), the left guide tower (PARTS p.25F item 26, OSM p.1-21 Figure 1-17),
  and what the rebuilt parts leave out (listed under Parts rebuilt from figures);
- check the figure estimates in `pinsetter_layout_basis.json` against a real machine. The largest
  deliberate departures from the figures are noted in `layout.py`: the sweep travel is longer so the
  board reaches the pit edge, the accelerator's front drum sits behind the capping, the Nexgen box
  is at the scout height clear of the raised sweep board, the cushion and ball door sit 0.07 m ahead
  of the figure so the cushion can swing back clear of the elevator, and the elevator uses the
  short-pit chain length. The table numbers listed under Table stack-up as not settled need a real
  machine or a dimensioned drawing;
- move the printed values the modules hold as constants into `dimensions.json`: the 22 +- 2 mm
  shovel to turn wedge (OSM p.5-16), the 3556 mm short-pit chain (PARTS p.8A item 33), the 85 mm
  attenuator stop gap (OSM p.5-42), the 7 +- 2 mm release lever to gripper gap (OSM p.5-21) and the
  790 mm crossover belt (OSM p.8-7).
