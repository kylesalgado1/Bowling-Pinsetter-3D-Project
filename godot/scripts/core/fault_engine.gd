class_name FaultEngine
extends RefCounted
## Fault probability system, SPEC section 8, implemented exactly:
##   1. Evaluate only on machine events, never per frame (the caller decides which events).
##   2. Eligible set = codes whose eligible_states include the current state, minus
##      diagnostic-only codes outside diagnostic mode, minus codes incompatible with active faults.
##   3. p_i = clamp(base_p_i * mode_multiplier [* training_multiplier], 0, 1). Validate
##      sum(p_i) <= 1; if larger, raise an error. Never normalise silently.
##   4. p_none = 1 - sum(p_i). Draw one u in [0, 1) from a seeded RNG and select by cumulative
##      distribution. At most one new fault per event.
## Then (SPEC section 10) choose a documented cause, and modify component state through
## FaultEffects. Random faults, developer-forced faults and customer incidents (SPEC section 9)
## all go through this one engine.
##
## Probabilities are gameplay values (data/probabilities/default.json), not Brunswick statistics.

const SUM_TOLERANCE: float = 1e-9
const REASON_UNKNOWN_CODE: String = "unknown_code"
const REASON_NOT_IN_STATE: String = "not_in_state"
const REASON_DIAGNOSTIC_ONLY: String = "diagnostic_only"
const REASON_INCOMPATIBLE_ACTIVE: String = "incompatible_active"
const REASON_NOT_MODELLED: String = "not_modelled"
const REASON_GENERATION_CONDITIONS: String = "generation_conditions"

## False when the probability config failed validation; evaluate() then refuses to draw.
var config_ok: bool = true
var config_errors: PackedStringArray = PackedStringArray()
var mode: StringName = &""
var rng_seed: int = 0
## Faults currently applied to the machine (hidden truth), in application order.
var active_faults: Array[ActiveFault] = []
## Why the last force_next call was refused ("" when accepted).
var last_error: String = ""

var _rng: RandomNumberGenerator = RandomNumberGenerator.new()
var _config: Dictionary = {}
var _codes: Dictionary = {}
var _order: PackedStringArray = PackedStringArray()
## What a draw can pick, and every cause that can be asked for by name.
var _effects: Dictionary = {}
var _named: Dictionary = {}
var _forced: Dictionary = {}


## probability_config, code_entries and effects default to data/probabilities/default.json, the
## error-code registry and FaultEffects; tests inject synthetic ones. code_entries keeps its
## insertion order as the data order.
func _init(data: CoreData, rng_seed_value: int, game_mode: StringName, probability_config: Dictionary = {}, code_entries: Dictionary = {}, effects: Dictionary = {}) -> void:
	rng_seed = rng_seed_value
	mode = game_mode
	_rng.seed = rng_seed_value
	_config = probability_config if not probability_config.is_empty() else data.probabilities
	if code_entries.is_empty():
		_codes = data.error_codes
		_order = data.code_order
	else:
		_codes = code_entries
		for code: Variant in code_entries:
			_order.append(str(code))
	_effects = effects if not effects.is_empty() else FaultEffects.table()
	_named = effects if not effects.is_empty() else FaultEffects.table(true)
	_validate_config()


## Codes in data order.
func codes() -> PackedStringArray:
	return _order.duplicate()


## Why `code` is NOT eligible now (empty = eligible). SPEC section 8 step 2, plus the engine's
## own guard that it never raises a code the DiagnosticEngine cannot derive.
func eligibility_reasons(code: String, machine_state: StringName, active: PackedStringArray, store: ComponentStore, safety: SafetyState) -> PackedStringArray:
	var reasons: PackedStringArray = PackedStringArray()
	if not _codes.has(code):
		reasons.append(REASON_UNKNOWN_CODE)
		return reasons
	var entry: Dictionary = _codes[code]
	var states: Variant = entry.get("eligible_states", [])
	if not (states is Array) or not (states as Array).has(String(machine_state)):
		reasons.append(REASON_NOT_IN_STATE)
	# p.6-9: codes 50-59 occur only in Machine Cycling diagnostics with "Enable 50 Err" = Y.
	if str(entry.get("type", "")) == "diagnostic_only" and not (safety.diagnostic_mode and safety.enable_50_err):
		reasons.append(REASON_DIAGNOSTIC_ONLY)
	if _incompatible(code, active):
		reasons.append(REASON_INCOMPATIBLE_ACTIVE)
	var sensor_conditions: Variant = entry.get("sensor_conditions", [])
	var derivable: bool = sensor_conditions is Array and not (sensor_conditions as Array).is_empty()
	if not derivable or not FaultEffects.is_modelled_in(_effects, code, entry):
		reasons.append(REASON_NOT_MODELLED)
	var generation: Variant = entry.get("generation_conditions", [])
	if generation is Array and not (generation as Array).is_empty():
		if not Predicate.evaluate_all(generation, store, safety):
			reasons.append(REASON_GENERATION_CONDITIONS)
	return reasons


