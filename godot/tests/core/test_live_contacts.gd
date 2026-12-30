extends GutTest
## Service 47-902735-000, pp. 2-4, 4-11 and 4-15. The contact order
## follows the diagrams. The numerical windows are simulation calibration.

const Shaft := preload("res://scripts/core/shaft_contacts.gd")
const DETECT := &"lower_to_detect"
const SET_PINS := &"lower_to_set"
const SWEEP := &"sweep_once"
const DROP := &"lower_guard"
const LIFT := &"raise_waiting"

# The same stopped drive owes an opening edge while on a cam and a
# closing edge between cams. Reverse shaft rotation exchanges B and D.
const STALLS := [
	[DETECT, 0, 0, "60"], [DETECT, 419, 980, "71"],
	[DETECT, 420, 980, "61"], [DETECT, 460, 1000, "72"],
	[DETECT, 480, 1000, "62"], [DETECT, 520, 1000, "73"],
	[DETECT, 540, 1000, "63"], [DETECT, 580, 979, "70"],
	[SET_PINS, 0, 0, "60"], [SET_PINS, 229, 600, "73"],
	[SET_PINS, 230, 600, "63"], [SET_PINS, 270, 700, "72"],
	[SET_PINS, 480, 1000, "62"], [SET_PINS, 520, 1000, "71"],
	[SET_PINS, 730, 600, "61"], [SET_PINS, 770, 400, "70"],
	[SWEEP, 0, 20, "64"], [SWEEP, 980, 21, "74"],
	[DROP, 980, 979, "75"], [LIFT, 20, 980, "65"],
]


func _lane() -> LaneSimulation:
	return LaneSimulation.new(CoreTestSupport.data(), 49521, &"free_bowling", &"running", null, 0, null, true)


func _part(action: StringName) -> StringName:
	return NexgenCycle.TABLE if action in [DETECT, SET_PINS, &"respot"] else NexgenCycle.SWEEP


func _sample(sim: LaneSimulation, action: StringName, phase: int, travel: int, stalled: bool = false) -> void:
	sim.handle_event(&"motion_sampled", {"component_id": _part(action), "action": action,
		"phase": phase, "travel": travel, "stalled": stalled})
	assert_eq(sim.last_event_error, "")


func _finish(sim: LaneSimulation, action: StringName) -> void:
	sim.handle_event(&"motion_completed", {"component_id": _part(action), "action": action, "manual": true})


func _replay(sim: LaneSimulation) -> LaneSimulation:
	var inputs: Array = JSON.parse_string(JSON.stringify(sim.event_log))
	var replay := LaneSimulation.replay(sim.data, sim.rng_seed, sim.mode, sim.initial_state, inputs, true)
	assert_eq(replay.snapshot(), sim.snapshot())
	return replay


func _drop_guard(sim: LaneSimulation) -> void:
	_sample(sim, DROP, 0, 0)
	_sample(sim, DROP, 950, 979)
	assert_eq(sim.sensors.reading_for(NexgenCycle.G), "open")
	_sample(sim, DROP, 970, 980)
	assert_eq(sim.sensors.reading_for(NexgenCycle.G), "closed")
	_finish(sim, DROP)


func test_contact_windows_and_overdue_edges_agree_for_both_engines() -> void:
	var cpu := _lane().monitors.native
	assert_eq(cpu != null, OS.get_environment("BOWLINGSIM_NATIVE") != "0")
	if cpu == null:
		return
	for axis: int in [Shaft.DETECT, Shaft.SET, Shaft.SWEEP, Shaft.GUARD, Shaft.LIFT]:
		for phase: int in 1001:
			for travel: int in [0, 20, 21, 979, 980, 1000, 2000]:
				var mask := Shaft.contacts(null, axis, phase, travel)
				var due := Shaft.overdue(null, axis, phase, travel)
				if Shaft.contacts(cpu, axis, phase, travel) != mask or Shaft.overdue(cpu, axis, phase, travel) != due:
					fail_test("Contact mismatch at axis %d phase %d travel %d" % [axis, phase, travel])
					return


