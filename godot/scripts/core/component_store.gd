class_name ComponentStore
extends RefCounted
## Per-component state for every registry component (SPEC section 6).
##
## Three-layer rule (docs/adr/0003, 0004):
## 1. Root conditions (obstruction, mechanical_condition, electrical_condition, connection_status)
##    change only through set_field, called by FaultEngine (a documented cause) and by validated
##    repair interactions (RepairValidator).
## 2. sensor_state of a switch/sensor is written only by SensorModel via set_sensor_reading.
## 3. fault_status is derived here from the root conditions and never written directly.
##
## The value domains below are gameplay_assumption (fixed by docs/adr/0004) and are what the
## data predicates and the fault effects rely on.

signal component_state_changed(id: StringName, field: StringName, value: Variant)

const FIELD_POSITION: StringName = &"position"
const FIELD_ROTATION: StringName = &"rotation"
const FIELD_OPERATIONAL_STATUS: StringName = &"operational_status"
const FIELD_SENSOR_STATE: StringName = &"sensor_state"
const FIELD_OBSTRUCTION: StringName = &"obstruction"
const FIELD_MECHANICAL: StringName = &"mechanical_condition"
const FIELD_ELECTRICAL: StringName = &"electrical_condition"
const FIELD_CONNECTION: StringName = &"connection_status"
const FIELD_FAULT_STATUS: StringName = &"fault_status"

## SPEC section 6 fields, the common.schema.json component_field enum, in schema order.
const FIELDS: Array[StringName] = [
	FIELD_POSITION, FIELD_ROTATION, FIELD_OPERATIONAL_STATUS, FIELD_SENSOR_STATE,
	FIELD_OBSTRUCTION, FIELD_MECHANICAL, FIELD_ELECTRICAL, FIELD_CONNECTION, FIELD_FAULT_STATUS,
]
## The root-condition fields: an abnormal value makes the component faulty.
const ROOT_FIELDS: Array[StringName] = [
	FIELD_OBSTRUCTION, FIELD_MECHANICAL, FIELD_ELECTRICAL, FIELD_CONNECTION,
]
## Enumerated domains (gameplay_assumption, docs/adr/0004). First = default.
const DOMAINS: Dictionary = {
	&"operational_status": ["idle", "running", "stopped", "failed"],
	&"sensor_state": ["open", "closed"],
	&"obstruction": ["none", "pin", "ball", "tool", "broken_part", "foreign_object"],
	&"mechanical_condition": ["ok", "out_of_adjustment", "worn", "broken", "binding", "loose"],
	&"electrical_condition": ["ok", "shorted", "open_circuit", "blown", "overloaded"],
	&"connection_status": ["connected", "disconnected", "loose"],
	&"fault_status": ["none", "faulty"],
}
## The normal value of each root field; anything else means the component is faulty.
const NORMAL: Dictionary = {
	&"obstruction": "none",
	&"mechanical_condition": "ok",
	&"electrical_condition": "ok",
	&"connection_status": "connected",
}
## Registry kinds whose sensor_state is meaningful.
const SWITCH_KINDS: PackedStringArray = ["switch", "sensor"]
## Default switch readings that differ from "open" (gameplay_assumption: the machine starts
## running with the table home and the sweep up, waiting for a ball):
## - table.switch_a closed: A is closed exactly when the table is home (Table 6-2, p.6-6).
## - sweep.switch_sm closed: SM is made with the sweep forward (p.6-12, 90-95 cause 2); a
##   restart guard in data/machine_states.json needs A and SM made (gameplay_assumption, ADR 0003), so a running machine has both made.
## - table.switch_st closed when tongs are open (OSM p.2-11, Fig. 2-9).
## - sweep.switch_g open: G is open with the sweep up, "waiting for a ball" (p.6-10).
## - safety_controller.rear_door_interlock, safety_controller.masking_unit_interlock closed: an
##   interlock switch has continuity with the door closed / the masking unit down (GS-X OM
##   bb_om_47_902005_gbr p.8 a-b, functional checks); the machine runs with every guard in place.
## Every other switch or sensor defaults to open (safety_controller.safety_photosensor open = beam
## not interrupted, gameplay_assumption on the polarity).
const DEFAULT_CLOSED_SWITCHES: PackedStringArray = ["table.switch_a", "table.switch_st", "sweep.switch_sm", "safety_controller.rear_door_interlock", "safety_controller.masking_unit_interlock"]

