class_name AcceleratorJam
extends Area3D
## One detector per shared accelerator. The core records a physical obstruction independently of BA. Here it can be
## several distinct BowlingBall bodies, including the bowler's actual delivery. A lodged ball
## blocks the return only until its full sphere leaves the channel.

const BallPull := preload("res://scripts/interaction/cushion_pull.gd")
const ASSEMBLY: StringName = &"ball_accelerator.assembly"
const CLEAR: StringName = &"clear_obstruction"
const DOOR := &"ball_return.ball_door"
const BOX := &"ball_accelerator.box"
const BALL_FIRST := "Remove the ball in front of the pin first."
## Gameplay reach from the rear grating to the service opening.
## Applies only to actual service targets on this pair, never to a loose ball.
const SERVICE_REACH_M := 2.15
enum Action { NONE, OPEN, CLOSE, PROP, REMOVE_PROP, PULL_BALL, PULL_PIN }
## Gameplay geometry at the rear channel, in metres relative to the accelerator mesh.
const CHANNEL_RISE_M: float = 0.13
const POCKET_EXTENSION_M := 0.05
const BALL_PITCH_M: float = BowlingBall.DIAMETER_M + 0.006
const SETTLE_S: float = 0.4
## The drive only stalls after the ball finishes bouncing off the pin.
const PRESSURE_DWELL_S := 0.12
const CONTACT_TOLERANCE_M := 0.002
## Allow for the curve of the ball when aiming straight down the channel.
const CENTER_AIM_M := 0.045

var first: int = 1
## Keep the detector reservation until the mechanic releases this ball.
var _grip: BallPull
var _rear_stop: StaticBody3D
var _lane: BowlingLane
var _mouth: Vector3
var _drum: Vector3
var _throat: AABB
var _pending: Array[BowlingBall] = []
var _house: Array[BowlingBall] = []
var _still: Dictionary[BowlingBall, float] = {}
var _object_dwell: Dictionary[RigidBody3D, float] = {}
var _wedged: RigidBody3D
## The mechanic is drawing the wedged pin out, or has just let go of it.
var _drawn := false
var _previous_finish: PhysicsMaterial
var _contact_ball: BowlingBall
var _pressing: BowlingBall
var _pressure_s := 0.0
var _profile := PackedVector2Array(Pin.PROFILE)
var _pin_channel: AABB
var _servicing: bool = false
var _owner: int = LaneController.PLAYABLE
var _detected: BowlingBall
var _saved: Dictionary = {}
var _channel: PairReturn
var _prop: RigidBody3D
var _prop_side := -1
var _prop_pose: Transform3D
var _withdrawing := false
var _seated := false


static func for_ball(lane: BowlingLane, ball: BowlingBall) -> AcceleratorJam:
	if lane == null or lane.controller == null or ball == null:
		return null
	for detector: AcceleratorJam in lane.controller.accelerators.values():
		# A stopped return can be contacted while its sphere remains dynamic.
		var waiting := ball.freeze or detector._still.has(ball) or (lane.ball_return != null and lane.ball_return.guides(ball))
		if detector.manages(ball) or (waiting and detector.waiting_ball(ball) == ball):
			return detector
	return null


func setup(lane: BowlingLane, first_number: int = 1) -> void:
	_lane = lane
	first = first_number
	_channel = lane.ball_return.channels[(first - 1) / 2]
	lane.controller.accelerators[first] = self
	if first == 1:
		lane.controller.accelerator = self
		lane.ball_return.accelerator = self
	var bounds: AABB = ComponentRegistry.world_aabb(ComponentRegistry.mounted_id(ASSEMBLY, first))
	# Leave room at the rear stop for the panel to swing clear of a parked ball.
	_mouth = Vector3(bounds.get_center().x, bounds.position.y + CHANNEL_RISE_M + BowlingBall.RADIUS_M,
			bounds.position.z - POCKET_EXTENSION_M)
	# Just beyond the bend the imported rods slope down to a shallow seat.
	# Let the free sphere settle there without intersecting the moving leaf.
	_drum = _channel.door_bend(0)[-1] + Vector3.BACK * 0.035
	var shape: BoxShape3D = BoxShape3D.new()
	# A full queue extends toward the rack, clear of the inward swing.
	var rear := _mouth + Vector3.FORWARD * (0.5 * BALL_PITCH_M)
	var front := _drum + Vector3.BACK * (2.5 * BALL_PITCH_M)
	shape.size = Vector3(bounds.size.x, BowlingBall.DIAMETER_M, front.z - rear.z)
	var detector: CollisionShape3D = CollisionShape3D.new()
	detector.shape = shape
	add_child(detector)
	global_position = (rear + front) * 0.5
	_throat = AABB(global_position - shape.size * 0.5, shape.size)
	# The channel extends from the rear opening to the transition rods.
	var end_z := _channel.head_z + 1.10
	_pin_channel = AABB(Vector3(_channel.axis_x - 0.115, -0.36, _mouth.z),
			Vector3(0.23, 0.26, end_z - _mouth.z))
	var run := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = _pin_channel.size
	run.shape = box
	add_child(run)
	run.global_position = _pin_channel.get_center()
	collision_layer = PhysicsLayers.SENSORS
	collision_mask = PhysicsLayers.BALL | PhysicsLayers.LOOSE | PhysicsLayers.PINS
	_fit_rear_stop()
	body_exited.connect(_left_throat)
	lane.controller.machine_component_changed.connect(_component_changed)
	EventBus.lane_reset.connect(reset)
	reset()


func _left_throat(body: Node3D) -> void:
	if body is BowlingBall:
		_still.erase(body)
	elif body is RigidBody3D:
		_object_dwell.erase(body)


## Extend the rear lip up to the cover for loose balls. It stays
## transparent to the aiming ray, so the player can grip a jam inside.
func _fit_rear_stop() -> void:
	var stop := StaticBody3D.new()
	_rear_stop = stop
	stop.name = "RearBallStop"
	stop.collision_layer = PhysicsLayers.BALL_STOP
	stop.collision_mask = PhysicsLayers.BALL
	add_child(stop)
	var box := BoxShape3D.new()
	box.size = Vector3(_throat.size.x, 0.66, 0.04)
	var shape := CollisionShape3D.new()
	shape.shape = box
	stop.add_child(shape)
	stop.global_position = _mouth + Vector3(0, 0.10, -BowlingBall.RADIUS_M - box.size.z * 0.5)


func blocked() -> bool:
	return not _pending.is_empty()


## During service the detector also sees a loose ball before its stall
## dwell expires. A waiting ball on its guide is not a loose obstruction.
func detects_ball() -> bool:
	return blocked() or (_servicing and has_overlapping_bodies() and not _loose_in_throat().is_empty())


func lodged(ball: BowlingBall) -> bool:
	return _pending.has(ball)


## The last ball in a queue can stop an incoming delivery in the bend,
## before it reaches the drum switch. Only actual contact extends the jam.
func touches_queue(ball: BowlingBall) -> bool:
	if not blocked() or ball.get_contact_count() == 0:
		return false
	var state := PhysicsServer3D.body_get_direct_state(ball.get_rid())
	if state != null:
		for i: int in state.get_contact_count():
			var other := state.get_contact_collider_object(i) as BowlingBall
			if other != null and lodged(other):
				return true
	return false


func manages(ball: BowlingBall) -> bool:
	return lodged(ball) or _house.has(ball)


## Retain ownership of the same loose body through the return and
## hand-off to a different pair. It remains part of the saved inventory.
func track_house_ball(ball: BowlingBall) -> void:
	if ball == _lane.ball or _house.has(ball):
		return
	var previous := for_ball(_lane, ball)
	if previous != null:
		previous._house.erase(ball)
	_house.append(ball)


func stuck_pin() -> Node3D:
	return _lane.views[first - 1].stuck_object(ASSEMBLY)


func jammed_pin() -> Node3D:
	var pin := stuck_pin()
	return pin if pin != null and pin.get_meta(StuckObject.META_KIND, "") == "pin" else null


func live_wedge() -> bool:
	return is_instance_valid(_wedged) and not _wedged.is_queued_for_deletion()


func in_pin_channel(point: Vector3) -> bool:
	return _pin_channel.has_point(point)


## The middle of a pin's height, for a rack pin or loose pin debris.
static func pin_center(body: RigidBody3D) -> Vector3:
	return body.to_global(Vector3.UP * Pin.HEIGHT_M * 0.5) if body is Pin else body.global_position


## The return a loose pin lies in, without being its recorded jam. The
## controller only notices a pin that stops a powered drive.
static func for_stray(body: Node) -> AcceleratorJam:
	var pin := body as RigidBody3D
	if pin == null or not pin.is_inside_tree() or pin.is_in_group(HandGrab.GRIPPED) \
			or not (pin is Pin or pin.get_meta(StuckObject.META_KIND, "") == "pin"):
		return null
	var controller := LaneController.find(pin.get_tree())
	if controller == null:
		return null
	for service: AcceleratorJam in controller.accelerators.values():
		if pin != service._wedged and pin != service._prop and service.in_pin_channel(pin_center(pin)):
			return service
	return null


## Why the arm cannot follow the rails to a loose pin ("" when it can). The
## same rules as for a recorded jam.
func stray_refusal(pin: RigidBody3D) -> String:
	var at := pin_center(pin)
	if loose_pin_blocked(at):
		return BALL_FIRST
	if at.z > _throat.end.z and not _channel.held_open():
		return "Open the mini door to reach the pin inside the accelerator."
	var why := service_refusal()
	if why.is_empty() and not in_service_reach():
		return "Move closer to the rear of the accelerator."
	return why


