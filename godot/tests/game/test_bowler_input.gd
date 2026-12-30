extends GutTest
## The throwing controls through the input map on the real main scene (SPEC section 5: mouse,
## keyboard and controller; bindings in Config.register_input_actions): stance, aim, spin and
## ball choice change the Bowler, and the throw is released by the space bar, the left mouse
## button and the controller's right trigger. Events go through Input.parse_input_event, as the
## devices' events do.

const MAIN: String = "res://scenes/bowling_center/main.tscn"
const MAX_DELIVERY_S: float = 20.0
const HOLD_FRAMES: int = 20
const ACTIONS: Array[StringName] = [
	&"move_left", &"move_right", &"move_forward", &"move_back", &"aim_left", &"aim_right",
	&"spin_left", &"spin_right", &"ball_next", &"ball_prev", &"throw",
	&"toggle_curve", &"center_shot",
]

var center: BowlingCenter = null
var bowler: Bowler = null
var released: int = 0


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	released = 0
	center = (load(MAIN) as PackedScene).instantiate() as BowlingCenter
	add_child_autofree(center)
	EventBus.ball_released.connect(_on_ball_released)
	await wait_physics_frames(3)
	# A main menu (or any other modal panel) may open at start: close it before playing.
	var ui: UiRoot = UiRoot.find(get_tree())
	for attempt: int in 3:
		ui.close_all()
		await wait_process_frames(2)
		if not ui.has_modal():
			break
	assert_false(ui.has_modal(), "no modal panel is open before gameplay")
	assert_false(ui.is_capturing(), "the interface does not hold gameplay input")
	bowler = center.lane.bowler
	assert_true(bowler.input_enabled, "the player is the bowler")


func after_each() -> void:
	# Nothing stays held for the next test file: every device back to rest.
	_send(_joy_axis(JOY_AXIS_TRIGGER_RIGHT, 0.0))
	_send(_joy_axis(JOY_AXIS_LEFT_X, 0.0))
	_send(_joy_axis(JOY_AXIS_LEFT_Y, 0.0))
	for action: StringName in ACTIONS:
		Input.action_release(action)
	EventBus.ball_released.disconnect(_on_ball_released)
	bowler = null
	center = null
	await wait_physics_frames(1)
	ComponentRegistry.clear()


func _on_ball_released(_ball_id: StringName, _weight: float) -> void:
	released += 1


func _send(event: InputEvent) -> void:
	Input.parse_input_event(event)


func _key(code: Key, pressed: bool) -> InputEventKey:
	var event: InputEventKey = InputEventKey.new()
	event.physical_keycode = code
	event.pressed = pressed
	return event


func _joy_button(button: JoyButton, pressed: bool) -> InputEventJoypadButton:
	var event: InputEventJoypadButton = InputEventJoypadButton.new()
	event.button_index = button
	event.pressed = pressed
	return event


func _joy_axis(axis: JoyAxis, value: float) -> InputEventJoypadMotion:
	var event: InputEventJoypadMotion = InputEventJoypadMotion.new()
	event.axis = axis
	event.axis_value = value
	return event


func _mouse(button: MouseButton, pressed: bool) -> InputEventMouseButton:
	var event: InputEventMouseButton = InputEventMouseButton.new()
	event.button_index = button
	event.pressed = pressed
	return event


## Holds an event's press for `frames` process frames, then sends its release.
func _hold(down: InputEvent, up: InputEvent, frames: int = HOLD_FRAMES) -> void:
	_send(down)
	await wait_process_frames(frames)
	_send(up)
	await wait_process_frames(2)


func _hold_key(code: Key, frames: int = HOLD_FRAMES) -> void:
	await _hold(_key(code, true), _key(code, false), frames)


func _hold_button(button: JoyButton, frames: int = HOLD_FRAMES) -> void:
	await _hold(_joy_button(button, true), _joy_button(button, false), frames)


func _hold_axis(axis: JoyAxis, value: float, frames: int = HOLD_FRAMES) -> void:
	await _hold(_joy_axis(axis, value), _joy_axis(axis, 0.0), frames)


