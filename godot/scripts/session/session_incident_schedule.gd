class_name SessionIncidentSchedule
extends RefCounted
## Customer-caused incidents for Bowling Center Operations (SPEC section 9, section 20).
##
## An incident is applied through LaneController.inject_incident, which uses the same eligibility
## and apply path as a random fault (ADR 0001): the core decides whether it is eligible and what it
## changes; the diagnostic engine derives the code from the component state. This class only
## decides WHEN a customer causes one and WHICH documented cause it is.
##
## SPEC section 9: "An incident maps to an error code only when the mechanical link is justified."
## The catalog therefore holds only incidents whose code is supported (FaultEffects.supported_codes,
## the full generate -> diagnose -> repair -> verify -> recover chain is tested) and whose effect is
## one of the cause variants FaultEffects cites. Each one's cause is documented (GS-TS-47-902739-000
## p.6-12); that a CUSTOMER's delivery causes it is a gameplay_assumption ("link"). Causes that a
## delivery cannot plausibly cause (a shorted wire, a defective board, a loose belt) are not here.
## - pin_lodged_in_table (J1 item 1: "a pin, broken part or tool" stuck in the table).
## - ball_stuck_in_accelerator (BA item 1: "Ball or pin stuck in accelerator"; Kyle,
##   field_experience: a ball jams in the ball return after entering the machinery).
## - pin_in_accelerator (BA item 1, a pin from the pit carried into the ball return path).
## - pin_caught_in_elevator (EJ item 2: "Pin caught in the elevator preventing rotation of the
##   shovels"; Kyle, field_experience: jammed at the bottom of the elevator).
## - pin_jam_at_shark (EL item 1: "Pin jam at the Shark assembly pin guides").
##
## Timing (gameplay_assumption, not a Brunswick fact): the next incident is due after a number of
## scored deliveries drawn uniformly from [MIN_DELIVERIES, MAX_DELIVERIES] by a RandomNumberGenerator
## seeded from the session seed (separate from the core's RNG, so the core's fault draws are not
## shifted). A due incident the core refuses (not eligible now, for example while the machine is
## already stopped) stays due and is tried again after the next delivery.
##
## The incident id names the cause, so it is hidden data: visible_state() reports counts only.

## gameplay_assumption: scored deliveries between two customer incidents.
const MIN_DELIVERIES: int = 8
const MAX_DELIVERIES: int = 20
const SEED_SALT: String = "customer_incidents"
const STATE_VERSION: int = 1

## Candidate incidents. "effect" selects the FaultEffects variant of the cause by its root
## condition, so no variant index is hard-coded here.
const CATALOG: Array[Dictionary] = [
	{
		"incident_id": "pin_lodged_in_table",
		"description": "A pin thrown about by a customer's delivery is stuck in the table.",
		"code": "J1",
		"cause_id": "foreign_object",
		"effect": {"component_id": "table.swing_shaft", "field": "obstruction", "value": "pin"},
		"link": "gameplay_assumption",
	},
	{
		"incident_id": "ball_stuck_in_accelerator",
		"description": "A customer's ball jams in the ball accelerator on its way back.",
		"code": "BA",
		"cause_id": "stuck_object",
		"effect": {"component_id": "ball_accelerator.assembly", "field": "obstruction", "value": "ball"},
		"link": "gameplay_assumption",
	},
	{
		"incident_id": "pin_in_accelerator",
		"description": "A pin knocked into the ball return path sticks in the ball accelerator.",
		"code": "BA",
		"cause_id": "stuck_object",
		"effect": {"component_id": "ball_accelerator.assembly", "field": "obstruction", "value": "pin"},
		"link": "gameplay_assumption",
	},
	{
		"incident_id": "pin_caught_in_elevator",
		"description": "A pin from a customer's delivery is caught at the bottom of the elevator.",
		"code": "EJ",
		"cause_id": "pin_caught",
		"effect": {"component_id": "elevator.assembly", "field": "obstruction", "value": "pin"},
		"link": "gameplay_assumption",
	},
	{
		"incident_id": "pin_jam_at_shark",
		"description": "Pins from a customer's delivery jam at the shark assembly's pin guides.",
		"code": "EL",
		"cause_id": "shark_jam",
		"effect": {"component_id": "shark.pin_guide", "field": "obstruction", "value": "pin"},
		"link": "gameplay_assumption",
	},
]

