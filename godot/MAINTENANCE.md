# Pinsetter maintenance

## Playing the route

1. Switch to mechanic with **M**. Walk down the left service aisle to the rear grating.
   Stop and isolate the simulated lane before maintenance. On the active pair, the
   game checks the affected lane's isolation state before allowing a ledge climb.
2. Face a rear ladder with empty hands. Press **Space** to climb. The normal body
   stops at the passage entrance. At the [entry prompt](build/Previews/Toggle-Sideways.jpg),
   press **B** once. Follow the plate with WASD. Look freely with the mouse.
3. Turn onto the numbered front catwalk. The **Sideways Movement** indicator stays
   on through the corner. To descend, walk over the stripes toward the blue panel.
   Once on the lane, hold **C** and tap **Z** to crawl underneath.
4. Return to the opening and look at the red lip. Press **E** for **Climb Up** with
   both hands free. From a crawl, look up. From a crouch or standing, look down.
   If you entered from the lane in normal mode, turn sideways at the prompt first.
5. Take another passage back. Normal walking resumes as soon as the full body fits
   on the exit landing. Face the rear aisle and press **Space** to descend. The short
   red steps at lane 01 also connect the catwalk to the side aisle.

To change **Toggle Sideways Movement**, select the key below Field of View in
the [main menu](build/Previews/Controls.jpg). Press an unused key. **Esc** cancels
and **Reset** restores **B**. The game saves the binding in `user://controls.cfg`.

### Accelerator service in the simulator

1. In Sandbox, choose **Generate a fault → BA → stuck_object → ball_in_accelerator**.
   Use **Inject now** for one ball, or **Force next** and bowl to lodge the delivery behind it.
2. Set the affected lane to STOP and switch main power off. Wait until the drive
   and return have stopped. The HUD explains any condition blocking pickup.
3. At ladder **01 / 02**, aim at a rung and press **E** to remove the ladder. Turn
   toward clear floor behind the grating, then press **E** to lay it down.
4. Crouch at the channel. Aim at a ball and use **E** to pick it up. Turn toward
   open rear flooring and use **E** again. Repeat for each remaining ball.
5. Crouch and aim at the parked ladder. Use **E** to retrieve it, face its marked
   mounting position, then use **E** to install it.
6. Restore main power, restart the photosensors and safety controller, then switch
   both lanes through STOP to RUN. Return to the approach before switching to bowling.

The game simulates a shared accelerator for lanes 01 and 02. Either can own the fault.
The existing scenery for 03 and 04 supports maintenance navigation. Those lanes have
no independent operating accelerator. The safety conditions here describe game logic.

## Geometry and movement

Dimensions are in-game metres. The lane centres are at x = 0, 1.94, 4 and 5.94.
The simulator's body proportions, speeds and reach are gameplay assumptions.

| Feature | Measurement |
|---|---|
| Front catwalk | 8.992 long × 0.380 wide × 0.052 thick, one continuous red plate |
| Catwalk edges | Machine side z = −17.232, panel side z = −16.852 |
| Opening toward the mask | 0.504 clear, leaving 0.204 beyond the turned body's depth |
| Paired passages 01/02 and 03/04 | 0.2878 between frames, 0.2778 plate, 0.260 between toe boards |
| Unpaired passage 02/03 | 0.4678 between frames, 0.4578 plate, 0.340 between toe boards |
| All three plates | 3.268 long × 0.052 thick. Walking surfaces at y = 0.600 and undersides at 0.548 |
| Clear strip | 2.248 long, with 0.120 transitions at both ends |
| Full-width ends | 0.420 landing at the ladder and 0.360 turning area at the catwalk |
| Shared housing | 0.0303 below the flooring and 0.003 below the machine frame |
| Removable ladders | 0.2598 wide at paired passages, 0.360 at 02/03. All are 0.055 deep with a 1.032 rise and four rungs |
| Normal body | 0.60 diameter, 1.66 standing height or 1.10 crouched |
| Sideways body | 0.52 across shoulders, 0.25 deep beside a shared drive and 0.30 deep on other treads |
| Prone body | 0.40 diameter × 0.45 high on open ground. On a side between machines, the depth follows the passage and the height stays 0.45 |

