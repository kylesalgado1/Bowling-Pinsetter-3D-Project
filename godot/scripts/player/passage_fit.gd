extends RefCounted
## Fit the inner side of each odd machine to its partner. The pinsetter
## pivot is the headpin spot. Translating that pivot would also displace
## the table, sweep, pit door and accelerator from their lane fixtures.

const FRAME_SHIFT_M: float = 0.060
const TUBE_M: float = 0.040
## sweep.py places the shaft support at x=0.59 and the right hanger
## from x=0.69 outwards. Split in the empty space between them.
const HANGER_SPLIT_M: float = 0.64
## Static parts attached to the side frame in tools/blender/pinsetter.
## Only their outboard ends follow the posts. The sweep guide and shaft,
## tower guide, roller bearings and distributor belts retain their axes.
const FRAME_TIES: Array[StringName] = [
	&"distributor_assembly", &"elevator_assembly", &"tower_assembly", &"ball_return_assembly",
	&"sweep_motor__mesh_01", &"sweep_motor__mesh_02",
]

## Keep existing wire routes and pulley planes referenced to the original
## lane centre. On paired machines the right leads now run inside the frame.
const DRIVE_CLEARANCE_M: float = 0.38
const LIMIT_M: float = (CenterBuilding.LANE_PITCH_M - DRIVE_CLEARANCE_M) * 0.5
const OUTER_EDGE_M: float = LIMIT_M - 0.0015
const WIRE_BAND_M: float = 0.013
const PLATE_EDGE_M: float = LIMIT_M - 0.01
const RIM_HALF_M: float = 0.0056
const BELT_PLANE_M: float = -(OUTER_EDGE_M - RIM_HALF_M)
const RIGHT_WIRES: Array[StringName] = [
	&"wiring_switch_oor", &"wiring_ball_lift_cable", &"wiring_foul_optical_trigger_cable",
]


static func apply(root: Node3D, lane: int) -> void:
	var local: Transform3D = root.global_transform.affine_inverse()
	if lane > 1:
		_route_wire(root, local, &"wiring_switch_ts1", -1.0)
		_fit_drive(root, local)
	if CenterBuilding.shares_accelerator(lane):
		_move_inner_frame(root, local)
	if lane <= CenterBuilding.NEIGHBOUR_LANES:
		for part: StringName in RIGHT_WIRES:
			_route_wire(root, local, part, 1.0)


static func _move_inner_frame(root: Node3D, local: Transform3D) -> void:
	var frame: MeshInstance3D = root.find_child("pinsetter_assembly", true, false) as MeshInstance3D
	var bounds: AABB = local * frame.global_transform * frame.get_aabb()
	# The right sweep guide ends 7.5 mm inside the square tube. Split
	# there so the guide brackets extend but the rolling track stays put.
	var inside: float = bounds.end.x - TUBE_M
	var edge: float = inside - 0.001
	_fit_mesh(frame, local, edge, FRAME_SHIFT_M)
	for part: StringName in FRAME_TIES:
		var mesh: MeshInstance3D = root.find_child(part, true, false) as MeshInstance3D
		# Include the tower foot's 6 mm upright tab as a whole.
		var cut: float = edge - 0.006 if part == &"tower_assembly" else edge
		_fit_mesh(mesh, local, cut, FRAME_SHIFT_M)
		if part.begins_with("sweep_motor__mesh_"):
			_add_hanger_collision(mesh, local)


## The GLB gives the motor a body but its hanger and bearing are visual
## submeshes. Include just the shifted end in that same static body.
static func _add_hanger_collision(mesh: MeshInstance3D, local: Transform3D) -> void:
	var body: StaticBody3D = mesh.get_parent().get_node("sweep_motor__col") as StaticBody3D
	var pose: Transform3D = local * mesh.global_transform
	var faces: PackedVector3Array = mesh.mesh.get_faces()
	var support: PackedVector3Array = PackedVector3Array()
	for i: int in range(0, faces.size(), 3):
		if (pose * faces[i]).x >= HANGER_SPLIT_M:
			support.append_array(faces.slice(i, i + 3))
	var shape: ConcavePolygonShape3D = ConcavePolygonShape3D.new()
	shape.set_faces(support)
	var collision: CollisionShape3D = CollisionShape3D.new()
	collision.shape = shape
	collision.transform = body.global_transform.affine_inverse() * mesh.global_transform
	body.add_child(collision)


