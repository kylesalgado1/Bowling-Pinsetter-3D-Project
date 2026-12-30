# GS-X drive health and maintenance

In **Sandbox** and **Bowling Center Operations**, each lane tracks its table, sweep and distributor separately. Each pair shares one accelerator. The simulator estimates heat, wear, current and fuse stress. These readings are training aids. They are not measurements from a machine or specifications for real maintenance.

## Try a failure with all fault probabilities off

1. Start Sandbox on Beginner or Intermediate and use **F9** to select **Lane 01 → Distributor**. Set **Airflow** to **0%**, leave **Wear rate** at **1×** and press **Update**. Close F9. No Arm action or ball is needed. The current simulator uses continuous distribution during RUN.
2. Press **F3** and compare lanes with **F2**. The distributor gets hotter on 01 while 02 settles toward a steady reading. With no additional faults, allow about two minutes of simulated time. At the thermal limit the distributor loses drive, the elevator stops and EC stops pulsing. **EJ** follows six seconds after the last accepted pulse under demand. Heat alone cannot post a code.
3. Restore airflow in F9. The supply becomes available at 60% heat. A hot retry can still miss EC. Once clear, return the simulated controls to RUN and press **SET** or **RESET**. Cooling alone never starts a stopped lane.
4. For a wear exercise, start fresh with **F6 → Drive wear** at **99%** for 01. In F9 select **Sweep**, choose **1000×** and press **Update**. Run several SET cycles. Compare the motion with a fresh lane in F3. At the wear limit a seized drive can keep SM closed at departure (**64**) or prevent its return (**74**). The phase determines the result.

**F6** sets starting wear for the table and sweep on that lane. Applying unrelated profile edits leaves existing wear and servicing intact. Once seized, the drive needs service. **F9** sets ventilation and speeds up mechanical and contact aging only. An accelerated wear setting leaves the physics clock, fuse protection and switch deadlines unchanged. In Operations only the readout and service controls are available. Free Bowling and fixed scenarios retain their existing drive rules.

## Diagnose a stopped virtual drive

**Expert** keeps the switch trace, controller codes and measured shaft travel visible. Press **Shift+F3** to compare the stroke with its switch transitions. F9 identifies the circuits for the selected lane and motor. It hides automatic diagnoses, wear and fuse readings. For [local testing](FIELD_SERVICE.md), select the virtual part with **E** and open **F → Field service**. Use **Meter** to test circuits, **Connector** to work on the plug and **Drive** to inspect [mechanical parts](MECHANICAL_SERVICE.md). F9's help buttons explain where to work without changing the motor.

**Beginner and Intermediate** include the following additional aids.

