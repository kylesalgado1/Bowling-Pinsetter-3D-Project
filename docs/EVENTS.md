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
| `ball_detected` | — | `ball_detector.photocell` | The ball detector (photocell with reflector, p.6-14) saw a ball. What the cycle does next is TODO(UNVERIFIED) pending the operating-cycle docs. |
| `pins_settled` | `standing_mask: int` | pin deck | Pin motion stopped. The mask says which pins still stand. |
| `ball_returned` | `ball_id: StringName` | ball return | The ball reached the rack. |

## Sensors and timers → core (pinsetter)
| Event | Payload | Emitted by | Meaning |
|---|---|---|---|
| `switch_changed` | `component_id: StringName, closed: bool` | switch nodes | A switch opened or closed (A, B, C, D, SM, G, ST, OOR, TS1, TS2, pin holder switches). On the GS-X it also reports the Safety Power Controller inputs (added 2026-12-11 with Kyle's approval): `safety_controller.rear_door_interlock` and `safety_controller.masking_unit_interlock` (closed = door closed / masking unit down) and `safety_controller.safety_photosensor` (closed = beam interrupted). Each lane reports what its own scene sees; one open interlock in either lane trips the pair. |
| `pin_count_pulsed` | — | pin count switch | A pin passed the shark assembly's pin count switch. |
| `elevator_pulsed` | — | elevator switch EC | A pin shovel pulsed switch EC. |
| `pin_loaded` | `position: int` (1–10) | pin holder switch | A pin reached the pin holder for that position. |
| `motion_completed` | `component_id: StringName, action: StringName` | animation driver | A commanded motion finished (it reports the motion only, never a result). |
| `motion_blocked` | `component_id: StringName, blocker_id: StringName` | physics | A commanded motion hit an obstruction (a pin, ball or tool). `blocker_id` is empty if the blocker is not a component. |
| `timer_expired` | `timer_id: StringName` | core timers | A documented watchdog ran out: `&"pin_load_90s"` (p.6-8), `&"elevator_pulse_6s"` (p.6-12), `&"pin_count_closed_5s"` (Table 6-1, p.6-5). |

## Operator → core
| Event | Payload | Emitted by | Meaning |
|---|---|---|---|
| `stop_run_changed` | `run: bool` | Nexgen panel | The STOP/RUN switch on top of the Nexgen Controller moved (p.6-3, p.6-6). |
| `mechanic_stop_switch_changed` | `on: bool` | rear stop switch | The rear mechanic's stop switch was turned on or off (p.6-3). |
| `controller_reset` | — | Nexgen panel | RESET was pressed. **This clears only the display.** An unresolved fault comes back. |
| `diagnostic_mode_changed` | `mode: StringName, enable_50_err: bool` | Nexgen panel | Machine Cycling diagnostics entered or left (codes 50–59 need `enable_50_err`, p.6-9). |
| `component_interacted` | `component_id: StringName, interaction: StringName, tool: StringName` | interaction system | The player tried a physical action. The core answers with `interaction_result`. |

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
| `verification_changed` | `code: String, status: StringName` (`&"pending"`, `&"passed"`, `&"failed"`) | HUD, assistant | Result of the verification conditions after a test cycle. |
| `nexgen_power_changed` | `on: bool` | pinsetter scene, HUD, motors | GS-X (added 2026-12-11, Kyle approved). The Safety Power Controller's contactors closed or opened: the Nexgen box (and the pinsetter) has power or not. `on: false` takes the machine to `powered_off` (display blank); `on: true` to `power_failure` (display `"PF"`). Also a state-machine trigger (`data/machine_states.json`). |
| `safety_controller_changed` | `power_on: bool, ready_for_restart: bool, restart_photosensors: bool` | safety controller box | GS-X (added 2026-12-11, Kyle approved). The red Power On, yellow Ready For Restart and green Restart Photosensors LEDs (p.15 items 4–6). |
| `frame_scored` | `frame: int, frame_score: int, total: int` | bowling HUD | Scoring updated after a frame resolved. |

## Clock
Added 2026-12-11 with Kyle's approval (the time entry of the approved contract edits; docs/adr/0005, 0006).

| Event | Payload | Emitted by | Meaning |
|---|---|---|---|
| `advance_time` | `seconds: float` (logged as `ms: int`) | game loop | Not an event but a facade call (`LaneSimulation.advance_time`, `LanePair.advance_time`; docs/adr/0005). It moves the injected clock of the watchdog timers (EL 5 s, EJ 6 s) and of the BA both-lanes-off wait. The core never reads a frame clock. Logged as `{"event": "advance_time", "clock": true, "payload": {"ms": int}}`. |

## Hidden data
`actual_fault`, the chosen cause and the RNG draw stay inside the core (`FaultEngine` and `DiagnosticEngine`). No event carries them. `AssistanceFilter` decides what the assistant may see (SPEC §18).
