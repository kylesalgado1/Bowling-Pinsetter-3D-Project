extends GutTest

const Shaft := preload("res://scripts/mechanics/shaft_drive.gd")

var hall: BowlingCenter
var lanes: LaneController
var _seed: int


func before_each() -> void:
	_seed = Config.rng_seed
	ComponentRegistry.clear()
	hall = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child_autofree(hall)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	lanes = hall.lane.controller
	assert_eq(hall.session.start(Config.MODE_SANDBOX, &"beginner", 173), "")
	lanes.clock_running = false


func after_each() -> void:
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	Config.rng_seed = _seed


func _drop_point(rig: PinsetterView, height: float) -> Vector3:
	# Measure the actual raised linkage and its arc on this lane.
	var board := rig._rig_node(&"sweep.board") as MeshInstance3D
	var clips := rig.driver.clips_of_motion(NexgenCycle.SWEEP, &"lower_guard")
	var section := MachineCodeVisuals._plank_section(board)
	var tip := Vector3.INF
	for tick: int in range(121):
		var at := rig.driver.duration_of(clips) * tick / 120.0
		var pose := rig.driver.rest_transform(board)
		pose.basis = rig.driver.hinge_at(board, clips, at)
		tip = Vector3.INF
		for vertex: Vector3 in section:
			var point := board.get_parent_node_3d().global_transform * pose * vertex
			if point.y < tip.y:
				tip = point
		if tip.y <= height:
			break
	return tip


func test_shaft_converges_at_different_steps_and_stalls_under_excess_torque() -> void:
	var shaft := Shaft.new()
	var travel: Array[float] = []
	for frequency: int in [60, 120, 240, 480]:
		shaft.engage(true, 2.0, 0.25)
		var distance := 0.0
		for tick: int in frequency:
			distance += shaft.travel(1.0 / frequency, 10.0 * Pin.MASS_KG)
		assert_gt(distance, 0.0)
		assert_lt(distance, 1.0)
		assert_gt(shaft.slip, 0.0)
		travel.append(distance)
		shaft.brake()
		assert_eq(shaft.rpm, 0.0)
		assert_eq(shaft.travel(1.0 / frequency, 0.0), 0.0, "a disengaged shaft cannot restart itself")
	assert_almost_eq(travel.min(), travel.max(), 0.000001)
	# Equivalent resisting load on a jammed linkage.
	shaft.engage(false, 2.5, 1.0)
	assert_eq(shaft.travel(0.25, 300.0), 0.0)
	assert_gt(shaft.drag_nm, shaft.torque_nm)
	assert_eq(shaft.rpm, 0.0)
	assert_gt(shaft.travel(0.25, Pin.MASS_KG), 0.0)


func test_actual_ball_below_guard_stops_at_g_and_resumes_same_drop() -> void:
	var rig := lanes.machine_view(3)
	var body := BowlingBall.create(14)
	hall.add_child(body)
	var contact := _drop_point(rig, 0.217)
	body.global_position = Vector3(contact.x, BowlingBall.RADIUS_M + 0.001, contact.z)
	await wait_physics_frames(15)
	var start := body.global_position
	assert_eq(hall.lane.request_set(3), "")
	await wait_physics_frames(96)
	assert_eq(lanes.displayed_code(3), "75", str(start))
	assert_eq(lanes.sensor_reading(NexgenCycle.G, 3), "open")
	assert_null(rig.stuck_object(NexgenCycle.SWEEP), "the real ball is the blocker")
	assert_true(lanes.probability_history().is_empty())
	assert_eq(lanes.machine_state(4), &"running")
	var board := rig._rig_node(&"sweep.board")
	var pose := board.global_transform
	assert_lt(body.global_position.distance_to(start), 0.025)
	assert_eq(hall.controls.operate(ComponentRegistry.mounted_id(OperatorControls.RESET, 3)), "")
	await wait_physics_frames(8)
	assert_eq(lanes.displayed_code(3), "75")
	assert_true(board.global_transform.is_equal_approx(pose))
	body.launch(start + Vector3.BACK * 1.2, Vector3.ZERO, Vector3.ZERO)
	await wait_physics_frames(6)
	assert_false(board.global_transform.is_equal_approx(pose), "gravity follows the retreating ball")
	assert_eq(hall.controls.operate(ComponentRegistry.mounted_id(OperatorControls.SET_PINS, 3)), "")
	await wait_physics_frames(65)
	assert_eq(lanes.displayed_code(3), "")
	assert_eq(lanes.sensor_reading(NexgenCycle.G, 3), "closed")
	assert_true(rig.driver.is_active(NexgenCycle.SWEEP, &"sweep_once"))
	assert_true(lanes.deliveries.is_empty())


