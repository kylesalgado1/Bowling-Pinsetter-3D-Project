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
	_lanes = _hall.lane.controller
	_lanes.clock_running = false
	_lanes.configure_probabilities(FaultProfiles.factory(FaultProfiles.CUSTOM), 781)


func after_each() -> void:
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(_mode)
	Config.set_assistance_level(_level)
	Config.rng_seed = _seed


func _rig(number: int) -> PinsetterView:
	return _lanes.machine_view(number)


func _command(number: int, part: StringName, action: StringName) -> void:
	var rig := _rig(number)
	rig.manual_cycle = true
	assert_true(rig.driver.play(part, action))


func _key(number: int, id: StringName) -> String:
	return _hall.controls.operate(ComponentRegistry.mounted_id(id, number))


func test_physical_cam_moves_while_the_limiter_holds_the_table_and_edges_are_live() -> void:
	_command(1, TABLE, &"lower_to_detect")
	_command(2, TABLE, &"lower_to_set")
	_command(3, SWEEP, &"sweep_once")
	var trace: Array[String] = ["", ""]
	var last: Array[String] = ["", ""]
	var heights: Array[float] = []
	var angles: Array[Quaternion] = []
	var cam := _rig(1)._rig_node(&"switch_cluster.cam")
	for tick: int in 330:
		await get_tree().physics_frame
		for i: int in 2:
			var current := ""
			for id: StringName in [NexgenCycle.A, NexgenCycle.B, NexgenCycle.C, NexgenCycle.D]:
				if _lanes.sensor_reading(id, i + 1) == "closed":
					current += String(id).right(1)
			if current != last[i]:
				last[i] = current
				trace[i] += current
				if i == 0 and current in ["b", "c", "d"]:
					heights.append(_rig(1).table_depth())
					angles.append(cam.quaternion)
					assert_eq(_lanes.sensor_reading(NexgenCycle.OOR), "closed")
		if tick == 90:
			assert_eq(_lanes.sensor_reading(NexgenCycle.SM, 3), "open")
			assert_eq(_lanes.sensor_reading(NexgenCycle.A, 1), "open")
			assert_eq(_lanes.sensor_reading(NexgenCycle.A, 4), "closed")
	assert_eq(trace, ["abcda", "adcba"])
	assert_eq(angles.size(), 3)
	if angles.size() == 3:
		assert_lt(heights.max() - heights.min(), 0.002)
		assert_gt(angles[0].angle_to(angles[1]), 0.2)
	assert_eq(_lanes.sensor_reading(NexgenCycle.SM, 3), "closed")
	for number: int in range(1, 5):
		assert_eq(_lanes.displayed_code(number), "")


func test_two_lockups_and_two_motor_cuts_retain_their_own_command_and_require_real_service() -> void:
	var scenarios := [
		[TABLE, &"jam", 360, "72"], [SWEEP, &"power_loss", 400, "74"],
		[TABLE, &"power_loss", 850, "70"], [SWEEP, &"jam", 670, "74"]]
	for i: int in 4:
		var row: Array = scenarios[i]
		assert_eq(_lanes.configure_drive_fault(i + 1, row[0], row[1], row[2]), "")
		assert_eq(_hall.lane.request_set(i + 1), "")
	await wait_physics_frames(702)
	var positions: Array[float] = []
	for i: int in 4:
		var row: Array = scenarios[i]
		var n := i + 1
		var driver := _rig(n).driver
		assert_eq(_lanes.displayed_code(n), row[3], str(row))
		assert_true(driver.paused)
		assert_true(_lanes.machine(n).draw_log.is_empty())
		assert_eq(_lanes.sensor_reading(NexgenCycle.A if row[0] == TABLE else NexgenCycle.SM, n), "open")
		var position := driver.motion_time(row[0], &"lower_to_set" if row[0] == TABLE else &"sweep_once")
		assert_gt(position, 0.1)
		positions.append(position)
		assert_ne(_lanes.service_drive_fault(n, row[0], row[1]), "", "service needs STOP")
		assert_eq(_key(n, OperatorControls.RESET), "")
		assert_eq(_lanes.displayed_code(n), row[3])
		assert_eq(_lanes.verification_status(n), &"failed")
	var saved: Dictionary = JSON.parse_string(JSON.stringify(_lanes.to_save()))
	assert_eq(LaneController.check_save_shape(saved), "")
	assert_true(_lanes.load_save(saved))
	await wait_physics_frames(3)
	for i: int in 4:
		var n := i + 1
		var row: Array = scenarios[i]
		var action := &"lower_to_set" if row[0] == TABLE else &"sweep_once"
		assert_almost_eq(_rig(n).driver.motion_time(row[0], action), positions[i], 0.00001)
		assert_eq(_lanes.displayed_code(n), row[3])
		assert_eq(_key(n, OperatorControls.STOP_RUN), "")
		assert_ne(_lanes.service_drive_fault(n, row[0], &"jam" if row[1] == &"power_loss" else &"power_loss"), "")
		assert_eq(_lanes.service_drive_fault(n, row[0], row[1]), "")
		assert_eq(_key(n, OperatorControls.STOP_RUN), "")
		assert_true(_rig(n).driver.paused, "service cannot start a motor")
		assert_eq(_key(n, OperatorControls.RESET), "")
		assert_eq(_lanes.verification_status(n), &"pending", "await return contact")
	await wait_physics_frames(520)
	for n: int in range(1, 5):
		assert_eq(_lanes.displayed_code(n), "")
		assert_eq(_lanes.sensor_reading(NexgenCycle.A, n), "closed")
		assert_eq(_lanes.sensor_reading(NexgenCycle.SM, n), "closed")
		assert_eq(_lanes.verification_status(n), &"passed")
		assert_false(_hall.lane.cycles[n - 1].running)
	assert_true(_lanes.deliveries.is_empty())


