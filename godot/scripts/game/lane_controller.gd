class_name LaneController
extends Node
## The one bridge between the scenes and the logic core for the playable lane's pair (Track 3).
##
## - Owns a LanePair (docs/adr/0005, 0006): the playable lane is lane 0 (PLAYABLE) of a GS-X lane
##   pair, the odd lane 1 of CenterBuilding; its partner is lane 1 (PARTNER), the even lane 2 to
##   its right, simulated by the same pair (one shared ball accelerator, one Safety Power
##   Controller). `sim` is the playable lane's LaneSimulation and Scoring scores it. No core rule
##   is duplicated here.
## - Forwards every docs/EVENTS.md input signal on the EventBus to LanePair.handle_event for the
##   playable lane, and EventBus.lane_input to the lane it names (the partner's world controls).
##   The Safety Power Controller events go to the playable lane: the controller is shared, so the
##   pair follows (docs/EVENTS.md). It is the only listener that does.
## - Every mutating call into the pair is serialized: an input a listener sends while the pair is
##   processing (a scene reacting to fault_raised during a clock step) is queued here and sent after
##   the current call returns, so LanePair.input_log records every input once, in processing order.
## - Re-emits the playable lane's output signals on the EventBus contract signals and the partner's
##   machine state, display and trouble light on the EventBus partner_* signals.
## - Clock (docs/adr/0005, docs/EVENTS.md "Clock"): the game drives the core's injected clock from
##   its physics steps. Elapsed time is counted in whole microseconds (no drift at 120 Hz) and sent
##   to LanePair.advance_time_ms in whole milliseconds, before every forwarded input and at least
##   every CLOCK_FLUSH_US (gameplay_assumption: a coarse flush keeps the log small; the core steps
##   to every watchdog deadline inside one advance, so the machine reaches the same state as with
##   per-step advances, ADR 0005).
## - EC switch: the elevator shovels pulse switch EC "about every 2.5 seconds" while the elevator
##   turns (bb_osm_47_902735_000 p.1-10, Pin Elevator). Each lane has one source of EC pulses:
##   - a lane whose elevator chain is animated in the scene (the playable lane: ElevatorDrive) is
##     pulsed by that chain's real motion. The chain attaches itself (attach_ec_chain), which turns
##     this bridge's model off for its lane, and it moves on game_time_passed, the same game time
##     the core is sent, so the chain and the core's 6 s EJ watchdog never drift apart (a stopped
##     game clock stops the chain; advance_clock moves it);
##   - a lane with no animated chain (the partner lane) is pulsed by this bridge's model of the
##     chain's travel: while the lane's elevator.assembly operational_status is "running" (the
##     core's driven-part state, physically what turns), every EC_PERIOD_MS of chain travel sends
##     that lane elevator_pulsed (the period is the manual's "about"; that the chain is otherwise
##     steady is a gameplay_assumption).
##   The core's pulse gate decides what a pulse does. Either way the pulse is an input in
##   LanePair.input_log, so a replay reproduces it.
## - BA (docs/adr/0005): the ball accelerator is one assembly per pair but each lane keeps its own
##   ComponentStore; inspections, repairs and the 3D scene's reads of ball_accelerator.* go to
##   LanePair.accelerator_owner().
## - Scene instances (ComponentRegistry.instance_id): a component of the partner lane's machine is
##   addressed as "<component_id>@<lane number>"; interact() and physical_field() route it to that
##   lane with the plain component_id. The core never sees an instance id.
## - Exposes only VISIBLE state to the UI and the assistant: the display, the machine state,
##   readings, safety, the diagnostic engine's visible_state() and the AssistanceFilter context.
##   The hidden fault (actual_fault, hidden_state, draw_log) is never read here for display.
## - Saves and loads the pair as (seed, mode, initial_state, LanePair.input_log) plus the scored
##   deliveries and the EC chain phases, the attached chain's for its lane (SPEC section 23: every scenario is reproducible from the
##   seed and the event log). Adjacent clock records are merged in a save (one long advance equals
##   many short ones, ADR 0005). Lane saves of version 1 (one lane, no pair, no clock, drawn on the
##   older draw windows) are refused with a reason: they cannot be rebuilt faithfully.

