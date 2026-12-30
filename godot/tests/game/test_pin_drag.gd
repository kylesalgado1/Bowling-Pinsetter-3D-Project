extends GutTest
## Draw a pin out of the ball return with the mouse, from the narrow opening
## behind the ladder where stepping closer is impossible. Real mouse events
## move the hand; the pin itself only ever moves through the physics engine.

const MAIN := "res://scenes/bowling_center/main.tscn"

var center: BowlingCenter
var hand: HandGrab
var lane: LaneController
var _previous_mode: StringName
var _previous_level: StringName


func before_each() -> void:
	_previous_mode = Config.game_mode
	_previous_level = Config.assistance_level
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	Config.set_assistance_level(&"beginner")
	center = (load(MAIN) as PackedScene).instantiate() as BowlingCenter
	add_child_autofree(center)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	hand = center.services["hand"] as HandGrab
	lane = center.lane.controller


func after_each() -> void:
	Input.action_release(&"crouch")
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(_previous_mode)
	Config.set_assistance_level(_previous_level)


func _player() -> PlayerController:
	return center.services["player"] as PlayerController


func _interaction() -> InteractionSystem:
	return center.services["interaction"] as InteractionSystem


func _stop_pair(first: int) -> void:
	for number: int in [first, first + 1]:
		if not lane.machine(number).safety.stop_run_at_stop:
			assert_eq(center.controls.operate(ComponentRegistry.mounted_id(OperatorControls.STOP_RUN, number)), "")
	assert_true(await wait_until(func() -> bool: return center.lane.ball_return.pair_stopped(first), 10.0))


## Crouched in the opening with the ladder set aside.
func _behind_return(first: int = 1, ladder_aside: bool = true) -> void:
	var player := _player()
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	var ladder := RearLadder.for_gap(get_tree(), first)
	var x := ladder.center_x()
	if ladder_aside:
		assert_eq(ladder.place_at(Vector3(x - 1.6, ladder.base_y, -22.4), PI / 2), "")
	player.global_position = Vector3(x, ladder.base_y + 0.02, -21.05)
	player.velocity = Vector3.ZERO
	player.set_look(PI, 0.0)
	Input.action_press(&"crouch")
	await wait_physics_frames(52)


func _look_at(point: Vector3) -> void:
	var to := point - _player().eye.global_position
	_player().set_look(atan2(-to.x, -to.z), atan2(to.y, Vector2(to.x, to.z).length()))
	await wait_physics_frames(3)
	await wait_process_frames(2)


func _button(pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	event.position = get_viewport().get_visible_rect().get_center()
	get_viewport().push_input(event)
	await wait_physics_frames(2)


func _drag(pixels: Vector2, frames: int = 0) -> void:
	var event := InputEventMouseMotion.new()
	event.relative = pixels
	event.screen_relative = pixels
	event.button_mask = MOUSE_BUTTON_MASK_LEFT
	get_viewport().push_input(event)
	await wait_physics_frames(frames)


func _press(action: StringName) -> void:
	for pressed: bool in [true, false]:
		var event := InputEventAction.new()
		event.action = action
		event.pressed = pressed
		Input.parse_input_event(event)
		await wait_process_frames(2)


func _prompt() -> String:
	return (UiRoot.find(get_tree()).panel("mechanic_hud") as MechanicHud).crosshair_view().prompt


func _open_door(service: AcceleratorJam, side: int = 0) -> void:
	var id := ComponentRegistry.mounted_id(AcceleratorJam.DOOR, service.first + side)
	assert_eq(service.toggle_door({"component_id": id, "position": service.door_aim(side)}), "")
	await wait_physics_frames(40)
	assert_true(service.door_open(side))


## A pin on the rails at rest, as one that rolled in and was never noticed.
func _lay_pin(service: AcceleratorJam, depth: float, yaw: float = 0.0) -> Pin:
	var pin := lane.machine_view(service.first).deck.pins[9] as Pin
	var axis := Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, -PI / 2)
	var middle := Vector3(service._channel.axis_x, -0.24, service._drum.z + depth)
	pin.release_at(Transform3D(axis, middle - axis.y * Pin.HEIGHT_M * 0.5))
	pin.collision_mask = Pin.SERVICE_MASK
	pin.linear_velocity = Vector3.ZERO
	pin.angular_velocity = Vector3.ZERO
	await wait_physics_frames(150)
	return pin


