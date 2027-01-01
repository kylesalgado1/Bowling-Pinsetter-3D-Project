extends GutTest

var center: BowlingCenter
var player: PlayerController


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	center = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate() as BowlingCenter
	add_child_autofree(center)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	player = center.services["player"] as PlayerController


func after_each() -> void:
	Input.action_release(&"move_back")
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)


func test_unstuck_exits_the_distributor_with_the_fault_still_present() -> void:
	var lane := center.lane.controller
	lane.clock_running = false
	assert_true(lane.inject_variant("EJ", "pin_at_bottom"))
	lane.advance_clock(6.5)
	var jam := center.lane.view.stuck_object(&"elevator.assembly")
	assert_not_null(jam)
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	player.global_position = Vector3(-0.06, 1.06, -19.12)
	player.set_look(0.3, -1.4)
	var rig := CameraRig.find(get_tree())
	assert_true(rig.focus_on(&"elevator.assembly"))
	assert_eq(player.unstuck(), "")
	assert_false(rig.is_focusing())
	assert_eq(rig.camera.global_transform, player.eye.global_transform)
	assert_eq(player.role, PlayerController.ROLE_MECHANIC)
	assert_false(player.in_pinsetter_envelope())
	assert_eq(player.velocity, Vector3.ZERO)
	await wait_physics_frames(12)
	assert_true(player.is_on_floor())
	assert_eq(lane.displayed_code(), "EJ")
	assert_eq(center.lane.view.stuck_object(&"elevator.assembly"), jam)


func test_each_machine_returns_an_upright_mechanic_free_to_walk() -> void:
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	for index in 4:
		var x := CenterBuilding.center_for_index(index)
		player.global_position = Vector3(x, 2.0, -18.5)
		player._stance.mode = PlayerController.Stance.Mode.PAIRED
		player._stance.entered = true
		player._prone = true
		player._want_crouch = true
		player._set_height(PlayerController.CRAWL_HEIGHT)
		player.velocity = Vector3(2, -2, 3)
		assert_eq(player.unstuck(), "")
		var landed := player.global_position
		assert_eq(player.nearest_machine_number(), index + 1)
		assert_lt(landed.z, -20.0)
		assert_false(player.in_pinsetter_envelope())
		assert_false(player.is_prone())
		assert_false(player.is_sideways())
		assert_false(player.crawl_on_next_tap())
		assert_eq(player.body_height(), PlayerController.CAPSULE_HEIGHT)
		assert_almost_eq(player.eye.position.y, PlayerController.EYE_HEIGHT, 0.001)
		assert_eq(player.velocity, Vector3.ZERO)
		assert_gt(-player.eye.global_basis.z.z, 0.9)
		Input.action_press(&"move_back")
		await wait_physics_frames(36)
		Input.action_release(&"move_back")
		assert_true(player.is_on_floor())
		assert_lt(player.global_position.z, landed.z - 0.25)


func test_blocked_grating_falls_back_to_floor_and_aborts_climb() -> void:
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	var grate := ComponentRegistry.world_aabb(&"lane.mechanic_walkway")
	var wall := StaticBody3D.new()
	var collision := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(1.65, 1.0, 0.5)
	collision.shape = box
	wall.add_child(collision)
	center.add_child(wall)
	wall.global_position = Vector3(0, 0.7, grate.get_center().z)
	await wait_physics_frames(3)
	var start := Vector3(0.0, 1.0, -19.0)
	player.global_position = start
	player._start_climb(PackedVector3Array([start, start + Vector3.UP]), 0.2, true, true)
	player._mantling_deck = true
	assert_eq(player.unstuck(), "")
	assert_false(player.is_climbing())
	assert_eq(player.mantle_progress(), -1.0)
	await wait_physics_frames(40)
	assert_true(player.is_on_floor())
	assert_lt(player.global_position.z, grate.position.z)
	assert_eq(player.body_height(), PlayerController.CAPSULE_HEIGHT)
	# If the entire back of the machine is blocked, use the nearby
	# service aisle rather than moving into a collider or leaving us stuck.
	wall.global_position.z -= 1.5
	box.size.z = 5.0
	player.global_position = start
	await wait_physics_frames(3)
	assert_eq(player.unstuck(), "")
	await wait_physics_frames(12)
	var aisle := CenterBuilding.find(get_tree()).aisle
	assert_between(player.global_position.x, aisle.outer_x, aisle.inner_x)
	assert_true(player.is_on_floor())


