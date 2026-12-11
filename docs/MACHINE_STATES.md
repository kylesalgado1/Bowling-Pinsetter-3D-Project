# Machine States (Track 0)

Data: `data/machine_states.json` (schema `data/schemas/machine_state.schema.json`). Source: GS Section 6, `GS-TS-47-902739-000`. Pages are printed labels.

**Scope warning:** Section 6 is a troubleshooting section. It documents stops, invalid states, switch meanings, two interlocks and the clearing procedure. It does **not** describe the normal operating cycle: the order of sweep, table, tong and distributor motions after a ball. Those phases are listed below, but their order and the transitions between them are **TODO(UNVERIFIED)** until the operating-cycle documentation arrives (see "Documents still needed" in `docs/VERIFICATION_LOG.md`). Track 1 must not invent them.

## States
| State | Kind | Identified by | Source |
|---|---|---|---|
| `running` | operating | STOP/RUN at RUN, pinsetter cycling | p.6-3 |
| `waiting_for_ball` | operating (phase of running) | G open: sweep up, "waiting for a ball" | p.6-10, Table 6-2 |
| `ready_to_sweep` | operating (phase) | G closed: sweep down, guarding "ready to sweep" | p.6-11, Table 6-2 |
| `table_lowered` | operating (phase) | B and D made: table lowered to detect or set pins | p.6-10, p.6-11 |
| `table_home` | operating (phase) | A made: table fully raised home | p.6-10, Table 6-2 |
| `stopped_fault` | stopped | CPU stop, flashing red trouble light on the elevator assembly, code usually displayed | p.6-3 |
| `stopped_by_operator` | stopped | STOP/RUN at STOP, or rear mechanic's stop switch off | p.6-3 |
| `clearing` | clearing | The mechanic is working through the clearing procedure | p.6-3 to 6-6 |
| `machine_cycling_diagnostics` | diagnostic | Diagnostic cycling; codes 50–59 only with "Enable 50 Err" = Y | p.6-9 |
| `invalid_0` … `invalid_5` | invalid | The switch states in Table 6-2; displayed as 90–95 | p.6-6, p.6-12 |

## Invalid states (Table 6-2, p.6-6)
| State | Code | ST switch | A switch (table) | G switch (sweep) | SM switch |
|---|---|---|---|---|---|
| `invalid_0` | 90 | closed | closed (home) | open (up) | open (not forward) |
| `invalid_1` | 91 | closed | open (not home) | open (up) | open |
| `invalid_2` | 92 | closed | open (not home) | closed (down) | open |
| `invalid_3` | 93 | open | closed (home) | open (up) | open |
| `invalid_4` | 94 | open | open (not home) | open (up) | open |
| `invalid_5` | 95 | open | open (not home) | closed (down) | open |

The ST column is the spotting tong **switch** state. Section 6 does not say which tong position each switch state means.

## Interlocks (p.6-12, codes 90–95 causes 2 and 3)
- `table_motor_needs_sm`: the table motor runs only while switch SM is made (sweep forward).
- `sweep_motor_needs_a`: the sweep motor runs only while switch A is made (table up).

## Transitions
| From | To | Event | Guard | Source |
|---|---|---|---|---|
| `running` | `stopped_fault` | `fault_raised` | — | p.6-3 |
| `running` | `stopped_by_operator` | `stop_run_changed` / `mechanic_stop_switch_changed` | — | p.6-3 |
| `stopped_fault` | `clearing` | `stop_run_changed` / `mechanic_stop_switch_changed` | — | p.6-3 (step 1) |
| `clearing` | `running` | `stop_run_changed` | A made **and** SM made (table up, sweep forward) | p.6-6 (steps 5–6) |
| `stopped_by_operator` | `running` | `stop_run_changed` | A made and SM made | p.6-6 |
| `clearing` | `invalid_N` | `stop_run_changed` | switch states match Table 6-2 row N | p.6-6 (step 6) |
| `invalid_N` | `clearing` | `switch_changed` | the mechanic returns the table (up) or sweep (forward) home | p.6-6 (step 6) |
| `machine_cycling_diagnostics` | `stopped_fault` | `fault_raised` | standing pin not detected, Enable 50 Err = Y | p.6-9 |
| `stopped_by_operator` ↔ `machine_cycling_diagnostics` | | `diagnostic_mode_changed` | — | **TODO(UNVERIFIED)**: the Nexgen section |
| `stopped_fault` | `stopped_fault` | `controller_reset` | — | `gameplay_assumption` (SPEC hard rule: a reset clears only the display) |
| running phases, in any order | | | | **TODO(UNVERIFIED)**: the operating-cycle documentation |

## Timers the manual names
| Timer | Limit | Code | Source |
|---|---|---|---|
| Pin loading into a pin holder | 90 s | 01–10 | p.6-8 |
| Elevator switch EC pulse | 6 s | EJ | p.6-12 (also p.6-17, problem 14) |
| Pin count switch closed | 5 s | EL | Table 6-1, p.6-5 |

## Other documented facts for the state machine
- A GS machine holds 22 pins (p.6-19).
- When the sweep is moved fully forward, the pinsetter will normally restart after an invalid state (p.6-12).
- The CPU does not detect some problems, such as ball accelerator problems and scoring errors (p.6-6). Simulate those as symptoms with no code.
- Nexgen mode is 10-pin for stand-alone pinsetters and Frmwrx with the Frameworx scorer. The "table delay" setting must be Y (p.6-14, p.6-17).
