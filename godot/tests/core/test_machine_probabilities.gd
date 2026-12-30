extends GutTest
## Exercise the same direct, replayable input used by the real scene.

const SEED := 9007199254740993
const EVENT := MachineProbabilities.EVENT


func _settings(rates: Dictionary, number: int = 1, cooldown_ms: int = 0, enabled: bool = true) -> Dictionary:
	return {"opportunity": &"configure", "number": number, "seed": SEED,
		"rates": rates, "cooldown_ms": cooldown_ms, "enabled": enabled}


func _machine(rates: Dictionary, number: int = 1, cooldown_ms: int = 0) -> LaneSimulation:
	var sim := CoreTestSupport.new_sim(101, &"center_operations")
	sim.handle_event(EVENT, _settings(rates, number, cooldown_ms))
	return sim


func _opportunity(sim: LaneSimulation, kind: String, extra: Dictionary = {}) -> void:
	sim.handle_event(EVENT, {"opportunity": kind}.merged(extra))


func _motion(sim: LaneSimulation, target: StringName, command: StringName) -> void:
	sim.handle_event(&"motion_completed", {"component_id": target, "action": command})


func _diagnostic(sim: LaneSimulation, enabled: bool) -> void:
	CoreTestSupport.isolate_front(sim)
	sim.handle_event(&"diagnostic_mode_changed", {"mode": &"machine_cycling", "enable_50_err": enabled})


func _replay(sim: LaneSimulation) -> void:
	var inputs: Array = JSON.parse_string(JSON.stringify(sim.event_log))
	var copy := LaneSimulation.replay(sim.data, sim.rng_seed, sim.mode, sim.initial_state, inputs)
	assert_eq(copy.snapshot(), sim.snapshot(), "JSON replay preserves outcomes, clocks and stream states")


func _prepare(sim: LaneSimulation, code: String) -> void:
	if NexgenCycle.is_interruption(code):
		CoreTestSupport.isolate_front(sim)
	elif NexgenCycle.is_detector_test(code):
		_diagnostic(sim, true)
	elif code == "76":
		_motion(sim, NexgenCycle.TABLE, &"lower_to_detect")
		assert_true(sim.cycle.tongs_closed())


func _sample(sim: LaneSimulation, code: String) -> void:
	match MachineProbabilities.opportunity_for(code):
		"load":
			sim.handle_event(&"pin_loaded", {"position": int(code)})
			CoreTestSupport.run_with_pulses(sim, 39.999, 5.0)
			assert_eq(sim.displayed_code(), "", "no timer shortcut")
			sim.advance_time_ms(1)
		"guard":
			_motion(sim, NexgenCycle.SWEEP, &"lower_guard")
			if code == "65":
				assert_eq(sim.displayed_code(), "", "a made G is correct with the guard down")
				_motion(sim, NexgenCycle.SWEEP, &"raise_waiting")
		"detect":
			_motion(sim, NexgenCycle.TABLE, &"lower_to_detect")
		"sweep":
			_motion(sim, NexgenCycle.SWEEP, &"sweep_once")
		"set":
			_motion(sim, NexgenCycle.TABLE, &"lower_to_set")
		"elevator":
			sim.advance_time_ms(5999)
			assert_eq(sim.displayed_code(), "")
			sim.advance_time_ms(1)
		"shark":
			sim.advance_time_ms(4999)
			assert_eq(sim.displayed_code(), "")
			sim.advance_time_ms(1)
		"diagnostic":
			sim.handle_event(&"pins_settled", {"standing_mask": NexgenCycle.FULL_RACK})
			sim.advance_time_ms(39999)
			assert_eq(sim.displayed_code(), "", "detector confirmation still pending")
			sim.advance_time_ms(1)
		"interrupted":
			CoreTestSupport.restart_front(sim)


func test_missing_pin_cancels_the_elevator_exercise_before_detection() -> void:
	var sim := _machine({"EJ": 1.0})
	_opportunity(sim, "elevator")
	assert_eq(sim.probabilities.history.size(), 1)
	sim.handle_event(&"motion_blocked", {"component_id": &"elevator.assembly", "blocker_id": &"", "elevator_resisted": false})
	CoreTestSupport.run_with_pulses(sim, 8.0)
	assert_eq(sim.displayed_code(), "")
	assert_true(sim.probabilities.history[0].resolved)
	assert_eq(sim.probabilities.history[0].detected_code, "")
	_opportunity(sim, "elevator")
	assert_eq(sim.probabilities.history.size(), 2, "the next actual pickup can still fail")
	_replay(sim)


