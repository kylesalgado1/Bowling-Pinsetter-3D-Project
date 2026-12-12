extends GutTest
## Customer incidents (SPEC section 9, ADR 0001) through the facade: LaneSimulation.inject_incident
## applies the fault at once, stops the CPU, reveals it, logs it and replays it.


func test_an_incident_takes_effect_at_once() -> void:
	var sim: LaneSimulation = CoreTestSupport.new_sim(7)
	watch_signals(sim)
	assert_true(sim.inject_incident("J1", "foreign_object", 0))
	assert_eq(CoreTestSupport.sensor(sim, "table.switch_ts1"), "closed")
	assert_eq(sim.displayed_code(), "J1")
	assert_eq(sim.state(), &"stopped_fault")
	assert_true(sim.trouble_light)
	assert_signal_emitted_with_parameters(sim, "fault_raised", ["J1"])
	assert_not_null(sim.diagnostics.actual_fault)
	assert_eq([sim.diagnostics.actual_fault.code, sim.diagnostics.actual_fault.cause_id], ["J1", "foreign_object"])
	assert_eq(sim.context_snapshot(&"beginner", true)["revealed_fault"], {"code": "J1", "cause_id": "foreign_object", "variant_id": FaultEffects.variant_ids("J1", "foreign_object")[0]})
	assert_eq(sim.draw_log.size(), 1)
	assert_eq((sim.draw_log[0] as Dictionary)["origin"], String(FaultDraw.ORIGIN_INCIDENT))
	assert_eq(sim.event_log.size(), 1)
	assert_eq(sim.event_log[0], {
		"event": LaneSimulation.INCIDENT_EVENT,
		"incident": true,
		"payload": {"code": "J1", "cause_id": "foreign_object", "variant_index": 0},
	})


func test_an_incident_with_a_drawn_cause_replays() -> void:
	var sim: LaneSimulation = CoreTestSupport.new_sim(7)
	assert_true(sim.inject_incident("J1"), "cause and variant drawn from the seeded RNG")
	assert_eq(sim.state(), &"stopped_fault")
	CoreTestSupport.isolate_front(sim)
	CoreTestSupport.interact(sim, "table.swing_shaft", "inspect")
	CoreTestSupport.restart_front(sim)
	sim.handle_event(&"pins_settled", {"standing_mask": 0})
	var replayed: LaneSimulation = LaneSimulation.replay(CoreTestSupport.data(), sim.rng_seed, sim.mode, sim.initial_state, sim.event_log)
	assert_eq(JSON.stringify(replayed.snapshot()), JSON.stringify(sim.snapshot()), "same RNG stream, same run")
	var json_log: Variant = JSON.parse_string(JSON.stringify(sim.event_log))
	var from_json: LaneSimulation = LaneSimulation.replay(CoreTestSupport.data(), sim.rng_seed, sim.mode, sim.initial_state, json_log)
	assert_eq(JSON.stringify(from_json.snapshot()), JSON.stringify(sim.snapshot()))


func test_a_refused_incident_changes_and_logs_nothing() -> void:
	var sim: LaneSimulation = CoreTestSupport.new_sim(7)
	CoreTestSupport.isolate_front(sim)
	var before: String = JSON.stringify(sim.store.snapshot())
	assert_false(sim.inject_incident("J1", "foreign_object", 0), "J1 is eligible only while running")
	assert_string_contains(sim.last_event_error, "not eligible")
	assert_false(sim.inject_incident("ZZ"))
	assert_string_contains(sim.last_event_error, "unknown code")
	assert_false(sim.inject_incident("J1", "gremlins"))
	assert_eq(sim.event_log.size(), 1, "only the stop is logged")
	assert_eq(sim.draw_log.size(), 0)
	assert_eq(sim.faults.active_faults.size(), 0)
	assert_eq(JSON.stringify(sim.store.snapshot()), before)
	assert_eq(sim.state(), &"stopped_by_operator")
