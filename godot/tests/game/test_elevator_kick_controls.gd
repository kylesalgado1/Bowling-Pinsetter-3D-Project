extends GutTest
## Aim from the service grating through the actual rear openings.

var hall: BowlingCenter
var player: PlayerController
var interaction: InteractionSystem
var hand: HandGrab
var hud: MechanicHud
var previous_mode: StringName
var previous_level: StringName


func before_each() -> void:
	await get_tree().physics_frame
	ComponentRegistry.clear()
	previous_mode = Config.game_mode
	previous_level = Config.assistance_level
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	hall = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child_autofree(hall)
	TestPhysicsWorld.load_tables(hall.lane)
	await wait_physics_frames(3)
	var ui := UiRoot.find(get_tree())
	ui.close_all()
	hud = ui.panel("mechanic_hud") as MechanicHud
	player = PlayerController.find(get_tree())
	interaction = InteractionSystem.find(get_tree())
	hand = HandGrab.find(get_tree())
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")


func after_each() -> void:
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(previous_mode)
	Config.set_assistance_level(previous_level)


func _aim(number: int, side: int, distance := 0.90) -> void:
	var deck := hall.lane.controller.machine_view(number).deck
	var center := PinDeck.DEFLECTOR_INNER.lerp(PinDeck.DEFLECTOR_OUTER, 0.5)
	center.x *= side
	await _aim_at(number, deck.spots[1].origin + center, distance)
	assert_eq(interaction.hovered_id, ComponentRegistry.mounted_id(PinDeck.ELEVATOR, number))


func _aim_board(number: int, distance := 0.78) -> void:
	# The outside opening gives a clear view past the elevator guard.
	var id := ComponentRegistry.mounted_id(PairReturn.PIT_BOARD, number)
	var pivot := ComponentRegistry.node_of(id).global_position
	await _aim_at(number, pivot + Vector3(-0.54 if number % 2 else 0.54, -0.74, 0.031), distance)
	assert_eq(interaction.hovered_id, id)


func _aim_at(number: int, center: Vector3, distance: float) -> void:
	var grate := ComponentRegistry.world_aabb(&"lane.mechanic_walkway" if number <= 2 else &"lane.mechanic_walkway@3")
	player.global_position = Vector3(center.x, grate.end.y + 0.02, center.z - distance)
	player.velocity = Vector3.ZERO
	await wait_physics_frames(18)
	var to := center - player.eye.global_position
	player.set_look(atan2(-to.x, -to.z), atan2(to.y, Vector2(to.x, to.z).length()))
	await wait_physics_frames(3)
	assert_true(player.is_on_floor())


func _send_action(action: StringName) -> void:
	var event := InputEventAction.new()
	event.action = action
	event.pressed = true
	get_viewport().push_input(event)
	event.pressed = false
	get_viewport().push_input(event)


func _press(action := &"operate_machine") -> void:
	_send_action(action)
	await wait_physics_frames(2)


func test_both_red_plates_in_each_lane_share_the_real_ray_with_the_prompt() -> void:
	for number: int in range(1, 5):
		for side: int in [-1, 1]:
			await _aim(number, side)
			var plate := interaction.kick_target(interaction.hovered_hit, hand)
			assert_same(plate.get("deck"), hall.lane.controller.machine_view(number).deck)
			assert_eq(plate.get("side"), side)
			assert_string_contains(hud.prompt_label.text, "Kick red plate")
			assert_string_contains(hud.control_title.text, "Lane %02d" % number)
			# The cover and the rest of the red frame stay selectable.
			var guard := interaction.pick(player.eye.global_position, Vector3(-side * 0.48, -0.55, 0.5))
			assert_false(guard.is_empty())
			assert_true(interaction.kick_target(guard, hand).is_empty())
			var foot := hall.lane.controller.machine_view(number).deck.spots[1].origin + Vector3(side * 0.32, -0.36, -2.3)
			var frame := interaction.pick(foot, Vector3.BACK)
			assert_eq(frame.get("component_id"), interaction.hovered_id)
			assert_true(interaction.kick_target(frame, hand).is_empty())