func test_a_loaded_table_can_stop_midway_without_an_exercise_and_recover_after_unloading() -> void:
	# A holder only keeps an overweight pin while it is level. On a set
	# stroke it turns upright and the pin slides out of the pads
	# (NATIVE_INTAKE.md, "At a holder"), so load the table on a respot.
	TestPhysicsWorld.load_tables(_hall.lane)
	var rig := _rig(2)
	var pin := rig.deck.holder_pin(1)
	var normal := pin.mass
	_command(2, TABLE, &"respot")
	await wait_physics_frames(92)
	pin.mass = 350.0
	await wait_physics_frames(44)
	assert_eq(_lanes.displayed_code(2), "")
	assert_eq(rig.driver.shaft.rpm, 0.0)
	assert_true(rig.driver.shaft.powered)
	await wait_physics_frames(30)
	assert_eq(_lanes.displayed_code(2), "72")
	assert_true(rig.driver.drive_fault.is_empty())
	pin.mass = normal
	assert_eq(_key(2, OperatorControls.RESET), "")
	assert_eq(_lanes.verification_status(2), &"pending")
	await wait_physics_frames(280)
	assert_eq(_lanes.sensor_reading(NexgenCycle.A, 2), "closed")
	assert_eq(_lanes.verification_status(2), &"passed")


func test_lift_jam_reverses_to_c_while_power_loss_at_same_phase_holds() -> void:
	for n: int in [1, 2]:
		assert_eq(_lanes.configure_drive_fault(n, TABLE, &"jam" if n == 1 else &"power_loss", 850), "")
		_command(n, TABLE, &"lower_to_set")
	var cycle := _lanes.machine(1).cycle
	var a := _rig(1).driver
	var b := _rig(2).driver
	assert_true(await wait_until(cycle.reversing, 3.5, "chain has pulled the TS2 lever"))
	assert_eq(_lanes.displayed_code(), "")
	assert_eq(_lanes.sensor_reading(NexgenCycle.TS2), "closed")
	var initial := a.motion_time(TABLE, &"lower_to_set")
	await wait_physics_frames(23)
	assert_lt(a.motion_time(TABLE, &"lower_to_set"), initial)
	assert_almost_eq(b.motion_time(TABLE, &"lower_to_set"), initial, 0.01)
	assert_eq(_lanes.sensor_reading(NexgenCycle.TS2), "open")
	assert_eq(_lanes.displayed_code(), "")
	var saved: Dictionary = JSON.parse_string(JSON.stringify(_lanes.to_save()))
	assert_true(_lanes.load_save(saved))
	cycle = _lanes.machine(1).cycle
	assert_true(cycle.reversing())
	assert_true(await wait_until(func() -> bool: return a.paused, 1.5, "C has stopped the reverse"))
	assert_eq(_lanes.displayed_code(), "J2")
	assert_lt(cycle.reverse_ms, 1500)
	assert_eq(_lanes.sensor_reading(NexgenCycle.C), "closed")
	assert_eq(_lanes.displayed_code(2), "70")
	assert_eq(_lanes.sensor_reading(NexgenCycle.C, 2), "open")
	var timing := InputEventKey.new()
	timing.keycode = KEY_F3
	timing.physical_keycode = KEY_F3
	timing.shift_pressed = true
	timing.pressed = true
	get_viewport().push_input(timing)
	await wait_process_frames(4)
	var panel: Variant = UiRoot.find(get_tree()).panel("physics_inspector")
	assert_true(panel.trace.is_visible_in_tree())
	assert_string_contains(panel.report.text, "C reached")
	assert_string_contains(panel.report.text, "Stopped at")
	get_viewport().push_input(timing.duplicate())
	await wait_process_frames(15)
	assert_false(panel.trace.visible)
	assert_string_contains(panel.report.text, "B 0    C 1    D 0")
	assert_eq(_key(1, OperatorControls.RESET), "")
	assert_eq(_lanes.verification_status(), &"failed")
	assert_true(a.paused)
	assert_eq(_key(1, OperatorControls.STOP_RUN), "")
	assert_eq(_lanes.service_drive_fault(1, TABLE, &"jam"), "")
	assert_eq(_key(1, OperatorControls.STOP_RUN), "")
	assert_eq(_key(1, OperatorControls.RESET), "")
	assert_eq(_lanes.verification_status(), &"pending")
	await wait_physics_frames(185)
	assert_eq(_lanes.sensor_reading(NexgenCycle.A), "closed")
	assert_eq(_lanes.displayed_code(), "")
	assert_eq(_lanes.verification_status(), &"passed")
	assert_true(b.paused)


