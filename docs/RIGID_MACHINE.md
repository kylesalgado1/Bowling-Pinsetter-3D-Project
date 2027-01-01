# Rigid-body machine

The playing lanes use Godot Jolt at 120 Hz. Each lane owns 22 pin bodies. A pin's state and station number record where it was observed or which grip supports it. Changing that record cannot straighten the pin, select a trajectory, or set its velocity.

## What drives the motion

| Assembly | Driving mechanism | What can go wrong |
| --- | --- | --- |
| Delivery | A force-limited grip lifts the ball off the rails. The sliding foot has its own mass and foul sensor. Release applies a linear impulse and a wrist impulse at the measured grip. | Hardware can interrupt pickup. A stalled grip lets go. |
| [Pit board](../godot/MAINTENANCE.md#kick-the-pit-board-in-the-simulator) | A thrown ball and a kick from behind apply opposite impulses about the same damped pivot. The cushion can also yield under sustained pressure from a jammed pan. The contact height determines leverage. Jolt resolves contacts against the swinging board. | Only a ball or pin within the swing can be struck. A jam can survive the rebound. |
| Pit and elevator | Belt friction rolls the pins onto a slotted ramp. The load on the sheet selects the chain reduction. Springs and dampers transmit chain force at each pan axle. A cam follower turns the pan against gravity and the pin’s weight. Excess load lets the pan fold and the drive slip. | A pin can miss the pan, tip off a loaded pin, fall back to the band or wedge against the frame. |
| Rear access | The guard slides under a two-handed pull against rail resistance. The lower access shutter follows the displacement of the locks. A sill supports pins at the comb. | Reversing the pull takes time. A pin can catch on the sill or against the next pan. |
| Sweep | Gravity, hinge damping and applied torque determine the guard angle. A crank and connecting rods drive the carriage. The hand and the powered return act against the same hinge load. | A released guard can fall back against a trapped pin. The parked blade needs drive torque to rise again. |
| Top cam and shark | The cam turns the pan. The pin rolls over its lip onto turning wedges, rollers, the count rod and a hinged blade. A sliding solenoid linkage has its own mass and force-limited bearing. | A skewed arrival can take the opposite branch, miss the rod or stall at an idler. |
| [Distributor](../godot/scripts/bowling/distributor_layout.gd) | Green belts carry every pin: forward on an inner lane, round the front and back on an outer lane. The flap of an open slot stands up between the cords and pushes the pin off. It falls onto the retaining bow, and its weight lowers the bow and the flap. A pin that finds no open slot rides on into the overflow chute ([ADR 0015](adr/0015-the-belts-carry-every-pin.md)). | A pin can slide on a stopped belt, spin, lie across a slot or hold up the next pin. |
| Setting table | The bow swings away under torque. Gravity drops the pin from the slot onto a saddle. Independent spring jaws close on the neck. A Jolt joint at the measured grip point transmits the load. | A single jaw cannot secure a pin. The pin may slip during the swing or miss a moving table. |
| Overflow | Gravity and collisions with the chute and sleeves govern the descent. Removing support wakes a sleeping pin. | A blocked sleeve can retain a pin. |
| Hand and sock chute | The glove follows the measured grip. A bounded force and wrist torque move the body. Along a straight pull the hand brakes for the end of the free way, so a long pull reaches its full speed. The hand releases a pin at the actual sleeve opening. | A blocked grip can lag behind the player. Released objects keep their velocity and spin. |
| Ball return | The accelerator grips a rolling ball. It coasts on continuous rods, climbs between loaded rollers and slows against rubber guides. The outlet switch leaves the ball free to settle on the rack. | A ball can rebound off a closed door, stall on the track or hit another ball. |
| Accelerator service | Mouse movement shifts a spring grip along and across the rails. The hand supports the ball’s weight and can exert up to 155 N. Jolt resolves translation, spin and contact throughout the pull. | A second ball can push a loose ball across the belt. A fixed obstruction resists the pull. Letting go removes the hand force and preserves momentum. |

### Following a return

Each pair shares a passage. The second ball leans on its closed door while the first ball is still between the rollers. Passage clearance comes from the position of the first ball. A spring and a damped hinge bring its door back to the stop.

The [return controller](../godot/scripts/bowling/ball_return.gd) measures position along the rods to read switches and locate contact surfaces. Jolt integrates the sphere's motion. During normal operation a return leaves the ball dynamic through pickup and braking. Starting a new session and retrieving an out-of-play ball are separate placements.

The [paired return tests](../godot/tests/game/test_pair_service_visuals.gd) compare body transforms before and after each machine update, separately from the physics step. They also check support under each parked ball. The [reload tests](../godot/tests/game/test_ball_return_reload.gd) check that momentum survives a save, including sideways velocity and spin.

The [ten-pin deflection tests](../godot/tests/game/test_pin_slip.gd) track the original number 10 from a live rack. A pin on the band lies below the key, and a ball cannot press it through a pin. A pin that falls off the deck can hit it, and then only the lock keeps the door shut. The hinge and the opposite door still govern the opening. If the ball stalls against a pin between the rods, the contact loads the drive. The same bodies remain available for the repair.

### Detector plates and service previews

The detector plate and its switch finger ride with the table shaft. They unload as the rising table clears the pin. Finishing or reloading the stroke leaves them at rest during the sweep.

The [service preview](../godot/scripts/interaction/demonstration_service.gd) builds a translucent copy with its own motor, actuators and guard hinge. It uses the same [linkage geometry](../godot/scripts/mechanics/mechanical_linkage.gd) as the lane. An example impact drives the preview of the pit board through the same damped hinge as a live ball. The imported records identify mounting axes, limits and rated periods. Rendering frames alone cannot advance the mechanism. The preview has no collision layer and cannot push a live ball or pin.

## Modeling limits

The rig supplies mounts, dimensions, travel limits and motor periods. The controller operates motors, switches and solenoids. The shaft angles and chain travel are constrained mechanical coordinates. A [spring and damper](../godot/scripts/mechanics/shaft_link.gd) transmit force and torque to each moving link. The link carries the collision shapes and the visible steel. A blocked link can lag behind its bearing and an impact can deflect it with the motor off.

The [belt drive](../godot/scripts/bowling/belt_traction.gd) uses Jolt’s normal impulse and relative velocity at each contact. Friction changes the load's motion and the speed of the pulley. The gray pit belt travels toward the elevator. Its one-way bearing can hold the sheet still under overload and takes any impulse that would drive it backward. A pin can still bounce, roll against the belt or fall off a shovel. Fixed structure and guides stay in place. Flexible belts, chain links and fasteners share mechanical coordinates, geometry and mass.

The [belt profiles](../godot/scripts/bowling/belt_profile.gd) follow the loaded run, both pulley wraps and the return. The gray band has a 5 mm section, rolled edges and a single angled splice. The green distributor uses [12 mm round cord](https://brunswickbowling.com/bowling-centers/equipment-parts-supplies/center-maintenance/parts/gs/polycord-12mm) with matching pulley grooves. The game keeps the gray cover and green cords and estimates the surface wear, seams and dimensions of the supporting hardware. The belt shaders measure distance along each loop in metres. The marks travel with the shaft and the loaded surfaces flex with the tension solver.

At the distributor, all belts run together. The controller only turns the guide of the shark to the left or the right. Both shafts have inertia and a torque limit. The moving tread shows the distance each shaft has turned, including while the drive coasts down. The [slots](../godot/scripts/bowling/distributor_pocket.gd) hang beside and below the belts, above the holders. Their bows and flaps turn on fixed hinges, and springs and linkage act on the hinges only. No part follows the pin along the route, and nothing can shut a lane.

### Lifting a crowded rack

The [elevator drive](../godot/scripts/mechanics/elevator_drive.gd) measures weight from the upward contact impulses on the pit sheet. A braced pin can contribute at most its weight to this measurement. A damped pressure plate engages a 2.10× speed ratio above 39 N. The change takes about 0.39 s. The chain reflects the extra load back to the motor. The pressure must drop below 2 N and the pans must unload before the clutch releases. The ratio and pressure survive a save. The idle pitch interval remains 2.5 s.

When the clutch engages, the outer rollers direct friction 25° inward on the last 330 mm of sheet. The central 80 mm stays straight. The pan cam progressively loads the follower earlier in the pickup stroke. A pin riding on another can fall back and meet a later pan. All support comes from contact. A beam, a slot request or an entry in the inventory cannot lift a pin.

A [directional lining](../godot/scripts/bowling/elevator_pan.gd) covers 30 mm of the centre guide, starting 40 mm above its lower edge along the incline. A sliding pin bends the fibres on the way down. Their resistance depends on the local slip and the normal impulse. Friction can reduce this slip to zero. It cannot reverse it. A [four-lane comparison](../godot/tests/game/test_elevator_guides.gd) checks the lined and bare steel with matching ascending and descending pins.

The [feed clutch](../godot/scripts/bowling/pin_belts.gd) reacts to pressure at the throat and drag on the belt. A rising pan shifts the short ramp into low gear. The outer rollers spread a pile to take pressure off the comb. They guide light loads inward, also the last one or two pins of a pile, and keep a forward component in both positions. The flares beside the comb are plain steel and drive nothing. The clutch feels what leans on them. Continued resistance winds up the clutch over up to 48 mm of extra cam travel. Another 55 mm of the sheet then transmits pressure from a pin braced against the lip. A second spring brings the rollers inward to separate pins braced across the opening. A braked chain cannot wind up the spring. A loaded pan passing the lever releases it. A ball at the cushion keeps priority over the pin feed.

The flares reach the side walls, as the manual asks of the feed deflectors (OSM p. 5-15). On the side of the ball door the flare runs behind the ball cushion, and its foot ends at the side wall there. A pin that lies beside the door can then pass under the cushion to the shovels, behind a ball that waits at the door. The manual describes this way for the pins (OSM p. 1-6). A thin plate fills the space between the cushion and the door, where the machine has the protector ring of the ball door (OSM pp. 5-8 and 5-9). With the old flare, which stood in front of the cushion, a pin could hook its end in that corner and lie across the closed door. The plan and height of the flares and the size of the plate are estimates.

At each wall the last 60 mm of belt width senses load over the full 520 mm gathering section. A pin can lean against the wall with its neck under the cushion and still press on the sheet farther upstream. The centre of the sheet continues to drive straight toward the elevator.

The [shovel follower](../godot/scripts/mechanics/elevator_flight.gd) yields as the axle bushing takes load. A short impact can tip the pan and let a second pin fall away. Under sustained pressure a second spring increases the available torque on the straight guide. Its roller engages 15 mm past the end of the lower ramp. A folded pan or an axle with 7 mm of overtravel above the lower sprocket can also press the cushion linkage. Neither spring moves a pin directly. The aligners retain the original opening, with 0.4 mm of rounding on the contact edges.

Past the lifting run a shovel carries nothing. If a body holds it back there, the drive measures how far it lags behind its bearing on the chain. The clutch starts to slip at 3.2 mm and lets go at 6 mm, the same values as for a load on the way up. A pin under the elevator or in the top rear corner therefore stops the chain, and the controller misses the EC pulse ([ADR 0016](adr/0016-a-stuck-pin-stops-the-elevator.md)). The last eighth of the lower bend belongs to the next pickup and is left out.

The spring rates, grip, guide dimensions and motor limits are estimates. The pit board has four degrees of travel each way and a 32 N·s kick. The full machine can still jam. Explicit resets, staged service faults and restored saves can place inventory. Picking surfaces for the mouse are separate from the physical contacts.

## Verification

Run the Godot project with the native extensions installed. With the Godot executable in `GODOT`, run the following commands from the repository root.

```sh
"$GODOT" --headless --fixed-fps 120 --path godot -s addons/gut/gut_cmdln.gd \
  -gtest=res://tests/game/test_demonstration_service.gd \
  -gtest=res://tests/game/test_bowling_resets.gd \
  -gtest=res://tests/game/test_delivery_physics.gd \
  -gtest=res://tests/game/test_pin_slip.gd \
  -gtest=res://tests/game/test_rigid_machine.gd \
  -gtest=res://tests/game/test_native_pickup.gd \
  -gtest=res://tests/game/test_belt_profile.gd \
  -gtest=res://tests/game/test_native_flex_belts.gd \
  -gtest=res://tests/game/test_band_impact.gd \
  -gtest=res://tests/game/test_natural_feed.gd \
  -gtest=res://tests/game/test_shovel_load.gd \
  -gtest=res://tests/game/test_rigid_shark.gd \
  -gtest=res://tests/game/test_rigid_transfers.gd \
  -gtest=res://tests/game/test_transfer_impact.gd \
  -gtest=res://tests/game/test_live_ball_pull.gd \
  -gtest=res://tests/game/test_native_jaws.gd -gexit
"$GODOT" --headless --fixed-fps 120 --path godot res://tools/benchmark_pit.tscn
"$GODOT" --headless --fixed-fps 120 --path godot res://tools/benchmark_pit.tscn -- --full-rack
```

The stacked-pin test checks for direct support, an actual fall back onto the belt, then pickup by a different shovel. A stopped-axle test applies an impulse to the tray and measures its deflection and recovery. The [distributor tests](../godot/tests/game/test_rigid_transfers.gd) follow the same pin through belt contact, support at the bow and jaw closure at each of the ten stations. They also check a power cut, a physical obstruction, a restart, and that only the bows and flaps can move, each on its fixed hinge.

The accelerator tests pull two balls through each mini door and check the contact and motion of both spheres. They also check that a fixed obstacle stops the grip, reversing takes time and releasing a moving ball preserves momentum.

The [four-lane benchmark](../godot/tools/benchmark_pit.gd) tracks the 40 original standing pins and all 88 body IDs through simultaneous SET cycles. A beam 550 mm above the belt checks spacing independently of the shovel records. The benchmark measures movement during the machine update at the base, middle and tip of every pin. It also compares each pin’s centre of mass displacement against its velocity during the Jolt step to detect large penetration corrections. When a fast pin hits a slower one during a continuous collision check, both velocities can change late in the step. The benchmark uses the pre-impact and post-impact velocities of each body if the two exchanged a contact impulse.

The default test allows 6,000 ticks, or 50 simulated seconds. The last original pin crossed the beam at tick 4,024 (33.53 s). All four exchanges finished at tick 4,700 (39.17 s). No double loads or jumps were recorded. Watch all four lanes (`godot/build/Elevator40.mp4`, a local build file) or see the conveyors up close (`godot/build/Conveyors.mp4`, a local build file).

The optional `--full-rack` run allows 16,800 ticks, equivalent to four revolutions at 14 pans per chain and the unloaded 2.5 s interval. Append `--settle-ticks=51` to start with the chain farther around its sprockets. The default is three ticks. All 22 starts completed, with 880 single lifts and landings. 15 of 22 starts lifted all 40 within 50 s and 13 completed the entire exchange within that time. The slowest exchange took 67.17 s. See the build report (`godot/build/PhysicsChecks.md`, a local build file) for each result.
