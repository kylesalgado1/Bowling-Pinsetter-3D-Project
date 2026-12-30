extends GutTest
## All cycle-specific cases, through documented scene inputs and repair
## interactions only. This exercises the production diagnostic pipeline.

const CONTACTS: Array[String] = [
	"table.switch_a", "switch_cluster.switch_b", "switch_cluster.switch_c",
	"switch_cluster.switch_d", "sweep.switch_sm", "sweep.switch_g",
	"table.switch_st", "tower.switch_oor",
]


func _machine() -> LaneSimulation:
	# Suppress unrelated probability draws, retain physical fault response.
	return CoreTestSupport.new_sim(455, &"free_bowling")


func _motion(sim: LaneSimulation, component: StringName, action: StringName) -> void:
	sim.handle_event(&"motion_completed", {"component_id": component, "action": action})


func _diagnostic(sim: LaneSimulation, enable: bool) -> void:
	CoreTestSupport.isolate_front(sim)
	sim.handle_event(&"diagnostic_mode_changed", {"mode": &"machine_cycling", "enable_50_err": enable})


func _repair(sim: LaneSimulation, code: String, target: String, action: String) -> void:
	assert_eq(sim.displayed_code(), code, code)
	assert_true(sim.trouble_light, code)
	assert_true(sim.diagnostics.is_case_open(), code)
	assert_eq(sim.diagnostics.case_code, code)
	var before: Dictionary = sim.store.snapshot()
	sim.handle_event(&"controller_reset")
	assert_eq(sim.store.snapshot(), before, "reset is not a repair " + code)
	if not sim.safety.is_isolated():
		assert_false(CoreTestSupport.interact(sim, target, action).allowed, "CPU stop alone refused " + code)
	CoreTestSupport.isolate_front(sim)
	var evidence: InteractionResult
	if action == "replace":
		evidence = CoreTestSupport.interact(sim, target, "measure", "ohmmeter")
	else:
		evidence = CoreTestSupport.interact(sim, target, "inspect")
	assert_true(evidence.allowed, code)
	assert_false(sim.diagnostics.confirmed_root_cause.is_empty(), code)
	var result: InteractionResult = CoreTestSupport.interact(sim, target, action)
	assert_true(result.validated and result.allowed, "%s %s" % [code, result.reason])
	assert_eq(sim.diagnostics.verification_status, &"pending", code)
	assert_true(sim.power.main_power_on)
	assert_false(sim.safety.main_power_off)
	assert_false(sim.safety.main_power_locked_out)
	assert_ne(sim.state(), &"power_failure")
	CoreTestSupport.restart_front(sim)
	assert_eq(sim.state(), &"running", code)
	assert_eq(sim.diagnostics.verification_status, &"passed", code)
	assert_false(sim.trouble_light, code)
	assert_false(sim.diagnostics.is_case_open(), code)
	assert_true(sim.faults.active_faults.is_empty(), code)
	assert_eq(sim.displayed_code(), "", code)
	var replayed: LaneSimulation = LaneSimulation.replay(sim.data, sim.rng_seed, sim.mode, sim.initial_state, sim.event_log)
	assert_eq(replayed.snapshot(), sim.snapshot(), code)


func test_each_holder_times_out_independently() -> void:
	for spot: int in range(1, 11):
		var sim: LaneSimulation = _machine()
		var code: String = "%02d" % spot
		assert_true(sim.inject_incident(code))
		sim.handle_event(&"timer_expired", {"timer_id": &"pin_load_90s"})
		sim.handle_event(&"pin_loaded", {"position": spot})
		assert_eq(CoreTestSupport.sensor(sim, "table.pinholder_switch." + code), "open", "jam prevents closure")
		CoreTestSupport.run_with_pulses(sim, 39.999, 5.0)
		assert_eq(sim.displayed_code(), "")
		sim.advance_time_ms(1)
		assert_eq(sim.state(), &"stopped_fault", code)
		_repair(sim, code, "distributor.pin_station." + code, "clear_obstruction")
		sim.handle_event(&"pin_loaded", {"position": spot})
		assert_eq(CoreTestSupport.sensor(sim, "table.pinholder_switch." + code), "closed")
		assert_false(sim.monitors.is_armed(code))


