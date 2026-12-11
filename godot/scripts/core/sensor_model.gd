class_name SensorModel
extends RefCounted
## Computes every switch/sensor reading (layer 2 of the three-layer rule). Nothing else writes a
## switch's sensor_state; repairs and causes only change root conditions, and the readings follow.
##
## Precedence, highest first:
##   (a) forced closed: the switch's own electrical_condition "shorted", or its wiring's
##       (registry components of kind "wiring" whose parent_id is the switch).
##       Documented for TS1 only: "the TS1 switch or its wiring to the Nexgen Controller is
##       shorted" makes the switch read made (GS-TS-47-902739-000 p.6-12, J1 item 3). Applying it
##       to every switch is a gameplay_assumption.
##   (b) forced open: own electrical "open_circuit"/"blown" or connection "disconnected", or the
##       wiring's electrical "open_circuit" or connection "disconnected". gameplay_assumption (an
##       open circuit fails the continuity check of p.6-7, so the CPU cannot see the switch made).
##   (c) mechanism rules (MECHANISM_RULES): only the documented J1 rules today.
##   (d) the last physically reported actuation (switch_changed from the scenes).
##   (e) the default reading (ComponentStore.default_reading).
## Rules are data-shaped Dictionaries using the common.schema.json predicate shape so they can
## move to data/ later.

const OPEN: String = "open"
const CLOSED: String = "closed"

## Mechanism rules: the switch reads `reading` while `when` holds.
const MECHANISM_RULES: Array[Dictionary] = [
	{
		"rule_id": "ts1_swing_shaft_obstructed",
		"switch_id": "table.switch_ts1",
		"reading": "closed",
		# p.6-12 J1 item 1: a pin, broken part or tool stuck in the table prevents rotation of the
		# swing shafts, so the rear pin holder swing shaft cannot return to horizontal and TS1 is
		# made. An obstruction value other than "none" stands for "something stuck".
		"when": {"component_id": "table.swing_shaft", "field": "obstruction", "op": "neq", "value": "none"},
		"source": {"doc_id": "GS-TS-47-902739-000", "page": "6-12", "section": "Section 6: Error Code Description and Causes", "pdf_page": 12},
	},
	{
		"rule_id": "ts1_mechanism_out_of_adjustment",
		"switch_id": "table.switch_ts1",
		"reading": "closed",
		# p.6-12 J1 item 2: the TS1 jam mechanism out of adjustment makes the switch during proper
		# rotation of the swing shafts.
		"when": {"component_id": "table.ts1_mechanism", "field": "mechanical_condition", "op": "eq", "value": "out_of_adjustment"},
		"source": {"doc_id": "GS-TS-47-902739-000", "page": "6-12", "section": "Section 6: Error Code Description and Causes", "pdf_page": 12},
	},
]

var _store: ComponentStore
## switch id -> Array of rule Dictionaries, in precedence order (forced closed, forced open,
## mechanism). Built once from the registry.
var _rules: Dictionary = {}
## switch id -> "open"/"closed": last actuation reported by switch_changed.
var _reported: Dictionary = {}


func _init(store: ComponentStore) -> void:
	_store = store
	for id: String in store.switch_ids():
		_rules[id] = _build_rules(id)
	for rule: Dictionary in MECHANISM_RULES:
		var switch_id: String = str(rule["switch_id"])
		if not _rules.has(switch_id):
			push_error("SensorModel: mechanism rule %s targets unknown switch %s" % [rule["rule_id"], switch_id])
			continue
		var list: Array = _rules[switch_id]
		list.append(rule)


## Every rule (forced and mechanism) that can drive `id`, in precedence order.
func rules_for(id: StringName) -> Array:
	return (_rules.get(String(id), []) as Array).duplicate(true)


## Rules for `id` whose condition holds right now, in precedence order.
func active_rules(id: StringName) -> Array:
	var result: Array = []
	for rule: Dictionary in _rules.get(String(id), []):
		if Predicate.evaluate(rule["when"], _store, null):
			result.append(rule.duplicate(true))
	return result


## Records a physically reported actuation (switch_changed) and recomputes the readings.
## Returns false when `id` is not a switch or sensor.
func report_switch(id: StringName, closed: bool) -> bool:
	if not _store.is_switch(id):
		return false
	_reported[String(id)] = CLOSED if closed else OPEN
	recompute()
	return true


## The reading `id` should have now (see the precedence above).
func reading_for(id: StringName) -> String:
	var active: Array = active_rules(id)
	if not active.is_empty():
		var top: Dictionary = active[0]
		return str(top["reading"])
	var key: String = String(id)
	if _reported.has(key):
		return str(_reported[key])
	return _store.default_reading(id)


## Writes every switch/sensor reading through ComponentStore.set_sensor_reading.
func recompute() -> void:
	for id: String in _store.switch_ids():
		_store.set_sensor_reading(id, reading_for(id))


## Last reported actuations, sorted (for snapshots and replay comparison).
func snapshot() -> Dictionary:
	var result: Dictionary = {}
	var keys: Array = _reported.keys()
	keys.sort()
	for key: Variant in keys:
		result[str(key)] = _reported[key]
	return result


func _build_rules(id: String) -> Array:
	var wiring: PackedStringArray = PackedStringArray()
	for child: String in _store.children_of(id):
		if _store.kind_of(child) == "wiring":
			wiring.append(child)
	var closed_any: Array = [_cond(id, "electrical_condition", "shorted")]
	var open_any: Array = [
		_cond(id, "electrical_condition", "open_circuit"),
		_cond(id, "electrical_condition", "blown"),
		_cond(id, "connection_status", "disconnected"),
	]
	for wire: String in wiring:
		closed_any.append(_cond(wire, "electrical_condition", "shorted"))
		open_any.append(_cond(wire, "electrical_condition", "open_circuit"))
		open_any.append(_cond(wire, "connection_status", "disconnected"))
	return [
		{
			"rule_id": "%s_forced_closed" % id,
			"switch_id": id,
			"reading": CLOSED,
			"when": {"any": closed_any},
			# p.6-12 J1 item 3 for TS1; gameplay_assumption for the other switches.
			"source": "gameplay_assumption",
		},
		{
			"rule_id": "%s_forced_open" % id,
			"switch_id": id,
			"reading": OPEN,
			"when": {"any": open_any},
			"source": "gameplay_assumption",
		},
	]


static func _cond(id: String, field: String, value: String) -> Dictionary:
	return {"component_id": id, "field": field, "op": "eq", "value": value}
