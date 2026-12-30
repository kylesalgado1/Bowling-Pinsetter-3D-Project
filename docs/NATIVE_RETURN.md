# Transport band, pit and shared accelerator

> See [Rigid-body machine](RIGID_MACHINE.md) for the current simulation. This document includes earlier guide models and benchmark results from before the transfer changes.

## Following a ball

1. [Jolt and BowlingBall](NATIVE_BODIES.md) resolve the impact. The contact impulse and its height below the pivot drive the matching cushion in [GsReturn](../native/physics/return.cpp). Its spring and damper move the mounted board and collider back to rest. A pit timer alone cannot produce a native impact.
2. After a scored delivery spends 0.8 s in the pit, [BallReturn](../godot/scripts/bowling/ball_return.gd) begins measuring its progress and applying contact forces. The ball keeps its momentum and spin. The simulated slope can move a supported ball to a closed door with the drive off. The ball then leans on the leaf until the bolt lets go.
3. [PairReturn](../godot/scripts/bowling/pair_return.gd) fits two entrances to one return. The bolt lets go when the button near the top of the leaf is pressed (OSM pp. 1-9, 2-19 and 5-12). A ball on the band reaches it, a pin on the band lies below it. A pin that falls off the deck can hit it as well, so the solenoid holds the bolt down for 3.4 s after each ball. While that lane's band stands still, a pin on the button does not open the door (a simulation choice). A door that a pin has opened shuts as soon as no pin reaches into the opening any more. A pin at rest beside it does not keep it open. Door admission also respects the other leaf, the detect lock, manually held doors and the occupied passage. Two balls at one door take turns. On a running band the second does not push the first, and it waits until the door has shut again (a simulation choice). Low rods feed the ball up to the flat belt. The gap between the belt and the ball determines grip. Jolt resolves collisions and integrates the ball's motion. The ball coasts on [continuous rods](../godot/scripts/game/return_track.gd) under the lane. Rollers grip it at the lift. Rubber guides brake the rolling ball and small stops keep it from creeping along the rack. It remains free to move if struck.
4. [AcceleratorLink](../godot/scripts/core/accelerator_link.gd) owns one rotor for lanes 01–02 and another instance serves 03–04. The main return steps each once per 120 Hz game tick. Ball contact contributes to that pair's load for the next tick. The controller clock advances the existing integer heat model and AS input, including replay.

## Service in the simulator

In Free Bowling, a fallen pin can catch the lip of the ball door end first. It lies below the button and cannot open the door, and it cannot pass on the pressure of a ball either (OSM p. 1-9). A pin gets in while the ball holds the door open, or when it falls on the button and the lock does not hold the bolt. The grip of the band, the incoming impact and the moving leaf determine whether the pin falls back or follows the ball into the shared channel.

When the open door catches one end of a pin and the belt presses on the other, the [hand grip](../godot/scripts/mechanics/accelerator_jam.gd) can lift the free end with wrist torque. The wrist turns when the contact points mainly downward and the normal force exceeds the pin’s weight. The clearance sets the angle. A glancing brush on the roller nose leaves the pin free to pass. The same grip helps the mechanic place a recovered pin against the door frame.

The [pin slip tests](../godot/tests/game/test_pin_slip.gd) use two shots in fresh physics spaces. The bowler stands 4.4 m back, aims straight ahead and releases a 16 lb ball at the default 210 rpm with zero side rotation. With the native extensions, both shots score strikes. From 8.2 cm right of centre at 0.903 power the original ten pin falls on the button of the door. A sound lock keeps the door shut and the ball returns. With an open lock coil the pin goes in, the ball follows and stalls against it, and both lanes stop with BA. From 4.5 cm right of centre at 0.868 power the ten pin passes close to the door and the ball returns. These are test inputs. A different contact order, solver or rack can change the scatter.

An inventory pin can settle between the rods while the accelerator keeps running. [AcceleratorJam](../godot/scripts/mechanics/accelerator_jam.gd) checks the pin profile and the ball's Jolt contacts. A stopped ball pressing against the pin for 0.12 s records the load through the `ball_against_pin` field of `motion_blocked`. Separating them clears that load. The pin remains mobile under contact forces. A continuous powered stall from cold trips BA after four seconds. Loose tools, debris and an open AS lead have their own fault paths.

