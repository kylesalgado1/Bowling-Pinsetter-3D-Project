# Track 0 — Shared Contract (run FIRST, before any other track)

Read `docs/SPEC.md` (the full Brunswick simulator spec) fully. This track creates the agreements that the Blender, Logic, and Godot tracks all depend on. **Build no gameplay, models, or backend features here.**

Use plan mode. Inspect the repo, propose a plan, and wait for my approval.

## Hard rules (these apply to every track; copy them into CLAUDE.md)
- Never invent Brunswick facts. Every fact cites `{doc_id, page, section}` or is marked `"gameplay_assumption"`. If a fact can't be found, mark it `TODO(UNVERIFIED)`.
- Godot is authoritative for machine state, diagnostics, and repair validation. The AI only explains and requests visualizations.
- No fakes: no faked animations or results, no "Fix Error" button, a controller reset never fixes a mechanical fault, no single-mesh pinsetter.
- The core game works offline. Secrets come from `.env` (gitignored). Statically typed GDScript, typed Python.
- Each track touches **only its own folders**. Changing a shared contract file requires stopping and asking me.

## Deliverables
1. **Documentation intake:** download the GS troubleshooting manual into `data/documentation/` (if you can't, ask me):
   https://brunswickbowling.nyc3.cdn.digitaloceanspaces.com/production/document-library/Service-Manuals/Pinsetters/GS/BB_Service_Service-Manuals_GS-Service-Manual-Troubleshooting_47-902739-000.pdf
   List the other official documents still needed. Don't invent their contents.
2. **Repo layout** from SPEC §22, plus `CLAUDE.md` (hard rules, track ownership table below, test commands).
3. **Component ID registry** `data/components/components.json`: format `<subsystem>.<component>[.<index>]`, lowercase, manual terminology. Each entry has id, display_name, subsystem, parent_id, movable (bool), doc_refs.
4. **JSON Schemas** in `data/schemas/`: component, error_code, root_cause, repair_procedure (ordered steps: precondition, tool, target component, interaction type, validation predicate), probability_config, machine_state, ai_response/commands (SPEC §18).
5. **Machine state list** `data/machine_states.json` plus `docs/MACHINE_STATES.md`: documented GS cycle states and transitions, with citations.
6. **Asset contract** `docs/ASSET_CONTRACT.md`: units (meters), axes (Godot is Y-up; Blender is Z-up, so the glTF exporter converts), the rule that object name = component ID plus a `component_id` custom property (→ glTF extras), pivot rules for moving parts, collision naming convention, file naming, export settings, and the expected path of each GLB under `assets/models/`.
7. **Signal/event contract** `docs/EVENTS.md`: the event names the logic layer emits and consumes (e.g. `ball_detected`, `pins_settled(standing_mask)`, `component_state_changed(id, field, value)`, `fault_raised(code)`), with payload types.
8. **Validation test:** Python `unittest` that checks every data file against its schema and that every component ID referenced anywhere exists in the registry.

## Track ownership
| Track | Owns | Must not touch |
|---|---|---|
| 0 Contract | `data/schemas/`, `data/components/`, `data/machine_states.json`, `docs/*CONTRACT*`, `docs/EVENTS.md`, `CLAUDE.md` | — |
| 1 Logic | `backend/`, `data/error_codes/`, `data/probabilities/`, `data/repair_procedures/`, `data/documentation/`, `godot/scripts/core/`, `godot/tests/core/` | scenes, assets |
| 2 Blender | `assets/`, `tools/blender/` | `godot/`, `backend/`, `data/` |
| 3 Godot | `godot/` except `scripts/core/` and `tests/core/` | `backend/`, `assets/blender/`, `data/` |

## Done when
Schemas and registry validate, tests pass, and you've reported changes, unverified items, and open questions.
