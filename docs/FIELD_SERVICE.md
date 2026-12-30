# Field service in BowlingSim2027

All work here takes place inside the game. Its access checks, simulated jacks, part handling, electrical values and simplified isolation rules cannot establish safe conditions on real equipment.

## Try a blind diagnosis

1. Start **Sandbox** as a mechanic. Choose **Expert** to hide automatic cause hints. At a motor, switch, solenoid or AS plug, press **E** to select the mounting, then **F → Field service → Exercise → Blind exercise**. The game chooses a fault on that lane. More exercises can coexist. The named exercises let a second player set up specific combinations.
2. Operate the simulated machine. Observe which mechanism actually moves, the displayed code and the switch trace. A failed switch can leave the controller waiting after the mechanism has reached its stop.
3. Select a mounting within reach. **F → Field service → Meter → Equip meter** selects the existing ohmmeter tool. Move each probe independently. **Hold reading** freezes the display. **Log voltage** records minimum and maximum at those two points for up to 60 simulation seconds. Close **F**, operate the controls and reopen the same mounting to read the capture. One recording is available at a time. It ends on a new session or reload.
4. Set the in-game lane to **STOP** for changes. For AS and P1, stop **both lanes**. Each lane accepts its NEXGEN switch or rear mechanic’s stop. You can leave main power on, including on Expert. Open **Connector → Inspect mounting** and **Unplug** to examine the contacts. A new lead, a new terminal and seating the plug are separate actions. A removed switch or solenoid can be refitted in its previous condition or replaced. Bracket position and clamp security survive a part swap.
5. Refit guards. If you used the optional lockout or switched off main power, [restore the pair controls](../godot/MAINTENANCE.md#restart-a-stopped-lane). Return to RUN and use **SET** or **RESET**. Watch the stroke and feedback. A cleared display alone cannot verify a repair. A stalled sweep must finish the interrupted movement. An elevator with a serviced drive or EC path must produce an accepted shovel pulse.

The **Drive** tab is available in Sandbox and Bowling Center Operations. The **Exercise** tab is Sandbox-only. Existing guided registry tests and matching shelf spares remain available. The game keeps one shared AS connector on each pair, 01/02 and 03/04. **Both lanes must be at STOP before gripping a stationary ball in their shared accelerator, whatever caused BA.** The grip interlock and the existing five-second reset timer are independent. See [maintenance access and controls](../godot/MAINTENANCE.md).

[Withdrawn AS plug and open connection](images/gs-field-meter.png) · [Reconnected AS plug](images/gs-field-seated.png) · [Broken sweep belt](images/gs-field-belt.png) · [Nexgen P1](images/gs-field-p1.png)

## Read a virtual branch

The meter uses the selected lane, actual drive request, contactor state, switch position, connector state, load and protection. A different code on the display does not change the reading. The diagram shows six abstract test jacks arranged from source to return. Two adjacent points isolate one segment in the game's resistance model. Moving farther apart includes the intervening segments.

| Probe span | What it measures in the game |
|---|---|
| Source to Return | Available virtual supply. A switched output can read zero while idle. Use voltage logging to catch the demand. |
| Source to Fuse out | Selected protective link. The board selector distinguishes both sides of a pair and both directions of table rotation. The virtual Nexgen cover must be off to access board targets. |
| Sense or Fuse out to Feed | Upstream path, including the right-side header on its switch circuits. Some motor branches show a relay in place of a fuse. |
| Feed to Lead | Conductor, independent of the plug condition. |
| Lead to Contact, Device or Motor | Connector joint. A displaced latch has high resistance. An intermittent contact alternates with simulation time. |
| Last two jacks | Local actuator, contact or winding. An open switch can be normal at that cam position. Compare the physical position with controller feedback. |

**LIVE** means simulated voltage is preventing an Ω or continuity test. Set the lane to **STOP**, or both lanes for AS and P1. The game automatically isolates the virtual test points for those two meter modes. This is a simulation shortcut. It leaves the pair's main supply unchanged, so **Volts** can still show voltage at STOP.

**OL** means an open path. **FLOAT** means that the voltage reference is missing between breaks. **CLOSED** indicates at most 2 Ω. **HIGH Ω** indicates a finite path above that threshold. A sound 12 Ω winding therefore reads HIGH Ω on continuity. Resistance distinguishes it from a short or open winding. A short in the harness can bypass a disconnected switch.

## Cases to compare

| Display | Distinguishing evidence |
|---|---|
| **75** | A release feed break, failed coil or open link can leave the sweep up. With a missing G signal, the sweep can be physically down. A replacement link blows on the next demand if a shorted coil is still connected. |
| **64** | The sweep stays at SM with an open feed, a broken belt or a blocked drive. Compare motor voltage, the mounted belt and the brake. See [mechanical maintenance](MECHANICAL_SERVICE.md) for tension, support, bearings, fitment and consequences. |
| **66** | Check actual tong movement against ST. A lost coil supply can leave the tongs open and the pins ungripped. |
| **71** | A missed B cam can result from bracket offset, wire damage or an open terminal. Moving too far in the other direction holds the contact closed. An unsecured clamp can drift on subsequent strokes. |
| **EJ** | Observe the shovel and compare the EC contact with its circuit. A working lift with lost feedback and a stopped distributor can both time out. |
| **BA** | Check the common return, AS path and odd-side P1. Clearing a jam leaves electrical damage intact. A jam and a disconnected lead can originate on opposite lanes of a pair. |

## Check physical feedback

* A switch can stay open, weld closed, chatter or move out of alignment. A bracket shifted toward the cam can close before contact. Moving it back without tightening allows it to slip on the next drive demand. A worn make or break initially retains the previous level, changes at 8 ms, rebounds at 12 ms and settles at 18 ms. These are simulator estimates. The EC and count paths require a clean pulse in the simulation.
* For a motor exchange, use **STOP** and remove its plug first. The table also needs its simulated support. Reinstalling an open winding leaves it open. A new motor leaves the separate belt, linkage, bearing, feed contacts and fuses in their existing condition.
* A [shark lead](images/gs-native-shark.png) can go open while the counting rod still works. A [limiter failure](images/gs-native-limiter.png) leaves the holder swing latched through a shallow SET. A [holder lead](images/gs-native-holder.png) can keep an individual pin in the table. Observe the next real stroke after service. The limiter cycle uses a short carriage constraint and simulated retention of horizontal pins. The 180 ms demand window is estimated.

## Manufacturer evidence

Page labels below are printed page numbers. The [source register](../data/documentation/SOURCES.md) gives editions, PDF offsets and SHA-256 hashes. The source IDs match the project's registry.

| Source and section | Documented basis |
|---|---|
| [bb_osm_47_902735_000](https://brunswickbowling.com/uploads/document-library/Service-Manuals/Pinsetters/GS/Service-Manuals_GS-Service-Manual-Full-47-902735-000-Rev-1-10-18.pdf#page=92), GS-Series Operations & Service Manual, 2-17–18 fig. 2-15, 2-25–26, 3-6 and 3-8 | Release and tong coil checks, 12 Ω reference, motor drives, AS overload signal, switch and controller groupings. P1 carries odd A–D, SM, TS2, OOR and shared AS. P23 serves the corresponding even switches. P5/P19 carry G, TS1, EC, count and the two modeled solenoid outputs. ST belongs to P7/P17. |
| Same manual, 3-15–19, [Nexgen cable diagram 3-36](https://brunswickbowling.com/uploads/document-library/Service-Manuals/Pinsetters/GS/Service-Manuals_GS-Service-Manual-Full-47-902735-000-Rev-1-10-18.pdf#page=122), 3-41, [right 3-44](https://brunswickbowling.com/uploads/document-library/Service-Manuals/Pinsetters/GS/Service-Manuals_GS-Service-Manual-Full-47-902735-000-Rev-1-10-18.pdf#page=130) and [left 3-47](https://brunswickbowling.com/uploads/document-library/Service-Manuals/Pinsetters/GS/Service-Manuals_GS-Service-Manual-Full-47-902735-000-Rev-1-10-18.pdf#page=133) cable drawings | 26 V DC solenoid supply. CPU tong protection F10 odd and F1 even. Even release F2. HV table protection is 8 A with odd CW/CCW F1/F3 and even F4/F2. The fuse name always includes the board where known. |
| [bb_parts_47_902712_000](https://brunswickbowling.com/uploads/document-library/Catalogs/Pinsetter-Service-Parts/GS-Pinsetter-Parts_47-902712-000-Rev-04-23-21.pdf#page=270), Nexgen controller 12M and external cables 14M | Separate CPU and HV boards, protection, cable and terminal assemblies. The right and left function harness drawings include assemblies 47-142730-000 and 47-142790-000. Regional variants exist. |
| [GS-TS-47-902739-000](https://brunswickbowling.nyc3.cdn.digitaloceanspaces.com/production/document-library/Service-Manuals/Pinsetters/GS/BB_Service_Service-Manuals_GS-Service-Manual-Troubleshooting_47-902739-000.pdf#page=7), troubleshooting 6-7 and 6-9–12 | Cable continuity, shared symptoms, unexpected and missed switch states, EL, EJ and BA. The simulated faults feed the existing controller tests. |
| [bb_om_47_902005_gbr](https://brunswickbowling.com/uploads/document-library/Operation-Manuals-User-Guides/Pinsetters/GS/47-902005-GBR-GS-Operators-Guide-Complete-8-13-19.pdf#page=15), GS-X advanced guarding, 15–17, 35–40, 46 and 52 | Pair safety power controls, isolation and recovery procedures, operator display and fault descriptions. The game's STOP shortcut and automatic meter isolation apply only in BowlingSim2027. |

**Source discrepancies.** The left output list on 3-17 repeats the stroke limiter. The game labels the odd release path **Release link** and assigns no unverified fuse number. For right-side connector naming, the game follows 3-6, 3-8 and the drawing on 3-44 where the caption disagrees.

## Simulation choices and scope

- The service panel covers three motor branches, the sweep release, tong, stroke limiter, shark, door and ten holder coils, plus twelve mechanism switches and ten holder switches per machine. The two shared cabinets expose P1/P23 and selected board links. Other controller groups above identify the endpoints of the modeled loads. The game omits their individual controller sockets, remaining outputs, full pinouts and board-level components. Plug geometry, lead routing, contact counts, mounting offsets and the short service loops are visual approximations placed on existing meshes.
- A series circuit with a return path represents each branch. The game uses an equivalent 230 V AC motor supply, estimated motor winding resistances of 4.6 Ω or 9.2 Ω, and a running impedance derived from current. It omits individual phases and transients. Switches and the AS feedback loop use a simulated 5 V source and 470 Ω bias. Healthy conductor and contact values are 0.18 Ω and 0.04 Ω. A loose joint uses 4.7 kΩ. An intermittent terminal changes state every 700 ms. These are gameplay parameters.
- A connected hard short opens its fuse on demand. The supported coils share their documented CPU groups, including the shark, ball door and holder 10. The left table in OSM 3-17 lists the stroke limiter twice. The odd release and limiter use independent unnamed links to avoid guessing the intended assignments. The frame counter, lighting and other board loads are outside the fuse model. Directional table fuses retain [current-dependent heating and wear](DRIVE_CONDITIONS.md).
- Bracket marks, drift, simplified service procedures and support fixtures are gameplay choices. Internal bearings and removed small parts use retained service state. Only selected exterior parts change visibly. Reinstalling an old part preserves its wear. Replacement parts in Field service are virtual stock. Existing shelf procedures remain separate.
- The logged [field_service input](EVENTS.md) replays circuit changes. Motor checkpoints store condition and disassembly progress. Older saves lack these optional changes and start with fitted hardware. Probe positions, manual hold and min/max history are session tools. The Rust controller and GDScript fallback receive feedback through the existing contacts, motion and timing interfaces.
