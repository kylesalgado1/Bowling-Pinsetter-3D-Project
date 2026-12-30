extends RefCounted
## A mouse-controlled spring grip. The hand has a finite reach and force.
## Only Jolt moves the sphere, including when the grip loads another ball.
const METRES_PER_PIXEL := 0.0025
const WALKWAY_DEPTH_M := 0.76
const BLOCKED := "Stop both lanes and open the mini door before gripping the ball."
# Estimated two-handed grip, in N, N/m and m/s.
const MAX_FORCE := 155.0
const STIFFNESS := 2350.0
const MAX_HAND_SPEED := 1.35
const DOOR_TOLERANCE := 0.040

var number: int
var channel: PairReturn
var body: BowlingBall
var start: Vector3
var incoming_guide: Dictionary = {}
var _hand: Vector3
var _depth: float
var _reach: float
var _outward: float
var _rear := false
var _pulling := false


func prepare(pair: PairReturn, ball: BowlingBall) -> bool:
	if not pair.held_open() or ball.freeze:
		return false
	channel = pair
	body = ball
	number = pair.first + pair.active_side
	start = body.global_position
	_hand = start
	_outward = -1.0 if pair.active_side == 0 else 1.0
	_rear = pair.in_rear_pocket(body)
	_depth = pair.door_entry(pair.active_side).z
	_reach = absf(MachinePairAssembly.center(number - 1) - pair.axis_x)
	if _rear:
		_depth = pair.doors[pair.active_side].global_position.z - WALKWAY_DEPTH_M
	return true


func at_door() -> bool:
	return absf(body.global_position.z - _depth) <= DOOR_TOLERANCE


func clear_of_channel() -> bool:
	return (body.global_position.x - channel.axis_x) * _outward >= PairReturn.ENTRY_OFFSET_M


func progress() -> float:
	var depth := absf(start.z - _depth)
	var lateral := (_reach - (start.x - channel.axis_x) * _outward)
	var left := absf(body.global_position.z - _depth) + maxf(0.0, _reach - (body.global_position.x - channel.axis_x) * _outward)
	return clampf(1.0 - left / maxf(depth + lateral, 0.001), 0.0, 1.0)


static func hint(rear: bool, at_opening: bool, side: int, camera: Camera3D) -> String:
	if not at_opening:
		return "Hold left mouse and drag down through the rear opening." if rear else "Hold left mouse and drag down to the mini door."
	var outward := -1.0 if side == 0 else 1.0
	var direction := "right" if outward * camera.global_basis.x.x > 0.0 else "left"
	if rear:
		return "Hold left mouse and drag %s over the rear walkway." % direction
	return "Hold left mouse and drag %s through the open mini door." % direction


func instruction(camera: Camera3D) -> String:
	if clear_of_channel():
		return "Ball over the rear walkway." if _rear else "Ball over the belt."
	return hint(_rear, at_door(), number - channel.first, camera)


## Each axis moves independently. The mouse can load the side of the
## housing, reverse, or push another ball without committing to a stroke.
func advance(motion: Vector2, camera: Camera3D) -> void:
	if not motion.is_zero_approx():
		_pulling = true
		_hand.x = clampf(_hand.x + motion.x * signf(camera.global_basis.x.x) * METRES_PER_PIXEL,
				channel.axis_x - _reach, channel.axis_x + _reach)
		_hand.z = clampf(_hand.z - motion.y * METRES_PER_PIXEL, _depth, maxf(_depth, start.z))
		body.sleeping = false
	if not _pulling or body.sleeping:
		return
	# Support the weight at rail height so the ball can climb out of the
	# low drum seat. The panel, lip and other bodies still take contact.
	_hand.y = channel.track.RUN_Y
	var damping := 2.0 * sqrt(STIFFNESS * body.mass)
	var tension := ((_hand - body.global_position) * STIFFNESS).limit_length(damping * MAX_HAND_SPEED)
	var support := Vector3.UP * body.mass * BowlingBall.GRAVITY
	body.apply_central_force((tension - damping * body.linear_velocity + support).limit_length(MAX_FORCE))