| F9 reading | Meaning in the simulator | Recovery in the game |
|---|---|---|
| Cooling | An estimated winding limit has opened the motor supply. | Reduce the load, restore ventilation in Sandbox and let the motor cool. |
| Bearing seized | Cumulative mechanical wear reached 100%. A blocked powered shaft can still draw current. | **Service drive** restores the installed bearing. Belts, brakes and mounts need separate checks. |
| Feed open | Starts and current have exhausted the feed contacts. | **Repair circuit** restores the damaged supply. |
| F1, F2, F3 or F4 open | One table direction lost power. An intact direction can still operate. | Remove the load or jam first. **Repair circuit** restores a single open link. |
| BA | A blocked return can trip thermal protection. A disconnected AS cable can also cause BA on a cold drive. | Follow the [return exercise](../godot/MAINTENANCE.md#ba-and-the-shared-accelerator). |

Stop the selected virtual lane before using either service button. If more than one feed contact or fuse is open on the same drive, test and replace each failed link separately at the machine. Mechanical service leaves the electrical path unchanged. Electrical repair leaves mechanical load and wear intact. Neither resets heat, releases a separate F9 exercise, acknowledges the display or runs a motor. After restoring the game's interlocks and RUN switches, a single SET or RESET retries the retained stroke. If a drive lost power after the home contact closed, that stroke can finish at the measured position. The next start still needs power.

Save slots retain the drive state when idle, interrupted or under load. Earlier slots inherit the saved F6 setting with no accumulated heat. A new session starts with fresh motor history. Panel edits and service affect the current session. A profile's starting wear remains a preference.

## Evidence and assumptions

The [configuration crosswalk](GS_TRACEABILITY.md) identifies GS-X with Nexgen and the 4.95.21 option set as the simulation target. Page numbers below are printed pages of Brunswick's [GS-Series Operations & Service Manual 47-902735-000](https://brunswickbowling.com/uploads/document-library/Service-Manuals/Pinsetters/GS/Service-Manuals_GS-Service-Manual-Full-47-902735-000-Rev-1-10-18.pdf), January 2018, sections revised December 2017. The [GS-X Advanced CE operator guide](https://brunswickbowling.com/uploads/document-library/Operation-Manuals-User-Guides/Pinsetters/GS/47-902005-GBR-GS-Operators-Guide-Complete-8-13-19.pdf), August 2019, pp. 46–52 covers the display and causes.

| Evidence | Simulation choice |
|---|---|
| Service 2-25–26 and 3-19. Table and distributor are ½ hp, sweep ¼ hp. The table is reversible. Table protection uses 8 A, 250 V fast-acting fuses. CW uses F1 on odd lanes and F4 on even lanes. CCW uses F3 on odd lanes and F2 on even lanes. | A detection pass is CCW. SET and respot are CW. Backing reverses the selected supply. The rendered guard lift belongs to the preceding table revolution and adds no separate motor start. |
| Service 6-9–11, 6-15 and 7-8, 7-12–14. Loss of supply, motor and brake failures, worn belts, bearings and binding can affect drive motion. | Loaded travel increases drag and slip. At the mechanical limit a bearing binds. A broken belt interrupts transmission. Feed contacts age with switching and current. A power loss engages the existing brake. The [measured contacts](STROKE_FEEDBACK.md) determine 60–64, 70–74 or a TS reversal. |
| Service 2-5, 2-25, 3-23 and 6-12. The distributor drives the lift and transport. EC monitors shovel passage. The manual describes a typical 45 s duty period and operation up to 90 s while awaiting pins. | The existing continuous RUN demand is retained for both modes. It extends the continuous-loading option to idle running lanes. No separate 45 s idle cutoff is modeled. Distributor load increases with circulating pins. A bound chain is approximated by belt slip. |
| Service 2-26 and 6-12. The shared accelerator sends its overload through AS. Only the accelerator has this documented thermal indication. | A cold stall needs 4 s to trip. Excess heat decays over 20 s. A warm drive can trip sooner even if the next obstruction comes from the other lane. Preheated drills and lane-entry practice retries preserve a 4 s retry window on the same obstruction. A local entry indication is an existing game option. Common trips affect both lanes. |

### Estimated parameters

Brunswick supplies no calibrated winding curve, protective cutout temperatures, fuse time-current curve or component lifetimes in these references. The following are transparent game parameters.

- The [shaft](../godot/scripts/mechanics/shaft_drive.gd) feeds the [motor model](../godot/scripts/mechanics/drive_condition.gd) at intervals up to 1/480 s. Estimated rated currents are 2.2 A for the table and distributor, 1.1 A for the sweep. A stationary motor at full torque draws 5.5 times its estimated rating. Three individual phases are outside the model.
- Heat is relative to a modeled trip. Squared relative current heats the motor. Shaft speed and airflow govern first-order cooling with a nominal 36 s time constant and some passive cooling at rest. The simulated motor cutout opens at 100% and releases at 60%. The controller never receives this temperature or a made-up thermal code.
- Each table fuse integrates the excess of squared current relative to 8 A over unity. It has 12 s of thermal memory and opens at 1.25 normalized excess-current-squared seconds. Open links stay open after cooling and power cycles.
- Mechanical exposure scales with shaft travel, torque squared and slip against a 100-hour reference. Feed exposure uses 90,000 equivalent starts, including current-squared duty. These reference values are neither expected service lives nor recommended intervals.
- The [shared return](../godot/scripts/core/accelerator_link.gd) tracks stall heat in integer time units. Free running, isolation and an open circuit let it cool. The AS indication and its reset latch are separate from the heat balance.

[Condition tests](../godot/tests/game/test_drive_condition.gd), [mounted drive tests](../godot/tests/game/test_operating_conditions.gd), [panel tests](../godot/tests/game/test_drive_health_panel.gd) and [accelerator tests](../godot/tests/core/test_accelerator_heat.gd) cover heat, electrical protection, wear, lane independence, replay, service and restart.
