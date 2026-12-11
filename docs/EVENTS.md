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
| `switch_changed` | `component_id: StringName, closed: bool` | switch nodes | A switch opened or closed (A, B, C, D, SM, G, ST, OOR, TS1, TS2, pin holder switches). |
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
| `frame_scored` | `frame: int, frame_score: int, total: int` | bowling HUD | Scoring updated after a frame resolved. |

## Hidden data
`actual_fault`, the chosen cause and the RNG draw stay inside the core (`FaultEngine` and `DiagnosticEngine`). No event carries them. `AssistanceFilter` decides what the assistant may see (SPEC §18).
