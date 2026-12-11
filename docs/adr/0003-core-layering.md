# ADR 0003: Logic core layering (faults → sensors → diagnostics)

- Status: accepted (Track 1, 2026-12-10)
- Implements: SPEC §6, §10, §12 and the "no fakes" hard rule
- Code: `godot/scripts/core/` (`RefCounted` classes only, with no scenes, nodes or physics)

## Decision
The core has three layers, and each one writes only to its own layer.

| Layer | Writes | Written by |
|---|---|---|
| Root conditions: `obstruction`, `mechanical_condition`, `electrical_condition`, `connection_status` (and `fault_status`, which is derived) | `ComponentStore.set_field` | `FaultEngine.apply` (a documented cause) and `RepairValidator` (a validated physical interaction) |
| Switch readings (`sensor_state`) | `ComponentStore.set_sensor_reading` | `SensorModel.recompute` only, from mechanism rules, the switch's and its wiring's own condition, and the actuation the scene last reported |
| Displayed code | `DiagnosticEngine` | Derived from readings. Nothing ever sets a code directly |

`set_field` refuses `sensor_state` and `fault_status`. A cause or a repair step therefore cannot flip a switch reading. Doing so would be a "Fix Error" button in disguise.

The cause-to-root-condition table (`fault_effects.gd`) and the mechanism rules (`sensor_model.gd`) live in GDScript, with a page citation on every row. Only the core reads them. The Track 0 contract has no field for them (`root_cause.schema.json` forbids extra keys), and the contract stays untouched.

## Proposal for Track 0 (not applied)
Add an optional `effects` array to `root_cause.schema.json`: a list of variants, each a list of `{component_id, field, value}`. Also add optional per-switch `actuated_when` predicates to the `switch` entries in `machine_state.schema.json`. Both tables could then move into `data/`, and the contract tests would cover their component IDs. Until that happens, `godot/tests/core/test_data_integrity.gd` checks them against the registry.

## State machine
`MachineStateMachine` is driven by the transitions in `data/machine_states.json`, and each transition keeps its citation. Several `stop_run_changed` transitions share a trigger, so the payload resolves them:
- `run:false` stops the machine.
- `run:true` attempts a restart. The restart needs A and SM made (the Track 0 contract guard, `gameplay_assumption`; see below) and the rear stop switch on (p.6-14, problem 3). If the restart is refused, the Table 6-2 row that matches gives `invalid_N`. If no row matches, the machine stays in `clearing`.

The running sub-phases are not linked, because the operating cycle is TODO(UNVERIFIED). A restart attempt doubles as the test cycle. If the fault is unresolved, the machine starts, the diagnostic engine derives the code again, and the CPU stops it (`cpu_stop`). This is also why a controller reset cannot fix anything.

### The A-and-SM restart guard is not a manual fact
The "A and SM made" requirement comes from the Track 0 guards on the `restart` and `restart_from_operator_stop` transitions in `data/machine_states.json`. Those guards cite p.6-6, but the manual does not state it, so Track 1 treats it as `gameplay_assumption` / TODO(UNVERIFIED):
- p.6-6 step 6 says to return the table (up) **or** the sweep (forward) to its home position.
- p.6-12 (90-95, item 1) says moving the sweep fully forward will normally let the pinsetter restart itself, and item 2 says the table motor needs SM made.
- Every Table 6-2 row has SM open, so with SM made no invalid state matches.

Read together, the manual implies that SM made alone is normally enough and that the table rises once the machine runs. Under the current guard, clearing with ST closed, A open, G open and SM closed, then RUN, leaves the machine in `clearing`. Track 1 cannot change the guard (it is a Track 0 contract file). **Decision (Kyle, 2026-12-10): keep the guard as it is**, A made and SM made. It stays a `gameplay_assumption`, attributed to the contract guard and not to a manual page. If clearing leaves A open with SM made, the player must also return the table up before RUN. The 90-95 `verification_conditions` (A and SM closed) are kept only as the home state after the test cycle; see the note on those codes in `data/error_codes/error_codes.json` and the Track 1 section of `docs/VERIFICATION_LOG.md`.
