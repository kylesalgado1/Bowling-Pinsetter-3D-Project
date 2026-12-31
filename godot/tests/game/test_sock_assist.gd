extends GutTest
## Main scene, real mechanic controls. Stand near the distributor with the
## crosshair pointed away from the chute, including on a stopped machine.

var hall: BowlingCenter
var hand: HandGrab
var player: PlayerController
var hud: MechanicHud
var lane: LaneController
var _seed: int


func before_each() -> void:
	_seed = Config.rng_seed
	ComponentRegistry.clear()
	hall = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child_autofree(hall)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	hand = HandGrab.find(get_tree())
	player = PlayerController.find(get_tree())
	hud = UiRoot.find(get_tree()).panel("mechanic_hud")
	lane = hall.lane.controller
	assert_eq(hall.session.start(Config.MODE_SANDBOX, &"beginner", 517), "")
	lane.clock_running = false
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")


func after_each() -> void:
	Input.action_release(&"crouch")
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	Config.set_assistance_level(&"beginner")
	Config.rng_seed = _seed


func _stand(deck: PinDeck, side: float) -> void:
	# A vertical ray through the drop slot finds the shaft below the
	# distributor. Start above the slot so the capsule lands on its rim.
	var x := deck.spots[1].origin.x + side * 0.15
	player.global_position = Vector3(x, PinDeck.BELT_TOP + PinDeck.PIN_RADIUS_M, -19.15)
	player.velocity = Vector3.ZERO
	player.set_look(PI, 0.0)
	await wait_physics_frames(40)
	assert_true(player.is_on_floor())
	assert_almost_eq(player.global_position.x, x, 0.01, "standing on the requested side")


func _press_q() -> void:
	var event := InputEventKey.new()
	event.physical_keycode = KEY_Q
	await _press(event)


func _right_click() -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_RIGHT
	event.position = get_viewport().get_visible_rect().get_center()
	await _press(event)


func _press(event: InputEvent) -> void:
	event.pressed = true
	Input.parse_input_event(event)
	await wait_process_frames(2)
	event.pressed = false
	Input.parse_input_event(event)
	await wait_physics_frames(2)


func test_right_click_guides_the_same_pin_and_reserves_close_up_for_orbit() -> void:
	var deck := hall.lane.deck
	await _stand(deck, 1.0)
	var pin := deck.free_distributor_pin()
	hand.take_pin(pin)
	await wait_physics_frames(10)
	assert_string_contains(hud.crosshair_view().prompt, "Right-click")
	var rig := CameraRig.find(get_tree())
	assert_true(rig.focus_on(&"table.swing_shaft"))
	assert_false(hud.crosshair_view().prompt.contains("Right-click"))
	await _right_click()
	assert_true(rig.is_focusing())
	assert_false(hand.sock_offer().get("active", false), "orbit doesn't feed the pin")
	rig.release_focus()
	await _right_click()
	assert_true(hand.sock_offer().get("active", false), hand.last_refusal)
	await _right_click()
	assert_false(hand.sock_offer().get("active", false), "a second click cancels")
	assert_same(hand.held, pin)
	await _right_click()
	assert_true(await wait_until(func() -> bool: return pin.global_position.y < -0.16, 3.0), hand.last_refusal)
	assert_false(hand.is_holding())
	assert_eq(deck.pins.size(), 22)


func test_scrolling_while_holding_right_mouse_near_a_sock_does_not_feed_it() -> void:
	var pin := hall.lane.deck.free_distributor_pin()
	await _stand(hall.lane.deck, 1.0)
	hand.take_pin(pin)
	await wait_physics_frames(20)
	assert_false(hand.sock_offer().is_empty())
	var right := InputEventMouseButton.new()
	right.button_index = MOUSE_BUTTON_RIGHT
	right.pressed = true
	get_viewport().push_input(right)
	var wheel := InputEventMouseButton.new()
	wheel.button_index = MOUSE_BUTTON_WHEEL_DOWN
	wheel.button_mask = MOUSE_BUTTON_MASK_RIGHT
	wheel.pressed = true
	get_viewport().push_input(wheel)
	right.pressed = false
	get_viewport().push_input(right)
	await wait_physics_frames(12)
	assert_false(hand.sock_offer().get("active", false))
	assert_same(hand.held, pin)
	await _right_click()
	assert_true(hand.sock_offer().get("active", false))


