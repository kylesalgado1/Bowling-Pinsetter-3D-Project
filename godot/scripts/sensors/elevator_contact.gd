extends RefCounted
## A pin between the shovel and housing can stop the common chain. A
## released contact removes the load, not a latched controller display.
## No timers or fault selection here. The EC watchdog owns both.
const LIFT := &"elevator.assembly"
const BRACKET := &"elevator.top_bracket"
const GUIDES := preload("res://scripts/bowling/elevator_guides.gd").ID
const HALF := Pin.HEIGHT_M * 0.5
const HORIZONTAL := Vector3.BACK
const MASK := PhysicsLayers.PINS | PhysicsLayers.HELD_PIN | PhysicsLayers.PIN_CONTACT
## The upper throat can produce over 40 points on the three convex pin
## sections. Keep the opposing bracket in the sample while pinched.
const PINCH_CONTACTS := 48
const MIN_PROJECTION := 0.1
## Where loose pins wedged for good on all four lanes, as an exercise shows
## them. Underneath, a pin lies on the lower shaft and a returning shovel
## comes down on it. At the top, a rising shovel presses it to the bracket.
## Head to one side and hanging down, in radians. Metres from the shaft or
## from the lower front edge of the bracket.
const UNDER := Vector3(0.0, 0.039, -0.0398)
const UNDER_TILT := 0.157
const ABOVE := Vector3(0.0, -0.070, 0.0285)
const ABOVE_TILT := 0.150
const ABOVE_YAW := 0.086
const TAGS: Array[StringName] = [ComponentRegistry.META_COMPONENT, StuckObject.META_GRAB_COMPONENT,
	StuckObject.META_GRAB_INTERACTION, StuckObject.META_KIND]

var _deck: PinDeck
var _id := &""
var _pin: Pin
var _taking := false
var _released := false
var _pusher: Pin
var _obstacle: RigidBody3D
var _limit: Transform3D
var _pocket: AABB
var _arrival: Pin
var _grip: Vector3
var _in_throat := false
# Effective play before an opposed load takes up both strands of the
# drive. Measure the remaining clearance in metres of chain movement.
const TAKE_UP := 0.0025
var _compression: Dictionary[Pin, float] = {}
var _contact_limit := 0
## A body can escape under its own momentum while the stop stays on
## the display. Retain this observation only until another stop or reset.
var released_after_stop := false


func setup(deck: PinDeck) -> void:
	_deck = deck
	var lane := LaneController.find(deck.get_tree())
	if lane != null and not lane.machine_fault_raised.is_connected(_on_fault):
		lane.machine_fault_raised.connect(_on_fault)


func _on_fault(number: int, _code: String) -> void:
	if number == _deck._number:
		released_after_stop = false


func jam_pin(id: StringName) -> Pin:
	return _pin if id == _id else null


## Loaded flights can also meet a held pin, a ball or loose debris.
func blocking_body() -> RigidBody3D:
	return _obstacle if is_instance_valid(_obstacle) else _pin


func forget() -> void:
	_compression.clear()
	released_after_stop = false
	if is_instance_valid(_pin):
		if _in_throat and _pin.max_contacts_reported == PINCH_CONTACTS:
			_pin.max_contacts_reported = _contact_limit
		for tag: StringName in TAGS:
			_pin.remove_meta(tag)
	_pin = null
	_pusher = null
	_obstacle = null
	_arrival = null
	_in_throat = false
	_id = &""


func restore() -> void:
	if _deck._controller == null or _deck._controller.sim == null:
		return
	var machine := _deck._controller.machine(_deck._number)
	for id: StringName in [LIFT, BRACKET]:
		if machine.store.get_field(id, ComponentStore.FIELD_OBSTRUCTION) == "pin":
			observe(id, "pin")


## An F6 pickup failure holds the actual incoming pin. A training
## scenario or a restored incident takes a spare from this same lane.
func pickup(pin: Pin) -> void:
	_arrival = pin
	_deck._controller.opportunity(_deck._number, &"elevator")
	_arrival = null


func observe(id: StringName, value: String) -> void:
	if id != LIFT and id != BRACKET:
		return
	if value != "pin":
		if id == _id:
			_detach()
		return
	if not _id.is_empty():
		if _id != id:
			_report(id, false)
		return
	var spare := _arrival if _arrival != null else _deck.spare_pin()
	if spare == null:
		# A staged failure cannot take a pin out of the player's hands
		# or another transport. Withdraw the load when no body exists.
		_report(id, false)
		return
	_deck._on_path.erase(spare)
	if spare != _arrival:
		_deck._lift.stand_at(_stall_at(id))
	if spare == _arrival:
		# A live obstruction keeps the measured pickup pose and momentum.
		spare.detach(Pin.State.ELEVATOR)
		_grip = spare.to_global(spare.center_of_mass)
		_mark(spare, id)
		return
	var pose := _fitted_pose(spare, id)
	spare.spot = 0
	spare.release_at(pose, Pin.State.ELEVATOR)
	_grip = pose * spare.center_of_mass
	_mark(spare, id)


