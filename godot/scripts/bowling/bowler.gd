class_name Bowler
extends Node3D
## Throwing controls (SPEC section 5): starting position, ball choice, direction, power, spin and
## hook, for mouse, keyboard and controller (actions registered by Config).
##
## - move_left / move_right: stance across the approach (boards). move_forward / move_back: how far
##   behind the foul line the approach starts.
## - aim_left / aim_right (or mouse wheel): direction. spin_left / spin_right: side rotation, the
##   hook's direction and strength. ball_next / ball_prev: the ball weight (on the rack only).
## - Hold throw: the power meter swings 0 -> 1 -> 0; release to bowl at that power.
## The bowler slides toward the line during the approach (slide length grows with power,
## gameplay_assumption); a sliding foot that crosses the foul line trips the foul sensor. The
## ball's result comes from the physics only: nothing here decides pinfall.

signal parameters_changed()
signal released(ball: BowlingBall)

const STANCE_LIMIT_M: float = 0.45
const START_MIN_M: float = 0.8
const START_MAX_M: float = 4.8
const AIM_LIMIT_DEG: float = 4.0
## gameplay_assumption: release speeds of 5 to 9.5 m/s, side rotation up to 22 rad/s.
const SPEED_MIN: float = 5.0
const SPEED_MAX: float = 9.5
const SIDE_SPIN_MAX: float = 22.0
## gameplay_assumption: the approach and slide (a four-step approach ends in a slide).
const APPROACH_TIME_S: float = 0.9
const SLIDE_BASE_M: float = 3.3
const SLIDE_POWER_M: float = 0.9
const METER_PERIOD_S: float = 1.6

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
var start_distance: float = 4.4
var aim_deg: float = 0.0
var spin: float = 0.0
var power: float = 0.0
var charging: bool = false
var delivering: bool = false
var foul_line_z: float = 0.0

var _meter_time: float = 0.0
var _foot: AnimatableBody3D = null
var _slide_time: float = -1.0
var _slide_from: Vector3 = Vector3.ZERO
var _slide_to: Vector3 = Vector3.ZERO
var _release_power: float = 0.0
var _foot_return_s: float = -1.0


func setup(bowling_ball: BowlingBall, returner: BallReturn) -> void:
	ball = bowling_ball
	ball_return = returner
	var line: Node3D = ComponentRegistry.node_of(&"lane.foul_line")
	if line != null:
		foul_line_z = line.global_position.z
	_foot = AnimatableBody3D.new()
	_foot.name = "SlideFoot"
	_foot.sync_to_physics = false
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
	if _foot != null and not delivering:
		_foot.global_position = stance_position()
	parameters_changed.emit()


func set_aim(degrees: float) -> void:
	aim_deg = clampf(degrees, -AIM_LIMIT_DEG, AIM_LIMIT_DEG)
	parameters_changed.emit()


func set_spin(value: float) -> void:
	spin = clampf(value, -1.0, 1.0)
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
	_slide_time = -1.0
	_foot_return_s = -1.0
	charging = false
	delivering = false
	if _foot != null:
		_foot.global_position = stance_position()


## Starts the approach at `power` (0..1). Returns false when a throw is not allowed now.
func throw_ball(throw_power: float) -> bool:
	if not can_throw():
		return false
	delivering = true
	_release_power = clampf(throw_power, 0.0, 1.0)
	ball_return.take()
	_slide_from = stance_position()
	var slide: float = SLIDE_BASE_M + SLIDE_POWER_M * _release_power
	_slide_to = _slide_from + Vector3(0.0, 0.0, -slide)
	_slide_time = 0.0
	return true


func _physics_process(delta: float) -> void:
	if _foot_return_s >= 0.0:
		_foot_return_s -= delta
		if _foot_return_s < 0.0 and not delivering:
			_foot.global_position = stance_position()
	if _slide_time >= 0.0:
		_slide_time += delta
		var t: float = minf(_slide_time / APPROACH_TIME_S, 1.0)
		_foot.global_position = _slide_from.lerp(_slide_to, t)
		# The ball swings with the bowler until the release at the end of the slide.
		ball.global_position = _foot.global_position + Vector3(0.0, 0.25, -0.3)
		if t >= 1.0:
			_slide_time = -1.0
			_release()


func _release() -> void:
	var speed: float = lerpf(SPEED_MIN, SPEED_MAX, _release_power)
	var dir: Vector3 = direction()
	var at: Vector3 = Vector3(_foot.global_position.x, ball.lane_surface_y + BowlingBall.RADIUS_M + 0.002, _foot.global_position.z - 0.3)
	# Side rotation about the direction of travel: friction on the dry back end turns it into hook
	# toward +x for spin > 0 (BowlingBall._integrate_forces).
	ball.launch(at, dir * speed, dir * (spin * SIDE_SPIN_MAX))
	delivering = false
	EventBus.ball_released.emit(ball.ball_id(), float(ball.weight_lb))
	released.emit(ball)
	# The foot returns to the stance a moment after the delivery (the bowler walks back).
	_foot_return_s = 1.0


func _process(delta: float) -> void:
	if not input_enabled or ui_captured:
		charging = false
		return
	var move: float = Input.get_axis(&"move_left", &"move_right")
	var depth: float = Input.get_axis(&"move_forward", &"move_back")
	if not is_zero_approx(move) or not is_zero_approx(depth):
		set_stance(stance_x + move * 0.6 * delta, start_distance + depth * 1.2 * delta)
	var aim: float = Input.get_axis(&"aim_left", &"aim_right")
	if not is_zero_approx(aim):
		set_aim(aim_deg + aim * 3.0 * delta)
	var spin_axis: float = Input.get_axis(&"spin_left", &"spin_right")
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
	if not input_enabled:
		return
	var mouse: InputEventMouseButton = event as InputEventMouseButton
	if mouse != null and mouse.pressed:
		if mouse.button_index == MOUSE_BUTTON_WHEEL_UP:
			set_aim(aim_deg - 0.25)
		elif mouse.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			set_aim(aim_deg + 0.25)
