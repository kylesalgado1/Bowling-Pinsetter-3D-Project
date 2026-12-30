class_name Bowler
extends Node3D
## Throwing controls (SPEC section 5): starting position, ball choice, direction, power, spin and
## hook, for mouse, keyboard and controller (actions registered by Config).
##
## - toggle_curve switches move_left / move_right between stance (red guide) and spin (blue).
##   Both adjustments stay on the shot. center_shot resets them and the aim together.
## - move_forward / move_back: how far behind the foul line the approach starts.
## - aim_left / aim_right (or mouse wheel): direction. spin_left / spin_right: side rotation, the
##   hook's direction and strength. ball_next / ball_prev: the ball weight (on the rack only).
## - Hold throw: the power meter swings 0 -> 1 -> 0; release to bowl at that power.
## The bowler slides toward the line during the approach (slide length grows with power,
## gameplay_assumption); a sliding foot that crosses the foul line trips the foul sensor. The
## ball's result comes from the physics only: nothing here decides pinfall.

signal parameters_changed()
signal released(ball: BowlingBall)

const STANCE_LIMIT_M: float = 0.45
const START_DEFAULT_M: float = 4.4
const START_MIN_M: float = 0.8
const START_MAX_M: float = 4.8
const AIM_LIMIT_DEG: float = 4.0
## Gameplay ranges. The default rate is about 22 rad/s, as before.
const SPEED_MIN: float = 5.0
const SPEED_MAX: float = 9.5
const AXIS_ROTATION_LIMIT_DEG: float = 90.0
const AXIS_TILT_LIMIT_DEG: float = 60.0
const REV_RATE_MAX_RPM: float = 600.0
const REV_RATE_DEFAULT_RPM: float = 210.0
## gameplay_assumption: the approach and slide (a four-step approach ends in a slide).
## Estimated hand and slide limits in N, m/s and m/s².
const HAND_FORCE_N := 405.0
const APPROACH_SPEED := 8.4
const SLIDE_ACCEL := 34.0
const RACK_CLEARANCE := 0.36
## How the wrist turns the ball to its grip on the way to the line (estimates).
const WRIST_RATE := 9.0
const WRIST_SPEED := 7.0
const WRIST_ACCEL := 60.0
const RELEASE_WINDOW := 0.003
const SLIDE_BASE_M: float = 3.3
const SLIDE_POWER_M: float = 0.9
const RELEASE_AHEAD_M: float = 0.3
const METER_PERIOD_S: float = 1.6
## Before charging, the guide uses a typical release. During charging it follows the meter.
const PREVIEW_POWER: float = 0.75

var ball: BowlingBall = null
var ball_return: BallReturn = null
## Accepts input only while true (the player is in the bowler role and no panel has focus).
var input_enabled: bool = true
## Set by the interface while a text field or a modal panel has the keyboard: polled keys
## (throw, aim, spin) are ignored, since a focused LineEdit does not stop Input polling.
var ui_captured: bool = false
## When false, a throw is allowed only while the pinsetter is ready (no premature delivery).
var allow_premature: bool = false
## The pinsetter is ready for a ball (skipped when allow_premature: a premature delivery).
var ready_check: Callable = Callable()
## The game accepts a ball (false after the tenth frame). Always enforced, premature or not.
var game_check: Callable = Callable()

var stance_x: float = 0.0
var start_distance: float = START_DEFAULT_M
var curve_mode: bool = false
var aim_deg: float = 0.0
var spin: float = 0.0
var axis_tilt_deg: float = 0.0
var rev_rate_rpm: float = REV_RATE_DEFAULT_RPM
var power: float = 0.0
var charging: bool = false
var delivering: bool = false
var foul_line_z: float = 0.0

var _meter_time: float = 0.0
var _foot: RigidBody3D
var _slide_to: Vector3
var _release_power: float
var _raised := false
var _grip_stalled := 0.0


