extends RefCounted
## Service fittings, built in millimetres. Shape, pin count, materials and
## colours are illustrative gameplay assumptions, never a wiring pinout.
## Batch the moulding, contacts and grip ribs into a single vertex-coloured
## mesh per moving part. Reuse the geometry across lanes and sessions.

const RUBBER := Color("232833")
const SHELL := Color("405065")
const CLIP := Color("f5a839")
const METAL := Color("a4b2c1")
const BRASS := Color("ffcf69")
const COPPER := Color("ee823b")
const INSULATOR := Color("e0e4d8")
const DIM := Color("101620")

static var _cache: Dictionary[String, ArrayMesh]
var _vertices := PackedVector3Array()
var _colors := PackedColorArray()
var _normals := PackedVector3Array()
var _indices := PackedInt32Array()


func _append(part: PrimitiveMesh, at: Vector3, tint: Color, orientation: Basis = Basis.IDENTITY) -> void:
	var arrays := part.get_mesh_arrays()
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var base := _vertices.size()
	var linear := tint.srgb_to_linear()
	for i: int in vertices.size():
		_vertices.append((at + orientation * vertices[i]) * 0.001)
		_colors.append(linear)
		_normals.append(orientation * normals[i])
	for index: int in arrays[Mesh.ARRAY_INDEX]:
		_indices.append(base + index)


func _finish(key: String) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = _vertices
	arrays[Mesh.ARRAY_NORMAL] = _normals
	arrays[Mesh.ARRAY_COLOR] = _colors
	arrays[Mesh.ARRAY_INDEX] = _indices
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.roughness = 0.51
	mesh.surface_set_material(0, material)
	_cache[key] = mesh
	return mesh


func _box(dimensions: Vector3, at: Vector3, color: Color) -> void:
	var mesh := BoxMesh.new()
	mesh.size = dimensions
	_append(mesh, at, color)


func _rod(start: Vector3, end: Vector3, radius: float, color: Color, sides: int = 12) -> void:
	var mesh := CylinderMesh.new()
	mesh.height = start.distance_to(end)
	mesh.radial_segments = sides
	mesh.rings = 0
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	_append(mesh, start.lerp(end, 0.5), color, Basis(Quaternion(Vector3.UP, start.direction_to(end))))


static func housing(socket: bool, contacts: int, snapped: bool = false) -> ArrayMesh:
	var key := "%s/%d/%s" % [socket, contacts, snapped]
	if _cache.has(key):
		return _cache[key]
	var build := new()
	if socket:
		build._socket(contacts)
	else:
		build._plug(contacts, snapped)
	return build._finish(key)


func _socket(contacts: int) -> void:
	_box(Vector3(56,32,4), Vector3(0,0,1), METAL)
	_box(Vector3(42,26,11), Vector3(0,0,8), RUBBER)
	_box(Vector3(37,21,2), Vector3(0,0,13.5), INSULATOR)
	for x: float in [-24.5, 24.5]:
		for y: float in [-11, 11]:
			_rod(Vector3(x,y,3), Vector3(x,y,4), 2.3, SHELL, 6)
			_box(Vector3(2.8,0.7,0.4), Vector3(x,y,4), DIM)
	for i: int in contacts:
		var x := _contact_x(i, contacts)
		_rod(Vector3(x,0,14), Vector3(x,0,15), 3.4, BRASS)
		_rod(Vector3(x,0,14.9), Vector3(x,0,15.2), 2.7, DIM)
	_box(Vector3(10,3,6), Vector3(0,14,8), CLIP)


func _plug(contacts: int, snapped: bool) -> void:
	_box(Vector3(38,23,24), Vector3.ZERO, SHELL)
	_box(Vector3(40,25,3), Vector3(0,0,-9), CLIP)
	_box(Vector3(36,21,3), Vector3(0,0,13), RUBBER)
	_box(Vector3(10,4,20), Vector3(0,13,-3), CLIP)
	for z: float in [-5,0,5,10]:
		for x: float in [-19,19]:
			_box(Vector3(3,21,2.2), Vector3(x,0,z), METAL)
	_rod(Vector3(0,0,14), Vector3(0,0,30), 6, RUBBER)
	for z: int in range(15,29,4):
		_rod(Vector3(0,0,z), Vector3(0,0,z+2), 8.5-(z-15)*0.13, SHELL)
	_box(Vector3(35,19,2), Vector3(0,0,-12), INSULATOR)
	for i: int in contacts:
		var x := _contact_x(i, contacts)
		var missing := snapped and i == 0
		_rod(Vector3(x,0,-13), Vector3(x,0,-14 if missing else -23), 2.4, COPPER if missing else BRASS)


func _contact_x(i: int, contacts: int) -> float:
	return (float(i) / float(contacts - 1) - 0.5) * (16.0 if contacts == 2 else 24.0)


## Rear coupler shoe on the crossbar, labels to the right of the
## socket when looking in from the mechanic's side.
static func shoe() -> ArrayMesh:
	if _cache.has("shoe"):
		return _cache.shoe
	var build := new()
	build._box(Vector3(98,38,45), Vector3(16,-7,-22.5), SHELL)
	build._box(Vector3(33,17,1), Vector3(46,0,0), DIM)
	build._box(Vector3(89,3,42), Vector3(16,-21,-23), METAL)
	return build._finish("shoe")


## Short flexible end from the strain relief back into the existing loom.
## A damaged segment exposes two separate cut ends and copper conductors.
static func lead(key: String, start: Vector3, tangent: Vector3, anchor: Vector3, damaged: bool, scale: float) -> ArrayMesh:
	if _cache.has(key):
		return _cache[key]
	var build := new()
	var stop := anchor * 1000.0
	var from := start * 1000.0
	var arc := clampf(start.distance_to(anchor) * 700.0, 37.0, 103.0)
	var control := from + tangent * (arc if tangent.z > 0.0 else 38.0)
	var bend := stop + Vector3(-arc * 0.44, -arc * 0.13, arc * 0.65)
	if key.begins_with("ball_accelerator."):
		bend = Vector3(-114,30,105)
		if tangent.z < 0.0:
			control += Vector3(-44,0,58)
	var points := PackedVector3Array()
	for i: int in 25:
		points.append(from.bezier_interpolate(control, bend, stop, i/24.0))
	if damaged:
		for ends: Vector2i in [Vector2i(7,8), Vector2i(14,13)]:
			build._rod(points[ends.x], points[ends.y], 3.2*scale, COPPER)
		build._tube(points.slice(0,8), 5.0*scale)
		build._tube(points.slice(14), 5.0*scale)
	else:
		build._tube(points, 5.0*scale)
	return build._finish(key)


func _tube(path: PackedVector3Array, radius: float) -> void:
	const SIDES := 10
	var side := Vector3.UP
	var color := RUBBER.srgb_to_linear()
	for i: int in path.size():
		var face := path[maxi(i-1,0)].direction_to(path[mini(i+1,path.size()-1)])
		var up := side.cross(face).normalized()
		side = face.cross(up).normalized()
		var ring := _vertices.size()
		for j: int in SIDES:
			var t := j * TAU / SIDES
			var normal := side * cos(t) + up * sin(t)
			_normals.append(normal)
			_colors.append(color)
			_vertices.append((path[i] + radius * normal) * 0.001)
			if i > 0:
				var a := ring + j
				var b := ring + (j + 1) % SIDES
				_indices.append_array(PackedInt32Array([a-SIDES,b-SIDES,a, a,b-SIDES,b]))
