extends GutTest
## Exercise the actual hand, view and interaction key on a mounted machine.
const MID := Vector3.UP * (Pin.HEIGHT_M * 0.5)
var center: BowlingCenter
var player: PlayerController
var hand: HandGrab
var deck: PinDeck
var pin: Pin


func before_each() -> void:
	ComponentRegistry.clear()
	center = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child_autofree(center)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	player = PlayerController.find(get_tree())
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	player.set_physics_process(false)
	player.global_position = Vector3(0, 0.02, -10)
	player.set_look(0.0, 0.0)
	hand = HandGrab.find(get_tree())
	deck = center.lane.deck
	pin = deck.free_distributor_pin()
	hand.take_pin(pin)
	TestPhysicsWorld.stage_grip(hand, hand.hold_transform())
	await wait_physics_frames(24)
	assert_same(hand.held, pin)


func after_each() -> void:
	Input.action_release(&"interact")
	Input.action_release(&"orbit")
	await wait_physics_frames(1)
	ComponentRegistry.clear()


func test_relocation_does_not_launch_a_pin_touching_the_old_grip() -> void:
	hand.set_physics_process(false)
	var grip := hand._item_transform()
	grip.basis = Basis.IDENTITY
	TestPhysicsWorld.stage_grip(hand, grip)
	await wait_physics_frames(3)
	var neighbor := deck.pins[0]
	neighbor.release_at(Transform3D(grip.basis, grip.origin + Vector3.RIGHT * 0.12 - MID))
	await wait_physics_frames(2)
	var before := neighbor.to_global(MID)
	var start := pin.to_global(MID)
	hand._update_grip(grip.translated(Vector3.RIGHT * 0.8))
	await wait_physics_frames(3)
	assert_lt(neighbor.to_global(MID).distance_to(before), 0.03)
	assert_false(pin.freeze)
	assert_lt(pin.to_global(MID).distance_to(start), 0.05, "the grip cannot jump through another pin")


func _right_button(down: bool) -> void:
	var button := InputEventMouseButton.new()
	button.button_index = MOUSE_BUTTON_RIGHT
	button.pressed = down
	button.position = get_viewport().get_visible_rect().get_center()
	get_viewport().push_input(button)