func _assert_out(service: AcceleratorJam, pin: RigidBody3D) -> void:
	assert_lt(AcceleratorJam.pin_center(pin).z, service.inspection_rim().z - Pin.HEIGHT_M * 0.5 + 0.01, "both ends are past the uprights")
	assert_null(service.jammed_pin())
	assert_false(service.in_pin_channel(AcceleratorJam.pin_center(pin)))


func test_a_jammed_pin_slides_out_on_the_mouse(setup: Variant = use_parameters([[&"beginner", 1], [&"expert", 1], [&"beginner", 3]])) -> void:
	assert_eq(center.session.set_level(setup[0]), "")
	var first: int = setup[1]
	var service := lane.service_for(first)
	if first == 1:
		assert_true(lane.inject_variant("BA", "pin_in_accelerator"))
	else:
		lane.machine_input(first, &"motion_blocked", {"component_id": AcceleratorJam.ASSEMBLY, "blocker_id": &"", "return_object": "pin"})
	await wait_physics_frames(30)
	var pin := service.wedged_pin()
	assert_not_null(pin)
	if pin == null:
		return
	await _stop_pair(first)
	await _behind_return(first)
	await _look_at(service.stuck_pin().global_position)
	assert_string_contains(_prompt(), "drag down")
	var start := AcceleratorJam.pin_center(pin)
	await _button(true)
	assert_same(hand.held, pin, _interaction().last_blocked_reason)
	assert_true(hand.dragging_pin())
	assert_eq(hand.drag_lane(), service.owner_number())
	assert_false(pin.freeze)
	await wait_physics_frames(30)
	assert_lt(AcceleratorJam.pin_center(pin).distance_to(start), 0.03, "holding the button alone does not move it")
	await _drag(Vector2.DOWN * 900, 2)
	assert_lt(AcceleratorJam.pin_center(pin).distance_to(start), 0.08, "a large mouse event cannot teleport the pin")
	var longest := 0.0
	var before := AcceleratorJam.pin_center(pin)
	for tick: int in 300:
		await get_tree().physics_frame
		var at := AcceleratorJam.pin_center(pin)
		longest = maxf(longest, at.distance_to(before))
		before = at
	assert_lt(longest, 0.04, "the hand never outruns its own speed")
	assert_same(hand.held, pin, "the grip lasts all the way out")
	_assert_out(service, pin)
	assert_string_contains(_prompt(), "The pin is out")
	assert_false(lane.pair.link.blocked() if first == 1 else false)
	await _button(false)
	assert_false(hand.is_holding())
	await wait_physics_frames(90)
	assert_false(pin.freeze)
	_assert_out(service, pin)
	assert_gt(AcceleratorJam.pin_center(pin).y, -0.6, "it lands on the grating")
	# The pin on the floor can still be picked up like any other.
	await _look_at(AcceleratorJam.pin_center(pin))
	await _press(&"interact")
	assert_same(hand.held, pin, _interaction().last_blocked_reason)


func test_a_pin_let_go_inside_is_still_the_jam_and_can_be_dragged_again() -> void:
	assert_true(lane.inject_variant("BA", "pin_in_accelerator"))
	var service := lane.accelerator
	await wait_physics_frames(30)
	var pin := service.wedged_pin()
	await _stop_pair(1)
	await _behind_return()
	await _look_at(service.stuck_pin().global_position)
	await _button(true)
	await _drag(Vector2.DOWN * 160, 60)
	assert_true(AcceleratorJam.valid_save(service.to_save()), "a save during the drag loads again")
	assert_not_null(service.to_save().get("wedge"))
	await _button(false)
	await wait_physics_frames(60)
	assert_false(hand.is_holding())
	assert_same(service.wedged_pin(), pin)
	assert_true(service.in_pin_channel(AcceleratorJam.pin_center(pin)))
	assert_false(MechanicUiText.ba_return_clear(lane, 1))
	await _look_at(service.stuck_pin().global_position)
	await _button(true)
	assert_same(hand.held, pin, _interaction().last_blocked_reason)
	await _drag(Vector2.DOWN * 900, 300)
	await _button(false)
	_assert_out(service, pin)


