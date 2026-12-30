# ADR 0006: The GS-X Safety Power Controller, PF, and the located GS-X facts

- Status: accepted (Track 1, 2026-12-11)
- Approval: Kyle, 2026-12-11: use the GS-X manuals; make the listed Track 0 contract edits; simulate the machine as a GS-X with its Safety Power Controller; a 1.1 m reach is fine.
- Sources: GS-X Pinsetter with Advanced (CE) Guarding Operation Manual 47-902005-GBR (`bb_om_47_902005_gbr`), p.8, 12, 15-17, 28, 35-40, 46, 52; Operations & Service Manual 47-902735-000 (`bb_osm_47_902735_000`), 1-10, 2-5, 2-15, 2-24, 2-26, 5-26, 5-27, 7-5; parts catalog 47-902712-000, 4N, 28J, 36N, 56N. Every citation is listed in `docs/VERIFICATION_LOG.md` ("GS-X manuals, 2026-12-11").
- Code:
  - Godot core: `godot/scripts/core/safety_power_controller.gd` (new), `lane_simulation.gd`, `lane_pair.gd`, `safety_state.gd`, `machine_state_machine.gd`, `diagnostic_engine.gd`, `accelerator_link.gd` (`power_lost`), `repair_validator.gd`, `assistance_filter.gd`, `component_store.gd`, `fault_effects.gd`, `sensor_model.gd`
  - Data: `data/machine_states.json`, `data/components/components.json`, `data/error_codes/error_codes.json`, `data/repair_procedures/EJ.json`, `EL.json`, `J2.json`, `data/documentation/fault_facts.json`, the schemas in `data/schemas/`
  - Backend: `backend/schemas/models.py` (safety flags, `FaultRef.variant_id`, PF), `backend/diagnostics/registry.py` (OM page labels)
- Tests: `godot/tests/core/test_safety_power_controller.gd` (new), `test_state_machine.gd`, `test_el_ej_ba_end_to_end.gd`, `test_events_contract.gd`; `tests/contract/test_contracts.py`; `backend/tests/test_request_models.py`, `test_fault_facts.py`

## Context
ADR 0005 modelled EL, EJ and BA from facts Kyle supplied, some with "page not yet located". The GS-X manuals are now on hand. Kyle's EJ clear flow (lock out, remove the rear elevator guard, restart the safety controller, clear PF) needs parts the contract did not have.

## Decision

### 1. One Safety Power Controller per lane pair
`SafetyPowerController` is a plain object shared like `AcceleratorLink`: a solo `LaneSimulation` owns a one-slot controller, and `LanePair` shares a two-slot one. It holds no lane reference. Each lane pushes its readings of `safety_controller.rear_door_interlock`, `safety_controller.masking_unit_interlock` (closed = door closed / masking unit down, OM p.8) and `safety_controller.safety_photosensor` (closed = beam interrupted, `gameplay_assumption` on the polarity). Operator inputs are events: `main_power_switch_changed`, `main_power_lockout_changed`, `safety_restart_pressed`, `photosensor_restart_pressed`, `emergency_stop_changed`.

The contactors (red LED) drop out when the main switch is off, the e-stop is pressed, an interlock in either lane is open or the beam is interrupted (OM p.15-16). The restart follows p.17: green LED → photosensor restart → yellow → restart → red. A press the LEDs do not allow does nothing (`last_refusal`; `gameplay_assumption`). The lockout needs the switch off and blocks turning it on (`gameplay_assumption`, from p.35 / p.38 step 1).

### 2. Power is an edge the lane takes during settle
After `SensorModel.recompute`, each lane pushes its readings, mirrors the controller into `SafetyState` (`main_power_off`, `main_power_locked_out`, `nexgen_power_off`) and, when the contactors changed, takes `nexgen_power_changed`:
- off: every state goes to `powered_off`; the display is blank, the CPU's latched stop reason is lost, the BA latch is lost (`AcceleratorLink.power_lost`, `inferred` from OM p.40), and the trouble light goes off (`gameplay_assumption`). The case (code, progress, verification) is kept.
- on: `powered_off` → `power_failure`, display "PF" (OM p.46).
In a pair the partner lane settles through the version check (`needs_accelerator_sync` now also compares the controller version). The edge is not logged; it is replayed from the logged operator events.

### 3. PF is a display value, never a code
`power_failure` has `display_code` "PF" in `data/machine_states.json`; `powered_off` has "". `DiagnosticEngine.refresh` shows it and derives nothing in those states. PF is not in `error_codes.json`, is never a case and never a `FaultRef`. STOP/RUN off then on clears it (OM p.35, p.36 step 6, p.38 step 6): from `power_failure` a RUN is the restart (`clear_power_failure`, with the A-and-SM restart guard) only when the switch was at STOP. A switch already at STOP when the power came back counts as the "off" (`gameplay_assumption`), so the p.38 order (STOP at step 1, RUN at step 6) clears it.

### 4. The power cycle never fixes
The restart after PF is the same `_restart_attempt` as the GS-TS restart: it verifies the open case, and an unrepaired cause is derived again: J1 at once, BA when the accelerator is energized again, EL and EJ after their watchdog. Tested for each code. Since 2026-12-25 (Kyle) a pin left in the accelerator without a ball against it raises no BA: the pair runs and the repair stays pending.

### 5. Isolation and prerequisites
`SafetyState.is_isolated()` is (a stop switch, or `nexgen_power_off`) and not cycling in diagnostics: OM p.36 step 1 says the Nexgen power is disconnected when the masking unit is lifted. The backend checks the same rule. `ej_shovel_wedged` and `ej_pin_caught` require STOP **and** `main_power_locked_out` (OM p.38 step 1), with the rear elevator guard removed first and reinstalled last (p.38 steps 2 and 4; verification needs the guard connected). Every other procedure (J1, J2, EL, the other EJ causes, BA) keeps the GS-TS p.6-3 prerequisite (either stop switch). The `safety_controller` subsystem is outside the machine, like `nexgen`.

### 6. Contract additions
Listed in `docs/VERIFICATION_LOG.md`: source tags (`field_experience`, `inferred`, `generic`) as a provenance object, component aliases, root-cause variants, `display_code`, the `safety_controller` block, the new components, the OM as a known document, `FaultRef.variant_id`, the EVENTS.md Clock section. Not added: a BA overload sensor (no manual names one; OSM 2-26 says the Nexgen monitors the overload through the AS cable) and a predicate time operator (timers stay in `ControllerMonitors`).

## Consequences
- 23 input events and 12 output events (EVENTS.md). Track 3 must send the interlock and photo sensor readings through `switch_changed`, the controller buttons as the new events, and show the three LEDs (`safety_controller_changed`), the blank display and PF.
- Appending EL variant `pins_hold_solenoid_linkage` moved some seeded draws; the context fixture was regenerated.
- Not modelled: "Enable PF Err" = N (OM p.23), the IL code (OM p.46), the photosensor muting of the masking unit, and the three-phase supply.