func _drag(pixels: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.button_mask = MOUSE_BUTTON_MASK_RIGHT
	motion.screen_relative = pixels
	motion.relative = pixels
	get_viewport().push_input(motion)


func _scroll(button: MouseButton, factor := 1.0) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = button
	event.factor = factor
	event.pressed = true
	event.position = get_viewport().get_visible_rect().get_center()
	get_viewport().push_input(event)
	event.pressed = false
	get_viewport().push_input(event)


func _distance() -> float:
	return player.eye.global_position.distance_to(pin.to_global(MID))


func _release_key() -> void:
	var key := InputEventKey.new()
	key.physical_keycode = KEY_E
	key.pressed = true
	get_viewport().push_input(key)
	key.pressed = false
	get_viewport().push_input(key)


func test_scroll_and_rotate_together_then_keep_the_selected_distance() -> void:
	var hud := UiRoot.find(get_tree()).panel("mechanic_hud") as MechanicHud
	assert_string_contains(hud.crosshair_view().prompt, "Scroll")
	var start := _distance()
	var axis := pin.global_basis.y
	var eye := player.eye.global_transform
	_right_button(true)
	_drag(Vector2(140, -30))
	_scroll(MOUSE_BUTTON_WHEEL_DOWN, 2.0)
	await wait_physics_frames(7)
	assert_lt(_distance(), start - 0.025, "pull while the turn is still underway")
	assert_gt(pin.global_basis.y.angle_to(axis), 0.15)
	await wait_physics_frames(14)
	var near := _distance()
	assert_almost_eq(near, start - 0.12, 0.003)
	_drag(Vector2(-65, 0))
	_scroll(MOUSE_BUTTON_WHEEL_UP)
	_scroll(MOUSE_BUTTON_WHEEL_UP)
	_scroll(MOUSE_BUTTON_WHEEL_UP)
	await wait_physics_frames(25)
	assert_almost_eq(_distance(), near + 0.18, 0.003)
	_right_button(false)
	await wait_physics_frames(32)
	assert_almost_eq(_distance(), start + 0.06, 0.003)
	assert_true(player.eye.global_transform.is_equal_approx(eye))
	_release_key()
	assert_true(pin.is_free())
	await wait_physics_frames(40)
	pin = deck.free_distributor_pin()
	hand.take_pin(pin)
	TestPhysicsWorld.stage_grip(hand, hand.hold_transform())
	await wait_physics_frames(25)
	assert_almost_eq(_distance(), start, 0.003, "new grip starts at normal reach")


func test_wheel_alone_accepts_partial_steps_and_stays_within_reach() -> void:
	var start := _distance()
	_scroll(MOUSE_BUTTON_WHEEL_UP, 0.5)
	await wait_physics_frames(16)
	assert_almost_eq(_distance(), start + 0.03, 0.002)
	_scroll(MOUSE_BUTTON_WHEEL_DOWN, 80.0)
	await wait_physics_frames(50)
	assert_gt(_distance(), Pin.HEIGHT_M * 0.5 + 0.05)
	assert_lt(_distance(), start - 0.15)
	_scroll(MOUSE_BUTTON_WHEEL_UP, 80.0)
	await wait_physics_frames(100)
	assert_gt(_distance(), start + 0.4)
	assert_lte(_distance(), InteractionSystem.HAND_REACH_M + 0.001)
	_scroll(MOUSE_BUTTON_WHEEL_DOWN)
	await wait_physics_frames(15)
	assert_lt(_distance(), InteractionSystem.HAND_REACH_M - 0.03)


func test_outward_scroll_during_a_long_pickup_cannot_extend_normal_carry() -> void:
	var start := _distance()
	var grip := hand._item_transform()
	grip.origin = player.eye.to_global(HandGrab.HOLD_OFFSET.normalized() * 1.7)
	TestPhysicsWorld.stage_grip(hand, grip)
	_right_button(true)
	_scroll(MOUSE_BUTTON_WHEEL_UP)
	await wait_physics_frames(4)
	assert_almost_eq(_distance(), 1.7, 0.002, "no jump when already beyond reach")
	_right_button(false)
	await wait_physics_frames(65)
	assert_almost_eq(_distance(), start, 0.01)


func test_close_up_keeps_zoom_and_trackpad_scrolling_works_after_exit() -> void:
	var rig := CameraRig.find(get_tree())
	assert_true(rig.focus_on(&"table.swing_shaft"))
	var zoom := rig.zoom
	var start := _distance()
	Input.action_press(&"orbit")
	_scroll(MOUSE_BUTTON_WHEEL_UP)
	Input.action_release(&"orbit")
	await wait_physics_frames(10)
	assert_lt(rig.zoom, zoom)
	assert_almost_eq(_distance(), start, 0.002)
	rig.release_focus()
	var pan := InputEventPanGesture.new()
	pan.delta = Vector2(0, 0.5)
	get_viewport().push_input(pan)
	await wait_physics_frames(10)
	assert_almost_eq(_distance(), start - 0.03, 0.002)


func test_a_rail_stops_the_pin_and_one_reverse_step_draws_it_clear() -> void:
	var rail := StaticBody3D.new()
	rail.collision_layer = PhysicsLayers.PIN_CONTACT
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.6, 0.6, 0.012)
	shape.shape = box
	rail.add_child(shape)
	center.add_child(rail)
	rail.global_position = player.eye.global_position + Vector3.FORWARD * 0.72
	await wait_physics_frames(3)
	var start := _distance()
	_right_button(true)
	_drag(Vector2(30, 0))
	_scroll(MOUSE_BUTTON_WHEEL_UP, 15.0)
	await wait_physics_frames(55)
	var stopped := _distance()
	assert_gt(stopped, start + 0.045)
	assert_lt(stopped, 0.72)
	assert_gte(hand._grip_sweep(hand._item_transform(), Vector3.ZERO, 0.0), 0.0)
	_scroll(MOUSE_BUTTON_WHEEL_DOWN)
	await wait_physics_frames(12)
	assert_lt(_distance(), stopped - 0.04, "no queued push through the rail")
	_release_key()
	_right_button(false)
	assert_false(hand.is_holding())
	assert_true(pin.is_free())


