extends GutTest
## SensorModel: TS1 rules from p.6-12 (J1 items 1-3), forced readings, precedence, report_switch.

var store: ComponentStore
var sensors: SensorModel


func before_each() -> void:
	store = ComponentStore.new(CoreTestSupport.data().components)
	sensors = SensorModel.new(store)
	sensors.recompute()


func _ts1() -> String:
	return str(store.get_field(&"table.switch_ts1", &"sensor_state"))


func _rule_ids(id: String) -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	for rule: Dictionary in sensors.active_rules(id):
		result.append(str(rule["rule_id"]))
	return result


func test_defaults_after_recompute() -> void:
	assert_eq(_ts1(), "open")
	assert_eq(store.get_field(&"table.switch_a", &"sensor_state"), "closed")
	assert_eq(store.get_field(&"sweep.switch_sm", &"sensor_state"), "closed")
	assert_eq(store.get_field(&"sweep.switch_g", &"sensor_state"), "open")
	assert_eq(sensors.active_rules(&"table.switch_ts1").size(), 0)


func test_item_1_obstructed_swing_shaft_makes_ts1() -> void:
	for obstruction: String in ["pin", "broken_part", "tool"]:
		store.set_field(&"table.swing_shaft", &"obstruction", obstruction)
		sensors.recompute()
		assert_eq(_ts1(), "closed", obstruction)
		assert_eq(_rule_ids("table.switch_ts1"), PackedStringArray(["ts1_swing_shaft_obstructed"]))
	store.set_field(&"table.swing_shaft", &"obstruction", "none")
	sensors.recompute()
	assert_eq(_ts1(), "open", "clearing the object opens TS1 again")


func test_item_2_out_of_adjustment_mechanism_makes_ts1() -> void:
	store.set_field(&"table.ts1_mechanism", &"mechanical_condition", "out_of_adjustment")
	sensors.recompute()
	assert_eq(_ts1(), "closed")
	assert_eq(_rule_ids("table.switch_ts1"), PackedStringArray(["ts1_mechanism_out_of_adjustment"]))
	store.set_field(&"table.ts1_mechanism", &"mechanical_condition", "worn")
	sensors.recompute()
	assert_eq(_ts1(), "open", "only out_of_adjustment is documented to make TS1")


func test_item_3_short_in_switch_or_wiring_makes_ts1() -> void:
	store.set_field(&"table.switch_ts1", &"electrical_condition", "shorted")
	sensors.recompute()
	assert_eq(_ts1(), "closed")
	store.set_field(&"table.switch_ts1", &"electrical_condition", "ok")
	store.set_field(&"wiring.switch_ts1", &"electrical_condition", "shorted")
	sensors.recompute()
	assert_eq(_ts1(), "closed")
	assert_eq(_rule_ids("table.switch_ts1"), PackedStringArray(["table.switch_ts1_forced_closed"]))


func test_forced_open() -> void:
	sensors.report_switch(&"table.switch_a", true)
	store.set_field(&"wiring.switch_a", &"connection_status", "disconnected")
	sensors.recompute()
	assert_eq(store.get_field(&"table.switch_a", &"sensor_state"), "open")
	store.set_field(&"wiring.switch_a", &"connection_status", "connected")
	store.set_field(&"table.switch_a", &"electrical_condition", "blown")
	sensors.recompute()
	assert_eq(store.get_field(&"table.switch_a", &"sensor_state"), "open")


func test_precedence() -> void:
	# (a) forced closed beats (b) forced open.
	store.set_field(&"table.switch_ts1", &"electrical_condition", "shorted")
	store.set_field(&"wiring.switch_ts1", &"electrical_condition", "open_circuit")
	sensors.recompute()
	assert_eq(_ts1(), "closed")
	# (b) forced open beats (c) mechanism.
	store.set_field(&"table.switch_ts1", &"electrical_condition", "ok")
	store.set_field(&"table.swing_shaft", &"obstruction", "pin")
	sensors.recompute()
	assert_eq(_ts1(), "open")
	# (c) mechanism beats (d) a reported actuation.
	store.set_field(&"wiring.switch_ts1", &"electrical_condition", "ok")
	sensors.report_switch(&"table.switch_ts1", false)
	assert_eq(_ts1(), "closed")
	# (d) reported actuation beats (e) the default.
	store.set_field(&"table.swing_shaft", &"obstruction", "none")
	sensors.report_switch(&"table.switch_ts1", true)
	assert_eq(_ts1(), "closed")
	sensors.report_switch(&"table.switch_ts1", false)
	assert_eq(_ts1(), "open")


func test_report_switch() -> void:
	assert_true(sensors.report_switch(&"switch_cluster.switch_b", true))
	assert_eq(store.get_field(&"switch_cluster.switch_b", &"sensor_state"), "closed")
	assert_true(sensors.report_switch(&"ball_detector.photocell", true))
	assert_eq(store.get_field(&"ball_detector.photocell", &"sensor_state"), "closed")
	assert_false(sensors.report_switch(&"table.swing_shaft", true), "not a switch")
	assert_eq(sensors.snapshot(), {"ball_detector.photocell": "closed", "switch_cluster.switch_b": "closed"})


func test_rules_are_data_shaped_and_include_wiring() -> void:
	var rules: Array = sensors.rules_for(&"table.switch_ts1")
	assert_eq(rules.size(), 4, "forced closed, forced open, two J1 mechanism rules")
	var ids: PackedStringArray = PackedStringArray()
	for rule: Dictionary in rules:
		ids.append_array(Predicate.component_ids(rule["when"]))
		assert_true(rule.has("source"))
	assert_true(ids.has("wiring.switch_ts1"))
	assert_true(ids.has("table.swing_shaft"))
	assert_true(ids.has("table.ts1_mechanism"))
	for rule: Dictionary in SensorModel.MECHANISM_RULES:
		var source: Dictionary = rule["source"]
		assert_eq(source["page"], "6-12")
