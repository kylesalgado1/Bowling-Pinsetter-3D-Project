extends GutTest
## Exercise actual lane contacts. No motor command or animation advances
## during the impulse trial. Only Jolt can displace and recover the link.
var previous: StringName
var hall: BowlingLane


func before_each() -> void:
	previous = Config.game_mode
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	ComponentRegistry.clear()
	hall = BowlingLane.new()
	TestPhysicsWorld.mount(self, hall)
	await wait_physics_frames(6)


func after_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(previous)


func test_no_prescribed_moving_contacts_on_any_lane() -> void:
	var animated := hall.find_children("*", "AnimatableBody3D", true, false)
	assert_eq(animated.size(), 0, "all moving machine parts have mass")
	var infinite: Array[StringName] = []
	for body: StaticBody3D in hall.find_children("*", "StaticBody3D", true, false):
		if not body.constant_linear_velocity.is_zero_approx() or not body.constant_angular_velocity.is_zero_approx():
			infinite.append(body.name)
	assert_eq(infinite.size(), 0, "belt motors transmit finite contact forces")
	for view: PinsetterView in hall.views:
		for part: Node in [view.sweep_contact, view.deck._holders[1].get_node("HolderSaddle"),
				view._rig_node(PairReturn.PIT_BOARD).get_child(0),
				view._rig_node(SharkDrive.LINKAGE).get_node("shark_solenoid_linkage__col")]:
			assert_true(part is RigidBody3D and not part.freeze, str(part))
		for pin: Pin in view.deck.pins:
			assert_false(pin.freeze, str(pin.name))


func test_stopped_shaft_takes_load_at_the_actual_bearing() -> void:
	hall.controller.clock_running = false
	await wait_physics_frames(30)
	var flight: RigidBody3D = hall.deck._lift._flights[1]
	var rest := flight.global_position
	flight.apply_central_impulse(Vector3.DOWN * 0.4)
	await wait_physics_frames(2)
	assert_gt(rest.y - flight.global_position.y, 0.0002, "shaft yields at the bush")
	await wait_physics_frames(36)
	assert_lt(flight.global_position.distance_to(rest), 0.00015)
	var board := hall.views[0].sweep_contact as PhysicsBody3D
	assert_true(board is RigidBody3D)
	if board is RigidBody3D:
		var origin := board.global_position
		board.apply_central_impulse(Vector3.BACK * board.mass * 0.2)
		await wait_physics_frames(2)
		assert_gt(board.global_position.z - origin.z, 0.0002)
		await wait_physics_frames(36)
		assert_lt(board.global_position.distance_to(origin), 0.0002)


func test_static_contacts_stay_fixed_during_a_set_cycle() -> void:
	# Pick-only triangles serve the mouse ray and carry no mechanical load.
	var fixed: Dictionary[StaticBody3D, Transform3D] = {}
	for body: StaticBody3D in hall.find_children("*", "StaticBody3D", true, false):
		if body.collision_layer & ~PhysicsLayers.PICKABLE or body.collision_mask:
			fixed[body] = body.global_transform
	assert_false(fixed.is_empty())
	for number: int in range(1, 5):
		assert_eq(hall.request_set(number, true), "")
	var moved: Array[StringName] = []
	for tick: int in 1440:
		await get_tree().physics_frame
		if tick % 12:
			continue
		for part: StaticBody3D in fixed:
			if is_instance_valid(part) and part.is_inside_tree() and not fixed[part].is_equal_approx(part.global_transform):
				if not moved.has(part.name):
					moved.append(part.name)
	assert_true(moved.is_empty(), "Moving static contacts %s" % [moved])
	for channel: PairReturn in hall.ball_return.channels:
		assert_true(channel._drum is RigidBody3D and not channel._drum.freeze)
