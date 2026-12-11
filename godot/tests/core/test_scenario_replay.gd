extends GutTest
## A full J1 session recorded as (seed, event_log) replays to an identical snapshot.


func _record_session() -> LaneSimulation:
	var seed_value: int = CoreTestSupport.find_j1_seed("ts1_short", 1)
	var sim: LaneSimulation = CoreTestSupport.new_sim(seed_value)
	sim.handle_event(&"ball_released", {"ball_id": &"ball_01", "weight_lb": 15})
	sim.handle_event(&"ball_detected")
	assert_eq(sim.state(), &"stopped_fault", "the seed raises J1 on the first evaluation")
	sim.handle_event(&"controller_reset")
	CoreTestSupport.isolate_front(sim)
	CoreTestSupport.interact(sim, "table.swing_shaft", "inspect")
	CoreTestSupport.interact(sim, "table.switch_ts1", "measure")
	CoreTestSupport.interact(sim, "table.switch_ts1", "measure", "ohmmeter")
	CoreTestSupport.interact(sim, "table.switch_ts1", "replace")
	CoreTestSupport.restart_front(sim)
	assert_eq(sim.state(), &"stopped_fault", "wrong repair: stopped again")
	CoreTestSupport.isolate_rear(sim)
	CoreTestSupport.interact(sim, "wiring.switch_ts1", "measure", "ohmmeter")
	CoreTestSupport.interact(sim, "wiring.switch_ts1", "replace")
	CoreTestSupport.restart_rear(sim)
	assert_eq(sim.state(), &"running")
	for i: int in 40:
		sim.handle_event(&"pins_settled", {"standing_mask": i % 1024})
		sim.handle_event(&"switch_changed", {"component_id": &"sweep.switch_g", "closed": i % 2 == 0})
	sim.force_fault("J1", "ts1_adjust", 0)
	sim.handle_event(&"motion_completed", {"component_id": &"sweep.assembly", "action": &"sweep"})
	assert_eq(sim.state(), &"stopped_fault", "forced fault recorded too")
	sim.handle_event(&"timer_expired", {"timer_id": &"elevator_pulse_6s"})
	return sim


func test_replay_reproduces_the_snapshot() -> void:
	var sim: LaneSimulation = _record_session()
	var replayed: LaneSimulation = LaneSimulation.replay(CoreTestSupport.data(), sim.rng_seed, sim.mode, sim.initial_state, sim.event_log)
	assert_eq(replayed.event_log.size(), sim.event_log.size())
	assert_eq(JSON.stringify(replayed.snapshot()), JSON.stringify(sim.snapshot()))
	assert_eq(replayed.snapshot(), sim.snapshot())
	assert_eq(replayed.state(), &"stopped_fault")


func test_replay_from_a_json_round_tripped_log() -> void:
	var sim: LaneSimulation = _record_session()
	var log_copy: Variant = JSON.parse_string(JSON.stringify(sim.event_log))
	assert_true(log_copy is Array)
	var replayed: LaneSimulation = LaneSimulation.replay(CoreTestSupport.data(), sim.rng_seed, sim.mode, sim.initial_state, log_copy)
	assert_eq(JSON.stringify(replayed.snapshot()), JSON.stringify(sim.snapshot()), "the log survives JSON storage")


func test_a_different_seed_diverges() -> void:
	var sim: LaneSimulation = _record_session()
	var other: LaneSimulation = LaneSimulation.replay(CoreTestSupport.data(), sim.rng_seed + 1, sim.mode, sim.initial_state, sim.event_log)
	# Compare only what the seed influences (the snapshot also holds the seed itself).
	assert_ne((other.draw_log[0] as Dictionary)["u"], (sim.draw_log[0] as Dictionary)["u"], "another first draw")
	assert_ne(JSON.stringify(other.snapshot()["draws"]), JSON.stringify(sim.snapshot()["draws"]))


func test_event_log_is_a_deep_copy() -> void:
	var sim: LaneSimulation = CoreTestSupport.new_sim(1)
	var payload: Dictionary = {"component_id": &"sweep.switch_g", "closed": true}
	sim.handle_event(&"switch_changed", payload)
	payload["closed"] = false
	var logged: Dictionary = (sim.event_log[0] as Dictionary)["payload"]
	assert_eq(logged["closed"], true)


func test_rejected_events_are_not_logged() -> void:
	var sim: LaneSimulation = CoreTestSupport.new_sim(1)
	sim.handle_event(&"ball_teleported")
	assert_push_error("unknown input event")
	sim.handle_event(&"switch_changed", {"component_id": &"table.swing_shaft", "closed": true})
	assert_push_error("not a switch")
	sim.handle_event(&"stop_run_changed", {"run": "yes"})
	assert_push_error("must be bool")
	sim.handle_event(&"stop_run_changed", {"run": true, "extra": 1})
	assert_push_error("no payload key")
	sim.handle_event(&"pins_settled", {})
	assert_push_error("needs payload key")
	sim.handle_event(&"diagnostic_mode_changed", {"mode": &"turbo", "enable_50_err": true})
	assert_push_error("mode must be")
	sim.handle_event(&"timer_expired", {"timer_id": &"coffee_break"})
	assert_push_error("unknown timer")
	assert_eq(sim.event_log.size(), 0)
	assert_ne(sim.last_event_error, "")