var deliveries_since: int = 0
var next_at: int = 0
var injected_count: int = 0
var refused_count: int = 0

var _rng: RandomNumberGenerator = RandomNumberGenerator.new()


func _init(seed_value: int = 0) -> void:
	_rng.seed = hash([seed_value, SEED_SALT])
	next_at = _draw_gap()


## The catalog entries the core can apply now: supported code, documented cause, matching variant.
## Each result carries the resolved "variant_index" and the cause's citation ("cause_source").
static func available() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var supported: PackedStringArray = FaultEffects.supported_codes()
	for entry: Dictionary in CATALOG:
		var code: String = str(entry["code"])
		var cause_id: String = str(entry["cause_id"])
		if not supported.has(code) or not FaultEffects.cause_ids(code).has(cause_id):
			continue
		var index: int = _variant_index(code, cause_id, entry["effect"] as Dictionary)
		if index < 0:
			continue
		var resolved: Dictionary = entry.duplicate(true)
		resolved["variant_index"] = index
		resolved["cause_source"] = FaultEffects.source_of(code, cause_id)
		result.append(resolved)
	return result


## Called once per scored delivery. Returns the incident to inject now, or {} when none is due.
func on_delivery() -> Dictionary:
	deliveries_since += 1
	if deliveries_since < next_at:
		return {}
	var candidates: Array[Dictionary] = available()
	if candidates.is_empty():
		return {}
	return candidates[_rng.randi_range(0, candidates.size() - 1)]


## The due incident was applied by the core: schedule the next one.
func mark_injected() -> void:
	injected_count += 1
	deliveries_since = 0
	next_at = _draw_gap()


## The core refused the due incident: it stays due.
func mark_refused() -> void:
	refused_count += 1


## Counts only (the incident id would reveal the cause).
func visible_state() -> Dictionary:
	return {"incidents": injected_count}


## Serializable state. The RNG state and seed are 64-bit, so they are stored as text (JSON numbers
## are doubles).
func to_dict() -> Dictionary:
	return {
		"version": STATE_VERSION,
		"deliveries_since": deliveries_since,
		"next_at": next_at,
		"injected_count": injected_count,
		"refused_count": refused_count,
		"rng_seed": str(_rng.seed),
		"rng_state": str(_rng.state),
	}


## "" when `state` is a valid to_dict() result, else why not. Changes nothing.
static func check_dict(state: Variant) -> String:
	if not (state is Dictionary):
		return "the incident schedule is not an object"
	var d: Dictionary = state
	if int(d.get("version", 0)) != STATE_VERSION:
		return "unknown incident schedule version %s" % str(d.get("version"))
	for key: String in ["deliveries_since", "next_at", "injected_count", "refused_count"]:
		var value: Variant = d.get(key)
		if not (value is int or value is float) or float(value) < 0.0:
			return "incident schedule '%s' must be a number >= 0" % key
	for key: String in ["rng_seed", "rng_state"]:
		var text: Variant = d.get(key)
		if not (text is String) or not (text as String).is_valid_int():
			return "incident schedule '%s' must be an integer string" % key
	return ""


static func from_dict(state: Dictionary) -> SessionIncidentSchedule:
	var schedule: SessionIncidentSchedule = SessionIncidentSchedule.new()
	schedule.deliveries_since = int(state["deliveries_since"])
	schedule.next_at = int(state["next_at"])
	schedule.injected_count = int(state["injected_count"])
	schedule.refused_count = int(state["refused_count"])
	schedule._rng.seed = str(state["rng_seed"]).to_int()
	schedule._rng.state = str(state["rng_state"]).to_int()
	return schedule


func _draw_gap() -> int:
	return _rng.randi_range(MIN_DELIVERIES, MAX_DELIVERIES)


static func _variant_index(code: String, cause_id: String, effect: Dictionary) -> int:
	var variants: Array = FaultEffects.variants(code, cause_id)
	for i: int in variants.size():
		for change: Variant in variants[i]:
			if not (change is Dictionary):
				continue
			var c: Dictionary = change
			if str(c.get("component_id", "")) == str(effect["component_id"]) and str(c.get("field", "")) == str(effect["field"]) and str(c.get("value", "")) == str(effect["value"]):
				return i
	return -1
