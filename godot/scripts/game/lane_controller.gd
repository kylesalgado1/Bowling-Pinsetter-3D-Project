class_name LaneController
extends Node
## The one bridge between the scenes and the logic core for one lane (Track 3).
##
## - Owns the lane's LaneSimulation and Scoring (Track 1 core, used through their public API;
##   no core rule is duplicated here).
## - Forwards every docs/EVENTS.md input signal on the EventBus to LaneSimulation.handle_event,
##   and the bowling ones to Scoring. It is the only listener that does.
## - Re-emits the core's output signals on the EventBus.
## - Exposes only VISIBLE state to the UI and the assistant: the display, the machine state,
##   readings, safety, the diagnostic engine's visible_state() and the AssistanceFilter context.
##   The hidden fault (actual_fault, hidden_state, draw_log) is never read here for display.
## - Saves and loads a lane as (seed, mode, initial_state, event_log) plus the scored deliveries
##   (SPEC section 23: every scenario is reproducible from the seed and the event log).

signal lane_started()

const GROUP: StringName = &"lane_controller"
const SAVE_VERSION: int = 1
const FULL_RACK: int = Scoring.FULL_RACK_MASK

var sim: LaneSimulation = null
var scoring: Scoring = null
var data: CoreData = null
## Deliveries scored this game: [{"before": int, "after": int, "foul": bool}], for save/load.
var deliveries: Array = []
## Why the last recorded delivery was refused by Scoring ("" when it was accepted).
var last_delivery_error: String = ""
## Returns the deck's standing mask now (PinDeck.standing_mask), set by the lane scene. Unset (no
## scene, core-only tests): every expected pin counts as on the deck at release.
var deck_mask_provider: Callable = Callable()

var _foul_this_delivery: bool = false
var _delivery_open: bool = false
## The pins standing on the deck when the open delivery's ball was released.
var _released_mask: int = FULL_RACK


func _enter_tree() -> void:
	add_to_group(GROUP)


func _ready() -> void:
	_connect_inputs()
	if sim == null:
		start_lane(Config.rng_seed, Config.game_mode)


## The LaneController of the running scene (there is one lane).
static func find(tree: SceneTree) -> LaneController:
	return tree.get_first_node_in_group(GROUP) as LaneController


## Builds a fresh lane simulation and a fresh game. `data_override` lets the sandbox use an
## edited in-memory copy of the data (never written to data/).
func start_lane(seed_value: int, mode: StringName, start_state: StringName = &"running", data_override: CoreData = null) -> void:
	data = data_override if data_override != null else Config.core_data()
	_attach(LaneSimulation.new(data, seed_value, mode, start_state))
	_new_scoring()
	lane_started.emit()
	EventBus.lane_reset.emit()
	EventBus.game_started.emit()


## A new game on the same lane simulation (the machine keeps its state).
## A new game on the same lane once the last one is complete: only Scoring restarts. The game-over
## cycle already set a full rack, and the machine (state, faults, open case) is left as it is.
## Refused (false) while a game is in progress, so the deck and the score never disagree.
func new_game() -> bool:
	if not scoring.is_complete():
		return false
	_new_scoring()
	EventBus.game_started.emit()
	return true


# --- Visible state (safe for the HUD and the assistant) ---------------------------------------

func machine_state() -> StringName:
	return sim.state()


func displayed_code() -> String:
	return sim.displayed_code()


func trouble_light() -> bool:
	return sim.trouble_light


func is_isolated() -> bool:
	return sim.safety.is_isolated()


func safety_flags() -> Dictionary:
	return {
		"mechanic_stop_switch_off": sim.safety.mechanic_stop_switch_off,
		"stop_run_at_stop": sim.safety.stop_run_at_stop,
		"isolated": sim.safety.is_isolated(),
	}


## The reading the CPU sees for a switch or sensor ("open" / "closed").
func sensor_reading(component_id: StringName) -> String:
	return str(sim.store.get_field(component_id, ComponentStore.FIELD_SENSOR_STATE))


## Every switch reading (visible at every level, like SW DIAG mode, ADR 0004).
func sensor_readings() -> Dictionary:
	var result: Dictionary = {}
	for id: String in sim.store.switch_ids():
		result[id] = sensor_reading(StringName(id))
	return result


## What the scene last reported for a switch through switch_changed ("" if never reported).
func reported_switch(component_id: StringName) -> String:
	return str(sim.sensors.snapshot().get(String(component_id), ""))


