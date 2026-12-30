extends GutTest

const TABLE := NexgenCycle.TABLE
const SWEEP := NexgenCycle.SWEEP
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
	assert_eq(hall.session.start(Config.MODE_SANDBOX, &"beginner", 6008), "")
	TestPhysicsWorld.load_tables(hall.lane)
	lanes = hall.lane.controller
	lanes.clock_running = false
	lanes.configure_probabilities(FaultProfiles.factory(FaultProfiles.CUSTOM), 6008)


func after_each() -> void:
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(before[0])
	Config.set_assistance_level(before[1])
	Config.rng_seed = before[2]


func _command(number: int, component: StringName, action: StringName) -> void:
	var rig := lanes.machine_view(number)
	rig.manual_cycle = true
	assert_true(rig.driver.play(component, action))


func _key(number: int, id: StringName) -> String:
	return hall.controls.operate(ComponentRegistry.mounted_id(id, number))


func test_motor_history_survives_saves_idle_and_power_loss() -> void:
	_command(1, TABLE, &"lower_to_set")
	_command(2, SWEEP, &"sweep_once")
	await wait_physics_frames(60)
	assert_false(lanes.machine_view(2).driver.play(TABLE, &"lower_to_detect"), "cannot overlap the moving sweep")
	var save: Dictionary = JSON.parse_string(JSON.stringify(lanes.to_save()))
	assert_true(save.drives[0].has("conditions"), "A running motor must retain its heat and bearing wear")
	assert_false(save.drives[2].has("conditions"))
	assert_true(lanes.load_save(save))
	var live: Dictionary = lanes.drive_condition(1, TABLE)
	assert_gt(live.heat, 0.0)
	assert_gt(live.wear, 0.0)
	assert_gt(live.current_a, 0.0)
	assert_eq(lanes.drive_condition(1, SWEEP).heat, 0.0)
	assert_eq(lanes.drive_condition(2, TABLE).heat, 0.0)
	assert_gt(lanes.drive_condition(2, SWEEP).heat, 0.0)
	await wait_physics_frames(330)
	var idle: Dictionary = lanes.drive_condition(1, TABLE)
	assert_gt(idle.hours, live.hours)
	assert_eq(idle.current_a, 0.0)
	assert_eq(_key(1, OperatorControls.STOP_RUN), "")
	assert_eq(_key(1, OperatorControls.MAIN_POWER), "")
	await wait_physics_frames(120)
	save = JSON.parse_string(JSON.stringify(lanes.to_save()))
	assert_true(save.drives[0].stroke.is_empty())
	assert_true(lanes.load_save(save))
	var cool: Dictionary = lanes.drive_condition(1, TABLE)
	assert_lt(cool.heat, idle.heat)
	assert_gt(cool.heat, 0.0)
	assert_almost_eq(cool.wear, idle.wear, 1.0e-10)
	save.drives[0].conditions.table.heat = -0.1
	assert_ne(LaneController.check_save_shape(save), "")
	save.drives[0].erase("conditions")
	assert_eq(LaneController.check_save_shape(save), "", "legacy drives still work")


func test_accumulated_bearing_wear_stops_one_lane_and_requires_mechanical_service() -> void:
	var profile := FaultProfiles.factory(FaultProfiles.CUSTOM)
	profile.wear_percent = {"04": 99.9}
	lanes.configure_probabilities(profile, 815)
	assert_eq(lanes.configure_drive_environment(4, SWEEP, 100, 1000), "")
	assert_eq(hall.lane.request_set(4), "")
	await wait_physics_frames(420)
	var health: Dictionary = lanes.drive_condition(4, SWEEP)
	assert_eq(health.wear, 1.0)
	assert_string_contains(health.status, "seized")
	assert_true(lanes.displayed_code(4) in ["64","74"])
	assert_true(lanes.machine(4).draw_log.is_empty())
	assert_true(lanes.machine_view(4).driver.drive_fault.is_empty())
	assert_eq(lanes.displayed_code(3), "")
	assert_ne(lanes.service_drive_condition(4, SWEEP, &"mechanical"), "")
	assert_eq(_key(4, OperatorControls.STOP_RUN), "")
	assert_ne(lanes.service_drive_condition(4, SWEEP, &"electrical"), "")
	assert_eq(_key(4, OperatorControls.STOP_RUN), "")
	assert_eq(_key(4, OperatorControls.RESET), "")
	assert_eq(lanes.verification_status(4), &"failed")
	assert_eq(_key(4, OperatorControls.STOP_RUN), "")
	assert_eq(lanes.service_drive_condition(4, SWEEP, &"mechanical"), "")
	assert_eq(lanes.drive_condition(4, SWEEP).wear, 0.0)
	assert_gt(lanes.drive_condition(4, SWEEP).heat, 0.0)
	assert_eq(_key(4, OperatorControls.STOP_RUN), "")
	assert_eq(_key(4, OperatorControls.SET_PINS), "")
	assert_true(await wait_until(hall.lane.cycles[3].is_ready, 10.0))
	assert_eq(lanes.verification_status(4), &"passed")
	assert_eq(lanes.displayed_code(4), "")
	assert_true(lanes.deliveries.is_empty())


