extends GutTest
## Live bodies on the assembled lane, with the same gravity, collision geometry
## and solver used when playing.

var lane: BowlingLane


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	lane = BowlingLane.new()
	add_child_autofree(lane)
	await wait_physics_frames(3)


func after_each() -> void:
	lane = null
	await wait_physics_frames(1)
	ComponentRegistry.clear()


func test_delivery_lifts_the_same_live_sphere_and_releases_without_a_position_jump(weight: Variant = use_parameters([6, 12, 16])) -> void:
	var ball := lane.ball
	var bowler := lane.bowler
	assert_true(bowler.select_weight(weight))
	var rack := ball.global_position
	var layer := ball.collision_layer
	var mask := ball.collision_mask
	var target := bowler._release_point(bowler._slide_end(0.82))
	var top := rack.y
	var longest := 0.0
	var previous := rack
	var live := true
	var releases: Array[Vector3] = []
	bowler.released.connect(func(body: BowlingBall) -> void: releases.append(body.global_position))
	assert_true(bowler.throw_ball(0.82))
	for tick: int in 220:
		await get_tree().physics_frame
		live = live and not ball.freeze and ball.collision_layer == layer and ball.collision_mask == mask
		top = maxf(top, ball.global_position.y)
		longest = maxf(longest, ball.global_position.distance_to(previous))
		previous = ball.global_position
		if not bowler.delivering:
			break
	assert_true(live, "the delivery must remain collidable from rack to release")
	assert_gt(top, rack.y + BowlingBall.RADIUS_M, "lift clear of both rack rails")
	assert_false(bowler.delivering)
	assert_lt(longest, 0.09, "no jumps from rack to stance or hand to lane")
	assert_eq(releases.size(), 1)
	if not releases.is_empty():
		assert_lt(releases.front().distance_to(target), 0.004)
	assert_same(ball, lane.ball)


func test_physical_properties_survive_a_change_of_weight() -> void:
	var ball := lane.ball
	assert_true(lane.bowler.select_weight(6))
	var light := ball.inertia.x
	assert_gt(light, 0.0, "light ball has a specified core moment")
	assert_true(lane.bowler.select_weight(16))
	assert_gt(ball.inertia.x, light, "heavier ball resists a greater torque")
	assert_true(bool(ball.collision_mask & PhysicsLayers.BALL))
	var pin := Pin.create(100)
	add_child_autofree(pin)
	assert_eq(pin.center_of_mass, Vector3.UP * Pin.COG_HEIGHT_M)
	assert_gt(pin.inertia.x, pin.inertia.y, "more resistance to tipping than spinning")
	assert_gt(pin.inertia.y, 0.0)


func test_pin_collision_follows_the_waist_and_head() -> void:
	var pin := lane.deck.pins[0]
	assert_true(_pin_at(pin, 0.052, 0.114), "solid at the belly")
	assert_false(_pin_at(pin, 0.032, 0.254), "clear beside the narrow waist")
	assert_true(_pin_at(pin, 0.029, 0.343), "solid at the crown")


func _pin_at(pin: Pin, radius: float, height: float) -> bool:
	var point := PhysicsPointQueryParameters3D.new()
	point.position = pin.to_global(Vector3(radius, height, 0.0))
	point.collision_mask = PhysicsLayers.PINS
	for hit: Dictionary in pin.get_world_3d().direct_space_state.intersect_point(point):
		if hit.collider == pin:
			return true
	return false


func test_revs_tilt_and_axis_rotation_describe_the_actual_release() -> void:
	var bowler := lane.bowler
	bowler.set_aim(2.0)
	bowler.set_rev_rate(330.0)
	bowler.set_axis_rotation(-47.0)
	bowler.set_axis_tilt(23.0)
	var axis := bowler.release_spin().normalized()
	assert_almost_eq(axis.y, sin(deg_to_rad(23.0)), 0.001)
	assert_almost_eq(axis.dot(bowler.direction()), sin(deg_to_rad(-47.0)) * cos(deg_to_rad(23.0)), 0.001)
	var velocities: Array[Vector3] = []
	bowler.released.connect(func(ball: BowlingBall) -> void:
		# The server sees the release impulse before the next node sync.
		var state := PhysicsServer3D.body_get_direct_state(ball.get_rid())
		velocities.assign([state.linear_velocity, state.angular_velocity]))
	assert_true(bowler.throw_ball(0.84))
	await wait_physics_frames(120)
	assert_eq(velocities.size(), 2)
	if velocities.size() == 2:
		assert_almost_eq(velocities[0].length(), 8.78, 0.001)
		assert_almost_eq(velocities[1].length(), 330.0 * TAU / 60.0, 0.001)
		assert_true(velocities[1].normalized().is_equal_approx(axis))


