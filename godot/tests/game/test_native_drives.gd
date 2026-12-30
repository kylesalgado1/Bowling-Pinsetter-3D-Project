extends GutTest

const Motor := preload("res://scripts/mechanics/drive_condition.gd")
const Shaft := preload("res://scripts/mechanics/shaft_drive.gd")
const Station := preload("res://scripts/interaction/field_station.gd")
const SWEEP_MOTOR := &"sweep.motor"
var _hall: BowlingCenter
var _lanes: LaneController
var _prior: Array


func before_each() -> void:
	_prior = [Config.game_mode, Config.assistance_level, Config.rng_seed, Engine.time_scale]


func _mount() -> void:
	ComponentRegistry.clear()
	_hall = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child_autofree(_hall)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	assert_eq(_hall.session.start(Config.MODE_SANDBOX, &"beginner", 7427), "")
	_lanes = _hall.lane.controller
	_lanes.configure_probabilities(FaultProfiles.factory(FaultProfiles.CUSTOM), 7427)


func after_each() -> void:
	get_tree().paused = false
	Engine.time_scale = _prior[3]
	if _hall != null:
		UiRoot.find(get_tree()).close_all()
		ComponentRegistry.clear()
		Config.set_game_mode(_prior[0])
		Config.set_assistance_level(_prior[1])
		Config.rng_seed = _prior[2]


func test_motor_model_distinguishes_a_running_rotor_from_a_seized_output() -> void:
	var shaft := Shaft.new()
	var drive := Motor.new(true)
	var native := OS.get_environment("BOWLINGSIM_NATIVE") != "0" and OS.get_environment("BOWLINGSIM_CPP") != "0"
	assert_eq(shaft.native != null, native)
	assert_eq(drive.native != null, native)
	shaft.engage(true, 2.0, 0.0)
	assert_eq(drive.workshop("bind_linkage"), "")
	assert_eq(shaft.travel(0.1, 5.0, true, false, drive), 0.0)
	var stalled := drive.current_a
	assert_gt(stalled, 5.0)
	assert_gt(shaft.reaction_nm, 0.0)
	assert_eq(drive.workshop("break_belt"), "")
	assert_eq(shaft.travel(0.1, 5.0, true, false, drive), 0.0)
	assert_lt(drive.current_a, stalled)
	if native:
		assert_gt(shaft.motor_rpm, 1500.0)
	var saved: Dictionary = JSON.parse_string(JSON.stringify(drive.capture()))
	assert_true(Motor.valid(saved, true))
	drive = Motor.new(true)
	drive.restore(saved)
	assert_true(drive.linkage_bound)
	assert_eq(drive.workshop("free_linkage"), "")
	assert_true(drive.belt_broken)
	for operation: String in ["remove_belt","new_belt","raise_tension","raise_tension","tighten_mount"]:
		assert_eq(drive.workshop(operation), "")
	assert_gt(shaft.travel(0.1, 5.0, true, false, drive), 0.0)


func test_replacement_restores_only_the_winding_and_leaves_an_open_feed() -> void:
	await _mount()
	var hands: InteractionSystem = _hall.services.interaction
	var player: PlayerController = _hall.services.player
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	assert_true(hands.select(SWEEP_MOTOR))
	player.global_position += ComponentRegistry.world_aabb(SWEEP_MOTOR).get_center() - player.eye.global_position + Vector3.BACK * 0.25
	var bench := Station.new(hands, SWEEP_MOTOR)
	assert_eq(bench.apply("open_winding", true), "")
	assert_eq(bench.apply("feed_open", true), "")
	assert_ne(bench.apply("unplug"), "")
	assert_eq(_hall.controls.operate(OperatorControls.STOP_RUN), "")
	assert_eq(bench.apply("unplug"), "")
	assert_eq(bench.apply("remove"), "")
	assert_ne(bench.apply("connect"), "")
	assert_eq(bench.apply("refit"), "")
	bench.meter.sample(_lanes, 1, SWEEP_MOTOR)
	assert_eq(bench.meter.reading(1,4,5), "OL")
	assert_eq(bench.apply("remove"), "")
	assert_eq(bench.apply("replace"), "")
	bench.meter.sample(_lanes, 1, SWEEP_MOTOR)
	assert_eq(bench.meter.reading(1,4,5), "9.20 Ω")
	assert_eq(bench.apply("connect"), "")
	assert_eq(bench.motor.contact_wear, 1.0)
	assert_false(bench.motor.available(false))
	assert_eq(bench.apply("feed"), "")
	assert_true(bench.motor.available(false))


