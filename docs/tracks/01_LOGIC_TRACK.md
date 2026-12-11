# Track 1 — Logic (simulation rules, data, AI backend)

Read `CLAUDE.md`, `docs/SPEC.md`, and every Track 0 contract file first. Use plan mode and wait for my approval.
Stay inside your folders (see CLAUDE.md ownership table). If a contract must change, stop and ask.

This track builds everything that is **rules, not visuals**: pure GDScript simulation core (no scenes, no nodes, no physics), the data files, and the Python AI backend. All of it must be testable headless without any models.

## Part A — Documentation & data (SPEC §2, §7, §8, §17)
1. Extract the manual's text with page numbers (script in `backend/retrieval/`) into SQLite chunks (title, version, page, section, model, codes, component IDs).
2. `docs/VERIFICATION_LOG.md`: verify every code in the brief (P0, 01–10, 50–59, 60–67, 70–76, 90–95, J1, J2, EL, EJ, BA). Record found or not, page, diagnostic-only or not, documented causes, and any codes the brief missed. Codes are strings (`"01"`).
3. `data/error_codes/`: one entry per **verified** code with every field from SPEC §7, all cited. Unverified codes go into the log only.
4. `data/probabilities/default.json`: the SPEC §8 table, labeled as gameplay values, plus per-mode multipliers.
5. `data/repair_procedures/`: start with **one** verified code that has clear documented causes. Fill in the full procedure for each cause.

## Part B — Simulation core in GDScript (`godot/scripts/core/`, `RefCounted` classes only)
1. `Scoring`: full 10-frame rules, including every 10th-frame case.
2. `MachineStateMachine`: deterministic, driven by the events in `docs/EVENTS.md`, cites the pages behind each state and transition.
3. `ComponentState` model: the per-component fields from SPEC §6. Changes go through methods that emit signals.
4. `FaultEngine`: the SPEC §8 algorithm exactly (eligible set → clamp → Σp ≤ 1 check, error if exceeded → `p_none` → one seeded draw, at most one fault per event). It picks a cause and changes component states. Forced code/cause and seed are supported. Random and customer-caused faults use this same engine.
5. `DiagnosticEngine`: **derives** the displayed code from component and sensor states. It tracks displayed_code, actual_fault, suspected/confirmed causes, inspections, repair progress, and verification as separate fields.
6. `SafetyState` and `RepairValidator`: data-driven procedures, safety gating, block reasons, and "a controller reset only clears the display."
7. `AssistanceFilter`: builds the AI context snapshot and removes hidden fault data according to the assistance level.

## Part C — AI backend (`backend/`, SPEC §12–§18)
1. FastAPI: `GET /health`, `POST /assistant/query`.
2. Providers: abstract `generate()`, `GeminiProvider` (`google-genai` SDK, model name in config, `GEMINI_API_KEY` env var), and a deterministic `OfflineFallbackProvider`.
3. Retrieval over the SQLite chunks. Uncited technical claims are replaced with "not supported by available documentation."
4. Pydantic response and command validation: closed command set, unknown IDs dropped and logged, no red highlight without engine confirmation.
5. Timeouts, outages, and malformed output all fall back to the offline provider, and the response says which provider answered.

## Tests (required)
- GUT headless for `tests/core/`: scoring, state transitions, probability math, seed reproducibility, eligibility, diagnostic-only restriction, multiple causes, repair validation, safety gating, wrong repairs, reset-doesn't-fix, scenario replay from `(seed, event_log)`.
- Python `unittest`: schemas, retrieval, citation enforcement, command validation, hidden-info filtering, provider failure → fallback.

## Done when
All tests pass. One error code works end to end **in logic only**: generate → diagnose → repair → verify → recover. Report changes, test results, unverified items, and the next step.
