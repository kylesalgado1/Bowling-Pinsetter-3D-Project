extends GutTest
## Regression tests for the free run, pickup, and rack brake.
var lane: BowlingLane


func before_each() -> void:
	ComponentRegistry.clear()
	lane = BowlingLane.new()
	TestPhysicsWorld.mount(self, lane)
	await wait_physics_frames(3)


func after_each() -> void:
	ComponentRegistry.clear()


func _release(channel: PairReturn, weight: int, point: Vector3, speed: float) -> BowlingBall:
	var ball := BowlingBall.create(weight)
	lane.add_child(ball)
	ball.global_position = point
	lane.ball_return.restore_loose(channel.first, ball, {"side": 1, "reached": PairReturn.TRACK_POINT,
		"speed": speed, "outlet": channel.track.seat.z})
	return ball


func test_level_rods_dissipate_roll_and_never_start_a_stationary_load() -> void:
	var channels := lane.ball_return.channels
	var moving := _release(channels[0], 12, channels[0].track.entry + Vector3.BACK * 2.0, 2.5)
	var idle := _release(channels[1], 12, channels[1].track.entry + Vector3.BACK * 2.0, 0.0)
	var start := idle.global_position
	await wait_physics_frames(240)
	assert_between(moving.linear_velocity.z, 2.2, 2.5)
	assert_gt(moving.angular_velocity.x, 15.0)
	assert_lt(idle.global_position.distance_to(start), 0.004)
	assert_false(idle.freeze)


func test_lift_cannot_pull_a_ball_that_has_fallen_clear_of_the_guides() -> void:
	var channel := lane.ball_return.channels[1]
	var at := channel.track.lift[1] + Vector3.RIGHT * 0.35
	var ball := _release(channel, 12, at, 0.0)
	assert_gt(channel.track.lift_speed, 0.0)
	await wait_physics_frames(4)
	assert_false(ball.freeze)
	assert_lt(ball.global_position.y, at.y)
	assert_almost_eq(ball.global_position.z, at.z, 0.0001)
	assert_almost_eq(ball.angular_velocity, Vector3.ZERO, Vector3.ONE * 0.0001)


func test_rubber_brakes_settle_both_weights_and_release_the_actual_spheres() -> void:
	var feed := lane.ball_return
	var balls: Array[BowlingBall] = []
	for i: int in 2:
		var channel := feed.channels[i]
		var body := _release(channel, 6 if i == 0 else 16, channel.track.lift[0] - Vector3.BACK * 0.20, 3.0)
		balls.append(body)
	for tick: int in 360:
		await get_tree().physics_frame
		if not feed.guides(balls[0]) and not feed.guides(balls[1]):
			break
	var positions: Array[Vector3] = []
	for i: int in 2:
		var body := balls[i]
		assert_false(body.freeze)
		assert_false(feed.guides(body))
		assert_lt(body.linear_velocity.length(), 0.05)
		assert_eq(lane.controller.service_for(feed.channels[i].first).pickup_refusal(body), "")
		positions.append(body.global_position)
	await wait_physics_frames(120)
	assert_gt(balls[0].global_position.distance_to(feed.ball.global_position), BowlingBall.DIAMETER_M + 0.01)
	for i: int in 2:
		assert_lt(positions[i].distance_to(balls[i].global_position), 0.01)
		assert_lt(balls[i].linear_velocity.length(), 0.01)
		balls[i].apply_central_impulse(Vector3.FORWARD * balls[i].mass * 0.35)
	await wait_physics_frames(12)
	for i: int in 2:
		assert_lt(balls[i].global_position.z, positions[i].z - 0.01)
