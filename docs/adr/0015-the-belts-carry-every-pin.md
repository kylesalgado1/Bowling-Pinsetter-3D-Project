# ADR 0015: The belts carry every pin over the table

- Status: accepted (Track 3, 2026-12-31)
- Approval: Kyle, 2026-12-30: no barriers on the pin table. A pin follows the green belts, falls into an open slot, and falls again from the slot into the setting table. When every slot is taken it rides on, down the overflow chute.
- Replaces: section 3 of [ADR 0007](0007-the-next-rack-waits-above-the-table.md), where extra pins waited behind gates. The rest of that decision stays: the next ten pins wait above the table.
- Provenance: the behavior follows Operations & Service Manual 47-902735-000 (`bb_osm_47_902735_000`), pp. 1-13 to 1-16 and 1-18. The manual prints the lengths and the diameter of the belts (p. 8-7) and the distance from the raised setting table to the frame (p. 5-27), but no plan with measurements. The belts here have the printed diameter and not the printed lengths. Every shape, size, spring and speed is a `gameplay_assumption`.
- Code: in `godot/scripts/bowling/`: `distributor_layout.gd` (the plan), `distributor_pocket.gd` and `distributor_stations.gd` (the slots), `distributor_turn.gd` (the front), `distributor_cords.gd`, `belt_pulleys.gd`, `distributor_frame.gd`, `overflow_return.gd`, `rigid_shark.gd`, `sheet_metal.gd`, `pin_transfer.gd`, `pin_deck.gd`; in `godot/scripts/mechanics/`: `shark_drive.gd`, `pinsetter_cycle.gd`; `native/physics/belt.cpp`
- Tests: `test_rigid_transfers.gd`, `test_overflow_return.gd`, `test_waiting_rack.gd`, `test_distributor_openings.gd`, `test_natural_feed.gd`, `test_script_belts.gd` in `godot/tests/game/`

## Context
The earlier table had parts that the real machine does not have. A gate at the head of each side dropped behind every pin it let in, and the lift and the cords rested while a pin waited there. Cross rollers pushed pins sideways from lane to lane. A slot was a gap in the belts themselves, which split in two halves to drop the pin.

The manual describes something simpler. The ejector flap of an empty station stands up between the two round belts and forces the pin off them onto the retaining bow. The weight of the pin lowers the bow and the flap, so the next pins ride past (p. 1-15). A pin that finds no empty station goes back through the overflow chute at the end of the outside lane (p. 1-16).

## Decision

### 1. One path, driven by the belts
1. The shark's guide sends the pin to the left or the right inner lane.
2. The inner lane carries it forward, base first, past slots 8, 5, 2 and 1 on the left or 9, 6 and 3 on the right.
3. At the front a short pair of belts turns the pin outward and lays it on the outer lane, now head first.
4. The outer lane carries it back past slots 4 and 7 on the left or slot 10 on the right.
5. At the end of the outer lane it falls into the overflow chute, slides down the sock to the pit band and comes up again.

Each chute stands behind the end of its outer lane, so the pin tips off its belts and goes in crown first. The table is not in the middle of the lane, and its outer right lane lies 15 cm further out than the outer left one. The right chute therefore stands 8 cm further out than the left one. It stood 11 cm beside its lane before, and its slanted wall swung the pin 33 degrees round before it fell. Now it stands 3 cm beside it, much like the left one with 4 cm. Straight behind the lane, its sock would leave no room for a ball in the mechanic's hands, between the sock and the side frame (`test_elevator_kick_controls.gd`). The place of the chutes is a `gameplay_assumption`.

The first open slot on that way takes the pin. The guide alternates in the order of p. 1-14 (L, R, L, L, R). When only one side has open slots, it sends the pin there. When both sides have some and the machine waits for the pin of an empty holder, the side of that holder comes first. These two rules are a `gameplay_assumption`. With no slot open, the order of p. 1-14 shares the extra pins between the two chutes. A jammed side therefore does not get all of them.

### 2. A slot is a real pocket with two hinges
The bow and the flap are rigid bodies on hinges, joined by a linkage. The flap pushes the pin off the cords, and gravity takes it down onto the bow. Its weight lowers the bow and with it the flap. When the table asks for the rack, the bow swings away and gravity takes the pin down into the holder. No code places, steers or slows a pin on the way.

### 3. No barrier
Nothing on the pin table can shut a lane. The only moving parts are the ten bows and the ten flaps (`test_rigid_transfers.gd` checks that), and every solid part can be seen (`test_distributor_openings.gd`). The lift and the cords no longer rest for a full table.

### 4. All ten slots let go together
The manual describes each station on its own. Here the slots wait until every pin that the table asked for lies in its slot, and then all let go at once. When one near slot emptied early, the pins on their way filled it again and again, and a slot at the far end could starve.

The table waits at home until the last pin has landed. Otherwise it could leave under a pin that is still falling.

### 5. Extra pins keep circulating
The machine has 22 pins. With ten on the lane and ten in the slots, two are left, and they ride round: lift, belts, chute, pit band, about once in half a minute. The real machine also sends a pin that finds no empty station back through the chute, but it switches the distributor off after 45 to 60 seconds without bowling (p. 1-16). That two pins ride round all the time is a `gameplay_assumption`.