func test_every_profile_is_a_real_component_condition_then_a_measured_failure() -> void:
	for code: String in FaultEffects.supported_codes():
		var sim := _machine({code: 1.0})
		_prepare(sim, code)
		var kind := MachineProbabilities.opportunity_for(code)
		assert_false(kind.is_empty(), code)
		assert_false(MachineProbabilities.label_for(code).is_empty(), code)
		var extra := {"position": int(code)} if kind == "load" else {}
		_opportunity(sim, kind, extra)
		var on_return := code in ["70", "74", "J1"]
		if on_return:
			assert_true(sim.probabilities.history.is_empty())
			assert_eq(sim.displayed_code(), "")
			_sample(sim, code)
		assert_eq(sim.probabilities.history.size(), 1, code)
		if sim.probabilities.history.is_empty():
			continue
		var row := sim.probabilities.history[0]
		assert_eq(row["code"], code)
		assert_eq(row["probability"], 1.0)
		assert_eq(row["opportunity"], kind)
		assert_true(sim.store.has_component(row["component_id"]), code)
		assert_false(str(row["sensor_state"]).is_empty(), code)
		assert_eq(sim.store.get_field(row["component_id"], ComponentStore.FIELD_FAULT_STATUS), "faulty", code)
		assert_false(row["resolved"], code)
		if not on_return and code not in ["BA", "J2"]:
			assert_eq(row["detected_code"], "", code)
			assert_eq(sim.displayed_code(), "", "no synthetic motion for " + code)
		if not on_return:
			_sample(sim, code)
		assert_eq(sim.displayed_code(), code, code)
		assert_eq(row["detected_code"], code)
		assert_eq(row["detected_ms"], sim.clock_ms)
		assert_true(sim.draw_log.is_empty(), code)
		if not MachineProbabilities.VARIANTS.has(code):
			CoreTestSupport.isolate_front(sim)
			CoreTestSupport.lock_out(sim)
			var step: Dictionary = sim.data.procedures[code][0]["steps"][0]
			var result := CoreTestSupport.interact(sim, row["component_id"], step["interaction_type"])
			assert_true(result.validated, code + result.reason)
			assert_false(row["resolved"], "still awaiting restart")
			CoreTestSupport.power_up(sim)
			CoreTestSupport.restart_front(sim)
			assert_eq(sim.diagnostics.verification_status, &"passed", code)
			assert_true(row["resolved"], code)
			assert_eq(row["detected_code"], code)
		_replay(sim)


func test_only_eligible_mechanical_boundaries_consume_a_trial() -> void:
	var sim := _machine({"09": 1.0, "50": 1.0, "90": 1.0, "66": 1.0, "76": 1.0, "P0": 1.0})
	_opportunity(sim, "load", {"position": 10})
	_opportunity(sim, "diagnostic")
	_opportunity(sim, "interrupted")
	_opportunity(sim, "detect", {"standing_mask": 0, "uses_tongs": false})
	_opportunity(sim, "set", {"uses_tongs": false})
	sim.handle_event(&"pins_settled", {"standing_mask": 0})
	_opportunity(sim, "detect")
	CoreTestSupport.isolate_front(sim)
	_opportunity(sim, "load", {"position": 9})
	_diagnostic(sim, false)
	_opportunity(sim, "diagnostic")
	sim.handle_event(&"diagnostic_mode_changed", {"mode": &"off", "enable_50_err": false})
	_diagnostic(sim, true)
	_opportunity(sim, "diagnostic", {"standing_mask": 511})
	assert_eq(sim.probabilities.snapshot()["streams"], {})
	assert_true(sim.probabilities.history.is_empty())


func test_conflicting_contacts_do_not_stack_and_unrelated_failures_remain_active() -> void:
	var sim := _machine({"02": 1.0, "05": 1.0, "EL": 1.0, "60": 1.0, "70": 1.0, "75": 1.0})
	_opportunity(sim, "load", {"position": 2})
	_opportunity(sim, "load", {"position": 5})
	_opportunity(sim, "load", {"position": 5})
	_opportunity(sim, "shark")
	_opportunity(sim, "set")
	_opportunity(sim, "guard")
	assert_false(sim.faults.active_codes().has("75"))
	assert_eq(sim.displayed_code(), "")
	_motion(sim, NexgenCycle.TABLE, &"lower_to_set")
	assert_eq(sim.probabilities.history.size(), 4)
	assert_eq(sim.faults.active_codes().size(), 4)
	assert_true(sim.faults.active_codes().has("60") != sim.faults.active_codes().has("70"))
	assert_eq(sim.displayed_code(), sim.probabilities.history[3]["code"])
	assert_eq(sim.probabilities.history[2]["detected_code"], "")
	_replay(sim)


