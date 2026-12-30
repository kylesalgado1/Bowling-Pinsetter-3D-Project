extends GutTest
## A loose hand return and the restored spares use the same physical pit.

const MID := Vector3.UP * (Pin.HEIGHT_M * 0.5)
const SOLIDS := PhysicsLayers.WORLD | PhysicsLayers.PIN_CONTACT
var lane: BowlingLane
var deck: PinDeck


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	lane = BowlingLane.new()
	add_child_autofree(lane)
	await wait_physics_frames(3)
	deck = lane.deck


func after_each() -> void:
	lane = null
	deck = null
	await wait_physics_frames(1)
	ComponentRegistry.clear()


func _drop(at: Vector3, axis: Basis) -> Pin:
	var pin := deck.pins[0]
	pin.hold()
	pin.release_at(Transform3D(axis, at - axis * MID))
	pin.shark_return = true
	return pin


func test_both_queues_fit_between_the_pit_wall_and_elevator() -> void:
	# Two columns of six when another rack arrives with all holders full.
	for cycle: PinsetterCycle in lane.cycles:
		var machine := cycle.deck
		var pin := machine.pins[0]
		for side: int in [-1, 1]:
			var axis := Basis(Vector3.BACK, side * PI / 2.0)
			for index: int in 12:
				var pose := Transform3D(axis, machine._band_slot(index) - axis * MID)
				assert_true(pin.contacts_at(pose, SOLIDS).is_empty(), "lane %d, side %d, slot %d" % [machine._number, side, index])


func test_restored_spares_start_aligned_and_enter_from_the_band() -> void:
	deck.reset_all(0)
	# Restoring the rack places the two excess pins on the sheet. A tray
	# number is available only after the pan actually supports a pin.
	var waiting := {}
	for spare: Pin in deck.pins:
		if spare.state == Pin.State.PIT:
			waiting[spare] = spare.to_global(MID)
			assert_false(deck._on_path.has(spare))
			assert_false(spare.freeze)
	assert_eq(waiting.size(), 2)
	assert_true(deck._on_path.is_empty())
	var occupied := {}
	for spare: Pin in waiting:
		var slot := 0 if waiting[spare].x < deck._center_x else 1
		assert_false(occupied.has(slot))
		occupied[slot] = true
		assert_almost_eq(waiting[spare], deck._band_slot(slot), Vector3.ONE * 0.001)
	await get_tree().physics_frame
	for spare: Pin in waiting:
		assert_lt(spare.to_global(MID).distance_to(waiting[spare]), 0.025)
		assert_false(spare.freeze)


func test_swept_pin_stays_dynamic_until_it_falls_clear_of_the_lip() -> void:
	var pin := deck.pins[0]
	var axis := Basis(Vector3.BACK, PI / 2.0)
	var lip := ComponentRegistry.world_aabb(&"ball_return.transport_band").end.z
	var center := Vector3(-0.22, deck.deck_y - 0.17, lip - 0.02)
	pin.release_at(Transform3D(axis, center - axis * MID))
	deck._collect_pit_pins()
	assert_eq(pin.state, Pin.State.PIT)
	assert_false(pin.freeze)
	assert_almost_eq(pin.to_global(MID), center, Vector3.ONE * 0.001)
	pin.global_position.z -= PinDeck.PIN_RADIUS_M
	deck._collect_pit_pins()
	assert_almost_eq(pin.to_global(MID).z, center.z - PinDeck.PIN_RADIUS_M, 0.001)
	assert_eq(pin.state, Pin.State.PIT, "clear of the lip but still above the belt")
	assert_false(pin.freeze)
	await wait_physics_frames(70)
	assert_lt(pin.to_global(MID).y, center.y - 0.05, "fell onto the belt under gravity")
	assert_false(pin.freeze, "a pin landing on the open sheet stays loose")
	lane.controller.clock_running = true
	assert_true(await wait_until(func() -> bool: return deck._on_path.get(pin, {}).has("lift_s"),
		6.0, "a shovel lifts this pin after it clears the pit lip"))
	assert_eq(pin.state, Pin.State.PATH)


func test_return_clears_the_pit_and_lower_frame(stopped: Variant = use_parameters([false, true])) -> void:
	var control := OperatorControls.new()
	add_child_autofree(control)
	if stopped:
		EventBus.stop_run_changed.emit(false)
	var axis := Basis(Vector3.UP, 0.22) * Basis(Vector3.BACK, PI / 2.0)
	var pin := _drop(Vector3(-0.03, -0.15, -19.65), axis)
	if stopped:
		await wait_physics_frames(95)
		assert_true(pin.is_free())
		assert_true(pin.shark_return)
		EventBus.stop_run_changed.emit(true)
		assert_eq(control.operate(OperatorControls.RESET), "")
	var obstacles := {}
	var support := &""
	var pan := deck.intake._pan
	var peak := 0.0
	var before := pin.to_global(MID)
	# Include the wait for a passing shovel and the climb above the ramp.
	for tick: int in 1900:
		await get_tree().physics_frame
		var point := pin.to_global(MID)
		peak = maxf(peak, point.distance_to(before))
		before = point
		if pin.freeze:
			obstacles[&"frozen pin"] = [tick, point]
		var entry: Dictionary = deck._on_path.get(pin, {})
		var tray: int = entry.get("tray", 0)
		# A brush along the side shoe or at the tips of the teeth can
		# precede load-bearing contact. Only a supporting pan counts.
		var state := PhysicsServer3D.body_get_direct_state(pin.get_rid())
		for i: int in state.get_contact_count():
			var normal := state.get_contact_local_normal(i)
			var gap := state.get_contact_local_position(i) - state.get_contact_collider_position(i)
			if gap.dot(normal) > 0.001 or state.get_contact_impulse(i).is_zero_approx():
				continue
			var other := state.get_contact_collider_object(i) as PhysicsBody3D
			# Another loose pin can bump this one during a restart.
			# This check is for steel obstructing the path.
			if other == null or other is Pin:
				continue
			var id := ComponentRegistry.component_of(other)
			if id == &"ball_return.transport_band" or id == &"elevator.guides":
				continue
			if pan.is_surface(other.get_rid()) or other == pan._shutter:
				continue
			if other.name in [&"LeftFlare", &"RightFlare"]:
				continue
			if other is ElevatorDrive.Flight and other in deck._lift._flights:
				if entry.has("lift_s") and tray > 0 and other == deck._lift._flights[tray - 1] and deck.intake._support(pin) == tray:
					support = id
				continue
			if not obstacles.has(other.name):
				obstacles[other.name] = [tick, point]
		if point.y > 0.84:
			break
	assert_gt(before.y, 0.84)
	assert_false(support.is_empty(), "the returning pin made contact with its assigned tray")
	assert_lt(peak, 0.025)
	assert_true(obstacles.is_empty(), str(obstacles))


