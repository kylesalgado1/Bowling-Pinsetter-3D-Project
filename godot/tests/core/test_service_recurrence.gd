extends GutTest
## Keep one controller through an unresolved restart, verified repair
## and a fresh occurrence. A prior pass must never validate the new case.
## Free bowling suppresses unrelated random draws. The scenario hook applies
## variant 0 of a physical cause through the normal sensor model.

const EXAMPLE_CAUSE := {"EJ": "distributor_motor", "BA": "as_cable"}


func _healthy_cycle(sim: LaneSimulation) -> void:
	sim.handle_event(&"ball_detected")
	sim.handle_event(&"pins_settled", {"standing_mask": 1023})
	for action: StringName in [&"lower_guard", &"lower_to_detect", &"sweep_once", &"respot", &"raise_waiting"]:
		var part := NexgenCycle.TABLE if action in [&"lower_to_detect", &"respot"] else NexgenCycle.SWEEP
		sim.handle_event(&"motion_completed", {"component_id": part, "action": action})
	CoreTestSupport.run_with_pulses(sim, 41.0, 5.0)
	assert_eq(sim.state(), &"running")
	assert_eq(sim.displayed_code(), "")
	assert_false(sim.trouble_light)
	assert_false(sim.diagnostics.is_case_open())
	assert_true(sim.faults.active_faults.is_empty())


func _expected_delay_ms(code: String) -> int:
	# EL and EJ are the 6-5 / 6-12 watchdogs. Both pin checks use
	# the project's 40-second training interval.
	if NexgenCycle.is_load(code) or NexgenCycle.is_detector_test(code):
		return 40000
	return {"EL": 5000, "EJ": 6000}.get(code, 0)


func _expect_stop(sim: LaneSimulation, code: String) -> void:
	var limit := _expected_delay_ms(code)
	if limit > 0:
		CoreTestSupport.run_with_pulses(sim, (limit - 1) / 1000.0, 5.0)
		assert_eq(sim.displayed_code(), "")
		assert_eq(sim.monitors.elapsed_ms(code), limit - 1)
		sim.advance_time_ms(1)
	assert_eq(sim.displayed_code(), code)
	assert_true(sim.trouble_light)
	assert_true(sim.diagnostics.is_case_open())
	assert_eq(sim.faults.active_codes(), PackedStringArray([code]))
	assert_ne(sim.diagnostics.verification_status, &"passed")
	assert_false(sim.sensors.distributor_energized)


func _trigger(sim: LaneSimulation, code: String, cause: String) -> void:
	if NexgenCycle.is_detector_test(code):
		CoreTestSupport.isolate_front(sim)
		sim.handle_event(&"diagnostic_mode_changed", {"mode": &"machine_cycling", "enable_50_err": true})
		sim.handle_event(&"stop_run_changed", {"run": true, "switch_only": true})
		# A full test rack must pass before the plate is disturbed.
		sim.handle_event(&"pins_settled", {"standing_mask": 1023})
		sim.advance_time_ms(40000)
		assert_eq(sim.state(), &"machine_cycling_diagnostics")
		assert_eq(sim.displayed_code(), "")
	assert_true(sim.inject_incident(code, cause, 0), sim.last_event_error)
	if NexgenCycle.is_detector_test(code):
		sim.handle_event(&"pins_settled", {"standing_mask": 1023})
	if NexgenCycle.is_load(code):
		sim.handle_event(&"pin_loaded", {"position": int(code)})
		assert_eq(sim.sensors.reading_for(NexgenCycle.holder(int(code))), "open")
	_expect_stop(sim, code)
	assert_eq(sim.validator.completed_steps(code), [])
	assert_eq(sim.diagnostics.confirmed_root_cause, {})
	assert_eq(sim.diagnostics.completed_inspections, [])


func _attempt_wrong_repair(sim: LaneSimulation, code: String) -> void:
	var before := sim.store.snapshot()
	sim.handle_event(&"controller_reset")
	assert_eq(sim.store.snapshot(), before)
	assert_true(sim.diagnostics.is_case_open())
	CoreTestSupport.isolate_front(sim)
	# Service an adjacent station or plate, or try a valid repair
	# for a different malfunction after STOP.
	var wrong := "table.assembly" if code == "J1" else "table.swing_shaft"
	var action := "clear_obstruction"
	if NexgenCycle.is_load(code):
		wrong = String(NexgenCycle.station(int(code) % 10 + 1))
	elif NexgenCycle.is_detector_test(code):
		wrong = "table.pin_detector_plate.%02d" % (int(code) % 10 + 1)
		action = "adjust"
	elif NexgenCycle.is_interruption(code):
		wrong = "sweep.assembly"
	var result := CoreTestSupport.interact(sim, wrong, action)
	assert_false(result.allowed)
	assert_eq(result.reason_id, &"not_documented_step")
	assert_true(sim.validator.completed_steps(code).is_empty())
	sim.handle_event(&"stop_run_changed", {"run": true, "switch_only": true})
	sim.handle_event(&"stop_run_changed", {"run": true, "retry_fault": true})
	if _expected_delay_ms(code) > 0:
		assert_eq(sim.diagnostics.verification_status, &"pending")
	_expect_stop(sim, code)


