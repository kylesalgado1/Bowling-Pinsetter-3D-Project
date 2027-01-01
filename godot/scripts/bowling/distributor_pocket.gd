extends RefCounted
## One pin station beside its belt lane (OSM 47-902735-000 p. 1-15). While the slot is empty
## the ejector flap stands up between the two cords and pushes the next pin off the belts. The
## pin falls onto the retaining bow. Its weight lowers the bow and, over the linkage, the flap,
## so that the pins behind it ride past. When the table asks for the pin the bow swings down and
## the pin falls into the pinholder. Jolt resolves every contact. The springs and the linkage act
## as torques on the two hinges and never touch the pin. Dimensions are estimates.
const Layout := preload("res://scripts/bowling/distributor_layout.gd")
const Metal := preload("res://scripts/bowling/sheet_metal.gd")
const Hardware := preload("res://scripts/bowling/belt_hardware.gd")
const DARK := Color("33373a")
const BOW := Color("63686a")
const AXIS_Y := 0.995 # axis of a pin at rest in the slot of an inner lane
const SKEW := deg_to_rad(7.0) # the head of a waiting pin lies nearer to its belts
const SLOPE := deg_to_rad(20.0) # of the two sides of each V arm
const ARMS: Array[Vector2] = [Vector2(0.057, 0.0496), Vector2(0.199, 0.0370)] # from the sole, pin radius
const HEAD_ARMS: Array[Vector2] = [Vector2(0.080, 0.0496), Vector2(0.250, 0.0296)] # of the outer slots
const HEAD_LEAD := Vector3(0.055, 0.029, 0.058) # ramp before the second one: length, fall, outer edge
const REACH := 0.052 # of the arms, past the middle of the slot
const ROD := Vector2(0.0705, 0.945) # hinge, outside the slot
const BELLY := 0.1143
const SUNK := 0.010 # the belly of a pin in the slot is at most this far above its place
const REST_S := 0.25
const EMPTY := deg_to_rad(-4.0)
const OPEN := deg_to_rad(85.0)
const SHUT := deg_to_rad(5.0)
const LATCH := deg_to_rad(1.0)
const HOLD_NM := 0.30
const OPEN_NM := 4.0
const PIN_NM := 1.1 # weight of a pin on the bow
const FLAP_LENGTH := 0.24
const FLAP_Y := 0.996
const FLAP_RISE := 0.055 # of the tip, and the tip's place from the sole of the pin in the slot
const FLAP_TIP := -0.26
const HEAD_FLAP_RISE := 0.052 # the same for the outer slots
const HEAD_FLAP_TIP := 0.06
const FLAP_RIB := Vector2(-0.017, 0.001) # raised edge beyond the middle of the lane, half its width
const HEAD_FLAP_RIB := Vector2(-0.015, 0.002)
const PRONG := Vector3(-0.038, 0.014, 0.7) # beyond the far cord, higher than the edge, part of the length
const HEAD_PRONG := Vector3(-0.038, 0.016, 0.5)
const HINGE := 0.0175 # half the width between the two rails
const LIFT_OFF := 0.02 # of the rise, how far the lower stop gives way while the spring lifts the flap
var leaves: Array[RigidBody3D] = [] # the retaining bow
var feeler: RigidBody3D # the ejector flap
var center: Vector3
var spot: int
var opening := false
var _latched := true # the bow is up against its stop and holds until the table asks
var _seated := false # a pin lies in the slot
var _still_s := 0.0 # how long it has lain still on the first arm only
var _bow: Hinge
var _flap: Hinge
var _hand: float
var _lift: float # flap angle while the slot is empty


## A spring-loaded hinge with end stops. The frame takes all other reactions.
class Hinge:
	var body: RigidBody3D
	var axis: int
	var inertia: float
	var damping: float
	var stop: float
	var goal := 0.0
	var other := 0.0
	var torque := 0.0

	func step(dt: float) -> void:
		if body.freeze:
			return
		var a := body.rotation[axis]
		var way := signf(goal - other)
		var moment := way * torque
		var over := 0.0
		if (a - goal) * way > 0.0:
			over = goal - a
		elif (other - a) * way > 0.0:
			over = other - a
		var drag := damping
		if over != 0.0:
			drag = 2.0 * sqrt(stop * inertia) + stop * dt
			moment += stop * over
		var push := Vector3.ZERO
		push[axis] = (moment - drag * body.angular_velocity[axis]) / (1.0 + dt * drag / inertia)
		body.apply_torque(push)


