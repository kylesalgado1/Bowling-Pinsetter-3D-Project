# GS-X switch timing and drive failures

This guide covers the virtual GS-X with Nexgen. The [manual crosswalk](GS_MOTION_SOURCES.md) identifies the assumed controller options, cycle diagrams, printed page numbers and discrepancies. The simulator connects to no machinery. Its numerical tolerances and service controls are for game use only.

## Compare a jam and a motor cut

1. Start **Sandbox**. For a repeatable comparison, leave the other faults off. Open **F9**, select **Lane 01**, **Table**, **Mechanical jam**, enter **85%** and press **Arm**. Close F9. The percentage is progress through one revolution of the shaft. A table at 85% is already rising.
2. Press **Shift+F3** to open **Switch timing**. Use **F2** to select the lane. Start a **SET** cycle from rest with the simulated machine controls. Watch D, C and B as the table goes down and comes back up.
3. At the obstruction TS2 closes. As the drive backs off, the lever unloads and B passes again. The controller stops at C with **J2**. If the drive cannot move, the timer still runs and the lever remains loaded. The reverse limit is **1.5 seconds**.
4. In the simulator, put the affected lane at **STOP**. Use F9 with the same lane, drive and condition to release the jam. Refit guards. If you shut off power, remove any lockout and restore power. Acknowledge PF if shown, return to RUN and press SET or RESET. Verification waits for the suspended stroke to finish.
5. Repeat on a fresh cycle using **Motor power cut** at **85%**. The table brake holds, TS2 stays open and the missing A return produces **70**. In F9 use the matching restore action. Acknowledging the code alone cannot restore the supply.

A condition can also be armed during a running stroke. A target already passed takes effect on the next drive step. Each lane holds one exercise. The two pairs share their usual safety and return hardware. The simulated motor cut affects one drive and leaves its controller powered. A power cut to the pair follows the separate CE power path.

| Other SET experiments | Expected observation at ordinary speed and load |
|---|---|
| Table jam at 36% | D has opened. C never closes. The controller reports 72. |
| Sweep power cut at 40% | The sweep coasts briefly under its brake and misses the SM return, producing 74. |
| Sweep jam at 67% | The board arrests at the obstruction. The same missed SM return produces 74. |

## Read the trace

Shift+F3 toggles between timing and the physics inspector. F3 closes the inspector. The trace spans the last four simulated seconds and freezes when the selected lane stops. Each row is high for closed and low for open. The rightmost dot shows the last recorded level. Up to 256 changes are retained per lane, including when the panel is closed. The trace uses the lane clock, so changes within one clock tick can share a timestamp. The controller evaluates the intervening contacts in order.

**Shaft phase** advances through the revolution and decreases when reversing. **Travel** measures travel away from home. It can decrease while phase increases, or hold while the crank continues. The inspector also shows shaft speed, torque, drag, modeled load and slip. The jam trigger and the final braking position may differ.

## How the model decides

[MotionDriver](../godot/scripts/mechanics/motion_driver.gd) steps the [C++ shaft](../native/physics/motor.hpp) through the [drive adapter](../godot/scripts/mechanics/shaft_drive.gd) with load, wear and braking. The adapter contains a script fallback. Torque integration steps are at most 1/480 s. To sample moving parts it limits each linkage step to the smaller of 25 ms of clip progression and 1% of the stroke. It can pause on a bad edge before a command completes. [The probes](../godot/scripts/sensors/stroke_probe.gd) measure the imported mechanism and rotate the cam and magnetic activator together. Phase advances independently of carriage height on the stroke limiter.

[Rust](../native/src/motion.rs) and its [GDScript fallback](../godot/scripts/core/shaft_contacts.gd) use the same integer contact windows. [NexgenCycle](../godot/scripts/core/nexgen_cycle.gd) checks the resulting samples through SensorModel. Reported switch levels and wiring conditions take precedence. These estimates follow the order in Brunswick's [GS-Series Operations & Service Manual](https://brunswickbowling.com/uploads/document-library/Service-Manuals/Pinsetters/GS/Service-Manuals_GS-Service-Manual-Full-47-902735-000-Rev-1-10-18.pdf), printed pp. 2-4 through 2-14, 4-11 and 4-15. The manual does not specify these exact window widths.