func test_oil_varies_by_board_and_pattern_and_only_wears_under_the_real_ball() -> void:
	var ball := lane.ball
	var fresh := ball.mu_at(-4.0)
	assert_gt(ball.mu_at(-4.0, 0.44), fresh)
	assert_gt(ball.mu_at(-17.0), fresh)
	ball.set_oil_pattern(1)
	var short := ball.mu_at(-11.5)
	ball.set_oil_pattern(2)
	assert_gt(short, ball.mu_at(-11.5))
	lane.bowler.preview_path(lane.deck.spots[1].origin.z)
	assert_eq(ball.mu_at(-4.0), fresh)
	assert_true(lane.bowler.throw_ball(0.75))
	await wait_physics_frames(220)
	assert_lt(ball.global_position.z, -4.5)
	assert_gt(ball.mu_at(-4.0), fresh)
	assert_eq(ball.mu_at(-4.0, 0.10), fresh)
	ball.set_oil_pattern(0)
	assert_eq(ball.mu_at(-4.0), fresh)


func test_another_ball_uses_the_same_lane_without_rebuilding_its_surface() -> void:
	var spare := BowlingBall.create(12)
	add_child_autofree(spare)
	lane.ball.set_oil_pattern(2)
	assert_eq(spare.oil_pattern, 2)
	assert_eq(spare.get_collision_exceptions().size(), lane.ball.get_collision_exceptions().size())
	var fresh := lane.ball.mu_at(-4.0)
	spare.launch(Vector3(0.0, BowlingBall.RADIUS_M + 0.002, -2.0), Vector3.FORWARD * 5.0, Vector3.ZERO)
	await wait_physics_frames(90)
	assert_gt(lane.ball.mu_at(-4.0), fresh)
	assert_eq(spare.mu_at(-4.0), lane.ball.mu_at(-4.0))
	assert_true(lane.ball_return.on_rack)


func test_house_balls_cross_each_service_lane_and_wear_only_its_boards(number: Variant = use_parameters([2, 3, 4])) -> void:
	var spare := BowlingBall.create(12)
	add_child_autofree(spare)
	var index := int(number) - 1
	var centre := CenterBuilding.center_for_index(index)
	var track := centre + 0.10
	var fresh := lane.ball.mu_at(-4.0)
	for id: StringName in [&"lane.playing_surface", &"lane.pin_deck"]:
		var surface := ComponentRegistry.node_of(ComponentRegistry.mounted_id(id, int(number)))
		for slab: Node in surface.find_children("*", "StaticBody3D", true, false):
			assert_has(spare.get_collision_exceptions(), slab)
			assert_has(lane.ball.get_collision_exceptions(), slab)
	lane.ball.set_oil_pattern(1)
	assert_lt(spare.mu_at(-11.5, centre), lane.ball.mu_at(-11.5), "F4 only dresses lane 01")
	assert_almost_eq(spare.mu_at(-4.0, track), fresh, 0.00001)
	spare.launch(Vector3(track, BowlingBall.RADIUS_M + 0.002, 0.20), Vector3.FORWARD * 6.0, Vector3.ZERO)
	var peak := 0.0
	for frame: int in 125:
		await get_tree().physics_frame
		peak = maxf(peak, spare.global_position.y)
	assert_lt(peak, BowlingBall.RADIUS_M + 0.01, "smooth foul-line crossing")
	assert_lt(spare.global_position.z, -4.5)
	assert_gt(lane.ball.mu_at(-4.0, track), fresh)
	assert_almost_eq(spare.mu_at(-4.0, centre), fresh, 0.00001)
	for other: int in CenterBuilding.NEIGHBOUR_LANES + 1:
		if other != index:
			assert_almost_eq(lane.ball.mu_at(-4.0, CenterBuilding.center_for_index(other) + 0.10), fresh, 0.00001)
	var worn := spare.mu_at(-4.0, track)
	lane.ball.set_oil_pattern(0)
	assert_eq(lane.ball.mu_at(-4.0, track), worn)
	assert_true(lane.ball_return.on_rack)


