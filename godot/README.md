# Godot project (Track 3)

Four Brunswick GS-Series inspired pinsetters operate in two lane pairs.
Lane 01 hosts scoring and player deliveries. All four lanes support technician practice.
All four machines have a local pin deck, working SET and RESET, rear stop and STOP/RUN.
The [Rust controller](../docs/NATIVE_CONTROLLER.md) drives the lane state machine and diagnostics. The [C++20 physics extension](../docs/NATIVE_PHYSICS_ROADMAP.md) drives the mechanisms and supplies contact models for Godot and Jolt. Godot owns the scene and player interactions. The assistant explains observations.

[GS technical reference and drawings](../docs/GS_SERIES_REFERENCE.md) ·
[47 diagnostic codes](../docs/GS_NEXGEN_DIAGNOSTICS.md) ·
[Practice profiles and diagnostic history](../docs/FAULT_PROBABILITIES.md) ·
[Maintenance route](MAINTENANCE.md)

## Setup

Use Rust 1.94 or later with Cargo, a C++20 compiler, CMake 3.20 or later and Python 3 for the native build. Godot 4.7.2 and GUT 9.7.1 are pinned (`docs/ENVIRONMENT.md`). `tools/setup.sh` checks the Godot
version, copies Track 2's exported assets into `godot/assets/` (gitignored; each GLB's sha256 is
checked against its sidecar), installs GUT into `addons/gut/` (gitignored) and imports the
project headless. It builds both GDExtensions into the ignored `godot/native/` directory. The first build downloads and verifies the pinned godot-cpp source archive. Set `BOWLINGSIM_CPP=0` for Rust with script mechanics. The test runner invokes setup. To use the GDScript fallback, set `BOWLINGSIM_NATIVE=0` before setup or testing.

```bash
godot/tools/setup.sh
```

