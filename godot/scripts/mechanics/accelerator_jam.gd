class_name AcceleratorJam
extends Area3D
## One detector per shared accelerator. The core records one BA obstruction. Here it can be
## several distinct BowlingBall bodies, including the bowler's actual delivery. A lodged ball
## stays in the service list until it is set down clear, even while in the player's hand.

const ASSEMBLY: StringName = &"ball_accelerator.assembly"
const CLEAR: StringName = &"clear_obstruction"
## Gameplay geometry at the rear channel, in metres relative to the accelerator mesh.
const CHANNEL_RISE_M: float = 0.13
const BALL_PITCH_M: float = BowlingBall.DIAMETER_M + 0.006
const SETTLE_S: float = 0.4

var _lane: BowlingLane
var _mouth: Vector3
var _pending: Array[BowlingBall] = []
var _house: Array[BowlingBall] = []
var _still: Dictionary[BowlingBall, float] = {}
var _servicing: bool = false
var _owner: int = LaneController.PLAYABLE
var _detected: BowlingBall
var _saved: Dictionary = {}


func setup(lane: BowlingLane) -> void:
	_lane = lane
	lane.controller.accelerator = self
	lane.ball_return.accelerator = self
	var bounds: AABB = ComponentRegistry.world_aabb(ASSEMBLY)
	_mouth = Vector3(bounds.get_center().x, bounds.position.y + CHANNEL_RISE_M + BowlingBall.RADIUS_M, bounds.position.z)
	var shape: BoxShape3D = BoxShape3D.new()
	shape.size = Vector3(bounds.size.x, BowlingBall.DIAMETER_M, BALL_PITCH_M * 2.0)
	var detector: CollisionShape3D = CollisionShape3D.new()
	detector.shape = shape
	add_child(detector)
	global_position = _mouth + Vector3.BACK * BALL_PITCH_M * 0.5
	collision_layer = PhysicsLayers.SENSORS
	collision_mask = PhysicsLayers.BALL
	body_exited.connect(func(body: Node3D) -> void: _still.erase(body))
	EventBus.component_state_changed.connect(_component_changed)
	EventBus.lane_reset.connect(reset)
	reset()


func blocked() -> bool:
	return not _pending.is_empty()


func lodged(ball: BowlingBall) -> bool:
	return _pending.has(ball)


func manages(ball: BowlingBall) -> bool:
	return lodged(ball) or _house.has(ball)


func _core_blocked() -> bool:
	return str(_lane.controller.physical_field(ASSEMBLY, ComponentStore.FIELD_OBSTRUCTION)) == "ball"


func _component_changed(id: StringName, field: StringName, value: Variant) -> void:
	if id == ASSEMBLY and field == ComponentStore.FIELD_OBSTRUCTION and str(value) == "ball" and not blocked():
		# A training fault supplies the first house ball only when the detector didn't find one.
		lodge(_detected if _detected != null else _new_house_ball(12))


func _new_house_ball(weight: int) -> BowlingBall:
	var ball: BowlingBall = BowlingBall.create(weight)
	ball.name = "HouseBall"
	_lane.add_child(ball)
	return ball


## Fill empty spaces from the service end without moving balls still wedged farther in.
func next_position() -> Vector3:
	var point: Vector3 = _mouth
	for i: int in _pending.size():
		var occupied: bool = false
		for ball: BowlingBall in _pending:
			if point.distance_to(ball.global_position) < BowlingBall.DIAMETER_M:
				occupied = true
				break
		if not occupied:
			break
		point.z += BALL_PITCH_M
	return point


func lodge(ball: BowlingBall) -> void:
	if lodged(ball):
		return
	if not _servicing:
		_owner = _lane.controller.accelerator_owner()
	if ball == _lane.ball:
		_lane.ball_return.take()
	elif not _house.has(ball):
		_house.append(ball)
		ball.collision_mask |= PhysicsLayers.BALL
	ball.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	ball.freeze = true
	ball.angular_velocity = Vector3.ZERO
	ball.linear_velocity = Vector3.ZERO
	ball.global_position = next_position()
	_pending.append(ball)


