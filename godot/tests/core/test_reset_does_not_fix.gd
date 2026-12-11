extends GutTest
## SPEC hard rule: a controller reset clears only the display. The actual fault stays; the next
## restart attempt re-derives J1 and the CPU stops the machine again.


func test_reset_blanks_the_display_only() -> void:
	var sim: LaneSimulation = CoreTestSupport.new_sim(31)
	sim.force_fault("J1", "ts1_adjust", 0)
	sim.handle_event(&"ball_detected")
	assert_eq(sim.displayed_code(), "J1")
	var components_before: Dictionary = sim.store.snapshot()
	watch_signals(sim)
	sim.handle_event(&"controller_reset")
	assert_signal_emitted_with_parameters(sim, "display_changed", [""])
	assert_signal_not_emitted(sim, "machine_state_changed")
	assert_eq(sim.displayed_code(), "")
	assert_eq(sim.state(), &"stopped_fault")
	assert_eq(sim.state_machine.last_transition["transition_id"], "controller_reset")
	assert_true(sim.trouble_light, "the light stays on")
	assert_eq(sim.store.snapshot(), components_before, "no component changed")
	assert_eq(CoreTestSupport.sensor(sim, "table.switch_ts1"), "closed")
	assert_eq(sim.faults.active_codes(), PackedStringArray(["J1"]), "actual fault still active")
	assert_not_null(sim.diagnostics.actual_fault)
	assert_eq(sim.diagnostics.derived_code, "J1")
	# Other events do not bring the display back; only the CPU re-reading on a restart does.
	CoreTestSupport.isolate_front(sim)
	assert_eq(sim.displayed_code(), "")
	CoreTestSupport.interact(sim, "table.ts1_mechanism", "inspect")
	assert_eq(sim.displayed_code(), "")


func test_next_restart_attempt_rederives_and_stops_again() -> void:
	var sim: LaneSimulation = CoreTestSupport.new_sim(32)
	sim.force_fault("J1", "foreign_object", 1)
	sim.handle_event(&"ball_detected")
	sim.handle_event(&"controller_reset")
	CoreTestSupport.isolate_front(sim)
	watch_signals(sim)
	CoreTestSupport.restart_front(sim)
	assert_signal_emitted_with_parameters(sim, "fault_raised", ["J1"])
	assert_signal_emitted_with_parameters(sim, "display_changed", ["J1"])
	assert_eq(sim.state(), &"stopped_fault")
	assert_eq(sim.displayed_code(), "J1")
	assert_true(sim.trouble_light)
	assert_eq(sim.faults.active_codes(), PackedStringArray(["J1"]))
	assert_eq(sim.diagnostics.verification_status, &"failed")


func test_reset_repeatedly_never_fixes() -> void:
	var sim: LaneSimulation = CoreTestSupport.new_sim(33)
	sim.force_fault("J1", "ts1_short", 0)
	sim.handle_event(&"ball_detected")
	for i: int in 5:
		sim.handle_event(&"controller_reset")
		CoreTestSupport.isolate_rear(sim)
		CoreTestSupport.restart_rear(sim)
		assert_eq(sim.state(), &"stopped_fault", "attempt %d" % i)
		assert_eq(sim.displayed_code(), "J1")
	assert_eq(sim.store.get_field(&"table.switch_ts1", &"electrical_condition"), "shorted")
