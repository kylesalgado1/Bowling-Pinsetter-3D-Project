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
scene, `scenes/bowling_center/main.tscn`. The main menu opens first: pick a mode (Free Bowling,
Center Operations, Mechanic Training, Expert Challenge, Sandbox), an assistance level and a seed.
The assistant backend is optional: without it, Godot's offline assistant answers (the panel shows
which provider answered).

| Key | Bowler | Mechanic |
|---|---|---|
| Space / left click (hold, release) | throw with the power meter | |
| Left / Right, Z / C, Tab / Q, A D W S | aim, spin, ball weight, stance | walk (W A S D), mouse look |
| M | go to the machine (mechanic role) | back to bowling (only from the approach) |
| E | | select the part in the centre of the view, or pick up a tool |
| F | | action menu: the 13 interaction types of the core, close-up, exploded view |
| T / G, V, X | | next / previous tool, close-up, exploded view |
| N | Nexgen panel: display, trouble light, STOP/RUN, RESET, the rear mechanic's stop switch | same |
| F1 | assistant panel | same |
| P / Esc | main menu (Esc first closes an open panel or the close-up) | same |
| F5 / F8, F9 | save / load slot 0, sandbox tools (Sandbox mode) | same |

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
| `scripts/camera/`, `scripts/player/` | `CameraRig` (collision-aware focus the player can always interrupt), `PlayerController` (bowler and mechanic roles), `ServiceAisle` (the walk from the approach to the rear walkway). |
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

1. A fault the core draws (or one forced in Sandbox / Mechanic Training) stops the machine: the
   Nexgen display shows the code and the trouble light comes on. The scene shows the physical
   cause (for J1 a stuck object in the table, the TS1 arm held past its make point).
2. The mechanic isolates the machine with the rear mechanic's stop switch (in the world or on the
   Nexgen panel). Every interaction goes to `LaneController.interact`; the core's SafetyState and
   RepairValidator decide and the HUD shows a refusal's reason verbatim.
3. Inspecting the right part lets the diagnostic engine confirm the cause: only then is it red.
   The documented repair (data/repair_procedures) changes the component state; the scene follows
   (the object is gone, the arm drops, TS1 opens).
4. Switch the stop switch back on and STOP/RUN to RUN: the core runs its verification and the
   machine restarts; the paused cycle finishes and bowling resumes. RESET alone blanks the
   display and never repairs anything; restarting before the repair brings the code back.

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
  Esc closes the topmost thing first: an open panel, the expanded assistant, the close-up, then
  opens the menu.
- The building (`CenterBuilding`) closes the scene: walls, a ceiling, floors at every edge the
  player can reach, a machine room the building's width, and a safety slab under it all; a player
  who still ends up below the floors is put back on the approach. Lanes 2 to 4 are scenery: Track
  2's lane and pinsetter models at rest with their component tags, bodies' masks and animations
  removed, so nothing selects, highlights or simulates them. Lane pitch 2.0 m, building size,
  furniture and lights are gameplay_assumption; a modelled shell is a request for Track 2.
- The service aisle's inner edge is measured from the lane and the machine only: Track 2's rear
  walkway is wider than the lane and used to push the aisle guard 0.8 m away from the approach,
  leaving a gap with no floor.
- A ball scores only pins that stood on the deck when it was released: pins the machine holds
  (gripped, in the holders, on the path) during a cycle or a stop are never pinfall. No throw,
  premature or not, is accepted after the tenth frame, and loading a finished game puts a full
  rack on the deck.
- The player reaches parts from where the walking player stands: selecting with the interact key
  and choosing an action measure REACH_M from the player's eye, not from the camera, so a
  camera focus from far away is not a way to repair. The Nexgen panel and world controls are the
  exception (operator controls).
- The assistant's show_info, show_repair_step and show_doc_reference are shown as cards in the
  assistant panel, built from data/ and the level's snapshot; a request nothing can show is
  reported as skipped, never as shown. An answer still in flight when the level, session or lane
  changes is dropped, and assistant highlights go when the level changes or a case closes.
