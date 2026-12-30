# Milestone 2: industrial visual redesign

Date: 2026-12-23. Machine: Apple M5 Pro (18 CPU and 20 GPU cores), 48 GB, macOS, Godot 4.7.2, Forward+ on Metal.

![Before and after](images/m02_before_after.jpg)

## The look

The old hall was navy, teal and neon. The new one is a working centre with a front and a back, and each side has its own paint.

| Side | Paint | Why |
|---|---|---|
| Bowlers | Bone masonry over an oxblood band | Warm, and the red is the pinsetter's own colour |
| Mechanics | Buff masonry over eye-rest green | The green that old machine shops used so that eyes could rest from steel |
| Structure | Charcoal, with bone lettering | Keeps the lanes and the machines the brightest things in view |
| Hazards | Yellow, and nothing else is yellow | A colour that always means the same thing |

What makes it this hall and no other comes from bowling itself:

- **The wall is a ruler.** Stencilled numerals every ten feet count the distance from the foul line, measured in the scene.
- **The masking units carry two small red lamps each, in the bottom right corner.** The left one is lit for the first throw, both for the second, only the right one while a mechanic has the lane, and none when the lane is off. Kyle asked for them on 24 December in place of the painted racks of ten pins that hung there before ([picture](images/ball_lights.jpg)).
- **The carpet** repeats the ten-pin triangle, and the settee backs carry the lane numbers.
- **The typeface was drawn for the game.** "Back End" is built like engraved machine plates, in a regular, a bold and a stencil cut. Nothing was downloaded.

All of it is art direction (`gameplay_assumption`). The notices are ordinary workshop wording and quote no Brunswick document.

## What changed

| Brief item | Result |
|---|---|
| Lane surfaces | 39 boards with staggered joints under a clear coat that mirrors the lights and the pins at flat angles. The approach is duller, as it is scuffed by shoes |
| Pinsetter machinery, metal, cabinets, conveyor belts, rubber | 27 finishes in [surface_library.gd](../../godot/scripts/game/surface_library.gd), given to the model's surfaces by material name |
| Flooring, walls, ceilings | Sealed concrete, painted block, corrugated steel, acoustic roof deck, carpet |
| Catwalk, ladders | Diamond plate treads, galvanised rails. Dimensions, openings and removable ladders unchanged |
| Labels, warning signs | 30 pictures: stencilled paint, engraved plates and workshop notices |
| Background infrastructure | Supply duct, sprinkler main, cable tray, roof purlins, emergency fittings |
| Wear | Paint chips, grease, dust and scratches. Cosmetic only: nothing reads or drives a component's state. The red sweep has none of it: Kyle asked on 24 December for smooth, clean paint there |

**PBR.** The pinsetter model has no texture coordinates, so its surfaces are mapped in the part's own space from two sides, with albedo, normal, ambient occlusion, roughness and metallic maps. One scale in metres holds everywhere, so the grain on a bracket matches the grain on a frame. The tiles are drawn by [make_textures.py](../../godot/tools/make_textures.py) and take 15 MB.

**Meshes and colliders stay apart.** New meshes and decals have no collider. No existing collider, joint, mass or area was edited.

## Physics comparison

The certified copy of milestones 2 and 3 was run through the seeded 75 s scenario and compared bit for bit.

| Check | Result |
|---|---|
| Trace, original loading order, against `trace.json` | **IDENTICAL**: 2,033 bodies, 8 joints, 993 moving bodies, 261 events, 10 cycle edges, 4 controller logs |
| Trace, new loading order, against `trace_waiting_rack.json` | **IDENTICAL**: 271 events |
| Physics work over 60 s, in processor instructions | 634.5 billion before, 635.5 billion after: **+0.14%** (target below 2%) |

Instructions are used here because other programs on the Mac change the time a tick takes, but not the work in it.

## Completion report

1. **Implemented.** The items in the table above, for the hall, the lounge, the machine room, all four pinsetters and both accelerators.
2. **Files.** New in `godot/`: `shaders/industrial.gdshader` and its variants, `scripts/game/surface_library.gd`, `scripts/game/center_fitout.gd`, `materials/textures/`, `materials/signs/`, `fonts/BackEnd-*.ttf`, `tools/make_textures.py`, `make_signs.py`, `make_typeface.py`. Restyled: `center_building.gd`, `center_finishes.gd`, `pinsetter_view.gd`, `bowling_lane.gd`, `bowling_center.gd`, `return_track.gd`, `machine_pair_assembly.gd`, `rear_ladder.gd`, `service_catwalk.gd`, `maintenance_passage.gd`, `spare_shelf.gd`, `lane_pair_view.gd`, `first_person_hands.gd` and the lane, masking and tread shaders. Colours only: `elevator_pan.gd`, `distributor_lane.gd`, `overflow_return.gd`, `belt_hardware.gd`, `elevator_guides.gd`, `holder_jaws.gd`, `elevator_links.gd`.
3. **Why this way.** Mapping in the part's own space leaves the models untouched, and with them the contract between Blender and the game. Drawing the textures and the typeface in code keeps their origin clear and needs no download.
4. **Performance.** Reported with the lighting in [milestone 3](M03_LIGHTING_AND_PRESETS.md), because the two share every frame.
5. **Tests.** 1,112 game tests in 144 scripts: 1,016 pass, 8 pass only when run alone, 88 fail. All 88 also fail on the untouched code, and no test is worse than before. *(Added on 24 December: that counts a test as unchanged when it passes at the second try, alone. Four tests passed at the first try before the project and need the second one now. With the original loading order they pass at the first try, so the waiting rack causes that and not the redesign, see [ADR 0007](../adr/0007-the-next-rack-waits-above-the-table.md). Five went the other way, and why was not examined.)*
6. **Physics preserved.** Bit-identical in both loading orders, as shown above.
7. **Limits.** The pinsetter keeps its modelled level of detail, so very close views show flat bolt heads. The wear is the same on machines 01 to 04 apart from its position.
8. **Unrelated issues.** None beyond the seven in the [milestone 1 report](M01_INSPECTION_AND_BASELINE.md).
9. **Next.** Milestone 3, lighting and presets.

The recordings, the test log and the full-size pictures are not part of the repository.
