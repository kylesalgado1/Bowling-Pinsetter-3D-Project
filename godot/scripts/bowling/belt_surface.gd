extends RefCounted
## Keep the imported contact shells and the solver's load faces.
## The visible loops use smooth profiles over these same shaft centres.
const Profile := preload("res://scripts/bowling/belt_profile.gd")
const CordLayout := preload("res://scripts/bowling/distributor_cords.gd")
const Layout := preload("res://scripts/bowling/distributor_layout.gd")
var _surface: ArrayMesh
var _rest: PackedVector3Array
var _origin: Vector3
var _band: bool
var _top: float
var _spans: Array[ConcavePolygonShape3D] = []
var cords: CordLayout
var _runs: Array[StaticBody3D] = []
var _directions := PackedVector3Array()
var _samples := PackedVector3Array()
var _wheels: Array[StaticBody3D] = [] # two per run
var _returns: Array[StaticBody3D] = []


# The drape and cushion block the room's key light. Approximate the
# ambient light occluded at the sheet from the actual rigid poses.
# A pin uses a taper along its local Y axis. A ball uses one sphere.
const MAX_CASTERS := 24
var _rubber: ShaderMaterial
var _casters := PackedVector4Array()
var _count := 0
var _sent := 0


func shade(body: RigidBody3D, bounds: AABB) -> void:
	if _rubber == null or _count >= MAX_CASTERS:
		return
	var pivot := body.global_position
	if not bounds.grow(0.34).has_point(pivot) or not body.is_visible_in_tree():
		return
	var axis := body.global_basis.y
	var at := pivot - _origin
	var r := BowlingBall.RADIUS_M if body is BowlingBall else 0.0
	_casters[_count * 2] = Vector4(at.x, at.y, at.z, r)
	_casters[_count * 2 + 1] = Vector4(axis.x, axis.y, axis.z, 0)
	_count += 1


func shade_end() -> void:
	if _count != _sent:
		_rubber.set_shader_parameter(&"load_count", _count)
		_sent = _count
	if _count > 0:
		_rubber.set_shader_parameter(&"loads", _casters)
		_count = 0


func mount(node: MeshInstance3D, band: bool, solver: RefCounted) -> void:
	_origin = node.global_position
	_top = _origin.y + node.get_aabb().end.y
	_band = band
	var original := node.mesh
	var attributes := original.surface_get_arrays(0)
	var points: PackedVector3Array = attributes[Mesh.ARRAY_VERTEX]
	var triangles: PackedInt32Array = attributes[Mesh.ARRAY_INDEX]
	var fixed := PackedInt32Array()
	var bottom := -0.0051 if band else 0.0659
	for i: int in range(0, triangles.size(), 3):
		var a := triangles[i]
		var b := triangles[i + 1]
		var c := triangles[i + 2]
		var dz := maxf(maxf(points[a].z, points[b].z), points[c].z) - minf(minf(points[a].z, points[b].z), points[c].z)
		if dz < 0.06 or minf(points[a].y, minf(points[b].y, points[c].y)) < bottom:
			fixed.append(a)
			fixed.append(b)
			fixed.append(c)
	# Reuse the registered body, its picking ID and its lane-specific mask.
	# Both imported shapes include the undeformed top. Replace them with
	# just the stationary returns and pulley wraps, even without a renderer.
	var body := node.get_child(0) as StaticBody3D
	var fixed_faces := PackedVector3Array()
	fixed_faces.resize(fixed.size())
	for i: int in fixed.size():
		fixed_faces[i] = points[fixed[i]]
	var wraps := ConcavePolygonShape3D.new()
	wraps.set_faces(fixed_faces)
	(body.get_child(0) as CollisionShape3D).shape = wraps
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(_faces(solver, 0))
	_spans.append(shape)
	var collider := CollisionShape3D.new()
	collider.shape = shape
	body.add_child(collider)


