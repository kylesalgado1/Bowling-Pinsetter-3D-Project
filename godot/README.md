# Godot project (Track 3)

The playable simulator: one lane of a bowling centre with a Brunswick GS-Series pinsetter and its
Nexgen controller. Godot holds the authoritative state through the logic core in
`scripts/core/` (Track 1, read-only here); the scenes report physical events to it and show what
it decides. The AI assistant only explains and asks for visualizations.

## Setup

Godot 4.7.2 and GUT 9.7.1 are pinned (`docs/ENVIRONMENT.md`). `tools/setup.sh` checks the Godot
version, copies Track 2's exported assets into `godot/assets/` (gitignored; each GLB's sha256 is
checked against its sidecar), installs GUT into `addons/gut/` (gitignored) and imports the
project headless. The test runner calls it, so a fresh clone needs only:

```bash
godot/tests/run_tests.sh
```

Without the repo venv, or to skip the backend-on assistant test:

```bash
BOWLINGSIM_NO_BACKEND=1 godot/tests/run_tests.sh
```

## Running the game

Build the macOS app with `tools/build_app.sh` (it needs the Godot export template,
`docs/ENVIRONMENT.md`) and open `godot/build/BowlingSim2027.app`. It packs the game, the GLBs and
the JSON files of `data/`; the official manual and its text index stay out of it, and the AI
backend is not part of it (the app's assistant answers offline unless a backend runs on
localhost:8765). Or open `godot/` in Godot 4.7.2 (after `tools/setup.sh` has copied the assets) and run the main
scene, `scenes/bowling_center/main.tscn`. On the main menu, pick a mode (Free Bowling,
Center Operations, Mechanic Training, Expert Challenge, Sandbox), an assistance level and a seed.
**Start bowling** starts on the approach. **Start as mechanic** puts you at the entrance to
the left service aisle. The field of view defaults to 49° and can be adjusted from the menu.
The assistant backend is optional: without it, Godot's offline assistant answers (the panel shows
which provider answered).

| Key | Bowler | Mechanic |
|---|---|---|
| Space / left click (hold, release) | throw with the power meter | |
| A / D, W / S | shift stance and view on red, adjust hook on blue, W / S change approach distance | walk and use the mouse to look |
| R / right click / controller A | toggle between red and blue | |
| X | reset stance, approach, aim and hook | exploded view |
| Left / Right or wheel, Z / C, Tab / Q | aim, spin, ball weight | |
| Space, Shift, C, Z, L | | jump or climb, hold to sprint, hold to crouch, toggle crawl from crouch, flashlight |
| B (configurable) | | Toggle Sideways Movement on a maintenance landing |
| M | switch to mechanic and walk from your current stance | back to bowling (only from the approach) |
| E | | climb onto the front catwalk from below, handle a ladder, pick up or set down an accelerator ball, select a part or its assembly, grab a loose item or a stuck object, pick up a tool; holding a tool, E on a part or control selects it (the tool stays in the hand), elsewhere puts the tool down (floors and benches only, never on the machine); on the Nexgen box's front cover: take it off into both hands, E again lays it on the catwalk (or, aimed at the box, puts it back on) |
| Left click (mouse captured) | | operate the control under the dot with empty hands, or toss a held item (also right trigger to toss) |
| R / D-pad right, K / D-pad up, H | | operate a switch or button, toggle lockout on the main switch, show or hide detailed panels |
| F | | action menu: the 13 interaction types of the core, close-up, exploded view |
| T / G, V | | next / previous tool, close-up |
| N | Nexgen panel: display (dark without power; PF explained), trouble light, STOP/RUN, RESET, the rear mechanic's stop switch, lane 2's state read-only | same |
| F1 | assistant panel | same |
| P / Esc | main menu (Esc first closes an open panel or the close-up) | same |
| F5 / F8, F9 | save / load slot 0, sandbox tools (Sandbox mode) | same |

**Bowler.** The left stick works like A / D and W / S. Switching guide colors preserves
both adjustments. The line predicts the ball's path at 75% power until you start charging,
then follows the power meter. Release to throw.

**Mechanic.** Aim the dot at a control to see its state, what the next press will do and
any reason it cannot operate. Both lanes have STOP/RUN and RESET. The rear mechanic's stop,
main power, emergency stop, photosensor restart and blue restart also work directly.
Controls without a simulated action, including SET and MODE, are marked for inspection only.
The E and F menus remain available for part selection and repair work.

