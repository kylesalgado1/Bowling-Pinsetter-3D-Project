class_name BallReturn
extends Node3D
## The working ball return (SPEC section 4): the ball leaves the pit through the ball door, the
## accelerator sends it back under the lane, and it comes up at the rack (ball_returned).
##
## Track 2: a rigid 217 mm ball cannot pass the modelled ball door, so the ball is carried on a
## path past it (assets/README.md "Open issues", item 3). The return track under the approach is
## not modelled, so that part of the path is hidden under the floor. The ball door and cushion
## play their documented clips (OSM p.1-9) as the ball passes; they are not machine events.
## Path places come from the registered parts; speed and timing are gameplay_assumption.

signal ball_on_rack(ball: BowlingBall)

const SPEED_M_S: float = 3.0
## The ball is caught once it has been in the pit this long (it rolls onto the cushion first).
const PIT_DWELL_S: float = 0.8
## A free ball that comes to rest anywhere but the pit (bounced off the lowered sweep over the
## capping, stopped on the lane) is out of play: after this long at rest it is put back on the
## rack, as a bowler would fetch it (gameplay_assumption; the machine never returns such a ball).
const OUT_OF_PLAY_S: float = 2.5
const AT_REST_SPEED_M_S: float = 0.05

var ball: BowlingBall = null
var driver: MotionDriver = null
var rack_point: Vector3 = Vector3(0.9, 0.85, 3.6)
var on_rack: bool = true

var _points: PackedVector3Array = PackedVector3Array()
var _travel: float = -1.0
var _pit_time: float = 0.0
var _rest_time: float = 0.0
var _pit_edge_z: float = -19.1563625
var _deck_y: float = 0.0


func setup(bowling_ball: BowlingBall, motion_driver: MotionDriver) -> void:
	ball = bowling_ball
	driver = motion_driver
	var rack: AABB = ComponentRegistry.world_aabb(&"lane.ball_rack")
	if rack.size != Vector3.ZERO:
		rack_point = Vector3(rack.get_center().x, rack.end.y + BowlingBall.RADIUS_M - 0.05, rack.get_center().z)
	var pit: Node3D = ComponentRegistry.node_of(&"lane.pit")
	if pit != null:
		_pit_edge_z = pit.global_position.z
	var door: Node3D = ComponentRegistry.node_of(&"ball_return.ball_door")
	var accelerator: Node3D = ComponentRegistry.node_of(&"ball_accelerator.assembly")
	_points = PackedVector3Array()
	_points.append(Vector3.ZERO)  # the ball's place when caught (set at catch time)
	if door != null:
		_points.append(door.global_position)
	if accelerator != null:
		_points.append(accelerator.global_position)
	var under: float = _deck_y - 0.35
	_points.append(Vector3(rack_point.x, under, _points[_points.size() - 1].z))
	_points.append(Vector3(rack_point.x, under, rack_point.z))
	_points.append(rack_point)
	put_on_rack()


## The ball rests on the rack, frozen, ready to be picked up.
func put_on_rack() -> void:
	_travel = -1.0
	_pit_time = 0.0
	_rest_time = 0.0
	ball.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	ball.freeze = true
	ball.linear_velocity = Vector3.ZERO
	ball.angular_velocity = Vector3.ZERO
	ball.global_position = rack_point
	on_rack = true


## The bowler took the ball for a delivery.
func take() -> void:
	on_rack = false
	_travel = -1.0
	_pit_time = 0.0
	_rest_time = 0.0


func is_travelling() -> bool:
	return _travel >= 0.0


func _physics_process(delta: float) -> void:
	if on_rack or ball == null:
		return
	if _travel < 0.0:
		var p: Vector3 = ball.global_position
		var in_pit: bool = p.z < _pit_edge_z and p.y < _deck_y
		_pit_time = _pit_time + delta if in_pit else 0.0
		if _pit_time >= PIT_DWELL_S:
			_catch()
			return
		var resting: bool = not in_pit and not ball.freeze and ball.linear_velocity.length() < AT_REST_SPEED_M_S
		_rest_time = _rest_time + delta if resting else 0.0
		if _rest_time >= OUT_OF_PLAY_S:
			_rest_time = 0.0
			put_on_rack()
			ball_on_rack.emit(ball)
			EventBus.ball_returned.emit(ball.ball_id())
		return
	_travel += SPEED_M_S * delta
	var total: float = _length()
	ball.global_position = _point_at(minf(_travel, total))
	if _travel >= total:
		put_on_rack()
		ball_on_rack.emit(ball)
		EventBus.ball_returned.emit(ball.ball_id())


func _catch() -> void:
	ball.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	ball.freeze = true
	_points[0] = ball.global_position
	_travel = 0.0
	if driver != null:
		driver.play(&"ball_return.ball_door", &"open_close", PackedStringArray(), 0.0, -1.0, false, false)
		driver.play(&"ball_return.ball_cushion", &"absorb_impact", PackedStringArray(), 0.0, -1.0, false, false)


func _length() -> float:
	var total: float = 0.0
	for i: int in range(1, _points.size()):
		total += _points[i - 1].distance_to(_points[i])
	return total


func _point_at(distance: float) -> Vector3:
	var remaining: float = distance
	for i: int in range(1, _points.size()):
		var segment: float = _points[i - 1].distance_to(_points[i])
		if remaining <= segment:
			return _points[i - 1].lerp(_points[i], remaining / maxf(segment, 0.0001))
		remaining -= segment
	return _points[_points.size() - 1]
