extends GutTest
## One code, several documented causes: over many seeds every J1 cause and every variant occurs;
## forced causes and variants; the incident path uses the same engine.

var data: CoreData
var store: ComponentStore
var sensors: SensorModel
var safety: SafetyState


func before_each() -> void:
	data = CoreTestSupport.data()
	store = ComponentStore.new(data.components)
	sensors = SensorModel.new(store)
	sensors.recompute()
	safety = SafetyState.new()


func test_every_cause_and_variant_occurs_over_seeds() -> void:
	var seen: Dictionary = {}
	for seed_value: int in 600:
		var engine: FaultEngine = FaultEngine.new(data, seed_value, &"center_operations")
		assert_true(engine.force_next("J1"))
		var draw: FaultDraw = engine.evaluate(&"ball_detected", &"running", PackedStringArray(), store, safety)
		assert_true(draw.ok)
		assert_true(draw.forced)
		assert_eq(draw.u, -1.0, "forced: no probability draw")
		seen["%s/%d" % [draw.cause_id, draw.variant_index]] = true
	for cause: Dictionary in CoreTestSupport.j1_causes():
		var cause_id: String = str(cause["cause_id"])
		for v: int in FaultEffects.variants("J1", cause_id).size():
			assert_true(seen.has("%s/%d" % [cause_id, v]), "%s variant %d occurs" % [cause_id, v])
	assert_eq(seen.size(), 6)


func test_every_j2_cause_and_variant_occurs_over_seeds() -> void:
	var seen: Dictionary = {}
	for seed_value: int in 600:
		var engine: FaultEngine = FaultEngine.new(data, seed_value, &"center_operations")
		assert_true(engine.force_next("J2"))
		var draw: FaultDraw = engine.evaluate(&"ball_detected", &"running", PackedStringArray(), store, safety)
		assert_true(draw.ok)
		seen["%s/%d" % [draw.cause_id, draw.variant_index]] = true
	for cause: Dictionary in CoreTestSupport.causes_of("J2"):
		var cause_id: String = str(cause["cause_id"])
		for v: int in FaultEffects.variants("J2", cause_id).size():
			assert_true(seen.has("%s/%d" % [cause_id, v]), "%s variant %d occurs" % [cause_id, v])
	assert_eq(seen.size(), 8, "3 objects + 3 adjustments + spring + wiring")


func test_seeded_random_j2_draws_cover_every_cause() -> void:
	for cause: Dictionary in CoreTestSupport.causes_of("J2"):
		var cause_id: String = str(cause["cause_id"])
		var seed_value: int = CoreTestSupport.find_seed("J2", cause_id, 0)
		assert_ne(seed_value, -1)
		var engine: FaultEngine = FaultEngine.new(data, seed_value, &"center_operations")
		var draw: FaultDraw = engine.evaluate(&"pins_settled", &"running", PackedStringArray(), store, safety)
		assert_eq(draw.code, "J2")
		assert_eq(draw.cause_id, cause_id)
		assert_false(draw.forced)
		var window: Array[float] = CoreTestSupport.draw_window("J2")
		assert_true(draw.u >= window[0] and draw.u < window[1], "J2's window follows J1's")


func test_j2_diagnosis_narrows_to_the_actual_cause() -> void:
	# Observing every other cause's components rules them out (each variant contradicted); the
	# actual cause stays suspected and is confirmed by its own evidence.
	var sim: LaneSimulation = CoreTestSupport.new_sim(8)
	assert_true(sim.force_fault("J2", "table_height", 2))
	sim.handle_event(&"ball_detected")
	CoreTestSupport.isolate_rear(sim)
	CoreTestSupport.interact(sim, "table.assembly", "inspect")
	CoreTestSupport.interact(sim, "tower.ts2_spring", "inspect")
	CoreTestSupport.interact(sim, "wiring.switch_ts2", "measure", "ohmmeter")
	assert_eq(Array(sim.diagnostics.ruled_out_causes), ["wedged_object", "ts2_spring", "wiring"])
	assert_eq(sim.diagnostics.suspected_causes.size(), 1)
	assert_true(sim.diagnostics.confirmed_root_cause.is_empty(), "nothing abnormal observed yet")
	CoreTestSupport.interact(sim, "table.height_adjustment", "inspect")
	CoreTestSupport.interact(sim, "table.angle_adjustment.01", "inspect")
	assert_true(sim.diagnostics.confirmed_root_cause.is_empty(), "two of the three adjustments are fine")
	assert_false(sim.diagnostics.ruled_out_causes.has("table_height"), "one variant is still open")
	CoreTestSupport.interact(sim, "table.angle_adjustment.02", "inspect")
	assert_eq(sim.diagnostics.confirmed_root_cause, {"code": "J2", "cause_id": "table_height"})