func test_delivery_stopping_the_drop_stays_under_the_guard_until_picked_up() -> void:
	var rig := lanes.machine_view(1)
	var contact := _drop_point(rig, BowlingBall.DIAMETER_M)
	var ball := hall.lane.ball
	var feed := hall.lane.ball_return
	feed.take()
	ball.launch(Vector3(contact.x, BowlingBall.RADIUS_M + 0.001, contact.z), Vector3.ZERO, Vector3.ZERO)
	await wait_physics_frames(15)
	var start := ball.global_position
	EventBus.ball_detected.emit()
	await wait_seconds(BallReturn.OUT_OF_PLAY_S + 1.0)
	assert_eq(lanes.displayed_code(), "75")
	assert_same(rig.guard_probe.contact_body, ball)
	assert_null(rig.stuck_object(NexgenCycle.SWEEP))
	assert_false(feed.on_rack)
	assert_lt(ball.global_position.distance_to(start), 0.025)
	assert_string_contains(MechanicHud.JamGuidance.next_action(lanes, 1), "Ball under sweep")
	assert_eq(hall.controls.operate(OperatorControls.RESET), "")
	assert_eq(lanes.displayed_code(), "75")
	var player := PlayerController.find(get_tree())
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	for tap: int in 2:
		Input.action_press(&"crouch")
		await wait_physics_frames(3)
		Input.action_release(&"crouch")
		await wait_physics_frames(7)
	player.global_position = start + Vector3(0, -0.098, 0.73)
	player.velocity = Vector3.ZERO
	await wait_physics_frames(22)
	var offset := ball.global_position - player.eye.global_position
	player.set_look(0.0, atan2(offset.y, -offset.z))
	await wait_physics_frames(8)
	assert_same(InteractionSystem.find(get_tree()).pick_from_camera().get("collider"), ball)
	var hand := HandGrab.find(get_tree())
	var key := InputEventKey.new()
	key.physical_keycode = KEY_E
	for down: bool in [true, false]:
		key.pressed = down
		Input.parse_input_event(key)
		await wait_physics_frames(2)
	await wait_physics_frames(10)
	assert_same(hand.held, ball)
	assert_null(rig.guard_probe.contact_body)
	assert_eq(hall.controls.operate(OperatorControls.SET_PINS), "")
	await wait_physics_frames(60)
	assert_eq(lanes.displayed_code(), "")
	assert_eq(lanes.sensor_reading(NexgenCycle.G), "closed")
	assert_false(feed.on_rack)


func test_set_can_detect_a_ball_left_in_the_path_before_a_cycle() -> void:
	var rig := lanes.machine_view(1)
	var contact := _drop_point(rig, BowlingBall.DIAMETER_M)
	var ball := hall.lane.ball
	var feed := hall.lane.ball_return
	feed.take()
	ball.launch(Vector3(contact.x, BowlingBall.RADIUS_M + 0.001, contact.z), Vector3.ZERO, Vector3.ZERO)
	feed.put_down_by_hand()
	await wait_physics_frames(25)
	assert_eq(hall.controls.operate(OperatorControls.SET_PINS), "")
	await wait_physics_frames(96)
	assert_eq(lanes.displayed_code(), "75")
	assert_same(rig.guard_probe.contact_body, ball)
	assert_false(feed.on_rack)
	assert_true(lanes.deliveries.is_empty())
	var pose := rig.sweep_contact.global_transform
	var save: Dictionary = JSON.parse_string(JSON.stringify(lanes.to_save()))
	assert_true(lanes.load_save(save))
	await wait_physics_frames(8)
	assert_same(rig.guard_probe.contact_body, ball)
	assert_string_contains(MechanicHud.JamGuidance.next_action(lanes, 1), "Ball under sweep")
	assert_lt(rig.sweep_contact.global_basis.y.distance_to(pose.basis.y), 0.04)
	assert_eq(hall.controls.operate(OperatorControls.RESET), "")
	assert_eq(lanes.displayed_code(), "75")
	ball.launch(ball.global_position + Vector3.BACK, Vector3.ZERO, Vector3.ZERO)
	await wait_physics_frames(12)
	assert_null(rig.guard_probe.contact_body)
	assert_eq(hall.controls.operate(OperatorControls.SET_PINS), "")
	await wait_physics_frames(120)
	assert_eq(lanes.displayed_code(), "")


func test_two_lanes_can_be_held_by_individual_loose_pins_without_a_fault_draw() -> void:
	for number: int in [1, 4]:
		var body := Pin.create(0)
		hall.add_child(body)
		var contact := _drop_point(lanes.machine_view(number), 0.121)
		var axis := Basis(Vector3.FORWARD, PI / 2.0)
		body.release_at(Transform3D(axis, Vector3(contact.x - 0.16, 0.062, contact.z)))
	await wait_physics_frames(24)
	for number: int in [1, 4]:
		assert_eq(hall.lane.request_set(number), "")
	await wait_physics_frames(90)
	for number: int in [1, 4]:
		assert_eq(lanes.displayed_code(number), "75")
		assert_true(lanes.machine_view(number).driver.paused)
		assert_false(lanes.machine_view(number).driver.is_active(NexgenCycle.SWEEP, &"sweep_once"))
	assert_eq(lanes.displayed_code(2), "")
	assert_eq(lanes.displayed_code(3), "")
	lanes.machine_view(4).guard_probe.contact_body.queue_free()
	await wait_physics_frames(45)
	assert_eq(lanes.sensor_reading(NexgenCycle.G, 4), "closed")
	assert_eq(lanes.sensor_reading(NexgenCycle.G, 1), "open")
	assert_true(lanes.machine_view(4).driver.paused)
	assert_false(lanes.machine_view(4).driver.is_active(NexgenCycle.SWEEP, &"sweep_once"))