## The physical state of a component field, for the 3D scene only: the scene must draw what is
## physically there (a stuck object the player has to find, an arm out of adjustment) before
## anyone has diagnosed it. Interface panels and the assistant never call this; they read
## diagnosis(), context_snapshot() and the other visible getters.
func physical_field(component_id: StringName, field: StringName) -> Variant:
	return sim.store.get_field(component_id, field) if sim != null else null


## DiagnosticEngine.visible_state(): what the player has discovered (never the hidden fault).
func diagnosis() -> Dictionary:
	return sim.diagnostics.visible_state()


## The engine-confirmed root cause {"code", "cause_id"} or {}: the only source of red.
func confirmed_root_cause() -> Dictionary:
	return sim.diagnostics.confirmed_root_cause.duplicate(true)


## Component ids of the engine-confirmed cause (red highlight), [] when nothing is confirmed.
func confirmed_component_ids() -> PackedStringArray:
	var confirmed: Dictionary = confirmed_root_cause()
	if confirmed.is_empty():
		return PackedStringArray()
	return cause_component_ids(str(confirmed["code"]), str(confirmed["cause_id"]))


## Component ids a documented cause names (data/error_codes/error_codes.json).
func cause_component_ids(code: String, cause_id: String) -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	var entry: Dictionary = data.error_codes.get(code, {})
	for cause: Variant in entry.get("causes", []):
		var c: Dictionary = cause
		if str(c.get("cause_id", "")) == cause_id:
			for id: Variant in c.get("component_ids", []):
				result.append(str(id))
	return result


## The code under diagnosis ("" before any fault). It survives a reset and the repair.
## True while a diagnosis case is open (opened by a raised code, closed after a verified restart).
func is_case_open() -> bool:
	return sim.diagnostics.is_case_open()


## Why the core refused the last event or incident ("" when accepted).
func last_event_error() -> String:
	return sim.last_event_error


func case_code() -> String:
	return sim.diagnostics.case_code


func verification_status() -> StringName:
	return sim.diagnostics.verification_status


## [{"procedure_id", "completed", "total"}] for the case code.
func repair_progress() -> Array:
	return sim.validator.repair_progress(case_code())


## [{"procedure_id", "step_id"}] validated for the case code, in order.
func completed_steps() -> Array:
	return sim.validator.completed_steps(case_code())


## The documented repair procedures of a code (data/repair_procedures), [] when none.
func procedures(code: String) -> Array:
	return (data.procedures.get(code, []) as Array).duplicate(true)


## The AssistanceFilter snapshot (SPEC section 18: hidden data removed by level).
func context_snapshot(scene_info: Dictionary = {}) -> Dictionary:
	var info: Dictionary = scene_info.duplicate()
	info["lane_id"] = Config.LANE_ID
	return sim.context_snapshot(Config.assistance_level, Config.reveal_root_cause, info)


func last_refusal_reason() -> String:
	return sim.state_machine.last_refusal_reason


# --- Player actions -----------------------------------------------------------------------------

## A physical interaction (SPEC section 12). It goes out on the EventBus like every input and
## the core answers through SafetyState and RepairValidator. Returns the core's result.
func interact(component_id: StringName, interaction: StringName, tool: StringName = &"") -> InteractionResult:
	sim.last_interaction = null
	EventBus.component_interacted.emit(component_id, interaction, tool)
	var result: InteractionResult = sim.last_interaction
	if result == null:
		result = InteractionResult.new()
		result.component_id = component_id
		result.interaction = interaction
		result.reason = sim.last_event_error if not sim.last_event_error.is_empty() else "the interaction was not accepted"
		result.reason_id = &"rejected"
	elif result.allowed and not result.observed.is_empty():
		EventBus.observation_made.emit(component_id, interaction, result.observed.duplicate(true))
	return result


## Developer / training hook (SPEC section 8): the next evaluation event raises this code.
func force_fault(code: String, cause_id: String = "", variant_index: int = -1) -> bool:
	return sim.force_fault(code, cause_id, variant_index)


## Customer incident or sandbox trigger (SPEC section 9): same eligibility and apply path.
func inject_incident(code: String, cause_id: String = "", variant_index: int = -1) -> bool:
	return sim.inject_incident(code, cause_id, variant_index)


# --- Save / load --------------------------------------------------------------------------------

func to_save() -> Dictionary:
	return {
		"version": SAVE_VERSION,
		"seed": sim.rng_seed,
		"mode": String(sim.mode),
		"initial_state": String(sim.initial_state),
		"event_log": sim.event_log.duplicate(true),
		"deliveries": deliveries.duplicate(true),
		"assistance_level": String(Config.assistance_level),
		"reveal_root_cause": Config.reveal_root_cause,
	}