func test_a_pin_the_machine_never_noticed_is_within_reach(case: Variant = use_parameters([[-0.5, 0.0, true], [-0.5, 0.0, false], [-0.4, 0.2, true], [0.0, 0.0, true], [0.0, 0.0, false], [0.3, 0.0, true]])) -> void:
	var service := lane.accelerator
	await _stop_pair(1)
	var pin := await _lay_pin(service, case[0], case[1])
	assert_null(service.jammed_pin(), "nothing recorded it")
	assert_same(AcceleratorJam.for_stray(pin), service)
	await _behind_return()
	if AcceleratorJam.pin_center(pin).z > service._throat.end.z:
		await _look_at(AcceleratorJam.pin_center(pin))
		assert_string_contains(_prompt(), "mini door")
		await _open_door(service)
	await _look_at(AcceleratorJam.pin_center(pin))
	assert_gt(_interaction().hit_distance(_interaction().hovered_hit), 0.8)
	assert_string_contains(_prompt(), "Grab pin")
	assert_string_contains(_prompt(), "drag down")
	if case[2]:
		await _button(true)
		assert_same(hand.held, pin, _interaction().last_blocked_reason)
		await _drag(Vector2.DOWN * 900, 360)
		_assert_out(service, pin)
		await _button(false)
		await wait_physics_frames(60)
		assert_eq(pin.state, Pin.State.DECK)
	else:
		await _press(&"interact")
		assert_same(hand.held, pin, _interaction().last_blocked_reason)
		assert_false(hand.dragging_pin())
		await wait_physics_frames(300)
	_assert_out(service, pin)


func test_the_ladder_and_a_running_return_still_refuse_the_drag() -> void:
	assert_eq(center.session.set_level(&"expert"), "")
	assert_true(lane.inject_variant("BA", "pin_in_accelerator"))
	var service := lane.accelerator
	await wait_physics_frames(30)
	var pin := service.wedged_pin()
	await _behind_return()
	await _look_at(service.stuck_pin().global_position)
	await _button(true)
	assert_false(hand.is_holding(), "the lanes are at RUN")
	assert_string_contains(_interaction().last_blocked_reason, "STOP")
	await _button(false)
	await _stop_pair(1)
	await _look_at(service.stuck_pin().global_position)
	await _button(true)
	assert_same(hand.held, pin)
	assert_eq(center.controls.operate(OperatorControls.STOP_RUN), "")
	await wait_physics_frames(4)
	assert_false(hand.is_holding(), "returning a lane to RUN lets go")
	assert_same(service.wedged_pin(), pin)
	await _button(false)
	await _stop_pair(1)
	RearLadder.for_gap(get_tree(), 1).go_home()
	await _look_at(service.stuck_pin().global_position)
	assert_false(service.action_refusal(AcceleratorJam.Action.PULL_PIN).is_empty())
	await _button(true)
	assert_false(hand.dragging_pin())
	await _button(false)


func test_turning_away_lets_go_and_the_pin_can_be_set_aside() -> void:
	var service := lane.accelerator
	await _stop_pair(1)
	var pin := await _lay_pin(service, -0.5)
	await _behind_return()
	await _look_at(AcceleratorJam.pin_center(pin))
	await _button(true)
	await _drag(Vector2.DOWN * 900, 240)
	var middle := AcceleratorJam.pin_center(pin).x
	var right := signf(_player().eye.global_basis.x.x)
	await _drag(Vector2.RIGHT * 100, 90)
	assert_gt((AcceleratorJam.pin_center(pin).x - middle) * right, 0.15)
	_player().set_look(0.0, 0.0)
	await wait_physics_frames(4)
	assert_false(hand.is_holding())
	await _button(false)