func test_standing_close_can_kick_the_left_plate_in_every_lane() -> void:
	# From the grating facing the machine, screen left is +X.
	await _kick_in_every_lane(1)


func test_standing_close_can_kick_the_right_plate_in_every_lane() -> void:
	await _kick_in_every_lane(-1)


func _kick_in_every_lane(side: int) -> void:
	if hall.lane.deck._pickup == null:
		return
	assert_eq(hall.session.set_level(&"intermediate"), "")
	for number: int in range(1, 5):
		await _aim(number, side, 0.66)
		var plate := interaction.kick_target(interaction.hovered_hit, hand)
		assert_eq(plate.get("side"), side)
		assert_string_contains(hud.prompt_label.text, "Kick red plate")
		if plate.is_empty():
			continue
		var pin := _loose_pin(hall.lane.controller.machine_view(number).deck, side)
		var before := pin.global_transform
		_send_action(&"operate_machine")
		assert_true(interaction.last_result.allowed, interaction.last_result.reason)
		assert_eq(interaction.last_result.interaction, InteractionSystem.KICK)
		assert_eq(interaction.last_result.component_id, ComponentRegistry.mounted_id(PinDeck.ELEVATOR, number))
		assert_eq(pin.global_transform, before, "the kick applies an impulse without moving the pin directly")
		# The pin lay still and no step has run yet, so this speed comes from the kick alone.
		assert_lt(PhysicsServer3D.body_get_direct_state(pin.get_rid()).linear_velocity.x * side, 0.0, "the kick drives the pin toward the elevator on lane %d" % number)
		await wait_physics_frames(2)
		assert_lt(pin.linear_velocity.x * side, 0.0, "the pin moves toward the elevator on lane %d" % number)


func test_sloped_feet_match_the_visible_steel_and_accept_a_kick() -> void:
	if hall.lane.deck._pickup == null:
		return
	for view: PinsetterView in hall.lane.views:
		var intake := view.deck.intake
		for side: int in [-1, 1]:
			var foot := intake._pan.get_node("LeftFoot" if side < 0 else "RightFoot") as MeshInstance3D
			var normal := foot.global_basis.y
			var surface := foot.global_position + normal * (foot.mesh.get_aabb().size.y * 0.5)
			assert_lt(normal.x * side, 0.0, "both feet slope down toward the elevator")
			var hit := interaction.pick(surface + Vector3.UP * 0.008, Vector3.DOWN, 0.012)
			assert_same(hit.get("collider"), intake._pan.feet)
			assert_almost_eq(hit.get("position", Vector3.ZERO), surface, Vector3.ONE * 0.0001)
			var target := interaction.kick_target(hit, hand)
			assert_same(target.get("deck"), view.deck)
			assert_eq(target.get("side"), side)


func test_cannot_kick_from_a_distance_with_a_full_hand_or_with_lockout() -> void:
	await _aim(1, -1, 1.25)
	assert_eq(hud.crosshair_view().state, CrosshairDot.STATE_OUT_OF_REACH)
	await _press()
	assert_eq(interaction.last_result.reason_id, InteractionSystem.OUT_OF_REACH)
	var refused := interaction.last_result
	await _aim(1, -1)
	await _press(&"toggle_lockout")
	assert_same(interaction.last_result, refused)
	hand.take_pin(hall.lane.deck.free_distributor_pin())
	assert_true(interaction.kick_target(interaction.hovered_hit, hand).is_empty())
	await _press()
	assert_same(interaction.last_result, refused)
	assert_true(hand.holding_pin())


func test_expert_requires_the_aimed_lane_to_stop_and_empty_kicks_give_feedback() -> void:
	assert_eq(hall.session.set_level(&"expert"), "")
	assert_true(interaction.select(&"shark.assembly"))
	await _aim(4, 1)
	assert_string_contains(hud.prompt_label.text, "04 to STOP")
	await _press()
	assert_false(interaction.last_result.allowed)
	assert_eq(hall.controls.operate(&"nexgen.stop_run_switch@4"), "")
	await wait_physics_frames(4)
	await _press()
	var result := interaction.last_result
	assert_eq(result.component_id, &"elevator.assembly@4")
	assert_eq(result.interaction, InteractionSystem.KICK)
	assert_false(result.validated)
	assert_eq(interaction.selected_id, &"shark.assembly")
	if hall.lane.deck._pickup == null:
		assert_false(result.allowed)
		assert_string_contains(result.reason, "native")
	else:
		assert_true(result.allowed, result.reason)
		assert_string_contains(hud.control_effect.text, "No pins")
		await _press()
		assert_false(interaction.last_result.allowed)
		assert_string_contains(hud.reason_label.text, "Wait a moment")
		await wait_physics_frames(60)
		await _press()
		assert_true(interaction.last_result.allowed, interaction.last_result.reason)


