class_name SandboxTools
extends RefCounted
## Sandbox tools (SPEC section 20: "edit probabilities, choose codes and causes, adjust conditions,
## trigger faults, inspect sensors, watch cycles, try repair approaches. Sandbox tools stay
## separate from normal controls").
##
## - Edits an in-memory deep copy of Config.core_data(). Nothing is ever written: data/ stays as it
##   is, and Config.core_data() (every other lane, the registry, the UI) is never changed.
## - apply() restarts the lane with LaneController.start_lane(seed, mode, start_state, copy): the
##   edited copy applies to that new lane only. Every apply passes a fresh copy, because the core's
##   FaultEngine keeps a reference to the probability config it validated.
## - Forces faults and injects incidents through LaneController.force_fault / inject_incident, so
##   the core's eligibility, cause application, diagnosis and repair validation stay authoritative.
##   Only supported codes (FaultEffects.supported_codes: the whole chain is tested) are accepted.
## - Every edit is validated here first (ranges, known codes and modes, SPEC section 8 step 3:
##   the probabilities of one event may not sum above 1, never normalized) so the core never sees a
##   config it would reject.
##
## Edits are refused with a reason (a non-empty String); "" means done.

signal restarted()

## The edited copy (the working data). apply() hands the core a duplicate of it.
var data: CoreData = null
## The machine state the next applied lane starts in.
var start_state: StringName = &"running"
## True while the lane runs on an applied copy (a later start_lane or load clears this).
var applied: bool = false

var _controller: LaneController = null
var _applying: bool = false


func _init(controller: LaneController = null, source: CoreData = null) -> void:
	data = copy_data(source if source != null else Config.core_data())
	_controller = controller
	# Every lane rebuild (start_lane, load_save) emits lane_reset: only apply()'s keeps the override.
	EventBus.lane_reset.connect(_on_lane_reset)


func set_controller(controller: LaneController) -> void:
	_controller = controller
	applied = false


## A deep copy of a CoreData (every dictionary and array duplicated).
static func copy_data(source: CoreData) -> CoreData:
	var copy: CoreData = CoreData.new()
	copy.ok = source.ok
	copy.errors = source.errors.duplicate()
	copy.root = source.root
	copy.components = source.components.duplicate(true)
	copy.error_codes = source.error_codes.duplicate(true)
	copy.code_order = source.code_order.duplicate()
	copy.machine = source.machine.duplicate(true)
	copy.probabilities = source.probabilities.duplicate(true)
	copy.procedures = source.procedures.duplicate(true)
	copy.interaction_types = source.interaction_types.duplicate()
	copy.doc_ids = source.doc_ids.duplicate()
	return copy


## Throws away every edit (a fresh copy of Config.core_data()).
func reset_edits() -> void:
	data = copy_data(Config.core_data())
	start_state = &"running"


# --- Probability edits (gameplay values, SPEC section 8) ----------------------------------------

func base_probability(code: String) -> float:
	return float(_section("base_probabilities").get(code, 0.0))


func mode_multiplier(mode: StringName) -> float:
	return float(_section("mode_multipliers").get(String(mode), 0.0))


func training_multiplier(code: String) -> float:
	return float(_section("training_multipliers").get(code, 1.0))


## clamp(base * mode multiplier * training multiplier, 0, 1), as the core computes it.
func probability_of(code: String, mode: StringName = Config.MODE_SANDBOX) -> float:
	return clampf(base_probability(code) * mode_multiplier(mode) * training_multiplier(code), 0.0, 1.0)


## The largest sum of per-event probabilities over the modes: an upper bound of what one machine
## event can draw (every code assumed eligible at once).
func max_event_probability() -> float:
	var worst: float = 0.0
	for mode: Variant in _section("mode_multipliers"):
		var total: float = 0.0
		for code: Variant in _section("base_probabilities"):
			total += probability_of(str(code), StringName(str(mode)))
		worst = maxf(worst, total)
	return worst