func test_escape_carries_the_same_held_pin() -> void:
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	player.global_position = Vector3(0, 2, -18.5)
	var hand := HandGrab.find(get_tree())
	var pin := center.lane.deck.pins.back() as Pin
	hand.take_pin(pin)
	await wait_physics_frames(3)
	assert_eq(player.unstuck(), "")
	await wait_physics_frames(6)
	assert_same(hand.held, pin)
	assert_lt(pin.global_position.distance_to(player.eye.global_position), 0.85)
	assert_true(hand.drop(), hand.last_refusal)


func _drag_mouse(pixels: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.relative = pixels
	motion.screen_relative = pixels
	motion.button_mask = MOUSE_BUTTON_MASK_LEFT
	get_viewport().push_input(motion)


func test_unstuck_interrupts_ball_service_without_carrying_it_away(in_door: Variant = use_parameters([false, true])) -> void:
	assert_eq(center.session.start(Config.MODE_MECHANIC_TRAINING, &"beginner", 47, "BA", true, 2), "")
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	var lane := center.lane.controller
	lane.clock_running = false
	lane.advance_clock(4.0)
	center.controls.set_stop_run(false)
	center.controls.set_partner_stop_run(false)
	var service := lane.accelerator
	var ball := service._pending.front() as BowlingBall
	var hand := HandGrab.find(get_tree())
	var ladder := RearLadder.for_gap(get_tree(), 1)
	ladder._set_pose(RearLadder.State.DETACHED, Transform3D(Basis.IDENTITY, Vector3(-2, -0.43, -23)))
	player.global_position = ladder.foot_approach()
	var door := ComponentRegistry.world_aabb(ComponentRegistry.mounted_id(AcceleratorJam.DOOR, 2))
	assert_eq(service.toggle_door({"position": door.get_center()}), "")
	await wait_physics_frames(36)
	var start := ball.global_position
	assert_eq(hand.grab({"collider": ball}), "")
	assert_eq(hand.drag_lane(), 2)
	var grip := hand.drag_for(ball)
	assert_not_null(grip)
	if grip == null:
		return
	assert_false(ball.freeze)
	assert_ne(ball.collision_layer, 0)
	if in_door:
		_drag_mouse(Vector2.DOWN * 500)
		assert_true(await wait_until(grip.at_door, 2.0, "ball reaches the mini door"))
		# Lane 02 lies in the positive X direction. Pause in the doorway.
		_drag_mouse(Vector2.RIGHT * signf(player.eye.global_basis.x.x) * 80)
		assert_true(await wait_until(func() -> bool: return ball.global_position.x > start.x + 0.1, 1.0))
	else:
		_drag_mouse(Vector2.DOWN * 50)
		assert_true(await wait_until(func() -> bool: return ball.global_position.z < start.z - 0.04, 1.0))
	assert_same(hand.held, ball)
	assert_true(service.lodged(ball))
	var released_at := ball.global_transform
	var velocity := ball.linear_velocity
	var spin := ball.angular_velocity
	assert_eq(player.unstuck(), "")
	assert_eq(ball.global_transform, released_at, "Unstuck releases the grip where the ball is")
	assert_eq(ball.linear_velocity, velocity)
	assert_eq(ball.angular_velocity, spin)
	assert_false(ball.freeze)
	assert_ne(ball.collision_layer, 0)
	await wait_physics_frames(6)
	assert_false(hand.is_holding())
	assert_eq(hand.drag_lane(), 0)
	assert_true(service.lodged(ball))
	assert_eq(service.ball_count(), 1)
	assert_eq(lane.displayed_code(2), "BA")
	assert_eq(center.session.mode, Config.MODE_MECHANIC_TRAINING)
	assert_eq(center.session.scenario_label(), "BA")
	assert_eq(center.session.cause, "ball_lane_02")


func test_bowler_cannot_teleport_and_front_mechanic_stays_in_front() -> void:
	var start := player.global_transform
	assert_ne(player.unstuck(), "")
	assert_eq(player.global_transform, start)
	assert_eq(player.role, PlayerController.ROLE_BOWLER)
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	assert_eq(player.unstuck(), "")
	await wait_physics_frames(15)
	assert_true(player.is_on_floor())
	assert_true(player.in_front_area())
	assert_gt(start.origin.distance_to(player.global_position), 0.3)
