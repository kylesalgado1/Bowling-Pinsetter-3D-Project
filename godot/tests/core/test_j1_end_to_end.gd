extends GutTest
## J1 generate -> diagnose -> repair -> verify -> recover, for EVERY cause and variant, through the
## LaneSimulation facade only (events in, signals and state out). Generated twice per case: by the
## seeded probability draw (a seed found from the RNG) and by the developer force hook. Isolation
## alternates between the front (STOP/RUN) and the rear (mechanic's stop switch).


func _raise_by_seed(case: Dictionary) -> LaneSimulation:
	var seed_value: int = CoreTestSupport.find_j1_seed(str(case["cause_id"]), int(case["variant"]))
	assert_ne(seed_value, -1, "a seed exists")
	var sim: LaneSimulation = CoreTestSupport.new_sim(seed_value)
	sim.handle_event(&"ball_detected")
	assert_false(sim.last_draw.forced)
	return sim


func _raise_by_force(case: Dictionary) -> LaneSimulation:
	var sim: LaneSimulation = CoreTestSupport.new_sim(4242)
	assert_true(sim.force_fault("J1", str(case["cause_id"]), int(case["variant"])))
	sim.handle_event(&"motion_completed", {"component_id": &"table.assembly", "action": &"raise"})
	assert_true(sim.last_draw.forced)
	return sim


func _run_case(sim: LaneSimulation, case: Dictionary, rear: bool) -> void:
	var label: String = "%s/%d %s" % [case["cause_id"], case["variant"], "rear" if rear else "front"]
	# Generated: the CPU stopped, trouble light on (p.6-3), J1 derived from TS1 (p.6-12).
	assert_eq(sim.state(), &"stopped_fault", label)
	assert_true(sim.trouble_light, label)
	assert_eq(sim.displayed_code(), "J1", label)
	assert_eq(CoreTestSupport.sensor(sim, "table.switch_ts1"), "closed", label)
	assert_eq(sim.faults.active_codes(), PackedStringArray(["J1"]))
	var actual: ActiveFault = sim.diagnostics.actual_fault
	assert_eq([actual.cause_id, actual.variant_index], [case["cause_id"], case["variant"]], label)
	assert_eq(sim.diagnostics.suspected_causes.size(), 3)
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
	assert_eq(sim.diagnostics.confirmed_root_cause, {"code": "J1", "cause_id": case["cause_id"]}, label)
	assert_eq(sim.diagnostics.verification_status, &"none", "%s: observing is not a repair" % label)
	assert_signal_not_emitted(sim, "verification_changed", label)
	# Repair: the documented step, validated by Godot.
	var repair: Array = case["repair"]
	var fixed: InteractionResult = CoreTestSupport.interact(sim, repair[0], repair[1], repair[2])
	assert_true(fixed.allowed, "%s: %s" % [label, fixed.reason])
	assert_true(fixed.validated, label)
	var step: Array = case["step"]
	assert_signal_emitted_with_parameters(sim, "repair_step_validated", [StringName(step[0]), StringName(step[1])])
	assert_eq(CoreTestSupport.sensor(sim, "table.switch_ts1"), "open", "%s: TS1 follows the repair" % label)
	assert_eq(sim.displayed_code(), "J1", "%s: the display holds until restart" % label)
	assert_eq(sim.diagnostics.verification_status, &"pending")
	# Verify on the test cycle and recover (p.6-6 steps 5-6).
	if rear:
		CoreTestSupport.restart_rear(sim)
	else:
		CoreTestSupport.restart_front(sim)
	assert_signal_emitted_with_parameters(sim, "verification_changed", ["J1", &"passed"])
	assert_eq(sim.diagnostics.verification_status, &"passed", label)
	assert_eq(sim.state(), &"running", label)
	assert_eq(sim.displayed_code(), "", label)
	assert_false(sim.trouble_light, label)
	assert_signal_emitted_with_parameters(sim, "trouble_light_changed", [false])
	assert_eq(sim.faults.active_faults.size(), 0, label)
	assert_null(sim.diagnostics.actual_fault, label)
	assert_eq(sim.store.get_field(&"table.swing_shaft", &"fault_status"), "none")
	# Bowling resumes: further events keep it running (J1 is eligible again, no fault drawn yet).
	assert_false(sim.diagnostics.is_case_open())


