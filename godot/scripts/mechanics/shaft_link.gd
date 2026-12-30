extends RigidBody3D
## A link on a powered shaft. The upstream linkage provides the position
## of the bearing, in metres, and its attitude. A finite elastic coupling
## transmits force and torque to the moving steel. The body owns both the
## contact geometry and the visible surface.
const FREQUENCY := 95.0
const DAMPING := 1.18
const MAX_ACCEL := 118.0
const MAX_ALPHA := 850.0
var seat := Transform3D.IDENTITY
var _last: Transform3D
var _support: Node3D
var _installed := false
var moment := 0.05
var pull := Vector3.ZERO
var couple := Vector3.ZERO
var _shell := false
static var _solids := {}


func install(kg: float, inertia_kg_m2: float, local: Transform3D, shell := false) -> void:
	mass = kg
	moment = inertia_kg_m2
	inertia = Vector3.ONE * moment
	center_of_mass_mode = CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = Vector3.ZERO
	# The bearing carries the link's dead weight. A load at the end
	# of a lever still causes angular deflection about its pivot.
	gravity_scale = 0.0
	angular_damp_mode = DAMP_MODE_REPLACE
	linear_damp_mode = DAMP_MODE_REPLACE
	angular_damp = 0.0
	linear_damp = 0.0
	seat = local
	_shell = shell
	process_physics_priority = 80
	# Complete any fabrication of the collision steel (split jaws,
	# hinged door leaf) before fitting the bearings.
	_fit.call_deferred()


func _fit() -> void:
	if not is_inside_tree():
		return
	for part: Node in get_children():
		if part is CollisionShape3D and part.shape is ConcavePolygonShape3D:
			_split(part)
	_support = get_parent() as Node3D
	if _shell and _support is MeshInstance3D:
		_skin(_support)
		for part: Node in _support.get_children():
			if part is MeshInstance3D and "__mesh_" in part.name:
				_skin(part)
	top_level = true
	_installed = true
	reset_bearing()


func reset_bearing() -> void:
	if not _installed:
		return
	_last = bearing()
	global_transform = _last
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	pull = Vector3.ZERO
	couple = Vector3.ZERO
	sleeping = false


func bearing() -> Transform3D:
	return (_support.global_transform * seat).orthonormalized()


static func _turn(a: Basis, b: Basis) -> Vector3:
	var q := (b * a.transposed()).get_rotation_quaternion()
	if q.w < 0:
		q = -q
	var sine := Vector3(q.x, q.y, q.z)
	var length := sine.length()
	return sine * (2.0 * atan2(length, q.w) / length) if length > 0.000001 else sine * 2.0


# Limit spring effort on long moves to the speed the damper can
# arrest in the space remaining. This prevents a detached cover or
# long slide from oscillating between the stops at full force.
static func _reaction(travel: Vector3, slip: Vector3, w: float, limit: float) -> Vector3:
	var restoring := (w * w * travel).limit_length(DAMPING * w * sqrt(1.25 * limit * travel.length()))
	return (restoring + DAMPING * w * slip).limit_length(limit)


func _physics_process(dt: float) -> void:
	if not _installed:
		return
	var now := bearing()
	if sleeping and now == _last:
		return
	# Evaluate spring extension at the beginning of this solve and
	# bearing velocity across it. Limit force, never the body's speed.
	var w := minf(FREQUENCY, 0.8 / dt)
	var drift := _last.origin - global_position
	var slip := (now.origin - _last.origin) / dt - linear_velocity
	var angle := _turn(global_basis, _last.basis)
	var spin := _turn(_last.basis, now.basis) / dt - angular_velocity
	pull = mass * _reaction(drift, slip, w, MAX_ACCEL)
	couple = moment * _reaction(angle, spin, w, MAX_ALPHA)
	if pull.length_squared() > 1.0e-10:
		apply_central_force(pull)
	if couple.length_squared() > 1.0e-12:
		apply_torque(couple)
	_last = now


# Keep component IDs and the mechanical coordinate in the original rig.
# Display the steel on the actual inertial link, including any deflection.
func _skin(source: MeshInstance3D) -> void:
	if source.mesh == null or source.layers == 0:
		return
	var face := MeshInstance3D.new()
	face.name = "Steel"
	face.mesh = source.mesh
	face.layers = source.layers
	face.material_override = source.material_override
	for i: int in source.get_surface_override_material_count():
		face.set_surface_override_material(i, source.get_surface_override_material(i))
	face.transform = seat.affine_inverse() * _support.global_transform.affine_inverse() * source.global_transform
	add_child(face)
	source.set_meta(&"moving_skin", face)
	source.layers = 0