func test_seed_streams_are_repeatable_and_independent_across_codes_and_lanes() -> void:
	var rates := {"04": 0.31, "08": 0.21}
	var first := _machine(rates)
	var second := _machine(rates, 2)
	var repeat := _machine(rates)
	for step: int in 36:
		_opportunity(first, "load", {"position": 8})
		_opportunity(first, "load", {"position": 4})
		_opportunity(second, "load", {"position": 4})
		_opportunity(repeat, "load", {"position": 4})
	var states: Dictionary = first.probabilities.snapshot()["streams"]
	assert_eq(states["04"], repeat.probabilities.snapshot()["streams"]["04"])
	assert_ne(states["04"], second.probabilities.snapshot()["streams"]["04"])
	assert_eq(first.probabilities.history.size(), 2)
	assert_eq(repeat.probabilities.history.size(), 1)
	assert_eq(first.probabilities.seed_value, SEED)
	_replay(first)


func test_stationary_time_disabled_rates_and_settings_never_introduce_a_fault() -> void:
	var sim := _machine({"EL": 0.0})
	for i: int in 10:
		_opportunity(sim, "shark")
		sim.handle_event(&"ball_detected")
		_motion(sim, NexgenCycle.SWEEP, &"sweep_once")
	sim.handle_event(EVENT, _settings({"EL": 1.0}, 1, 0, false))
	_opportunity(sim, "shark")
	sim.handle_event(EVENT, _settings({"EL": 1.0}))
	CoreTestSupport.run_with_pulses(sim, 90.0)
	assert_true(sim.draw_log.is_empty())
	assert_true(sim.probabilities.history.is_empty())
	assert_eq(sim.probabilities.snapshot()["streams"], {})
	assert_true(sim.force_variant("J1", "pin_in_table"))
	_opportunity(sim, "shark")
	assert_true(sim.faults.has_forced())
	sim.handle_event(&"ball_detected")
	assert_eq(sim.displayed_code(), "J1")
	sim.handle_event(EVENT, _settings({"J2": 1.0}))
	_opportunity(sim, "lift")
	assert_true(sim.probabilities.history.is_empty())
	assert_eq(sim.displayed_code(), "J1")
	_replay(sim)


func _pull_shark_pin(sim: LaneSimulation, slot: int, part: StringName = &"shark.pin_guide") -> InteractionResult:
	sim.handle_event(&"component_interacted", {"component_id": part, "interaction": &"clear_obstruction",
		"tool": &"", "shark_slot": slot, "practice_safety": true})
	return sim.last_interaction


func test_early_shark_clear_keeps_the_timer_until_the_last_pin_and_allows_a_new_jam() -> void:
	var sim := _machine({"EL": 1.0, "02": 1.0})
	_opportunity(sim, "load", {"position": 2})
	_opportunity(sim, "shark")
	watch_signals(sim)
	sim.advance_time_ms(3500)
	var first := _pull_shark_pin(sim, 2)
	assert_true(first.allowed, first.reason)
	assert_false(first.validated)
	assert_ne(first.safety_note, "")
	assert_eq(sim.removed_shark_slot, 2)
	assert_eq(_pull_shark_pin(sim, 2).reason_id, &"no_pin")
	assert_false(sim.probabilities.history[1].resolved)
	_replay(sim)
	sim.advance_time_ms(1499)
	assert_eq(sim.monitors.elapsed_ms("EL"), 4999)
	var last := _pull_shark_pin(sim, 1)
	assert_true(last.validated, last.reason)
	assert_ne(last.safety_note, "")
	assert_eq(sim.removed_shark_slot, 0)
	assert_eq(CoreTestSupport.sensor(sim, "shark.pin_count_switch"), "open")
	assert_eq(sim.monitors.elapsed_ms("EL"), 0)
	sim.advance_time_ms(1)
	assert_eq(sim.state(), &"running")
	assert_false(sim.diagnostics.is_case_open())
	assert_eq(sim.diagnostics.verification_status, DiagnosticEngine.STATUS_NONE)
	assert_signal_not_emitted(sim, "verification_changed")
	assert_signal_not_emitted(sim, "fault_raised")
	assert_eq(sim.faults.active_codes(), PackedStringArray(["02"]))
	assert_false(sim.probabilities.history[0].resolved)
	assert_eq(sim.probabilities.history[1].detected_code, "")
	assert_eq(sim.probabilities.history[1].resolved_ms, 4999)
	_replay(sim)
	_opportunity(sim, "shark")
	assert_eq(sim.probabilities.history.size(), 3)
	assert_true(sim.monitors.is_armed("EL"))
	_replay(sim)


func test_el_tripping_between_grabs_requires_a_verified_restart() -> void:
	var sim := _machine({"EL": 1.0})
	_opportunity(sim, "shark")
	sim.advance_time_ms(4999)
	assert_true(_pull_shark_pin(sim, 1).allowed)
	sim.advance_time_ms(1)
	assert_eq(sim.state(), &"stopped_fault")
	assert_eq(sim.displayed_code(), "EL")
	assert_true(_pull_shark_pin(sim, 2).validated)
	assert_eq(sim.diagnostics.verification_status, DiagnosticEngine.STATUS_PENDING)
	assert_eq(sim.state(), &"clearing")
	assert_true(sim.trouble_light)
	assert_eq(sim.store.get_field(&"distributor.motor", &"operational_status"), "stopped")
	assert_false(sim.probabilities.history[0].resolved)
	_replay(sim)
	CoreTestSupport.restart_front(sim)
	assert_eq(sim.state(), &"running")
	assert_eq(sim.diagnostics.verification_status, DiagnosticEngine.STATUS_PASSED)
	assert_true(sim.probabilities.history[0].resolved)
	_replay(sim)