func _init(deck: PinDeck, position: int) -> void:
	spot = position
	_hand = Layout.SLOT_HAND[spot]
	var drop := Vector3.DOWN * Layout.drop(spot)
	var sole := deck.spots[spot].origin.z + Layout.SOLE
	var lane := Vector3(deck._center_x + Layout.lane_x(spot), 0.0, sole) + drop
	center = lane + Vector3(_hand * Layout.SLOT, AXIS_Y, -Pin.HEIGHT_M * 0.5)
	var bow := deck._part(StringName("distributor.retaining_bow.%02d" % spot)) as MeshInstance3D
	var flap := deck._part(StringName("distributor.ejector_flap.%02d" % spot)) as MeshInstance3D
	leaves.append(_hinged(deck, bow, "Bow%02d" % spot, lane + Vector3(_hand * (Layout.SLOT + ROD.x), ROD.y, 0.0),
		_bow_steel(), 2, 0.0025, 0.10))
	_bow = Hinge.new()
	_bow.body = leaves[0]
	_bow.axis = 2
	_bow.inertia = 0.0025
	_bow.damping = 0.05
	_bow.stop = 1200.0
	# Base first the flap ends under the belly as the sole meets the stop. Head first the
	# same point comes later along the lane.
	var travel := -1.0 if Layout.head_first(spot) else 1.0
	var tip := HEAD_FLAP_TIP if travel < 0.0 else FLAP_TIP
	feeler = _hinged(deck, flap, "Ejector%02d" % spot, lane + Vector3(0.0, FLAP_Y, tip - travel * FLAP_LENGTH),
		_flap_steel(travel), 0, 0.0004, 0.05)
	_flap = Hinge.new()
	_flap.body = feeler
	_flap.axis = 0
	_flap.inertia = 0.0004
	_flap.damping = 0.004
	_flap.stop = 800.0
	_lift = -travel * asin((HEAD_FLAP_RISE if travel < 0.0 else FLAP_RISE) / FLAP_LENGTH)
	reset()


## Where a pin lies that has come to rest in the slot, measured on pins that had settled there.
## Base first the sole leans on the stop, head first the crown does.
func rest_pose() -> Transform3D:
	var head := Layout.head_first(spot)
	var turn := deg_to_rad(8.9 if head else 9.6)
	var tilt := deg_to_rad(-3.0 if head else 2.3)
	var axis := Vector3(-_hand * sin(turn) * cos(tilt), sin(tilt), -cos(turn) * cos(tilt))
	var belly := center + (Vector3(-_hand * 0.0013, -0.0002, 0.0646) if head else Vector3(-_hand * 0.0029, 0.0002, 0.0750))
	var side := axis.cross(Vector3.UP).normalized()
	return Transform3D(Basis(side, axis, side.cross(axis)), belly - axis * BELLY)


## Where a stuck object lies that keeps the bow down. A pin hangs with its sole on top of the stop,
## in an outer slot with its crown there. A loose part lies across the bow. These places are
## gameplay assumptions.
func jam_pose(kind: String) -> Transform3D:
	var sole := center + Vector3(0.0, -AXIS_Y, Pin.HEIGHT_M * 0.5)
	if kind != "pin":
		return Transform3D(Basis(Vector3.UP, -0.5), sole + Vector3(0.0, 0.966, -0.057))
	var head := Layout.head_first(spot)
	var axis := Vector3.FORWARD.rotated(Vector3.RIGHT, deg_to_rad(35.6 if head else -41.7))
	sole += Vector3(-0.007 * _hand, 0.939, -0.096) if head else Vector3(0.008 * _hand, 1.1832, 0.0244)
	var side := axis.cross(Vector3.UP).normalized()
	return Transform3D(Basis(-axis, side.cross(axis), -side), sole + axis * Pin.HEIGHT_M * 0.5)


func supported(pin: Pin) -> bool:
	return pin.contact_monitor and leaves[0] in pin.get_colliding_bodies()


## The bow is back up, with or without a pin.
func shut() -> bool:
	return not opening and _angle() < SHUT


func empty() -> bool:
	return not opening and _angle() < EMPTY * 0.5


func _angle() -> float:
	return leaves[0].rotation.z * _hand


