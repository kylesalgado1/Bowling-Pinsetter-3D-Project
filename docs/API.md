# API of the backend

<!-- Written by "python -m backend.api.reference". Do not edit it by hand. -->

Version 1.2.0. The service listens on `http://127.0.0.1:8765`. While it runs, `/docs` lets you try every route and
`/openapi.json` holds the same description for programs. [backend/README.md](../backend/README.md) explains how the parts work,
and [DEPLOYMENT.md](DEPLOYMENT.md) how to start them.

## For every route

| | |
|---|---|
| Who may call | Programs on this computer. Requests from another one need `Authorization: Bearer <BOWLINGSIM_API_TOKEN>`. Adding manuals needs the token from here too, once one is set |
| Size | At most 1,000,000 bytes, otherwise 413 |
| Pace | `BOWLINGSIM_REQUESTS_PER_MINUTE` for each caller (1200), and `BOWLINGSIM_CHATS_PER_MINUTE` for questions (30). Beyond that 429 with `Retry-After` |
| Time | A request ends with 504 after `BOWLINGSIM_REQUEST_TIMEOUT_S` (30 s). A stream that has begun is not cut |
| Request id | Every answer carries `X-Request-ID`, which is also in the log. A caller may send its own |
| Errors | `{"detail": …}` with 401, 404, 409, 413, 422, 429, 503 or 504. 503 means that something is away for the moment, such as the database, and carries `Retry-After` |

**No route changes a machine.** The game sends what it has recorded and asks questions. It never receives an order.

## Routes

### GET /api/v1/lanes

Every lane and what its machine shows.