func _loose_pin(deck: PinDeck, side: int) -> Pin:
	var axis := Basis(Vector3.BACK, side * PI * 0.5)
	# Start at the exposed low flare. The old placement cut through
	# the plate and triggered a penetration correction on the kick.
	var center := deck.spots[1].origin + Vector3(0.48 * side, -0.25, -1.606)
	if side == (1 if deck._number % 2 else -1):
		# Beside the ball door the flare stands farther back. The running band lays a pin there
		# against the side wall, head outward and lower. Measured on lanes 1 and 3: the middle of
		# the pin rests at (0.574, -0.267, -1.699) from the spot. Start 4 mm off wall, band and flare.
		# On lanes 2 and 4 the wall stands 3 cm nearer, and there the flare is 6 mm farther back.
		axis = Basis(Vector3.BACK, -side * (PI * 0.5 + 0.08))
		center = deck.spots[1].origin + (Vector3(0.570, -0.263, -1.696) if side > 0 else Vector3(-0.540, -0.263, -1.702))
	var pin := deck.pins[0 if side < 0 else 1]
	var pose := Transform3D(axis, center - axis.y * Pin.HEIGHT_M * 0.5)
	assert_true(pin.contacts_at(pose, Pin.FREE_MASK).is_empty(), "loose pin starts outside the steel")
	pin.release_at(pose, Pin.State.PIT)
	assert_true(deck._touches_deflector(pin, 0.006), "the pin is within the kick clearance")
	return pin


func test_operate_impulses_only_the_selected_side_and_lane() -> void:
	if hall.lane.deck._pickup == null:
		assert_null(GsPhysics.create(&"GsPickup"))
		return
	assert_eq(hall.session.set_level(&"intermediate"), "")
	await _aim(3, -1)
	var lane := hall.lane.controller
	var deck := lane.machine_view(3).deck
	var near := _loose_pin(deck, -1)
	var other := _loose_pin(deck, 1)
	var distant := _loose_pin(hall.lane.deck, -1)
	# Sample the input's impulse before Jolt integrates gravity, contact
	# with the sloped steel and belt traction on all three pins.
	_send_action(&"operate_machine")
	assert_true(interaction.last_result.allowed, interaction.last_result.reason)
	assert_gt(PhysicsServer3D.body_get_direct_state(near.get_rid()).linear_velocity.x, 0.0)
	for body: Pin in [other, distant]:
		var state := PhysicsServer3D.body_get_direct_state(body.get_rid())
		assert_eq(state.linear_velocity, Vector3.ZERO)
		assert_eq(state.angular_velocity, Vector3.ZERO)
	await wait_physics_frames(2)
	assert_string_contains(hud.control_effect.text, "1 pin")
	assert_gt(near.linear_velocity.x, 0.0)
	assert_eq(lane.safety_skips(), 1)