## The narrow opening stops the mechanic from stepping closer, so a pin in
## there is reached along the rails like a recorded jam.
func stray_reach(pin: RigidBody3D) -> float:
	if not stray_refusal(pin).is_empty():
		return InteractionSystem.HAND_REACH_M
	return SERVICE_REACH_M + clampf(pin_center(pin).z - _mouth.z, 0.0, _pin_channel.end.z - _mouth.z)


## The real body behind the picking handle, when the jam is a pin.
func wedged_pin() -> RigidBody3D:
	return _wedged if jammed_pin() != null and live_wedge() else null


func draw_pin(pin: RigidBody3D) -> void:
	if pin == _wedged:
		_drawn = true
		_owner = owner_number() - first
		_servicing = true
	_note_service_skip()


## A pin that is let go inside the return is still the obstruction.
func holds_drawn(pin: RigidBody3D) -> bool:
	return _drawn and pin == _wedged


## What stops a pull that has already begun.
func draw_refusal() -> String:
	if _lane.ball_return.transport_moving(first):
		return "Wait for the machinery and ball return to stop."
	return _stop_refusal() if _lane.controller.enforces_safety() else ""


## A ball can rebound slightly from a pin beyond the drum detector.
## Releasing the motor load does not clear the mechanic's path to the pin.
func in_service_channel(ball: BowlingBall) -> bool:
	if _in_throat(ball):
		return true
	var pin := jammed_pin()
	var point := ball.global_position
	return pin != null and in_pin_channel(point) and _channel.on_rails(point) and _blocks_pin(ball, pin.global_position)


## The grab handle is centred on a horizontal pin. Resolve contact in the
## actual pin's base frame, including a tilted neck or a glancing hit.
func pin_clearance(at: Vector3, moving: Pin = null) -> float:
	if moving == null and live_wedge() and _wedged is Pin:
		moving = _wedged
	var pin := jammed_pin() if moving == null else moving
	if pin == null:
		return INF
	var local := pin.to_local(at)
	if moving == null:
		local = Basis(Vector3.BACK, -PI * 0.5) * local + Vector3.UP * Pin.HEIGHT_M * 0.5
	if _channel.solver != null:
		return _channel.solver.pin_clearance(local, BowlingBall.RADIUS_M, _profile)
	var center := Vector2(local.y, Vector2(local.x, local.z).length())
	var closest := center.length_squared()
	var previous := Vector2.ZERO
	for point: Vector2 in Pin.PROFILE:
		var nearest := Geometry2D.get_closest_point_to_segment(center, previous, point)
		closest = minf(closest, center.distance_squared_to(nearest))
		previous = point
	return sqrt(closest) - BowlingBall.RADIUS_M


## Only setup has no contact manifold yet. When staging a loaded
## exercise, verify the ball starts against the sole of the real pin.
func stage_pin(load: BowlingBall = null) -> void:
	var handle := jammed_pin()
	if handle == null or live_wedge():
		return
	var body := StuckObject.build_debris("pin")
	_lane.add_child(body)
	body.global_transform = handle.global_transform.rotated_local(Vector3.BACK, PI * 0.5)
	_capture_object(body)
	if load != null and absf(pin_clearance(load.global_position)) <= CONTACT_TOLERANCE_M:
		_contact_ball = load
		_set_pin_load(true)


func ball_against_pin(ball: BowlingBall) -> void:
	if live_wedge() and not is_instance_valid(_contact_ball) and not is_instance_valid(_pressing) and _pressed_against_pin(ball):
		_pressing = ball
		_pressure_s = 0.0


func _pressed_against_pin(ball: BowlingBall) -> bool:
	# The pin can have more than 16 contacts with the motor, rods and
	# panel. Read the ball's manifold so its one contact isn't crowded out.
	if ball.is_queued_for_deletion() or ball.linear_velocity.length() > BallReturn.AT_REST_SPEED_M_S \
			or absf(pin_clearance(ball.global_position)) > CONTACT_TOLERANCE_M:
		return false
	var state := PhysicsServer3D.body_get_direct_state(ball.get_rid())
	if state == null:
		return false
	for i: int in state.get_contact_count():
		if state.get_contact_collider_object(i) == _wedged:
			return true
	return false


func _sample_pressure(delta: float) -> void:
	if not is_instance_valid(_pressing):
		return
	if not live_wedge() or not _pressed_against_pin(_pressing):
		_pressing = null
		return
	_pressure_s += delta
	if _pressure_s >= PRESSURE_DWELL_S:
		_contact_ball = _pressing
		_pressing = null
		_set_pin_load(true)


func _set_pin_load(loaded: bool) -> void:
	var number := first + _owner
	if _lane.controller.machine(number).return_pin_loaded != loaded:
		_lane.controller.machine_input(number, &"motion_blocked", {
			"component_id": ASSEMBLY, "blocker_id": &"", "ball_against_pin": loaded})


func pin_contact() -> Node3D:
	if is_instance_valid(_contact_ball) and pin_clearance(_contact_ball.global_position) <= CONTACT_TOLERANCE_M:
		return _contact_ball
	return jammed_pin()


func object_name() -> String:
	var handle := stuck_pin()
	return str(handle.get_meta(StuckObject.META_KIND, "object")).replace("_", " ") if handle != null else "pin"


func door_open(side: int = -1) -> bool:
	return _channel.manual if side < 0 else _channel.is_manual(side)


func inspection_ready() -> bool:
	return _channel.held_open() and service_refusal().is_empty()


func inspection_lane() -> int:
	return first + _channel.active_side


func inspection_rim() -> Vector3:
	# Centre the head between the two uprights, just above the open panel.
	return Vector3(_channel.axis_x, 0.106, _channel.head_z - 1.98)


## A lengthwise pin fits under the belt. Once clear of the belt, lift
## its belly above the perpendicular panel before pulling it across.
func _pin_pull_target(at: Vector3, target: Vector3) -> Vector3:
	target.x = _channel.axis_x
	target.y = clampf(target.y, -0.16, -0.07)
	if door_open():
		var hinge_z := _channel.doors[_channel.active_side].global_position.z
		var clearance := Pin.HEIGHT_M * 0.5 + 0.01
		if at.z > hinge_z - clearance and at.z < hinge_z + clearance + 0.10:
			target.y = 0.01
			if at.z > hinge_z and at.y < 0.0:
				# A pin in front of a ball can start right against the leaf.
				target.z = minf(at.z, hinge_z + clearance)
	return target


## A pin under the belt can touch the open door with its other end.
## Lift that end with wrist torque while the belt opposes a level lift.
## The hand and the door prop use the same grip and load limits.
func pin_pull_grip(body: RigidBody3D, grip: Transform3D, aim: Vector3) -> Transform3D:
	var target := _pin_pull_target(grip.origin, aim)
	var axis := Vector3.BACK if grip.basis.y.z >= 0.0 else Vector3.FORWARD
	if target.y > 0.0 and grip.origin.y < 0.0 and body.get_contact_count() > 0:
		var state := PhysicsServer3D.body_get_direct_state(body.get_rid())
		for i: int in state.get_contact_count():
			var normal := state.get_contact_local_normal(i)
			# Lever the end only when the underside carries a load.
			# A glancing hit on the rounded nose already clears the belt.
			var downward := -normal.y
			var force := absf(state.get_contact_impulse(i).dot(normal)) / state.step
			if downward > Vector2(normal.x, normal.z).length() and force > body.mass * state.total_gravity.length():
				var rise := minf(target.y - grip.origin.y, Pin.HEIGHT_M * 0.4)
				axis = axis.rotated(Vector3.RIGHT, asin(rise / Pin.HEIGHT_M))
				break
	var turn := Quaternion(grip.basis.y.normalized(), axis)
	return Transform3D(Basis(turn) * grip.basis, target)


func inspection_target() -> Vector3:
	var item := door_target()
	var turn := _channel.door_bend(_channel.active_side)[0]
	turn.x = _channel.axis_x
	if not is_instance_valid(item):
		return turn
	# The top belt hides a deep pin. Aim at the selected opening so
	# the same hand action remains reachable while leaning into the box.
	if item == jammed_pin() and item.global_position.z > _throat.end.z:
		return door_aim(_channel.active_side)
	var at := item.global_position
	# A delivery caught at the entrance can be well to the side of the
	# drum. Aim at it until the hand takes it off its guide.
	if item is BowlingBall and _lane.ball_return.guides(item):
		return at
	# Keep looking down the channel when the ball rolls out onto the band.
	at.x = clampf(at.x, turn.x - 0.13, turn.x + 0.13)
	return at


func in_service_reach() -> bool:
	var player := PlayerController.find(get_tree())
	return player != null and player.role == PlayerController.ROLE_MECHANIC \
		and player.eye.global_position.distance_to(_mouth) <= SERVICE_REACH_M


func door_propped(side: int = -1) -> bool:
	return is_instance_valid(_prop) and (side < 0 or side == _prop_side)


## Keep service attributed to the same lane after the pin comes out.
func _behind_jam() -> bool:
	if stuck_pin() != null:
		return true
	for number: int in [first, first + 1]:
		var machine := _lane.controller.machine(number)
		if machine.diagnostics.is_case_open() and machine.diagnostics.case_code == "BA" \
				and machine.validator.is_step_validated(&"ba_stuck_object", &"clear_accelerator"):
			return true
	return false