func test_scene_requests_cancel_only_on_the_correct_load() -> void:
	var sim: LaneSimulation = _machine()
	_motion(sim, &"table.pinholder.08", &"request_load")
	CoreTestSupport.run_with_pulses(sim, 35.0)
	_motion(sim, &"table.pinholder.04", &"request_load")
	_motion(sim, &"table.pinholder.08", &"request_load")
	assert_true(sim.draw_log.is_empty(), "loading observations are not additional machine cycles")
	assert_eq(sim.monitors.elapsed_ms("08"), 35000, "a repeated request cannot reset the clock")
	sim.handle_event(&"pin_loaded", {"position": 8})
	CoreTestSupport.run_with_pulses(sim, 39.999)
	assert_eq(sim.displayed_code(), "")
	sim.advance_time_ms(1)
	assert_eq(sim.displayed_code(), "04")
	assert_null(sim.diagnostics.actual_fault)
	CoreTestSupport.isolate_front(sim)
	CoreTestSupport.restart_front(sim)
	assert_eq(sim.state(), &"stopped_fault", "a still-empty request cannot restart without supply")
	sim.handle_event(&"pin_loaded", {"position": 4})
	assert_eq(sim.state(), &"stopped_fault", "supplying the pin still requires RUN")
	CoreTestSupport.isolate_front(sim)
	CoreTestSupport.restart_front(sim)
	assert_eq(sim.state(), &"running")


func test_stopped_holder_removal_opens_contact_and_waits_for_drive_to_time_out() -> void:
	var sim := CoreTestSupport.new_sim(53, &"mechanic_training")
	assert_true(sim.force_fault("03"))
	sim.handle_event(&"pin_loaded", {"position": 9})
	assert_eq(CoreTestSupport.sensor(sim, "table.pinholder_switch.09"), "closed")
	CoreTestSupport.isolate_front(sim)
	_motion(sim, &"table.pinholder.09", &"request_load")
	assert_eq(CoreTestSupport.sensor(sim, "table.pinholder_switch.09"), "open")
	_motion(sim, &"table.pinholder.08", &"request_load")
	sim.handle_event(&"pin_loaded", {"position": 8})
	sim.handle_event(&"motion_completed", {"component_id": &"sweep.assembly", "action": &"lower_guard", "manual": true})
	assert_eq(CoreTestSupport.sensor(sim, "sweep.switch_g"), "open", "STOP still suppresses stroke sampling")
	sim.advance_time_ms(45000)
	assert_eq(sim.state(), &"stopped_by_operator")
	assert_false(sim.monitors.is_armed("09"))
	assert_eq(sim.monitors.elapsed_ms("09"), 0)
	sim.handle_event(&"stop_run_changed", {"run": true, "switch_only": true})
	sim.advance_time_ms(1000)
	assert_false(sim.monitors.is_armed("09"), "the RUN switch alone does not start the drive")
	CoreTestSupport.restart_front(sim)
	assert_false(sim.monitors.is_armed("08"), "a replacement while stopped satisfies only that holder")
	assert_true(sim.monitors.is_armed("09"))
	CoreTestSupport.run_with_pulses(sim, 39.999)
	assert_eq(sim.displayed_code(), "")
	assert_eq(sim.monitors.elapsed_ms("09"), 39999)
	sim.advance_time_ms(1)
	assert_eq(sim.state(), &"stopped_fault")
	assert_eq(sim.displayed_code(), "09")
	assert_true(sim.draw_log.is_empty())
	assert_true(sim.faults.has_forced())
	var inputs: Array = JSON.parse_string(JSON.stringify(sim.event_log))
	var copy := LaneSimulation.replay(sim.data, sim.rng_seed, sim.mode, sim.initial_state, inputs)
	assert_eq(copy.snapshot(), sim.snapshot())