func test_distributor_overheats_under_continuous_duty_and_the_missing_ec_pulse_stops_one_lane() -> void:
	var motor := &"distributor.motor"
	assert_eq(lanes.configure_drive_environment(3, motor, 0, 1), "")
	lanes.advance_clock(70.0)
	assert_eq(lanes.displayed_code(3), "")
	assert_gt(lanes.drive_condition(3, motor).heat, lanes.drive_condition(4, motor).heat)
	assert_true(lanes.machine_view(3).elevator.is_turning())
	for block: int in 90:
		lanes.advance_clock(1.0)
		if not lanes.machine_view(3).elevator.is_turning():
			break
	assert_false(lanes.machine_view(3).elevator.is_turning())
	assert_eq(lanes.displayed_code(3), "", "temperature cannot raise EJ")
	assert_string_contains(lanes.drive_condition(3, motor).status, "Cooling")
	var remaining := 6000 - lanes.machine(3).monitors.elapsed_ms("EJ")
	lanes.advance_clock((remaining - 1) * 0.001)
	assert_eq(lanes.displayed_code(3), "")
	lanes.advance_clock(0.001)
	assert_eq(lanes.displayed_code(3), "EJ")
	assert_eq(lanes.displayed_code(4), "")
	assert_true(lanes.machine(3).draw_log.is_empty())
	var save: Dictionary = JSON.parse_string(JSON.stringify(lanes.to_save()))
	assert_true(lanes.load_save(save))
	assert_string_contains(lanes.drive_condition(3, motor).status, "Cooling")
	assert_eq(lanes.configure_drive_environment(3, motor, 100, 1), "")
	lanes.advance_clock(50.0)
	assert_eq(lanes.displayed_code(3), "EJ", "cooling cannot restart the machine")
	assert_eq(_key(3, OperatorControls.RESET), "")
	lanes.advance_clock(3.0)
	assert_eq(lanes.verification_status(3), &"passed")
	assert_eq(lanes.displayed_code(3), "")
	assert_true(lanes.machine_view(3).elevator.is_turning())


func test_a_bound_reverse_opens_the_even_ccw_fuse_and_the_next_detection_cannot_leave_a() -> void:
	var rig := lanes.machine_view(2)
	var pin := rig.deck.holder_pin(1)
	var normal := pin.mass
	# A holder only keeps an overweight pin while it is level. On a set
	# stroke it turns upright and the pin slides out of the pads
	# (NATIVE_INTAKE.md, "At a holder"), so load the table on a respot.
	_command(2, TABLE, &"respot")
	await wait_physics_frames(226)
	pin.mass = 350.0
	await wait_physics_frames(228)
	assert_eq(lanes.displayed_code(2), "J2")
	var damage := lanes.drive_condition(2, TABLE)
	assert_eq(damage.fuse_ccw, 1.0)
	assert_lt(damage.fuse_cw, 1.0)
	assert_string_contains(damage.status, "F2 open")
	pin.mass = normal
	assert_eq(_key(2, OperatorControls.RESET), "")
	await wait_physics_frames(140)
	assert_eq(lanes.verification_status(2), &"passed", "CW still works")
	assert_true(await wait_until(hall.lane.cycles[1].is_ready, 10.0, "previous cycle returned home"))
	_command(2, TABLE, &"lower_to_detect")
	await wait_physics_frames(90)
	assert_eq(lanes.displayed_code(2), "60", "A did not open")
	assert_true(lanes.machine(2).draw_log.is_empty())
	assert_eq(lanes.drive_condition(2, TABLE).current_a, 0.0)
	var save: Dictionary = JSON.parse_string(JSON.stringify(lanes.to_save()))
	assert_true(lanes.load_save(save))
	assert_eq(_key(2, OperatorControls.RESET), "")
	assert_eq(lanes.verification_status(2), &"failed")
	assert_eq(_key(2, OperatorControls.STOP_RUN), "")
	assert_eq(lanes.service_drive_condition(2, TABLE, &"electrical"), "")
	assert_eq(_key(2, OperatorControls.STOP_RUN), "")
	assert_eq(_key(2, OperatorControls.RESET), "")
	await wait_physics_frames(340)
	assert_eq(lanes.verification_status(2), &"passed")
	assert_eq(lanes.displayed_code(2), "")
	assert_true(lanes.deliveries.is_empty())


