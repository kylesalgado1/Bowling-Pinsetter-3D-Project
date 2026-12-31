extends RefCounted
## The bevels are steel and the cords have moving contact surfaces. The blade sends a pin to one
## of the two inner lanes. The left lane starts beside the shark's own cords. To the right a short
## diagonal pair leads out to the lane, between plates that turn the pin straight again.
## A pin crossing the shovel lip keeps its Jolt body throughout this rig.
const Layout := preload("res://scripts/bowling/distributor_layout.gd")
const Metal := preload("res://scripts/bowling/sheet_metal.gd")
const PLATE := Color("5d6468")
## Estimates, from the middle of the lane. The right pair of cords ends early, and the diagonal
## pair begins there.
const RIGHT_FRONT := -19.884
const FORK := Vector3(0.020, 1.008, -19.800)
const FORK_ANGLE := deg_to_rad(32.0)
const FORK_LENGTH := 0.330
const FLOOR := 1.0062
const COVER := 1.0140
const GUIDE_LOW := 1.016
const GUIDE_HIGH := 1.135
const GUIDE_END := -19.350
const FOLD := Vector2(0.046, 1.030) # inner edge from the middle of the lane, and its height
const MID := Vector3.UP * Pin.HEIGHT_M * 0.5
var _deck: PinDeck
var _belts: StaticBody3D
var _return: StaticBody3D
var _fork: Array[StaticBody3D] = [] # loaded side, slack side, two wheels
var _striker: Pin
var _wraps: Array[StaticBody3D] = []
var _radii := PackedFloat32Array()
var _gate: Vector3
var _length: float
var _origin: Vector3


func _init(deck: PinDeck) -> void:
	_deck = deck
	_origin = deck._path_points[0]
	_gate = deck._path_points[deck._shark_index]
	_length = deck._path_length(deck._shark_index)
	var assembly := deck._part(&"shark.assembly")
	_mount_steel(assembly)
	_belts = assembly.find_child(MachinePairAssembly.SHARK_BELTS, true, false) as StaticBody3D
	if _belts != null:
		var rubber := PhysicsMaterial.new()
		rubber.absorbent = true
		rubber.bounce = 0.5
		rubber.friction = 0.8
		rubber.rough = true
		_belts.physics_material_override = rubber
		_fit_belts()
		var motor := _deck.belts.motor
		motor.mount(_belts, Vector3.BACK, 0.8, 6.0)
		motor.mount(_return, Vector3.FORWARD, 0.8, 6.0)
		for i: int in _wraps.size():
			motor.mount(_wraps[i], Vector3.RIGHT, 0.8, 4.0, _radii[i], true)


func reset() -> void:
	_striker = null
	_drive(0.0)


func _drive(speed: float) -> void:
	if _belts == null:
		return
	_deck.belts.motor.drive(_belts, speed)
	if _return != null:
		_deck.belts.motor.drive(_return, speed)
	for body: StaticBody3D in _wraps + _fork:
		_deck.belts.motor.drive(body, speed)


func handoff(pin: Pin, entry: Dictionary) -> void:
	entry.pulsed_shark = entry.get("pulsed_shark", false)
	_measure(pin, entry)


func _measure(pin: Pin, entry: Dictionary) -> void:
	var point := pin.to_global(MID)
	entry.distance = _length + point.z - _gate.z if point.z > _gate.z else _length * inverse_lerp(_origin.z, _gate.z, point.z)
	entry.exit_speed = pin.linear_velocity.z
	var state := PhysicsServer3D.body_get_direct_state(pin.get_rid())
	if state == null:
		return
	for i: int in state.get_contact_count():
		var collider := state.get_contact_collider_object(i) as Node
		if collider is Pin:
			# Only a pin pressing forward against another body can
			# arrest it. The deck times this pair at the inlet.
			if point.z < _gate.z and absf(pin.linear_velocity.z) < 0.04 and collider.to_global(MID).z > point.z:
				_deck._pressed_at_guide[pin] = collider
		elif collider is StaticBody3D and not entry.has("landed"):
			var id := ComponentRegistry.base_id(ComponentRegistry.component_of(collider))
			if collider == _belts or collider in _wraps or collider in _fork or id == &"distributor.belt":
				entry.landed = true