Answers 200 with [LanesOut](#lanesout).

### GET /api/v1/lanes/{lane_id}/status

One lane's present state.

| Parameter | Type | Needed | |
|---|---|---|---|
| `lane_id` | integer (≥ 1, ≤ 4) | yes | In the path. Lane 1 to 4 |

Answers 200 with [LaneStatusOut](#lanestatusout).

### GET /api/v1/lanes/{lane_id}/sensors

Every contact of one lane.

| Parameter | Type | Needed | |
|---|---|---|---|
| `lane_id` | integer (≥ 1, ≤ 4) | yes | In the path. Lane 1 to 4 |
| `session_id` | uuid or nothing | no | Only this simulation session |

Answers 200 with [SensorsOut](#sensorsout).

### GET /api/v1/lanes/{lane_id}/faults

Stops with an error code, newest first.

| Parameter | Type | Needed | |
|---|---|---|---|
| `lane_id` | integer (≥ 1, ≤ 4) | yes | In the path. Lane 1 to 4 |
| `limit` | integer (≥ 1, ≤ 200) | `20` |  |
| `open_only` | boolean | `false` |  |
| `session_id` | uuid or nothing | no | Only this simulation session |
| `code` | string or nothing | no |  |

Answers 200 with [FaultsOut](#faultsout).

### GET /api/v1/lanes/{lane_id}/maintenance

Repair steps and restart tests, newest first.

| Parameter | Type | Needed | |
|---|---|---|---|
| `lane_id` | integer (≥ 1, ≤ 4) | yes | In the path. Lane 1 to 4 |
| `limit` | integer (≥ 1, ≤ 200) | `20` |  |
| `session_id` | uuid or nothing | no | Only this simulation session |
| `component_id` | string or nothing | no |  |

Answers 200 with [MaintenanceListOut](#maintenancelistout).

### POST /api/v1/telemetry

A batch of recorded entries from the game.

Takes [TelemetryBatch](#telemetrybatch).

Answers 200 with [TelemetryReceipt](#telemetryreceipt).

### GET /api/v1/documents

The registered manuals.

Answers 200 with [DocumentsOut](#documentsout).

### GET /api/v1/documents/search

Passages of the manuals that answer a question, best first.

| Parameter | Type | Needed | |
|---|---|---|---|
| `q` | string (at least 1, at most 1000) | yes | A question, a part, an error code or a part number |
| `limit` | integer (≥ 1, ≤ 20) | `5` |  |
| `machine` | `GS-X`, `all` | `"GS-X"` | Only passages for this machine |
| `document_id` | list of string or nothing | no |  |
| `component_id` | string or nothing | no | The part that is meant |
| `code` | string or nothing | no |  |
| `kind` | list of `text`, `figure`, `table`, `problem`, `error_code_table`, `parts` or nothing | no |  |

Answers 200 with [SearchOut](#searchout).

### GET /api/v1/documents/ingest

How the reading of the manuals is going.

Answers 200 with [IngestOut](#ingestout).

### POST /api/v1/documents/ingest

Reads registered manuals from data/documentation into the library.

Takes [IngestIn](#ingestin).

Answers 202 with [IngestOut](#ingestout).

### GET /api/v1/documents/{document_id}/pages/{page}

Everything that is stored from one printed page.

| Parameter | Type | Needed | |
|---|---|---|---|
| `document_id` | string | yes | In the path. |
| `page` | string | yes | In the path. |

Answers 200 with [PageOut](#pageout).

### POST /api/v1/chat/stream

Ask, and read the answer while it is written.

Takes [ChatRequest](#chatrequest).

The answer is a stream of server-sent events. Each has a name and one JSON object:

| Event | When | What it holds |
|---|---|---|
| `plan` | first | `chat_id`, `kind`, `sources`, `lanes`, `codes`, `parts`: how the question was read |
| `notice` | before the first statement | `code` and `text`: something to know first, such as no live readings, no manuals, no language model, or an order that the assistant does not carry out |
| `evidence` | before the first statement | `items`: the numbered pieces that were found, see `EvidenceOut` |
| `action` | orders first, offers last | `ActionOut`. With `asked` the question itself ordered it |
| `statement` | as soon as one is checked | `n` and the fields of `StatementOut` |
| `follow_up` | after the statements | `text`: a question that could come next |
| `done` | last | `chat_id`, `provider`, `model`, `ms`, `first_token_ms`, `first_ms`, `statements`, `refused`, `tokens` |
| `error` | instead of `done` | `text`: the answer broke off |

### POST /api/v1/chat

Ask, and get the whole answer at once.

Takes [ChatRequest](#chatrequest).

Answers 200 with [ChatAnswer](#chatanswer).

### GET /api/v1/chat/{chat_id}

A stored conversation, oldest message first.

| Parameter | Type | Needed | |
|---|---|---|---|
| `chat_id` | uuid | yes | In the path. |

Answers 200 with [ChatOut](#chatout).

### DELETE /api/v1/chat/{chat_id}

Forget a conversation.

| Parameter | Type | Needed | |
|---|---|---|---|
| `chat_id` | uuid | yes | In the path. |

Answers 204 without a body.

### GET /health

Health.

Answers 200 with [HealthResponse](#healthresponse).

## Routes of the first assistant

The game falls back to these. `docs/adr/0002-ai-boundary.md` and `data/schemas/ai_response.schema.json` describe them.

### POST /assistant/query

Assistant Query.

Takes [AssistantQuery](#assistantquery).

Answers 200 with [AssistantResponse](#assistantresponse).

### GET /fault_facts/{code}

Fault Facts.

Source-tagged facts for an error code (general knowledge only: no game state, no hidden
fault). 404 for a code the registry does not have; empty lists for a code with no facts.

| Parameter | Type | Needed | |
|---|---|---|---|
| `code` | string | yes | In the path. |

Answers 200 with [FaultFactsResponse](#faultfactsresponse).

## Objects

### LanesOut

| Field | Type | Always there | |
|---|---|---|---|
| `freshness` | [Freshness](#freshness) | yes |  |
| `lanes` | list of [LaneOut](#laneout) | yes |  |

### LaneStatusOut

| Field | Type | Always there | |
|---|---|---|---|
| `freshness` | [Freshness](#freshness) | yes |  |
| `lane` | [LaneOut](#laneout) | yes |  |

### SensorsOut

| Field | Type | Always there | |
|---|---|---|---|
| `freshness` | [Freshness](#freshness) | yes |  |
| `lane_id` | integer | yes |  |
| `sensors` | list of [SensorOut](#sensorout) | yes |  |

### FaultsOut

| Field | Type | Always there | |
|---|---|---|---|
| `lane_id` | integer | yes |  |
| `faults` | list of [FaultOut](#faultout) | yes |  |
| `more` | boolean | yes |  |

### MaintenanceListOut

| Field | Type | Always there | |
|---|---|---|---|
| `lane_id` | integer | yes |  |
| `records` | list of [MaintenanceOut](#maintenanceout) | yes |  |
| `more` | boolean | yes |  |

### TelemetryBatch

| Field | Type | Always there | |
|---|---|---|---|
| `session` | [Session](#session) | yes |  |
| `sent_at` | number (≥ 9.46685e+08, ≤ 4.10244e+09) | yes |  |
| `sim_ms` | integer (≥ 0, ≤ 9.0072e+15) | yes |  |
| `paused` | boolean | `false` |  |
| `rate` | number (≥ 0, ≤ 1000) | `1.0` |  |
| `dropped` | integer (≥ 0) | `0` |  |
| `lanes` | list of [LaneLive](#lanelive) | `[]` |  |
| `events` | list of object | `[]` |  |

### TelemetryReceipt

| Field | Type | Always there | |
|---|---|---|---|
| `accepted` | integer | yes |  |
| `rejected` | integer | yes |  |
| `storage` | `queued`, `memory` | yes |  |
| `reasons` | list of string | `[]` |  |

### DocumentsOut

| Field | Type | Always there | |
|---|---|---|---|
| `documents` | list of [DocumentOut](#documentout) | yes |  |

### SearchOut

| Field | Type | Always there | |
|---|---|---|---|
| `query` | string | yes | The question as it was understood, with slips of the keyboard corrected |
| `supported` | boolean | yes | False when the manuals do not seem to speak of this |
| `strength` | number | yes | The share of the question, rare words first, that the best passage contains |
| `vector_space` | string | yes | The embedding model that was used, empty when the search went by words only |
| `error_codes` | list of string | yes |  |
| `component_ids` | list of string | yes |  |
| `passages` | list of [FoundOut](#foundout) | yes |  |
| `elapsed_ms` | number | yes |  |

### IngestOut

| Field | Type | Always there | |
|---|---|---|---|
| `state` | `idle`, `running`, `done`, `failed` | yes |  |
| `started_at` | date-time or nothing | no |  |
| `finished_at` | date-time or nothing | no |  |
| `outcomes` | list of [IngestOutcome](#ingestoutcome) | `[]` |  |
| `problem` | string or nothing | no |  |

### IngestIn

| Field | Type | Always there | |
|---|---|---|---|
| `document_ids` | list of string or nothing | no | All registered manuals when left out |
| `force` | boolean | `false` | Read a manual again although nothing has changed |

### PageOut

| Field | Type | Always there | |
|---|---|---|---|
| `document_id` | string | yes |  |
| `page` | string | yes | The page number as printed, such as 6-13 |
| `pdf_page` | integer or nothing | yes |  |
| `title` | string | yes |  |
| `revision` | string | yes |  |
| `before` | string or nothing | yes | The nearest earlier page from which something is stored |
| `after` | string or nothing | yes | The nearest later page from which something is stored |
| `passages` | list of [PassageOut](#passageout) | yes |  |

### ChatRequest

| Field | Type | Always there | |
|---|---|---|---|
| `question` | string (at least 1, at most 2000) | yes |  |
| `chat_id` | uuid or nothing | no | The conversation to go on with. Leave it out to begin one. |
| `context` | [AssistantContext](#assistantcontext) or nothing | no | The game's snapshot of the machine the player is at, filtered for the assistance level |
| `session_id` | uuid or nothing | no | The session the game sends its telemetry under. Only its readings are the present then. Left out, it is the session that began last. |

### EvidenceOut

| Field | Type | Always there | |
|---|---|---|---|
| `id` | string | yes |  |
| `source` | `document`, `history`, `live`, `context`, `simulator`, `limits` | yes |  |
| `title` | string | yes |  |
| `place` | [CitationOut](#citationout) or nothing | no |  |
| `tool` | string or nothing | no | The database query behind a piece of history |
| `tag` | string or nothing | no | How a note of the simulator is founded: manual, field_experience, inferred, generic or gameplay_assumption |

### ActionOut

| Field | Type | Always there | |
|---|---|---|---|
| `name` | string | yes |  |
| `arguments` | object | yes |  |
| `label` | string | yes |  |
| `asked` | boolean | yes | The question itself asked for it |

### StatementOut

| Field | Type | Always there | |
|---|---|---|---|
| `n` | integer | yes |  |
| `kind` | `documented`, `simulated`, `inferred`, `unavailable`, `question` | yes |  |
| `text` | string | yes |  |
| `evidence` | list of string | yes |  |
| `citations` | list of [CitationOut](#citationout) | yes |  |

### ChatAnswer

| Field | Type | Always there | |
|---|---|---|---|
| `chat_id` | uuid | yes |  |
| `kind` | string | yes | How the question was read |
| `sources` | list of string | yes |  |
| `lanes` | list of integer | yes |  |
| `codes` | list of string | yes |  |
| `parts` | list of string | yes |  |
| `statements` | list of [StatementOut](#statementout) | yes |  |
| `evidence` | list of [EvidenceOut](#evidenceout) | yes |  |
| `actions` | list of [ActionOut](#actionout) | yes |  |
| `follow_ups` | list of string | yes |  |
| `notices` | list of [NoticeOut](#noticeout) | yes |  |
| `provider` | string | yes |  |
| `model` | string or nothing | yes |  |
| `ms` | number | yes |  |
| `first_token_ms` | number or nothing | yes | Until the first word of the model |
| `first_ms` | number or nothing | yes | Until the first statement that passed the checks |
| `refused` | integer | yes | Statements of the model that did not pass the checks |

### ChatOut

| Field | Type | Always there | |
|---|---|---|---|
| `chat_id` | uuid | yes |  |
| `messages` | list of [MessageOut](#messageout) | yes |  |

### HealthResponse

| Field | Type | Always there | |
|---|---|---|---|
| `status` | `ok`, `degraded` | yes |  |
| `provider` | string | yes |  |
| `model` | string or nothing | no |  |
| `index` | [IndexHealth](#indexhealth) | yes |  |
| `documents` | list of string (at least 1) | yes |  |
| `database` | [DatabaseHealth](#databasehealth) or nothing | no |  |
| `library` | [LibraryHealth](#libraryhealth) or nothing | no |  |
| `telemetry` | [TelemetryHealth](#telemetryhealth) or nothing | no |  |
| `chat` | [ChatHealth](#chathealth) or nothing | no |  |

### AssistantQuery

| Field | Type | Always there | |
|---|---|---|---|
| `question` | string (at least 1, at most 2000) | yes |  |
| `context` | [AssistantContext](#assistantcontext) | yes |  |

### AssistantResponse

| Field | Type | Always there | |
|---|---|---|---|
| `message` | string | yes |  |
| `citations` | list of [Citation](#citation) | yes |  |
| `commands` | list of any | yes |  |
| `provider` | string (at least 1) | yes |  |

### FaultFactsResponse

Every fact about a code, grouped by source tag, plus what the manual leaves unspecified.

| Field | Type | Always there | |
|---|---|---|---|
| `code` | string | yes |  |
| `title` | string | yes |  |
| `manual` | list of [FaultFactOut](#faultfactout) | yes |  |
| `field_experience` | list of [FaultFactOut](#faultfactout) | yes |  |
| `inferred` | list of [FaultFactOut](#faultfactout) | yes |  |
| `generic` | list of [FaultFactOut](#faultfactout) | yes |  |
| `gameplay_assumption` | list of [FaultFactOut](#faultfactout) | yes |  |
| `unspecified_in_manual` | list of string | yes |  |

### Freshness

Where the present state comes from and how old it is.

| Field | Type | Always there | |
|---|---|---|---|
| `source` | `live`, `history`, `none` | yes |  |
| `as_of` | date-time or nothing | no |  |
| `age_s` | number or nothing | no |  |
| `stale` | boolean | `true` |  |
| `session_id` | uuid or nothing | no |  |
| `sim_ms` | integer or nothing | no |  |
| `paused` | boolean or nothing | no |  |
| `rate` | number or nothing | no |  |

### LaneOut

| Field | Type | Always there | |
|---|---|---|---|
| `lane_id` | integer | yes |  |
| `name` | string | yes |  |
| `pair` | integer | yes | Lanes of a pair share one ball accelerator |
| `manufacturer` | string | yes |  |
| `model` | string | yes |  |
| `controller` | string | yes |  |
| `now` | [LaneLive](#lanelive) or nothing | no | What the machine shows, from live telemetry |
| `last_state` | string or nothing | no | The last recorded state when nothing live is known |

### SensorOut

| Field | Type | Always there | |
|---|---|---|---|
| `sensor_id` | string | yes |  |
| `short_name` | string | yes |  |
| `display_name` | string | yes |  |
| `detects` | string | yes |  |
| `document_id` | string or nothing | yes |  |
| `page` | string or nothing | yes |  |
| `closed` | boolean or nothing | yes | Null when no reading is known |
| `changes` | integer or nothing | no |  |
| `changed_at` | date-time or nothing | no |  |

### FaultOut

| Field | Type | Always there | |
|---|---|---|---|
| `session_id` | uuid | yes |  |
| `lane_id` | integer | yes |  |
| `code` | string | yes |  |
| `title` | string | yes |  |
| `sim_ms` | integer | yes |  |
| `recorded_at` | date-time | yes |  |
| `resolved_at` | date-time or nothing | yes |  |
| `resolved_sim_ms` | integer or nothing | yes |  |
| `document_id` | string | yes |  |
| `page` | string | yes |  |
| `section` | string | yes |  |
| `pdf_page` | integer or nothing | yes |  |

### MaintenanceOut

| Field | Type | Always there | |
|---|---|---|---|
| `session_id` | uuid | yes |  |
| `lane_id` | integer | yes |  |
| `kind` | string | yes |  |
| `code` | string or nothing | yes |  |
| `procedure_id` | string or nothing | yes |  |
| `step_id` | string or nothing | yes |  |
| `component_id` | string or nothing | yes |  |
| `display_name` | string or nothing | yes |  |
| `result` | string | yes |  |
| `sim_ms` | integer | yes |  |
| `recorded_at` | date-time | yes |  |

### Session

| Field | Type | Always there | |
|---|---|---|---|
| `id` | uuid | yes |  |
| `mode` | string (at most 80) | yes |  |
| `level` | string (at most 80) | yes |  |
| `seed` | integer | yes |  |
| `at` | number (≥ 9.46685e+08, ≤ 4.10244e+09) | yes |  |

### LaneLive

What one machine shows at the moment the batch leaves.

| Field | Type | Always there | |
|---|---|---|---|
| `lane` | integer (≥ 1, ≤ 99) | yes |  |
| `state` | string (at most 80) | yes |  |
| `status` | `operational`, `warning`, `maintenance`, `fault`, `diagnostic`, `offline` | yes |  |
| `display` | string (at most 16) | `""` |  |
| `isolated` | boolean | `false` |  |
| `case_open` | boolean | `false` |  |
| `case_code` | string (at most 16) | `""` |  |
| `verification` | string (at most 80) | `"none"` |  |
| `contacts` | object of boolean | `{}` |  |
| `drives` | object of boolean | `{}` |  |
| `cycles` | integer (≥ 0) | `0` |  |
| `mean_cycle_ms` | integer (≥ -1) | `-1` |  |
| `stops` | integer (≥ 0) | `0` |  |
| `availability` | number (≥ 0, ≤ 1) | `1.0` |  |

### DocumentOut

| Field | Type | Always there | |
|---|---|---|---|
| `document_id` | string | yes |  |
| `title` | string | yes |  |
| `part_number` | string | yes |  |
| `revision` | string | yes |  |
| `machine_model` | string | yes |  |
| `applies_to` | list of string | yes |  |
| `pages` | integer or nothing | yes |  |
| `url` | string or nothing | yes |  |
| `passages` | integer | yes |  |
| `read_at` | date-time or nothing | yes |  |
| `file_present` | boolean | yes |  |

### FoundOut

| Field | Type | Always there | |
|---|---|---|---|
| `document_id` | string | yes |  |
| `page` | string | yes | The page number as printed, such as 6-13 |
| `pdf_page` | integer or nothing | yes |  |
| `chunk_id` | string | yes |  |
| `title` | string | yes | The title of the manual |
| `part_number` | string | yes |  |
| `revision` | string | yes |  |
| `section` | string | yes |  |
| `heading` | string | yes |  |
| `machine_model` | string | yes | The machines this passage is for |
| `kind` | `text`, `figure`, `table`, `problem`, `error_code_table`, `parts` | yes |  |
| `source_kind` | string | yes | pdf_text, or checked_copy for a page that was copied by hand because its text cannot be read |
| `component_ids` | list of string | yes |  |
| `error_codes` | list of string | yes |  |
| `body` | string | yes |  |
| `score` | number | yes |  |
| `found_by` | object of integer | yes | The searches that found it, and its place in each |
| `also_in` | list of [PlaceOut](#placeout) | yes | Where other manuals have the same text or entry |

### IngestOutcome

| Field | Type | Always there | |
|---|---|---|---|
| `document_id` | string | yes |  |
| `state` | `stored`, `unchanged`, `missing`, `refused` | yes |  |
| `passages` | integer | yes |  |
| `detail` | string | yes |  |
| `seconds` | number | yes |  |

### PassageOut

| Field | Type | Always there | |
|---|---|---|---|
| `document_id` | string | yes |  |
| `page` | string | yes | The page number as printed, such as 6-13 |
| `pdf_page` | integer or nothing | yes |  |
| `chunk_id` | string | yes |  |
| `title` | string | yes | The title of the manual |
| `part_number` | string | yes |  |
| `revision` | string | yes |  |
| `section` | string | yes |  |
| `heading` | string | yes |  |
| `machine_model` | string | yes | The machines this passage is for |
| `kind` | `text`, `figure`, `table`, `problem`, `error_code_table`, `parts` | yes |  |
| `source_kind` | string | yes | pdf_text, or checked_copy for a page that was copied by hand because its text cannot be read |
| `component_ids` | list of string | yes |  |
| `error_codes` | list of string | yes |  |
| `body` | string | yes |  |

### CitationOut

| Field | Type | Always there | |
|---|---|---|---|
| `document_id` | string | yes |  |
| `title` | string | yes |  |
| `page` | string | yes |  |
| `pdf_page` | integer or nothing | yes |  |
| `section` | string | yes |  |

### NoticeOut

| Field | Type | Always there | |
|---|---|---|---|
| `code` | string | yes |  |
| `text` | string | yes |  |

### MessageOut

| Field | Type | Always there | |
|---|---|---|---|
| `role` | `user`, `assistant` | yes |  |
| `body` | string | yes |  |
| `citations` | list of object | yes |  |
| `actions` | list of object | yes |  |
| `evidence` | list of object | yes |  |
| `provider` | string or nothing | yes |  |
| `latency_ms` | integer or nothing | yes |  |
| `created_at` | date-time | yes |  |

### IndexHealth

| Field | Type | Always there | |
|---|---|---|---|
| `chunks` | integer | yes |  |
| `pdf_text_pages` | list of string | yes |  |
| `partial_pages` | list of string | yes |  |
| `skipped_pages` | list of string | yes |  |

### DatabaseHealth

Absent from /health when no database is configured.

| Field | Type | Always there | |
|---|---|---|---|
| `up` | boolean | yes |  |
| `problem` | string or nothing | no |  |

### LibraryHealth

The manuals that can be searched. Absent from /health while the database is away.

| Field | Type | Always there | |
|---|---|---|---|
| `manuals` | integer | yes |  |
| `passages` | integer | yes |  |
| `vector_space` | string | yes |  |

### TelemetryHealth

Absent from /health until the first batch arrives.

| Field | Type | Always there | |
|---|---|---|---|
| `age_s` | number | yes |  |
| `stale` | boolean | yes |  |
| `queued` | integer | yes |  |
| `written` | integer | yes |  |
| `dropped` | integer | yes |  |
| `refused` | integer | yes |  |
| `last_write_ms` | number | yes |  |

### ChatHealth

Who writes the answers of /api/v1/chat: claude, gemini, local, or records when no language model is connected.

| Field | Type | Always there | |
|---|---|---|---|
| `provider` | string | yes |  |
| `model` | string or nothing | no |  |

### Citation

| Field | Type | Always there | |
|---|---|---|---|
| `doc_id` | string (at least 1) | yes |  |
| `page` | string | yes |  |
| `section` | string (at least 1) | yes |  |
| `pdf_page` | integer (≥ 1) or nothing | no |  |

### FocusCameraCommand

| Field | Type | Always there | |
|---|---|---|---|
| `type` | `focus_camera` | yes |  |
| `component_id` | string | yes |  |

### HighlightCommand

| Field | Type | Always there | |
|---|---|---|---|
| `type` | `highlight` | yes |  |
| `component_ids` | list of string | yes |  |
| `role` | `suspected`, `repair_step`, `selected` | yes |  |

### ShowInfoCommand

| Field | Type | Always there | |
|---|---|---|---|
| `type` | `show_info` | yes |  |
| `component_id` | string | yes |  |

### ShowRepairStepCommand

| Field | Type | Always there | |
|---|---|---|---|
| `type` | `show_repair_step` | yes |  |
| `step_id` | string | yes |  |

### DemonstrateNormalOperationCommand

| Field | Type | Always there | |
|---|---|---|---|
| `type` | `demonstrate_normal_operation` | yes |  |
| `component_id` | string | yes |  |

### ShowDocReferenceCommand

| Field | Type | Always there | |
|---|---|---|---|
| `type` | `show_doc_reference` | yes |  |
| `doc_id` | string (at least 1) | yes |  |
| `page` | string | yes |  |

### ClearHighlightsCommand

| Field | Type | Always there | |
|---|---|---|---|
| `type` | `clear_highlights` | yes |  |

### FaultFactOut

| Field | Type | Always there | |
|---|---|---|---|
| `fact_id` | string | yes |  |
| `kind` | `fact`, `clear` | yes |  |
| `text` | string | yes |  |
| `source_tag` | `manual`, `field_experience`, `inferred`, `generic`, `gameplay_assumption` | yes |  |
| `label` | string | yes |  |
| `source` | [FaultFactSource](#faultfactsource) | yes |  |
| `cause_ids` | list of string | yes |  |
| `variant_ids` | list of string | yes |  |
| `conflict` | string or nothing | no |  |

### PlaceOut

| Field | Type | Always there | |
|---|---|---|---|
| `document_id` | string | yes |  |
| `page` | string | yes | The page number as printed, such as 6-13 |
| `pdf_page` | integer or nothing | yes |  |

### FaultFactSource

| Field | Type | Always there | |
|---|---|---|---|
| `doc_id` | string or nothing | no |  |
| `page` | string or nothing | no |  |
| `section` | string or nothing | no |  |
| `pdf_page` | integer or nothing | no |  |
| `note` | string or nothing | no |  |

### AssistantContext

The game's own snapshot of the machine, filtered for the level. `docs/adr/0004-context-snapshot-and-value-domains.md` describes it.
