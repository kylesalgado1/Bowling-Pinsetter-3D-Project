extends GutTest
## The real delivery, guard and return. No simulated ball_returned or
## motion_blocked events. The solver decides where the ball ends up.

var hall: BowlingCenter
var floor_scene: BowlingLane
var lane: LaneController
var ball: BowlingBall
var feed: BallReturn
var player: PlayerController
var returns := 0
var impacts: Array[Vector3] = []
var _mode: StringName
var _level: StringName
var _seed: int


func before_each() -> void:
	ComponentRegistry.clear()
	_mode = Config.game_mode
	_level = Config.assistance_level
	_seed = Config.rng_seed
	hall = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child_autofree(hall)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	assert_eq(hall.session.start(Config.MODE_SANDBOX, &"beginner", 751), "")
	lane = hall.lane.controller
	lane.clock_running = false
	player = PlayerController.find(get_tree())
	floor_scene = hall.lane
	feed = floor_scene.ball_return
	ball = floor_scene.ball
	impacts.clear()
	returns = 0
	ball.contact_monitor = true
	ball.body_entered.connect(_hit)
	EventBus.ball_returned.connect(_returned)


func after_each() -> void:
	EventBus.ball_returned.disconnect(_returned)
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(_mode)
	Config.set_assistance_level(_level)
	Config.rng_seed = _seed


func _returned(_id: StringName) -> void:
	returns += 1


func _hit(body: Node) -> void:
	if body == floor_scene.view.sweep_contact:
		impacts.append(ball.global_position)


func _roll(velocity: Vector3, spin: float) -> void:
	EventBus.ball_detected.emit()
	await wait_physics_frames(60)
	assert_eq(lane.sensor_reading(NexgenCycle.G), "closed")
	feed.take()
	ball.launch(Vector3(-0.20, BowlingBall.RADIUS_M + 0.0001, -16.85), velocity, Vector3.RIGHT * spin)
	assert_true(await wait_until(func() -> bool: return not impacts.is_empty(), 1.5), "contact with actual guard")


func _still_on_lane() -> void:
	assert_same(floor_scene.ball, ball)
	assert_false(feed.on_rack)
	assert_false(ball.freeze)
	assert_eq(returns, 0, "no phantom ball_returned event")
	assert_false(floor_scene.bowler.can_throw())


func test_slow_ball_can_settle_against_the_already_closed_guard() -> void:
	await _roll(Vector3.FORWARD * 1.5, 14.0)
	await wait_seconds(BallReturn.OUT_OF_PLAY_S + 1.0)
	_still_on_lane()
	assert_lt(ball.linear_velocity.length(), 0.05)
	assert_lt(ball.global_position.distance_to(impacts[0]), 0.05)
	assert_eq(lane.displayed_code(), "", "a contact alone is not a G failure")
	var hud := UiRoot.find(get_tree()).panel("bowling_hud") as BowlingHud
	assert_string_contains(hud.status_text(), "Dead ball")
	assert_true(lane.deliveries.is_empty())


func test_oblique_hit_rebounds_and_survives_rest_and_role_change() -> void:
	await _roll(Vector3(2, 0, -6), 14.0)
	await wait_physics_frames(30)
	assert_gt(ball.linear_velocity.z, 0.0)
	assert_gt(ball.global_position.x, impacts[0].x)
	assert_true(await wait_until(func() -> bool: return ball.linear_velocity.length() < BallReturn.AT_REST_SPEED_M_S, 8.0))
	await wait_seconds(BallReturn.OUT_OF_PLAY_S + 0.5)
	_still_on_lane()
	assert_gt(ball.global_position.z, impacts[0].z + 0.1)
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	feed.put_down_by_hand()
	var at := ball.global_position
	assert_eq(player.set_role(PlayerController.ROLE_BOWLER), "")
	await wait_physics_frames(5)
	assert_lt(ball.global_position.distance_to(at), 0.02)
	_still_on_lane()
	assert_eq(lane.displayed_code(), "")


func test_recovered_ball_stays_off_the_rack_until_the_real_return_collects_it() -> void:
	await _roll(Vector3.FORWARD * 1.5, 14.0)
	await wait_physics_frames(100)
	var at := ball.global_position
	var state: Dictionary = JSON.parse_string(JSON.stringify(lane.to_save()))
	assert_eq(LaneController.check_save_shape(state), "")
	var broken := state.duplicate(true)
	broken.accelerator.floor[0].struck_sweep = "true"
	assert_ne(LaneController.check_save_shape(broken), "")
	assert_true(lane.load_save(state))
	await wait_physics_frames(15)
	_still_on_lane()
	assert_lt(ball.global_position.distance_to(at), 0.02)
	assert_true(ball.struck_sweep)
	var pit := Vector3(0, -0.08, feed.channels[0].head_z - 1.23)
	ball.launch(pit, Vector3.ZERO, Vector3.ZERO)
	feed.put_down_by_hand()
	assert_true(await wait_until(feed.is_travelling, 2.0))
	assert_false(feed.on_rack)
	assert_eq(returns, 0)
	assert_true(await wait_until(func() -> bool: return feed.on_rack, 15.0))
	assert_same(floor_scene.ball, ball)
	assert_false(ball.struck_sweep)
	assert_eq(returns, 1)
	assert_true(lane.deliveries.is_empty())


func test_starting_a_session_during_set_keeps_the_new_rack_on_its_spots() -> void:
	var rig := floor_scene.view
	assert_eq(floor_scene.request_set(1), "")
	var at_pit := func() -> bool:
		return rig.driver.is_active(NexgenCycle.SWEEP, &"sweep_once") \
			and rig.sweep_contact.global_position.z < -19.15
	assert_true(await wait_until(at_pit, 3.0))
	lane.start_lane(751, Config.MODE_SANDBOX)
	await wait_physics_frames(12)
	assert_eq(floor_scene.deck.standing_mask(), 1023)
	assert_eq(floor_scene.views[1].deck.standing_mask(), 1023)


func test_forward_return_stroke_physically_pushes_a_ball_out_toward_the_lane() -> void:
	var rig := floor_scene.view
	assert_eq(floor_scene.request_set(1), "")
	var returning := func() -> bool:
		return rig.driver.is_active(NexgenCycle.SWEEP, &"sweep_once") \
			and rig.sweep_contact.global_position.z < -18.2 and (rig.sweep_contact.collision_layer & PhysicsLayers.TABLE) != 0
	assert_true(await wait_until(returning, 3.0))
	feed.take()
	var start := Vector3(0.0, BowlingBall.RADIUS_M + 0.001, -18.0)
	ball.launch(start, Vector3.ZERO, Vector3.ZERO)
	assert_true(await wait_until(func() -> bool: return not impacts.is_empty(), 2.0))
	await wait_physics_frames(35)
	assert_gt(ball.linear_velocity.z, 0.1, "the moving blade transfers momentum")
	assert_gt(ball.global_position.z, start.z + 0.3, "the blade cannot pass through the ball")
	assert_true(ball.struck_sweep)
	_still_on_lane()
	assert_eq(lane.displayed_code(), "")

