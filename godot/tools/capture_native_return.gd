extends Node
## Reproduce a physical pin jam in the rendered game without injecting a
## controller fault. Run with res://tools/capture_native_return.tscn -- <folder>.
var _dir: String
var _hall: BowlingCenter
var _player: PlayerController
var _service: AcceleratorJam
var _pin: Pin


func _ready() -> void:
	_run.call_deferred()


func _wait(frames: int) -> void:
	for frame in frames:
		await get_tree().physics_frame


func _left_button(pressed: bool) -> void:
	var button := InputEventMouseButton.new()
	button.button_index = MOUSE_BUTTON_LEFT
	button.position = get_viewport().get_visible_rect().get_center()
	button.pressed = pressed
	get_viewport().push_input(button)
	await _wait(4)


func _drag(pixels: Vector2, reached: Callable) -> bool:
	var motion := InputEventMouseMotion.new()
	motion.relative = pixels
	motion.screen_relative = pixels
	motion.button_mask = MOUSE_BUTTON_MASK_LEFT
	get_viewport().push_input(motion)
	for frame in 3 * Engine.physics_ticks_per_second:
		await get_tree().physics_frame
		if reached.call():
			return true
	return false


func _shot(label: String) -> void:
	await _wait(4)
	# Headless runs can verify the same grip, release and pin removal
	# without waiting for a rendering signal that never arrives.
	if DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		var path := _dir.path_join(label + ".png")
		var result := get_viewport().get_texture().get_image().save_png(path)
		if result != OK:
			push_error("Could not save %s" % path)
	var lanes := _hall.lane.controller
	var hit := InteractionSystem.find(get_tree()).pick_from_camera()
	print(label, "   ", _player.eye.global_position, "   ", lanes.pair.displayed_codes(),
		"   ", lanes.pair.link.drum_rpm, " rpm   ", hit.get("collider"), "   ", _pin.global_position)


func _run() -> void:
	_dir = OS.get_cmdline_user_args()[0] if not OS.get_cmdline_user_args().is_empty() else "user://return_review"
	DirAccess.make_dir_recursive_absolute(_dir)
	_hall = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child(_hall)
	await _wait(10)
	UiRoot.find(get_tree()).close_all()
	# Isolate the physical jam from any saved automatic fault exercise.
	_hall.session.profiles = FaultProfiles.new()
	_hall.session.profiles.selected = FaultProfiles.CUSTOM
	_hall.session.start(Config.MODE_SANDBOX, &"expert", 658)
	_player = _hall.services.player
	_player.set_role(PlayerController.ROLE_MECHANIC)
	var lanes := _hall.lane.controller
	_service = lanes.accelerator
	var ladder := RearLadder.for_gap(get_tree(), 1)
	ladder._set_pose(RearLadder.State.DETACHED, ladder._parking_pose(Vector3(-0.2,ladder.base_y,-21.7),0.0))
	_player.global_position = Vector3(ladder.center_x(), 0.0, -21.05)
	_player.velocity = Vector3.ZERO
	_player.set_look(PI, -0.60)
	Input.action_press(&"crouch")
	await _wait(55)
	_pin = _hall.lane.deck.free_distributor_pin()
	_hall.lane.deck.take_carried_pin(_pin)
	var axis := Basis(Vector3.UP, 0.23) * Basis(Vector3.RIGHT, PI * 0.5)
	var seat := _service._drum + Vector3.DOWN * 0.015
	_pin.release_at(Transform3D(axis, seat - axis.y * Pin.HEIGHT_M * 0.5))
	for i in 360:
		if _service.stuck_pin() != null:
			break
		await _wait(1)
	if _service._wedged != _pin or lanes.pair.link.blocked() or not _hall.lane.ball_return.feed_spare(2):
		push_error("Expected an unloaded pin followed by a ball from lane 02")
		get_tree().quit(1)
		return
	for i in 1320:
		if lanes.pair.link.thermal_open():
			break
		await _wait(1)
	if not lanes.pair.link.thermal_open() or _service._wedged != _pin or not _service.pin_contact() is BowlingBall:
		push_error("No measured thermal stop")
		get_tree().quit(1)
		return
	var ball := _service.pin_contact() as BowlingBall
	for number: int in [1, 2]:
		_hall.controls.operate(ComponentRegistry.mounted_id(OperatorControls.STOP_RUN, number))
	await _wait(3)
	var reason := _service.toggle_door({"position": _service.door_aim(1)})
	await _wait(40)
	if not reason.is_empty() or not _player.can_inspect_return(_service):
		push_error("No inspection access   " + reason + "   " + _service.service_refusal())
		get_tree().quit(1)
		return
	_player.inspect_return(_service)
	await _wait(58)
	await _shot("lodged")
	Input.action_press(&"move_forward")
	await _wait(35)
	Input.action_release(&"move_forward")
	await _shot("inspection")
	var interaction := InteractionSystem.find(get_tree())
	var hand := HandGrab.find(get_tree())
	if ball.global_position.z >= _service.stuck_pin().global_position.z or _service.door_target() != ball:
		push_error("Expected the nearer ball first. Ball %s, pin %s, target %s" % [
				ball.global_position, _service.stuck_pin().global_position, _service.door_target()])
		get_tree().quit(1)
		return
	await _left_button(true)
	if hand.held != ball or hand.drag_lane() != 2:
		push_error("Could not grip the ball at lane 02. " + interaction.last_blocked_reason)
		get_tree().quit(1)
		return
	var grip := hand.drag_for(ball)
	if grip == null or ball.freeze or ball.collision_layer == 0:
		push_error("Expected a live ball in the grip")
		get_tree().quit(1)
		return
	if not await _drag(Vector2.DOWN * 500, grip.at_door):
		push_error("The ball did not reach the open mini door")
		get_tree().quit(1)
		return
	await _shot("ball-at-door")
	if not await _drag(Vector2.LEFT * 800, func() -> bool:
		return hand.held == ball and grip.clear_of_channel() and ball.linear_velocity.length() < 0.2):
		push_error("The ball did not clear the door onto the transport band")
		get_tree().quit(1)
		return
	await _left_button(false)
	await _wait(24)
	await _shot("ball-clear")
	if hand.is_holding() or not _hall.lane.ball_return.is_in_pit(ball.global_position) \
			or _service._wedged != _pin or _service.door_target() != _service.stuck_pin():
		push_error("Expected the original pin to remain after pulling the ball onto the band")
		get_tree().quit(1)
		return
	interaction.activate_by_player(interaction.pick_from_camera())
	await _wait(22)
	await _shot("removal")
	Input.action_press(&"move_back")
	await _wait(100)
	Input.action_release(&"move_back")
	await _wait(40)
	await _shot("withdrawn")
	Input.action_press(&"move_back")
	await _wait(80)
	Input.action_release(&"move_back")
	await _wait(40)
	await _shot("clear")
	var carried := hand.held == _pin and _pin.global_position.z < _service.inspection_rim().z - Pin.HEIGHT_M
	print("Same body carried clear   ", carried, "   ", interaction.last_blocked_reason)
	Input.action_release(&"crouch")
	get_tree().quit(0 if carried else 1)