## The cords of the pin table. Each pair is one body with one surface velocity: a single body
## for all six runs would pull the return belts forwards too. The wheels at its ends and the
## slack side below move with it.
func mount_cords(node: MeshInstance3D, center_x: float, solver: RefCounted, motor: RefCounted) -> void:
	_origin = node.global_position
	var source := node.get_child(0) as StaticBody3D
	(source.get_child(0) as CollisionShape3D).disabled = true
	for run: int in range(1, 7):
		var ends := Layout.ends(run)
		for k: int in 2:
			ends[k].x += center_x
		var along := ends[0].direction_to(ends[1])
		var across := along.cross(Vector3.UP)
		var r := Layout.radius(run)
		var contact := _rubber_body(node, source, "CordRun%d" % run)
		if solver != null:
			var shape := ConcavePolygonShape3D.new()
			shape.set_faces(_faces(solver, run))
			_spans.append(shape)
			var collider := CollisionShape3D.new()
			collider.shape = shape
			contact.add_child(collider)
		else:
			for side: float in [-1.0, 1.0]:
				_straight_cord(contact, ends, side * Layout.gap(run), Layout.CORD_R)
		motor.mount(contact, along, 0.8, 5.0, 0.0, true)
		_runs.append(contact)
		_directions.append(along)
		_samples.append(ends[0].lerp(ends[1], 0.5))
		var slack := _rubber_body(node, source, "CordReturn%d" % run)
		var tread := CylinderShape3D.new()
		tread.radius = r
		tread.height = 2.0 * Layout.CORD_R
		tread.margin = 0.001
		for k: int in 2:
			var wheel := _rubber_body(node, source, "CordWheel%d%s" % [run, "A" if k == 0 else "B"])
			wheel.global_position = ends[k] + Vector3.DOWN * r
			for side: float in [-1.0, 1.0]:
				var tyre := CollisionShape3D.new()
				tyre.shape = tread
				tyre.transform = Transform3D(Basis(Quaternion(Vector3.UP, across)), across * (side * Layout.gap(run)))
				wheel.add_child(tyre)
			motor.mount(wheel, Vector3.UP.cross(along), 0.8, 4.0, r, true)
			_wheels.append(wheel)
			_straight_cord(slack, ends, (2 * k - 1) * Layout.gap(run), 2.0 * r - Layout.CORD_R)
		motor.mount(slack, -along, 0.8, 5.0, 0.0, true)
		_returns.append(slack)


## One cord that does not bend: the slack side, and the loaded side when the C++ library is missing.
static func _straight_cord(body: StaticBody3D, ends: PackedVector3Array, offset: float, depth: float) -> void:
	var along := ends[0].direction_to(ends[1])
	var cord := BoxShape3D.new()
	cord.size = Vector3(2.0 * Layout.CORD_R, 2.0 * Layout.CORD_R, ends[0].distance_to(ends[1]))
	cord.margin = 0.001
	var bar := CollisionShape3D.new()
	bar.shape = cord
	body.add_child(bar)
	bar.global_transform = Transform3D(Basis.looking_at(along),
		ends[0].lerp(ends[1], 0.5) + along.cross(Vector3.UP) * offset + Vector3.DOWN * depth)


static func _rubber_body(node: MeshInstance3D, source: StaticBody3D, label: String) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = label
	body.collision_layer = source.collision_layer
	body.collision_mask = source.collision_mask
	body.set_meta(ComponentRegistry.META_COMPONENT, ComponentRegistry.component_of(source))
	var rubber := PhysicsMaterial.new()
	rubber.friction = 0.8
	rubber.rough = true
	rubber.absorbent = true
	rubber.bounce = 0.5
	body.physics_material_override = rubber
	node.add_child(body)
	return body


func draw(node: MeshInstance3D, deck: PinDeck, band: bool) -> void:
	var profile: Profile
	var shader: Shader
	if band:
		profile = Profile.new()
		profile.sheet(node.get_aabb())
		shader = preload("res://shaders/infeed_rollers.gdshader")
	else:
		profile = cords.profile(node, deck)
		shader = preload("res://shaders/distributor_tread.gdshader")
	_surface = profile.build()
	_rest = profile.rest
	var finish := deck._lift.fit_belt(node, _surface, shader)
	if band:
		_origin = node.global_position
		_rubber = finish
		_casters.resize(MAX_CASTERS * 2)


func _faces(solver: RefCounted, run: int) -> PackedVector3Array:
	return solver.collision_faces(run, _origin, _top if run == 0 else Layout.top(run))


func redraw(solver: RefCounted) -> void:
	for i: int in _spans.size():
		var faces := _faces(solver, i if _band else i + 1)
		if not faces.is_empty():
			_spans[i].set_faces(faces)
	if _surface == null or not solver.redraw_due(_band):
		return
	var bent: PackedVector3Array = solver.deform(_rest, _origin, _band)
	_surface.surface_update_vertex_region(0, 0, bent.to_byte_array())


## The drive turns the wheels at this speed, m/s. The belts can slip on them, and the solver knows by how much.
func drive(solver: RefCounted, nominal: float, motor: RefCounted) -> void:
	for i: int in _runs.size():
		var speed: float = solver.reading(_samples[i], false).z if solver != null and nominal > 0.0 else nominal
		motor.drive(_runs[i], speed)
		motor.drive(_returns[i], speed)
		motor.drive(_wheels[2 * i], speed)
		motor.drive(_wheels[2 * i + 1], speed)