func test_every_standing_pin_in_cycling_diagnostics_only() -> void:
	for spot: int in range(1, 11):
		var sim: LaneSimulation = _machine()
		var code: String = str(50 + spot % 10)
		assert_false(sim.inject_incident(code))
		_diagnostic(sim, false)
		assert_false(sim.inject_incident(code))
		sim.handle_event(&"diagnostic_mode_changed", {"mode": &"off", "enable_50_err": false})
		_diagnostic(sim, true)
		if spot % 2 == 0:
			sim.handle_event(&"pin_loaded", {"position": spot})
		assert_true(sim.inject_incident(code), code)
		assert_eq(sim.displayed_code(), "", code)
		sim.handle_event(&"pins_settled", {"standing_mask": 1023 ^ (1 << (spot - 1))})
		assert_eq(sim.displayed_code(), "", "absent pins do not count")
		sim.handle_event(&"pins_settled", {"standing_mask": 1023})
		var sampled: Array = sim.data.error_codes[code]["sensor_conditions"]
		assert_true(Predicate.evaluate_all(sampled, sim.store, null), "failed edge, regardless of polarity")
		sim.advance_time_ms(39999)
		assert_eq(sim.state(), &"machine_cycling_diagnostics", code)
		assert_eq(sim.displayed_code(), "", code)
		sim.advance_time_ms(1)
		assert_eq(sim.state(), &"stopped_fault", code)
		_repair(sim, code, "table.pin_detector_plate.%02d" % spot, "adjust")
		assert_false(Predicate.evaluate_all(sampled, sim.store, null), "the next good stroke clears the failed edge")


func test_pin_fault_stays_stopped_after_reset_and_unrepaired_restart() -> void:
	for code: String in ["09", "59"]:
		var sim := _machine()
		if code == "59":
			_diagnostic(sim, true)
		assert_true(sim.inject_incident(code))
		if code == "59":
			sim.handle_event(&"pins_settled", {"standing_mask": 1023})
		CoreTestSupport.run_with_pulses(sim, 40.0)
		assert_eq(sim.displayed_code(), code)
		assert_eq(sim.state(), &"stopped_fault")
		sim.handle_event(&"controller_reset")
		assert_true(sim.diagnostics.is_case_open())
		CoreTestSupport.isolate_front(sim)
		CoreTestSupport.lock_out(sim)
		CoreTestSupport.power_up(sim)
		CoreTestSupport.restart_front(sim)
		assert_eq(sim.state(), &"stopped_fault", code)
		assert_eq(sim.displayed_code(), code)
		assert_eq(sim.diagnostics.verification_status, &"failed")
		assert_eq(sim.diagnostics.case_number, 1)
		assert_eq(sim.store.get_field(&"distributor.motor", &"operational_status"), "stopped")
		sim.advance_time(45.0)
		assert_eq(sim.displayed_code(), code)
		if code == "09":
			_repair(sim, code, "distributor.pin_station.09", "clear_obstruction")
		else:
			_repair(sim, code, "table.pin_detector_plate.09", "adjust")


func test_retry_clears_when_the_requested_pin_arrives_without_a_repair_step() -> void:
	var sim := _machine()
	_motion(sim, &"table.pinholder.09", &"request_load")
	CoreTestSupport.run_with_pulses(sim, 40.0)
	assert_eq(sim.displayed_code(), "09")
	sim.handle_event(&"stop_run_changed", {"run": true, "retry_fault": true, "pin_supply_available": false})
	assert_eq(sim.state(), &"running")
	assert_eq(sim.diagnostics.verification_status, &"pending")
	CoreTestSupport.run_with_pulses(sim, 39.999)
	sim.handle_event(&"pin_loaded", {"position": 9})
	assert_eq(sim.diagnostics.verification_status, &"passed")
	CoreTestSupport.run_with_pulses(sim, 45.0)
	assert_eq(sim.displayed_code(), "")
	assert_eq(sim.state(), &"running")
	assert_false(sim.trouble_light)