func test_guard_rechecks_physical_space_after_a_saved_stop() -> void:
	var rig := lanes.machine_view(1)
	var body := Pin.create(0)
	hall.add_child(body)
	var contact := _drop_point(rig, 0.121)
	var axis := Basis(Vector3.FORWARD, PI / 2.0)
	body.release_at(Transform3D(axis, Vector3(contact.x - 0.16, 0.062, contact.z)))
	await wait_physics_frames(24)
	assert_eq(hall.lane.request_set(1), "")
	await wait_physics_frames(90)
	assert_eq(lanes.displayed_code(), "75")
	var save: Dictionary = JSON.parse_string(JSON.stringify(lanes.to_save()))
	assert_true(lanes.load_save(save))
	await wait_physics_frames(8)
	assert_true(lanes.machine(1).cycle.guard_resisted)
	assert_eq(hall.controls.operate(OperatorControls.RESET), "")
	await wait_physics_frames(10)
	assert_eq(lanes.displayed_code(), "75", "the same pin is still blocking the arc")
	body.queue_free()
	await wait_physics_frames(45)
	assert_eq(lanes.sensor_reading(NexgenCycle.G), "closed")
	assert_true(rig.driver.paused)
	assert_eq(hall.controls.operate(OperatorControls.SET_PINS), "")
	await wait_physics_frames(90)
	assert_false(lanes.machine(1).cycle.guard_resisted, "a replayed sensor edge cannot hold an empty guard")
	assert_eq(lanes.displayed_code(), "")


func test_lane_wear_slows_only_the_loaded_drive_and_survives_an_input_replay() -> void:
	var profile := FaultProfiles.factory(FaultProfiles.CUSTOM)
	profile["wear_percent"] = {"01": 85.0, "02": 0.0}
	assert_true(FaultProfiles.valid(profile))
	lanes.configure_probabilities(profile, 981)
	for number: int in [1, 2]:
		assert_eq(hall.lane.request_set(number), "")
	await wait_physics_frames(140)
	var left := lanes.machine_view(1).driver
	var right := lanes.machine_view(2).driver
	var slow := left.motion_time(NexgenCycle.SWEEP, &"sweep_once")
	var fresh := right.motion_time(NexgenCycle.SWEEP, &"sweep_once")
	assert_gt(slow, 0.0)
	assert_lt(slow, fresh * 0.95)
	hall.controls.set_stop_run(false)
	await wait_physics_frames(40)
	assert_eq(left.motion_time(NexgenCycle.SWEEP, &"sweep_once"), slow)
	assert_gt(right.motion_time(NexgenCycle.SWEEP, &"sweep_once"), fresh)
	var inputs: Array = JSON.parse_string(JSON.stringify(lanes.pair.input_log))
	var copy := LanePair.replay(lanes.data, lanes.sim.rng_seed, lanes.sim.mode, lanes.sim.initial_state, inputs)
	assert_eq(copy.lane(0).probabilities.snapshot().get("drive_wear", 0.0), 0.85)
	assert_true(lanes.probability_history().is_empty(), "wear does not set a fault code")
	profile.wear_percent["01"] = 101.0
	assert_false(FaultProfiles.valid(profile))


func test_guard_falls_only_as_far_as_the_next_body_without_a_restart() -> void:
	var rig := lanes.machine_view(3)
	var ball := BowlingBall.create(14)
	var pin := Pin.create(0)
	hall.add_child(ball)
	hall.add_child(pin)
	var at_ball := _drop_point(rig, BowlingBall.DIAMETER_M)
	var at_pin := _drop_point(rig, 0.121)
	ball.global_position = Vector3(at_ball.x + 0.27, BowlingBall.RADIUS_M + 0.001, at_ball.z)
	var axis := Basis(Vector3.FORWARD, PI / 2.0)
	pin.release_at(Transform3D(axis, Vector3(at_pin.x - 0.39, 0.062, at_pin.z)))
	await wait_physics_frames(24)
	assert_eq(hall.lane.request_set(3), "")
	await wait_physics_frames(96)
	assert_eq(lanes.displayed_code(3), "75")
	assert_same(rig.guard_probe.contact_body, ball)
	var first := rig.stroke_probe.position(&"lower_guard")
	ball.queue_free()
	await wait_physics_frames(38)
	assert_same(rig.guard_probe.contact_body, pin)
	assert_gt(rig.stroke_probe.position(&"lower_guard"), first)
	assert_eq(lanes.sensor_reading(NexgenCycle.G, 3), "open")
	assert_true(rig.driver.paused)
	pin.queue_free()
	await wait_physics_frames(44)
	assert_eq(lanes.sensor_reading(NexgenCycle.G, 3), "closed")
	assert_eq(lanes.displayed_code(3), "75")
	assert_true(rig.driver.paused)
	assert_false(rig.driver.is_active(NexgenCycle.SWEEP, &"sweep_once"))
