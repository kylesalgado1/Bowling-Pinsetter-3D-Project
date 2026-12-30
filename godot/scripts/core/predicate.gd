class_name Predicate
extends RefCounted
## Evaluates the predicate shape of data/schemas/common.schema.json#/$defs/predicate:
##   {"component_id", "field", "op", "value"}   op in eq/neq/lt/lte/gt/gte
##   {"safety_flag", "value": bool}
##   {"all": [predicate, ...]}  /  {"any": [predicate, ...]}
## lt/lte/gt/gte are numeric. Unknown components, fields, flags or shapes are data errors:
## the predicate is false and push_error reports it.

const OPS: PackedStringArray = ["eq", "neq", "lt", "lte", "gt", "gte"]


## Only the repair validator opts into the simulator's STOP shortcut.
## Practice can also waive safety flags. Nested component checks still apply.
static func evaluate(pred: Dictionary, store: ComponentStore, safety: SafetyState, practice_safety: bool = false, service: bool = false) -> bool:
	if pred.has("all"):
		var all_items: Variant = pred["all"]
		if not (all_items is Array) or (all_items as Array).is_empty():
			push_error("Predicate: 'all' must be a non-empty array: %s" % str(pred))
			return false
		for item: Variant in all_items:
			if not _evaluate_item(item, store, safety, practice_safety, service):
				return false
		return true
	if pred.has("any"):
		var any_items: Variant = pred["any"]
		if not (any_items is Array) or (any_items as Array).is_empty():
			push_error("Predicate: 'any' must be a non-empty array: %s" % str(pred))
			return false
		for item: Variant in any_items:
			if _evaluate_item(item, store, safety, practice_safety, service):
				return true
		return false
	if pred.has("safety_flag"):
		return _evaluate_safety(pred, safety, practice_safety, service)
	if pred.has("component_id"):
		return _evaluate_component(pred, store)
	push_error("Predicate: unknown predicate shape %s" % str(pred))
	return false


## All of a list of predicates (an empty list holds).
static func evaluate_all(preds: Array, store: ComponentStore, safety: SafetyState, practice_safety: bool = false, service: bool = false) -> bool:
	for item: Variant in preds:
		if not _evaluate_item(item, store, safety, practice_safety, service):
			return false
	return true


## Component ids a predicate reads, in order of appearance (for tests and data checks).
static func component_ids(pred: Dictionary) -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	_collect_ids(pred, result)
	return result


static func _collect_ids(pred: Dictionary, result: PackedStringArray) -> void:
	for key: String in ["all", "any"]:
		var items: Variant = pred.get(key)
		if items is Array:
			for item: Variant in items:
				if item is Dictionary:
					_collect_ids(item, result)
	if pred.has("component_id"):
		var id: String = str(pred["component_id"])
		if not result.has(id):
			result.append(id)


static func _evaluate_item(item: Variant, store: ComponentStore, safety: SafetyState, practice_safety: bool, service: bool) -> bool:
	if not (item is Dictionary):
		push_error("Predicate: item is not an object: %s" % str(item))
		return false
	return evaluate(item, store, safety, practice_safety, service)


static func _evaluate_safety(pred: Dictionary, safety: SafetyState, practice_safety: bool, service: bool) -> bool:
	var flag: StringName = StringName(str(pred["safety_flag"]))
	var expected: Variant = pred.get("value")
	if not (expected is bool):
		push_error("Predicate: safety_flag value must be a bool: %s" % str(pred))
		return false
	if safety == null:
		push_error("Predicate: safety flag '%s' needs a SafetyState" % flag)
		return false
	if not SafetyState.is_flag(flag):
		push_error("Predicate: unknown safety flag '%s'" % flag)
		return false
	# In the game either lane stop is enough for servicing. Preserve the
	# actual switches, power and lock for sensors, verification and replay.
	if service and expected and safety.stopped_for_service() and flag in [
			SafetyState.FLAG_STOP_RUN_AT_STOP, SafetyState.FLAG_MAIN_POWER_OFF, SafetyState.FLAG_MAIN_POWER_LOCKED_OUT]:
		return true
	return practice_safety or safety.get_flag(flag) == bool(expected)


static func _evaluate_component(pred: Dictionary, store: ComponentStore) -> bool:
	var id: StringName = StringName(str(pred["component_id"]))
	var field: StringName = StringName(str(pred.get("field", "")))
	var op: String = str(pred.get("op", ""))
	if store == null or not store.has_component(id):
		push_error("Predicate: unknown component '%s'" % id)
		return false
	if not ComponentStore.FIELDS.has(field):
		push_error("Predicate: unknown field '%s'" % field)
		return false
	if not OPS.has(op):
		push_error("Predicate: unknown op '%s'" % op)
		return false
	if not pred.has("value"):
		push_error("Predicate: missing value: %s" % str(pred))
		return false
	return compare(store.get_field(id, field), op, pred["value"])


## Applies op to (actual, expected). eq/neq compare like types only (String/StringName as text,
## int/float as numbers, bool); lt..gte are numeric and false for non-numbers.
static func compare(actual: Variant, op: String, expected: Variant) -> bool:
	match op:
		"eq":
			return ComponentStore.values_equal(actual, expected)
		"neq":
			return not ComponentStore.values_equal(actual, expected)
	var numeric: bool = (actual is int or actual is float) and (expected is int or expected is float)
	if not numeric:
		return false
	var a: float = float(actual)
	var b: float = float(expected)
	match op:
		"lt":
			return a < b
		"lte":
			return a <= b
		"gt":
			return a > b
		"gte":
			return a >= b
	return false