## Codes with no eligibility reasons, in data order (SPEC section 8 step 2).
func eligible_codes(machine_state: StringName, active: PackedStringArray, store: ComponentStore, safety: SafetyState) -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	for code: String in _order:
		if eligibility_reasons(code, machine_state, active, store, safety).is_empty():
			result.append(code)
	return result


## SPEC section 8 step 3: clamp(base_p * mode_multiplier * training_multiplier, 0, 1).
## training_multiplier defaults to 1.0. Returns 0.0 for a code without a base probability.
func probability_of(code: String) -> float:
	var base: Dictionary = _dict(_config, "base_probabilities")
	if not base.has(code) or not _is_number(base[code]):
		return 0.0
	var mode_multipliers: Dictionary = _dict(_config, "mode_multipliers")
	var mode_value: Variant = mode_multipliers.get(String(mode), 0.0)
	var mode_multiplier: float = float(mode_value) if _is_number(mode_value) else 0.0
	var training: Dictionary = _dict(_config, "training_multipliers")
	var training_value: Variant = training.get(code, 1.0)
	var training_multiplier: float = float(training_value) if _is_number(training_value) else 1.0
	return clampf(float(base[code]) * mode_multiplier * training_multiplier, 0.0, 1.0)


## One evaluation on a machine event: a pending forced code if any, else eligibility + draw.
func evaluate(event: StringName, machine_state: StringName, active: PackedStringArray, store: ComponentStore, safety: SafetyState) -> FaultDraw:
	if not _forced.is_empty():
		return _evaluate_forced(event, machine_state, active, store, safety)
	if not config_ok:
		return _config_failure(event)
	return evaluate_codes(event, eligible_codes(machine_state, active, store, safety))


## SPEC section 8 steps 3-4 for an already-computed eligible list (public so the probability
## math can be tested with synthetic eligible sets).
func evaluate_codes(event: StringName, eligible: PackedStringArray) -> FaultDraw:
	var draw: FaultDraw = FaultDraw.new()
	draw.event = event
	draw.eligible = eligible.duplicate()
	if not config_ok:
		return _config_failure(event)
	var total: float = 0.0
	for code: String in eligible:
		var p_i: float = probability_of(code)
		draw.p[code] = p_i
		total += p_i
	draw.p_sum = total
	if total > 1.0 + SUM_TOLERANCE:
		draw.ok = false
		draw.error = "sum of eligible probabilities %.9f exceeds 1 (SPEC section 8 step 3: never normalise)" % total
		draw.p_none = 0.0
		push_error("FaultEngine: " + draw.error)
		return draw
	draw.p_none = maxf(0.0, 1.0 - total)
	# randi() covers [0, 2^32 - 1], so u is in [0, 1). randf() can return 1.0.
	draw.u = float(_rng.randi()) / 4294967296.0
	draw.code = select(draw.u, eligible, draw.p)
	if not draw.code.is_empty():
		_pick_cause_and_variant(draw, "", -1)
	return draw


## A manually staged incomplete clear begins at the failed restart.
## Never roll invalid state codes during ordinary bowling.
static func _scenario_state(code: String, state: StringName) -> StringName:
	return &"clearing" if state == &"running" and NexgenCycle.is_interruption(code) else state


## Cumulative selection: the first code whose cumulative probability exceeds u, or "" (none).
static func select(u: float, eligible: PackedStringArray, p: Dictionary) -> String:
	var cumulative: float = 0.0
	for code: String in eligible:
		cumulative += float(p.get(code, 0.0))
		if u < cumulative:
			return code
	return ""


## Developer hook: the next evaluate() returns this code (and cause/variant when given) without
## the probability draw, but still enforces eligibility. An empty cause_id or variant -1 is drawn
## from the seeded RNG. Returns false (last_error set) for an unknown code, cause or variant.
func force_next(code: String, cause_id: String = "", variant_index: int = -1) -> bool:
	last_error = _check_choice(code, cause_id, variant_index)
	if not last_error.is_empty():
		return false
	_forced = {"code": code, "cause_id": cause_id, "variant_index": variant_index}
	return true


## "" when the code, cause and variant exist (the checks of force_next / inject), else why not.
func check_choice(code: String, cause_id: String = "", variant_index: int = -1) -> String:
	return _check_choice(code, cause_id, variant_index)


