# BowlingSim2027: Brunswick GS-Series simulator

The full spec is `docs/SPEC.md`. The track plans are in `docs/tracks/` (`00_SHARED_CONTRACT.md`, `01_LOGIC_TRACK.md`, `02_BLENDER_TRACK.md`, `03_GODOT_TRACK.md`). Track 0, the shared contract, is done. Run Tracks 1–3 one at a time, each in plan mode, and wait for approval.

## Hard rules (every track)

- **Never invent Brunswick facts.** Every fact cites `{doc_id, page, section}` or is marked `"gameplay_assumption"`. If a fact can't be found, mark it `TODO(UNVERIFIED)`. Error definitions, causes, components, locations, cycles and repair procedures come only from official documents in `data/documentation/`.
- **Godot is authoritative** for machine state, component state, sensors, safety, diagnostics, repair validation and progression. The AI only explains and requests visualizations, using the closed command set in `data/schemas/ai_response.schema.json`.
- **No fakes:** no faked animations or results, no "Fix Error" button, a controller reset never fixes a mechanical fault, no geometry that only looks right from one angle, no single-mesh pinsetter.
- **The core game works offline**, with no AI provider. Secrets come from `.env` (gitignored). `GEMINI_API_KEY` is never hardcoded or committed.
- **Statically typed GDScript and typed Python.** No placeholders unless scaffolding is requested, and no unnecessary dependencies.
- **Each track touches only its own folders.** Changing a shared contract file (the Track 0 row below) requires stopping and asking Kyle.
- **No error code counts as "supported"** until its generate → diagnose → repair → verify → recover workflow passes automated tests.

## Git

Kyle's instruction (Track 0, 2026-12-10): do not commit or push unless Kyle asks. This overrides SPEC's "commit after each coherent, tested unit" until Kyle says otherwise. The repo has no remote. It sits inside the parent `KyleProjects` repo, so run git commands from this folder.

## Track ownership

| Track | Owns | Must not touch |
|---|---|---|
| 0 Contract | `data/schemas/`, `data/components/`, `data/machine_states.json`, `docs/*CONTRACT*`, `docs/EVENTS.md`, `docs/MACHINE_STATES.md`, `tests/contract/`, `CLAUDE.md` | — |
| 1 Logic | `backend/`, `data/error_codes/`, `data/probabilities/`, `data/repair_procedures/`, `data/documentation/`, `godot/scripts/core/`, `godot/tests/core/` | scenes, assets |
| 2 Blender | `assets/`, `tools/blender/` | `godot/`, `backend/`, `data/` |
| 3 Godot | `godot/` except `scripts/core/` and `tests/core/` | `backend/`, `assets/blender/`, `data/` |

Track 0 added `docs/MACHINE_STATES.md` and `tests/contract/` to its own row; the rest of the table is copied from `docs/tracks/00_SHARED_CONTRACT.md`.

One-time exception: on Kyle's instruction, Track 0 also edited `data/error_codes/error_codes.json`, `data/documentation/` (it downloaded the manual) and `docs/VERIFICATION_LOG.md`. Track 1 owns those again from now on.

## Contract conventions

- **Component IDs:** `<subsystem>.<component>[.<index>]`, lowercase, using the manual's terms. Regex: `^[a-z][a-z0-9_]*\.[a-z][a-z0-9_]*(\.[0-9]{2})?$`. A whole assembly is `<subsystem>.assembly`, and hierarchy lives in `parent_id`, not extra dots. Every ID used anywhere must exist in `data/components/components.json`.
- **Citations:** `{doc_id, page, section, pdf_page?}` (`data/schemas/common.schema.json#/$defs/citation`). `page` is the printed label as a string (`"6-8"`). In the GS manual (`GS-TS-47-902739-000`), printed page 6-N is PDF page N. Provenance is a citation or the literal `"gameplay_assumption"`. SPEC §18 shows an integer `page`; the shared citation replaces it.
- **Error codes** are strings (`"01"`, `"P0"`, `"BA"`). BA has no standard code (`standard_code: null`). Probabilities in `error_codes.json` are copied from SPEC §8 and are gameplay assumptions, not manual facts.
- **Godot node names cannot contain `.`.** Resolve components by `component_id` metadata, or by the sidecar `assets/models/<name>.components.json`, never by node path (`docs/ASSET_CONTRACT.md`).
- Verification evidence and the manual's Problem/Cause/Corrective Action table are in `docs/VERIFICATION_LOG.md`. Machine states and events are documented in `docs/MACHINE_STATES.md` and `docs/EVENTS.md`.