func test_sock_controls_cannot_pull_a_ball_from_the_open_accelerator() -> void:
	assert_true(lane.machine_pair(1).inject_variant(0, "BA", "ball_in_accelerator"))
	hall.controls.set_stop_run(false)
	hall.controls.set_partner_stop_run(false)
	var ladder := RearLadder.for_gap(get_tree(), 1)
	assert_eq(ladder.place_at(Vector3(-0.7, ladder.base_y, -22.4), PI / 2), "")
	player.global_position = Vector3(ladder.center_x(), ladder.base_y + 0.02, -21.05)
	player.set_look(PI, 0.0)
	Input.action_press(&"crouch")
	await wait_physics_frames(52)
	var door := ComponentRegistry.world_aabb(ComponentRegistry.mounted_id(AcceleratorJam.DOOR, 1)).get_center()
	var delta := door - player.eye.global_position
	player.set_look(atan2(-delta.x, -delta.z), atan2(delta.y, Vector2(delta.x, delta.z).length()))
	await wait_physics_frames(4)
	var operate := InputEventAction.new()
	operate.action = &"operate_machine"
	await _press(operate)
	await wait_physics_frames(36)
	var service := lane.accelerator
	var ball := service.door_target() as BowlingBall
	assert_not_null(ball)
	assert_true(service.door_open())
	assert_string_contains(hud.crosshair_view().prompt, "left mouse")
	assert_false(hud.crosshair_view().prompt.contains("[Q]"))
	await _right_click()
	assert_false(hand.is_holding())
	await _press_q()
	assert_false(hand.is_holding(), "Q is reserved for feeding pins")
	assert_true(service.door_open())
	assert_same(service.door_target(), ball)
	assert_true(service.lodged(ball))


func test_q_places_a_pin_base_first_without_aiming(number: Variant = use_parameters([1, 2, 3, 4])) -> void:
	var deck := lane.machine_view(number).deck
	var side := -1.0 if number % 2 else 1.0
	await _stand(deck, side)
	var pin := deck.free_distributor_pin()
	assert_not_null(pin)
	hand.take_pin(pin)
	await wait_physics_frames(8)
	assert_string_contains(hud.crosshair_view().prompt, "sock")
	assert_string_contains(hud.crosshair_view().prompt, "[Q]")
	assert_lt((-player.eye.global_basis.z).dot(player.eye.global_position.direction_to(deck._chute.global_position)), 0.1)
	var prev := pin.global_transform * (Vector3.UP * Pin.HEIGHT_M * 0.5)
	await _press_q()
	var inside := false
	var on_band := false
	var released := false
	var highest := prev.y
	var longest_reach := 0.0
	var worst_step := 0.0
	for tick: int in 320:
		await get_tree().physics_frame
		var center := pin.global_transform * (Vector3.UP * Pin.HEIGHT_M * 0.5)
		if tick > 0:
			worst_step = maxf(worst_step, center.distance_to(prev))
		prev = center
		if hand.is_holding():
			highest = maxf(highest, center.y)
			longest_reach = maxf(longest_reach, player.hands.hold_point.length())
		elif not released:
			released = true
			assert_lt(pin.linear_velocity.length(), 0.15, "gravity takes over from a resting grip")
		if center.y > 0.4 and center.y < 0.6:
			inside = true
			assert_gt((center.x - deck.spots[1].origin.x) * side, 0.28)
			assert_gt(pin.global_basis.y.y, 0.9)
			assert_eq(pin.state, Pin.State.PIT)
			assert_false(pin.freeze)
		if center.y < -0.16:
			on_band = true
			break
	assert_true(inside, "same pin passes through the near sleeve. " + hand.last_refusal)
	assert_true(on_band, "pin reaches lower belt")
	assert_lte(highest, PinDeck.BELT_TOP + Pin.HEIGHT_M, "no detour up to the camera")
	assert_lte(longest_reach, HandGrab.PULL_VIEW_REACH_M + 0.001)
	assert_lt(worst_step, 0.05)
	assert_false(hand.is_holding())
	assert_eq(deck.pins.size(), 22)


func test_an_upright_pin_at_the_mouth_never_lifts_before_release() -> void:
	var deck := hall.lane.deck
	await _stand(deck, 1.0)
	var pin := deck.free_distributor_pin()
	hand.take_elevator_pin(pin)
	var start := deck.sock_entry(1.0).translated(Vector3.UP * 0.06)
	start.basis = Basis(Vector3.UP, 0.4)
	pin.place(start)
	hand.toggle_sock()
	var highest := start.origin.y
	for tick: int in 30:
		await get_tree().physics_frame
		highest = maxf(highest, pin.global_position.y)
		if not hand.is_holding():
			break
	assert_almost_eq(highest, start.origin.y, 0.001)
	assert_false(hand.is_holding(), hand.last_refusal)
	assert_false(pin.freeze)


func test_distant_q_does_not_move_pin_or_replace_ordinary_drop() -> void:
	var pin := hall.lane.deck.free_distributor_pin()
	player.global_position = Vector3(0.0, 0.02, -10.0)
	player.set_look(0.0, 0.0)
	hand.take_pin(pin)
	TestPhysicsWorld.stage_grip(hand, hand.hold_transform())
	await wait_physics_frames(15)
	var at := pin.global_position
	await _press_q()
	assert_same(hand.held, pin)
	assert_lt(at.distance_to(pin.global_position), 0.03)
	assert_true(hand.drop(), hand.last_refusal)
	assert_true(pin.is_free())