func test_only_an_actual_shark_jam_allows_early_practice_grabs() -> void:
	var sim := CoreTestSupport.new_sim(56, &"mechanic_training")
	var link := &"shark.solenoid_linkage"
	assert_true(sim.inject_variant("EL", "pins_hold_solenoid_linkage"))
	assert_eq(_pull_shark_pin(sim, 1).reason_id, &"no_pin")
	assert_true(_pull_shark_pin(sim, 1, link).allowed)
	assert_true(_pull_shark_pin(sim, 2, link).validated)
	assert_null(sim.diagnostics.actual_fault)
	assert_true(sim.inject_variant("EL", "pin_jam_at_shark_guides"), sim.last_event_error)
	_replay(sim)
	var strict := CoreTestSupport.new_sim(56, &"expert_challenge")
	strict.handle_event(&"motion_blocked", {"component_id": &"shark.pin_guide", "blocker_id": &""})
	assert_eq(_pull_shark_pin(strict, 1).reason_id, &"not_isolated")
	assert_eq(strict.removed_shark_slot, 0)
	assert_eq(CoreTestSupport.sensor(strict, "shark.pin_count_switch"), "closed")
	_replay(strict)


func test_cooldown_survives_reconfiguration_and_clocks_do_not_generate_events() -> void:
	var sim := _machine({"EL": 1.0}, 1, 7000)
	_opportunity(sim, "shark")
	sim.advance_time_ms(5000)
	assert_eq(sim.displayed_code(), "EL")
	CoreTestSupport.isolate_front(sim)
	assert_true(CoreTestSupport.interact(sim, "shark.pin_guide", "clear_obstruction").validated)
	CoreTestSupport.restart_front(sim)
	assert_true(sim.probabilities.history[0]["resolved"])
	sim.handle_event(EVENT, _settings({"EL": 1.0}, 1, 7000))
	sim.advance_time_ms(1999)
	_opportunity(sim, "shark")
	assert_eq(sim.probabilities.history.size(), 1)
	sim.advance_time_ms(1)
	assert_eq(sim.probabilities.history.size(), 1)
	_opportunity(sim, "shark")
	assert_eq(sim.probabilities.history.size(), 2)
	assert_eq(sim.probabilities.history[1]["clock_ms"], 7000)
	assert_ne(sim.probabilities.history[0]["roll"], sim.probabilities.history[1]["roll"])
	_replay(sim)


func test_accelerator_has_one_pair_owner_and_two_distinct_failure_paths() -> void:
	for code: String in ["JAM", "BA"]:
		var pair := LanePair.new(CoreTestSupport.data(), 99)
		for lane: int in 2:
			pair.handle_event(lane, EVENT, _settings({code: 1.0}, lane + 3))
		pair.handle_event(1, EVENT, {"opportunity": "accelerator"})
		assert_true(pair.lane(1).probabilities.history.is_empty())
		pair.handle_event(0, EVENT, {"opportunity": "accelerator"})
		pair.handle_event(0, EVENT, {"opportunity": "accelerator"})
		assert_eq(pair.lane(0).probabilities.history.size(), 1)
		var row := pair.lane(0).probabilities.history[0]
		assert_true(row["shared"])
		assert_eq(row["number"], 3)
		assert_eq(row["code"], code)
		assert_eq(pair.link.blocked(), code == "JAM")
		assert_false(pair.link.thermal_open())
		if code == "JAM":
			assert_eq(pair.displayed_codes(), PackedStringArray(["", ""]))
			assert_eq(row["detected_code"], "")
			pair.advance_time_ms(AcceleratorLink.STALL_TRIP_MS)
			assert_true(pair.link.thermal_open())
		assert_eq(pair.displayed_codes(), PackedStringArray(["BA", "BA"]))
		assert_eq(row["detected_code"], "BA")
		var inputs: Array = JSON.parse_string(JSON.stringify(pair.input_log))
		var copy := LanePair.replay(CoreTestSupport.data(), 99, &"center_operations", &"running", inputs)
		assert_eq(copy.snapshot(), pair.snapshot())


