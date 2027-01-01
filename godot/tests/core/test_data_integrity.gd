extends GutTest
## Cross-checks between the core's in-code tables and the data files.

var data: CoreData


func before_all() -> void:
	data = CoreTestSupport.data()


func test_supported_codes() -> void:
	var expected: PackedStringArray = data.code_order.duplicate()
	expected.sort()
	assert_eq(expected.size(), 47)
	assert_eq(FaultEffects.supported_codes(), expected)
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
		for cause_id: String in FaultEffects.cause_ids(code, true):
			for variant: Array in FaultEffects.variants(code, cause_id, true):
				for effect: Dictionary in variant:
					assert_true(ComponentStore.ROOT_FIELDS.has(StringName(str(effect["field"]))), "effects change root conditions only")
					assert_true(store.set_field(StringName(str(effect["component_id"])), StringName(str(effect["field"])), effect["value"]), str(effect))
			assert_eq(FaultEffects.source_of(code, cause_id)["page"], data.error_codes[code]["source"]["page"])


func test_fault_effect_causes_match_the_registry() -> void:
	for code: String in FaultEffects.supported_codes():
		var registry: PackedStringArray = PackedStringArray()
		for cause: Dictionary in (data.error_codes[code] as Dictionary)["causes"]:
			if cause.has("repair_procedure_id"):
				registry.append(str(cause["cause_id"]))
			else:
				assert_true(FaultEffects.variants(code, str(cause["cause_id"]), true).is_empty(), "reference-only causes cannot be staged")
		var staged: PackedStringArray = FaultEffects.cause_ids(code, true)
		staged.sort()
		registry.sort()
		assert_eq(staged, registry, code)
	assert_eq(FaultEffects.variants("J1", "foreign_object").size(), 3, "a pin, broken part or tool (p.6-12)")
	assert_eq(FaultEffects.variants("J1", "ts1_short").size(), 2, "the switch or its wiring (p.6-12)")
	assert_eq(FaultEffects.variants("J2", "wedged_object").size(), 3, "a pin, broken part or tool (p.6-12)")
	assert_eq(FaultEffects.variants("J2", "table_height").size(), 3, "height, Angle 1, Angle 2 (p.6-12)")
	assert_eq(FaultEffects.variants("J2", "wiring").size(), 1, "only the wiring is named (p.6-12)")
	assert_eq(FaultEffects.variants("EJ", "pin_caught").size(), 2, "top bracket / bottom (Kyle, field experience)")
	assert_eq(FaultEffects.variants("EJ", "distributor_motor").size(), 2, "open winding / broken (gameplay_assumption)")
	assert_eq(FaultEffects.variants("BA", "stuck_object").size(), 2, "a ball or pin (p.6-12)")
	assert_eq(FaultEffects.variants("BA", "as_cable").size(), 2, "broken or disconnected (p.6-12)")
	for code: String in ["EL", "EJ", "BA"]:
		for case: Dictionary in CoreTestSupport.cases_of(code):
			assert_eq(FaultEffects.variant_id(code, str(case["cause_id"]), int(case["variant"])), str(case["variant_id"]))
		var case_count: int = 0
		for cause_id: String in FaultEffects.cause_ids(code):
			case_count += FaultEffects.variants(code, cause_id).size()
		assert_eq(CoreTestSupport.cases_of(code).size(), case_count, "%s: a test case per variant" % code)


## A random fault draws from the first causes only. Each of the 42 additional codes has one there. The
## others follow after them, so the indices in old recordings and seeded games keep their meaning.
func test_the_practice_causes_follow_the_drawn_ones() -> void:
	var drawn := 0
	var practised := 0
	for code: String in FaultEffects.supported_codes():
		var draws: PackedStringArray = FaultEffects.cause_ids(code)
		var all: PackedStringArray = FaultEffects.cause_ids(code, true)
		assert_eq(all.slice(0, draws.size()), draws, code)
		for cause_id: String in all:
			var ids: PackedStringArray = FaultEffects.variant_ids(code, cause_id)
			assert_eq(FaultEffects.variant_ids(code, cause_id, true).slice(0, ids.size()), ids, "%s %s" % [code, cause_id])
			assert_eq(FaultEffects.practice_only(code, cause_id), not draws.has(cause_id), "%s %s" % [code, cause_id])
		if code.is_valid_int() or code == "P0":
			assert_eq(FaultEffects.all_variant_ids(code).size(), 1, code)
		drawn += FaultEffects.all_variant_ids(code).size()
		practised += FaultEffects.all_variant_ids(code, true).size()
	assert_eq(drawn, 72)
	assert_eq(practised, 117)


