extends GutTest
## Physical return springs, an obstructed arm and the switch on the same
## load. No controller fault draw or synthetic load notification.

const DT := 1.0 / 120.0
var before: Array
var pair: RefCounted
var lane: BowlingLane


func before_each() -> void:
	before = [Config.game_mode, Config.assistance_level, Config.rng_seed]
	pair = GsPhysics.create(&"GsJaws")
	if OS.get_environment("BOWLINGSIM_NATIVE") == "0" or OS.get_environment("BOWLINGSIM_CPP") == "0":
		assert_null(pair)
	else:
		assert_not_null(pair)


func _mount() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	lane = BowlingLane.new()
	add_child_autofree(lane)
	TestPhysicsWorld.load_tables(lane)
	await wait_physics_frames(3)


func after_each() -> void:
	if lane != null:
		await wait_physics_frames(1)
		lane = null
		ComponentRegistry.clear()
	Config.set_game_mode(before[0])
	Config.set_assistance_level(before[1])
	Config.rng_seed = before[2]


func test_jaw_travel_and_force_converge_for_an_off_centre_load() -> void:
	if pair == null:
		return
	var half := GsPhysics.create(&"GsJaws")
	for solver: RefCounted in [pair, half]:
		solver.reset(0.027, 0.0015)
		assert_true(solver.gripped())
		assert_gt(solver.opening(1), solver.opening(0))
		assert_gt(solver.force_n(1), solver.force_n(0))
	for tick: int in 20:
		var open := tick < 10
		pair.advance(DT, open, 0.027, 0.0015, Callable())
		for step: int in 2:
			half.advance(DT * 0.5, open, 0.027, 0.0015, Callable())
		assert_almost_eq(pair.opening(0), half.opening(0), 0.00001)
		if tick == 0:
			assert_gt(pair.opening(0), 0.0255)
			assert_false(pair.clear(), "finite travel after the coil energizes")
		if tick == 9:
			assert_true(pair.clear())
			assert_eq(pair.force_n(0), 0.0)
		if tick == 10:
			assert_false(pair.gripped())
	assert_true(pair.gripped())
	assert_almost_eq(pair.opening(0), 0.0255, 0.00001)
	assert_almost_eq(pair.opening(1), 0.0285, 0.00001)
	pair.reset(0.027, 0.006)
	assert_false(pair.gripped(), "the left pad cannot reach a displaced pin")
	assert_lt(pair.retention(Pin.HOLDER_LIMIT), Pin.HOLDER_LIMIT)


func test_the_trough_supports_an_overweight_pin_until_the_holder_swings_up() -> void:
	if pair == null:
		return
	pair.reset(0.027, 0.0)
	# With 8 kg at 17.5 degrees the axial pull already exceeds pad
	# friction, but the remaining weight against the bed still holds it.
	for tick: int in 12:
		assert_eq(pair.slide(DT, 8.0, 9.81, 0.3, Pin.FRICTION), 0.0)
	assert_gt(pair.slide(DT, 8.0, 9.81, 1.0, Pin.FRICTION), 0.0)
	assert_gt(pair.slip_m_s(), 0.0)


func _obstacle(holder: Node3D, side: int) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = PhysicsLayers.LOOSE
	body.collision_mask = 0
	var collider := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.004, 0.01, 0.004)
	collider.shape = box
	body.add_child(collider)
	holder.add_child(body)
	body.position = Vector3(-0.041 if side == 0 else 0.041, 0.070, -0.034)
	return body


