# Milestone 6: the FastAPI service

Date: 2026-12-23. Machine: Apple M5 Pro, 48 GB, macOS. Python 3.15, FastAPI 0.167, PostgreSQL 18 with pgvector.

## What it does

One service stands between the game and everything that is slow or can fail: the database, the manuals and the language model. The game talks to it over HTTP from its own thread and keeps running when it is gone.

| Asked for in the brief | Where |
|---|---|
| Health | `GET /health`: database, manuals, telemetry and who writes the answers. Docker checks it every 10 seconds. |
| Lanes | `GET /api/v1/lanes`, `/lanes/{id}/status`, `/sensors`, `/faults`, `/maintenance` |
| Telemetry | `POST /api/v1/telemetry` |
| Conversation | `POST /api/v1/chat`, and `POST /api/v1/chat/stream`, which sends every checked statement as soon as it exists |
| Manuals | `POST /api/v1/documents/ingest`, `GET /api/v1/documents/search`, and one route that returns a printed page |
| Documentation | OpenAPI at `/openapi.json`, to read and try out at `/docs` |

**What protects it**

| Protection | How |
|---|---|
| Validation | Every body and parameter has a strict type. A field that nobody knows is refused, so a request cannot smuggle anything in. |
| Limits | 1,200 requests and 30 questions a minute for each caller, 4 answers at a time, 1 MB for a body. Then 429 or 503, with the time to wait. |
| Deadline | A request that has not begun to answer after 30 seconds ends with 504. |
| Who may call | This computer. Any other needs the token, and so does adding documents. A web page that points its own name at this computer is refused too. |
| Logs | One JSON line for each request with an id, the time it took and the status. Questions are never written down there. |

**Docker.** `docker compose --profile backend up -d` starts the database and the service. The image holds code only: the manuals are mounted read-only and the secrets come from `.env`. The service runs without root on a read-only disk, and both ports listen on this computer only.

## Performance

Measured in the container while the real game was sending telemetry, 60 requests for each route.

| Route | One caller: middle / slow end (95%) | Four callers at once |
|---|---|---|
| Lanes, status | 2 / 3 ms | 5 / 7 ms |
| Sensors, faults, maintenance | 2 to 3 / 5 ms | 5 to 9 / 13 ms |
| One page of a manual | 3 / 5 ms | 6 / 8 ms |
| Search in the manuals | 32 / 36 ms | 64 / 92 ms |
| Health | 4 / 5 ms | 11 / 14 ms |

| Tried for real | Result |
|---|---|
| First start on an empty disk | tables, 1,088 passages from four manuals and a healthy service about half a minute after the start |
| The game plays its test shift against the container | 422 of 422 entries arrived, none lost or refused, and the picture of all four lanes equals the game's own |
| The database container is stopped | the service stays healthy, live lanes answer in 2 ms, the past answers "not available" (503), and the chat says which sources are missing |
| It is started again | the past is back after 5.2 s, without a restart of the service |

## Completion report

1. **Implemented.** All routes of the brief, the protections above, the streaming conversation, and the Docker setup for the whole backend.
2. **Files.** New: `backend/api/v1.py`, `chat.py`, `library.py`, `guard.py`, `runtime.py`, `backend/Dockerfile`, `backend/.dockerignore`, `backend/evaluation/service_times.py`, `backend/tests/test_api_v1.py`, `test_chat.py`, `test_deployment.py`. Extended: `docker-compose.yml`, `backend/api/app.py`, `backend/db/setup_env.py` (time zone for the container), `backend/README.md`, `backend/.env.example`.
3. **Why this way.** The routes that were there before stay as they were, because the game's present assistant uses them. New ones live under `/api/v1`. The conversation streams checked statements and not single words, since a word that is already on the screen cannot be taken back.
4. **Performance.** The tables above. Before this milestone there were three routes and no container, so there is nothing to compare with.
5. **Tests.** All 420 backend and contract tests pass. The ones for this milestone cover every route, the limits, the deadline, foreign callers, oversized bodies, life without the database, streams that break off, and that the files for Docker never publish a port or put a manual or a key into the image. (The checklist said 441 for a while. That count had included old result files.)
6. **Physics preserved.** No file of the game was changed.
7. **Limits.** In the container the conversation was tried only without a language model, so it showed the matching records and pages themselves. Outside it was tried with a model on this computer. Gemini has never been called, because there is no key yet. The service speaks plain HTTP and is meant for one computer. For use across a network it needs TLS in front of it. On Windows the time zone has to be written into `.env` by hand.
8. **Unrelated issues.** In the shift above, lane 1 stopped with EJ (elevator jam) by itself in a normal cycle. It is the known fault of the simulation from the first report, where a cycle soon after a restart now and then ends that way. I left it alone.
9. **Next.** Milestones 8 and 9: how good the answers are.

To start everything:

```bash
.venv/bin/python -m backend.db.setup_env
```

```bash
docker compose --profile backend up -d
```

To measure the routes again:

```bash
.venv/bin/python -m backend.evaluation.service_times
```

The raw results are not part of the repository.
