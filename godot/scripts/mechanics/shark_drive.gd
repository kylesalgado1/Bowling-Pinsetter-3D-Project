class_name SharkDrive
extends Node
## Pin impact swings the count rod. Each accepted strike advances the
## five-pin solenoid sequence. Two successive pins can take the same side.
## The controller owns the EL watchdog and all pin obstructions.

const Actuator := preload("res://scripts/mechanics/shark_actuator.gd")
const SWITCH := &"shark.pin_count_switch"
const FIN_FREQUENCY := 54.0 # radians per second
const SHARK: StringName = &"shark.assembly"
const LINKAGE: StringName = &"shark.solenoid_linkage"
const PIN_GUIDE: StringName = &"shark.pin_guide"
const GRAB_SURFACES := [PIN_GUIDE, LINKAGE, SHARK, SWITCH]
const FALLBACK_STROKE_M: float = 0.012
const FALLBACK_FLIP_DEG: float = 24.0
## Estimated clearance around the guide and residual play under load.
const JAM_SIDE_PLAY_M := 0.014
const LOADED_PLAY_M := 0.003
## A sharp upward or sideways blow can pull a pin out of the constriction.
## Ignore a straight drop as the other pin is removed (gameplay_assumption).
const BREAKAWAY_SPEED_M_S := 1.6

var _owner_id: StringName = &""
var _slots: Dictionary[Pin, int] = {}
var _taking: Pin
var _guides: Dictionary[Pin, Generic6DOFJoint3D] = {}
## A live pair can touch just outside the blade's current bounding box.
var _pinch_contact := AABB()

var pins_passed: int = 0
var flips: int = 0

var _view: PinsetterView = null
var _deck: PinDeck = null
var _fin: Node3D = null
var _fin_rest: Basis = Basis.IDENTITY
var _linkage: Node3D = null
var _linkage_rest: Transform3D = Transform3D.IDENTITY
var _axis: Vector3 = Vector3(-1.0, 0.0, 0.0)
var _stroke_m: float = FALLBACK_STROKE_M
var _flip_deg: float = FALLBACK_FLIP_DEG
var _hold_travel_m: float = 0.0
var _rod: Actuator
var _angle := 0.0
var _blade: RigidBody3D
var _hinge: HingeJoint3D
var _target := 0.0
var _right := false


func setup(view: PinsetterView) -> void:
	_view = view
	_fin = ComponentRegistry.pivot_node(view.part_id(SHARK))
	if _fin != null:
		_fin_rest = view.driver.rest_transform(_fin).basis
	var housing := view._rig_node(SWITCH) as MeshInstance3D
	if housing != null:
		_rod = Actuator.new()
		_rod.mount(housing, view.part_id(SWITCH))
	var guide := view._rig_node(PIN_GUIDE)
	_linkage = view._rig_node(LINKAGE)
	if _linkage != null:
		_linkage_rest = _linkage.transform
	var pivot: Dictionary = ComponentRegistry.pivot_of(LINKAGE)
	var axis: Array = pivot.get("axis_vector", [-1.0, 0.0, 0.0])
	# Blender (x, y, z) arrives in Godot as (x, z, -y) (ASSET_CONTRACT section 2).
	_axis = Vector3(float(axis[0]), float(axis[2]), -float(axis[1])).normalized()
	# The travel is along the world axis, written in the linkage's parent frame.
	var parent: Node3D = _linkage.get_parent() as Node3D if _linkage != null else null
	if parent != null:
		_axis = (parent.global_basis.inverse() * _axis).normalized()
	var keyed: Dictionary = pivot.get("keyed_from", {})
	_stroke_m = float(keyed.get("stroke_m", FALLBACK_STROKE_M))
	_flip_deg = float(keyed.get("flip_deg", FALLBACK_FLIP_DEG))
	_hold_travel_m = float((pivot.get("held_by_pins", {}) as Dictionary).get("hold_travel_m", 0.0))
	if guide != null and _fin != null:
		_mount_blade(guide)
	view.driver.pose_applied.connect(_apply_linkage)


