extends Area3D
## Downstream of the accelerator. One inspection opening serves the two
## lanes that share this pickup. Nothing here operates the AS overload.
const GROUP := &"floor_returns"
const HALF_PIN := Pin.HEIGHT_M * 0.5
const PIN_LIFT := 0.61
const STALL_SPEED := 0.25
## Gameplay estimates for the smooth strip between the two rods and
## the higher sliding losses at the entrance to the pickup.
const SKID_GRADE := 0.018
const PAD_DRAG := 3.0
const PAD_FRICTION := 0.13
var channel: PairReturn
var hatch_center: Vector3
var ball: BowlingBall
var pin: RigidBody3D
var _feed: BallReturn
var _trip: BallReturn
var _ball_start: float
var _ball_end: float
var _skid: StaticBody3D
var _ball_gripped := false
var _gripped := false
var _pin_origin: Vector3
var _pin_basis: Basis
var _pin_side := 1.0
var _draw := 0.0
var opened := false


func setup(pair: PairReturn, feed: BallReturn) -> void:
	channel = pair
	_feed = feed
	hatch_center = pair.track.hatch_center
	var entry := pair.head_z - 1.25
	var end := pair.track.lift[0].z
	global_position = Vector3(pair.axis_x, -0.20, (entry + end) * 0.5)
	var sensor := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.23, 0.26, end - entry)
	sensor.shape = box
	add_child(sensor)
	collision_layer = PhysicsLayers.SENSORS
	collision_mask = PhysicsLayers.LOOSE | PhysicsLayers.PINS | PhysicsLayers.BALL
	# Leave room behind the drum for a ball rolling back into the pocket.
	_mount_skid(pair.head_z + PairReturn.DRUM_OFFSET.z + BowlingBall.RADIUS_M, end)
	add_to_group(GROUP)
	EventBus.lane_reset.connect(_reset)
	preload("res://scripts/interaction/return_plunger.gd").install(self)


## The crown fits through the opening between the ball rails. A flush
## centre strip keeps it clear of the crossmembers under the lane.
func _mount_skid(start: float, end: float) -> void:
	_skid = StaticBody3D.new()
	_skid.name = "ReturnSkid"
	_skid.collision_layer = PhysicsLayers.PIN_CONTACT
	_skid.collision_mask = 0
	_skid.physics_material_override = PhysicsMaterial.new()
	_skid.physics_material_override.friction = 0.0
	channel.track.add_child(_skid)
	var strip := BoxShape3D.new()
	strip.size = Vector3(0.056, 0.008, end - start)
	# The top of the strip clears the underside of a ball by about 1 mm.
	_skid.global_position = Vector3(channel.axis_x, -0.2995 - strip.size.y * 0.5, (start + end) * 0.5)
	var shape := CollisionShape3D.new()
	shape.shape = strip
	_skid.add_child(shape)
	var surface := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = strip.size
	mesh.material = channel.track._steel
	surface.mesh = mesh
	_skid.add_child(surface)


func _reset() -> void:
	if is_instance_valid(pin) and not pin is Pin:
		pin.queue_free()
	pin = null
	ball = null
	_trip = null
	_draw = 0.0
	_gripped = false
	_ball_gripped = false
	opened = false


## Sandbox starts with physical bodies on the same track as live
## deliveries. Neither exercise injects a controller fault.
func practice(with_pin: bool) -> String:
	if Config.game_mode != Config.MODE_SANDBOX or opened or pin != null or ball != null \
			or not _feed.on_rack or _feed.pair_moving(channel.first) or _feed._last_open_slot(channel) < -1:
		return "Use a clear return with room on the rack and the floor hatch shut."
	if with_pin:
		if not _feed.feed_spare(channel.first + 1):
			return "Wait for the other lane's return to be available."
		var loose := StuckObject.build_debris("pin")
		_feed.get_parent().add_child(loose)
		loose.global_transform = Transform3D(Basis(Vector3.RIGHT, PI * 0.5), hatch_center + Vector3(0.0, -0.23, -1.23))
		loose.linear_velocity = Vector3.BACK * 1.8
		_loose_pin(loose)
	else:
		var spare := BowlingBall.create(12)
		_feed.get_parent().add_child(spare)
		spare.launch(hatch_center + Vector3(0, channel.track.RUN_Y, -0.15), Vector3.ZERO, Vector3.ZERO)
		_loose_ball(spare)
	return ""