func test_legacy_lane_retains_installed_wear_and_settings_cannot_release_a_seizure() -> void:
	var profile := FaultProfiles.factory(FaultProfiles.CUSTOM)
	profile.wear_percent = {"01": 73.0, "02": 100.0}
	lanes.configure_probabilities(profile, 212)
	var save: Dictionary = JSON.parse_string(JSON.stringify(lanes.to_save()))
	save.erase("drives")
	assert_true(lanes.load_save(save))
	for component: StringName in [TABLE, SWEEP]:
		assert_eq(lanes.drive_condition(1, component).wear, 0.73)
		assert_eq(lanes.drive_condition(2, component).wear, 1.0)
	profile.wear_percent = {}
	lanes.configure_probabilities(profile, 212)
	assert_eq(lanes.drive_condition(2, TABLE).wear, 1.0)
	save = JSON.parse_string(JSON.stringify(lanes.to_save()))
	assert_true(lanes.load_save(save))
	assert_eq(lanes.drive_condition(2, TABLE).wear, 1.0)


func test_late_supply_loss_at_a_made_home_switch_finishes_once_then_fails_departure() -> void:
	var driver := lanes.machine_view(1).driver
	var action := &"lower_to_set"
	_command(1, TABLE, action)
	var period := driver.duration_of(driver.clips_of_motion(TABLE, action))
	assert_true(await wait_until(func() -> bool: return driver.motion_time(TABLE, action) > period * 0.97, 4.0))
	driver.speed = 0.1
	assert_true(await wait_until(func() -> bool: return lanes.sensor_reading(NexgenCycle.A) == "closed", 1.0))
	assert_true(driver.is_active(TABLE, action))
	driver.table_condition.contact_wear = 1.0
	driver.speed = 1.0
	await wait_physics_frames(75)
	assert_false(driver.is_active(TABLE, action), "home contact already satisfied the controller")
	assert_eq(lanes.machine(1).cycle.resisted_drive, &"")
	assert_eq(lanes.displayed_code(), "")
	if driver.is_active(TABLE, action):
		return
	_command(1, TABLE, action)
	await wait_physics_frames(75)
	assert_eq(lanes.displayed_code(), "60")
	assert_eq(lanes.drive_condition(1, TABLE).status, "Feed open")


func test_expert_can_service_one_stopped_motor_with_partner_still_running() -> void:
	assert_eq(hall.session.start(Config.MODE_CENTER_OPERATIONS, &"expert", 812), "")
	var profile := FaultProfiles.factory(FaultProfiles.CUSTOM)
	profile.wear_percent = {"03": 100.0}
	lanes.configure_probabilities(profile, 812)
	assert_string_contains(lanes.service_drive_condition(3, SWEEP, &"mechanical"), "STOP")
	assert_eq(_key(3, OperatorControls.STOP_RUN), "")
	assert_eq(lanes.machine_state(4),&"running")
	assert_true(lanes.machine_pair(3).power.contactors_on)
	assert_false(lanes.machine_pair(3).power.locked_out)
	assert_eq(lanes.service_drive_condition(3, SWEEP, &"mechanical"), "")
	assert_eq(lanes.drive_condition(3, SWEEP).wear, 0.0)
	assert_eq(lanes.drive_condition(3, TABLE).wear, 1.0)
	assert_ne(lanes.configure_drive_environment(3, TABLE, 0, 1000), "")


func test_coach_uses_the_motor_readout_when_a_hot_distributor_stops_the_chain() -> void:
	var motor := lanes.machine_view(1).driver.distributor_condition
	motor.load_step(1.5, 1.0, 0.0, 0.0, false)
	lanes.advance_clock(6.1)
	assert_eq(lanes.displayed_code(), "EJ")
	var targets: Array[Dictionary] = []
	var job := preload("res://scripts/ui/repair_coach.gd").current(lanes, 1, targets, null)
	assert_string_contains(job.text, "F9")
	assert_string_contains(job.text, "Distributor")
	assert_string_contains(job.text, "60%")
	assert_eq(job.part, &"")
	var inspector: Variant = UiRoot.find(get_tree()).panel("physics_inspector")
	var key := InputEventAction.new()
	key.action = &"physics_inspector"
	key.pressed = true
	get_viewport().push_input(key)
	await wait_physics_frames(8)
	assert_string_contains(inspector.report.text, "Distributor cooling")
	assert_eq(_key(1, OperatorControls.RESET), "")
	assert_eq(lanes.verification_status(), &"pending", "a hot drive has not produced a new EC pulse")
	lanes.advance_clock(6.1)
	assert_eq(lanes.displayed_code(), "EJ")