func test_over_cushion_view_keeps_feet_on_the_grate_and_uses_both_openings() -> void:
	for number: int in range(1, 5):
		var pivot := ComponentRegistry.node_of(ComponentRegistry.mounted_id(PairReturn.PIT_BOARD, number)).global_position
		for side: int in [-1, 1]:
			await _aim_at(number, pivot + Vector3(side * 0.54, -0.56, 0.031), 0.80)
			assert_true(hud.inspection_button.is_visible_in_tree())
			assert_string_contains(hud.inspection_button.text, "Look over cushion")
			var feet := player.global_transform
			var home := player.eye.global_transform
			await _press(&"close_up")
			if player.inspection == null:
				fail_test("Missing pit view on lane %d, side %d" % [number, side])
				return
			await wait_physics_frames(78)
			assert_eq(player.inspection.lane_number, number)
			var at := player.eye.global_position
			assert_gt((at.x - pivot.x) * side, 0.5)
			assert_gt(at.z, pivot.z + 0.18, "See the belt on the far side of the board")
			assert_lt(player.eye.global_basis.z.dot(Vector3.DOWN), -0.5)
			assert_eq(player.global_transform, feet)
			assert_string_contains(hud.inspection_button.text, "Exit view")
			Input.action_press(&"move_forward")
			await wait_physics_frames(30)
			Input.action_release(&"move_forward")
			assert_gt(player.eye.global_position.z, at.z + 0.025)
			assert_eq(player.global_transform, feet)
			await _press(&"close_up")
			assert_null(player.inspection)
			assert_true(player.eye.global_transform.is_equal_approx(home))
			assert_eq(player.global_transform, feet)


func test_pit_view_button_at_a_red_plate_requires_reach_and_resets_with_the_lane() -> void:
	await _aim(1, -1, 1.25)
	assert_eq(interaction.pit_inspection_offer(interaction.hovered_hit), 0)
	assert_false(hud.inspection_button.is_visible_in_tree())
	await _aim(3, 1, 0.66)
	assert_eq(interaction.pit_inspection_offer(interaction.hovered_hit), 3)
	assert_true(hud.inspection_button.is_visible_in_tree())
	var home := player.eye.transform
	hud.inspection_button.pressed.emit()
	await wait_physics_frames(78)
	assert_not_null(player.inspection)
	if player.inspection == null:
		return
	assert_eq(player.inspection.lane_number, 3)
	assert_false(player.eye.transform.is_equal_approx(home))
	hall.lane.controller.start_lane(77, Config.MODE_FREE_BOWLING)
	await wait_physics_frames(5)
	assert_null(player.inspection)
	assert_true(player.eye.transform.is_equal_approx(home))


func test_a_pin_balanced_on_the_red_plate_can_be_taken_by_hand(side: Variant = use_parameters([1, -1])) -> void:
	var deck := hall.lane.deck
	assert_eq(hall.controls.operate(OperatorControls.STOP_RUN), "")
	var middle := deck.spots[1].origin + Vector3(0.534 * side, -0.058, -1.770)
	Input.action_press(&"crouch")
	await wait_physics_frames(4)
	Input.action_release(&"crouch")
	await _aim_at(1, middle, 0.74)
	assert_true(player.is_crouched())
	var pin := deck.pins[0]
	var axis := Basis(Vector3.UP, -side * atan(0.08 / 0.28)) * Basis(Vector3.BACK, side * PI * 0.5)
	pin.release_at(Transform3D(axis, middle - axis.y * Pin.HEIGHT_M * 0.5), Pin.State.PIT)
	pin.sleeping = true
	await wait_physics_frames(4)
	assert_same(interaction.hovered_hit.get("collider"), pin)
	var start := pin.global_transform
	_send_action(&"interact")
	assert_same(hand.held, pin, hud.prompt_label.text)
	assert_eq(pin.global_transform, start)
	if hand.held != pin:
		return
	await wait_physics_frames(85)
	assert_false(pin.freeze)
	var raised := pin.to_global(Vector3.UP * Pin.HEIGHT_M * 0.5)
	assert_gt(raised.y, middle.y + 0.10, str(raised))
	assert_lt(raised.z, middle.z - 0.12, str(raised))
	await _press(&"interact")
	assert_null(hand.held)


func _place_pit_item(is_ball: bool, x: float, z: float, number := 1) -> RigidBody3D:
	var belt := hall.lane.ball_return
	var band_y := belt._bands[number - 1].end.y
	if is_ball:
		var ball := hall.lane.ball
		belt.take()
		ball.launch(Vector3(x, band_y + BowlingBall.RADIUS_M, z), Vector3.ZERO, Vector3.ZERO)
		return ball
	var pin := hall.lane.controller.machine_view(number).deck.pins[0]
	var axis := Basis(Vector3.BACK, PI * 0.5)
	var middle := Vector3(x, band_y + 0.064, z)
	pin.release_at(Transform3D(axis, middle - axis.y * Pin.HEIGHT_M * 0.5), Pin.State.PIT)
	return pin