## The point of the chain where a shovel stalled on those wedged pins:
## 9 mm past the lifting run, or 106 mm above the lower bend.
func _stall_at(id: StringName) -> float:
	var lift := _deck._lift
	var bend := PI * lift._radius
	return lift._length * 0.5 - bend + 0.0092 if id == BRACKET else lift._length - bend - 0.1057


## A loaded game puts the chain back after the pins. Fit the pin to the
## shovels where they stand now.
func refit() -> void:
	if not is_instance_valid(_pin) or _pusher != null or _in_throat:
		return
	var pose := _fitted_pose(_pin, _id)
	_pin.release_at(pose, Pin.State.ELEVATOR)
	_grip = pose * _pin.center_of_mass


## Find clearance between the actual flights at the current chain phase.
## Only the initial exercise pose is selected. Gravity, the shovels and
## the housing determine the pin's final tilt and reaction to impacts.
func _fitted_pose(pin: Pin, id: StringName) -> Transform3D:
	var top := id == BRACKET
	var lift := _deck._lift
	var tangent := lift.pin_center(0.0)
	var bracket := ComponentRegistry.world_aabb(ComponentRegistry.mounted_id(BRACKET, _deck._number))
	var shovel := lift.flight_at(_stall_at(id))
	if shovel != null:
		var lying := Basis(Vector3.UP, ABOVE_YAW if top else 0.0) * Basis(HORIZONTAL, PI * 0.5 + (ABOVE_TILT if top else UNDER_TILT))
		var middle := Vector3(tangent.x, lift._lower_centre.y, -lift._lower_centre.x) + UNDER
		if top:
			middle = Vector3(tangent.x, bracket.position.y, bracket.position.z) + ABOVE
		var wedged := Transform3D(lying, middle - lying.y * HALF)
		if pin.contacts_at(wedged, PhysicsLayers.PINS).is_empty():
			if top:
				shovel.lean_on(deg_to_rad(3.0), Vector3(0.0, -0.0040, -0.0015))
			else:
				shovel.lean_on(deg_to_rad(152.0), Vector3(0.0, 0.0053, -0.0025))
			return wedged
	var at := Vector3(tangent.x, tangent.y + 0.146, tangent.z - 0.097)
	if top:
		at = Vector3(tangent.x, bracket.position.y - 0.062, bracket.position.z - 0.003)
	elif lift.empty_tray({}) != 0:
		# With a tray at pickup, start 15 mm in front of its axle.
		# Behind the hub the pin can tumble through the gap between
		# the two flights. Otherwise seat it in the lower bend.
		at.z = -lift.path_point(0.0).x + 0.015
	var axis := Basis(HORIZONTAL, PI * 0.5)
	var start := Transform3D(axis, at - axis.y * HALF)
	# Search in 8 mm increments on both sides of the pinch point.
	for step: int in range(0, 17):
		for sign_y: int in [-1, 1]:
			if sign_y == 1 and step == 0:
				continue
			for dz: float in [0.0, -0.016, 0.016, -0.032, 0.032, -0.048, 0.048, -0.064, 0.064]:
				var pose := start.translated(Vector3(0, 0.008 * step * sign_y, dz))
				if pin.contacts_at(pose, PhysicsLayers.WORLD | MASK).is_empty():
					return pose if top else _seat_on_flight(pin, pose)
	return start


## A pin picked up between moving flights starts in contact. Dropping it
## from the first free pose gives it spare speed to bounce out of a jam.
## Resolve down to 2 mm using the same convex body as the conveyor.
func _seat_on_flight(pin: Pin, pose: Transform3D) -> Transform3D:
	for step: int in range(1, 81):
		var lower := pose.translated(Vector3.DOWN * (0.002 * step))
		if not pin.contacts_at(lower, PhysicsLayers.WORLD | MASK).is_empty():
			return lower.translated(Vector3.UP * 0.002)
	return pose