func test_a_fixed_guard_blocks_pickup_until_the_opening_is_clear() -> void:
	var guard := StaticBody3D.new()
	guard.collision_layer = PhysicsLayers.WORLD
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	# A short bar leaves enough room for the pin to turn around its
	# end. Span the feed so the approach really is blocked.
	box.size = Vector3(1.50, 0.19, 0.008)
	shape.shape = box
	guard.add_child(shape)
	var slot := deck._band_slot(0)
	guard.position = slot + Vector3(0.0, 0.04, -0.081)
	guard.position.x = deck._center_x
	add_child_autofree(guard)
	var pin := _drop(slot + Vector3(0.04, 0.10, 0.34), Basis(Vector3.BACK, -PI / 2.0))
	var blocked := false
	var closest := INF
	for tick: int in 480:
		await get_tree().physics_frame
		closest = minf(closest, pin.to_global(MID).z - guard.position.z)
		for hit: Dictionary in pin.contacts_at(pin.global_transform, SOLIDS):
			if hit.collider == guard:
				blocked = true
				break
	assert_true(blocked, "the loose body reached the guard")
	assert_true(pin.is_free() and not pin.freeze)
	assert_false(deck._on_path.has(pin), "no shovel can take a blocked pin")
	assert_gt(closest, 0.055, "the belly stays on the approach side of the guard")
	guard.collision_layer = 0
	await wait_physics_frames(450)
	assert_true(deck._on_path.get(pin, {}).has("lift_s"), "the next available shovel picks up this pin")
	# The shovel now picks up below sheet level and carries the pin
	# through the bottom bend before climbing the vertical run. Which
	# shovel takes it depends on where the pin lay, so count the climb
	# from here, at the chain's own speed.
	var climb := (0.05 - pin.to_global(MID).y) * ElevatorDrive.PULSE_INTERVAL_S / ElevatorDrive.FALLBACK_PITCH_M
	assert_true(await wait_until(func() -> bool: return pin.to_global(MID).y > 0.05, maxf(climb, 0.0) + 0.1), "the same pin resumes on a real shovel")
	assert_eq(pin.state, Pin.State.PATH)


func test_a_pin_waiting_against_an_obstruction_still_rolls_on_the_moving_belt() -> void:
	var guard := StaticBody3D.new()
	guard.collision_layer = PhysicsLayers.WORLD
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.47, 0.18, 0.01)
	shape.shape = box
	guard.add_child(shape)
	guard.position = deck._band_slot(0) + Vector3.BACK * 0.21
	add_child_autofree(guard)
	var axis := Basis(Vector3.BACK, PI / 2.0)
	var pin := deck.pins[0]
	pin.release_at(Transform3D(axis, guard.position + Vector3.BACK * 0.22 - axis * MID), Pin.State.PIT)
	pin.state = Pin.State.PIT
	var tip := pin.to_global(MID * 2.0)
	var peak := 0.0
	for tick: int in 75:
		await get_tree().physics_frame
		var next := pin.to_global(MID * 2.0)
		peak = maxf(peak, tip.distance_to(next))
		tip = next
	assert_lt(peak, 0.025, "rolling over the band cannot kick the head through the sheet")
	var before := pin.global_transform
	await wait_physics_frames(12)
	# The stop opposes forward travel. It leaves the pin free to
	# rock or slide sideways under the patch of moving fabric.
	assert_almost_eq(pin.to_global(MID).z, (before * MID).z, 0.002)
	# A skewed body can have its narrow end closer to the guard.
	# The belly must touch the guard without crossing its midplane.
	var belly := pin.to_global(Vector3.UP * Pin.PROFILE[5].x)
	var projected := Pin.PROFILE[5].y * sqrt(1.0 - pin.global_basis.y.z ** 2)
	assert_gt(belly.z - projected, guard.position.z)
	assert_lt(belly.z - projected, guard.position.z + box.size.z)
	var spin := pin.global_basis.get_rotation_quaternion().angle_to(before.basis.get_rotation_quaternion())
	assert_gt(spin * Pin.PROFILE[5].y, 0.5 * BallReturn.BAND_M_S * 0.1, "rolls at over half belt speed")
	guard.collision_layer = 0
	assert_true(await wait_until(func() -> bool: return pin.to_global(MID).z < guard.position.z, 0.35,
			"the same pin rolls past as soon as the guard clears"))