func setup(bowling_ball: BowlingBall, returner: BallReturn) -> void:
	ball = bowling_ball
	ball_return = returner
	var line: Node3D = ComponentRegistry.node_of(&"lane.foul_line")
	if line != null:
		foul_line_z = line.global_position.z
	_foot = RigidBody3D.new()
	_foot.name = "SlideFoot"
	_foot.gravity_scale = 0.0
	_foot.lock_rotation = true
	_foot.axis_lock_linear_y = true
	_foot.collision_layer = PhysicsLayers.FOOT
	_foot.collision_mask = 0
	var shape: CollisionShape3D = CollisionShape3D.new()
	var sphere: SphereShape3D = SphereShape3D.new()
	sphere.radius = 0.05
	shape.shape = sphere
	_foot.add_child(shape)
	add_child(_foot)
	_foot.global_position = stance_position()


## Where the bowler stands before the approach (on the approach, behind the line).
func stance_position() -> Vector3:
	return Vector3(stance_x, 0.05, foul_line_z + start_distance)


## The release direction (the lane runs toward -z).
func direction() -> Vector3:
	return Vector3(0.0, 0.0, -1.0).rotated(Vector3.UP, deg_to_rad(-aim_deg))


## Project the same release that a throw at this power will use. Only physics decides pinfall.
func preview_path(head_pin_z: float) -> PackedVector3Array:
	var strength: float = power if charging else PREVIEW_POWER
	return ball.preview_path(_release_point(_slide_end(strength)), direction() * release_speed(strength),
		release_spin(), head_pin_z)


func release_speed(strength: float) -> float:
	return lerpf(SPEED_MIN, SPEED_MAX, clampf(strength, 0.0, 1.0))


## Angular velocity about an axis turning from end-over-end toward side
## rotation. Tilt tips that axis away from the lane plane while preserving RPM.
func release_spin() -> Vector3:
	return ball.release_spin(direction(), rev_rate_rpm, deg_to_rad(axis_rotation_deg()), deg_to_rad(axis_tilt_deg))


func _slide_end(strength: float) -> Vector3:
	return stance_position() + Vector3.FORWARD * (SLIDE_BASE_M + SLIDE_POWER_M * strength)


func _release_point(foot: Vector3) -> Vector3:
	return Vector3(foot.x, ball.lane_surface_y + BowlingBall.RADIUS_M + 0.002, foot.z - RELEASE_AHEAD_M)


func can_throw() -> bool:
	if delivering or ball_return == null or not ball_return.on_rack:
		return false
	if game_check.is_valid() and not bool(game_check.call()):
		return false
	if allow_premature:
		return true
	return not ready_check.is_valid() or bool(ready_check.call())


func set_stance(x: float, distance: float) -> void:
	stance_x = clampf(x, -STANCE_LIMIT_M, STANCE_LIMIT_M)
	start_distance = clampf(distance, START_MIN_M, START_MAX_M)
	parameters_changed.emit()


func set_aim(degrees: float) -> void:
	aim_deg = clampf(degrees, -AIM_LIMIT_DEG, AIM_LIMIT_DEG)
	parameters_changed.emit()


func set_spin(value: float) -> void:
	spin = clampf(value, -1.0, 1.0)
	parameters_changed.emit()


func axis_rotation_deg() -> float:
	return spin * AXIS_ROTATION_LIMIT_DEG


func set_axis_rotation(degrees: float) -> void:
	set_spin(degrees / AXIS_ROTATION_LIMIT_DEG)


func set_axis_tilt(degrees: float) -> void:
	axis_tilt_deg = clampf(degrees, -AXIS_TILT_LIMIT_DEG, AXIS_TILT_LIMIT_DEG)
	parameters_changed.emit()


func set_rev_rate(rpm: float) -> void:
	rev_rate_rpm = clampf(rpm, 0.0, REV_RATE_MAX_RPM)
	parameters_changed.emit()


func select_weight(weight: int) -> bool:
	if not BowlingBall.WEIGHTS_LB.has(weight) or ball_return == null or not ball_return.on_rack:
		return false
	ball.set_weight(weight)
	parameters_changed.emit()
	return true