func advance(_delta: float) -> void:
	var powered := not _deck.driver.paused and _deck._drive_runs(PinDeck.DISTRIBUTOR_MOTOR)
	var nominal := PinDeck.PATH_SPEED * _deck._lift.drive_ratio()
	_drive(_deck.belts.speed(_gate, false, nominal) if powered else 0.0)
	for pin: Pin in _deck._on_path:
		var entry: Dictionary = _deck._on_path[pin]
		if entry.tray < 0 and not pin.freeze:
			_measure(pin, entry)
	# The contact can end a step before inertia closes the switch. One
	# stroke belongs to the pin that started it, even if another arrives.
	var arm := _deck.count_rod
	if arm == null or arm.pressed or arm.held_up or not powered or _deck._shark_blocked():
		_striker = null
		return
	if _striker == null:
		for body: Node3D in arm.get_colliding_bodies():
			if body is Pin and _deck._on_upper_feed(body):
				_striker = body
				break
	if _striker == null:
		return
	var entry: Dictionary = _deck._on_path.get(_striker, {})
	if entry.is_empty() or entry.get("pulsed_shark", false):
		_striker = null
	elif arm.lift() >= arm.CLOSE_AT:
		var pin := _striker
		_striker = null
		if _deck._accept_strike(pin):
			entry.pulsed_shark = true
			_deck.pin_passed_shark.emit()
			entry.side = _deck.transfers.next_side
	elif arm.lift() < arm.RELEASE_AT and not arm.get_colliding_bodies().has(_striker):
		_striker = null


## The prongs are thin, closed steel parts. A concave mesh at a sharp
## corner can report contact against the opposite face. Give each prong,
## lobe and exit plate its own convex solid, using the actual mesh points.
func _mount_steel(assembly: MeshInstance3D) -> void:
	var carrier := assembly.get_child(0) as StaticBody3D
	var body := carrier.get_child(0) as CollisionShape3D
	var mesh := body.shape as ConcavePolygonShape3D
	var old := mesh.get_faces()
	var keep := PackedVector3Array()
	var solids := {}
	for i: int in range(0, old.size(), 3):
		# In the stock rig only the turn wedges rise above the foot
		# plates upstream of the blade. Coordinates are assembly-local.
		var a := old[i]
		var b := old[i + 1]
		var c := old[i + 2]
		var high := maxf(a.y, maxf(b.y, c.y))
		if high < -0.059 or maxf(a.z, maxf(b.z, c.z)) > -0.060:
			keep.append_array([a, b, c])
			continue
		for v: Vector3 in [a, b, c]:
			# Each panel in shark.py has two or three distinct section
			# planes. Keep the overlaps between the prong (0), lobe (1)
			# and front strip (2) without bridging the notch.
			var which := 0
			if v.z >= -0.066 or absf(v.z + 0.139) < 0.0004:
				which = 2
			elif absf(v.z + 0.219) < 0.0004 or absf(v.z + 0.137) < 0.0004:
				which = 1
			var side := 3 if v.x < 0 else 0
			var group: Dictionary = solids.get_or_add(side + which, {})
			group[v] = true
	var trimmed := ConcavePolygonShape3D.new()
	trimmed.set_faces(keep)
	trimmed.backface_collision = mesh.backface_collision
	body.shape = trimmed
	for points: Dictionary in solids.values():
		var hull := ConvexPolygonShape3D.new()
		hull.margin = 0.003
		hull.points = PackedVector3Array(points.keys())
		var shape := CollisionShape3D.new()
		shape.shape = hull
		shape.transform = body.transform
		carrier.add_child(shape)
	var steel := PhysicsMaterial.new()
	steel.absorbent = true
	steel.bounce = 0.45
	steel.friction = 0.05
	carrier.physics_material_override = steel
	_exit_plates(assembly, carrier)


