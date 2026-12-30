extends RefCounted
## Reduced coordinates for the pinsetter. The motor integrates the output
## shaft and the guard integrates its fall. Each rigid link is constrained
## by that measured coordinate, its pin centres and its mechanical stops.
## Dimensions in metres from tools/blender/pinsetter/{layout,sweep,table}.
const CRANK := Vector2(-0.0187185454, 0.1689663163)
const SHAFT := Vector2(-0.19, -0.31)
const LEVER := Vector2(-0.238384488, 0.126751281)
const LINK := 0.26942319
const ARM := Vector2(-0.630603924, -1.009177234)
const ROD := 0.30
const RAIL := 0.64 - 1.63
const SET_TRAVEL := 0.4275
const DETECT_TRAVEL := 0.266507
const ROLLER := Vector2(0.168, -0.173)
const GUARD_ANGLE := deg_to_rad(75.0)
const GUARD_ARM_M := 0.295
const GUARD_DAMPING := 6.0
## Estimated effective inertia in kg·m² and return torque in N·m.
const GUARD_INERTIA := 0.62
const GUARD_LIFT_TORQUE := 34.0

var carriage := 0.0
var rocker := 0.0
var link := 0.0
var pushrod := 0.0
var axle := 0.0
var _last := -1.0


## Same effective pendulum as GsLinkage in native/physics/drive.cpp.
## The first coordinate is hinge angle expressed in controller units.
static func guard_acceleration(angle: float, omega: float) -> float:
	return 9.81 / GUARD_ARM_M * cos(angle - 0.36) - GUARD_DAMPING * omega


static func drop(dt: float, at: float, span: float, omega: float) -> Vector2:
	if span <= 0.0:
		return Vector2(at, 0.0)
	var angle := at * GUARD_ANGLE / span
	while dt > 0.0 and angle < GUARD_ANGLE:
		var h := minf(dt, 1.0 / 480.0)
		var next := maxf(0.0, omega + guard_acceleration(angle, omega) * h)
		angle += (omega + next) * 0.5 * h
		omega = next
		dt -= h
	return Vector2(span, 0.0) if angle >= GUARD_ANGLE else Vector2(angle * span / GUARD_ANGLE, omega)


## Lift a parked blade against the same gravity and hinge losses as a
## released blade. Positive angle and angular speed point downwards.
static func lift_guard(dt: float, at: float, span: float, omega: float) -> Vector2:
	if span <= 0.0 or at <= 0.0:
		return Vector2.ZERO
	var angle := at * GUARD_ANGLE / span
	while dt > 0.0 and angle > 0.0:
		var h := minf(dt, 1.0 / 480.0)
		var alpha := guard_acceleration(angle, omega) - GUARD_LIFT_TORQUE / GUARD_INERTIA
		var next := omega + alpha * h
		angle += (omega + next) * 0.5 * h
		omega = next
		dt -= h
	return Vector2.ZERO if angle <= 0.0 else Vector2(angle * span / GUARD_ANGLE, omega)


## Circle intersection for the four-bar linkage. The negative branch
## keeps the lever on the assembled side of the crank throughout a turn.
func sweep(revolution: float) -> void:
	if revolution == _last:
		return
	_last = revolution
	axle = TAU * revolution
	var c := SHAFT + CRANK.rotated(axle)
	var d := c.length()
	var a := (LEVER.length_squared() - LINK * LINK + d * d) / (2.0 * d)
	var h := sqrt(maxf(0.0, LEVER.length_squared() - a * a))
	var joint := (c * a + c.orthogonal() * h) / d
	rocker = LEVER.angle_to(joint)
	link = (SHAFT + CRANK - LEVER).angle_to(c - joint) - rocker
	var end := ARM.rotated(rocker)
	var angle := asin(clampf((RAIL - end.y) / ROD, -1.0, 1.0))
	var home := asin((RAIL - ARM.y) / ROD)
	pushrod = angle - home - rocker
	carriage = end.x - ARM.x + ROD * (cos(angle) - cos(home))


## The lift chain goes slack against the detection or setting stop.
## Neither stop changes the rotation already achieved by the motor.
static func depth(revolution: float, setting: bool) -> float:
	# The chain runs over the sprocket at shaft speed. The effective
	# pitch radius includes reeving and the setting/detection ratio.
	var radius := 0.17 if setting else 0.103
	var travel := TAU * radius * minf(revolution, 1.0 - revolution)
	return minf(SET_TRAVEL if setting else DETECT_TRAVEL, travel)


static func holder_angle(down: float) -> float:
	var reach := clampf(down, 0.0, ROLLER.x - ROLLER.y)
	return asin((reach + ROLLER.y) / ROLLER.length()) - ROLLER.angle()