# The imported collision mesh is a collection of separate machined
# solids. Weld the vertices shared by each solid. A hull per solid leaves
# the holes between the parts open and works on a dynamic Jolt body.
static func _islands(faces: PackedVector3Array, sweep := false) -> Array[ConvexPolygonShape3D]:
	var owners := {}
	var groups := {}
	for i: int in range(0, faces.size(), 3):
		var index := i
		for j: int in range(i, i + 3):
			var vertex := faces[j]
			if not owners.has(vertex):
				continue
			var other: int = owners[vertex]
			if index == i:
				index = other
			elif index != other:
				for shared: Vector3 in groups[other]:
					owners[shared] = index
					groups[index].append(shared)
				groups.erase(other)
		if index == i:
			groups[index] = []
		for j: int in range(i, i + 3):
			var vertex := faces[j]
			if not owners.has(vertex):
				owners[vertex] = index
				groups[index].append(vertex)
	var result: Array[ConvexPolygonShape3D] = []
	for cloud: Array in groups.values():
		var points := PackedVector3Array(cloud)
		if points.size() < 4:
			continue
		if sweep and _split_plank(result, faces, points):
			continue
		_add_hull(result, points)
	return result


static func _add_hull(solids: Array[ConvexPolygonShape3D], points: PackedVector3Array) -> void:
	var block := ConvexPolygonShape3D.new()
	block.margin = 0.00025
	block.points = points
	solids.append(block)


# The gutter pads weld to the plank at +/-640 mm. Their deeper
# section must stop at those seams so the walkway stays clear.
static func _split_plank(solids: Array[ConvexPolygonShape3D], faces: PackedVector3Array, points: PackedVector3Array) -> bool:
	const SEAM := 0.6399
	var left := PackedVector3Array()
	var right := PackedVector3Array()
	for point: Vector3 in points:
		if point.x < -SEAM:
			left.append(point)
		elif point.x > SEAM:
			right.append(point)
	if left.is_empty() or right.is_empty():
		return false
	var middle := PackedVector3Array()
	for i: int in range(0, faces.size(), 3):
		var a := faces[i]
		var b := faces[i+1]
		var c := faces[i+2]
		if minf(a.x,minf(b.x,c.x)) < -SEAM and maxf(a.x,maxf(b.x,c.x)) > SEAM:
			middle.append_array(faces.slice(i,i+3))
	if middle.is_empty():
		return false
	_add_hull(solids, middle)
	_add_hull(solids, left)
	_add_hull(solids, right)
	return true


# The two rear posts share corners with the perforated floor.
# Taking one hull around them closes every pin hole and the
# service opening over the tray. Re-use the actual triangles of
# the lower face and the 4 mm gauge used by plate_with_holes().
static func _tray(faces: PackedVector3Array) -> Array[ConvexPolygonShape3D]:
	const GAUGE := 0.004
	var frame := PackedVector3Array()
	var floor_parts: Array[ConvexPolygonShape3D] = []
	for i: int in range(0, faces.size(), 3):
		var a := faces[i]
		var b := faces[i + 1]
		var c := faces[i + 2]
		var high := maxf(a.y, maxf(b.y, c.y))
		if high > GAUGE + 0.00001:
			frame.append_array(faces.slice(i, i + 3))
		elif absf(high) < 0.00001:
			var up := Vector3.UP * GAUGE
			_add_hull(floor_parts, PackedVector3Array([a, b, c, a + up, b + up, c + up]))
	var parts := _islands(frame)
	parts.append_array(floor_parts)
	return parts


func _split(shape: CollisionShape3D) -> void:
	var source := shape.shape as ConcavePolygonShape3D
	if not _solids.has(source):
		if name == &"table_rack__col":
			_solids[source] = _tray(source.get_faces())
		else:
			_solids[source] = _islands(source.get_faces(), name == &"sweep_board__col")
	var parts: Array = _solids[source]
	for i: int in parts.size():
		var part := shape
		if i > 0:
			part = CollisionShape3D.new()
			part.transform = shape.transform
			part.disabled = shape.disabled
			add_child(part)
		part.shape = parts[i]