**Maintenance route.** Stop and isolate the simulated lane before service. Walk down
the left service aisle. Face a rear ladder or the red steps beside lane 01 with
empty hands and press **Space**. On the landing, press **B** when prompted. Use
WASD to follow the red plate between machines or cross the numbered front catwalk.
You stay sideways around corners and can look freely with the mouse. Normal walking
returns at a clear landing. Face the rear aisle and press **Space** to climb down.

**Changing the key.** In the main menu, click the key beside **Toggle Sideways
Movement** below Field of View. Press an unused key to save it, **Esc** to cancel,
or **Reset** to restore B. The prompt follows your saved key.

**Red catwalk.** Crouch to reach the electronics. To descend at a lane, walk over
the striped edge toward the blue panel. Hold C and tap Z to crawl under the machine.
Return to the opening, look at the red lip and press **E** for **Climb Up** with
both hands free. If approaching from the lane in normal mode, press B when prompted
first. Follow the arrows at lane 01 to return to the side aisle.

**Removable ladders.** Aim at a ladder and press E to remove it. Turn toward open
rear flooring past the grating and press E to lay it down. Crouch, aim and press
E to retrieve it. Face its own mount and press E to reinstall.

**Ball jam.** In Sandbox, generate BA, stuck_object, ball_in_accelerator. Choose
Force next and bowl for a two-ball jam. Stop the affected lane and switch main power
off. Park the ladder between lanes 01 and 02. Crouch at the opening, aim at one ball
and press E. Turn toward clear rear floor and press E again. Repeat until the
channel is clear. Reinstall the ladder, restore main power, restart the photosensors
and safety controller, then cycle STOP/RUN on each lane. See [maintenance details](MAINTENANCE.md)
for the simulated interlocks and save behaviour.

## Layout

