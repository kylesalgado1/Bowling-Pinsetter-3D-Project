# ADR 0017: A button for each cause

- Status: accepted (Track 3, 2027-01-01)
- Approval: Kyle, 2027-01-01: Mechanic Training gets a button for each cause of an error code, with Random chosen by default.
- Provenance: GS-Series Troubleshooting (`GS-TS-47-902739-000`), pp. 6-8 to 6-12, lists the causes of each code. A button gives the page and the number its cause has there. Where the manual only says to check a part, or calls it defective, the direction of the code decides what is wrong with it: a contact that is missing gets a broken wire, one that is made too early a shorted wire, and a drive that should have moved gets a dead motor or coil. Such a choice is marked `gameplay_assumption` in the registry, and the button says so. Where Kyle told us the place of a jam, it is marked `field_experience`, and the button says that too.
- Code: `godot/scripts/session/training_causes.gd`, `game_session.gd`, `godot/scripts/ui/main_menu.gd`, `godot/scripts/core/fault_effects.gd`, `nexgen_cycle.gd`, `godot/scripts/highlighting/fault_locator.gd`
- Data: `data/error_codes/error_codes.json`, `data/repair_procedures/`
- Tests: `test_training_causes.gd`, `test_nexgen_service.gd`, `test_repair_step_matrix.gd`, `test_repair_pages.gd`, `test_fault_locator.gd`, `test_procedure_reach.gd`, `test_sweep_obstruction.gd` in `godot/tests/game/` and `test_data_integrity.gd` in `godot/tests/core/`

## Context
Mechanic Training had one exercise per code. Only EJ switched between two places, J2 drew one of its causes, and BA had a list of its own. The manual names up to eight causes per code, 245 in all, and the game had a repair for 60 of them.

## Decision
1. **Choose, then start.** Under the code stands one button per cause, and **Random** is pressed. A button only chooses. **Start bowling** and **Start as mechanic** begin with that choice. The line below says what is broken and where the manual lists it.
2. **Random keeps its secret.** It draws one of the buttons at the start. The HUD, the save slot and the session say "Random cause" and never which one.
3. **One button per thing to repair.** The manual's "wiring" of code 75 means two wires, so it has two buttons. BA keeps its five exercises with real balls and gets two for the AS cable. A pin alone in the accelerator has no button, because it gives no BA.
4. **A cause only breaks a part.** It sets a root condition: something in the way, an open or shorted circuit, a loose plug, a wrong adjustment. Sensors, controller and timers find the code as before. 34 more causes have a repair now, each with its page. None of them changes a rule of the controller or a timer.
5. **Random faults stay as they were.** F6, Sandbox, Center Operations and Expert Challenge draw from the same 72 problems in the same order. Mechanic Training can stage 117, on 120 buttons, because BA has more exercises than causes. Its Random uses a generator of its own, so the seed of a lane still gives the same game.
6. **Hints know what can be wrong.** In Mechanic Training a code without anything in the way marks each part that could be the cause. The meter then tells them apart. A pin that wedged in a slot by itself is marked as well.
7. **The machine shows the cause.** With a broken wire at the G switch the sweep does come down, and the controller stops with 75 because it cannot see it. With a broken SM switch (90) the sweep stands at the front. With a dead release solenoid it stays up.
8. **A ball under the sweep is a real ball.** The 12 lb house ball holds the board up. The player lifts the board, pulls the ball out and puts it on the pit belt, and it comes back to the rack.

Two things had to be repaired for this. A new motor fitted through **Field service** did not count as a repair, and now it does. And a slot of the pin table could stay empty after only its own pin was taken ([ADR 0015](0015-the-belts-carry-every-pin.md#later-correction)).

## Causes without a button
A cause has a button when the game can show it and its repair without a new rule. The manual also names these, and they are not built:

| Codes | Cause in the manual | Why not |
|---|---|---|
| 01–10 | Table too high or too low (4, 5) | In the game a wrong table height always gives J2. |
| 01–10 | Pin count switch (6) | In the game it holds up no holder. Stuck closed it gives EL. |
| 01–10, 62, 63, 67, 71–75 | CPU board | In the game a bad board always gives EL. |
| 01–10, 90–95 | Cables of the controller (7, 8) | Only Sandbox can loosen a plug of the controller (**F → Field service**), and then the lane stops with BA first. |
| P0 | Table binds on its way down (3) | The game has no racks or lowering chain that bind. |
| 50–59 | Stroke limiter, table level, angles 1 and 2 (2, 3, 4) | The game adjusts each detector plate by itself. A wrong angle gives J2. |
| 61–63, 70–73 | Motor or brake fails during the stroke, and the motor wiring of 72 (2) | Only the drive exercises in Sandbox have these (**F → Field service**). They are not linked to the buttons yet. |
| 70–73 | Reversing fuses | The same. |
| 64 | Brake stuck, sweep wagon or arms bind (2, 5) | The same. |
| 75 | G switch out of adjustment (4) | The same. Field service can shift the bracket of a switch. This also goes for the switches of 70–73 and 76, whose buttons break the switch instead. |
| 74 | Sweep brake lets the motor coast (1) | The brake of the game can stick, but it never lets the sweep run on. |
| 60, 74 | High-voltage board (3, 4) | The game has no such fault. |
| 65, 72 | Table motor wired backwards (1, 3) | The motors of the game always turn the right way. |
| 65, 75 | Release broken or out of line, sweep out of adjustment | No rule of the game connects these to the release. |
| 66, 76 | Tong clutch, tongs or drive gears | No rule of the game connects these to the tongs. |
| 76 | Tong solenoid (3) | In the game a dead tong solenoid gives 66. |
| 90–95 | The other checks of the list | They name switches to look at. Only the SM switch of 90 leads to the same readings. |

Some causes name two parts, and the button breaks only one of them. Not built are the brake in 60 (1), the wiring of the holders in 01–10 (2, 3), the cam of the OOR switch in P0 (2), the fuses in 66 (1), and the motor and brake connections in 70 (3).

## Measured
- Every button except BA's ran on the real machine, started as a mechanic and by a ball: the code came, a restart without a repair brought it back, and after the repair the lane set a full rack and ran on. 225 of 226 runs ended with a working lane. In the other one the repair of 08 held, and then a pin wedged in slot 7 by itself ([ADR 0015](0015-the-belts-carry-every-pin.md)).
- The 45 new ones ran on Intermediate and Expert as well, started as a mechanic. 90 of 90 runs ended with a working lane.
- 188 games saved by the version before (every code, both starts, two seeds) load and end in the same state of all four machines. 11,721 seeded draws of random faults came out the same.
- Each new part can be reached within the 1.1 m of the hand from a place where a mechanic can stand, crouch or lie.

## Known
- A bowler meets most of the problems on the first ball, as before. 01–10, 50–59, EL, EJ and BA begin at once, and for a mechanic every code does.
- A game saved before a dead motor has shown its code continues without it. The code comes with the next ball or **SET**.
- Two racks asked for right after each other are more than the 22 pins of a lane can fill in 40 seconds, so a second **SET** too soon can end in a code from 01 to 10. That was so before.
- At the repair of 90 to 95 the sweep jumps to its place instead of driving there. That was so before.
