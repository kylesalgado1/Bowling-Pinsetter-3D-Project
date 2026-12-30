extends GutTest
## The Pinsetter CPU's watchdog timers with injected time (docs/adr/0005):
## - EJ: EC not pulsed for 6.0 s while the distributor motor runs (p.6-12; Kyle).
## - EL: the pin count switch closed continuously for 5.0 s (Table 6-1 p.6-5; p.6-12; Kyle).
## No fault is needed: the watchdog watches what the CPU sees, whatever caused it.


func _running_sim(seed_value: int = 61) -> LaneSimulation:
	var sim: LaneSimulation = CoreTestSupport.new_sim(seed_value)
	assert_eq(sim.state(), &"running")
	return sim


func _close_pin_count(sim: LaneSimulation, closed: bool) -> void:
	sim.handle_event(&"switch_changed", {"component_id": &"shark.pin_count_switch", "closed": closed})


# ------------------------------------------------------------------ EJ


func test_ej_fires_at_six_seconds_not_before() -> void:
	var sim: LaneSimulation = _running_sim()
	assert_true(sim.monitors.is_armed("EJ"), "the distributor motor runs with the machine")
	assert_eq(sim.store.get_field(&"distributor.motor", &"operational_status"), "running")
	CoreTestSupport.advance(sim, 5.999)
	assert_eq(sim.state(), &"running")
	assert_eq(sim.displayed_code(), "")
	watch_signals(sim)
	CoreTestSupport.advance(sim, 0.001)
	assert_signal_emitted_with_parameters(sim, "fault_raised", ["EJ"])
	assert_eq(sim.state(), &"stopped_fault")
	assert_eq(sim.displayed_code(), "EJ")
	assert_true(sim.trouble_light, "p.6-3: the CPU stop turns on the trouble light")
	assert_null(sim.diagnostics.actual_fault, "no fault was applied: the elevator simply sent no pulse")
	assert_eq(sim.clock_ms, 6000)
	assert_eq(sim.store.get_field(&"distributor.motor", &"operational_status"), "stopped", "the stopped CPU de-energizes the motor")


func test_ej_any_accepted_pulse_resets_the_watchdog() -> void:
	var sim: LaneSimulation = _running_sim()
	for i: int in 4:
		CoreTestSupport.advance(sim, 5.9)
		sim.handle_event(&"elevator_pulsed")
		assert_eq(sim.state(), &"running", "pulse %d" % i)
		assert_eq(sim.monitors.elapsed_ms("EJ"), 0)
	assert_eq(sim.monitors.accepted_pulses, 4)
	CoreTestSupport.advance(sim, 5.9)
	assert_eq(sim.state(), &"running")
	CoreTestSupport.advance(sim, 0.1)
	assert_eq(sim.displayed_code(), "EJ")


func test_ej_is_armed_only_while_the_distributor_motor_runs() -> void:
	var sim: LaneSimulation = _running_sim()
	CoreTestSupport.advance(sim, 4.0)
	# STOP/RUN to STOP: the CPU stops the pinsetter, the distributor motor stops, the watchdog
	# disarms and resets.
	CoreTestSupport.isolate_front(sim)
	assert_eq(sim.state(), &"stopped_by_operator")
	assert_eq(sim.store.get_field(&"distributor.motor", &"operational_status"), "stopped")
	assert_false(sim.monitors.is_armed("EJ"))
	CoreTestSupport.advance(sim, 30.0)
	assert_eq(sim.state(), &"stopped_by_operator", "no EJ while the distributor motor is off")
	assert_eq(sim.displayed_code(), "")
	assert_eq(sim.monitors.elapsed_ms("EJ"), 0)
	CoreTestSupport.restart_front(sim)
	assert_eq(sim.state(), &"running")
	assert_true(sim.monitors.is_armed("EJ"))
	CoreTestSupport.advance(sim, 5.9)
	assert_eq(sim.state(), &"running", "the 4 s before the stop do not count")
	CoreTestSupport.advance(sim, 0.1)
	assert_eq(sim.displayed_code(), "EJ")


func test_ej_pulses_are_ignored_while_the_elevator_cannot_turn() -> void:
	var sim: LaneSimulation = _running_sim()
	assert_true(sim.force_variant("EJ", "pin_at_bottom"))
	sim.handle_event(&"motion_completed", {"component_id": &"elevator.assembly", "action": &"rotate"})
	assert_eq(sim.store.get_field(&"elevator.assembly", &"operational_status"), "failed")
	assert_eq(sim.state(), &"running", "EJ needs the watchdog to run out first")
	for i: int in 5:
		CoreTestSupport.advance(sim, 1.0)
		sim.handle_event(&"elevator_pulsed")
	assert_eq(sim.monitors.ignored_pulses, 5, "a jammed elevator cannot pulse EC")
	assert_eq(sim.state(), &"running")
	CoreTestSupport.advance(sim, 1.0)
	assert_eq(sim.displayed_code(), "EJ")
	assert_eq(sim.diagnostics.actual_fault.cause_id, "pin_caught")