func test_incoming_side_owns_the_ball_even_though_the_pair_has_one_random_stream() -> void:
	for side: int in 2:
		var pair := LanePair.new(CoreTestSupport.data(), 99)
		pair.handle_event(0, EVENT, _settings({"JAM": 1.0}, 3))
		pair.handle_event(0, EVENT, {"opportunity": "accelerator", "feed_side": side})
		assert_eq(pair.accelerator_owner(), side)
		assert_true(AcceleratorLink.obstructed(pair.lane(side).store))
		assert_false(AcceleratorLink.obstructed(pair.lane(1 - side).store))
		pair.advance_time_ms(4000)
		assert_eq(pair.lane(side).displayed_code(), "BA")
		assert_eq(pair.lane(1 - side).state(), &"running")
		assert_eq(pair.lane(0).probabilities.history.size(), 1)
		var row := pair.lane(0).probabilities.history.front() as Dictionary
		assert_eq(row.get("feed_lane", 0), 3 + side)
		assert_false(row.resolved)
		assert_eq(row.detected_code, "BA")
		assert_eq(row.detected_ms, 4000)
		pair.set_run(side, false)
		pair.handle_event(side, &"component_interacted", {"component_id": &"ball_accelerator.assembly",
				"interaction": &"clear_obstruction", "tool": &"", "practice_safety": true})
		assert_true(pair.lane(side).last_interaction.validated)
		pair.handle_event(1 - side, &"elevator_pulsed")
		pair.advance_time_ms(5000)
		pair.set_run(side, true)
		assert_true(row.resolved)
		assert_eq(row.resolved_ms, 9000)
		var inputs: Array = JSON.parse_string(JSON.stringify(pair.input_log))
		var copy := LanePair.replay(CoreTestSupport.data(), 99, &"center_operations", &"running", inputs)
		assert_eq(copy.snapshot(), pair.snapshot())


func test_cold_ball_cleared_before_trip_records_no_display_code() -> void:
	var sim := _machine({"JAM": 1.0})
	_opportunity(sim, "accelerator")
	sim.advance_time_ms(2100)
	CoreTestSupport.isolate_front(sim)
	assert_true(CoreTestSupport.interact(sim, "ball_accelerator.assembly", "clear_obstruction").validated)
	assert_true(sim.power.main_power_on)
	var row := sim.probabilities.history[0]
	assert_eq(row["detected_code"], "")
	assert_true(row["resolved"])
	assert_eq(row["resolved_ms"], 2100)
	_replay(sim)


func test_invalid_configuration_is_refused_without_arming_or_drawing() -> void:
	var sim := _machine({"01": 1.0})
	var before := sim.snapshot()
	for bad: Dictionary in [_settings({"00": 1.0}), _settings({"01": NAN}), _settings({"BA": 1.01}),
			_settings({"P0": -0.1}), _settings({}, 0), _settings({}, 5), _settings({}, 1, -1),
			{"opportunity": "load", "position": 11}, {"opportunity": "elevator", "force": true}]:
		assert_false(LaneSimulation.probability_payload_error(bad).is_empty())
	sim.handle_event(EVENT, _settings({"01": 2.0}))
	assert_push_error("probability for 01 must be between 0 and 1")
	assert_eq(sim.snapshot(), before)
	assert_true(LaneSimulation.replay_event_names().has(String(EVENT)))


func test_overlapping_shark_and_station_cases_verify_independently() -> void:
	var sim := _machine({"EL": 1.0, "01": 1.0})
	_opportunity(sim, "shark")
	_opportunity(sim, "load", {"position": 1})
	var shark := sim.probabilities.history[0]
	var station := sim.probabilities.history[1]
	sim.advance_time_ms(5000)
	assert_eq(shark["detected_code"], "EL")
	assert_eq(station["detected_code"], "")
	CoreTestSupport.isolate_front(sim)
	CoreTestSupport.restart_front(sim)
	assert_eq(sim.diagnostics.verification_status, &"failed")
	assert_false(shark["resolved"])
	sim.advance_time_ms(5000)
	assert_eq(sim.displayed_code(), "EL")
	CoreTestSupport.isolate_front(sim)
	assert_true(CoreTestSupport.interact(sim, "shark.pin_guide", "clear_obstruction").validated)
	CoreTestSupport.restart_front(sim)
	assert_true(shark["resolved"])
	assert_false(station["resolved"])
	CoreTestSupport.run_with_pulses(sim, 40.0)
	assert_eq(sim.displayed_code(), "01")
	assert_eq(station["detected_code"], "01")
	assert_eq(shark["detected_ms"], 5000)
	assert_eq(shark["resolved_ms"], 10000)
	CoreTestSupport.isolate_front(sim)
	CoreTestSupport.lock_out(sim)
	assert_true(CoreTestSupport.interact(sim, "distributor.pin_station.01", "clear_obstruction").validated)
	CoreTestSupport.power_up(sim)
	CoreTestSupport.restart_front(sim)
	assert_true(station["resolved"])
	assert_eq(station["resolved_ms"], 50000)
	assert_eq(sim.probabilities.history.size(), 2)
	_replay(sim)


