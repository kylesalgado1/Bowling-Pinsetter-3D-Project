extends GutTest
## J2 generate -> diagnose -> repair -> verify -> recover, for EVERY cause and variant, through the
## LaneSimulation facade only (events in, signals and state out). Generated twice per case: by the
## seeded probability draw (a seed whose first u falls in J2's cumulative window, after J1's) and
## by the developer force hook. Isolation alternates between the front (STOP/RUN) and the rear
## (mechanic's stop switch). J2: TS2 made when the table is prevented from rising home (p.6-12).


func _raise_by_seed(case: Dictionary) -> LaneSimulation:
	var seed_value: int = CoreTestSupport.find_seed("J2", str(case["cause_id"]), int(case["variant"]))
	assert_ne(seed_value, -1, "a seed exists")
	var sim: LaneSimulation = CoreTestSupport.new_sim(seed_value)
	sim.handle_event(&"ball_detected")
	assert_false(sim.last_draw.forced)
	assert_eq(sim.last_draw.eligible, CoreTestSupport.running_codes(), "every running code is drawable")
	return sim


func _raise_by_force(case: Dictionary) -> LaneSimulation:
	var sim: LaneSimulation = CoreTestSupport.new_sim(4243)
	assert_true(sim.force_fault("J2", str(case["cause_id"]), int(case["variant"])))
	sim.handle_event(&"motion_completed", {"component_id": &"table.assembly", "action": &"raise"})
	assert_true(sim.last_draw.forced)
	return sim


func _run_case(sim: LaneSimulation, case: Dictionary, rear: bool) -> void:
	var label: String = "%s/%d %s" % [case["cause_id"], case["variant"], "rear" if rear else "front"]
	# Generated: the CPU stopped, trouble light on (p.6-3), J2 derived from TS2 (p.6-12).
	assert_eq(sim.state(), &"stopped_fault", label)
	assert_true(sim.trouble_light, label)
	assert_eq(sim.displayed_code(), "J2", label)
	assert_eq(CoreTestSupport.sensor(sim, "tower.switch_ts2"), "closed", label)
	assert_eq(CoreTestSupport.sensor(sim, "table.switch_ts1"), "open", "%s: J2 does not touch TS1" % label)
	assert_eq(sim.faults.active_codes(), PackedStringArray(["J2"]))
	var actual: ActiveFault = sim.diagnostics.actual_fault
	assert_eq([actual.code, actual.cause_id, actual.variant_index], ["J2", case["cause_id"], case["variant"]], label)
	assert_eq(sim.diagnostics.suspected_causes.size(), 4, "%s: the four p.6-12 J2 items" % label)
	# Isolate (p.6-3 step 1).
	if rear:
		CoreTestSupport.isolate_rear(sim)
	else:
		CoreTestSupport.isolate_front(sim)
	assert_eq(sim.state(), &"clearing", label)
	assert_true(sim.safety.is_isolated())
	# Diagnose: inspect or measure the cause's component; the engine confirms the cause.
	var observe: Array = case["observe"]
	watch_signals(sim)
	var seen: InteractionResult = CoreTestSupport.interact(sim, observe[0], observe[1], observe[2])
	assert_true(seen.allowed, "%s: %s" % [label, seen.reason])
	assert_eq(sim.diagnostics.confirmed_root_cause, {"code": "J2", "cause_id": case["cause_id"]}, label)
	assert_eq(sim.diagnostics.verification_status, &"none", "%s: observing is not a repair" % label)
	assert_signal_not_emitted(sim, "verification_changed", label)
	# Repair: the documented step, validated by Godot.
	var repair: Array = case["repair"]
	var fixed: InteractionResult = CoreTestSupport.interact(sim, repair[0], repair[1], repair[2])
	assert_true(fixed.allowed, "%s: %s" % [label, fixed.reason])
	assert_true(fixed.validated, label)
	var step: Array = case["step"]
	assert_signal_emitted_with_parameters(sim, "repair_step_validated", [StringName(step[0]), StringName(step[1])])
	assert_eq(CoreTestSupport.sensor(sim, "tower.switch_ts2"), "open", "%s: TS2 follows the repair" % label)
	assert_eq(sim.displayed_code(), "J2", "%s: the display holds until restart" % label)
	assert_eq(sim.diagnostics.verification_status, &"pending")
	# Verify on the test cycle and recover (p.6-6 steps 5-6).
	if rear:
		CoreTestSupport.restart_rear(sim)
	else:
		CoreTestSupport.restart_front(sim)
	assert_signal_emitted_with_parameters(sim, "verification_changed", ["J2", &"passed"])
	assert_eq(sim.diagnostics.verification_status, &"passed", label)
	assert_eq(sim.state(), &"running", label)
	assert_eq(sim.displayed_code(), "", label)
	assert_false(sim.trouble_light, label)
	assert_signal_emitted_with_parameters(sim, "trouble_light_changed", [false])
	assert_eq(sim.faults.active_faults.size(), 0, label)
	assert_null(sim.diagnostics.actual_fault, label)
	assert_eq(sim.store.get_field(StringName(str(repair[0])), &"fault_status"), "none", label)
	assert_false(sim.diagnostics.is_case_open())