| Folder | What |
|---|---|
| `scenes/bowling_center/` | `main.tscn`: `BowlingCenter` (`scripts/game/bowling_center.gd`) assembles the lane, the mechanic services, the session, saves, the assistant and the interface. |
| `scripts/autoload/` | `Config` (session settings, CoreData, input map), `EventBus` (the `docs/EVENTS.md` signals plus game-level ones), `ComponentRegistry` (component IDs to nodes: glTF extras metadata first, the sidecar as fallback, never node paths). |
| `scripts/game/` | `LaneController` (the one owner of the core's `LaneSimulation` and `Scoring`; everything else reads its visible getters), `BowlingLane` (assembles one lane from the GLBs), `CenterBuilding` (walls, ceiling, every reachable floor, lanes 2 to 4 as scenery, concourse), `BowlingCenter`, `PhysicsLayers`. |
| `scripts/bowling/` | Ball, pins, pin deck and pin path, lane sensors (foul line, gutters, ball detector), ball return, bowler controls. |
| `scripts/mechanics/` | `PinsetterView` (binds the pinsetter GLB to component state), `MotionDriver` (plays Track 2's clips on the physics tick), `PinsetterCycle` (the cycle between balls), `StuckObject`. |
| `scripts/sensors/` | `Ts1JamSensor` (TS1 reported from the actuator arm's lift). |
| `scripts/interaction/` | `InteractionSystem` (select by the view's centre ray, tools, `perform` -> `LaneController.interact`), `OperatorControls` (STOP/RUN, mechanic stop switch, RESET as operator events), `ComponentStateView`, `ExplodedView`, `DemonstrationService`, `InteractionServices` (installs them). |
| `scripts/highlighting/`, `shaders/` | `HighlightService`: red only for the engine's confirmed cause, yellow suspected, blue repair step, green verified, neutral selected; a thin outline plus a faint tint. |
| `scripts/camera/`, `scripts/player/` | `CameraRig` (collision-aware focus the player can always interrupt), `PlayerController` (bowler and mechanic roles), `ServiceAisle` (the walk from the approach to the rear walkway) and the level service deck, continuous footways, sideways movement, front ledge climb and removable ladders. |
| `scripts/assistant/` | `AssistantClient` (AssistanceFilter snapshot over HTTPRequest, offline fallback), `AssistantCommandValidator` and `AssistantPolicy` (the closed command set of `data/schemas/ai_response.schema.json`, re-checked in Godot with the level's permissions), `AssistantCommandRunner`, `OfflineAssistant`. |
| `scripts/session/` | `GameSession` (modes and levels), `SessionChallenge`, `SessionIncidentSchedule`, `SaveService` (checksummed slots), `SandboxTools`. |
| `scripts/ui/` | `UiRoot` (mounts the panels, owns the mouse mode and the gameplay input gate), bowling HUD and score sheet, mechanic HUD and action menu, Nexgen panel, assistant panel, main menu, save/load, sandbox, challenge HUD. |
| `tests/game/` | GUT tests of the game layer (the core has its own suite in `tests/core/`). |
| `tools/` | `setup.sh`, `sync_assets.sh`, `build_app.sh` (the macOS app; preset in `export_presets.cfg`), `capture_views.tscn` (renders the main scene to PNGs for a visual check). |

## How a ball works

1. `Bowler` slides toward the foul line and releases a physical `BowlingBall` (`ball_released`).
   A sliding foot over the line trips the foul sensor (`foul_detected`).
2. The ball rolls with an oil/dry friction model (`BowlingBall._integrate_forces`), may enter a
   gutter (`gutter_entered`), breaks the ball detector beam (`ball_detected`) and hits the pins.
3. `PinDeck` waits until everything is still and reports the standing pins (`pins_settled`).
   `LaneController` forwards each event to the core and scores the delivery from the pins that
   physics left standing (`Scoring.record_delivery`), then emits `delivery_recorded`.
4. `PinsetterCycle` runs the machine: guard, detection with grip (respot) or not (new rack),
   sweep, set, raise. The sweep board pushes the deadwood into the pit; the pit band, elevator,
   shark and distributor carry each pin back to the pin holders (`elevator_pulsed`,
   `pin_count_pulsed`, `pin_loaded`). The reported motions (`motion_completed`) are machine events
   on which the core may draw a fault.
5. `BallReturn` catches the ball in the pit and brings it back to the rack (`ball_returned`).

A machine stop (a fault, STOP/RUN, the mechanic's stop switch) pauses every pinsetter motion and
the pin path where they are; after a restart they resume.

## How a repair works

Supported error codes (the generate, diagnose, repair, verify and recover chain is tested on the
main scene): **J1**, **J2**, **EL**, **EJ** and **BA**. The list is `FaultEffects.supported_codes()`
(Track 1). J1 and J2: `test_j1_causes`, `test_j2_scene`; EL (pin jam at the shark guides), EJ (pin
at the bottom of the elevator, with the lockout) and BA (AS cable, both lanes): `test_lane_pair_game`.
That test operates the switches and the Safety Power Controller in the world and sends repairs
to `LaneController.interact` directly. `test_procedure_reach` separately checks access to
the repair targets through player input. EL needs the pin count switch
closed for 5 s and EJ 6 s without an EC pulse, both on the game clock; BA stops both lanes of the
GS-X pair; the EJ pin and shovel repairs need the main power switch locked out (see "The GS-X lane
pair" below).

1. A fault the core draws (or one forced in Sandbox / Mechanic Training) stops the machine: the
   Nexgen display shows the code and the trouble light comes on. The scene shows the physical
   cause: for J1 a stuck object in the table, the TS1 arm held past its make point; for J2 a pin,
   broken part or tool wedged between the table and the distributor, the table held short of
   home, and the TS-2 lever swung onto TS2 (the lever alone for a wrong table height or TS2
   spring, nothing for a shorted wire).
2. The mechanic isolates the machine with the rear mechanic's stop switch (in the world or on the
   Nexgen panel). Every interaction goes to `LaneController.interact`; the core's SafetyState and
   RepairValidator decide and the HUD shows a refusal's reason verbatim.
3. Inspecting the right part lets the diagnostic engine confirm the cause: only then is it red.
   The documented repair (data/repair_procedures) changes the component state; the scene follows
   (J1: the object is gone, the arm drops, TS1 opens; J2: the object is gone or the adjustment
   made, the lever swings back, TS2 opens, and the table rises home after the restart).
4. Switch the stop switch back on and STOP/RUN to RUN: the core runs its verification and the
   machine restarts; the paused cycle finishes and bowling resumes. RESET alone blanks the
   display and never repairs anything; restarting before the repair brings the code back.

## The GS-X lane pair, the clock and the Safety Power Controller

- **Pair.** `LaneController` runs a core `LanePair` (docs/adr/0005): lane 0 is the playable lane
  (lane 1 of the building), lane 1 its partner (lane 2, `CenterBuilding`'s neighbour copy). Lane
  1's outputs are the contract EventBus signals; the partner's are `partner_machine_state_changed`,
  `partner_display_changed` and `partner_trouble_light_changed`. Inputs to the partner go through
  `EventBus.lane_input(lane_index, event, payload)`. `ball_accelerator.*` ids are routed to
  `pair.accelerator_owner()` (`LaneController.route`).
- **Partner controls in the world.** Lane 2's Nexgen STOP/RUN switch, reset button, display and
  trouble light are registered as scene instances, `<component_id>@2`
  (`ComponentRegistry.register_instance`; the core never sees an instance id). OperatorControls
  operates `nexgen.stop_run_switch@2` and `nexgen.reset_button@2`, so the BA clear (both lanes'
  STOP/RUN at STOP, wait 5 s, both at RUN; Kyle, field_experience, enforced by the core's
  `AcceleratorLink`) is done by walking to both switches. Lanes 3 and 4 stay scenery. Only lane 1's
  copy keeps the Safety Power Controller (one per pair, bb_om_47_902005_gbr p.12, p.15).
- **Clock.** The game drives the core's time: `LaneController._physics_process` counts
  microseconds and sends whole milliseconds to `LanePair.advance_time_ms` at least every 100 ms
  and before every input (gameplay_assumption: the flush interval), so a replay of the log gives
  the same lanes. `advance_clock(seconds)` is the same path for tests and tools (it passes the
  time in physics-step slices); `clock_running = false` holds it. Scene motion that must stay on
  the core's clock moves on `LaneController.game_time_passed`, never on its own frame delta.
- **EC pulses.** One source per lane, "about every 2.5 seconds" (bb_osm_47_902735_000 p.1-10, Pin
  Elevator) while the lane's elevator turns (store `elevator.assembly` operational_status
  "running"). Lane 1: its animated chain (`ElevatorDrive`) attaches itself
  (`LaneController.attach_ec_chain`), moves on `game_time_passed` and sends `elevator_pulsed` each
  time a shovel enters the EC switch's window. Lane 2 has no animated chain, so `LaneController`
  models its chain's travel and pulses it every 2.5 s of running. Without them both lanes would
  raise EJ after 6 s. The pulses are inputs, so they are in the log; a save also keeps each lane's
  EC phase (the chain's, for lane 1) and a load puts the chain back there.
- **Safety Power Controller** (bb_om_47_902005_gbr p.15-17, p.35, p.38): world controls in
  `OperatorControls` for the main power switch (turns a quarter turn), the lockout device (the
  K shortcut or the lockout action on the switch, only with the switch off), the
  emergency stop (pushes in 6 mm), the photosensor restart and the blue restart buttons. The
  LEDs (green Restart Photosensors, yellow Ready For Restart, red Power On) are the core's
  (`SafetyPowerController.leds`), shown with emissive overrides (`LanePairView`). The photo sensor
  beam runs between its two lenses; the player's body breaking it is reported by
  `SafetyBeamSensor` as `switch_changed(safety_controller.safety_photosensor, true)`. The
  interlocks read closed (no door or masking-unit geometry moves yet).
- **Power loss.** Without Nexgen power both displays are dark and both machines are
  `powered_off`; after the restart they show PF (`power_failure`), cleared per lane by STOP/RUN
  off then on (a switch already at STOP when power returns counts as off). A controller reset or
  a power cycle never repairs a mechanical fault.
- **Saves** are version 2: seed, mode, start state and the pair's `input_log` (lane inputs and
  clock records; adjacent clock records merged), the EC phase of each lane, deliveries and the
  assistance settings. `LanePair.replay` rebuilds the pair. A version 1 save (one lane, no clock,
  older fault-draw windows) is refused with that reason: it cannot be rebuilt faithfully.

## Decisions (gameplay_assumption unless cited)

- The GS operating cycle is not in the troubleshooting manual, and the core never emits
  `motion_commanded`, so `PinsetterCycle`'s order and timing are this track's. The core draws a
  fault on `ball_detected`, `pins_settled` and every reported motion: per ball, 4 reported
  motions on a new rack (guard, sweep, set, raise) and 5 on a respot (guard, detect, sweep,
  respot, raise).
- `respot` is a Track 3 motion name: the table lowers with the gripped pins and leaves the pin
  holders up (`MotionDriver.MOTION_GROUPS`).
- The pinsetter table's colliders are on `PhysicsLayers.TABLE` and carried pins on
  `CARRIED_PIN`; free pins collide with neither. The table GLB's convex hulls enclose the space
  each set pin stands in, so a set pin would be knocked over by its own holder as the table
  rises; the table moves pins only by carrying them. A finer table collider from Track 2 would
  remove this exception.
- The rolling ball uses a continuous collision surface across the approach, lane and deck
  to avoid bouncing at mesh seams. Pins and players still use the original floor colliders.
- A pin is picked up by the pit band once it is 0.15 m below the deck, and moves from where it
  landed to the start of the path.
- The A, SM and G switches are not reported from the scene: their timing belongs to the
  undocumented cycle. TS1 is reported from the actuator arm's lift (`Ts1JamSensor`).
- The sweep touches pins only on its stroke toward the pit; on the return stroke its colliders
  are on the TABLE layer, and the sweep board collides as the convex hull of its own faces (the
  GLB collider is a one-sided shell that a lying pin could pass from behind). Both are requests
  for a finer Track 2 collider.
- A new game is allowed only after the tenth frame (`LaneController.new_game`); no throw is
  accepted after it until then.
- Highlight precedence: confirmed > selected > repair step > verified > suspected (SPEC section 15
  gives the colours, not the order). The outline grows with view depth so it stays a few pixels
  wide near and far.
- The interface is built in code (`scripts/ui/`, no `.tscn`), and the main menu opens at start.
- J2 (GS-TS-47-902739-000 p.6-12; data/repair_procedures/J2.json). The core decides TS2 from its
  root conditions (SensorModel); the scene never reports TS2, so the reading cannot latch.
  `PinsetterView` shows the root conditions: the wedged object is parented to the table carriage
  on pin holder 7 (on the pin lying in it, if loaded) under distributor pin station 7, the station
  nearest the service aisle, within a crouching mechanic's reach from the ramp beside the table
  (the place is a gameplay assumption). The table is held where the object meets the station
  (`held_short`, sampled from the `lower_to_set` clip) and rises home (`rise_home`) only once the
  machine runs again; `PinsetterCycle` waits for it before any table stroke, and `PinDeck` loads
  no holder meanwhile. The table never jumps: a J2 that lands with the table idle at home (the
  core evaluates on ball_detected) is shown on the table's next rise: down the set stroke to just
  below where the object meets the station, the object there, and the stroke's rise stopping on
  it; the TS-2 lever swings once the table is stopped (gameplay_assumption). Not shown: the OSM
  (bb_osm_47_902735_000 p.2-14, PDF p.74) says the table motor reverses the table for 1.5 s or
  until the C switch closes when TS2 closes; the page does not say where the reversed table
  stops against the object and the core keeps TS2 made while it is wedged, so the table is shown
  stopped on the object (TODO(UNVERIFIED)). A stroke already under way when J2 is raised is not
  held: it is paused and finishes after the restart. The TS-2 lever holds the `swing_on_jam` clip
  at its full swing, and the TS2 spring is stretched to follow its hook on the lever. A wrong
  table height is shown by the lever alone (the table at home); a shorted wire by nothing.
- The J2 objects are boxes and a lying pin shaped for the gap, not Track 2 assets.
- Reach (`tests/game/test_procedure_reach.gd`, from the data for every supported code): every
  documented repair and diagnostic target is selected with E and acted on through
  `perform_by_player` from a spot reached by input at arm's reach (1.1 m), with no exemptions:
  the rear walkway, the service aisle and the ramp beside the table, standing and crouched.
  The route inside the stopped machine uses the rear ladder and the right frame rail to reach
  the distributor. It also checks the platform over the accelerator and the exposed
  end of the walkway after the ladder is carried away. From the left aisle the mechanic climbs
  onto the red catwalk, removes the Nexgen cover, reaches the CPU PCB and puts the cover back.
  A separate test crawls under the masking unit and the catwalk and returns down the lane.
  The crawl and cover are gameplay assumptions. The real masking unit lifts (OM p.36).
  The crawling body is 0.45 m high and the safety photo sensor's beam is 0.07 m above the masking unit's bottom
  (Track 2 assumption), so the crawl passes under the beam without tripping it. Kyle's decision
  (2026-12-12): leave it that way; crawling under the beam does not cut power. The test measures
  reach only; the main-power lockout OM p.29 requires for work areas 3 to 5 is the core's rule.
  The wiring harnesses are mesh-only in `pinsetter.glb`; they get
  runtime pick-only colliders (`ComponentRegistry.add_pick_colliders`: a trimesh of their own
  meshes on `PhysicsLayers.PICKABLE`, which blocks nothing). The Nexgen display is read by sight
  (inspect within the 6 m pointing range, like the Nexgen panel).
- The Nexgen front cover (`NexgenCover`, Track 2's `nexgen.assembly__mesh_01`) closes the box: with
  it on, nothing inside is under the dot. Taking it off changes no core state. While it lies off the
  box the mechanic cannot go back to bowling; a lane reset, a load or a role change while carrying
  it puts it back on.
- Captures of the crawl, the PCB, the accelerator platform and the linkage:
  `tools/capture_reach_routes.tscn` (windowed; usage in its header).
- Tools: put down only on a floor, a bench, a shelf, the rear walkway or a maintenance platform
  (never on the machine, the lane, the deck, the pit or the neighbouring lanes' scenery); a lane reset or a load puts every tool back on its original
  bench spot, frees loose debris, and leaves the hands bare. A ball the mechanic puts down outside
  the pit stays there until the player goes back to bowling (then it is on the rack); in the pit
  the machine takes it. While the cycle waits for pins the mechanic holds or left out, the
  mechanic HUD and the bowling HUD's status line say the machine is short of pins (N missing).
  Clearing a stuck object (the grab or the action menu) is reach-checked against the object
  itself, not its assembly's bounds.
- The stop-first warning inside the running machine is a two-line banner at the top (the line
  and its citation; the documented step is its tooltip when a free mouse hovers it).
- Esc closes the topmost thing first: an open panel, the expanded assistant, the close-up, then
  opens the menu.
- The building (`CenterBuilding`) closes the scene: walls, a ceiling, floors at every edge the
  player can reach, a machine room the building's width, and a safety slab under it all; a player
  who still ends up below the floors is put back on the approach. Lanes 2 to 4 are scenery: Track
  2's lane and pinsetter models at rest with their component tags, bodies' masks and animations
  removed, so nothing selects, highlights or simulates them. The lane centres are 1.94 m apart within pairs
  and 2.06 m apart across the 02/03 boundary. The layout, furniture and lights are gameplay assumptions.
  See [maintenance geometry](MAINTENANCE.md#pinsetter-spacing) for the measured clearances.
- The service aisle's inner edge is measured from the lane and the machine only: Track 2's rear
  walkway is wider than the lane and used to push the aisle guard 0.8 m away from the approach,
  leaving a gap with no floor.
- The 8.992 × 0.38 × 0.052 m control-side span sits 0.60 m above lane level.
  Short brackets connect it to the ends of the side frames. These dimensions and the
  mountings are gameplay assumptions. The four narrow red planks under the controllers
  belong to the animated `sweep.board` assemblies. They park below the tread and swing
  clear during a delivery. The old overhead return would intersect the pin tables at
  this height. `test_service_catwalk` checks the single span, its collision shape,
  the walk across all four lanes, the aisle climb and the moving sweep’s clearance.
- A ball scores only pins that stood on the deck when it was released: pins the machine holds
  (gripped, in the holders, on the path) during a cycle or a stop are never pinfall. No throw,
  premature or not, is accepted after the tenth frame, and loading a finished game puts a full
  rack on the deck.
- The player reaches parts from where the walking player stands: selecting with the interact key
  and choosing an action measure REACH_M from the player's eye, not from the camera, so a
  camera focus from far away is not a way to repair. The exception is the controls the Nexgen
  panel also operates (`OperatorControls.remote_operable`: the playable lane's STOP/RUN, the rear
  stop switch and RESET). The partner lane's STOP/RUN and RESET and the GS-X Safety Power
  Controller's switch and buttons have no panel control: they need arm's reach (1.1 m).
- The rear elevator guard comes off and goes back on only through the hands, whichever way the
  action is chosen (its handles or the action menu): a removal needs free hands and brings the guard
  into both hands; a reinstall needs it carried to within arm's reach of its mount. A carried guard
  stays above the floor when the mechanic crouches; it is not lifted lying down.
- Lifting a ladder requires free hands and an unloaded ladder. Stand or crouch off the ladder
  before lifting it. Each ladder has its own mount and saved position.
- The assistant's show_info, show_repair_step and show_doc_reference are shown as cards in the
  assistant panel, built from data/ and the level's snapshot; a request nothing can show is
  reported as skipped, never as shown. An answer still in flight when the level, session or lane
  changes is dropped, and assistant highlights go when the level changes or a case closes.
