# Signal / Event Contract (Track 0)

Events the logic core (`godot/scripts/core/`, Track 1) consumes and emits. Godot scenes (Track 3) emit the physics, sensor and operator events and listen to the core's output events through the `EventBus` autoload. The core never reads per-frame physics: it only reacts to these events (SPEC §6), and faults are only evaluated on them (SPEC §8).

Payload types are GDScript types. A `component_id` is a `StringName` that must exist in `data/components/components.json`. An error `code` is a `String` such as `"01"` and never a number. A `standing_mask` is an `int` where bit `i` (0–9) set means pin `i + 1` is standing.

The test in `tests/contract/` reads the tables below, so keep one event per row with its name in backticks in the first column.

## Physics → core (bowling)
| Event | Payload | Emitted by | Meaning |
|---|---|---|---|
| `ball_released` | `ball_id: StringName, weight_lb: float` | bowling scene | The bowler let go of the ball. |
| `foul_detected` | — | foul line sensor | The bowler crossed the foul line on this delivery. |
| `gutter_entered` | `side: StringName` (`&"left"` / `&"right"`) | lane scene | The ball dropped into a gutter. |
| `ball_detected` | — | `ball_detector.photocell` | The ball detector (photocell with reflector, p.6-14) saw a ball. The controller checks the ready contacts before the guard drops. See [Nexgen cycle notes](GS_NEXGEN_DIAGNOSTICS.md). |
| `pins_settled` | `standing_mask: int` | pin deck | Pin motion stopped. The mask says which pins still stand. |
| `ball_returned` | `ball_id: StringName` | ball return | The ball reached the rack. |