func _repair(sim: LaneSimulation, code: String, procedure: Dictionary) -> void:
	CoreTestSupport.isolate_front(sim)
	CoreTestSupport.lock_out(sim)
	var step: Dictionary = procedure.steps[0]
	var target: String = step.target_component_id
	var action: String = step.interaction_type
	var electrical := action == "replace"
	var evidence := CoreTestSupport.interact(sim, target, "measure" if electrical else "inspect", "ohmmeter" if electrical else "")
	assert_true(evidence.allowed)
	assert_eq(sim.diagnostics.confirmed_root_cause, {"code": code, "cause_id": procedure.cause_id})
	var repair := CoreTestSupport.interact(sim, target, action)
	assert_true(repair.validated, repair.reason)
	assert_eq(sim.diagnostics.verification_status, &"pending")
	CoreTestSupport.power_up(sim)
	assert_eq(sim.displayed_code(), "PF")
	CoreTestSupport.restart_front(sim)
	if NexgenCycle.is_load(code):
		sim.handle_event(&"pin_loaded", {"position": int(code)})
		assert_eq(sim.sensors.reading_for(NexgenCycle.holder(int(code))), "closed")
	sim.handle_event(&"elevator_pulsed")
	assert_eq(sim.diagnostics.verification_status, &"passed")
	_healthy_cycle(sim)


func test_recurrence_after_verified_repair(value: Variant = use_parameters(Array(CoreTestSupport.data().code_order))) -> void:
	var code: String = value
	var sim := CoreTestSupport.new_sim(818, &"free_bowling")
	var procedure: Dictionary = sim.data.procedures[code][0]
	for candidate: Dictionary in sim.data.procedures[code]:
		if candidate.cause_id == EXAMPLE_CAUSE.get(code):
			procedure = candidate
	_healthy_cycle(sim)
	_trigger(sim, code, procedure.cause_id)
	var cause := sim.diagnostics.actual_fault
	_attempt_wrong_repair(sim, code)
	assert_true(cause.any_effect_holds(sim.store))
	_repair(sim, code, procedure)
	assert_false(cause.any_effect_holds(sim.store))
	var previous_case := sim.diagnostics.case_number
	_trigger(sim, code, procedure.cause_id)
	assert_eq(sim.diagnostics.case_number, previous_case + 1)
	assert_eq(sim.diagnostics.actual_fault.to_dict(), cause.to_dict())
	_compare_fallback_replay(sim)


func test_pf_recurrence_requires_another_acknowledgement() -> void:
	# PF is a display state after simulated power restoration, separate
	# from the fault registry. No mechanical repair can acknowledge it.
	var sim := CoreTestSupport.new_sim(819, &"free_bowling")
	for interruption: int in 2:
		_healthy_cycle(sim)
		CoreTestSupport.lock_out(sim)
		assert_eq(sim.state(), &"powered_off")
		CoreTestSupport.power_up(sim)
		assert_eq(sim.displayed_code(), "PF")
		sim.handle_event(&"controller_reset")
		CoreTestSupport.restart_front(sim)
		assert_eq(sim.state(), &"power_failure")
		assert_eq(sim.displayed_code(), "PF")
		assert_false(sim.sensors.distributor_energized)
		CoreTestSupport.isolate_front(sim)
		assert_false(CoreTestSupport.interact(sim, "table.swing_shaft", "clear_obstruction").allowed)
		CoreTestSupport.restart_front(sim)
		assert_eq(sim.state(), &"running")
		assert_eq(sim.displayed_code(), "")
		assert_eq(sim.diagnostics.case_number, 0)
	_compare_fallback_replay(sim)


## A save records sensor inputs, never engine-specific state. Rebuild the
## entire native service log in the fallback interpreter, including timers,
## component observations, repair evidence and the most recent transition.
func _compare_fallback_replay(sim: LaneSimulation) -> void:
	if sim.monitors.native == null:
		return
	var had_setting := OS.has_environment("BOWLINGSIM_NATIVE")
	var setting := OS.get_environment("BOWLINGSIM_NATIVE")
	OS.set_environment("BOWLINGSIM_NATIVE", "0")
	var replay := LaneSimulation.replay(sim.data, sim.rng_seed, sim.mode, sim.initial_state,
			JSON.parse_string(JSON.stringify(sim.event_log)), sim.monitors.manual_timing)
	if had_setting:
		OS.set_environment("BOWLINGSIM_NATIVE", setting)
	else:
		OS.unset_environment("BOWLINGSIM_NATIVE")
	assert_null(replay.monitors.native)
	assert_eq(replay.snapshot(), sim.snapshot(), "same service log on both engines")