For the simulated exercise choose **Mechanic Training → BA → Ball blocked by a pin**. Follow the stop and access prompts for that pair. At the rear mini door, clear the objects in reach order. If a pin sits behind one or more balls, drag each nearer ball back to the door and sideways through the opening. Then press **E** to take the pin. If the pin is closer to you, remove it first.

**Both associated virtual lanes must be explicitly stopped to grab a stationary ball in the channel**, including during a cable fault or a lane-specific exercise. A display code or loss of power alone is insufficient. The existing mini door, reach and drag checks still apply.

These frames show an Expert session after a pin from lane 01 settled in the return. A ball from lane 02 stopped in front of it. The mechanic pulled the ball out through the open door, then withdrew the same pin lengthwise through the rear uprights. The shared drive stayed at zero rpm, with BA still displayed.

| 1. Grip the nearer ball | 2. Pull the exposed pin | 3. Back out with the pin |
|---|---|---|
| ![Ball in front of a pin at the open lane 02 door](images/gs-native-ball-first.png) | ![The same pin is within reach after the ball clears the door](images/gs-native-pin-next.png) | ![Pin held clear of the return](images/gs-native-withdrawn.png) |

Optional save fields preserve rim speed and the position, orientation, linear velocity and spin of queued balls, trapped objects and door props. A prop can still be moving into place when the game is saved. The grip lets go once the frame supports the pin. Older saves can still use a rail offset, a scalar speed or a prop's source and door side. A restored inventory pin comes from an available slot of its recorded source deck.

### Underfloor ball return

A pin that enters the return rails lengthwise can ride below the lane and catch just before the rack lift. A ball can stop behind it or lose momentum at the pickup. This blockage is downstream of the accelerator and leaves BA off. To practise in **Sandbox**, press **F9** and find **Underfloor ball return**. Choose **Stuck ball** or **Ball behind a pin**. The second exercise sends a house ball down the track.

1. As the mechanic, press **E** to pick up the [plunger](../godot/scripts/interaction/return_plunger.gd) beside the players’ rack. Aim at the glass floor hatch in front of the lift and press **E** to open it.
2. Hold the **left mouse button** and **drag up** to seat the cup. **Drag down** to lift a trapped pin out onto the approach. Stop moving the mouse or release and regrip to pause. You can reverse a partial stroke.
3. Push and pull again to free the ball. Once it reaches the pickup, the lift carries that same ball up to the rack.
4. Press **E** to close the clear hatch. Aim away and press **E** to put the tool back.

The [floor return](../godot/scripts/bowling/floor_return.gd) uses estimated speed and alignment thresholds. [Interaction tests](../godot/tests/game/test_return_plunger.gd) cover both pairs, interrupted strokes and the boundary between the floor hatch and the rear accelerator.

### Ball door lock circuit

