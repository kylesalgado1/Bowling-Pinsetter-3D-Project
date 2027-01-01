# GS-Series pinsetter simulator

The simulated installation is a GS-X with Nexgen, the 4.95.21+ option set and selected Advanced (CE) safety controls. Its mechanical reference is the base/fixed guarding manual. The installation combines features from several editions. No measurements were taken on a specific installed machine and no controller firmware was run. This is a game engineering reference. Use the applicable Brunswick procedures and site rules for work on actual equipment.

**Related references** • [All 47 codes, switch edges, cause examples and restart signatures](GS_NEXGEN_DIAGNOSTICS.md) • [Mechanical drawing register and geometry checks](GS_ASSET_NOTES.md) • [Maintenance controls and fit](../godot/MAINTENANCE.md) • [Part-by-part dimensions and motion sources](../assets/DIMENSIONS.md)

![The two pairs from the mechanic aisle, with two central ladders and four elevators](images/gs-rear.jpg)

The view from behind reverses the numbering. The drawings below face downlane from the approach, using Brunswick's left and right convention on p. 1-4. They are original diagrams of the implemented relationships. For exploded views, follow the figure and page references in the source register.

## Source register

Checked on 2026-12-12. Both supplied manuals and the [Brunswick document library](https://brunswickbowling.com/bowling-centers/service-and-support/document-library) responded successfully. The two downloads matched the existing project copies. The [local inventory](../data/documentation/SOURCES.md) gives SHA-256 checksums and printed-to-PDF page mapping. Manufacturer PDFs stay out of Git. Use printed page numbers unless specified.

| Brunswick publication | Drawings and decisions |
|---|---|
| [Operations & Service Manual, GS-Series with Base/Fixed Guarding, 47-902735-000, January 2018](https://brunswickbowling.com/uploads/document-library/Service-Manuals/Pinsetters/GS/Service-Manuals_GS-Service-Manual-Full-47-902735-000-Rev-1-10-18.pdf) | Safety pp. 8 and 10 show working areas. Section 1 pp. 1-4 to 1-15 show handed pits, ball doors, return, elevator and distributor. Pp. 1-17, 1-27 to 1-29 and 1-33 to 1-35 locate the setting table, sweep, drive bank, cam cluster and tower. |
| Same manual, December 2017 revisions of sections 2–4 | Pp. 2-4 to 2-15 and 2-19 locate contacts, rear controls and door lock. P. 3-36 Fig. 3-16 (PDF 122) shows both harnesses terminating at one Nexgen. Pp. 3-40 and 3-44 (PDF 126, 130) include the electrical drawings and right function cable 47-142730-000 Rev C with SM, G, cams, door and AS signals. Pp. 4-10, 4-12, 4-16, 4-20 and 4-22 show the strike, standing pins, out-of-range, single and double detection charts. |
| [Troubleshooting, 47-902739-000, standalone Section 6](https://brunswickbowling.nyc3.cdn.digitaloceanspaces.com/production/document-library/Service-Manuals/Pinsetters/GS/BB_Service_Service-Manuals_GS-Service-Manual-Troubleshooting_47-902739-000.pdf) | No printed revision found. Tables 6-1 and 6-2 on 6-5 and 6-6, cause descriptions 6-8 through 6-12, additional fault isolation 6-14 onward. Cross-checked against the complete manual and the CE guide. |
| [Pre-Installation Manual, 10-095400-041, May 2018](https://brunswickbowling.com/uploads/document-library/Installation-Documents/Pre-Installation-Manuals/Pinsetters/Service-Preinstallation-Manual_GS-Pinsetter_10-095400-041-Rev-5-8-2018.pdf) | The installation plan on p. 25 gives the ball-return spacing for its specified return width. Pp. 26 and 29 place the electrical drops, safety controller and lane datum. Download SHA-256 `753657cdce7b560fce798eac2d5843d2bc5eb8e397250a422e97bf995723600c`. |
| [GS-Series Pinsetter Service Parts Catalog, 47-902712-000, April 2021](https://brunswickbowling.com/uploads/document-library/Catalogs/Pinsetter-Service-Parts/GS-Pinsetter-Parts_47-902712-000-Rev-04-23-21.pdf) | Exploded drawings 8A–9A for elevator chain, 2D–5D and 9D–11D for casing, ladder and doors, 10G–11G for drive geometry, 4N–5N for rear guard and 50N–51N (PDF 326–327) for walkway sections. Individual sheet dates vary. |
| [GS-X with Advanced (CE) Guarding Operation Manual, 47-902005-GBR, August 2019](https://brunswickbowling.com/uploads/document-library/Operation-Manuals-User-Guides/Pinsetters/GS/47-902005-GBR-GS-Operators-Guide-Complete-8-13-19.pdf) | Pp. 12, 15–17 and 28–40 cover pair safety control, work positions and service examples. P. 46 gives the revision-specific error display table. |

## Mechanical layout

```text
                            Rear mechanic aisle
      Elevator 01       ladder        Elevator 02    |  03/04 repeat
      Pit + cushion     01 / 02       Pit + cushion  |  to the right
       band to rear  ↘           ↙   band to rear    |
         right door → accelerator ← left door        |  no shared
                     locked gates                    |  channel at
      Distributor 01   ║ tread ║    Distributor 02   |  02 / 03
      Table / deck     ║ above ║    Table / deck     |
      Sweep wagon      ║ track ║    Sweep wagon      |
       Pair Nexgen ←── two lane harnesses            |
   ══════════════════ front catwalk ═════════════════╪══════════════
                     open descent slot
      Mask 01          ↓ return      Mask 02
       x 0.000         x 0.930       x 1.860           x 3.520 / 5.380
                            Approach
```

![Overhead view across one shared accelerator, with matching drive orientation and opposing entries](images/gs-above.jpg)

```text
 Side view, one machine                         rear
     front      drive frame, cam and shaft        ┌─ turn wedges
       │         distributor ← shark switch ←─────┤
       │              ↓ stations                  │ shovels ↑
       │         setting table ⇅                  │         │
     sweep →       tongs / pins   →  cushion      │ elevator│
 lane ────────────────────────┐     pit band ─────┘         │
 return track ← belt and drum ← side door at pit depth
```

The ball and pins take separate paths at the cushion. Deadwood travels rearward on the band. The elevator feeds the shark and distributor above the table. The table lifts standing pins clear of the sweep or sets a fresh pattern from the holders. A ball moves inboard through its lane's door, turns onto the rods and is driven toward the approach. The door on the other side is locked while that channel is occupied.

| Responsibility | Owner |
|---|---|
| Pair datums and handed parts | [MachinePairAssembly](../godot/scripts/game/machine_pair_assembly.gd) and [CenterBuilding](../godot/scripts/game/center_building.gd). Keep a single odd-side carrier for the pair hardware and its animation paths. Preserve the even lock, turn the rear control box toward the return and reflect the opening, cushion, bracket and door. The band drive and both banks of distributor, sweep and table motors stay on the documented side. |
| Individual machines | [LaneController](../godot/scripts/game/lane_controller.gd) holds two [LanePair](../godot/scripts/core/lane_pair.gd) instances. Each machine has its own contacts, timers, drive state, STOP/RUN, RESET, SET, light, deck of 22 pins and [cycle](../godot/scripts/mechanics/pinsetter_cycle.gd). [ServicePinsetter](../godot/scripts/mechanics/service_pinsetter.gd) binds the other three rigs to the same motion and pin physics without opening more scoring sessions. |
| Pair equipment | One accelerator, power controller, two-channel display, track, rack, ladder and longitudinal service plate per pair. [PairReturn](../godot/scripts/bowling/pair_return.gd) arbitrates the opposed doors. [AcceleratorLink](../godot/scripts/core/accelerator_link.gd) controls power, blockage, AS continuity and the thermal latch. The two pairs do not share a fault latch. |
| Interaction | Lane 01 hosts scoring, deliveries, selected incidents, tools, diagnosis and detailed repairs. Lane 02 shares that pair's interlocks and return. Machines 02–04 expose local controls, real moving decks and indicators. They can cycle independently with SET or RESET. Manual strokes sample sensors without advancing a game or consuming a pending training fault. |
| Replay | The save stores per-pair input histories and chain phases. Physical resets reconstruct a rack from the score and restore modeled faults. Exact rigid-body trajectories and the frame of an interrupted manual SET are not serialized. |

## Scale and constraints

World units are metres. The lane is at y = 0, the mechanic floor at −0.4318 and the headpin at z ≈ −18.298. X increases toward the even machine. Sweep, motor, wiring and bracket clearances derived from illustrations are fits. Only dimensions explicitly attributed to drawings are treated as nominal source values.

| Feature | Source or fit |
|---|---|
| Pair pitch | The electrical installation plan shows 3.385 m return center to return center for a 267 mm return. With the fitted in-pair centers 1.860 m apart, that leaves 1.525 m across the division for two half-frames totaling 1.5922 m, before drive clearance. This model uses 3.520 m, a 135 mm increase at the **division**. Return centers are 0.930 and 4.450. The installation dimension has not been verified on the modeled hardware. |
| Shared crossing | Frame faces are 0.2678 m apart. Toe boards leave about 0.242 m. A 0.60 m ordinary player envelope cannot pass. Sideways depth is 0.23 m, with 0.52 m across the shoulders. The camera turns freely. Two 3.380 m catwalk sections use the catalog length for 47-085943-001 and meet across a fitted 0.140 m bridge. |
| Maintenance | Plate y = 0.600. Four-rung removable ladders rise 1.032 m from the rear floor, about 0.250 m across. The 0.504 m front opening at the masking panels permits descent and a two-handed climb back up. Widths, rungs, mantle and body clearance are gameplay estimates. |
| Ball path | A 3.4 s lock falls within the documented 3–4 s interval. The 28.5° swing, travel around the open leaf and speed on the belt are fitted. The Blender clearance probe covers a 217.043 mm sphere with the other leaf closed. About 1.9 mm was the smallest sampled clearance at the turn. The test does not certify an entire powered return. |
| Pin path | The extended 4.0005 m loop with 14 trays gives a 0.28575 m pitch. The model follows the manual's approximate 2.5 s EC interval. A carried pin follows one shovel until the cam at about 1.539 m along the lifting run. The cords of the shark and of the two inner lanes share a top height of 1.013 m. The outer lanes lie 11 mm lower. From the shark on a pin follows the lanes of Fig. 1-8 (OSM p. 1-13) into the first open slot, or down the overflow chute (p. 1-16). The belt speed of 1.4 m/s, the shape of slots, flaps, turns and frame and the common drop of all ten pins are estimates ([ADR 0015](adr/0015-the-belts-carry-every-pin.md)). |

![The narrow service plate seen from the rear landing](images/gs-passage.jpg)

## Mechanical feedback and diagnosis

The [practice guide](FAULT_PROBABILITIES.md) covers lane-specific fault rates, shared return incidents, controlled reproduction and review of diagnostic history.

```text
  Delivery → lower sweep to guard → short detection stroke A–B–C–D–A
                      ├─ standing → grip → sweep → respot A–D–C–B–A
                      ├─ strike   → sweep → wait for holders → set
                      └─ OOR at B → return table to A, leave guard down
  Ordinary second ball, single detect → sweep → wait for holders → set
  SET key → sweep → last known combination, no delivery
  RESET on ready machine → sweep → full rack, no delivery
  RESET during fault → acknowledge display, no rack motion
```

**Manual rack controls.** OSM 47-902735-000 pp. 2-7–2-8, Figs. 2-5 and 2-6, describes SET as restoring the previous combination and RESET as cycling to the next ball. The simulator uses the requested full-ten RESET on ready machines. This is a gameplay choice. Each machine remembers its own leave for SET. For a scored spare the recorded positions take priority, including after loading a saved frame. Unscored practice leaves last for the live session. Both keys wait for the real sweep and holder cycle. The score and ball number stay unchanged.

**The waiting rack.** On a real GS the holders load as soon as the table is home, and that rack rides along while the table detects and respots standing pins (OSM 47-902735-000 pp. 1-15, 1-19). In the simulator the next ten pins stay in the distributor's slots until the table is about to set them. This is a gameplay choice by Kyle, recorded in [ADR 0007](adr/0007-the-next-rack-waits-above-the-table.md).

First-ball gutter deliveries retain all ten pins. Scoring still uses the settled rigid bodies. In Operations and Sandbox a standing pin more than 105 mm off its assigned spot can stop detection. This fitted threshold approximates the usable plate area. The live pin becomes the work target. Clearing it puts it back on its assigned spot without changing the score. A recovered P0 raises the guard without sweeping the standing pins. Single detection is used for ordinary second balls. Foul and bonus-ball selection still follow the game's score mask.

![The working deck and loaded table from the lane](images/gs-deck.jpg)

The [diagnostic reference](GS_NEXGEN_DIAGNOSTICS.md#display-and-trigger-crosswalk) gives each code's meaning, pages, switch direction and trigger. P0 corresponds to PO in several printed tables. 01–10 are load timeouts. 50–59 require a diagnostic test and the enabled option, with 50 assigned to pin 10. 60–67 and 70–76 are failed contact transitions. 90–95 are restart combinations. EJ and EL use drive and count watchdogs. J1 and J2 use their respective table jam contacts. BA requires the simulated overload or a break in the AS circuit. A new jam blocks the ball and belt before the four-second **assumed** powered-stall interval can trip BA. Selected hot BA exercises begin with that interval already accrued.

![The two channels of one Nexgen panel after loss of AS continuity](images/gs-panel.jpg)

Use **Mechanic Training** for a code with one of its causes, picked or random ([ADR 0017](adr/0017-a-button-for-each-cause.md)), or **Sandbox** and **F9** to select a component incident or a cold blockage. The game checks evidence, physical state, safety prerequisites and completion of repair before verification. Fault selection changes an underlying condition. The displayed indication depends on the resulting readings. Staged tests can sample a complete stroke without waiting for a delivery. The timing diagrams are ordered contact samples, not a motor-current or firmware emulation.

### The sweep of a machine that is off

Set-up (**0**) has the choice "Sweep when off": **Up** (the default, the sweep stays where it is) or **Down**. The real controller has a setting called "Off Sweep Dwn" with the same default (`bb_om_47_902005_gbr` p.24). There it works only for a lane turned off from the scorer, not for the local Stop/Run switch, and newer firmware adds a third choice, "45". The simulator has no scorer that turns a lane off, so on Kyle's wish (2026-12-24) Down works for STOP, the rear mechanic's switch and the main power switch: `gameplay_assumption`. "45" is not built.

The latch lets go and the board falls as it does at a fault stop. No motor turns, the G switch closes at the bottom, and the sweep is lifted once the machine runs again. Nothing drops at an emergency stop, on a machine with a fault, or in the middle of a cycle. `godot/tests/game/test_sweep_when_off.gd` tests all of this.

![The sweep down on two lanes whose power is off](reports/images/sweep_down_when_off.jpg)

## Reproduction and remaining limits

From the repository root, use the project's pinned Godot build and the existing Python environment.

```sh
godot/tests/core/run_tests.sh
godot/tests/run_tests.sh
.venv/bin/python -m unittest discover -s tests/contract -t .
.venv/bin/python -m unittest discover -s backend/tests -t .
.venv/bin/python -m unittest discover -s tools/blender/tests
blender --background --factory-startup --python tools/blender/tests/check_pair_clearance.py
GODOT="$(godot/tools/setup.sh | tail -1)"
"$GODOT" --path godot --resolution 1440x810 res://tools/capture_pairs.tscn -- /tmp/gs-review
```

- [Pair layout tests](../godot/tests/game/test_accelerator_layout.gd) check installed geometry, exclusive hardware, power domains and replay. [Machine feedback tests](../godot/tests/game/test_machine_feedback.gd) exercise four simultaneous SET strokes, one-lane stop/resume, four pit routes, carrier motion, displaced pins and delayed faults.
- [Service tests](../godot/tests/game/test_nexgen_service.gd) exercise a full repair and restart for every cause with a button in Mechanic Training, except the ball exercises of BA, which [their own tests](../godot/tests/game/test_ba_scene.gd) play. [Reach tests](../godot/tests/game/test_procedure_reach.gd) separately use player input, including grabs of staged obstructions. A random fault of the 42 newer codes always has the same cause. [ADR 0017](adr/0017-a-button-for-each-cause.md) lists the causes without a button. Those are reference information.
- [Maintenance routes](../godot/tests/game/test_maintenance_routes.gd) use simulated movement and camera input. The images here are gameplay geometry rendered from fixed review cameras, with the HUD hidden. No real technician or installed-machine comparison has been performed.
- Pins move by contact, friction and grips. [Rigid-body machine](RIGID_MACHINE.md) says what drives each part and which rates are estimates. The sweep uses a simplified contact hull. Wiring stands in for discrete inputs. The game lacks full circuit simulation, flexible cable dynamics, moving masking interlocks and arbitrary loose-object jams. See [geometry limitations](GS_ASSET_NOTES.md#verification-and-limits) for boundaries of the clearance checks.

## Verification record, December 12–13, 2026

The pre-change checkpoint is `cb12713`, tagged `checkpoint/pre-gs-revamp-20261212`. Godot 4.7.2 with GUT 9.7.1 ran the game scenes at 120 fixed frames per second. The main run passed 332 tests in 47 scripts with 25,684 assertions. The isolated controller run passed 288 tests with 33,913 assertions. Backend, contract and Blender pipeline runs passed 163, 42 and 49 tests respectively.

The repeated full-game, feedback, EL and EJ run passed 22 tests. A separate seven-test feedback run included the added regression for a fallen pin bridging the gutter lip. Those runs overlap the main suite. The macOS export launched on Metal and exited cleanly after 120 frames. Package inspection found all 47 service files, the error registry and both updated models. The exported app received a launch check. Gameplay tests ran against the project scenes.
