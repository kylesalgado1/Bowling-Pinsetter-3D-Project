# Milestone 1: inspection and physics baseline

Date: 2026-12-23. Machine: Apple M5 Pro (18 CPU and 20 GPU cores), 48 GB, macOS, Godot 4.7.2, Forward+ on Metal.

## What is already here

| Brief item | State found | Where |
|---|---|---|
| Godot 4 game in typed GDScript | Present | `godot/scripts/` (about 54,000 lines), main scene `scenes/bowling_center/main.tscn` |
| C++ physics | Present: belts, elevator, transfer, jaws, return, pit pickup, motors, chains (about 4,100 lines) | `native/physics/`, GDExtension `gs_physics` |
| Rust controllers and diagnostics | Present: cycle, motion, state, watchdogs | `native/src/`, GDExtension `gs_controller` |
| FastAPI assistant backend | Present: `/assistant/query`, offline and Gemini providers, citation checks, assistance levels | `backend/` |
| Manual retrieval | Present, keyword only: SQLite FTS5, 744 chunks | `data/documentation/gs_chunks.sqlite` |
| PostgreSQL, pgvector, Docker, telemetry, streaming chat | Absent | milestones 5 to 10 |
| Automated tests | Present: 1,098 game tests, 376 core, 164 backend, 46 contract, 14 Rust, 2 C++ programs | `godot/tests/`, `backend/tests/`, `tests/contract/`, `native/` |

### Physics

- Jolt at a fixed 120 Hz, at most 16 steps per frame, 2 position steps, penetration slop 0.001 m, Baumgarte 0.022. `worker_pool/max_threads=1` keeps contact ordering repeatable, so new background work must use its own thread and not the worker pool.
- 2,033 collision objects at rest: 992 rigid bodies, 1,022 static bodies, 18 areas, 1 player; 8 hinge joints. 993 of them move.
- Collision layers are named in `scripts/game/physics_layers.gd` (world, pins, ball, player, sensors, foot, table, carried pins, wedged objects and the machine-only layers above them).
- The player is a capsule 1.66 m tall with a 0.30 m radius, walking at 2.5 m/s and sprinting at 4.6 m/s. Crouch, crawl, sideways passage and the ladder steps each have their own profile and tests.

### Control flow

`LaneController` owns one `LaneSimulation` per machine. Switches, counts and completed motions enter as events, the Rust controller moves the state machine, and `EventBus` signals carry the result to the scene. Faults come from physical conditions first and codes second. `docs/MACHINE_STATES.md` and `docs/EVENTS.md` describe the contract.

### Rendering

- `center_building.gd` builds the hall in code, `center_finishes.gd` replaces glTF materials by name, `bowling_center.gd` creates the environment (ACES, SSAO, SSR, glow).
- About 40 unshadowed omni lights and 7 shadowed spots. Shadows cost 4,800 to 8,500 draw calls, three times the visible scene.
- The pinsetter GLB has about 180,000 visible triangles, 48 materials and no UVs, so new surfaces have to be mapped in object space.

## Reproducible baseline

Everything below was recorded on an untouched copy before any visual change.

| Tool | Use |
|---|---|
| `godot/tools/trace_simulation.tscn` | Seeded 75 s run of the real main scene: four lanes, two deliveries, an accelerator jam, a mechanic walking, jumping and crawling. Hashes the exact bits of every moving body once per simulated second and stores every body, joint and solver setting. |
| `godot/tools/compare_traces.py` | Says `IDENTICAL` only if all of it matches. |
| `godot/tools/run_benchmark.py` | Nine camera stations at 1920x1080, idle and with four machines cycling, plus the cost of a physics tick. |
| `godot/tests/run_regression.py` | Runs the 142 game test scripts in parallel and compares every test with an earlier run. |

The trace is bit-identical between runs, and changing only the first ball's power from 0.75 to 0.76 makes it differ, so it can detect a small change. The recorded files are in `godot/tests/baseline/before_ball/`.

### Performance before the redesign (three runs)

| Measure | Idle | Four machines cycling |
|---|---|---|
| Average FPS | 94.6 (89.0 to 98.3) | 64.4 (63.1 to 66.1) |
| 1% low FPS | 53.3 (50.4 to 56.0) | 26.9 (25.1 to 27.8) |
| Frame time, median | 9.8 ms | 15.6 ms |
| Frame time, 95th percentile | 14.9 ms | 25.1 ms |

| Measure | Value |
|---|---|
| Physics tick | mean 4.41 ms (4.32 to 4.60), median 3.84, p95 8.30, p99 10.26 ms |
| GPU use | 54% |
| CPU use | 117% of one core |
| Memory | 903 MB resident, 347 MB video |

Metal reports no GPU timestamps, so there is no GPU time per frame, only utilisation. CPU utilisation is the process total.

| Station | Idle FPS | Cycling FPS | Visible / shadow draw calls | Primitives |
|---|---|---|---|---|
| Lounge | 92 | 50 | 2,648 / 8,386 | 12.5 M |
| Approach | 96 | 63 | 2,417 / 8,313 | 12.5 M |
| Pin decks | 129 | 98 | 1,537 / 4,784 | 9.2 M |
| Service aisle | 83 | 52 | 2,321 / 7,730 | 14.4 M |
| Rear | 77 | 67 | 2,591 / 8,411 | 14.7 M |
| Catwalk | 92 | 62 | 2,707 / 8,413 | 15.3 M |
| Machine close | 100 | 54 | 2,069 / 7,730 | 14.1 M |
| Controls | 93 | 72 | 2,534 / 8,429 | 15.4 M |
| Overhead | 93 | 60 | 2,631 / 8,435 | 15.4 M |