## Identify the actual ball independently of its cause or the switch
## settings. The prompt can then say which half of the pair needs STOP.
func waiting_ball(body: BowlingBall = null, side: int = -1) -> BowlingBall:
	var transit := _lane.ball_return.stopped_for_service(first, body, side)
	var nearest := transit.ball if transit != null else null
	# A loose ball can settle on unpowered rods without a guide or a
	# detected stall. Only expose it after the normal detector dwell.
	for ball: BowlingBall in _still:
		if not is_instance_valid(ball) or (body != null and body != ball) or ball.freeze:
			continue
		if _still[ball] >= SETTLE_S and _in_throat(ball) and ball.linear_velocity.length() <= BallReturn.AT_REST_SPEED_M_S:
			if nearest == null or ball.global_position.z < nearest.global_position.z:
				nearest = ball
	return nearest


## A delivery stopped before reaching the accelerator can still be picked
## up on the pit side. A direct hit inside the return never bypasses its door.
func needs_drag(ball: BowlingBall) -> bool:
	if ball == null:
		return false
	if lodged(ball) or _in_throat(ball):
		return true
	var transit := _lane.ball_return.stopped_for_service(first, ball)
	return transit != null and transit.at_service_door()


func is_ball_target(ball: BowlingBall) -> bool:
	return ball != null and (lodged(ball) or waiting_ball(ball) == ball)


func can_pull(ball: BowlingBall) -> bool:
	return _lane.ball_return.pair_stopped(first) and is_ball_target(ball)


## A BA fault can stop motion with both switches still at RUN. A
## single-lane trip also leaves the other half of the drive available.
func ball_stop_reason() -> String:
	if _lane.ball_return.pair_stopped(first):
		return ""
	var odd := _lane.controller.machine(first).safety.stopped_for_service()
	var even := _lane.controller.machine(first + 1).safety.stopped_for_service()
	if odd and even:
		return "Wait for the shared accelerator to stop."
	if odd or even:
		return "Set lane %02d to STOP too. Both lanes share this accelerator." % (first + 1 if odd else first)
	return "Set lanes %02d and %02d to STOP before gripping the ball." % [first, first + 1]


## Resolve only visible, physical hits. The rear edges of the box are
## extra handholds for the recessed door on the corresponding side.
static func target(hit: Dictionary) -> AcceleratorJam:
	if not is_instance_valid(hit.get("collider")):
		return null
	var body := hit.collider as Node
	var id := ComponentRegistry.base_id(hit.get("component_id", &""))
	if body == null or not body.is_inside_tree() or (not body is RigidBody3D and id not in [DOOR, BOX, ASSEMBLY]):
		return null
	var controller := LaneController.find(body.get_tree())
	if controller == null:
		return null
	if body is RigidBody3D:
		if body is BowlingBall and HandGrab.pit_delivery(body) != null:
			return null
		for service: AcceleratorJam in controller.accelerators.values():
			if body == service._prop or body == service._wedged or (body is BowlingBall and service.is_ball_target(body)):
				return service
		# An open leaf can still be the first thing under the cursor.
		# Its moving steel has inertia just like the balls it guards.
		if id not in [DOOR, BOX, ASSEMBLY]:
			return null
	var service := controller.service_for(ComponentRegistry.instance_lane(hit.component_id))
	if service == null:
		return null
	var pin := service.stuck_pin()
	if id == ASSEMBLY:
		if pin != null and pin.is_ancestor_of(body):
			return service
		# Once pulled open, the same aim can fall on the floor of the opening.
		if not service.door_open() or not service.is_door(hit):
			return null
	if id == BOX:
		var point: Vector3 = hit.get("position", Vector3.INF)
		# The same aim falls through to the inside lip once the door swings.
		var depth := 0.61 if service.door_open() else 0.08
		if point.z > service._mouth.z + POCKET_EXTENSION_M + depth or point.y > service._mouth.y + 0.33:
			return null
	if service.door_open() or service.blocked() or pin != null or service._lane.ball_return.pair_stopped(service.first):
		return service
	# Clearing the last object does not end the player's BA inspection.
	for number: int in [service.first, service.first + 1]:
		if controller.is_case_open(number) and controller.case_code(number) == "BA":
			return service
	return service if service.waiting_ball() != null else null


func is_door(hit: Dictionary) -> bool:
	var id := ComponentRegistry.base_id(hit.get("component_id", &""))
	if id == ASSEMBLY and door_open() and hit.get("collider") is StaticBody3D:
		# The handle follows the pin as it rolls. Even on the far side
		# of the centre line it still belongs to the open entrance.
		if stuck_pin() != null and stuck_pin().is_ancestor_of(hit.collider):
			return false
		var point: Vector3 = hit.get("position", Vector3.INF)
		# A ball can roll away from the crosshair as the panel swings.
		# Keep the exposed floor of the entrance usable as a handhold.
		return point.z <= _throat.end.z and point.y <= _mouth.y + 0.30 and absf(point.x - _mouth.x) <= 0.2
	return id in [DOOR, BOX]


func is_prop(hit: Dictionary) -> bool:
	return door_propped() and hit.get("collider") == _prop


func door_aim(side: int) -> Vector3:
	var at := _channel.door_entry(side)
	at.x = _channel.doors[side].global_position.x
	return at


func door_demand(number: int) -> bool:
	return _channel.lock_demand(number - first)


func door_state(side: int) -> String:
	if door_propped(side):
		return "Propped"
	if _channel.is_closing(side):
		return "Closing"
	if _channel.held_open(side):
		return "Open"
	return "Opening" if door_open(side) else "Closed"


## A recessed panel can be hidden by the fixed frame. Once opened, the
## same ray can land on the floor beyond it. Keep the doorway pickable
## from the rear over the width of its handle, even when open.
func doorway_hit(origin: Vector3, direction: Vector3, length: float) -> Dictionary:
	if direction.z <= 0.0 or origin.z >= _channel.doors[0].global_position.z \
			or origin.distance_to(_mouth) > SERVICE_REACH_M or absf(origin.x - _channel.axis_x) > 0.5:
		return {}
	var center := door_aim(0)
	var distance := (center.z - origin.z) / direction.z
	if distance > length:
		return {}
	var point := origin + direction * distance
	var side := int(point.x > _channel.axis_x)
	var hinge := _channel.doors[side]
	if absf(point.x - hinge.global_position.x) > 0.05 or absf(point.y - center.y) > 0.135:
		return {}
	var id := ComponentRegistry.mounted_id(DOOR, first + side)
	var hit := {"component_id": id, "prop_id": &"", "position": point, "collider": hinge}
	return hit if target(hit) == self else {}


## The panel keeps its lane identity even when swung across the centre.
## The fixed sides of the housing are also handholds for their openings.
func aimed_side(hit: Dictionary) -> int:
	var component: StringName = hit.get("component_id", &"")
	if ComponentRegistry.base_id(component) == DOOR:
		return maxi(1, ComponentRegistry.instance_lane(component)) - first
	if is_prop(hit):
		return _prop_side
	var point: Vector3 = hit.get("position", _mouth)
	var offset := point.x - _channel.axis_x
	if is_door(hit) and absf(offset) > CENTER_AIM_M:
		return int(offset > 0.0)
	var ball := hit.get("collider") as BowlingBall
	if ball != null:
		var transit := _lane.ball_return.stopped_for_service(first, ball)
		if transit != null and absf(ball.global_position.x - _channel.axis_x) >= BowlingBall.RADIUS_M:
			return transit.entry_side
		# Aiming at the middle of the jam keeps the selected exit.
		# Aiming to one side of a centred ball can choose either door.
		if absf(offset) > CENTER_AIM_M and (not door_open() or door_open(1 - _channel.active_side)):
			return int(offset > 0.0)
		if not door_open() and transit != null:
			return transit.entry_side
	if door_open():
		return _channel.active_side
	return owner_number() - first if absf(offset) <= CENTER_AIM_M else int(offset > 0.0)


func door_action(hit: Dictionary) -> Action:
	return Action.CLOSE if door_open(aimed_side(hit)) else Action.OPEN


func select_exit(hit: Dictionary) -> void:
	var side := aimed_side(hit)
	if _channel.held_open(side):
		_channel.select_side(side)


func door_target(side: int = -1) -> Node3D:
	if _grip != null:
		return _grip.body
	var ball := _nearest_ball(side)
	var pin := stuck_pin()
	if pin == null or (pin == jammed_pin() and _blocks_pin(ball, pin.global_position)):
		return ball
	return pin


func _blocks_pin(ball: BowlingBall, at: Vector3) -> bool:
	# Looking in from the rear, depth increases down the shared rails.
	# A delivery still outside on a pit band leaves the pin reachable.
	if ball == null or ball.global_position.z >= at.z:
		return false
	var inside_bend := absf(ball.global_position.x - _channel.axis_x) + BowlingBall.RADIUS_M < PairReturn.ENTRY_OFFSET_M
	return inside_bend or (is_instance_valid(_contact_ball) and _contact_ball.global_position.z < at.z)


## A second loose pin has no controller handle, but the same reach limit.
func loose_pin_blocked(at: Vector3) -> bool:
	return in_pin_channel(at) and _blocks_pin(_nearest_ball(-1), at)


func pin_blocked_by_ball() -> bool:
	return jammed_pin() != null and door_target() is BowlingBall