| Contact | Simulation rule |
|---|---|
| A | Home within 2% of table travel. The model uses 266.5 mm for detection and 427.5 mm for setting. |
| B, C, D | Detection runs counterclockwise. B spans 42–46%, C 48–52% and D 54–58%. Setting and respot run clockwise. D spans 23–27%, C 48–52% and B 73–77%. Each entry is inclusive and each exit exclusive. |
| OOR and holders | Detection reaches OOR at 98% of the modeled drop. At B the controller compares ten holder contacts with the departure readings. The simulated finger threshold is 2.7°. An off-spot obstruction can hold the carriage short while the cam continues. Missing OOR at B suppresses the holder read and grip. P0 stops the return at A with the guard down. |
| ST | During pickup and respot all ten tong pivots must be within 1° of open to close ST. The solenoid operates from B to D during pickup and from D to B on respot, and on a set stroke that follows a pickup because a pin was lost. ST is checked at the end of each interval (Service 4-11, steps 6–8 and 12–14). |
| SM | The unsigned angle from sweep home is 100% at half a revolution. SM closes within 2% of home travel. |
| G | The guard board reaches 98% of the modeled 75° drop. The guard clearance probe checks physical interference separately. |
| TS1 and TS2 | A trip during live table return initiates backing until the first C closure or 1.5 s of commanded reverse, whichever occurs first. Operator pauses suspend that timer. The initiating switch is remembered even if it opens. TS1 yields J1 and TS2 yields J2. |

## Failure and restart assumptions

- The equivalent shaft model uses a locking table brake and finite sweep braking. Reflected inertia, slip, load arms, speed reserve and braking torque are estimates. The [motor model](DRIVE_CONDITIONS.md) estimates winding heat relative to a trip threshold, drive wear, feed contact life and directional fuse stress. It does not resolve individual electrical phases or calculate absolute temperatures.
- A commanded shaft stationary for 0.50 s owes its next contact edge. A still-closed A, B, C, D or SM produces 60–64 when it owes an opening. A missing closing produces 70–74. Coast, renewed travel and operator pauses interrupt the standstill interval. This delay is an estimate. Service pp. 6-9–6-11 identify conditions without precise deadlines.
- After 60% phase, a powered table that has started lifting and then binds for about 50 ms loads the tower lever. These thresholds approximate resistance on the chain. The F9 jam is a one-way obstruction that permits backing off. A heavier physical load can prevent motion in both directions. Reverse travel unloads TS2. At timeout without travel it stays made until relief. The 1.5 s upper limit comes from Service pp. 2-13–2-14.
- A retry checks available starting torque and the current supply. Only the axis with a retained command may restart away from home. The other axis must satisfy its usual interlocks. The motion and remaining contacts determine the verification result. The controller can report the same missing edge for an electrical or mechanical cause.
- Ordered [input events](EVENTS.md) retain changed contact windows, tong observations, stalls and reverse progress. A [drive checkpoint](../godot/scripts/mechanics/drive_checkpoint.gd) preserves the active linkage and armed condition through a save. It finishes the retained command and outstanding guard return without scoring again. A newly queued delivery still runs once. The checkpoint does not reconstruct the entire throw or every loose rigid body.
- Staged repair exercises, F6 trials reserved for a completed return and older recordings can use compressed feedback. These cases can stop directly with no moving table to reverse. Full scorer variants, including the second-ball double-detection exception, remain outside this model.

## Verification

[Core tests](../godot/tests/core/test_live_contacts.gd) cover both implementations, boundaries, overdue edges, OOR, restart checks and malformed records. [Mounted tests](../godot/tests/game/test_continuous_motion.gd) compare jams and motor cuts, overload a real simulated holder, interrupt reverse, test a missed C and verify measured tong and finger movement. [Drive tests](../godot/tests/game/test_motor_dynamics.gd) cover braking and torque. [F9 tests](../godot/tests/game/test_sandbox_drives.gd) and [delivery recovery](../godot/tests/game/test_recovered_delivery.gd) cover the player controls and saved-command handoff.

```bash
godot/tests/core/run_tests.sh -gselect=test_live_contacts
godot/tests/run_tests.sh -gselect=test_continuous_motion
BOWLINGSIM_NATIVE=0 godot/tests/run_tests.sh -gselect=test_continuous_motion
```