func _press(key: Key) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = key
	event.keycode = key
	event.pressed = true
	get_viewport().push_input(event)
	event = event.duplicate()
	event.pressed = false
	get_viewport().push_input(event)


func _ticks(n: int) -> void:
	for i: int in n:
		await get_tree().physics_frame


func test_f3_step_advances_the_whole_hall_once_and_releases_time_controls() -> void:
	await _mount()
	for n: int in range(1, 5):
		assert_eq(_hall.lane.request_set(n), "")
	await _ticks(8)
	_press(KEY_F3)
	await _ticks(3)
	var inspector: Variant = UiRoot.find(get_tree()).panel("physics_inspector")
	assert_true(inspector.visible)
	_press(KEY_BRACKETLEFT)
	assert_eq(Engine.time_scale, 0.25)
	_press(KEY_BACKSLASH)
	await _ticks(3)
	assert_true(get_tree().paused)
	var start := _lanes.clock_ms() * 1000 + _lanes.pending_clock_us()
	var before: Array[float] = []
	for rig: PinsetterView in _hall.lane.views:
		before.append(rig.driver.motion_time(NexgenCycle.SWEEP, &"lower_guard"))
	await _ticks(4)
	assert_eq(_lanes.clock_ms() * 1000 + _lanes.pending_clock_us(), start)
	_press(KEY_BRACKETRIGHT)
	await _ticks(5)
	assert_true(get_tree().paused)
	assert_almost_eq(_lanes.clock_ms() * 1000 + _lanes.pending_clock_us() - start, 8333, 1)
	for i: int in 4:
		var rig := _lanes.machine_view(i + 1)
		assert_gt(rig.driver.motion_time(NexgenCycle.SWEEP, &"lower_guard"), before[i])
	_press(KEY_F3)
	assert_false(get_tree().paused)
	assert_eq(Engine.time_scale, 1.0)
	assert_false(inspector.visible)


func test_probing_a_reverse_start_uses_only_that_direction_and_leaves_the_fuses_untouched() -> void:
	var drive := Motor.new(false)
	drive.fuse_cw = 1.0
	var probe := Shaft.new()
	probe.engage(false, 2.0, 0.0)
	assert_false(probe.test_start(5.0, drive, false))
	assert_true(probe.test_start(5.0, drive, true))
	assert_eq(drive.fuse_cw, 1.0)
	assert_eq(drive.fuse_ccw, 0.0)
	assert_eq(drive.current_a, 0.0)


