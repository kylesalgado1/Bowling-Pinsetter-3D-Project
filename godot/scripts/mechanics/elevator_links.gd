extends RefCounted
## The long shovel pins synchronize both strands, so each pair can share
## one set of native transforms. Jolt keeps the rig's swept envelopes for
## external collisions. The roller-to-tooth constraints live in C++.

const LinkShader := preload("res://shaders/elevator_links.gdshader")
static var _frame_mesh: ArrayMesh
static var _frame_contact: ConcavePolygonShape3D
static var _wheel_mesh: ArrayMesh
static var _link_mesh: ArrayMesh

var _instances := MultiMesh.new()
var _strands: Array[MultiMeshInstance3D] = []
var _wheels: Array[MeshInstance3D] = []
var _chain: MeshInstance3D
var _frame: MeshInstance3D


func _init(view: PinsetterView, record: Dictionary, solver: RefCounted) -> void:
	_frame = view._rig_node(&"elevator.assembly")
	_chain = view._rig_node(&"elevator.chain")
	var height: float = record.upper_gear.centre[2] - record.lower_gear.centre[2]
	var pitch: float = record.pitch_m / record.links_per_pitch
	var wheels: Vector4 = solver.sprockets(0.0)
	var shell := _frame.find_children("*", "CollisionShape3D", true, false).front() as CollisionShape3D
	if _frame_mesh == null:
		# The frame is still mounted at deck height. Refit only its moving
		# gear envelopes, axles and bearing plates to the new shaft line.
		var original := _chain.transform.translated(Vector3.UP * ElevatorDrive.DROP_M).affine_inverse()
		_frame_mesh = _strip_gears(_frame, original, record.chain_x[1], height)
		var old := shell.shape as ConcavePolygonShape3D
		var faces := old.get_faces()
		_lower_shafts(faces, original, record.chain_x[1], height)
		_frame_contact = ConcavePolygonShape3D.new()
		_frame_contact.backface_collision = old.backface_collision
		_frame_contact.set_faces(faces)
		_link_mesh = _link(pitch)
		_wheel_mesh = _wheel(wheels.z, int(wheels.w))
	_frame.mesh = _frame_mesh
	shell.shape = _frame_contact
	_instances.transform_format = MultiMesh.TRANSFORM_3D
	_instances.mesh = _link_mesh
	_instances.instance_count = int(record.shovels * record.links_per_pitch)
	_instances.custom_aabb = AABB(Vector3(-0.01, -height - 0.07, -0.07), Vector3(0.02, height + 0.14, 0.14))
	for x: float in record.chain_x:
		var strand := MultiMeshInstance3D.new()
		strand.name = "RollerChainLeft" if x < 0.0 else "RollerChainRight"
		strand.multimesh = _instances
		strand.position.x = x
		strand.layers = _chain.layers
		_chain.add_child(strand)
		_strands.append(strand)
		for y: float in [0.0, -height]:
			var wheel := MeshInstance3D.new()
			wheel.name = "Sprocket%d" % _wheels.size()
			wheel.mesh = _wheel_mesh
			wheel.position = _chain.transform * Vector3(x, y, 0)
			_frame.add_child(wheel)
			_wheels.append(wheel)
	# Keep the original mesh for selection and exploded snapshots.
	# A zero layer mask breaks light cleanup on the 4.7 Metal renderer.
	_chain.transparency = 1.0
	_chain.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func pose(solver: RefCounted, advance: float) -> void:
	_instances.buffer = solver.link_buffer(advance)
	var wheels: Vector4 = solver.sprockets(advance)
	for i: int in _wheels.size():
		_wheels[i].basis = Basis(Vector3.RIGHT, wheels[i % 2])


func sync_highlights() -> void:
	if _strands[0].material_overlay != _chain.material_overlay:
		for strand: MultiMeshInstance3D in _strands:
			strand.material_overlay = _chain.material_overlay
	if _wheels[0].material_overlay != _frame.material_overlay or _wheels[0].transparency != _frame.transparency:
		for wheel: MeshInstance3D in _wheels:
			wheel.material_overlay = _frame.material_overlay
			wheel.transparency = _frame.transparency


static func _lower_shafts(points: PackedVector3Array, inverse: Transform3D, x: float, height: float) -> void:
	for i: int in points.size():
		var p := inverse * points[i]
		var upper := Vector2(p.y, p.z).length()
		var lower := Vector2(p.y + height, p.z).length()
		var plate := absf(absf(p.z) - 0.050) < 0.0001 and (absf(p.y + 0.060) < 0.0001 or absf(p.y - 0.085) < 0.0001)
		var gear := absf(absf(p.x) - x) <= 0.0051 and minf(upper, lower) < 0.052
		if plate or gear or upper <= 0.0151 or lower <= 0.0121:
			points[i].y -= ElevatorDrive.DROP_M