## Import only the mounting axis and end stop of each auxiliary hinge
## or slider. No sequence of target poses or key times survives setup.
static func bind(node: Node3D, resource: Animation, track: int) -> Dictionary:
	var kind := resource.track_get_type(track)
	var stop := Vector3.ZERO
	var reach := 0.0
	if kind == Animation.TYPE_POSITION_3D:
		for key: int in resource.track_get_key_count(track):
			var offset: Vector3 = resource.track_get_key_value(track, key) - node.position
			if offset.length_squared() > stop.length_squared():
				stop = offset
	elif kind == Animation.TYPE_ROTATION_3D:
		var previous := Quaternion.IDENTITY
		var angle := 0.0
		for key: int in resource.track_get_key_count(track):
			var q: Quaternion = resource.track_get_key_value(track, key)
			var turn := previous.inverse() * q
			if turn.w < 0.0:
				turn = -turn
			previous = q
			var vector := Vector3(turn.x, turn.y, turn.z)
			if vector.length_squared() < 1.0e-14:
				continue
			if stop.is_zero_approx():
				stop = vector.normalized()
			angle += 2.0 * atan2(vector.dot(stop), turn.w)
			if absf(angle) > absf(reach):
				reach = angle
	return {"node": node, "type": kind, "axis": stop, "limit": reach}


## Torque from a coil opposed by a spring and a viscous damper.
## The plunger travels until the load balances or it hits an end stop.
static func actuator(drive: Dictionary, energized: bool, dt: float, frequency := 25.0) -> float:
	var q: float = drive.get("travel", 0.0)
	var v: float = drive.get("speed", 0.0)
	var aim := 1.06 if energized else -0.06
	var remaining := dt
	while remaining > 0.0:
		var h := minf(1.0 / 480.0, remaining)
		var a := frequency * frequency * (aim - q) - (1.68 * frequency) * v
		v += a * h
		q += v * h
		if q < 0.0 or q > 1.0:
			q = clampf(q, 0.0, 1.0)
			v = 0.0
		remaining -= h
	drive.travel = q
	drive.speed = v
	return q


## The service preview has its own motor and linkage. Both use the
## same geometry to convert a measured shaft turn into joint travel.
func travel(clip: Dictionary, verb: String, turn: float, dt: float, reverse: bool) -> float:
	match verb:
		"sweep_once":
			return carriage
		"lower_to_set", "swing_to_set", "swing_and_return":
			return depth(turn, true) / SET_TRAVEL
		"lower_to_detect":
			return depth(turn, false) / DETECT_TRAVEL
		"lower_guard", "drop_sweep":
			# The free-fall solver returns the angle in controller units.
			return turn
		"raise_waiting":
			# The lifting dog engages after the turn past bottom centre.
			return clampf(2.0 * turn - 1.0, 0.0, 1.0)
		"lift_on_pin", "push_by_plate":
			var drop := depth(turn, false)
			return clampf((drop - 0.251) / 0.0155, 0.0, 1.0)
		"jam_ts1", "swing_on_jam":
			return minf(1.0, 3.0 * minf(turn, 1.0 - turn))
		"release":
			return clampf(depth(turn, true) / 0.017, 0.0, 1.0)
	var on := turn > 0.0
	match verb:
		"close":
			on = turn >= 1.0 if reverse else turn > 0.0
		"push_up", "flip_left":
			on = turn > 0.0 and turn < 0.76
	if dt > 0.0:
		return actuator(clip, on, dt)
	clip.travel = 1.0 if on else 0.0
	clip.speed = 0.0
	return clip.travel


func apply_joint(joint: Dictionary, rest: Transform3D, id: String, verb: String, displacement: float) -> void:
	var node: Node3D = joint.node
	if joint.type == Animation.TYPE_POSITION_3D:
		if verb == "sweep_once":
			node.position = rest.origin + Vector3.FORWARD * carriage
		elif verb == "raise_waiting":
			node.position = rest.origin + joint.axis * sin(PI * displacement)
		else:
			node.position = rest.origin + joint.axis * displacement
		return
	if joint.type != Animation.TYPE_ROTATION_3D:
		return
	var axis: Vector3 = joint.axis
	var angle: float = joint.limit * displacement
	if verb == "sweep_once":
		axis = Vector3.RIGHT
		if id == "sweep.drive_shaft":
			angle = axle
		elif id == "sweep.crank_links":
			angle = link
		elif id.begins_with("sweep.pusher_rod"):
			angle = pushrod
		else:
			angle = rocker
	elif verb in ["swing_to_set", "swing_and_return"]:
		axis = Vector3.RIGHT
		angle = holder_angle(displacement * SET_TRAVEL)
	elif verb == "raise_waiting":
		angle = joint.limit * (1.0 - displacement)
	if not axis.is_zero_approx():
		node.basis = rest.basis * Basis(axis.normalized(), angle)