func _nearest_ball(side: int) -> BowlingBall:
	# The most recent arrival comes out first. If another sphere is
	# already across the opening it must go through before the next one.
	var waiting := waiting_ball(null, side)
	if not blocked():
		return waiting
	var target: BowlingBall = _pending.front()
	for ball: BowlingBall in _pending:
		if ball.global_position.z < target.global_position.z:
			target = ball
	if waiting != null and needs_drag(waiting) and waiting.global_position.z < target.global_position.z:
		target = waiting
	var opening := _channel.door_bend(0)[0].z
	for ball: BowlingBall in _pending:
		if absf(ball.global_position.z - opening) < BowlingBall.DIAMETER_M \
				and absf(ball.global_position.z - opening) < absf(target.global_position.z - opening):
			target = ball
	return target


func pull_target(hit: Dictionary) -> BowlingBall:
	var ball := hit.get("collider") as BowlingBall
	if ball != null and not needs_drag(ball):
		return ball
	return door_target(aimed_side(hit)) as BowlingBall


func ball_count(side: int = -1) -> int:
	var count := _pending.size() + _lane.ball_return.stopped_guides(first, side).size()
	for ball: BowlingBall in _still:
		if is_instance_valid(ball) and not ball.freeze and waiting_ball(ball) == ball:
			count += 1
	return count


## A loose ball can roll back into either end of the queue.
func newest_first(side: int = -1) -> bool:
	var target := door_target(side)
	return target != null and (target == waiting_ball(null, side) or (blocked() and target == _pending.back()))


func can_reach_behind_rail(origin: Vector3) -> bool:
	return origin.z < _mouth.z and absf(origin.x - _mouth.x) < 0.5 and origin.distance_to(_mouth) <= SERVICE_REACH_M \
		and (blocked() or waiting_ball() != null)


## The rear grating and the pit lip overhang the rods. Only assist exact
## aims from the service opening, up to the limit of hand access.
func jam_hit(origin: Vector3, end: Vector3) -> Dictionary:
	if end.z <= origin.z or origin.z >= _mouth.z or absf(origin.x - _mouth.x) >= 0.5 \
			or origin.distance_to(_mouth) > SERVICE_REACH_M:
		return {}
	var pin := jammed_pin() if not pin_blocked_by_ball() else null
	if pin != null and (pin.global_position.z <= _throat.end.z or _channel.held_open()):
		var handle := pin.get_node("GrabHandle") as StaticBody3D
		var shape := handle.get_child(0) as CollisionShape3D
		var size := (shape.shape as BoxShape3D).size
		var hit: Variant = AABB(-0.5 * size, size).intersects_segment(shape.to_local(origin), shape.to_local(end))
		if hit != null:
			return {"component_id": ComponentRegistry.mounted_id(ASSEMBLY, first), "prop_id": &"",
					"position": shape.to_global(hit), "collider": handle}
	var ball := door_target() as BowlingBall
	if ball != null and in_service_channel(ball) and _channel.on_rails(ball.global_position):
		var contact := Geometry3D.segment_intersects_sphere(origin, end, ball.global_position, BowlingBall.RADIUS_M)
		if not contact.is_empty():
			return {"component_id": &"", "prop_id": &"", "position": contact[0], "collider": ball}
	return {}


## When the panel swings across the sight line to a ball, measure
## reach from the same rear opening. Loose balls keep normal hand reach.
func reach(hit: Dictionary) -> float:
	if jammed_pin() != null and stuck_pin().is_ancestor_of(hit.collider):
		# The open door gives access along the rails while the player stays at the rim.
		var limit := _pin_channel.end.z if _channel.held_open() and in_service_reach() else _drum.z
		return SERVICE_REACH_M + clampf(stuck_pin().global_position.z - _mouth.z, 0.0, limit - _mouth.z)
	if _channel.held_open() and is_door(hit) and in_service_reach():
		var point: Vector3 = hit.get("position", _mouth)
		return SERVICE_REACH_M + clampf(point.z - _mouth.z, 0.0, _drum.z - _mouth.z)
	var ball := hit.get("collider") as BowlingBall
	if ball != null and is_ball_target(ball):
		var limit := _pin_channel.end.z if _channel.held_open() and in_service_reach() and in_service_channel(ball) else _drum.z
		return SERVICE_REACH_M + clampf(ball.global_position.z - _mouth.z, 0.0, limit - _mouth.z)
	return SERVICE_REACH_M


func can_prop_and_pull(hand: HandGrab) -> bool:
	if hand.return_pin_source != self or not hand.holding_pin() or door_propped() or not _channel.held_open():
		return false
	var ball := door_target() as BowlingBall
	return can_pull(ball) and needs_drag(ball)


## The prompt and the E press must agree even when a pin hides the
## delivery, or the door is the only part visible from this angle.
func action(hit: Dictionary, hand: HandGrab) -> Action:
	var side := aimed_side(hit)
	if is_door(hit) and not door_open(side) and (not hand.is_holding() or hand.holding_pin()):
		return Action.OPEN
	if hand.is_holding():
		if can_prop_and_pull(hand) and hit.get("collider") == door_target():
			return Action.PROP
		return Action.PROP if hand.holding_pin() and is_door(hit) and not door_propped() else Action.NONE
	if is_prop(hit):
		return Action.REMOVE_PROP
	if is_door(hit):
		var item := door_target(side)
		if item == null:
			return Action.REMOVE_PROP if door_propped(side) else Action.CLOSE
		return Action.PULL_BALL if item is BowlingBall else Action.PULL_PIN
	if hit.collider is BowlingBall:
		if needs_drag(hit.collider):
			if not door_open(side):
				return Action.OPEN
			if stuck_pin() != null and door_target(side) == stuck_pin():
				return Action.PULL_PIN
		return Action.PULL_BALL
	return Action.PULL_PIN


func action_refusal(operation: Action, hit: Dictionary = {}) -> String:
	if operation == Action.PULL_PIN and pin_blocked_by_ball():
		return BALL_FIRST
	if operation == Action.PULL_PIN and jammed_pin() != null and stuck_pin().global_position.z > _throat.end.z \
			and not _channel.held_open():
		return "Open the mini door to reach the pin inside the accelerator."
	var hand := HandGrab.find(get_tree())
	if hand != null and hand.drag_lane() in [first, first + 1]:
		return "Finish dragging the %s first." % ("ball" if hand.held is BowlingBall else "pin")
	var side := aimed_side(hit) if not hit.is_empty() else _channel.active_side
	if operation == Action.CLOSE:
		if _channel.entrance_occupied(side):
			return "Clear the ball in the mini door first."
		return "Remove the pin blocking the mini door first." if door_propped(side) else ""
	if operation == Action.OPEN:
		if door_propped(1 - side):
			return "Remove the pin holding the other mini door open first."
		if _channel.entrance_occupied(1 - side):
			return "Clear the ball in the other mini door first."
	if not hit.is_empty():
		var eye := PlayerController.find(get_tree()).eye.global_position
		if operation == Action.PULL_PIN and not door_open() and eye.distance_to(hit.position) <= InteractionSystem.HAND_REACH_M:
			# A directly reachable pin needs no extended access into the channel.
			var safety := _lane.controller.machine(owner_number()).safety
			if not _lane.controller.enforces_safety() or safety.stopped_for_service():
				return ""
		if operation == Action.PULL_BALL:
			var ball := pull_target(hit)
			if ball == null:
				return "Aim at the stopped ball."
			if eye.distance_to(ball.global_position) > SERVICE_REACH_M + BowlingBall.RADIUS_M and \
					(not in_service_channel(ball) or eye.distance_to(_mouth) > SERVICE_REACH_M):
				return "Move closer to the ball inside the mini door."
	var why := service_refusal()
	if not why.is_empty():
		return why
	if operation == Action.PROP and not door_open(side):
		return "Open the mini door first."
	if door_open(side) and not _channel.held_open(side):
		return "Wait for the mini door to finish moving."
	if operation == Action.PULL_BALL:
		return ball_stop_reason()
	return ""


func toggle_door(hit: Dictionary) -> String:
	var side := aimed_side(hit)
	var operation := door_action(hit)
	var why := action_refusal(operation, hit)
	if not why.is_empty():
		return why
	if operation == Action.CLOSE:
		_channel.close_by_hand(side)
		return ""
	_owner = owner_number() - first
	_servicing = true
	_channel.open_by_hand(side)
	_note_service_skip()
	return ""


## A loose pin is a simulated obstruction. Leave its real body visible
## and pickable until retrieved, and block power even after the BA clears.
func prop_door(pin: RigidBody3D) -> void:
	_note_service_skip()
	_set_prop(pin)


func _set_prop(pin: RigidBody3D, saved: Dictionary = {}) -> void:
	_prop = pin
	_prop_side = _channel.active_side
	# Service owns the wedged body during resets. Loose debris returns
	# to the hand's usual cleanup group when it comes out.
	if _prop.is_in_group(StuckObject.DEBRIS_GROUP):
		_prop.remove_from_group(StuckObject.DEBRIS_GROUP)
	var side := -1.0 if _prop_side == 0 else 1.0
	var base := _mouth + Vector3(side * 0.072, -0.116, -0.145)
	var axis := Vector3(side * 0.08, 0.55, 0.83).normalized()
	var seat := base + axis * Pin.HEIGHT_M * 0.5
	if saved.get("inverted", saved.is_empty() and _prop.global_basis.y.z < 0.0):
		axis = -axis
	_prop_pose = Transform3D(Basis(Quaternion(Vector3.UP, axis)), seat)
	var center := _prop.to_global(Vector3.UP * Pin.HEIGHT_M * 0.5) if _prop is Pin else _prop.global_position
	_seated = saved.get("seated", false)
	_withdrawing = saved.get("withdrawing", saved.is_empty() and center.z > _prop_pose.origin.z)
	if saved.has("pose"):
		_restore_body(_prop, saved)
	elif not saved.is_empty():
		# Legacy saves recorded only the side and source deck.
		_prop.global_transform = _prop_pose.translated_local(Vector3.DOWN * Pin.HEIGHT_M * 0.5) if _prop is Pin else _prop_pose
	_prop.collision_layer = PhysicsLayers.PICKABLE | PhysicsLayers.HELD_PIN
	_prop.collision_mask = Pin.SERVICE_MASK
	_prop.freeze = false
	_prop.sleeping = false
	_prop.max_contacts_reported = maxi(_prop.max_contacts_reported, 8)


