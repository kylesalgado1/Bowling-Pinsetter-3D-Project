class_name BallReturn
extends Node3D
## The working ball return (SPEC section 4): the ball leaves the pit through the ball door, the
## accelerator sends it back under the lane, and it comes up at the rack (ball_returned).
##
## PairReturn owns the two timed locks and common track. The free ball
## stays dynamic on the pit band, under the accelerator and along the
## return. Track points measure progress past the real doors and rods.
## The player's delivery is caught behind the pit edge below the deck, over the pit footprint.
## The pit falls toward its door even when the transport band is off.
## Only a powered feed can take a ball through the door. A ball on the
## walkway or the mechanic floor behind the machine is not in the pit, so it never travels through
## the machine. BA (2026-12-11): the accelerator only sends the ball on while its motor runs; while
## the core says ball_accelerator.motor is "failed" (the AS overload latch tripped, BA) the ball
## waits until the latch is reset (docs/adr/0005). A physical ball obstruction instead transfers
## this delivery to AcceleratorJam for removal by hand.
## Either running lane can power the common belt.
## A ball the mechanic's hand put down outside the pit stays where it lies (no one
## fetches it while the mechanic works) until it is picked up again, rolls into the pit, the lane
## resets, or the player goes back to bowling: then it is put back on the rack, as the bowler
## fetches it (the out-of-play rule below; gameplay_assumption). Sweep
## impacts are exempt, even after a rebound or a change of role.

signal ball_on_rack(ball: BowlingBall)

enum Section { TAPER, BAND, ACCELERATOR, TRACK, LIFT }

const SPEED_M_S: float = 3.0
## Gameplay estimates. The GS OSM (1-6 through 1-9) specifies the
## direction of travel and the grip on the ball, not the belt speeds.
## A round belt from the rear distributor shaft drives the band (OSM 5-7), and then a V-belt. The
## full ratio is not printed. The speed of the distributor is an estimate for the band.
const BAND_M_S: float = PinDeck.PATH_SPEED
## The ball turns through the open door into the accelerator at this speed.
const THROAT_M_S: float = 0.76
## Gameplay fit for the passive slope toward the door on the flat imported band.
const PIT_GRADE := 0.145
const PIT_ACCEL_M_S2 := BowlingBall.GRAVITY * PIT_GRADE
const PIT_TERMINAL_M_S := 0.72
const BALL_GAP_M: float = BowlingBall.DIAMETER_M + 0.002
const RACK_PITCH_M: float = 0.245
const RACK_BRAKE_M_S2 := 6.5  # estimated maximum grip through the pickup and drag guides
## The two round rails in tools/blender/build_lane.py. Use the distance
## from the sphere centre to both sloping rod axes at the same time.
const RAIL_GRADE := PairReturn.ReturnTrack.RACK_GRADE
## The ball is caught once it has been in the pit this long (it rolls onto the cushion first).
const PIT_DWELL_S: float = 0.8
## The bowler fetches an out-of-play delivery after this long at rest
## outside the pit or entirely beyond the approach (gameplay assumption).
const OUT_OF_PLAY_S: float = 2.5
const AT_REST_SPEED_M_S: float = 0.05
## Margin around the pit's footprint (PinDeck.PIT_MARGIN_M).
const PIT_MARGIN_M: float = 0.08

var ball: BowlingBall = null
var driver: MotionDriver = null
var accelerator: AcceleratorJam
var channels: Array[PairReturn] = []
var _channel: PairReturn
## The pit this delivery entered from, even after reaching the common drum.
var entry_side: int = 0
var _controller: LaneController
## Spare deliveries share the channel and door interlock. Their travel,
## completion and cleanup stay local, without touching the scored delivery.
var _spares: Dictionary[int, BallReturn] = {}
## Each loose body retains its own progress, including a second ball
## waiting on the same band. Both kinds remain at the rack on arrival.
var _loose: Dictionary[BowlingBall, BallReturn] = {}
var _existing: bool = false
var _tangent := Vector3.BACK
var _speed: float:
	get:
		# A collision can reach a switch before the return's next tick.
		if is_instance_valid(ball) and _travel >= 0.0 and not ball.freeze:
			return ball.linear_velocity.dot(_tangent)
		return 0.0
var _bands: Array[AABB] = []
var _spare: bool = false
var _at_drum: bool = false
var _door_distance: float
var _track_distance: float
var rack_point := Vector3(0.93, 0.44435, 4.1)
var on_rack: bool = true

var _points: PackedVector3Array = PackedVector3Array()
var _travel: float = -1.0
var _pit_time: float = 0.0
var _rest_time: float = 0.0
var _approach_end_z: float = INF
var _pit_edge_z: float = -19.1563625
var _deck_y: float = 0.0
var _pit_box: AABB = AABB()
## Path distance from the catch point to the accelerator (-1: no accelerator on the path).
var _accelerator_index: int = PairReturn.DRUM_POINT
## Put down by the mechanic's hand outside the pit (see the header).
var placed_by_hand: bool = false
var _delivery_mask: int


