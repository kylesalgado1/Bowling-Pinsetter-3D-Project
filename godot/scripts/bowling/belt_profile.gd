extends RefCounted
## Sweep either a round cord or a layered sheet around its actual pulleys.
## Path points are measured on the shaft plane, in local metres, in the
## direction of travel on the loaded side. UV.y follows the neutral axis.
const CORD_R := 0.006
const PLY := 0.005
const SIDES := 16
const WRAP := 24

class Loop:
	var path: PackedVector3Array
	var radius: float
	var up: Vector3
	var section := PackedVector2Array()
	var normals := PackedVector2Array()
	var distances := PackedFloat32Array([0.0])
	var length: float
	var seed: float

	func _init(span: PackedVector3Array, pitch: float, normal: Vector3) -> void:
		path = span
		radius = pitch
		up = normal
		for i: int in range(1, path.size()):
			distances.append(distances[-1] + path[i].distance_to(path[i - 1]))
		length = 2.0 * distances[-1] + TAU * radius
		seed = fposmod(path[0].x * 7.71 + path[0].z * 1.37, 1.0)

	func point(p: Vector2, n: Vector2) -> void:
		section.append(p)
		normals.append(n)


var _loops: Array[Loop] = []
var _points := PackedVector3Array()
var _directions := PackedVector3Array()
var _uv := PackedVector2Array()
var _loop_data := PackedVector2Array()
var _indices := PackedInt32Array()
var rest: PackedVector3Array


func cord(path: PackedVector3Array, pitch: float, radius := CORD_R, up := Vector3.UP) -> void:
	var loop := Loop.new(path, pitch, up)
	for i: int in SIDES + 1:
		var angle := TAU * (float(i) / SIDES - 0.5)
		var n := Vector2(sin(angle), cos(angle))
		loop.point(n * radius, n)
	_loops.append(loop)


func sheet(box: AABB) -> void:
	var path := PackedVector3Array()
	var roller := box.size.y * 0.5
	var edge := box.size.x * 0.5
	var half := PLY * 0.5
	var rounding := 0.0012
	var center := box.get_center()
	var start := box.end.z - roller
	var finish := box.position.z + roller
	for j: int in 17:
		path.append(Vector3(center.x, center.y, lerpf(start, finish, j / 16.0)))
	var loop := Loop.new(path, roller - half, Vector3.UP)
	# A rolled selvedge, with an uninterrupted broad face between the
	# two shoulders. Intermediate columns let it flex under a ball.
	for corner: int in 4:
		var sign_x := -1 if corner < 2 else 1
		var sign_y := 1 if corner in [1, 2] else -1
		var c := Vector2(sign_x * (edge - rounding), sign_y * (half - rounding))
		for j: int in 5:
			var angle := (corner - 2 + j * 0.25) * PI * 0.5
			var n := Vector2(sin(angle), cos(angle))
			loop.point(c + n * rounding, n)
		if corner == 1 or corner == 3:
			for i: int in range(-8, 9):
				var x := clampf(edge * i / 8.0, -edge + 0.010, edge - 0.010)
				loop.point(Vector2(x * sign_y, half * sign_y), Vector2(0, sign_y))
	loop.point(loop.section[0], loop.normals[0])
	_loops.append(loop)


func _ring(loop: Loop, origin: Vector3, up: Vector3, side: Vector3, distance: float, link: bool) -> void:
	var size := loop.section.size()
	var loop_data := Vector2(loop.length, loop.seed)
	for i: int in size:
		var point := loop.section[i]
		var n := loop.normals[i]
		var j := _points.size()
		_points.append(origin + up * (loop.radius + point.y) + side * point.x)
		_directions.append(up * n.y + side * n.x)
		# Use the signed width across the band. On a cord, use the angle
		# around the section so the extrusion grain also wraps underneath.
		var x := float(i) / SIDES if size == SIDES + 1 else point.x
		_uv.append(Vector2(x, distance))
		_loop_data.append(loop_data if size == SIDES + 1 else Vector2(loop.length, point.y))
		if link and i > 0:
			_indices.append(j - size - 1)
			_indices.append(j - size)
			_indices.append(j - 1)
			_indices.append(j - 1)
			_indices.append(j - size)
			_indices.append(j)


func _span(loop: Loop, top: bool) -> void:
	var last := loop.path.size() - 1
	for j: int in last + 1:
		var i := j if top else last - j
		var direction := loop.path[maxi(0, i - 1)].direction_to(loop.path[mini(last, i + 1)])
		var side := loop.up.cross(direction).normalized()
		var s := loop.distances[i]
		if not top:
			s = loop.length - PI * loop.radius - s
		_ring(loop, loop.path[i], loop.up if top else -loop.up, side, s, j > 0 or not top)


func _arc(loop: Loop, end: bool) -> void:
	var i := loop.path.size() - 1 if end else 0
	var along := loop.path[i - 1].direction_to(loop.path[i]) if end else loop.path[0].direction_to(loop.path[1])
	var side := loop.up.cross(along).normalized()
	var start := loop.distances[-1] if end else loop.length - PI * loop.radius
	# End the first arc one ring early. The return span supplies that
	# tangent. The final ring closes the UV seam on the upstream roller.
	for j: int in range(0 if end else 1, WRAP if end else WRAP + 1):
		var angle := PI * j / WRAP
		var radial := loop.up * cos(angle) + along * sin(angle)
		_ring(loop, loop.path[i], radial if end else -radial, side, start + loop.radius * angle, j > 0)


func build() -> ArrayMesh:
	# All loaded runs form one contiguous buffer. GsBelt only has to
	# update that prefix. The return and both arcs remain on the shafts.
	for loop: Loop in _loops:
		_span(loop, true)
	rest = _points.duplicate()
	for loop: Loop in _loops:
		_arc(loop, true)
		_span(loop, false)
		_arc(loop, false)
	var data := []
	data.resize(Mesh.ARRAY_MAX)
	data[Mesh.ARRAY_VERTEX] = _points
	data[Mesh.ARRAY_NORMAL] = _directions
	data[Mesh.ARRAY_TEX_UV] = _uv
	data[Mesh.ARRAY_TEX_UV2] = _loop_data
	data[Mesh.ARRAY_INDEX] = _indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, data, [], {}, Mesh.ARRAY_FLAG_USE_DYNAMIC_UPDATE)
	return mesh