## Bear the shifted base tube on the original kickback. The three shoes
## start at the old inboard face and end flush against the new tube.
## The shared housing stops 3 mm below the kickback top.
static func _add_frame_shoes(mesh: ArrayMesh, bounds: AABB) -> void:
	var shoe: BoxMesh = BoxMesh.new()
	shoe.size = Vector3(FRAME_SHIFT_M, 0.020, 0.060)
	for t: float in [0.025, 0.50, 0.70]:
		var center: Vector3 = Vector3(bounds.end.x - TUBE_M + 0.5 * FRAME_SHIFT_M,
			bounds.position.y + shoe.size.y * 0.5, lerpf(bounds.position.z, bounds.end.z, t))
		var data: Array = shoe.get_mesh_arrays()
		var points: PackedVector3Array = data[Mesh.ARRAY_VERTEX]
		for i: int in points.size():
			points[i] += center
		data[Mesh.ARRAY_VERTEX] = points
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, data)
		mesh.surface_set_material(mesh.get_surface_count() - 1, mesh.surface_get_material(0))


## The original 29 mm rim is wider than the 14 mm between rail and passage.
## Narrow only the axial width of each rim around the unchanged 8 mm belt.
## Preserve both turning radii, the motor case and the inner shaft ends.
static func _fit_drive(root: Node3D, local: Transform3D) -> void:
	var pulley: MeshInstance3D = root.find_child("sweep_middle_pulley", true, false) as MeshInstance3D
	if pulley == null:
		return
	var plane: float = (local * pulley.global_transform).origin.x
	for part: String in ["sweep_middle_pulley", "sweep_drive_belt", "sweep_motor"]:
		var node: MeshInstance3D = root.find_child(part, true, false) as MeshInstance3D
		if node == null:
			continue
		var bounds: AABB = local * node.global_transform * node.get_aabb()
		if bounds.position.x >= -LIMIT_M:
			continue
		var scale_x: float = 1.0 if part == "sweep_drive_belt" else RIM_HALF_M / (plane - bounds.position.x)
		_fit_mesh(node, local, -LIMIT_M, BELT_PLANE_M - plane * scale_x, scale_x)


## Translate just the two bends of the outermost run as a unit. This keeps
## the cross section round and the terminal and overhead trunk connected.
static func _route_wire(root: Node3D, local: Transform3D, part: StringName, side: float) -> void:
	var node: MeshInstance3D = root.find_child(part, true, false) as MeshInstance3D
	if node == null:
		return
	var bounds: AABB = local * node.global_transform * node.get_aabb()
	var reach: float = bounds.end.x if side > 0.0 else -bounds.position.x
	if reach > LIMIT_M:
		# The two leads descending beyond the ends of the frame also need to
		# clear the steel plate.
		var edge: float = PLATE_EDGE_M if bounds.position.y < ServiceAisle.Catwalk.DECK_Y else OUTER_EDGE_M
		_fit_mesh(node, local, side * (reach - WIRE_BAND_M), side * (edge - reach))


static func _shift(points: PackedVector3Array, pose: Transform3D, edge: float, shift: float, scale_x: float) -> PackedVector3Array:
	var axis: Vector3 = pose.basis.inverse() * Vector3.RIGHT
	for i: int in points.size():
		var point: Vector3 = pose * points[i]
		# The foul sensor lead continues forward under the mask. Keep its far end fixed.
		if point.z > ServiceAisle.Catwalk.REAR_Z:
			continue
		if (edge < 0.0 and point.x <= edge) or (edge > 0.0 and point.x >= edge):
			points[i] += axis * (shift + point.x * (scale_x - 1.0))
	return points


## All fitted pieces are static. Rebuild only this mesh's direct collision
## from the same triangles. Children with their own motion keep their shapes.
static func _fit_mesh(node: MeshInstance3D, local: Transform3D, edge: float, shift: float, scale_x: float = 1.0) -> void:
	var pose: Transform3D = local * node.global_transform
	var fitted: ArrayMesh = ArrayMesh.new()
	for surface: int in node.mesh.get_surface_count():
		var data: Array = node.mesh.surface_get_arrays(surface)
		data[Mesh.ARRAY_VERTEX] = _shift(data[Mesh.ARRAY_VERTEX], pose, edge, shift, scale_x)
		fitted.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, data)
		fitted.surface_set_material(surface, node.mesh.surface_get_material(surface))
	if node.name == &"pinsetter_assembly":
		_add_frame_shoes(fitted, node.get_aabb())
	node.mesh = fitted
	for collider: CollisionShape3D in node.find_children("*", "CollisionShape3D", true, false):
		if collider.get_parent().get_parent() != node:
			continue
		collider.shape = fitted.create_trimesh_shape()