func setup(bowling_ball: BowlingBall, motion_driver: MotionDriver) -> void:
	ball = bowling_ball
	_delivery_mask = ball.collision_mask
	driver = motion_driver
	var approach := ComponentRegistry.world_aabb(&"lane.approach")
	if approach.size != Vector3.ZERO:
		_approach_end_z = approach.end.z
	var deck: Node3D = ComponentRegistry.node_of(&"lane.pin_deck")
	if deck != null:
		_deck_y = deck.global_position.y
	var pit: Node3D = ComponentRegistry.node_of(&"lane.pit")
	if pit != null:
		_pit_edge_z = pit.global_position.z
		_pit_box = ComponentRegistry.world_aabb(&"lane.pit")
	EventBus.player_role_changed.connect(_on_role_changed)
	_controller = LaneController.find(get_tree())
	for number: int in range(1, 5):
		_bands.append(ComponentRegistry.world_aabb(ComponentRegistry.mounted_id(&"ball_return.transport_band", number)))
	for assembly: MachinePairAssembly in CenterBuilding.find(get_tree()).assemblies:
		var channel := PairReturn.new()
		channel.fit(assembly, _controller)
		channels.append(channel)
		channel.floor_service = PairReturn.FloorReturn.new()
		channel.floor_service.name = "FloorReturn"
		channel.track.add_child(channel.floor_service)
		channel.floor_service.setup(channel, self)
	rack_point = channels[0].track.seat
	EventBus.ball_detected.connect(func() -> void: channels[0].detect(0))
	EventBus.cushion_hit.connect(_cushion_hit)
	EventBus.lane_reset.connect(_reset_channels)
	put_on_rack()


func _reset_channels() -> void:
	for delivery: BallReturn in _loose.values():
		delivery._finish_spare(true)
	_loose.clear()
	for delivery: BallReturn in _spares.values():
		delivery._finish_spare(false)
	_spares.clear()
	for channel: PairReturn in channels:
		channel.reset()
		channel.solver = _controller.machine_pair(channel.first).link.drum


func _cushion_hit(number: int, impulse: float, at: Vector3) -> void:
	if number >= 1 and number <= channels.size() * 2:
		channels[(number - 1) / 2].cushion_hit((number - 1) % 2, impulse, at)


## A house ball from a neighboring machine enters via its own cushion.
## It never generates a scoring event or takes lane 01's ball off its rack.
func feed_spare(number: int) -> bool:
	if _spare or number < 2 or number > 4:
		return false
	var index := number - 1
	var channel := channels[index / 2]
	var link := _controller.machine_pair(number).link
	if channel.manual or link.blocked() or link.latched or pair_moving(channel.first):
		return false
	# The scored ball may be rolling toward this gate before it enters
	# the return path. Leave its own pair free to take that delivery.
	if channel.first == 1 and not on_rack:
		return false
	# Leave room for the bowler to return after taking the scoring ball.
	# Background practice traffic must never overfill the pickup.
	if _last_open_slot(channel) < (-1 if channel.first == 1 else -2):
		return false
	var delivery := _new_spare(number)
	# Report the partner's shot directly, without scoring it on lane 01.
	_controller.machine_input(number, &"ball_released", {"ball_id": delivery.ball.ball_id(), "weight_lb": float(delivery.ball.weight_lb)})
	channel.detect(index % 2)
	delivery.ball.global_position = Vector3(MachinePairAssembly.center(index), -0.20, channel.head_z - 1.48)
	delivery.take()
	delivery._catch()
	return true


func _new_spare(number: int, existing: BowlingBall = null) -> BallReturn:
	var delivery := BallReturn.new()
	delivery._spare = true
	delivery.name = "HouseDelivery%02d" % number
	delivery._controller = _controller
	delivery.channels = channels
	delivery.rack_point = rack_point
	delivery.driver = _controller.machine_view(number).driver
	if existing != null:
		delivery.ball = existing
		delivery._existing = true
		_loose[existing] = delivery
		_controller.service_for(number).track_house_ball(existing)
	else:
		delivery.ball = BowlingBall.create(12)
		delivery.ball.name = "HouseBall%02d" % number
		delivery.ball.freeze = true
		# A jam transfers this same body to the service detector.
		get_parent().add_child(delivery.ball)
		_spares[channels[(number - 1) / 2].first] = delivery
	add_child(delivery)
	return delivery


func _finish_spare(keep: bool) -> void:
	set_physics_process(false)
	var main := get_parent() as BallReturn
	if _existing:
		main._loose.erase(ball)
	else:
		main._spares.erase(_channel.first)
		if keep:
			_controller.machine_input(_channel.first + entry_side, &"ball_returned", {"ball_id": ball.ball_id()})
	if not keep and is_instance_valid(ball):
		ball.queue_free()
	queue_free()


func guides(body: BowlingBall) -> bool:
	return _transit_for(body) != null


## A caught ball can still be on the exposed band, rolling under gravity
## after the pair stops. The bend and the drum belong to mini-door service.
func pit_delivery(body: BowlingBall, number: int) -> BallReturn:
	var trip := _transit_for(body)
	if trip == null or trip._at_drum or trip.at_service_door() or not is_in_pit(body.global_position):
		return null
	if trip._channel.first + trip.entry_side != number or trip._channel.admitting(body):
		return null
	return trip


## A released service ball belongs to the pair under it, which can be
## different from the bowler's pair. An ordinary scored throw still uses
## the game's existing end-of-delivery save rules.
func has_placed_delivery(first: int) -> bool:
	if not (placed_by_hand or ball.struck_sweep) or on_rack or ball.collision_layer == 0:
		return false
	if is_travelling():
		return _channel.first == first
	return channels[CenterBuilding.nearest_index(ball.global_position.x) / 2].first == first


