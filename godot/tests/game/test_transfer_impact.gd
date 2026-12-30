extends GutTest
## Strike the actual distributor load while it drops. The projectile only
## interacts with pins, isolating the impact from the surrounding gearbox.

const MAIN := preload("res://scenes/bowling_center/main.tscn")
const MID := Vector3.UP * Pin.HEIGHT_M * 0.5
const SEED_VALUE := 2305
var before: Array
var hall: BowlingCenter
var lanes: LaneController


func before_each() -> void:
	before = [Config.game_mode, Config.assistance_level, Config.rng_seed]
	ComponentRegistry.clear()
	hall = MAIN.instantiate() as BowlingCenter
	TestPhysicsWorld.mount(self, hall)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	assert_eq(hall.session.start(Config.MODE_SANDBOX, &"beginner", SEED_VALUE), "")
	TestPhysicsWorld.load_tables(hall.lane)
	lanes = hall.lane.controller
	lanes.configure_probabilities(FaultProfiles.factory(FaultProfiles.CUSTOM), SEED_VALUE)


func after_each() -> void:
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(before[0])
	Config.set_assistance_level(before[1])
	Config.rng_seed = before[2]


func _projectile(pin: Pin, kg: float, speed := 3.6) -> RigidBody3D:
	var shot := RigidBody3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = 0.025
	var collider := CollisionShape3D.new()
	collider.shape = sphere
	shot.add_child(collider)
	shot.mass = kg
	shot.collision_layer = PhysicsLayers.LOOSE
	shot.collision_mask = PhysicsLayers.PINS
	shot.gravity_scale = 0.0
	shot.max_contacts_reported = 8
	shot.contact_monitor = true
	hall.add_child(shot)
	var belly := pin.global_transform * (Vector3.UP * Pin.HOLDER_GRIP)
	shot.global_position = belly + Vector3.LEFT * 0.15 + Vector3.DOWN * 0.012
	shot.linear_velocity = Vector3.RIGHT * speed
	return shot


func _moving_spare(number: int) -> Pin:
	var deck := lanes.machine_view(number).deck
	var pin := deck.free_distributor_pin()
	var spot := pin.spot
	var original := deck.holder_pin(spot)
	var start := pin.global_transform * MID
	deck.take_carried_pin(original)
	original.global_position += Vector3.UP * 3.0
	for tick: int in 120:
		await get_tree().physics_frame
		if start.distance_to(pin.global_transform * MID) > 0.012:
			break
	assert_gt(start.distance_to(pin.global_transform * MID), 0.012)
	assert_eq(pin.state, Pin.State.DISTRIBUTOR)
	assert_null(deck.holder_pin(spot))
	assert_eq(lanes.sensor_reading(NexgenCycle.holder(spot), number), "open")
	assert_true(deck.transfers.contains(pin))
	assert_ne(deck.free_distributor_pin(), pin)
	return pin


func test_jaws_capture_the_actual_print_rotation_after_a_drop() -> void:
	var deck := lanes.machine_view(1).deck
	var pin := deck.free_distributor_pin()
	var spot := pin.spot
	var departing := deck.holder_pin(spot)
	# The two grips have the same orientation. Put a marked face at a
	# different angle on the bow so reusing that fixture would be visible.
	pin.global_basis = pin.global_basis * Basis(Vector3.UP, 1.12)
	var marked := pin.global_basis.x
	deck.take_carried_pin(departing)
	departing.global_position += Vector3.UP * 3.0
	var last := marked
	var turn_at_capture := INF
	for tick: int in 120:
		await get_tree().physics_frame
		if deck.holder_pin(spot) == pin:
			turn_at_capture = last.angle_to(pin.global_basis.x)
			break
		last = pin.global_basis.x
	assert_same(deck.holder_pin(spot), pin)
	assert_lt(turn_at_capture, 0.05, "gripping cannot reset the print after rolling in the saddle")
	assert_gt(pin.global_basis.x.angle_to(deck._holders[spot].global_basis.x), 0.18)