func has_forced() -> bool:
	return not _forced.is_empty()


## Customer-incident path (SPEC section 9): same eligibility and apply path as random faults.
## On success the fault is applied and appended to active_faults.
func inject(code: String, cause_id: String, variant_index: int, machine_state: StringName, store: ComponentStore, safety: SafetyState) -> FaultDraw:
	var draw: FaultDraw = FaultDraw.new()
	draw.event = &"incident"
	draw.forced = true
	draw.origin = FaultDraw.ORIGIN_INCIDENT
	var problem: String = _check_choice(code, cause_id, variant_index)
	if not problem.is_empty():
		draw.ok = false
		draw.error = problem
		return draw
	var active: PackedStringArray = active_codes()
	draw.eligible = eligible_codes(machine_state, active, store, safety)
	draw.reasons = eligibility_reasons(code, _scenario_state(code, machine_state), active, store, safety)
	if not draw.reasons.is_empty():
		draw.ok = false
		draw.error = "incident code %s is not eligible: %s" % [code, ", ".join(draw.reasons)]
		return draw
	draw.code = code
	_pick_cause_and_variant(draw, cause_id, variant_index)
	apply(draw, store)
	return draw


## Applies the drawn cause variant to the store (root conditions only). Returns the ActiveFault,
## or null when the draw selected nothing or failed.
func apply(draw: FaultDraw, store: ComponentStore) -> ActiveFault:
	if not draw.ok or draw.code.is_empty():
		return null
	var causes: Dictionary = _named.get(draw.code, {})
	var variants: Array = causes.get(draw.cause_id, [])
	if draw.variant_index < 0 or draw.variant_index >= variants.size():
		push_error("FaultEngine: no effects for %s/%s variant %d" % [draw.code, draw.cause_id, draw.variant_index])
		return null
	var effects: Array = variants[draw.variant_index]
	for effect: Dictionary in effects:
		var id: StringName = StringName(str(effect["component_id"]))
		var field: StringName = StringName(str(effect["field"]))
		if not store.set_field(id, field, effect["value"]):
			push_error("FaultEngine: effect %s refused: %s" % [str(effect), store.last_error])
	var fault: ActiveFault = ActiveFault.new(draw.code, draw.cause_id, draw.variant_index, effects)
	active_faults.append(fault)
	return fault


func active_codes() -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	for fault: ActiveFault in active_faults:
		result.append(fault.code)
	return result


## The active fault for `code`, or null.
func active_fault_for(code: String) -> ActiveFault:
	for fault: ActiveFault in active_faults:
		if fault.code == code:
			return fault
	return null


## Removes and returns the active faults none of whose effects hold any more (gameplay_assumption:
## a fault is resolved once every root condition it changed is back to another value).
func resolve(store: ComponentStore) -> Array[ActiveFault]:
	var resolved: Array[ActiveFault] = []
	var remaining: Array[ActiveFault] = []
	for fault: ActiveFault in active_faults:
		if fault.any_effect_holds(store):
			remaining.append(fault)
		else:
			resolved.append(fault)
	active_faults = remaining
	return resolved


func snapshot() -> Dictionary:
	var faults: Array = []
	for fault: ActiveFault in active_faults:
		faults.append(fault.to_dict())
	return {
		"active_faults": faults,
		"config_ok": config_ok,
		"forced": _forced.duplicate(true),
		"mode": String(mode),
		"rng_seed": str(rng_seed),
		"rng_state": str(_rng.state),
	}


func _evaluate_forced(event: StringName, machine_state: StringName, active: PackedStringArray, store: ComponentStore, safety: SafetyState) -> FaultDraw:
	var forced: Dictionary = _forced
	_forced = {}
	var draw: FaultDraw = FaultDraw.new()
	draw.event = event
	draw.forced = true
	draw.origin = FaultDraw.ORIGIN_FORCED
	var code: String = str(forced["code"])
	draw.eligible = eligible_codes(machine_state, active, store, safety)
	draw.reasons = eligibility_reasons(code, _scenario_state(code, machine_state), active, store, safety)
	if not draw.reasons.is_empty():
		draw.ok = false
		draw.error = "forced code %s is not eligible: %s" % [code, ", ".join(draw.reasons)]
		return draw
	draw.code = code
	_pick_cause_and_variant(draw, str(forced["cause_id"]), int(forced["variant_index"]))
	return draw