func test_every_cause_and_variant_by_seeded_draw() -> void:
	var rear: bool = false
	for case: Dictionary in CoreTestSupport.J1_CASES:
		_run_case(_raise_by_seed(case), case, rear)
		rear = not rear


func test_every_cause_and_variant_by_force() -> void:
	var rear: bool = true
	for case: Dictionary in CoreTestSupport.J1_CASES:
		_run_case(_raise_by_force(case), case, rear)
		rear = not rear


func test_j1_retry_samples_each_cause_without_running_or_losing_the_case() -> void:
	for cause: Dictionary in CoreTestSupport.J1_CASES:
		var sim := _raise_by_force(cause)
		var original := sim.diagnostics.actual_fault
		sim.handle_event(&"controller_reset")
		assert_eq(sim.displayed_code(), "")
		watch_signals(sim)
		for attempt: int in 2:
			sim.handle_event(&"stop_run_changed", {"run": true, "retry_j1": true})
			assert_eq(sim.last_event_error, "")
			assert_eq(sim.displayed_code(), "J1")
			assert_eq(sim.diagnostics.verification_status, &"failed")
			assert_eq(sim.diagnostics.actual_fault, original)
			assert_eq(sim.diagnostics.case_number, 1)
			assert_true(sim.trouble_light)
			assert_eq(sim.state(), &"stopped_fault")
			assert_signal_emit_count(sim, "verification_changed", attempt + 1)
			assert_signal_emit_count(sim, "fault_raised", attempt + 1)
			assert_signal_not_emitted(sim, "machine_state_changed")
		var replay := LaneSimulation.replay(sim.data, 4242, &"center_operations", &"running", sim.event_log)
		assert_eq(replay.snapshot(), sim.snapshot())


func test_j1_retry_accepts_a_released_contact_without_an_unrelated_repair() -> void:
	var sim := CoreTestSupport.new_sim()
	sim.handle_event(&"switch_changed", {"component_id": &"table.switch_ts1", "closed": true})
	assert_eq(sim.displayed_code(), "J1")
	sim.handle_event(&"stop_run_changed", {"run": true, "retry_j1": true})
	assert_eq(sim.diagnostics.verification_status, &"failed")
	sim.handle_event(&"switch_changed", {"component_id": &"table.switch_ts1", "closed": false})
	assert_eq(sim.state(), &"stopped_fault")
	sim.handle_event(&"stop_run_changed", {"run": true, "retry_j1": true})
	assert_eq(sim.state(), &"running")
	assert_eq(sim.diagnostics.verification_status, &"passed")
	assert_eq(sim.displayed_code(), "")
	assert_false(sim.trouble_light)
	assert_false(sim.diagnostics.is_case_open())


var _listened: LaneSimulation = null
var _seen: Array = []


func _record(signal_name: String) -> void:
	_seen.append([signal_name, String(_listened.state()), _listened.trouble_light])


func test_signal_sequence_of_a_stop() -> void:
	var sim: LaneSimulation = CoreTestSupport.new_sim(1)
	sim.force_fault("J1", "foreign_object", 0)
	watch_signals(sim)
	# What a listener sees when each signal arrives.
	_listened = sim
	_seen = []
	for signal_name: String in ["display_changed", "trouble_light_changed", "machine_state_changed", "fault_raised"]:
		sim.connect(signal_name, _record.bind(signal_name).unbind(1 if signal_name != "machine_state_changed" else 2))
	sim.handle_event(&"pins_settled", {"standing_mask": 0})
	_listened = null
	assert_eq(_seen.size(), 4)
	assert_eq(_seen.back(), ["fault_raised", "stopped_fault", true], "fault_raised comes last, after the CPU stop (docs/EVENTS.md)")
	for entry: Array in _seen:
		assert_eq([entry[1], entry[2]], ["stopped_fault", true], "%s is delivered once the stop is consistent" % entry[0])
	assert_signal_emitted_with_parameters(sim, "fault_raised", ["J1"])
	assert_signal_emitted_with_parameters(sim, "display_changed", ["J1"])
	assert_signal_emitted_with_parameters(sim, "machine_state_changed", [&"running", &"stopped_fault"])
	assert_signal_emitted_with_parameters(sim, "trouble_light_changed", [true])
	assert_signal_emitted_with_parameters(sim, "component_state_changed", [&"table.swing_shaft", &"obstruction", "pin"], 0)
	assert_signal_emit_count(sim, "fault_raised", 1)