func test_drag_turns_a_held_pin_independently_and_the_next_grab_starts_neutral() -> void:
	var hud := UiRoot.find(get_tree()).panel("mechanic_hud") as MechanicHud
	assert_string_contains(hud.crosshair_view().prompt, "Rotate")
	var start := pin.global_basis.y
	var view := player.eye.global_transform
	_right_button(true)
	_drag(Vector2(135, 0))
	await wait_physics_frames(20)
	var turned := pin.global_basis.y
	assert_gt(absf(turned.z - start.z), 0.32, "turn the long axis into the opening")
	_drag(Vector2(0, -90))
	_right_button(false)
	await wait_physics_frames(30)
	assert_gt(pin.global_basis.y.y, turned.y + 0.2, "tilt persists when the button is released")
	assert_true(player.eye.global_transform.is_equal_approx(view))
	assert_true(hand.last_refusal.is_empty(), hand.last_refusal)
	var orientation := pin.global_basis
	_release_key()
	assert_false(hand.is_holding())
	assert_true(pin.global_basis.is_equal_approx(orientation))
	await wait_physics_frames(45)
	hand.take_pin(deck.free_distributor_pin())
	TestPhysicsWorld.stage_grip(hand, hand.hold_transform())
	await wait_physics_frames(30)
	assert_lt(hand.held.global_basis.y.angle_to(start), 0.01)


func test_lost_mouse_release_does_not_leave_the_pin_pivoting_in_place() -> void:
	_right_button(true)
	_drag(Vector2(60, 0))
	await wait_physics_frames(10)
	# The player can switch windows and release the button outside the game.
	hand.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	var start := pin.global_position
	player.global_position.x += 0.35
	await wait_physics_frames(24)
	assert_gt(pin.global_position.x, start.x + 0.25)
	_release_key()
	assert_true(pin.is_free())


func test_obstructed_eye_cannot_trap_the_grip_or_allow_a_throw() -> void:
	var wall := StaticBody3D.new()
	wall.collision_layer = PhysicsLayers.PIN_CONTACT
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.6, 0.5, 0.01)
	shape.shape = box
	wall.add_child(shape)
	center.add_child(wall)
	wall.global_position = player.eye.global_position + Vector3.FORWARD * 0.03
	await wait_physics_frames(3)
	assert_lt(hand._grip_reach(hand._item_transform()), 0.0)
	assert_false(hand.toss(), "guard clearance still limits a throw")
	var before := pin.global_basis.y
	_right_button(true)
	_drag(Vector2(100, 0))
	await wait_physics_frames(12)
	_right_button(false)
	assert_gt(pin.global_basis.y.angle_to(before), 0.2, "the actual pin has room to turn")
	var grip := pin.global_transform
	var velocity := pin.linear_velocity
	var spin := pin.angular_velocity
	_release_key()
	assert_false(hand.is_holding(), hand.last_refusal)
	assert_true(pin.is_free())
	assert_true(pin.global_transform.is_equal_approx(grip))
	assert_eq(pin.linear_velocity, velocity)
	assert_eq(pin.angular_velocity, spin)
	assert_eq(pin.collision_mask, Pin.SERVICE_MASK)


func test_release_at_the_lip_restores_contact_without_moving_the_pin() -> void:
	# A hand can be in contact with the moving sheet when E is pressed.
	var grip := Transform3D(Basis(Vector3.BACK, PI / 2), deck._band_slot(1) + Vector3.DOWN * 0.002)
	TestPhysicsWorld.stage_grip(hand, grip)
	assert_lt(hand._grip_sweep(grip, Vector3.ZERO, 0.0), 0.0)
	assert_false(hand.toss())
	_release_key()
	assert_false(hand.is_holding(), hand.last_refusal)
	assert_true(pin.is_free())
	assert_false(pin.freeze)
	assert_true(pin.to_global(MID).is_equal_approx(grip.origin))
	assert_eq(pin.linear_velocity, Vector3.ZERO)
	assert_eq(pin.angular_velocity, Vector3.ZERO)
	assert_eq(pin.collision_layer, PhysicsLayers.PINS)
	assert_eq(deck.pins.size(), 22)