func test_free_balls_can_transfer_motion_without_a_delivery() -> void:
	var rolling := BowlingBall.create(14)
	var parked := BowlingBall.create(10)
	add_child_autofree(rolling)
	add_child_autofree(parked)
	parked.launch(Vector3(0.0, BowlingBall.RADIUS_M, -9.0), Vector3.ZERO, Vector3.ZERO)
	rolling.launch(Vector3(0.0, BowlingBall.RADIUS_M, -8.0), Vector3.FORWARD * 3.0,
		Vector3.LEFT * (3.0 / BowlingBall.RADIUS_M))
	await wait_physics_frames(42)
	assert_lt(parked.linear_velocity.z, -1.0)
	assert_gt(rolling.linear_velocity.z, -2.0)
	assert_gt(rolling.global_position.z - parked.global_position.z, BowlingBall.DIAMETER_M - 0.003)
	assert_true(lane.ball_return.on_rack)


func test_skid_hook_and_roll_follow_live_slip_and_match_the_guide() -> void:
	var ball := lane.ball
	var bowler := lane.bowler
	bowler.set_stance(-0.25, Bowler.START_DEFAULT_M)
	bowler.set_axis_rotation(26.0)
	bowler.set_axis_tilt(16.0)
	bowler.set_rev_rate(240.0)
	var guide := bowler.preview_path(-17.7)
	assert_true(bowler.throw_ball(Bowler.PREVIEW_POWER))
	var phases: Array[String] = []
	for frame: int in 650:
		await get_tree().physics_frame
		if ball.global_position.z > -1.0:
			continue
		var phase := ball.motion_phase()
		if not phases.has(phase):
			phases.append(phase)
		if ball.global_position.z <= guide[-1].z:
			break
	gut.p("travel %s end %s guide %s" % [phases, ball.global_position, guide[-1]])
	assert_eq(phases, ["Skid", "Hook", "Roll"])
	assert_almost_eq(ball.global_position.x, guide[-1].x, 0.03)
	assert_lt(ball.linear_velocity.length(), bowler.release_speed(Bowler.PREVIEW_POWER))
	assert_gt(ball.global_position.x, bowler.stance_x + 0.12)


func test_a_slow_rolling_ball_decelerates_to_rest_on_the_boards() -> void:
	var ball := lane.ball
	lane.ball_return.take()
	lane.ball_return.put_down_by_hand()
	ball.launch(Vector3(0.0, BowlingBall.RADIUS_M, -6.0), Vector3.FORWARD * 0.24,
		Vector3.LEFT * (0.24 / BowlingBall.RADIUS_M))
	await wait_physics_frames(100)
	assert_lt(ball.linear_velocity.length(), 0.2)
	assert_gt(ball.linear_velocity.length(), 0.05)
	await wait_physics_frames(260)
	assert_lt(ball.linear_velocity.length(), 0.01)
	assert_lt(ball.angular_velocity.length(), 0.02)
	assert_eq(ball.motion_phase(), "Stopped")
	assert_false(ball.freeze)
	assert_between(ball.global_position.z, -6.4, -6.1)


func test_an_off_centre_hit_transfers_momentum_and_deflects_the_ball() -> void:
	var ball := lane.ball
	var head := lane.deck.pins[0]
	lane.ball_return.take()
	ball.launch(head.global_position + Vector3(0.085, BowlingBall.RADIUS_M + 0.002, 0.65),
		Vector3.FORWARD * 6.0, Vector3.LEFT * (6.0 / BowlingBall.RADIUS_M))
	for frame: int in 30:
		await get_tree().physics_frame
		if head.linear_velocity.length() > 0.2:
			break
	gut.p("impact ball %s pin %s spin %s" % [ball.linear_velocity, head.linear_velocity, head.angular_velocity])
	assert_lt(head.linear_velocity.x, -0.1)
	assert_lt(head.linear_velocity.z, -1.0)
	assert_gt(head.angular_velocity.length(), 0.1)
	assert_gt(ball.linear_velocity.x, 0.1)
	assert_lt(ball.linear_velocity.length(), 5.9)
	# The deck also supplies a friction impulse while the base tips. Most
	# horizontal momentum at impact still goes into the other body.
	var ball_momentum := ball.mass * ball.linear_velocity.x
	assert_almost_eq(-head.mass * head.linear_velocity.x, ball_momentum, ball_momentum * 0.10)


