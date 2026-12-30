# ADR 0005: Watchdog timers, driven parts, the accelerator link and source-tagged facts (EL, EJ, BA)

- Status: accepted (Track 1, 2026-12-11)
- Implements: EL, EJ and BA as supported codes, with the facts Kyle supplied on 2026-12-11
- Code:
  - Godot core: `godot/scripts/core/controller_monitors.gd`, `accelerator_link.gd`, `lane_pair.gd`, `sensor_model.gd` (`DRIVE_RULES`), `diagnostic_engine.gd`, `lane_simulation.gd` (`advance_time`), `fault_effects.gd` (variant ids and notes)
  - Data: `data/error_codes/error_codes.json`, `data/repair_procedures/EL.json`, `EJ.json`, `BA.json`, `data/documentation/fault_facts.json`
  - Backend: `backend/diagnostics/fault_facts.py`, `backend/retrieval/fact_chunks.py`, `backend/assistant/citations.py`, `prompt.py`, `service.py`, `backend/providers/offline.py`, `backend/api/app.py` (`GET /fault_facts/{code}`)
- Tests:
  - Godot: `godot/tests/core/test_watchdog_timers.gd`, `test_el_ej_ba_end_to_end.gd`, `test_ba_lane_pair.gd`, `test_reset_does_not_fix.gd`, `test_data_integrity.gd`, `test_fault_eligibility.gd`
  - Backend: `backend/tests/test_fault_facts.py`

## Context
EL and EJ are timer codes: the controller raises them when something lasts too long (EL: pin count switch closed for 5.0 s; EJ: no EC pulse for 6.0 s while the distributor motor runs). BA has no switch at all: the controller sees an overload through the AS cable, and both pinsetters of the pair shut off. The predicate contract (`common.schema.json`) has no time operator, the component registry has no overload sensor, and Track 0 files cannot change in Track 1. The three-layer rule (ADR 0003) still holds: faults write root conditions only, readings are computed, the code is derived.

## Decisions

### 1. Time is injected, never read from a wall clock
- `LaneSimulation.advance_time(seconds)` / `advance_time_ms(ms)` is the only clock. It is integer milliseconds, logged in `event_log` as `{"event": "advance_time", "clock": true, "payload": {"ms": ms}}`, and replayed exactly.
- It is a facade method, not a new input event: `docs/EVENTS.md` (Track 0) has 18 input events and the tests pin them. A `timer_expired` event a scene sends is still accepted and never raises a code: the core owns its timers.
- An advance steps to each deadline, so a timer trips exactly at its limit and the machine stops before the rest of the time passes. One long advance and many short ones give the same state (tested).

### 2. Watchdogs: `ControllerMonitors`
| Monitor | Code | Kind | Armed while | Reset by | Trips at | Source |
|---|---|---|---|---|---|---|
| `pin_count_closed_5s` | EL | held | the CPU runs the pinsetter **and** EL's `sensor_conditions` hold (pin count switch closed) | the switch opening, or the machine stopping | 5000 ms | Table 6-1 p.6-5; p.6-12; Kyle |
| `elevator_pulse_6s` | EJ | pulse | the CPU runs the pinsetter **and** EJ's `sensor_conditions` hold (distributor motor energized: `running` or `failed`) | an accepted `elevator_pulsed` event, or the machine stopping | 6000 ms | p.6-12; Kyle |

- A pulse is accepted only while `elevator.assembly` `operational_status` is `running` (a jammed elevator cannot pulse EC). Ignored pulses are counted.
- `DiagnosticEngine.derive_code` skips a monitored code unless its monitor has tripped. So the registry `sensor_conditions` are the reading the watchdog watches, not the code by themselves.
- After a failed verification the case stays open: the timer code comes back when its timer runs out again ("runs for six seconds and then shuts off", p.6-17 problem 14).

### 3. Driven parts: `SensorModel.DRIVE_RULES` (layer 2)
`operational_status` of three driven parts is computed from the CPU outputs and the root conditions, written by `SensorModel.recompute()`:
- `distributor.motor`: `stopped` when the CPU does not run the pinsetter; `running` when electrical and mechanical are `ok`; else `failed`.
- `elevator.assembly`: `running` when the distributor motor runs, the motor belt and transport drive are `ok`, and the elevator and shovels are free and `ok`; else `failed` (or `stopped`).
- `ball_accelerator.motor`: `failed` while the pair's overload latch is set; `stopped` when no lane runs; else `running`.

`operational_status` is not a root field (ADR 0004), so this does not break ADR 0003. Electrical `overloaded` is never written by layer 2.