## Architecture (SPEC §22)

- `assets/`: Blender sources and exported GLBs. `tools/blender/`: Blender Python scripts for naming, export and validation.
- `godot/`: scenes and statically typed scripts. A `ComponentRegistry` autoload resolves components by ID. Prefer signals over polling, and keep autoloads minimal (registry, event bus, config).
- `backend/`: FastAPI + Pydantic v2 diagnostic and AI backend on localhost; Gemini via `google-genai`.
- `data/`: shared by Godot and the backend: schemas, error codes, components, probabilities, repair procedures, documentation.
- `docs/`: spec, tracks, ADRs, verification log, contracts.

## Setup and tests

```bash
python3 -m venv .venv && .venv/bin/pip install -r requirements-dev.txt
```

Official Brunswick PDFs are kept out of git (`data/documentation/*.pdf` is ignored; Kyle's decision, 2026-12-10). On a fresh clone, download the GS manual. Its URL and sha256 are in the `document` block of `data/error_codes/error_codes.json`:

```bash
curl -fL -o data/documentation/GS-TS-47-902739-000.pdf "https://brunswickbowling.nyc3.cdn.digitaloceanspaces.com/production/document-library/Service-Manuals/Pinsetters/GS/BB_Service_Service-Manuals_GS-Service-Manual-Troubleshooting_47-902739-000.pdf"
```

```bash
.venv/bin/python -m unittest discover -s tests/contract -t . -v
```

The contract tests validate every JSON file in `data/` against its schema (a new data file must be mapped to a schema in `tests/contract/test_contracts.py`), check every component ID referenced in data and contract docs, check error codes against Table 6-1, and check the manual's sha256. That last test is skipped if the PDF is absent. Later tracks add their own test commands here.

Track 1 (logic). Godot 4.7.2 and GUT 9.7.1 are pinned; install steps are in `docs/ENVIRONMENT.md`. The core runner builds a throwaway project outside the repo, so it never touches Track 3's `godot/project.godot`. It fails on any script that does not load:

```bash
.venv/bin/pip install -r backend/requirements.txt
```

```bash
godot/tests/core/run_tests.sh
```

```bash
.venv/bin/python -m unittest discover -s backend/tests -t . -v
```

Track 2 (Blender assets) needs Blender 5.3 on `PATH`. `build_all.sh` rebuilds, exports and validates every GLB and regenerates `assets/DIMENSIONS.md`; the tests cover the pipeline, every asset and a Godot round trip. Details are in `assets/README.md`:

```bash
tools/blender/build_all.sh
```

```bash
.venv/bin/python -m unittest discover -s tools/blender/tests -v
```

Track 3 (Godot game). The runner copies Track 2's GLBs, installs GUT, and starts the backend from the venv, so the assistant is tested with the backend on and off. Set `BOWLINGSIM_NO_BACKEND=1` to skip the backend-on tests; they are then reported as pending:

```bash
godot/tests/run_tests.sh
```

See [GS technical reference](docs/GS_SERIES_REFERENCE.md) and [controller crosswalk](docs/GS_NEXGEN_DIAGNOSTICS.md) for the 47 supported codes, the player repair workflow, source editions and approximations. The service scenarios are exercised by `godot/tests/game/test_nexgen_service.gd`. Historical decisions are in `docs/adr/`.