func test_different_transverse_impulses_retain_or_eject_the_real_transfer_pin(
		impact: Variant = use_parameters([Vector2(0.02, 3.6), Vector2(1.0, 3.6), Vector2(1.0, 5.4)])) -> void:
	var heavy: bool = impact.x > 0.5
	var number := 4 if heavy else 1
	var deck := lanes.machine_view(number).deck
	var original := deck.holder_pin(deck.free_distributor_pin().spot)
	var pin := await _moving_spare(number)
	var spot := pin.spot
	var contact := NexgenCycle.holder(spot)
	var shot := _projectile(pin, impact.x, impact.y)
	var struck: Array[Node] = []
	shot.body_entered.connect(func(body: Node) -> void: struck.append(body))
	# Both loads are already falling. A heavy impact may wedge the
	# pin on the edge instead of ejecting it completely.
	var peak_speed := 0.0
	var displaced := 0.0
	var before_hit := pin.to_global(MID)
	for tick: int in 180:
		await get_tree().physics_frame
		assert_false(pin.freeze)
		if struck.has(pin):
			peak_speed = maxf(peak_speed, pin.linear_velocity.x)
			displaced = maxf(displaced, pin.to_global(MID).x - before_hit.x)
		if pin.is_free() or deck.holder_pin(spot) != null:
			break
	assert_true(struck.has(pin), "Jolt reported contact with the moving body")
	assert_eq(deck.pins.size(), 22)
	assert_true(deck.pins.has(pin))
	assert_eq(original.state, Pin.State.HELD)
	if heavy:
		assert_gt(peak_speed, 0.2)
		assert_gt(displaced, 0.009, "outside the lateral clearance at the sole")
		# Both heavy strikes push the sole outside the jaw clearance.
		# At the intermediate speed it rolls back down the saddle.
	if impact.y > 5.0:
		assert_null(pin.carrier_node)
		assert_false(deck.jaws.can_capture(spot, pin))
		assert_null(deck.holder_pin(spot))
		assert_eq(lanes.sensor_reading(contact, number), "open")
		assert_true(lanes.machine(number).monitors.load_requested(spot))
	else:
		assert_false(deck.transfers.contains(pin))
		assert_same(deck.holder_pin(spot), pin, "the saddle catches a recoverable strike")
		assert_eq(lanes.sensor_reading(contact, number), "closed")
		assert_false(lanes.machine(number).monitors.load_requested(spot))


func test_obstruction_after_departure_cannot_repark_a_moving_body() -> void:
	var deck := lanes.machine_view(3).deck
	var pin := await _moving_spare(3)
	var spot := pin.spot
	var at := pin.global_transform
	assert_same(deck.transfers.incoming(spot), pin)
	var id := StringName("distributor.pin_station.%02d" % spot)
	deck._station_condition(id, ComponentStore.FIELD_OBSTRUCTION, "pin")
	await wait_physics_frames(15)
	assert_lt(pin.to_global(MID).y, (at * MID).y)
	assert_false(pin.freeze)
	assert_same(deck.transfers.incoming(spot), pin)
	assert_eq(lanes.sensor_reading(NexgenCycle.holder(spot), 3), "open")
	deck._station_condition(id, ComponentStore.FIELD_OBSTRUCTION, "none")
	assert_true(await wait_until(func() -> bool: return deck.holder_pin(spot) == pin, 1.0))
	assert_eq(lanes.sensor_reading(NexgenCycle.holder(spot), 3), "closed")


func test_stopping_during_a_drop_leaves_gravity_live_and_preserves_the_pin() -> void:
	var deck := lanes.machine_view(2).deck
	var pin := await _moving_spare(2)
	var spot := pin.spot
	var control := ComponentRegistry.mounted_id(OperatorControls.STOP_RUN, 2)
	assert_eq(hall.controls.operate(control), "")
	var held := pin.global_transform
	assert_same(deck.transfers.incoming(spot), pin)
	await wait_physics_frames(60)
	assert_lt(pin.to_global(MID).y, (held * MID).y - 0.05)
	assert_false(pin.freeze)
	var settled := pin.global_position
	assert_same(deck.transfers.incoming(spot), pin)
	assert_eq(lanes.sensor_reading(NexgenCycle.holder(spot), 2), "open")
	assert_eq(hall.controls.operate(control), "")
	assert_true(lanes.request_restart(2))
	await get_tree().physics_frame
	assert_lt(pin.global_position.distance_to(settled), 0.035, "no catch-up leap after STOP")
	assert_true(await wait_until(func() -> bool: return deck.holder_pin(spot) == pin, 1.0, "same body seated"))
	assert_false(deck.transfers.contains(pin))
	assert_eq(lanes.sensor_reading(NexgenCycle.holder(spot), 2), "closed")
	assert_eq(deck.pins.size(), 22)