### Pinsetter spacing

From the rear aisle, 02 and 04 are on the left of their respective pairs.
Each moved 60 mm toward the stationary 01 or 03. The translated parent carries
the pinsetter, supports, electrics, collision bodies, headpin, pit, lane and
approach. Moving the machine alone would shift its pin holders, sweep and
distributor off the deck. The lane widths, lengths and 4 m pair spacing are unchanged.

| Measurement on 01/02 and 03/04 | Before | Now |
|---|---:|---:|
| Lane and machine centre spacing | 2,000 mm | 1,940 mm |
| Frame faces | 347.8 mm | 287.8 mm |
| Diamond plate | 337.8 mm | 277.8 mm |
| Clear tread | 320 mm | 260 mm |
| Outside of ladder rails | 319.8 mm | 259.8 mm |

[Compare the same camera views](build/Previews/Spacing.html) or open the
[previous](build/Previews/Pair-Before.png) and [current](build/Previews/Pair-After.png)
rear views of 01/02. The [03/04 passage](build/Previews/Pair-03-04.png) uses the same dimensions.

The earlier inboard frame extensions of 01 and 03 remain fixed. Each shared
accelerator stays 0.90 m from its odd lane's centre. The opposite pit floor
clears the accelerator box by 21.1 mm and the first pit floor by 11.4 mm.
This limits further movement without modifying the pit geometry. At the
drive rim the gap between the machines narrows locally to 275.4 mm.

Plates follow the measured frame faces with a 5 mm joint on each side. The
centres of the plates and removable ladders move from 1.03 and 5.03 m to
1.00 and 5.00 m. The 02/03 landing follows the new midpoint at 2.97 m.
Its full plate fills the extra 60 mm between the pairs. Its usable strip
and ladder width stay the same. Each ladder lands 0.12 m onto the tread.

### Traversal and free look

Only the assigned key starts sideways movement. It works at a route entrance with
the mechanic grounded. The body changes from a capsule to a rounded convex shape
after a clearance query. The earlier 0.30 m depth exceeds the new frame gap.
The mechanic tucks their elbows to use a 0.25 m profile beside the shared
drives. This leaves 5 mm on either side between the paired toe boards.
The 0.30 m profile leaves 20 mm per side on 02/03. Shoulder span and height
are unchanged. The player can cancel on
the landing while there is room. Once inside, pressing the key gives **No room to turn**. The controller remembers entry
so standing still at the first prompt cannot immediately turn the mode off.

World movement and the tread footprint determine shoulder alignment. At a junction
the body turns through 18 collision-checked increments over 0.15 s. Mouse look
changes the view independently. Sideways speed is 1.05 m/s standing or 0.75 m/s
crouched. The mode stays active across connected narrow paths and restores the
regular capsule only at a clear exit. Between posts the mechanic can lie on one side
after a clearance check. On the lane the normal prone capsule still applies.
The selected stance persists for the climb when there is no standing room.

The player walks off a fixed edge under normal gravity. The front gap stays open
throughout. At rest, the checked body can touch a surface without adding the motion
margin again. Moving sweeps retain the 0.001 m margin and the hull retains its
0.002 m convex margin.

### Returning from the lane

The interaction uses the existing view ray and key binding. The red lip must be
visible, within the 0.75 m arm reach of the tucked position and above a grounded
player. Two handhold rays, two footing rays and a swept crouched profile check
the route. The 1.05 s action braces, pulls up, steps over and plants the feet.
Both gloves track the lip in world space as the player looks around. The controller
checks each movement against the live world and stops on unexpected contact. A
low ceiling keeps the player crouched until there is room to stand. The original
ladder, general mantle, ball and repair interactions retain their own controls.

## State and recovery

- Each ladder owns its installed transform and one of three states, installed,
  carried or detached. Carrying removes world collision and climbing access. Placement
  checks its whole footprint against the floor, grating, walls, objects and other
  ladders. An installed ladder cannot be removed during a climb.