func set_base_probability(code: String, value: float) -> String:
	if not data.error_codes.has(code) or not _section("base_probabilities").has(code):
		return "unknown error code '%s'" % code
	if is_nan(value) or value < 0.0 or value > 1.0:
		return "a probability must be between 0 and 1"
	return _edit("base_probabilities", code, value)


func set_mode_multiplier(mode: StringName, value: float) -> String:
	if not _section("mode_multipliers").has(String(mode)):
		return "unknown game mode '%s'" % mode
	if is_nan(value) or is_inf(value) or value < 0.0:
		return "a multiplier must be a number >= 0"
	return _edit("mode_multipliers", String(mode), value)


func set_training_multiplier(code: String, value: float) -> String:
	if not data.error_codes.has(code):
		return "unknown error code '%s'" % code
	if is_nan(value) or is_inf(value) or value < 0.0:
		return "a multiplier must be a number >= 0"
	return _edit("training_multipliers", code, value)


# --- Conditions ---------------------------------------------------------------------------------

## gameplay_assumption: the sandbox may start the machine in any operating state of
## data/machine_states.json (a stopped or invalid start would contradict the safety flags and the
## fault state the new lane starts with).
func start_states() -> Array[StringName]:
	var result: Array[StringName] = []
	for state: Variant in data.machine.get("states", []):
		if state is Dictionary and str((state as Dictionary).get("kind", "")) == "operating":
			result.append(StringName(str((state as Dictionary).get("state_id", ""))))
	return result


func set_start_state(state: StringName) -> String:
	if not start_states().has(state):
		return "the sandbox can start only in an operating state (%s)" % ", ".join(PackedStringArray(start_states()))
	start_state = state
	return ""


## Restarts the lane on a fresh copy of the edited data (the new lane only).
func apply(seed_value: int, mode: StringName = Config.MODE_SANDBOX) -> String:
	if _controller == null or not is_instance_valid(_controller):
		return "no lane to apply the sandbox to"
	if not _section("mode_multipliers").has(String(mode)):
		return "unknown game mode '%s'" % mode
	if max_event_probability() > 1.0:
		return "the probabilities of one event would sum above 1"
	_applying = true
	_controller.start_lane(seed_value, mode, start_state, copy_data(data))
	_applying = false
	applied = true
	restarted.emit()
	return ""


# --- Faults and incidents -------------------------------------------------------------------------

func supported_codes() -> PackedStringArray:
	return FaultEffects.supported_codes()


func cause_ids(code: String) -> PackedStringArray:
	return FaultEffects.cause_ids(code) if supported_codes().has(code) else PackedStringArray()


func variant_count(code: String, cause_id: String) -> int:
	return FaultEffects.variants(code, cause_id).size() if supported_codes().has(code) else 0


## The named variants of a code's cause (FaultEffects variant ids, e.g. EJ "pin_at_top_bracket").
func variant_ids(code: String, cause_id: String) -> PackedStringArray:
	return FaultEffects.variant_ids(code, cause_id) if supported_codes().has(code) else PackedStringArray()


## A variant as the sandbox lists it: its id and its source tag (manual, field_experience,
## inferred, gameplay_assumption: FaultEffects variant_notes).
func variant_label(code: String, cause_id: String, variant_index: int) -> String:
	var id: String = FaultEffects.variant_id(code, cause_id, variant_index)
	var tag: String = str(FaultEffects.variant_note(code, cause_id, variant_index).get("source_tag", ""))
	var label: String = id if not id.is_empty() else "variant %d" % variant_index
	return label + (" (%s)" % tag.replace("_", " ") if not tag.is_empty() else "")


## force_fault by variant id (unique within a code).
func force_variant(code: String, variant_id: String) -> String:
	var found: Dictionary = FaultEffects.find_variant(code, variant_id) if supported_codes().has(code) else {}
	if found.is_empty():
		return "code %s has no variant '%s'" % [code, variant_id]
	return force_fault(code, str(found["cause_id"]), int(found["variant_index"]))


## inject_incident by variant id.
func inject_variant(code: String, variant_id: String) -> String:
	var found: Dictionary = FaultEffects.find_variant(code, variant_id) if supported_codes().has(code) else {}
	if found.is_empty():
		return "code %s has no variant '%s'" % [code, variant_id]
	return inject_incident(code, str(found["cause_id"]), int(found["variant_index"]))


