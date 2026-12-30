extends GutTest

const LooseSockReturn := preload("res://scripts/bowling/loose_sock_return.gd")

var hall: BowlingCenter
var deck: PinDeck


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	hall = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child_autofree(hall)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	hall.controls.set_stop_run(false)
	deck = hall.lane.deck


func after_each() -> void:
	await wait_physics_frames(1)
	ComponentRegistry.clear()


func _aligned(side: float) -> RigidBody3D:
	var pin := StuckObject.build_debris("pin")
	pin.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	pin.freeze = true
	hall.lane.add_child(pin)
	pin.global_transform = deck.sock_entry(side).translated_local(Vector3.UP * Pin.HEIGHT_M * 0.5)
	return pin


func test_loose_pin_returns_to_the_band_as_debris_with_the_drive_stopped(side: Variant = use_parameters([-1.0, 1.0])) -> void:
	var pin := _aligned(side)
	pin.collision_layer = PhysicsLayers.HELD_PIN
	assert_true(LooseSockReturn.available(pin, deck, side))
	pin.collision_layer = PhysicsLayers.LOOSE
	assert_true(LooseSockReturn.start(pin, deck, side))
	assert_false(LooseSockReturn.start(pin, deck, side), "cannot release an already falling pin")
	assert_false(pin.freeze)
	pin.max_contacts_reported = 12
	var passed := false
	var touched := false
	var sleeve := deck._chute.get_node("OverflowSockLeft" if side < 0.0 else "OverflowSockRight")

	var previous := pin.global_position
	var max_step := 0.0
	for tick: int in 150:
		await get_tree().physics_frame
		max_step = maxf(max_step, previous.distance_to(pin.global_position))
		previous = pin.global_position
		if previous.y > 0.2 and previous.y < 0.4 and previous.x * side > 0.3:
			passed = true
		var state := PhysicsServer3D.body_get_direct_state(pin.get_rid())
		for i: int in state.get_contact_count():
			if sleeve.is_ancestor_of(state.get_contact_collider_object(i)):
				touched = true
		assert_false(pin.freeze)
		if previous.y < -0.18:
			break
	assert_true(passed)
	assert_true(touched, "the rigid body contacts the sleeve wall")
	assert_lt(max_step, 0.05)
	assert_false(pin.freeze)
	assert_lt(pin.global_position.y, -0.18)
	await wait_physics_frames(60)
	assert_between(pin.global_position.y, deck._band_y, deck._band_y + 0.09)
	assert_eq(pin.collision_layer, PhysicsLayers.LOOSE)
	assert_eq(pin.collision_mask, Pin.SERVICE_MASK)
	assert_true(pin.is_in_group(StuckObject.DEBRIS_GROUP))
	assert_eq(deck.pins.size(), 22)
	assert_eq(deck.pins_on_path(), 0)


func test_rejects_tools_balls_and_invalid_sides() -> void:
	var pin := _aligned(1.0)
	for kind: String in ["tool", "ball"]:
		var object := StuckObject.build_debris(kind)
		hall.lane.add_child(object)
		assert_false(LooseSockReturn.available(object, deck, -1.0))
	assert_false(LooseSockReturn.available(pin, deck, 0.0))
	assert_false(LooseSockReturn.start(pin, deck, -1.0), "cannot jump between chutes")


func test_blocked_entry_and_downstream_contact_preserve_the_loose_pin() -> void:
	var pin := _aligned(1.0)
	pin.position.y += 0.1
	assert_false(LooseSockReturn.start(pin, deck, 1.0), "an unaligned pin stays in place")
	pin.position.y -= 0.1
	var plug := _aligned(1.0)
	await wait_physics_frames(2)
	assert_false(LooseSockReturn.available(pin, deck, 1.0))
	assert_false(LooseSockReturn.start(pin, deck, 1.0))
	var sleeve := deck._chute.get_node("OverflowSockRight") as MeshInstance3D
	# The crown of the obstruction is below the clamp. The incoming
	# belly enters the tube before its base strikes the lodged pin.
	plug.global_transform = sleeve.global_transform.translated_local(Vector3.DOWN * 0.16)
	pin.max_contacts_reported = 16
	await wait_physics_frames(2)
	assert_true(LooseSockReturn.start(pin, deck, 1.0))
	var touched := false
	for tick: int in 100:
		await get_tree().physics_frame
		var state := PhysicsServer3D.body_get_direct_state(pin.get_rid())
		for i: int in state.get_contact_count():
			if state.get_contact_collider_object(i) == plug:
				touched = true
	assert_true(touched)
	assert_false(pin.freeze)
	var stopped := pin.global_position
	assert_gt(stopped.y, sleeve.global_position.y)
	assert_lt(stopped.y, deck.sock_entry(1.0).origin.y + Pin.HEIGHT_M * 0.5)
	await wait_physics_frames(50)
	assert_gt(pin.global_position.y, sleeve.global_position.y)
	plug.queue_free()
	await wait_physics_frames(200)
	assert_false(pin.freeze)
	assert_lt(pin.global_position.y, -0.18)


func test_grabbing_a_pin_in_the_sleeve_and_reset_both_end_the_return() -> void:
	var pin := _aligned(-1.0)
	assert_true(LooseSockReturn.start(pin, deck, -1.0))
	await wait_physics_frames(12)
	var hand := HandGrab.find(get_tree())
	assert_eq(hand.grab({"collider": pin}), "")
	await wait_physics_frames(12)
	assert_eq(hand.held, pin)
	assert_eq(pin.collision_layer, PhysicsLayers.HELD_PIN)
	assert_false(pin.freeze)
	assert_ne(pin.collision_mask & PhysicsLayers.WORLD, 0)
	assert_false(LooseSockReturn.start(pin, deck, -1.0), "the hand owns this body until released")
	var other := _aligned(1.0)
	assert_true(LooseSockReturn.start(other, deck, 1.0))
	await wait_physics_frames(12)
	hall.lane.controller.start_lane(321, Config.MODE_FREE_BOWLING)
	await wait_physics_frames(3)
	assert_false(is_instance_valid(pin))
	assert_false(is_instance_valid(other))
	assert_eq(deck.pins.size(), 22)