func test_every_cause_and_variant_by_seeded_draw() -> void:
	var rear: bool = false
	for case: Dictionary in CoreTestSupport.J2_CASES:
		_run_case(_raise_by_seed(case), case, rear)
		rear = not rear


func test_every_cause_and_variant_by_force() -> void:
	var rear: bool = true
	for case: Dictionary in CoreTestSupport.J2_CASES:
		_run_case(_raise_by_force(case), case, rear)
		rear = not rear


func test_the_j2_window_follows_j1_in_data_order() -> void:
	# SPEC section 8 step 4: cumulative selection in data order (new codes 0.0235, EL 0.002, EJ 0.004, J1 0.005,
	# J2 0.003, BA 0.001), so J2 is drawn for u in [0.0345, 0.0375).
	var window: Array[float] = CoreTestSupport.draw_window("J2")
	assert_almost_eq(window[0], 0.0345, 1e-12)
	assert_almost_eq(window[1], 0.0375, 1e-12)
	var seed_value: int = CoreTestSupport.find_seed("J2", "wiring", 0)
	var sim: LaneSimulation = CoreTestSupport.new_sim(seed_value)
	sim.handle_event(&"pins_settled", {"standing_mask": 0})
	assert_true(sim.last_draw.u >= 0.0345 and sim.last_draw.u < 0.0375)
	assert_eq(sim.last_draw.code, "J2")


func test_the_alternative_angle_steps_complete_one_order_level() -> void:
	# ADR 0001: steps sharing an order are alternatives. Adjusting Angle "2" when Angle "1" is the
	# fault is allowed and validated, but TS2 stays made and verification fails.
	var sim: LaneSimulation = CoreTestSupport.new_sim(5)
	assert_true(sim.force_fault("J2", "table_height", 1))
	sim.handle_event(&"ball_detected")
	CoreTestSupport.isolate_front(sim)
	assert_true(CoreTestSupport.interact(sim, "table.angle_adjustment.02", "adjust").validated)
	assert_eq(sim.validator.repair_progress("J2")[1], {"procedure_id": "j2_table_height", "completed": 1, "total": 1})
	assert_eq(CoreTestSupport.sensor(sim, "tower.switch_ts2"), "closed")
	CoreTestSupport.restart_front(sim)
	assert_eq(sim.state(), &"stopped_fault")
	assert_eq(sim.diagnostics.verification_status, &"failed")
	CoreTestSupport.isolate_front(sim)
	assert_true(CoreTestSupport.interact(sim, "table.angle_adjustment.01", "adjust").validated)
	CoreTestSupport.restart_front(sim)
	assert_eq(sim.state(), &"running")
	assert_eq(sim.diagnostics.verification_status, &"passed")


## J1 and J2 share no effect component (FaultEngine incompatibility rule), so both can be active at
## once (the facade stops on the first raise, so this is checked on the engines directly). J1
## comes first in data order and is derived first; once it is repaired, J2 is derived.
func test_both_active_display_j1_first_then_j2() -> void:
	var store: ComponentStore = ComponentStore.new(CoreTestSupport.data().components)
	var sensors: SensorModel = SensorModel.new(store)
	var safety: SafetyState = SafetyState.new()
	sensors.recompute()
	var engine: FaultEngine = FaultEngine.new(CoreTestSupport.data(), 1, &"center_operations")
	assert_true(engine.inject("J2", "wedged_object", 0, &"running", store, safety).ok)
	sensors.recompute()
	assert_true(engine.inject("J1", "ts1_adjust", 0, &"running", store, safety).ok, "J1 is still eligible: TS1 open, no shared component")
	sensors.recompute()
	var diagnostics: DiagnosticEngine = DiagnosticEngine.new(CoreTestSupport.data())
	assert_eq(diagnostics.derive_code(store), "J1", "data order: J1 before J2")
	store.set_field(&"table.ts1_mechanism", &"mechanical_condition", "ok")
	sensors.recompute()
	assert_eq(diagnostics.derive_code(store), "J2")
	assert_eq(engine.resolve(store).size(), 1)
	assert_eq(engine.active_codes(), PackedStringArray(["J2"]))
