extends GutTest
## Physical strokes and controller input replay. These tests never inject a code.

const TABLE := NexgenCycle.TABLE
const SWEEP := NexgenCycle.SWEEP
var _hall: BowlingCenter
var _lanes: LaneController
var _mode: StringName
var _level: StringName
var _seed: int


func before_each() -> void:
	_mode = Config.game_mode
	_level = Config.assistance_level
	_seed = Config.rng_seed
	ComponentRegistry.clear()
	_hall = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child_autofree(_hall)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	assert_eq(_hall.session.start(Config.MODE_SANDBOX, &"beginner", 781), "")
	TestPhysicsWorld.load_tables(_hall.lane)
	_lanes = _hall.lane.controller
	_lanes.clock_running = false
	_lanes.configure_probabilities(FaultProfiles.factory(FaultProfiles.CUSTOM), 781)


func after_each() -> void:
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(_mode)
	Config.set_assistance_level(_level)
	Config.rng_seed = _seed


func _strokes(number: int) -> Array[Dictionary]:
	var strokes: Array[Dictionary] = []
	for entry: Dictionary in _lanes.machine(number).event_log:
		if entry.event == "motion_completed" and entry.payload.has("excursion"):
			strokes.append(entry.payload)
	return strokes


func test_real_racks_report_one_measured_sample_per_stroke_on_both_pairs() -> void:
	watch_signals(EventBus)
	for n: int in range(1, 5):
		var cycle := _hall.lane.cycles[n - 1]
		if n % 2 == 0:
			assert_eq(_hall.lane.request_set(n), "")
		else:
			cycle.view.manual_cycle = n != 1
			cycle.run_cycle(1023, true, true)
	await wait_physics_frames(1260)
	assert_signal_emit_count(EventBus, "motion_completed", 5, "only the scored machine uses the EventBus")
	for n: int in range(1, 5):
		assert_eq(_lanes.displayed_code(n), "")
		var strokes := _strokes(n)
		assert_eq(strokes.size(), 4 if n % 2 == 0 else 5, "one sample per stroke on lane %02d" % n)
		for sample: Dictionary in strokes:
			assert_gte(sample.excursion, 980, str(sample))
			if sample.action == &"lower_guard":
				assert_gte(sample.endpoint, 980)
			else:
				assert_lte(sample.endpoint, 20)
		assert_false(_hall.lane.cycles[n - 1].running)


func _limited_stroke(number: int, part: StringName, action: StringName, at: float) -> void:
	var rig := _lanes.machine_view(number)
	rig.manual_cycle = true
	rig.driver.set_travel_limit(part, action, at)
	assert_true(rig.driver.play(part, action))


func test_travel_limits_cannot_report_a_successful_cycle_by_finishing_a_clip() -> void:
	# All four attempts emit motion_completed. Each machine saw a different path.
	_limited_stroke(1, TABLE, &"lower_to_set", 0.0)
	_limited_stroke(2, SWEEP, &"sweep_once", 1.0)
	_limited_stroke(3, TABLE, &"lower_to_set", 2.3)
	_limited_stroke(4, SWEEP, &"lower_guard", 0.2)
	await wait_physics_frames(340)
	for n: int in range(1, 5):
		assert_eq(_strokes(n).size(), 1, "only one observation")
		assert_eq(_lanes.displayed_code(n), ["60", "74", "70", "75"][n - 1])
		assert_true(_lanes.machine_view(n).driver.paused)
	assert_eq(_lanes.sensor_reading(NexgenCycle.SM, 2), "open")
	assert_eq(_lanes.sensor_reading(NexgenCycle.A, 3), "open")
	assert_eq(_lanes.sensor_reading(NexgenCycle.G, 4), "open")
	var save: Dictionary = JSON.parse_string(JSON.stringify(_lanes.to_save()))
	assert_true(_lanes.load_save(save))
	for n: int in range(1, 5):
		assert_eq(_lanes.displayed_code(n), ["60", "74", "70", "75"][n - 1])