func test_over_cushion_view_picks_up_and_releases_the_same_rigid_body(is_ball: Variant = use_parameters([true, false])) -> void:
	await _aim_board(1)
	assert_eq(hall.controls.operate(OperatorControls.STOP_RUN), "")
	var pivot := hall.lane.ball_return.channels[0]._cushions[0].global_position
	var item := _place_pit_item(is_ball, -0.21, pivot.z + (0.21 if is_ball else 0.24))
	await _press(&"close_up")
	await wait_physics_frames(80)
	assert_not_null(player.inspection)
	if player.inspection == null:
		return
	assert_same(interaction.hovered_hit.get("collider"), item)
	var start := item.global_transform
	_send_action(&"interact")
	assert_same(hand.held, item)
	assert_eq(item.global_transform, start, "Taking hold only adds a grip")
	if hand.held != item:
		return
	for tick: int in 64:
		await get_tree().physics_frame
		assert_false(item.freeze)
		assert_gt(item.global_position.z, pivot.z)
	assert_gt(item.global_position.y, start.origin.y + 0.14, "Lift off the belt with a physical grip")
	var raised := item.global_transform
	_send_action(&"interact")
	assert_null(hand.held)
	assert_eq(item.global_transform, raised)
	await wait_physics_frames(40)
	assert_false(item.freeze)
	assert_lt(item.global_position.y, raised.origin.y - 0.09)
	assert_not_null(player.inspection)
	Input.action_press(&"move_back")
	await wait_physics_frames(100)
	Input.action_release(&"move_back")
	assert_null(player.inspection)


func _click() -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.button_mask = MOUSE_BUTTON_MASK_LEFT
	event.pressed = true
	get_viewport().push_input(event)
	event = event.duplicate() as InputEventMouseButton
	event.button_mask = 0
	event.pressed = false
	get_viewport().push_input(event)


## Kyle, 2026-12-31: over the cushion the left button takes a pin. From the grating it does not.
func test_left_click_grabs_over_the_cushion_and_only_there(is_ball: Variant = use_parameters([false, true])) -> void:
	await _aim_board(1)
	assert_eq(hall.controls.operate(OperatorControls.STOP_RUN), "")
	var pivot := hall.lane.ball_return.channels[0]._cushions[0].global_position
	var item := _place_pit_item(is_ball, -0.21, pivot.z + (0.21 if is_ball else 0.24))
	assert_false(interaction.click_grabs({"collider": item}), "Standing on the grating")
	await _press(&"close_up")
	await wait_physics_frames(80)
	assert_not_null(player.inspection)
	assert_same(interaction.hovered_hit.get("collider"), item)
	assert_string_starts_with(str(hud.crosshair_view().prompt), "[Click] ")
	_click()
	assert_same(hand.held, item)
	await wait_physics_frames(30)
	assert_same(hand.held, item, "Letting the button go keeps the grip")
	_send_action(&"interact")
	assert_null(hand.held, "E puts it down")


