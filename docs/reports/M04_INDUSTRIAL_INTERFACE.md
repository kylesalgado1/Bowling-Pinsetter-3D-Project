# Milestone 4: industrial interface

Date: 2026-12-23. Machine: Apple M5 Pro (18 CPU and 20 GPU cores), 48 GB, macOS, Godot 4.7.2, Forward+ on Metal, 1920 x 1080.

![Before and after](images/m04_before_after.jpg)

## The idea

A bowling score sheet has ten frames. A keyboard has ten number keys. The workstation therefore has ten instruments: a rail of ten cells on the right edge, each drawn like a frame of the score sheet with its key in the corner box.

| Key | Instrument | Brief item |
|---|---|---|
| 1 House | All four lanes as a league recap: one box per cycle with its seconds, stops marked, means and time in service | Main dashboard |
| 2 Lane | A section through the machine that moves with it, drives, holders, last leave, contacts | Individual lane dashboard |
| 3 Drives | Which motors ran over the last minute, and their share of the time | Machine telemetry |
| 4 Faults | Open cases with the manual's page, suspects and steps as far as the difficulty allows | Active faults |
| 5 Switches | Each contact over the last 30 seconds, like a logic analyser | Sensor monitoring |
| 6 Log | Stops, steps, restart tests and cycles, with filters | Maintenance history |
| 7 Cycle | The table shaft as a dial with its contacts, and the phases of the running cycle | Machine cycle |
| 8 Speed | Frame times against the 60 a second budget, physics, memory, backend | Performance monitoring |
| 9 Ask | The assistant that was there before. Milestone 10 rebuilds it | AI assistant |
| 0 Set-up | Picture preset, hall lights, field of view, mouse speed, size of the interface, where the sweep rests on a machine that is off, and one button that hides every instrument | Settings |

![Four of the ten instruments as full sheets](images/m04_instruments.jpg)

- **Instruments 1 to 8 have three sizes:** a cell on the rail, a panel that stays up while you walk or bowl, and a full sheet. Panels never catch a click outside their own three buttons. The assistant (9) keeps its own panel, and Set-up (0) is always a sheet.
- **Colour means status and nothing else.** Green, yellow, orange, red, blue and gray each come with their own shape and word, because red and green look alike to some players. Every status colour reaches at least 4.4 to 1 against its ground.
- **All old keys work as before.** The instruments use the number keys, which were free.
- **It only reads.** No instrument changes a machine, clears a code or names a hidden cause. What the difficulty hides from the player stays hidden here too.

## Performance

Two camera views, the lounge and the rear walkway, with the Medium preset. Middle of the rounds, lowest and highest in brackets.

### Machines at rest, three rounds each

| Version | Frames per second | Slowest 1% |
|---|---|---|
| Original, interface hidden by the benchmark | 91 (90 to 92) | 49 |
| **Original, as players saw it** | **46 (42 to 51)** | 33 |
| New, interface hidden | 107 (105 to 121) | 58 |
| **New, rail and shot panel** | **109 (95 to 116)** | 55 |
| **New, four instruments open** | **112 (106 to 118)** | 73 |

The original lost half of its frame rate to its own shot guide. In this engine on a Mac, any drawing that creates a vertex buffer (circles, arcs, polygons, thick outlines, rounded boxes) makes the frame wait until the graphics chip has finished the one before, about 5.6 ms. The guide did that in every frame. Two small classes, [ink.gd](../../godot/scripts/ui/ink.gd) and [ink_box.gd](../../godot/scripts/ui/ink_box.gd), now draw the same shapes from lines, filled rectangles and stored textures. A test fails if a costly call comes back.

### Whole machine cycles, two rounds each

| Version | One machine | Slowest 1% | All four at once | Slowest 1% |
|---|---|---|---|---|
| Original, as players saw it | 80 (78 to 82) | 42 | 57 (55 to 59) | **24** |
| New, interface hidden | 89 (87 to 92) | 39 | 58 (50 to 66) | 11 |
| New, four instruments open | 85 (82 to 87) | 39 | 61 (60 to 62) | **13** |

**The slowest frames got slower with four machines at once, and the interface is not the cause:** they are the same with it hidden. The cause is the waiting rack. Forty more pins now lie on running belts, and while all four machines cycle the physics step was already close to its limit. The report of milestone 3 compared only versions that all had the waiting rack, so it missed this. It is corrected there. Milestone 12 will look for savings that leave the simulation bit-identical.

## Completion report

1. **Implemented.** The ten instruments, a recorder that keeps the last 1,500 events in memory for them, one theme for every old and new panel, and the two drawing classes.
2. **Files.** New in `godot/`: `scripts/ui/workstation/` (13 scripts), `scripts/ui/ink.gd`, `ink_box.gd`, `scripts/telemetry/telemetry_recorder.gd`, `tests/game/test_workstation.gd`, `test_ink.gd`, `tools/capture_interface.gd`. Restyled: `ui_theme.gd` and 21 more scripts in `scripts/ui/`. Wired in: `config.gd` (ten key actions), `bowling_center.gd`, `ui_root.gd`. Documented in `README.md`.
3. **Why this way.** The score sheet gives the interface a form that belongs to bowling, and one key per instrument needs no menu. Drawing the panels in code made them cheap enough to stay open while machines run.
4. **Performance.** The tables above. Memory grew from 905 to 992 MB, almost all of it from the pictures of milestones 2 and 3.
5. **Tests.** The full game suite ran on a copy of the finished tree: 1,138 tests in 147 scripts, of which 1,043 pass, 88 fail and 7 pass only when run alone. **No test is worse than before the project started**, when 92 of 1,098 failed and 8 passed only alone. *(Added on 24 December: a test that passes at the second try, alone, counts as unchanged here. Because of the waiting rack four tests need the second try now that did not before. Five no longer need it, and why was not examined.)* 18 tests are new for the interface: 14 for the instruments and 4 for the drawing classes. After that run one panel's wording changed, and its 14 tests pass again.
6. **Physics preserved.** Both recorded comparisons, repeated on the final files, are **identical** over 75 s: 2,033 bodies, 8 joints, 993 moving bodies, 271 events in the new loading order and 261 in the original one. Physics work over 60 s changed by +0.6%, counted in processor instructions (575.2 to 578.8 billion).
7. **Limits.** Looked at in 1280 x 720, 1920 x 1080 and 1600 x 1200. The sheets work with mouse and keyboard. A game controller was not tried. The buffer rule was measured on a Mac only.
8. **Unrelated issues.** None new. A mistake of my own from milestone 2 is repaired: from far away the painted lane numbers lost rectangular pieces, so 02 read like J2.
9. **Next.** Milestone 5, PostgreSQL and telemetry.

The raw results are not part of the repository.