## Last refusal reason of set_field / set_sensor_reading (for callers and tests).
var last_error: String = ""
## Grows with every change of a field other than a switch's reading. Whatever follows from the
## conditions of the parts alone needs to be worked out again only after it has changed.
var conditions: int = 0

var _registry: Dictionary = {}
var _state: Dictionary = {}
var _ids: PackedStringArray = PackedStringArray()
## The switches and sensors among _ids, sorted, and the same as a set. The registry never changes.
var _switch_ids: PackedStringArray = PackedStringArray()
var _switches: Dictionary = {}


func _init(registry: Dictionary) -> void:
	_registry = registry
	var ids: Array = registry.keys()
	ids.sort()
	for id_variant: Variant in ids:
		var id: String = str(id_variant)
		_ids.append(id)
		if SWITCH_KINDS.has(kind_of(id)):
			_switch_ids.append(id)
			_switches[id] = true
		_state[id] = _default_state(id)


## Every registry id, sorted.
func ids() -> PackedStringArray:
	return _ids.duplicate()


func has_component(id: StringName) -> bool:
	return _state.has(String(id))


## Registry kind ("switch", "shaft", "wiring", ...) or "" for an unknown id.
func kind_of(id: StringName) -> String:
	var entry: Dictionary = _registry.get(String(id), {})
	return str(entry.get("kind", ""))


func subsystem_of(id: StringName) -> String:
	var entry: Dictionary = _registry.get(String(id), {})
	return str(entry.get("subsystem", ""))


## Registry parent id or "" (root components have parent_id null).
func parent_of(id: StringName) -> String:
	var entry: Dictionary = _registry.get(String(id), {})
	var parent: Variant = entry.get("parent_id")
	return parent if parent is String else ""


## Ids whose registry parent is `id`, sorted.
func children_of(id: StringName) -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	for child: String in _ids:
		if parent_of(child) == String(id):
			result.append(child)
	return result


func is_switch(id: StringName) -> bool:
	return _switches.has(String(id))


## Every switch/sensor id, sorted.
func switch_ids() -> PackedStringArray:
	return _switch_ids.duplicate()


## Field value, or null for an unknown id/field (with push_error: callers must use valid ids).
func get_field(id: StringName, field: StringName) -> Variant:
	var key: String = String(id)
	if not _state.has(key):
		push_error("ComponentStore: unknown component '%s'" % key)
		return null
	if not FIELDS.has(field):
		push_error("ComponentStore: unknown field '%s'" % field)
		return null
	var entry: Dictionary = _state[key]
	return entry[field]


## Changes one field. Refuses unknown ids/fields, values outside the domain, sensor_state (only
## SensorModel writes readings) and fault_status (derived). Emits only on a real change.
func set_field(id: StringName, field: StringName, value: Variant) -> bool:
	last_error = ""
	var key: String = String(id)
	if not _state.has(key):
		return _refuse("unknown component '%s'" % key)
	if not FIELDS.has(field):
		return _refuse("unknown field '%s'" % field)
	if field == FIELD_SENSOR_STATE:
		return _refuse("sensor_state is computed by SensorModel; it cannot be set directly")
	if field == FIELD_FAULT_STATUS:
		return _refuse("fault_status is derived from the root conditions; it cannot be set")
	var normalized: Variant = _normalize(field, value)
	if normalized == null:
		return _refuse("value %s is outside the domain of %s" % [str(value), field])
	_write(key, field, normalized)
	if ROOT_FIELDS.has(field):
		_update_fault_status(key)
	return true


