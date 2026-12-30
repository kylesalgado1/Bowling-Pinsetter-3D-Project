extends GutTest
## Predicate evaluates the common.schema.json predicate shape against store and safety state.

var store: ComponentStore
var safety: SafetyState


func before_each() -> void:
	store = ComponentStore.new(CoreTestSupport.data().components)
	safety = SafetyState.new()


func _cmp(field: String, op: String, value: Variant, id: String = "table.swing_shaft") -> Dictionary:
	return {"component_id": id, "field": field, "op": op, "value": value}


func test_eq_and_neq_on_text_fields() -> void:
	assert_true(Predicate.evaluate(_cmp("obstruction", "eq", "none"), store, safety))
	assert_false(Predicate.evaluate(_cmp("obstruction", "neq", "none"), store, safety))
	store.set_field(&"table.swing_shaft", &"obstruction", "pin")
	assert_true(Predicate.evaluate(_cmp("obstruction", "eq", "pin"), store, safety))
	assert_true(Predicate.evaluate(_cmp("obstruction", "neq", "none"), store, safety))


func test_numeric_ops() -> void:
	store.set_field(&"table.swing_shaft", &"rotation", 10.0)
	assert_true(Predicate.evaluate(_cmp("rotation", "eq", 10), store, safety), "int and float compare numerically")
	assert_true(Predicate.evaluate(_cmp("rotation", "lt", 11), store, safety))
	assert_false(Predicate.evaluate(_cmp("rotation", "lt", 10), store, safety))
	assert_true(Predicate.evaluate(_cmp("rotation", "lte", 10), store, safety))
	assert_true(Predicate.evaluate(_cmp("rotation", "gt", 9.5), store, safety))
	assert_false(Predicate.evaluate(_cmp("rotation", "gt", 10), store, safety))
	assert_true(Predicate.evaluate(_cmp("rotation", "gte", 10.0), store, safety))


func test_numeric_ops_on_text_are_false_and_mixed_eq_is_false() -> void:
	assert_false(Predicate.evaluate(_cmp("obstruction", "lt", 1), store, safety))
	assert_false(Predicate.evaluate(_cmp("obstruction", "eq", 0), store, safety), "no mixed-type equality")
	assert_true(Predicate.evaluate(_cmp("obstruction", "neq", 0), store, safety))


func test_sensor_state_predicate() -> void:
	assert_true(Predicate.evaluate(_cmp("sensor_state", "eq", "closed", "table.switch_a"), store, safety))
	assert_true(Predicate.evaluate(_cmp("sensor_state", "eq", "open", "table.switch_ts1"), store, safety))


func test_practice_waives_only_safety_flags_inside_a_repair_condition() -> void:
	var condition := {"all": [
		{"any": [{"safety_flag": "mechanic_stop_switch_off", "value": true},
			{"safety_flag": "stop_run_at_stop", "value": true}]},
		_cmp("obstruction", "eq", "pin"),
	]}
	assert_false(Predicate.evaluate(condition, store, safety, true), "the obstruction must exist")
	store.set_field(&"table.swing_shaft", &"obstruction", "pin")
	assert_true(Predicate.evaluate(condition, store, safety, true))
	assert_false(Predicate.evaluate(condition, store, safety), "a practice check never changes the switches")


func test_service_shortcut_is_local_to_the_prerequisite_check() -> void:
	var assembly := _cmp("obstruction", "eq", "pin")
	var condition := {"all": [
		{"safety_flag": "stop_run_at_stop", "value": true},
		{"safety_flag": "main_power_off", "value": true},
		{"safety_flag": "main_power_locked_out", "value": true},
		{"any": [assembly, _cmp("obstruction", "eq", "ball")]},
	]}
	safety.set_flag(SafetyState.FLAG_MECHANIC_STOP_SWITCH_OFF, true)
	assert_false(Predicate.evaluate(condition, store, safety, false, true), "the physical precondition still applies")
	store.set_field(&"table.swing_shaft", &"obstruction", "pin")
	var original := safety.snapshot()
	assert_true(Predicate.evaluate(condition, store, safety, false, true))
	assert_false(Predicate.evaluate(condition, store, safety), "regular predicates still read the actual switches")
	assert_eq(safety.snapshot(), original)
	safety.set_diagnostics(true, false)
	assert_false(Predicate.evaluate(condition, store, safety, false, true))


func test_safety_flags() -> void:
	var stop: Dictionary = {"safety_flag": "stop_run_at_stop", "value": true}
	assert_false(Predicate.evaluate(stop, store, safety))
	safety.set_flag(SafetyState.FLAG_STOP_RUN_AT_STOP, true)
	assert_true(Predicate.evaluate(stop, store, safety))
	assert_true(Predicate.evaluate({"safety_flag": "mechanic_stop_switch_off", "value": false}, store, safety))


func test_all_and_any_nest() -> void:
	var isolated: Dictionary = {"any": [
		{"safety_flag": "mechanic_stop_switch_off", "value": true},
		{"safety_flag": "stop_run_at_stop", "value": true},
	]}
	var both: Dictionary = {"all": [isolated, _cmp("obstruction", "eq", "none")]}
	assert_false(Predicate.evaluate(both, store, safety))
	safety.set_flag(SafetyState.FLAG_MECHANIC_STOP_SWITCH_OFF, true)
	assert_true(Predicate.evaluate(both, store, safety))
	store.set_field(&"table.swing_shaft", &"obstruction", "tool")
	assert_false(Predicate.evaluate(both, store, safety))
	assert_true(Predicate.evaluate_all([], store, safety), "an empty list holds")


func test_restart_guard_from_data_holds_in_the_default_state() -> void:
	for t: Dictionary in CoreTestSupport.data().machine["transitions"]:
		if str(t["transition_id"]) == "restart":
			assert_true(Predicate.evaluate(t["guard"], store, safety))
			assert_eq(Predicate.component_ids(t["guard"]), PackedStringArray(["table.switch_a", "sweep.switch_sm"]))


func test_unknown_component_is_false_with_error() -> void:
	assert_false(Predicate.evaluate(_cmp("obstruction", "eq", "none", "table.no_such_part"), store, safety))
	assert_push_error("unknown component")


func test_unknown_flag_is_false_with_error() -> void:
	assert_false(Predicate.evaluate({"safety_flag": "lane_closed", "value": true}, store, safety))
	assert_push_error("unknown safety flag")


func test_unknown_op_and_shape_are_false_with_error() -> void:
	assert_false(Predicate.evaluate(_cmp("obstruction", "like", "none"), store, safety))
	assert_push_error("unknown op")
	assert_false(Predicate.evaluate({"none": []}, store, safety))
	assert_push_error("unknown predicate shape")
	assert_false(Predicate.evaluate({"all": []}, store, safety))
	assert_push_error("non-empty")