## Store only the remaining route, so a reload cannot replay a drum
## entry or strand a free rigid body beneath the lane.
func loose_guide(body: BowlingBall) -> Dictionary:
	var trip := _transit_for(body)
	if trip == null:
		return {}
	var reached := 0
	while reached < PairReturn.TRACK_POINT + 1 and trip._distance_to(reached + 1) <= trip._travel:
		reached += 1
	if trip._at_drum:
		reached = maxi(reached, PairReturn.DRUM_POINT)
	var guide := {"side": trip.entry_side, "reached": reached, "outlet": trip._points[-1].z, "speed": maxf(0.0, trip._speed)}
	if trip._channel.admitting(body) and trip._channel.entrance_occupied(trip.entry_side):
		guide["in_entrance"] = true
	return guide


func restore_loose(first: int, body: BowlingBall, record: Dictionary, has_motion := false) -> void:
	var number := first + int(record.side)
	var transit := self if body == ball else _new_spare(number, body)
	transit.take()
	transit._catch(null, number)
	var point := body.global_position
	var reached := int(record.reached)
	transit._points[-1] = _seat(transit._points[-1].x, float(record.outlet))
	# Keep the original save indices. Z increases all the way through
	# the curved lift, so the saved body locates the remaining arc.
	if reached >= PairReturn.TRACK_POINT:
		while reached + 2 < transit._points.size() and transit._points[reached + 1].z <= point.z:
			reached += 1
	for i: int in range(1, reached + 1):
		transit._points[i] = point
	var speed := float(record.get("speed", SPEED_M_S if reached >= PairReturn.TRACK_POINT else 0.0))
	if not has_motion and speed > 0.0:
		transit._tangent = point.direction_to(transit._points[reached + 1])
		body.linear_velocity = transit._tangent * speed
		body.angular_velocity = Vector3.UP.cross(transit._tangent) * speed / BowlingBall.RADIUS_M
	transit._door_distance = transit._distance_to(PairReturn.ENTRY_POINT)
	transit._track_distance = transit._distance_to(PairReturn.TRACK_POINT)
	transit._at_drum = reached >= PairReturn.DRUM_POINT
	if reached >= PairReturn.TRACK_POINT:
		transit._track_distance = -1.0
	elif transit._at_drum:
		transit._channel.reserve_track(body)
	elif record.get("in_entrance", false):
		transit._channel.restore_entrance(transit.entry_side, body)


func pair_stopped(first: int) -> bool:
	# A trip or loss of power alone does not set either lane's STOP.
	return _controller.machine_pair(first).link.all_stopped()


func pair_moving(first: int) -> bool:
	# A parked spare still reserves its delivery slot.
	return _spares.has(first) or transport_moving(first)


func transport_moving(first: int) -> bool:
	var spare: BallReturn = _spares.get(first)
	if spare != null and spare._can_move():
		return true
	for transit: BallReturn in _loose.values():
		if transit._channel.first == first and transit._can_move():
			return true
	return _channel != null and _channel.first == first and is_travelling() and _can_move()


## A shutdown can strand a guide before it reaches the drum. Keep the
## existing drum-to-track save progress separate from hand access.
## A direct hit must release that exact body, even with another in line.
func stopped_for_service(first: int, body: BowlingBall = null, side: int = -1) -> BallReturn:
	if body != null:
		var trip := _transit_for(body)
		return trip if trip != null and trip._at_service_end(first, false) else null
	var nearest: BallReturn
	for trip: BallReturn in stopped_guides(first, side):
		if nearest == null or trip.ball.global_position.z < nearest.ball.global_position.z:
			nearest = trip
	return nearest


## A shutdown can leave one ball in the bend and another at the drum.
func stopped_guides(first: int, side: int = -1) -> Array[BallReturn]:
	var stopped: Array[BallReturn] = []
	if _at_service_end(first, true, side):
		stopped.append(self)
	var spare: BallReturn = _spares.get(first)
	if spare != null and spare._at_service_end(first, true, side):
		stopped.append(spare)
	for trip: BallReturn in _loose.values():
		if trip._at_service_end(first, true, side):
			stopped.append(trip)
	return stopped


func _at_service_end(first: int, through_door: bool = true, side: int = -1) -> bool:
	if not is_travelling() or _channel.first != first or _can_move():
		return false
	# Use the actual channel opening. A trip can leave the sphere more
	# than one diameter past the drum but still under the mechanic's hand.
	if _at_drum:
		var service := _controller.service_for(first)
		return service != null and service.in_service_channel(ball)
	if not through_door:
		return true # A pit-side hit has its own line-of-sight and distance checks.
	# A ball outside the channel is reachable from its own entrance.
	# Once inside the bend the player can take it out either open door.
	if not at_service_door():
		return false
	if _channel.manual:
		if absf(ball.global_position.x - _channel.axis_x) < BowlingBall.RADIUS_M:
			return true
		return entry_side == (side if side >= 0 else _channel.active_side)
	if _channel.active_side == -1:
		return true
	return _channel.admitting(ball)


func at_service_door() -> bool:
	return _travel >= _door_distance - BowlingBall.RADIUS_M


## A ball waiting on a de-energized accelerator is still on its guide.
## Preserve the occupied track across a save, separately from lodged balls.
func stopped_transit(first: int) -> BallReturn:
	var link := _controller.machine_pair(first).link
	if link.energized() and not link.blocked() and not link.latched:
		return null
	var transit := self
	if _channel == null or _channel.first != first or not is_travelling() or not _at_drum or _travel > _track_distance:
		transit = _spares.get(first)
	if transit != null and transit._at_drum and transit._travel <= transit._track_distance:
		return transit
	for extra: BallReturn in _loose.values():
		if extra._channel.first == first and extra._at_drum and extra._travel <= extra._track_distance:
			return extra
	return null