signal lane_started()
## Game time passed (seconds, the same whole microseconds the core is sent): every physics step
## while the clock runs, and each physics-step slice of advance_clock. Scene motion that must stay
## on the core's clock (the elevator chain that pulses EC) moves on this, never on its own delta.
signal game_time_passed(seconds: float)

const GROUP: StringName = &"lane_controller"
const SAVE_VERSION: int = 2
const FULL_RACK: int = Scoring.FULL_RACK_MASK
## LanePair lane indices (0 = left, docs/adr/0005).
const PLAYABLE: int = 0
const PARTNER: int = 1
## CenterBuilding lane numbers of the pair's lanes, by lane index (lane 1 is the playable lane).
const LANE_NUMBERS: Array[int] = [1, 2]
## The game clock is sent to the core at least this often (microseconds, see the header).
const CLOCK_FLUSH_US: int = 100000
## bb_osm_47_902735_000 p.1-10: "the EC switch is actuated whenever a shovel passes it (about every
## 2.5 seconds)".
const EC_PERIOD_MS: int = 2500
const EC_SOURCE: Dictionary = {"doc_id": "bb_osm_47_902735_000", "page": "1-10", "section": "Section 1: Operations, Pin Elevator", "pdf_page": 34}
const ACCELERATOR_PREFIX: String = "ball_accelerator."

var pair: LanePair = null
## Optional physical service interlock. Standalone simulations only have the core.
var accelerator: AcceleratorJam
## The playable lane's simulation (pair.lane(PLAYABLE)).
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
## False stops the game clock (tests that step the clock themselves with advance_clock).
var clock_running: bool = true
## Per lane index: this bridge models the EC switch pulses (see the header). False while a scene
## chain is attached for the lane (attach_ec_chain).
var ec_model_enabled: Array[bool] = [true, true]
## EC pulses sent by the chain model, per lane index (for tests and the HUD's diagnostics).
var ec_pulses_sent: Array[int] = [0, 0]

var _foul_this_delivery: bool = false
var _delivery_open: bool = false
## The pins standing on the deck when the open delivery's ball was released.
var _released_mask: int = FULL_RACK
## Game time not yet sent to the core (microseconds).
var _pending_us: int = 0
## Chain travel since the last EC pulse, per lane index (milliseconds of elevator running time).
var _ec_since_ms: Array[int] = [0, 0]
## Per lane index: the scene's elevator chain that pulses EC for the lane, or null (the model).
var _ec_chains: Array[ElevatorDrive] = [null, null]
## True while a call into the pair runs; inputs that arrive meanwhile wait in _queue.
var _busy: bool = false
var _queue: Array[Callable] = []


func _enter_tree() -> void:
	add_to_group(GROUP)


func _ready() -> void:
	_connect_inputs()
	if sim == null:
		start_lane(Config.rng_seed, Config.game_mode)


func _physics_process(delta: float) -> void:
	if pair == null or not clock_running:
		return
	_pass_time(roundi(delta * 1000000.0))


## Counts `us` of game time (sent at least every CLOCK_FLUSH_US), then lets the scene's
## clock-bound motion move by the same time (its inputs flush the rest of the clock first).
func _pass_time(us: int) -> void:
	_pending_us += us
	if _pending_us >= CLOCK_FLUSH_US:
		flush_clock()
	game_time_passed.emit(float(us) / 1000000.0)


## The LaneController of the running scene (there is one playable lane).
static func find(tree: SceneTree) -> LaneController:
	return tree.get_first_node_in_group(GROUP) as LaneController


## Builds a fresh lane pair and a fresh game. `data_override` lets the sandbox use an edited
## in-memory copy of the data (never written to data/). Both lanes start in start_state; lane i is
## seeded seed_value + i (LanePair).
func start_lane(seed_value: int, mode: StringName, start_state: StringName = &"running", data_override: CoreData = null) -> void:
	data = data_override if data_override != null else Config.core_data()
	_attach(LanePair.new(data, seed_value, mode, start_state))
	_ec_since_ms = [0, 0]
	_new_scoring()
	lane_started.emit()
	EventBus.lane_reset.emit()
	EventBus.game_started.emit()


## A new game on the same lane once the last one is complete: only Scoring restarts. The game-over
## cycle already set a full rack, and the machine (state, faults, open case) is left as it is.
## Refused (false) while a game is in progress, so the deck and the score never disagree.
func new_game() -> bool:
	if not scoring.is_complete():
		return false
	_new_scoring()
	EventBus.game_started.emit()
	return true