## Cause: uniform over the entry's causes in data order; variant: uniform over that cause's
## FaultEffects variants (gameplay_assumption: the manual gives no cause frequencies). A given
## cause_id / variant_index skips its draw.
func _pick_cause_and_variant(draw: FaultDraw, cause_id: String, variant_index: int) -> void:
	var entry: Dictionary = _codes.get(draw.code, {})
	var causes: Array = []
	var available: Dictionary = _effects.get(draw.code, {})
	for cause: Dictionary in entry.get("causes", []):
		if available.has(str(cause["cause_id"])):
			causes.append(cause)
	if cause_id.is_empty():
		if causes.is_empty():
			draw.cause_id = ""
		else:
			var picked: Dictionary = causes[_rng.randi_range(0, causes.size() - 1)]
			draw.cause_id = str(picked.get("cause_id", ""))
	else:
		draw.cause_id = cause_id
	var pool: Dictionary = available if available.has(draw.cause_id) else _named.get(draw.code, {})
	var variants: Array = pool.get(draw.cause_id, [])
	if variant_index >= 0:
		draw.variant_index = variant_index
	elif variants.is_empty():
		draw.variant_index = -1
	else:
		draw.variant_index = _rng.randi_range(0, variants.size() - 1)


func _check_choice(code: String, cause_id: String, variant_index: int) -> String:
	if not _codes.has(code):
		return "unknown code '%s'" % code
	if cause_id.is_empty():
		return "" if variant_index < 0 else "a variant needs a cause_id"
	var entry: Dictionary = _codes[code]
	var known: bool = false
	for cause: Variant in entry.get("causes", []):
		if cause is Dictionary and str((cause as Dictionary).get("cause_id", "")) == cause_id:
			known = true
	if not known:
		return "code %s has no cause '%s'" % [code, cause_id]
	if not (_named.get(code, {}) as Dictionary).has(cause_id):
		return "cause %s/%s has no playable variant" % [code, cause_id]
	if variant_index >= 0:
		var code_effects: Dictionary = _named.get(code, {})
		var variants: Array = code_effects.get(cause_id, [])
		if variant_index >= variants.size():
			return "cause %s/%s has no variant %d" % [code, cause_id, variant_index]
	return ""


func _incompatible(code: String, active: PackedStringArray) -> bool:
	if active.has(code):
		return true
	# gameplay_assumption: two simultaneous faults may not change the same component.
	var mine: PackedStringArray = FaultEffects.component_ids_in(_effects, code)
	for other: String in active:
		for id: String in FaultEffects.component_ids_in(_effects, other):
			if mine.has(id):
				return true
	return false


func _config_failure(event: StringName) -> FaultDraw:
	var draw: FaultDraw = FaultDraw.new()
	draw.event = event
	draw.ok = false
	draw.error = "invalid probability config: %s" % "; ".join(config_errors)
	push_error("FaultEngine: " + draw.error)
	return draw


func _validate_config() -> void:
	var errors: PackedStringArray = PackedStringArray()
	for key: String in ["base_probabilities", "mode_multipliers", "training_multipliers"]:
		if not (_config.get(key) is Dictionary):
			errors.append("'%s' must be an object" % key)
	if errors.is_empty():
		var base: Dictionary = _config["base_probabilities"]
		for code: Variant in base:
			var value: Variant = base[code]
			if not _codes.has(str(code)):
				errors.append("base_probabilities: unknown code '%s'" % str(code))
			elif not _is_number(value) or float(value) < 0.0 or float(value) > 1.0:
				errors.append("base_probabilities[%s] must be a number in [0, 1], got %s" % [str(code), str(value)])
		for code: String in _order:
			if not base.has(code):
				errors.append("base_probabilities: missing code '%s'" % code)
		var modes: Dictionary = _config["mode_multipliers"]
		for mode_name: Variant in modes:
			var value: Variant = modes[mode_name]
			if not _is_number(value) or float(value) < 0.0:
				errors.append("mode_multipliers[%s] must be a number >= 0, got %s" % [str(mode_name), str(value)])
		if not modes.has(String(mode)):
			errors.append("unknown mode '%s'" % mode)
		var training: Dictionary = _config["training_multipliers"]
		for code: Variant in training:
			var value: Variant = training[code]
			if not _codes.has(str(code)):
				errors.append("training_multipliers: unknown code '%s'" % str(code))
			elif not _is_number(value) or float(value) < 0.0:
				errors.append("training_multipliers[%s] must be a number >= 0, got %s" % [str(code), str(value)])
	config_errors = errors
	config_ok = errors.is_empty()
	for message: String in errors:
		push_error("FaultEngine config: " + message)


static func _is_number(value: Variant) -> bool:
	return value is float or value is int


static func _dict(source: Dictionary, key: String) -> Dictionary:
	var value: Variant = source.get(key)
	return value if value is Dictionary else {}