## Transfer the existing body, including a neighbouring lane's spare.
## Release only its track reservation, leaving the manual door alone.
func pull_back() -> void:
	take()
	if _spare:
		_finish_spare(true)


## A shutdown can catch a delivery anywhere between the pit and the
## drum. Save it even if it is still coasting toward the closed gate.
## Loose feeds are already in the service inventory.
func interrupted_entries(first: int) -> Array[BowlingBall]:
	var entries: Array[BowlingBall] = []
	for trip: BallReturn in [self, _spares.get(first)]:
		if trip == null or not trip.is_travelling() or trip._channel.first != first:
			continue
		if not trip._at_drum and (not trip._can_feed() or not trip._can_move()):
			entries.append(trip.ball)
	return entries


## A motor can shut down with a ball still rolling on the rods. The
## switch's progress reading has neither its height nor its momentum.
static func capture_motion(body: BowlingBall, record: Dictionary) -> void:
	var point := body.global_position
	var rotation := body.global_basis.get_rotation_quaternion()
	var velocity := body.linear_velocity
	var spin := body.angular_velocity
	record.at = [point.x, point.y, point.z]
	record.motion = [rotation.x, rotation.y, rotation.z, rotation.w,
		velocity.x, velocity.y, velocity.z, spin.x, spin.y, spin.z]


static func valid_motion(record: Dictionary) -> bool:
	if not record.has("motion"):
		return true # Legacy rail offset, scalar speed or rack position.
	if not record.get("at") is Array or record.at.size() != 3:
		return false
	var values: Variant = record.motion
	if not values is Array or values.size() != 10:
		return false
	for v: Variant in record.at + values:
		if not (v is float or v is int) or not is_finite(float(v)):
			return false
	return Quaternion(values[0], values[1], values[2], values[3]).is_normalized()


static func restore_motion(body: BowlingBall, record: Dictionary) -> void:
	var values: Array = record.motion
	var point := Vector3(record.at[0], record.at[1], record.at[2])
	var rotation := Quaternion(values[0], values[1], values[2], values[3]).normalized()
	body.cancel_launch()
	body.global_transform = Transform3D(Basis(rotation), point)
	body.freeze = false
	body.sleeping = false
	body.linear_velocity = Vector3(values[4], values[5], values[6])
	body.angular_velocity = Vector3(values[7], values[8], values[9])


func waiting_delivery(first: int) -> Dictionary:
	var transit := stopped_transit(first)
	if transit == null or transit._existing:
		return {}
	var record := {
		"delivery": not transit._spare, "side": transit.entry_side, "weight": transit.ball.weight_lb,
		"progress": clampf(inverse_lerp(transit._accelerator_distance(), transit._track_distance, transit._travel), 0.0, 1.0),
	}
	capture_motion(transit.ball, record)
	return record


func restore_waiting(first: int, record: Dictionary) -> void:
	var number := first + int(record.side)
	var transit := self if record.delivery else _new_spare(number)
	transit.take()
	transit.ball.set_weight(int(record.weight))
	# Rebuild the sensor references without moving a ball back to the pit
	# or triggering another cushion impact or fault opportunity.
	var origin := Vector3(MachinePairAssembly.center(number - 1), -0.20, channels[(number - 1) / 2].head_z - 1.48)
	transit._catch(null, number, origin)
	transit._at_drum = true
	transit._channel.reserve_track(transit.ball)
	if record.has("motion"):
		restore_motion(transit.ball, record)
		transit._measure()
	else:
		# Legacy saves and newly staged exercises supply only a rail seat.
		transit._travel = lerpf(transit._accelerator_distance(), transit._track_distance, float(record.progress))
		transit.ball.global_position = transit._point_at(transit._travel)


## Explicit reset or retrieval of a ball outside the machine. A physical
## return never uses this placement, even for the last few millimetres.
func put_on_rack() -> void:
	ball.cancel_launch()
	ball.freeze = true
	ball.linear_velocity = Vector3.ZERO
	ball.angular_velocity = Vector3.ZERO
	ball.global_position = rack_point
	_arrive_on_rack()


## The outlet switch changes ownership only. Let the ball finish rolling
## against the real rails, rubber guides and any neighbouring balls.
func _arrive_on_rack() -> void:
	ball.struck_sweep = false
	# A ball handled at the accelerator also hits the table and other loose balls.
	ball.collision_mask = _delivery_mask
	if _channel != null:
		_channel.clear_track(ball)
	_channel = null
	placed_by_hand = false
	_travel = -1.0
	_pit_time = 0.0
	_rest_time = 0.0
	on_rack = true


## The bowler took the ball for a delivery.
func take() -> void:
	# A bowler taking a settled ball into the hand ends its rack contact.
	# A service handoff in the machine must preserve the rolling body.
	if on_rack and not _spare:
		ball.freeze = true
	release_from_return()


## A jam can take ownership of a live ball even during exercise setup.
func release_from_return() -> void:
	if _channel != null:
		_channel.clear_track(ball)
	placed_by_hand = false
	on_rack = false
	_travel = -1.0
	_pit_time = 0.0
	_rest_time = 0.0