func test_keyboard_sets_stance_aim_spin_and_ball() -> void:
	bowler.set_stance(0.0, 3.0)
	bowler.set_aim(0.0)
	bowler.set_spin(0.0)
	await _hold_key(KEY_D)
	assert_gt(bowler.stance_x, 0.0, "D moves the stance right")
	var x: float = bowler.stance_x
	await _hold_key(KEY_A)
	assert_lt(bowler.stance_x, x, "A moves the stance left")
	await _hold_key(KEY_S)
	assert_gt(bowler.start_distance, 3.0, "S starts the approach further back")
	var distance: float = bowler.start_distance
	await _hold_key(KEY_W)
	assert_lt(bowler.start_distance, distance, "W starts the approach nearer the line")
	await _hold_key(KEY_RIGHT)
	assert_gt(bowler.aim_deg, 0.0, "Right aims right")
	var aim: float = bowler.aim_deg
	await _hold_key(KEY_LEFT)
	assert_lt(bowler.aim_deg, aim, "Left aims left")
	await _hold_key(KEY_C)
	assert_gt(bowler.spin, 0.0, "C spins right")
	var spin: float = bowler.spin
	await _hold_key(KEY_Z)
	assert_lt(bowler.spin, spin, "Z spins left")
	var weight: int = bowler.ball.weight_lb
	await _hold_key(KEY_TAB, 2)
	assert_ne(bowler.ball.weight_lb, weight, "Tab takes the next ball")
	await _hold_key(KEY_Q, 2)
	assert_eq(bowler.ball.weight_lb, weight, "Q takes the previous ball back")


func test_space_bar_throws() -> void:
	_send(_key(KEY_SPACE, true))
	await wait_process_frames(HOLD_FRAMES)
	assert_true(bowler.charging, "holding Space charges the throw")
	assert_gt(bowler.power, 0.0)
	_send(_key(KEY_SPACE, false))
	assert_true(await wait_until(func() -> bool: return released == 1, 3.0, "the ball is released"), "the ball is released")
	assert_eq(released, 1, "releasing Space bowls the ball")


func test_stance_and_guide_move_together_between_physics_ticks() -> void:
	var guide := (UiRoot.find(get_tree()).panel("bowling_hud") as BowlingHud).guide
	var rig := CameraRig.find(get_tree())
	var player := PlayerController.find(get_tree())
	var feet := player.global_position
	var start := rig.camera.global_position
	var offset := guide.path[0] - start
	Input.action_press(&"move_right")
	Input.action_press(&"move_forward")
	# Two renders before the capsule's next 120 Hz step.
	for _frame: int in 2:
		bowler._process(1.0 / 240.0)
		rig._process(1.0 / 240.0)
		guide._process(1.0 / 240.0)
		assert_gt(guide.path[0].x, start.x)
		assert_almost_eq(guide.path[0] - rig.camera.global_position, offset, Vector3.ONE * 0.00001)
		assert_eq(player.global_position, feet)
	Input.action_release(&"move_right")
	Input.action_release(&"move_forward")
	var moved := rig.camera.global_position
	await wait_process_frames(2)
	assert_almost_eq(rig.camera.global_position, moved, Vector3.ONE * 0.0001, "no second step when the capsule catches up")


func test_red_moves_the_view_blue_changes_only_the_hook_and_x_centers() -> void:
	var hud: BowlingHud = UiRoot.find(get_tree()).panel("bowling_hud") as BowlingHud
	var camera: Camera3D = get_viewport().get_camera_3d()
	assert_true(hud.guide.is_visible_in_tree())
	assert_false(hud.guide.curve_mode)
	await _hold_key(KEY_A)
	var left: float = bowler.stance_x
	assert_lt(left, 0.0)
	assert_almost_eq(camera.global_position.x, left, 0.01, "the view follows the stance")
	await _hold_key(KEY_R)
	assert_true(hud.guide.curve_mode, "one toggle per press")
	await _hold_key(KEY_D)
	assert_gt(bowler.spin, 0.0)
	assert_eq(bowler.stance_x, left)
	assert_almost_eq(camera.global_position.x, left, 0.01)
	assert_gt(hud.guide.path[-1].x, left, "the predicted hook goes right")
	await _hold(_mouse(MOUSE_BUTTON_RIGHT, true), _mouse(MOUSE_BUTTON_RIGHT, false))
	assert_false(hud.guide.curve_mode)
	assert_gt(bowler.spin, 0.0, "moving again keeps the hook")
	await _hold_button(JOY_BUTTON_A)
	assert_true(hud.guide.curve_mode)
	await _hold_axis(JOY_AXIS_LEFT_X, -1.0, 45)
	assert_lt(bowler.spin, 0.0, "left stick sets a left hook in curve mode")
	assert_eq(bowler.stance_x, left)
	bowler.set_aim(-2.0)
	await _hold_key(KEY_X)
	assert_eq(bowler.spin, 0.0)
	assert_eq(bowler.aim_deg, 0.0)
	assert_eq(bowler.stance_x, 0.0)
	# The weight block sits beside the axis in the hand, so a straight ball drifts by millimetres.
	assert_almost_eq(hud.guide.path[-1].x, 0.0, 0.01)
	assert_eq(released, 0)


