# Setting it up and running it

The game works alone. Each further step adds something, and nothing breaks when a later one is missing.

| Step | What it adds |
|---|---|
| 1. [The game](#1-the-game) | Four pinsetters, bowling, repairs, the workstation, and an assistant that answers from the data in the game |
| 2. [Database and manuals](#2-the-database-and-the-manuals) | History across sessions, and answers with pages of the official manuals |
| 3. [The backend](#3-the-backend) | The full assistant: live state, history and manuals together, and orders such as "show me switch G on lane 3" |
| 4. [A language model](#4-a-language-model) | Answers in whole sentences. Without one the matching records and pages are shown |

Run every command from the repo folder. [ENVIRONMENT.md](ENVIRONMENT.md) has the pinned versions and the installation of Godot.

| Needed for | What |
|---|---|
| The game | Godot 4.7.2, Rust 1.94 or later, a C++20 compiler, CMake 3.20 or later, Python 3 |
| Database and backend | Docker with Compose, Python 3.12 or later |
| A language model | An Anthropic key for Claude, or a Gemini key |

Tested on an Apple M5 Pro with macOS 27 and Docker Desktop. Linux should work with the same commands but has not been tried. On Windows only the containers have a chance as they are: the game's native parts have never been built there.

## 1. The game

```bash
godot/tools/setup.sh
```

This copies the models, builds the Rust and C++ extensions and imports the project. It ends with the path of Godot. Start the game with that path and `--path godot`, for example:

```bash
~/.cache/bowlingsim2027/godot-4.7.2/Godot.app/Contents/MacOS/Godot --path godot
```

With `-e` at the end it opens in the editor. Or build the app. That also needs the macOS export template ([ENVIRONMENT.md](ENVIRONMENT.md#install-godot-472-macos)) and both Rust targets (`rustup target add aarch64-apple-darwin x86_64-apple-darwin`):

```bash
godot/tools/build_app.sh
```

[godot/README.md](../godot/README.md) has the keys and the instruments.

## 2. The database and the manuals

`python3 --version` has to say 3.12 or later. The one that Apple supplies is 3.9; `brew install python` installs a current one.

```bash
python3 -m venv .venv && .venv/bin/pip install -r requirements-dev.txt -r backend/requirements.txt
```
```bash
.venv/bin/python -m backend.db.setup_env
```
```bash
docker compose up -d --wait database
```
```bash
.venv/bin/python -m backend.db.migrate
```

- `setup_env` writes `.env` with random local passwords, once. It fills in what is empty, never changes a value that is there and never prints one. Git ignores the file.
- The image is `pgvector/pgvector:pg18`, the official PostgreSQL 18 with the vector extension. It listens on `127.0.0.1:5434`.
- `migrate` creates the tables, the read-only role and the list of lanes, parts, sensors and codes. Run it again after each update.

The manuals belong to Brunswick and are not in the repository. [SOURCES.md](../data/documentation/SOURCES.md) has the four addresses and the checksum of each file. Put them into `data/documentation/` and read them:

```bash
.venv/bin/python -m backend.documents.ingest
```

It takes about ten seconds and reads only files whose sha256 is registered. Running it again reads only what has changed.

## 3. The backend

Either from the virtual environment, next to the database from step 2:

```bash
.venv/bin/python -m uvicorn backend.api.app:app --port 8765
```

or both as containers. This one line does step 2 as well, apart from `setup_env` and the manuals:

```bash
docker compose --profile backend up -d
```

Look whether everything is there:

```bash
curl -s http://127.0.0.1:8765/health
```

| In `/health` | Good when |
|---|---|
| `status` | `ok`. `degraded` means that a database is set up and cannot be reached |
| `database` | `up` is `true`. The entry is absent when none is set up |
| `library` | 4 manuals, 1,088 passages |
| `telemetry` | appears with the first batch from the game. `stale` is `false` while it runs |
| `chat` | `claude`, `gemini`, `local`, or `records` when no language model is connected |

Every setting is in [backend/.env.example](../backend/.env.example) and is explained in [backend/README.md](../backend/README.md#environment).

## 4. A language model

**Claude.** Put your key from the [Claude Console](https://platform.claude.com/settings/keys) into `.env` in the repo folder and start the backend again:

```
ANTHROPIC_API_KEY=your key
```

The key stays on the computer of the backend. The game never sees it. Every question is billed to the organization of the key. Another model takes one line:

```
BOWLINGSIM_CLAUDE_MODEL=claude-sonnet-5-6
```

Without it, `claude-opus-5-6` answers. Anthropic keeps what is sent to that model for 30 days, and refuses it to an organization that has agreed on zero retention. A workspace of the Console can have its own limits for each model: a limit of 0 refuses every question with status 429.

When Claude declines a question, no other model is asked in its place. The player then reads the matching records and pages themselves, and the panel never names a model that did not answer.

**Gemini.** The same with `GEMINI_API_KEY`. The model is `gemini-3.8-flash` unless `BOWLINGSIM_GEMINI_MODEL` says otherwise. If both keys are there, Claude answers, unless `BOWLINGSIM_PROVIDER=gemini`. With Gemini, read the manuals again once: Google's model then makes a second set of vectors beside the local one.

> Gemini is built in and tested against a stand-in that behaves like it. It has never been asked for real, because no key was at hand. Expect to look at the first answers.

**A model on this computer** is switched off. The backend can still use one that [Ollama](https://ollama.com) serves, if `BOWLINGSIM_LOCAL_MODEL` names it and there is no key. It shares memory and graphics chip with the game, and took about a third of the frame rate while it answered ([measurements](reports/PERFORMANCE.md#what-the-assistant-costs-the-game)). Claude and Gemini run elsewhere and do not.

## 5. The game and the backend together

Nothing has to be set when both run on one computer: the game looks at `http://127.0.0.1:8765` and finds the backend whenever it appears. These variables belong to the game's own environment:

| Variable | Default | Meaning |
|---|---|---|
| `BOWLINGSIM_BACKEND_URL` | `http://127.0.0.1:8765` | Where the backend is |
| `BOWLINGSIM_API_TOKEN` | unset | Needed when the backend runs on another computer. It has to be the value in the backend's `.env` |
| `BOWLINGSIM_TELEMETRY` | `1` | `0` sends nothing to the backend. The workstation still draws what it sees itself |

For the app on macOS:

```bash
open --env BOWLINGSIM_BACKEND_URL=http://127.0.0.1:8765 godot/build/BowlingSim2027.app
```

Inside the project, three nodes make the connection. `BowlingCenter` creates them, and any other scene can do the same:

| Class | What it does |
|---|---|
| `TelemetryRecorder` | Listens to the machines and keeps the history that the instruments draw |
| `TelemetryClient` | Sends the recorder's entries from a thread of its own |
| `ChatClient` with `AssistantActions` | Asks a question, reads the events and carries out the ten approved actions |

## Migrations

The numbered files in `backend/db/migrations/` run once each, in order, each in one transaction. Their checksums are kept in the database, so an applied file must never be edited. To change a table, add the next number and run `.venv/bin/python -m backend.db.migrate`.

| File | What it creates |
|---|---|
| `0001_schema.sql` | The tables: manuals, passages and vectors, lanes, parts, sensors and codes, sessions, states, stops, cycles, contacts, repairs, conversations |
| `0002_assistant_views.sql` | 13 of the 16 views that questions may read |
| `0003_library.sql` | The list of vector models, the words for the search, and the other three views |

`migrate` then gives the read-only role its rights: the views, and nothing else.

## Looking after the data

Finished sessions are deleted after `BOWLINGSIM_RETENTION_DAYS`, 90 unless set.

```bash
docker exec bowlingsim2027-database-1 pg_dump -U bowlingsim -Fc bowlingsim > bowlingsim.dump
```

makes a copy, and this puts one back:

```bash
docker exec -i bowlingsim2027-database-1 pg_restore -U bowlingsim -d bowlingsim --clean --if-exists < bowlingsim.dump
```

`docker compose --profile backend down` stops everything and keeps the data. With `-v` at the end it deletes the history and the library too.

## Tests

One command for all of them, and a table at the end:

```bash
tests/run_all.py
```

| Part | Alone |
|---|---|
| Contracts | `.venv/bin/python -m unittest discover -s tests/contract -t .` |
| Backend | `.venv/bin/python -m unittest discover -s backend/tests -t .` |
| Rust and C++ | `(cd native && cargo test --locked && physics/test.sh)` |
| Logic core | `godot/tests/core/run_tests.sh` |
| **Physics against the stored recordings** | `godot/tests/run_physics_regression.py` |
| Game | `godot/tests/run_regression.py --out after.json --compare godot/tests/baseline/suite_before.json` |
| The real game with the real backend | `.venv/bin/python -m unittest tests.integration.test_game_link` |
| Everything that can break | `.venv/bin/python -m unittest tests.integration.test_failures` |

The two long ones, the game suite and the integration tests, only run when they are named, or with `tests/run_all.py all`. Tests that need PostgreSQL are skipped without it. `BOWLINGSIM_REQUIRE_DATABASE=1` makes that an error.

The recordings repeat bit for bit only on Apple silicon with Godot 4.7.2. On another computer that part reports differences. The head of `godot/tests/run_physics_regression.py` says how to make recordings of your own.

The game suite had 92 failing tests before the project began. Since 30 December 2026 all of them pass ([report](reports/GAME_SUITE_REPAIR.md)). `--compare` shows whether any test is worse than it was at the start.

Measurements:

| What | Command |
|---|---|
| Frame rates and physics work | `godot/tools/run_benchmark.py --project now=godot@medium --out results` |
| Queries against an independent calculation | `.venv/bin/python -m backend.evaluation.history --each 40` |
| The search alone | `.venv/bin/python -m backend.evaluation.retrieval` |
| Whole answers | `.venv/bin/python -m backend.evaluation.answers --set benchmark --model claude-opus-5-6 --out run.json` |
| Response times of the service | `.venv/bin/python -m backend.evaluation.service_times` |

## When something does not work

| What you see | What to do |
|---|---|
| The panel says the full assistant is not there | Start the backend. The game looks again every 20 seconds |
| `run python3 -m backend.db.setup_env first` | Docker found no password. Run that line once |
| Port 8765 or 5434 is taken | Set `BOWLINGSIM_PORT` or `BOWLINGSIM_DB_PORT` in `.env`. For the first, tell the game with `BOWLINGSIM_BACKEND_URL` |
| `password authentication failed` | The data are older than the `.env`. Put the old `.env` back, or delete the volume with `docker compose down -v` |
| "No manual is loaded" | The four files are missing or their checksum differs. `.venv/bin/python -m backend.documents.ingest` names the file |
| 401 | The caller is on another computer and has no token, or the wrong one |
| 429 or 503 with `Retry-After` | Too many requests, or something is away for the moment. The game waits and tries again by itself |
| "Today" begins at the wrong hour | The container has no time zone. Add a line such as `TZ=America/New_York` to `.env` |

## Before others can reach it

The service is made for one computer. Both ports listen on 127.0.0.1, and Docker hides who calls, so **never publish the port on another address as it is**. For several computers, run the backend from the virtual environment behind a proxy that speaks HTTPS, and give each game the token. The proxy has to pass on who calls, in nginx with `proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;`. Without that every request can look as if it came from this computer, and then no token is asked for.