func cycle_weight(step: int) -> void:
	var index: int = BowlingBall.WEIGHTS_LB.find(ball.weight_lb)
	var next: int = BowlingBall.WEIGHTS_LB[wrapi(index + step, 0, BowlingBall.WEIGHTS_LB.size())]
	select_weight(next)


## Stops a throw in progress (the lane was reset): no release, the bowler back at the stance.
## The caller puts the ball back on the rack.
func cancel() -> void:
	charging = false
	delivering = false
	if _foot != null:
		_foot.sleeping = false


func throw_ball(throw_power: float) -> bool:
	if not can_throw():
		return false
	delivering = true
	_release_power = clampf(throw_power, 0.0, 1.0)
	_slide_to = _slide_end(_release_power)
	_grip_stalled = 0.0
	_raised = false
	ball_return.release_from_return()
	ball.cancel_launch()
	ball.wipe()
	ball.freeze = false
	ball.sleeping = false
	return true


## A force-limited drive brakes according to the remaining distance. Contact
## can slow or prevent a pickup. No elapsed time advances the delivery.
static func _drive(offset: Vector3, velocity: Vector3, limit: float, delta: float) -> Vector3:
	var gap := offset.length()
	var braking := sqrt(1.6 * limit * gap)
	var speed := minf(APPROACH_SPEED, minf(braking, gap * 48.0))
	return ((offset.normalized() * speed - velocity) / delta).limit_length(limit)


func _physics_process(delta: float) -> void:
	if _foot == null:
		return
	var step := (_slide_to if delivering else stance_position()) - _foot.global_position
	step.y = 0.0
	if step.length_squared() > 1.0e-8 or not _foot.sleeping:
		_foot.apply_central_force(_foot.mass * _drive(step, _foot.linear_velocity, SLIDE_ACCEL, delta))
	if not delivering:
		return
	var release := _release_point(_slide_to)
	var at := ball.global_position
	var clear_y := ball_return.rack_point.y + RACK_CLEARANCE
	if at.y > clear_y - 0.12:
		_raised = true
	# Pick up clear of the rails before swinging the ball across the cap.
	# Lower it onto the approach only after it clears the rack hardware.
	var aim := release
	var lifting := not _raised or absf(at.x - ball_return.rack_point.x) < 0.36
	if not _raised:
		aim = Vector3(at.x, clear_y, at.z)
	elif lifting:
		aim = Vector3(release.x, clear_y, at.z)
	else:
		# Keep the underside clear of the boards until the last reach.
		aim.y += clampf((at.z - release.z - 0.7) * 0.08, 0.0, 0.1)
	var offset := aim - at
	var across := offset.slide(Vector3.FORWARD)
	var speed := ball.linear_velocity
	var grip := minf(56.0, HAND_FORCE_N / ball.mass - BowlingBall.GRAVITY)
	var accel := _drive(across, speed.slide(Vector3.FORWARD), grip if lifting else 0.72 * grip, delta)
	if not lifting and across.length() < RELEASE_WINDOW and -offset.z < RELEASE_WINDOW and step.length() < RELEASE_WINDOW:
		_release()
		return
	# Reserve enough force to keep the sphere clear of the rack. The
	# remaining force accelerates the swing towards the release plane.
	var run := maxf(0.0, -offset.z)
	var room := sqrt(maxf(0.0, grip * grip - accel.length_squared()))
	var swing := minf(release_speed(_release_power), APPROACH_SPEED)
	if across.length() > RELEASE_WINDOW or step.length() > RELEASE_WINDOW:
		swing = minf(swing, sqrt(1.5 * grip * run))
	# Share the final few centimetres across the available physics steps
	# to avoid overshooting the foul line by a whole frame.
	var approach := swing
	if run < 0.8 and swing > 0.0:
		var steps := maxf(1.0, ceilf(run / (delta * swing) - 0.05))
		approach = run / (steps * delta)
	accel.z = clampf((-approach - speed.z) / delta, -room, room)
	ball.apply_central_force((accel + Vector3.UP * BowlingBall.GRAVITY) * ball.mass)
	if _raised:
		_turn_to_grip(delta)
	# Drop the grip if solid hardware traps the ball during pickup.
	if ball.get_contact_count() > 0 and ball.linear_velocity.length() < 0.05 and at.distance_to(aim) > 0.02:
		_grip_stalled += delta
		if _grip_stalled > 0.5:
			cancel()
			ball_return.put_down_by_hand()
	else:
		_grip_stalled = 0.0