func test_a_heavier_ball_deflects_less_and_pushes_the_pin_harder() -> void:
	# Two separate bodies on parallel tracks. Equal offset, speed and
	# forward roll let the solver respond to the different cores and mass.
	var balls: Array[BowlingBall] = []
	var pins: Array[Pin] = []
	for weight: int in [6, 16]:
		var pin := Pin.create(weight + 100)
		pin.position = Vector3(-0.2 if weight == 6 else 0.2, 0.0, -8.0)
		add_child_autofree(pin)
		pins.append(pin)
		var ball := BowlingBall.create(weight)
		add_child_autofree(ball)
		balls.append(ball)
		ball.launch(pin.global_position + Vector3(0.085, BowlingBall.RADIUS_M + 0.002, 0.65),
			Vector3.FORWARD * 6.0, Vector3.LEFT * (6.0 / BowlingBall.RADIUS_M))
	await wait_physics_frames(16)
	assert_gt(pins[0].linear_velocity.length(), 1.0)
	assert_gt(pins[1].linear_velocity.length(), pins[0].linear_velocity.length())
	assert_gt(balls[1].linear_velocity.x, 0.1)
	assert_gt(balls[0].linear_velocity.x, balls[1].linear_velocity.x)


func test_gutter_ball_stays_in_the_channel_until_the_pit() -> void:
	var ball := lane.ball
	lane.bowler.set_stance(0.45, 4.4)
	lane.bowler.set_aim(4.0)
	assert_true(lane.bowler.throw_ball(0.7))
	var entered := false
	var minimum := INF
	var depth := INF
	var highest := -INF
	for frame: int in 720:
		await get_tree().physics_frame
		if ball.motion_phase() == "Gutter":
			entered = true
		if ball.global_position.z <= lane.ball.pit_edge_z:
			break
		if entered:
			minimum = minf(minimum, ball.global_position.x)
			depth = minf(depth, ball.global_position.y)
			if ball.global_position.z < -16.0:
				highest = maxf(highest, ball.global_position.y)
	assert_true(entered)
	assert_gte(minimum, ball.lane_half_width - 0.005)
	assert_lte(ball.global_position.z, lane.ball.pit_edge_z)
	assert_lt(depth, BowlingBall.RADIUS_M - 0.03)
	assert_lt(highest, BowlingBall.RADIUS_M + 0.025, "no launch off the adapter face")
	assert_eq(lane.deck.standing_mask(), 1023)


func test_ball_picture_follows_the_render_clock_without_moving_the_body() -> void:
	var ball := lane.ball
	assert_true(lane.bowler.throw_ball(0.8))
	await wait_physics_frames(140)
	var poses: Array[Transform3D] = []
	var record := func() -> void: poses.append(ball.global_transform)
	get_tree().physics_frame.connect(record)
	await get_tree().physics_frame
	await get_tree().physics_frame
	await get_tree().process_frame
	get_tree().physics_frame.disconnect(record)
	var body := ball.global_transform
	var velocity := ball.linear_velocity
	var spin := ball.angular_velocity
	var expected := poses[-2].interpolate_with(body, Engine.get_physics_interpolation_fraction())
	ball._process(0.0)
	assert_true(ball._mesh_root.global_transform.is_equal_approx(expected), "position and spin use the two latest ticks")
	# The headless runner usually draws once per tick. Also check two
	# different frames between the very same physics poses.
	for fraction: float in [0.25, 0.75]:
		ball._finish.follow(ball, fraction)
		expected = poses[-2].interpolate_with(body, fraction)
		assert_true(ball._mesh_root.global_transform.is_equal_approx(expected))
		assert_almost_eq(ball._finish._shade.global_position.z, expected.origin.z, 0.00001)
	assert_eq(ball.global_transform, body)
	assert_eq(ball.linear_velocity, velocity)
	assert_eq(ball.angular_velocity, spin)
	var sphere := ball.find_children("*", "CollisionShape3D", false, false).front() as CollisionShape3D
	assert_eq(sphere.global_transform, body)
	lane.ball_return.put_on_rack()
	ball._process(0.0)
	assert_true(ball._mesh_root.global_transform.is_equal_approx(ball.global_transform), "no trail back to the rack")


func test_ball_picture_keeps_the_round_cover_and_holes_after_a_weight_change() -> void:
	for weight: int in BowlingBall.WEIGHTS_LB:
		assert_true(lane.bowler.select_weight(weight))
		var model := lane.ball._mesh_root
		assert_true(model.global_transform.is_equal_approx(lane.ball.global_transform))
		for mesh: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
			assert_gt(mesh.lod_bias, 1.0, "retain ball detail on the Low preset")
