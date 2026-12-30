extends GutTest
## The gripper supplies an anchor. Jolt solves the pin, joint and contacts.

const STEP := 1.0 / 120.0
const NECK := Vector3.UP * 0.254
const MIDPOINT := Vector3.UP * (Pin.HEIGHT_M * 0.5)


func _carrier(at: Vector3) -> Node3D:
	var node := Node3D.new()
	node.position = at
	add_child_autofree(node)
	return node


func _pin(node: Node3D, kind: Pin.State = Pin.State.GRIPPED) -> Pin:
	var pin := Pin.create(1)
	add_child_autofree(pin)
	if node != null:
		pin.release_at(node.global_transform)
	pin.carry(node, Transform3D.IDENTITY, kind)
	assert_false(pin.freeze)
	return pin


func test_a_pin_lags_the_tongs_then_swings_back_to_rest() -> void:
	var node := _carrier(Vector3.UP * 2.0)
	var pin := _pin(node)
	for tick: int in 8:
		await get_tree().physics_frame
		pin.follow_carrier()
	assert_lt(pin.global_position.distance_to(node.global_position), 0.0001)
	var maximum := 0.0
	var minimum := 0.0
	var slip := 0.0
	for tick: int in 145:
		await get_tree().physics_frame
		if tick < 14:
			node.position.x += 0.006
		pin.follow_carrier()
		slip = maxf(slip, pin.to_global(NECK).distance_to(node.to_global(NECK)))
		maximum = maxf(maximum, pin.global_basis.y.x)
		minimum = minf(minimum, pin.global_basis.y.x)
	assert_gt(maximum, 0.01, "the mass below the gripped neck trails acceleration")
	assert_lt(minimum, -0.02, "the pin rocks forward when the tongs stop")
	assert_lt(maxf(maximum, -minimum), sin(deg_to_rad(4.0)))
	assert_lt(slip, 0.007, "the neck stays within one moving step of the tongs")
	assert_lt(pin.global_position.distance_to(node.global_position), 0.0001)
	assert_true(pin.is_still())


func test_a_real_stop_limits_the_rotation_without_clipping() -> void:
	var node := _carrier(Vector3(-0.084, 2.0, 0.0))
	var pin := _pin(node)
	var stop := StaticBody3D.new()
	stop.collision_layer = PhysicsLayers.WORLD
	stop.position = Vector3(0.072, 2.114, 0.0)
	var block := BoxShape3D.new()
	block.size = Vector3(0.02, 0.055, 0.15)
	var contact := CollisionShape3D.new()
	contact.shape = block
	stop.add_child(contact)
	add_child_autofree(stop)
	var minimum := 0.0
	var blocked := false
	for tick: int in 45:
		await get_tree().physics_frame
		if tick < 14:
			node.position.x += 0.006
		pin.follow_carrier()
		minimum = minf(minimum, pin.global_basis.y.x)
		blocked = blocked or not pin.contacts_at(pin.global_transform, PhysicsLayers.WORLD).is_empty()
	assert_false(blocked, "the driven body cannot rock through a guide")
	assert_gt(minimum, -0.015, "the guide limits the free return swing")


func test_reset_static_parking_and_jam_poses_do_not_inherit_velocity() -> void:
	var node := _carrier(Vector3.UP * 2.0)
	var pin := _pin(node)
	await get_tree().physics_frame
	node.position.x += 0.01
	pin.follow_carrier()
	pin.hold()
	var grip := pin.global_transform
	node.position.x += 0.01
	pin.follow_carrier()
	assert_eq(pin.global_transform, grip)
	for state: Pin.State in [Pin.State.SHARK, Pin.State.PATH, Pin.State.DISTRIBUTOR]:
		pin.carry(node, Transform3D.IDENTITY, state)
		assert_false(pin.freeze)
		var before := pin.global_position
		node.position.x += 0.02
		pin.follow_carrier()
		assert_eq(pin.global_position, before)
		await get_tree().physics_frame
		assert_lt(pin.global_position.y, before.y)
	pin.release_at(Transform3D.IDENTITY)
	assert_eq(pin.global_transform, Transform3D.IDENTITY)
	assert_eq(pin.angular_velocity, Vector3.ZERO)
	assert_eq(pin.linear_velocity, Vector3.ZERO)


func test_a_free_pin_knocks_a_captive_pin_without_taking_it_out_of_the_tongs() -> void:
	var node := _carrier(Vector3.UP * 2.0)
	var captive := _pin(node)
	var incoming := Pin.create(2)
	add_child_autofree(incoming)
	incoming.hold()
	incoming.release_at(Transform3D(Basis.IDENTITY, Vector3(-0.19, 2.0, 0.0)))
	incoming.linear_velocity = Vector3.RIGHT * 3.0
	var peak := 0.0
	var grip_error := 0.0
	for tick: int in 42:
		await get_tree().physics_frame
		captive.follow_carrier()
		peak = maxf(peak, -captive.global_basis.y.x)
		grip_error = maxf(grip_error, captive.to_global(NECK).distance_to(node.to_global(NECK)))
	assert_lt(incoming.linear_velocity.x, 1.0, "the loose pin hit the captive one")
	assert_gt(peak, 0.005, "the joint gives under the impact")
	assert_lt(grip_error, 0.0065, "mechanical play under a transverse impact")