func test_no_new_activation_when_a_scene_obstruction_occupies_the_mechanism() -> void:
	var sim := _machine({"70": 1.0, "J1": 1.0, "J2": 1.0})
	sim.handle_event(&"motion_blocked", {"component_id": NexgenCycle.SWEEP, "blocker_id": NexgenCycle.SURFACE})
	_opportunity(sim, "lift")
	_opportunity(sim, "set")
	assert_true(sim.probabilities.history.is_empty())
	_motion(sim, NexgenCycle.SWEEP, &"lower_guard")
	assert_eq(sim.displayed_code(), "75")
	_replay(sim)


func test_legacy_force_and_configured_profiles_do_not_double_draw() -> void:
	var sim := _machine({"EL": 1.0, "J2": 1.0})
	assert_true(sim.force_fault("EJ", "pin_caught", 1))
	sim.handle_event(EVENT, _settings({"EL": 1.0}))
	assert_true(sim.faults.has_forced())
	sim.handle_event(&"ball_detected")
	assert_eq(sim.draw_log.size(), 1)
	assert_eq(sim.draw_log[0]["code"], "EJ")
	sim.handle_event(&"pins_settled", {"standing_mask": 5})
	assert_eq(sim.draw_log.size(), 1)
	assert_eq(sim.displayed_code(), "")
	sim.advance_time_ms(6000)
	assert_eq(sim.displayed_code(), "EJ")
	assert_eq(sim.probabilities.history.size(), 0)
	_replay(sim)


func test_free_bowling_and_unpowered_machines_never_roll() -> void:
	var rates := {"EL": 1.0, "J1": 1.0, "BA": 1.0, "90": 1.0}
	var free := CoreTestSupport.new_sim(9, &"free_bowling")
	free.handle_event(EVENT, _settings(rates))
	var locked := _machine(rates)
	CoreTestSupport.isolate_front(locked)
	CoreTestSupport.lock_out(locked)
	for sim: LaneSimulation in [free, locked]:
		for kind: String in ["shark", "set", "accelerator", "interrupted"]:
			_opportunity(sim, kind)
		assert_true(sim.probabilities.history.is_empty())
		assert_eq(sim.probabilities.snapshot()["streams"], {})
		assert_true(sim.faults.active_faults.is_empty())
		_replay(sim)


func test_as_reconnect_waits_for_verified_pair_restore() -> void:
	var pair := LanePair.new(CoreTestSupport.data(), 77)
	pair.handle_event(0, EVENT, _settings({"BA": 1.0}))
	pair.handle_event(0, EVENT, {"opportunity": "accelerator"})
	var row := pair.lane(0).probabilities.history[0]
	assert_eq(row["sensor_state"], "disconnected")
	assert_false(pair.link.blocked())
	pair.set_run_both(false)
	pair.handle_event(0, &"component_interacted", {
		"component_id": &"ball_accelerator.as_cable", "interaction": &"connect", "tool": &""})
	assert_true(pair.lane(0).last_interaction.validated)
	assert_false(row["resolved"])
	pair.advance_time_ms(AcceleratorLink.OFF_CLEAR_MS)
	pair.set_run_both(true)
	assert_true(row["resolved"])
	assert_eq(row["resolved_ms"], 5000)
	assert_eq(row["sensor_state"], "disconnected", "history keeps observed evidence")
	assert_eq(pair.displayed_codes(), PackedStringArray(["", ""]))
	var restored := LanePair.replay(CoreTestSupport.data(), 77, &"center_operations", &"running", JSON.parse_string(JSON.stringify(pair.input_log)))
	assert_eq(restored.snapshot(), pair.snapshot())