func test_ej_scene_timer_expired_never_raises_a_code() -> void:
	var sim: LaneSimulation = _running_sim()
	sim.handle_event(&"timer_expired", {"timer_id": &"elevator_pulse_6s"})
	sim.handle_event(&"timer_expired", {"timer_id": &"pin_count_closed_5s"})
	assert_eq(sim.last_event_error, "")
	assert_eq(sim.state(), &"running")
	assert_eq(sim.displayed_code(), "")


func test_one_long_advance_equals_many_short_ones() -> void:
	var long: LaneSimulation = _running_sim(62)
	var short: LaneSimulation = _running_sim(62)
	CoreTestSupport.advance(long, 10.0)
	for i: int in 100:
		CoreTestSupport.advance(short, 0.1)
	for sim: LaneSimulation in [long, short]:
		assert_eq(sim.state(), &"stopped_fault")
		assert_eq(sim.displayed_code(), "EJ")
		assert_eq(sim.clock_ms, 10000)
	assert_eq(long.store.snapshot(), short.store.snapshot())
	assert_eq(long.monitors.snapshot(), short.monitors.snapshot())
	assert_eq(long.diagnostics.hidden_state(), short.diagnostics.hidden_state())


func test_bad_durations_are_refused() -> void:
	var sim: LaneSimulation = _running_sim()
	assert_false(sim.advance_time(-1.0))
	assert_string_contains(sim.last_event_error, "advance_time")
	assert_false(sim.advance_time(INF))
	assert_push_error("got -1.0")
	assert_push_error("got inf")
	assert_eq(sim.event_log.size(), 0, "refused advances are not logged")
	assert_true(sim.advance_time(0.0))
	assert_eq(sim.clock_ms, 0)


func test_replay_reproduces_clock_and_pulses() -> void:
	var sim: LaneSimulation = _running_sim(63)
	CoreTestSupport.run_with_pulses(sim, 9.0, 3.0)
	assert_true(sim.force_variant("EJ", "belt_loose"))
	sim.handle_event(&"ball_detected")
	CoreTestSupport.advance(sim, 2.5)
	sim.handle_event(&"elevator_pulsed")
	CoreTestSupport.advance(sim, 4.0)
	assert_eq(sim.displayed_code(), "EJ")
	var replayed: LaneSimulation = LaneSimulation.replay(sim.data, sim.rng_seed, sim.mode, sim.initial_state, sim.event_log)
	assert_eq(replayed.snapshot(), sim.snapshot())
	var clock_entries: int = 0
	for entry: Dictionary in sim.event_log:
		if bool(entry.get("clock", false)):
			assert_eq(str(entry["event"]), LaneSimulation.CLOCK_EVENT)
			assert_true(entry["payload"]["ms"] is int)
			clock_entries += 1
	assert_eq(clock_entries, 5)


# ------------------------------------------------------------------ EL


func test_a_pin_blocking_the_guide_trips_el_without_a_fault_draw() -> void:
	var sim := _running_sim()
	sim.handle_event(&"motion_blocked", {"component_id": &"shark.pin_guide", "blocker_id": &""})
	assert_true(sim.monitors.is_armed("EL"))
	CoreTestSupport.advance(sim, 4.999)
	assert_eq(sim.state(), &"running")
	CoreTestSupport.advance(sim, 0.001)
	assert_eq(sim.displayed_code(), "EL")
	assert_eq(sim.state(), &"stopped_fault")
	assert_eq(sim.store.get_field(&"distributor.motor", &"operational_status"), "stopped")
	assert_true(sim.trouble_light)
	CoreTestSupport.isolate_front(sim)
	assert_true(CoreTestSupport.interact(sim, "shark.pin_guide", "inspect").allowed)
	assert_true(CoreTestSupport.interact(sim, "shark.pin_guide", "clear_obstruction").validated)
	assert_eq(sim.state(), &"clearing")
	assert_eq(sim.store.get_field(&"distributor.motor", &"operational_status"), "stopped")
	CoreTestSupport.restart_front(sim)
	CoreTestSupport.run_with_pulses(sim, 6.0, 2.0)
	assert_eq(sim.state(), &"running")
	assert_eq(sim.displayed_code(), "")


func test_el_fires_after_five_seconds_continuously_closed() -> void:
	var sim: LaneSimulation = _running_sim()
	_close_pin_count(sim, true)
	assert_true(sim.monitors.is_armed("EL"))
	# Keep EJ quiet: the elevator pulses EC normally.
	CoreTestSupport.run_with_pulses(sim, 4.9, 2.0)
	assert_eq(sim.state(), &"running")
	assert_eq(sim.monitors.elapsed_ms("EL"), 4900)
	CoreTestSupport.advance(sim, 0.1)
	assert_eq(sim.state(), &"stopped_fault")
	assert_eq(sim.displayed_code(), "EL")
	assert_eq(sim.clock_ms, 5000)


