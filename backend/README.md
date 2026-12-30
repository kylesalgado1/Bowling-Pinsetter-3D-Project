# BowlingSim2027 backend: AI mechanic assistant

A small FastAPI service that answers the mechanic's questions about a Brunswick
GS-Series pinsetter (SPEC sections 12 to 19). It explains things and asks Godot
for visualisations such as camera moves, highlights and doc references. **It
decides nothing.** Godot stays in charge of machine state, sensors, safety,
diagnostics, repair validation and progression. The core game runs without this
backend.

> This is a training and entertainment simulator, not a replacement for
> manufacturer-approved technician training.

## Layout

| Path | What it does |
|---|---|
| `config.py` | `Settings` from the environment plus an optional repo-root `.env`. Real environment variables win, and secrets are never logged. |
| `schemas/models.py` | Pydantic v2 request and response models. The response side mirrors `data/schemas/ai_response.schema.json`, and every model forbids extra keys. |
| `diagnostics/registry.py` | Read-only loaders for components, error codes, repair procedures, machine states and documents. |
| `retrieval/build_index.py` | Builds the SQLite chunk index with an FTS5 table. |
| `retrieval/store.py` | `ChunkStore.search/get/stats`. |
| `assistant/policy.py` | What the snapshot's assistance level lets the assistant cite and request. |
| `assistant/prompt.py` | Provider prompt: the snapshot, the retrieved chunks and fixed rules. |
| `assistant/citations.py` | Strict provider-output parsing and citation enforcement. |
| `assistant/validation.py` | Command validation, one command at a time. |
| `assistant/service.py` | The pipeline and the fallback logic. |
| `providers/` | `Provider` interface, `GeminiProvider` (`google-genai`) and the deterministic `OfflineFallbackProvider`. |
| `diagnostics/fault_facts.py` | Source-tagged facts for EL, EJ and BA (`data/documentation/fault_facts.json`). |
| `retrieval/fact_chunks.py` | Query-time chunks for those facts; only located manual pages become citations. |
| `api/app.py` | `create_app()`, `GET /health`, `POST /assistant/query`, `GET /fault_facts/{code}`. |
| `api/v1.py`, `api/guard.py`, `api/runtime.py` | The versioned routes under `/api/v1`, the request limits and the parts that live as long as the server. |
| `db/` | Migrations, the connection pools and `setup_env`, which writes local passwords into `.env`. |
| `telemetry/` | Checks what the game reports, keeps the live picture of the four lanes and stores the history in batches. |
| `intelligence/queries.py` | The 13 fixed questions that may be asked of the database. Nothing else can be asked. |
| `documents/` | The library of manuals: reads the PDFs, cuts them into passages with their printed page, stores and searches them. |
| `orchestrator/` | One question from its words to checked statements: reads it, settles which lane and part it means, gathers the evidence, lets a language model write and checks every statement. |
| `api/chat.py`, `providers/chat.py` | The chat routes, and the language models behind them: Claude, Gemini, or one that Ollama serves on this computer. |
| `evaluation/` | Question sets with their right answers, a made-up month of machine history, and the programs that measure the search, the queries, the answers and the service. [Measuring](#measuring) lists them. |
| `Dockerfile` | The service as a container. `docker-compose.yml` in the repo root starts it together with the database. |

## Run

```bash
python3 -m venv .venv && .venv/bin/pip install -r requirements-dev.txt -r backend/requirements.txt
.venv/bin/python -m uvicorn backend.api.app:app --port 8765
curl -s localhost:8765/health
```

The service builds its index of the manual the first time it is asked. `.venv/bin/python -m backend.retrieval.build_index` does it beforehand. Its options: `--out PATH`, `--no-pdf` (verified data only), `--data-dir`, `--verification-log`.
The API rebuilds the index on first use if it is missing or its sources have changed.

Tests need no network, no API key, no PDF and no database. Those parts are skipped when missing. To make a missing
database an error instead, set `BOWLINGSIM_REQUIRE_DATABASE=1`.

```bash
.venv/bin/python -m unittest discover -s backend/tests -t . -v
```

The tests that start the game and the backend together take about two minutes. The second line breaks one piece after the
other while the real game runs (the language model, the internet, the database, the service, the manuals), and compares the game's
recording with an undisturbed one:

```bash
.venv/bin/python -W ignore -m unittest tests.integration.test_game_link -v
.venv/bin/python -W ignore -m unittest tests.integration.test_failures -v
```

`tests/run_all.py` runs the tests of every part of the project.

### Everything in Docker

The database and the service, without Python packages on this computer. The first line writes `.env`, once. The second builds the service, creates the tables and reads the manuals:

```bash
python3 -m backend.db.setup_env
docker compose --profile backend up -d
curl -s localhost:8765/health
```

The first start takes about half a minute, later ones a few seconds. `docker compose logs backend` shows what it did, and
`docker compose --profile backend down` stops both. The history stays in the volume `bowlingsim2027_database`.

- The image holds code only. `data/` and `docs/` are mounted read-only and the secrets come from `.env`, so an image never
  contains a manual or a key. The service runs without root, on a read-only disk.
- Both ports listen on 127.0.0.1. Docker hides who calls, so the service trusts its own network
  (`BOWLINGSIM_SUBNET`). Never publish the port on another address.
- `TZ` in `.env` tells the container when "today" begins. `setup_env` fills it in on macOS and Linux. On Windows, add a line
  such as `TZ=America/New_York`.
- Stop a service that runs from the venv first, or set `BOWLINGSIM_PORT`: both use port 8765.

## Database (optional)

The game and the assistant work without it. With it, everything the four lanes do is kept, so that a question
about last week can be answered.

```bash
.venv/bin/python -m backend.db.setup_env
docker compose up -d --wait database
.venv/bin/python -m backend.db.migrate
```

The first writes random local passwords into `.env`, once. The second starts PostgreSQL 18 with pgvector on 127.0.0.1:5434.
The third creates or updates the tables.

- **Migrations** are the numbered files in `db/migrations/`. Each runs once, in one transaction, and its checksum is
  recorded. An applied file must never be edited: add the next number instead.
- **Two roles.** The backend writes as the owner. Every question goes through `bowlingsim_reader`, which can read the
  views of the schema `assistant` and nothing else, in read-only transactions, for two seconds at most.
- **Two clocks.** Each event keeps the simulation's own milliseconds and the real time at which it was stored.
  `clock_changes` says when the game was paused or ran at another speed, so a slow hour and a paused hour differ.
- **Retention.** Sessions older than `BOWLINGSIM_RETENTION_DAYS` are deleted at startup and every six hours.
- **When it is away,** the live picture of the lanes still works, questions about the past answer 503 with
  `Retry-After`, and up to 20,000 records wait in memory until it is back.

### How a record travels

1. `TelemetryRecorder` in the game listens to signals the machines already send. It reads, and never writes.
2. `TelemetryClient` keeps at most 4,096 entries and sends them once a second from its own thread, at most 400 at a
   time. If the backend is away it tries again after 0.5 to 15 seconds. When the queue is full the oldest entries go
   first, and the number is reported.
3. `POST /api/v1/telemetry` checks every entry against the machine's own list of parts, sensors and codes, updates the
   live picture and returns at once.
4. `TelemetryStore` writes batches in a thread of its own.

## The library of manuals (needs the database)

```bash
.venv/bin/python -m backend.documents.ingest
.venv/bin/python -m backend.evaluation.retrieval
```

The first reads the four manuals in about 10 seconds. The second measures how often the right page is among five results.

- **Which files.** Only manuals registered in `data/error_codes/error_codes.json`, only from `data/documentation/`, and
  only when the sha256 is the registered one. `SOURCES.md` there says where to get them. Running it again reads only
  what has changed.
- **What is stored.** 1,088 passages. Each keeps the manual, its edition, the printed page, the section and headings,
  the machines it is for, the parts and error codes it names, and its text. A passage never crosses a page, a table row
  keeps its cells together, and an entry about a code or a problem stays whole.
- **Pages that cannot be read.** The words of 14 pages of the troubleshooting guide are stored back to front in the
  PDF. Copies that were checked against the printed pages stand in for them and are marked `checked_copy`.
- **Other machines.** Passages for older models or their electronics are marked and left out, unless the question asks
  about those.
- **How it is searched.** By words, by meaning, and by what the question names: an error code, a part, a part number.
  `wording.py` knows what a mechanic may call things, and `docs/adr/0009-how-the-manuals-are-searched.md` explains why.
- **Vectors.** Without a key they are made here with numpy (`local-lsa-1`). With a key, Google's model makes a second
  set. Vectors that were bought are kept for every passage whose text stays the same.
- **Not found is an answer.** Each result says which share of the question it contains. Below 35% the search reports
  that the manuals do not seem to speak of this.

## The conversation

```bash
curl -N localhost:8765/api/v1/chat/stream -H 'Content-Type: application/json' -d '{"question": "What does error J1 mean?"}'
```

The answer arrives as server-sent events, each with one JSON object:

| Event | What it holds |
|---|---|
| `plan` | How the question was read: its kind, sources, lanes, codes and parts, and the `chat_id` to go on with. |
| `notice` | Something to know first: no live readings, no language model, "I cannot do that". The code `not_shown` says why something that was asked for is not on the screen. |
| `evidence` | The numbered pieces that were found, each with its page or its query. |
| `statement` | One checked statement with its kind, its evidence and its citations. |
| `action` | Something the game may show: `name`, `arguments`, `label` and `asked`. With `asked` the question itself ordered it and it is shown at once, before the first statement. Otherwise it is a button. |
| `follow_up` | A question that could come next. |
| `done` | Who answered, how long it took, and how many statements did not pass the checks. |

A question may also carry `chat_id`, `context` (the game's filtered snapshot of the machine) and `session_id` (the session
the game sends its telemetry under). With a `session_id` only the readings of that game count as the present. Without one it
is the game that started last, which is wrong as soon as two run at once.

Every statement says what it is: `documented` (a manual, with its page), `simulated` (recorded or measured in the
simulation), `inferred` (a conclusion), `unavailable` (asked for, but nowhere to be found) or `question` (asked back).

**What may be shown.** Ten actions exist, in `orchestrator/actions.py`. None of them touches a machine, and the game checks
each one again.

| Action | Arguments | Example |
|---|---|---|
| `highlight_component` | `component_id`, `lane_id` | "Highlight the sweep motor on lane 2" |
| `highlight_sensor` | `sensor_id`, `lane_id` | "Can you show me where the affected sensor is?" |
| `show_component_information` | `component_id`, `lane_id` | "Info card for the shark solenoid" |
| `open_lane_dashboard` | `lane_id` | "Open the telemetry panel of lane 2" |
| `show_fault_history` | `lane_id` | "Show me the past stops of lane 3" |
| `show_sensor_timeline` | `sensor_id`, `lane_id` | "When did switch G open and close? Show me." |
| `show_cycle_timeline` | `lane_id` | "Show me the last cycle of lane 1" |
| `show_diagnostic_overlay` | `lane_id` | "Highlight the possible causes" |
| `open_manual_reference` | `document_id`, `page` | "Show me the relevant manual section" |
| `clear_highlights` | | "Remove the marks" |

`lane_id` may be left out beside a part. `wish.py` reads by rules what a message wants to see, and the application fills in
part, lane and page. Where the rules find nothing, the language model may name the thing from a closed list (`wanted.py`).
`docs/adr/0012-how-a-question-puts-something-on-the-screen.md` explains when it is shown at once and when it is a button.

**Which model writes.** Claude when `ANTHROPIC_API_KEY` is set, `claude-opus-5-6` unless `BOWLINGSIM_CLAUDE_MODEL` names
another. Gemini when only `GEMINI_API_KEY` is set. `BOWLINGSIM_PROVIDER` overrules both. A model that
[Ollama](https://ollama.com) serves on this computer is off unless `BOWLINGSIM_LOCAL_MODEL` names one, and is used only
without a key. Without any of them, the matching records and pages are shown as they are. The older
`POST /assistant/query` is answered by Gemini or by the project's own rules, never by Claude or a local model.

**What it may read.** Only the evidence of the question, and a list of what stands on which page of the manuals. Before it
answers it may name more that it wants to see: pages, searches, the 13 fixed queries, live readings. The names are looked up in
closed lists, so it cannot send a query of its own. `docs/adr/0010-how-the-assistant-answers.md` explains the checks and
`docs/adr/0014-claude-answers-or-looks-things-up.md` the looking up.

**What it passes over.** A statement that does not hold up is dropped and never reworded by the service. Claude and Gemini may write
one of the first ones once more. If the question asks for something
that the evidence holds and the answer lacks, such as the causes of a code or the other lanes of a comparison,
`left_out.py` adds the lines of the source itself. They pass the same checks.

**When something is missing.** The answer says so in a `notice` and goes on with the rest:

| Away | Notice | What happens |
|---|---|---|
| The language model | `no_model`, `model_failed`, `model_stopped` | The matching records and pages are shown themselves. After a failed connection Claude or Gemini is left alone for 15 seconds, so that the next questions do not wait for it again |
| The database | `history`, `manuals` | The present state of the lanes still answers |
| The manuals | `no_manuals` | A code is explained from the project's own checked list. An order to open a page is answered in words. The page route answers 404 with the header `X-Missing: manual` |
| The game | `live`, `stale` | Everything but the present, which is marked as old |

## Measuring

Every program works on this computer, in a database of its own that it deletes afterwards.

| Command | What it measures |
|---|---|
| `.venv/bin/python -m backend.evaluation.answers --set benchmark --model <model> --out run.json` | The benchmark: 120 questions of ten kinds and 50 requests to show something. Search, queries, citations and shown things are measured apart from the answers |
| `… answers --read run.json`, then `--score run.json --verdicts verdicts.json` | Prints the answers for a reader, and counts the reader's verdicts |
| `.venv/bin/python -m backend.evaluation.draw --model <model> --seed 7 --out drawn.json` | Draws a new benchmark: dice choose the subjects and the keys, a model words them. `--take` keeps the ones that a reader finds valid |
| `.venv/bin/python -m backend.evaluation.history --each 40`, `--prove` | Every query against the same numbers worked out without SQL, and whether 13 spoiled queries are noticed |
| `.venv/bin/python -m backend.evaluation.retrieval` | The search alone |
| `.venv/bin/python -m backend.evaluation.service_times` | Response times of a running service |

A set of questions measures once. After somebody has read its answers and improved the assistant, it is development data.
`benchmark.json`, `benchmark2.json` and `benchmark3.json` were asked on 2026-12-24. Draw a new one with another seed for the next measurement.

## Environment

`setup_env` creates `.env` in the repo root, fills in what is empty and never changes a value that is already there.
Without the database, copy `backend/.env.example` there instead. The file is gitignored, and you must never commit a key.

| Variable | Default | Meaning |
|---|---|---|
| `ANTHROPIC_API_KEY` | unset | Anthropic key. With it, Claude writes the answers. |
| `BOWLINGSIM_CLAUDE_MODEL` | `claude-opus-5-6` | The Claude model that answers. This is configuration, so check it against Anthropic's current model list. |
| `BOWLINGSIM_CLAUDE_EFFORT` | `low` | How long Claude thinks before it writes an answer: `low`, `medium` or `high`. |
| `BOWLINGSIM_CLAUDE_BASE_URL` | `https://api.anthropic.com` | Where the Anthropic key is sent. Another program's `ANTHROPIC_BASE_URL` is not read. |
| `GEMINI_API_KEY` | unset | Google Gemini key. |
| `BOWLINGSIM_PROVIDER` | `claude` if its key is set, else `gemini` if its key is set, else `offline` | Which provider answers. |
| `BOWLINGSIM_GEMINI_MODEL` | `gemini-3.8-flash` | The Gemini model that answers. This is configuration, so check it against Google's current model list. |
| `BOWLINGSIM_EMBEDDING_MODEL` | `gemini-embedding-2` | The model that turns passages and questions into vectors when Gemini answers. |
| `BOWLINGSIM_GEMINI_BASE_URL` | unset | Another address for the Gemini API, such as a proxy. |
| `BOWLINGSIM_PROVIDER_TIMEOUT_S` | `8.0` | After this many seconds without a word from Gemini, the offline provider or the records answer instead. |
| `BOWLINGSIM_LOCAL_MODEL` | unset | A model that Ollama serves on this computer. The conversation uses it only when no key is set. |
| `BOWLINGSIM_LOCAL_MODEL_URL` | `http://127.0.0.1:11434` | Where Ollama listens. In Docker the default is `http://host.docker.internal:11434`. |
| `BOWLINGSIM_INDEX_PATH` | `data/documentation/gs_chunks.sqlite` | Chunk index. It holds manual text and is gitignored. |
| `BOWLINGSIM_DATA_DIR` | `data/` | Shared data directory. |
| `BOWLINGSIM_DATABASE_URL` | unset | PostgreSQL as the owner. Unset means no database. |
| `BOWLINGSIM_READER_PASSWORD` | unset | Password of the read-only role that answers questions. |
| `BOWLINGSIM_DB_PORT` | `5434` | Port of the database container on this computer. |
| `BOWLINGSIM_RETENTION_DAYS` | `90` | How long finished sessions are kept. |
| `BOWLINGSIM_API_TOKEN` | unset | Needed as a bearer token for adding documents and on every request from another computer. |
| `BOWLINGSIM_REQUESTS_PER_MINUTE` | `1200` | Requests per caller. |
| `BOWLINGSIM_CHATS_PER_MINUTE` | `30` | Questions to the assistant per caller. |
| `BOWLINGSIM_REQUEST_TIMEOUT_S` | `30` | After this many seconds a request ends with 504. |
| `BOWLINGSIM_TRUSTED_NETWORKS` | unset | Networks treated like this computer. `docker-compose.yml` sets it to the network of the containers. |
| `BOWLINGSIM_PORT`, `BOWLINGSIM_SUBNET` | `8765`, `172.29.87.0/24` | Docker only: the port on this computer and the network of the containers. |
| `TZ` | this computer's | Docker only: the time zone in which "today" is meant. |

## API

Interactive documentation is at `http://127.0.0.1:8765/docs`, and the schema is at `/openapi.json`.

| Route | What it answers |
|---|---|
| `GET /health` | State of the service, the provider, the database, the library of manuals and the telemetry. |
| `GET /api/v1/lanes`, `/lanes/{id}/status` | What the machines show now, and how old that is. |
| `GET /api/v1/lanes/{id}/sensors` | Every contact of one lane with its last change. |
| `GET /api/v1/lanes/{id}/faults` | Stops with a code, newest first. Filters: `code`, `open_only`, `session_id`, `limit`. |
| `GET /api/v1/lanes/{id}/maintenance` | Repair steps and restart tests. Filters: `component_id`, `session_id`, `limit`. |
| `POST /api/v1/telemetry` | Takes a batch from the game. |
| `GET /api/v1/documents` | The registered manuals and how much is stored from each. |
| `GET /api/v1/documents/search?q=` | Passages that answer a question. Filters: `limit`, `document_id`, `component_id`, `code`, `kind`, `machine`. |
| `GET /api/v1/documents/{id}/pages/{page}` | Everything stored from one printed page, and the pages before and after it. |
| `POST /api/v1/documents/ingest`, `GET` for its progress | Reads registered manuals in the background. Needs the token when one is set. |
| `POST /api/v1/chat/stream` | Answers a question while it is written, as server-sent events. |
| `POST /api/v1/chat` | The same answer in one piece, within 20 seconds. |
| `GET /api/v1/chat/{id}`, `DELETE` | An earlier conversation, or its deletion. Deleting answers 503 while a stored copy is left. |

[docs/API.md](../docs/API.md) describes every parameter and field. `.venv/bin/python -m backend.api.reference` writes it, and a test
fails when it is out of date.

- `GET /health` returns `{status, provider, model?, index: {chunks, pdf_text_pages, skipped_pages}, documents}`.
- `POST /assistant/query` takes `{"question": str (1-2000 chars), "context": <snapshot>}`, where the context is the
  `AssistanceFilter` snapshot described in docs/adr/0004. It returns
  `{message, citations: [{doc_id, page, section, pdf_page?}], commands: [...], provider}`. A bad or leaky request
  gets HTTP 422.
- `GET /fault_facts/{code}` returns the code's facts grouped by source tag
  (`{code, title, manual, field_experience, inferred, generic, gameplay_assumption, unspecified_in_manual}`).
  Each fact has `{fact_id, text, source_tag, label, source, cause_ids, variant_ids, conflict?}`. A manual fact
  whose page is not located has `source.page` `"TODO(UNVERIFIED)"` and a note. General knowledge only: no game
  state, no hidden fault. 404 for an unknown code; empty lists for a code with no facts (J1, J2).

## The AI boundary (docs/adr/0002-ai-boundary.md)

1. **Hidden data never arrives.** Godot filters the snapshot first. The request models reject any extra key, such
   as `actual_fault`, and reject a `revealed_fault` outside beginner level with reveal on. They also reject
   permissions that don't match the level: expert has everything off and no suspects; intermediate has no auto
   camera, no reveal, and step guidance only after a confirmed cause; beginner has highlight, auto camera and
   step guidance on.
2. **Retrieval comes first and is scoped.** Chunks come from the verified registry and from
   `docs/VERIFICATION_LOG.md`. PDF page text is used only for pages with a clean text layer: pages 6-8 to 6-21 are
   scrambled, so they are skipped and recorded. Page 6-5 (Table 6-1) extracts one column at a time and loses
   the code-to-description pairing, so it is skipped too; on page 6-6 the reversed lines of the rotated Table
   6-2 are dropped. A log step or paragraph that cites several pages is split so each chunk cites the page its
   sentences come from (for example `sop:display` and `sop:display:6-12`). Cause chunks are retrieved only for causes that are suspected,
   confirmed or revealed, and repair-step chunks only with `step_guidance` and an allowed procedure. This holds
   for every code, because the display can be blank after a controller reset while the fault is still active.
   The provider therefore can't even cite a cause the level hides; for other causes it can point to the manual
   page instead. Component chunks give only the manual's name and pages, never a mounting location. A few slots
   are reserved for full-text matches of the question itself. *(gameplay_assumption)*
3. **Citations are enforced.** The provider returns `{statements: [{text, chunk_ids}], commands}`. A statement
   with no IDs, or with IDs that weren't retrieved, becomes "not supported by available documentation."
   Response citations come only from chunks that were actually cited. Statements about the player's own game
   state cite the `context:snapshot` pseudo-chunk, which never becomes a document citation. Only the
   deterministic offline templates may cite the snapshot alone. A language model must also cite a document
   chunk, so it cannot pass off an invented claim as game state. A language model's statements also pass
   content guards, because the SOP chunks are retrieved for every question: a code or component the statement
   names must be covered by a cited chunk; "the repair is complete" or "the fault is fixed" is allowed only when
   `verification_status` is `passed`; and "the root cause is" only for the confirmed or revealed cause, citing
   its cause chunk. At most 6 statements of at most 600 characters are read. *(gameplay_assumption)*

   **Source-tagged facts (EL, EJ, BA; docs/adr/0005).** For the codes in play and the codes the question
   names, the facts in `data/documentation/fault_facts.json` are added as `fact:<code>:<id>` and
   `unspecified:<code>:<field>` chunks, each tagged manual, field experience, inferred, generic or simulator
   assumption. Facts about specific causes follow the same cause scoping as cause chunks. Only a located page
   of the local GS manual becomes a response citation. A statement citing any other fact must say what it is
   ("field experience", "inferred", "generic", "simulat...", "unspecified in manual"), and "the manual says" is
   rejected on a field-experience or inferred fact.
4. **Commands come from a closed set and are validated one by one.** Unknown types, malformed commands and
   unknown component IDs, step IDs or document pages are dropped and logged. Permissions gate the rest:
   - `suspected` highlights need `highlight_suspects`, and their IDs must belong to the suspected, confirmed or
     revealed causes;
   - `repair_step` highlights and `show_repair_step` need `step_guidance` and an allowed procedure;
   - `selected` outlines without `highlight_suspects` are limited to the camera target and inspected parts;
   - a highlight lists at most 12 distinct components;
   - `focus_camera`, `show_info` and `demonstrate_normal_operation` need `auto_camera` (beginner), or a
     component the player named in the question, the camera target, an inspected part, or the displayed
     code's own switch. *(gameplay_assumption)*

   No role can mark a part red, since only Godot's diagnostic engine confirms faults. Godot validates every
   command again.
5. **Fallback.** A timeout, an SDK or network error, malformed JSON, a payload of the wrong shape, or any error
   while checking the answer makes the deterministic `OfflineFallbackProvider` answer. `provider` always names whoever actually answered: `gemini`
   or `offline_fallback`.
6. **Never claim a repair.** The assistant reports Godot's `verification_status` and never says a repair worked.
   A machine that is running with a blank display has no open case: the assistant offers no repair steps and
   never tells the player to stop it.