func test_detector_retry_replays_the_remaining_time_and_reports_the_same_spot() -> void:
	for code: String in ["50", "59"]:
		var sim := _machine()
		_diagnostic(sim, true)
		sim.handle_event(&"stop_run_changed", {"run": true, "switch_only": true})
		assert_true(sim.inject_incident(code))
		sim.handle_event(&"pins_settled", {"standing_mask": 1023})
		CoreTestSupport.run_with_pulses(sim, 40.0)
		assert_eq(sim.displayed_code(), code)
		sim.handle_event(&"stop_run_changed", {"run": true, "retry_fault": true})
		assert_eq(sim.state(), &"running")
		assert_eq(sim.displayed_code(), "")
		CoreTestSupport.run_with_pulses(sim, 39.999)
		assert_eq(sim.monitors.elapsed_ms(code), 39999)
		var inputs: Array = JSON.parse_string(JSON.stringify(sim.event_log))
		var replayed := LaneSimulation.replay(sim.data, sim.rng_seed, sim.mode, sim.initial_state, inputs)
		assert_eq(replayed.snapshot(), sim.snapshot())
		replayed.advance_time_ms(1)
		assert_eq(replayed.state(), &"stopped_fault")
		assert_eq(replayed.displayed_code(), code)


func test_detector_wait_survives_repeat_samples_and_cancels_on_a_good_check() -> void:
	var sim := _machine()
	_diagnostic(sim, true)
	var pin := &"table.pinholder_switch.09"
	sim.handle_event(&"switch_changed", {"component_id": pin, "closed": false})
	sim.handle_event(&"pins_settled", {"standing_mask": 1023})
	sim.advance_time(32.0)
	sim.handle_event(&"pins_settled", {"standing_mask": 1023})
	sim.advance_time_ms(7999)
	assert_eq(sim.displayed_code(), "")
	sim.handle_event(&"pins_settled", {"standing_mask": 1023 ^ (1 << 8)})
	sim.advance_time(45.0)
	assert_eq(sim.displayed_code(), "", "no longer testing position 9")
	sim.handle_event(&"pins_settled", {"standing_mask": 1023})
	sim.advance_time(30.0)
	sim.handle_event(&"pins_settled", {"standing_mask": 1023})
	sim.advance_time(10.0)
	assert_eq(sim.displayed_code(), "59")
	CoreTestSupport.isolate_front(sim)
	CoreTestSupport.restart_front(sim)
	assert_eq(sim.displayed_code(), "59", "a stuck detector cannot verify on a static plate check")


func test_each_contact_compared_on_its_own_command() -> void:
	for index: int in CONTACTS.size():
		for base: int in [60, 70]:
			if base + index == 77:
				continue
			var code: String = str(base + index)
			var sim: LaneSimulation = _machine()
			assert_true(sim.inject_incident(code), code)
			assert_eq(String(sim.cycle.failed_contact), CONTACTS[index])
			assert_eq(sim.cycle.expected_closed, base == 70)
			if code == "75":
				_repair(sim, code, "sweep.assembly", "clear_obstruction")
			else:
				_repair(sim, code, CONTACTS[index], "replace")


func test_oor_suppresses_detection_and_stops_at_home_with_guard_down() -> void:
	var sim: LaneSimulation = _machine()
	sim.handle_event(&"motion_blocked", {"component_id": &"table.assembly", "blocker_id": &"lane.playing_surface"})
	assert_eq(sim.displayed_code(), "")
	_motion(sim, &"sweep.assembly", &"lower_guard")
	_motion(sim, &"table.assembly", &"lower_to_detect")
	assert_true(sim.cycle.oor_at_b)
	assert_eq(CoreTestSupport.sensor(sim, "table.switch_a"), "closed")
	assert_eq(CoreTestSupport.sensor(sim, "sweep.switch_g"), "closed")
	assert_eq(CoreTestSupport.sensor(sim, "table.switch_st"), "closed")
	_repair(sim, "P0", "lane.playing_surface", "clear_obstruction")


