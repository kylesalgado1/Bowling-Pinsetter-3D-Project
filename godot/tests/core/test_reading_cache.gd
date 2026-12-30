extends GutTest
## The rules of the switches are worked out again only after a condition has changed
## (SensorModel._forced_reading, ComponentStore.conditions). Whatever happens, the reading has to be
## the one that all the rules give when they are evaluated afresh (active_rules).

const FIELDS: Array[StringName] = [&"obstruction", &"mechanical_condition", &"electrical_condition", &"connection_status"]

var store: ComponentStore
var sensors: SensorModel
var reported: Dictionary = {}
var placed: Dictionary = {}


func before_each() -> void:
	store = ComponentStore.new(CoreTestSupport.data().components)
	sensors = SensorModel.new(store)
	reported = {}
	placed = {}


## The reading by the precedence that SensorModel documents, without anything remembered.
func _afresh(id: String) -> String:
	var active: Array = sensors.active_rules(id)
	if not active.is_empty():
		return str((active[0] as Dictionary)["reading"])
	return str(reported.get(id, placed.get(id, store.default_reading(id))))


## The switches whose reading differs from the one worked out afresh.
func _wrong() -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	for id: String in store.switch_ids():
		if sensors.local_reading(id) != _afresh(id):
			result.append(id)
	return result


## Every component that a rule reads.
func _read_by_rules() -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	for id: String in store.switch_ids():
		for rule: Dictionary in sensors.rules_for(id):
			for part: String in Predicate.component_ids(rule["when"]):
				if not result.has(part):
					result.append(part)
	return result


func _fields_of(condition: Dictionary) -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	for key: String in ["all", "any"]:
		for item: Dictionary in condition.get(key, []):
			result.append_array(_fields_of(item))
	if condition.has("field"):
		result.append(str(condition["field"]))
	return result


func test_no_rule_reads_a_switch() -> void:
	for id: String in store.switch_ids():
		for rule: Dictionary in sensors.rules_for(id):
			assert_false(_fields_of(rule["when"]).has("sensor_state"), str(rule["rule_id"]))


func test_every_condition_of_every_part_that_a_rule_reads() -> void:
	var parts: PackedStringArray = _read_by_rules()
	assert_gt(parts.size(), 40)
	var closed: int = 0
	for part: String in parts:
		for field: StringName in FIELDS:
			for value: String in ComponentStore.DOMAINS[field]:
				assert_true(store.set_field(part, field, value))
				var wrong: PackedStringArray = _wrong()
				if not wrong.is_empty():
					assert_eq(wrong, PackedStringArray(), "%s.%s = %s" % [part, field, value])
					return
				if value != ComponentStore.NORMAL[field] and sensors.local_reading("table.switch_ts1") == "closed":
					closed += 1
			store.set_field(part, field, ComponentStore.NORMAL[field])
	assert_gt(closed, 5, "some of these conditions do close TS1")


func test_two_thousand_random_steps() -> void:
	var random: RandomNumberGenerator = RandomNumberGenerator.new()
	random.seed = 20271224
	var parts: PackedStringArray = _read_by_rules()
	var switches: PackedStringArray = store.switch_ids()
	for step: int in 2000:
		var id: String = switches[random.randi() % switches.size()]
		var closed: bool = random.randf() < 0.5
		match random.randi() % 4:
			0:
				sensors.report_switch(id, closed)
				reported[id] = "closed" if closed else "open"
			1:
				sensors.position_contact(id, closed)
				placed[id] = "closed" if closed else "open"
			_:
				var field: StringName = FIELDS[random.randi() % FIELDS.size()]
				var domain: Array = ComponentStore.DOMAINS[field]
				# Half of the steps put a part right again, so that a few are wrong at a time.
				var value: String = str(domain[random.randi() % domain.size()]) if closed else str(ComponentStore.NORMAL[field])
				store.set_field(parts[random.randi() % parts.size()], field, value)
		var wrong: PackedStringArray = _wrong()
		if not wrong.is_empty():
			assert_eq(wrong, PackedStringArray(), "step %d" % step)
			return
	sensors.recompute()
	for id: String in switches:
		assert_eq(str(store.get_field(id, &"sensor_state")), _afresh(id), id)


func test_the_switches_are_those_of_the_registry() -> void:
	var expected: PackedStringArray = PackedStringArray()
	for id: String in store.ids():
		var is_one: bool = store.kind_of(id) in ["switch", "sensor"]
		assert_eq(store.is_switch(id), is_one, id)
		if is_one:
			expected.append(id)
	assert_eq(store.switch_ids(), expected)
	# A caller may do with its list whatever it wants.
	var list: PackedStringArray = store.switch_ids()
	list.clear()
	assert_eq(store.switch_ids(), expected)