func test_guide_follows_a_real_hook_across_the_foul_line() -> void:
	var guide: ShotGuide = (UiRoot.find(get_tree()).panel("bowling_hud") as BowlingHud).guide
	bowler.set_stance(-0.32, 4.4)
	await _hold_key(KEY_R, 2)
	await _hold_key(KEY_D, 110)
	assert_eq(bowler.spin, 1.0)
	var path: PackedVector3Array = guide.path
	assert_gt(path[0].z, bowler.foul_line_z, "the ball has to cross the seam")
	var sample: Vector3 = path[-1]
	for point: Vector3 in path:
		if point.z <= -16.0:
			sample = point
			break
	assert_gt(sample.x, bowler.stance_x + 0.25)
	assert_true(bowler.throw_ball(Bowler.PREVIEW_POWER))
	await wait_process_frames(2)
	assert_false(guide.is_visible_in_tree(), "the bowler has committed to the shot")
	assert_true(await wait_until(func() -> bool: return released == 1, 2.0, "release"))
	var ball: BowlingBall = bowler.ball
	var peak: float = ball.global_position.y
	for tick: int in 600:
		await get_tree().physics_frame
		peak = maxf(peak, ball.global_position.y)
		if ball.global_position.z <= sample.z:
			break
	assert_lt(peak, ball.lane_surface_y + BowlingBall.RADIUS_M + 0.01, "no bounce at the foul line")
	assert_lte(ball.global_position.z, sample.z)
	assert_almost_eq(ball.global_position.x, sample.x, 0.03, "live hook within 3 cm of the guide")


func test_controller_sets_stance_aim_spin_and_ball_and_throws() -> void:
	bowler.set_stance(0.0, 3.0)
	bowler.set_aim(0.0)
	bowler.set_spin(0.0)
	await _hold_axis(JOY_AXIS_LEFT_X, 1.0)
	assert_gt(bowler.stance_x, 0.0, "the left stick moves the stance")
	await _hold_axis(JOY_AXIS_LEFT_Y, 1.0)
	assert_gt(bowler.start_distance, 3.0, "the left stick moves the start back")
	await _hold_button(JOY_BUTTON_DPAD_RIGHT)
	assert_gt(bowler.aim_deg, 0.0, "d-pad right aims right")
	var aim: float = bowler.aim_deg
	await _hold_button(JOY_BUTTON_DPAD_LEFT)
	assert_lt(bowler.aim_deg, aim, "d-pad left aims left")
	await _hold_button(JOY_BUTTON_RIGHT_SHOULDER)
	assert_gt(bowler.spin, 0.0, "the right shoulder spins right")
	var spin: float = bowler.spin
	await _hold_button(JOY_BUTTON_LEFT_SHOULDER)
	assert_lt(bowler.spin, spin, "the left shoulder spins left")
	var weight: int = bowler.ball.weight_lb
	await _hold_button(JOY_BUTTON_DPAD_UP, 2)
	assert_ne(bowler.ball.weight_lb, weight, "d-pad up takes the next ball")
	await _hold_button(JOY_BUTTON_DPAD_DOWN, 2)
	assert_eq(bowler.ball.weight_lb, weight, "d-pad down takes the previous ball back")
	# The right trigger charges the throw; letting go bowls.
	_send(_joy_axis(JOY_AXIS_TRIGGER_RIGHT, 1.0))
	await wait_process_frames(HOLD_FRAMES)
	assert_true(bowler.charging, "the right trigger charges the throw")
	_send(_joy_axis(JOY_AXIS_TRIGGER_RIGHT, 0.0))
	assert_true(await wait_until(func() -> bool: return released == 1, 3.0, "the ball is released"), "the ball is released")
	assert_eq(released, 1, "letting go of the trigger bowls the ball")


func test_mouse_aims_and_throws() -> void:
	bowler.set_aim(0.0)
	_send(_mouse(MOUSE_BUTTON_WHEEL_DOWN, true))
	_send(_mouse(MOUSE_BUTTON_WHEEL_DOWN, false))
	await wait_process_frames(2)
	assert_almost_eq(bowler.aim_deg, 0.25, 0.001, "the wheel aims right")
	_send(_mouse(MOUSE_BUTTON_WHEEL_UP, true))
	_send(_mouse(MOUSE_BUTTON_WHEEL_UP, false))
	await wait_process_frames(2)
	assert_almost_eq(bowler.aim_deg, 0.0, 0.001, "the wheel aims left")
	_send(_mouse(MOUSE_BUTTON_LEFT, true))
	await wait_process_frames(HOLD_FRAMES)
	assert_true(bowler.charging, "holding the left button charges the throw")
	_send(_mouse(MOUSE_BUTTON_LEFT, false))
	assert_true(await wait_until(func() -> bool: return released == 1, 3.0, "the ball is released"), "the ball is released")
	assert_eq(released, 1, "releasing the left button bowls the ball")
