extends RefCounted
## Give the two tiers of steel crossmembers a framed opening at each bow.
## Dimensions are in the distributor assembly space of distributor.py.
const HALF_SLOT := 0.068 # inner edge of the existing station hanger
const HALF_BAR := 0.015
const TIE := PinDeck.SPOT_SPACING_M * 0.25
static var _frames := {}


static func mount(deck: PinDeck) -> void:
	var frame := deck._part(&"distributor.assembly") as MeshInstance3D
	if frame == null or deck._station_points.size() != 10:
		return
	var shell := frame.get_node("distributor_assembly__col/CollisionShape3D") as CollisionShape3D
	var id := frame.mesh.get_instance_id()
	if not _frames.has(id):
		var stations: Array[Vector3] = []
		for point: Vector3 in deck._station_points:
			stations.append(frame.to_local(point))
		var steel := _open_frame(frame.mesh, stations)
		var shape := steel.create_trimesh_shape()
		shape.backface_collision = (shell.shape as ConcavePolygonShape3D).backface_collision
		_frames[id] = [steel, shape]
	frame.mesh = _frames[id][0]
	shell.shape = _frames[id][1]


static func _open_frame(source: Mesh, stations: Array[Vector3]) -> ArrayMesh:
	var data := source.surface_get_arrays(0)
	var vertices: PackedVector3Array = data[Mesh.ARRAY_VERTEX]
	var indices: PackedInt32Array = data[Mesh.ARRAY_INDEX]
	var kept := PackedInt32Array()
	var bars := SurfaceTool.new()
	bars.begin(Mesh.PRIMITIVE_TRIANGLES)
	# The lower station hangers and upper rail supports share a row pitch.
	# The base of pin 1 also sweeps the front support on the upper tier.
	var members: Array[AABB] = [
		AABB(Vector3(-0.580, 0.130, stations[0].z + 0.230 - HALF_BAR), Vector3(1.16, 0.020, 0.030))
	]
	for row: int in 5:
		var z := stations[0].z + 0.130 - row * PinDeck.ROW_SPACING_M
		members.append(AABB(Vector3(-0.595, 0, z - HALF_BAR), Vector3(1.19, 0.015, 0.030)))
		members.append(AABB(Vector3(-0.580, 0.130, z - HALF_BAR), Vector3(1.16, 0.020, 0.030)))
	for i: int in range(0, indices.size(), 3):
		var a := vertices[indices[i]]
		var b := vertices[indices[i + 1]]
		var c := vertices[indices[i + 2]]
		if _member(a, b, c, members):
			continue
		kept.append(indices[i])
		kept.append(indices[i + 1])
		kept.append(indices[i + 2])
	# Align the right guide strips and their folded lips with the slot
	# sides. The shorter left strips already end ahead of the loaded bows.
	for i: int in vertices.size():
		var p := vertices[i]
		if p.y < 0.1499:
			continue
		if absf(p.x - 0.485) < 0.002:
			vertices[i].x += 0.048
		elif p.z < 0.376:
			if absf(p.x - 0.335) < 0.011:
				vertices[i].x += 0.049
			elif absf(p.x - 0.210) < 0.011:
				vertices[i].x += 0.018
			elif absf(p.x - 0.070) < 0.011:
				vertices[i].x += 0.008
	for bar: AABB in members:
		_bridge(bars, bar, stations, 0.100 if bar == members.front() else PinDeck.ROW_SPACING_M)
	data[Mesh.ARRAY_INDEX] = kept
	data[Mesh.ARRAY_VERTEX] = vertices
	var steel := ArrayMesh.new()
	steel.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, data)
	bars.commit(steel)
	for surface: int in steel.get_surface_count():
		steel.surface_set_material(surface, source.surface_get_material(0))
	return steel


static func _member(a: Vector3, b: Vector3, c: Vector3, members: Array[AABB]) -> bool:
	if absf(absf(a.x) - 0.595) > 0.0001 and absf(absf(a.x) - 0.580) > 0.0001:
		return false
	for bar: AABB in members:
		var bounds := bar.grow(0.0001)
		if bounds.has_point(a) and bounds.has_point(b) and bounds.has_point(c):
			return true
	return false


static func _bridge(bars: SurfaceTool, bar: AABB, stations: Array[Vector3], span: float) -> void:
	var gaps: Array[float] = []
	var z := bar.get_center().z
	for seat: Vector3 in stations:
		# The bow shifts each pin 74 mm forward as it drops.
		if z < seat.z - Pin.HEIGHT_M * 0.5 or z > seat.z + Pin.HEIGHT_M * 0.5 + 0.074:
			continue
		gaps.append(seat.x)
		if seat.z > z:
			continue
		# Join the two crossmembers straddling this seat.
		for x: float in [seat.x - TIE, seat.x + TIE]:
			_box(bars, Vector3(x, bar.get_center().y, z - span * 0.5),
				Vector3(2.0 * (TIE - HALF_SLOT), bar.size.y, span - bar.size.z))
	gaps.sort()
	var start := bar.position.x
	for x: float in gaps:
		var end := x - HALF_SLOT
		_box(bars, Vector3((start + end) * 0.5, bar.get_center().y, z), Vector3(end - start, bar.size.y, bar.size.z))
		start = x + HALF_SLOT
	_box(bars, Vector3((start + bar.end.x) * 0.5, bar.get_center().y, z), Vector3(bar.end.x - start, bar.size.y, bar.size.z))


static func _box(bars: SurfaceTool, center: Vector3, size: Vector3) -> void:
	var box := BoxMesh.new()
	box.size = size
	bars.append_from(box, 0, Transform3D(Basis.IDENTITY, center))
