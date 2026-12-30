extends GutTest
## The player's choice where the sweep rests on a machine that is switched off (Set-up, key 0).

const SWEEP := NexgenCycle.SWEEP
var hall: BowlingCenter
var lane: LaneController


func before_each() -> void:
	ComponentRegistry.clear()
	Config.sweep_down_when_off = false
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	hall = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child_autofree(hall)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	lane = hall.lane.controller
	Config.sweep_down_when_off = false


func after_each() -> void:
	Config.sweep_down_when_off = false
	await wait_physics_frames(1)
	ComponentRegistry.clear()


func _press(part: StringName, number: int) -> void:
	assert_eq(hall.controls.operate(part if number == 1 else ComponentRegistry.instance_id(part, number)), "")


## How far the board hangs below its raised place, from 0 (up) to 1 (guarding the pins).
func _down(number: int) -> float:
	var view: PinsetterView = hall.lane.views[number - 1]
	var board: Node3D = view._rig_node(&"sweep.board")
	var clips := view.driver.clips_of_motion(SWEEP, &"lower_guard")
	var up := view.driver.hinge_at(board, clips, 0.0).get_rotation_quaternion()
	var low := view.driver.hinge_at(board, clips, view.driver.duration_of(clips)).get_rotation_quaternion()
	return up.angle_to(board.basis.get_rotation_quaternion()) / up.angle_to(low)


func _guard(number: int) -> String:
	return lane.sensor_reading(NexgenCycle.G, number)


func test_up_is_the_default_and_leaves_the_sweep_where_it_is() -> void:
	_press(OperatorControls.STOP_RUN, 3)
	await wait_physics_frames(180)
	assert_almost_eq(_down(3), 0.0, 0.01)
	assert_eq(_guard(3), "open")


func test_down_lets_the_sweep_fall_and_running_lifts_it() -> void:
	Config.set_sweep_down_when_off(true)
	await wait_physics_frames(60)
	assert_almost_eq(_down(3), 0.0, 0.01, "a running machine keeps its sweep up")
	_press(OperatorControls.STOP_RUN, 3)
	await wait_physics_frames(4)
	assert_between(_down(3), 0.0001, 0.9, "it falls, it does not jump")
	await wait_physics_frames(180)
	assert_almost_eq(_down(3), 1.0, 0.01)
	assert_almost_eq(_down(4), 0.0, 0.01, "lane 4 still runs")
	assert_eq(_guard(3), "closed", "the switch feels the board")
	assert_eq(lane.displayed_code(3), "")
	assert_false(hall.lane.cycles[2].is_ready())
	assert_true(lane.load_save(JSON.parse_string(JSON.stringify(lane.to_save()))))
	await wait_physics_frames(4)
	assert_almost_eq(_down(3), 1.0, 0.01, "a saved game keeps it down")
	assert_eq(_guard(3), "closed")
	_press(OperatorControls.STOP_RUN, 3)
	_press(OperatorControls.SET_PINS, 3)
	assert_eq(lane.machine_state(3), &"running")
	assert_true(await wait_until(hall.lane.cycles[2].is_ready, 40.0))
	assert_almost_eq(_down(3), 0.0, 0.01)
	assert_eq(_guard(3), "open")
	assert_eq(lane.displayed_code(3), "")
	assert_false(lane.is_case_open(3))


func test_the_main_switch_lets_both_sweeps_of_a_pair_down() -> void:
	Config.set_sweep_down_when_off(true)
	_press(OperatorControls.STOP_RUN, 3)
	await wait_physics_frames(3)
	_press(OperatorControls.MAIN_POWER, 3)
	await wait_physics_frames(180)
	assert_almost_eq(_down(3), 1.0, 0.01, "switching the power off does not hold a falling board")
	assert_almost_eq(_down(4), 1.0, 0.01)
	assert_almost_eq(_down(1), 0.0, 0.01)


func test_an_emergency_stop_drops_nothing() -> void:
	Config.set_sweep_down_when_off(true)
	_press(OperatorControls.EMERGENCY_STOP, 3)
	await wait_physics_frames(180)
	assert_eq(lane.machine_state(3), &"powered_off")
	assert_almost_eq(_down(3), 0.0, 0.01)
	assert_almost_eq(_down(4), 0.0, 0.01)


func test_the_choice_works_on_a_machine_that_is_already_off_and_never_lifts_one() -> void:
	_press(OperatorControls.MECHANIC_STOP, 2)
	await wait_physics_frames(30)
	Config.set_sweep_down_when_off(true)
	await wait_physics_frames(180)
	assert_almost_eq(_down(2), 1.0, 0.01)
	Config.set_sweep_down_when_off(false)
	await wait_physics_frames(120)
	assert_almost_eq(_down(2), 1.0, 0.01, "no motor turns on a machine that is off")


func test_a_machine_stopped_in_a_cycle_goes_on_from_where_it_was() -> void:
	Config.set_sweep_down_when_off(true)
	_press(OperatorControls.SET_PINS, 3)
	await wait_physics_frames(150)
	_press(OperatorControls.STOP_RUN, 3)
	await wait_physics_frames(120)
	assert_false(hall.lane.views[2].code_visuals.guard_parked())
	_press(OperatorControls.STOP_RUN, 3)
	_press(OperatorControls.SET_PINS, 3)
	assert_true(await wait_until(hall.lane.cycles[2].is_ready, 40.0))
	assert_almost_eq(_down(3), 0.0, 0.01)
	assert_eq(lane.displayed_code(3), "")
