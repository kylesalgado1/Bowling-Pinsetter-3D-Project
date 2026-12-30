extends GutTest
## Exercise both engines through the same public virtual hardware port.
## Native runs fail if the library is absent or the class did not register.


func _manual() -> LaneSimulation:
	return LaneSimulation.new(CoreTestSupport.data(), 293, &"free_bowling", &"running", null, 0, null, true)


func test_engine_selection_and_independent_lane_logs() -> void:
	var banks: Array[LanePair] = []
	for first: int in [1, 3]:
		banks.append(LanePair.new(CoreTestSupport.data(), first, &"free_bowling"))
	var native := OS.get_environment("BOWLINGSIM_NATIVE") != "0"
	for bank: LanePair in banks:
		for lane: LaneSimulation in bank.lanes:
			assert_eq(lane.monitors.native != null, native)
			assert_eq(lane.state_machine.native, lane.monitors.native)
	banks[0].advance_time_ms(151)
	assert_true(banks[0].inject_incident(1, "BA", "as_cable", 0))
	assert_eq(banks[0].displayed_codes(), PackedStringArray(["BA", "BA"]))
	assert_eq(banks[1].displayed_codes(), PackedStringArray(["", ""]))
	if native:
		for lane: LaneSimulation in banks[0].lanes:
			var transitions: Array = lane.monitors.native.history()
			assert_eq(transitions.back(), {"clock_ms": 151, "state": "stopped_fault", "indication": "BA"})
		assert_eq(banks[1].lane(0).monitors.native.history().size(), 0)
		assert_eq(banks[1].lane(1).monitors.native.history().size(), 0)


func test_manual_holders_each_need_ninety_seconds_and_their_own_feedback() -> void:
	for spot: int in range(1, 11):
		var sim := _manual()
		var code := "%02d" % spot
		assert_true(sim.inject_incident(code))
		CoreTestSupport.run_with_pulses(sim, 89.999, 5.0)
		assert_eq(sim.monitors.elapsed_ms(code), 89999)
		assert_eq(sim.displayed_code(), "")
		sim.advance_time_ms(1)
		assert_eq(sim.displayed_code(), code)
		sim.handle_event(&"controller_reset")
		sim.handle_event(&"stop_run_changed", {"run": true, "retry_fault": true, "pin_supply_available": true})
		sim.handle_event(&"pin_loaded", {"position": spot})
		assert_eq(sim.diagnostics.verification_status, &"pending", "jammed holder rejects a load")
		CoreTestSupport.run_with_pulses(sim, 90.0, 5.0)
		assert_eq(sim.displayed_code(), code)
		CoreTestSupport.isolate_front(sim)
		CoreTestSupport.lock_out(sim)
		assert_true(CoreTestSupport.interact(sim, "distributor.pin_station." + code, "clear_obstruction").validated)
		CoreTestSupport.power_up(sim)
		CoreTestSupport.restart_front(sim)
		assert_eq(sim.state(), &"running")
		sim.handle_event(&"pin_loaded", {"position": 1 + spot % 10})
		assert_eq(sim.diagnostics.verification_status, &"pending")
		sim.handle_event(&"pin_loaded", {"position": spot})
		assert_eq(sim.diagnostics.verification_status, &"passed")
		assert_eq(sim.displayed_code(), "")
		assert_false(sim.monitors.load_requested(spot))


func test_manual_elevator_repair_waits_for_an_accepted_ec_edge() -> void:
	var sim := _manual()
	assert_true(sim.inject_incident("EJ", "distributor_motor", 0))
	sim.advance_time_ms(6000)
	assert_eq(sim.displayed_code(), "EJ")
	CoreTestSupport.isolate_front(sim)
	CoreTestSupport.lock_out(sim)
	assert_true(CoreTestSupport.interact(sim, "distributor.motor", "replace").validated)
	CoreTestSupport.power_up(sim)
	CoreTestSupport.restart_front(sim)
	sim.advance_time_ms(5999)
	assert_eq(sim.diagnostics.verification_status, &"pending")
	sim.handle_event(&"elevator_pulsed")
	assert_eq(sim.diagnostics.verification_status, &"passed")
	var replay := LaneSimulation.replay(sim.data, sim.rng_seed, sim.mode, sim.initial_state, JSON.parse_string(JSON.stringify(sim.event_log)), true)
	assert_eq(replay.snapshot(), sim.snapshot())


func test_manual_detector_needs_an_expected_pin_in_enabled_diagnostics() -> void:
	for spot: int in range(1, 11):
		var sim := _manual()
		var code := str(50 + spot % 10)
		CoreTestSupport.isolate_front(sim)
		sim.handle_event(&"diagnostic_mode_changed", {"mode": &"machine_cycling", "enable_50_err": true})
		assert_true(sim.inject_incident(code))
		sim.handle_event(&"pins_settled", {"standing_mask": 1023 ^ (1 << (spot - 1))})
		assert_eq(sim.displayed_code(), "")
		sim.handle_event(&"pins_settled", {"standing_mask": 1023})
		assert_eq(sim.displayed_code(), code)
		assert_eq(sim.clock_ms, 0)


func test_travel_and_electrical_override_survive_replay_without_an_incident() -> void:
	var sim := _manual()
	sim.handle_event(&"motion_completed", {"component_id": NexgenCycle.SWEEP, "action": &"lower_guard",
			"excursion": 980, "endpoint": 980})
	assert_eq(sim.displayed_code(), "")
	sim.handle_event(&"switch_changed", {"component_id": NexgenCycle.C, "closed": false})
	sim.handle_event(&"motion_completed", {"component_id": NexgenCycle.TABLE, "action": &"lower_to_set",
			"excursion": 1000, "endpoint": 0})
	assert_eq(sim.displayed_code(), "72")
	assert_null(sim.diagnostics.actual_fault)
	var replay := LaneSimulation.replay(sim.data, sim.rng_seed, sim.mode, sim.initial_state, sim.event_log, true)
	assert_eq(replay.snapshot(), sim.snapshot())


func test_open_ce_interlock_recurs_and_blocks_both_restarts() -> void:
	# IL is a manual reference. With this guarding profile an open
	# contact cuts power to the LCD, so no powered display is implied.
	var pair := LanePair.new(CoreTestSupport.data(), 35, &"free_bowling", &"running", true)
	for slot: int in 2:
		var contact := SafetyPowerController.INTERLOCK_IDS[slot]
		var other := SafetyPowerController.INTERLOCK_IDS[1 - slot]
		pair.handle_event(slot, &"switch_changed", {"component_id": contact, "closed": false})
		pair.handle_event(slot, &"controller_reset")
		pair.handle_event(slot, &"switch_changed", {"component_id": other, "closed": true})
		pair.handle_event(1 - slot, &"safety_restart_pressed")
		assert_eq(pair.states(), [&"powered_off", &"powered_off"])
		assert_eq(pair.displayed_codes(), PackedStringArray(["", ""]))
		assert_false(pair.power.interlocks_closed())
		pair.handle_event(slot, &"switch_changed", {"component_id": contact, "closed": true})
		assert_true(pair.power.ready_for_restart())
		pair.handle_event(slot, &"safety_restart_pressed")
		assert_eq(pair.displayed_codes(), PackedStringArray(["PF", "PF"]))
		pair.set_run_both(false)
		pair.set_run_both(true)
		assert_eq(pair.states(), [&"running", &"running"])