func test_el_does_not_fire_if_the_switch_opens_at_four_point_nine() -> void:
	var sim: LaneSimulation = _running_sim()
	_close_pin_count(sim, true)
	CoreTestSupport.advance(sim, 4.9)
	_close_pin_count(sim, false)
	assert_false(sim.monitors.is_armed("EL"))
	assert_eq(sim.monitors.elapsed_ms("EL"), 0, "any break resets the count")
	sim.handle_event(&"elevator_pulsed")
	CoreTestSupport.advance(sim, 1.0)
	assert_eq(sim.state(), &"running")
	# Closed again: a fresh 5.0 s.
	_close_pin_count(sim, true)
	sim.handle_event(&"elevator_pulsed")
	CoreTestSupport.advance(sim, 4.9)
	assert_eq(sim.state(), &"running")
	CoreTestSupport.advance(sim, 0.1)
	assert_eq(sim.displayed_code(), "EL")


func test_el_momentary_pin_count_pulses_never_hold_the_switch() -> void:
	var sim: LaneSimulation = _running_sim()
	for i: int in 10:
		sim.handle_event(&"pin_count_pulsed")
		_close_pin_count(sim, true)
		CoreTestSupport.advance(sim, 0.5)
		_close_pin_count(sim, false)
		sim.handle_event(&"elevator_pulsed")
	assert_eq(sim.state(), &"running")
	assert_eq(sim.displayed_code(), "")


func test_count_rod_contact_is_replayable_and_cannot_override_a_stuck_switch() -> void:
	var sim := _running_sim()
	var id := &"shark.pin_count_switch"
	var edge := {"component_id": id, "rod_contact": true, "closed": true}
	sim.handle_event(&"switch_changed", edge)
	assert_eq(sim.last_event_error, "")
	assert_eq(sim.sensors.reading_for(id), "closed")
	assert_false(sim.sensors.snapshot().has(String(id)))
	CoreTestSupport.advance(sim, 4.999)
	assert_eq(sim.monitors.elapsed_ms("EL"), 4999)
	var replayed := LaneSimulation.replay(sim.data, sim.rng_seed, sim.mode, sim.initial_state, sim.event_log)
	assert_eq(replayed.snapshot(), sim.snapshot())
	edge.closed = false
	sim.handle_event(&"switch_changed", edge)
	assert_eq(sim.monitors.elapsed_ms("EL"), 0)
	assert_eq(sim.sensors.reading_for(id), "open")
	sim.store.set_field(id, ComponentStore.FIELD_MECHANICAL, "binding")
	sim.handle_event(&"switch_changed", edge)
	assert_eq(sim.sensors.reading_for(id), "closed")
	edge.component_id = &"table.switch_a"
	sim.handle_event(&"switch_changed", edge)
	assert_push_error("rod_contact requires the pin count switch or the guard switch")


func test_el_is_watched_only_while_the_machine_runs() -> void:
	var sim: LaneSimulation = _running_sim()
	CoreTestSupport.isolate_rear(sim)
	_close_pin_count(sim, true)
	CoreTestSupport.advance(sim, 20.0)
	assert_ne(sim.state(), &"stopped_fault")
	assert_eq(sim.displayed_code(), "")
	CoreTestSupport.restart_rear(sim)
	assert_eq(sim.state(), &"running")
	sim.handle_event(&"elevator_pulsed")
	CoreTestSupport.advance(sim, 4.9)
	assert_eq(sim.state(), &"running", "a closed switch at restart starts a fresh count")
	CoreTestSupport.advance(sim, 0.1)
	assert_eq(sim.displayed_code(), "EL")


func test_the_first_watchdog_to_run_out_names_the_code() -> void:
	var early: LaneSimulation = _running_sim()
	CoreTestSupport.advance(early, 0.5)
	_close_pin_count(early, true)
	CoreTestSupport.advance(early, 5.5)
	assert_eq(early.displayed_code(), "EL", "EL at 5.5 s, before EJ at 6.0 s")
	var late: LaneSimulation = _running_sim()
	CoreTestSupport.advance(late, 1.5)
	_close_pin_count(late, true)
	CoreTestSupport.advance(late, 5.0)
	assert_eq(late.displayed_code(), "EJ", "EJ at 6.0 s, before EL at 6.5 s")
	# A tie: both run out at 6.0 s; the derivation takes the registry's data order (EL first).
	var tie: LaneSimulation = _running_sim()
	CoreTestSupport.advance(tie, 1.0)
	_close_pin_count(tie, true)
	CoreTestSupport.advance(tie, 5.0)
	assert_eq(tie.displayed_code(), "EL")