func test_turn_a_pin_resting_on_the_entry_belt_without_forcing_it_through() -> void:
	var grip := Transform3D(Basis(Vector3.BACK, PI / 2), deck._band_slot(0) + Vector3.DOWN * 0.0015)
	TestPhysicsWorld.stage_grip(hand, grip)
	assert_lt(hand._grip_sweep(grip, Vector3.ZERO, 0.0), 0.0)
	_right_button(true)
	_drag(Vector2(78, -48))
	var previous := grip.origin
	for tick: int in 22:
		await get_tree().physics_frame
		var at := pin.to_global(MID)
		assert_lt(at.distance_to(previous), HandGrab.PIN_SPEED_M_S / 120.0 + 0.0001)
		previous = at
	assert_gt(pin.global_basis.y.angle_to(grip.basis.y), 0.2, "lift the belly to make room to pivot")
	assert_gt(previous.y, grip.origin.y)
	assert_gte(hand._grip_sweep(hand._item_transform(), Vector3.ZERO, 0.0), 0.0)
	_right_button(false)
	_release_key()
	assert_true(pin.is_free())


## A pin that lags a metre behind, as after a long pull out of a jam. The
## hand brakes for the end of the way, not again for every single step.
## In these three tests the distances and ticks are found by trial. A few
## millimetres and 0.1 m/s are chosen to mean "at rest".
func test_a_long_pull_reaches_the_hands_full_speed_and_stops_in_the_palm() -> void:
	var goal := hand.hold_transform()
	var toward := (player.eye.global_position - goal.origin).normalized()
	TestPhysicsWorld.stage_grip(hand, goal.translated(-toward))
	var top := 0.0
	for tick: int in 60:
		await get_tree().physics_frame
		top = maxf(top, pin.linear_velocity.length())
		assert_gt((goal.origin - pin.to_global(MID)).dot(toward), -0.001, "no overshoot past the palm")
	assert_almost_eq(top, HandGrab.PIN_SPEED_M_S, 0.05)
	assert_lt(pin.to_global(MID).distance_to(goal.origin), 0.005)


## The hand sees a closed guard from afar. The pin comes to rest there and
## does not spring back off the steel.
func test_a_long_pull_brakes_before_a_guard(distance: float = use_parameters([0.40, 0.45, 0.50])) -> void:
	var goal := hand.hold_transform()
	var toward := (player.eye.global_position - goal.origin).normalized()
	var guard := StaticBody3D.new()
	guard.collision_layer = PhysicsLayers.PIN_CONTACT
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.8, 0.8, 0.01)
	shape.shape = box
	guard.add_child(shape)
	center.add_child(guard)
	guard.global_transform = Transform3D(Basis.looking_at(toward), goal.origin - toward * distance)
	TestPhysicsWorld.stage_grip(hand, goal.translated(-toward * 1.4))
	hand._pulling_pin = true
	var top := 0.0
	var back := 0.0
	for tick: int in 60:
		await get_tree().physics_frame
		var speed := pin.linear_velocity.dot(toward)
		top = maxf(top, speed)
		back = maxf(back, -speed)
	assert_almost_eq(top, HandGrab.PIN_SPEED_M_S, 0.05)
	assert_lt(back, 0.1, "no rebound")
	assert_between((goal.origin - pin.to_global(MID)).dot(toward), distance, distance + 0.1, "at rest against the guard")


## The mechanic can jog with a pin in the hand. It stays in front of them,
## only as far behind the palm as the eased grip always is at that speed.
func test_a_carried_pin_keeps_up_with_a_jog() -> void:
	var step := PlayerController.SPRINT_SPEED * get_physics_process_delta_time()
	for tick: int in 90:
		player.global_position.z -= step
		await get_tree().physics_frame
	var lag := step / (1.0 - exp(-HandGrab.FOLLOW_RATE * get_physics_process_delta_time()))
	assert_lt(pin.to_global(MID).distance_to(hand.hold_transform().origin), lag)