- Saves store ladder IDs, states and parked transforms. Loading a carried ladder
  reconstructs the hand assignment. Older saves default to installed ladders.
- An accelerator sensor distinguishes a passing ball from one at rest for 0.4 seconds.
  The return can lodge the bowler's own delivery behind another ball. The same bodies
  move from the channel to the hand and back to physics on clear flooring.
- A held ball is pending until placement. The last placement checks for other bodies.
  Reset and direct obstruction-clear commands cannot remove a lodged ball. Power
  restoration checks for a ball rolling back in and for the ladder at its mount.
- Partial-service saves preserve the remaining obstruction and parked house balls.
  A ball held during a save resumes in the channel. The delivery follows the existing
  return and rack lifecycle. Starting a fresh session rebuilds the scene.

## Files changed for paired spacing

Paths are relative to the Godot project.

| File | Change |
|---|---|
| `scripts/game/center_building.gd` | Places complete lane roots at paired centres and finds the nearest lane. |
| `scripts/game/center_finishes.gd`, `shaders/lane_centers.gdshaderinc` and its UID | Share the paired offsets across materials. |
| `shaders/lane_finish.gdshader`, `shaders/masking_art.gdshader`, `shaders/catwalk_tread.gdshader` | Centre boards, reflections, panel art and arrows. |
| `scripts/player/service_catwalk.gd`, `scripts/player/catwalk_mantle.gd` | Align markings, supports and the isolation lookup with the new centres. |
| `scripts/player/maintenance_passage.gd` | Fit the clear tread, ladder and plate between the actual frames. |
| `scripts/player/sideways_stance.gd`, `scripts/player/player_controller.gd` | Add the tucked profile and validate transitions at landings and turns. |
| `tests/game/test_accelerator_layout.gd`, `tests/game/test_maintenance_routes.gd` | Check machine roots, pit clearance, frame contacts, stance and traversal. |
| `tests/game/test_removable_ladder.gd`, `tests/game/test_ba_scene.gd` | Check the narrower ladder and target the parked ladder at its revised rail position. |
| `tests/game/test_service_catwalk.gd`, `tests/game/test_bowling_resets.gd` | Exercise drop positions and neighboring lane bounds at their current centres. |
| `MAINTENANCE.md`, `README.md` | Record dimensions, controls and verification. |

## Verification

All 837 automated tests passed. Godot 4.7.2 ran 312 gameplay tests across 45
scripts with 23,808 assertions and 273 core tests. Python ran 163 backend,
42 contract and 47 asset-tool tests.

In both paired passages, probes every 50 mm detected direct contact with
the pinsetter frame for both the normal capsule and the 520 mm crosswise
shoulder profile at all 108 positions. The 250 mm profile cleared every
collider. Twelve additional trips with centred and 10 mm off-centre starts
passed. At one exit a 7 mm step away from the cabinet allowed the body to
expand. A delivery completed 1,740 physics ticks with no contact between
the active mechanism and the paired plate or its supports.

The [39-second walkthrough](build/Previews/Maintenance.mp4) shows the normal
body stopping at the entrance, manual activation, the [narrow passage](build/Previews/Footway.jpg),
a drop under lane 02, the [return climb](build/Previews/Grip.jpg) and descent
via the middle ladder. The recording uses scripted input in Godot with Metal.

| In-engine check | Result |
|---|---|
| All three walkways | Continuous footing sampled across the tread at intervals of at most 5 cm. Normal walking stopped at each entrance. |
| Traversal | Walked forward and backward, turned at the catwalk, looked around independently and returned to normal at clear exits. |
| Four lanes | Dropped, crawled under each machine, climbed back up and returned to the rear aisle. |
| Keyboard | Rebinding B to Y updated the prompt and working key. Saved bindings, cancellation, conflict handling and reset passed. |
| Service | Removed and parked the ladder. Two separate ball pickups and placements cleared the jam. The game allowed power restoration after reinstallation. |
| Mac application | Release export, signature verification, headless startup and Metal launch passed. |

The control is keyboard-based. Physical gamepad input and extended manual play
were not tested. Functional jam servicing remains limited to the existing active
pair, 01/02. Both pairs support navigation.