## error_codes.json root-cause "variants" (contract edit 2026-12-11, Kyle approved) list the same
## variant ids as FaultEffects, in the same order, so seeded draws and the data agree.
func test_registry_variants_match_fault_effects() -> void:
	var checked: int = 0
	for code: String in FaultEffects.supported_codes():
		for cause: Dictionary in (data.error_codes[code] as Dictionary)["causes"]:
			if not cause.has("variants"):
				continue
			var ids: PackedStringArray = PackedStringArray()
			for variant: Dictionary in cause["variants"]:
				ids.append(str(variant["variant_id"]))
			assert_eq(ids, FaultEffects.variant_ids(code, str(cause["cause_id"]), true), "%s %s" % [code, cause["cause_id"]])
			checked += 1
	assert_gt(checked, 10, "EL, EJ, BA and J2 table_height carry variants")


func test_variant_ids_are_unique_and_named() -> void:
	for code: String in FaultEffects.supported_codes():
		var ids: PackedStringArray = FaultEffects.all_variant_ids(code, true)
		var count: int = 0
		for cause_id: String in FaultEffects.cause_ids(code, true):
			count += FaultEffects.variants(code, cause_id, true).size()
			assert_eq(FaultEffects.variant_ids(code, cause_id, true).size(), FaultEffects.variants(code, cause_id, true).size(), "%s/%s" % [code, cause_id])
		assert_eq(ids.size(), count, code)
		for id: String in ids:
			assert_eq(ids.count(id), 1, "%s: %s is unique" % [code, id])
			assert_true(_is_snake(id), id)
			var found: Dictionary = FaultEffects.find_variant(code, id)
			assert_eq(FaultEffects.variant_id(code, str(found["cause_id"]), int(found["variant_index"])), id)
			var note: Dictionary = FaultEffects.variant_note(code, str(found["cause_id"]), int(found["variant_index"]))
			assert_true(["manual", "field_experience", "inferred", "gameplay_assumption"].has(str(note.get("source_tag", ""))), "%s/%s has a source tag" % [code, id])
	# Kyle's examples (2026-12-11).
	assert_eq(FaultEffects.find_variant("EJ", "pin_at_top_bracket"), {"cause_id": "pin_caught", "variant_index": 0})
	assert_eq(FaultEffects.find_variant("EJ", "pin_at_bottom"), {"cause_id": "pin_caught", "variant_index": 1})
	assert_eq(FaultEffects.find_variant("EJ", "flipped_shovel"), {"cause_id": "shovel_wedged", "variant_index": 0})
	assert_eq(FaultEffects.variant_note("EJ", "pin_caught", 0)["source_tag"], "field_experience")
	assert_eq(FaultEffects.find_variant("EJ", "no_such_variant"), {})


static func _is_snake(id: String) -> bool:
	return RegEx.create_from_string("^[a-z][a-z0-9_]*$").search(id) != null


func test_effect_components_belong_to_their_cause() -> void:
	for code: String in FaultEffects.supported_codes():
		var entry: Dictionary = data.error_codes[code]
		for cause: Dictionary in entry["causes"]:
			var listed: Array = cause["component_ids"]
			for variant: Array in FaultEffects.variants(code, str(cause["cause_id"]), true):
				for effect: Dictionary in variant:
					assert_true(listed.has(effect["component_id"]), "%s/%s lists %s" % [code, cause["cause_id"], effect["component_id"]])


func test_registry_links_every_cause_to_its_procedure() -> void:
	for code: String in FaultEffects.supported_codes():
		var entry: Dictionary = data.error_codes[code]
		var procedure_ids: PackedStringArray = PackedStringArray()
		for procedure: Dictionary in data.procedures[code]:
			procedure_ids.append(str(procedure["procedure_id"]))
		assert_eq(PackedStringArray(entry["repair_procedure_ids"]), procedure_ids, code)
		for cause: Dictionary in entry["causes"]:
			var linked: String = str(cause.get("repair_procedure_id", ""))
			if linked.is_empty():
				assert_false(FaultEffects.cause_ids(code, true).has(str(cause["cause_id"])))
				continue
			assert_true(procedure_ids.has(linked), "%s/%s -> %s" % [code, cause["cause_id"], linked])
			for procedure: Dictionary in data.procedures[code]:
				if str(procedure["procedure_id"]) == linked:
					assert_eq(str(procedure["cause_id"]), str(cause["cause_id"]))
		for key: String in ["sensor_conditions", "generation_conditions", "verification_conditions"]:
			assert_false((entry.get(key, []) as Array).is_empty(), "%s has %s" % [code, key])