func test_can_feed_both_el_pins_without_restarting_the_lane() -> void:
	assert_eq(hall.session.start(Config.MODE_MECHANIC_TRAINING, &"beginner", 298, "EL"), "")
	lane.clock_running = false
	lane.advance_clock(5.0)
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	var deck := hall.lane.deck
	await _stand(deck, 1.0)
	assert_eq(lane.displayed_code(), "EL")
	var marks := hud.get_node("MachineMarkers")
	assert_eq(marks.get("targets").size(), 2)
	for left: int in [1, 0]:
		var pin := hall.lane.view.shark.jam_pin(&"shark.pin_guide")
		assert_not_null(pin)
		if pin == null:
			return
		var delta := pin.global_transform * (Vector3.UP * Pin.HEIGHT_M * 0.5) - player.eye.global_position
		player.set_look(atan2(-delta.x, -delta.z), atan2(delta.y, Vector2(delta.x, delta.z).length()))
		await wait_physics_frames(4)
		var interact := InputEventAction.new()
		interact.action = &"interact"
		interact.pressed = true
		Input.parse_input_event(interact)
		await wait_process_frames(2)
		interact.pressed = false
		Input.parse_input_event(interact)
		assert_same(hand.held, pin)
		await _press_q()
		assert_true(await wait_until(func() -> bool: return not hand.is_holding(), 2.0), hand.last_refusal)
		assert_eq(marks.get("targets").size(), left, "only the pin still at the shark is marked")
		assert_true(await wait_until(func() -> bool: return pin.global_position.y < 0.0, 1.5), "through the sleeve with no drive")
		assert_eq(deck.shark_pins().size(), left)
		assert_false(lane.elevator_turning())
	assert_eq(lane.verification_status(), &"pending")
	assert_eq(deck.pins.size(), 22)
	assert_eq(hall.controls.operate(OperatorControls.SET_PINS), "")
	assert_eq(lane.verification_status(), &"passed")


func test_centered_prop_can_be_fed_and_stays_out_of_inventory() -> void:
	var deck := lane.machine_view(2).deck
	await _stand(deck, 1.0)
	var body := StuckObject.build_debris("pin")
	hall.add_child(body)
	body.global_position = player.eye.global_position
	assert_eq(hand.grab({"collider": body}), "")
	await wait_physics_frames(10)
	var button := InputEventJoypadButton.new()
	button.button_index = JOY_BUTTON_X
	button.pressed = true
	Input.parse_input_event(button)
	await wait_process_frames(2)
	button.pressed = false
	Input.parse_input_event(button)
	assert_true(await wait_until(func() -> bool: return not hand.is_holding(), 2.0), hand.last_refusal)
	assert_true(await wait_until(func() -> bool: return not body.freeze, 2.0))
	assert_almost_eq(body.global_position.x, deck.sock_entry(1.0).origin.x, 0.02, "over the near sock")
	assert_true(await wait_until(func() -> bool: return body.global_position.y < 0.0, 1.5))
	assert_eq(deck.pins.size(), 22)
	assert_eq(body.collision_layer, PhysicsLayers.LOOSE)


func test_cancel_or_block_keeps_the_pin_in_hand() -> void:
	var deck := hall.lane.deck
	await _stand(deck, 1.0)
	var pin := deck.free_distributor_pin()
	hand.take_pin(pin)
	TestPhysicsWorld.stage_grip(hand, hand.hold_transform())
	await wait_physics_frames(10)
	await _press_q()
	assert_string_contains(hud.crosshair_view().prompt, "Cancel")
	await _press_q()
	assert_true(await wait_until(func() -> bool: return pin.global_position.y > 2.0, 1.5, "raised to the normal carry after cancelling"))
	assert_same(hand.held, pin)
	assert_false(hud.crosshair_view().prompt.contains("Cancel"))
	var obstacle := StaticBody3D.new()
	obstacle.collision_layer = PhysicsLayers.PIN_CONTACT
	var shape := CollisionShape3D.new()
	var plate := BoxShape3D.new()
	plate.size = Vector3(1.8, 0.04, 1.8)
	shape.shape = plate
	obstacle.add_child(shape)
	hall.add_child(obstacle)
	obstacle.global_position = deck.sock_entry(1.0).origin + Vector3.UP * 0.16
	await wait_physics_frames(2)
	await _press_q()
	assert_same(hand.held, pin)
	assert_string_contains(hand.last_refusal, "blocked")
	# The mouth is clear but a thin horizontal panel now crosses the reach.
	obstacle.global_position.y = 1.52
	await wait_physics_frames(2)
	await _press_q()
	var lowest := INF
	for tick: int in 165:
		await get_tree().physics_frame
		lowest = minf(lowest, pin.global_position.y)
	assert_gt(lowest, obstacle.global_position.y)
	assert_same(hand.held, pin)
	assert_string_contains(hand.last_refusal, "blocked")
	obstacle.queue_free()
	await wait_physics_frames(30)
	await _press_q()
	assert_true(await wait_until(func() -> bool: return not hand.is_holding(), 2.0), hand.last_refusal)