## Sensors and timers → core (pinsetter)
| Event | Payload | Emitted by | Meaning |
|---|---|---|---|
| `switch_changed` | `component_id: StringName, closed: bool` | switch nodes | A switch opened or closed (A, B, C, D, SM, G, ST, OOR, TS1, TS2, pin holder switches). On the GS-X it also reports the Safety Power Controller inputs (added 2026-12-11 with Kyle's approval): `safety_controller.rear_door_interlock` and `safety_controller.masking_unit_interlock` (closed = door closed / masking unit down) and `safety_controller.safety_photosensor` (closed = beam interrupted). Each lane reports what its own scene sees; one open interlock in either lane trips the pair. |
| `pin_count_pulsed` | — | pin count switch | A pin passed the shark assembly's pin count switch. |
| `elevator_pulsed` | — | elevator switch EC | A pin shovel pulsed switch EC. |
| `pin_loaded` | `position: int` (1–10) | pin holder switch | A pin reached the pin holder for that position. |
| `motion_sampled` | `component_id: StringName, action: StringName, phase: int, travel: int, stalled: bool` | shaft and carriage probes | Direct lane input at contact-window crossings and a sustained stop under command. Phase and displacement are in thousandths. This never requests a fault or draws a random cause. |
| `motion_completed` | `component_id: StringName, action: StringName` | animation driver | A commanded motion finished (it reports the motion only, never a result). |
| `motion_blocked` | `component_id: StringName, blocker_id: StringName` | physics | A commanded motion hit an obstruction (a pin, ball or tool). `blocker_id` is empty if the blocker is not a component. For `shark.pin_guide` an empty blocker records a lodged bowling pin. The controller times the resulting switch closure for EL. |
| `timer_expired` | `timer_id: StringName` | core timers | The simulator recognizes `&"pin_load_40s"`, `&"pin_detection_40s"`, `&"elevator_pulse_6s"` (p.6-12) and `&"pin_count_closed_5s"` (Table 6-1, p.6-5). Older logs may use `&"pin_load_90s"` (p.6-8). Only elapsed controller time can trip a watchdog. |

For `shark.pin_count_switch`, a lane-addressed `switch_changed` with `rod_contact: true` records the white arm pressing or releasing the switch. The controller combines this mechanical contact with the existing guide, linkage and electrical conditions. A continuous closure under drive trips EL after five seconds. A passing pin produces one `pin_count_pulsed` for the fin when the count switch can change state and its field circuit conducts. Moving the arm alone does not count a pin.

The direct, lane-addressed `field_service` input carries exactly two strings, `id` and `action`. [ServiceCircuit](../godot/scripts/core/service_circuit.gd) validates the target, side, supported operation and assembly state. The simulation checks the game mode and isolation. The mounted station checks hand reach, cover access and difficulty. A Sandbox exercise stores the chosen physical change, including a blind draw. Replay applies that change at the same point in the input stream and derives intermittent edges, fuse openings and the resulting feedback. The meter reads the live branch without adding inputs. Motor hardware, tension, wear and directional fuse stress travel in the existing drive checkpoints. See [field service](FIELD_SERVICE.md).

For a direct, lane-addressed `motion_blocked` input on `sweep.assembly`, the optional boolean `guard_resisted` records the physical edge of a blocked guard drop. True makes the controller test G while the blade is short of its stop. False releases that resistance. A released guard continues to report its descent through `motion_sampled` while 75 is latched. Closing G updates the physical contact. The operator still needs to restart before the pending `motion_completed` can release the next stroke. This evidence survives replay without creating a duplicate jam prop. The two-argument EventBus signal stays compatible.

The following optional fields also travel on direct `motion_blocked` inputs. The underlying obstruction and the latched display are independent.

- `return_object` (string) records a physically trapped pin, tool, broken part or foreign object at `ball_accelerator.assembly`. It requires an empty blocker ID and excludes other optional fields. Power and thermal history determine the subsequent AS signal. A ball follows the original pair entry path.
- `elevator_resisted` (bool) reports whether the pin still resists travel at `elevator.assembly` or `elevator.top_bracket`. An empty blocker ID represents the physical pin. The controller times the loss of EC pulses under drive.
- `distributor_stopped` (bool) reports the loss or restoration of drive at `distributor.motor`. It requires an empty blocker ID and no other optional fields. The drive command remains independent. A commanded failed motor cannot produce EC pulses. The EJ timer determines the stop. Per-drive heat, wear, fuse stress and airflow are retained in [drive checkpoints](DRIVE_CONDITIONS.md) alongside the replay inputs.
- `drive_resisted` (bool) records a drive that could not start or releases a retained stall after a successful restart torque check. It requires an empty blocker ID and excludes other optional fields. A mid-stroke stop is recorded by `motion_sampled` at the observed position. Release alone cannot complete a stroke.
- `shark_occupied` (int, 1 or 2) records how many pins entered a guide jam. A subsequent `shark_departed` (int, 1 or 2 for the departing slot, 0 for a lone obstruction) records a physical escape. One remaining pin still holds the count switch.

A direct `component_interacted` input for `clear_obstruction` can carry `elevator_grip` (bool) when the player reached the elevator pin with a hand. Assisted practice can accept this grip during the countdown. Expert access checks still apply.

Mounted rigs send `motion_sampled` to the addressed lane on changes in contact windows or tong position, during reversal and at a sustained standstill. The EventBus signal carries the five required fields for the playable lane. Direct observations can also include the following fields.

- `phase` ranges from 0 to 1000 and follows the shaft. `travel` ranges from 0 to 2000 and follows the linkage. The two can move independently. `stalled` means the commanded shaft has remained stationary through the dwell interval.
- `fingers` is a 10-bit mask (0–1023) at B on `lower_to_detect`. Bit 0 is spot 1. `tong_open` is a boolean observation on detection or respot.
- `lift_bind` indicates sustained lifting resistance on the powered table. `reverse_ms` ranges from 0 to 1500 and counts commanded backing time. A blocked reverse can consume time without changing phase.

On mounted table and sweep strokes, `motion_completed` closes the retained command and includes `excursion` and `endpoint`. These integer measurements give peak and final displacement from home in thousandths of travel. Both must be present together with `0 <= endpoint <= excursion <= 2000`. The scored machine retains the two-argument EventBus signal. The lane bridge attaches the readings to the same input before logging it. Recordings without these fields use the older nominal stroke. See [stroke feedback](STROKE_FEEDBACK.md) for units, sampling and limits.

For direct, lane-addressed `motion_completed` inputs, the optional boolean `manual` marks a service motion. Its default is false. The existing two-argument EventBus signal sends ordinary motion. A manual motion still samples the switches and enters the replay log. It skips the random draw and preserves any staged exercise. A `request_load` action on `table.pinholder.NN` always acts as a sensor input. It starts that position's 40-second Training or 90-second Manual wait. A confirmed load cancels it. A missed diagnostic rack check starts a separate 40-second Training wait for 50–59. Manual mode handles the miss at the sample. Repeating the same miss preserves the original deadline.

## Operator → core
| Event | Payload | Emitted by | Meaning |
|---|---|---|---|
| `stop_run_changed` | `run: bool` | Nexgen panel | A move to RUN records `switch_only: true` in the simulation log. It releases the front stop and acknowledges a prior PF toggle. Both switches must be on before SET or RESET can send the separate RUN command. A key press for an open case records `retry_fault: true`, with dedicated markers `retry_j1: true` for a stopped TS1 check and `retry_ba: true` for a practice stall retry. Codes 01–10 also record `pin_supply_available: bool`. A start with the rear elevator cover off in assisted play records `practice_safety: true`. No retry moves either physical switch. |
| `mechanic_stop_switch_changed` | `on: bool` | rear stop switch | The rear mechanic's stop switch was turned on or off (p.6-3). |
| `controller_reset` | — | Nexgen panel | Display acknowledgement only. When a restart is available, RESET sends the same restart check as SET. |
| `diagnostic_mode_changed` | `mode: StringName, enable_50_err: bool` | Nexgen panel | Machine Cycling diagnostics entered or left (codes 50–59 need `enable_50_err`, p.6-9). |
| `component_interacted` | `component_id: StringName, interaction: StringName, tool: StringName` | interaction system | The player tried a physical action. The core answers with `interaction_result`. A lane-addressed shark grab also logs the optional `shark_slot: int` (1 lower, 2 upper). Only the last pin completes `clear_obstruction`. Older logs without a slot describe a complete clear. The optional log field `practice_safety: bool` records when player safety prerequisites were optional. Missing means strict. Expert Challenge always enforces them. |

## Operator → core: GS-X Safety Power Controller
Added 2026-12-11 with Kyle's approval (GS-X Operation Manual 47-902005-GBR, doc_id `bb_om_47_902005_gbr`, p.15–17, p.35, p.38; docs/adr/0006). One controller serves both pinsetters of a lane pair: in `LanePair` the event goes to one lane and both lanes follow. A press the LEDs do not allow does nothing (the reason is in the controller's `last_refusal`).