func test_every_variant_makes_its_switch_and_its_repair_opens_it() -> void:
	# Each variant changes its code's evidence (a switch made, or a driven part failed); the
	# documented step on the variant's component alone restores it (the layers of ADR 0003 and
	# 0005, checked without the facade). A timer code (EL, EJ) is never derived without its
	# watchdog: the reading alone is not the code.
	for code: String in FaultEffects.supported_codes():
		for case: Dictionary in CoreTestSupport.cases_of(code):
			var store: ComponentStore = ComponentStore.new(data.components)
			var sensors: SensorModel = SensorModel.new(store)
			for effect: Dictionary in FaultEffects.variants(code, str(case["cause_id"]))[int(case["variant"])]:
				assert_true(store.set_field(StringName(str(effect["component_id"])), StringName(str(effect["field"])), effect["value"]))
			var link: AcceleratorLink = AcceleratorLink.new(1)
			link.set_lane(0, true, false, AcceleratorLink.lane_fault(store), AcceleratorLink.obstructed(store))
			if link.blocked():
				assert_false(link.latched, "a physical blockage is not yet an electrical trip")
				link.advance(AcceleratorLink.STALL_TRIP_MS)
			sensors.set_cpu_inputs(true, link.energized(), link.latched)
			sensors.recompute()
			var evidence: Array = CoreTestSupport.CODE_EVIDENCE[code]
			var label: String = "%s %s/%d" % [code, case["cause_id"], case["variant"]]
			assert_eq(store.get_field(StringName(str(evidence[0])), StringName(str(evidence[1]))), evidence[2], label)
			var expected: String = "" if ControllerMonitors.has_monitor(code) else code
			assert_eq(DiagnosticEngine.new(data).derive_code(store), expected, label)
			var repair: Array = case["repair"]
			var effect: Dictionary = RepairValidator.EFFECTS[str(repair[1])]
			for field: String in effect:
				store.set_field(StringName(str(repair[0])), StringName(field), effect[field])
			# A fresh link: the BA latch itself only clears after both lanes are off for 5 s.
			var after: AcceleratorLink = AcceleratorLink.new(1)
			after.set_lane(0, true, false, AcceleratorLink.lane_fault(store), AcceleratorLink.obstructed(store))
			sensors.set_cpu_inputs(true, after.energized(), after.latched)
			sensors.recompute()
			assert_eq(store.get_field(StringName(str(evidence[0])), StringName(str(evidence[1]))), evidence[3], label)


func test_procedures_match_causes_and_components() -> void:
	for code: String in FaultEffects.supported_codes():
		_check_procedures(code)


func _check_procedures(code: String) -> void:
	var store: ComponentStore = ComponentStore.new(data.components)
	var causes: PackedStringArray = FaultEffects.cause_ids(code, true)
	var covered: PackedStringArray = PackedStringArray()
	for procedure: Dictionary in data.procedures[code]:
		covered.append(str(procedure["cause_id"]))
		var step_ids: Dictionary = {}
		for step: Dictionary in procedure["steps"]:
			assert_false(step_ids.has(step["step_id"]), "%s has two steps %s" % [procedure["procedure_id"], step["step_id"]])
			step_ids[step["step_id"]] = true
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
	assert_eq(covered, expected, "one procedure per %s cause" % code)


func test_sensor_rules_and_conditions_reference_registry_components() -> void:
	for rule: Dictionary in SensorModel.MECHANISM_RULES:
		assert_true(data.components.has(str(rule["switch_id"])))
		for id: String in Predicate.component_ids(rule["when"]):
			assert_true(data.components.has(id), id)
	for rule: Dictionary in SensorModel.DRIVE_RULES:
		assert_true(data.components.has(str(rule["component_id"])))
		var healthy: Dictionary = rule["healthy"]
		if not healthy.is_empty():
			for id: String in Predicate.component_ids(healthy):
				assert_true(data.components.has(id), id)
	for id: String in Predicate.component_ids(AcceleratorLink.LANE_FAULT):
		assert_true(data.components.has(id), id)
	for monitor: Dictionary in ControllerMonitors.MONITORS:
		assert_true(data.error_codes.has(str(monitor["code"])))
		assert_true(LaneSimulation.TIMER_IDS.has(StringName(str(monitor["timer_id"]))), "a docs/EVENTS.md timer id")
		if monitor.has("pulse_gate"):
			for id: String in Predicate.component_ids(monitor["pulse_gate"]):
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