## The imported blade is carried by a keyable pivot. Keep its mesh as
## the visual readout, and put its collision on a pin-loaded hinge.
func _mount_blade(guide: Node3D) -> void:
	_blade = RigidBody3D.new()
	_blade.name = "GuideBlade"
	_blade.set_meta(ComponentRegistry.META_COMPONENT, _view.part_id(PIN_GUIDE))
	_blade.collision_layer = PhysicsLayers.SHARK_FIN | PhysicsLayers.WORLD
	_blade.collision_mask = PhysicsLayers.PINS | PhysicsLayers.HELD_PIN | PhysicsLayers.LOOSE
	var steel := PhysicsMaterial.new()
	steel.absorbent = true
	steel.bounce = 0.45
	steel.friction = 0.05
	_blade.physics_material_override = steel
	_blade.mass = 0.65
	_blade.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	_blade.center_of_mass = Vector3.ZERO
	_blade.inertia = Vector3(0.011, 0.012, 0.002)
	_blade.gravity_scale = 0.0
	_blade.angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	_blade.angular_damp = 0.0
	_blade.can_sleep = false
	add_child(_blade)
	_blade.global_position = _fin.global_position
	for body: Node in guide.get_children():
		if not body is RigidBody3D:
			continue
		body.collision_layer = 0
		body.collision_mask = 0
		for part: Node in body.get_children():
			if not part is CollisionShape3D:
				continue
			var shape := CollisionShape3D.new()
			shape.shape = part.shape
			_blade.add_child(shape)
			shape.global_transform = part.global_transform
	_hinge = HingeJoint3D.new()
	add_child(_hinge)
	_hinge.global_transform = Transform3D(Basis(Vector3.RIGHT, PI * 0.5), _fin.global_position)
	_hinge.set_param(HingeJoint3D.PARAM_LIMIT_LOWER, 0)
	_hinge.set_param(HingeJoint3D.PARAM_LIMIT_UPPER, deg_to_rad(_flip_deg))
	_hinge.set_flag(HingeJoint3D.FLAG_USE_LIMIT, true)
	_hinge.node_a = _hinge.get_path_to(_blade)


func reset() -> void:
	# Replay rebuilds the lane's input log before resetting its view.
	pins_passed = 0
	var lane := LaneController.find(get_tree())
	if lane != null:
		pins_passed = lane.machine(_view.number).counted_pins
	flips = pins_passed
	_target = _command(lane, true)
	_angle = _target
	if _blade != null:
		_blade.global_basis = Basis(Vector3.UP, _angle)
		_blade.angular_velocity = Vector3.ZERO
	if _rod != null:
		_rod.reset()
	_pose_fin()
	sync_from_core()


func sync_from_core() -> void:
	_show_jam()
	_sync_rod_load()
	_apply_linkage()


func on_component_state(id: StringName, field: StringName, _value: Variant) -> void:
	if (id == PIN_GUIDE or id == LINKAGE) and field == ComponentStore.FIELD_OBSTRUCTION:
		_show_jam()
		_sync_rod_load()
		_apply_linkage()
	elif id == SWITCH and field == ComponentStore.FIELD_MECHANICAL:
		_sync_rod_load()


func _sync_rod_load() -> void:
	if _rod != null:
		_rod.binding = _view.physical(SWITCH, ComponentStore.FIELD_MECHANICAL) == "binding"
		_rod.held_up = linkage_held() or _rod.binding


## Only physical pin obstructions hold the linkage.
func linkage_held() -> bool:
	return not _jam_owner().is_empty()


## The fin's swing from rest now (degrees).
func fin_angle_deg() -> float:
	if _fin == null:
		return 0.0
	return rad_to_deg((_fin_rest.inverse() * _fin.basis).get_rotation_quaternion().get_angle())


## The linkage's travel from rest now (metres, along its axis).
func linkage_travel_m() -> float:
	if _linkage == null:
		return 0.0
	return (_linkage.transform.origin - _linkage_rest.origin).dot(_axis)


func rod_angle_deg() -> float:
	return rad_to_deg(_rod.lift()) if _rod != null else 0.0


## The CPU picks a side as a pin strikes the rod, and the guide keeps it while a pin is passing
## (loads_early: every sample can move it). An open coil circuit leaves the guide on its spring;
## the CPU's command waits for the repair.
func _command(lane: LaneController, struck := false, clear := false) -> float:
	if lane == null or lane.sim == null:
		return 0.0
	var sim := lane.machine(_view.number)
	if struck or clear or PinDeck.loads_early:
		if struck and _deck != null and _deck.transfers != null:
			_deck.transfers.sent_side = 1 if _right else -1
		_right = _choose(sim)
		if _deck != null and _deck.transfers != null:
			_deck.transfers.next_side = 1 if _right else -1
	return deg_to_rad(_flip_deg) if _right and sim.service.conducts(&"shark.solenoid") else 0.0