| Event | Payload | Emitted by | Meaning |
|---|---|---|---|
| `main_power_switch_changed` | `on: bool` | `safety_controller.main_power_switch` | Main power switch turned on or off. Off disconnects the Nexgen box and disables both pinsetters and the ball accelerator (p.16 item 8). On starts the power-up: green Restart Photosensors LED (p.17). |
| `main_power_lockout_changed` | `locked: bool` | lockout device | An approved lockout device put on (only with the switch off) or removed (p.35, p.38 step 1). While locked the switch cannot be turned on. |
| `safety_restart_pressed` | — | `safety_controller.restart_button` | Blue restart button: powers the Nexgen when the yellow Ready For Restart LED is on (p.15 item 2, p.17). |
| `photosensor_restart_pressed` | — | `safety_controller.photosensor_restart_button` | Resets the photosensor circuit (green LED off, yellow on) when the beam is clear (p.17). |
| `emergency_stop_changed` | `pressed: bool` | `safety_controller.emergency_stop_button` | E-stop pressed in (removes power from the Nexgen and both pinsetters, p.15 item 3) or twisted out (p.17). |

## Core → scenes, UI and assistant
| Event | Payload | Consumed by | Meaning |
|---|---|---|---|
| `machine_state_changed` | `from_state: StringName, to_state: StringName` | pinsetter scene, HUD | The state machine moved (ids from `data/machine_states.json`). |
| `component_state_changed` | `id: StringName, field: StringName, value: Variant` | scenes, highlight service | A component field changed, always through the component's API. The field is one of the SPEC §6 fields. |
| `motion_commanded` | `component_id: StringName, action: StringName` | animation driver | Start a documented motion (`<component_id>__<action>`). |
| `fault_raised` | `code: String` | Nexgen display, HUD | The diagnostic engine **derived** a code from component and sensor state, and the pinsetter stopped. Nothing ever sets a displayed code directly. |
| `display_changed` | `code: String` (`""` when blank) | Nexgen display | What the diagnostic display shows now. A reset can blank it while `actual_fault` remains. |
| `trouble_light_changed` | `on: bool` | elevator trouble light | The flashing red trouble light on top of the elevator assembly (p.6-3). |
| `interaction_result` | `component_id: StringName, interaction: StringName, allowed: bool, reason: String` | HUD | Whether `SafetyState` and `RepairValidator` allowed the action, and the reason when they blocked it. |
| `repair_step_validated` | `procedure_id: StringName, step_id: StringName` | HUD, assistant | Godot validated a repair step. The assistant never advances a step before this. |
| `verification_changed` | `code: String, status: StringName` (`&"pending"`, `&"passed"`, `&"failed"`) | HUD, assistant | A repair or timed retry can leave verification pending. A good reading confirms recovery. An immediate failed check reports failure, and an expired watchdog raises a new stop. |
| `nexgen_power_changed` | `on: bool` | pinsetter scene, HUD, motors | GS-X (added 2026-12-11, Kyle approved). The Safety Power Controller's contactors closed or opened: the Nexgen box (and the pinsetter) has power or not. `on: false` takes the machine to `powered_off` (display blank); `on: true` to `power_failure` (display `"PF"`). Also a state-machine trigger (`data/machine_states.json`). |
| `safety_controller_changed` | `power_on: bool, ready_for_restart: bool, restart_photosensors: bool` | safety controller box | GS-X (added 2026-12-11, Kyle approved). The red Power On, yellow Ready For Restart and green Restart Photosensors LEDs (p.15 items 4–6). |
| `frame_scored` | `frame: int, frame_score: int, total: int` | bowling HUD | Scoring updated after a frame resolved. |