**Bottlenecks.** With machines cycling, physics uses 11 to 15 ms of each frame on the main thread, so the 1% low is a physics limit and not a graphics one. Idle frames are limited by draw calls, mostly shadows.

### Machine timing in the trace

| Event | Baseline |
|---|---|
| SET cycle | 759 ticks (6.3 s) |
| Cycle after the first delivery | 965 ticks |
| Cycle after the second delivery | 711 ticks |
| Events recorded | 261: 34 elevator pulses, 8 pin counts, 4 switch changes, 2 deliveries, 1 shared BA stop |

## Issues found and left alone

The physics rule in the brief is to document these and not touch them.

1. **92 of the 1,098 game tests already fail** on the untouched code, and 8 more pass only when run alone. The largest groups are the EL scene (15), overflow return (8), machine feedback (6) and carried pins (7). The full list is in `suite_before.json`. From here on the rule is that no test which passes there may start failing.
2. A complete game stalls in the three `test_full_game` tests.
3. A pin leaves the pit toward the ball accelerator and stops the pair with BA in about 5 of 12 test throws within a minute. `test_ball_lights` therefore runs its cycles without a ball: this real stop also changed the lamps it looks at.
4. Pins can pile up at the shark, and the overflow chutes cannot be reached in the current rigid distributor, although `godot/README.md` says pins use them.
5. `tools/benchmark_hall` fails its own checks, and `tools/capture_views` hangs after its 22nd picture.
6. Windowed runs print about 86 engine messages, `BUG, indexing did not unpair geometries from light`.
7. A ball thrown right after RESET often stops the machine, because twenty pins then share one elevator: 7 of 34 throws in the original code.

**30 December 2026:** Kyle asked for the failing tests to be fixed and allowed changes to the physics for the last seven of them. Numbers 1, 2 and 3 are solved. For number 4, a pin now goes back through the machine, and `godot/README.md` says that the overflow chutes take only pins that are fed by hand. The other three were not part of that work ([report](GAME_SUITE_REPAIR.md)).

## One change to the machine, asked for by Kyle

On 2026-12-23 Kyle asked for the next rack to stay above the table instead of riding down with it. That is the only intended change in behaviour, and it is kept apart from the visual work:

- It is described in [ADR 0007](../adr/0007-the-next-rack-waits-above-the-table.md), with what the service manual says and how the simulator now differs.
- With `PinDeck.loads_early = true` the changed code reproduces the original trace bit for bit.
- The visual work is compared with two references: `bowling_before.json.gz` (original code and order) and `bowling.json.gz` (the new order), both in `godot/tests/baseline/before_ball/`.
- 38 of the 142 test files were written for the old order. Most got one line that loads the table first, so they still test what they tested before. Four now look for the next ten pins above the table instead of in it (`test_ba_scene`, `test_building_enclosure`, `test_native_circulation_lifts`, `test_pin_controls`).
- The full game suite was then compared test by test with the untouched code. Four of 1,098 tests still behaved differently, and all four are settled. Two expected the old order. One throws a ball right after a RESET, with the chance outcome of issue 7, and now lets the next rack fill first. The fourth uncovered a mistake of mine with saved games and a jammed station, which is fixed.
- It costs 5.6% more instructions per physics tick, because ten more pins per lane stay live on the belts. _Added with milestone 4: when all four machines cycle at once this lowers the slowest 1% of frames from 24 to about 12 frames per second. The average stays the same._

## Completion report

1. **Implemented.** The inspection above, a repeatable baseline of behaviour and speed, and the tools that compare later work with it. No game code was changed for this milestone. The waiting rack, which Kyle asked for separately, is listed above.
2. **Files.** New: `godot/tools/trace_simulation.gd` and `.tscn`, `compare_traces.py`, `benchmark_graphics.gd` and `.tscn`, `run_benchmark.py`, `godot/tests/run_regression.py`, this report, and the recordings in `godot/tests/baseline/`. For the waiting rack: the scripts listed in ADR 0007, `test_waiting_rack.gd` and 38 adapted test files.
3. **Why this way.** Bit-exact comparison leaves no room for opinion: a visual change that moves one pin by the smallest amount shows up. Running on an untouched copy keeps the "before" honest.
4. **Performance.** This milestone sets the "before" numbers: 94.6 FPS idle, 64.4 FPS with four machines cycling, 4.41 ms per physics tick.
5. **Tests.** On the untouched code: contract 46 of 46, backend 164 of 164, Rust 14 of 14, both C++ programs, core 376 of 376. Game tests: 998 pass, 8 pass only when run alone, 92 fail.
6. **Physics preserved.** Two runs of the trace are bit-identical, and a throw 1% stronger is detected.
7. **Limits.** GPU time per frame is not available on Metal. Windows has not been tested. The trace proves behaviour on this Mac; another processor may round differently.
8. **Unrelated issues.** The seven listed above, documented and left alone.
9. **Next.** Milestone 2, the visual redesign, then lighting.