## Draw a pin clear of the open leaf before turning it into the gap
## at the rear frame. The hand stops applying force on reaching the
## support. Gravity and collisions determine how the pin comes to rest.
func _seat_prop(delta: float) -> void:
	var grip := _prop.global_transform
	if _prop is Pin:
		grip.origin = _prop.to_global(Vector3.UP * Pin.HEIGHT_M * 0.5)
	var error := grip.origin - _prop_pose.origin
	if _seated:
		# The pin slides from the hand's place down to the floor and can roll to the other wall. In the
		# passage it still holds the panel open. A knocked-out prop no longer does.
		if absf(grip.origin.x - _mouth.x) > 0.2 or absf(error.z) > Pin.HEIGHT_M * 0.5 or absf(error.y) > 0.22:
			var loose := _unseat_prop()
			if loose is Pin:
				loose.detach(Pin.State.DECK)
				loose.shark_return = true
		return
	var target := _prop_pose
	if _withdrawing:
		var aim := inspection_rim() + Vector3.FORWARD * Pin.HEIGHT_M
		target = pin_pull_grip(_prop, grip, aim)
		_withdrawing = error.z > 0.0
	elif error.length() < 0.09 and _prop.get_contact_count() > 0 and _prop.linear_velocity.length() < 0.55:
		_seated = true
		return
	HandGrab.drive_grip(_prop, grip, target, delta)


func _unseat_prop() -> RigidBody3D:
	var pin := _prop
	_prop = null
	_prop_side = -1
	if not pin is Pin:
		pin.add_to_group(StuckObject.DEBRIS_GROUP)
		pin.collision_layer = PhysicsLayers.LOOSE
		pin.collision_mask = Pin.SERVICE_MASK
	return pin


func remove_prop(hand: HandGrab) -> String:
	var pin := _unseat_prop()
	_note_service_skip()
	if pin is Pin:
		hand.take_pin(pin)
		return ""
	return hand.grab({"collider": pin})


func drag_start_instruction(side: int) -> String:
	if side < 0:
		side = _channel.active_side
	var ball := door_target(side) as BowlingBall
	var at_opening := ball != null and absf(ball.global_position.z - _channel.door_entry(side).z) <= BallPull.DOOR_TOLERANCE
	return BallPull.hint(_channel.in_rear_pocket(ball), at_opening, side, PlayerController.find(get_tree()).eye)


func prepare_drag(ball: BowlingBall) -> BallPull:
	if not can_pull(ball) or door_target() != ball or not _channel.held_open():
		return null
	var pull := BallPull.new()
	if not pull.prepare(_channel, ball):
		return null
	pull.incoming_guide = _lane.ball_return.loose_guide(ball)
	return pull


## Releasing, interrupting or cancelling a grip always leaves motion to
## Jolt. A stopped incoming delivery can resume from its real position.
func release_grip(pull: BallPull) -> void:
	if _grip != pull:
		return
	_grip = null
	var ball := pull.body
	if not pull.clear_of_channel() and not pull.incoming_guide.is_empty():
		_pending.erase(ball)
		_lane.ball_return.restore_loose(first, ball, pull.incoming_guide, true)
		if ball == _lane.ball:
			_lane.ball_return.put_down_by_hand()
		return
	placed(ball)


func pull_ball(ball: BowlingBall, pull: BallPull = null) -> void:
	_grip = pull
	var transit := _lane.ball_return.stopped_for_service(first, ball)
	if transit != null or (not lodged(ball) and waiting_ball(ball) == ball):
		_owner = owner_number() - first
		_servicing = true
		if transit != null:
			transit.pull_back()
		_still.erase(ball)
		track_house_ball(ball)
		_pending.append(ball)
	if lodged(ball):
		_note_service_skip()


func _core_blocked() -> bool:
	return str(_lane.controller.physical_field(ComponentRegistry.mounted_id(ASSEMBLY, first), ComponentStore.FIELD_OBSTRUCTION)) == "ball"


## Supply the actual incoming ball while the controller samples this entry.
## The synchronous obstruction signal consumes it. A missing or loose AS
## connector can trip BA without this detector ever claiming a ball.
func enter(ball: BowlingBall, feed_side: int = 0) -> void:
	if jammed_pin() != null:
		return
	if blocked():
		lodge(ball)
		return
	_detected = ball
	_lane.controller.opportunity(first, &"accelerator", {"feed_side": feed_side})
	_detected = null


func _component_changed(number: int, id: StringName, field: StringName, value: Variant) -> void:
	if number < first or number > first + 1:
		return
	if id != ASSEMBLY or field != ComponentStore.FIELD_OBSTRUCTION or blocked():
		return
	if str(value) == "pin":
		_owner = number - first
	elif str(value) == "ball":
		if _detected != null:
			lodge(_detected)
		else:
			# The earlier obstruction is at the drum. The next real
			# delivery stops behind it, closest to the rear opening.
			lodge(_new_house_ball(12))


func _new_house_ball(weight: int) -> BowlingBall:
	var ball: BowlingBall = BowlingBall.create(weight)
	ball.name = "HouseBall"
	_lane.add_child(ball)
	return ball


## Leave the newest ball just short of the door. Where the drum is
## crowded the older balls move deeper along the rails, never past the
## opening toward the mechanic. A loose ball can still rest in the pocket.
func next_position() -> Vector3:
	if _pending.is_empty():
		return _mouth
	if not _drum_occupied():
		return _drum
	var bend := _channel.door_bend(0)[0]
	bend.x = _channel.axis_x
	# Keep every delivery clear of the opening leaf, even in a full queue.
	bend.z += 0.01 + BALL_PITCH_M
	return bend


## Staged exercises can create several balls before the first tick.
## Only those initial placements need to reserve an unoccupied space.
func _make_room(at: Vector3) -> void:
	for i: int in range(_pending.size() - 1, -1, -1):
		var older := _pending[i]
		at.z += BALL_PITCH_M
		if older.global_position.z >= at.z or older.global_position.z < _channel.head_z - 1.6:
			break
		older.launch(at, Vector3.ZERO, Vector3.ZERO)


func _register_ball(ball: BowlingBall) -> void:
	if ball == _lane.ball:
		_lane.ball_return.release_from_return()
	else:
		track_house_ball(ball)
	ball.collision_mask |= PhysicsLayers.BALL
	_pending.append(ball)


func lodge(ball: BowlingBall, rear: bool = false, rail_offset: float = -1.0) -> void:
	if lodged(ball):
		return
	_still.erase(ball)
	if not _servicing:
		_owner = _lane.controller.machine_pair(first).accelerator_owner()
	# Detector ownership changes without re-launching an arriving ball.
	# Only old save records and staged exercises need an initial seat.
	if rail_offset >= 0.0:
		# Saved offsets start at the original rail edge. Zero is the rear stop.
		var distance := rail_offset + POCKET_EXTENSION_M if rail_offset > 0.0 else 0.0
		ball.launch(_mouth + Vector3.BACK * distance, Vector3.ZERO, Vector3.ZERO)
	elif not _lane.ball_return.guides(ball) and (ball.freeze or not _in_throat(ball)):
		var point := next_position() if rear or blocked() else _drum
		if blocked():
			_make_room(point)
		ball.launch(point, Vector3.ZERO, Vector3.ZERO)
	_register_ball(ball)


func _drum_occupied() -> bool:
	for ball: BowlingBall in _pending:
		if ball.global_position.distance_to(_drum) < BALL_PITCH_M:
			return true
	return false


## A blocked belt resists a ball rolling into the nip. Use the normal
## load and cover friction from GsReturn.guide_step on the same rails.
func _nip_drag(ball: BowlingBall, delta: float) -> void:
	if ball.freeze or ball.sleeping or ball.collision_layer == 0 or ball.global_position.z < _drum.z:
		return
	var clearance := _channel.belt_y - ball.global_position.y - BowlingBall.RADIUS_M
	var normal := 14500.0 * clampf(0.003 - clearance, 0.0, 0.004)
	var speed := ball.linear_velocity.z
	if normal > 0.0 and speed > 0.0:
		ball.apply_central_force(Vector3.FORWARD * minf(2.0 * 0.52 * normal, ball.mass * speed / delta))


## The cover compresses under the door load before the rigid contact's
## solver tolerance is exhausted. The spring and damping coefficients
## (N/m and N·s/m) are simulation estimates for compressed covers.
func _press_queue() -> void:
	for i: int in range(1, _pending.size()):
		var rear := _pending[i]
		if rear.freeze or rear.collision_layer == 0:
			continue
		for j: int in i:
			var front := _pending[j]
			if front.freeze or front.collision_layer == 0:
				continue
			var gap := front.global_position - rear.global_position
			var depth := BowlingBall.DIAMETER_M - gap.length()
			if depth <= 0.0:
				continue
			var normal := gap.normalized()
			var closing := (rear.linear_velocity - front.linear_velocity).dot(normal)
			var force := normal * maxf(0.0, 4800.0 * depth + 180.0 * closing)
			front.apply_central_force(force)
			rear.apply_central_force(-force)