The game tests run this setup first and take a while. They need the `.venv` from [step 2 of the deployment](../docs/DEPLOYMENT.md#2-the-database-and-the-manuals):

```bash
godot/tests/run_tests.sh
```

Without the repo venv, or to skip the backend-on assistant test:

```bash
BOWLINGSIM_NO_BACKEND=1 godot/tests/run_tests.sh
```

That is one process for all scripts and takes about two hours. The same tests with one process for each script take about 17 minutes on an M5 Pro, and only this way is every script independent of the ones before it ([why that matters](../docs/reports/GAME_SUITE_REPAIR.md#how-the-fixes-were-checked)):

```bash
.venv/bin/python godot/tests/run_regression.py --out after.json
```

## Running the game

Build the macOS app with `tools/build_app.sh` (it needs the Godot export template,
`docs/ENVIRONMENT.md`) and open `godot/build/BowlingSim2027.app`. It packs the game, the GLBs and
the JSON files of `data/`; the official manual and its text index stay out of it, and the AI
backend is not part of it (the app's assistant answers offline unless a backend runs on
localhost:8765). Or open `godot/` in Godot 4.7.2 (after `tools/setup.sh` has copied the assets) and run the main
scene, `scenes/bowling_center/main.tscn`. On the main menu, pick a mode (Free Bowling,
Center Operations, Mechanic Training, Expert Challenge, Sandbox), a difficulty and a seed.
In Mechanic Training, pick an error code and then one of its causes. **Random** is chosen until you
press another button. It draws a cause at the start and does not tell which one.
**Start bowling** starts on the approach. **Start as mechanic** (**Explore as mechanic** in Free Bowling) puts you at the entrance to
the left service aisle. The field of view defaults to 49° and can be adjusted from the menu.

**Safety by difficulty.** Beginner allows skipped steps in guided repairs.
Intermediate adds a brief reminder and a count of skipped steps. For field
service and Expert repairs, stop the simulated lane with either stop switch.
**Both lanes must be at STOP** to grip a stationary ball in their shared return
or service AS or P1 in Field service. This applies at every level. The game's
main power switch and lockout are optional. This simplification applies only
to the simulator. Expert Challenge always runs at Expert. To change
difficulty during practice, press **Esc**, choose a level and click **Apply level**.
The change applies to the next action without resetting the lane.

To save a new **Mechanic Training** exercise, select the mode, a code and a cause, then open
**Save / Load** and choose **Start & save** on a slot. That starts the selected game
and saves it. To keep your current progress first, check **Save current game instead**
and use a separate slot. **Esc** returns to the menu with your selection intact.
**Resume** continues the running game. Once training is running, **Save** keeps the
current timer and repair progress. **F6** saves fault probabilities separately.
To launch directly into the service aisle with a saved session, pass
`-- --resume-mechanic=0` to the game executable. Slots 0 through 9 are supported.

The assistant's backend is optional. Without it the game answers from its own data, and the panel says so.
[The assistant](#the-assistant) tells how to connect it.

| Key | Bowler | Mechanic |
|---|---|---|
| Space / left click (hold, release) | throw with the power meter | |
| A / D, W / S | shift stance and view on red, adjust hook on blue, W / S change approach distance | walk and use the mouse to look |
| R / right click / controller A | toggle between red and blue | |
| X | reset stance, approach, aim and hook | exploded view |
| Left / Right or wheel, Z / C, Tab / Q | aim, spin, ball weight | |
| Space, Shift, L | | jump or climb, stand from crouch or hold to sprint, flashlight |
| J / Space / right shoulder | | climb down from the front catwalk or cross a stationary lowered sweep with empty hands |
| C / left shoulder | | tap to crouch, tap again to crawl, tap a third time to stand when clear. Hold from standing for a temporary crouch |
| B (configurable) | | Toggle Sideways Movement on a maintenance landing |
| M | switch to mechanic and walk from your current stance | back to bowling (only from the approach) |
| I | open the simulator repair guide | view the current code or browse every repair. Close with I or Esc |
| U | | Unstuck. Leave a close-up or climb and stand on clear floor near the same lane. Also available in the pause menu. |
| E / controller A | | select a part, select its assembly on a second press, climb the front lip, pick up or place a ladder, cover, tool, loose ball or obstruction, open a mini door or grip a trapped ball or pin |
| Left mouse button (hold and drag) | | pull a pin out of the ball accelerator by dragging down, or pull a trapped ball down to the mini door, then sideways through the opening. For a ball behind the open panel, pull it out the rear and set it on the walkway. Release the button, turn away or step back to let go |
| Right-click / Q / controller X | | guide a held pin into the nearest sock chute or cancel alignment. Right-click orbits in close-up. |
| Left click (mouse captured) | | operate a control or kick a red elevator plate with empty hands, or toss a held item (also right trigger to toss) |
| R / D-pad right, K / D-pad up, H | | operate a switch, button or mini door or [kick a red elevator plate](MAINTENANCE.md#kick-a-red-elevator-plate), toggle lockout on the main switch, show or hide detailed panels |
| F / left stick press | | action menu including mounted parts, interactions, close-up and exploded view |
| T / G | | next / previous tool |
| V / right stick press | | [look over the cushion](MAINTENANCE.md#look-over-the-ball-cushion) at either rear opening, inspect an open return or toggle close-up. W / S lean in or back out. Left click grabs a loose pin or ball over the cushion, E releases it. |
| N | Nexgen panel: display (dark without power; PF explained), trouble light, STOP/RUN, SET, RESET, the rear mechanic's stop switch, lane 2's state read-only | same |
| F1 (configurable) or 9 | [assistant](#the-assistant) | same |
| 1 to 8, 0 | show or hide an instrument of the [workstation](#the-workstation) | same |
| - and = | make the last instrument smaller or larger (one line, panel, full sheet) | same |
| , and . | choose the lane the instruments read, or follow the mechanic | same |
| Shift+F3 | [Switch timing](../docs/STROKE_FEEDBACK.md), F2 selects the lane and F3 closes the view | same |
| F3 | live [physics inspector](../docs/PHYSICS.md), with F2 for lanes, F7 for bodies, F10 to pick and Shift+F3 for switch timing. With F3 open, press `[` for quarter speed, `]` to step one tick or `\` to pause or resume | same |
| F4 | set coverstock, rev rate, axis rotation, tilt and lane 01 oil for the next shot | same |
| P / Esc | main menu (Esc first closes an open panel or the close-up) | same |
| F6 | configure lane and pair fault probabilities, drive wear and diagnostic history | same |
| F5 / F8, F9 | save / load slot 0, drive health in Operations and Sandbox, exercise controls in Sandbox | same |

**Bowler.** The left stick works like A / D and W / S. Switching guide colors preserves
both adjustments. The line predicts the ball's path at 75% power until you start charging,
then follows the power meter. Release to throw.

**Mechanic.** Aim the dot at a control to see its state, what the next press will do and
any reason it cannot operate. Press **R** on STOP/RUN, SET or RESET at the catwalk
or the [rear control box](MAINTENANCE.md#set-or-reset-pins) of any lane.
The rear NEXGEN toggle mirrors the catwalk switch. The mechanic's stop below RESET
works independently. The main power switch, emergency stop, photosensor restart and blue restart
on each Safety Power Controller serve its own pair.
On a ready lane, SET restores the last standing pins and RESET sets a full rack.
Both run the sweep, wait for holders and lower the table without scoring a ball.
After a RESET, give the ten swept pins about 20 seconds to climb back before you throw.
MODE is available for inspection only.

<a id="the-workstation"></a>
**The workstation.** The rail on the right edge has ten numbered cells, one for each number key:
1 House (all four lanes), 2 Lane, 3 Drives, 4 Faults, 5 Switches, 6 Log, 7 Cycle, 8 Speed, 9 the
assistant and 0 Set-up. Panels stay up while you walk or bowl and never catch a click outside their
three buttons. A full sheet frees the cursor. The machines go on running behind it.

| Mark | Colour | Status |
|---|---|---|
| ● | green | Operational |
| ▲ | yellow | Warning: the machine stands still without a fault, or waits for pins |
| ◆ | orange | Maintenance required: a case is open and the machine is isolated or awaits its restart test |
| ■ | red | Fault detected |
| ○ | blue | Diagnostic mode |
| □ | gray | Offline |

The workstation only reads. No instrument changes a machine, clears a code or names a hidden cause;
the Faults sheet shows suspects and steps as far as the difficulty allows. `scripts/ui/workstation/`
holds the instruments and `scripts/telemetry/telemetry_recorder.gd` the history they draw.

<a id="the-assistant"></a>
**The assistant.** Press **F1** or **9**. The machines go on running while you read and type. Click the question field and
your keys go to it, and no longer to the game, until you send the question or press Esc. If the mouse is turning your view,
the panel takes the keyboard as soon as it opens.

Start the backend before the game, or at any time during it. From the repo folder:

```bash
.venv/bin/python -m uvicorn backend.api.app:app --port 8765
```

[The backend's README](../backend/README.md) says how to connect a language model and the database. The panel looks for the
backend at `BOWLINGSIM_BACKEND_URL`, by default `http://127.0.0.1:8765`. No key ever belongs in the game.

| In the panel | What it does |
|---|---|
| Stamp beside a statement | Says where it comes from: MANUAL, LIVE (the machines now), RECORD (this simulation earlier), INFERRED (a conclusion) or NOT FOUND. Click MANUAL to read the page |
| Page under a statement | Opens that page of the manual at the passage that was cited. The arrows turn the pages |
| HERE, 1 to 4 | The lane a question is about. HERE is the machine you stand at |
| Part | The part a question is about: the selected one, or one you search by name |
| Button under an answer | Something to look at, such as "Highlight the Sweep motor" or "Open page 52". It is shown at once if your question asked for it. Press it again to take it back |
| On screen | What the assistant shows now. Each entry can be taken back alone, or all together |
| Stop, Copy, Sources | Ends an answer, copies it with its pages, lists everything that was read for it |
| New, Clear, Earlier | Begins a conversation, deletes this one here and in the database, opens one of the last ten |
| A- and A+, the left edge | Size of the letters, width of the panel. Both are kept |

- **It never touches a machine.** It can mark a part, open an instrument or a page, and take that back. There are ten such
  actions, listed in `AssistantActions`, and anything else is refused.
- **Ask to be shown.** "Can you show me where the affected sensor is?", "Highlight the sweep motor on lane 2", "Show me the
  history of switch G", "Open the past stops of lane 3", "Remove the marks". A marked part gets its name, its reading and its
  distance. An arrow shows the way if it is out of sight or behind an open instrument.
- **The level counts.** What a level hides from you is not sent. A change of the level or of the session begins a new
  conversation, and earlier ones from another level stay closed.
- **Without a backend** the older assistant answers from `data/`. If the full one fails before its first statement, the older
  one takes the question over. An answer that breaks off later stays, and says that it is not complete.
- The key is changed in Set-up (**0**).

**Return a pin through the sock.** Hold a pin near the distributor. A teal ring
identifies the nearest chute on that pin's lane. **Right-click** or press **Q** within
reach, even while looking away. The hand turns the pin base first and lowers
it into the opening. If the way is blocked, keep the pin and move closer to
the other opening or clear the obstruction. A released pin can descend with
the motors off. **E** still puts the pin down and left click tosses it.

**Find a fault.** In mechanic view, the lane and code appear next to the
object to inspect. An arrow points to offscreen objects. Beginner and
Intermediate show yellow outlines on visible obstructions or likely test
points. Red means the diagnostics confirmed the cause. Expert shows only
confirmed causes. A cleared pin loses its marker even if the display keeps
the previous code until restart.

**Field service.** Select a plug or drive with **E** and open **F → Field service**.
Use **Connector** to inspect or unseat the plug and **Meter** to compare
the simulated readings on either side. At STOP the game isolates the test
points for resistance and continuity. Voltage mode still reads the circuit
as powered. A good switch can miss a transition
when its drive stalls or the circuit opens. Compare the movement with
**Shift+F3** and check the same stroke again after service.
Read the [multimeter and connector guide](../docs/FIELD_SERVICE.md) or try a
[mechanical service exercise](../docs/MECHANICAL_SERVICE.md) in Sandbox.

**Expert diagnostics.** F3 keeps motion and sensor readings available
without automatically locating a jam. F6 lists unresolved events after
detection and hides their causes. F1 hides earlier assisted answers while
you are in Expert. You can still read the guide and inspect parts yourself.

**Get instructions.** Press **I** to open the current lane’s repair guide.
The numbered steps show where to look, how to test each possibility, what
to fix and how to check the result. Select another code to read its page
without changing the machine. The [searchable offline guide](../docs/Simulator-repairs.html)
includes all 47 training codes, the PF power message and a pin diagram.

**Follow a Beginner repair.** Find the **NEXT** marker. Use **E** to select
the marked part and open **F**. The teal arrow points to the recommended
click. You can choose another part or action at any time. For electrical
checks, click **Equip ohmmeter** in the menu, then **Measure**. Equipping
the meter alone never records a reading. If the menu points to **Mounted
parts**, open that list and select the marked fitting.

**Code 65.** Crouch at the left side of the affected lane on the front catwalk.
Look down and press **E** on the G switch bracket. If the sweep release is
in the way, choose **F → Mounted parts → G switch**. In Beginner, choose
**Equip ohmmeter** and then **Measure**. The menu keeps the reading visible.
For a short circuit, choose **Replace**, then follow the restart prompt.
See the [G switch walkthrough](MAINTENANCE.md#code-65-and-the-g-switch).

Read other findings in the top left. A normal test can move the marker to a
different part or tell you which other test the same part needs. Reopen
**F** after a finding to see how to adjust, reconnect or replace the part.
For example, **Adjust** tightens a loose belt and realigns a misplaced
detector plate. On lane 01, open **N** after service to see the suggested
restart controls. The machine checks the repair when you restart.

**Fit a spare.** In Beginner, follow the teal bin marker to the rear wall,
left of the workbench. Intermediate shows the hint after confirmation.
Expert keeps the reference available without automatic bin directions.
For an ambiguous electrical fault, measure the marked components first.
With empty hands, press **E** on the matching bin. Bring the kit to the
machine and press **E** on the matching part. Switch A is behind B, C and D,
so you can aim at any of those three with the A kit. Press **E** at the shelf
to return an unwanted kit. The 16 bins refill after installation or return.
You can still choose **F → Replace** with empty hands for quick practice.

**Two small red lamps at the bottom right of every masking unit.** The left one is lit for the first throw, both for the
second one, only the right one while the lane belongs to the mechanic, and none when the
lane is off. Lane 01 follows the score sheet. The other lanes follow what their machine has
set, because nobody bowls there. The lamps only show the state and change nothing
([ball_lights.gd](scripts/game/ball_lights.gd)).

**Restart after a stop.** Moving either switch to STOP turns off the machine
and its pin light. They stay off when the switch returns to RUN. With power
ready and the NEXGEN and mechanic's switches at **RUN**, press **SET** or **RESET**.
Either key resumes a paused cycle. On an idle
machine, **SET** restores the last leave and **RESET** sets all ten pins.
Both keys retry any fault without requiring a recorded repair. The display
shows the new reading immediately or after the fault's usual timeout.

Press **E** to select a part, then **F** for actions. To access a covered fitting,
keep the dot on its visible mounting and choose **Mounted
parts**. For example, a detector plate gives access to that station's switch and
solenoid. Both must be within reach. Removable covers still come off by hand.
Press **E** to take off the Nexgen cover and again to lay it on the catwalk or
refit it at the box. With a tool in hand, **E** selects the part under the dot.
Aim at a floor or bench to set down the tool.

**Maintenance route.** Expert requires a stop before service. Walk down
the left service aisle. Face the rear ladder serving **01/02** or **03/04**, or
the red steps beside lane 01. Press **Space** with empty hands or a spare kit.
On the landing, press **B** when prompted. Use
WASD to follow the red plate between machines or cross the numbered front catwalk.
You stay sideways around corners and can look freely with the mouse. Normal walking
returns at a clear landing. Face the rear aisle and press **Space** to climb down.

**Changing the key.** In the main menu, click the key beside **Toggle Sideways
Movement** below Field of View. Press an unused key to save it, **Esc** to cancel,
or **Reset** to restore B. The prompt follows your saved key.

**Red catwalk.** Crouch to reach the electronics. With empty hands, approach
the striped edge and press **J** for **Climb Down**. Facing the blue panel,
**Space** or the controller's right shoulder also works. You land in a crawl,
ready to move under the machine. You can still walk off the edge.
Crawl back to the opening with both hands free. Look up at the red edge
and press **E** for **Climb Up**. You can climb straight from a crawl
without standing or pressing **B**. The simulator allows climbing while the
pinsetter runs. Crossing the front beam trips pair power on Expert
and adds a reminder on Intermediate. Follow the arrows at lane 01 to return to
the side aisle.

**Removable ladders.** Aim at a ladder and press E to remove it. Turn toward open
rear flooring past the grating and press E to lay it down. Crouch, aim and press
E to retrieve it. Face its own mount and press E to reinstall.

**Cross the sweep.** Crawl up to the middle of the stopped bar from either
side. Face it with empty hands and press **J** when the prompt appears.
The mechanic climbs over and lands in a crawl. A moving bar, a blocked
opening or a ball on the landing can prevent a crossing.

**Dead ball.** A ball that hits the sweep can stop against the bar or
roll away. Switch to mechanic with **M**, pick it up with **E** and place
it on the pit belt with **E**. The powered return brings that ball back.
SET and RESET can try a sweep cycle with a dead ball still on the lane.
They leave the ball where it lies until the machinery or player moves it.

**75 · Blocked sweep.** On Expert, set the affected lane to STOP with **R**.
Beginner and Intermediate let you go straight to the trapped pin.
At the front of the lane, tap **C** twice to crawl. Aim at the red bar above
the pin and press **E** to lift it, then **E** again to pull out the pin.
You can also grab an exposed pin or ball directly with **E**. A ball that
prevents the guard from lowering can trigger 75. A rebound off an already
lowered bar leaves the G switch closed. Once the obstruction clears, the
released bar drops under its own weight, even with the virtual power off.
Another pin or ball can catch it. G closes at the bottom. The wagon and
table wait for the normal restart before continuing.

Nothing under the bar? If it never came down, the release solenoid or its
wiring is dead. If it lies all the way down, the wiring of the G switch is
broken. Mechanic Training has a button for each of these causes.

**BA · Ball accelerator.** In Mechanic Training, select **BA** and choose
**Ball stuck, lane 01**, **lane 02** or **both lanes** for a lodged ball. Choose
**Two balls stuck** to pull a new delivery out ahead of an older ball or
**Ball blocked by a pin** to trap lane 01’s ball against a stray pin. After four
seconds of stalling under power, the simulated drive overheats and the
affected lanes show BA. The pin exercise stops both lanes. **AS cable unplugged**
and **AS cable broken** also stop both lanes, with an empty channel.

In Sandbox, press **F9**, choose the affected lane or both lanes, then
select **Lodge a ball in the return**. To begin
with a hot drive and a lodged ball, choose BA → stuck_object → ball_in_accelerator.
**Force next** followed by a throw adds the delivered ball to the obstruction.
Choose **pin_in_accelerator** to place just a pin. The motor keeps running
until a ball stalls it against the pin. A pin that travels under the lane
can cause a **ball jam** at the lift with no error code. Practise that
separately under **Underfloor ball return → Ball behind a pin**.

To grip a ball in the simulator, set **both lanes of the shared pair** to **STOP**.
Use **01 and 02** or **03 and 04**, even when only one lane displays BA.
You can retrieve a waiting ball regardless of the cause. A faulty AS cable
still needs repair. The other pair can keep running.
Wait for motion to stop. Remove the affected pair’s ladder and park it
on the rear floor. Crouch at the channel with **C**.

1. Aim at the trapped ball or the mini door on the side you want to use.
   Tap **E** or **R** to open it. Start with the object nearest you.
   If balls are in front of a pin, drag them out first. When the pin is
   within reach, press **E** to remove it. Turn away and press **E** to
   put it down.
2. Aim at the ball or open door. Hold the **left mouse button** and
   **drag down** to draw the nearest ball back to the door. You can
   press **E** to grip it first. Only mouse movement moves the ball.
3. At the door, **drag left or right** as shown on screen. Release the
   mouse button to let go. Turning away, stepping back or leaning out of
   **Inspect deeper** also releases your grip. Once clear of the opening, the
   ball drops onto the belt by that lane’s cushion. If it’s still in
   the channel or doorway, aim at the ball or open door and drag again
   to continue where you left off.
4. Check the opening again. Repeat for each ball or pin, working from
   the opening toward the back of the jam.
5. Once clear, remove any pin propping the door with **E**, put it down
   away from the opening and press **R** to close the door. An open or
   propped door blocks restart.

In Beginner and Intermediate, the return clears as soon as the last ball
or pin leaves the channel. With the door closed and switches at RUN, press
**SET** or **RESET** on each affected lane. You can also try a restart
while blocked. A cold stall trips in four seconds. Heat left in a shared return can shorten the next stall.
Expert and AS cable faults keep the [timed reset](MAINTENANCE.md#ba-and-the-shared-accelerator).

## Graphics presets

The picture has four presets. The first start picks one from the graphics card's name, and the choice
is kept in `user://graphics.cfg`. A preset changes only what is drawn. The physics clock, the machines,
the colliders and the sensors never see it.

| Preset | For | What it switches |
|---|---|---|
| Low | integrated graphics | Plain lamps without area lights, no lamp shadows, no reflections or ambient shadow, drawn at 77% and enlarged with FSR |
| Medium | balanced | Area lights, ambient shadow and one shadowed row over the machines |
| High | a strong graphics card | Two shadowed rows, and the lanes and steel mirror what stands on them |
| Ultra | the best picture | Three shadowed rows, light bounced between nearby parts, 4x edge smoothing |

`tools/run_benchmark.py` measures one or more copies of the project, or several presets, the same way:

```bash
python3 godot/tools/run_benchmark.py --project high=godot@high --project low=godot@low --only graphics --out results
```

After a second `@` stand the instruments to open by number, `ask` for the assistant with one answer after the other, and
`marks` for its marks on all four lanes, as in `marked=godot@medium@ask,marks`. `--cycles` measures whole machine cycles.

Godot can also draw on its own processor core (`--render-thread separate`). On the development Mac this
raised the frame rate while other programs kept the processor busy, but the engine's own documentation
lists known bugs in that mode ([thread-safe APIs](https://docs.godotengine.org/en/4.7/tutorials/performance/thread_safe_apis.html)),
so it is off by default.

## Layout

| Folder | What |
|---|---|
| `scenes/bowling_center/` | `main.tscn`: `BowlingCenter` (`scripts/game/bowling_center.gd`) assembles the lane, the mechanic services, the session, saves, the assistant and the interface. |
| `scripts/autoload/` | `Config` (session settings, CoreData, input map), `EventBus` (the `docs/EVENTS.md` signals plus game-level ones), `ComponentRegistry` (component IDs to nodes: glTF extras metadata first, the sidecar as fallback, never node paths). |
| `scripts/game/` | `LaneController` owns the simulation pairs and scoring. `BowlingLane` connects four machine views and cycles. `CenterBuilding` and `MachinePairAssembly` position the lanes, shared equipment, walkable floors and building. |
| `scripts/bowling/` | Ball, pins, pin deck and pin path, lane sensors (foul line, gutters, ball detector), ball return, bowler controls. |
| `scripts/mechanics/` | `PinsetterView` binds the pinsetter GLB to component state. `MotionDriver` samples linkage poses using shaft travel, `PinsetterCycle` coordinates the cycle between balls and `StuckObject` represents staged obstructions. |
| `scripts/sensors/` | `Ts1JamSensor` reads the actuator arm. `guard_contact.gd` checks physical clearance for the sweep drop. |
| `scripts/interaction/` | `InteractionSystem` (select by the view's centre ray, tools, `perform` -> `LaneController.interact`), `OperatorControls` (STOP/RUN, mechanic stop switch, RESET as operator events), `ComponentStateView`, `ExplodedView`, `DemonstrationService`, `InteractionServices` (installs them). |
| `scripts/highlighting/`, `shaders/` | `HighlightService`: red only for the engine's confirmed cause, yellow suspected, blue repair step, green verified, neutral selected; a thin outline plus a faint tint. |
| `scripts/camera/`, `scripts/player/` | `CameraRig` (collision-aware focus the player can always interrupt), `PlayerController` (bowler and mechanic roles), `ServiceAisle` (the walk from the approach to the rear walkway) and the level service deck, continuous footways, sideways movement, front ledge climb and removable ladders. |
| `scripts/assistant/` | The full assistant: `ChatClient` (streams an answer from the backend over HTTPClient), `EventStream` (its events), `AssistantStream` (one question on its way), `AssistantActions` (the ten approved actions, each with its way back). The basic one: `AssistantClient` (AssistanceFilter snapshot over HTTPRequest, offline fallback), `AssistantCommandValidator` and `AssistantPolicy` (the closed command set of `data/schemas/ai_response.schema.json`, re-checked in Godot with the level's permissions), `AssistantCommandRunner`, `OfflineAssistant`. See [ADR 0011](../docs/adr/0011-the-assistant-inside-the-game.md). |
| `scripts/session/` | `GameSession` (modes and levels), `SessionChallenge`, `SessionIncidentSchedule`, `SaveService` (checksummed slots), `SandboxTools`. |
| `scripts/ui/` | `UiRoot` (mounts the panels, owns the mouse mode and the gameplay input gate), bowling HUD and score sheet, the workstation (`workstation/`), mechanic HUD and action menu, Nexgen panel, assistant panel (`assistant/`), main menu, save/load, sandbox, challenge HUD. |
| `tests/game/` | GUT tests of the game layer (the core has its own suite in `tests/core/`). |
| `tests/run_physics_regression.py`, `tests/baseline/` | Plays two recorded scenarios again, bowling and a repair with a walk around and under a machine, and compares them bit for bit with the stored recordings. The last ones were made on 30 December 2026, after the repair of the pit. About two minutes. |
| `tests/run_regression.py` | The game suite with one process for each script, several at a time, and a comparison with an earlier run. `tests/baseline/suite_before.json` is the result from before the redesign. |
| `tools/` | `setup.sh`, `sync_assets.sh`, `build_app.sh` (the macOS app; preset in `export_presets.cfg`), `capture_views.tscn` (renders the main scene to PNGs for a visual check), `capture_interface.tscn` (the same with the interface), `capture_ball_lights.tscn` (the two red lamps of every lane, one lane for each state), `capture_ball.tscn` (all six balls in every cover, and the oil on one after a throw), `trace_simulation.tscn`, `trace_service.tscn` and `compare_traces.py` (record a seeded run of all four machines, or a repair and a service round, and compare two recordings bit for bit; with `--assistant` all ten actions are shown and taken back meanwhile), `trace_talk.tscn` (the same bowling while questions are asked, for the failure tests), `run_benchmark.py` (frame rates, physics cost and the work of a frame, for one or more versions). |

## How a ball works

1. `Bowler` slides toward the foul line and releases a physical `BowlingBall` (`ball_released`).
   A sliding foot over the line trips the foul sensor (`foul_detected`).
2. The ball has a weight block and picks up oil, both calculated in C++ ([The ball](../docs/NATIVE_BODIES.md#the-ball)). It exchanges linear and angular momentum through contact on oiled boards (`BowlingBall._integrate_forces`), may enter a
   gutter (`gutter_entered`), breaks the ball detector beam (`ball_detected`) and hits the pins.
3. `PinDeck` waits until everything is still and reports the standing pins (`pins_settled`).
   `LaneController` forwards each event to the core and scores the delivery from the pins that
   physics left standing (`Scoring.record_delivery`), then emits `delivery_recorded`.
4. `PinsetterCycle` lowers the guard and follows the selected stroke sequence.
   The sweep pushes deadwood off the deck. Each pin waits for a free shovel,
   rides that shovel until the turn wedges and passes the shark switch once.
   The green belts carry it over the pin table to the first open slot.
   The next ten pins wait in these slots, above the table. They drop into
   the holders when the table is home and its next stroke sets them, so they never ride
   along while the table detects or respots the pins in play. A real GS loads the
   holders earlier. See [the waiting rack](../docs/adr/0007-the-next-rack-waits-above-the-table.md).
   While all ten slots are taken, an extra pin rides on, falls down an overflow sock
   to the pit band and comes up again. See [the pin table](../docs/adr/0015-the-belts-carry-every-pin.md).
5. `BallReturn` selects the struck lane's pit, waits for the detector lock,
   opens one door and runs the ball onto that pair's track and rack. A loose ball
   on a running band or the accelerator rods joins the return without scoring.

See [Physics and validation](../docs/PHYSICS.md) for the controls, service references,
estimates, collision checks and remaining approximations.

Each machine pauses its own moving parts on a stop. A running partner can
still drive the shared accelerator. A power cut stops the affected pair.

## Practice profiles

Choose **Start fault practice** on the title screen to use your saved rates.
To edit rates or pick a lane, press **F6** and select **Start practice**.
The upper-right panel shows current Nexgen codes for all four lanes.
This starts an unscored cycle in Center Operations or the selected Sandbox.
If only 50–59 are enabled for the selected lane, practice starts the
detector test automatically. With a mixed profile, use **Test 50–59** in F6.
Choosing the mechanic role alone keeps Free Bowling fault-free when selected. Each pinsetter has individual
settings. Ball jams and AS cable faults live on the two pair tabs. The settings panel also offers
unscored cycles, a detector test and the session history. See the
[practice guide](../docs/FAULT_PROBABILITIES.md) for examples, seed behavior
and the difference between a jam and an overload.

For an elevator jam, choose **Mechanic Training**, **EJ** and then **Pin stuck
underneath** or **Pin caught at the top**. Either start button stages the pin
without a throw. See [how to free
it](MAINTENANCE.md#free-a-pin-stuck-in-the-elevator). Press **F3** to
see the EC timer. After six seconds without an EC pulse under drive,
EJ stops the lane and switches off the pin light. The sweep stays in place.

For a shark jam, choose **Mechanic Training**, select **EL** and **Pin at the
shark guides** and start as mechanic. A pin sticks out across the entrance to the shark fin. The next
pin presses against it and holds up the white count rod. The lane stops
after five seconds. In F6 practice, a returning pin must reach the guides
first. Other pins wait behind the jam until you clear it and restart.

To try **09** without throwing a ball, choose **Mechanic Training**, select
**09** and **Pin stuck at the station** and start as mechanic. The blocked feed
starts immediately. In F6
practice the clock starts when the transfer to holder 9 is blocked, so the
initial pin travel adds time. Select **Pin timing** before starting. **Training** keeps both checks at 40 seconds. **Manual** gives 01–10 the documented 90 seconds and checks 50–59 at the diagnostic sample. The latter is inferred. Saves include this choice. Press **F3** for the controller type, timing, sensor readings and drive travel. See [per-code evidence and limits](../docs/GS_TRACEABILITY.md).

## How a repair works

All 47 requested codes have service scenarios. See the [Nexgen reference](../docs/GS_NEXGEN_DIAGNOSTICS.md)
for the exact contacts, timers, recovery conditions and edition differences.

An error stops the affected pinsetter and turns off its pin light. The sweep
drops to guard when it can. EJ leaves it in place, and a blocked sweep or
interrupted clearing stroke can prevent the drop. The pins and boards under
the rack remain visible in dim light until the lane runs again. Adjacent
lanes keep their own lighting.

1. A practice event or selected training scenario introduces a component condition. Watch the
   switch, drive or timer that causes an indication. A cold blockage can stop
   ball travel before an overload appears.
2. On Expert, set the affected lane to STOP. The [maintenance guide](MAINTENANCE.md)
   covers access, tools, guard removal and carrying.
3. Inspect or measure the affected part, clear an obstruction or correct the
   condition. `LaneController.interact` and the core check each step.
4. Restore the guards. If you cut power, release any lockout and follow the pair's power prompts.
   Return both switches to RUN and press SET or RESET. A timed retry runs
   with the pin light on. If the condition persists, the code returns and
   the machine and light turn off again.

`test_nexgen_service` works through the controller with real scene components.
`test_procedure_reach` separately checks reach and grabs using player input.
`test_machine_feedback` starts with displaced pins, obstructed mechanisms and
independent SET strokes without selecting an alarm.

## Drive health and service

**F9** opens Drive health in Sandbox and Center Operations. Choose a lane and the table, sweep or distributor. In Sandbox, adjust **Airflow** or **Wear rate** and press **Update**. The machine keeps its position. These conditions work with all random faults disabled.

On Expert, F9 identifies each supply and explains how to test or service it locally with **F → Field service**. Beginner and Intermediate also show automatic drive readings and offer quick bearing service or a single electrical repair at STOP. Multiple open feeds or fuses on one drive require separate repairs at the machine.

To try an overheat, reduce distributor airflow to 0% in Sandbox on Beginner or Intermediate. Follow heat and EC on F3. Restore airflow and let heat fall to 60% before retrying. The [drive health guide](../docs/DRIVE_CONDITIONS.md) covers fuse damage, mechanical service, saves, timing assumptions and the Brunswick references.

## Mid-stroke failures

In Sandbox, open **F9** and arm a table jam at **85%**. Close the panel, press **Shift+F3** and start a **SET** cycle. Watch TS2, the reversal to C and the J2 stop. Compare a **Motor power cut** at the same phase for a braked shaft and missed A return. See [Switch timing and drive failures](../docs/STROKE_FEEDBACK.md) for recovery, controls and numerical assumptions.

## GS-X pairs, clock and Safety Power Controller

- **Pairs.** `LaneController.machine(number)` uses building numbers 1–4.
  Each `LanePair` holds two machines indexed 0 and 1 internally. The primary
  pair keeps the existing scoring interface and EventBus. Use `machine_input`
  to address any machine. Its inputs are logged on the matching pair.
- **Controls.** Each shared cabinet carries left and right STOP/RUN, RESET
  and SET controls and one two-channel display. SET sweeps and replaces
  the last known pattern on that lane. A full RESET leaves that pattern
  available for SET. A new session starts every lane with a full rack.
  A manual cycle skips legacy random draws and leaves pending training
  incidents intact. An applied F6 profile can introduce conditions on the
  mechanisms actually used during SET. Each pair has its own safety controller,
  beam and power domain.
- **Clock.** The game drives the core's time: `LaneController._physics_process` counts
  microseconds and sends whole milliseconds to `LanePair.advance_time_ms` at least every 100 ms
  and before every input (gameplay_assumption: the flush interval), so a replay of the log gives
  the same lanes. `advance_clock(seconds)` is the same path for tests and tools (it passes the
  time in physics-step slices). No physics step runs in between, so a loaded shovel cannot
  follow it as it follows real frames; `clock_running = false` holds it. Scene motion that must stay on
  the core's clock moves on `LaneController.game_time_passed`, never on its own frame delta.
- **EC pulses.** One source per lane, "about every 2.5 seconds" (bb_osm_47_902735_000 p.1-10, Pin
  Elevator) while the lane's elevator turns (store `elevator.assembly` operational_status
  "running"). Lane 1: its animated chain (`ElevatorDrive`) attaches itself
  (`LaneController.attach_ec_chain`), moves on `game_time_passed` and sends `elevator_pulsed` each
  time a shovel enters the EC switch's window. For lanes 02–04 the core
  tracks pitch and phase and the rendered elevators follow that clock.
  Both the pitch model and the live drive stop with their machine.
- **Safety Power Controller** (bb_om_47_902005_gbr p.15-17, p.35, p.38): world controls in
  `OperatorControls` for the main power switch (turns a quarter turn), the lockout device (the
  K shortcut or the lockout action on the switch, only with the switch off), the
  emergency stop (pushes in 6 mm), the photosensor restart and the blue restart buttons. The
  LEDs (green Restart Photosensors, yellow Ready For Restart, red Power On) are the core's
  (`SafetyPowerController.leds`), shown with emissive overrides (`LanePairView`). The photo sensor
  beam runs between its two lenses. On Expert, a player crossing it is reported by
  `SafetyBeamSensor` as `switch_changed(safety_controller.safety_photosensor, true)`. The
  interlocks read closed (no door or masking-unit geometry moves yet).
- **Power loss.** Without Nexgen power both displays are dark and both machines are
  `powered_off`. Restore main power and follow the rear panel prompts for PHOTO RESTART
  and the blue RESTART. For each lane showing PF (`power_failure`), move the front
  STOP/RUN switch to STOP and back to RUN. If already at STOP, move it to RUN.
  With the rear switch also at RUN, press SET or RESET to start that lane.
- **Saves.** Version 2 keeps the original pair log, deliveries, seed,
  settings and EC phases and adds the second pair log and phases. Older
  version 2 saves can omit the second pair. The second pair starts at home.
  Version 1 lacks the clock records required for replay.

## Decisions (gameplay_assumption unless cited)

- `PinsetterCycle` uses the first-ball detection and single-detect second
  ball charts in the operations manual, Figs. 4-6, 4-7, 4-9 and 4-11.
  The game's score mask selects the pattern for foul and bonus deliveries.
  The driver measures travel during each command. See [stroke feedback](../docs/STROKE_FEEDBACK.md) for how the controller samples travel, launch resistance and staged test strokes.
- `respot` is a Track 3 motion name: the table lowers with the gripped pins and leaves the pin
  holders up (`MotionDriver.MOTION_GROUPS`).
- The pinsetter table's colliders are on `PhysicsLayers.TABLE` and carried pins on
  `CARRIED_PIN`; free pins collide with neither. The table GLB's convex hulls enclose the space
  each set pin stands in, so a set pin would be knocked over by its own holder as the table
  rises; the table moves pins only by carrying them. A finer table collider from Track 2 would
  remove this exception.
- The rolling ball uses a continuous collision surface across the approach, lane and deck
  to avoid bouncing at mesh seams. Pins and players still use the original floor colliders.
- The pit band normally takes a pin when it falls 0.15 m below the deck.
  A settled pin bridging the gutter lip beyond the deck can also feed.
  The lifting run uses actual shovel travel. Handovers are guided.
- `NexgenCycle` samples A–D, G, SM, ST, OOR and holder contacts in stroke
  order. TS1 also uses the actuator arm lift from `Ts1JamSensor`.
- The sweep moves scoring pins toward the pit and filters them out on the return
  stroke. Balls contact the board in both directions. The board is open steelwork, parked
  and powered: the opening above the plank stays clear.
- A new game is allowed only after the tenth frame (`LaneController.new_game`); no throw is
  accepted after it until then.
- Highlight precedence: confirmed > selected > repair step > verified > suspected (SPEC section 15
  gives the colours, not the order). The outline grows with view depth so it stays a few pixels
  wide near and far.
- The interface is built in code (`scripts/ui/`, no `.tscn`), and the main menu opens at start.
- J2 has two paths. A live bind on the rising table moves the TS2 lever and
  commands reversal until C closes or 1.5 seconds elapse (OSM p. 2-14).
  A stationary training case can stage an object between holder 7 and the
  distributor station. This staged pose keeps the object within reach.
  The carriage returns home after clearing and restarting. A height or spring
  condition deflects the lever. A wiring fault can trip it electrically.
- The J2 objects are boxes and a lying pin shaped for the gap, not Track 2 assets.
- `tests/game/test_procedure_reach.gd` collects the distinct diagnostic and repair
  targets and actions for all supported codes. The test uses the loaded scene and
  mechanic input to approach the lane 01 components, select them with **E** and,
  where needed, reach a fitting through **F → Mounted parts**. It checks access
  separately from the procedure validator's tool, step and safety rules.
  For staged P0, 75 and 01–10 faults it also checks the Expert stop requirement
  and the grab that frees the pin.
- `tests/game/test_auxiliary_service.gd` also checks every service target
  on lanes 02–04, hands-on station work on all three, the guard and elevator
  on lane 04 and the second pair's cabinet.
- The routes include the rear floor, service aisle, ramp by the table, ladder,
  accelerator platform, frame rail, distributor and catwalk at the electronics.
  The game has a fixed masking unit. In the real operator manual the mask can
  lift (OM p. 36). The game's 0.41 m prone body can crawl below the mask,
  sensor beam and parked table. Crawling under the beam leaves power unchanged.
- Wiring uses pick-only mesh colliders on `PhysicsLayers.PICKABLE`. They let the
  mechanic select cables without blocking movement. The Nexgen display can be
  read within the 6 m pointing range.
- The Nexgen front cover (`NexgenCover`, Track 2's `nexgen.assembly__mesh_01`) closes the box: with
  it on, nothing inside is under the dot. Taking it off changes no core state. While it lies off the
  box the mechanic cannot go back to bowling; a lane reset, a load or a role change while carrying
  it puts it back on.
- Captures of the crawl, the PCB, the accelerator platform and the linkage:
  `tools/capture_reach_routes.tscn` (windowed; usage in its header).
- Set tools down on a floor, a bench, a shelf, the rear walkway or a maintenance
  platform. A lane reset or load returns every tool to its original
  bench spot, frees loose debris, and leaves the hands bare. A change back to bowling
  fetches a hand-placed delivery outside the pit unless it has hit a sweep.
  The return accepts a ball placed on its running belt. While the cycle waits for pins the mechanic holds or left out, the
  mechanic HUD and the bowling HUD's status line say the machine is short of pins (N missing).
  Clearing a stuck object (the grab or the action menu) is reach-checked against the object
  itself, not its assembly's bounds.
- The stop-first warning inside the running machine is a two-line banner at the top (the line
  and its citation; the documented step is its tooltip when a free mouse hovers it).
- Esc closes the topmost thing first: an open panel, a manual page or the part list in the assistant,
  the assistant, the close-up, then opens the menu.
- `CenterBuilding` encloses the room and provides the floors and fallback slab.
  The lane centres are 1.860 m apart within each pair and 1.660 m apart across
  the division between 02 and 03. Only the two paired centres have accelerator
  platforms and removable ladders. See [maintenance geometry](MAINTENANCE.md#pinsetter-spacing)
  for measured clearances and simulation assumptions.
- The service aisle's inner edge is measured from the lane and the machine only: Track 2's rear
  walkway is wider than the lane and used to push the aisle guard 0.8 m away from the approach,
  leaving a gap with no floor.
- The 7.510 × 0.380 × 0.052 m control-side span sits 0.60 m above lane level.
  Two catalog-length 3.380 m sections flank a 0.140 m bridge and connect
  to a 0.610 m extension at the service aisle. The sweep boards park below
  the tread. On all four boards, players, pins and balls meet the same open
  steelwork. `test_service_catwalk`
  checks the full crossing, the aisle climb, the division cap and clearance
  through a delivery on lane 01.
- A ball scores only pins that stood on the deck when it was released: pins the machine holds
  (gripped, in the holders, on the path) during a cycle or a stop are never pinfall. No throw,
  premature or not, is accepted after the tenth frame, and loading a finished game puts a full
  rack on the deck.
- Hands-on selection and actions use a 1.1 m reach from the player's eye.
  Zooming the camera leaves this limit unchanged. The playable lane's
  STOP/RUN, rear stop switch, SET and RESET can also operate remotely through
  the Nexgen panel. Other lanes' controls and both Safety Power Controllers
  require the player to be within reach.
- The rear elevator guard comes off and goes back on only through the hands, whichever way the
  action is chosen (its handles or the action menu): a removal needs free hands and brings the guard
  into both hands; a reinstall needs it carried to within arm's reach of its mount. A carried guard
  stays above the floor when the mechanic crouches; it is not lifted lying down.
- Lifting a ladder requires free hands and an unloaded ladder. Stand or crouch off the ladder
  before lifting it. Each ladder has its own mount and saved position.
- The assistant's show_info, show_repair_step and show_doc_reference are shown as cards in the
  assistant panel, built from `data/` and the level's snapshot; a request nothing can show is
  reported as skipped, never as shown. An answer still in flight when the level, session or lane
  changes is dropped, and assistant highlights go when the level changes or a case closes.
