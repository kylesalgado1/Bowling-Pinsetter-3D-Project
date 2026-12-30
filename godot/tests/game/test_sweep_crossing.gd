extends GutTest
## Check the playable hall, including clearance under the catwalk and
## table, with both a fully parked sweep and a pin under its leading edge.

var hall: BowlingCenter
var player: PlayerController
var lane: LaneController
var _mode: StringName


func before_each() -> void:
	ComponentRegistry.clear()
	_mode = Config.game_mode
	Config.set_game_mode(Config.MODE_SANDBOX)
	hall = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child_autofree(hall)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	lane = hall.lane.controller
	lane.clock_running = false
	player = PlayerController.find(get_tree())
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")


func after_each() -> void:
	for key: StringName in [&"cross_sweep", &"jump", &"move_forward", &"move_back", &"crouch"]:
		Input.action_release(key)
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(_mode)


func _crawl_to(start: Vector3) -> void:
	if not player.is_prone():
		for press: int in 2:
			Input.action_press(&"crouch")
			await wait_physics_frames(3)
			Input.action_release(&"crouch")
			await wait_physics_frames(5)
	player.global_position = start
	player.velocity = Vector3.ZERO
	player.set_look(0.0, 0.0)
	await wait_physics_frames(10)
	assert_true(player.is_prone(), player.crawl_refusal)
	assert_true(player.is_on_floor())


func _press(action: StringName = &"cross_sweep") -> void:
	Input.action_press(action)
	await wait_physics_frames(4)
	Input.action_release(action)


func _cross(key: StringName = &"cross_sweep") -> void:
	var start := player.global_position
	var heading := -player.global_basis.z
	assert_string_contains(player.sweep_prompt(), "[J] Cross sweep")
	await _press(key)
	assert_true(player.is_climbing())
	assert_string_contains(player.sweep_prompt(), "Crossing sweep")
	var peak := 0.0
	var max_step := 0.0
	var last := player.global_position
	for frame: int in 150:
		await get_tree().physics_frame
		peak = maxf(peak, player.global_position.y)
		max_step = maxf(max_step, player.global_position.distance_to(last))
		last = player.global_position
	assert_gt(peak, 0.14, "pull over the lip")
	assert_lt(max_step, 0.025, "no teleport")
	assert_gt((player.global_position - start).dot(heading), 0.4)
	assert_false(player.is_climbing())
	assert_true(player.is_prone())
	assert_true(player.is_on_floor())
	assert_almost_eq(player.global_position.y, 0.0, 0.01)
	assert_almost_eq(player.global_position.x, start.x, 0.01)
	assert_eq(player.body_height(), PlayerController.CRAWL_HEIGHT)
	assert_eq(player.sweep_prompt(), "", "now facing away from the sweep")


func test_fully_lowered_sweep_and_normal_movement_after_return() -> void:
	assert_eq(hall.session.sandbox.inject_incident("J2", "wedged_object", 0), "")
	await wait_physics_frames(64)
	await _crawl_to(Vector3(0.0, 0.01, -17.00))
	var hud := UiRoot.find(get_tree()).panel("mechanic_hud") as MechanicHud
	assert_true(hud.sweep_label.visible)
	assert_string_contains(hud.sweep_label.text, "[J] Cross sweep")
	await _cross()
	assert_lt(player.global_position.z, -17.91)
	player.set_look(PI, 0.0)
	await _cross(&"jump")
	var z := player.global_position.z
	Input.action_press(&"move_forward")
	await wait_physics_frames(50)
	assert_gt(player.global_position.z, z + 0.1)
	assert_false(hud.sweep_label.visible)


func _request_75(number: int) -> void:
	lane.machine_input(number, MachineProbabilities.EVENT, {
		"opportunity": "configure", "number": number, "seed": 751, "rates": {"75": 1.0}})
	assert_eq(hall.lane.request_set(number), "")


func test_cross_both_ways_without_disturbing_the_jam_on_all_four_lanes() -> void:
	for number: int in range(1, 5):
		_request_75(number)
	await wait_physics_frames(64)
	for number: int in range(1, 5):
		var view := lane.machine_view(number)
		var jam := view.stuck_object(NexgenCycle.SWEEP)
		var blade := view.sweep_contact.global_transform
		var x := MachinePairAssembly.center(number - 1)
		await _crawl_to(Vector3(x, 0.01, -16.68))
		await _cross()
		assert_lt(player.global_position.z, -17.62)
		player.set_look(PI, 0.0)
		await _cross(&"jump")
		assert_gt(player.global_position.z, -17.2)
		assert_same(jam, view.stuck_object(NexgenCycle.SWEEP))
		assert_eq(lane.displayed_code(number), "75")
		assert_true(blade.is_equal_approx(view.sweep_contact.global_transform))