func _physics_process(delta: float) -> void:
	# The hidden rear guard covers the closed return. Opening it for service
	# leaves the real uprights, plate, rails and all loaded bodies in play.
	var guard_open := _channel.held_open()
	if (_rear_stop.collision_layer == 0) != guard_open:
		_rear_stop.collision_layer = 0 if guard_open else PhysicsLayers.BALL_STOP
		_rear_stop.collision_mask = 0 if guard_open else PhysicsLayers.BALL
	if _pending.size() > 1:
		_press_queue()
	_watch_objects(delta)
	_sample_pressure(delta)
	if _lane.controller.machine(first + _owner).return_pin_loaded and (not is_instance_valid(_contact_ball) \
			or _contact_ball.is_queued_for_deletion() or pin_clearance(_contact_ball.global_position) > CONTACT_TOLERANCE_M):
		_contact_ball = null
		_set_pin_load(false)
	elif _contact_ball != null and jammed_pin() == null:
		_contact_ball = null
	if door_propped():
		_seat_prop(delta)
	if door_open() and not in_service_reach():
		# A prop holds the door, never the player's grip on a ball.
		var hand := HandGrab.find(get_tree())
		if hand != null and hand.drag_lane() in [first, first + 1]:
			hand.cancel_pull()
		for side in 2:
			if door_open(side) and not door_propped(side):
				_channel.close_by_hand(side)
	# A ball resting in the doorway may be just beyond the detector.
	for i: int in range(_pending.size() - 1, -1, -1):
		var ball := _pending[i]
		if _grip != null and ball == _grip.body:
			continue
		_nip_drag(ball, delta)
		if ball.collision_layer != 0 and not _in_throat(ball):
			placed(ball)
	# A powered lane can still be waiting for its BA restart.
	# Detect a ball rolling back in during that interval, too.
	if _servicing and not door_open() and not blocked() and _lane.controller.machine_pair(first).power.contactors_on:
		var owner := first + _owner
		# With the mains left on, closing the door can precede replacing
		# the ladder even when the interruption didn't raise a code.
		_servicing = _needs_ladder() or (_lane.controller.is_case_open(owner) and _lane.controller.case_code(owner) == "BA")
	# A passing ball is not a jam. Only a ball actually at rest in the mouth qualifies.
	for ball: BowlingBall in _loose_in_throat():
		# A delivery can touch the sensor from the pit while the cushion
		# absorbs the impact. Its normal dwell outlasts the stall timer.
		var feed := _lane.ball_return
		var on_cushion := ball == _lane.ball and not feed.placed_by_hand and feed.is_in_pit(ball.global_position)
		if on_cushion or ball.linear_velocity.length() > BallReturn.AT_REST_SPEED_M_S:
			_still.erase(ball)
			continue
		_still[ball] = _still.get(ball, 0.0) + delta
		if _still[ball] < SETTLE_S:
			continue
		if jammed_pin() != null:
			ball_against_pin(ball)
			continue
		var number := first + _owner
		if blocked() or _servicing:
			# A physical rollback loads the same entrance in every mode.
			# Permission to skip the reset wait only applies to a start key.
			var machine := _lane.controller.machine(number)
			if not blocked() and not _core_blocked() and stuck_pin() == null and machine.can_retry_ba():
				_report_stall(ball, number, machine.ba_lane_only)
			lodge(ball)
		elif _lane.controller.machine_pair(first).link.energized() and not _lane.controller.machine(first).diagnostics.is_case_open():
			_report_stall(ball, first, false)


## Preserve a real service object when it settles between the rods. A
## passing pin on the band outside the channel cannot resist the drum.
func _watch_objects(delta: float) -> void:
	# Training and old saves can start with only a fault marker.
	# Give it one physical pin before the first contact solve. An
	# obstruction found in play already owns its original body.
	if not live_wedge() and jammed_pin() != null:
		stage_pin()

	# A practice clear can bypass the hand. The object remains in the
	# simulated channel until physically removed and can jam again.
	if live_wedge():
		if stuck_pin() == null:
			release_object()
		else:
			_channel.leaf_reaction(_wedged)
			_follow_wedge()
			if _drawn:
				_watch_drawn()
			elif not in_pin_channel(stuck_pin().global_position):
				release_object()
				_lane.controller.machine_input(first + _owner, &"motion_completed", {
						"component_id": ASSEMBLY, "action": &"object_cleared"})
			return
	var link := _lane.controller.machine_pair(first).link
	if not link.energized() or link.blocked() or link.latched or door_open() or stuck_pin() != null:
		_object_dwell.clear()
		return
	if not has_overlapping_bodies():
		return
	for node: Node3D in get_overlapping_bodies():
		var body := node as RigidBody3D
		if body == null or body is BowlingBall or body.freeze or body.is_in_group(HandGrab.GRIPPED) or body.is_queued_for_deletion():
			continue
		var kind := "pin" if body is Pin else str(body.get_meta(StuckObject.META_KIND, ""))
		if kind not in ["pin", "tool", "broken_part", "foreign_object"]:
			continue
		var center := body.to_global(Vector3.UP * Pin.HEIGHT_M * 0.5) if body is Pin else body.global_position
		var inside := in_pin_channel(center) if kind == "pin" else (
				absf(center.x - _channel.axis_x) <= 0.092 and absf(center.y - _drum.y) <= 0.105
				and center.z >= _mouth.z and center.z <= _throat.end.z)
		if not inside or body.linear_velocity.length() > 0.05:
			_object_dwell.erase(body)
			continue
		_object_dwell[body] = _object_dwell.get(body, 0.0) + delta
		if _object_dwell[body] < SETTLE_S:
			continue
		_lane.controller.machine_input(first, &"motion_blocked", {
			"component_id": ASSEMBLY, "blocker_id": &"", "return_object": kind})
		if (kind == "pin" or link.blocked()) and stuck_pin() != null:
			_capture_object(body)
		return


## Over the open panel the pin rides above the detector without having left
## the return. Only drawing it out through the rear opening clears the jam,
## and the core decides that as it does for a pin taken by hand.
func _watch_drawn() -> void:
	var at := stuck_pin().global_position
	if at.z < _mouth.z:
		var interaction := InteractionSystem.find(get_tree())
		var done := interaction != null and interaction.select(ComponentRegistry.mounted_id(ASSEMBLY, first)) \
				and interaction.perform(CLEAR).allowed
		if live_wedge():
			release_object()
		if not done:
			_lane.controller.machine_input(first + _owner, &"motion_completed", {
					"component_id": ASSEMBLY, "action": &"object_cleared"})
		_drawn = false
	elif not _wedged.is_in_group(HandGrab.GRIPPED) and _wedged.linear_velocity.length() < 0.05:
		_drawn = false


## A wedged pin bears against the rubber and rods. Use the estimated
## dry grip of the pinch surfaces while it is there. Jolt alone supplies
## the normal forces and friction. Unloaded contacts exert no restraint.
func _capture_object(body: RigidBody3D) -> void:
	_release_friction()
	_wedged = body
	if body is Pin:
		body.detach(Pin.State.OUT_OF_PLAY)
		body.spot = 0
		body.shark_return = true
	elif body.is_in_group(StuckObject.DEBRIS_GROUP):
		body.remove_from_group(StuckObject.DEBRIS_GROUP)
	if body is Pin or str(body.get_meta(StuckObject.META_KIND, "")) == "pin":
		_previous_finish = body.physics_material_override
		var rubber := _previous_finish.duplicate() as PhysicsMaterial
		rubber.rough = true
		rubber.friction = 0.85
		body.physics_material_override = rubber
	_object_dwell.erase(body)
	stuck_pin().visible = false
	_follow_wedge()


## Only the picking handle follows the rigid body.
func _follow_wedge() -> void:
	var pose := _wedged.global_transform
	if _wedged is Pin:
		pose.origin = _wedged.to_global(Vector3.UP * Pin.HEIGHT_M * 0.5)
	if _wedged is Pin or str(_wedged.get_meta(StuckObject.META_KIND, "")) == "pin":
		pose.basis *= Basis(Vector3.BACK, -PI / 2.0)
	stuck_pin().global_transform = pose


func _release_friction() -> void:
	_pressing = null
	if _previous_finish != null and is_instance_valid(_wedged):
		_wedged.physics_material_override = _previous_finish
	_previous_finish = null


func release_object() -> RigidBody3D:
	_release_friction()
	var item := _wedged
	_wedged = null
	if is_instance_valid(item) and not item is Pin:
		item.add_to_group(StuckObject.DEBRIS_GROUP)
		item.collision_layer = PhysicsLayers.LOOSE
		item.freeze = false
	return item


func _report_stall(ball: BowlingBall, number: int, lane_only: bool) -> void:
	# A successful input calls _component_changed synchronously.
	_detected = ball
	_lane.controller.block_return(number, "ball", lane_only)
	_detected = null
	_still.erase(ball)