func _center(body: RigidBody3D) -> Vector3:
	return body.to_global(Vector3.UP * HALF_PIN) if body is Pin else body.global_position


## The operator moves the cup. Its pull and restoring torque are
## bounded, so the pin can lag or catch on the edge of the open hatch.
func _pull_pin() -> void:
	var center := _center(pin)
	var raised := center.y >= 0.075
	var up := minf(_draw, 0.35)
	var across := (_draw - up) * _pin_side if raised else 0.0
	var goal := _pin_origin + Vector3(across, up, 0.0)
	var acceleration := (goal - center) * 1000.0 - pin.linear_velocity * 60.0
	acceleration += Vector3.UP * BowlingBall.GRAVITY
	pin.apply_central_force(acceleration.limit_length(55.0) * pin.mass)
	var turn := pin.global_basis.y.cross(_pin_basis.y)
	pin.apply_torque((turn * 6.0 - pin.angular_velocity * 0.44).limit_length(2.5))
	if _draw >= PIN_LIFT and raised and (center.x - _pin_origin.x) * _pin_side > 0.23:
		put_down_pin()


func _physics_process(delta: float) -> void:
	if ball != null and (not is_instance_valid(_trip) or not _feed.guides(ball)):
		ball = null
		_trip = null
	if ball != null and ball.get_contact_count() > 0:
		# Drag at the stopped pickup opposes roll. The plunger can pull
		# either way against this load, without constraining the sphere.
		var pressure := -ball.linear_velocity.z * 36.0
		if _ball_gripped:
			pressure += (_ball_start + _draw - ball.global_position.z) * 420.0
		ball.apply_central_force(Vector3.BACK * ball.mass * clampf(pressure, -12.0, 12.0))
	if pin == null and has_overlapping_bodies():
		for item: Node3D in get_overlapping_bodies():
			var body := item as RigidBody3D
			if body == null or body.freeze or body.is_queued_for_deletion() or body.collision_layer == 0:
				continue
			if body is BowlingBall:
				_loose_ball(body)
			elif body is Pin or body.get_meta(StuckObject.META_KIND, "") == "pin":
				_loose_pin(body)
				if pin != null:
					break
	if pin != null and _gripped:
		_pull_pin()
	elif pin != null:
		if pin.freeze or pin.is_queued_for_deletion() or not overlaps_body(pin):
			pin = null
		elif not pin.sleeping and pin.get_contact_count() > 0:
			_slide(delta)


## Only a loaded skid supplies a downhill force. Jolt handles the
## normal reactions, spin and any obstruction or incoming impulse.
func _slide(delta: float) -> void:
	var state := PhysicsServer3D.body_get_direct_state(pin.get_rid())
	for i: int in state.get_contact_count():
		if state.get_contact_collider_object(i) != _skid:
			continue
		var gravity := state.total_gravity.length()
		var drive := gravity * SKID_GRADE
		if _center(pin).z >= hatch_center.z - channel.track.HATCH_LENGTH * 0.5:
			var speed := pin.linear_velocity.z
			var loss := PAD_FRICTION * gravity + PAD_DRAG * absf(speed)
			drive = -signf(speed) * minf(loss, absf(speed) / delta)
		if not is_zero_approx(drive):
			pin.apply_central_force(Vector3.BACK * drive * pin.mass)
		return


func _loose_pin(body: RigidBody3D) -> void:
	var center := _center(body)
	if absf(center.x - channel.axis_x) > 0.083 or absf(center.y + 0.21) > 0.104:
		return
	if absf(body.global_basis.y.z) < 0.89 or center.z > channel.track.lift[0].z - 0.12:
		return
	# Require a real end-on feed or a pin already down on the track.
	# A crosswise pin at the door stays with the rear jam detector.
	if center.z < channel.head_z + 1.1:
		var link := _feed._controller.machine_pair(channel.first).link
		if channel.manual or not link.energized() or link.blocked() or link.latched or body.linear_velocity.z < 0.20:
			return
	if ball != null and center.z < ball.global_position.z + HALF_PIN + BowlingBall.RADIUS_M:
		return
	pin = body
	if pin is Pin:
		pin.shark_return = true
	else:
		pin.max_contacts_reported = maxi(8, pin.max_contacts_reported)


