extends GutTest
## Cross-checks between the core's in-code tables and the data files.

var data: CoreData


func before_all() -> void:
	data = CoreTestSupport.data()


func test_supported_codes() -> void:
	assert_eq(FaultEffects.supported_codes(), PackedStringArray(["J1"]))
	for code: String in FaultEffects.supported_codes():
		assert_true(data.error_codes.has(code))
		assert_true(FaultEffects.is_modelled(code, data.error_codes[code]))
		assert_true(data.procedures.has(code), "%s has repair procedures" % code)


func test_fault_effect_component_ids_exist() -> void:
	for id: String in FaultEffects.all_component_ids():
		assert_true(data.components.has(id), id)


func test_fault_effect_values_are_in_domain() -> void:
	var store: ComponentStore = ComponentStore.new(data.components)
	for code: String in FaultEffects.supported_codes():
		for cause_id: String in FaultEffects.cause_ids(code):
			for variant: Array in FaultEffects.variants(code, cause_id):
				for effect: Dictionary in variant:
					assert_true(ComponentStore.ROOT_FIELDS.has(StringName(str(effect["field"]))), "effects change root conditions only")
					assert_true(store.set_field(StringName(str(effect["component_id"])), StringName(str(effect["field"])), effect["value"]), str(effect))
			assert_eq(FaultEffects.source_of(code, cause_id)["page"], "6-12")


func test_fault_effect_causes_match_the_registry() -> void:
	var registry: PackedStringArray = PackedStringArray()
	for cause: Dictionary in (data.error_codes["J1"] as Dictionary)["causes"]:
		registry.append(str(cause["cause_id"]))
	assert_eq(FaultEffects.cause_ids("J1"), registry)
	assert_eq(FaultEffects.variants("J1", "foreign_object").size(), 3, "a pin, broken part or tool (p.6-12)")
	assert_eq(FaultEffects.variants("J1", "ts1_short").size(), 2, "the switch or its wiring (p.6-12)")


func test_effect_components_belong_to_their_cause() -> void:
	var entry: Dictionary = data.error_codes["J1"]
	for cause: Dictionary in entry["causes"]:
		var listed: Array = cause["component_ids"]
		for variant: Array in FaultEffects.variants("J1", str(cause["cause_id"])):
			for effect: Dictionary in variant:
				assert_true(listed.has(effect["component_id"]), "%s lists %s" % [cause["cause_id"], effect["component_id"]])


func test_j1_procedures_match_causes_and_components() -> void:
	var store: ComponentStore = ComponentStore.new(data.components)
	var causes: PackedStringArray = FaultEffects.cause_ids("J1")
	var covered: PackedStringArray = PackedStringArray()
	for procedure: Dictionary in data.procedures["J1"]:
		covered.append(str(procedure["cause_id"]))
		for step: Dictionary in procedure["steps"]:
			assert_true(data.components.has(str(step["target_component_id"])), str(step["step_id"]))
			assert_true(data.interaction_types.has(str(step["interaction_type"])))
			assert_true(RepairValidator.EFFECTS.has(str(step["interaction_type"])), "the interaction has a physical effect")
			for id: String in Predicate.component_ids(step["validation"]):
				assert_true(store.has_component(id), id)
		for pred: Dictionary in procedure["verification"]:
			for id: String in Predicate.component_ids(pred):
				assert_true(store.has_component(id), id)
	covered.sort()
	var expected: PackedStringArray = causes.duplicate()
	expected.sort()
	assert_eq(covered, expected, "one procedure per J1 cause")


func test_sensor_rules_and_conditions_reference_registry_components() -> void:
	for rule: Dictionary in SensorModel.MECHANISM_RULES:
		assert_true(data.components.has(str(rule["switch_id"])))
		for id: String in Predicate.component_ids(rule["when"]):
			assert_true(data.components.has(id), id)
	for code: String in data.code_order:
		var entry: Dictionary = data.error_codes[code]
		for key: String in ["sensor_conditions", "generation_conditions", "verification_conditions"]:
			for pred: Variant in entry.get(key, []):
				for id: String in Predicate.component_ids(pred):
					assert_true(data.components.has(id), "%s %s %s" % [code, key, id])


func test_machine_switch_map_points_at_switches() -> void:
	var store: ComponentStore = ComponentStore.new(data.components)
	var switches: Dictionary = MachineStateMachine.switch_map(data)
	assert_eq(switches["ts1"], "table.switch_ts1")
	for id: Variant in switches.values():
		assert_true(store.is_switch(str(id)), str(id))


func test_probability_config_matches_registry() -> void:
	var base: Dictionary = data.probabilities["base_probabilities"]
	for code: String in data.code_order:
		assert_true(base.has(code), code)
		assert_almost_eq(float(base[code]), float((data.error_codes[code] as Dictionary)["base_probability"]), 1e-12, code)