# --- Clock --------------------------------------------------------------------------------------

## Sends the game time counted so far to the core in whole milliseconds (the remainder waits).
## Returns the milliseconds sent. Does nothing while a call into the pair runs (the time is sent
## with the next flush).
func flush_clock() -> int:
	if pair == null or _busy:
		return 0
	var ms: int = _pending_us / 1000
	if ms <= 0:
		return 0
	_pending_us -= ms * 1000
	_pair_call(_advance.bind(ms))
	return ms


## Adds game time and sends it (tests and tools that step time without waiting for physics frames).
## The time passes in physics-step slices exactly as frames pass it: the clock-bound scene motion
## (the elevator chain and its EC pulses) moves with it. Returns the milliseconds sent.
func advance_clock(seconds: float) -> int:
	if is_nan(seconds) or is_inf(seconds) or seconds < 0.0:
		push_error("LaneController: advance_clock needs a finite number >= 0")
		return 0
	var slice_us: int = maxi(1, roundi(1000000.0 / float(Engine.physics_ticks_per_second)))
	var left_us: int = roundi(seconds * 1000000.0)
	var start_ms: int = clock_ms()
	while left_us > 0:
		var us: int = mini(slice_us, left_us)
		left_us -= us
		_pass_time(us)
	flush_clock()
	return clock_ms() - start_ms


## The core's clock (milliseconds the pair has advanced).
func clock_ms() -> int:
	return pair.clock_ms if pair != null else 0


## Game time counted but not yet sent to the core (microseconds).
func pending_clock_us() -> int:
	return _pending_us


## True while the lane's elevator turns (its driven-part state in the core, docs/adr/0005).
func elevator_turning(lane_index: int = PLAYABLE) -> bool:
	return str(pair.lane(lane_index).store.get_field(&"elevator.assembly", ComponentStore.FIELD_OPERATIONAL_STATUS)) == "running"


## Chain travel since the last EC pulse of a lane, in milliseconds of running time (the attached
## scene chain's for its lane).
func ec_phase_ms(lane_index: int = PLAYABLE) -> int:
	var chain: ElevatorDrive = ec_chain(lane_index)
	if chain != null:
		return chain.ec_phase_ms()
	return _ec_since_ms[lane_index]


## A scene chain becomes the lane's one source of EC pulses (see the header): the model stands
## down for the lane and the chain moves on game_time_passed (ElevatorDrive.on_game_time).
func attach_ec_chain(lane_index: int, chain: ElevatorDrive) -> void:
	detach_ec_chain(lane_index)
	_ec_chains[lane_index] = chain
	ec_model_enabled[lane_index] = false
	game_time_passed.connect(chain.on_game_time)


## The lane's chain leaves (its scene is freed): the model pulses the lane again.
func detach_ec_chain(lane_index: int) -> void:
	var chain: ElevatorDrive = ec_chain(lane_index)
	_ec_chains[lane_index] = null
	ec_model_enabled[lane_index] = true
	if chain != null and game_time_passed.is_connected(chain.on_game_time):
		game_time_passed.disconnect(chain.on_game_time)


## The scene chain attached for a lane, or null.
func ec_chain(lane_index: int) -> ElevatorDrive:
	# Read as a Variant: a freed chain must not reach a typed variable.
	var value: Variant = _ec_chains[lane_index]
	if value == null or not is_instance_valid(value):
		return null
	return value as ElevatorDrive


## Advances the pair by `ms`, splitting it at each EC pulse of a turning elevator (see the header).
func _advance(ms: int) -> void:
	var remaining: int = ms
	while remaining > 0:
		var turning: Array[bool] = []
		var step: int = remaining
		for i: int in LanePair.LANE_COUNT:
			var on: bool = ec_model_enabled[i] and elevator_turning(i)
			turning.append(on)
			if on:
				step = mini(step, EC_PERIOD_MS - _ec_since_ms[i])
		step = maxi(step, 1)
		pair.advance_time_ms(step)
		remaining -= step
		for i: int in LanePair.LANE_COUNT:
			if not turning[i]:
				continue
			_ec_since_ms[i] += step
			if _ec_since_ms[i] >= EC_PERIOD_MS:
				_ec_since_ms[i] = 0
				ec_pulses_sent[i] += 1
				pair.handle_event(i, &"elevator_pulsed", {})
	EventBus.clock_advanced.emit(pair.clock_ms)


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
	return _safety_flags(sim)