func test_withdrawal_during_transfer_frees_the_reservation_for_the_next_pin() -> void:
	var deck := lanes.machine_view(3).deck
	var pin := await _moving_spare(3)
	var spot := pin.spot
	var spare := deck.free_distributor_pin()
	deck.take_carried_pin(pin)
	pin.global_position += Vector3.UP * 2.0
	assert_false(deck.transfers.contains(pin))
	assert_eq(pin.state, Pin.State.HELD)
	assert_eq(lanes.sensor_reading(NexgenCycle.holder(spot), 3), "open")
	deck._park_in_distributor(spare, spot)
	assert_true(await wait_until(func() -> bool: return deck.holder_pin(spot) == spare, 3.0, "second spare completes transfer"))
	assert_eq(pin.state, Pin.State.HELD)
	assert_eq(lanes.sensor_reading(NexgenCycle.holder(spot), 3), "closed")
	assert_eq(deck.pins.size(), 22)
	assert_eq(deck.pins_out_of_machine(), 2)


func test_an_approaching_pin_has_priority_over_stock_at_its_reserved_station() -> void:
	var deck := lanes.machine_view(1).deck
	var incoming := deck.free_distributor_pin()
	deck.take_carried_pin(incoming)
	var stock := deck.free_distributor_pin()
	var axis := Basis(Vector3.RIGHT, -PI / 2)
	var point := deck._station_points[8]
	point.y = 1.073
	point.z = -19.42
	incoming.release_at(Transform3D(axis, point - axis * MID), Pin.State.DISTRIBUTOR)
	incoming.linear_velocity = Vector3.BACK * 1.1
	var branch := deck.transfers.branches[1]
	assert_true(await wait_until(func() -> bool: return branch.load == incoming, 1.5))
	var spot := branch.target
	assert_gt(spot, 0)
	if spot <= 0:
		return
	var departing := deck.holder_pin(spot)
	deck.take_carried_pin(departing)
	departing.global_position += Vector3.UP * 3.0
	assert_true(await wait_until(func() -> bool: return deck.holder_pin(spot) == incoming, 3.5))
	assert_same(deck.free_distributor_pin(), stock)
	assert_eq(lanes.sensor_reading(NexgenCycle.holder(spot), 1), "closed")


func test_a_second_pin_on_top_falls_when_the_first_is_pulled_by_hand() -> void:
	var deck := lanes.machine_view(2).deck
	var lower := deck.pins[20]
	var upper := deck.pins[21]
	var spot := lower.spot
	var side := Vector3.RIGHT * 0.001
	upper.spot = 0
	upper.release_at(lower.global_transform.translated(Vector3.UP * 0.13 + side), Pin.State.DISTRIBUTOR)
	var hits: Array[Node] = []
	upper.body_entered.connect(func(body: Node) -> void: hits.append(body))
	await wait_physics_frames(12)
	assert_true(hits.has(lower))
	assert_false(lower.freeze or upper.freeze)
	var held := upper.to_global(MID)
	var hand := HandGrab.find(get_tree())
	assert_eq(PlayerController.find(get_tree()).set_role(PlayerController.ROLE_MECHANIC), "")
	var hit := {"collider": lower, "prop_id": &"pin", "position": lower.to_global(MID)}
	assert_eq(hand.grab(hit), "")
	assert_same(hand.held, lower)
	await wait_physics_frames(60)
	assert_lt(upper.to_global(MID).y, held.y - 0.06)
	assert_false(upper.freeze)
	assert_same(hand.held, lower)
	assert_ne(deck.holder_pin(spot), lower)
	assert_eq(deck.pins.size(), 22)
