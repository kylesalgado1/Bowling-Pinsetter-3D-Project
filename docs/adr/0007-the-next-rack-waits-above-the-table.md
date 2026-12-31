# ADR 0007: The next rack waits above the table

- Status: accepted (Track 3, 2026-12-23). Section 3 was replaced on 2026-12-31 by [ADR 0015](0015-the-belts-carry-every-pin.md): extra pins no longer queue, they ride on and go back down the chute.
- Approval: Kyle, 2026-12-23: the next ten pins stay above the table, where they drop into it. They do not ride down with it.
- Confirmed: Kyle, 2026-12-23, after seeing the old behaviour in a picture. The build already did this. `godot/tools/capture_waiting_rack.tscn` measures and films it: over seven two-ball frames everything that held the ten waiting pins belonged to the fixed distributor, and every drop happened with the table at home. In six frames the pins moved about 1 mm while the table was away. In the seventh, one pin hopped 14 mm just as the table set off. It touched only the belt rail and a retaining bow, both fixed, and stayed on top.
- Provenance: `gameplay_assumption`. The manual describes the opposite order; see Context.
- Sources: Operations & Service Manual 47-902735-000 (`bb_osm_47_902735_000`), pp. 1-15, 1-16, 1-19, 2-10, 3-25.
- Code: `godot/scripts/bowling/pin_deck.gd`, `pin_transfer.gd`, `distributor_pocket.gd`, `rigid_shark.gd`; `godot/scripts/mechanics/pinsetter_cycle.gd`, `shark_drive.gd`; `godot/scripts/session/practice_traffic.gd`; `godot/scripts/core/nexgen_cycle.gd`, `lane_simulation.gd` (one new action, `holder_emptied`)
- Tests: `godot/tests/game/test_waiting_rack.gd`

## Context
A GS machine loads its pin holders as soon as the table is home: "Pins are held in the pin station until the pinholder located on the setting table is ready to receive them" (OSM p.1-15). The loaded rack then rides down and up with the table while it detects and respots the pins still standing. The manual counts on that: the holder switch detects a standing pin "even when a pin has been loaded into the holder" (p.1-19).

The simulator did the same. Kyle asked for the next rack to stay at the drop point instead.

## Decision

### 1. The table asks for a rack
`PinDeck.receive_rack(mask)` names the holders the next stroke will set. A bow opens only for a holder that is asked for. `PinsetterCycle` asks:
- at the start of the sweep when the next stroke is a new rack, so a strike or a second ball takes no extra time;
- when the table is home after a respot, for the next frame's rack;
- for the pins of a partial SET only.

`hold_rack()` ends the request before the table leaves home. Until then all ten pins stay on the distributor's bows.

A lane that starts with ten pins standing has an empty table and ten pins above it. A lane started with a partial leave has its next rack in the holders, as after a respot. A saved game puts back exactly the pins its holder switches report (`PinDeck.restore_rack`). A station that was jammed while the table was loading keeps the pin that waited for it.

When the table asks, all the slots it needs let go together, and the table stays home until the last pin has landed ([ADR 0015](0015-the-belts-carry-every-pin.md), section 4).

### 2. The controller does not wait for a rack nobody asked for
Emptying a holder used to start the holder's load timeout (codes 01-10). With the next pins held back on purpose, `holder_emptied` opens the holder contact without starting that clock. The clock starts when the table asks for the rack. The limits themselves (40 s, or 90 s in Manual timing) are unchanged.

### 3. Pins that return while ten are waiting (until 31 December 2026)
This section describes the earlier build. [ADR 0015](0015-the-belts-carry-every-pin.md) replaced it with the documented way: the pin rides past the ten slots and goes down the overflow chute (p.1-16).

Ten bows are taken, so a returning pin has no station. It used to queue:
- A gate at the head of each side drops behind every pin let in. One spare waits behind each gate.
- The shark's guide picks the side with the shorter queue when a pin strikes the count rod, and keeps it until the next pin. It turns without a pin only when its side is full, the other side has room and nothing is passing.
- When the place behind the gate is taken, the feed cords rest, and a loaded shovel waits at the top of the lift. The feed rests at most 4 s (EL trips at 5 s). The lift rests at most 3 s between two EC pulses, which come every 2.5 s (EJ trips at 6 s).
- A waiting rack fills the far bows first and the head of each side last.
- The cross rollers stop feeding forward while they carry a pin sideways, so that it cannot run into the gate.
- A staged jam at a station uses the queued spares before it touches the waiting rack.
- A pin put back by hand while every place is taken waits at the shark for up to 4 s. After that it can jam there, like any pin that arrives at a full feed.

