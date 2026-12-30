extends Node
## EventBus autoload (SPEC section 22). The signals of docs/EVENTS.md, with the same names and
## payload types, plus a few game-level signals that the contract does not cover.
##
## Direction:
## - Scenes emit the "Physics -> core", "Sensors and timers -> core" and "Operator -> core"
##   signals. LaneController is their only consumer and forwards each one to
##   LaneSimulation.handle_event (Scoring gets the bowling ones).
## - LaneController re-emits the core's "Core -> scenes, UI and assistant" signals here, so
##   scenes, the HUD, the highlight service and the assistant never hold a reference to the core.
## Hidden data (actual fault, chosen cause, RNG draw) never travels on this bus.

# Physics -> core (bowling)
signal ball_released(ball_id: StringName, weight_lb: float)
signal foul_detected()
signal gutter_entered(side: StringName)
signal ball_detected()
signal pins_settled(standing_mask: int)
signal ball_returned(ball_id: StringName)

# Sensors and timers -> core (pinsetter)
signal switch_changed(component_id: StringName, closed: bool)
signal pin_count_pulsed()
signal elevator_pulsed()
signal pin_loaded(position: int)
signal motion_sampled(component_id: StringName, action: StringName, phase: int, travel: int, stalled: bool)
signal motion_completed(component_id: StringName, action: StringName)
signal motion_blocked(component_id: StringName, blocker_id: StringName)
signal timer_expired(timer_id: StringName)

# Operator -> core
signal stop_run_changed(run: bool)
signal mechanic_stop_switch_changed(on: bool)
signal controller_reset()
signal diagnostic_mode_changed(mode: StringName, enable_50_err: bool)
signal component_interacted(component_id: StringName, interaction: StringName, tool: StringName)

# Operator -> core: GS-X Safety Power Controller (docs/EVENTS.md, docs/adr/0006). One controller
# serves the lane pair: LaneController sends these to the playable lane and the pair follows.
signal main_power_switch_changed(on: bool)
signal main_power_lockout_changed(locked: bool)
signal safety_restart_pressed()
signal photosensor_restart_pressed()
signal emergency_stop_changed(pressed: bool)

# Core -> scenes, UI and assistant (re-emitted by LaneController)
signal machine_state_changed(from_state: StringName, to_state: StringName)
signal component_state_changed(id: StringName, field: StringName, value: Variant)
signal motion_commanded(component_id: StringName, action: StringName)
signal fault_raised(code: String)
signal display_changed(code: String)
signal trouble_light_changed(on: bool)
signal interaction_result(component_id: StringName, interaction: StringName, allowed: bool, reason: String)
## Intermediate gameplay feedback. Replays restore the count without repeating reminders.
signal safety_skipped(number: int, reason: String)
signal repair_step_validated(procedure_id: StringName, step_id: StringName)
signal verification_changed(code: String, status: StringName)
## GS-X (docs/EVENTS.md): the Safety Power Controller's contactors closed (on) or opened.
signal nexgen_power_changed(on: bool)
## GS-X: the red Power On, yellow Ready For Restart and green Restart Photosensors LEDs.
signal safety_controller_changed(power_on: bool, ready_for_restart: bool, restart_photosensors: bool)
signal frame_scored(frame: int, frame_score: int, total: int)

# The partner lane of the GS-X lane pair (Track 3; not part of docs/EVENTS.md). The contract
# signals above are the playable lane's (LanePair lane 0). The partner (lane 1, the even lane to
# its right) is simulated by the same LanePair; its inputs and outputs travel here with its lane
# index so nothing mistakes them for the playable lane's.
## An input event for a lane of the pair other than the playable one: event and payload as
## docs/EVENTS.md defines them (LaneController forwards it to LanePair.handle_event).
signal lane_input(lane_index: int, event: StringName, payload: Dictionary)
## The partner lane's machine state, display and trouble light (its core's output signals).
signal partner_machine_state_changed(from_state: StringName, to_state: StringName)
signal partner_display_changed(code: String)
signal partner_trouble_light_changed(on: bool)
## The core's clock moved (LaneController drives it from the physics steps; docs/adr/0005).
signal clock_advanced(clock_ms: int)

# Game level (Track 3; not part of docs/EVENTS.md)
## A delivery was scored. next_mask: the pins the pinsetter must leave standing for the next
## delivery (1023 = a fresh rack). game_over: the tenth frame is complete.
signal delivery_recorded(frame: int, ball: int, pinfall: int, foul: bool, next_mask: int, game_over: bool)
## A new game started (scoring reset, fresh rack).
signal game_started()
## The lane simulation was (re)built: after a new game, a mode change or a loaded save.
signal lane_reset()
## A Jolt impact on the cushion drives its shock absorber in this scene.
signal cushion_hit(number: int, impulse: float, at: Vector3)
## The player switched between the bowler and the mechanic role (&"bowler" / &"mechanic").
signal player_role_changed(role: StringName)
## The interaction system selected a component (&"" when the selection was cleared).
signal selection_changed(component_id: StringName)
## The player picked up a tool (&"" for bare hands).
signal tool_changed(tool: StringName)
## The camera rig started or stopped framing a component (&"" when it returned to the player).
signal camera_target_changed(component_id: StringName)
## An inspect or measure interaction was allowed: what the player observed.
signal observation_made(component_id: StringName, interaction: StringName, observed: Dictionary)
## The pinsetter cycle sequencer started or finished a cycle (gameplay_assumption sequence).
signal pinsetter_cycle_changed(running: bool)
## The ball is back on the rack and the deck is set: the bowler may throw.
signal ready_to_bowl()

# Visualization requests (Track 3). The assistant's validated commands (data/schemas/
# ai_response.schema.json) and the UI ask for these; the scene services answer them. They never
# change machine state.
## Show the info card of a component (show_info).
signal info_requested(component_id: StringName)
## Show one step of the documented repair procedure (show_repair_step).
signal repair_step_requested(step_id: StringName)
## Show a documentation reference (show_doc_reference): doc_id and printed page label.
signal doc_reference_requested(doc_id: String, page: String)
## Show how a component moves in normal operation (demonstrate_normal_operation): a visual-only
## demonstration, never the real machine.
signal demonstration_requested(component_id: StringName)
## The highlight on a component changed: role is &"confirmed", &"suspected", &"repair_step",
## &"selected", &"verified" or &"" (cleared).
signal highlight_changed(component_id: StringName, role: StringName)
## The assistant answered (validated): {message, citations, commands, rejected, provider, offline}.
signal assistant_answered(answer: Dictionary)
## A game session started: mode, assistance level and (training/challenge) the scenario code.
signal session_started(mode: StringName, level: StringName, scenario: String)