func test_ts1_pulse_is_remembered_and_reverse_waits_at_most_1500_ms_without_c() -> void:
	_command(3, TABLE, &"lower_to_set")
	await wait_physics_frames(226)
	var cycle := _lanes.machine(3).cycle
	_lanes.machine_input(3, &"switch_changed", {"component_id": NexgenCycle.C, "closed": false})
	_lanes.machine_input(3, &"switch_changed", {"component_id": NexgenCycle.TS1, "closed": true})
	assert_true(cycle.reversing())
	_lanes.machine_input(3, &"switch_changed", {"component_id": NexgenCycle.TS1, "closed": false})
	await wait_physics_frames(150)
	assert_eq(_lanes.displayed_code(3), "")
	assert_true(cycle.reversing())
	await wait_physics_frames(32)
	assert_eq(_lanes.displayed_code(3), "J1")
	assert_eq(cycle.reverse_ms, 1500)
	assert_eq(_lanes.sensor_reading(NexgenCycle.C, 3), "open")
	assert_true(_rig(3).driver.paused)


func test_fast_drive_preserves_narrow_windows_and_stops_before_a_broken_contact_passes() -> void:
	var driver := _rig(3).driver
	driver.speed = 65.0
	_lanes.machine_input(3, &"switch_changed", {"component_id": NexgenCycle.D, "closed": false})
	_command(3, TABLE, &"lower_to_set")
	await wait_physics_frames(5)
	var cycle := _lanes.machine(3).cycle
	assert_true(driver.paused)
	assert_eq(_lanes.displayed_code(3), "73")
	assert_between(cycle.live_phase, 230, 269)
	assert_true(driver.is_active(TABLE, &"lower_to_set"))
	assert_eq(_lanes.sensor_reading(NexgenCycle.A, 3), "open")
	assert_true(_lanes.machine(3).draw_log.is_empty())


