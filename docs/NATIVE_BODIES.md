# Ball and pin dynamics

> See [Rigid-body machine](RIGID_MACHINE.md) for the current simulation. This document includes earlier guide models and benchmark results from before the transfer changes.

## Try a controlled comparison

In Free Bowling, press **F4** at the rack. Use a 14 lb ball, 285 rpm, 18° rotation, 7° tilt and House oil. Try a release at 75% power from 0.32 m left of centre. Repeat with polished polyester and reactive resin. Check **Reapply fresh oil** before each shot to isolate the cover change. The guide estimates the path to the head pin or first edge. It stops before predicting pinfall. The two choices affect both lane traction and Jolt's contact material. The cover also changes the look: polyester is polished, resin is sanded and veined.

## Execution

[GsBodies and GsPinSupport](../native/physics/bodies.cpp) run inside the Godot process. The simulation supplies the step. No native worker, wall timer or device connection advances it.

* [BowlingBall](../godot/scripts/bowling/bowling_ball.gd) shares four board films between all balls. It identifies the contacted floor, passes the body's current physics state into C++ and reports cushion impacts. At the frictionless playing surface [GsBall](../native/physics/ball.cpp) applies a contact impulse to the existing Jolt body and turns it with the inertia of its weight block (see [The ball](#the-ball)). Jolt supplies ball, pin, wall, trough and machine collision response. It keeps the same CCD and layer configuration. On a gutter or ordinary floor the custom correction is rolling resistance alone.
* A release turns rpm and two axis angles into angular velocity. The virtual cover changes the coefficient of friction and rolling loss. The guide runs the same C++ step at 120 Hz on copies of the ball and its oil, with the project damping values and a read-only view of the board film. It assumes uninterrupted contact and no obstacles.
* [Pin](../godot/scripts/bowling/pin.gd) provides the measured profile stations and assigned mass properties. C++ generates three convex contact sections, cached across all pins. The older conservative envelope remains disabled for impacts and available to sweep queries. Jolt handles free spinning, sliding, wobble and falling.
* [PinSupport](../godot/scripts/bowling/pin_support.gd) reads Jolt contact impulses at a carried pin. C++ integrates rotation about the grip under mount acceleration, gravity on the displaced mass and spring damping. Absolute targets within a physics tick use the same previous sample. The scene tests the resulting pose against other bodies and feeds the collision-limited angle back to the joint. A strong transverse impact can release a held or gripped pin. It enters the free-body simulation with its current pose, centre velocity and rotation. The deck clears the reservation and requests a replacement for an emptied holder. The [shovel, bow and holder transfers](NATIVE_TRANSFERS.md) use separate constraints. On normal set and respot, C++ releases the supported pose with its remaining velocity and spin. An upright base already touching the deck loses its inward normal speed. A pin still above the surface falls the rest of the way in Jolt.
* The lane save records delivery-ball weight and cover, oil pattern and sparse worn cells on all four lanes. Validation runs before replay. A legacy save can omit this block. Arbitrary in-flight body trajectories, contact manifolds and partially oscillating grips are outside this checkpoint. The same surface format works with native and script physics.

## The ball

[ball_model.hpp](../native/physics/ball_model.hpp) is plain C++ without Godot, so [ball_test.cpp](../native/physics/ball_test.cpp) can check it alone. Each ball owns one `GsBall`.

* **Weight block.** The pin, the coloured dot between the holes, marks the axis with the lowest moment of inertia. On the boards the ball turns with the full inertia. The friction at the contact tips its spin axis, so every turn touches the lane along a new ring. Bowlers call this track flare. In the native test a uniform ball flares 0.10 in, the house ball 1.05 in and the resin ball 5.19 in.
* **Impacts.** Jolt keeps the mean moment, the same in every direction, for pins, walls, the pit and the ball return. The weight block acts only on the boards.
* **Oil on the ball.** The surface holds a film in 256 × 128 cells. Where the ball touches the lane, film moves from the wetter side to the drier one, and none is lost. A ring that comes round again brings oil with it and slides more. Flare turns a fresh ring to the lane. Past the end of the pattern the ball leaves a little oil on the dry boards. The lane stores that as negative wear, from -1 to 1. The ball is wiped before each delivery.
* **Hand.** The grip turns with the wrist until the release, so the holes and the pin leave the hand at the same angle each time. Left and right hands mirror exactly in the native test.
* **Look.** [ball_cover.gdshader](../godot/shaders/ball_cover.gdshader) draws two pigments poured through the whole ball, so the drilled holes cut through the pattern. The oil it shows is the film from the C++ ball. [ball_finish.gd](../godot/scripts/bowling/ball_finish.gd) holds the colours and the shade on the floor. `godot/tools/capture_ball.tscn` photographs all of it.
* **Without C++.** With `BOWLINGSIM_CPP=0` the ball has a uniform core and carries no oil. Saves work in both.

