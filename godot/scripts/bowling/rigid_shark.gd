extends RefCounted
## The bevels are steel and the four cords have moving contact surfaces.
## A pin crossing the shovel lip keeps its Jolt body throughout this rig.
const MID := Vector3.UP * Pin.HEIGHT_M * 0.5
var _deck: PinDeck
var _belts: StaticBody3D
var _return: StaticBody3D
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
		var feed := deck._part(&"distributor.belt")
		_fit_idlers(feed.get_child(0) as StaticBody3D)
		var motor := _deck.belts.motor
		motor.mount(_belts, Vector3.BACK, 0.8, 6.0)
		motor.mount(_return, Vector3.FORWARD, 0.8, 6.0)
		for i: int in _wraps.size():
			motor.mount(_wraps[i], Vector3.RIGHT, 0.8, 4.0, _radii[i])


func reset() -> void:
	_striker = null
	_drive(0.0)


func _drive(speed: float) -> void:
	if _belts == null:
		return
	_deck.belts.motor.drive(_belts, speed)
	if _return != null:
		_deck.belts.motor.drive(_return, speed)
	for index: int in _wraps.size():
		_deck.belts.motor.drive(_wraps[index], speed)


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
			if collider == _belts or collider in _wraps or id == &"distributor.belt":
				entry.landed = true


func advance(_delta: float) -> void:
	var powered := not _deck.driver.paused and _deck._drive_runs(PinDeck.DISTRIBUTOR_MOTOR)
	var nominal := PinDeck.PATH_SPEED * _deck._lift.drive_ratio()
	_drive(_deck.belts.speed(_gate, false, nominal) if powered and not _deck.transfers.feed_held() else 0.0)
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
	for side: float in [-1.0, 1.0]:
		_rail(carrier, Vector3(side * 0.146, 1.080, -19.855), Vector3(side * 0.224, 1.080, -19.640))
		_rail(carrier, Vector3(side * 0.224, 1.080, -19.640), Vector3(side * 0.224, 1.080, -19.418))


func _rail(carrier: StaticBody3D, start: Vector3, end: Vector3) -> void:
	start.x += _deck._center_x
	end.x += _deck._center_x
	var mesh := BoxMesh.new()
	mesh.size = Vector3(0.010, 0.140, start.distance_to(end) + 0.002)
	var solid := BoxShape3D.new()
	solid.size = mesh.size
	var shape := CollisionShape3D.new()
	shape.shape = solid
	carrier.add_child(shape)
	shape.global_transform = Transform3D(Basis.looking_at(end - start), (start + end) * 0.5)
	var strip := MeshInstance3D.new()
	strip.mesh = mesh
	strip.material_override = (_deck._part(&"shark.assembly") as MeshInstance3D).mesh.surface_get_material(0)
	shape.add_child(strip)


## The two inner distributor runs start on idlers inside the shark.
## Transfer only the arcs behind the tangent to the rotating contact.
## The straight runs already have their own surface velocities.
func _fit_idlers(body: StaticBody3D) -> void:
	var wrap := body.get_child(0) as CollisionShape3D
	var source := wrap.shape as ConcavePolygonShape3D
	var bounds := (body.get_parent() as MeshInstance3D).get_aabb()
	var radius := bounds.size.y * 0.5
	var rear := bounds.position.z + radius
	var axle := Vector3(0, bounds.get_center().y, rear)
	var faces := source.get_faces()
	var fixed := PackedVector3Array()
	var moving := PackedVector3Array()
	for i: int in range(0, faces.size(), 3):
		var tri := faces.slice(i, i + 3)
		if (tri[0].z + tri[1].z + tri[2].z) / 3.0 < rear - 0.00001:
			moving.append_array(tri)
		else:
			fixed.append_array(tri)
	var rest := ConcavePolygonShape3D.new()
	rest.backface_collision = source.backface_collision
	rest.set_faces(fixed)
	wrap.shape = rest
	var contact := _surface(body, "InletPulley", axle)
	var arc := ConcavePolygonShape3D.new()
	arc.backface_collision = true
	arc.set_faces(moving)
	var part := CollisionShape3D.new()
	part.shape = arc
	part.position = -axle
	contact.add_child(part)
	_wraps.append(contact)
	_radii.append(radius)


## The four rubber loops in shark.py span two common axles. Use rounded
## box sections for the 12 x 6 mm straight runs and a cylinder at each
## pulley. This removes internal triangle edges under the falling base.
func _fit_belts() -> void:
	var mesh := _belts.get_parent() as MeshInstance3D
	var bounds := mesh.get_aabb()
	var radius := bounds.size.y * 0.5
	var rear := bounds.position.z + radius
	var fore := bounds.end.z - radius
	var height := bounds.get_center().y
	_belts.get_child(0).free()
	_return = _surface(_belts, "Return", Vector3.ZERO)
	var wheels := [
		_surface(_belts, "InletPulley", Vector3(0, height, rear)),
		_surface(_belts, "OutletPulley", Vector3(0, height, fore)),
	]
	for wheel: StaticBody3D in wheels:
		_wraps.append(wheel)
		_radii.append(radius)
	var cord := BoxShape3D.new()
	cord.size = Vector3(0.012, 0.006, fore - rear)
	cord.margin = 0.001
	var idler := CylinderShape3D.new()
	idler.radius = radius
	idler.height = 0.012
	idler.margin = 0.001
	var profile := preload("res://scripts/bowling/belt_profile.gd").new()
	for x: float in [-0.075, -0.035, 0.035, 0.075]:
		if DisplayServer.get_name() != "headless":
			var path := PackedVector3Array([Vector3(x, height, rear), Vector3(x, height, fore)])
			profile.cord(path, radius - profile.CORD_R)
		for pair: StaticBody3D in [_belts, _return]:
			var surf := CollisionShape3D.new()
			surf.shape = cord
			surf.position = Vector3(x, height + (radius - 0.003) * (1.0 if pair == _belts else -1.0), (fore + rear) * 0.5)
			pair.add_child(surf)
		for wheel: StaticBody3D in wheels:
			var surf := CollisionShape3D.new()
			surf.shape = idler
			surf.position.x = x
			surf.rotation.z = PI * 0.5
			wheel.add_child(surf)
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
