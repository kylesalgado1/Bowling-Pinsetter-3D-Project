# Milestone 12: tests, optimization and deployment

> Written when the model on this computer still gave the answers. With Claude Opus 5.6, 97% of 119 new questions are answered right: [AI_EVALUATION.md](AI_EVALUATION.md).
>
> On 30 December 2026 the failing game tests were fixed, and parts of the physics changed for them: [GAME_SUITE_REPAIR.md](GAME_SUITE_REPAIR.md). The numbers below belong to the date of this report.

Date: 2026-12-24. Machine: Apple M5 Pro, 48 GB, macOS. Language model: `qwen3:30b` on this computer. Gemini is built in and has never been asked, because there is no key here.

## The result first

| Target of the brief | Measured | Reached |
|---|---|---|
| Existing physics tests: 100% | Five recorded scenarios identical bit for bit, 380 of 380 logic tests. In the full game suite 88 of 1,213 tests fail. Before the project it was 92 of 1,098, and none is worse now | Yes for the recordings and the logic core. The game suite was not at 100% before either |
| Machine changes by the assistant without permission: 0 | 0 | Yes |
| Invented citations: 0 | 0 of 244 | Yes |
| Right page among the first five results: 90% | 97% | Yes |
| Right results from the database: 95% | 100% | Yes |
| **Grounded answers right: 90%** | **52% (62 of 120)** | **No** |
| Local database query, p95: under 100 ms | 3.8 ms | Yes |
| First word of an answer, p95: under 3 seconds | 2.4 seconds until the local model writes its first word, 3.9 until the player reads the first checked sentence | Yes for the word, no for the sentence |
| Additional physics work: under 2% | 10.9% less for the same 75 seconds. The ten waiting pins that Kyle asked for bring it to 2.8% more | Yes, without the waiting pins |
| Frame rate lost to the assistant: under 5% | 3.1% at rest, 4.2% with four machines cycling. 34% when a language model runs on the same graphics chip | Yes when the model runs elsewhere, as Gemini does. No beside a local model |
| The simulator works while the backend is away: 100% | Yes, in every failure that was tried | Yes |

**The redesign and the assistant leave the simulation as it was. One target is clearly missed: about half of the answers of the local model are not good enough.** Three more are reached only in part: the work of the simulation once the waiting pins are counted, the frame rate beside a local model, and the wait for the first sentence. [AI_EVALUATION.md](AI_EVALUATION.md) shows where the answers fail, and [PERFORMANCE.md](PERFORMANCE.md) has all measurements.

## The machine is what it was

One command plays recorded scenarios again and compares every position, contact, event and time with the recordings from before the project:

```bash
godot/tests/run_physics_regression.py
```

The first scenario is 75 seconds of bowling on four lanes. In the second a mechanic repairs a J1 jam, climbs the ladder, walks sideways between the machines and crawls under one, for 90 seconds. Both have fixed starting conditions and seeds.

| What the brief asks to verify | Recorded values, all identical | Tests that cover it, before and now |
|---|---|---|
| Machine cycle consistency | 489 | `test_manual_timing` 6 of 6, `test_bowling_resets` 11 of 11, `test_lane_pair_game` 25 of 25 |
| Collision behavior | 11,861 | `test_pin_contacts` 8 of 8, `test_band_impact` 9 of 9, `test_sweep_obstruction` 17 of 17 |
| Sensor activation timing | 3,354 | `test_switch_g` 3 of 3, and the logic core |
| Mechanical movement | 17,010 | `test_carrier_motion` 7 of 7, `test_drive_physics` 8 of 8, `test_motor_dynamics` 5 of 5 |
| Machine state transitions | 1,300 | `test_events_core` 4 of 4, `test_nexgen_service` 3 of 3, and the logic core |
| Error triggering conditions | 132 | `test_ba_scene` 74 of 74, `test_ej_scene` 12 of 12, and the logic core |
| Player movement | 1,343 | `test_player_walk` 3 of 3, `test_mechanic_body` 13 of 13, `test_camera_rig` 5 of 5 |
| Sideways traversal | 120 | `test_sideways_binding` 4 of 4, `test_maintenance_routes` 14 of 14 |
| Ladder interactions | 56 | `test_removable_ladder` 7 of 7, `test_unstuck` 5 of 6, the sixth failed before too |
| Maintenance accessibility | 66 | `test_procedure_reach` 4 of 4, `test_ba_access` 6 of 6, `test_service_catwalk` 10 of 11, the eleventh failed before too |

To be sure that the comparison can fail, a sixth run throws a ball harder. It is reported as different.

Two baselines are used, because Kyle asked for one visible change: the next ten pins wait above the table. The comparison with the project **before** the redesign runs with that change switched off. The others use a recording that has it.

## When something breaks

A test starts the real game with the real service and breaks one piece after the other. Then it compares the recording of the game with an undisturbed one: **120 seconds, 291 events and 993 moving bodies, all identical.** No frame took longer than 23 ms.

| What breaks | What the player gets |
|---|---|
| Gemini refuses | The records and pages themselves, with a note that the model did not answer |
| The internet is gone | The same after 8 seconds. After that Gemini is left alone for a while, so the next question waits 0.1 s |
| PostgreSQL disconnects | The present state of the lanes, and a note that the past cannot be looked up. It works again by itself when the database is back |
| The service crashes in the middle of an answer | What was told stays, marked as broken off. The older assistant in the game takes over until the service is back |
| No manual is loaded | The meaning of a code from the game's own checked list, and a note that no page can be opened |
| The telemetry is old | An answer with a warning that the readings are old |
| A part or switch that does not exist | A question back. Nothing is marked in its place |
| Seven questions at the same moment | Four are answered. The others are told to wait, and a moment later it works |
| The game is paused, or a new session begins | A paused game still reads the answer to its end. An answer for the old session is dropped |