func test_stalled_shaft_does_not_need_a_clip_end_or_a_second_draw() -> void:
	var rig := _lanes.machine_view(3)
	var load_pin := rig.deck.holder_pin(1)
	var original := load_pin.mass
	load_pin.mass = 300.0
	assert_eq(_hall.lane.request_set(3), "")
	assert_true(await wait_until(rig.driver.is_active.bind(TABLE, &"lower_to_set"), 6.0))
	await wait_physics_frames(50)
	assert_eq(_lanes.displayed_code(3), "", "no trip on a brief pause")
	await wait_physics_frames(14)
	assert_eq(_lanes.displayed_code(3), "60")
	assert_eq(rig.table_depth(), 0.0)
	assert_true(rig.driver.is_active(TABLE, &"lower_to_set"))
	assert_eq(_strokes(3).size(), 2, "only guard and sweep have completed")
	var panel: Variant = UiRoot.find(get_tree()).panel("physics_inspector")
	panel.number = 3
	var show := InputEventAction.new()
	show.action = &"physics_inspector"
	show.pressed = true
	get_viewport().push_input(show)
	await wait_physics_frames(4)
	assert_string_contains(panel.report.text, "Travel 0.0%")
	assert_string_contains(panel.report.text, "Drive stalled at home")
	var key := ComponentRegistry.mounted_id(OperatorControls.RESET, 3)
	assert_eq(_hall.controls.operate(key), "")
	assert_eq(_lanes.displayed_code(3), "60")
	assert_eq(_lanes.verification_status(3), &"failed")
	assert_eq(_lanes.displayed_code(4), "")
	load_pin.mass = original
	assert_eq(_hall.controls.operate(key), "")
	await wait_physics_frames(40)
	assert_eq(_lanes.displayed_code(3), "")
	assert_gt(rig.table_depth(), 0.02, "same stroke resumes from home")
	await wait_physics_frames(345)
	assert_eq(_strokes(3)[2].action, &"lower_to_set")
	assert_eq(_lanes.verification_status(3), &"passed")


func test_same_endpoint_different_excursions_and_window_boundaries() -> void:
	for sample: Array in [
		[TABLE, &"lower_to_set", 20, 0, "60"],
		[TABLE, &"lower_to_set", 599, 0, "73"],
		[TABLE, &"lower_to_set", 600, 0, "72"],
		[TABLE, &"lower_to_set", 979, 0, "72"],
		[TABLE, &"lower_to_set", 980, 20, ""],
		[TABLE, &"lower_to_set", 980, 21, "70"],
		[TABLE, &"respot", 1000, 601, "71"],
		[TABLE, &"lower_to_detect", 979, 0, "P0"],
		[TABLE, &"lower_to_detect", 980, 0, ""],
		[SWEEP, &"sweep_once", 20, 0, "64"],
		[SWEEP, &"sweep_once", 1000, 20, ""],
		[SWEEP, &"sweep_once", 1000, 21, "74"],
		[SWEEP, &"lower_guard", 979, 979, "75"],
		[SWEEP, &"lower_guard", 980, 980, ""],
		[SWEEP, &"raise_waiting", 1000, 980, "65"],
	]:
		var sim := LaneSimulation.new(Config.core_data(), 78, Config.MODE_SANDBOX)
		sim.handle_event(&"motion_completed", {"component_id": sample[0], "action": sample[1],
			"manual": true, "excursion": sample[2], "endpoint": sample[3]})
		assert_eq(sim.displayed_code(), sample[4], str(sample))
		assert_true(sim.draw_log.is_empty())


func test_reject_partial_or_impossible_feedback_before_any_sensor_changes() -> void:
	var sim := LaneSimulation.new(Config.core_data(), 76)
	var payload := {"component_id": TABLE, "action": &"respot", "excursion": 900}
	sim.handle_event(&"motion_completed", payload)
	assert_push_error("require excursion and endpoint together")
	payload.endpoint = 901
	sim.handle_event(&"motion_completed", payload)
	assert_push_error("0 <= endpoint <= excursion <= 2000")
	payload.endpoint = 0
	payload.component_id = SWEEP
	sim.handle_event(&"motion_completed", payload)
	assert_push_error("require a table or sweep stroke")
	assert_true(sim.event_log.is_empty())
	assert_eq(sim.displayed_code(), "")
