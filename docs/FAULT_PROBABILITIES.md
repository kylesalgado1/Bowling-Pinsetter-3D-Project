# Pinsetter practice profiles

With an enabled rate saved, choose **Start fault practice** on the opening menu. It selects the first enabled lane, or the even machine if only a shared return is configured. The launcher option `-- --practice-lane=01` selects a specific lane with the same saved settings.

To edit the profile or pick a different lane, press **F6** at the title, choose a lane and select **Start practice**. This starts Bowling Center Operations as a mechanic and requests one unscored cycle, even with automatic practice disabled. If the selected lane has only 50–59 enabled, practice starts a detector test instead. If Sandbox is already selected, practice starts there. A pair tab requests an even-lane cycle and a house ball for that return. If you edited a profile, **Save and start practice** saves the edits first.

The upper-right panel shows the four live Nexgen displays in practice. A dash means there is no code on that lane yet. **OFF** means the controller has lost power. Looking at another machine leaves the codes visible. Close menus or the expanded mechanic details to return to the panel. F6 opens the diagnostic history. Beginner and Intermediate can see pending conditions before they trigger a code.

**Explore as mechanic** in Free Bowling keeps profile faults off. During Bowling Center Operations or Sandbox, **Save and apply** updates future opportunities without clearing anything already wrong. Use **Cycle lane** to start another stroke. A rate of 100% guarantees a successful trial only when the corresponding mechanism has a qualifying event. An idle lane never draws a fault.

![The six profile tabs and per-event rates](images/gs-fault-profiles.png)

## Comparing wear on two machines

In F6 choose a lane tab and set **Drive wear** from 0 to 100 percent. It raises the resistance and slip of the simulated sweep and table drives. The same load takes longer to move on a worn drive. The setting itself never draws a fault. A shared return tab has no table or sweep, so the field is hidden there.

To isolate the effect, leave all fault rates at zero, use 0% wear on lane 01 and 85% on 02, and apply the profile in Sandbox. Request a cycle on each machine. Press **F3** and use **F2** to compare shaft speed, load, slip and stroke progress. The setting is starting wear. Loaded travel adds wear. A seizure requires mechanical service. See [drive health](DRIVE_CONDITIONS.md) for F9 and accelerated aging. Profiles saved before this option default to 0% wear.

## Checking code 09

For a quick check, select **Mechanic Training**, choose **09** and the cause **Pin stuck at the station**, and start as mechanic. The blocked feed starts immediately. Leave the machine running for 40 simulation seconds. No throw is needed.

To test the same fault with **F6**, enable only **09** at 100% on lane 01 and start practice. The distributor first has to send a pin to holder 9. Count 40 seconds in Training or 90 in Manual from the blocked transfer. The initial cycle and pin travel add time before this wait starts.

At timeout the display shows **09**, the pinsetter stops and its pin light goes dark. The sweep drops to guard if it can. A blocked or interrupted stroke can prevent a full drop, and EJ leaves the sweep in place. RESET can clear the display. The pin light stays off until the repair passes the restart check.

## Checking EJ

