extends GutTest
## The impulse between two free pins on the moving upper cords is a
## contact between their actual contour sections.
const MID := Vector3.UP * Pin.HEIGHT_M * 0.5
var deck: PinDeck
var previous: StringName


func before_each() -> void:
	# The feed cords run on here. With a rack waiting they rest while a pin clears the head bow.
	PinDeck.loads_early = true
	previous = Config.game_mode
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	var hall := BowlingLane.new()
	TestPhysicsWorld.mount(self, hall)
	await wait_physics_frames(6)
	hall.controller.clock_running = true
	deck = hall.deck


func after_each() -> void:
	PinDeck.loads_early = false
	Config.set_game_mode(previous)
	ComponentRegistry.clear()


func _place(index: int, distance: float, speed: float, side: float) -> Pin:
	var pin := deck.pins[index]
	var center := deck._path_points[deck._shark_index] + Vector3(side, 0.0, distance)
	var skew := -0.045 if side > PinDeck.INNER_BELT_X else 0.0
	var axis := Basis(Vector3.UP, skew) * Basis(Vector3.RIGHT, -PI * 0.5)
	pin.spot = 0
	pin.release_at(Transform3D(axis, center - axis * MID), Pin.State.DISTRIBUTOR)
	pin.linear_velocity = Vector3.BACK * speed
	return pin


func _strike(rear: Pin, front: Pin) -> bool:
	for tick: int in 8:
		await get_tree().physics_frame
		if rear.get_colliding_bodies().has(front):
			return true
	return false


## The engine also lists a pin that is still up to 20 mm away (Jolt's speculative contacts), and a
## full list can leave out one that touches. So the space between the two pins is measured.
func _meets(rear: Pin, front: Pin) -> bool:
	return rear.contacts_at(rear.global_transform, PhysicsLayers.PINS, 0.002).any(
		func(hit: Dictionary) -> bool: return hit.collider == front)


func test_follower_transfers_momentum_before_belt_traction_recovers() -> void:
	var rear := _place(0, 0.175, 1.3, PinDeck.INNER_BELT_X)
	var front := _place(1, 0.175 + Pin.HEIGHT_M + 0.009, 0.0, PinDeck.INNER_BELT_X)
	assert_true(await _strike(rear, front))
	assert_gt(front.linear_velocity.z, 0.4, "the stationary leader receives a forward impulse")
	assert_lt(rear.linear_velocity.z, 0.9, "the follower loses speed")
	assert_gt(rear.linear_velocity.z, 0.05, "the collision is not a hard stop")
	var before := front.to_global(MID)
	await get_tree().physics_frame
	assert_gt(front.to_global(MID).z - before.z, 0.003)
	await wait_physics_frames(4)
	assert_false(rear.get_colliding_bodies().has(front))


func test_glancing_contact_changes_heading_and_lets_the_front_pin_pull_away() -> void:
	var rear := _place(0, 0.175, 1.3, PinDeck.INNER_BELT_X)
	var front := _place(1, 0.175 + Pin.HEIGHT_M + 0.009, 0.0, PinDeck.INNER_BELT_X + 0.015)
	assert_true(await _strike(rear, front))
	assert_gt(front.linear_velocity.z, 0.05)
	var heading := front.global_basis.y
	var initial := front.to_global(MID)
	await wait_physics_frames(7)
	assert_gt(front.global_basis.y.angle_to(heading), 0.01)
	assert_gt(front.to_global(MID).x, initial.x)
	assert_gt(front.to_global(MID).z, initial.z + 0.01)


func test_contact_while_approaching_the_distributor_still_pushes_another_belt_pin() -> void:
	var rear := _place(0, 0.105, 1.3, PinDeck.INNER_BELT_X)
	var front := _place(1, 0.105 + Pin.HEIGHT_M + 0.009, 0.0, PinDeck.INNER_BELT_X)
	deck._queue_upper_return(rear, rear.to_global(MID), true)
	assert_true(await _strike(rear, front))
	assert_gt(front.linear_velocity.z, 0.25)
	await wait_physics_frames(4)
	assert_false(rear.get_colliding_bodies().has(front), "the front pin gets away")
	# The cords pull on every contact that a pin reports (Pin.CONTACTS), so the rear pin is soon up
	# to speed again and gains on the front one, which slows down at its bow.
	var met := -1
	for tick: int in 8:
		await get_tree().physics_frame
		if met < 0 and _meets(rear, front):
			met = tick
	assert_eq(met, -1, "the pins stay apart")
	assert_eq(rear.state, Pin.State.DISTRIBUTOR)
	assert_false(rear.freeze)


func test_clearance_at_the_neck_does_not_jam_crossing_pins() -> void:
	var rear := _place(0, 0.175, 1.3, PinDeck.INNER_BELT_X)
	# Clear the bows so the only possible impact is between these two pins.
	rear.global_position += Vector3.UP * 0.65
	var front := deck.pins[1]
	var crossing := Basis(Vector3.BACK, PI * 0.5)
	var neck := rear.to_global(Vector3.UP * Pin.PROFILE[10].x)
	var base := neck + Vector3.UP * 0.095 - crossing.y * Pin.PROFILE[5].x
	front.release_at(Transform3D(crossing, base), Pin.State.DISTRIBUTOR)
	front.spot = 0
	var start := rear.to_global(MID)
	await get_tree().physics_frame
	assert_true(rear.contacts_at(rear.global_transform, PhysicsLayers.PINS, 0.002).any(
		func(hit: Dictionary) -> bool: return hit.collider == front), "broad hull covers the neck")
	# A speculative contact has no effect until the contours meet.
	assert_almost_eq(rear.linear_velocity.z, 1.3, 0.002)
	assert_almost_eq(front.angular_velocity.length(), 0.0, 0.00001)
	assert_gt(rear.to_global(MID).z - start.z, 0.008)
	assert_almost_eq(front.linear_velocity.z, 0.0, 0.00001)