func is_travelling() -> bool:
	return _travel >= 0.0


## A rebound may end up well away from the sweep. Only offer recovery
## after the ball has slowed, and never while a guide or hand owns it.
func dead_on_lane() -> bool:
	return not on_rack and (ball.struck_sweep or placed_by_hand) and not ball.freeze and not is_travelling() \
		and ball.linear_velocity.length() < AT_REST_SPEED_M_S and not is_in_pit(ball.global_position) \
		and _rail_at(ball.global_position) == null


## True when a ball centre at `p` is in the pit (see the header).
func is_in_pit(p: Vector3) -> bool:
	if p.z >= _pit_edge_z or p.y >= _deck_y:
		return false
	if _pit_box.size == Vector3.ZERO:
		return true
	var center := CenterBuilding.center_for_index(CenterBuilding.nearest_index(p.x))
	return absf(p.x - center) < 0.77 \
		and p.z >= _pit_box.position.z - PIT_MARGIN_M and p.y >= _pit_box.position.y - PIT_MARGIN_M


## The mechanic's hand let go of the ball (HandGrab).
func put_down_by_hand() -> void:
	placed_by_hand = true
	_rest_time = 0.0


## A role reset fetches the mechanic's loose delivery. Leave it in
## circulation if it is already resting on the band or on the rods.
func _on_role_changed(role: StringName) -> void:
	if role == PlayerController.ROLE_BOWLER and placed_by_hand and not ball.struck_sweep and not on_rack and not is_travelling():
		var on_band := is_in_pit(ball.global_position) and _supported(ball)
		if not ball.is_in_group(HandGrab.GRIPPED) and (on_band or _rail_at(ball.global_position) != null):
			return
		put_on_rack()
		ball_on_rack.emit(ball)
		EventBus.ball_returned.emit(ball.ball_id())


func _rail_at(point: Vector3) -> PairReturn:
	for channel: PairReturn in channels:
		if channel.on_rails(point):
			return channel
	return null


func _band_running(number: int) -> bool:
	return _controller.machine(number).store.get_field(&"distributor.motor", ComponentStore.FIELD_OPERATIONAL_STATUS) == "running"


## Only a load-bearing machine surface supplies traction. A glancing hit
## on the door, a pin or another ball cannot drive a sphere in midair.
static func _supported(body: BowlingBall) -> bool:
	if body.get_contact_count() == 0:
		return false
	var state := PhysicsServer3D.body_get_direct_state(body.get_rid())
	if state == null:
		return false
	for i: int in state.get_contact_count():
		if state.get_contact_local_normal(i).y > 0.4 and state.get_contact_collider_object(i) is StaticBody3D:
			return true
	return false


## Resolve the downhill component of gravity and rolling losses in the
## band plane. The grade runs on to the leaf, which holds the ball until
## the bolt lets go. Jolt handles the spin, impacts and any queue at the
## door. No powered guide owns this body.
func _roll_to_door(body: BowlingBall, number: int) -> void:
	var channel := channels[(number - 1) / 2]
	if channel.manual or not _supported(body):
		return
	var side := (number - 1) % 2
	var seat := channel.door_bend(side)[0 if channel.taken(side, body) else 1]
	var offset := (seat - body.global_position).slide(Vector3.UP)
	# On a running band a ball that lies against one nearer to the door does not push it. Squeezed
	# between the cushion and the panel, the front ball could stop beside the button.
	if _band_running(number) and _rests_on_next(body, channel):
		offset = Vector3.ZERO
	if channel.solver != null:
		body.apply_central_force(channel.solver.pit_force(offset, body.linear_velocity, body.mass, false))
		return
	var gravity := offset.normalized() * PIT_ACCEL_M_S2 * minf(1.0, offset.length() / 0.08)
	var resistance := body.linear_velocity.slide(Vector3.UP) * (PIT_ACCEL_M_S2 / PIT_TERMINAL_M_S)
	body.apply_central_force(body.mass * (gravity - resistance))


func _rests_on_next(body: BowlingBall, channel: PairReturn) -> bool:
	var away := body.global_position.x - channel.axis_x
	for other: BowlingBall in get_tree().get_nodes_in_group(BowlingBall.GROUP):
		var next := other.global_position.x - channel.axis_x
		if other != body and next * away > 0.0 and absf(next) < absf(away) \
				and other.global_position.distance_to(body.global_position) < BowlingBall.DIAMETER_M + 0.004:
			return true
	return false


## Accept a real ball resting on the transport band or straddling the
## accelerator rods. A hand, guard, capping, or walkway is not a feed.
func _collect_free_balls() -> void:
	for body: BowlingBall in get_tree().get_nodes_in_group(BowlingBall.GROUP):
		if body.freeze or body.is_queued_for_deletion() or body.collision_layer == 0 or body.is_in_group(HandGrab.GRIPPED) or guides(body):
			continue
		var owner := AcceleratorJam.for_ball(get_parent() as BowlingLane, body)
		if owner != null and owner.lodged(body):
			continue
		var at := body.global_position
		var rail := _rail_at(at)
		var number := CenterBuilding.nearest_index(at.x) + 1
		if rail != null:
			var link := _controller.machine_pair(rail.first).link
			if not link.energized() or link.blocked() or link.latched or rail.manual or rail.active_side != -1:
				continue
			number = rail.first + int(at.x > rail.axis_x)
		else:
			if body == ball and not placed_by_hand:
				continue # A scored impact gets the full cushion dwell below.
			var band := _bands[number - 1]
			if not is_in_pit(at) or absf(at.y - band.end.y - BowlingBall.RADIUS_M) > 0.03 \
					or at.z < band.position.z or at.z > band.end.z:
				continue
			if not _band_running(number):
				_roll_to_door(body, number)
				continue
		var transit := self if body == ball else _new_spare(number, body)
		if body != ball:
			transit.take()
		transit._catch(rail)