func test_one_arm_stops_at_an_actual_obstacle_and_the_same_pin_reloads_on_all_lanes() -> void:
	if pair == null:
		return
	await _mount()
	var spares: Array[Pin] = []
	var debris: Array[StaticBody3D] = []
	for i: int in 4:
		var deck := lane.cycles[i].deck
		var arm := deck.jaws.jaw(1)
		assert_true(arm.gripped())
		var spare := deck.free_distributor_pin()
		spares.append(spare)
		var departing := deck.holder_pin(1)
		deck.take_carried_pin(departing)
		departing.global_position += Vector3.UP * 3.0
		debris.append(_obstacle(deck._holders[1], i % 2))
	await wait_physics_frames(65)
	for i: int in 4:
		var deck := lane.cycles[i].deck
		var arm := deck.jaws.jaw(1)
		var side := i % 2
		assert_true(arm.blocked(side))
		assert_false(arm.blocked(1 - side))
		assert_gt(arm.opening(1 - side) - arm.opening(side), 0.004)
		assert_false(arm.clear())
		assert_null(deck.holder_pin(1))
		assert_eq(lane.controller.sensor_reading(NexgenCycle.holder(1), i + 1), "open")
		assert_eq(spares[i].state, Pin.State.DISTRIBUTOR)
		assert_false(spares[i].freeze)
		assert_true(deck.transfers.contains(spares[i]))
		assert_true(deck.transfers._stations._bows[0].supported(spares[i]))
		var left := deck._holders[1].get_node("GripperLeft") as RigidBody3D
		var right := deck._holders[1].get_node("GripperRight") as RigidBody3D
		assert_almost_eq(left.rotation.y, arm.rotation(0), 0.0001)
		assert_almost_eq(right.rotation.y, arm.rotation(1), 0.0001)
		debris[i].free()
		await wait_physics_frames(1)
		assert_null(deck.holder_pin(1), "no catch-up on clearing a blocked actuator")
	await wait_physics_frames(75)
	for i: int in 4:
		var deck := lane.cycles[i].deck
		var arm := deck.jaws.jaw(1)
		assert_false(arm.blocked(i % 2))
		assert_true(arm.gripped())
		assert_same(deck.holder_pin(1), spares[i])
		assert_eq(lane.controller.sensor_reading(NexgenCycle.holder(1), i + 1), "closed")
		assert_eq(deck.pins.size(), 22)


func test_a_single_return_spring_cannot_secure_the_load() -> void:
	if pair == null:
		return
	await _mount()
	var deck := lane.deck
	var arms := deck.jaws.jaw(1)
	var source := deck.free_distributor_pin()
	var departing := deck.holder_pin(1)
	deck.take_carried_pin(departing)
	departing.global_position += Vector3.UP * 3.0
	for _tick: int in 120:
		await get_tree().physics_frame
		if deck.transfers.incoming(1) == source and deck.jaws.can_capture(1, source):
			break
	assert_true(arms.clear())
	# Obstruct only the return arc once the pin is through the opening.
	var debris := _obstacle(deck._holders[1], 0)
	debris.position = Vector3(-0.033, 0.070, -0.041)
	var peak := 0.0
	for tick: int in 15:
		await get_tree().physics_frame
		peak = maxf(peak, arms.force_n(1))
	assert_true(arms.blocked(0))
	assert_eq(arms.force_n(0), 0.0)
	assert_gte(peak, 24.0)
	assert_false(arms.gripped())
	assert_null(deck.holder_pin(1))
	assert_eq(lane.controller.sensor_reading(NexgenCycle.holder(1), 1), "open")
	debris.free()
	await wait_physics_frames(15)
	assert_true(arms.gripped())
	assert_same(deck.holder_pin(1), source)


func test_moving_the_table_during_a_drop_cannot_retrieve_the_lost_pin() -> void:
	if pair == null:
		return
	await _mount()
	var spares: Array[Pin] = []
	for i: int in 4:
		var deck := lane.cycles[i].deck
		var spare := deck.free_distributor_pin()
		deck._park_in_distributor(spare, 4)
		spares.append(spare)
		var departing := deck.holder_pin(4)
		deck.take_carried_pin(departing)
		departing.global_position += Vector3.UP * 3.0
	# Lower the actual table just before and just after the end of
	# the gravity drop. In either case the switch must remain open.
	var started := 0
	for _tick: int in 120:
		await get_tree().physics_frame
		for i: int in 4:
			var deck := lane.cycles[i].deck
			var pin := spares[i]
			var ready := deck.jaws.can_capture(4, pin)
			if started & (1 << i) or deck.transfers.incoming(4) != pin:
				continue
			var goal := deck._holders[4].global_transform * deck._holder_offsets[4]
			if i < 2:
				var height := pin.global_position.y - goal.origin.y
				if height > (0.024 if i == 0 else 0.005) or ready:
					continue
			elif not ready:
				continue
			lane.views[i].manual_cycle = true
			assert_true(deck.driver.play(NexgenCycle.TABLE, &"lower_to_detect"))
			started |= 1 << i
		if started == 15:
			break
	assert_eq(started, 15)
	await wait_physics_frames(120)
	for i: int in 4:
		var deck := lane.cycles[i].deck
		assert_false(deck.jaws.jaw(4).gripped())
		assert_false(spares[i].freeze)
		assert_false(deck.transfers.contains(spares[i]))
		assert_lt(spares[i].to_global(Vector3.UP * Pin.HEIGHT_M * 0.5).y, 0.58)
		assert_null(deck.holder_pin(4))
	await wait_physics_frames(200)
	for i: int in 4:
		var deck := lane.cycles[i].deck
		assert_null(deck.holder_pin(4))
		assert_false(deck.jaws.jaw(4).gripped())
		assert_true(spares[i].is_free())
		assert_eq(lane.controller.sensor_reading(NexgenCycle.holder(4), i + 1), "open")


