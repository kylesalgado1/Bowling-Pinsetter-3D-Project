extends GutTest
## Test drive contact input on the real controller and its event log.
const SWEEP := NexgenCycle.SWEEP


func _pressure(sim: LaneSimulation, held: bool) -> void:
	sim.handle_event(&"motion_blocked", {"component_id": SWEEP, "blocker_id": &"", "guard_resisted": held})


func _retry(sim: LaneSimulation) -> void:
	sim.handle_event(&"stop_run_changed", {"run": true, "retry_fault": true})


func test_guard_release_cannot_advance_the_motor_or_repair_a_failed_switch() -> void:
	var sim := CoreTestSupport.new_sim(624, &"sandbox")
	_pressure(sim, true)
	assert_eq(sim.displayed_code(), "75")
	assert_true(sim.cycle.guard_resisted)
	assert_eq(sim.store.get_field(SWEEP, &"obstruction"), "none")
	_retry(sim)
	assert_eq(sim.state(), &"stopped_fault")
	sim.handle_event(&"switch_changed", {"component_id": NexgenCycle.G, "closed": false})
	_pressure(sim, false)
	assert_eq(sim.state(), &"stopped_fault")
	assert_false(sim.cycle.guard_resisted)
	_retry(sim)
	assert_eq(sim.displayed_code(), "75")
	assert_eq(sim.sensors.reading_for(NexgenCycle.G), "open")
	assert_eq(sim.state(), &"stopped_fault")
	var events: Array = JSON.parse_string(JSON.stringify(sim.event_log))
	var copy := LaneSimulation.replay(sim.data, sim.rng_seed, sim.mode, sim.initial_state, events)
	assert_eq(copy.snapshot(), sim.snapshot())


func test_seeded_hour_of_traffic_and_repeat_obstructions() -> void:
	var sim := CoreTestSupport.new_sim(10061, &"center_operations")
	var rng := RandomNumberGenerator.new()
	rng.seed = 61982
	var stops := 0
	# One hundred and twenty 30-second windows, EC pulses kept below 6 s.
	# Synthetic time advances the real monitors, independently of frame rate.
	for cycle: int in 120:
		var hold := rng.randf() < 0.30
		if hold:
			_pressure(sim, true)
			stops += 1
			for retry: int in rng.randi_range(0, 3):
				_retry(sim)
				assert_eq(sim.displayed_code(), "75")
			_pressure(sim, false)
			_retry(sim)
		assert_eq(sim.state(), &"running")
		for action: StringName in [&"lower_guard", &"sweep_once", &"raise_waiting"]:
			sim.handle_event(&"motion_completed", {"component_id": SWEEP, "action": action, "manual": true})
		var spot := rng.randi_range(1, 10)
		sim.handle_event(&"motion_completed", {"component_id": StringName("table.pinholder.%02d" % spot), "action": &"request_load"})
		CoreTestSupport.run_with_pulses(sim, 15.0, 5.0)
		sim.handle_event(&"pin_loaded", {"position": spot})
		CoreTestSupport.run_with_pulses(sim, 15.0, 5.0)
		assert_eq(sim.displayed_code(), "")
		assert_false(sim.monitors.load_requested(spot))
		assert_true(sim.faults.active_faults.is_empty())
	assert_gt(stops, 10)
	assert_eq(sim.clock_ms, 3600000)
	assert_eq(sim.diagnostics.case_number, stops)
	assert_false(sim.cycle.guard_resisted)


func test_natural_guide_and_elevator_contacts_track_departures_independently() -> void:
	var sim := CoreTestSupport.new_sim(94, &"sandbox")
	var shark := {"component_id": &"shark.pin_guide", "blocker_id": &""}
	var elevator := {"component_id": &"elevator.assembly", "blocker_id": &""}
	sim.handle_event(&"motion_blocked", shark.merged({"shark_occupied": 1}))
	assert_eq(sim.removed_shark_slot, 2)
	assert_eq(sim.sensors.reading_for(&"shark.pin_count_switch"), "closed")
	sim.handle_event(&"motion_blocked", elevator.merged({"elevator_resisted": true}))
	sim.advance_time(4.999)
	assert_eq(sim.displayed_code(), "")
	sim.handle_event(&"motion_blocked", shark.merged({"shark_departed": 1}))
	assert_eq(sim.sensors.reading_for(&"shark.pin_count_switch"), "open")
	sim.handle_event(&"elevator_pulsed", {})
	sim.advance_time(1.001)
	assert_eq(sim.displayed_code(), "EJ")
	sim.handle_event(&"motion_blocked", elevator.merged({"elevator_resisted": false}))
	assert_eq(sim.displayed_code(), "EJ")
	_retry(sim)
	CoreTestSupport.run_with_pulses(sim, 10.0, 2.5)
	assert_eq(sim.displayed_code(), "")
	var events: Array = JSON.parse_string(JSON.stringify(sim.event_log))
	var copy := LaneSimulation.replay(sim.data, sim.rng_seed, sim.mode, sim.initial_state, events)
	assert_eq(copy.snapshot(), sim.snapshot())


func test_one_moving_pin_cannot_free_another_or_a_faulty_contact() -> void:
	var sim := CoreTestSupport.new_sim(94, &"sandbox")
	var shark := {"component_id": &"shark.pin_guide", "blocker_id": &""}
	sim.handle_event(&"motion_blocked", shark)
	for duplicate: int in 2:
		sim.handle_event(&"motion_blocked", shark.merged({"shark_departed": 1}))
		assert_eq(sim.removed_shark_slot, 1)
		assert_eq(sim.sensors.reading_for(&"shark.pin_count_switch"), "closed")
	sim.handle_event(&"motion_blocked", shark.merged({"shark_departed": 2}))
	assert_eq(sim.sensors.reading_for(&"shark.pin_count_switch"), "open")
	assert_eq(sim.removed_shark_slot, 0)
	sim.handle_event(&"motion_blocked", shark)
	sim.handle_event(&"motion_blocked", shark.merged({"shark_departed": 0}))
	assert_eq(sim.sensors.reading_for(&"shark.pin_count_switch"), "open")