## The stock 10 mm thick sprockets are baked into the frame. Remove
## only their triangles, preserving the shaft, bearings and all material data.
static func _strip_gears(frame: MeshInstance3D, inverse: Transform3D, x: float, height: float) -> ArrayMesh:
	var data := frame.mesh.surface_get_arrays(0)
	var points: PackedVector3Array = data[Mesh.ARRAY_VERTEX]
	var indices: PackedInt32Array = data[Mesh.ARRAY_INDEX]
	var keep := PackedInt32Array()
	for i: int in range(0, indices.size(), 3):
		var point := inverse * points[indices[i]]
		var radius := Vector2(minf(absf(point.y), absf(point.y + height)), point.z).length()
		if absf(absf(point.x) - x) <= 0.0051 and radius > 0.044 and radius < 0.052:
			continue
		keep.append(indices[i])
		keep.append(indices[i + 1])
		keep.append(indices[i + 2])
	_lower_shafts(points, inverse, x, height)
	data[Mesh.ARRAY_VERTEX] = points
	data[Mesh.ARRAY_INDEX] = keep
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, data)
	mesh.surface_set_material(0, frame.mesh.surface_get_material(0))
	return mesh


## Estimated roller diameter, stamped plate outline and rivet head.
## Link local +Y runs from this roller to the next. UV.x marks the
## plate side for the alternating inner/outer plate offset.
static func _link(pitch: float) -> ArrayMesh:
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var finish := ShaderMaterial.new()
	finish.shader = LinkShader
	tool.set_material(finish)
	var plate := PackedVector2Array()
	for i: int in 16:
		var p := Vector2.from_angle((i - 3.5) * TAU / 16.0) * 0.0054
		p.x += pitch if i < 8 else 0.0
		plate.append(p)
	for side: float in [-1.0, 1.0]:
		_prism(tool, plate, 0.0041 * side, 0.001, Color("747775"), side)
	_disc(tool, Vector2.ZERO, 0.0046, 0.0072, Color("424445"), 16)
	_disc(tool, Vector2.ZERO, 0.0024, 0.0122, Color("c5c6bd"), 16)
	tool.generate_normals()
	tool.index()
	return tool.commit()


## +Z at zero angle is a roller seat. Tooth flanks rise between
## adjacent rollers and the tips pass inside the two side plates.
static func _wheel(radius: float, teeth: int) -> ArrayMesh:
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var finish := StandardMaterial3D.new()
	finish.vertex_color_use_as_albedo = true
	finish.metallic = 0.6
	finish.roughness = 0.4
	tool.set_material(finish)
	var rim := PackedVector2Array()
	for i: int in teeth:
		# Fractions of a pitch and radial offsets in mm. Leave 0.32 mm
		# at the closest point on the roller pocket.
		for offset: Vector2 in [Vector2(0,-5), Vector2(0.17,-4.5), Vector2(0.285,-2.65), Vector2(0.335,0.5),
				Vector2(0.41,3.5), Vector2(0.59,3.5), Vector2(0.665,0.5), Vector2(0.715,-2.65), Vector2(0.83,-4.5)]:
			var angle := TAU * (i + offset.x) / teeth
			rim.append(Vector2(-sin(angle), cos(angle)) * (radius + offset.y * 0.001))
	_prism(tool, rim, 0.0, 0.0064, Color("9c9f9c"))
	_disc(tool, Vector2.ZERO, 0.044, 0.007, Color("6f7371"), 64)
	_disc(tool, Vector2.ZERO, 0.022, 0.011, Color("b4b7b4"), 40)
	_disc(tool, Vector2.ZERO, 0.015, 0.0112, Color("424546"), 32)
	for i: int in 5:
		var at := Vector2.from_angle(i * TAU / 5) * 0.034
		_disc(tool, at, 0.0048, 0.008, Color("454849"), 16)
		_disc(tool, at, 0.0035, 0.01, Color("bec0bd"), 6)
		_disc(tool, at, 0.0016, 0.0101, Color("3e4142"), 6)
	tool.generate_normals()
	tool.index()
	return tool.commit()


static func _disc(tool: SurfaceTool, center: Vector2, radius: float, depth: float, tint: Color, count: int) -> void:
	var outline := PackedVector2Array()
	for i: int in count:
		outline.append(center + radius * Vector2.from_angle(i * TAU / count))
	_prism(tool, outline, 0.0, depth, tint)


static func _prism(tool: SurfaceTool, outline: PackedVector2Array, x: float, depth: float, tint: Color, side := 0.0) -> void:
	var center := Vector2.ZERO
	for point: Vector2 in outline:
		center += point
	center /= outline.size()
	tool.set_smooth_group(-1)
	tool.set_uv(Vector2(side, 0))
	tool.set_color(tint.srgb_to_linear())
	var width := Vector3.RIGHT * depth
	var hub := Vector3(x - depth * 0.5, center.x, center.y)
	var a := Vector3(hub.x, outline[-1].x, outline[-1].y)
	for point: Vector2 in outline:
		var b := Vector3(hub.x, point.x, point.y)
		for p: Vector3 in [hub, a, b, hub + width, b + width, a + width, a, a + width, b, b, a + width, b + width]:
			tool.add_vertex(p)
		a = b