## "" when the core can be asked for this code, cause and variant, else why not. An empty cause
## and variant -1 leave the choice to the core's seeded RNG.
func check_choice(code: String, cause_id: String = "", variant_index: int = -1) -> String:
	if not supported_codes().has(code):
		return "code %s is not supported yet (supported: %s)" % [code, ", ".join(supported_codes())]
	if cause_id.is_empty():
		return "" if variant_index < 0 else "pick a cause before a variant"
	if not cause_ids(code).has(cause_id):
		return "code %s has no modelled cause '%s'" % [code, cause_id]
	if variant_index >= variant_count(code, cause_id):
		return "cause %s/%s has no variant %d" % [code, cause_id, variant_index]
	return ""


## Machine cycling is a service test. Use a complete test rack, independent
## of the scored deck, and submit it directly to the controller. One forced
## draw consumes exactly one event, even with edited sandbox probabilities.
static func run_detector_test(lane: LaneController, code: String, cause_id: String = "", variant_index: int = -1) -> String:
	if not NexgenCycle.is_detector_test(code):
		return "select a detector test between 50 and 59"
	if lane.is_case_open() or lane.machine_state() not in [&"running", &"stopped_by_operator"]:
		return "clear existing errors and return to normal operation before a detector test"
	if not lane.begin_detector_test(1):
		return "the controller refused machine cycling diagnostics"
	if not lane.force_fault(code, cause_id, variant_index):
		lane.machine_input(1, &"diagnostic_mode_changed", {"mode": &"off", "enable_50_err": true})
		return "the controller refused the detector test"
	lane.machine_input(1, &"pins_settled", {"standing_mask": NexgenCycle.FULL_RACK})
	return ""


## Detector tests supply the next event. Other forced conditions wait for it.
func force_fault(code: String, cause_id: String = "", variant_index: int = -1) -> String:
	var problem: String = check_choice(code, cause_id, variant_index)
	if not problem.is_empty():
		return problem
	if _controller == null or not is_instance_valid(_controller):
		return "no lane"
	if NexgenCycle.is_detector_test(code):
		return run_detector_test(_controller, code, cause_id, variant_index)
	if not _controller.force_fault(code, cause_id, variant_index):
		return "the core refused to force %s" % code
	return ""


## Applied now if the core finds it eligible (SPEC section 9: same path as a random fault).
func inject_incident(code: String, cause_id: String = "", variant_index: int = -1) -> String:
	var problem: String = check_choice(code, cause_id, variant_index)
	if not problem.is_empty():
		return problem
	if _controller == null or not is_instance_valid(_controller):
		return "no lane"
	if NexgenCycle.is_detector_test(code):
		return run_detector_test(_controller, code, cause_id, variant_index)
	if not _controller.inject_incident(code, cause_id, variant_index):
		var reason: String = str(_controller.call(&"last_event_error")) if _controller.has_method(&"last_event_error") else ""
		if not reason.is_empty():
			return reason
		return "the core refused the incident: %s is not eligible in the current machine state" % code
	return ""


## Every switch reading the CPU sees (visible at every level).
func sensor_readings() -> Dictionary:
	if _controller == null or not is_instance_valid(_controller):
		return {}
	return _controller.sensor_readings()


func _section(key: String) -> Dictionary:
	var value: Variant = data.probabilities.get(key)
	if value is Dictionary:
		return value
	var created: Dictionary = {}
	data.probabilities[key] = created
	return created


## Applies one edit if the per-event sum stays <= 1 (SPEC section 8 step 3), else restores it.
func _edit(section: String, key: String, value: float) -> String:
	var values: Dictionary = _section(section)
	var had: bool = values.has(key)
	var old: Variant = values.get(key)
	values[key] = value
	if max_event_probability() > 1.0:
		if had:
			values[key] = old
		else:
			values.erase(key)
		return "refused: the probabilities of one event would sum above 1 (SPEC section 8)"
	return ""


func _on_lane_reset() -> void:
	applied = _applying