## Side plates and the wedge between the two ways out. They end where the belts have the pin.
func _exit_plates(assembly: MeshInstance3D, carrier: StaticBody3D) -> void:
	var metal := Metal.new()
	metal.origin = assembly.global_position - Vector3.RIGHT * _deck._center_x
	var left := Layout.LANES[1]
	var right := Layout.LANES[2]
	var wedge := PackedVector3Array([Vector3(left + 0.066, 0, GUIDE_END), Vector3(left + 0.066, 0, -19.510), Vector3(0.006, 0, -19.556),
		Vector3(0.117, 0, -19.520), Vector3(right - 0.066, 0, -19.430), Vector3(right - 0.066, 0, GUIDE_END)])
	for path: PackedVector3Array in [wedge,
			PackedVector3Array([Vector3(-0.146, 0, -19.855), Vector3(left - 0.066, 0, -19.780), Vector3(left - 0.066, 0, GUIDE_END)]),
			PackedVector3Array([Vector3(0.150, 0, -19.855), Vector3(right + 0.066, 0, -19.550), Vector3(right + 0.066, 0, GUIDE_END)])]:
		for i: int in range(1, path.size()):
			metal.wall(path[i - 1], path[i], GUIDE_LOW, GUIDE_HIGH, PLATE)
	# Floor beside the diagonal cords, and a cover over the front wheels of the shark.
	var gap := (Layout.TURN_GAP + Layout.CORD_R + 0.002) / cos(FORK_ANGLE)
	var stop := FORK.z + FORK_LENGTH * cos(FORK_ANGLE)
	var beside := func(z: float, side: float) -> Vector3:
		return Vector3(FORK.x + (z - FORK.z) * tan(FORK_ANGLE) + side * gap, FLOOR, z)
	metal.plate(PackedVector3Array([Vector3(-0.024, FLOOR, -19.770), beside.call(-19.770, -1.0), beside.call(stop, -1.0),
		Vector3(0.158, FLOOR, stop + 0.034), Vector3(0.158, FLOOR, -19.360), Vector3(-0.024, FLOOR, -19.360)]), 0.004, PLATE)
	metal.plate(PackedVector3Array([beside.call(-19.790, 1.0), Vector3(0.175, FLOOR, -19.800), Vector3(0.290, FLOOR, -19.557),
		Vector3(0.290, FLOOR, -19.503), beside.call(minf(stop, -19.503), 1.0)]), 0.004, PLATE)
	for i: int in wedge.size():
		wedge[i].y = COVER
	metal.plate(wedge, 0.004, PLATE)
	# A folded edge below the widest part of the belly leads the head between the two cords.
	for at: Vector3 in [Vector3(left, -19.535, -19.470), Vector3(right, -19.520, -19.450)]:
		metal.plate(PackedVector3Array([Vector3(at.x + 0.066, FOLD.y, at.y), Vector3(at.x + FOLD.x, FOLD.y, at.z),
			Vector3(at.x + FOLD.x, FOLD.y, GUIDE_END), Vector3(at.x + 0.066, FOLD.y, GUIDE_END)]), 0.004, PLATE)
	# Carrier between the two diagonal cords.
	var along := Vector3(sin(FORK_ANGLE), 0.0, cos(FORK_ANGLE))
	metal.wall(FORK - along * 0.010, FORK + along * (FORK_LENGTH + 0.010), 0.958, 0.990, PLATE, 0.008)
	metal.mount(carrier)
	var skin := MeshInstance3D.new()
	skin.name = "ExitPlates"
	skin.mesh = metal.finish()
	assembly.add_child(skin)


## The short pair to the right lane, driven with the other cords.
func _fit_fork(profile: RefCounted, mesh: MeshInstance3D) -> void:
	var along := Vector3(sin(FORK_ANGLE), 0.0, cos(FORK_ANGLE))
	var across := along.cross(Vector3.UP)
	var start := FORK + Vector3.RIGHT * _deck._center_x
	var ends := PackedVector3Array([start, start + along * FORK_LENGTH])
	var r := Layout.TURN_R
	var motor := _deck.belts.motor
	var cord := BoxShape3D.new()
	cord.size = Vector3(2.0 * Layout.CORD_R, 2.0 * Layout.CORD_R, FORK_LENGTH)
	cord.margin = 0.001
	for top: bool in [true, false]:
		var run := _surface(_belts, "ForkRun" if top else "ForkReturn", Vector3.ZERO)
		_fork.append(run)
		for side: float in [-1.0, 1.0]:
			var part := CollisionShape3D.new()
			part.shape = cord
			run.add_child(part)
			var depth := Layout.CORD_R if top else 2.0 * r - Layout.CORD_R
			part.global_transform = Transform3D(Basis.looking_at(along), ends[0].lerp(ends[1], 0.5)
				+ across * (side * Layout.TURN_GAP) + Vector3.DOWN * depth)
		motor.mount(run, along if top else -along, 0.8, 4.0, 0.0, true)
	var tread := CylinderShape3D.new()
	tread.radius = r
	tread.height = 2.0 * Layout.CORD_R
	tread.margin = 0.001
	for k: int in 2:
		var wheel := _surface(_belts, "ForkWheel%d" % k, Vector3.ZERO)
		wheel.global_position = ends[k] + Vector3.DOWN * r
		_fork.append(wheel)
		for side: float in [-1.0, 1.0]:
			var tyre := CollisionShape3D.new()
			tyre.shape = tread
			tyre.transform = Transform3D(Basis(Quaternion(Vector3.UP, across)), across * (side * Layout.TURN_GAP))
			wheel.add_child(tyre)
		motor.mount(wheel, Vector3.UP.cross(along), 0.8, 3.0, r, true)
	if profile != null:
		for side: float in [-1.0, 1.0]:
			var path := PackedVector3Array()
			for end: Vector3 in ends:
				path.append(mesh.to_local(end + across * (side * Layout.TURN_GAP) + Vector3.DOWN * r))
			profile.cord(path, r - profile.CORD_R)


