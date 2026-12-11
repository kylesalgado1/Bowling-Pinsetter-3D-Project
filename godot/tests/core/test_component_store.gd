extends GutTest
## ComponentStore: one entry per registry component, domain validation, derived fault_status,
## sensor_state reserved for SensorModel, signals only on change.

var store: ComponentStore


func before_each() -> void:
	store = ComponentStore.new(CoreTestSupport.data().components)


func test_one_entry_per_registry_component_with_defaults() -> void:
	var registry: Dictionary = CoreTestSupport.data().components
	assert_eq(store.ids().size(), registry.size())
	assert_eq(store.get_field(&"table.swing_shaft", &"obstruction"), "none")
	assert_eq(store.get_field(&"table.swing_shaft", &"mechanical_condition"), "ok")
	assert_eq(store.get_field(&"table.swing_shaft", &"electrical_condition"), "ok")
	assert_eq(store.get_field(&"table.swing_shaft", &"connection_status"), "connected")
	assert_eq(store.get_field(&"table.swing_shaft", &"fault_status"), "none")
	assert_eq(store.get_field(&"table.swing_shaft", &"operational_status"), "idle")
	assert_eq(store.get_field(&"table.swing_shaft", &"position"), "")
	assert_eq(store.get_field(&"table.swing_shaft", &"rotation"), 0.0)
	assert_eq(store.get_field(&"table.swing_shaft", &"sensor_state"), "", "not a switch")


func test_default_switch_readings() -> void:
	assert_eq(store.get_field(&"table.switch_a", &"sensor_state"), "closed")
	assert_eq(store.get_field(&"sweep.switch_sm", &"sensor_state"), "closed")
	assert_eq(store.get_field(&"sweep.switch_g", &"sensor_state"), "open")
	assert_eq(store.get_field(&"table.switch_ts1", &"sensor_state"), "open")
	assert_eq(store.get_field(&"ball_detector.photocell", &"sensor_state"), "open")
	assert_true(store.is_switch(&"ball_detector.photocell"), "kind sensor counts")
	assert_false(store.is_switch(&"wiring.switch_ts1"))
	assert_true(store.switch_ids().has("tower.switch_ts2"))


func test_registry_queries() -> void:
	assert_true(store.has_component(&"wiring.switch_ts1"))
	assert_false(store.has_component(&"table.no_such_part"))
	assert_eq(store.kind_of(&"wiring.switch_ts1"), "wiring")
	assert_eq(store.parent_of(&"wiring.switch_ts1"), "table.switch_ts1")
	assert_eq(store.parent_of(&"pinsetter.assembly"), "")
	assert_eq(store.subsystem_of(&"nexgen.stop_run_switch"), "nexgen")
	assert_true(store.children_of(&"table.switch_ts1").has("wiring.switch_ts1"))


func test_domain_validation() -> void:
	assert_true(store.set_field(&"table.swing_shaft", &"obstruction", "pin"))
	assert_false(store.set_field(&"table.swing_shaft", &"obstruction", "banana"))
	assert_string_contains(store.last_error, "domain")
	assert_false(store.set_field(&"table.swing_shaft", &"obstruction", 3))
	assert_false(store.set_field(&"table.no_such_part", &"obstruction", "pin"))
	assert_string_contains(store.last_error, "unknown component")
	assert_false(store.set_field(&"table.swing_shaft", &"colour", "red"))
	assert_string_contains(store.last_error, "unknown field")
	assert_true(store.set_field(&"table.swing_shaft", &"rotation", 15))
	assert_eq(store.get_field(&"table.swing_shaft", &"rotation"), 15.0)
	assert_false(store.set_field(&"table.swing_shaft", &"rotation", "15"))
	assert_true(store.set_field(&"table.swing_shaft", &"position", "not_horizontal"))
	assert_true(store.set_field(&"table.motor", &"operational_status", "running"))
	assert_false(store.set_field(&"table.motor", &"operational_status", "flying"))


func test_sensor_state_and_fault_status_refused() -> void:
	assert_false(store.set_field(&"table.switch_ts1", &"sensor_state", "closed"))
	assert_string_contains(store.last_error, "SensorModel")
	assert_eq(store.get_field(&"table.switch_ts1", &"sensor_state"), "open")
	assert_false(store.set_field(&"table.swing_shaft", &"fault_status", "faulty"))
	assert_eq(store.get_field(&"table.swing_shaft", &"fault_status"), "none")


func test_set_sensor_reading_only_for_switches() -> void:
	assert_true(store.set_sensor_reading(&"table.switch_ts1", "closed"))
	assert_eq(store.get_field(&"table.switch_ts1", &"sensor_state"), "closed")
	assert_false(store.set_sensor_reading(&"table.swing_shaft", "closed"))
	assert_false(store.set_sensor_reading(&"table.switch_ts1", "half"))


func test_fault_status_follows_root_conditions() -> void:
	store.set_field(&"table.swing_shaft", &"obstruction", "pin")
	assert_eq(store.get_field(&"table.swing_shaft", &"fault_status"), "faulty")
	store.set_field(&"table.swing_shaft", &"mechanical_condition", "worn")
	store.set_field(&"table.swing_shaft", &"obstruction", "none")
	assert_eq(store.get_field(&"table.swing_shaft", &"fault_status"), "faulty", "still worn")
	store.set_field(&"table.swing_shaft", &"mechanical_condition", "ok")
	assert_eq(store.get_field(&"table.swing_shaft", &"fault_status"), "none")
	store.set_field(&"wiring.switch_ts1", &"connection_status", "loose")
	assert_eq(store.get_field(&"wiring.switch_ts1", &"fault_status"), "faulty")


func test_signal_only_on_real_change() -> void:
	watch_signals(store)
	store.set_field(&"table.swing_shaft", &"obstruction", "none")
	assert_signal_not_emitted(store, "component_state_changed")
	store.set_field(&"table.swing_shaft", &"obstruction", "tool")
	assert_signal_emit_count(store, "component_state_changed", 2, "obstruction + fault_status")
	assert_signal_emitted_with_parameters(store, "component_state_changed", [&"table.swing_shaft", &"obstruction", "tool"], 0)
	assert_signal_emitted_with_parameters(store, "component_state_changed", [&"table.swing_shaft", &"fault_status", "faulty"], 1)
	store.set_field(&"table.swing_shaft", &"obstruction", "tool")
	assert_signal_emit_count(store, "component_state_changed", 2)
	store.set_sensor_reading(&"table.switch_a", "closed")
	assert_signal_emit_count(store, "component_state_changed", 2, "same reading, no signal")


func test_snapshot_is_sorted_and_complete() -> void:
	var snap: Dictionary = store.snapshot()
	var keys: Array = snap.keys()
	var sorted: Array = keys.duplicate()
	sorted.sort()
	assert_eq(keys, sorted)
	var entry: Dictionary = snap["table.swing_shaft"]
	assert_eq(entry.keys(), ["connection_status", "electrical_condition", "fault_status", "mechanical_condition", "obstruction", "operational_status", "position", "rotation", "sensor_state"])
