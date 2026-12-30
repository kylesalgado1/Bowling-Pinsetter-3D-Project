# Machine States (Track 0)

Data: `data/machine_states.json` (schema `data/schemas/machine_state.schema.json`). Source: GS Section 6, `GS-TS-47-902739-000`. Pages are printed labels.

Section 6 documents stops, invalid states and clearing. The normal phase order comes from the January 2018 Operations & Service Manual, section 4. The game models these phases within `running`. See the [cycle crosswalk](GS_NEXGEN_DIAGNOSTICS.md) and [native controller](NATIVE_CONTROLLER.md) for the modeled sequences, inferred behavior and limits.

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
| `powered_off` | stopped | GS-X: the Safety Power Controller's contactors are off (main power off, e-stop, interlock or photo sensor). No power to the Nexgen: display blank (`display_code` `""`) | GS-X OM p.15–16 |
| `power_failure` | stopped | GS-X: power restored after a loss; display `PF` (PwrFail) until STOP/RUN is toggled off then on | GS-X OM p.46 (Table 1), p.35; OSM 1-10 |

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
- `nexgen_power_needs_safety_controller` (GS-X, OM p.15–16): the controller powers `nexgen.assembly` only while `safety_controller.rear_door_interlock` and `safety_controller.masking_unit_interlock` are closed and `safety_controller.safety_photosensor` is open (beam clear), the main switch is on, the e-stop is out and the controller has been restarted.

## GS-X Safety Power Controller (added 2026-12-11, Kyle approved; docs/adr/0006)
The simulated machine is a GS-X Pinsetter with Advanced (CE) Guarding (Operation Manual 47-902005-GBR, `bb_om_47_902005_gbr`). The `safety_controller` block of `data/machine_states.json` lists its inputs, LEDs and restart sequences. One controller serves both pinsetters of a lane pair (`scope: lane_pair`); the core is `godot/scripts/core/safety_power_controller.gd`.

| Input | Trips the Nexgen power when | Event |
|---|---|---|
| `safety_controller.main_power_switch` | switched off (lockable off) | `main_power_switch_changed`, `main_power_lockout_changed` |
| `safety_controller.emergency_stop_button` | pressed | `emergency_stop_changed` |
| `safety_controller.rear_door_interlock` | a rear access door or the ball return door opens | `switch_changed` |
| `safety_controller.masking_unit_interlock` | the masking unit is lifted | `switch_changed` |
| `safety_controller.safety_photosensor` | the beam is interrupted (also lights the green LED) | `switch_changed` |

Restart (OM p.17): green LED on → `photosensor_restart_pressed` → yellow → `safety_restart_pressed` → red, power to the Nexgen. Only yellow on → `safety_restart_pressed`. Then PF on each lane until its STOP/RUN is toggled off then on (OM p.35, p.36 step 6, p.38 step 6). Neither the restart nor the PF toggle changes a root condition: an unrepaired cause is derived again after the restart.

The in-game player trips the front beam on Expert. Intermediate records the crossing during powered operation. Beginner allows free access. The simulated power controls still operate at all levels.

## Transitions
| From | To | Event | Guard | Source |
|---|---|---|---|---|
| `running` | `stopped_fault` | `fault_raised` | — | p.6-3 |
| `running` | `stopped_by_operator` | `stop_run_changed` / `mechanic_stop_switch_changed` | — | p.6-3 |
| `stopped_fault` | `clearing` | `stop_run_changed` / `mechanic_stop_switch_changed` | — | p.6-3 (step 1) |
| `stopped_fault` | `clearing` | `component_interacted` | A validated repair while safety steps are optional, with switch positions unchanged | `gameplay_assumption` |
| `stopped_fault` | `running` | `stop_run_changed` with `retry_j1` | SET or RESET on an open J1 with power ready, both switches at RUN, TS1 open and A and SM made | `gameplay_assumption` |
| `clearing` | `running` | `stop_run_changed` | A made **and** SM made (table up, sweep forward) | p.6-6 (steps 5–6) |
| `stopped_by_operator` | `running` | `stop_run_changed` | A made and SM made | p.6-6 |
| `clearing` | `invalid_N` | `stop_run_changed` | switch states match Table 6-2 row N | p.6-6 (step 6) |
| `invalid_N` | `clearing` | `switch_changed` | the mechanic returns the table (up) or sweep (forward) home | p.6-6 (step 6) |
| `machine_cycling_diagnostics` | `stopped_fault` | `fault_raised` | standing pin not detected, Enable 50 Err = Y | p.6-9 |
| `stopped_by_operator` ↔ `machine_cycling_diagnostics` | | `diagnostic_mode_changed` | — | **TODO(UNVERIFIED)**: the Nexgen section |
| `stopped_fault` | `stopped_fault` | `controller_reset` | — | `gameplay_assumption` (SPEC hard rule: a reset clears only the display) |
| every state except `powered_off` | `powered_off` | `nexgen_power_changed` (`on: false`) | — | GS-X OM p.16 (items 8, 11) |
| `powered_off` | `power_failure` | `nexgen_power_changed` (`on: true`) | — | OSM 1-10 (PF must be cleared before the machine turns on) |
| `power_failure` | `running` | `stop_run_changed` (RUN after STOP) | A made and SM made, as `restart` | GS-X OM p.35; "already at STOP counts as off" is a `gameplay_assumption` |
| running phases | | | | See OSM §4, Figs. 4-6, 4-7, 4-9, 4-11. The scene coordinates phases within running. |

## Timers the manual names
| Timer | Limit | Code | Source |
|---|---|---|---|
| Pin loading into a pin holder | 90 s | 01–10 | p.6-8 |
| Elevator switch EC pulse | 6 s | EJ | p.6-12 (also p.6-17, problem 14) |
| Pin count switch closed | 5 s | EL | Table 6-1, p.6-5 |
| Live table reverse on TS1 or TS2 | C closes or 1.5 s of commanded backing | J1 or J2 | pp. 2-13–2-14 |

Training uses a 40-second limit for both a missing load (01–10) and a missed diagnostic rack check (50–59). Manual uses the 90-second limit from p. 6-8 and evaluates an enabled detector miss at the sample, an inference from p. 6-9. See the [Nexgen gameplay rules](GS_NEXGEN_DIAGNOSTICS.md).

### Interrupted drive commands

Only a saved or suspended command may qualify its own away-from-home position for restart. Other home and safety contacts still apply. A latched stop requires a successful supply and torque check before a retry. Verification waits for the remaining return. The [motion guide](STROKE_FEEDBACK.md) gives the inferred 50 ms lift and 0.50 s standstill intervals separately from the documented timers.

## Other documented facts for the state machine
- A GS machine holds 22 pins (p.6-19).
- When the sweep is moved fully forward, the pinsetter will normally restart after an invalid state (p.6-12).
- The CPU does not detect some problems, such as ball accelerator problems and scoring errors (p.6-6). Simulate those as symptoms with no code.
- Nexgen mode is 10-pin for stand-alone pinsetters and Frmwrx with the Frameworx scorer. The "table delay" setting must be Y (p.6-14, p.6-17).