## The pin has left the belts for good once it bears on both arms. With only one arm loaded its
## other end still hangs on the cords. The neck can also carry the pin alone while the head is
## caught below the rail, and then the belly already lies down in the slot. A pin that stays there
## with its head on a cord holds the bow down too. The next one that rides past pushes the head in.
func _off_the_belts(delta: float) -> bool:
	var state := PhysicsServer3D.body_get_direct_state(leaves[0].get_rid())
	var sole := leaves[0].global_position.z
	var loaded := 0
	var still := false
	for i: int in state.get_contact_count():
		var at := state.get_contact_local_position(i)
		if absf((at - state.get_contact_collider_position(i)).dot(state.get_contact_local_normal(i))) > 0.0015:
			continue
		var arm := 1 if sole - at.z < (_arms()[0].x + _arms()[1].x) * 0.5 else 2
		loaded |= arm
		var pin := state.get_contact_collider_object(i) as Pin
		if pin != null and pin.to_global(Vector3.UP * BELLY).y < center.y + SUNK:
			if arm == 2:
				return true
			still = still or pin.linear_velocity.length() < 0.1
	_still_s = _still_s + delta if still else 0.0
	return loaded == 3 or _still_s > REST_S


func reset() -> void:
	opening = false
	_latched = true
	_seated = false
	_still_s = 0.0
	feeler.freeze = false
	leaves[0].rotation = Vector3.ZERO
	leaves[0].angular_velocity = Vector3.ZERO
	feeler.rotation = Vector3.ZERO
	feeler.angular_velocity = Vector3.ZERO


## While something is stuck in the slot (jammed) it bears on the bow like a pin.
func step(delta: float, jammed: bool) -> void:
	_latched = not opening and (_latched or _angle() < LATCH)
	if jammed and not opening:
		_bow.goal = 0.0
		_bow.other = EMPTY * _hand
		_bow.torque = PIN_NM
	elif opening:
		_bow.goal = OPEN * _hand
		_bow.other = EMPTY * _hand
		_bow.torque = OPEN_NM
	else:
		_bow.goal = EMPTY * _hand
		_bow.other = (0.0 if _latched else OPEN) * _hand
		_bow.torque = HOLD_NM
	_bow.step(delta)
	if empty():
		_seated = false
	elif not _seated:
		_seated = opening or jammed or _off_the_belts(delta)
	if not _seated:
		_flap.goal = _lift
		# The flap leaves its lower stop here. The stop must not take a part of the spring, or the
		# light touch of a pin in the slot behind is enough to hold the flap down.
		_flap.other = -_lift * LIFT_OFF
		_flap.torque = 0.10
		# The link is over centre, so a pin cannot press the raised flap down.
		if not feeler.freeze and absf(feeler.rotation.x - _lift) < 0.03:
			feeler.rotation.x = _lift
			feeler.freeze = true
	else:
		feeler.freeze = false
		_flap.goal = 0.0
		_flap.other = _lift
		_flap.torque = 0.5
	_flap.step(delta)


static func _hinged(deck: PinDeck, source: MeshInstance3D, label: String, at: Vector3, steel: Metal, axis: int, inertia: float, friction: float) -> RigidBody3D:
	var body := RigidBody3D.new()
	body.name = label
	body.mass = 0.2
	body.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	body.center_of_mass = Vector3.ZERO
	body.inertia = Vector3(0.01, 0.01, 0.01)
	body.inertia[axis] = inertia
	body.axis_lock_linear_x = true
	body.axis_lock_linear_y = true
	body.axis_lock_linear_z = true
	body.axis_lock_angular_x = axis != 0
	body.axis_lock_angular_y = true
	body.axis_lock_angular_z = axis != 2
	body.freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
	body.contact_monitor = axis == 2
	# Jolt also lists the parts of a neighbouring pin that come within 20 mm. Leave room for both.
	body.max_contacts_reported = 32 if axis == 2 else 0
	body.gravity_scale = 0.0
	body.can_sleep = false
	body.collision_layer = PhysicsLayers.PIN_CONTACT
	body.collision_mask = PhysicsLayers.PINS | PhysicsLayers.HELD_PIN | PhysicsLayers.LOOSE
	body.set_meta(ComponentRegistry.META_COMPONENT, ComponentRegistry.component_of(source))
	var finish := PhysicsMaterial.new()
	finish.friction = friction
	finish.bounce = 0.5
	finish.absorbent = true
	body.physics_material_override = finish
	deck.add_child(body)
	body.global_position = at
	steel.mount(body)
	var skin := MeshInstance3D.new()
	skin.name = "Steel"
	skin.mesh = steel.finish()
	body.add_child(skin)
	# The imported part stays registered. Its steel is now on the body that carries the load.
	source.visible = false
	source.set_meta(&"moving_skin", skin)
	for old: CollisionObject3D in source.find_children("*", "CollisionObject3D", true, false):
		old.collision_layer = 0
		old.collision_mask = 0
	return body