func test_only_a_sustained_stall_reports_the_overdue_contact(value: Variant = use_parameters(STALLS)) -> void:
	var sim := _lane()
	var action: StringName = value[0]
	if action != DROP:
		_drop_guard(sim)
	var phase: int = value[1]
	var travel: int = value[2]
	_sample(sim, action, phase, travel)
	_sample(sim, action, phase, travel)
	assert_eq(sim.displayed_code(), "")
	_sample(sim, action, phase, travel, true)
	assert_eq(sim.state(), &"stopped_fault")
	assert_eq(sim.displayed_code(), value[3])
	assert_eq(sim.cycle.resisted_drive, _part(action))
	assert_null(sim.diagnostics.actual_fault)
	assert_true(sim.draw_log.is_empty())
	sim.handle_event(&"controller_reset")
	sim.handle_event(&"stop_run_changed", {"run": true, "retry_fault": true})
	assert_eq(sim.state(), &"stopped_fault")
	assert_eq(sim.displayed_code(), value[3])
	assert_eq(sim.cycle.live_phase, phase)
	_replay(sim)


func test_standing_pin_stroke_follows_measured_contacts_before_completion() -> void:
	var sim := _lane()
	_drop_guard(sim)
	_sample(sim, DETECT, 0, 0)
	_sample(sim, DETECT, 410, 980)
	assert_eq(sim.sensors.reading_for(NexgenCycle.OOR), "closed")
	for row: Array in [[420, NexgenCycle.B], [480, NexgenCycle.C], [540, NexgenCycle.D]]:
		_sample(sim, DETECT, row[0], 1000)
		assert_eq(sim.sensors.reading_for(row[1]), "closed")
		_sample(sim, DETECT, row[0] + 40, 1000)
		assert_eq(sim.sensors.reading_for(row[1]), "open")
	assert_eq(sim.sensors.reading_for(NexgenCycle.ST), "open")
	_sample(sim, DETECT, 1000, 0)
	_finish(sim, DETECT)
	_sample(sim, SWEEP, 0, 0)
	_sample(sim, SWEEP, 100, 21)
	assert_eq(sim.sensors.reading_for(NexgenCycle.SM), "open")
	_sample(sim, SWEEP, 990, 20)
	assert_eq(sim.sensors.reading_for(NexgenCycle.SM), "closed")
	_finish(sim, SWEEP)
	for row: Array in [[230, NexgenCycle.D], [480, NexgenCycle.C], [730, NexgenCycle.B]]:
		_sample(sim, &"respot", row[0], 1000)
		assert_eq(sim.sensors.reading_for(row[1]), "closed")
		_sample(sim, &"respot", row[0] + 40, 1000)
		assert_eq(sim.sensors.reading_for(row[1]), "open")
	assert_eq(sim.sensors.reading_for(NexgenCycle.ST), "closed")
	_sample(sim, &"respot", 1000, 0)
	_finish(sim, &"respot")
	_sample(sim, LIFT, 0, 1000)
	_sample(sim, LIFT, 1000, 0)
	assert_eq(sim.sensors.reading_for(NexgenCycle.G), "open")
	_finish(sim, LIFT)
	assert_eq(sim.state(), &"running")
	assert_eq(sim.displayed_code(), "")
	_replay(sim)


func test_missed_oor_at_b_waits_for_actual_home_and_skips_the_tongs() -> void:
	var sim := _lane()
	_drop_guard(sim)
	_sample(sim, DETECT, 0, 0)
	_sample(sim, DETECT, 420, 850)
	assert_eq(sim.sensors.reading_for(NexgenCycle.B), "closed")
	assert_eq(sim.sensors.reading_for(NexgenCycle.OOR), "open")
	assert_eq(sim.displayed_code(), "")
	sim = _replay(sim)
	# An off-spot pin limits the table, but the cam continues to turn.
	_sample(sim, DETECT, 480, 850)
	_sample(sim, DETECT, 540, 850)
	_sample(sim, DETECT, 970, 21)
	assert_eq(sim.sensors.reading_for(NexgenCycle.ST), "closed")
	assert_eq(sim.sensors.reading_for(NexgenCycle.A), "open")
	assert_eq(sim.state(), &"running")
	_sample(sim, DETECT, 990, 20)
	assert_eq(sim.sensors.reading_for(NexgenCycle.A), "closed")
	assert_eq(sim.sensors.reading_for(NexgenCycle.G), "closed")
	assert_eq(sim.sensors.reading_for(NexgenCycle.SM), "closed")
	assert_eq(sim.displayed_code(), "P0")
	assert_eq(sim.state(), &"stopped_fault")
	_replay(sim)


