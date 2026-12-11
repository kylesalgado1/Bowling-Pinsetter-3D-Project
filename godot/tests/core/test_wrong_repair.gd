extends GutTest
## A valid repair for a different cause is allowed and validated but fixes nothing: J1 stays,
## verification fails on the test cycle and the CPU stops the machine again.


func _stopped_j1(cause_id: String, variant: int) -> LaneSimulation:
	var sim: LaneSimulation = CoreTestSupport.new_sim(21)
	sim.force_fault("J1", cause_id, variant)
	sim.handle_event(&"ball_detected")
	CoreTestSupport.isolate_front(sim)
	return sim


func test_adjusting_ts1_does_not_clear_a_stuck_object() -> void:
	var sim: LaneSimulation = _stopped_j1("foreign_object", 2)
	var wrong: InteractionResult = CoreTestSupport.interact(sim, "table.ts1_mechanism", "adjust")
	assert_true(wrong.allowed, "a documented J1 step")
	assert_true(wrong.validated, "its own validation holds")
	assert_eq(CoreTestSupport.sensor(sim, "table.switch_ts1"), "closed", "TS1 still made")
	assert_eq(sim.store.get_field(&"table.swing_shaft", &"obstruction"), "tool")
	watch_signals(sim)
	CoreTestSupport.restart_front(sim)
	assert_signal_emitted_with_parameters(sim, "verification_changed", ["J1", &"failed"])
	assert_eq(sim.diagnostics.verification_status, &"failed")
	assert_signal_emitted_with_parameters(sim, "machine_state_changed", [&"clearing", &"running"], 0)
	assert_signal_emitted_with_parameters(sim, "machine_state_changed", [&"running", &"stopped_fault"], 1)
	assert_signal_emitted_with_parameters(sim, "fault_raised", ["J1"])
	assert_eq(sim.state(), &"stopped_fault", "the CPU stops again")
	assert_eq(sim.state_machine.last_transition["transition_id"], "cpu_stop")
	assert_eq(sim.displayed_code(), "J1")
	assert_true(sim.trouble_light)
	assert_eq(sim.faults.active_codes(), PackedStringArray(["J1"]))
	assert_eq(sim.diagnostics.actual_fault.cause_id, "foreign_object")
	assert_true(sim.diagnostics.is_case_open(), "same case, progress kept")
	assert_true(sim.validator.is_step_validated(&"j1_ts1_adjust", &"adjust_ts1_mechanism"))


func test_replacing_the_switch_does_not_fix_shorted_wiring() -> void:
	var sim: LaneSimulation = _stopped_j1("ts1_short", 1)
	var wrong: InteractionResult = CoreTestSupport.interact(sim, "table.switch_ts1", "replace")
	assert_true(wrong.validated)
	assert_eq(CoreTestSupport.sensor(sim, "table.switch_ts1"), "closed", "the wiring short still makes TS1")
	CoreTestSupport.restart_front(sim)
	assert_eq(sim.state(), &"stopped_fault")
	assert_eq(sim.diagnostics.verification_status, &"failed")
	# The right repair afterwards recovers the machine.
	CoreTestSupport.isolate_front(sim)
	assert_true(CoreTestSupport.interact(sim, "wiring.switch_ts1", "replace").validated)
	CoreTestSupport.restart_front(sim)
	assert_eq(sim.state(), &"running")
	assert_eq(sim.diagnostics.verification_status, &"passed")
	assert_eq(sim.faults.active_faults.size(), 0)


func test_clearing_the_shaft_does_not_fix_an_out_of_adjustment_mechanism() -> void:
	var sim: LaneSimulation = _stopped_j1("ts1_adjust", 0)
	assert_true(CoreTestSupport.interact(sim, "table.swing_shaft", "clear_obstruction").validated)
	assert_eq(sim.validator.verify("J1", sim.store, sim.safety), &"failed")
	CoreTestSupport.restart_front(sim)
	assert_eq(sim.state(), &"stopped_fault")