### 4. The original order stays available
`PinDeck.loads_early = true` restores the documented order. Nothing else may differ, and `godot/tools/trace_simulation.tscn -- --loads-early` proves it: a 75 s seeded run of all four lanes gives the same body list, the same motion of 993 moving bodies, the same 261 events and the same controller logs as before this change. Tests with a tuned pin scatter use this mode or start from a loaded table (`TestPhysicsWorld.load_tables`).

## Consequences
- The rack on the bows no longer moves during detection and respot. In 12 test throws the original order carried ten pins down in every one. The new order carried none (picture below).
- Refilling is as reliable as before. Over 112 racks per order the machine stopped once with the new order and four times with the original one. The mean time to refill was 33 s and 35 s. The cycle time is unchanged.
- A ball thrown straight after RESET is still a weak spot. Twenty pins then share one elevator. In 34 throws per order, the lane failed to become ready within 110 s in 13 with the new order and in 7 with the original one. EJ and BA stops occur in both. Load timeouts (02, 04) occurred only with the new order, four times. In the three slow runs that were logged step by step the ball was a strike, so the table needed all ten pins back at once; the same throw left two pins standing with the original order. The sample is too small to call the orders different. Nothing was changed to hide this.
- The ten waiting pins stay live on the running belts, so a physics tick costs more: 5.6% more instructions over a 28 s seeded run. The added code itself costs 0.1%. Counted again on 24 December over 75 s of bowling, with the faster switch readings of [ADR 0013](0013-switch-readings-are-remembered-between-changes.md), it is 15%.
- Ten pins now drop into the table together instead of one after the other. For a quarter of a second a tick then takes 6.0 ms instead of 4.8 with one machine, and 10.6 ms instead of 5.7 when all four do it at the same moment. A tick has 8.3 ms, so in that case the picture stutters for half a second.
- Some game tests depend on the exact arrangement of the pins. Four that passed at the first try now pass only alone in a fresh process: the fixed guard in `test_band_clearance`, turn and release in `test_ej_scene`, the parked lid in `test_rear_guard`, and the full run without a backend in `test_main_integration`. With `loads_early` the four pass at the first try again (checked on 24 December). Five others went the other way, and why was not examined.
- With every practice fault rate at 100%, the first pin that drops can already jam. That code appears only after its load timeout.
- This is a deliberate difference from the real machine. The assistant and the reference pages must describe the documented order as the manual's and this one as the simulator's.

![One full cycle, step by step](../reports/images/waiting_rack_steps.jpg)

![The table at the bottom of its stroke, with the machine cut open: ten pins waiting above it now, and ten pins in it before](../reports/images/waiting_rack.jpg)

## Changes on 30 December 2026

Kyle asked for the last failing game tests to be fixed and allowed changes to the physics for them ([report](../reports/GAME_SUITE_REPAIR.md)). Three of the changes touch this decision. The order itself stays: the next ten pins wait above the table. The first point no longer applies since 31 December 2026: [ADR 0015](0015-the-belts-carry-every-pin.md) removed the gates, and the lift and the cords no longer rest.

- **The lift rests before the cords do.** §3 let the cords rest first, so loaded shovels went on tipping pins onto cords that stood still. Now a loaded shovel waits at the top while all ten bows and the place behind each gate are taken. The cords rest after that, for a pin that has already left its shovel. The limits are the same (3 s for the lift, 4 s for the cords).
- **A pin on the cords feels all of them.** A belt pulls only through a contact that the pin reports, and a pin reported at most 16. At a gate it touches or almost touches about 37 points, so the pull of a cord could drop off the list and a spare lay still on a running belt. The list now holds 56.
- **The pins leave the pit faster**, on a band that runs at the speed of the distributor. The rates under "Consequences" were measured before that.

The identity proof in §4 describes the code of 23 December. The changes of 30 December act in both orders. The list of tests that pass only alone is also from that time.