func test_home_contacts_survive_a_mid_stroke_stop_save_and_an_unrelated_fault() -> void:
	for code: String in ["70", "74"]:
		var sim := _machine({code: 1.0, "EL": 1.0})
		var contact := NexgenCycle.A if code == "70" else NexgenCycle.SM
		_opportunity(sim, "shark")
		_opportunity(sim, MachineProbabilities.opportunity_for(code))
		var stream: String = sim.probabilities.snapshot()["streams"][code]
		assert_eq(sim.sensors.reading_for(contact), "closed")
		assert_null(sim.faults.active_fault_for(code))
		assert_eq(sim.probabilities.history.size(), 1)
		_motion(sim, NexgenCycle.TABLE, &"request_load")
		CoreTestSupport.isolate_front(sim)
		_replay(sim)
		CoreTestSupport.restart_front(sim)
		assert_eq(sim.state(), &"running")
		sim.advance_time_ms(5000)
		assert_eq(sim.displayed_code(), "EL")
		CoreTestSupport.isolate_front(sim)
		CoreTestSupport.lock_out(sim)
		assert_true(CoreTestSupport.interact(sim, "shark.pin_guide", "clear_obstruction").validated)
		CoreTestSupport.power_up(sim)
		CoreTestSupport.restart_front(sim)
		assert_eq(sim.state(), &"running", "a future missed home edge cannot block RUN")
		var saved: Array = JSON.parse_string(JSON.stringify(sim.event_log))
		var copy := LaneSimulation.replay(sim.data, sim.rng_seed, sim.mode, sim.initial_state, saved)
		for machine: LaneSimulation in [sim, copy]:
			assert_eq(machine.sensors.reading_for(contact), "closed")
			if code == "70":
				_motion(machine, NexgenCycle.TABLE, &"respot")
			else:
				_motion(machine, NexgenCycle.SWEEP, &"sweep_once")
			assert_eq(machine.sensors.reading_for(contact), "open")
			assert_eq(machine.displayed_code(), code)
			assert_eq(machine.probabilities.history.size(), 2)
			assert_eq(machine.probabilities.history[1]["clock_ms"], 5000)
			assert_eq(machine.probabilities.snapshot()["streams"][code], stream)
			assert_true(machine.probabilities.snapshot()["home_trial"].is_empty())
		assert_eq(copy.snapshot(), sim.snapshot())
		_replay(sim)


func test_stopped_owner_tracks_and_services_the_energized_shared_return() -> void:
	for code: String in ["BA", "JAM"]:
		var pair := LanePair.new(CoreTestSupport.data(), 643)
		pair.handle_event(0, EVENT, _settings({code: 1.0}, 3))
		pair.set_run(0, false)
		assert_true(pair.link.energized())
		pair.handle_event(0, EVENT, {"opportunity": "accelerator"})
		var owner := pair.lane(0)
		assert_eq(owner.probabilities.history.size(), 1)
		if owner.probabilities.history.is_empty():
			continue
		var row := owner.probabilities.history[0]
		if code == "JAM":
			assert_eq(row["detected_code"], "")
			assert_true(pair.link.blocked())
			pair.advance_time_ms(AcceleratorLink.STALL_TRIP_MS)
		assert_eq(row["detected_code"], "BA")
		assert_eq(owner.state(), &"stopped_by_operator")
		assert_true(owner.safety.stop_run_at_stop)
		assert_eq(pair.lane(1).state(), &"stopped_fault")
		assert_eq(pair.displayed_codes(), PackedStringArray(["BA", "BA"]))
		assert_true(pair.lane(1).probabilities.history.is_empty())
		pair.set_run(1, false)
		pair.handle_event(0, &"main_power_switch_changed", {"on": false})
		pair.handle_event(0, &"main_power_lockout_changed", {"locked": true})
		pair.handle_event(0, &"component_interacted", {
			"component_id": &"ball_accelerator.assembly" if code == "JAM" else &"ball_accelerator.as_cable",
			"interaction": &"clear_obstruction" if code == "JAM" else &"connect", "tool": &""})
		assert_true(owner.last_interaction.validated, owner.last_interaction.reason)
		assert_false(row["resolved"])
		pair.handle_event(0, &"main_power_lockout_changed", {"locked": false})
		pair.handle_event(0, &"main_power_switch_changed", {"on": true})
		pair.handle_event(0, &"photosensor_restart_pressed")
		pair.handle_event(0, &"safety_restart_pressed")
		pair.set_run_both(true)
		assert_eq(pair.displayed_codes(), PackedStringArray(["", ""]))
		assert_true(row["resolved"])
		assert_eq(owner.diagnostics.verification_status, &"passed")
		var copy := LanePair.replay(CoreTestSupport.data(), 643, &"center_operations", &"running", JSON.parse_string(JSON.stringify(pair.input_log)))
		assert_eq(copy.snapshot(), pair.snapshot())


func test_no_shared_draw_when_both_stopped_or_owner_has_open_case() -> void:
	var pair := LanePair.new(CoreTestSupport.data(), 5)
	pair.handle_event(0, EVENT, _settings({"BA": 1.0, "JAM": 1.0}))
	pair.set_run_both(false)
	pair.handle_event(0, EVENT, {"opportunity": "accelerator"})
	pair.set_run_both(true)
	assert_true(pair.inject_variant(0, "J1", "pin_in_table"))
	assert_eq(pair.lane(0).displayed_code(), "J1")
	assert_true(pair.link.energized())
	pair.handle_event(0, EVENT, {"opportunity": "accelerator"})
	assert_eq(pair.lane(0).probabilities.snapshot()["streams"], {})
	assert_false(pair.link.blocked())
	assert_false(pair.link.latched)


