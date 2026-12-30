extends GutTest
## Check physical invariants separately from scoring and the controller.


func after_each() -> void:
	await wait_physics_frames(1)
	ComponentRegistry.clear()


func _native_off() -> bool:
	return OS.get_environment("BOWLINGSIM_CPP") == "0" or OS.get_environment("BOWLINGSIM_NATIVE") == "0"


func test_ball_contact_dissipates_energy_without_reversing_slip() -> void:
	var native := GsPhysics.create(&"GsBall")
	if _native_off():
		assert_null(native)
		return
	assert_not_null(native, "the compiled extension must load in the normal build")
	if native == null:
		return
	var bodies := GsPhysics.create(&"GsBodies")
	for pounds: int in BowlingBall.WEIGHTS_LB:
		for cover: int in BowlingBall.COVERS.size():
			var mass := float(BowlingBall.MASS_BY_WEIGHT[pounds])
			var radius := BowlingBall.RADIUS_M
			var mean := float(bodies.ball_moment(pounds, mass, radius))
			native.setup(mass, radius, mean, BowlingBall.CORE_DIFFERENTIAL_M[cover], 1.0, 1.0)
			var moment: Vector3 = native.core_moment()
			assert_almost_eq((moment.x + moment.y + moment.z) / 3.0, mean, mean * 1.0e-5)
			var side := sqrt(moment.x / mass) / 0.0254
			var pin := sqrt(moment.y / mass) / 0.0254
			assert_almost_eq(side - pin, BowlingBall.CORE_DIFFERENTIAL_M[cover] / 0.0254, 0.0005)
			assert_lt(side - pin, 0.060, "the largest differential USBC allows")
			var basis := Basis.from_euler(Vector3(0.4, 1.1, -0.7))
			var tensor := basis * Basis.from_scale(moment) * basis.transposed()
			var velocity := Vector3(0.23, 0.0, -7.5)
			var spin: Vector3 = bodies.release_spin(Vector3.FORWARD, 420.0, deg_to_rad(32.0), deg_to_rad(12.0))
			for dt: float in [1.0 / 120.0, 3.0]:
				var impulse: Vector3 = native.lane_impulse(basis, velocity, spin, 0.20, dt)
				var arm := BowlingBall.CONTACT_OFFSET
				var after := velocity + impulse / mass
				var after_spin := spin + tensor.inverse() * arm.cross(impulse)
				var slip := velocity + spin.cross(arm)
				var residual := after + after_spin.cross(arm)
				residual.y = 0.0
				var energy := mass * velocity.length_squared() + spin.dot(tensor * spin)
				assert_lt(mass * after.length_squared() + after_spin.dot(tensor * after_spin), energy)
				assert_gte(slip.dot(residual), -0.0001)
				assert_almost_eq(impulse.y, 0.0, 0.00001)
				if dt > 1.0:
					assert_lt(residual.length(), 0.0001, "the static limit caps the impulse at pure roll")
			assert_eq(native.rolling_scale(Vector3.ZERO, Vector3.ZERO, 0.1, 0.01), 0.0)


## Throws from the bowler's hand, not from a script: the approach has to turn the ball to its grip.
func test_weight_block_moves_the_track_and_the_ball_brings_oil_to_the_dry_boards() -> void:
	if _native_off():
		pass_test("the script fallback has a uniform core and keeps no oil")
		return
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	var lane := BowlingLane.new()
	add_child_autofree(lane)
	await wait_physics_frames(3)
	var ball := lane.ball
	var bowler := lane.bowler
	bowler.set_rev_rate(330)
	bowler.set_axis_rotation(-30)
	bowler.set_stance(0.40, Bowler.START_DEFAULT_M)
	ball.set_cover(2)
	assert_eq(_wet(ball), 0)
	var guide := bowler.preview_path(-17.7)
	assert_eq(_wet(ball), 0, "a guide leaves the ball clean")
	assert_true(bowler.throw_ball(Bowler.PREVIEW_POWER))
	assert_true(await wait_until(func() -> bool: return not bowler.delivering, 6.0))
	var grip: Basis = ball.grip(bowler.release_spin(), bowler.direction())
	await get_tree().physics_frame
	assert_lt((grip.inverse() * ball.global_basis).get_rotation_quaternion().get_angle(), 0.6, "released from the grip")
	var first := ball.global_basis.inverse() * ball.angular_velocity.normalized()
	var flare := 0.0
	for frame: int in 420:
		await get_tree().physics_frame
		if ball.global_position.z <= -17.7:
			break
		var axis := ball.global_basis.inverse() * ball.angular_velocity.normalized()
		flare = maxf(flare, first.angle_to(axis) * BowlingBall.RADIUS_M)
	assert_between(flare, 0.03, 0.17, "the track of a hook ball moves by some centimetres")
	gut.p("flare %.3f m, x %.3f m, guide %.3f m" % [flare, ball.global_position.x, guide[-1].x])
	assert_almost_eq(ball.global_position.x, guide[-1].x, 0.05)
	assert_gt(_wet(ball), 300)
	var surface := ball.save_surface()
	assert_true(BowlingBall.valid_surface(JSON.parse_string(JSON.stringify(surface))))
	var gone := 0.0
	var brought := 0.0
	var tracks: Array = surface.lanes[0].tracks
	for i: int in range(0, tracks.size(), 2):
		if tracks[i + 1] > 0.0:
			gone += tracks[i + 1]
		else:
			assert_gt(int(tracks[i]) / BowlingBall.BOARDS, 24, "oil only arrives past the pattern")
			brought -= tracks[i + 1]
	assert_gt(gone, 0.05)
	assert_gt(brought, 0.0005)
	assert_lt(brought, gone)
	ball.wipe()
	assert_eq(_wet(ball), 0)