func _loose_ball(body: BowlingBall) -> void:
	if ball != null or _feed.guides(body) or body.linear_velocity.length() > STALL_SPEED:
		return
	var at := body.global_position
	if absf(at.x - hatch_center.x) > 0.04 or absf(at.y - channel.track.RUN_Y) > 0.025 or absf(at.z - hatch_center.z) > 0.33:
		return
	_feed.restore_loose(channel.first, body, {"side": 0, "reached": PairReturn.TRACK_POINT,
			"speed": 0.0, "outlet": channel.track.seat.z})
	_stop(_feed._transit_for(body))


func _stop(trip: BallReturn) -> void:
	ball = trip.ball
	_trip = trip
	_ball_start = ball.global_position.z
	_ball_end = channel.track.lift[0].z - 0.16
	_ball_gripped = false
	if pin == null:
		_draw = 0.0


## A physical impact on the return can leave a ball stalled at the
## opening. Jolt has already transferred impulse to the loose pin.
func observe(trip: BallReturn) -> void:
	var at := trip.ball.global_position.z
	if ball != null or at >= channel.track.lift[0].z - 0.16:
		return
	if pin != null and absf(_center(pin).z - at) < 0.33:
		var state := PhysicsServer3D.body_get_direct_state(trip.ball.get_rid())
		for i: int in state.get_contact_count():
			if state.get_contact_collider_object(i) == pin and absf(at - hatch_center.z) < 0.78:
				_stop(trip)
				return
	if absf(at - hatch_center.z) < 0.34 and absf(trip._speed) < STALL_SPEED:
		_stop(trip)


func target() -> Node3D:
	if pin != null:
		if _gripped:
			return pin
		var at_hatch := absf(_center(pin).z - hatch_center.z) < channel.track.HATCH_LENGTH * 0.5
		var supported := pin.sleeping or pin.get_contact_count() > 0
		if at_hatch and supported and pin.linear_velocity.length() < BallReturn.AT_REST_SPEED_M_S:
			return pin
		return null
	return ball


func toggle() -> void:
	if _draw > 0.0:
		return
	opened = not opened
	channel.track.open_hatch(opened)


func contact() -> Vector3:
	if target() == pin and pin != null:
		return _center(pin) - pin.global_basis.y * 0.075 + Vector3.UP * 0.060
	return ball.global_position + Vector3.UP * BowlingBall.RADIUS_M


func progress() -> float:
	return _draw / PIN_LIFT if pin != null else _draw / maxf(0.001, _ball_end - _ball_start)


func put_down_pin() -> void:
	if not _gripped or pin == null:
		return
	# Releasing the cup partway through a lift drops the same body.
	# Only contact on the track can make it available there again.
	if pin is Pin:
		pin.detach(Pin.State.OUT_OF_PLAY)
	pin = null
	_gripped = false
	_draw = 0.0


func stroke(distance: float, player: PlayerController) -> void:
	if not channel.track.hatch_open() or target() == null:
		return
	if pin != null:
		if not _gripped:
			_gripped = true
			_pin_origin = _center(pin)
			_pin_basis = pin.global_basis
			pin.sleeping = false
			_pin_side = -1.0 if player.global_position.x > hatch_center.x else 1.0
		_draw = clampf(_draw + distance, 0.0, PIN_LIFT)
		return
	# The cup loads a spring on the sphere. On a full pull the final
	# impulse completes the stroke and the real pickup takes over.
	if not _ball_gripped:
		_ball_start = ball.global_position.z
		_ball_gripped = true
	var length := maxf(0.0, _ball_end - _ball_start)
	_draw = clampf(_draw + distance, 0.0, length)
	if _draw >= length:
		ball.apply_central_impulse(Vector3.BACK * ball.mass * 1.1)
		_ball_gripped = false
		ball = null
		_trip = null
		_draw = 0.0