## Consequences
- 88 lanes worked for five minutes each, with a new rack asked for every 37 to 41 seconds. They took 692 requests, and 690 racks fell before the time was up or the lane stopped. All 6,900 pins landed in their holders, 1,138 extra pins went down the chutes, and none fell anywhere else. Two lanes of the 88 stopped: one jammed at slot 7 (code 07, see "Known"), and on the other the pins had piled up in front of the lift (EJ). The earlier table stopped 2 of 44 lanes in the same test.
- All ten slots are full again 27 seconds (median) and at most 48 seconds after the request for a set.
- In play a lane stops about as often as before. 1,360 balls were thrown at random on each table. The earlier one stopped 18 times and this one 23 times, mostly because pins had piled up in the pit and none came up (EJ or a load timeout).
- About 1 in 1,000 pins tumbles past the guide of the shark and lands on the other side. It fills a slot there or goes down that chute.
- A minute of the whole hall (`godot/tools/benchmark_hall.tscn`) takes 2% more instructions.
- Without the C++ library (`BOWLINGSIM_CPP=0`) the cords are straight bars that do not bend. They carry the pins along the same path (`test_script_belts.gd`).
- The load timeouts (codes 01 to 10) name the slot that is still open. Pins fill a side in the order of its belts, so when the machine is short of pins the code now names the last slot of a side, 07 or 10, where it used to name 01.
- When a mechanic takes a pin out of its holder and the slot above is open too, the lane stops with the number of that holder. They put the pin back into the pit and press SET. The next pin is there after 17 to 34 seconds (48 tries with holders 07 and 10, the last ones of their sides). The earlier table needed 14 to 20. The machine gives up after 40, or 90 in Manual timing.
- Extra pins pass the pin count switch while a lane is idle. With a saved practice profile each pass is one more chance for a fault, about five more a minute on an idle lane. The rates themselves are unchanged. Free Bowling draws no faults.
- A staged jam takes its pin from the pit first, so the ten that wait above the table stay complete.
- A mechanic can lay a pin crosswise over the stations by hand. The cords do not reach it there, and it stays until somebody takes it away.
- The two short belts at the front run outward and back. This is a `gameplay_assumption` after a photo of a real table, which is not an official source. The manual draws the crossover lanes outward and forward (Figure 1-8 on p. 1-13 and Figure 8-4 on p. 8-7). In both, they take the pin from the inner lane to the outer one.

The 88 lanes ran with the final version. The 1,360 balls, the 48 tries and the rounds with STOP and RUN below came before the last correction, which set the shafts of the two short pairs of belts square to their cords.

## Later correction
2027-01-01: when a single slot let go of its pin, its flap could stay down. A pin in the slot behind leaned lightly on the lowered flap, and the hinge at its lower stop was too soft to lift it. The pins then rode past the empty slot until the lane stopped with the code of that holder. In 17 of 100 tries the flap stayed down (slots 1, 2, 3, 5 and 6, which each have another slot right behind them). The stop now gives way a little while the spring lifts, so it takes nothing from the spring, and the flap rose in 100 of 100 tries (`test_rigid_transfers.gd`). A full rack is not affected, because then all ten slots are empty.

2027-01-01, approved by Kyle on the condition that it follows the manual: a standing pin can fall before the tongs reach it. The tongs closed all the same, and the next stroke of the table set the missing pin from its holder without opening them. The next ball then stopped the lane with code 76. This happened once in 524 random balls (seed 207, ball 19). Service 4-11, steps 12 to 14, opens the tongs between D and B on the clockwise turn after a pickup. It names no case for a pin that is gone, so the solenoid now does the same on that stroke too, and ST reads it. Code 76 still comes when the tongs really stay closed (`test_lost_pin.gd`). With it, 523 random balls with the seeds 201 to 211 stopped no lane. That the table replaces the lost pin is unchanged and a `gameplay_assumption`.

## Known
New with this table:
- Two pins that ride close together can bump into each other at an open slot. In the 88 lanes above this threw one pin into slot 7 the wrong way round. The pins behind it jammed, and the lane stopped with code 07. A mechanic pulls the pins out.
- A stop can leave a pin lying across the change from one belt to the next. When the belts started again after the repair of 08, such a pin turned around on its way and wedged in slot 7 while that slot was letting go. The lane stopped with code 07. This happened in 1 of 226 repairs, with the table from before the correction as well. The marker points at the pin, and a mechanic pulls it out.
- A pin can fall into its slot with the base only and keep its crown up on a cord. The next pins can jam behind it, and the lane stops with EL. This happened once in an earlier run of 88 lanes, and to none of about 7,250 pins in the run above.

Perhaps by chance:
- A pin that the ball knocks down can slip into the ball door with it. A later ball then waits behind this pin, without a code, until a mechanic takes the pin out. That happened 3 times in the 1,360 balls on this table and never on the earlier one. All three pins came from the deck and none from a chute.

The same as before:
- Switching a machine to STOP and back to RUN while pins ride on the cords can leave a pin where no cord reaches it. When this was done again and again, 6 of 66 rounds ended in a jam, and 5 of 65 with the earlier table.
- The pins can pile up in front of the lift so that none comes up for six seconds. The lane then stops with EJ.
- The sweep can leave a pin on the lane. It can throw a pin of a standing rack back over its board. It can also ride over a pin that lies across the edge of the lane with its head in a gutter: 1 of 60 pins laid there on purpose stayed behind, with either table. The next sweep takes it along.