func _wet(ball: BowlingBall) -> int:
	var image: PackedByteArray = ball._core.skin_image()
	return image.size() - image.count(0)


func test_same_mass_and_release_with_different_covers_change_real_traction_and_preview() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	var lane := BowlingLane.new()
	add_child_autofree(lane)
	await wait_physics_frames(3)
	var ball := lane.ball
	var bowler := lane.bowler
	bowler.set_rev_rate(300)
	bowler.set_axis_rotation(25)
	bowler.set_stance(-0.25, Bowler.START_DEFAULT_M)
	var guides: Array[float] = []
	var live: Array[float] = []
	for cover: int in [1, 2]:
		ball.set_cover(cover)
		ball.set_oil_pattern(0)
		var fresh := ball.mu_at(-3.5)
		var guide := bowler.preview_path(-14.0)
		guides.append(guide[-1].x)
		assert_eq(ball.mu_at(-3.5), fresh)
		if cover == 1:
			lane.ball_return.take()
		# Rerun from the same bowler release, independent of the approach.
		var start := bowler._release_point(bowler._slide_end(Bowler.PREVIEW_POWER))
		ball.launch(start, bowler.direction() * bowler.release_speed(Bowler.PREVIEW_POWER), bowler.release_spin())
		for frame: int in 360:
			await get_tree().physics_frame
			if ball.global_position.z <= -14.0:
				break
		live.append(ball.global_position.x)
		assert_almost_eq(live[-1], guides[-1], 0.03)
	assert_gt(guides[1] - guides[0], 0.05)
	assert_gt(live[1] - live[0], 0.05)


func test_live_oil_tracks_are_shared_and_survive_validated_json() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	var lane := BowlingLane.new()
	add_child_autofree(lane)
	await wait_physics_frames(3)
	var primary := lane.ball
	primary.set_weight(10)
	primary.set_cover(2)
	primary.set_oil_pattern(1)
	var spare := BowlingBall.create(16)
	add_child_autofree(spare)
	var centre := CenterBuilding.center_for_index(3)
	var fresh := primary.mu_at(-4.0, centre)
	spare.launch(Vector3(centre, BowlingBall.RADIUS_M, -2.0), Vector3.FORWARD * 5.0, Vector3.ZERO)
	await wait_physics_frames(85)
	var worn := primary.mu_at(-4.0, centre)
	assert_gt(worn, fresh)
	var snapshot: Dictionary = JSON.parse_string(JSON.stringify(lane.controller.to_save()))
	var save: Dictionary = snapshot.surface
	assert_true(BowlingBall.valid_surface(save))
	primary.set_weight(14)
	primary.set_cover(0)
	primary.set_oil_pattern(2)
	assert_true(lane.controller.load_save(snapshot))
	assert_eq(primary.weight_lb, 10)
	assert_eq(primary.cover, 2)
	assert_eq(primary.oil_pattern, 1)
	assert_almost_eq(primary.mu_at(-4.0, centre), worn, 0.00001)
	var restored := BowlingBall.create(6)
	autofree(restored)
	restored.restore_surface(save)
	assert_eq(restored.weight_lb, 10)
	assert_eq(restored.cover, 2)
	assert_eq(restored.oil_pattern, 1)
	assert_almost_eq(restored.mu_at(-4.0, centre), worn, 0.00001)
	assert_almost_eq(restored.mu_at(-4.0), fresh, 0.00001)
	assert_true(BowlingBall.valid_surface({}))
	save.lanes[3].tracks = [0, 0.4, 0, 0.3]
	assert_false(BowlingBall.valid_surface(save))
	assert_ne(LaneController.check_save_shape(snapshot), "")
	save.lanes[3].tracks = [1248, 0.5]
	assert_false(BowlingBall.valid_surface(save))
	save.lanes[3].tracks = [4, NAN]
	assert_false(BowlingBall.valid_surface(save))
	save.lanes[3].tracks = []
	save.cover = 0.5
	assert_false(BowlingBall.valid_surface(save))
	restored.restore_surface(save)
	assert_eq(restored.cover, 2, "corrupt data must not change the ball")