func test_reservations_and_release_preserve_body_motion() -> void:
	var pin := _pin(null, Pin.State.PATH)
	var pose := Transform3D(Basis(Vector3.BACK, PI * 0.5), Vector3.UP * 2.0)
	pin.release_at(pose, Pin.State.PIT)
	var speed := Vector3(0.15, -0.05, 0.42)
	var spin := Vector3(3, 2, -4)
	pin.linear_velocity = speed
	pin.angular_velocity = spin
	for state: Pin.State in [Pin.State.PATH, Pin.State.DISTRIBUTOR, Pin.State.SHARK]:
		pin.carry(null, Transform3D.IDENTITY, state)
		assert_false(pin.freeze)
		assert_eq(pin.global_transform, pose)
		assert_eq(pin.linear_velocity, speed)
		assert_eq(pin.angular_velocity, spin)
	pin.detach(Pin.State.DECK)
	assert_eq(pin.global_transform, pose)
	assert_eq(pin.linear_velocity, speed)
	assert_eq(pin.angular_velocity, spin)
	await wait_physics_frames(2)
	assert_gt(pin.global_position.z, pose.origin.z)
	assert_lt(pin.linear_velocity.y, speed.y)


func test_active_table_rocks_the_holder_load_and_releases_a_full_rack() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	var lane := BowlingLane.new()
	add_child_autofree(lane)
	await wait_physics_frames(3)
	assert_eq(lane.request_set(1, true), "")
	var peak := 0.0
	var displacement := 0.0
	for tick: int in 2400:
		await get_tree().physics_frame
		if not lane.cycle.running:
			break
		for pin: Pin in lane.deck.pins:
			if pin.state != Pin.State.HOLDER:
				continue
			var mount := pin.carrier_node.global_transform * pin.carrier_offset
			peak = maxf(peak, pin.global_basis.y.angle_to(mount.basis.y))
			var belly := Vector3.UP * Pin.HOLDER_GRIP
			displacement = maxf(displacement, pin.to_global(belly).distance_to(mount * belly))
	gut.p("maximum holder angle %.3f deg, centre slip %.5f m" % [rad_to_deg(peak), displacement])
	assert_gt(peak, 0.001)
	assert_lt(peak, deg_to_rad(4.0))
	assert_lt(displacement, 0.012, "travel remains within the 12 mm pad")
	assert_false(lane.cycle.running)
	assert_eq(lane.deck.standing_mask(), 1023)
	ComponentRegistry.clear()


func test_real_shovel_supports_a_rocking_pin_and_holds_it_when_the_drive_stops() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	var lane := BowlingLane.new()
	add_child_autofree(lane)
	await wait_physics_frames(3)
	var pin := lane.deck.pins[0]
	var lift := lane.view.elevator
	var axis := Basis(Vector3.BACK, PI * 0.5)
	var tray := 3
	pin.carry(null, Transform3D.IDENTITY, Pin.State.PATH)
	pin.place(Transform3D(axis, lift.pin_center(lift.shovel_s(tray)) - axis * MIDPOINT))
	lane.deck._queue_pin(pin)
	var entry: Dictionary = lane.deck._on_path[pin]
	entry.tray = tray
	entry.lift_s = lift.shovel_s(tray)
	var peak := 0.0
	var slip := 0.0
	var changes := 0
	var blocked := {}
	var supported := false
	var last := pin.global_transform
	for tick: int in 180:
		await get_tree().physics_frame
		if not entry.has("lift_s") or entry.tray != tray:
			continue
		if last != pin.global_transform:
			changes += 1
		last = pin.global_transform
		peak = maxf(peak, pin.global_basis.y.angle_to(axis.y))
		slip = maxf(slip, pin.to_global(MIDPOINT).distance_to(lift.pin_center(entry.lift_s)))
		for hit: Dictionary in pin.contacts_at(pin.global_transform, Pin.SUPPORT_MASK):
			if ComponentRegistry.component_of(hit.collider) == &"elevator.shovel.03":
				supported = true
			elif hit.collider.name != &"PanContact" and ComponentRegistry.component_of(hit.collider) != &"elevator.guides":
				blocked[hit.collider.name] = tick
	gut.p("shovel rotation %.3f deg, slip %.5f m, moves %d contacts %s" % [rad_to_deg(peak), slip, changes, blocked])
	assert_gt(changes, 0)
	assert_gt(peak, 0.001)
	assert_true(supported)
	assert_false(pin.freeze)
	assert_gt(peak, PinDeck.BandRoll.REST_TILT * 0.8)
	assert_lt(peak, deg_to_rad(12.0))
	assert_lt(slip, PinDeck.PIN_RADIUS_M)
	assert_true(blocked.is_empty(), str(blocked))
	EventBus.stop_run_changed.emit(false)
	await wait_physics_frames(2)
	var stopped := lift.advance
	var resting := pin.to_global(MIDPOINT)
	assert_false(pin.freeze, "stopping the drive must leave the load dynamic")
	pin.apply_central_impulse(Vector3.RIGHT * pin.mass * 0.12)
	await wait_physics_frames(3)
	assert_gt(pin.to_global(MIDPOINT).x - resting.x, 0.0003)
	await wait_physics_frames(22)
	assert_eq(lift.advance, stopped)
	assert_lt(pin.to_global(MIDPOINT).distance_to(resting), PinDeck.PIN_RADIUS_M)
	assert_eq(lane.deck._on_path[pin].tray, tray)
	ComponentRegistry.clear()