## The partner lane (lane 2 of the pair): what its Nexgen display, trouble light and switches show.
func partner_machine_state() -> StringName:
	return pair.lane(PARTNER).state()


func partner_displayed_code() -> String:
	return pair.lane(PARTNER).displayed_code()


func partner_trouble_light() -> bool:
	return pair.lane(PARTNER).trouble_light


func partner_safety_flags() -> Dictionary:
	return _safety_flags(pair.lane(PARTNER))


## Machine state, display, trouble light and STOP/RUN of a lane of the pair, by lane index.
func lane_view(lane_index: int) -> Dictionary:
	var lane_sim: LaneSimulation = pair.lane(lane_index)
	return {
		"lane_number": LANE_NUMBERS[lane_index],
		"machine_state": lane_sim.state(),
		"displayed_code": lane_sim.displayed_code(),
		"trouble_light": lane_sim.trouble_light,
		"stop_run_at_stop": lane_sim.safety.stop_run_at_stop,
		"nexgen_powered": not lane_sim.safety.nexgen_power_off,
	}


## The GS-X Safety Power Controller as the player sees it (the switch, the lockout device, the
## e-stop and the three LEDs; bb_om_47_902005_gbr p.15-17). The LEDs are the core's.
func safety_controller_state() -> Dictionary:
	var power: SafetyPowerController = pair.power
	var leds: Dictionary = power.leds()
	return {
		"main_power_on": power.main_power_on,
		"locked_out": power.locked_out,
		"estop_pressed": power.estop_pressed,
		"nexgen_powered": power.contactors_on,
		"power_on_led": bool(leds["power_on"]),
		"ready_for_restart_led": bool(leds["ready_for_restart"]),
		"restart_photosensors_led": bool(leds["restart_photosensors"]),
	}


## Why the Safety Power Controller refused the last button press or switch change ("" when not).
func safety_controller_refusal() -> String:
	return pair.power.last_refusal


## True while the Nexgen box has power (the controller's contactors).
func nexgen_powered() -> bool:
	return pair.power.contactors_on


## The lane whose store holds the ball accelerator's root conditions (docs/adr/0005).
func accelerator_owner() -> int:
	return pair.accelerator_owner()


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
## diagnosis(), context_snapshot() and the other visible getters. A partner instance id reads the
## partner lane; ball_accelerator.* reads the accelerator's owner lane.
func physical_field(component_id: StringName, field: StringName) -> Variant:
	if pair == null:
		return null
	var target: Dictionary = route(component_id)
	return pair.lane(int(target["lane"])).store.get_field(target["component_id"], field)


## The lane index and plain component id an id addresses: a partner instance id goes to its lane,
## ball_accelerator.* to the accelerator's owner lane, everything else to the playable lane.
func route(component_id: StringName) -> Dictionary:
	var base: StringName = ComponentRegistry.base_id(component_id)
	var lane_index: int = lane_index_of_number(ComponentRegistry.instance_lane(component_id))
	if String(base).begins_with(ACCELERATOR_PREFIX) and pair != null:
		lane_index = pair.accelerator_owner()
	return {"lane": lane_index, "component_id": base}


## The pair lane index of a CenterBuilding lane number (0 for the playable lane and unknown ones).
static func lane_index_of_number(lane_number: int) -> int:
	var index: int = LANE_NUMBERS.find(lane_number)
	return index if index >= 0 else PLAYABLE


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

## A physical interaction (SPEC section 12). It goes out on the EventBus like every input (the
## playable lane's on component_interacted, another lane's on lane_input) and the core answers
## through SafetyState and RepairValidator. Returns the core's result. A partner instance id and
## ball_accelerator.* go to their lane (route).
func interact(component_id: StringName, interaction: StringName, tool: StringName = &"") -> InteractionResult:
	var target: Dictionary = route(component_id)
	var lane_index: int = int(target["lane"])
	var base: StringName = target["component_id"]
	var lane_sim: LaneSimulation = pair.lane(lane_index)
	lane_sim.last_interaction = null
	if lane_index == PLAYABLE:
		EventBus.component_interacted.emit(base, interaction, tool)
	else:
		EventBus.lane_input.emit(lane_index, &"component_interacted", {"component_id": base, "interaction": interaction, "tool": tool})
	var result: InteractionResult = lane_sim.last_interaction
	if result == null:
		result = InteractionResult.new()
		result.component_id = base
		result.interaction = interaction
		result.reason = lane_sim.last_event_error if not lane_sim.last_event_error.is_empty() else "the interaction was not accepted"
		result.reason_id = &"rejected"
	elif result.allowed and not result.observed.is_empty():
		EventBus.observation_made.emit(component_id, interaction, result.observed.duplicate(true))
	return result


