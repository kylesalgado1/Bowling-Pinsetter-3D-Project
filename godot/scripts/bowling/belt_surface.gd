extends RefCounted
## Keep the imported contact shells and the solver's load faces.
## The visible loops use smooth profiles over these same shaft centres.
const Profile := preload("res://scripts/bowling/belt_profile.gd")
const CordLayout := preload("res://scripts/bowling/distributor_cords.gd")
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
	for run: int in range(0 if band else 1, 1 if band else 7):
		var shape := ConcavePolygonShape3D.new()
		shape.set_faces(_faces(solver, run))
		_spans.append(shape)
		var collider := CollisionShape3D.new()
		collider.shape = shape
		if band:
			body.add_child(collider)
		else:
			# One material velocity per pair of cords. A single collider
			# for all six runs would pull the return belts forwards too.
			var contact := StaticBody3D.new()
			contact.name = "CordRun%d" % run
			contact.collision_layer = body.collision_layer
			contact.collision_mask = body.collision_mask
			contact.set_meta(ComponentRegistry.META_COMPONENT, ComponentRegistry.component_of(body))
			var rubber := PhysicsMaterial.new()
			rubber.friction = 0.8
			rubber.rough = true
			rubber.absorbent = true
			rubber.bounce = 0.5
			contact.physics_material_override = rubber
			node.add_child(contact)
			contact.add_child(collider)
			var direction := Vector3.BACK if run < 3 else Vector3.FORWARD
			if run >= 5:
				var a := cords.inner_shaft
				var b := cords.outer_shaft
				direction = a.direction_to(b)
				direction.x = absf(direction.x) * (-1.0 if run == 5 else 1.0)
			_runs.append(contact)
			_directions.append(direction)
			_samples.append(node.to_global(shape.get_faces()[0]))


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
	var faces: PackedVector3Array = solver.collision_faces(run, _origin, _top)
	if cords != null:
		cords.route_faces(run, faces)
	return faces


func redraw(solver: RefCounted) -> void:
	for i: int in _spans.size():
		var faces := _faces(solver, i if _band else i + 1)
		if not faces.is_empty():
			_spans[i].set_faces(faces)
	if _surface == null or not solver.redraw_due(_band):
		return
	var bent: PackedVector3Array = solver.deform(_rest, _origin, _band)
	_surface.surface_update_vertex_region(0, 0, bent.to_byte_array())


func drive(solver: RefCounted, powered: bool, motor: RefCounted) -> void:
	for i: int in _runs.size():
		var speed: float = solver.reading(_samples[i], false).z if powered else 0.0
		motor.drive(_runs[i], speed)