func test_only_near_a_lowered_stationary_guard_and_facing_it() -> void:
	await wait_physics_frames(20)
	await _press(&"jump")
	assert_gt(player.velocity.y, 0.0, "normal jump away from the machine")
	await wait_physics_frames(92)
	await _crawl_to(Vector3(0.0, 0.01, -17.0))
	assert_eq(player.sweep_prompt(), "", "raised")
	await _press()
	assert_false(player.is_climbing())
	_request_75(1)
	await wait_physics_frames(12)
	assert_string_contains(player.sweep_prompt(), "stop")
	await _press()
	assert_false(player.is_climbing())
	await wait_physics_frames(50)
	for yaw: float in [PI, PI / 2.0]:
		player.set_look(yaw, 0.0)
		assert_eq(player.sweep_prompt(), "")
		await _press()
		assert_false(player.is_climbing())
	await _crawl_to(Vector3(0.0, 0.01, -15.9))
	assert_eq(player.sweep_prompt(), "", "out of reach")
	await _press()
	assert_false(player.is_climbing())


func _blocker() -> StaticBody3D:
	var block := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.3, 0.08, 0.09)
	shape.shape = box
	block.add_child(shape)
	add_child_autofree(block)
	return block


func test_blocked_landing_and_overhead_are_checked_before_and_during_crossing() -> void:
	_request_75(1)
	await wait_physics_frames(64)
	await _crawl_to(Vector3(0.0, 0.01, -16.8))
	var start := player.global_position
	var block := _blocker()
	var over := Vector3(0.0, 0.36, -17.41)
	for position: Vector3 in [Vector3(0.0, 0.20, -17.71), over]:
		block.global_position = position
		await wait_physics_frames(3)
		assert_string_contains(player.sweep_prompt(), "Clear")
		await _press()
		assert_false(player.is_climbing())
		assert_lt(player.global_position.distance_to(start), 0.01)
	block.global_position = Vector3.UP * 3.0
	await wait_physics_frames(3)
	await _press()
	assert_true(player.is_climbing())
	block.global_position = over
	await wait_physics_frames(155)
	assert_false(player.is_climbing())
	assert_gt(player.global_position.z, -17.35)
	assert_true(player.is_on_floor())
	Input.action_press(&"move_back")
	await wait_physics_frames(50)
	assert_eq(player.body_height(), PlayerController.CRAWL_HEIGHT)


func test_guard_restart_during_crossing_cancels_and_restores_gravity() -> void:
	_request_75(1)
	await wait_physics_frames(64)
	await _crawl_to(Vector3(0.24, 0.01, -17.05))
	await _press()
	await wait_physics_frames(62)
	assert_gt(player.global_position.y, 0.18)
	var rig := lane.machine_view(1)
	var clips := rig.driver.clips_of_motion(NexgenCycle.SWEEP, &"lower_guard")
	rig.driver.pose(clips, 0.0)
	await wait_physics_frames(5)
	assert_false(player.is_climbing(), "stop when the blade leaves its checked pose")
	await wait_physics_frames(70)
	assert_true(player.is_on_floor(), "resumed gravity under the raised guard")
	assert_almost_eq(player.global_position.y, rig.deck.deck_y, 0.005)
	assert_eq(player.body_height(), PlayerController.CRAWL_HEIGHT)


func test_ball_present_at_landing_is_never_displaced_by_the_crossing() -> void:
	_request_75(1)
	await wait_physics_frames(64)
	await _crawl_to(Vector3(0.0, 0.01, -16.9))
	hall.lane.ball_return.take()
	var ball := hall.lane.ball
	var at := Vector3(0, BowlingBall.RADIUS_M + 0.0001, -17.7)
	ball.launch(at, Vector3.ZERO, Vector3.ZERO)
	await wait_physics_frames(6)
	assert_string_contains(player.sweep_prompt(), "landing")
	await _press()
	assert_false(player.is_climbing())
	assert_lt(ball.global_position.distance_to(at), 0.02)


func test_can_press_the_button_right_against_the_plank_and_look_around() -> void:
	_request_75(1)
	await wait_physics_frames(64)
	await _crawl_to(Vector3(0.0, 0.01, -17.0))
	Input.action_press(&"move_forward")
	await wait_physics_frames(92)
	assert_true(player.is_on_wall(), "stopped by the sweep")
	await _press()
	Input.action_release(&"move_forward")
	assert_true(player.is_climbing(), "contact leaves a clear lift")
	player.set_look(PI * 0.5, 0.12)
	await wait_physics_frames(145)
	assert_lt(player.global_position.z, -17.62)
	assert_eq(player.body_height(), PlayerController.CRAWL_HEIGHT)
	assert_almost_eq(player.yaw, PI * 0.5, 0.001)
	assert_almost_eq(player.pitch, 0.12, 0.001)