# One trial per lane, object and side. Reset the pair before the next pickup.
func test_over_cushion_view_can_pull_a_stopped_delivery_or_pin_back_over_the_lip(sample: Variant = use_parameters([
		[1, true, -1], [1, true, 1], [1, false, -1], [1, false, 1],
		[2, true, -1], [2, true, 1], [2, false, -1], [2, false, 1],
		[3, true, -1], [3, true, 1], [3, false, -1], [3, false, 1],
		[4, true, -1], [4, true, 1], [4, false, -1], [4, false, 1]])) -> void:
	var number: int = sample[0]
	var is_ball: bool = sample[1]
	var side: float = sample[2]
	var belt := hall.lane.ball_return
	var pivot := ComponentRegistry.node_of(ComponentRegistry.mounted_id(PairReturn.PIT_BOARD, number)).global_position
	await _aim_at(number, pivot + Vector3(side * 0.54, -0.56, 0.031), 0.80)
	assert_eq(hall.controls.operate(ComponentRegistry.mounted_id(OperatorControls.STOP_RUN, number)), "")
	var item := _place_pit_item(is_ball, pivot.x + side * 0.21, pivot.z + (0.20 if is_ball else 0.24), number)
	await _press(&"close_up")
	await wait_physics_frames(106)
	if is_ball:
		assert_true(belt.guides(hall.lane.ball), "Past the cushion dwell, the actual delivery belongs to the return")
		assert_same(interaction.hovered_hit.get("collider"), item)
		await _press(&"interact")
		assert_null(hand.held, "The partner is still running")
		var partner := number + 1 if number % 2 else number - 1
		assert_eq(hall.controls.operate(ComponentRegistry.mounted_id(OperatorControls.STOP_RUN, partner)), "")
		await wait_physics_frames(5)
	assert_same(interaction.hovered_hit.get("collider"), item)
	var before := item.global_transform
	var speed := item.linear_velocity
	_send_action(&"interact")
	assert_same(hand.held, item)
	assert_eq(item.global_transform, before)
	assert_eq(item.linear_velocity, speed)
	if hand.held != item:
		return
	if is_ball:
		assert_false(belt.guides(hall.lane.ball))
	else:
		assert_true(hand.sock_offer().is_empty())
	await wait_physics_frames(68)
	Input.action_press(&"move_back")
	var crossed := false
	var previous := hand._item_transform().origin
	for tick: int in 180:
		await get_tree().physics_frame
		var point := hand._item_transform().origin
		assert_lt(point.distance_to(previous), 0.055, "The grip cannot snap the body across the board")
		if point.z < pivot.z and previous.z >= pivot.z:
			crossed = true
			assert_gt(point.y, pivot.y - 0.30, "Clear the top of the cushion")
		previous = point
	Input.action_release(&"move_back")
	assert_true(crossed)
	assert_null(player.inspection)
	assert_same(hand.held, item)
	assert_false(item.freeze)
	assert_lt(previous.z, pivot.z - 0.28)
	await _press(&"interact")
	assert_null(hand.held)


func test_pit_board_kick_only_swings_the_aimed_board_and_reseats() -> void:
	assert_eq(hall.session.set_level(&"intermediate"), "")
	for number: int in range(1, 5):
		await _aim_board(number)
		assert_string_contains(hud.prompt_label.text, "Kick pit board")
		assert_string_contains(hud.control_title.text, "Lane %02d" % number)
		var pair := hall.lane.ball_return.channels[(number - 1) / 2]
		var side := (number - 1) % 2
		var rest := pair._cushions[side].global_transform
		await _press()
		assert_true(interaction.last_result.allowed, interaction.last_result.reason)
		assert_eq(interaction.last_result.interaction, InteractionSystem.KICK)
		assert_false(interaction.last_result.validated)
		assert_lt(pair._shock[side].x, 0.0)
		assert_eq(pair._shock[1 - side], Vector2.ZERO)
		assert_eq(pair._cushions[side].global_position, rest.origin)
		assert_gt(pair._cushions[side].to_global(Vector3.DOWN * 0.8).z, rest.origin.z)
		await _press()
		assert_eq(interaction.last_result.reason_id, &"kick_cooldown")
		await wait_physics_frames(60)
		assert_true(pair._cushions[side].global_transform.is_equal_approx(rest))
		assert_eq(pair._shock[side], Vector2.ZERO)
	assert_eq(hall.lane.controller.safety_skips(), 4)


func test_board_requires_reach_empty_hands_and_the_correct_stop_on_expert() -> void:
	assert_eq(hall.session.set_level(&"expert"), "")
	await _aim_board(4, 1.2)
	await _press()
	assert_eq(interaction.last_result.reason_id, InteractionSystem.OUT_OF_REACH)
	await _aim_board(4)
	assert_string_contains(hud.prompt_label.text, "04 to STOP")
	await _press()
	assert_eq(interaction.last_result.reason_id, &"not_isolated")
	var pair := hall.lane.ball_return.channels[1]
	assert_eq(pair._shock[1], Vector2.ZERO)
	assert_eq(hall.controls.operate(&"nexgen.stop_run_switch@4"), "")
	await wait_physics_frames(4)
	await _press()
	assert_true(interaction.last_result.allowed, interaction.last_result.reason)
	assert_lt(pair._shock[1].x, 0.0)
	hand.take_pin(hall.lane.deck.free_distributor_pin())
	assert_true(hand.holding_pin())
	assert_true(interaction.kick_target(interaction.hovered_hit, hand).is_empty())


