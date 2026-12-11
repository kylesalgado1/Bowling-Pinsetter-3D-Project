extends GutTest
## SPEC section 8 step 1 / ADR 0001: faults are evaluated only on the machine events
## ball_detected, pins_settled and motion_completed. Every other accepted input leaves the draw
## log, the RNG and a pending forced fault untouched. Adding an evaluation event is a deliberate
## change to the ADR and to this list.

const NON_EVALUATION_EVENTS: Dictionary = {
	&"ball_released": {"ball_id": &"ball_01", "weight_lb": 15.0},
	&"foul_detected": {},
	&"gutter_entered": {"side": &"left"},
	&"ball_returned": {"ball_id": &"ball_01"},
	&"pin_count_pulsed": {},
	&"elevator_pulsed": {},
	&"pin_loaded": {"position": 1},
	&"motion_blocked": {"component_id": &"sweep.assembly", "blocker_id": &""},
	&"timer_expired": {"timer_id": &"pin_load_90s"},
	&"controller_reset": {},
}
const EVALUATION_EVENTS: Dictionary = {
	&"ball_detected": {},
	&"pins_settled": {"standing_mask": 0},
	&"motion_completed": {"component_id": &"table.assembly", "action": &"raise"},
}


func _rng_state(sim: LaneSimulation) -> String:
	return str(sim.faults.snapshot()["rng_state"])


func test_other_inputs_never_draw() -> void:
	var sim: LaneSimulation = CoreTestSupport.new_sim(1)
	assert_true(sim.force_fault("J1", "foreign_object", 0))
	for event: StringName in NON_EVALUATION_EVENTS:
		var rng: String = _rng_state(sim)
		sim.handle_event(event, NON_EVALUATION_EVENTS[event])
		assert_eq(sim.last_event_error, "", String(event))
		assert_eq(sim.draw_log.size(), 0, "%s draws nothing" % event)
		assert_eq(_rng_state(sim), rng, "%s leaves the RNG alone" % event)
		assert_true(sim.faults.has_forced(), "%s does not consume the forced fault" % event)
		assert_eq(sim.state(), &"running", String(event))
	assert_eq(LaneSimulation.EVALUATION_EVENTS.size(), EVALUATION_EVENTS.size())


func test_each_machine_event_draws_exactly_once() -> void:
	var sim: LaneSimulation = CoreTestSupport.new_sim(1)
	for event: StringName in EVALUATION_EVENTS:
		assert_true(LaneSimulation.EVALUATION_EVENTS.has(event))
		var before: int = sim.draw_log.size()
		var faults_before: int = sim.faults.active_faults.size()
		sim.handle_event(event, EVALUATION_EVENTS[event])
		assert_eq(sim.draw_log.size(), before + 1, "%s: one draw" % event)
		assert_eq(sim.last_draw.event, event)
		assert_true(sim.faults.active_faults.size() <= faults_before + 1, "%s: at most one fault" % event)
		if sim.state() != &"running":
			break