## Clock
Added 2026-12-11 with Kyle's approval (the time entry of the approved contract edits; docs/adr/0005, 0006).

| Event | Payload | Emitted by | Meaning |
|---|---|---|---|
| `advance_time` | `seconds: float` (logged as `ms: int`) | game loop | Not an event but a facade call (`LaneSimulation.advance_time`, `LanePair.advance_time`; docs/adr/0005). It moves the injected clock of the watchdog timers (EL 5 s, EJ 6 s) and of the BA both-lanes-off wait. The core never reads a frame clock. Logged as `{"event": "advance_time", "clock": true, "payload": {"ms": int}}`. |

## Lane-addressed practice events

The game sends `probability_opportunity` through `LaneController.machine_input` to one machine on its pair. This input is private to the game and the replay stream. It is excluded from the public EventBus and assistant commands. The `configure` payload contains the building lane number, seed, enabled state, cooldown in milliseconds and rates as fractions. Only the first controller of a pair stores the shared accelerator settings.

[The controller reference](GS_NEXGEN_DIAGNOSTICS.md#configured-probabilities-and-history) lists the mechanical boundaries and data. Station transfers include `position`. Detection includes the actual `standing_mask` and whether the stroke uses tongs. A trial can mutate component state or reserve a fault until a matching contact returns. Only observed edges, measured conditions and timers can open a diagnostic case. Clock ticks, screen refreshes and settings edits never draw a new fault.

## Hidden data
The game-only signal `safety_skipped(number: int, reason: String)` updates the Intermediate HUD after a skipped safety check. Loading restores the count without replaying notifications.

`actual_fault`, the chosen cause and the RNG draw stay inside the core (`FaultEngine` and `DiagnosticEngine`). No event carries them. `AssistanceFilter` decides what the assistant may see (SPEC §18).