func _mark(pin: Pin, id: StringName) -> void:
	_pin = pin
	_id = id
	var mounted := ComponentRegistry.mounted_id(id, _deck._number)
	pin.set_meta(ComponentRegistry.META_COMPONENT, String(mounted))
	pin.set_meta(StuckObject.META_GRAB_COMPONENT, String(mounted))
	pin.set_meta(StuckObject.META_GRAB_INTERACTION, "clear_obstruction")
	pin.set_meta(StuckObject.META_KIND, "pin")
	var trays := ComponentRegistry.world_aabb(ComponentRegistry.mounted_id(&"elevator.shovel", _deck._number))
	_pocket = trays.grow(0.055)
	if id == BRACKET:
		_pocket = _pocket.intersection(ComponentRegistry.world_aabb(mounted).grow(0.145))
	else:
		# Only the lower bend and its first flight support a bottom
		# obstruction. A pin leaving it is no longer under pressure.
		_pocket.end = Vector3(_pocket.end.x, _deck._lift.pin_center(0.0).y + _deck._lift._pitch, _pocket.end.z)


## The probe is the next swept load pose, at most 10 mm past the last
## legal position. Keep testing this same contact while the chain is
## stopped, including while waiting for a retry after a shutdown.
func resist(load_pin: Pin, next: Transform3D, other: RigidBody3D) -> void:
	if not _id.is_empty() or other == null:
		return
	var blocker := other as Pin
	if blocker != null and not blocker.is_free() and blocker.state != Pin.State.HELD:
		# A managed queue waiting for the distributor is not an EC jam.
		return
	_pusher = load_pin
	_limit = next
	_obstacle = other
	_id = LIFT
	if blocker != null and blocker.is_free():
		# Preserve the owning deck even when a neighbour's pin crossed
		# the divider. A held body always remains in its player's hand.
		blocker.state = Pin.State.ELEVATOR
		_mark(blocker, LIFT)
	_report(_id, true)


## A pin can ride a shovel while rubbing a post or resting on the sill.
## The two reactions must oppose each other along the shovel's travel.
## Measure a full link of travel so a sprocket tooth's lateral motion
## between rollers cannot turn a rub against a post into a hard stop.
func _pinch(pin: Pin) -> StringName:
	var state := PhysicsServer3D.body_get_direct_state(pin.get_rid())
	if state == null:
		return &""
	var flights := PackedVector3Array()
	var frame := PackedVector3Array()
	var bracket := PackedVector3Array()
	var last := &""
	var travel := Vector3.ZERO
	for i: int in state.get_contact_count():
		# Jolt also reports predictive contacts, especially when a
		# stopped chain restarts. A gap is not pressure against steel.
		if pin._riding:
			var gap := state.get_contact_local_position(i) - state.get_contact_collider_position(i)
			if gap.dot(state.get_contact_local_normal(i)) > 0.001:
				continue
		var body := state.get_contact_collider_object(i) as Node3D
		var id := ComponentRegistry.component_of(body)
		if maxi(ComponentRegistry.instance_lane(id), 1) != _deck._number:
			continue
		var base := ComponentRegistry.base_id(id)
		if String(base).begins_with("elevator.shovel."):
			if base != last:
				last = base
				var lift := _deck._lift
				var s := lift.shovel_s(String(base).get_slice(".", 2).to_int())
				var half_link := lift._link_pitch * 0.5
				travel = (lift.pin_center(s + half_link) - lift.pin_center(s - half_link)).normalized()
			if state.get_contact_local_normal(i).dot(travel) > MIN_PROJECTION and not flights.has(travel):
				flights.append(travel)
		elif base == BRACKET:
			bracket.append(state.get_contact_local_normal(i))
		elif base == GUIDES:
			# The taper pushes mostly sideways (normal.y about -0.17).
			# Only the underside can oppose a rising shovel.
			var normal := state.get_contact_local_normal(i)
			if normal.y < -0.5:
				frame.append(normal)
		elif base == LIFT or base == &"elevator.rear_guard":
			frame.append(state.get_contact_local_normal(i))
	# Sleeping bodies retain the old contact points when the chain restarts.
	# Let Jolt refresh the contact before deciding if the pin resists travel.
	if pin.sleeping and pin.is_free() and not flights.is_empty() and _deck._lift.chain_speed > 0.0:
		pin.sleeping = false
		return &""
	# An oblique pin can touch the edge of a post and continue moving
	# on the tray. A pair of opposing normals is only a stall when the
	# actual body fails to keep pace with the chain. This test excludes
	# loaded rubbing surfaces, without suppressing a trapped loose pin.
	if pin._riding and flights.size() == 1 and _deck._lift.chain_speed > 0.0:
		if pin.linear_velocity.dot(flights[0]) > _deck._lift.chain_speed * 0.5:
			return &""
	if _opposed(flights, bracket):
		return BRACKET
	return LIFT if _opposed(flights, frame) else &""