## The rig starts one step before L R L L R (OSM 1-14). Recompute
## from the replayed contact count. No state is advanced by an inspection.
func _choose(sim: LaneSimulation) -> bool:
	var right := sim.shark_right()
	if _deck == null or _deck.transfers == null or not _deck.transfers.enabled():
		return right
	# A full receiving bow holds the diverter away from that branch.
	# Release it as soon as the weight comes off the two leaves.
	var left_waiting := _occupied(8)
	var right_waiting := _occupied(9)
	if not PinDeck.loads_early:
		# Each side has room for one more pin behind its head bow, and none once both are taken.
		var left_full := _deck.transfers.branches[0].full()
		if left_full != _deck.transfers.branches[1].full():
			return left_full
		var left_queue := _deck.transfers.branches[0].queued()
		var right_queue := _deck.transfers.branches[1].queued()
		if left_queue != right_queue:
			left_waiting = left_queue > right_queue
			right_waiting = not left_waiting
	return left_waiting if left_waiting != right_waiting else right


func _occupied(spot: int) -> bool:
	var branch := _deck.transfers.branches[0 if spot == 8 else 1]
	if branch.busy():
		return true
	if _deck.holder_pin(spot) == null and _deck.receives(spot):
		return false
	for pin: Pin in _deck.pins:
		if pin.state == Pin.State.DISTRIBUTOR and pin.spot == spot and _deck.transfers._stations._bows[spot - 1].supported(pin):
			return true
	return false


## The side the guide has ready can take no other pin, and the opposite one can.
func _side_full() -> bool:
	var branches := _deck.transfers.branches
	return branches.size() == 2 and branches[1 if _right else 0].full() and not branches[0 if _right else 1].full()


## Between two pins the guide can still turn: the last one is off it, and the next has not come to
## the end of the lift.
func _way_clear() -> bool:
	if _view.elevator.loaded_at_cam():
		return false
	var guide := _deck._path_points[_deck._shark_index]
	for pin: Pin in _deck.pins:
		if pin.state not in _deck.transfers.Branch.FED or int(_deck._on_path.get(pin, {}).get("tray", -1)) >= 0:
			continue
		if _deck.transfers.waits(pin):
			continue
		var center := pin.to_global(Vector3.UP * Pin.HEIGHT_M * 0.5)
		if center.y > guide.y - 0.3 and center.z < guide.z + 0.35:
			return false
	return true


func sample_supply(lane: LaneController) -> void:
	_target = _command(lane)


func on_pin_passed() -> void:
	# Impact still moves the rod. Only a switching electrical path can
	# deliver an edge to the controller and reverse the guide.
	var lane := LaneController.find(get_tree())
	var circuit := lane.machine(_view.number).service
	if not circuit.accepts_pulse(SWITCH):
		return
	pins_passed += 1
	flips += 1
	if _view.number == 1:
		EventBus.pin_count_pulsed.emit()
	else:
		lane.machine_input(_view.number, &"pin_count_pulsed")
	_target = _command(lane, true)


func _physics_process(_delta: float) -> void:
	if _view == null:
		return
	if _deck != _view.deck and _view.deck != null:
		if _deck != null and _deck.pin_passed_shark.is_connected(on_pin_passed):
			_deck.pin_passed_shark.disconnect(on_pin_passed)
			_deck.shark_pins_reset.disconnect(_on_deck_reset)
		_deck = _view.deck
		_deck.count_rod = _rod
		_deck.pin_passed_shark.connect(on_pin_passed)
		_deck.shark_pins_reset.connect(_on_deck_reset)
		_show_jam()
	if not _slots.is_empty():
		_check_departures()
	if _blade == null:
		return
	if not PinDeck.loads_early and _deck != null and _side_full() and _way_clear():
		# The bows can fill while the next pin rides up. It goes where there is still room.
		_target = _command(LaneController.find(get_tree()), false, true)
	_angle = atan2(_blade.global_basis.z.x, _blade.global_basis.z.z)
	_pose_fin()
	var held := _view.driver.paused or linkage_held() or (_rod != null and _rod.held_up)
	var error := 0.0 if held else _target - _angle
	# The solenoid and the return spring both have limited torque.
	# A pin pressing against the blade can stall or displace it.
	var demand := FIN_FREQUENCY * error - 1.55 * _blade.angular_velocity.y
	var torque := _blade.inertia.y * FIN_FREQUENCY * demand
	_blade.apply_torque(Vector3.UP * clampf(torque, -8.0, 8.0))


func _pose_fin() -> void:
	if _fin != null:
		_fin.basis = Basis(Vector3.UP, _angle) * _fin_rest
	_apply_linkage()