## Developer / training hook (SPEC section 8): the next evaluation event of the playable lane
## raises this code.
func force_fault(code: String, cause_id: String = "", variant_index: int = -1) -> bool:
	var problem: String = sim.faults.check_choice(code, cause_id, variant_index)
	if not problem.is_empty():
		sim.faults.last_error = problem
		return false
	flush_clock()
	var ok: Variant = _pair_call(pair.force_fault.bind(PLAYABLE, code, cause_id, variant_index))
	return true if ok == null else bool(ok)


## force_fault by FaultEffects variant id (e.g. "EJ", "pin_at_top_bracket").
func force_variant(code: String, variant_id: String) -> bool:
	var found: Dictionary = FaultEffects.find_variant(code, variant_id)
	if found.is_empty():
		sim.faults.last_error = "code %s has no variant '%s'" % [code, variant_id]
		return false
	return force_fault(code, str(found["cause_id"]), int(found["variant_index"]))


## Customer incident or sandbox trigger (SPEC section 9): same eligibility and apply path, on the
## playable lane.
func inject_incident(code: String, cause_id: String = "", variant_index: int = -1) -> bool:
	var problem: String = sim.faults.check_choice(code, cause_id, variant_index)
	if not problem.is_empty():
		sim.last_event_error = "incident refused: " + problem
		return false
	flush_clock()
	var ok: Variant = _pair_call(pair.inject_incident.bind(PLAYABLE, code, cause_id, variant_index))
	return true if ok == null else bool(ok)


## inject_incident by FaultEffects variant id.
func inject_variant(code: String, variant_id: String) -> bool:
	var found: Dictionary = FaultEffects.find_variant(code, variant_id)
	if found.is_empty():
		sim.last_event_error = "incident refused: code %s has no variant '%s'" % [code, variant_id]
		return false
	return inject_incident(code, str(found["cause_id"]), int(found["variant_index"]))


# --- Save / load --------------------------------------------------------------------------------

## The pair's save. The clock is flushed first so the log covers the time played (less than 1 ms
## may be left out).
func to_save() -> Dictionary:
	flush_clock()
	return {
		"version": SAVE_VERSION,
		"accelerator": accelerator.to_save() if accelerator != null else {},
		"seed": sim.rng_seed,
		"mode": String(sim.mode),
		"initial_state": String(sim.initial_state),
		"input_log": compact_log(pair.input_log),
		"ec_phase_ms": [ec_phase_ms(0), ec_phase_ms(1)],
		"deliveries": deliveries.duplicate(true),
		"assistance_level": String(Config.assistance_level),
		"reveal_root_cause": Config.reveal_root_cause,
	}


## A copy of a LanePair input_log with adjacent clock records merged (ADR 0005: one long advance
## gives the same state as many short ones).
static func compact_log(entries: Array) -> Array:
	var result: Array = []
	for item: Variant in entries:
		var record: Dictionary = item
		if bool(record.get("clock", false)) and not result.is_empty() and bool((result[result.size() - 1] as Dictionary).get("clock", false)):
			var last: Dictionary = result[result.size() - 1]
			last["ms"] = int(last["ms"]) + int(record["ms"])
			continue
		result.append(record.duplicate(true))
	return result


