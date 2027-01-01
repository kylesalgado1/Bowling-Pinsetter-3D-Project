# GS-X Nexgen controller reference

See the [per-code matrix](GS_TRACEABILITY.md), [Rust integration](NATIVE_CONTROLLER.md) and [measured stroke model](STROKE_FEEDBACK.md). This is a design reference for the simulator. Never use game procedures to service real machinery.

## Scope and source editions

The simulator assumes GS-X with Nexgen, Advanced (CE) guarding and the setup options available with software 4.95.21 or later. This identifies a feature set. No Brunswick controller firmware was available to test. The pair has a common accelerator, safety power controller and power supply. Each pinsetter has its own contacts, drive monitoring, STOP/RUN input, service case and display.

| Official document | Pages used |
|---|---|
| [Operations & Service Manual, GS-Series with Base/Fixed Guarding, 47-902735-000, January 2018](https://brunswickbowling.com/uploads/document-library/Service-Manuals/Pinsetters/GS/Service-Manuals_GS-Service-Manual-Full-47-902735-000-Rev-1-10-18.pdf) | Sections 2, 3, 4 and 6 carry the December 2017 revision. Switch diagrams 2-3 through 2-15, drive 2-26, setup 3-23 to 3-24, diagnostic entry 3-29, cycle charts 4-9 through 4-16 and 4-21 through 4-24, controller tables 6-5 to 6-6 and cause lists 6-8 through 6-12. |
| [Standalone Section 6, Troubleshooting, 47-902739-000](https://brunswickbowling.nyc3.cdn.digitaloceanspaces.com/production/document-library/Service-Manuals/Pinsetters/GS/BB_Service_Service-Manuals_GS-Service-Manual-Troubleshooting_47-902739-000.pdf) | No printed revision found. Printed page 6-N is PDF page N. Alarm behavior 6-3, display names 6-5, invalid positions 6-6, causes 6-8 through 6-12. |
| [GS-X with Advanced (CE) Guarding Operation Manual, 47-902005-GBR, August 2019](https://brunswickbowling.com/uploads/document-library/Operation-Manuals-User-Guides/Pinsetters/GS/47-902005-GBR-GS-Operators-Guide-Complete-8-13-19.pdf) | CE safety controls 15–17, work areas 29–34, examples of power isolation, jam recovery and PF 35–40, version-specific display table 46. |

Page numbers below are printed labels. [Document inventory, hashes and PDF page offsets](../data/documentation/SOURCES.md) and the [Brunswick library](https://brunswickbowling.com/bowling-centers/service-and-support/document-library) identify the originals. In the 2018 manual, 6-5 and 6-6 are PDF pages 217 and 218.

The 2018 setup pages support enabling OOR, 50-series indications and PF. The game uses all three. The first two are checked against 3-23 and the diagnostic entry requirements against 3-29. Page 3-24 identifies the minimum version for the PF option. The CE manual takes precedence for the safety power controller.

### Reading the diagrams

The drawings below summarize switch relationships. They are original schematics, without a scale or wiring pinout. Each arrow represents a motion or a signal.

```text
         right frame                         right guide tower
      A  B  C  D cluster                     OOR          TS2
             ^                                ^            ^
       table shaft cam                  detection depth   jam on rise
             |                                |            |
             +-------- table and pin holders -+------------+
                         |                |
                 detector plates     rear swing shaft -> TS1
                         |
                  holder switches      tong assembly -> ST

 left-front attenuator -> G          sweep crank forward -> SM
 elevator shovel rollers -> EC       shark pin guide -> pin count
 accelerator drum thermal contact -> AS lead -> shared controller
```

Figures 2-1 to 2-4 show the switch layout, cam direction, EC roller and G attenuator. Figures 2-7 through 2-13 show the tower, holder plate, tongs, sweep and jam contacts. Figure 4-7 shows why the tong and sweep readings change at different times.

```text
standing-pins cycle, first delivery                        4-11 / 4-12
   ball -> drop guard (G) -> leave A
      detection    A -> B -> C -> D -> A    counterclockwise
                        |         |
              OOR made? |         +--- tongs finish closing (ST opens)
                 yes -> read holder changes
                  no -> suppress detection, return to A, keep G, report P0

   lift standing pins -> sweep away and back (SM opens then closes)
      respot       A -> D -> C -> B -> A    clockwise
                        |         |
                   reopen tongs   +--- ST made, release grippers
   raise guard (G opens) -> ready
```

The diagram shows the standing-pin cycle. [Live shaft and linkage measurements](STROKE_FEEDBACK.md) let the controller stop on a failed edge while a stroke is moving. The simulator preserves the existing delivery and scoring model. The [motion crosswalk](GS_MOTION_SOURCES.md) separates the printed switch order from inferred contact widths and lists alternate cycle paths. Staged exercises and older saves can still use compressed feedback.

## Display and trigger crosswalk

The general references are Tables 6-1 and 6-2 in both service documents, the detailed cause pages below and the CE display table on p. 46. Each displayed code needs its own measured condition. The last column names the scenarios of the game, not all possible causes.

| Code | Controller condition | Simulated scenario and source |
|---|---|---|
| P0 | A detection stroke reaches B without a preceding OOR contact. Skip the holder reading and return the table home with the guard down. | An off-spot pin obstructs the stroke. Clear deadwood while retaining standing pins. A broken OOR switch or its broken wiring gives the same code. See 2-9, 4-15/16 Fig. 4-9, 4-23/24 Fig. 4-13 and 6-8. |
| 01, 02, 03, 04, 05, 06, 07, 08, 09, 10 | Each holder has its own load timer. The manual specifies 90 seconds on p. 6-8. Training allows 40 seconds and Manual uses 90. | A pin stuck at the corresponding distributor station prevents transfer. With a dead holder solenoid the pin waits above the holder, and with a broken holder switch it lies in the holder unseen. See 2-10 and 6-8. |
| 50 | Missed standing pin 10 during a machine cycling test with Enable 50 ERR set to Y. | Plate misalignment at position 10. See 2-10, 3-23, 3-29 and 6-9. |
| 51, 52, 53, 54, 55, 56, 57, 58, 59 | Same diagnostic condition for positions 1 through 9, respectively. | Misaligned plate at that position. A loaded holder opens on contact and an empty one closes. A missing change for an expected standing pin is the evidence. See Fig. 2-8 and 6-9. |
| EL | The pin-count input remains made for 5 continuous seconds. | Jam at shark guides or linkage, stuck contact, shorted wiring or a board fault. See 2-15, 6-5 and 6-12. |
| EJ | No EC roller pulse for 6 seconds while the distributor drive is commanded on. | Drive or transport fault, slipping belt, wedged shovel or lodged pin. See 2-5, 6-12. |
| J1 | TS1 made. The rear holder shaft cannot return to horizontal after setting new pins or the circuit reports a false closure. | Obstruction, actuator misadjustment or short. See 1-23 Fig. 1-20, 2-13 Fig. 2-11 and 6-12. |
| J2 | TS2 made on the guide tower. The table cannot rise home or its sensing circuit reports a jam. | Object wedged above the table, table geometry, spring adjustment or wiring. See 2-14 and 6-12. |
| BA | The energized pair senses an open thermal protection circuit or loss of AS continuity. | Stalled drum overheating, damaged or disconnected cable. See 2-26, 6-12 and CE p. 46. |
| PF | Power returned to the Nexgen after a power interruption. | The game models the power controller's restart indicators and STOP/RUN acknowledgement. See 3-24 and CE pp. 15–17, 35–40, 46. |

The game uses the project identifier P0 with a zero. The description on 6-8, the cycle text and the CE table print PO with a letter O or the name Pin OOR. BA and AcelOff designate the same accelerator indication on Nexgen.

### Pin timers and fault stops in the simulator

**EJ** uses the EC watchdog. A real pin that holds a shovel back stops the chain: one stuck underneath the elevator, or one wedged against the structure on top ([ADR 0016](adr/0016-a-stuck-pin-stops-the-elevator.md)). An attempted pin exercise with no available pin releases its load immediately. When a player removes the obstruction, the previous stop can remain on the LCD until a start key is pressed. Expert requires the rear guard to be refitted before the test. In assisted play, a retry with the cover set aside waits for an actual shovel pulse. A successful pulse verifies elevator motion while the cover remains a separate service item. The cover position never supplies a missed pulse.

**EL** uses the pin-count switch. A loose pin resting on the guide or switch, or wedged against an incoming pin at the shark inlet, can hold that switch without a random fault. The simulator requires 0.2 seconds of stable contact to ignore a bounce. The controller then times five continuous seconds of closure. An ordinary passage produces one pulse and leaves the switch open.

Belts, pans and rollers move the pins by contact and friction ([rigid-body machine](RIGID_MACHINE.md)). No part guides a pin along its way. A blocked pin stays where the contacts hold it and cannot advance its count. The holders and the spotting tongs carry pins in their own grip during a table stroke.

Both **40-second** delays belong to Training. Manual allows 90 seconds for a holder to load and checks 50–59 at the sample. No numeric detector delay appears on p. 6-9, so immediate sampling is an inference. For 01–10 the clock starts when the holder requests a pin. Mechanic Training stages the blocked feed immediately, so a 09 exercise needs no throw. In F6 practice the station 9 trial occurs when the distributor attempts that transfer. For 50–59 the clock starts when the diagnostic rack first misses an expected standing pin. Repeating the same miss preserves the deadline. A new sample that clears the miss cancels that timer.

When the controller raises an error, the affected pinsetter stops and its pin light goes dark. If the sweep is forward and the powered release can operate, the guard drops without sweeping the deck. EJ leaves the sweep in place. A blocked guard (75) stops on the obstruction, and interrupted clearing positions (90–95) retain their recorded poses.

With power ready and both switches at RUN, SET and RESET retry any code without requiring a repair action. An immediate fault keeps the lane stopped and shows the code the controller detects now. A timed retry relights the pins and starts a fresh interval. The lane stops again if the pin-count switch stays closed for 5 seconds (EL), the elevator misses its pulse for 6 seconds (EJ), or a pin check still fails at its selected deadline. A good reading during the interval can clear the fault.

### Contact sequence checks

The left code means the contact was made when it should have been open. The right code means the required closure did not occur. A contact at rest alone cannot trigger these alarms. The simulated electrical faults are shorted and open contacts and wires, an unplugged switch or motor, a dead motor and a dead solenoid. A staged pin or a real loose body under the moving guard can prevent G from closing for 75. The simulation checks the remaining path again on a retry.

| Input | Unexpectedly made | Missing closure | Command being sampled | Detailed pages |
|---|---|---|---|---|
| A | 60 | 70 | Leave table home / arrive fully raised | 2-4, 6-9, 6-10 |
| B | 61 | 71 | Cam outside / inside the B window | 2-4, 6-9, 6-10 |
| C | 62 | 72 | Cam outside / inside the full-extension window | 2-4, 6-9, 6-11 |
| D | 63 | 73 | Cam outside / inside the D window | 2-4, 6-9, 6-11 |
| SM | 64 | 74 | Sweep travels away / comes back forward | 2-12, 6-9, 6-11 |
| G | 65 | 75 | Sweep raised / fully in guard | 2-6, 6-10, 6-11 |
| ST | 66 | 76 | Tongs closed / tongs open | 2-11, 6-10, 6-11 |
| OOR | 67 | Miss at B, P0 at A | Tower contact before entering the detection region / failure to reach that region | 2-9, 4-15, 6-8, 6-10 |

For 75, the summary wording on 2018 p. 6-5 conflicts with the G designation. The implementation follows Fig. 2-4, the detailed 6-11 description and GS-X CE p. 46. There is no 77 in these tables.

**Sweep obstruction in the simulator.** The first cause for 75 on p. 6-11 is a pin or ball beneath the descending sweep. Mechanic Training has a button for each. The ball is a real 12 lb house ball that the mechanic puts on the pit belt afterwards. The live guard also tests its path against loose pins and balls. The fallen pin lies on the lane with its widest section under the forward board. Its position and angle are simulation choices. A mesh contact calculation limits the drop to about 0.248 seconds of the 0.433-second clip, approximately 121 mm above the boards. These are measurements of the game model. The controller samples G at the blocked stroke endpoint. The manual gives no exact timeout on p. 2-6, and this model omits a separate timeout delay.

The pin has collision for bowling balls and loose deck pins plus a separate grab target. It is a lodged service object outside the scored rack. Either start key samples the guard again. While it remains blocked the display shows 75 and the wagon and table stay still. Removing the obstruction lets the released board fall from its current position, including a hand lift, even during simulated lockout. Gravity continues only while the remaining arc is clear. G closes at the lower stop if the contact is healthy. The fault stays latched and no powered stroke starts. After restart a live cycle consumes its original drop once. A staged exercise with no pending delivery returns the guard home. A restart pressed during descent waits for the lower stop before the next movement. This passive release is a simulation assumption.

![Lane 01 stopped on code 75 with the bottom of the sweep resting on the pin](images/gs-sweep-75.png)

[Contact and reach tests](../godot/tests/game/test_sweep_obstruction.gd) cover all four machines. [Rack and delivery tests](../godot/tests/game/test_pin_controls.gd) cover a physical delivery with 75, display acknowledgement, service and restart, and independent SET and RESET patterns.

### Incomplete clearing

At restart the controller compares the four readings below. A is made at table home, G at guard down, SM with the sweep forward, ST with tongs open. The interrupted poses all lack SM. See 6-6, Table 6-2 and 6-12.

| Code | A | G | SM | ST |
|---|---|---|---|---|
| 90 | closed | open | open | closed |
| 91 | open | open | open | closed |
| 92 | open | closed | open | closed |
| 93 | closed | open | open | open |
| 94 | open | open | open | open |
| 95 | open | closed | open | open |

A staged interruption leaves the mechanism in one of these positions, then attempts a restart. The state machine independently recognizes the observed signature. The isolated sweep adjustment abstracts manual repositioning of the coupled mechanisms. It restores home, forward, guard up and tongs open for the subsequent test. A broken SM switch leads to the readings of 90 as well. The sweep then stands at the front, and a new switch is the repair. Individual hand-cranking and stored-energy handling are outside this model.

## Implementation and assumptions

[Operating conditions](DRIVE_CONDITIONS.md) can also cause a missing A–D or SM edge, a TS2 reversal or a loss of EC pulses. F9 servicing changes the underlying motor. The existing sensor and timer checks still decide the indication.

- [NexgenCycle](../godot/scripts/core/nexgen_cycle.gd) tracks contact positions, commands and the first failed sample. Electrical faults and actual reported switch readings override idealized positions. [ControllerMonitors](../godot/scripts/core/controller_monitors.gd) steps to each deadline in integer milliseconds. Repeated requests for the same holder cannot postpone its timeout. Stopping pauses demand and resets elapsed time. A successful pin load cancels only its own request.
- [AcceleratorLink](../godot/scripts/core/accelerator_link.gd) distinguishes a blocked passage, energized drive, thermal trip and latched indication. A new physical blockage can be removed without a BA case. Four seconds of powered stall is a game delay. No measured thermal curve was available. An explicit BA exercise with an object starts at the hot stage. A new blockage inherits residual heat from either lane. The assumed full cooldown takes 20 seconds. AS loss requires no heating. The existing five-second dual-STOP reset is a field-experience option. The CE power-cycle path is also supported. Neither timing is a manufacturer specification.
- [GameSession](../godot/scripts/session/game_session.gd) and [SandboxTools](../godot/scripts/session/sandbox_tools.gd) stage detector exercises from STOP by combining diagnostic selection and RUN into one game input. They use a full test rack without submitting a scored delivery. The selected condition can be hidden until the controller detects it. The physical scene's delivery path remains separate. The model uses discrete switch samples and controller time, without an electrical circuit solver.
- The [error registry](../data/error_codes/error_codes.json) retains additional suspects from the troubleshooting pages. [Service steps](../data/repair_procedures/) define the modeled subset. 94 of the 245 listed causes can be staged and repaired, in 117 variants. Random faults draw from 72 of these: every variant of EL, EJ, J1, J2 and BA and one cause of each other code. Mechanic Training has a button for each of them, and five for the stuck ball of BA ([ADR 0017](adr/0017-a-button-for-each-cause.md) lists the causes without one). [FaultEffects](../godot/scripts/core/fault_effects.gd) changes physical or electrical state. A random draw or a training selection cannot directly set the display. Probabilities are gameplay tuning.
- In the game, set the lane to STOP for service, even on Expert. Stop both lanes to grip a ball in the shared accelerator and for AS/P1 field service. Simulated main power and lockout are optional. Restore any interrupted power and acknowledge PF if displayed before testing. A reset alone cannot remove an obstruction. This shortcut applies only in the game. Real CE lockout, guarding and maintenance requirements depend on machine configuration, work area and local procedures.
- Controller regression tests cover [timing, edge and position checks](../godot/tests/core/test_nexgen_cycle.gd), [panel service in the real main scene](../godot/tests/game/test_nexgen_service.gd), [mode selection](../godot/tests/game/test_modes_session.gd), [sandbox](../godot/tests/game/test_sandbox_tools.gd) and [save/replay](../godot/tests/game/test_session_save.gd). The main-scene service test uses operator controls and component IDs, with accelerated watchdog waits. [Player reach tests](../godot/tests/game/test_procedure_reach.gd) exercise navigation separately.

## Configured probabilities and history

[MachineProbabilities](../godot/scripts/core/machine_probabilities.gd) handles the lane-addressed `probability_opportunity` input. [FaultProfiles](../godot/scripts/session/fault_profiles.gd) stores percentages for 01, 02, 03, 04 and the shared 01/02 and 03/04 accelerators. The configuration boundary converts each enabled percentage to a fraction from 0 through 1. The numbers, presets and cooldowns are simulation choices. Brunswick gives failure conditions and possible causes in [Troubleshooting, pp. 6-5, 6-6 and 6-8 through 6-12](https://brunswickbowling.nyc3.cdn.digitaloceanspaces.com/production/document-library/Service-Manuals/Pinsetters/GS/BB_Service_Service-Manuals_GS-Service-Manual-Troubleshooting_47-902739-000.pdf). Those pages supply no incidence rates.

The table records when a condition may be introduced. A code can appear later on the controller, once the relevant sample or timer agrees. The number in the trigger column refers to the printed page in the standalone troubleshooting document.

| Opportunity | Eligible setting | Condition introduced | Trigger |
|---|---|---|---|
| `load` | 01–10, the requested position only | Pin blocks its distributor station | Unconfirmed for 40 s in Training or 90 s in Manual (6-8) |
| `guard` | 65 or 75 | Shorted G or pin beneath the guard | G still made while up, or missing while down, 6-10 and 6-11 |
| `detect` | P0, 66 or 67 | Off-spot pin, shorted ST or shorted OOR | Missed detection height, failed tong closure or unexpected OOR, 6-8 and 6-10 |
| `sweep` | 64 or 74 | SM short or open circuit | Sweep leaves / returns forward, 6-9 and 6-11 |
| `set` | 60–63, 70–73, 76 or J1 | Contact fault on A–D or ST, or pin lodged at rear swing shaft | Commanded edge or TS1, 6-9 through 6-12 |
| `lift` | J2 | Pin wedged above table | TS2, 6-12 |
| `elevator` | EJ | Pin at bottom of elevator | No EC pulse for 6 s under drive, 6-12 |
| `shark` | EL | Pin jam at shark guides | Pin count held for 5 s, 6-5 and 6-12 |
| `accelerator` | JAM or BA, one trial group per pair | Cold ball obstruction or disconnected AS lead | JAM is a game setting. A jam alone has no display code. A later thermal opening or disconnected AS can produce BA, 6-12. |
| `diagnostic` | 50–59, expected standing positions only | Misaligned detector plate | Missed holder change with Enable 50 ERR on (6-9), followed by a 40 s wait in Training only |
| `interrupted` | 90–95 on restarting an interrupted stroke | Sweep left out of position with the corresponding table and tong pose | A real RUN request matches all four contacts in Table 6-2, 6-6 |

The `configure` input contains the lane number, seed, rate table, enabled flag and cooldown in milliseconds. It changes no machinery and does not generate a trial. A configured lane bypasses the earlier random draw on ordinary ball and motion events. Explicit training exercises still pass through their own scenario hooks. Free Bowling never draws a configured cause. Direct opportunities are ignored while a forced scenario is waiting, an existing case is open, the power is isolated or the mechanism cannot run. The detector rack requires diagnostic mode. The scene offers a pre-restart pose check only for a stroke interrupted at STOP. An absent pin cannot cause a missed detection, and ST trials are restricted to strokes that use the tongs.

An F6 trial for 70, 74 or J1 can reserve its cause until the matching return finishes. The return applies the condition and samples the switch without another roll. Replay preserves the reservation. Activation and cooldown start at that sample. J1 requires new pins in this path. Staged contacts at completion can stop directly. During a live table return, TS1 or TS2 instead initiates backing to C or 1.5 seconds. In F9, a mechanical bind or supply cut affects the shaft during travel. A and SM reflect actual position through a pause. The controller retains only the interrupted command for possible restart.

The odd lane owns the single accelerator draw and history for the pair. Either lane running keeps that drive energized (OSM p. 2-26). The simulator allows a new jam or AS failure when the odd lane is at operator STOP and its partner is running. It suppresses new shared trials if the owner already has an open case. A shared trip then remains serviceable at the owner even while stopped. If a cold jam precedes an unrelated stop on the owner, the motor can still heat while the other lane runs. The history records a BA shown only on that other panel without replacing the first case. This division of service ownership and display behavior is a simulation choice.

Each setting uses a random stream derived from the seed, lane number and code. Only an eligible opportunity advances its stream. The cooldown for that setting runs from activation on the controller clock. Reapplying settings retains the history and cooldown timestamps. A seed change starts fresh streams. No probability is evaluated on a clock tick. At zero the setting is skipped. At 100% every eligible trial succeeds. If multiple mutually exclusive trials succeed together, the lowest roll divided by its probability selects one alternative. A table and sweep sequence admits one outstanding interruption at a time. Different stations, elevator, shark and accelerator can have concurrent causes. One active jam at a station excludes a duplicate there. A full probability table need not sum to 100%.

The controller records successful physical activations separately from the displayed error. Each history row includes lane or pair ownership, simulation time, opportunity, requested probability, random roll, cause and variant, affected component, relevant contact reading, observed display code and verification time. An empty display field is meaningful while a timer is pending or a cold jam was removed before overload. A protective stop or reset does not mark a case resolved. The affected component must be restored and verification must pass. A cold blockage that never opened a case is resolved when its removal is confirmed. Entries persist across settings edits. The most recent 256 activations per machine are retained, protecting unresolved entries from eviction.

The lane-pair input log records configuration and opportunity events in order, with the seed represented as text to preserve 64-bit values. Replay reconstructs active causes, stream states, clocks and history without issuing extra motions or scoring a ball. [Core regression tests](../godot/tests/core/test_machine_probabilities.gd) check every supported case, simultaneous faults, disabled and incompatible opportunities, contact timing, exact JSON replay and independent verification.