func _apply_linkage() -> void:
	if _linkage == null:
		return
	var travel: float = _stroke_m * clampf(fin_angle_deg() / _flip_deg, 0.0, 1.0)
	if linkage_held():
		travel = _hold_travel_m
	_linkage.transform = Transform3D(_linkage_rest.basis, _linkage_rest.origin + _axis * travel)


## The component whose pin obstruction the core holds at the shark (&"" for none).
func _jam_owner() -> StringName:
	var lane: LaneController = LaneController.find(get_tree())
	if lane == null:
		return &""
	for id: StringName in [PIN_GUIDE, LINKAGE]:
		var value: Variant = lane.machine(_view.number).store.get_field(id, ComponentStore.FIELD_OBSTRUCTION)
		if value != null and str(value) != "none":
			return id
	return &""


## A menu action takes the exposed pin. A direct grab always takes the body hit.
func jam_pin(component_id: StringName) -> Pin:
	if component_id != _owner_id or _slots.is_empty():
		return null
	return _slots.keys().back() as Pin


func _on_deck_reset() -> void:
	for pin: Pin in _slots:
		_unmark(pin)
	_slots.clear()
	_owner_id = &""
	_show_jam()


func _show_jam() -> void:
	if _view.deck == null:
		return
	var owner_id := _jam_owner()
	if owner_id == _owner_id and (owner_id.is_empty() or not _slots.is_empty()):
		return
	# A clear can arrive synchronously inside lane.interact. Keep the grabbed
	# body out of the distributor when returning any unclaimed pins to the deck.
	for pin: Pin in _slots:
		_unmark(pin)
		if pin == _taking:
			pin.grasp()
	_slots.clear()
	_view.deck.release_shark_pins()
	_pinch_contact = AABB()
	_owner_id = owner_id
	if owner_id.is_empty():
		return
	var gate := _view.deck._path_points[_view.deck._shark_index]
	var side := 1.0 if _view.bounds_of(PIN_GUIDE).get_center().x >= gate.x else -1.0
	var lane := LaneController.find(get_tree())
	var removed := lane.machine(_view.number).removed_shark_slot
	# Only staged obstructions and replayed slots need a starting pose.
	var pins := _view.deck.reserve_shark_pins(2 if removed == 0 else 1)
	if pins.size() == 2 and not _view.deck._guide_pair.is_empty():
		var a := pins[0].global_transform * StuckObject.local_bounds(pins[0])
		var b := pins[1].global_transform * StuckObject.local_bounds(pins[1])
		_pinch_contact = a.grow(JAM_SIDE_PLAY_M).intersection(b.grow(JAM_SIDE_PLAY_M))
	for i: int in pins.size():
		var pin := pins[i]
		var slot := i + 1 if removed == 0 else 3 - removed
		_slots[pin] = slot
		var lying := pin.global_basis
		var center := pin.to_global(Vector3.UP * Pin.HEIGHT_M * 0.5)
		if not _view.deck._guide_pair.has(pin):
			# A turn cut short at the blade leaves the neck across the
			# approach. The next load bears on it from the elevator side.
			# These rig offsets are relative to the inlet, mirrored with the fin.
			if slot == 1:
				lying = Basis(Vector3.UP, side * 0.63) * Basis(Vector3.BACK, -side * PI / 2.0)
				center = gate + Vector3(-side * 0.075, 0.005, 0.049)
			else:
				lying = Basis(Vector3.RIGHT, -PI / 2.0)
				center = gate + Vector3(0.0, 0.092, -0.095)
				if _rod != null:
					_rod.clear_for_load()
			_trap(pin, lying, center)
		# A natural jam keeps both bodies, rates and contacts. No joint
		# holds those pins if a later impact opens the constriction.
		pin.set_meta(ComponentRegistry.META_COMPONENT, String(_view.part_id(owner_id)))
		pin.set_meta(StuckObject.META_GRAB_COMPONENT, String(_view.part_id(owner_id)))
		pin.set_meta(StuckObject.META_GRAB_INTERACTION, "clear_obstruction")
		pin.set_meta(StuckObject.META_KIND, "pin")