### 4. BA: a boolean overload latch shared by the pair (`AcceleratorLink`, `LanePair`)
**Simulator update, 2026-12-13.** The rules below describe a shared trip.
A jam at a known lane entrance can now report BA on just that lane. The
link retains the affected side through ball removal and the five-second
STOP interval. Both lanes still use the same return. Common channel
trips, AS cable faults and earlier logs without a side retain the pair
behavior. This distinction is a gameplay choice.

For a jam in Beginner or Intermediate, a recorded `retry_ba` start key
rearms the thermal check. It preserves any balls or pins still in the
return. A clear channel passes verification. A continuing blockage keeps
verification pending and can trip again after four seconds under power.
Starting the second lane leaves a running stall timer alone. The timed
reset below still applies to Expert, AS faults and unmarked replay inputs.

- Kyle (manual; located 2026-12-11 in the OSM p.2-26, see ADR 0006): the accelerator motor runs whenever either pinsetter operates; the controller monitors an overload via the AS cable; both pinsetters shut off. No timing and no physical sensor: a boolean flag.
- `AcceleratorLink` has one slot per lane. Each lane pushes (running, STOP/RUN at STOP, accelerator cause condition). The latch sets when the motor is energized (some lane runs) and a cause condition is present (`LANE_FAULT`: the accelerator obstructed, or the AS cable not connected or not electrically ok).
- Kyle (field_experience) clear: both lanes off, wait 5 seconds, both on. The latch clears only after **every** slot has STOP/RUN at STOP continuously for 5000 ms (`OFF_CLEAR_MS`); turning any lane on resets the count. If the cause is still there when a lane runs again, the latch sets again: the wait alone never fixes it, and neither does a controller reset.
- "Off" is STOP/RUN at STOP (Figure 6-1, LEFT/RIGHT LANE controls). The mechanic's stop switch alone does not count: `gameplay_assumption`.
- `LanePair` builds two `LaneSimulation`s on one two-slot link, owns the clock (a paired lane refuses its own `advance_time`), and resettles a lane whose view of the link changed. A solo `LaneSimulation` has a one-slot link, so BA works without a pair.
- Each lane keeps its own `ComponentStore`. The accelerator's root conditions are in the lane where the fault was raised (`LanePair.accelerator_owner()`); repairs of `ball_accelerator.*` go to that lane: `gameplay_assumption`.

### 5. Root causes and variants
Every p.6-12 cause of EL, EJ and BA has a variant in `FaultEffects`, with a unique `variant_id` and a note (`source_tag`, optional `location`, optional `visual`). `force_variant` / `inject_variant` take the id. Kyle's example ids are kept: EJ `pin_at_top_bracket`, `pin_at_bottom`, `flipped_shovel`. EL `cpu` is modelled as a CPU PCB that reads the switch closed (`gameplay_assumption`).

### 6. Source tags live in a Track 1 file
The schemas allow only a citation, `"gameplay_assumption"` or `"TODO(UNVERIFIED)"` as provenance, and root causes cannot carry extra fields. So source tags (`manual`, `field_experience`, `inferred`, `generic`, `gameplay_assumption`) and the `unspecified` entries live in `data/documentation/fault_facts.json`, which no contract schema covers. Registry entries keep schema-valid provenance and point to it. Kyle's GS-X manual facts were `manual` with page `"TODO(UNVERIFIED)"` and the note "supplied by Kyle 2026-12-11; page not yet located". Superseded 2026-12-11 (ADR 0006): every one of them now cites its page (OSM 47-902735-000 or GS-X OM 47-902005-GBR), and the contract gained a `source_tag` / `tagged_source` provenance.

The backend turns each fact into a query-time chunk. Only located manual pages become response citations. Every other fact supports a statement but never passes as a document page. The citation guard requires the statement to say what the fact is ("field experience", "inferred", "generic", "simulat...", "unspecified in manual") and rejects "the manual says" on field-experience or inferred facts. Facts about specific causes are filtered by the assistance policy, like cause chunks.

## Consequences
- Seeded draws shift: EL and EJ come before J1 in data order (J1's window is now [0.006, 0.011), J2's [0.011, 0.014), BA's [0.014, 0.015)).
- A scene must call `advance_time` and send `elevator_pulsed` while the elevator turns, or EJ fires 6 s into every run. Track 3 owns that.
- Unmodelled clear-flow steps (lockout, rear elevator guard, safety controller, PF code) are listed in `fault_facts.json` with the contract change each needs. Modelled 2026-12-11 by ADR 0006.