func test_forced_j2_wiring_short() -> void:
	var engine: FaultEngine = FaultEngine.new(data, 1, &"center_operations")
	assert_true(engine.force_next("J2", "wiring", 0))
	assert_false(engine.force_next("J2", "wiring", 1), "p.6-12 J2 item 4 names only the wiring")
	assert_true(engine.force_next("J2", "wiring", 0))
	var draw: FaultDraw = engine.evaluate(&"ball_detected", &"running", PackedStringArray(), store, safety)
	var fault: ActiveFault = engine.apply(draw, store)
	assert_eq(fault.component_ids(), PackedStringArray(["wiring.switch_ts2"]))
	sensors.recompute()
	assert_eq(store.get_field(&"tower.switch_ts2", &"sensor_state"), "closed", "forced closed by the wiring short")
	assert_eq(store.get_field(&"tower.switch_ts2", &"electrical_condition"), "ok")


func test_seeded_random_draws_cover_every_cause() -> void:
	for cause: Dictionary in CoreTestSupport.j1_causes():
		var cause_id: String = str(cause["cause_id"])
		var seed_value: int = CoreTestSupport.find_j1_seed(cause_id, 0)
		assert_ne(seed_value, -1)
		var engine: FaultEngine = FaultEngine.new(data, seed_value, &"center_operations")
		var draw: FaultDraw = engine.evaluate(&"pins_settled", &"running", PackedStringArray(), store, safety)
		assert_eq(draw.code, "J1")
		assert_eq(draw.cause_id, cause_id)
		assert_false(draw.forced)
		var window: Array[float] = CoreTestSupport.draw_window("J1")
		assert_true(draw.u >= window[0] and draw.u < window[1], "J1's window follows EL's and EJ's")


func test_forced_cause_and_variant() -> void:
	var engine: FaultEngine = FaultEngine.new(data, 1, &"center_operations")
	assert_true(engine.force_next("J1", "ts1_short", 1))
	assert_true(engine.has_forced())
	var draw: FaultDraw = engine.evaluate(&"ball_detected", &"running", PackedStringArray(), store, safety)
	assert_eq([draw.code, draw.cause_id, draw.variant_index], ["J1", "ts1_short", 1])
	assert_false(engine.has_forced(), "a forced code is used once")
	var fault: ActiveFault = engine.apply(draw, store)
	assert_eq(store.get_field(&"wiring.switch_ts1", &"electrical_condition"), "shorted")
	assert_eq(store.get_field(&"table.switch_ts1", &"electrical_condition"), "ok")
	assert_eq(fault.component_ids(), PackedStringArray(["wiring.switch_ts1"]))
	assert_eq(engine.active_codes(), PackedStringArray(["J1"]))


func test_force_rejects_unknown_choices() -> void:
	var engine: FaultEngine = FaultEngine.new(data, 1, &"center_operations")
	assert_false(engine.force_next("ZZ"))
	assert_string_contains(engine.last_error, "unknown code")
	assert_false(engine.force_next("J1", "gremlins"))
	assert_false(engine.force_next("J1", "ts1_adjust", 1))
	assert_false(engine.force_next("J1", "", 0))
	assert_false(engine.has_forced())


func test_forced_code_still_needs_eligibility() -> void:
	var engine: FaultEngine = FaultEngine.new(data, 1, &"center_operations")
	engine.force_next("J1", "foreign_object", 2)
	var draw: FaultDraw = engine.evaluate(&"motion_completed", &"clearing", PackedStringArray(), store, safety)
	assert_false(draw.ok)
	assert_true(draw.reasons.has("not_in_state"))
	assert_eq(draw.code, "")
	assert_null(engine.apply(draw, store))
	engine.force_next("01")
	var pin_load: FaultDraw = engine.evaluate(&"motion_completed", &"running", PackedStringArray(), store, safety)
	assert_true(pin_load.ok)
	assert_eq(pin_load.cause_id, "distributor_jam")
	assert_false(engine.force_next("01", "table_too_high"), "an unmodelled alternative cannot be drawn")


func test_incident_uses_the_same_engine() -> void:
	var engine: FaultEngine = FaultEngine.new(data, 1, &"center_operations")
	var draw: FaultDraw = engine.inject("J1", "foreign_object", 1, &"running", store, safety)
	assert_true(draw.ok)
	assert_eq(draw.origin, FaultDraw.ORIGIN_INCIDENT)
	assert_eq(store.get_field(&"table.swing_shaft", &"obstruction"), "broken_part")
	var again: FaultDraw = engine.inject("J1", "ts1_adjust", 0, &"running", store, safety)
	assert_false(again.ok)
	assert_true(again.reasons.has("incompatible_active"))
	sensors.recompute()
	store.set_field(&"table.swing_shaft", &"obstruction", "none")
	var resolved: Array[ActiveFault] = engine.resolve(store)
	assert_eq(resolved.size(), 1)
	assert_eq(engine.active_faults.size(), 0)