Choose **Mechanic Training** and **EJ**, then **Pin stuck underneath** or **Pin caught at the top**. The second one sits between a shovel and the gray bracket. Either start button puts the pin into the elevator immediately. No throw is needed. The other buttons are the drive faults the manual lists, and **Random** draws one of all. Press **F3** to follow the EC timer. Beginner and Intermediate also locate the pin automatically. The count switch at the shark remains open. [Free a pin stuck in the elevator](../godot/MAINTENANCE.md#free-a-pin-stuck-in-the-elevator) explains how to take it out.

After **6 seconds** without an elevator pulse under drive, the controller displays **EJ**, stops that lane and turns off its pin light. The sweep stays in place. In assisted practice the player can pull the pin clear before the timer expires. After a shutdown, restoring power leaves the lane idle until **SET** or **RESET**. If a pin still blocks travel the controller can detect EJ again. With **F6**, the exercise waits for a pickup opportunity during play. It stops the chain as a pin arrives at the lower shovel, so that pin lies on the shovel and is not wedged.

In the simulator, aim at the rear elevator cover during EJ and press **E**. The whole panel responds. Face an open patch of the rear floor and press **E** to set it down. To refit it, pick up the cover, aim at the empty mount until the prompt says **Reinstall**, then press **E**. Beginner and Intermediate allow standing pickup of a nearby cover. In Expert, crouch to reach it.

**Pin clear** means the pin has left the elevator. The LCD can retain the previous stop until a restart. Beginner and Intermediate can retry with the cover set aside. Intermediate records this in the simulator audit. Expert shows a separate guard reminder and requires the cover in place. A missing cover alone cannot produce a new EJ. These difficulty settings apply only in the game.

## Checking EL

Choose **Mechanic Training**, **EL** and **Pin at the shark guides** to start with two pins wedged there. No throw is needed. For a jam during a live cycle, enable only **EL** at 100% on one lane in **F6** and start practice. Allow time for the elevator to bring a pin to the shark.

Watch the next pin stop against the jam. The controller displays **EL**, stops that lane and turns off its pin light after the count switch stays closed for **5 seconds**. An impact can dislodge either pin. As long as one remains in the guide it holds the switch closed. A blocked pin never counts as a passage. Once the guide is clear, retry the simulated machine to resume the feed.

## First exercise

1. Select **Custom configuration** and reset the preset to clear prior edits.
2. Set lane 01 EJ to 100%, lane 02 station 09 to 100% and lane 03 EL to 100%. Leave lane 04 and both pair tabs clear. Set a fixed seed, for example 20261212.
3. Enable **Automatic practice cycles**, save and start in one of the two practice modes. Observe the machines before reading the history. The elevator needs a shovel pickup, the shark needs an incoming pin, and station 09 needs a transfer to holder 9. Each has a different detection delay.
4. Use **Diagnostic history** to review the results. On Beginner and Intermediate, **Show unresolved causes** reveals the component and sensor evidence when you want help. The open journal updates automatically as indications appear and repairs are verified.
5. Follow the [in-game service controls](../godot/MAINTENANCE.md). Find the affected machine, isolate it, inspect the mechanism, clear or repair the condition, restore protective parts and verify the restart. RESET alone cannot remove a jam. A 100% rate can produce another jam on a later eligible event after the cooldown.

To practice return work, enable just **Ball jam in the accelerator** on pair 03/04. The dash in the code column means the jam itself has no code. Run a practice cycle on 03 or 04 and follow the ball into the return. After four seconds of powered stall from cold, the lane that fed the ball reports BA. Its partner can keep running while the shared return is blocked. The separate **BA** setting disconnects the simulated AS cable and trips both lanes. The second pair's settings never apply to the first pair.

## Controls and presets

There are 46 controls for each machine and two for each accelerator. Disabled entries retain their values. Each slider and number field covers 0–100% in steps of 0.01 percentage points. A positive edit enables that entry. A zero rate consumes no random draw. Each of the six presets is editable and saved separately. Reset restores the selected preset across all four lanes and both pairs. Closing without saving discards edits.

| Factory preset | Per-event rates | Same-fault cooldown | Automatic practice |
|---|---|---|---|
| Normal operation | All off | 30 s | Off |
| Beginner technician | 0.25% per transfer or pickup, 1% for selected obstructions | 90 s | On |
| Intermediate technician | 0.25–2% | 60 s | On |
| Advanced technician | 0.75–4% | 30 s | On |
| High-fault stress testing | 7.5–20% | 10 s | On |
| Custom configuration | All off | 30 s | Off |

These rates are invented for practice. A percentage applies to **one eligible event**. Ten pins passing a guide can give ten trials, while a sweep travels once. Rates do not have to sum to 100%. A successful trial can lose to another incompatible condition on the same mechanism. The cooldown is configurable from 0 to 3,600 seconds per setting and starts at activation. Independent stations and unrelated mechanisms can carry simultaneous problems. An open service case suppresses additional local trials. An energized pair remains available with one member at STOP, subject to the shared service interlocks.

Automatic practice requests unscored work at 5, 10, 15 and 20 simulation seconds. Each machine alternates a SET stroke with detection and respotting. The next request comes after 24 seconds, with a 3-second retry for busy or unready equipment. Lane 01 is reserved for the bowler whenever a scored game is underway or the player is bowling. Lanes 02–04 can feed a house ball from their pit when the pair is free. This is a practice feed, without a simulated customer approach or a scored throw. Timing choices are simulation settings.

- **Cycle lane** requests an unscored stroke on the selected machine. A SET stroke operates the holders. A detection stroke uses the tongs when pins stand.
- **Test 50–59** samples a diagnostic rack with Enable 50 ERR enabled. Only standing positions qualify. A missed detector change starts a 40-second wait in Training. Manual mode evaluates the miss at the sample. If the miss persists, the lane stops with the corresponding code. A successful test returns to STOP without an error. Code 50 is position 10.
- **90–95** require an interrupted cycle. Stop a moving table or sweep in the game and request RUN. The controller evaluates the resulting A, G, SM and ST positions. Toggling a parked machine does not run this trial.

Before any profile is saved, existing center incidents and Sandbox base rates continue to work. A saved profile replaces both automatic sources, including when all rates are zero. Free Bowling stays free of generated faults. Mechanic Training, Expert Challenge and explicitly requested Sandbox exercises keep their separate scenario rules. The original sandbox data override remains temporary.

## History and replay

![A registered J1 and a second pending elevator condition with the contact readings revealed](images/gs-fault-history.png)

A history row begins when the physical or electrical condition appears. The lane or pair, time, configured probability, component, cause, sensor reading, displayed code and resolution are recorded separately. The journal can show **No code** for a pending timer or a cleared cold obstruction. A verified repair closes a detected case. A group of overlapping problems may need more than one verification. History holds up to 256 events per controller, preserving open records preferentially. This journal covers profile-generated incidents. Hand-placed objects and explicit training scenarios use the existing machine diagnostics.

**Expert** hides pending trials. After detection, an unresolved entry shows the lane or pair, code and detection time. Its cause, original trial time, rate and internal evidence stay hidden until resolution. To investigate it, compare the controller readings with the motion on **F3** and use [Field service](FIELD_SERVICE.md) at the machine.

The automatic seed is shown while the profile runs. To repeat a session, enable **Fixed seed**, enter that number and start a fresh session with the same profile and sequence of machine operations. A separate random stream per building lane and setting keeps one code's draws independent of unrelated edits. The number of eligible events matters. Different bowling physics, maintenance actions, machine states or timing can change the observed sequence.

The editor stores all six presets in `user://gs_fault_profiles.json` with a temporary write and rename. Save slots also contain the active profile, actual seed, practice schedule and controller inputs for both pairs. Loading replays each stream and restores the journal independently of later edits to the preferences file. The game reconstructs the deck and machine state on load. It does not snapshot every intermediate rigid-body transform or animation frame. Save between strokes for the closest physical reproduction.

## Technical basis

The modeled controller is GS-X Nexgen with advanced guarding. [Brunswick GS-Series Troubleshooting 47-902739-000](https://brunswickbowling.nyc3.cdn.digitaloceanspaces.com/production/document-library/Service-Manuals/Pinsetters/GS/BB_Service_Service-Manuals_GS-Service-Manual-Troubleshooting_47-902739-000.pdf) lists 47 codes in Table 6-1 on page 6-5. Table 6-2 on 6-6 gives the six invalid positions. Pages 6-8 through 6-12 link indications to the physical causes. The [controller crosswalk](GS_NEXGEN_DIAGNOSTICS.md) lists every event, switch, page, interpretation and recovery assumption. The [machine reference](GS_SERIES_REFERENCE.md) covers the layout, diagrams, firmware assumptions and source editions.

| Mechanism | Simulated observation |
|---|---|
| EJ | The caught pin stops the shovels, from underneath or against the structure on top. The controller waits for 6 seconds without an EC pulse under drive. This interval starts at the last pulse. |
| EL | The pin guide blocks the path and holds the count switch for 5 seconds. |
| 01–10 | A holder waits 40 seconds in Training or 90 seconds in Manual (p. 6-8). |
| 50–59 | Training allows 40 seconds after a diagnostic miss. Manual checks at the sample, an inferred timing. |
| P0 | Table detection checks OOR at the B switch. |
| 60–67, 70–76 | A short, open circuit or physical guard obstruction changes an expected contact edge. |
| J1, J2 | The swing shaft cannot return after setting or the table cannot rise home. TS1 and TS2 respond to the corresponding mechanism. |
| 90–95 | An interrupted clearing attempt leaves an inconsistent set of contacts. The game models the resulting positions. |
| JAM, BA | The same incoming ball remains physically in the channel. A cold blockage alone produces no BA. A cold powered stall trips in four seconds. A warm return can trip sooner. The independent AS disconnect can produce BA without heat, per 6-12. |

JAM is a practice setting. PF is a power restoration indication driven by the existing power controls and is excluded from random trials. None of the 47 entries from Table 6-1 are omitted. Each has at least one modeled cause, with additional documented possibilities outside the simulation. Four seconds is an assumed trip delay. Pins move by contact and friction ([rigid-body machine](RIGID_MACHINE.md)), and lodged objects have collision models of their own. [Live contacts](STROKE_FEEDBACK.md) follow shaft travel. During a powered table return, TS1 or TS2 starts a reversal to C or 1.5 seconds, as described on Service pp. 2-13–2-14. Staged F6 cases can still check TS1 at completion or pose a held table for TS2. Use F9 to interrupt a moving drive at a specific shaft angle. The simulation has no measured thermal curve, manufacturer failure statistics or firmware timing trace. This is a game reference and should never be used as real maintenance guidance.

### Code and tests

- [FaultProfiles](../godot/scripts/session/fault_profiles.gd) owns validation and persistence. [FaultSettings](../godot/scripts/ui/fault_settings.gd) owns temporary edits.
- [Practice traffic](../godot/scripts/session/practice_traffic.gd) requests work. [PinDeck](../godot/scripts/bowling/pin_deck.gd), [PinsetterCycle](../godot/scripts/mechanics/pinsetter_cycle.gd) and [AcceleratorJam](../godot/scripts/mechanics/accelerator_jam.gd) report mechanical opportunities.
- [MachineProbabilities](../godot/scripts/core/machine_probabilities.gd) draws conditions. LaneSimulation applies them through FaultEffects. Only the controller monitors and diagnostic engine derive alarms.
- [Core tests](../godot/tests/core/test_machine_probabilities.gd), [settings and save tests](../godot/tests/game/test_fault_settings.gd), [stroke tests](../godot/tests/game/test_probability_strokes.gd), [pair service tests](../godot/tests/game/test_pair_service_visuals.gd) and [physical interaction tests](../godot/tests/game/test_auxiliary_service.gd) cover independent conditions, electronic evidence, service access and recovery.

## Verification on December 13, 2026

These historical runs used the earlier 90-second load timer. The current [practice tests](../godot/tests/game/test_practice_start.gd) cover the 40-second delay for 09 and 59.

Two practice runs used the main Godot scene at 120 physics ticks per second for 160 simulated seconds each. In the first, only EJ on 01, station 09 on 02 and EL on 03 were enabled at 100%. The fourth lane completed further service cycles while the other three were stopped. In the second, all rates were zero. All four machines continued cycling and the journal stayed empty.

| Lane | Condition time | Detection time | Evidence |
|---|---|---|---|
| 01 | 7.208 s | 12.124 s | EC pulse gap reached six seconds. The last shovel pulse preceded the obstruction. |
| 02 | 41.106 s | 131.106 s | Switch 09 stayed open for exactly 90 seconds. |
| 03 | 32.440 s | 37.440 s | Pin count stayed closed for exactly five seconds. |
| 04 | None | None | Thirty shark passages by the end of the run. |

The isolated controller run passed 307 tests and 35,166 assertions. The full game run launched during development passed 352 of 354 tests. The meter-placement test had aimed outside the narrow landing. The J1 recovery test needed to observe the actual arm release before attempting RUN. The corrected five-script run passed all 37 tests and 2,650 assertions, including both regressions. A separate session and save run passed 27 tests. These groups overlap. The entire game suite was not repeated after the fixes.

The contract, offline backend and Blender Python suites passed 42, 163 and 49 tests respectively. The macOS export passed local code-signature verification and a Metal launch check. The pictures above are viewport captures from the running project.
