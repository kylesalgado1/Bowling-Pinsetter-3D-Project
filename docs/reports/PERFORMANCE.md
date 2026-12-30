# Performance

> Measured on 24 December 2026, when a model on this computer still gave the answers and before the ball got its weight block. With Claude Opus 5.6 the first checked sentence appears after 2.4 seconds in the middle and 8.8 at the slow end, so the target of 3 seconds is missed: [AI_EVALUATION.md](AI_EVALUATION.md).
>
> On 30 December 2026 the failing game tests were fixed, and parts of the physics changed for them: [GAME_SUITE_REPAIR.md](GAME_SUITE_REPAIR.md). A physics step costs more since then, see [below](#what-a-physics-step-costs). The other numbers belong to the date of this report.

Date: 2026-12-24. Machine: Apple M5 Pro (18 processor cores, 20 graphics cores), 48 GB, macOS 27.2, Godot 4.7.2. "Before" is the untouched project from the start of Milestone 1, "now" is the final version with the Medium preset.

## The result first

| Target of the brief | Measured | Reached |
|---|---|---|
| Existing physics tests: 100% | Five runs of the two recorded scenarios are identical bit for bit, and 380 of 380 logic tests pass. The full game suite has 88 failures, before the project 92 | Yes for the recordings and the logic core. The game suite was not at 100% before either |
| Additional physics work: under 2% | 10.9% less than before for the same course of events. With the ten waiting pins that Kyle asked for: 2.8% more | Yes, without the waiting pins |
| Frame rate lost to the assistant: under 5% | 3.1% at rest and 4.2% with four machines cycling, while it answers. 34% when a language model runs on the same graphics chip | Yes when the model runs elsewhere, as Gemini does. No beside a local model |
| Local database query, slow end (p95): under 100 ms | 3.8 ms. The slowest kind of question: 13.8 ms | Yes |
| First word of an answer, slow end (p95): under 3 seconds | 2.4 seconds until the local model writes its first word, 3.9 until the player reads the first checked sentence | Yes for the word, no for the sentence |
| The simulator works while the backend is away: 100% | In all 15 steps of the failure test, with a recording that is identical to an undisturbed one | Yes |

**The game runs faster than before and its simulation did not get heavier, apart from the pins that now wait above the table.** Three things are worth knowing:

- **A language model on the same graphics chip takes about a third of the frame rate while it answers:** 70 frames per second instead of 108, with the machines at rest. Gemini runs elsewhere. Then the assistant costs 3 to 4%.
- When all four machines drop their waiting pins at the same moment, the picture stutters for about half a second.
- The waiting pins add 15% to the work of the simulation. Faster switch readings make up for most of it, and 2.8% remain.

## Frame rates, before and now

As a player sees it, with the interface, from the lounge and from the rear walkway. Middle of the rounds, lowest and highest in brackets.

| | Before | Now |
|---|---|---|
| Machines at rest | 60 (43 to 81) | **103 (101 to 109)** |
| slowest 1% | 41 (32 to 48) | **63 (61 to 74)** |
| One machine runs a cycle | 76 (66 to 78) | **97 (92 to 99)** |
| slowest 1% | 41 (22 to 42) | **62 (53 to 63)** |
| All four begin a cycle at the same moment, and their waiting pins drop together | 54 (53 to 61) | **69 (55 to 73)** |
| slowest 1% | **23 (21 to 26)** | 13 (9 to 19) |
| The next cycle of all four | 54 (53 to 55) | **75 (67 to 80)** |
| slowest 1% | 21 (20 to 22) | **42 (38 to 42)** |

Frames per second. Four runs for the first line, six for the others, alternating between the versions. One run of each kind met too much other work and is left out.

**The game runs smoother than before the redesign in all cases but one.** Drawing got cheaper: 4,400 draw calls instead of 9,700 to 11,100.

**The one case that got worse** is a quarter of a second in which all four machines drop their ten waiting pins at once. After Milestone 4 I promised to look into it. This is what I found:

- A physics step may take 8.3 milliseconds. While forty pins fall into forty holders it takes 10.6, so the game falls behind and catches up over the next half second. Frames then last up to a tenth of a second.
- One machine alone needs 6.0 milliseconds in the same moment and stays smooth.
- It is the work of the physics engine on many touching pins and not that of a script. A profile of these steps shows the same script time as in any other cycle.
- The original loaded each pin into the table as it came, so it never had this moment. The pins wait above the table now because Kyle asked for it.

In a normal game each machine starts when its own ball arrives, so four drops in the same quarter second are rare. I left it alone: a remedy would have to change collision shapes or the timing of the drop, and the brief protects both.

## What the assistant costs the game

| What the assistant does | Machines at rest | All four machines cycling |
|---|---|---|
| Answers one question after the other, without a pause | **-3.1%** (-7.3 to -0.1) | **-4.2%** (-11.2 to +4.3) |
| The same, with everything on the screen that it can show: 18 marked parts with names and two charts | **-4.0%** (-6.1 to 0.0) | **-5.1%** (-13.5 to +8.3) |
| An answer as in the first line, written by `qwen3:30b` on the same graphics chip | **-34%** (-37 to -33) | not measured |

The change of the frame rate, middle of all pairs: 28 at rest, 10 and 24 while cycling, 12 with the language model. The brackets hold the middle half of the pairs. The 24 come from two runs, -7.5% while another program was busy and -2.6% in a calmer moment. In normal use an answer stays below the target of 5%, and everything at once with four machines cycling lies at its edge.

For the language model I threw two earlier runs away (-33% and -12%). An answer that was broken off had run on into the next sample. The last run waits four seconds after each change, and its pairs agree well.

With the panel closed nothing of it is drawn. An answer is drawn while it arrives, which takes 1.2 to 1.5% more work for each frame, and 3.0 to 3.2% with everything on the screen (counted in Milestone 11). The simulation itself is the same with and without the assistant, bit for bit.

## What a physics step costs

The simulation runs 120 steps a second, so a step has 8.3 ms. The processor counts the instructions that a program carries out. This number does not depend on what else the computer does, so it shows small differences that a clock cannot.

| 75 seconds of bowling on four lanes, nothing drawn | Instructions | Against the original |
|---|---|---|
| The original | 677 billion | |
| Now, the same course of events | 604 billion | **-10.9%** |
| Now, with the ten waiting pins | 696 billion | **+2.8%** |

**The redesign, the telemetry and the assistant add no work to the simulation.** It does less than before, because the readings of the switches are now remembered until something changes ([ADR 0013](../adr/0013-switch-readings-are-remembered-between-changes.md)). The recordings are identical.

**The waiting pins add 15%.** They lie on running belts instead of in the table, so the physics engine keeps working on them. This is the change Kyle asked for ([ADR 0007](../adr/0007-the-next-rack-waits-above-the-table.md)). Both together make 2.8% more than the original. The numbers include the start of the game. Counted without its first 20 seconds, it is 12.6% less, and 5.5% more with the waiting pins.

**What fills an ordinary step while four machines cycle** is force and contact code, which the brief asks not to touch. For whoever wants to go on, these are the largest shares. The profiler itself slows scripts down, so only their order counts:

| Where | Time in an average step |
|---|---|
| `PinDeck._physics_process`, all together | 4.4 ms |
| Pins on belts, `pin_belts.step` | 2.0 ms |
| Contact between belt and pin, `belt_traction.contact` | 1.1 ms, called 120 times |
| Pins between two parts, `pin_transfer.step` | 0.9 ms |
| Chain and shaft links, `shaft_link` | 0.8 ms, for 677 links of which about 608 rest |
| Elevator drive | 0.7 ms |

Moving these to the C++ extension would be the next step. It would have to reproduce each result to the last bit, or the recorded scenarios lose their meaning.

**On 30 December 2026** the repair of the game suite made a step dearer:

| The same 75 seconds | 29 December | 30 December | |
|---|---|---|---|
| Rack loaded early, as in the original. The same course of events in both | 611 billion | 637 billion | **+4.2%** |
| Ten pins waiting above each table | 697 billion | 807 billion | **+15.9%** |

Two thirds of the second difference is one change. A waiting pin touches or nearly touches 29 to 55 points, and the engine now lists them all instead of 16, because a belt can only pull through a point that is listed. With 16 the run takes 732 billion. Most of the rest is more work done: on 29 December a pin in the ball return stopped lanes 03 and 04 for more than half of the run, and now they run through. The target of the brief, less than 2% more, is missed with the waiting pins.

## The database and the service

| | Middle | Slow end (p95) |
|---|---|---|
| A question to the database, 520 of them over 28,230 entries, all answered right | 1.4 ms | 3.8 ms |
| The slowest kind of question, how long each part ran | | 13.8 ms |
| A request to the service, one caller | 1.5 to 5.0 ms | 1.8 to 9.1 ms |
| The same with four callers at once | 4.9 to 8.8 ms | 7.7 to 14.0 ms |
| A search in the manuals, one caller | 26 ms | 32 ms |
| The same with four callers at once | 61 ms | 84 ms |

The game never waits for any of this. It hands its telemetry to a queue and goes on.

## Answer times

The 170 questions of the benchmark, one after the other, with `qwen3:30b` on this computer and the final code:

| | Middle | Slow end (p95) |
|---|---|---|
| The model writes its first word | 1.0 s | 2.4 s |
| The first checked sentence appears in the panel | 2.0 s | 3.9 s |
| The answer is complete | 3.5 s | 7.1 s |

A sentence is shown only after it was checked against its source, so a player reads the first one about a second after the model has begun. Other programs were running. While they took less than four processor cores, the first word came within 2.2 seconds in 95% of 73 answers, and otherwise within 2.5.

Without a language model a question about the history is answered after 22 ms, and 95% within 31 ms. Gemini is unmeasured, because there is no key here.

## Memory

| | Before | Now |
|---|---|---|
| The game's whole memory, with that of the graphics chip | 1,250 MB | 1,450 MB, and 1,570 MB with everything that the assistant can show |
| Of this, the graphics chip | 366 MB | 563 MB. The preset Low needs 446 MB, Ultra 861 MB |

This is the footprint that macOS reports, measured twice for each version. Earlier reports of this project gave the resident size, which shrinks whenever the computer runs short of memory.

Until today it was 1,020 MB on the graphics chip. The three reflection probes of the redesign made Godot reserve room for 64. One line in `project.godot` now asks for four, which saves 460 MB. The pictures are the same: they differ by no more than two pictures of the same setting do.

## How it was measured

- **Other programs were running** and kept the graphics chip half busy. Frame rates are therefore lower bounds, and only runs that alternate between the versions can be compared.
- A cycle is not the same everywhere: the table comes down, the sweep runs, pins pour into the pit. Frame rates "with machines cycling" cover whole cycles.
- The slowest 1% is the average of the slowest frames of a run, told as frames per second.
- The cost of the assistant is measured in pairs inside one run: some seconds without it, some seconds with it, and so on. The answers come from a small server that sends text at the pace of a real one, so a language model on the same computer is not in these numbers. It has a line of its own.
- The frame rates were taken before the last change, the smaller room for the reflections. That setting changes the memory and not the drawing.
- Metal gives no time per effect, only the load of the graphics chip.
- Nothing was measured on Windows, on Linux or on integrated graphics.

## Do it again

| What | Command |
|---|---|
| Frame rates of two versions | `godot/tools/run_benchmark.py --only graphics --cycles --repeat 6 --stations lounge,rear --project before=<folder>@@ --project now=godot@medium@ --out results` |
| Cost of the assistant | `godot/tools/run_benchmark.py --only share --pairs 14 --stations machine,aisle --project answering=godot@medium@ask --out results` |
| Cost of a language model on this computer | start the backend with `BOWLINGSIM_LOCAL_MODEL`, then `godot/tools/run_benchmark.py --only share --pairs 12 --settle 4 --seconds 6 --stations machine --backend http://127.0.0.1:8765 --project model=godot@medium@ask --out results` |
| Work for a drawn frame | `godot/tools/run_benchmark.py --only work --project now=godot@medium@ --out results` |
| Physics, bit for bit | `godot/tests/run_physics_regression.py` |
| Queries | `.venv/bin/python -m backend.evaluation.history --each 40` |
| Service | `.venv/bin/python -m backend.evaluation.service_times` |
| Answers | `.venv/bin/python -m backend.evaluation.answers --set benchmark --model qwen3:30b --part all --out run.json` |