static func _opposed(flights: PackedVector3Array, surfaces: PackedVector3Array) -> bool:
	for surface: Vector3 in surfaces:
		for travel: Vector3 in flights:
			if surface.dot(travel) < -MIN_PROJECTION:
				return true
	return false


## A pin that fell in by itself counts only once a shovel bears on it so
## hard that the drive slips. Until then it may still roll clear.
func _stalls(pin: Pin) -> bool:
	var shovel := _deck._lift.held_flight
	if shovel == null or not pin.is_free():
		return false
	var state := PhysicsServer3D.body_get_direct_state(pin.get_rid())
	for i: int in state.get_contact_count():
		if state.get_contact_collider_object(i) == shovel:
			return true
	return false


func _sample_flights() -> void:
	for pin: Pin in _deck.pins:
		var watched := pin._riding or (pin.shark_return and pin.is_free()) or _stalls(pin)
		if pin.freeze or not watched or pin.get_contact_count() < 2:
			_compression.erase(pin)
			continue
		var housing := _pinch(pin)
		if housing.is_empty() or not _deck._lift.is_turning():
			_compression.erase(pin)
			continue
		if pin._riding:
			# A momentary impact against the post can roll the pin back.
			# Only a load which takes up the drivetrain clearance can stall it.
			var speed := _deck._lift.chain_speed
			var closing := clampf(speed - pin.linear_velocity.y, 0.0, speed)
			_compression[pin] = _compression.get(pin, 0.0) + closing * _deck.get_physics_process_delta_time()
			if _compression[pin] < TAKE_UP:
				continue
			_compression.erase(pin)
		# A pin driven against stationary steel belongs to the jam until
		# it escapes. Its former tray must not claim it at the top cam.
		if pin._riding:
			_deck._on_path.erase(pin)
			pin.fall_from_shovel()
			pin.shark_return = true
		pin.state = Pin.State.ELEVATOR
		_in_throat = true
		_contact_limit = pin.max_contacts_reported
		pin.max_contacts_reported = maxi(_contact_limit, PINCH_CONTACTS)
		_mark(pin, housing)
		_report(_id, true)
		return


func step() -> void:
	if _id.is_empty():
		_sample_flights()
		return
	if _pusher != null:
		if _deck._on_path.has(_pusher) and is_instance_valid(_obstacle):
			for hit: Dictionary in _pusher.contacts_at(_limit, PinDeck.FEED_MASK, 0.001):
				if hit.collider == _obstacle:
					# Once released, the obstruction can move only from contact
					# with the actual rising body or another load.
					if _obstacle.freeze:
						return
	elif _in_throat:
		if _pin.state == Pin.State.ELEVATOR and _pin.contact_monitor and not _pinch(_pin).is_empty():
			return
	elif _pocket.has_point(_pin.global_transform * (Vector3.UP * HALF)):
		if _id != BRACKET or _bracket_contact():
			return
	_released = true
	_report(_id, false)
	_released = false


## Local compliance of a pin squeezed by the upper flight against the
## bracket. Effective stiffness, damping and travel are estimates. An
## impact can break the grip. There is no restoring torque on the pin.
func _bracket_contact() -> bool:
	var compression := _grip - _pin.global_transform * _pin.center_of_mass
	if compression.length_squared() > 0.06 * 0.06:
		return false
	if not _pin.sleeping:
		var physics := _deck._lift.physics
		if physics != null:
			_pin.apply_central_force(physics.reaction(compression, _pin.linear_velocity))
		else:
			var reaction := compression * 3100.0 - _pin.linear_velocity * 100.0
			_pin.apply_central_force(reaction.limit_length(58.0))
	return true


func _report(id: StringName, blocked: bool) -> void:
	_deck._controller.machine_input(_deck._number, &"motion_blocked",
		{"component_id": id, "blocker_id": &"", "elevator_resisted": blocked})


func _detach() -> void:
	var pin := _pin
	forget()
	if _released and _deck._controller.is_case_open(_deck._number):
		released_after_stop = _deck._controller.case_code(_deck._number) == "EJ"
	if not is_instance_valid(pin):
		return
	if _taking:
		pin.grasp()
		pin.shark_return = true
	else:
		# A service clear removes the obstruction tag, never the body.
		pin.spot = 0
		pin.detach(Pin.State.PIT)
		pin.shark_return = true
		pin.collision_mask = Pin.SERVICE_MASK


func take_pin(pin: Pin, tool: StringName, hand: HandGrab) -> InteractionResult:
	_taking = true
	var result := _deck._controller.interact(ComponentRegistry.mounted_id(_id, _deck._number), &"clear_obstruction", tool, 0, true)
	_taking = false
	if result.allowed:
		hand.take_elevator_pin(pin, _deck._lift)
	return result