func test_operator_pause_retains_axis_and_requires_the_other_home_contact(action: Variant = use_parameters([SET_PINS, SWEEP])) -> void:
	var sim := _lane()
	_drop_guard(sim)
	_sample(sim, action, 480, 1000)
	var frozen := sim.cycle.snapshot()
	CoreTestSupport.isolate_front(sim)
	sim.advance_time_ms(10000)
	_sample(sim, action, 1000, 0)
	_finish(sim, action)
	assert_eq(sim.cycle.snapshot(), frozen)
	assert_eq(sim.state(), &"stopped_by_operator")
	var other := NexgenCycle.A if action == SWEEP else NexgenCycle.SM
	sim.handle_event(&"switch_changed", {"component_id": other, "closed": false})
	CoreTestSupport.restart_front(sim)
	assert_eq(sim.state(), &"stopped_by_operator")
	sim.handle_event(&"switch_changed", {"component_id": other, "closed": true})
	CoreTestSupport.restart_front(sim)
	assert_eq(sim.state(), &"running")
	assert_eq(sim.cycle.snapshot(), frozen)
	_sample(sim, action, 1000, 0)
	_finish(sim, action)
	assert_eq(sim.displayed_code(), "")
	assert_eq(sim.cycle.live_action, &"")
	_replay(sim)


func test_switch_override_blocks_retry_until_a_new_reading_then_requires_motion() -> void:
	var sim := _lane()
	_drop_guard(sim)
	sim.handle_event(&"switch_changed", {"component_id": NexgenCycle.C, "closed": false})
	_sample(sim, SET_PINS, 479, 999)
	assert_eq(sim.displayed_code(), "")
	_sample(sim, SET_PINS, 480, 1000)
	assert_true(sim.sensors.position_closed(NexgenCycle.C))
	assert_eq(sim.displayed_code(), "72")
	sim.handle_event(&"controller_reset")
	sim.handle_event(&"stop_run_changed", {"run": true, "retry_fault": true})
	assert_eq(sim.displayed_code(), "72")
	assert_eq(sim.state(), &"stopped_fault")
	sim = _replay(sim)
	sim.handle_event(&"switch_changed", {"component_id": NexgenCycle.C, "closed": true})
	sim.handle_event(&"stop_run_changed", {"run": true, "retry_fault": true})
	assert_eq(sim.state(), &"running")
	assert_eq(sim.diagnostics.verification_status, &"pending")
	sim.handle_event(&"switch_changed", {"component_id": NexgenCycle.C, "closed": false})
	_sample(sim, SET_PINS, 520, 1000)
	_sample(sim, SET_PINS, 730, 600)
	_sample(sim, SET_PINS, 1000, 0)
	_finish(sim, SET_PINS)
	assert_eq(sim.diagnostics.verification_status, &"passed")
	assert_eq(sim.displayed_code(), "")
	_replay(sim)


func test_stalled_sweep_needs_release_and_measured_return_before_passing() -> void:
	var sim := _lane()
	_drop_guard(sim)
	_sample(sim, SWEEP, 0, 0)
	_sample(sim, SWEEP, 500, 1000, true)
	assert_eq(sim.displayed_code(), "74")
	sim.handle_event(&"motion_blocked", {"component_id": NexgenCycle.SWEEP, "blocker_id": &"", "drive_resisted": false})
	assert_eq(sim.sensors.reading_for(NexgenCycle.SM), "open")
	sim.handle_event(&"stop_run_changed", {"run": true, "retry_fault": true})
	assert_eq(sim.state(), &"running")
	assert_eq(sim.diagnostics.verification_status, &"pending")
	_sample(sim, SWEEP, 975, 21)
	assert_eq(sim.diagnostics.verification_status, &"pending")
	_sample(sim, SWEEP, 1000, 0)
	_finish(sim, SWEEP)
	assert_eq(sim.sensors.reading_for(NexgenCycle.SM), "closed")
	assert_eq(sim.diagnostics.verification_status, &"passed")
	assert_eq(sim.displayed_code(), "")
	_replay(sim)


func test_malformed_live_readings_never_enter_replay() -> void:
	var sim := _lane()
	var good := {"component_id": NexgenCycle.TABLE, "action": SET_PINS, "phase": 0, "travel": 0, "stalled": false}
	for change: Dictionary in [{"phase": -1}, {"phase": 1001}, {"travel": -1}, {"travel": 2001},
			{"phase": 42.5}, {"travel": 0.25}, {"stalled": 1}, {"action": DROP}, {"code": "60"}]:
		var payload := good.merged(change, true)
		assert_ne(LaneSimulation.travel_error(&"motion_sampled", payload), "")
	sim.handle_event(&"motion_sampled", good.merged({"code": "60"}))
	assert_push_error("no payload key 'code'")
	sim.handle_event(&"motion_sampled", good.merged({"phase": 1001}, true))
	assert_push_error("invalid shaft phase or travel")
	assert_true(sim.event_log.is_empty())
	assert_eq(sim.cycle.live_action, &"")
