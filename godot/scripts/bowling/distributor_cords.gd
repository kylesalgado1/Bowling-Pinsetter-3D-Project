extends RefCounted
## Lead the longitudinal cord pairs around the open station throats on
## both runs of each loop. Keep the original pulleys and crossover belts.
const Profile := preload("res://scripts/bowling/belt_profile.gd")
const STEPS := 16 # GsBelt::intervals
const TIE := PinDeck.SPOT_SPACING_M * 0.25
const HALF_GAP := 0.025
const RAIL_HALF := 0.0105
const SLOT_HALF := 0.068
static var _meshes := {}
var inner_shaft: Vector3
var outer_shaft: Vector3
var _inner: Vector4
var _outer: Vector4
var _xs: Dictionary[int, PackedFloat32Array] = {}
var _tangent: Dictionary[int, PackedInt32Array] = {}


func mount(deck: PinDeck, belt: MeshInstance3D) -> void:
	inner_shaft = deck._part(&"distributor.crossover_shaft.03").global_position
	outer_shaft = deck._part(&"distributor.crossover_shaft.04").global_position
	var rail := deck._part(&"distributor.belt_rail") as MeshInstance3D
	var middle := belt.to_local(deck._part(&"distributor.middle_shaft").global_position).z
	var rear := belt.to_local(deck._part(&"distributor.rear_shaft").global_position).z
	var front := belt.to_local(deck._part(&"distributor.pulley").global_position).z
	var idler := belt.get_aabb().position.z + belt.get_aabb().size.y * 0.5
	# Pin each bend to a node of the tension grid. The inner pair
	# clears rows two and four and the outer pair only opens at row four.
	var dx := (middle - idler) / STEPS
	_inner = Vector4(idler + 2 * dx, idler + 4 * dx, middle - 3 * dx, middle)
	dx = (front - rear) / STEPS
	_outer = Vector4(rear - 0.065, rear + dx - 0.065, front - 11 * dx, front - 9 * dx)
	for part: MeshInstance3D in [belt, rail]:
		var id := part.mesh.get_instance_id()
		if not _meshes.has(id):
			var routed := _route(part.mesh, part == rail)
			_meshes[id] = [routed, routed.create_trimesh_shape()]
		var finish := part.get_surface_override_material(0)
		part.mesh = _meshes[id][0]
		part.set_surface_override_material(0, finish)
		var collider := part.get_child(0).get_child(0) as CollisionShape3D
		collider.shape = _meshes[id][1]


## Reconstruct paired centre lines on the same idlers and at the same
## grid points as the contact strips, on both sides of each station.
func profile(belt: MeshInstance3D, deck: PinDeck) -> Profile:
	var result := Profile.new()
	var wheels := preload("res://scripts/bowling/belt_pulleys.gd").new()
	var box := belt.get_aabb()
	var pitch := box.size.y * 0.5 - Profile.CORD_R
	var y := box.get_center().y
	var front := belt.to_local(deck._part(&"distributor.pulley").global_position).z
	var rear := belt.to_local(deck._part(&"distributor.rear_shaft").global_position).z
	var middle := belt.to_local(deck._part(&"distributor.middle_shaft").global_position).z
	var idler := box.position.z + box.size.y * 0.5
	var drive := belt.to_local(deck._part(&"distributor.transport_drive").global_position)
	wheels.add(&"distributor.rear_shaft", Vector3(drive.x, y, rear), Vector3.RIGHT, true)
	wheels.add(&"distributor.middle_shaft", Vector3(0.05, y, middle))
	for side: int in [-1, 1]:
		var a := belt.to_local(inner_shaft)
		var b := belt.to_local(outer_shaft)
		a.x = absf(a.x) * side
		b.x = absf(b.x) * side
		var across := a.direction_to(b).cross(Vector3.UP)
		for offset: float in [-HALF_GAP, HALF_GAP]:
			var inner := _pair_cord(side * (PinDeck.INNER_BELT_X + offset), y, idler, middle)
			var outer := _pair_cord(side * (0.410 + offset), y, front, rear)
			result.cord(inner, pitch)
			result.cord(outer, pitch)
			wheels.add(&"distributor.assembly", inner[0])
			wheels.add(&"distributor.middle_shaft", inner[-1])
			wheels.add(&"distributor.rear_shaft", Vector3(inner[0].x, y, rear))
			wheels.add(&"distributor.rear_shaft", outer[-1])
			wheels.add(&"distributor.pulley", outer[0])
			var crossover := PackedVector3Array()
			for j: int in 5:
				crossover.append(a.lerp(b, j / 4.0) + across * offset)
			result.cord(crossover, pitch)
			var first := 1 if side < 0 else 3
			wheels.add("distributor.crossover_shaft.%02d" % first, crossover[0], across)
			wheels.add("distributor.crossover_shaft.%02d" % (first + 1), crossover[-1], across)
	wheels.fit(deck, belt)
	return result


func _pair_cord(x: float, y: float, start: float, finish: float) -> PackedVector3Array:
	var path := PackedVector3Array()
	for i: int in STEPS + 1:
		var p := Vector3(x, y, lerpf(start, finish, float(i) / STEPS))
		p.x = _x(p, false)
		if _at_roller(p):
			p.z = _outer.x
		path.append(p)
	# Ease the corners within the guide groove. Limit the departure from
	# the physical centre line to 1 mm. Approach the wheel square to its
	# axle so the cord sits in the groove throughout the return arc.
	var fitted := PackedVector3Array([path[0]])
	for i: int in range(1, STEPS):
		var incoming := path[i - 1].direction_to(path[i])
		var outgoing := path[i].direction_to(path[i + 1])
		var turn := incoming.distance_to(outgoing)
		if turn < 0.01:
			fitted.append(path[i])
			continue
		var trim := minf(0.017, 0.004 / turn)
		var a := path[i] - incoming * trim
		var b := path[i] + outgoing * trim
		for j: int in 5:
			var u := j * 0.25
			fitted.append(a.lerp(path[i], u).lerp(path[i].lerp(b, u), u))
	var approach := path[-2].direction_to(path[-1])
	if absf(approach.x) > 0.001:
		var straight := Vector3.BACK * signf(approach.z)
		var lead := minf(0.014, 0.003 / absf(approach.x))
		var end := path[-1]
		var a := end - approach * (lead * 2.0)
		for j: int in 4:
			fitted.append(a.bezier_interpolate(end - approach * lead, end - straight * lead, end, j * 0.25))
		fitted.append(end - straight * 0.0008)
	fitted.append(path[-1])
	return fitted