func _can_feed() -> bool:
	var bank := _controller.machine_pair(_channel.first)
	var lane := _channel.first + entry_side
	if not bank.power.contactors_on or _controller.is_isolated(lane):
		return false
	if _existing or placed_by_hand:
		return _band_running(lane) and not bank.link.blocked() and not bank.link.latched
	# A pinsetter fault may stop the band while the partner still runs
	# the shared return. An incoming shot can finish entering it, or
	# meet a BA obstruction as the drive trips.
	var accepting := _band_running(lane) or _controller.machine_state(lane) == &"stopped_fault"
	return bank.link.latched or (accepting and bank.link.energized())


func _can_move() -> bool:
	if _channel.floor_service.ball == ball:
		return false
	if _travel > _track_distance:
		return true
	var bank := _controller.machine_pair(_channel.first)
	if bank.link.blocked():
		var jam := _controller.service_for(_channel.first)
		# A pin spanning the door can catch this ball before the usual
		# waiting point. Other balls can still coast up to the queue.
		if jam != null and jam.jammed_pin() != null and (_travel >= _door_distance or jam.pin_contact() == ball):
			return false
	if _travel < _door_distance:
		if not _can_feed() and ball.linear_velocity.length() < AT_REST_SPEED_M_S and at_service_door():
			return false
		# Gravity can roll a ball as far as the next body in the queue.
		return _speed > 0.0 or _blocking_ball(minf(_door_distance, _travel + 0.001)) == null
	if _at_drum or _travel >= _accelerator_distance():
		return bank.power.contactors_on and bank.link.energized() and not bank.link.blocked() and not bank.link.latched
	return _can_feed()


func _transit_for(body: BowlingBall) -> BallReturn:
	if body == ball:
		return self if is_travelling() else null
	for other: BallReturn in _spares.values():
		if other.ball == body:
			return other
	return _loose.get(body)


## A stopped queue can still report its next obstruction to the interlock.
func _blocking_ball(next: float) -> BowlingBall:
	var point := _point_at(next)
	var start := ball.global_position
	for other: BowlingBall in get_tree().get_nodes_in_group(BowlingBall.GROUP):
		if other == ball or other.collision_layer == 0 or other.is_queued_for_deletion():
			continue
		if _channel.solver != null:
			if _channel.solver.approaching(start, point, other.global_position, BALL_GAP_M):
				return other
			continue
		var gap := point.distance_squared_to(other.global_position)
		if gap >= BALL_GAP_M * BALL_GAP_M or gap >= start.distance_squared_to(other.global_position):
			continue
		return other
	return null


func _join_jam(service: AcceleratorJam) -> void:
	_channel.clear_track(ball)
	service.lodge(ball)
	if _spare:
		_finish_spare(true)


func _physics_process(delta: float) -> void:
	if not _spare:
		for channel: PairReturn in channels:
			var pair := _controller.machine_pair(channel.first)
			channel.drive(delta, pair.link)
			channel.advance(delta, pair.power.contactors_on)
		_collect_free_balls()
	if on_rack or ball == null:
		return
	if _travel < 0.0:
		for detector: AcceleratorJam in _controller.accelerators.values():
			if detector.lodged(ball):
				return
	if _travel < 0.0:
		if ball.freeze or ball.is_in_group(HandGrab.GRIPPED):
			return # A loose ball in the mechanic's hand can pass above the pit.
		var p: Vector3 = ball.global_position
		var in_pit: bool = is_in_pit(p)
		_pit_time = _pit_time + delta if in_pit else 0.0
		if _pit_time >= PIT_DWELL_S and not placed_by_hand:
			_catch()
			return
		# A rebound can keep rolling on the concourse long after the
		# pinsetter is ready. It is already outside the playing area.
		var out_of_play := p.z - BowlingBall.RADIUS_M > _approach_end_z or ball.linear_velocity.length() < AT_REST_SPEED_M_S
		var fetch := out_of_play and not in_pit and not placed_by_hand and not ball.struck_sweep and _rail_at(p) == null
		_rest_time = _rest_time + delta if fetch else 0.0
		if _rest_time >= OUT_OF_PLAY_S:
			_rest_time = 0.0
			put_on_rack()
			ball_on_rack.emit(ball)
			EventBus.ball_returned.emit(ball.ball_id())
		return
	_advance_return(delta)


## Measure the rigid body's position along the nearest section of the
## machine. This coordinate is for switches, belt speed and checkpoint
## records. Neither the route nor the motor controls the body's pose.
func _measure() -> Vector3:
	var nearest := INF
	var along := 0.0
	var tangent := Vector3.BACK
	for i: int in range(1, _points.size()):
		var line := _points[i] - _points[i - 1]
		var length := line.length()
		if length < 0.00001:
			continue
		var direction := line / length
		var offset := ball.global_position - _points[i - 1]
		var run := clampf(offset.dot(direction), 0.0, length)
		var gap := (offset - direction * run).length_squared()
		if gap < nearest:
			nearest = gap
			_travel = along + run
			tangent = direction
		along += length
	_tangent = tangent
	return tangent


