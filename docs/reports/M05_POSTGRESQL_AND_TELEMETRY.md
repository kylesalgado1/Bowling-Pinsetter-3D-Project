# Milestone 5: PostgreSQL and telemetry

Date: 2026-12-23. Machine: Apple M5 Pro, 48 GB, macOS. PostgreSQL 18 with pgvector in one container on port 5434.

## What it does

The game now keeps a history that survives it: every contact, drive, machine state, stop, repair step, restart test and cycle of all four lanes.

| Step | Where | What keeps it safe |
|---|---|---|
| 1. A machine announces a change | the signals that were there before | nothing is polled, and a contact that rests costs nothing |
| 2. The recorder notes it | `telemetry_recorder.gd`, on the game's thread | it appends to a list, nothing more |
| 3. The client sends it | `telemetry_client.gd`, on its own thread | at most 4,096 entries wait, in batches of up to 400, and lost ones are counted |
| 4. The service checks it and answers | `POST /api/v1/telemetry` | unknown names are refused one by one, so one bad entry cannot spoil its batch |
| 5. A writer stores it | `backend/telemetry/store.py`, on a third thread | up to 20,000 rows wait while the database is away, and a batch sent twice changes nothing |

**Two clocks.** Each record has the simulation's milliseconds and the real time. Pausing and speed changes are records too, and every start of the game is a session of its own. A simulated hour, a paused hour and a new game can therefore always be told apart. Durations are always computed from simulated time.

**Hidden facts stay in the game.** The true cause of a stop is never sent, so the database cannot give it away.

**Tables.** The 15 of the brief, and four that its questions need: `state_kinds`, `machine_cycles`, `drive_changes` and `clock_changes`. A fifth, `schema_migrations`, says which migrations have run. Foreign keys tie telemetry to the 312 components, 27 contacts, 17 states and 47 codes from `data/`. Telemetry older than 90 days is removed (`BOWLINGSIM_RETENTION_DAYS`).

## Performance

| Measured | Before | With telemetry |
|---|---|---|
| Work of the game over 60 s, in processor instructions | 638.51 billion | 638.75 billion (+0.04%) |
| The same 40 s of simulation, compared body by body | reference | **identical** with telemetry off, stored, refused, and against a service that never answers |

I counted instructions because other programs were busy on this computer, which makes timings unreliable.

| With the database container really stopped | Result |
|---|---|
| Sending telemetry | 1.7 ms in the middle, 3.6 ms at worst |
| Live state of a lane | answers in 1.3 ms |
| Questions about the past | a clear "not available" (503) in 2.2 ms |
| Stops recorded while it was away | 41 of 41 stored 5.1 s after the restart |

## Completion report

1. **Implemented.** The schema with two migrations, the connection pool, the recorder's link to the service, the checked and batched writer, retention, a scripted shift for tests, and the container.
2. **Files.** New: `docker-compose.yml`, `backend/db/`, `backend/telemetry/`, `backend/tests/test_database.py`, `test_telemetry.py`, `db_support.py`, `tests/integration/`, `godot/scripts/telemetry/telemetry_client.gd`, `godot/tests/game/test_telemetry_client.gd`, `godot/tools/record_telemetry.gd`, [ADR 0008](../adr/0008-the-history-lives-in-postgresql.md). Extended: `telemetry_recorder.gd`, `bowling_center.gd`, `speed_panel.gd` (shows the link), `backend/config.py`, `backend/api/app.py`, `backend/requirements.txt`, `backend/README.md`, `backend/.env.example`.
3. **Why this way.** Recording changes instead of samples misses no short pulse and costs next to nothing. The service answers before it stores, so a slow database can never reach the game. The reasons are in ADR 0008.
4. **Performance.** The tables above.
5. **Tests.** 25 backend tests against a real PostgreSQL, 8 in the game, and 8 that start the real game, service and database together. All pass. The eight joint tests check that contacts, stops and cycles in the database match what the game wrote down for itself, and that nothing was lost.
6. **Physics preserved.** The comparison above, and both recorded comparisons with the version before the project, repeated on the final files: **identical** over 75 s (2,033 bodies, 993 of them moving).
7. **Limits.** One computer, one game at a time was tested. If the game itself crashes, entries of the last second may be lost. `PF`, the power failure display of the GS-X, is not an error code in `data/`, so it is kept as a machine state and not as a stop.
8. **Unrelated issues.** None new.
9. **Next.** Milestone 7, manual search. The service of milestone 6 runs and is tested, and gets its last routes from milestones 7 and 9.

To start the database, once in this order:

```bash
.venv/bin/python -m backend.db.setup_env
```

```bash
docker compose up -d database
```

```bash
.venv/bin/python -m backend.db.migrate
```

All three have run on this computer. The raw results are not part of the repository.
