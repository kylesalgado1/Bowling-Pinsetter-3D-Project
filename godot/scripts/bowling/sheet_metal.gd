extends RefCounted
## Bent plates, bars and brackets. Each piece is drawn and collides as the same convex solid,
## so a pin slides along the steel that can be seen.
const MARGIN := 0.001
var shapes: Array = [] # [Shape3D, Transform3D]
var origin := Vector3.ZERO # of the part, in the space in which the pieces are given
var _surface := SurfaceTool.new()
var _count := 0


func _init() -> void:
	_surface.begin(Mesh.PRIMITIVE_TRIANGLES)


func box(center: Vector3, size: Vector3, tint: Color, basis := Basis.IDENTITY, solid := true) -> void:
	center -= origin
	var half := size * 0.5
	var corners := PackedVector3Array()
	for x: float in [-half.x, half.x]:
		for y: float in [-half.y, half.y]:
			for z: float in [-half.z, half.z]:
				corners.append(center + basis * Vector3(x, y, z))
	for face: Array in [[0, 1, 3, 2], [4, 6, 7, 5], [0, 4, 5, 1], [2, 3, 7, 6], [0, 2, 6, 4], [1, 5, 7, 3]]:
		_face(PackedVector3Array([corners[face[0]], corners[face[1]], corners[face[2]], corners[face[3]]]), center, tint)
	if solid:
		var shape := BoxShape3D.new()
		shape.size = size
		shape.margin = MARGIN
		shapes.append([shape, Transform3D(basis, center)])


## An upright plate between two points of the plan.
func wall(p: Vector3, q: Vector3, low: float, high: float, tint: Color, thickness := 0.004, solid := true) -> void:
	p.y = (low + high) * 0.5
	q.y = p.y
	box((p + q) * 0.5, Vector3(thickness, high - low, p.distance_to(q)), tint, Basis.looking_at(p.direction_to(q)), solid)


## A convex plate given by the corners of its upper face.
func plate(top: PackedVector3Array, thickness: float, tint: Color, solid := true) -> void:
	panel(top, Vector3.DOWN * thickness, tint, solid)


## A convex sheet given by the corners of one face and the way to the other.
func panel(face: PackedVector3Array, through: Vector3, tint: Color, solid := true) -> void:
	var top := face.duplicate()
	for i: int in top.size():
		top[i] -= origin
	var points := top.duplicate()
	var middle := through * 0.5
	for p: Vector3 in top:
		points.append(p + through)
		middle += p / top.size()
	var n := top.size()
	_face(top, middle, tint)
	_face(points.slice(n), middle, tint)
	for i: int in n:
		var j := (i + 1) % n
		_face(PackedVector3Array([points[i], points[j], points[j + n], points[i + n]]), middle, tint)
	if solid:
		_hull(points)


func _hull(points: PackedVector3Array) -> void:
	var shape := ConvexPolygonShape3D.new()
	shape.points = points
	shape.margin = MARGIN
	shapes.append([shape, Transform3D.IDENTITY])


func rod(p: Vector3, q: Vector3, r: float, tint: Color, sides := 14, solid := false) -> void:
	p -= origin
	q -= origin
	var wheel := CylinderMesh.new()
	wheel.top_radius = r
	wheel.bottom_radius = r
	wheel.height = p.distance_to(q)
	wheel.radial_segments = sides
	wheel.rings = 0
	var at := Transform3D(Basis(Quaternion(Vector3.UP, p.direction_to(q))) if absf(p.direction_to(q).y) < 0.999 else Basis.IDENTITY, (p + q) * 0.5)
	var data := wheel.get_mesh_arrays()
	var points: PackedVector3Array = data[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = data[Mesh.ARRAY_NORMAL]
	_surface.set_color(tint.srgb_to_linear())
	for i: int in data[Mesh.ARRAY_INDEX] as PackedInt32Array:
		_surface.set_normal(at.basis * normals[i])
		_surface.add_vertex(at * points[i])
		_count += 1
	if solid:
		var shape := CylinderShape3D.new()
		shape.radius = r
		shape.height = wheel.height
		shape.margin = MARGIN
		shapes.append([shape, at])


func bolt(p: Vector3, axis := Vector3.UP, r := 0.0055) -> void:
	const Hardware := preload("res://scripts/bowling/belt_hardware.gd")
	rod(p, p + axis * r * 0.22, r * 1.42, Hardware.BEARING)
	rod(p + axis * r * 0.22, p + axis * r * 0.82, r, Hardware.STEEL, 6)


func _face(ring: PackedVector3Array, inside: Vector3, tint: Color) -> void:
	var normal := Vector3.ZERO
	for i: int in range(1, ring.size() - 1):
		normal += (ring[i] - ring[0]).cross(ring[i + 1] - ring[0])
	if normal.is_zero_approx():
		return
	normal = normal.normalized()
	# Godot draws the side from which the corners run clockwise.
	var flip := normal.dot(ring[0] - inside) > 0.0
	if not flip:
		normal = -normal
	_surface.set_color(tint.srgb_to_linear())
	_surface.set_normal(normal)
	for i: int in range(1, ring.size() - 1):
		_surface.add_vertex(ring[0])
		_surface.add_vertex(ring[i + 1] if flip else ring[i])
		_surface.add_vertex(ring[i] if flip else ring[i + 1])
		_count += 3


func finish(mesh: ArrayMesh = null, metallic := 0.35, roughness := 0.50) -> ArrayMesh:
	if _count == 0:
		return mesh
	_surface.index()
	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.metallic = metallic
	material.roughness = roughness
	_surface.set_material(material)
	return _surface.commit(mesh)


func mount(body: PhysicsBody3D) -> void:
	for piece: Array in shapes:
		var collider := CollisionShape3D.new()
		collider.shape = piece[0]
		collider.transform = piece[1]
		body.add_child(collider)