## Tangential traction at the upper contact. The static rail contact
## under the ball is solved separately by Jolt. A stopped wheel can slip.
func _roller(tangent: Vector3, normal: Vector3, speed: float, traction: float) -> float:
	var arm := normal * BowlingBall.RADIUS_M
	var surface := ball.linear_velocity + ball.angular_velocity.cross(arm)
	var pull := clampf((speed - surface.dot(tangent)) * 12.0, -traction, traction)
	ball.apply_force(tangent * (ball.mass * pull), arm)
	return ball.mass * pull


func _advance_return(delta: float) -> void:
	if ball.freeze:
		return
	var direction := _measure()
	var p := ball.global_position
	var v := ball.linear_velocity
	var track := _channel.track
	var gate := _channel.door_entry(entry_side)
	var inward := Vector3.RIGHT if entry_side == 0 else Vector3.LEFT
	var remaining := (gate - p).dot(inward)
	var service := _controller.service_for(_channel.first)
	var powered := _can_feed()
	var supported := _supported(ball)
	var wedged := service.jammed_pin() if service != null and p.z < track.entry.z else null
	if wedged != null:
		service.ball_against_pin(ball)
	if p.z < track.entry.z and not _at_drum:
		_channel.leaf_reaction(ball)
		var link := _controller.machine_pair(_channel.first).link
		var admitted := _travel > _accelerator_distance() or (remaining < -0.10 and not _channel.taken(entry_side, ball))
		if not admitted and absf(p.z - gate.z) < 0.14 and (_channel.key_pressed(entry_side, ball) \
				or _channel.admitting(ball)):
			admitted = powered and _channel.admit(entry_side, ball)
		if not admitted:
			# The powered band already exchanges momentum with the ball
			# through friction. Only the pit grade acts toward the door.
			_roll_to_door(ball, _channel.first + entry_side)
			return
		if _travel < _accelerator_distance() - 0.005:
			# An unpowered ball can coast into the queue while still
			# straddling the panel. Keep that entrance reserved for service.
			if powered and service != null and _channel.admitting(ball) and service.touches_queue(ball):
				_join_jam(service)
				return
			if not powered or not supported:
				return
			# Side pressure in the curved throat turns the rolling ball.
			var tangent := direction.slide(Vector3.UP).normalized()
			if _travel <= _door_distance and tangent.dot(gate - p) < 0.0:
				# The first leg of a ball that was caught behind the gate points
				# forward. Past the end of that leg it would leave the open door.
				tangent = inward
			var across := Vector3.UP.cross(tangent)
			var error := (_point_at(_travel) - p).dot(across)
			var reaction := clampf(error * 360.0 - v.dot(across) * 24.0, -14.0, 14.0)
			var drive := clampf((THROAT_M_S - v.dot(tangent)) * 16.0, -10.0, 10.0)
			ball.apply_central_force(ball.mass * (tangent * drive + across * reaction))
			return
		_at_drum = true
		_channel.release(ball)
		if service != null:
			service.enter(ball, entry_side)
			if service.blocked():
				_join_jam(service)
				return
		if not link.energized():
			return
	if _travel <= _track_distance:
		if not _can_move():
			if supported:
				_roller(Vector3.BACK, Vector3.UP, 0.0, 5.8)
			return
		var gap := _channel.belt_y - p.y - BowlingBall.RADIUS_M
		var rim := _controller.machine_pair(_channel.first).link.belt_speed if _channel.solver != null else 2.0 * SPEED_M_S
		if _channel.solver != null:
			# Report belt compression and load to the shared motor. The solver's
			# estimated travel is discarded. Only Jolt integrates the ball.
			_channel.solver.guide_step(delta, _speed, ball.mass, BowlingBall.RADIUS_M,
				ball.inertia.x, THROAT_M_S, gap, Section.ACCELERATOR)
		var normal := 14500.0 * clampf(0.003 - gap, 0.0, 0.004)
		if supported and normal > 0.0:
			_roller(Vector3.BACK, Vector3.UP, rim, 0.52 * normal / ball.mass)
		elif supported:
			ball.apply_central_force(Vector3.BACK * ball.mass * PIT_ACCEL_M_S2)
		return
	_channel.clear_track(ball)
	if _channel.floor_service.ball == ball:
		return
	if p.z < track.lift[0].z:
		_channel.floor_service.observe(self)
		# Coast on the rods. A loaded pickup's drag shoe can only oppose
		# the arriving ball, including when power is cut.
		if supported and p.z > track.hatch_center.z - 1.15 and _channel.floor_service.target() != null:
			var drag := clampf((v.z - 0.58) * 14.0, 0.0, 7.0)
			ball.apply_central_force(Vector3.FORWARD * ball.mass * drag)
		return
	if p.z < track.lift[-1].z:
		var slot := clampi(_last_open_slot(_channel, ball), -2, 2 if _spare else 0)
		_points[-1] = _seat(track.seat.x, track.seat.z + slot * RACK_PITCH_M)
		var above := direction.cross(Vector3.RIGHT).normalized()
		var depth := (p - _point_at(_travel)).dot(above)
		var lift_drive := _controller.machine_pair(_channel.first).link
		# The rollers only grip a ball in contact within the lift throat.
		# A ball knocked off the rods can fall clear of the moving belt.
		var in_grip := ball.get_contact_count() > 0 and absf(p.x - track.entry.x) < track.LIFT_HALF_WIDTH and absf(depth) < 0.025
		if in_grip and lift_drive.energized() and not lift_drive.latched:
			track.load_lift(_roller(direction, above, track.lift_speed, 15.0))
			_roller(direction, -above, 0.0, 12.0)
			if depth > 0.0:
				ball.apply_central_force(-above * ball.mass * minf(25.0, 1500.0 * depth))
		return
	# Two rubber shoes resist the flanks over the last part of the seat.
	# At the current speed a constant braking load would use 2 d / v
	# seconds to stop. Oppose spin as well so the remaining angular
	# momentum cannot roll a light ball into the next occupied seat.
	if not supported or absf(p.x - track.seat.x) > track.RACK_HALF or absf(p.y - _seat(track.seat.x, p.z).y) > 0.025:
		return
	var distance := _points[-1].z - p.z
	if v.z > 0.0 and distance < 0.31:
		var rate := minf(v.z / (2.0 * maxf(distance, 0.001)), 1.0 / delta)
		var limit := RACK_BRAKE_M_S2 * 2.0
		var drag := minf(v.z * rate, limit)
		var torque := clampf(ball.angular_velocity.x * rate, -limit / BowlingBall.RADIUS_M, limit / BowlingBall.RADIUS_M)
		ball.apply_central_force(Vector3.FORWARD * drag * ball.mass)
		ball.apply_torque(Vector3.LEFT * torque * ball.inertia.x)
	if distance < 0.018 and v.length() < 0.038 and absf(ball.angular_velocity.x) < 0.6:
		if _spare:
			service.track_house_ball(ball)
			ball.collision_mask |= Pin.SERVICE_MASK
			_finish_spare(true)
		else:
			_arrive_on_rack()
			ball_on_rack.emit(ball)
			EventBus.ball_returned.emit(ball.ball_id())