The [Brunswick manual](https://brunswickbowling.com/uploads/document-library/Service-Manuals/Pinsetters/GS/Service-Manuals_GS-Service-Manual-Full-47-902735-000-Rev-1-10-18.pdf), pp. 1-9 and 2-19, describes the timed lock and separate exclusion of the opposite door. Table 2 on p. 3-17 groups each door solenoid with that machine's shark and tenth pin holder. The left branch is DC-E on CPU F6 and the right branch is DC-I on CPU F5. Page 5-12 shows the frame mounting and 2–4 mm key clearance.

In the simulator each lane has a fixed two-contact socket above the sliding bolt. The [field station](../godot/scripts/interaction/field_station.gd) maps the existing door cable and the bolt to the same local winding. Select **Ball door lock** at the CPU to test the branch. A disconnected plug leaves voltage at the lead during a command but removes voltage from the winding. A short trips the shared fuse only on a powered command. Replay records that demand as `motion_completed` with action `door_drive`. Replacing only the fuse leaves the short in place. Lost electrical locking allows earlier ball admission after the bolt retracts, and a pin that falls on the button can open the door. Occupied-track, opposite-leaf and manual service constraints remain independent.

The fitting positions, virtual jacks, 12 Ω winding, ideal 26 V DC source, instantaneous fuse on a short and 10 mm bolt stroke at 0.1 m/s are simulation choices. The model uses 3 mm clearance within the documented range and treats a ball or a falling pin that touches the button on the closed leaf as depressing the key. The [meter model](FIELD_SERVICE.md) samples the commanded supply separately from continuity through the fuse, wire, plug and coil.

## Evidence and limits

* **Documented.** The [Brunswick Operations & Service Manual](https://brunswickbowling.com/uploads/document-library/Service-Manuals/Pinsetters/GS/Service-Manuals_GS-Service-Manual-Full-47-902735-000-Rev-1-10-18.pdf), pp. 1-6–1-9, 2-19 and 2-25–2-26, describes the pivot and shock absorber, tapered transport band, distributor drive, rods, shared belt, ball doors, 3–4 s solenoid lock and AS overload response with either pinsetter running. See also p. 3-36 for wiring and pp. 5-5–5-14 for mechanical adjustments. The [parts catalog](https://brunswickbowling.com/uploads/document-library/Catalogs/Pinsetter-Service-Parts/GS-Pinsetter-Parts_47-902712-000-Rev-04-23-21.pdf) shows the related assemblies in 6B and 2C–3C, and the GS-X/CPO accelerator in 4D–5D and 8D–9D.
* **Documented diagnosis.** [Brunswick troubleshooting](https://brunswickbowling.nyc3.cdn.digitaloceanspaces.com/production/document-library/Service-Manuals/Pinsetters/GS/BB_Service_Service-Manuals_GS-Service-Manual-Troubleshooting_47-902739-000.pdf), pp. 6-5 and 6-12, associates BA with overload or an AS lead fault and identifies a ball or pin as possible obstructions. The [CE operation manual](https://brunswickbowling.com/uploads/document-library/Operation-Manuals-User-Guides/Pinsetters/GS/47-902005-GBR-GS-Operators-Guide-Complete-8-13-19.pdf), pp. 40 and 46, covers ball return recovery and display terminology. See [the source ledger](../data/documentation/SOURCES.md) for editions and hashes.
* **Derived.** Angular impulse equals projected contact impulse times pivot arm. For rolling on stationary rods the effective translational mass is `m + I/r²` and the upper contact travels at twice the centre speed. The corresponding generalized force is twice the tangential belt force. Positive traction times drum radius loads the drive. Pin pitch inertia follows the parallel-axis theorem about the belly contact.
* **Engineering estimates.** The equivalent drive uses 245 W output, 1.7 A reference current, 0.019 kg·m² inertia, 0.35 N·m base drag, 105 mm drum radius and 6.15 m/s target rim speed. The belt uses 3 mm nominal preload, 4 mm compression limit, 14.5 kN/m stiffness and friction coefficient 0.52. The cushion uses 11.5 kg·m², 3300 N·m/rad, 310 N·m·s/rad and the scene's 4° stop. The transport band runs at 1.4 m/s ([reason](NATIVE_INTAKE.md#evidence-and-model-limits)). The ball turns through the door at 0.76 m/s. The powered lift approaches 3 m/s.
* **Simulation approximations.** The pit slope, side pressure, belt traction, lift grip and rack brakes use estimated forces. Contact reaction reaches the drive one tick later. Door motion depends on hinge load and damping. Tool and debris jams extend the manual's examples. A cold powered stall trips in 4 s and full excess heat dissipates in 20 s. The 5 s STOP/RUN reset comes from the project's field experience. Lane-specific exercises and preheated retries remain gameplay options.
* **Unverified.** No physical calibration establishes the motor curve, shock response, loss coefficients, material compression or thermal trip time. Independent belt stretch, distributed contact pressure and deformation of trapped objects remain outside this model.

## Reproduction

Run [test_native_return](../godot/tests/game/test_native_return.gd) with `godot/tests/run_tests.sh -gselect=test_native_return`. It checks load and current, guided momentum, two independent pairs, the exact trip boundary, real cushion contact, pin and tool jams, saves and crosshair withdrawal. With `BOWLINGSIM_CPP=0` it checks fallback selection and exercises the same jam and door service cases, including the mounted plug, physical bolt, meter and fuse replay. The existing `test_loose_return`, `test_ba_access`, `test_ba_scene` and `test_accelerator_layout` suites cover queued balls, both STOP inputs, repair flow and clearances.

To reproduce the inspection from the project root with the pinned Godot build, run the [capture scene](../godot/tools/capture_native_return.gd). It drops an inventory pin into the channel, feeds a ball from lane 02 and waits for the trip. It verifies that the ball leaves through the door before the player can withdraw the pin.

```sh
godot --fixed-fps 30 --path godot --windowed --resolution 1280x720 \
  res://tools/capture_native_return.tscn -- "$PWD/godot/build/return_review"
```