## Writes a switch reading. Only SensorModel calls this (three-layer rule).
func set_sensor_reading(id: StringName, reading: String) -> bool:
	last_error = ""
	var key: String = String(id)
	if not _state.has(key):
		return _refuse("unknown component '%s'" % key)
	if not is_switch(key):
		return _refuse("'%s' is not a switch or sensor" % key)
	if reading != "open" and reading != "closed":
		return _refuse("reading must be 'open' or 'closed', got '%s'" % reading)
	_write(key, FIELD_SENSOR_STATE, reading)
	return true


## The default reading of a switch before any actuation is reported (see DEFAULT_CLOSED_SWITCHES).
func default_reading(id: StringName) -> String:
	if not is_switch(id):
		return ""
	return "closed" if DEFAULT_CLOSED_SWITCHES.has(String(id)) else "open"


## True when the field holds its normal value (root fields only).
func is_normal(id: StringName, field: StringName) -> bool:
	return values_equal(get_field(id, field), NORMAL.get(field, ""))


## Deterministic copy: {id: {field: value}} with sorted ids and sorted fields.
func snapshot() -> Dictionary:
	var result: Dictionary = {}
	for id: String in _ids:
		var entry: Dictionary = _state[id]
		var fields: Dictionary = {}
		# StringName sorts by identity, not alphabetically: sort the names as Strings.
		var names: PackedStringArray = PackedStringArray()
		for name: Variant in entry:
			names.append(str(name))
		names.sort()
		for name: String in names:
			fields[name] = entry[StringName(name)]
		result[id] = fields
	return result


func _default_state(id: String) -> Dictionary:
	return {
		FIELD_POSITION: "",
		FIELD_ROTATION: 0.0,
		FIELD_OPERATIONAL_STATUS: "idle",
		FIELD_SENSOR_STATE: default_reading(id),
		FIELD_OBSTRUCTION: "none",
		FIELD_MECHANICAL: "ok",
		FIELD_ELECTRICAL: "ok",
		FIELD_CONNECTION: "connected",
		FIELD_FAULT_STATUS: "none",
	}


func _normalize(field: StringName, value: Variant) -> Variant:
	if field == FIELD_ROTATION:
		if value is float or value is int:
			return float(value)
		return null
	if not (value is String or value is StringName):
		return null
	var text: String = str(value)
	if field == FIELD_POSITION:
		return text
	var domain: Array = DOMAINS[field]
	return text if domain.has(text) else null


func _write(key: String, field: StringName, value: Variant) -> void:
	var entry: Dictionary = _state[key]
	if values_equal(entry[field], value):
		return
	entry[field] = value
	if field != FIELD_SENSOR_STATE:
		conditions += 1
	component_state_changed.emit(StringName(key), field, value)


func _update_fault_status(key: String) -> void:
	var entry: Dictionary = _state[key]
	var faulty: bool = false
	for field: StringName in ROOT_FIELDS:
		if not values_equal(entry[field], NORMAL[field]):
			faulty = true
	_write(key, FIELD_FAULT_STATUS, "faulty" if faulty else "none")


func _refuse(reason: String) -> bool:
	last_error = reason
	return false


## Type-safe equality: mixed-type == aborts GDScript, so compare only like with like.
static func values_equal(a: Variant, b: Variant) -> bool:
	var a_text: bool = a is String or a is StringName
	var b_text: bool = b is String or b is StringName
	if a_text and b_text:
		return str(a) == str(b)
	var a_num: bool = a is int or a is float
	var b_num: bool = b is int or b is float
	if a_num and b_num:
		return is_equal_approx(float(a), float(b))
	if a is bool and b is bool:
		return bool(a) == bool(b)
	return false