func test_shark_spring_releases_with_open_lead_and_requires_power_to_move_right() -> void:
	await _mount()
	var sim := _lanes.machine(2)
	var fin := _lanes.machine_view(2).shark
	var id := &"shark.solenoid"
	_lanes.machine_input(2, &"field_service", {"id":String(id), "action":"damage"})
	fin.on_pin_passed()
	await _ticks(30)
	assert_eq(sim.counted_pins, 1)
	assert_true(sim.shark_right())
	assert_almost_eq(fin.fin_angle_deg(), 0.0, 0.05)
	var meter := preload("res://scripts/interaction/virtual_meter.gd").new()
	meter.sample(_lanes, 2, id)
	assert_eq(meter.fuse, "CPU F5")
	assert_almost_eq(meter.volts, 26.0, 0.01)
	assert_eq(meter.reading(0,4,5), "0.00 V DC")
	var stop := _lanes.machine_view(2).part_id(OperatorControls.STOP_RUN)
	assert_eq(_hall.controls.operate(stop), "")
	for action: String in ["unplug","new_wire","connect"]:
		_lanes.machine_input(2, &"field_service", {"id":String(id), "action":action})
		assert_eq(sim.last_event_error, "")
	assert_eq(_hall.controls.operate(stop), "")
	assert_true(_lanes.request_restart(2))
	await _ticks(30)
	assert_gt(fin.fin_angle_deg(), 18.0)
	_lanes.machine_input(2, &"field_service", {"id":String(id), "action":"short_coil"})
	assert_true(sim.service.fuse_open(id))
	await _ticks(30)
	assert_almost_eq(fin.fin_angle_deg(), 0.0, 0.05)
	assert_eq(sim.counted_pins, 1)
	assert_false(_lanes.machine(1).service.fuse_open(id))
	assert_eq(_hall.controls.operate(stop), "")
	_lanes.machine_input(2, &"field_service", {"id":String(id), "action":"new_fuse"})
	assert_false(sim.service.fuse_open(id))
	assert_eq(_hall.controls.operate(stop), "")
	assert_true(_lanes.request_restart(2))
	assert_true(sim.service.fuse_open(id), "the new fuse sees the same short after restarting")


func test_limiter_keeps_the_table_high_and_holders_latched_through_a_set_command() -> void:
	await _mount()
	var id := &"table.stroke_limiter_solenoid"
	var sim := _lanes.machine(2)
	var view := _lanes.machine_view(2)
	_lanes.machine_input(2, &"field_service", {"id":String(id), "action":"short_coil"})
	assert_false(sim.service.fuse_open(id))
	assert_eq(_hall.lane.request_set(2), "")
	assert_true(await wait_until(func() -> bool: return view.driver.short_stroke(), 10.0))
	await _ticks(12)
	assert_true(sim.service.fuse_open(id))
	assert_true(sim.service.fuse_open(&"table.pinholder_solenoid.07"))
	var limited := 0
	for i: int in 500:
		if not view.driver.short_stroke():
			break
		limited = maxi(limited, view.stroke_probe.position(&"lower_to_set"))
		await get_tree().physics_frame
	assert_gt(limited, 150)
	assert_lt(limited, 930)
	assert_eq(view.deck.loaded_mask(), 1023)
	assert_false(view.deck.is_setting())
	assert_eq(view.deck.standing_mask(), 0)
	assert_true(await wait_until(func() -> bool: return not _hall.lane.cycles[1].running, 6.0))
	var stop := view.part_id(OperatorControls.STOP_RUN)
	assert_eq(_hall.controls.operate(stop), "")
	for action: String in ["unplug","remove","replace","connect","new_fuse"]:
		_lanes.machine_input(2, &"field_service", {"id":String(id), "action":action})
		assert_eq(sim.last_event_error, "")
	assert_eq(_hall.controls.operate(stop), "")
	assert_true(_lanes.request_restart(2))
	assert_eq(_hall.lane.request_set(2), "")
	assert_true(await wait_until(func() -> bool: return view.deck.standing_mask() == 1023, 15.0))
	assert_false(sim.service.fuse_open(id))


func test_photocell_tracks_both_beam_edges_of_a_real_delivery() -> void:
	await _mount()
	var id := &"ball_detector.photocell"
	assert_true(_hall.lane.bowler.throw_ball(0.75))
	var interrupted := false
	for i: int in 750:
		await get_tree().physics_frame
		if _lanes.sensor_reading(id, 1) == "closed":
			interrupted = true
		elif interrupted:
			break
	assert_true(interrupted)
	assert_eq(_lanes.sensor_reading(id, 1), "open")
	var detections := 0
	var edges: Array[bool] = []
	for item: Dictionary in _lanes.machine(1).event_log:
		if item.event == &"ball_detected":
			detections += 1
		if item.event == &"switch_changed" and item.payload.component_id == id:
			edges.append(item.payload.closed)
	assert_eq(edges, [true, false])
	assert_eq(detections, 1)