func _seat(axis: float, z: float) -> Vector3:
	return Vector3(axis, rack_point.y + RAIL_GRADE * (z - rack_point.z), z)


## Slots -2 through 2 run away from the outlet. Reserve space behind
## every ball ahead, including one still finishing the lift.
func _last_open_slot(channel: PairReturn, incoming: BowlingBall = null) -> int:
	var main := (get_parent() as BallReturn) if _spare else self
	var center := channel.track.seat
	var last := 2
	for other: BowlingBall in get_tree().get_nodes_in_group(BowlingBall.GROUP):
		if other == incoming or other.is_queued_for_deletion() or other.collision_layer == 0:
			continue
		var transit := main._transit_for(other)
		if transit != null and incoming != null and other.global_position.z <= incoming.global_position.z:
			continue
		var point := other.global_position if transit == null else transit._points[-1]
		if absf(point.x - center.x) < BALL_GAP_M and absf(point.y - center.y) < BALL_GAP_M and point.z > channel.track.lift[-1].z:
			last = mini(last, floori((point.z - center.z - BALL_GAP_M) / RACK_PITCH_M))
	return last


func _catch(rail: PairReturn = null, source_number: int = 0, route_origin := Vector3.INF) -> void:
	ball.struck_sweep = false
	ball.cancel_launch()
	ball.collision_mask |= PhysicsLayers.LOOSE
	ball.freeze = false
	ball.sleeping = false
	var index := source_number - 1 if source_number > 0 else CenterBuilding.nearest_index(ball.global_position.x)
	_channel = channels[index / 2]
	entry_side = index % 2
	var outlet := _channel.track.seat
	_points = _channel.route(entry_side, route_origin if route_origin.is_finite() else ball.global_position, outlet)
	if rail != null:
		# Keep the real depth at pickup. The guide starts here, never back
		# at a door or at the rear drum behind a ball already on the rods.
		for i: int in range(1, PairReturn.DRUM_POINT + 1):
			_points[i] = ball.global_position
		if _points[PairReturn.DRUM_POINT + 1].z < ball.global_position.z:
			_points[PairReturn.DRUM_POINT + 1] = ball.global_position
	_door_distance = _distance_to(PairReturn.ENTRY_POINT)
	_track_distance = _distance_to(PairReturn.TRACK_POINT)
	_travel = 0.0
	_at_drum = false


## True while the core says the ball accelerator's motor has failed (BA's latch).
func accelerator_failed() -> bool:
	var lane: LaneController = LaneController.find(get_tree())
	return lane != null and str(lane.physical_field(&"ball_accelerator.motor", ComponentStore.FIELD_OPERATIONAL_STATUS)) == "failed"


func _accelerator_distance() -> float:
	return _distance_to(_accelerator_index)


func _distance_to(point_index: int) -> float:
	if point_index < 1:
		return -1.0
	if _channel != null and _channel.solver != null:
		return _channel.solver.path_length(_points, point_index)
	var total: float = 0.0
	for i: int in range(1, point_index + 1):
		total += _points[i - 1].distance_to(_points[i])
	return total


func _length() -> float:
	return _distance_to(_points.size() - 1)


func _point_at(distance: float) -> Vector3:
	if _channel != null and _channel.solver != null:
		return _channel.solver.path_point(_points, distance)
	var remaining: float = distance
	for i: int in range(1, _points.size()):
		var segment: float = _points[i - 1].distance_to(_points[i])
		if remaining <= segment:
			return _points[i - 1].lerp(_points[i], remaining / maxf(segment, 0.0001))
		remaining -= segment
	return _points[_points.size() - 1]
