extends GutTest
## The loaded flight and the next one run under the same machine clock.
const DT := 1.0 / 120.0
const MID := Vector3.UP * Pin.HEIGHT_M * 0.5
const LEVEL := PinDeck.BELT_TOP + PinDeck.PIN_RADIUS_M
const RINGS := Vector4(Pin.PROFILE[5].x, Pin.PROFILE[14].x, Pin.PROFILE[14].y, MID.y)
var solver: RefCounted


func before_each() -> void:
	solver = GsPhysics.create(&"GsPickup")
	if OS.get_environment("BOWLINGSIM_CPP") == "0" or OS.get_environment("BOWLINGSIM_NATIVE") == "0":
		assert_null(solver)
	else:
		assert_not_null(solver)


func _lip(angle: float, friction: float, speed: Vector3, side := -1.0) -> PackedVector3Array:
	var tip := Vector3.UP * 1.327
	return solver.discharge(tip, Vector3(0.017, 0.0, 0.32), Vector3.ZERO, Vector2.ZERO,
		tip, speed, angle, tip, Vector3(0.0, LEVEL, 1.4),
		Vector4(Pin.MASS_KG, Pin.MOMENTS.y, Pin.MOMENTS.x, PinDeck.PIN_RADIUS_M * side),
		Vector4(9.8, friction, Pin.BOUNCE, MID.y - Pin.COG_HEIGHT_M), RINGS, DT)


func test_shovel_velocity_and_grip_determine_release_and_both_directions_of_roll() -> void:
	if solver == null:
		return
	var angle := deg_to_rad(35.0)
	var stopped := _lip(angle, Pin.FRICTION, Vector3.ZERO)
	var moving := _lip(angle, Pin.FRICTION, Vector3.UP * 0.18)
	var reverse := _lip(angle, Pin.FRICTION, Vector3.ZERO, 1.0)
	var slip := _lip(angle, 0.0, Vector3.ZERO)
	assert_lt(stopped[0].y, 1.327)
	assert_almost_eq(moving[1].y - stopped[1].y, 0.18, 0.00001)
	assert_lt(stopped[2].x, 0.0)
	assert_almost_eq(reverse[2].x, -stopped[2].x, 0.00001)
	assert_eq(slip[2].x, 0.0)
	assert_gt(slip[1].z, stopped[1].z)


func _load(deck: PinDeck, pin: Pin, tray: int, axis: Basis) -> Dictionary:
	var travel := minf(deck._lift.shovel_s(tray), deck._tip_at)
	pin.release_at(Transform3D(axis, deck._lift.pin_center(travel) - axis * MID), Pin.State.PATH)
	pin.ride_shovel()
	pin.spot = 0
	deck._queue_pin(pin)
	var entry: Dictionary = deck._on_path[pin]
	entry.tray = tray
	entry.lift_s = travel
	return entry


func test_adjacent_loaded_flights_clear_the_turn_without_a_jump_onto_the_belt() -> void:
	var previous := Config.game_mode
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	var hall := BowlingLane.new()
	TestPhysicsWorld.mount(self, hall)
	TestPhysicsWorld.load_tables(hall)
	await wait_physics_frames(3)
	hall.controller.clock_running = true
	var deck := hall.deck
	var lift := deck._lift
	lift.advance = fposmod(deck._tip_at - 0.119 - lift._shovels[0].rest_s, lift._length)
	lift._pose_chain()
	await wait_physics_frames(2)
	var pin := deck.pins[0]
	var entry := _load(deck, pin, 1, Basis(Vector3.BACK, PI * 0.5))
	var follower := deck.pins[1]
	for tray: int in range(2, lift._shovels.size() + 1):
		if absf(lift.shovel_s(1) - lift.shovel_s(tray) - lift._pitch) < 0.001:
			_load(deck, follower, tray, Basis(Vector3.BACK, -PI * 0.5))
			break
	assert_true(deck._on_path.has(follower))
	var old := pin.global_transform
	var start_y := (old * MID).y
	var shaft := deck._part(&"distributor.rear_shaft").global_position
	var rise := 0.0
	var fastest_fall := 0.0
	var tilt := 0.0
	var jump := 0.0
	var worst_tick := -1
	var turn := 0.0
	var loaded := 0
	var rolled := false
	var on_blade := false
	var follower_start := follower.to_global(MID)
	for tick: int in 330:
		await get_tree().physics_frame
		var contacts := pin.get_colliding_bodies()
		on_blade = on_blade or contacts.has(hall.view.shark._blade)
		# The trailing crown can brush the next load as it tips.
		# The rising pan must separate from it and keep climbing.
		if contacts.has(follower):
			# Jolt reports predictive contacts before the load reaches
			# the follower. Count only frames that transmit weight.
			var state := PhysicsServer3D.body_get_direct_state(pin.get_rid())
			var impulse := Vector3.ZERO
			for j: int in state.get_contact_count():
				if state.get_contact_collider_object(j) == follower:
					impulse += state.get_contact_impulse(j)
			if impulse.length() >= pin.mass * deck._gravity * DT:
				loaded += 1
		var center := pin.to_global(MID)
		rise = maxf(rise, center.y - start_y)
		tilt = maxf(tilt, absf(pin.global_basis.y.y))
		fastest_fall = maxf(fastest_fall, ((old * MID).y - center.y) / DT)
		var travel := (old * MID).distance_to(center)
		if travel > jump:
			worst_tick = tick
			jump = travel
		turn = maxf(turn, old.basis.y.angle_to(pin.global_basis.y))
		if entry.tray < 0 and absf(pin.angular_velocity.dot(pin.global_basis.y)) > 1.0:
			rolled = true
		old = pin.global_transform
		if center.z >= shaft.z:
			break
	assert_gt(rise, 0.003, "moving pan carries the load while it rolls")
	assert_true(rolled)
	assert_gt(tilt, 0.05, "off-centre contact rocks the pin")
	assert_gt(fastest_fall, 1.0)
	assert_lt(jump, 0.022, "centre travel at tick %d" % worst_tick)
	assert_lt(turn, 0.11)
	assert_lt(loaded * DT, 0.1, "the next load must not carry the departing pin")
	assert_false(pin.get_colliding_bodies().has(follower))
	assert_true(deck._on_path.has(follower))
	assert_gt(follower.to_global(MID).y, follower_start.y + 0.1)
	assert_true(on_blade)
	assert_true(entry.pulsed_shark)
	assert_true(entry.get("landed", false))
	assert_false(pin.freeze)
	assert_gte(pin.to_global(MID).z, shaft.z)
	assert_gt(pin.to_global(MID).y, PinDeck.BELT_TOP)
	assert_lt(pin.to_global(MID).y, LEVEL + PinDeck.PIN_RADIUS_M)
	assert_gt(pin.global_basis.y.dot(Vector3.FORWARD), 0.90)
	assert_gt(absf(pin.to_global(MID).x - deck._center_x), 0.01, "the real blade picks a side")
	Config.set_game_mode(previous)
	ComponentRegistry.clear()