func _arms() -> Array[Vector2]:
	return HEAD_ARMS if Layout.head_first(spot) else ARMS


## Two V arms on a rod outside the slot. The origin is on the rod, at the sole of the pin.
func _bow_steel() -> Metal:
	var steel := Metal.new()
	for arm: Vector2 in _arms():
		var low := Vector2((BELLY - arm.x) * tan(SKEW) - ROD.x, AXIS_Y - arm.y / cos(SLOPE) - ROD.y)
		var tip := -REACH - ROD.x
		var ends: Array[Vector2] = [
			Vector2(tip, low.y + (low.x - tip) * tan(SLOPE)), low, Vector2(0.0, low.y - low.x * tan(SLOPE))]
		for i: int in 2:
			var top := PackedVector3Array()
			for p: Vector2 in [ends[i], ends[i + 1]]:
				top.append(Vector3(_hand * p.x, p.y, -arm.x + (0.007 if p == ends[i] else -0.007)))
				top.append(Vector3(_hand * p.x, p.y, -arm.x + (-0.007 if p == ends[i] else 0.007)))
			steel.plate(top, 0.006, BOW)
			if arm == HEAD_ARMS[1]:
				_ramp(steel, ends[i], ends[i + 1], -arm.x + 0.007)
		steel.box(Vector3(0.0, ends[2].y * 0.5, -arm.x), Vector3(0.008, ends[2].y, 0.014), BOW)
	var length := 0.206 if spot in [2, 6] else (0.258 if Layout.head_first(spot) else 0.240)
	steel.rod(Vector3(0.0, 0.0, -0.012), Vector3(0.0, 0.0, -length), 0.005, Hardware.BEARING)
	return steel


## Head first the crown comes over the second arm. A ramp before it lifts a low crown on to the
## arm, which then holds the pin by the neck, so that it cannot tip over its head.
func _ramp(steel: Metal, a: Vector2, b: Vector2, near: float) -> void:
	var outer := HEAD_LEAD.z - ROD.x
	if b.x > outer:
		b = a.lerp(b, (outer - a.x) / (b.x - a.x))
	steel.plate(PackedVector3Array([Vector3(_hand * a.x, a.y - HEAD_LEAD.y, near + HEAD_LEAD.x), Vector3(_hand * a.x, a.y, near),
		Vector3(_hand * b.x, b.y, near), Vector3(_hand * b.x, b.y - HEAD_LEAD.y, near + HEAD_LEAD.x)]), 0.006, BOW)


## A narrow folded strip on a rod between the two rails. Its raised edge carries the belly over
## the cord next to the slot. A head can come lying on top of the far cord. A prong beyond that
## cord then moves it back between the two before the edge lifts it.
func _flap_steel(travel: float) -> Metal:
	var steel := Metal.new()
	var rib := HEAD_FLAP_RIB if travel < 0.0 else FLAP_RIB
	var prong := HEAD_PRONG if travel < 0.0 else PRONG
	var x := _hand * rib.x
	var length := travel * FLAP_LENGTH
	steel.plate(PackedVector3Array([Vector3(x - rib.y, 0.0, 0.0), Vector3(x + rib.y, 0.0, 0.0),
		Vector3(x + rib.y, 0.0, length), Vector3(x - rib.y, 0.0, length)]), 0.006, DARK)
	steel.plate(PackedVector3Array([Vector3(-0.015, -0.0055, 0.0), Vector3(0.015, -0.0055, 0.0),
		Vector3(0.015, -0.0055, length * 0.96), Vector3(-0.015, -0.0055, length * 0.96)]), 0.002, DARK, false)
	var far := _hand * prong.x
	steel.plate(PackedVector3Array([Vector3(far - 0.002, prong.y, 0.0), Vector3(far + 0.002, prong.y, 0.0),
		Vector3(far + 0.002, prong.y, length * prong.z), Vector3(far - 0.002, prong.y, length * prong.z)]), 0.006, DARK)
	steel.box(Vector3(far, (prong.y - 0.006) * 0.5, travel * 0.012), Vector3(0.004, prong.y, 0.024), DARK)
	steel.rod(Vector3(_hand * HINGE, 0.0, 0.0), Vector3(far - _hand * 0.002, 0.0, 0.0), 0.003, Hardware.BEARING)
	return steel
