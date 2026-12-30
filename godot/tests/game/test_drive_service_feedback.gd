extends GutTest
## Give the mounted shafts different defects without injecting cases or
## controller readings. Verify through physical contacts and normal keys.
const Condition := preload("res://scripts/mechanics/drive_condition.gd")
var hall: BowlingCenter
var lanes: LaneController
var before: Array


func before_each() -> void:
	before = [Config.game_mode, Config.assistance_level, Config.rng_seed]
	ComponentRegistry.clear()
	hall = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child_autofree(hall)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	assert_eq(hall.session.start(Config.MODE_SANDBOX, &"beginner", 6008, "", false, 1, true), "")
	lanes = hall.lane.controller
	lanes.clock_running = false
	lanes.configure_probabilities(FaultProfiles.factory(FaultProfiles.CUSTOM), 6008)


func after_each() -> void:
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(before[0])
	Config.set_assistance_level(before[1])
	Config.rng_seed = before[2]


func _press(number: int, id: StringName) -> void:
	assert_eq(hall.controls.operate(ComponentRegistry.mounted_id(id, number)), "")


func _apply(motor: Condition, operations: Array) -> void:
	for op: String in operations:
		assert_eq(motor.workshop(op), "", op)


func test_sweep_failures_converge_on_same_sm_fault_and_each_needs_its_own_repair() -> void:
	var problems := [["break_belt"], ["stuck_brake"], ["seized_bearing"], ["break_belt", "stuck_brake"]]
	for number: int in range(1, 5):
		_apply(lanes.machine_view(number).driver.sweep_condition, problems[number - 1])
		assert_eq(lanes.displayed_code(number), "")
		assert_eq(hall.lane.request_set(number), "")
	await wait_physics_frames(175)
	for number: int in range(1, 5):
		assert_eq(lanes.displayed_code(number), "64", "SM still closed on lane %d" % number)
		assert_true(lanes.machine(number).draw_log.is_empty())
	_press(4, OperatorControls.STOP_RUN)
	var motor := lanes.machine_view(4).driver.sweep_condition
	_apply(motor, ["remove_brake", "new_brake", "remove_belt"])
	var save: Dictionary = JSON.parse_string(JSON.stringify(lanes.to_save()))
	assert_true(lanes.load_save(save))
	motor = lanes.machine_view(4).driver.sweep_condition
	assert_true(motor.belt_removed)
	assert_false(motor.brake_stuck)
	_apply(motor, ["new_belt"])
	_press(4, OperatorControls.STOP_RUN)
	_press(4, OperatorControls.RESET)
	assert_eq(lanes.verification_status(4), &"failed", "no tension, still no travel")
	_press(4, OperatorControls.STOP_RUN)
	_apply(motor, ["raise_tension", "raise_tension", "tighten_mount"])
	assert_ne(lanes.verification_status(4), &"passed")
	_press(4, OperatorControls.STOP_RUN)
	_press(4, OperatorControls.RESET)
	assert_eq(lanes.verification_status(4), &"pending", "SM must leave and return")
	assert_true(await wait_until(hall.lane.cycles[3].is_ready, 10.0))
	assert_eq(lanes.verification_status(4), &"passed")
	assert_eq(lanes.displayed_code(4), "")
	assert_eq(lanes.displayed_code(3), "64")


func test_distributor_stops_shovels_and_watchdog_retests_actual_ec_motion() -> void:
	var rig := lanes.machine_view(3)
	_apply(rig.driver.distributor_condition, ["break_belt"])
	rig.elevator.report_drive_state()
	var phase := rig.elevator.advance
	lanes.advance_clock(5.9)
	assert_eq(lanes.displayed_code(3), "")
	assert_eq(rig.elevator.advance, phase)
	assert_gt(rig.driver.distributor_condition.current_a, 0.0)
	lanes.advance_clock(0.2)
	assert_eq(lanes.displayed_code(3), "EJ")
	_press(3, OperatorControls.STOP_RUN)
	_apply(rig.driver.distributor_condition, ["remove_belt", "new_belt", "raise_tension", "raise_tension", "tighten_mount"])
	rig.elevator.report_drive_state()
	assert_ne(lanes.verification_status(3), &"passed")
	_press(3, OperatorControls.STOP_RUN)
	_press(3, OperatorControls.RESET)
	assert_eq(lanes.verification_status(3), &"pending", "wait for a real EC pulse")
	lanes.advance_clock(3.0)
	assert_gt(rig.elevator.advance, phase)
	assert_eq(lanes.verification_status(3), &"passed")
	assert_eq(lanes.displayed_code(3), "")
	assert_eq(lanes.displayed_code(4), "")