func _x(p: Vector3, rail: bool) -> float:
	var x := absf(p.x)
	var inner := x < PinDeck.SPOT_SPACING_M
	var lane := PinDeck.INNER_BELT_X if inner else 0.410
	var side := signf(x - lane)
	var old := lane + side * HALF_GAP
	var target := TIE * ((2 if inner else 6) + side)
	var bend := _inner if inner else _outer
	var u := clampf(minf(inverse_lerp(bend.x, bend.y, p.z), inverse_lerp(bend.w, bend.z, p.z)), 0.0, 1.0)
	# The grooved rail sits on the narrow tie. Keep its lips just
	# outside the 12 mm cord and inside the edge of the opening.
	var offset := x - old
	if rail:
		offset = signf(offset) * remap(absf(offset), 0.0075, RAIL_HALF, 0.0065, TIE - SLOT_HALF)
	return signf(p.x) * lerpf(x, target + offset, u)


## The solver pins both rows of the grid cell above the rear pulley.
## Keep the incoming cords together until the tangent at the shaft.
func _at_roller(p: Vector3) -> bool:
	return absf(p.x) < PinDeck.SPOT_SPACING_M and absf(p.z - _inner.x) < 0.0001


## The solver updates sag, leaving the axial grid and cross-section
## unchanged. Cache the lateral coordinate once per moving span.
func route_faces(run: int, faces: PackedVector3Array) -> void:
	if run > 4 or faces.is_empty():
		return
	if not _xs.has(run):
		var lateral := PackedFloat32Array()
		var tangent := PackedInt32Array()
		for p: Vector3 in faces:
			if _at_roller(p):
				tangent.append(lateral.size())
			lateral.append(_x(p, false))
		_xs[run] = lateral
		_tangent[run] = tangent
	var xs := _xs[run]
	for i: int in faces.size():
		faces[i].x = xs[i]
	for i: int in _tangent[run]:
		faces[i].z = _outer.x


func _route(source: Mesh, rail: bool) -> ArrayMesh:
	var data := source.surface_get_arrays(0)
	var points: PackedVector3Array = data[Mesh.ARRAY_VERTEX]
	var indices: PackedInt32Array = data[Mesh.ARRAY_INDEX]
	var uv := PackedVector2Array()
	if rail:
		uv.resize(points.size())
	else:
		uv = data[Mesh.ARRAY_TEX_UV]
	var mesh := SurfaceTool.new()
	mesh.begin(Mesh.PRIMITIVE_TRIANGLES)
	mesh.set_smooth_group(-1)
	for i: int in range(0, indices.size(), 3):
		var a := indices[i]
		var b := indices[i + 1]
		var c := indices[i + 2]
		var dz := maxf(absf(points[a].z - points[b].z), absf(points[a].z - points[c].z))
		if dz < 1.0:
			# Only the end caps on the rails move. The short crossover
			# spans and the existing pulley wraps keep their original UVs.
			for j: int in [a, b, c]:
				_vertex(mesh, points[j], uv[j], rail, rail)
			continue
		# Start at the lone vertex on one end of each long triangle.
		if is_equal_approx(points[a].z, points[b].z):
			a = indices[i + 2]
			b = indices[i]
			c = indices[i + 1]
		elif is_equal_approx(points[a].z, points[c].z):
			a = indices[i + 1]
			b = indices[i + 2]
			c = indices[i]
		var cuts := PackedFloat32Array()
		if rail:
			var bends := _inner if absf(points[a].x) < PinDeck.SPOT_SPACING_M else _outer
			for k: int in 4:
				var u := inverse_lerp(points[a].z, points[b].z, bends[k])
				if u > 0.0 and u < 1.0:
					cuts.append(u)
			cuts.sort()
		else:
			for k: int in range(1, STEPS):
				cuts.append(float(k) / STEPS)
		cuts.append(1.0)
		var left := points[a]
		var right := left
		var ul := uv[a]
		var ur := ul
		for u: float in cuts:
			var l := points[a].lerp(points[b], u)
			var r := points[a].lerp(points[c], u)
			var vl := uv[a].lerp(uv[b], u)
			var vr := uv[a].lerp(uv[c], u)
			_vertex(mesh, left, ul, rail)
			_vertex(mesh, l, vl, rail)
			_vertex(mesh, r, vr, rail)
			if left != right:
				_vertex(mesh, left, ul, rail)
				_vertex(mesh, r, vr, rail)
				_vertex(mesh, right, ur, rail)
			left = l
			right = r
			ul = vl
			ur = vr
	mesh.generate_normals()
	mesh.index()
	mesh.set_material(source.surface_get_material(0))
	return mesh.commit()


func _vertex(mesh: SurfaceTool, p: Vector3, uv: Vector2, rail: bool, route := true) -> void:
	if route:
		p.x = _x(p, rail)
		if _at_roller(p):
			p.z = _outer.x
	mesh.set_uv(uv)
	mesh.add_vertex(p)