func test_all_six_incomplete_clears_match_their_independent_switch_signature() -> void:
	for index: int in 6:
		var sim: LaneSimulation = _machine()
		var code: String = str(90 + index)
		assert_true(sim.inject_incident(code), code)
		assert_eq(sim.diagnostics.derive_invalid_state(sim.store), code)
		assert_eq(sim.state(), StringName("invalid_%d" % index))
		_repair(sim, code, "sweep.assembly", "adjust")


func test_electrical_mismatch_from_a_scene_without_a_fault_draw() -> void:
	var sim: LaneSimulation = _machine()
	sim.handle_event(&"switch_changed", {"component_id": &"switch_cluster.switch_c", "closed": false})
	assert_eq(sim.displayed_code(), "")
	_motion(sim, &"sweep.assembly", &"lower_guard")
	assert_eq(sim.displayed_code(), "")
	_motion(sim, &"table.assembly", &"lower_to_detect")
	assert_eq(sim.displayed_code(), "72")
	assert_null(sim.diagnostics.actual_fault)


func test_physical_jam_is_not_a_thermal_contact() -> void:
	var pair: LanePair = LanePair.new(CoreTestSupport.data(), 77, &"free_bowling")
	pair.handle_event(1, &"motion_blocked", {"component_id": &"ball_accelerator.assembly", "blocker_id": &"lane.playing_surface"})
	assert_eq(pair.accelerator_owner(), 1)
	assert_true(pair.link.blocked())
	assert_false(pair.link.overload_signal())
	pair.advance_time_ms(AcceleratorLink.STALL_TRIP_MS - 1)
	assert_eq(pair.displayed_codes(), PackedStringArray(["", ""]))
	pair.advance_time_ms(1)
	assert_true(pair.link.thermal_open())
	assert_eq(pair.displayed_codes(), PackedStringArray(["BA", "BA"]))
	var replayed: LanePair = LanePair.replay(CoreTestSupport.data(), 77, &"free_bowling", &"running", pair.input_log)
	assert_eq(replayed.snapshot(), pair.snapshot())


func test_physical_jam_can_be_cleared_before_it_trips() -> void:
	var sim: LaneSimulation = _machine()
	sim.handle_event(&"motion_blocked", {"component_id": &"ball_accelerator.assembly", "blocker_id": &"lane.playing_surface"})
	sim.advance_time(2.0)
	assert_false(CoreTestSupport.interact(sim, "ball_accelerator.assembly", "clear_obstruction").allowed)
	CoreTestSupport.isolate_front(sim)
	CoreTestSupport.lock_out(sim)
	sim.advance_time(30.0)
	assert_false(sim.accelerator.thermal_open())
	assert_true(CoreTestSupport.interact(sim, "ball_accelerator.assembly", "clear_obstruction").validated)
	assert_false(sim.accelerator.blocked())
	CoreTestSupport.power_up(sim)
	CoreTestSupport.restart_front(sim)
	assert_eq(sim.state(), &"running")
	assert_eq(sim.diagnostics.case_number, 0)

func test_holder_requests_do_not_consume_or_displace_a_pending_exercise() -> void:
	var sim := CoreTestSupport.new_sim(53, &"mechanic_training")
	assert_true(sim.force_fault("03"))
	for position: int in range(1, 11):
		_motion(sim, StringName("table.pinholder.%02d" % position), &"request_load")
		sim.handle_event(&"pin_loaded", {"position": position})
	assert_true(sim.faults.has_forced())
	sim.handle_event(&"ball_detected")
	for index: int in 10:
		sim.handle_event(&"pins_settled", {"standing_mask": 1023})
		_motion(sim, &"sweep.assembly", &"sweep_once")
	assert_eq(sim.draw_log.size(), 1)
	CoreTestSupport.run_with_pulses(sim, 40.0)
	assert_eq(sim.displayed_code(), "03")


