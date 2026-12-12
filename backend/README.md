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

## Run

```bash
python3 -m venv .venv && .venv/bin/pip install -r requirements-dev.txt -r backend/requirements.txt
.venv/bin/python -m backend.retrieval.build_index            # optional; the API builds it on first use
.venv/bin/python -m uvicorn backend.api.app:app --port 8765
curl -s localhost:8765/health
```

`build_index` options: `--out PATH`, `--no-pdf` (verified data only), `--data-dir`, `--verification-log`.
The API rebuilds the index on first use if it is missing or its sources have changed.

Tests need no network, no API key and no PDF. With the PDF present they also cover PDF page filtering.

```bash
.venv/bin/python -m unittest discover -s backend/tests -t . -v
```

## Environment

Copy `backend/.env.example` to the repo root as `.env`. It is gitignored, and you must never commit a key.

| Variable | Default | Meaning |
|---|---|---|
| `GEMINI_API_KEY` | unset | Google Gemini key. Unset means fully offline. |
| `BOWLINGSIM_PROVIDER` | `gemini` if a key is set, else `offline` | Which provider answers. |
| `BOWLINGSIM_GEMINI_MODEL` | `gemini-2.5-flash` | Model name. This is configuration, so check it against Google's current model list. |
| `BOWLINGSIM_PROVIDER_TIMEOUT_S` | `8.0` | After this many seconds the offline provider answers instead. |
| `BOWLINGSIM_INDEX_PATH` | `data/documentation/gs_chunks.sqlite` | Chunk index. It holds manual text and is gitignored. |
| `BOWLINGSIM_DATA_DIR` | `data/` | Shared data directory. |

## API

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
