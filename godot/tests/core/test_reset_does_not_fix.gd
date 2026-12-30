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


func test_reset_never_fixes_j2() -> void:
	# Every J2 cause: a controller reset blanks the display only; the restart re-derives J2.
	for case: Dictionary in CoreTestSupport.J2_CASES:
		var label: String = "%s/%d" % [case["cause_id"], case["variant"]]
		var sim: LaneSimulation = CoreTestSupport.new_sim(34)
		assert_true(sim.force_fault("J2", str(case["cause_id"]), int(case["variant"])))
		sim.handle_event(&"pins_settled", {"standing_mask": 0})
		assert_eq(sim.displayed_code(), "J2", label)
		var components_before: Dictionary = sim.store.snapshot()
		sim.handle_event(&"controller_reset")
		assert_eq(sim.displayed_code(), "", label)
		assert_eq(sim.state(), &"stopped_fault", label)
		assert_true(sim.trouble_light, label)
		assert_eq(sim.store.snapshot(), components_before, "%s: no component changed" % label)
		assert_eq(CoreTestSupport.sensor(sim, "tower.switch_ts2"), "closed", label)
		for i: int in 3:
			CoreTestSupport.isolate_front(sim)
			sim.handle_event(&"controller_reset")
			CoreTestSupport.restart_front(sim)
			assert_eq(sim.state(), &"stopped_fault", "%s attempt %d" % [label, i])
			assert_eq(sim.displayed_code(), "J2", label)
			assert_eq(sim.diagnostics.verification_status, &"failed", label)
		assert_eq(sim.faults.active_codes(), PackedStringArray(["J2"]), label)
		assert_eq(sim.diagnostics.actual_fault.cause_id, str(case["cause_id"]), label)


func test_reset_never_fixes_el_ej_or_ba() -> void:
	# Every EL, EJ and BA variant: a controller reset blanks the display only; the fault stays, and
	# the restart brings the code back (EL / EJ after their watchdog runs out again, BA at once).
	for code: String in ["EL", "EJ", "BA"]:
		for case: Dictionary in CoreTestSupport.cases_of(code):
			var label: String = "%s %s" % [code, case["variant_id"]]
			var sim: LaneSimulation = CoreTestSupport.new_sim(35)
			assert_true(sim.force_variant(code, str(case["variant_id"])), label)
			sim.handle_event(&"ball_detected")
			if case["variant_id"] == "pin_in_accelerator":
				sim.handle_event(&"motion_blocked", {"component_id": &"ball_accelerator.assembly",
						"blocker_id": &"", "ball_against_pin": true})
			CoreTestSupport.advance(sim, 6.0)
			assert_eq(sim.displayed_code(), code, label)
			var components_before: Dictionary = sim.store.snapshot()
			for i: int in 3:
				sim.handle_event(&"controller_reset")
				assert_eq(sim.displayed_code(), "", label)
				assert_eq(sim.state(), &"stopped_fault", label)
				assert_true(sim.trouble_light, label)
				CoreTestSupport.isolate_front(sim)
				sim.handle_event(&"controller_reset")
				CoreTestSupport.restart_front(sim)
				sim.handle_event(&"elevator_pulsed")
				CoreTestSupport.advance(sim, 6.0)
				assert_eq(sim.state(), &"stopped_fault", "%s attempt %d" % [label, i])
				assert_eq(sim.displayed_code(), code, "%s attempt %d" % [label, i])
				assert_eq(sim.diagnostics.verification_status, &"failed", label)
			assert_eq(sim.faults.active_codes(), PackedStringArray([code]), label)
			assert_eq(sim.diagnostics.actual_fault.cause_id, str(case["cause_id"]), label)
			# Only operational_status (layer 2, a driven part) may differ; no root condition changed.
			for id: String in components_before:
				for field: String in ["obstruction", "mechanical_condition", "electrical_condition", "connection_status"]:
					assert_eq(sim.store.get_field(StringName(id), StringName(field)), (components_before[id] as Dictionary).get(field), "%s %s.%s" % [label, id, field])
