# ADR 0001: Fault selection algorithm

- Status: accepted (Track 1, 2026-12-10)
- Implements: SPEC §8, §9, §10
- Code: `godot/scripts/core/fault_engine.gd`, `fault_effects.gd`; data: `data/probabilities/default.json`, `data/error_codes/error_codes.json`
- Tests: `godot/tests/core/test_fault_probability.gd`, `test_fault_eligibility.gd`, `test_seed_reproducibility.gd`, `test_multiple_causes.gd`

## Context
SPEC §8 asks for rare, configurable, reproducible faults that never come from per-frame polling. The probabilities are gameplay values, not Brunswick failure rates. Track 0 measured the brief's table at about 4.2% per event if every code were eligible at once.

## Decision
The engine evaluates only on machine events. Today those are `ball_detected`, `pins_settled` and `motion_completed`. That choice is a `gameplay_assumption`, because the GS operating cycle is not documented in the available PDF. For each event:

1. **Eligible set.** A code is eligible when all of these hold:
   - Its `eligible_states` contain the current machine state.
   - It is not a diagnostic-only code (50–59) used outside Machine Cycling diagnostics with "Enable 50 Err" = Y (p.6-9).
   - It does not clash with an active fault: it is not already active and shares no effect component with one (`gameplay_assumption`).
   - It is fully modelled: every documented cause has a fault-effect entry and the code has `sensor_conditions`. The engine therefore never raises a code that the diagnostic engine cannot derive.
   - Its `generation_conditions`, if any, all hold.
2. **Probabilities.** `p_i = clamp(base_p_i × mode_multiplier × training_multiplier_i, 0, 1)`. The config is validated: base values must be in [0, 1], multipliers ≥ 0, and an unknown mode is an error.
3. **Sum check.** If `Σp_i > 1` the engine returns an error and consumes no random number. It never normalises silently.
4. **Draw.** `p_none = 1 − Σp_i`. One draw `u = randi() / 2^32` is taken from the lane's seeded `RandomNumberGenerator`. `randf()` is not used because Godot documents it as inclusive of 1.0. The code is chosen by walking the cumulative distribution in data order. At most one new fault is chosen per event.
5. **Cause and variant.** A documented cause is then picked uniformly with the same RNG. If the cause names alternatives ("a pin, broken part or tool"; "the switch or its wiring"), a variant is picked as well. The same code can therefore need different repairs.
   - **Alternative repair steps.** `root_cause.schema.json` allows one `repair_procedure_id` per cause, so a cause whose variants need different repairs keeps one procedure whose alternative steps share an `order`. Today that is only `j1_ts1_short` (`replace_ts1_switch` and `repair_ts1_wiring`, both order 1, from p.6-12 J1 item 3: "the switch or its wiring"). The convention: steps that share an order are alternatives, and one validated step completes that order group. `RepairValidator` unlocks the next order and counts progress by order group. `OfflineFallbackProvider` stops offering the other alternative. Verification still checks both components, so replacing the wrong part does not pass. The convention gives the shared `order` field a meaning. **Kyle confirmed it on 2026-12-10**, so no schema change is needed: it is part of the contract for every repair-procedure file.

Developer overrides (`LaneSimulation.force_fault`, which uses `FaultEngine.force_next`) and customer incidents (`LaneSimulation.inject_incident`) go through the same eligibility and apply path (SPEC §9). Both are written to `event_log`, so replay reproduces them. Outgoing signals are queued until an event has fully settled, and a call made from a listener is processed after the current event, so listeners always see a consistent machine and replay order matches.

Applying a fault changes only **root conditions** (obstruction, mechanical, electrical or connection) on the cause's components. The sensor model turns those into switch readings, and the diagnostic engine derives the displayed code from the readings (ADR 0003).

## Consequences
- Seeds make every scenario reproducible from `(seed, event_log)`; `LaneSimulation.replay` rebuilds it.
- Today only J1 is fully modelled, so J1 is the only code that can fire. Each further code needs a fault-effect entry, sensor rules, a repair procedure file and an end-to-end test before it counts as supported (CLAUDE.md).
- `free_bowling` uses multiplier 0 (faults off). The other modes use 1.0; Mechanic Training relies on forced codes.
