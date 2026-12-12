# ADR 0004: Component value domains and the assistant context snapshot

- Status: accepted (Track 1, 2026-12-10)
- Implements: SPEC §6 (per-component state), §13, §18, §19
- Code:
  - Godot: `godot/scripts/core/component_store.gd`, `diagnostic_engine.gd`, `assistance_filter.gd`
  - Backend: `backend/schemas/models.py`
- Tests:
  - `godot/tests/core/test_assistance_filter.gd` and `test_context_fixture.gd`
  - `backend/tests/test_request_models.py` and `test_godot_snapshots.py`

These are Track 1 agreements that Track 3 builds against. Every value domain is a `gameplay_assumption`. They are fixed so that data, the core and the backend agree.

## Component field domains (SPEC §6)
The first value listed is the default.

| Field | Values |
|---|---|
| `position` | logical pose string (`""` unknown, e.g. `home`, `horizontal`, `up`, `down`, `forward`). The core never reads transforms |
| `rotation` | float degrees (0.0) |
| `operational_status` | `idle`, `running`, `stopped`, `failed` |
| `sensor_state` | `open`, `closed` for components of kind `switch` / `sensor`, `""` otherwise. Written **only** by `SensorModel` (ADR 0003) |
| `obstruction` | `none`, `pin`, `ball`, `tool`, `broken_part`, `foreign_object` |
| `mechanical_condition` | `ok`, `out_of_adjustment`, `worn`, `broken`, `binding`, `loose` |
| `electrical_condition` | `ok`, `shorted`, `open_circuit`, `blown`, `overloaded` |
| `connection_status` | `connected`, `disconnected`, `loose` |
| `fault_status` | `none`, `faulty`. Derived: `faulty` exactly when any root field is abnormal. It is never written directly |

Default switch readings:
- A closed (table home).
- SM closed (sweep forward).
- G open (sweep up, waiting for a ball).
- Every other switch open.

Safety flags:
- The flags are `mechanic_stop_switch_off` and `stop_run_at_stop`; either one stops the pinsetter (p.6-3 step 1).
- **Isolated** means a flag is set **and** the machine is not cycling in Machine Cycling diagnostics.

Tools:
- `ohmmeter` (continuity, p.6-7).
- `inspect` needs no tool. It reveals `position`, `obstruction`, `mechanical_condition` and `connection_status`.
- `measure` with the ohmmeter reveals `electrical_condition`.

## Context snapshot
`LaneSimulation.context_snapshot(level, reveal_toggle, scene_info)` returns the body's `context`. The request is `POST /assistant/query` with body `{"question", "context"}`. Both objects forbid extra keys, and every key below is always present.

```
{
  "lane_id": "lane_01",
  "assistance_level": "beginner" | "intermediate" | "expert",
  "machine_state": "<state_id from data/machine_states.json>",
  "displayed_code": "J1" | "",
  "trouble_light": bool,
  "sensor_readings": {"<switch component id>": "open" | "closed", ...},
  "safety": {"mechanic_stop_switch_off": bool, "stop_run_at_stop": bool, "main_power_off": bool,
             "main_power_locked_out": bool, "nexgen_power_off": bool, "isolated": bool},  # GS-X keys: ADR 0006
  "inspected_components": [{"component_id": "...", "observed": {"<field>": "<value>", ...}}],
  "suspected_causes": [{"code": "J1", "cause_id": "...", "component_ids": ["..."]}],
  "confirmed_root_cause": {"code": "J1", "cause_id": "...", "variant_id": null} | null,
  "completed_steps": [{"procedure_id": "...", "step_id": "..."}],
  "repair_progress": [{"procedure_id": "...", "completed": int, "total": int}],
  "verification_status": "none" | "pending" | "passed" | "failed",
  "player_location": "<snake_id or empty>",
  "camera_target": "<component id>" | null,
  "selected_tool": "<snake_id>" | null,
  "available_docs": ["GS-TS-47-902739-000"],
  "permissions": {"highlight_suspects": bool, "auto_camera": bool, "step_guidance": bool, "reveal_root_cause": bool},
  "revealed_fault": {"code": "...", "cause_id": "...", "variant_id": "..."} | null
}
```

- `inspected_components` lists only what the player inspected or measured, and only the fields that action reveals.
- `confirmed_root_cause` is set only by the engine.
- `repair_progress` counts order groups: steps that share an `order` are alternatives (ADR 0001).
- `sensor_readings` is visible at every level, like the Nexgen SW DIAG mode (p.6-7).

## Permissions by level (SPEC §19)
Levels change only the assistance, never the simulation.

| Level | highlight_suspects | auto_camera | step_guidance | reveal_root_cause | suspected_causes |
|---|---|---|---|---|---|
| beginner | true | true | true | the player's reveal toggle | all open suspects |
| intermediate | true | false | true once a root cause is confirmed | false | all open suspects |
| expert | false | false | false | false | `[]` |

`revealed_fault` is non-null only at the beginner level with the reveal toggle on. No other field carries the actual fault, the chosen cause or variant, or the RNG draw. `variant_id` (added 2026-12-11, Kyle approved, ADR 0006) is the actual variant's id in `revealed_fault` only; in `confirmed_root_cause` it is always null, because observations confirm a cause, not a variant.

## Keeping both sides honest
`test_context_fixture.gd` writes the real snapshots, taken at every J1 repair stage for every level, to `backend/tests/fixtures/godot_context_snapshots.json`. It fails if Godot's output drifts from that file. `test_godot_snapshots.py` validates each of those snapshots with the backend's `AssistantQuery` and runs the offline assistant on it. To regenerate the fixture, see the header of `test_context_fixture.gd`.