## Deployment

| What the brief asks for | Where |
|---|---|
| Docker Compose, PostgreSQL with pgvector | [`docker-compose.yml`](../../docker-compose.yml) |
| Migrations | [`backend/db/migrations/`](../../backend/db/migrations), run with `python -m backend.db.migrate` |
| Template of the environment variables | [`backend/.env.example`](../../backend/.env.example). `python -m backend.db.setup_env` fills in the passwords |
| How to start everything, and the connection to Godot | [DEPLOYMENT.md](../DEPLOYMENT.md) |
| Test commands | `tests/run_all.py`, and one by one in [DEPLOYMENT.md](../DEPLOYMENT.md#tests) |
| Architecture | [ARCHITECTURE.md](../ARCHITECTURE.md) |
| API | [API.md](../API.md), written from the running code. A test fails when it is out of date |
| Performance report | [PERFORMANCE.md](PERFORMANCE.md) |
| AI evaluation report | [AI_EVALUATION.md](AI_EVALUATION.md) |

**Tried with the final files, not only written down:**

- Both containers were built and started under another name. The migrations ran and the four manuals were read. With the database stopped the service answered as in the table above, and five seconds after its restart the history was back.
- The commands for backup and restore bring back every passage and conversation. The read-only role still cannot write afterwards.
- `build_app.sh` built the app in a copy of the project. It started without an error and its history reached the service.
- The test containers are gone again.

## Completion report

1. **Implemented.** The recorded scenarios as one command, the failure tests, a benchmark of 170 new questions, an audit of all citations against the PDF files, faster readings of the switches, 460 MB less graphics memory, better answers, one command for all tests, and the documents above.
2. **Files.** New: [README.md](../../README.md), `docs/ARCHITECTURE.md`, `DEPLOYMENT.md`, `API.md`, the two reports beside this one, `tests/run_all.py`, `tests/integration/test_failures.py`, `godot/tests/run_physics_regression.py` with `godot/tests/baseline/`, `godot/tools/trace_service.gd` and `trace_talk.gd`, `godot/tests/core/test_reading_cache.gd`, `backend/evaluation/draw.py` and `benchmark.json`, `backend/orchestrator/left_out.py`, `backend/api/reference.py` and [ADR 0013](../adr/0013-switch-readings-are-remembered-between-changes.md). Changed: `component_store.gd` and `sensor_model.gd` in `godot/scripts/core/`, `manual_page.gd`, one line in `project.godot`, `test_graphics_presets.gd`, `godot/tools/benchmark_graphics.gd` and `run_benchmark.py`, most files of `backend/orchestrator/`, `backend/providers/chat.py`, `backend/api/library.py`, and additions to `backend/README.md`, `godot/README.md` and `docs/ENVIRONMENT.md`.
3. **Why this way.** A recording proves more than a list of assertions: any change of the simulation shows, also one that nobody thought of. The benchmark was drawn by dice and asked once, because questions that somebody has worked with always look better.
4. **Performance**, before the project and now, in frames per second:

   | | Before | Now |
   |---|---|---|
   | Machines at rest | 60 | 103 |
   | One machine runs a cycle | 76, slowest 1% 41 | 97, slowest 1% 62 |
   | All four at the same moment | 54, slowest 1% 23 | 69, **slowest 1% 13** |
   | The next cycle of all four | 54, slowest 1% 21 | 75, slowest 1% 42 |

   The bold number is the one that got worse. It is the quarter second in which forty waiting pins drop at once, and [PERFORMANCE.md](PERFORMANCE.md) explains it. The game uses 1,450 MB of memory instead of 1,250 MB. Of this, 563 MB instead of 366 MB belong to the graphics chip.
5. **Tests.** On the final files, all pass: 46 contract tests, 516 of the backend, 14 of the Rust code and the C++ programs, 380 of the logic core, the recorded physics, and 11 with the real game, service and database.

   The full game suite has 1,213 tests: 1,117 pass, 88 fail and 8 pass only when run alone. **None is worse than before the project**, when 92 of 1,098 failed. One test came afterwards, for the memory of the reflections, and passes.
6. **Physics preserved.** See above. **One thing inside the sensor code changed:** the readings of the switches are now remembered until something changes, instead of being worked out anew. The conditions, rules and their order are the same. All five recordings and all 380 logic tests confirm it.
7. **Limits.**
   - The answers, as above. The questions were worded by the same model that answers them, and I judged the answers myself. [A second reading](AI_EVALUATION.md#a-second-reading-that-did-not-know-my-marks) without knowledge of my marks came to the same share.
   - Gemini was only tested against a stand-in, because there is no key.
   - Nothing was run on Windows or Linux, apart from the containers.
   - The slowest frames, as in [PERFORMANCE.md](PERFORMANCE.md).
8. **Unrelated issues, not touched.**
   - 88 tests of the game suite fail, as they did before the project (then 92).
   - `data/machine_states.json` cites the manual for a description that also contains a sentence about the simulator itself. The assistant leaves that sentence out. In the file it belongs into the notes.
   - The service manual prints "6 mm + 1.5 mm" and the like on pages 5-15, 5-19, 5-21 and 5-38, where "±" is probably meant. The assistant quotes it as printed.
9. **Next.** All twelve milestones are built. The step with the largest effect would be an evaluation with Gemini.