## Guided deliveries can legitimately wait behind a jam. Only their
## own transfer at the drum can turn them into an obstruction.
func _loose_in_throat() -> Array[BowlingBall]:
	var loose: Array[BowlingBall] = []
	for body: Node3D in get_overlapping_bodies():
		var ball := body as BowlingBall
		if ball == null or lodged(ball) or ball.collision_layer == 0 or ball.is_queued_for_deletion():
			continue
		if _lane.ball_return.guides(ball) or (ball == _lane.ball and _lane.ball_return.on_rack):
			continue
		if _in_throat(ball):
			loose.append(ball)
	return loose


func _ladder() -> RearLadder:
	return RearLadder.for_gap(get_tree(), first)


func _needs_ladder() -> bool:
	if not _lane.controller.enforces_safety():
		return false
	var ladder := _ladder()
	return ladder == null or not ladder.is_home()


func pickup_refusal(ball: BowlingBall) -> String:
	if _in_throat(ball) and not is_ball_target(ball):
		return "Wait for the ball to stop inside the mini door."
	if is_ball_target(ball):
		var why := action_refusal(Action.PULL_BALL)
		if not why.is_empty():
			return why
		if needs_drag(ball):
			if not _channel.held_open():
				return "Open the mini door first."
			var target := door_target()
			if target != null and target == stuck_pin():
				return "Remove the jammed %s before pulling the ball." % object_name()
			if target != ball:
				return "Drag the nearest ball through the open mini door first."
		return ""
	if _lane.ball_return.guides(ball):
		return "Stop both lanes and wait for the ball return to stop."
	return ""


func owner_number() -> int:
	if blocked() or _servicing or _behind_jam():
		return first + _owner
	return first + _lane.controller.machine_pair(first).accelerator_owner()


func _stop_refusal() -> String:
	var number := owner_number()
	if not _lane.controller.machine(number).safety.stopped_for_service():
		return "Set lane %d to STOP before servicing the accelerator." % number
	if not _lane.views[number - 1].driver.paused:
		return "Wait for the machinery and ball return to stop."
	return ball_stop_reason()


## The HUD queries eligibility every frame. Record only actual service
## actions here. The core records the pin repair when it clears the jam.
func _note_service_skip() -> void:
	var reason := _stop_refusal()
	if not reason.is_empty():
		_lane.controller.note_safety_skip(owner_number(), reason)


func service_refusal() -> String:
	if _lane.controller.enforces_safety():
		var why := _stop_refusal()
		if not why.is_empty():
			return why
	if _lane.ball_return.transport_moving(first):
		return "Wait for the machinery and ball return to stop."
	var ladder: RearLadder = _ladder()
	if ladder == null or ladder.is_home() or ladder.carried:
		return "Remove the accelerator ladder and set it aside first."
	return ""


## The operator and direct event paths both pass through LaneController before reaching the pair.
## `allow_pin`: a pin without a ball against it is no load (Kyle, 2026-12-25).
func restart_refusal(allow_jam_retry: bool = false, allow_pin: bool = false) -> String:
	if door_propped():
		return "Unsafe restart. Remove the pin blocking the mini door."
	if door_open():
		return "Close the mini door before restarting."
	# A retry leaves the obstruction in place for the drive to detect.
	# Service actions still need a physically clear channel.
	if not allow_jam_retry:
		if _servicing and stuck_pin() != null and not allow_pin:
			return "A %s is still in the accelerator." % object_name()
		if detects_ball():
			return "The return sensor detects one or more balls."
	if _servicing and _needs_ladder():
		return "Install the accelerator ladder before restarting."
	return ""


## Area overlap reporting lags a physics tick when the hand restores the
## collision layer. Use the same detector bounds at the instant of release.
func _in_throat(ball: BowlingBall) -> bool:
	var point := ball.global_position
	# The detector box ends just inside the opening. Keep a ball being
	# serviced reachable across the remaining lip until it clears the door.
	if lodged(ball) and absf(point.x - _channel.axis_x) < PairReturn.ENTRY_OFFSET_M and _at_lip(point):
		return true
	# A ball that leans on the closed door from the band reaches into the
	# detector box too. It waits for its turn and is no obstruction.
	if _channel.waits_outside(point):
		return false
	var nearest := point.clamp(_throat.position, _throat.end)
	return point.distance_squared_to(nearest) <= BowlingBall.RADIUS_M * BowlingBall.RADIUS_M


func _at_lip(point: Vector3) -> bool:
	var entry := _channel.door_entry(0)
	return absf(point.z - entry.z) < BowlingBall.RADIUS_M and absf(point.y - entry.y) < BowlingBall.RADIUS_M


func placed(ball: BowlingBall) -> void:
	if not lodged(ball):
		return
	if ball.collision_layer != 0:
		ball.collision_mask |= Pin.SERVICE_MASK
	if _in_throat(ball):
		return
	if ball.freeze and ball.collision_layer != 0:
		ball.launch(ball.global_position, Vector3.ZERO, Vector3.ZERO)
	_servicing = true
	_pending.erase(ball)
	if ball == _lane.ball:
		_lane.ball_return.put_down_by_hand()
	# Recheck the throat before certifying clearance. An additional ball can arrive while
	# the player carries the first one, even before it has met the detector's dwell time.
	for other: BowlingBall in _loose_in_throat():
		if other.linear_velocity.length() <= BallReturn.AT_REST_SPEED_M_S:
			lodge(other)
	if not blocked() and _core_blocked():
		_lane.controller.return_ball_cleared(first)


func reset() -> void:
	_release_friction()
	_drawn = false
	_contact_ball = null
	_object_dwell.clear()
	if is_instance_valid(_wedged) and not _wedged is Pin:
		_wedged.queue_free()
	if stuck_pin() != null and not stuck_pin().visible and not _saved.has("wedge"):
		var view := _lane.views[first - 1]
		view.remove_stuck_object(ASSEMBLY)
		view.code_visuals.sync_from_core()
	_wedged = null
	var link := _lane.controller.machine_pair(first).link
	if link.drum != null:
		link.belt_speed = float(_saved.get("rim_speed", 0.0))
		link.drum.restore_drum(link.belt_speed)
	_grip = null
	if door_propped() and not _prop is Pin:
		_prop.queue_free()
	_prop = null
	_prop_side = -1
	_still.clear()
	_pending.clear()
	for ball: BowlingBall in _house:
		ball.queue_free()
	_house.clear()
	_servicing = _saved.get("servicing", false)
	_owner = int(_saved.get("owner", LaneController.PLAYABLE))
	# A pin can be the core obstruction while another ball is lodged.
	for record: Dictionary in _saved.get("pending", []):
		var ball := _lane.ball if record["delivery"] else _new_house_ball(int(record["weight"]))
		if record["delivery"]:
			ball.set_weight(int(record["weight"]))
		if record.has("motion"):
			BallReturn.restore_motion(ball, record)
			_register_ball(ball)
			# A released sphere can straddle the leaf. Restore the occupied
			# entrance before the first solver step so it cannot eject the ball.
			var offset := ball.global_position.x - _channel.axis_x
			if absf(offset) > BallPull.DOOR_TOLERANCE and _at_lip(ball.global_position):
				_channel.restore_entrance(0 if offset < 0.0 else 1, ball)
		else:
			lodge(ball, record.get("rear", false), record.get("rail_offset", -1.0))
	if not blocked() and _core_blocked():
		# A save predating the service detector still has the original core obstruction.
		lodge(_new_house_ball(12))
	for record: Dictionary in _saved.get("floor", []):
		var delivery: bool = record.get("delivery", false)
		var ball := _lane.ball if delivery else _new_house_ball(int(record["weight"]))
		if delivery:
			_lane.ball_return.take()
			ball.set_weight(int(record.weight))
		else:
			_house.append(ball)
		if record.has("motion"):
			BallReturn.restore_motion(ball, record)
		else:
			var point: Array = record["at"]
			ball.global_position = Vector3(point[0], point[1], point[2])
		ball.collision_mask |= Pin.SERVICE_MASK
		if record.has("guide"):
			_lane.ball_return.restore_loose(first, ball, record.guide, record.has("motion"))
		elif record.get("racked", false):
			ball.freeze = true
		elif delivery and not record.has("motion"):
			ball.launch(ball.global_position, Vector3.ZERO, Vector3.ZERO)
		if delivery:
			ball.struck_sweep = record.get("struck_sweep", false)
			_lane.ball_return.put_down_by_hand()
	if _saved.has("waiting"):
		_lane.ball_return.restore_waiting(first, _saved.waiting)
	if _saved.has("prop"):
		_restore_prop(_saved.prop)
	if _saved.has("wedge") and stuck_pin() != null:
		_restore_wedge(_saved.wedge)
	# Restore the physical load only when the saved ball actually meets the pin.
	if jammed_pin() != null:
		var loaded := _lane.controller.machine(first + _owner).return_pin_loaded
		for ball: BowlingBall in get_tree().get_nodes_in_group(BowlingBall.GROUP):
			if ball.is_queued_for_deletion() or not (loaded or _lane.ball_return.guides(ball)):
				continue
			if absf(pin_clearance(ball.global_position)) <= (0.002 if loaded else 0.0002):
				_contact_ball = ball
				break
		_set_pin_load(_contact_ball != null)
	_saved = {}


func _restore_wedge(record: Dictionary) -> void:
	var object: RigidBody3D
	var kind := str(stuck_pin().get_meta(StuckObject.META_KIND, ""))
	if record.source > 0 and kind == "pin":
		object = _lane.views[int(record.source) - 1].deck.free_distributor_pin()
	if object == null:
		object = StuckObject.build_debris(kind)
		_lane.add_child(object)
	_capture_object(object)
	_restore_body(object, record)
	_follow_wedge()