## Evidence and assumptions

| Classification | Inputs and limitations |
|---|---|
| Documented machine behaviour | The [Brunswick service manual](https://brunswickbowling.com/uploads/document-library/Service-Manuals/Pinsetters/GS/Service-Manuals_GS-Service-Manual-Full-47-902735-000-Rev-1-10-18.pdf), pp. 1-19, 1-22–1-26 and 4-11–4-12, describes holder detection, swing, locking of closed tongs and reopening during respot. These facts guide the carrier model. |
| Equipment geometry | [USBC equipment manual](https://images.bowl.com/bowl/media/assets/usbc/equipment%20specs/26_231-26-march-es-manual.pdf), pp. 5 and 20, and the project's [dimension ledger](../assets/dimensions.json) constrain the profiles. The selected 217.043 mm ball diameter and six 6–16 lb masses are project choices. Pin height is 381 mm, mass 1.5875733 kg and centre height 146.8437 mm. |
| Derived | At the ball contact, tangential slip is the horizontal component of **v + ω × r**. The impulse opposes that slip, capped at **slip / (1/m + r²/I)** to prevent reversal. The carried pin uses the parallel-axis theorem about the support. Its principal moments follow the project's fitted density model. |
| Engineering estimates | Ball core inertia factor varies from 0.43 to 0.37. The house film ranges from μ = 0.04 to 0.20. Polished polyester and reactive resin scale this by 0.70 and 1.25. They scale the 0.10 m/s² board rolling loss by 0.85 and 1.15. The weight blocks have a differential of 0.010 in for the house and polyester balls and 0.048 in for resin. USBC allows at most 0.060 in. The rate at which covers take oil (1.0, 0.6 and 2.0), the contact radius of 5 mm and the lean of the grip are estimates. The grip uses a 4.5 Hz joint, damping ratio 0.56, a 0.055 rad stop and transverse angular impulse limits of 1.40 N·m·s at a holder and 1.80 N·m·s at the tongs. |
| Simulation approximations | The oil grid uses 39 boards and 32 half-metre rows, removing about 1% of remaining film per full cell pass. The weight block is symmetric about its pin and acts only on the boards. There is one contact patch. Grip play is a small-angle joint. Each grip reacts to a measured impact at a kinematic body, with no second collision impulse applied during release. |
| Unverified | The amounts of flare, oil on the ball and carry-down are not matched to measurements of a real ball. No measured coverstock chemistry, asymmetric weight block, real grip failure threshold, machine calibration or Brunswick firmware behaviour is inferred from these tests. |

## Verification

Run the [native body suite](../godot/tests/game/test_native_bodies.gd) with `godot/tests/run_tests.sh -gselect=test_native_bodies`. Use `BOWLINGSIM_CPP=0` for the fallback. The suite checks contact energy loss, angular momentum about the contact, a two-ball oblique collision without gravity, live cover-dependent trajectories and their previews, JSON replay including four-lane wear, F4 cancellation and acceptance, and holder and tong release from live Jolt impacts. The [carrier tests](../godot/tests/game/test_carrier_motion.gd) separately check that a lighter impact leaves the pin captured. The [delivery suite](../godot/tests/game/test_delivery_physics.gd) exercises the actual cores, contact geometry, service lanes, gutter, launch and off-centre impacts.

### Shot guide timing

> These figures are from before the weight block and the oil on the ball. One complete delivery now takes about 0.8 to 1.4 ms in the native test on the same computer. The guide is calculated again only when the aim or the lane changes.

In a headless Godot 4.7.2 run on the Apple M5 Pro, the mean time for one 120 Hz shot guide was **12.54, 12.74 and 13.01 μs** in C++ and **361.14, 378.54 and 488.48 μs** with the GDScript fallback. Each fresh process warmed up with 20 previews and timed 350 more using `Time.get_ticks_usec()`, in native, script, script, native, native, script order. The full-game regression was running concurrently. This measures the guide alone. Whole-scene and rendered frame times include other work.

The test called `BowlingBall.preview_path` on a fresh 14 lb house ball at (−0.25, 0.108, 0.125) m, aimed straight down the lane at 8.375 m/s, 240 rpm, 26° rotation and 16° tilt. Each call integrated to z = −17.7 m. Every run ended at x = 0.096414 m. The corresponding live [delivery test](../godot/tests/game/test_delivery_physics.gd) measured x = 0.093050 m at z = −17.71195 m. This comparison covers one initial condition.

## Pin holder service

In the virtual machine, select a holder's switch or solenoid directly, or use **Fittings** on its holder or detector plate. **Field Service** opens the meter and connector controls. Each of the four lanes has ten switches and ten coils. The fittings move with the existing holder geometry. Part removal, adjustment and lead work retain the existing reach and isolation checks. Sandbox can stage a cut lead, open or shorted winding, switch defects and other independent conditions.

### Manual evidence

The [Brunswick Operations & Service Manual](https://brunswickbowling.com/uploads/document-library/Service-Manuals/Pinsetters/GS/Service-Manuals_GS-Service-Manual-Full-47-902735-000-Rev-1-10-18.pdf) shows one switch for both incoming pins and detector-plate movement on p. 2-10. Figure 2-15 on p. 2-18 specifies **26 Ω** for the red holder coil. Page 2-23 describes energizing it to open the grippers on both loading and release. CPU power groups follow table 2 on p. 3-17. The simulator assigns each pair's first lane to the left cabinet side.

| Holders | Odd lane | Even lane | Shared protection modelled |
|---|---|---|---|
| 01–03 | F10 | F1 | Spotting tong |
| 04–06 | F9 | F2 | Even sweep release |
| 07–09 | F7 | F3 | Even stroke limiter |
| 10 | F6 | F5 | Shark |

The table repeats the left stroke limiter and leaves the odd sweep release ambiguous. The simulator keeps those two odd-side links separate. This model covers the listed loads and does not infer the other loads' wiring or supply characteristics from a fuse number.

### Implementation and limits

* A mounted machine reports the initial loaded inventory in one replayable observation. An unmounted core retains its previous default contacts. A pin leaving a holder opens the mechanical switch and requests a replacement. A successful transfer closes the physical contact. Electrical observations pass through the circuit model before the existing controller can accept the load. The detection stroke compares switch states and restores the mechanical position even if the lead is open.
* An open coil can prevent a waiting pin from loading. A damaged switch lead can instead leave the same holder physically full and electrically open. Both can time out under the existing 01–10 monitor. A failed release keeps the pin in its holder as the table rises and can leave a missing deck pin. The simulator assigns no extra error code for this outcome.
* An electrically complete short trips protection on an actual gripper command. Replacing a shared fuse leaves a shorted coil faulty. The game logs fuse-producing demands for replay. The instantaneous trip, series resistances, virtual jack layout, switch flex and bracket settings are simulation choices described further in [Field Service](FIELD_SERVICE.md). Each holder uses a simulated lead where the registry has no individual wiring child.
* The transfer model retains the existing home-position pickup and 1.25 s set-clip release point. The manual also permits loading on the upward stroke. Grippers use a discrete open/closed test, without individual plunger travel or force curves. A **120 ms** meter indication is an estimate on the simulation clock, renewed while a waiting transfer continues to call for the coil. Short-term meter indications are outside the save checkpoint. Fitting placement, scale and tether shapes are illustrative. No real harness or machine is connected.

The [mounted holder suite](../godot/tests/game/test_holder_service.gd) exercises separate switch and coil readings, STOP enforcement, a common 07 timeout with different physical evidence, repair and retest, shared fuse protection, replay, and a full setting stroke retaining a pin on failed release. It passed with native extensions enabled and with both disabled. The standalone assistant context fixture remained byte-identical in both runs.