func test_f4_cover_change_only_takes_effect_on_apply() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	var hall: BowlingCenter = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child_autofree(hall)
	await wait_physics_frames(3)
	var ui := UiRoot.find(get_tree())
	ui.close_all()
	var panel: Variant = ui.panel("shot_setup")
	panel.open()
	panel.cover.select(1)
	panel.close()
	assert_eq(hall.lane.ball.cover, 0)
	panel.open()
	assert_eq(panel.cover.selected, 0)
	panel.cover.select(2)
	panel.apply_button.pressed.emit()
	assert_eq(hall.lane.ball.cover, 2)
	assert_almost_eq(hall.lane.ball.physics_material_override.friction, 0.25, 0.00001)
	assert_false(ui.has_modal())


func test_a_hard_transverse_strike_can_release_a_pin(kind: Variant = use_parameters([Pin.State.HOLDER, Pin.State.GRIPPED])) -> void:
	var node := Node3D.new()
	node.position = Vector3.UP * 2.0
	add_child_autofree(node)
	var captive := Pin.create(1)
	add_child_autofree(captive)
	captive.release_at(node.global_transform)
	captive.spot = 7
	captive.carry(node, Transform3D.IDENTITY, kind)
	assert_false(captive.freeze)
	assert_true(captive._support._joint.is_valid())
	var incoming := Pin.create(2)
	add_child_autofree(incoming)
	incoming.hold()
	var height := 2.21 if kind == Pin.State.HOLDER else 2.0
	incoming.release_at(Transform3D(Basis.IDENTITY, Vector3(-0.30, height, 0.0)))
	incoming.linear_velocity = Vector3.RIGHT * 9.0
	for tick: int in 50:
		await get_tree().physics_frame
		captive.follow_carrier()
	assert_false(captive.freeze, "the actual rigid body should be loose")
	assert_eq(captive.state, Pin.State.DECK)
	assert_eq(captive.spot, 0)
	assert_true(captive.shark_return)
	assert_lt(captive.global_position.y, node.global_position.y - 0.2)
	assert_null(captive.carrier_node)


func test_free_ball_collision_conserves_pair_momentum_and_dissipates_energy() -> void:
	# No floor, air drag, gravity, launch assist, or guided path here.
	# Jolt alone must resolve one oblique contact between unequal masses.
	var heavy := BowlingBall.create(16)
	var light := BowlingBall.create(6)
	for body: BowlingBall in [heavy, light]:
		body.gravity_scale = 0.0
		body.linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
		body.angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
		add_child_autofree(body)
	heavy.launch(Vector3(-0.07, 2.0, 0.55), Vector3.FORWARD * 6.0, Vector3.ZERO)
	light.launch(Vector3(0.0, 2.0, 0.0), Vector3.ZERO, Vector3.ZERO)
	var momentum := heavy.linear_velocity * heavy.mass
	var energy := heavy.mass * heavy.linear_velocity.length_squared()
	await wait_physics_frames(20)
	assert_gt(light.linear_velocity.length(), 1.0)
	assert_gt(heavy.angular_velocity.length(), 0.01)
	var after := heavy.linear_velocity * heavy.mass + light.linear_velocity * light.mass
	assert_lt((after - momentum).length(), 0.0002)
	var total := 0.0
	for body: BowlingBall in [heavy, light]:
		total += body.mass * body.linear_velocity.length_squared()
		total += body.inertia.x * body.angular_velocity.length_squared()
	assert_lt(total, energy)
	assert_gt(heavy.global_position.distance_to(light.global_position), BowlingBall.DIAMETER_M - 0.002)


## A uniform core must not pull a straight ball to either side. The small drift
## of the real one comes from the weight block beside the axis, and from nothing else.
func test_only_the_weight_block_moves_a_ball_without_side_spin() -> void:
	if not GsPhysics.create(&"GsBall"):
		pass_test("the weight block needs C++")
		return
	ComponentRegistry.clear()
	var hall := BowlingLane.new()
	TestPhysicsWorld.mount(self, hall)
	await wait_physics_frames(3)
	var ball := hall.ball
	var ends: Array[float] = []
	for differential: float in [0.0, BowlingBall.CORE_DIFFERENTIAL_M[ball.cover]]:
		ball._core.setup(ball.mass, BowlingBall.RADIUS_M, ball.inertia.x, differential, BowlingBall.COVER_GRIP[ball.cover], BowlingBall.COVER_UPTAKE[ball.cover])
		ends.append(ball.preview_path(Vector3(0.0, 0.1085, -0.1), Vector3.FORWARD * 8.0, Vector3.LEFT * 30.0, -18.3)[-1].x)
	assert_almost_eq(ends[0], 0.0, 1e-6)
	assert_between(absf(ends[1]), 1e-4, 0.01)