func test_a_second_j1_with_another_cause_opens_a_fresh_case() -> void:
	# SPEC section 10: the same code can need a different repair on another occasion.
	var sim: LaneSimulation = CoreTestSupport.new_sim(77)
	sim.force_fault("J1", "foreign_object", 0)
	sim.handle_event(&"ball_detected")
	CoreTestSupport.isolate_front(sim)
	CoreTestSupport.interact(sim, "table.swing_shaft", "inspect")
	CoreTestSupport.interact(sim, "table.swing_shaft", "clear_obstruction")
	CoreTestSupport.restart_front(sim)
	assert_eq(sim.state(), &"running")
	assert_eq(sim.diagnostics.verification_status, &"passed", "the closed case stays visible")
	var first_case: int = sim.diagnostics.case_number
	sim.force_fault("J1", "ts1_adjust", 0)
	sim.handle_event(&"pins_settled", {"standing_mask": 0})
	assert_eq(sim.state(), &"stopped_fault")
	assert_eq(sim.diagnostics.case_number, first_case + 1)
	assert_eq(sim.diagnostics.suspected_causes.size(), 3, "all causes suspected again")
	assert_true(sim.diagnostics.confirmed_root_cause.is_empty())
	assert_eq(sim.diagnostics.completed_inspections.size(), 0)
	assert_eq(sim.diagnostics.verification_status, &"none")
	assert_eq(sim.validator.completed_steps("J1"), [])
	var ctx: Dictionary = sim.context_snapshot(&"beginner", false)
	assert_eq(ctx["completed_steps"], [])
	assert_eq((ctx["repair_progress"] as Array)[0], {"procedure_id": "j1_foreign_object", "completed": 0, "total": 1})
	# The old repair does not apply: this time the mechanism needs adjusting.
	CoreTestSupport.isolate_front(sim)
	CoreTestSupport.interact(sim, "table.ts1_mechanism", "inspect")
	assert_eq(sim.diagnostics.confirmed_root_cause, {"code": "J1", "cause_id": "ts1_adjust"})
	assert_true(CoreTestSupport.interact(sim, "table.ts1_mechanism", "adjust").validated)
	CoreTestSupport.restart_front(sim)
	assert_eq(sim.state(), &"running")
	assert_eq(sim.faults.active_faults.size(), 0)


func test_a_reported_ts1_actuation_outlives_the_repair_until_the_scene_reports_open() -> void:
	# SensorModel precedence (d): the last physically reported actuation stays until the scene
	# reports the switch again. A scene that reported TS1 made must report it open once the swing
	# shaft is free, or J1 is derived again on the restart.
	var sim: LaneSimulation = CoreTestSupport.new_sim(78)
	sim.force_fault("J1", "foreign_object", 0)
	sim.handle_event(&"ball_detected")
	sim.handle_event(&"switch_changed", {"component_id": &"table.switch_ts1", "closed": true})
	CoreTestSupport.isolate_front(sim)
	assert_true(CoreTestSupport.interact(sim, "table.swing_shaft", "clear_obstruction").validated)
	assert_eq(CoreTestSupport.sensor(sim, "table.switch_ts1"), "closed", "still the reported actuation")
	CoreTestSupport.restart_front(sim)
	assert_eq(sim.state(), &"stopped_fault", "J1 derived again")
	assert_eq(sim.diagnostics.verification_status, &"failed")
	CoreTestSupport.isolate_front(sim)
	sim.handle_event(&"switch_changed", {"component_id": &"table.switch_ts1", "closed": false})
	CoreTestSupport.restart_front(sim)
	assert_eq(sim.state(), &"running")
	assert_eq(sim.diagnostics.verification_status, &"passed")
	assert_false(sim.trouble_light)