func test_manual_motions_preserve_exercises_clock_and_replay() -> void:
	var bank := LanePair.new(CoreTestSupport.data(), 508, &"center_operations")
	assert_true(bank.force_fault(1, "J1"))
	var guard := {"component_id": &"sweep.assembly", "action": &"lower_guard", "manual": true}
	bank.handle_event(1, &"motion_completed", guard)
	assert_eq(CoreTestSupport.sensor(bank.lane(1), "sweep.switch_g"), "closed")
	assert_eq(CoreTestSupport.sensor(bank.lane(0), "sweep.switch_g"), "open")
	bank.advance_time_ms(5700)
	bank.handle_event(1, &"switch_changed", {"component_id": &"switch_cluster.switch_c", "closed": false})
	bank.handle_event(1, &"motion_completed", {"component_id": &"table.assembly", "action": &"lower_to_set", "manual": true})
	assert_eq(bank.lane(1).displayed_code(), "72", "manual SET samples the C cam")
	assert_true(bank.lane(1).faults.has_forced())
	assert_true(bank.lane(1).draw_log.is_empty())
	bank.advance_time_ms(300)
	assert_eq(bank.lane(0).displayed_code(), "EJ", "EC watchdog still runs independently")
	assert_eq(bank.clock_ms, 6000)
	var replay_log: Array = JSON.parse_string(JSON.stringify(bank.input_log))
	var replayed := LanePair.replay(CoreTestSupport.data(), 508, &"center_operations", &"running", replay_log)
	assert_eq(replayed.snapshot(), bank.snapshot())
	assert_true(replayed.lane(1).faults.has_forced())


func test_manual_flag_must_be_boolean() -> void:
	var sim := _machine()
	var command := {"component_id": &"sweep.assembly", "action": &"lower_guard", "manual": "yes"}
	sim.handle_event(&"motion_completed", command)
	assert_push_error("'manual' must be bool")
	assert_true(sim.event_log.is_empty())
	command["manual"] = false
	sim.handle_event(&"motion_completed", command)
	assert_eq(sim.draw_log.size(), 1)


func test_test_rack_tongs_work_after_a_strike_without_modifying_the_last_roll() -> void:
	var sim := _machine()
	sim.handle_event(&"pins_settled", {"standing_mask": 0})
	assert_true(sim.inject_incident("66"))
	assert_eq(sim.displayed_code(), "66")
	assert_eq(sim.cycle.snapshot()["standing"], 0)


func test_unresolved_physical_contact_cannot_pass_the_retest() -> void:
	var sim := _machine()
	sim.handle_event(&"switch_changed", {"component_id": &"switch_cluster.switch_c", "closed": false})
	_motion(sim, &"table.assembly", &"lower_to_detect")
	assert_eq(sim.displayed_code(), "72")
	CoreTestSupport.isolate_front(sim)
	CoreTestSupport.restart_front(sim)
	assert_eq(sim.displayed_code(), "72")
	assert_eq(sim.diagnostics.verification_status, &"failed")


func test_oor_recovery_does_not_run_the_sweep_motor() -> void:
	var sim := _machine()
	assert_true(sim.inject_incident("P0"))
	var sweep_inputs: Array = []
	sim.store.component_state_changed.connect(func(id: StringName, field: StringName, value: Variant) -> void:
		if id == &"sweep.switch_sm" and field == ComponentStore.FIELD_SENSOR_STATE:
			sweep_inputs.append(value)
	)
	_repair(sim, "P0", "lane.playing_surface", "clear_obstruction")
	assert_true(sweep_inputs.is_empty(), "SM stayed made throughout out-of-range recovery")