## The four rubber loops in shark.py span two common axles. The right pair now ends on an axle
## of its own, ahead of the diagonal cords. Use rounded box sections for the 12 x 6 mm straight
## runs and a cylinder at each pulley. This removes internal triangle edges under the falling base.
func _fit_belts() -> void:
	var mesh := _belts.get_parent() as MeshInstance3D
	var bounds := mesh.get_aabb()
	var radius := bounds.size.y * 0.5
	var rear := bounds.position.z + radius
	var fore := bounds.end.z - radius
	var height := bounds.get_center().y
	_belts.get_child(0).free()
	_return = _surface(_belts, "Return", Vector3.ZERO)
	var short := mesh.to_local(Vector3(0.0, 0.0, RIGHT_FRONT)).z
	var wheels := [
		_surface(_belts, "InletPulley", Vector3(0, height, rear)),
		_surface(_belts, "OutletPulley", Vector3(0, height, fore)),
		_surface(_belts, "RightPulley", Vector3(0, height, short)),
	]
	for wheel: StaticBody3D in wheels:
		_wraps.append(wheel)
		_radii.append(radius)
	var idler := CylinderShape3D.new()
	idler.radius = radius
	idler.height = 0.012
	idler.margin = 0.001
	var profile := preload("res://scripts/bowling/belt_profile.gd").new()
	for x: float in [-0.075, -0.035, 0.035, 0.075]:
		var front := fore if x < 0.0 else short
		var cord := BoxShape3D.new()
		cord.size = Vector3(0.012, 0.006, front - rear)
		cord.margin = 0.001
		if DisplayServer.get_name() != "headless":
			var path := PackedVector3Array([Vector3(x, height, rear), Vector3(x, height, front)])
			profile.cord(path, radius - profile.CORD_R)
		for pair: StaticBody3D in [_belts, _return]:
			var surf := CollisionShape3D.new()
			surf.shape = cord
			surf.position = Vector3(x, height + (radius - 0.003) * (1.0 if pair == _belts else -1.0), (front + rear) * 0.5)
			pair.add_child(surf)
		for wheel: StaticBody3D in [wheels[0], wheels[1] if x < 0.0 else wheels[2]]:
			var surf := CollisionShape3D.new()
			surf.shape = idler
			surf.position.x = x
			surf.rotation.z = PI * 0.5
			wheel.add_child(surf)
	_fit_fork(profile if DisplayServer.get_name() != "headless" else null, mesh)
	if DisplayServer.get_name() != "headless":
		_deck._lift.fit_belt(mesh, profile.build(), preload("res://shaders/distributor_tread.gdshader"))


func _surface(source: StaticBody3D, label: StringName, center: Vector3) -> StaticBody3D:
	var contact := StaticBody3D.new()
	contact.name = label
	contact.set_meta(ComponentRegistry.META_COMPONENT, ComponentRegistry.component_of(source))
	contact.collision_layer = source.collision_layer
	contact.collision_mask = source.collision_mask
	contact.physics_material_override = _belts.physics_material_override
	contact.position = center
	source.get_parent().add_child(contact)
	return contact
