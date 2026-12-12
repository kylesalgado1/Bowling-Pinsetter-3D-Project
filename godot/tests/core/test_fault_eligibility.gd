extends GutTest
## SPEC section 8 step 2 on the real registry: state filter, diagnostic-only codes (p.6-9),
## incompatible active faults, not_modelled, generation_conditions.

var data: CoreData
var store: ComponentStore
var sensors: SensorModel
var safety: SafetyState
var engine: FaultEngine


func before_each() -> void:
	data = CoreTestSupport.data()
	store = ComponentStore.new(data.components)
	sensors = SensorModel.new(store)
	sensors.recompute()
	safety = SafetyState.new()
	engine = FaultEngine.new(data, 3, &"center_operations")


func _reasons(code: String, state: StringName, active: PackedStringArray = PackedStringArray()) -> PackedStringArray:
	return engine.eligibility_reasons(code, state, active, store, safety)


func test_only_the_supported_codes_are_eligible_today() -> void:
	# Data order (error_codes.json): EL, EJ, J1, J2, BA.
	assert_eq(engine.eligible_codes(&"running", PackedStringArray(), store, safety), PackedStringArray(["EL", "EJ", "J1", "J2", "BA"]))
	var sorted_eligible: PackedStringArray = engine.eligible_codes(&"running", PackedStringArray(), store, safety)
	sorted_eligible.sort()
	assert_eq(sorted_eligible, FaultEffects.supported_codes())
	for code: String in ["J1", "J2", "EL", "EJ", "BA"]:
		assert_eq(_reasons(code, &"running").size(), 0, code)
	assert_true(_reasons("01", &"running").has("not_modelled"), "the pin-load timer codes are not modelled")
	assert_true(_reasons("P0", &"running").has("not_modelled"))
	assert_true(_reasons("90", &"clearing").has("not_modelled"))
	for code: String in data.code_order:
		if not FaultEffects.supported_codes().has(code):
			assert_true(_reasons(code, &"running").has("not_modelled") or _reasons(code, &"running").has("not_in_state"), code)
			assert_true(_reasons(code, &"running").has("not_modelled"), code)


func test_state_filter() -> void:
	assert_true(_reasons("J1", &"clearing").has("not_in_state"))
	assert_true(_reasons("J1", &"stopped_fault").has("not_in_state"))
	assert_eq(engine.eligible_codes(&"clearing", PackedStringArray(), store, safety).size(), 0)
	assert_true(_reasons("ZZ", &"running").has("unknown_code"))


func test_diagnostic_only_codes_need_diagnostic_mode_and_enable_50_err() -> void:
	var state: StringName = &"machine_cycling_diagnostics"
	assert_true(_reasons("50", state).has("diagnostic_only"))
	assert_false(_reasons("50", state).has("not_in_state"))
	safety.set_diagnostics(true, false)
	assert_true(_reasons("50", state).has("diagnostic_only"), "Enable 50 Err = N")
	safety.set_diagnostics(false, true)
	assert_true(_reasons("50", state).has("diagnostic_only"), "not in diagnostic mode")
	safety.set_diagnostics(true, true)
	assert_false(_reasons("50", state).has("diagnostic_only"))
	assert_true(_reasons("50", state).has("not_modelled"), "still not modelled")
	assert_true(_reasons("59", &"running").has("not_in_state"))
	assert_false(_reasons("J1", &"running").has("diagnostic_only"))


func test_incompatible_active() -> void:
	assert_true(_reasons("J1", &"running", PackedStringArray(["J1"])).has("incompatible_active"))
	var j2_effects: Dictionary = {}
	for cause: Dictionary in (data.error_codes["J2"] as Dictionary)["causes"]:
		j2_effects[str(cause["cause_id"])] = [[{"component_id": "table.swing_shaft", "field": "obstruction", "value": "pin"}]]
	var effects: Dictionary = FaultEffects.table()
	effects["J2"] = j2_effects
	var shared: FaultEngine = FaultEngine.new(data, 3, &"center_operations", {}, {}, effects)
	assert_eq(shared.eligibility_reasons("J2", &"running", PackedStringArray(), store, safety).size(), 0, "modelled with the injected table")
	assert_true(shared.eligibility_reasons("J2", &"running", PackedStringArray(["J1"]), store, safety).has("incompatible_active"), "shares table.swing_shaft with J1")
	# The real J2 effects share no component with J1's, so each stays eligible while the other is active.
	assert_false(_reasons("J2", &"running", PackedStringArray(["J1"])).has("incompatible_active"))
	assert_false(_reasons("J1", &"running", PackedStringArray(["J2"])).has("incompatible_active"))
	assert_true(_reasons("J2", &"running", PackedStringArray(["J2"])).has("incompatible_active"))


func test_generation_conditions() -> void:
	sensors.report_switch(&"table.switch_ts1", true)
	assert_eq(_reasons("J1", &"running"), PackedStringArray(["generation_conditions"]))
	assert_eq(engine.eligible_codes(&"running", PackedStringArray(), store, safety), PackedStringArray(["EL", "EJ", "J2", "BA"]))
	sensors.report_switch(&"table.switch_ts1", false)
	assert_eq(_reasons("J1", &"running").size(), 0)
	# J2 needs TS2 open (gameplay_assumption, like J1): a J2 raised on an already made TS2 would
	# change nothing the CPU can see.
	sensors.report_switch(&"tower.switch_ts2", true)
	assert_eq(_reasons("J2", &"running"), PackedStringArray(["generation_conditions"]))
	assert_eq(engine.eligible_codes(&"running", PackedStringArray(), store, safety), PackedStringArray(["EL", "EJ", "J1", "BA"]))
	sensors.report_switch(&"tower.switch_ts2", false)
	assert_eq(_reasons("J2", &"running").size(), 0)
	# EL needs the pin count switch open, EJ a turning elevator, BA a running accelerator motor
	# (gameplay_assumption, docs/adr/0005).
	sensors.report_switch(&"shark.pin_count_switch", true)
	assert_eq(_reasons("EL", &"running"), PackedStringArray(["generation_conditions"]))
	sensors.report_switch(&"shark.pin_count_switch", false)
	sensors.set_cpu_inputs(false, false, false)
	sensors.recompute()
	assert_eq(_reasons("EJ", &"running"), PackedStringArray(["generation_conditions"]))
	assert_eq(_reasons("BA", &"running"), PackedStringArray(["generation_conditions"]))
	sensors.set_cpu_inputs(true, true, false)
	sensors.recompute()
	assert_eq(_reasons("EJ", &"running").size(), 0)
	assert_eq(_reasons("BA", &"running").size(), 0)


func test_evaluate_uses_the_eligible_set() -> void:
	var draw: FaultDraw = engine.evaluate(&"ball_detected", &"running", PackedStringArray(), store, safety)
	assert_true(draw.ok)
	assert_eq(draw.eligible, PackedStringArray(["EL", "EJ", "J1", "J2", "BA"]))
	assert_eq(draw.p.keys(), ["EL", "EJ", "J1", "J2", "BA"])
	assert_almost_eq(draw.p_sum, 0.015, 1e-12, "0.002 + 0.004 + 0.005 + 0.003 + 0.001 (SPEC section 8)")
	var stopped: FaultDraw = engine.evaluate(&"ball_detected", &"clearing", PackedStringArray(), store, safety)
	assert_eq(stopped.eligible.size(), 0)
	assert_eq(stopped.code, "")
	assert_eq(stopped.p_none, 1.0)
