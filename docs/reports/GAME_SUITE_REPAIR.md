# The 87 failing game tests

Date: 2026-12-30. Machine: Apple M5 Pro, 48 GB, macOS, Godot 4.7.2.

The game suite had 87 failing tests. They had failed since before the twelve milestones began (92 failed on 24 December, see [Milestone 1](M01_INSPECTION_AND_BASELINE.md)). Kyle asked for them to be fixed. This report says what was wrong, what was changed, which tests now check something else than before, and what is still not right.

The rule for the work was to find the real cause of each failure. No test was skipped or removed.

The first 80 needed no change to the physics. For the last seven Kyle allowed changes to physics that had been protected until then. These changes are listed [below](#changes-to-the-protected-physics), and the physics recordings had to be made again because of them.

## The result first

| | Before | After |
|---|---|---|
| Tests in the game suite | 1,243 | 1,258 |
| Pass | 1,147 | 1,258 |
| Pass only when run alone | 9 | 0 |
| Fail | 87 | 0 |

All 87 pass, and so do the nine that used to pass only alone. The 15 additional tests are new. The other suites pass as well: contract 46, backend 558, Rust and C++ 14, logic core 388, recorded scenarios 16 and integration 11.

What the 87 turned out to be:

| What was wrong | Tests | What was done |
|---|---|---|
| The test no longer created the situation it wanted to check | 46 | The setup was repaired |
| The test expected how an older version of the machine behaved | 27 | The check now asks for what the documents describe today |
| A fault in the game itself | 14 | The game was fixed |

## Why so many tests were out of date

Between 18 and 23 December the machines were rebuilt on rigid bodies ([RIGID_MACHINE.md](../RIGID_MACHINE.md)). Before that, a pin was led along a path. Now only contact, belts, rollers, springs and gravity move it. On 23 December the next rack began to wait above the table ([ADR 0007](../adr/0007-the-next-rack-waits-above-the-table.md)). The tests of the changed parts were not all brought along. The same few causes come up again and again:

- **Pins are live bodies.** Old tests asked for a pin that touches nothing, that is frozen while it waits, or that stands in exactly the same place 24 ticks later. A pin that lies on running cords or on two sprung leaves touches them and settles. The tests now measure how deep a pin sits in another body, against the 1 mm that the physics engine itself allows plus the quarter of a millimetre that it can leave over, with one shared helper (`godot/tests/game/pin_overlap.gd`).
- **New solid steel.** Flares beside the ramp, longer centering shoes, return guides and stop rails now fill places where old tests put a pin down. The pin started inside steel and was pushed somewhere else before the test began.
- **A fresh lane starts with empty holders**, and the two spares wait on bows 01 and 02. A bow feeds only the holder right below it. Tests that emptied another holder waited for a refill that could not come.
- **A returning pin queues behind the gate** at the head of its side. It no longer runs down an overflow sock by itself, so tests that waited for it at the bottom waited for nothing.
- **Clearing a jam's record does not move the pins.** Several tests cleared a jam at the guide with one call and went on. The two real pins stayed in the guide, and one of them kept the count rod up. The tests now take both pins out by hand, as a player has to.
- **The belts push by friction.** Limits such as "more than 4 cm in 8 ticks" came from pins that moved at belt speed from the first tick. A pin that starts from rest on a belt needs time to be carried along.
- **A clock that runs ahead of the bodies.** A test that jumped the clock by five seconds without physics steps stretched the chain's springs until the drive slipped.

## Faults in the game that were fixed

These changes leave the physics alone, except for the stops in the last row.

| Where | What was wrong | Now |
|---|---|---|
| `interaction/hand_grab.gd` | After Unstuck, or after a fall below the floor, a pin in the hand was dragged through the machine from the old place and could wedge there | The pin is in the hand at the new place |
| `bowling/pin_deck.gd` | A pin laid back on the upper belts of a stopped lane was taken over at once, so it could not be picked up again | It stays loose until the belt runs, as the maintenance guide says |
| `bowling/pin_deck.gd` | The fixed rails of the guide took over a pin that only leaned on them | Only the belt takes it |
| `bowling/pin_deck.gd` | A pin that the upper belts had taken back still counted as missing until it sat in a holder | It counts as back in the machine as soon as the belts have it |
| `bowling/pin_deck.gd` | A saved lane with one empty holder put its waiting pins on bows 01 to 03, whichever holder was empty, so that holder never filled | The bows above the empty holders are filled first |
| `mechanics/elevator_drive.gd`, `interaction/interaction_system.gd` | An invisible copy of the fourteen shovels stood where the chain was before it was mounted 106 mm lower. It blocked the crosshair to a pin jammed in the elevator, and the shovels you see could not be aimed at | The crosshair meets the shovels where they are drawn and ignores the copy |
| `interaction/interaction_system.gd` | A bracket wedged in plain sight behind the open side frame of the table could not be aimed at | The crosshair reaches a wedged object behind the rack, never through the rack's drawn steel |
| `interaction/interaction_system.gd` | With the mini door open, a ball behind the return frame could not be aimed at past the red plates | The crosshair passes the plates there |
| `mechanics/accelerator_jam.gd` | A pin that holds the ball door open for the mechanic slides off the door and can roll to the other wall by itself. From 14 cm beside its first place it no longer counted, and the door was free to shut | It counts anywhere in the passage. A pin that is knocked out of the passage does not |
| `bowling/distributor_lane.gd` | A pin that arrived at a feed stop could sink up to 1.8 mm into it, because one flat bar gives the physics engine too few points to hold a round sole | The stop is made of four solids with the same outline. In 80 deliveries no pin sank in more than 1 mm. You see no difference |

## Changes to the protected physics

Kyle allowed these on 30 December 2026, for the seven tests that could not be fixed without them. A value with a page number comes from the Brunswick document named there. All the others are estimates (`gameplay_assumption`).

| Part | What was wrong | Now | Basis |
|---|---|---|---|
| Hand | It pulled a jammed pin at 2.9 m/s instead of its 4.6 m/s, because it braked for every single tick | It brakes only for the end of the pull. The limits for force and torque are the same | Estimate, as before |
| White count arm | Swinging back, it passed its stop by 17° before the stop acted | The stop acts in the tick in which the arm reaches it | The stop's angle is the same as before |
| Holder jaws | A pin whose jaws did not open slid out of them on the way up | The jaws grip on the slope under the head. The pin has to wedge them apart to slide out, so it rides back up, about 8 mm lower | The pin's own outline |
| Ball door | It opened about 13 cm before the ball touched it, so pins on the band went in with the ball | The door opens only when its button is pressed. The ball presses it when it leans on the closed door. A pin opens it only in the 3.4 seconds after a ball in which the lock should hold it, so only when the lock does not work. At any other time the simulation does not let a pin open it. A pin does not open the door while the band stands still, and does not keep it open when it only lies beside it | Operation and service manual 47-902735-000, pp. 1-9, 2-19, 5-12. That pins cannot open it at other times is a choice of the simulation |
| Two balls at one ball door | The rear ball could squeeze the front one between the cushion and the closed door, beside the button, and both waited for ever. In a test with 32 starts that happened 8 times | The rear ball stops pushing when it lies against the front one, and waits until the door has shut again. A single ball rolls exactly as without this change | Estimate |
| Pit band | 0.76 m/s with the grip of rubber (0.95). Pins gathered beside the ball door, and two pins that met at the shovels held each other there | 1.4 m/s with grip 0.40 | The rear shaft of the distributor drives the band with a round belt and a V-belt (47-902735-000, p. 5-7). The full ratio is not printed, so the speed stays an estimate |
| Red flares | They were driven like belts and ended before the side wall, where a pin could hook in | Plain steel up to the side wall. On the side of the ball door they stay behind the cushion, so a pin beside the door can pass under the cushion to the shovels | pp. 1-6, 5-15, own arrangement |
| Ring at the ball door, guide strips, roller at the door | A pin could hook in between cushion and door, the strips caught the head of a standing pin, and a ball could hang in front of the closed door | A plate stands where the protector ring is, the strips begin higher, and the roller sits 3 mm lower. The driven sill at the door is gone | pp. 5-8, 5-9, own dimensions |
| Rollers that spread a pile | They also switched on for single pins that only got up to speed. After a pile they went on pushing outward until the pit was empty | They switch on when the band has had to hold back 4 N for about 0.4 s. They push outward only while more than two pins press on the band, and guide the last ones to the middle | Estimate |
| Contacts of a pin | The engine listed at most 16 contacts for a pin on the upper belts. A waiting pin has 29 to 55, so its contact with the belt was sometimes left out and the belt did not move it | Up to 56 for every pin | Measured |
| Elevator | It went on lifting while every place upstairs was taken, and pins were pressed together at the guide | A loaded shovel waits for a place, for at most 3 seconds | [ADR 0007](../adr/0007-the-next-rack-waits-above-the-table.md) |

What this changed, measured with a working lane:

| Measured on a sound lane | Before | After |
|---|---|---|
| Pins that get into the ball return | about 1 in 30 balls | none in 899 balls |
| Ten pins laid in the pit, until the last one is upstairs (median of 8 racks) | 30 s | 17 s |
| Five pins, the same way (median of 48 starts) | 10.8 s | 8.5 s |
| Pins that roll in from the side, until a shovel has them (median of 144) | 4.4 s | 3.3 s |
| Racks swept into the pit that end in EJ | 2 of 28 | 0 of 28 |
| Racks cleared one after the other on four lanes: how often a lane stopped by itself with EJ or EL | 6 times in 127 racks | never in 221 racks (measured before the last fix to the ball door) |
| Pins that ride back up when no jaw opens | they slipped out | 40 of 40 |
| Greatest slide of a pin in its jaws in a normal cycle | 10.5 mm | 2.0 mm |

Some things got worse:

- One last pin can roll in front of the shovels for longer before one takes it, because it rolls off the faster band to the side more easily. In 96 pits filled at random it took more than 4 s five times and 13 s at most, before twice in 72 and 5 s at most. The lane goes on in the meantime.
- A pin that is kicked away from the shovels takes one shovel longer to come up. Within 8 seconds it was up in 8 of 24 tries, before in 19 of 24. Most of the others followed with the next shovel.
- A kick in the first moment does less. In the first 0.07 s after a pin has reached the red plate, a kick threw it back in 11 of 21 tries, before in 22 of 22, because the pin arrives faster. After that a kick is stronger than before (0.58 against 0.23 m/s in the middle).
- A pin that lies alone in front of the shovels swings its free end back a little farther. In 12 of 72 starts the end moved by more than the pin's own radius, before in none. It is still picked up sooner (701 against 777 ticks in the middle).

## What you will notice in the game

- Pins in the pit move faster. They roll a few centimetres sideways and in a curve to the middle, and they no longer wait beside the red plates.
- The ball rolls up to its door and leans on it until the door opens.
- A pin that you pull out of a jam comes to your hand about a quarter sooner. If you let go in the middle of a long pull, it flies about a metre further.
- When a gripper does not let go, its pin rides back up with the table and hangs about 8 mm lower. Its spot stays empty.
- A BA from a pin in the ball return is rare now. It needs a pin that gets past the door, which mostly takes a door lock that does not work.
- On a sound lane a throw no longer jams two pins at the guide.

## Tests that check something else than before

Most repaired tests still ask for the same thing. These do not, or not quite:

| Test | What is different now | Why |
|---|---|---|
| `test_natural_shark_pinch` | Something is stuck on the distributor, and the pins behind it jam at the guide. Before, the throw alone did it | On a sound lane the pins leave the shovels straight and no longer jam there. The manual has a procedure for a part stuck in the distributor (47-902735-000, safety section p. 15) |
| `test_pin_slip`, live strike, and `test_natural_feed`, pins in the accelerator | The coil of the door lock is open, and it is another throw | A working lock keeps falling pins out. A new test shows that the same throw with a working lock leaves the return clear |
| `test_deflector_physics`, five tests | A pin that arrives at a red plate rolls on to the shovels instead of waiting there. The kick comes when the plate has stopped the pin. A new test kicks at the first touch, and asks for the push itself and not for a pin that flies back. The way back up the belt is measured at the end of the pin that has reached the ramp, not at its middle | The faster band. A pin that only turns lengthwise moves its middle, not its end |
| `test_band_impact`, unbalanced load | The pin is put off balance by a push of 0.8 m/s. Before, the pile did it by itself | Pins are straight when a shovel takes them |
| `test_elevator_guides`, braking | The pins start higher, on the raised strip, and slide at half the speed | At the old speed they now hit the top of the cushion board |
| `test_loose_intake` | The pin behind the right plate is on lane 2, the chain starts at a set place, and the second feeding pin follows when a shovel has the first. The stack of five starts with a loaded table and in a physics space of its own | On lane 1 a plate 0.48 m high now stands in front of that corner. Two pins that arrive together from both sides can brace across the opening, and two pins of the stack can share a shovel for a moment |
| `test_elevator_kick_controls`, kicked board | It waits for as long as the machine itself waits for a rack (40 s) instead of three shovels | Not every shovel that passes takes a pin (p. 1-10) |
| `test_waiting_rack`, new rack during the sweep | It starts after a strike. Before, the sweep cleared ten standing pins | The sweep can throw one of them back over its board, see below |
| `test_mechanic_review_fixes`, machine short of pins | At the load timeout more than one holder may be empty, and the code must be that of the lowest one. A new test with a staged table has exactly one empty holder | With nine pins in the machine, one often waits above a holder that is already full. From 24 starts all nine holders were filled after 40 s in 5, before the changes in 4 |
| `test_machine_feedback`, rising pins | It waits until two shovels carry one pin each | Two pins can share a shovel for a moment |
| `test_overflow_return`, three tests (missed outer ejector, last empty station, crosswise pin) | They kept their names, but the pin no longer ends in the overflow sock by itself | It queues behind the gate of its side (ADR 0007) |
| `test_loose_return`, two balls at a locked door | When the machine stops, the rear ball may roll on by half its width (11 cm), before by 8 cm | The balls now lean on the door and spin with the band, so they roll 7 to 9 cm on, before 4 to 5 cm |
| `test_save_load`, coasting ball | The gutter ball is thrown slower and from farther out | A fast gutter ball now hops at the gutter adapter and can fell pin 7 |
| `test_el_scene`, jam at the guide that reacts to a blow | The blow is 1.5 times as strong, with the same limits | The pin lies on real cords |
| `test_el_scene`, raised rod | Pins go on feeding under a count arm that is held up, uncounted, until EL stops the lane. The old test expected the next pin to wait | Nothing but the arm holds a pin back there |

Some waits are longer than before and have no document as their source. The largest are 40 seconds for the kicked board and up to 16 seconds for two loaded shovels (both 8 before), 30 seconds for the ball jam in `test_practice_start` (before 8), 6 seconds for a pin to come to rest on a lodged one (before half a second) and 420 ticks, which is 3.5 seconds, for a pin on its way through the distributor (before 100 to 160). The 30 and the 6 seconds end as soon as the thing has happened. The 420 ticks run to the end where a wall holds the pin on purpose.

## Nine tests that failed only in company

Nine more tests passed alone and failed when their whole script ran. Every test of a script loads the bowling centre again into the same physics space, the engine hands the body slots of the old scene to the new one, and that changes the order in which contacts are solved. One tick of difference changes a scatter of pins completely. Six of them now start in a fresh physics space or put the scene into a defined state first. One left a staged jam rate switched on, one looked at a pin a fixed time after pickup instead of when its shovel had climbed, and one measured the outer envelope of a pin, which fills the neck, instead of the solid sections that really collide. The ninth needs no change any more, because the fix for the crosshair removed its cause.

## What is still not right

- **A ball can wait for its door.** In 9 of 899 throws it took longer than 30 seconds, 51 at most, because a pin lay between the ball and the closed door and the ball held it there. It came free by itself every time.
- **A new rack can take too long when balls follow each other without a pause.** In 94 balls thrown without one, a single rack missed the 40 seconds of the Training profile and the lane stopped with code 01. The manual gives a real machine 90 seconds (47-902739-000, p. 6-8), as the Manual profile does.
- **A pin can keep spinning beside the ball door.** After a kick against the board, 1 of 52 was still there after 20 seconds. Of nine pins laid there on purpose, eight came up by themselves and one needed a kick. It pulls on the band with just under the 4 N that switch the rollers on.
- **A swept rack can leave its last pin behind.** In 1 of 12 racks one pin stood tilted at the red flare for a minute without a code. One kick frees it. In the old game 1 of 12 racks jammed for good with seven pins, and the lane stopped with EJ.
- **A lane can wait for its last pins when the racks are swept without balls.** In a trial with 40 seconds of waiting before each set, 87 racks went through without a code, but on 4 of 16 lanes the next rack stayed incomplete. On two of them pins lay in the ball return, which is fixed now (see below). On the other two, two pins lay at the left red flare of the pit. The trial threw no balls, and it was not repeated in the same way with the old game.
- **A pin can wait askew on bow 01.** The side rails end before this place, and the running cords can turn the pin that waits there. In the case that was traced it turned from 8 to 36° in 23 seconds, and then stayed on the belts when the bow opened. The pins behind it jammed, and the lane stopped with EL. That happened in the long test runs described below, but not in 308 racks cleared one after the other, 87 of them with 40 seconds of waiting in between. More than 25° was seen in 6 of 184 openings of this bow, before the changes in 14 of 109. A pin was also seen hanging when a set started 0.7 s after a reset, which the game does not do.
- **A pin can stay in the gutter beside the deck.** That happened about once in 400 balls. The sweep reaches only 45 mm of the gutter's width.
- **A pile of pins in the pit** can wedge in front of the shovels for a while before it goes up. In rare cases it holds until EJ stops the lane, about as often as before (1 of 96 pits filled at random, before 1 of 72).
- **The overflow chutes.** A chute's mouth can hold a pin, and two pins fed into both chutes at the same time can block each other for more than 20 seconds.
- **Stops that give way.** A pin that hits the count arm at 3 to 6 m/s still bends it by 25 to 41° for a moment. A pin that lands on the guide blade pushes it up to 0.9° past its stop. Both were like that before.
- **The upper belts.** A pin that strikes a rail or a guide there dips into it for a moment, in trials by up to 7 mm. `test_upper_return` allows 8 mm for such a strike, 1.25 mm for a pin that rests against the housing and 2 mm for one that has come to rest on other fixed steel.
- **A jammed station and the next pin.** The pin taken out of a jammed holder goes to the first free bow by number, not to the bow above its holder. The refill then takes 15 to 27 seconds.
- **Refilling a holder by hand.** With a full table the two spare pins wait above full holders. A holder that is emptied by hand refills only when a spare happens to be on its own bow.
- **No test covers a jam at the lower deflector any more.** The space under it is closed now.
- **Drawn parts that overlap.** On lanes 2 and 4 the round belt of the band drive runs through two of the new plates without a drawn slot. The button on the ball door does not move, so a ball that leans on the door stands 3 mm inside it. A ball cushion that is pushed back cuts up to 18 mm into the shoe on the side without the ball door, as before.

## How the fixes were checked

Eight groups of tests were worked on side by side, each in its own copy of the project. For every changed test the game was then broken on purpose in the place the test guards, to see the test fail. Nine second readers then each tried to prove one group of fixes wrong: the stated cause, the strictness of every changed check, the cited source, and a deliberate break of their own. The last seven were done the same way, and the change to the pit got its own review and more than 3,000 test deliveries.

At the end six checks got a wider limit or a longer wait: one each in `test_loose_return` and `test_practice_start`, two in `test_overflow_return` and two in `test_upper_return`. A limit that eight scripts share went from 1 to 1.25 mm. So the game was broken for these once more: pins that pass through the rails or through a wall, a ball that rolls without resistance, a pin in the sleeve that sleeps on when its support is gone, a pin that never comes to rest, a ball jam that never happens, bands that run on after STOP, and overlapping bodies that the engine no longer pushes apart. Each fault was noticed, the last two by other tests than the ones with the wider limits.

The finished state was read and tried once more by others. Four things were put right after that: a falling pin could open the ball door of a machine that stands still, a pin that only lay beside the opening kept that door open, the nine-pin test passed by one lucky start, and some reasons in this report said more than the documents do.

One more fault in the new ball door came out after the project had first been put on GitHub. The door opened for any pin that touched its button, also long after the ball. When the sweep clears a full rack without a ball, the pile reaches up to the button. In 95 such racks the door opened 5 times, and pins got into the ball return in 2 of them. In 47 racks of the old game that did not happen. The force does not tell the cases apart: swept pins pressed with up to 1.1 Ns, and the pin that a strike sends through a door with a failed lock pressed with 0.12 Ns. So the door now goes by the time in which the lock should hold it. The six runs with an opening that were repeated with the fix had none. In two of the physics recordings, the repair and service rounds, pins had opened a door in the same way, five times in all, so these two were made once more. The bowling recordings came out bit for bit the same. `test_loose_return` asks for this with five cases: with and without a ball, with a sound and a failed lock, and with the machine stopped.

The suite runs every script in a process of its own (`godot/tests/run_regression.py`). The older command for all scripts in one process, `godot/tests/run_tests.sh`, had a limit nobody had seen: each scene loads the models again, the game stores the solids it cuts from them for as long as it runs, and after about 90 of the 155 scripts the physics engine had no room for another shape. A player loads the machines once, so the game itself is not affected. The command now keeps the models loaded, and the number of shapes stays the same from scene to scene.

As a second trial, all scripts ran in four long processes, twice. After other scenes the engine numbers its bodies in another order, and then a rolling pin comes out a little differently. Ten tests failed there the first time that pass in a process of their own, two of them in `test_ui_menus`, most likely because the trial used a wrong home folder. Five checks were made sturdier after that (one each in `test_loose_return`, `test_overflow_return` and `test_practice_start`, two in `test_upper_return`). The second time 5 of 1,258 failed. What is left depends on that order:

- `test_ba_scene` props a ball door that it has just opened by hand. The game refused E because the door had not finished its move. In 24 other orders this test failed 4 times, before the changes 3 times, at different checks.
- `test_hand_grab`: the game refused a throw because the hand pressed the pin into a wall. That happened in 2 of 12 orders before the changes and in 1 of 12 after them.
- `test_ui_bowling`: a new rack was not ready after 40 seconds. A pin had waited askew on bow 01 (see above), and the machine stopped with the code EL. In 18 other orders the rack took 8 to 11 seconds.
- `test_practice_start`: on lane 4 the elevator jammed (EJ) before the ball jam that the test waits for. That did not happen in 24 other orders. Before the changes the test failed in 6 of 24, but not with EJ. In four of these the lane showed BA too early, and in two the history did not show the ball jam.
- `test_probability_strokes` makes jams on purpose on three lanes. Such a jam can work itself loose before the code appears, or a real jam comes first. The test failed in 4 of 24 orders, before the changes in 2 of 24.

For a clear yes or no, `run_regression.py` is the one to use.

The integration tests let a script play a shift in the real game (`godot/tools/record_telemetry.gd`). After the changes the tables of three lanes lost their ten pins there, and the script itself was the cause. During its pause only the physics stood still while the hall's code went on, so the force of 36 ticks hit the table at once and shook the pins out of the jaws. When a player pauses, the whole hall stands still. After pauses of 0.3, 1 and 5 seconds no pin had moved. The script also ran one cycle at double speed, which the game does not offer. That makes every step of the physics twice as long, and in 2 of 6 trials a pin then jammed in the elevator. The game before the changes had gone through at that speed in 4 of 4. The script now stops the hall in its pause and uses the game's slow motion instead. All six starting orders that were tried went through.

## Seen on the way and not changed

These are faults or oddities in code outside the seven tests. They are listed so that they are not lost.

- When the sweep clears a whole standing rack, a pin can jump back over its board and lie on the deck. That happened in 13 of 480 racks, with the same pins before and after the changes. The new rack comes down on that pin and can lose some of its own.
- The hand that props the ball door with a pin can leave the pin hanging between the band and the door. It then does not count as a prop. That happened in 6 of 9 tries before the changes and in 2 of 9 after them.
- When the ball door is opened by hand while a ball holds a pin right behind it, the pin tumbles. In 2 of 100 tries it was thrown out of the ball channel, before the changes just as often. Five tests of `test_ba_scene` begin like that, so one of them can fail by chance and pass the next time.
- When both machines of a pair are stopped just while a ball rolls through the ball door, the ball can come to rest in front of the accelerator drum and stay there after the restart. That happened in 48 of 66 tries, before and after the changes.
- A fast gutter ball hops at the gutter adapter and can fell pin 7 (aim −3.0, power 0.75). [GS_SERIES_REFERENCE.md](../GS_SERIES_REFERENCE.md) says that a gutter ball leaves all ten pins. This came with the new ball physics of 25 December.
- Balls on the return rails gain speed at 0.016 or at 0.042 m/s², depending on the order in which the engine numbers its bodies.
- When the opposite mini door is opened within a tenth of a second after a ball was let go, the ball can stop 23 to 29 cm from its own door, and that door then says to wait. This is new. When the opposite door is closed again, the ball rolls on and its door opens.
- On lane 2, a pin jam that was set by hand and shows no code offers "[E] Pull out jammed pin", but E does nothing and gives no reason. Pulling with the mouse works.
- The game shows nothing when a pin lies in the ball channel.
- A pin laid on a bow by hand is not registered.
- The guide sends a pin to the side with the shorter queue. That can be the side without an empty holder.
- Four groups of parts keep a crosshair body that does not follow the part: `distributor.pin_station`, `table.pin_detect_switch`, `table.pin_detector_plate` and `table.tong_insert`.
- `sensors/elevator_contact.gd` raises the number of contacts of a trapped pin (lines 13, 65 and 302). That has no effect, because the number is already higher.
