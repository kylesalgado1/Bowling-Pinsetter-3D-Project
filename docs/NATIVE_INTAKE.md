# Pit intake, flexible belts and holder jaws

> See [Rigid-body machine](RIGID_MACHINE.md) for the current simulation. This document includes earlier guide models and benchmark results from before the transfer changes.

Start Sandbox as a mechanic. Open **F3**, change lanes with **F2** and select a pin with **F7** or **F10**. Outside Expert, the two belt rows report the largest sag on the lane, the tension in that strip or cord and the local difference between drive and belt speed. A pin with a spot number also shows the matching holder. Read the two clearances from the shaft centreline in millimetres and the two pad forces in newtons. An asterisk marks an obstructed arm. Use **]** to step one physics tick and **\\** to resume.

![F3 after a two-pin obstruction was cleared, showing both belt readings and the forces at holder 05](images/gs-physics-holder.png)

## What moves a pin

* **At a red plate.** The [kick action](../godot/MAINTENANCE.md#kick-a-red-elevator-plate) selects one plate on one lane. `GsPickup::deflector_impulse` finds the closest profile ring and uses the velocity and effective mass at the contact to compute linear and angular impulses. The impulse adds to the motion of the pin already touching the upright or its sloped foot. Jolt resolves its flight and the belt must regain contact to pick it up again. The plate stays fixed.
* **Rolling on the sheet.** [PinBelts](../godot/scripts/bowling/pin_belts.gd) measures the actual contacts under each pin and ball. [Belt traction](../godot/scripts/bowling/belt_traction.gd) uses the normal impulse, surface speed, load velocity, spin and effective mass to calculate friction at the contact. The belt and pulley take the opposite impulse.
* **Under a rack of pins.** Upward contact impulses on the sheet load the [elevator clutch](RIGID_MACHINE.md#lifting-a-crowded-rack). The outer rollers carry pins toward the centre as the shovel tips under spring torque. A pin must load the pan to be counted. The clutch has no access to the benchmark clock or pickup list.
* **Near the cushion.** The sheet rolls the pins against the low flares and the slotted intake. Under pressure the feed clutch can reverse to take weight off the leading pin. A spring and damper let the cushion pivot under sustained load. A kick applies a separate impulse at the pivot.
* **When pins touch.** Jolt resolves collisions between the three convex sections of each pin. Loose pins, arrivals from the overflow sleeve and pins that fall off the shovel all use the same process. A second pin can roll off the lower pin and return to the belt.
* **On the belts.** [GsBelt](../native/physics/belt.cpp) splits the pit sheet into nine strips and the four long distributor runs and the two short ones at the front into pairs of cords. Each lane owns its grid. The endpoints are supported at the pulley tangents. Gravity, moving loads, transverse coupling, changes in arc length and the backing surface determine sag and tension. Pulley traction limits acceleration against cargo drag. Low tension and belt wear can reduce grip. The [mesh](../godot/scripts/bowling/belt_surface.gd) and the [transport bridge](../godot/scripts/bowling/pin_belts.gd) use the same solver.
* **At a holder.** [GsJaws](../native/physics/jaws.cpp) integrates each spring, actuator and stop independently. The [moving arms](../godot/scripts/bowling/holder_jaws.gd) test their next pose for obstructions. An incoming pin rests on the cradle until both pads bear on it. Both must open to release it normally. The closed pads sit on the slope under the head and [follow the outline of the pin](../godot/scripts/bowling/pin.gd). To slide out toward its sole, a pin has to wedge them apart, so its shape carries it as well as the friction. This holds a pin through the start of the rising table after a failed release and through a stop on the way down. While the holder swings, the weight along a slippery or much too heavy pin can still overcome both, pull the head through the pads and send the original pin back into Jolt. The spotting tongs used to respot standing pins are separate.

| One jaw blocked by an orange test piece | Same spare seated after clearance |
|---|---|
| ![Asymmetric holder opening](images/gs-jaw-obstructed.png) | ![Both resilient pads touching the original pin](images/gs-jaw-reloaded.png) |

The left clearance stopped at 30.35 mm while the right reached 44.00 mm. Removing the test piece allowed both arms to open and then return against the neck. The pads each applied 25.48 N.

| Loaded inner distributor cord | Same cord after the pin has passed |
|---|---|
| ![Upper run deflected by 1.22 mm](images/gs-belt-loaded.png) | ![Upper run deflected by 1.01 mm under its own weight](images/gs-belt-empty.png) |

The cutaway hides the pin to show the upper surface at actual scale. At the same station on lane 01, a vertex read back from the mesh and a ray cast against the Jolt shape both measured 1.222 mm of sag beside the rolling pin and 1.014 mm after it had passed.

## Loading the elevator

The rear roller leads into a [392 mm wide ramp](../godot/scripts/bowling/elevator_pan.gd) that drops 7 mm over 85 mm of travel. Separate fingers support the belly between the teeth of the rising pan. The side aprons, flares, low shoes and second taper help the pin turn as it climbs. A skewed pin can miss a pan or fall back down. The thin flares at the sides use the faces of the visible sheet. This keeps a grazing contact from being resolved against the opposite edge of the guide.

The [intake](../godot/scripts/bowling/elevator_intake.gd) records the shovel number only after an upward contact from that flight supports a pin with its centre of mass over the pan. A passing contact at the neck is insufficient. The pin keeps its pose, velocity and spin. A [loaded pan](../godot/scripts/mechanics/elevator_flight.gd) can pivot under the weight and pull against the chain through the axle bearings. The cam follower yields under overload along the climb until it reaches the discharge cam. An overload can fold the pan or stall the chain. A stopped motor leaves a load free to settle and fall.

The [pickup tests](../godot/tests/game/test_native_pickup.gd) check the incline, downhill motion, spin and a missing tray. The [load tests](../godot/tests/game/test_shovel_load.gd) check impacts, stacked pins, clutch windup with a braked shaft and release under a real pan load. The [top cam](../godot/scripts/bowling/shovel_load.gd) tips the load onto the wedges. The pin rolls across the bead before its record changes. The distributor detects landing from a separate contact with the drive or rollers.

## Contact on the upper runs

The [green belts](../godot/scripts/bowling/distributor_layout.gd) drive along their own direction only. Contact force depends on local slip, normal load and pulley inertia. A loose pin from another lane is carried the same way and takes up drive torque. Beside each open slot a [flap](../godot/scripts/bowling/distributor_pocket.gd) stands up between the two cords and pushes the pin off sideways, down onto the bow of the slot.

The left inner lane turns on idlers beside the fin, about 230 mm behind the rear shaft. The right one begins at the rear shaft, and a short diagonal pair of cords leads out to it from the shark. The outer lanes turn at the rear shaft. At the front two short pairs run outward and back, from the end of an inner lane to the start of an outer one. The route of every run is given to the C++ solver as a line of points. The [contact tests](../godot/tests/game/test_pin_contacts.gd) also drop pins on each side with automatic feeding disabled.

Each lane has seven deforming collision shapes. The [native grid](../native/physics/belt.cpp) generates the top and side contacts of the 5 mm pit sheet and all four faces of each 12 mm cord. The support boards back the top run. An extra underside contact on that thin run could catch a rolling pin as the sheet flexed and flip its head through the surface. The two cords of a long pair are 50 mm apart at the pulleys, leaving a 38 mm open slot. Those of the two short pairs at the front are 36 mm apart, leaving 24 mm. The sheet uses nine nodes across its width and 16 intervals along its length. The long distributor runs also use 16 intervals and the two short ones at the front use four.

The [frame](../godot/scripts/bowling/distributor_frame.gd) has an opening of 165 mm below each of the ten slots. The [cords](../godot/scripts/bowling/distributor_cords.gd) pass beside the openings, on the upper and on the return run. The [retaining bow](../godot/scripts/bowling/distributor_pocket.gd) swings down as the pin leaves its slot. The [opening tests](../godot/tests/game/test_distributor_openings.gd) check both the clear path and the solid steel beside it on all four lanes.

The [scene adapter](../godot/scripts/bowling/belt_surface.gd) removes the original upper faces while preserving the registered body, collision layers, pulley wraps and lower return. A span updates when any interior node moves over 0.020 mm from its last published collision position. Mesh updates have a separate 0.002 mm threshold. Both headless and rendered games update Jolt. Near a cord, Jolt can predict contact while a pin is still crossing the slot. The traction calculation ignores a predicted contact with more than 1 mm of normal separation. This lets a pin drop between the cords without drawing a sideways drive impulse through the air.

## Evidence and model limits

The archived [Brunswick Operations & Service Manual](../data/documentation/SOURCES.md) describes the [transport band and elevator](https://brunswickbowling.com/uploads/document-library/Service-Manuals/Pinsetters/GS/Service-Manuals_GS-Service-Manual-Full-47-902735-000-Rev-1-10-18.pdf#page=31) on pp. 1-7 and 1-10, the [feed lanes, crossovers and station bows](https://brunswickbowling.com/uploads/document-library/Service-Manuals/Pinsetters/GS/Service-Manuals_GS-Service-Manual-Full-47-902735-000-Rev-1-10-18.pdf#page=37) on pp. 1-13 through 1-16, and the [pin holder solenoids](https://brunswickbowling.com/uploads/document-library/Service-Manuals/Pinsetters/GS/Service-Manuals_GS-Service-Manual-Full-47-902735-000-Rev-1-10-18.pdf#page=83) on p. 2-23. The geometry comes from the existing rig. The force laws, clearances and following parameters are simulator estimates.

| Component | Estimated parameters and scope |
|---|---|
| Kick and roll | The kick requires a plate contact within 6 mm, with a 2.05 N·s cap per pin and 0.45 s between kicks on a lane. Guide resistance in transit is 3 N·s/m and 0.068 N·m·s/rad. The faceted hull can recoil 0.5 mm at a stop if the resulting pose is clear. |
| Pit | The band runs at 1.4 m/s, as fast as the distributor. A round belt from the rear distributor shaft drives it (OSM p. 5-7), and then a V-belt. The full ratio is not printed, so the speed is an estimate. The grip of the carpet on the band is 0.40. It acts on the contact impulses that Jolt reports. While a pin settles on the band these add up to more than its weight, so the pin keeps up with the band after 0.1 to 0.2 s. The effective mass of the sheet drive is 18 kg. The unloaded motor acceleration is limited to 13 m/s². The cushion can move four degrees in each direction. |
| Elevator clutch | Pressure response time 0.14 s. Engagement at 39 N, release below 2 N with empty pans. Ratio from 1.00 to 2.10 at up to 2.8 per second. At full load the follower bias reaches 16° by 105 mm of rise. |
| Infeed rollers | The central 80 mm runs straight. The banks to either side can turn the contact direction 25° inward across the final 330 mm of the belt. A pin bearing against an outer guide can load the rear roller up to 390 mm from the end. The banks spread a pile once the band has had to hold back more than 4 N of pins for about 0.4 s. The reading takes in 2% of a new value per tick, so a single pin that only gets up to speed stays under that limit. With one or two pins left on the band they push toward the middle instead. |
| Centre guide | A 120 × 30 mm facing begins 40 mm up the incline. Its estimated extra friction coefficient is 0.25 against downward slip. The actual slide speed includes rotation about the centre of mass. Ascending contact retains the friction of the steel. |
| Feed clutch | Pin pressure over 4 N near the rear roller winds the spring as the chain travels. After two fifths of a circuit under pressure, the reverse sector can lengthen by 48 mm over one pitch. Between 66% and 76% of a loaded circuit, the effective length of sheet loading the rear roller grows from 240 to 295 mm. Between 84% and 92% of a loaded circuit, a second spring turns the outer rollers inward. A contacting pan pulling over 24 N between 280 and 440 mm above the sheet releases the spring. |
| Shovel | Each pan has a mass of 1.85 kg. The axle spring is rated at 12,500 N/m, the damper at 208 N·s/m and the drive at 105 N per axle. |
| Belts | Nominal 80 N per sheet strip and 30 N per cord. Axial rigidity 35 kN and 4.9 kN. The backing stiffness is 17.5 kN/m after 2 mm of sheet travel and 11 kN/m after 1 mm on the cords. The solver limits additional travel to 3 mm and integrates in steps up to 1/960 s. The shared upper material scrolls at a length-weighted average while cargo uses local speeds. |
| Contact limits | The grid receives projected pin or ball weight and estimated drag within a 6 mm contact tolerance. It does not integrate individual impact impulses. The lower return, pulley wraps and machine frame remain rigid. Belt rupture is outside the model. |
| Holders | 24 N spring preload, 650 N/m rate, 24 N·s/m damping, 51 N actuator pull, 0.19 kg effective moving mass, 6.5 mm facing and 12 mm supported slip travel toward the head. The model takes the slope of the outline at the height of the arm pivots, 299.5 mm above the sole, where the outline widens by 10°. The pads themselves bear a little lower, at 288 to 294 mm. With the pin friction of 0.35 the two springs then resist 28.7 N toward the sole and 8.2 N back toward the neck. Toward the sole the pin is lost when the widest ring of the head has passed the pivots, after 43 mm. Integration steps up to 1/480 s. Pin mass at capture sets the support dynamics. An imposed table load still affects the drive. |

Setup, deliberate practice faults and restore can place inventory directly. In-flight contact manifolds and belt deformation history are outside the saved state. The script fallback uses the same Jolt pickup with a simpler drive model.

## Verification

See the [current rigid-body checks](RIGID_MACHINE.md#verification) and Mac build results (`godot/build/PhysicsChecks.md`, a local build file) for the four-lane SET test. Both the 50-second test and the extended run require ten independent lifts, ten discharges and ten landings per lane. The default run completed all four exchanges in 45.40 s with no jumps or simultaneous pickups. The recording (`godot/build/Elevator40.mp4`, a local build file) uses the same physics at 120 Hz.

### Earlier intake with reserved shovels

The measurements below predate the change to contact-based pickup. They describe the earlier build.

The [control tests](../godot/tests/game/test_elevator_kick_controls.gd) aim at both plates in every lane. The [kick tests](../godot/tests/game/test_deflector_physics.gd) follow a pin from each lane's plate through pickup and a single count to the distributor. The [guided impact tests](../godot/tests/game/test_band_impact.gd) compare a struck pin to an isolated one and check momentum transfer, yaw, spin, separation and release. The [rolling tests](../godot/tests/game/test_feed_roll.gd) check traction, sideways travel, print rotation, obstructions and release spin.

The [mounted belt tests](../godot/tests/game/test_native_flex_belts.gd) alternate 60 N loads between even and odd lanes. Jolt ray heights must agree with the solver within 0.05 mm across all 28 runs, including recovery and reset. The checks also cover an open cord gap, a fixed pulley tangent, a point between sheet nodes, a guided pin and a dynamic 16 lb ball. A separate check holds the bodies 10 mm above the pulley datum to catch premature loading.

The [four-lane pit benchmark](../godot/tools/benchmark_pit.gd) starts four SET cycles together with fault draws off. It checks all 88 original IDs and their owner lanes every tick. All 40 swept pins reached a shovel and rolled off at the top. Every lane reached ten standing pins and ten loaded holders. The last rack was ready at tick 4,859 at 120 Hz and the last pin discharged by tick 5,288.

| Lane | Last reservation, tick | Last pickup, tick | Rack ready, tick |
|---|---:|---:|---:|
| 01 | 3,365 | 3,483 | 4,859 |
| 02 | 3,221 | 3,331 | 4,725 |
| 03 | 3,221 | 3,338 | 4,715 |
| 04 | 3,219 | 3,355 | 4,721 |

The benchmark samples both ends and the midpoint before and after the deck update during pickup and lift. The deck update moved them 0 mm on all four lanes. Whole-tick displacement also includes Jolt motion such as free flight and the sweep strike. The largest whole-tick displacement was 44.94 mm.

The [transfer benchmark](../godot/tools/benchmark_transfers.gd) was run again on 31 December 2026, with the pin table of [ADR 0015](adr/0015-the-belts-carry-every-pin.md). A pin falls from slot 01 into its open holder and closes the switch within 60 to 65 ticks, about half a second. A barrier below slot 02 stops the pin, and it seats 20 to 39 ticks after the barrier is taken away. The longest step was 13.09 mm. The [jaw tests](../godot/tests/game/test_native_jaws.gd) also interrupt a delivery as the table leaves home and check recovery when it comes back. The [belt tests](../godot/tests/game/test_native_flex_belts.gd) cover load location, unloading, time-step sensitivity and independent drive and tension states. The [intake tests](../godot/tests/game/test_native_pickup.gd) cover air gaps, stopped and slippery surfaces, a late obstruction between pins, ball contact and missed flights.

The [60-second hall test](../godot/tools/benchmark_hall.gd) scored and returned two balls while the four machines circulated pins. A loose tool blocked the 03–04 accelerator at tick 1,506. Both machines reported BA at tick 1,993. After both stops, removal and restart, all four lanes had ten standing pins and clear displays. All 88 pins remained present. The next holder fills were still in progress at the cutoff.

On 19 December 2026, with other test workers stopped, the four machines recorded 85 EC pulses. Lane 01 had refilled six holders at the cutoff and the other lanes had refilled all ten each. The 7,200 headless frames averaged 2.159 ms, with p95 at 5.914 ms and p99 at 7.677 ms. The [roadmap](NATIVE_PHYSICS_ROADMAP.md#deforming-belts-and-roller-chains-19-december-2026) records the separate stroke benchmark, game tests and export.

### Regression and export, 18 December 2026

Before the deforming collision and link changes, a repeat of those 7,200 ticks reproduced the same jam, trip, returns and inventory. The whole headless frame averaged 3.029 ms, with p95 at 7.878 ms and p99 at 9.659 ms. Some frames exceeded the 8.333 ms budget for 120 Hz. With parallel regression tests active, p95 reached 19.187 ms.

* All 112 game scripts passed across the headless groups and their corrected reruns, with 893 tests and 48,795 assertions. The two complete games took 20 and 19 deliveries. Mid-cycle interruption, restart and a premature delivery were also exercised.
* All 374 core tests passed. The separate selection with C++ disabled passed 54 tests in ten scripts. All 15 Rust tests and Clippy passed. The standalone C++ motor check completed 432,000 four-drive ticks.
* The locally signed macOS export passed strict deep verification. The launched Apple Silicon process loaded both extensions from the bundle. The app and both libraries also contain Intel slices, which were inspected only. A separate 120-frame headless startup ran without script errors. Verbose shutdown reported 20 unclaimed Godot `StringName` entries, up from 18 in the [previous build](NATIVE_TRANSFERS.md). The two new names are `GsBelt` and `GsJaws`. The underlying cleanup issue remains open.

### Reproduce

Run from the repository root with the [project toolchain](ENVIRONMENT.md#native-toolchain).

```bash
engine="$(godot/tools/setup.sh | tail -n1)"
for scene in benchmark_pit benchmark_transfers benchmark_hall
do
  "$engine" --headless --fixed-fps 120 --path godot "res://tools/$scene.tscn"
done
for scene in capture_jaws capture_belts
do
  "$engine" --windowed --resolution 1280x800 --fixed-fps 120 --path godot "res://tools/$scene.tscn" -- "$PWD/godot/build/$scene"
done
godot/tests/run_tests.sh -gselect=test_band_impact
godot/tests/run_tests.sh -gselect=test_native_pickup
godot/tests/run_tests.sh -gselect=test_native_flex_belts
godot/tests/run_tests.sh -gselect=test_native_jaws
```