func test_thrown_ball_hits_the_same_stop_and_stays_out_of_the_elevator() -> void:
	var belt := hall.lane.ball_return
	var pair := belt.channels[1]
	var pivot := pair._cushions[1].global_position
	var ball := hall.lane.ball
	var seat := Vector3(pivot.x, belt._bands[3].end.y + BowlingBall.RADIUS_M, pivot.z + 0.55)
	belt.take()
	ball.launch(seat, Vector3.FORWARD * 9.0, Vector3.ZERO)
	var closest := INF
	var peak := 0.0
	for tick: int in 45:
		await get_tree().physics_frame
		closest = minf(closest, ball.global_position.z - pivot.z)
		peak = maxf(peak, pair._shock[1].x)
	assert_gt(peak, 0.001, "The thrown ball drives the board toward the elevator")
	assert_lte(peak, deg_to_rad(4.001))
	assert_gt(closest, BowlingBall.RADIUS_M, "The whole ball remains on the pit side of the pivot")
	assert_eq(pair._shock[0], Vector2.ZERO)


func test_kicked_board_rebounds_ball_into_pin_then_the_two_take_separate_paths() -> void:
	assert_eq(hall.session.set_level(&"beginner"), "")
	await _aim_board(1)
	var belt := hall.lane.ball_return
	var pair := belt.channels[0]
	var ball := hall.lane.ball
	var deck := hall.lane.deck
	var pin := deck.pins[0]
	var band_y := belt._bands[0].end.y
	# Trap the ball against the lower edge with a crosswise pin on the band.
	var pivot := pair._cushions[0].global_position
	var seat := Vector3(pivot.x, band_y + BowlingBall.RADIUS_M, pivot.z + 0.079 + BowlingBall.RADIUS_M)
	belt.take()
	ball.contact_monitor = true
	ball.launch(seat, Vector3.ZERO, Vector3.ZERO)
	var axis := Basis(Vector3.BACK, PI * 0.5)
	# Found by trial for the band speed: at 0.27 to 0.33 m the ball meets the pin 6 to 12 ticks
	# after the kick, so the pin still rolls toward the cushion when the test looks.
	var middle := Vector3(0.03, band_y + 0.064, seat.z + 0.30)
	pin.release_at(Transform3D(axis, middle - axis.y * Pin.HEIGHT_M * 0.5), Pin.State.PIT)
	await wait_physics_frames(9)
	assert_lte(ball.linear_velocity.z, 0.0)
	assert_lt(pin.linear_velocity.z, 0.0)
	await _press()
	assert_gt(ball.linear_velocity.z, 0.5)
	assert_lt(pin.linear_velocity.z, 0.0, "The pin keeps rolling until the rebound reaches it")
	var struck := false
	for tick: int in 15:
		await get_tree().physics_frame
		if ball.get_colliding_bodies().has(pin):
			struck = true
			break
	assert_true(struck, "Jolt reports a ball-pin contact")
	await get_tree().physics_frame
	assert_gt(pin.linear_velocity.z, 0.2, "The returning ball strikes the pin")
	assert_false(ball.freeze)
	assert_false(pin.freeze)
	if deck._pickup == null:
		return
	var climbed := false
	# A shovel comes by every 2.5 s, and not each one takes the pin (OSM 1-10). The pin has to be up
	# before the machine would stop with a code for a rack that takes too long.
	for tick: int in ControllerMonitors.LOAD_MS * 120 / 1000:
		await get_tree().physics_frame
		if deck._on_path.get(pin, {}).has("lift_s") and pin.to_global(Vector3.UP * Pin.HEIGHT_M * 0.5).y > 0.05:
			climbed = true
			break
	assert_true(climbed, "The band and elevator collect the original pin")
	assert_almost_eq(ball.global_position.x, pair.axis_x, 0.05)
	assert_gt(ball.global_position.z, pair.track.entry.z, "The original ball clears the accelerator")