## "" when `save` is a lane save load_save can rebuild, else why not (changes nothing).
static func check_save_shape(save: Dictionary) -> String:
	if not AcceleratorJam.valid_save(save.get("accelerator", {})):
		return "the saved accelerator balls are invalid"
	var version: Variant = save.get("version")
	if not (version is int or version is float):
		return "the lane save has no version"
	if int(version) == 1:
		return "this save was made by an older version of the game (one lane, no GS-X lane pair, no clock; faults drawn on older probability windows) and cannot be rebuilt faithfully: start a new game"
	if int(version) != SAVE_VERSION:
		return "unknown lane save version %s (this game reads version %d)" % [str(version), SAVE_VERSION]
	if not (save.get("input_log") is Array):
		return "the input log is missing"
	if not (save.get("deliveries") is Array):
		return "the scored deliveries are missing"
	var phases: Variant = save.get("ec_phase_ms")
	if not (phases is Array) or (phases as Array).size() != LanePair.LANE_COUNT:
		return "the EC chain phases are missing"
	for phase: Variant in phases:
		if not (phase is int or phase is float) or int(phase) < 0 or int(phase) >= EC_PERIOD_MS:
			return "an EC chain phase is out of range"
	var inputs: PackedStringArray = LaneSimulation.input_event_names()
	for item: Variant in save["input_log"]:
		if not (item is Dictionary):
			return "the input log is corrupted"
		var record: Dictionary = item
		if bool(record.get("clock", false)):
			var ms: Variant = record.get("ms")
			if not (ms is int or ms is float) or int(ms) < 0:
				return "the input log is corrupted (a clock record)"
			continue
		var lane_value: Variant = record.get("lane")
		if not (lane_value is int or lane_value is float) or int(lane_value) < 0 or int(lane_value) >= LanePair.LANE_COUNT:
			return "the input log is corrupted (a record has no lane)"
		if not (record.get("entry") is Dictionary):
			return "the input log is corrupted (a record has no entry)"
		var e: Dictionary = record["entry"]
		var event: String = str(e.get("event", ""))
		if not (e.get("payload") is Dictionary):
			return "the input log is corrupted (an entry has no payload)"
		var payload: Dictionary = e["payload"]
		if (event == LaneSimulation.DEVELOPER_FORCE_FAULT and bool(e.get("developer", false))) or (event == LaneSimulation.INCIDENT_EVENT and bool(e.get("incident", false))):
			if not (payload.get("code") is String) or not (payload.get("cause_id") is String):
				return "the input log is corrupted (a fault entry)"
			var variant: Variant = payload.get("variant_index")
			if not (variant is int or variant is float):
				return "the input log is corrupted (a fault entry)"
		elif not inputs.has(event):
			return "the input log holds an unknown event '%s'" % event
	return ""


## Rebuilds the pair from a save: LanePair.replay of the input log, then the deliveries replayed
## through Scoring. Returns false (and changes nothing) for a malformed or refused save.
## `data_override` replays a lane that ran on edited (sandbox) data; the caller restores it.
func load_save(save: Dictionary, data_override: CoreData = null) -> bool:
	var problem: String = check_save_shape(save)
	if not problem.is_empty():
		push_error("LaneController: " + problem)
		return false
	var log_value: Array = save["input_log"]
	var deliveries_value: Array = save["deliveries"]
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
	_attach(LanePair.replay(data, int(save.get("seed", 0)), mode, StringName(str(save.get("initial_state", "running"))), log_value))
	_ec_since_ms = []
	for phase: Variant in save["ec_phase_ms"]:
		_ec_since_ms.append(int(phase))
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
	if accelerator != null:
		accelerator.restore_on_reset(save.get("accelerator", {}))
	lane_started.emit()
	EventBus.lane_reset.emit()
	# The scene's reset put the chains at rest: a load puts them back where the save left them.
	for i: int in LanePair.LANE_COUNT:
		var chain: ElevatorDrive = ec_chain(i)
		if chain != null:
			chain.restore_ec_phase_ms(_ec_since_ms[i])
	return true


# --- Internals ----------------------------------------------------------------------------------

func _attach(new_pair: LanePair) -> void:
	if pair != null:
		for connection: Dictionary in _output_connections():
			var sig: Signal = connection["signal"]
			if sig.is_connected(connection["callable"]):
				sig.disconnect(connection["callable"])
	pair = new_pair
	sim = pair.lane(PLAYABLE)
	_pending_us = 0
	_queue.clear()
	_busy = false
	ec_pulses_sent = [0, 0]
	for connection: Dictionary in _output_connections():
		var sig: Signal = connection["signal"]
		sig.connect(connection["callable"])


