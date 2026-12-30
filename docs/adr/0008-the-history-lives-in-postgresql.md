# ADR 0008: The history lives in PostgreSQL, and the game does not depend on it

- Status: accepted (2026-12-23)
- Approval: Kyle's brief of 2026-12-23 asks for PostgreSQL, the table list and the rule that the simulation "must remain functional even when PostgreSQL is unavailable".
- Code: `godot/scripts/telemetry/`, `backend/telemetry/`, `backend/db/`, `backend/intelligence/`, `backend/api/`, `docker-compose.yml`
- Tests: `godot/tests/game/test_telemetry_client.gd`, `backend/tests/test_database.py`, `test_telemetry.py`, `test_intelligence.py`, `test_api_v1.py`, `tests/integration/test_game_link.py`

## Context
Questions such as "why did lane 3 stop" or "has this happened before" need a record that survives the game. The game steps its physics 120 times a second on one thread, with little time to spare when four machines run. Nothing about the record may take time from that thread, and the game has to run without a backend.

## Decision

### 1. Changes are recorded, not samples
The machines already announce every contact, drive, state, fault and cycle through signals. `TelemetryRecorder` listens to them. A contact that does not move costs nothing, and no short pulse is missed between two samples.

### 2. The game thread only appends to a list
`TelemetryClient` has its own thread and its own connection. Between them stands a queue of at most 4,096 entries. When it is full the oldest entries go first and are counted, so a gap is known and never hidden. Godot's `WorkerThreadPool` is not used, because this project limits it to one worker, which the engine needs.

### 3. The backend answers before it stores
`POST /telemetry` checks a batch, updates the live picture in memory and returns. A writer thread stores the batches. If PostgreSQL is away, up to 20,000 records wait, the live picture keeps working, and questions about the past answer 503.

### 4. Two clocks
Each record has the simulation's milliseconds and the real time. Pausing, speed changes and resets are records too (`clock_changes`). Durations are always computed from simulated time.

### 5. Hidden facts never leave the game
The player has to find a fault. What the difficulty hides (the true cause, the state of a broken part) is not sent, so no question to the assistant can reveal it.

### 6. Questions are a closed list
The assistant cannot write SQL. `backend/intelligence/queries.py` holds 13 parameterised statements with checked parameters. They run as a role that can only read views, in a read-only transaction, for two seconds and 200 rows at most.

### 7. No index for vectors
The manuals make about a thousand passages. Comparing a question with all of them takes 1.6 ms (5 ms with the filters for machine, manual and part) and finds the true nearest ones. An approximate index would be slower to build and could miss some.

## Tables beyond the brief
`state_kinds` (what each machine state means, from the machine definition), `machine_cycles`, `drive_changes` and `clock_changes`. Without them the longest cycle, the use of a motor, and a paused hour could not be told.

## Consequences
- The database is one container on port 5434 of this computer. `.env` holds random local passwords, and git ignores it.
- An applied migration is never edited. The next change is a new file.
- A sensor's history is a list of changes. A drawing of it has to hold the last value until the next change.