func _physics_process(delta: float) -> void:
	if _servicing and _lane.controller.pair.power.contactors_on:
		_servicing = false
	# A passing ball is not a jam. Only a ball actually at rest in the mouth qualifies.
	for body: Node3D in get_overlapping_bodies():
		var ball: BowlingBall = body as BowlingBall
		if ball == null or lodged(ball) or ball.collision_layer == 0 or ball.is_queued_for_deletion():
			continue
		if ball == _lane.ball and (_lane.ball_return.on_rack or _lane.ball_return.is_travelling()):
			continue
		if ball.linear_velocity.length() > BallReturn.AT_REST_SPEED_M_S:
			_still.erase(ball)
			continue
		_still[ball] = _still.get(ball, 0.0) + delta
		if _still[ball] < SETTLE_S:
			continue
		if blocked() or _servicing:
			# An obstruction can recur after the repair step was verified with power off.
			# Retain the same physical body without injecting a second core incident.
			lodge(ball)
		elif _lane.controller.pair.link.energized() and not _lane.controller.is_case_open():
			# The incident notifies _component_changed synchronously with this exact body.
			_detected = ball
			_lane.controller.inject_variant("BA", "ball_in_accelerator")
			_detected = null
			_still[ball] = 0.0


func _ladder() -> RearLadder:
	return RearLadder.for_gap(get_tree(), LaneController.LANE_NUMBERS[LaneController.PLAYABLE])


func pickup_refusal(ball: BowlingBall) -> String:
	if not lodged(ball):
		return ""
	var controller: LaneController = _lane.controller
	var owner: LaneSimulation = controller.pair.lane(_owner)
	if not (owner.safety.stop_run_at_stop or owner.safety.mechanic_stop_switch_off):
		return "Set lane %d to STOP before servicing the accelerator." % LaneController.LANE_NUMBERS[_owner]
	if controller.pair.power.main_power_on or controller.pair.power.contactors_on:
		return "Isolate the pair with main power OFF."
	if controller.pair.link.energized() or not _lane.view.driver.paused or _lane.ball_return.is_travelling():
		return "Wait for the machinery and ball return to stop."
	var ladder: RearLadder = _ladder()
	if ladder == null or ladder.is_home() or ladder.carried:
		return "Remove the accelerator ladder and set it aside first."
	return ""


## The operator and direct event paths both pass through LaneController before reaching the pair.
func restart_refusal() -> String:
	# Check even a newly arrived ball, before its settle timer can mature.
	if blocked() or (_servicing and has_overlapping_bodies()):
		return "Remove all jammed balls and set them clear before restarting."
	if _servicing:
		var ladder: RearLadder = _ladder()
		if ladder == null or not ladder.is_home():
			return "Install the accelerator ladder before restoring power."
	return ""


## This is called by HandGrab only after a successful collision-checked placement.
func placed(ball: BowlingBall) -> void:
	if not lodged(ball):
		return
	_servicing = true
	_pending.erase(ball)
	if ball == _lane.ball:
		_lane.ball_return.put_down_by_hand()
	# Recheck the throat before certifying clearance. An additional ball can arrive while
	# the player carries the first one, even before it has met the detector's dwell time.
	for body: Node3D in get_overlapping_bodies():
		if body is BowlingBall and body != ball and not body.is_queued_for_deletion() and not lodged(body):
			lodge(body)
	if not blocked() and _core_blocked():
		_lane.controller.interact(ASSEMBLY, CLEAR)