## Both the pin in the nip and the door prop may still be moving when
## saved. Preserve the original drum-relative pose format for old saves.
func _save_body(body: RigidBody3D) -> Dictionary:
	var source := 0
	for view: PinsetterView in _lane.views:
		if body.get_parent() == view.deck:
			source = view.number
			break
	var p := body.global_position - _drum
	var q := body.global_basis.get_rotation_quaternion()
	var v := body.linear_velocity
	var w := body.angular_velocity
	return {"source": source, "pose": [p.x, p.y, p.z, q.x, q.y, q.z, q.w],
		"velocity": [v.x, v.y, v.z, w.x, w.y, w.z]}


func _restore_body(body: RigidBody3D, record: Dictionary) -> void:
	var p: Array = record.pose
	var rotation := Quaternion(p[3], p[4], p[5], p[6]).normalized()
	body.global_transform = Transform3D(Basis(rotation), _drum + Vector3(p[0], p[1], p[2]))
	if record.has("velocity"):
		var v: Array = record.velocity
		body.linear_velocity = Vector3(v[0], v[1], v[2])
		body.angular_velocity = Vector3(v[3], v[4], v[5])


## Like the shark, draw a saved inventory pin from circulation after the
## deck resets. A removed fault pin belongs to no deck (source zero).
func _restore_prop(record: Dictionary) -> void:
	_channel.open_by_hand(int(record.side))
	var source := int(record.source)
	if source != 0:
		var pin := _lane.views[source - 1].deck.free_distributor_pin()
		if pin != null:
			pin.grasp()
			_set_prop(pin, record)
			return
	var loose := StuckObject.build_debris("pin", StuckObject.LAYOUT_CENTERED)
	_lane.add_child(loose)
	_set_prop(loose, record)


## Saves replay the pair's obstruction separately. Record the bodies in channel order,
## preserving which one belongs to BallReturn. Only balls still inside resume wedged.
func to_save() -> Dictionary:
	var pending: Array = []
	var floor_balls: Array = []
	for ball: BowlingBall in _pending:
		var at := ball.global_position
		var record := {"delivery": ball == _lane.ball, "weight": ball.weight_lb,
				"rear": at.z < global_position.z, "rail_offset": maxf(0.0, at.z - _mouth.z - POCKET_EXTENSION_M)}
		if not ball.freeze:
			BallReturn.capture_motion(ball, record)
		if _grip != null and _grip.body == ball and not _grip.incoming_guide.is_empty() and not _grip.clear_of_channel():
			record["guide"] = _grip.incoming_guide
			floor_balls.append(record)
		else:
			pending.append(record)
	var inventory := _house.duplicate()
	var placed := _lane.ball_return.has_placed_delivery(first)
	if placed:
		inventory.append(_lane.ball)
	for incoming: BowlingBall in _lane.ball_return.interrupted_entries(first):
		if not inventory.has(incoming):
			inventory.append(incoming)
	for ball: BowlingBall in inventory:
		if not lodged(ball):
			var p: Vector3 = ball.global_position
			var entry := {"weight": ball.weight_lb, "at": [p.x, p.y, p.z]}
			if ball == _lane.ball:
				entry["delivery"] = true
				if ball.struck_sweep:
					entry["struck_sweep"] = true
			var guide := _lane.ball_return.loose_guide(ball)
			if not guide.is_empty():
				entry["guide"] = guide
			elif ball.freeze and ball.collision_layer != 0:
				entry["racked"] = true
			if not ball.freeze:
				BallReturn.capture_motion(ball, entry)
			floor_balls.append(entry)
	var saved := {"pending": pending, "floor": floor_balls, "servicing": _servicing, "owner": _owner}
	var link := _lane.controller.machine_pair(first).link
	if link.drum != null:
		saved.rim_speed = link.belt_speed
	if is_instance_valid(_wedged):
		saved.wedge = _save_body(_wedged)
	if door_propped():
		saved.prop = _save_body(_prop)
		saved.prop.side = _prop_side
		saved.prop.inverted = _prop_pose.basis.y.z < 0.0
		saved.prop.withdrawing = _withdrawing
		saved.prop.seated = _seated
	var waiting := _lane.ball_return.waiting_delivery(first)
	if not waiting.is_empty() and not (placed and waiting.delivery):
		saved["waiting"] = waiting
	return saved


func restore_on_reset(saved: Dictionary) -> void:
	_saved = saved


static func _valid_body(record: Variant, prop: bool) -> bool:
	if not record is Dictionary:
		return false
	var source: Variant = record.get("source")
	if not (source is float or source is int) or source < 0 or source > 4 or int(source) != source:
		return false
	if not record.has("pose"):
		return prop and not record.has("velocity")
	if not record.pose is Array or record.pose.size() != 7:
		return false
	var p: Array = record.pose
	for i: int in 7:
		var v: Variant = p[i]
		# A prop can be mid-grip, farther from the drum than a trapped pin.
		var limit := 3.0 if prop and i < 3 else (2.65 if i == 2 else 1.0)
		if not (v is float or v is int) or not is_finite(float(v)) or absf(v) > limit:
			return false
	if absf(Quaternion(p[3], p[4], p[5], p[6]).length() - 1.0) > 0.001:
		return false
	if record.has("velocity"):
		if not record.velocity is Array or record.velocity.size() != 6:
			return false
		for v: Variant in record.velocity:
			if not (v is float or v is int) or not is_finite(float(v)):
				return false
	return true


static func valid_save(saved: Variant) -> bool:
	if not saved is Dictionary:
		return false
	if saved.is_empty():
		return true
	if not saved.get("servicing") is bool or not saved.get("pending") is Array or not saved.get("floor") is Array:
		return false
	var speed_at_rim: Variant = saved.get("rim_speed", 0)
	if not (speed_at_rim is float or speed_at_rim is int) or not is_finite(float(speed_at_rim)) or speed_at_rim < 0 or speed_at_rim > 6.2:
		return false
	if saved.has("wedge") and not _valid_body(saved.wedge, false):
		return false
	# JSON returns lane indices as floats.
	var owner: Variant = saved.get("owner", LaneController.PLAYABLE)
	if not (owner is int or owner is float) or (owner != LaneController.PLAYABLE and owner != LaneController.PARTNER):
		return false
	if saved.has("prop"):
		var prop: Variant = saved.prop
		if not saved.servicing or not _valid_body(prop, true):
			return false
		var side: Variant = prop.get("side")
		if not (side is float or side is int) or (side != 0 and side != 1):
			return false
		for flag: String in ["inverted", "withdrawing", "seated"]:
			if not prop.get(flag, false) is bool:
				return false
	if saved.has("waiting"):
		var waiting: Variant = saved.waiting
		if not waiting is Dictionary:
			return false
		if not waiting.get("delivery") is bool or not BowlingBall.WEIGHTS_LB.has(waiting.get("weight")):
			return false
		if not BallReturn.valid_motion(waiting):
			return false
		var side: Variant = waiting.get("side")
		if not (side is float or side is int) or (side != 0 and side != 1):
			return false
		var p: Variant = waiting.get("progress")
		if not (p is float or p is int) or not is_finite(float(p)) or p < 0.0 or p > 1.0:
			return false
	var has_delivery: bool = saved.get("waiting", {}).get("delivery", false)
	for record: Variant in saved["pending"] + saved["floor"]:
		if not record is Dictionary or not BowlingBall.WEIGHTS_LB.has(record.get("weight")):
			return false
		if not BallReturn.valid_motion(record) or (record.has("motion") and record.get("racked", false)):
			return false
	for record: Dictionary in saved["pending"]:
		if not record.get("delivery") is bool or not record.get("rear", false) is bool or (record["delivery"] and has_delivery):
			return false
		var offset: Variant = record.get("rail_offset", 0.0)
		if not (offset is int or offset is float) or not is_finite(float(offset)) or offset < 0.0 or offset > 1.5:
			return false
		has_delivery = has_delivery or record["delivery"]
	for record: Dictionary in saved["floor"]:
		if not record.get("at") is Array or record["at"].size() != 3:
			return false
		if not record.get("racked", false) is bool:
			return false
		if not record.get("delivery", false) is bool:
			return false
		if record.has("struck_sweep") and (not record.struck_sweep is bool or not record.get("delivery", false) or record.has("guide")):
			return false
		if record.get("delivery", false):
			if has_delivery or record.get("racked", false):
				return false
			has_delivery = true
		if record.has("guide"):
			var guide: Variant = record.guide
			if not guide is Dictionary or record.get("racked", false):
				return false
			var side: Variant = guide.get("side")
			if not (side is int or side is float) or (side != 0 and side != 1):
				return false
			var reached: Variant = guide.get("reached")
			if not (reached is int or reached is float) or reached < 0 or reached > PairReturn.TRACK_POINT + 1 or int(reached) != reached:
				return false
			if not guide.get("in_entrance", false) is bool or (guide.get("in_entrance", false) and reached >= PairReturn.DRUM_POINT):
				return false
			var outlet: Variant = guide.get("outlet")
			if not (outlet is int or outlet is float) or not is_finite(float(outlet)):
				return false
			var speed: Variant = guide.get("speed", 0.0)
			if not (speed is int or speed is float) or not is_finite(float(speed)) or speed < 0.0:
				return false
		for coord: Variant in record["at"]:
			if not (coord is float or coord is int) or not is_finite(float(coord)):
				return false
	return true