## Rebuilds the lane from a save: LaneSimulation.replay of the event log, then the deliveries
## replayed through Scoring. Returns false (and changes nothing) for a malformed save.
## `data_override` replays a lane that ran on edited (sandbox) data; the caller restores it.
func load_save(save: Dictionary, data_override: CoreData = null) -> bool:
	if int(save.get("version", 0)) != SAVE_VERSION:
		push_error("LaneController: unsupported save version %s" % str(save.get("version")))
		return false
	var log_value: Variant = save.get("event_log")
	var deliveries_value: Variant = save.get("deliveries")
	if not (log_value is Array) or not (deliveries_value is Array):
		push_error("LaneController: save is missing event_log or deliveries")
		return false
	var mode: StringName = StringName(str(save.get("mode", "")))
	if not Config.modes().has(mode):
		push_error("LaneController: save has unknown mode '%s'" % mode)
		return false
	var replayed: Scoring = Scoring.new()
	for delivery: Variant in deliveries_value:
		if not (delivery is Dictionary):
			push_error("LaneController: malformed delivery in save")
			return false
		var d: Dictionary = delivery
		if not replayed.record_delivery(int(d.get("before", -1)), int(d.get("after", -1)), bool(d.get("foul", false))):
			push_error("LaneController: a saved delivery was refused by Scoring")
			return false
	data = data_override if data_override != null else Config.core_data()
	var rebuilt: LaneSimulation = LaneSimulation.replay(data, int(save.get("seed", 0)), mode, StringName(str(save.get("initial_state", "running"))), log_value)
	_attach(rebuilt)
	Config.set_game_mode(mode)
	Config.set_assistance_level(StringName(str(save.get("assistance_level", "beginner"))))
	Config.set_reveal_root_cause(bool(save.get("reveal_root_cause", false)))
	scoring = replayed
	scoring.frame_scored.connect(_on_frame_scored)
	# JSON brings numbers back as floats: keep the deliveries typed.
	deliveries = []
	for delivery: Variant in deliveries_value:
		var d: Dictionary = delivery
		deliveries.append({"before": int(d.get("before", 0)), "after": int(d.get("after", 0)), "foul": bool(d.get("foul", false))})
	_delivery_open = false
	lane_started.emit()
	EventBus.lane_reset.emit()
	return true


# --- Internals ----------------------------------------------------------------------------------

func _attach(new_sim: LaneSimulation) -> void:
	if sim != null:
		for connection: Dictionary in _output_connections():
			var sig: Signal = connection["signal"]
			if sig.is_connected(connection["callable"]):
				sig.disconnect(connection["callable"])
	sim = new_sim
	for connection: Dictionary in _output_connections():
		var sig: Signal = connection["signal"]
		sig.connect(connection["callable"])


func _output_connections() -> Array[Dictionary]:
	return [
		{"signal": sim.machine_state_changed, "callable": EventBus.machine_state_changed.emit},
		{"signal": sim.component_state_changed, "callable": EventBus.component_state_changed.emit},
		{"signal": sim.motion_commanded, "callable": EventBus.motion_commanded.emit},
		{"signal": sim.fault_raised, "callable": EventBus.fault_raised.emit},
		{"signal": sim.display_changed, "callable": EventBus.display_changed.emit},
		{"signal": sim.trouble_light_changed, "callable": EventBus.trouble_light_changed.emit},
		{"signal": sim.interaction_result, "callable": EventBus.interaction_result.emit},
		{"signal": sim.repair_step_validated, "callable": EventBus.repair_step_validated.emit},
		{"signal": sim.verification_changed, "callable": EventBus.verification_changed.emit},
	]


func _new_scoring() -> void:
	if scoring != null and scoring.frame_scored.is_connected(_on_frame_scored):
		scoring.frame_scored.disconnect(_on_frame_scored)
	scoring = Scoring.new()
	scoring.frame_scored.connect(_on_frame_scored)
	deliveries = []
	_delivery_open = false
	_foul_this_delivery = false