func reset() -> void:
	_still.clear()
	_pending.clear()
	for ball: BowlingBall in _house:
		ball.queue_free()
	_house.clear()
	_servicing = _saved.get("servicing", false)
	_owner = int(_saved.get("owner", LaneController.PLAYABLE))
	if _core_blocked() or _servicing:
		for record: Dictionary in _saved.get("pending", []):
			if record["delivery"]:
				_lane.ball.set_weight(int(record["weight"]))
				lodge(_lane.ball)
			else:
				lodge(_new_house_ball(int(record["weight"])))
		if not blocked() and _core_blocked():
			# A save predating the service detector still has the original core obstruction.
			lodge(_new_house_ball(12))
	for record: Dictionary in _saved.get("floor", []):
		var ball: BowlingBall = _new_house_ball(int(record["weight"]))
		var point: Array = record["at"]
		ball.global_position = Vector3(point[0], point[1], point[2])
		ball.collision_mask |= PhysicsLayers.BALL
		_house.append(ball)
	_saved = {}


func cancel_lift(ball: BowlingBall) -> void:
	ball.global_position = next_position()


## The entire ball must fit on the aisle floor, clear of the channel, the mounting and other
## balls. A failed placement keeps the body in hand and the BA case open.
func floor_position(point: Vector3) -> Vector3:
	var ladder: RearLadder = _ladder()
	if ladder == null or point.z > ladder.back_z - BowlingBall.RADIUS_M:
		return Vector3.INF
	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(point, point + Vector3.DOWN * 2.2, HandGrab.HOLD_MASK)
	var hit: Dictionary = space.intersect_ray(query)
	if hit.is_empty() or not HandGrab.put_down_refusal(hit).is_empty() or (hit["normal"] as Vector3).y < 0.99:
		return Vector3.INF
	var rest: Vector3 = hit["position"]
	if absf(rest.y - ladder.base_y) > 0.05:
		return Vector3.INF
	rest.y += BowlingBall.RADIUS_M + 0.005
	var sphere: SphereShape3D = SphereShape3D.new()
	sphere.radius = BowlingBall.RADIUS_M
	var fit: PhysicsShapeQueryParameters3D = PhysicsShapeQueryParameters3D.new()
	fit.shape = sphere
	fit.transform.origin = rest
	fit.collision_mask = PhysicsLayers.INTERACTION_MASK | PhysicsLayers.PLAYER
	return rest if space.intersect_shape(fit, 1).is_empty() else Vector3.INF


## Saves replay the pair's single BA condition separately. Record the bodies in channel order,
## preserving which one belongs to BallReturn. A lift in progress resumes wedged on load.
func to_save() -> Dictionary:
	var pending: Array = []
	var floor_balls: Array = []
	for ball: BowlingBall in _pending:
		pending.append({"delivery": ball == _lane.ball, "weight": ball.weight_lb})
	for ball: BowlingBall in _house:
		if not lodged(ball):
			var p: Vector3 = ball.global_position
			floor_balls.append({"weight": ball.weight_lb, "at": [p.x, p.y, p.z]})
	return {"pending": pending, "floor": floor_balls, "servicing": _servicing, "owner": _owner}


func restore_on_reset(saved: Dictionary) -> void:
	_saved = saved


static func valid_save(saved: Variant) -> bool:
	if not saved is Dictionary:
		return false
	if saved.is_empty():
		return true
	if not saved.get("servicing") is bool or not saved.get("pending") is Array or not saved.get("floor") is Array:
		return false
	# JSON returns lane indices as floats.
	var owner: Variant = saved.get("owner", LaneController.PLAYABLE)
	if not (owner is int or owner is float) or (owner != LaneController.PLAYABLE and owner != LaneController.PARTNER):
		return false
	var has_delivery: bool = false
	for record: Variant in saved["pending"] + saved["floor"]:
		if not record is Dictionary or not BowlingBall.WEIGHTS_LB.has(record.get("weight")):
			return false
	for record: Dictionary in saved["pending"]:
		if not record.get("delivery") is bool or (record["delivery"] and has_delivery):
			return false
		has_delivery = has_delivery or record["delivery"]
	for record: Dictionary in saved["floor"]:
		if not record.get("at") is Array or record["at"].size() != 3:
			return false
		for coord: Variant in record["at"]:
			if not (coord is float or coord is int) or not is_finite(float(coord)):
				return false
	return true
