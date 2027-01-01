# Virtual drive maintenance

Use these controls only in BowlingSim2027. The simulator simplifies access, supporting loads, isolation, disassembly and reassembly. It cannot establish that a real machine is safe to approach or service.

## Reproduce a sweep fault

1. Start **Sandbox** as the mechanic. Use **E** on a sweep motor, its brake or its belt. Open **F → Field service → Exercise**. Add a **Broken belt** or **Stuck brake**. You can add both on one lane or put a different fault on each lane.
2. Run a SET cycle. If the sweep cannot leave home, the closed SM switch leads to **64**. A broken transmission lets an unloaded motor turn. A seized bearing or stuck brake increases motor load. A missing supply leaves no motor current. In **Expert**, work from switch feedback and checks at the machine.
3. Use **R** to set the lane to **STOP**. The game's pair power switch and lockout are optional, including on Expert. Use **E** on the same drive, then **F → Field service → Drive → Inspect mounting**. Check **Meter** and **Connector** separately. Only Sandbox has the Exercise tab. Drive service is also available in Bowling Center Operations.
4. Removing a part leaves its mounting empty. Refitting the original part preserves its condition. Fitting a new part replaces only that part. After fitting a belt, increase tension from **slack** to **normal** and check that the mount is tight. If the belt was already off, use the motor housing to return to the drive.
5. Restore the virtual controls and retry with **SET** or **RESET**. A failed retry keeps the same problem available for inspection. A restored stroke has to finish with valid contacts. In Manual timing, a distributor retry waits for the next accepted EC pulse. The existing [drive health and protection model](DRIVE_CONDITIONS.md) continues to track heat, exposure and individual fuse stress.

For the table, **Secure virtual table** engages a game-only support before the drive can be disassembled. An incomplete assembly or engaged support prevents drive. Refit all parts and tension the belt to make **Release table support** available. The support holds the retained pose for replay. The game omits the fall hazard, lowering operation and physical support procedure described in Brunswick's safety section.

## Reach the three motors

All four motor banks are on the left of their respective machines in this level. From the front toward the rear, the order is distributor, sweep and table. The following are tested paths in the virtual building. See the [controls and access guide](../godot/MAINTENANCE.md) for ladder and sideways movement.

| Lane | Access in the level |
|---|---|
| 01 | Walk the left service aisle beside the machine. Follow the slope toward the rear for the table. |
| 02 and 04 | Climb the ladder for that lane pair and move sideways along its passage. Look toward the even machine for the table and sweep. Crouch nearer the front to see the distributor belt. |
| 03 | From ladder 03, follow the passage to the front catwalk. Crouch left of the 03 marker for the distributor. Return to the rear landing, turn left toward the frame and use the jump action to climb up. Move onto the back of the distributor and crouch just left of lane center for the table and sweep. |

## Documentation and simulation choices

The page numbers are printed labels. The [source inventory](../data/documentation/SOURCES.md) records the project copies and hashes.

| Brunswick documentation | Simulator interpretation |
|---|---|
| [Operations & Service Manual 47-902735-000](https://brunswickbowling.com/uploads/document-library/Service-Manuals/Pinsetters/GS/Service-Manuals_GS-Service-Manual-Full-47-902735-000-Rev-1-10-18.pdf), Safety pp. 4–5, drive frame p. 1-32 and motors pp. 2-25–26 | Table and sweep have brakes. The distributor has none and drives the elevator and transport. The simulator models a stuck brake. It does not reproduce a weak brake coasting beyond the forward limit. |
| Same manual, distributor drive belt adjustment p. 5-47, chain adjustments p. 5-48 and drive frame inspection p. 7-8 | The two distributor V-belts are serviced as a pair. The game uses five qualitative settings for each motor's transmission. Normal tension in the game is level 2. The chain adjustment specification is separate and is not applied to a belt. |
| [Service Parts Catalog 47-902712-000](https://brunswickbowling.com/uploads/document-library/Catalogs/Pinsetter-Service-Parts/GS-Pinsetter-Parts_47-902712-000-Rev-04-23-21.pdf), front pulley and tensioner pp. 18G–19G, distributor motor pp. 20G–21G, sweep motor pp. 22G–23G and setting table motor pp. 24G–25G | Each drive has a replaceable belt or pair, a representative bearing and one adjustable mount. Brake service treats the brake as one part. These abstractions omit individual fasteners, springs, bearing positions, motor variants and part numbers. |
| [Troubleshooting 47-902739-000](https://brunswickbowling.nyc3.cdn.digitaloceanspaces.com/production/document-library/Service-Manuals/Pinsetters/GS/BB_Service_Service-Manuals_GS-Service-Manual-Troubleshooting_47-902739-000.pdf), codes pp. 6-9–12 and symptoms pp. 6-15–16 | A missed contact depends on the interrupted movement. A loaded table that cannot leave A can produce 60. A stuck sweep at departure can produce 64. An elevator with no accepted EC pulse under demand produces EJ after six seconds. No workshop fault posts a code directly. |

### Gameplay assumptions

- A loose mount reduces tension one step per 1.5 simulated seconds of equivalent full-speed coupled travel. Tightening stops further drift and leaves the existing setting in place. Low tension increases slip. Excessive tension raises drag and accelerates bearing and belt fatigue. F9 aging scales accumulated wear independently of the controller clock.
- A split, missing or fully slack belt transfers no torque. The motor can draw idle current. After a break at speed, the sweep coasts against passive resistance. Even a stuck motor brake cannot hold it through a broken belt. A removed brake or bearing interrupts the drive until reassembled. A stuck brake or seized bearing can draw locked-rotor current. The shaft model does not simulate falling parts, collision damage, individual rolling elements or deformation of a failed belt.
- For the distributor, moderate slip increases wear while the chain stays on its existing pitch clock. Complete loss of transmission stops the shovels, transport and EC pulses together. A scripted EJ loose belt still uses the original registered **Adjust** procedure. A scripted dead or broken motor is repaired by the registered **Replace** or by a new motor in Field service. A separate exercise fault persists until serviced.
- Saves retain removed parts, their remaining condition, the mount's accumulated movement, tension and table support. Existing slots inherit a sound belt, normal tension, fitted hardware and a free brake. Power state comes from the actual circuit on reload.

[Drive condition tests](../godot/tests/game/test_drive_workshop.gd) cover wear, adjustment, partial assembly and replay. [Mounted feedback tests](../godot/tests/game/test_drive_service_feedback.gd) exercise simultaneous failures, the four lane controllers, incomplete repairs and measured recovery. [Access tests](../godot/tests/game/test_drive_reach.gd) walk the routes and use the camera and interact input to verify all 32 selections at ordinary reach.