func _trap(pin: Pin, lying: Basis, center: Vector3) -> void:
	# Fit the initial fault. Gravity and the joint settle the live pin.
	pin.release_at(Transform3D(lying, center - lying.y * Pin.HEIGHT_M * 0.5), Pin.State.SHARK)
	pin.collision_mask = Pin.SERVICE_MASK
	var joint := Generic6DOFJoint3D.new()
	add_child(joint)
	joint.global_position = center
	# The load has taken up most of the guide's play. A restored
	# follower without the leading pin can settle onto the belts.
	var unsupported := _slots[pin] == 2 and _slots.size() == 1
	for axis: String in ["x", "y", "z"]:
		# More room to swivel around the vertical axis than to tip.
		var angle := 0.03 if axis == "y" else 0.015
		joint.set("angular_limit_%s/enabled" % axis, true)
		joint.set("angular_limit_%s/lower_angle" % axis, -angle)
		joint.set("angular_limit_%s/upper_angle" % axis, angle)
		joint.set("linear_limit_%s/enabled" % axis, true)
		joint.set("linear_limit_%s/lower_distance" % axis, -Pin.HEIGHT_M if unsupported and axis == "y" else -LOADED_PLAY_M)
		joint.set("linear_limit_%s/upper_distance" % axis, 0.08 if axis == "y" else LOADED_PLAY_M)
	joint.node_a = joint.get_path_to(pin)
	_guides[pin] = joint


## A confirmed pair pinches off the exit. The next loaded flight
## bears on the backed-up turn guide before its cam can tip it.
func pinched() -> bool:
	return _pinch_contact.has_volume() and not _slots.is_empty()


static func throat_bounds(guide: AABB) -> AABB:
	var throat := guide.grow(JAM_SIDE_PLAY_M)
	throat.size.y += PinDeck.PIN_RADIUS_M * 2.0
	return throat


## An impact can release the restraint. Wait for the complete pin to
## leave the guide and the pinch point before clearing its slot.
func _check_departures() -> void:
	for pin: Pin in _slots.keys():
		if _guides.has(pin):
			var speed := pin.linear_velocity
			speed.y = maxf(speed.y, 0.0)
			if speed.length_squared() < BREAKAWAY_SPEED_M_S * BREAKAWAY_SPEED_M_S:
				continue
			_detach(pin)
		var throat := throat_bounds(_view.bounds_of(PIN_GUIDE))
		var hull := pin.global_transform * StuckObject.local_bounds(pin)
		if throat.intersects(hull) or (_pinch_contact.has_volume() and _pinch_contact.intersects(hull)):
			continue
		# The count rod extends upstream beyond the throat. A deflected
		# pin can graze it after clearing the guide. Its actual switch
		# contact is sampled independently by PinDeck even while stopped.
		if not pin.contacts_at(pin.global_transform, PhysicsLayers.SHARK_FIN, 0.003).is_empty():
			continue
		var lane := LaneController.find(get_tree())
		var slot := _departure_slot(pin, lane)
		_slots.erase(pin)
		_unmark(pin)
		# Keep the physical pose, velocity and inventory identity. A synchronous
		# clear must not send this pin back into the parked distributor pool.
		pin.state = Pin.State.DECK
		pin.shark_return = true
		lane.machine_input(_view.number, &"motion_blocked", {
			"component_id": _owner_id, "blocker_id": &"", "shark_departed": slot,
		})


func _detach(pin: Pin) -> void:
	if _guides.has(pin):
		_guides[pin].node_a = NodePath()
		_guides[pin].queue_free()
		_guides.erase(pin)
		# A hand grab may already have erased the departing slot.
		for rear: Pin in _guides:
			if _slots[rear] == 2:
				_guides[rear].set("linear_limit_y/lower_distance", -Pin.HEIGHT_M)
				rear.sleeping = false


func _unmark(pin: Pin) -> void:
	_detach(pin)
	for key: StringName in [ComponentRegistry.META_COMPONENT, StuckObject.META_GRAB_COMPONENT, StuckObject.META_GRAB_INTERACTION, StuckObject.META_KIND]:
		pin.remove_meta(key)


func owns_pin(component_id: StringName, pin: Pin) -> bool:
	return component_id == _owner_id and _slots.has(pin) and pin.state == Pin.State.SHARK


func _departure_slot(pin: Pin, lane: LaneController) -> int:
	# A lane short on circulating pins can have just one available at onset.
	if _slots.size() == 1 and lane.machine(_view.number).removed_shark_slot == 0:
		return 0
	return _slots[pin]


func take_pin(pin: Pin, tool: StringName, hand: HandGrab) -> InteractionResult:
	var lane := LaneController.find(get_tree())
	var slot := _departure_slot(pin, lane)
	_taking = pin
	var result := lane.interact(_view.part_id(_owner_id), &"clear_obstruction", tool, slot)
	_taking = null
	if result.allowed:
		var under_pin := false
		if _slots.erase(pin):
			_unmark(pin)
			if slot == 1 and not _slots.is_empty():
				under_pin = true
		hand.take_pin(pin, under_pin)
	return result