func test_one_blocked_jaw_cannot_retain_a_slipping_pin_and_clear_jaws_set_their_pin() -> void:
	if pair == null:
		return
	await _mount()
	var deck := lane.deck
	var retained := deck.holder_pin(1)
	var set_pin := deck.holder_pin(2)
	_obstacle(deck._holders[1], 0)
	assert_eq(lane.request_set(1, true), "")
	var arms := deck.jaws.jaw(1)
	var resisted := false
	var single := false
	for _tick: int in 1600:
		await get_tree().physics_frame
		if not lane.cycle.running:
			break
		if arms.blocked(0) and not resisted:
			# Without this second piece in the return arc both pads are back on
			# the neck before the table rises, and two pads hold the pin.
			_obstacle(deck._holders[1], 0).position = Vector3(-0.033, 0.070, -0.041)
			resisted = true
		if retained.state == Pin.State.HOLDER and arms.force_n(1) >= 24.0 and arms.force_n(0) == 0.0:
			single = true
	assert_true(resisted)
	assert_true(single, "one spring alone presses on the neck")
	assert_false(lane.cycle.running)
	assert_false(retained.freeze)
	assert_true(retained.is_free())
	assert_null(retained.carrier_node)
	assert_null(deck.holder_pin(1))
	assert_false(deck.jaws.jaw(1).gripped())
	assert_eq(set_pin.state, Pin.State.DECK)
	assert_true(set_pin.is_upright())
	assert_eq(deck.standing_mask(), 1023 & ~1)


func test_one_blocked_release_returns_its_pin_and_both_clear_jaws_set_their_pin() -> void:
	if pair == null:
		return
	await _mount()
	var deck := lane.deck
	var retained := deck.holder_pin(1)
	var set_pin := deck.holder_pin(2)
	_obstacle(deck._holders[1], 0)
	assert_eq(lane.request_set(1, true), "")
	var resisted := false
	for _tick: int in 1600:
		await get_tree().physics_frame
		if not lane.cycle.running:
			break
		if deck.jaws.jaw(1).blocked(0):
			resisted = true
	assert_true(resisted)
	assert_false(lane.cycle.running)
	# Both must open to release a pin (NATIVE_INTAKE.md, "At a holder"). Once
	# the coil drops out they close on the neck again before the table rises.
	# As with a failed coil, the pin rides back up (NATIVE_BODIES.md).
	assert_false(retained.freeze)
	assert_same(deck.holder_pin(1), retained)
	assert_true(deck.jaws.jaw(1).gripped())
	assert_eq(set_pin.state, Pin.State.DECK)
	assert_true(set_pin.is_upright())
	assert_eq(deck.standing_mask(), 1023 & ~1)


func test_a_slippery_load_escapes_under_gravity_on_the_table_swing() -> void:
	if pair == null:
		return
	await _mount()
	var deck := lane.deck
	var wet := deck.holder_pin(1)
	var dry := deck.holder_pin(2)
	wet.physics_material_override.friction = 0.02
	assert_eq(lane.request_set(1, true), "")
	assert_true(await wait_until(wet.is_free, 12.0))
	assert_true(wet.shark_return)
	assert_false(wet.freeze)
	assert_null(wet.holder_jaws)
	assert_eq(wet.spot, 0)
	assert_eq(dry.state, Pin.State.HOLDER, "the identical adjacent dry load remains captured")
	assert_true(lane.controller.machine(1).monitors.load_requested(1))
	assert_lt(deck.set_stroke_time(), PinDeck.SET_RELEASE_TIME)