func test_holder_fingers_and_tongs_are_sampled_on_the_real_detection_pass() -> void:
	var rig := _rig(1)
	var sim := _lanes.machine(1)
	_lanes.clock_running = true
	var cycle := _hall.lane.cycles[0]
	rig.manual_cycle = true
	cycle.run_cycle(1023, true, true)
	assert_true(await wait_until(func() -> bool: return _lanes.sensor_reading(NexgenCycle.B) == "closed", 3.0, "read holders at B"))
	assert_eq(rig.stroke_probe.detector_mask(), 1023)
	assert_eq(sim.cycle.detected_pins, 1023)
	# Service 4-11 steps 6–8. Read the pins at B before starting the grip.
	assert_true(rig.stroke_probe.tongs_open())
	assert_eq(_lanes.sensor_reading(NexgenCycle.ST), "closed")
	assert_true(await wait_until(func() -> bool: return _lanes.sensor_reading(NexgenCycle.D) == "closed", 1.0, "end of grip"))
	assert_false(rig.stroke_probe.tongs_open())
	assert_eq(_lanes.sensor_reading(NexgenCycle.ST), "open")
	assert_true(await wait_until(func() -> bool: return sim.cycle.live_action == &"respot" and _lanes.sensor_reading(NexgenCycle.D) == "closed", 8.0, "begin release"))
	assert_false(rig.stroke_probe.tongs_open())
	assert_true(await wait_until(func() -> bool: return _lanes.sensor_reading(NexgenCycle.B) == "closed", 2.0, "end of release"))
	assert_true(rig.stroke_probe.tongs_open())
	assert_eq(_lanes.sensor_reading(NexgenCycle.ST), "closed")
	assert_true(await wait_until(cycle.is_ready, 12.0))
	assert_true(rig.stroke_probe.tongs_open())
	assert_eq(_lanes.sensor_reading(NexgenCycle.ST), "closed")
	assert_eq(_lanes.displayed_code(), "")
	assert_gt(sim.contact_history.size(), 16)
	var previous := -1
	for entry: Dictionary in sim.contact_history:
		assert_gte(entry.ms, previous)
		previous = entry.ms
	var json: Dictionary = JSON.parse_string(JSON.stringify(_lanes.to_save()))
	assert_true(_lanes.load_save(json))
	assert_eq(_lanes.machine(1).contact_history, sim.contact_history)


func test_a_reverse_that_cannot_move_keeps_the_tower_loaded_through_timeout() -> void:
	# The holders stay level on a respot and keep the overweight pin.
	TestPhysicsWorld.load_tables(_hall.lane)
	var rig := _rig(2)
	var pin := rig.deck.holder_pin(1)
	var normal := pin.mass
	_command(2, TABLE, &"respot")
	await wait_physics_frames(226)
	pin.mass = 350.0
	var cycle := _lanes.machine(2).cycle
	assert_true(await wait_until(cycle.reversing, 0.5, "TS2 on loaded lift"))
	var bound := rig.driver.motion_time(TABLE, &"respot")
	await wait_physics_frames(190)
	assert_eq(rig.driver.motion_time(TABLE, &"respot"), bound)
	assert_eq(cycle.reverse_ms, 1500)
	assert_eq(_lanes.displayed_code(2), "J2")
	assert_eq(_lanes.sensor_reading(NexgenCycle.TS2, 2), "closed")
	assert_true(rig.ts2_swung)
	assert_eq(_key(2, OperatorControls.RESET), "")
	assert_eq(_lanes.verification_status(2), &"failed")
	pin.mass = normal
	assert_eq(_key(2, OperatorControls.RESET), "")
	await wait_physics_frames(130)
	assert_false(rig.ts2_swung)
	assert_eq(_lanes.sensor_reading(NexgenCycle.TS2, 2), "open")
	assert_eq(_lanes.verification_status(2), &"passed")


func test_power_cut_in_the_c_window_stops_the_grip_and_preserves_tong_position() -> void:
	var rig := _rig(1)
	assert_eq(_lanes.configure_drive_fault(1, TABLE, &"power_loss", 490), "")
	rig.manual_cycle = true
	_hall.lane.cycles[0].run_cycle(1023, true, true)
	assert_true(await wait_until(func() -> bool: return rig.driver.paused, 5.0, "the cam failed to leave C"))
	assert_eq(_lanes.displayed_code(), "62")
	assert_eq(_lanes.sensor_reading(NexgenCycle.C), "closed")
	assert_eq(_lanes.sensor_reading(NexgenCycle.ST), "open")
	assert_false(rig.deck.has_gripped())
	var tong := rig._rig_node(&"table.spotting_tong.01")
	var stopped := tong.quaternion
	await wait_physics_frames(55)
	assert_eq(tong.quaternion, stopped)
	var saved: Dictionary = JSON.parse_string(JSON.stringify(_lanes.to_save()))
	assert_eq(LaneController.check_save_shape(saved), "")
	var corrupt := saved.duplicate(true)
	var timing: Dictionary = corrupt.drives[0].stroke.timing
	assert_eq(timing.size(), 10)
	timing.values()[0].span = 0.0
	assert_eq(LaneController.check_save_shape(corrupt), "invalid drive checkpoint")
	assert_true(_lanes.load_save(saved))
	await wait_physics_frames(4)
	assert_lt(tong.quaternion.angle_to(stopped), 0.001)
	assert_eq(_lanes.displayed_code(), "62")