func _output_connections() -> Array[Dictionary]:
	var partner: LaneSimulation = pair.lane(PARTNER)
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
		{"signal": sim.nexgen_power_changed, "callable": EventBus.nexgen_power_changed.emit},
		# One controller per pair: the playable lane's copy of its LED signal is the pair's.
		{"signal": sim.safety_controller_changed, "callable": EventBus.safety_controller_changed.emit},
		{"signal": partner.machine_state_changed, "callable": EventBus.partner_machine_state_changed.emit},
		{"signal": partner.display_changed, "callable": EventBus.partner_display_changed.emit},
		{"signal": partner.trouble_light_changed, "callable": EventBus.partner_trouble_light_changed.emit},
		# The player's own actions on the partner lane (its controls, an accelerator it owns).
		{"signal": partner.interaction_result, "callable": EventBus.interaction_result.emit},
		{"signal": partner.component_state_changed, "callable": _on_partner_component_state_changed},
	]


## The accelerator is one assembly per pair: when the partner lane owns its root conditions, the
## scene hears their changes like the playable lane's (docs/adr/0005).
func _on_partner_component_state_changed(id: StringName, field: StringName, value: Variant) -> void:
	if String(id).begins_with(ACCELERATOR_PREFIX) and pair.accelerator_owner() == PARTNER:
		EventBus.component_state_changed.emit(id, field, value)


## Runs one call into the pair, or queues it while another runs (see the header). Returns the
## call's result, or null when it was queued.
func _pair_call(work: Callable) -> Variant:
	if _busy:
		_queue.append(work)
		return null
	_busy = true
	var result: Variant = work.call()
	while not _queue.is_empty():
		var next: Callable = _queue.pop_front()
		next.call()
	_busy = false
	return result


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
	EventBus.main_power_switch_changed.connect(func(on: bool) -> void: _forward(&"main_power_switch_changed", {"on": on}))
	EventBus.main_power_lockout_changed.connect(func(locked: bool) -> void: _forward(&"main_power_lockout_changed", {"locked": locked}))
	EventBus.safety_restart_pressed.connect(func() -> void: _forward(&"safety_restart_pressed", {}))
	EventBus.photosensor_restart_pressed.connect(func() -> void: _forward(&"photosensor_restart_pressed", {}))
	EventBus.emergency_stop_changed.connect(func(pressed: bool) -> void: _forward(&"emergency_stop_changed", {"pressed": pressed}))
	EventBus.lane_input.connect(_on_lane_input)


## An input for the playable lane: the clock first (the input happens now), then the input.
func _forward(event: StringName, payload: Dictionary, lane_index: int = PLAYABLE) -> void:
	if pair == null:
		return
	flush_clock()
	if accelerator != null:
		if event == &"component_interacted" and payload.get("component_id") == AcceleratorJam.ASSEMBLY and payload.get("interaction") == AcceleratorJam.CLEAR and accelerator.blocked():
			var result: InteractionResult = InteractionResult.new()
			result.component_id = AcceleratorJam.ASSEMBLY
			result.interaction = AcceleratorJam.CLEAR
			result.reason_id = &"hands_on"
			result.reason = accelerator.restart_refusal()
			pair.lane(lane_index).last_interaction = result
			EventBus.interaction_result.emit(result.component_id, result.interaction, false, result.reason)
			return
		if event == &"safety_restart_pressed" or (event == &"main_power_switch_changed" and bool(payload.get("on", false))):
			var why: String = accelerator.restart_refusal()
			if not why.is_empty():
				pair.power.last_refusal = why
				return
	_pair_call(pair.handle_event.bind(lane_index, event, payload))


func _on_lane_input(lane_index: int, event: StringName, payload: Dictionary) -> void:
	if lane_index < 0 or lane_index >= LanePair.LANE_COUNT:
		push_error("LaneController: no lane %d in the pair" % lane_index)
		return
	_forward(event, payload, lane_index)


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


static func _safety_flags(lane_sim: LaneSimulation) -> Dictionary:
	return {
		"mechanic_stop_switch_off": lane_sim.safety.mechanic_stop_switch_off,
		"stop_run_at_stop": lane_sim.safety.stop_run_at_stop,
		"isolated": lane_sim.safety.is_isolated(),
		"main_power_off": lane_sim.safety.main_power_off,
		"main_power_locked_out": lane_sim.safety.main_power_locked_out,
		"nexgen_power_off": lane_sim.safety.nexgen_power_off,
	}