func test_jam_overheating_after_an_unrelated_stop_keeps_both_cases_repairable() -> void:
	var pair := LanePair.new(CoreTestSupport.data(), 767)
	pair.handle_event(0, EVENT, _settings({"JAM": 1.0, "J1": 1.0}))
	pair.handle_event(0, EVENT, {"opportunity": "accelerator"})
	pair.handle_event(0, EVENT, {"opportunity": "set"})
	pair.handle_event(0, &"motion_completed", {"component_id": NexgenCycle.TABLE, "action": &"lower_to_set"})
	assert_eq(pair.displayed_codes(), PackedStringArray(["J1", ""]))
	pair.advance_time_ms(AcceleratorLink.STALL_TRIP_MS)
	assert_eq(pair.displayed_codes(), PackedStringArray(["J1", "BA"]))
	var jam := pair.lane(0).probabilities.history[0]
	var shaft := pair.lane(0).probabilities.history[1]
	assert_eq(jam["detected_code"], "BA")
	assert_eq(jam["sensor_state"], "thermal trip")
	assert_eq(shaft["detected_code"], "J1")
	pair.set_run_both(false)
	pair.handle_event(0, &"main_power_switch_changed", {"on": false})
	pair.handle_event(0, &"main_power_lockout_changed", {"locked": true})
	for target: StringName in [&"ball_accelerator.assembly", &"table.swing_shaft"]:
		pair.handle_event(0, &"component_interacted", {
			"component_id": target, "interaction": &"clear_obstruction", "tool": &""})
		assert_true(pair.lane(0).last_interaction.validated)
	assert_false(jam["resolved"])
	assert_false(shaft["resolved"])
	pair.handle_event(0, &"main_power_lockout_changed", {"locked": false})
	pair.handle_event(0, &"main_power_switch_changed", {"on": true})
	pair.handle_event(0, &"photosensor_restart_pressed")
	pair.handle_event(0, &"safety_restart_pressed")
	pair.set_run(1, true)
	assert_true(jam["resolved"])
	assert_false(shaft["resolved"])
	pair.set_run(0, true)
	assert_true(shaft["resolved"])
	assert_eq(pair.displayed_codes(), PackedStringArray(["", ""]))
	var copy := LanePair.replay(CoreTestSupport.data(), 767, &"center_operations", &"running", JSON.parse_string(JSON.stringify(pair.input_log)))
	assert_eq(copy.snapshot(), pair.snapshot())


func test_ts1_only_checks_the_return_of_shafts_after_setting_new_pins() -> void:
	var sim := _machine({"J1": 1.0})
	_motion(sim, NexgenCycle.TABLE, &"lower_to_detect")
	_opportunity(sim, "set", {"uses_tongs": true})
	_motion(sim, NexgenCycle.TABLE, &"respot")
	assert_eq(sim.probabilities.snapshot()["streams"], {}, "no shaft rotation during respot")
	assert_true(sim.probabilities.history.is_empty())
	_opportunity(sim, "set", {"uses_tongs": false})
	assert_eq(sim.store.get_field(&"table.swing_shaft", ComponentStore.FIELD_OBSTRUCTION), "none")
	assert_eq(sim.sensors.reading_for(&"table.switch_ts1"), "open")
	assert_true(sim.probabilities.history.is_empty())
	_replay(sim)
	_motion(sim, NexgenCycle.TABLE, &"lower_to_set")
	assert_eq(sim.store.get_field(&"table.swing_shaft", ComponentStore.FIELD_OBSTRUCTION), "pin")
	assert_eq(sim.sensors.reading_for(&"table.switch_ts1"), "closed")
	assert_eq(sim.displayed_code(), "J1")
	assert_eq(sim.probabilities.history.size(), 1)
	_replay(sim)


func test_new_station_exercise_preserves_manual_demand_age_and_other_holders() -> void:
	for manual: bool in [false, true]:
		var sim := LaneSimulation.new(CoreTestSupport.data(), 101, &"center_operations", &"running", null, 0, null, manual)
		sim.handle_event(EVENT, _settings({"09": 1.0}))
		_motion(sim, NexgenCycle.TABLE, &"holders_loaded")
		_motion(sim, &"table.pinholder.09", &"holder_released")
		_motion(sim, &"table.pinholder.10", &"holder_released")
		assert_false(sim.sensors.position_closed(NexgenCycle.holder(9)))
		_motion(sim, &"table.pinholder.04", &"request_load")
		sim.advance_time(2.0)
		_opportunity(sim, "load", {"position": 9})
		assert_eq(sim.monitors.elapsed_ms("09"), 2000 if manual else 0)
		assert_eq(sim.monitors.load_requested(10), manual)
		assert_eq(sim.monitors.elapsed_ms("04"), 2000)
		sim.advance_time(0.125)
		_opportunity(sim, "load", {"position": 9})
		assert_eq(sim.monitors.elapsed_ms("09"), 2125 if manual else 125)
		assert_eq(sim.monitors.elapsed_ms("04"), 2125)
		if not manual:
			_replay(sim)