## Clear of the rack the hand turns the ball to the grip it will release with.
func _turn_to_grip(delta: float) -> void:
	var turn := (ball.grip(release_spin(), direction()) * ball.global_basis.inverse()).get_rotation_quaternion()
	if turn.w < 0.0:
		turn = -turn
	var wanted := (turn.get_axis() * turn.get_angle() * WRIST_RATE).limit_length(WRIST_SPEED) if turn.get_angle() > 0.0005 else Vector3.ZERO
	ball.apply_torque(ball.inertia * (wanted - ball.angular_velocity).limit_length(WRIST_ACCEL * delta) / delta)


func _release() -> void:
	# The player's release is an impulse and a wrist torque at the
	# actual grip. The next contact, even on this tick, belongs to Jolt.
	ball.apply_central_impulse(ball.mass * (direction() * release_speed(_release_power) - ball.linear_velocity))
	ball.apply_torque_impulse(ball.inertia * (release_spin() - ball.angular_velocity))
	delivering = false
	EventBus.ball_released.emit(ball.ball_id(), float(ball.weight_lb))
	released.emit(ball)


func _process(delta: float) -> void:
	if not input_enabled or ui_captured or delivering:
		charging = false
		return
	if Input.is_action_just_pressed(&"toggle_curve"):
		curve_mode = not curve_mode
		parameters_changed.emit()
	if Input.is_action_just_pressed(&"center_shot"):
		set_aim(0.0)
		set_spin(0.0)
		set_axis_tilt(0.0)
		set_rev_rate(REV_RATE_DEFAULT_RPM)
		set_stance(0.0, START_DEFAULT_M)
	var move: float = Input.get_axis(&"move_left", &"move_right")
	var depth: float = Input.get_axis(&"move_forward", &"move_back")
	var spin_axis: float = Input.get_axis(&"spin_left", &"spin_right")
	if curve_mode:
		spin_axis = clampf(spin_axis + move, -1.0, 1.0)
		move = 0.0
	if not is_zero_approx(move) or not is_zero_approx(depth):
		set_stance(stance_x + move * 0.6 * delta, start_distance + depth * 1.2 * delta)
	var aim: float = Input.get_axis(&"aim_left", &"aim_right")
	if not is_zero_approx(aim):
		set_aim(aim_deg + aim * 3.0 * delta)
	if not is_zero_approx(spin_axis):
		set_spin(spin + spin_axis * 1.2 * delta)
	if Input.is_action_just_pressed(&"ball_next"):
		cycle_weight(1)
	if Input.is_action_just_pressed(&"ball_prev"):
		cycle_weight(-1)
	if Input.is_action_just_pressed(&"throw") and can_throw():
		charging = true
		_meter_time = 0.0
	if charging:
		_meter_time += delta
		power = 1.0 - absf(1.0 - fmod(_meter_time / (METER_PERIOD_S / 2.0), 2.0))
		parameters_changed.emit()
		if Input.is_action_just_released(&"throw"):
			charging = false
			throw_ball(power)


func _unhandled_input(event: InputEvent) -> void:
	if not input_enabled or ui_captured or delivering:
		return
	var mouse: InputEventMouseButton = event as InputEventMouseButton
	if mouse != null and mouse.pressed:
		if mouse.button_index == MOUSE_BUTTON_WHEEL_UP:
			set_aim(aim_deg - 0.25)
		elif mouse.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			set_aim(aim_deg + 0.25)