func _connect_inputs() -> void:
	EventBus.ball_released.connect(_on_ball_released)
	EventBus.foul_detected.connect(_on_foul_detected)
	EventBus.gutter_entered.connect(func(side: StringName) -> void: _forward(&"gutter_entered", {"side": side}))
	EventBus.ball_detected.connect(func() -> void: _forward(&"ball_detected", {}))
	EventBus.pins_settled.connect(_on_pins_settled)
	EventBus.ball_returned.connect(func(ball_id: StringName) -> void: _forward(&"ball_returned", {"ball_id": ball_id}))
	EventBus.switch_changed.connect(func(id: StringName, closed: bool) -> void: _forward(&"switch_changed", {"component_id": id, "closed": closed}))
	EventBus.pin_count_pulsed.connect(func() -> void: _forward(&"pin_count_pulsed", {}))
	EventBus.elevator_pulsed.connect(func() -> void: _forward(&"elevator_pulsed", {}))
	EventBus.pin_loaded.connect(func(position: int) -> void: _forward(&"pin_loaded", {"position": position}))
	EventBus.motion_completed.connect(func(id: StringName, action: StringName) -> void: _forward(&"motion_completed", {"component_id": id, "action": action}))
	EventBus.motion_blocked.connect(func(id: StringName, blocker: StringName) -> void: _forward(&"motion_blocked", {"component_id": id, "blocker_id": blocker}))
	EventBus.timer_expired.connect(func(timer_id: StringName) -> void: _forward(&"timer_expired", {"timer_id": timer_id}))
	EventBus.stop_run_changed.connect(func(run: bool) -> void: _forward(&"stop_run_changed", {"run": run}))
	EventBus.mechanic_stop_switch_changed.connect(func(on: bool) -> void: _forward(&"mechanic_stop_switch_changed", {"on": on}))
	EventBus.controller_reset.connect(func() -> void: _forward(&"controller_reset", {}))
	EventBus.diagnostic_mode_changed.connect(func(mode: StringName, enable_50: bool) -> void: _forward(&"diagnostic_mode_changed", {"mode": mode, "enable_50_err": enable_50}))
	EventBus.component_interacted.connect(func(id: StringName, interaction: StringName, tool: StringName) -> void: _forward(&"component_interacted", {"component_id": id, "interaction": interaction, "tool": tool}))


func _forward(event: StringName, payload: Dictionary) -> void:
	if sim == null:
		return
	sim.handle_event(event, payload)


func _on_ball_released(ball_id: StringName, weight_lb: float) -> void:
	_delivery_open = true
	_foul_this_delivery = false
	_released_mask = int(deck_mask_provider.call()) if deck_mask_provider.is_valid() else FULL_RACK
	_forward(&"ball_released", {"ball_id": ball_id, "weight_lb": weight_lb})


func _on_foul_detected() -> void:
	if _delivery_open:
		_foul_this_delivery = true
	_forward(&"foul_detected", {})


## pins_settled feeds the core (a machine event) and Scoring (the delivery's pinfall). Only the
## first settle after a release scores; a settle with no open delivery (a pinsetter respot) only
## goes to the core.
##
## gameplay_assumption (SPEC section 9 premature deliveries; no Brunswick rule): a ball can only
## knock down pins that stood on the deck when it was released. Pins the machine was holding then
## (gripped by the table, still in the holders, or not yet set) count as still standing, so a
## premature ball during a cycle or a stop never scores them; the cycle it queues re-syncs the deck.
func _on_pins_settled(standing_mask: int) -> void:
	_forward(&"pins_settled", {"standing_mask": standing_mask})
	if not _delivery_open:
		return
	_delivery_open = false
	last_delivery_error = ""
	var frame: int = scoring.current_frame()
	var ball: int = scoring.ball_in_frame()
	var before: int = scoring.expected_standing_mask()
	var off_deck: int = before & ~_released_mask
	_released_mask = FULL_RACK
	var after: int = (standing_mask | off_deck) & before
	var foul: bool = _foul_this_delivery
	_foul_this_delivery = false
	if not scoring.record_delivery(before, after, foul):
		last_delivery_error = "Scoring refused the delivery (before %d, after %d, foul %s)" % [before, after, foul]
		push_error("LaneController: " + last_delivery_error)
		return
	deliveries.append({"before": before, "after": after, "foul": foul})
	var pinfall: int = 0 if foul else _popcount(before & ~after)
	EventBus.delivery_recorded.emit(frame, ball, pinfall, foul, scoring.expected_standing_mask(), scoring.is_complete())


func _on_frame_scored(frame: int, frame_score: int, total: int) -> void:
	EventBus.frame_scored.emit(frame, frame_score, total)


static func _popcount(mask: int) -> int:
	var count: int = 0
	var value: int = mask
	while value != 0:
		value &= value - 1
		count += 1
	return count
