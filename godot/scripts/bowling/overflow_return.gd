extends RefCounted
## GS Operations and Service Manual, figs. 1-8, 1-11 and 5-25. Each
## outside run has its own chute. Their sleeves point in toward the band.
## The left chute follows tools/blender/pinsetter/distributor.py, the right one
## stands further out (docs/adr/0015). Jolt resolves the falling pin against
## the same triangles that form the visible sleeve.

const Layout := preload("res://scripts/bowling/distributor_layout.gd")
const Metal := preload("res://scripts/bowling/sheet_metal.gd")
const LIP := 0.42 # both necks of the stock steel, from the middle of the lane
const LEAN := 0.11 # of a sock toward the middle, from the neck to the lower end
## The table is not in the middle of the lane, and its outer right lane lies further out than the left
## one. The right chute follows it, so that a pin tips straight off its belts there too. It leaves room
## for a ball in the mechanic's hands between the sock and the side frame (pit_inspection.gd). Both
## numbers are a gameplay_assumption (docs/adr/0015).
const LIP_RIGHT := 0.50
const LEAN_RIGHT := 0.15
const HALF := Pin.HEIGHT_M * 0.5
const PRELOAD_N := 24.0
const FABRIC := Color("4d4e47")
const LOOP := Color("8f897b")
const STEEL := Color("5d6468")
const FRONT := -19.4985 # of the chutes
const SHEET := 0.003
static var _throat: Array = [] # mesh, collision shapes and those of the wings, the same on all lanes

## Replace the closed solid placeholders with open, double-sided sleeves.
## Keep the part itself and its registered steel ramp and clamp geometry.
static func install(chute: Node3D) -> void:
	var stock := chute.get_node_or_null("distributor_overflow_chute__mesh_01") as MeshInstance3D
	if stock == null or chute.has_node("OverflowSockLeft"):
		return
	stock.visible = false
	_open_throat(chute as MeshInstance3D)
	for side: float in [-1.0, 1.0]:
		var start := _neck(chute.global_position, side)
		var end := _hem(chute.global_position, side)
		var sleeve := _tube(chute, start, end, 0.071, FABRIC, "OverflowSockLeft" if side < 0.0 else "OverflowSockRight")
		var shape := CollisionShape3D.new()
		var shell := sleeve.mesh.create_trimesh_shape()
		shell.backface_collision = true
		shape.shape = shell
		var body := StaticBody3D.new()
		body.collision_layer = PhysicsLayers.PIN_CONTACT
		body.collision_mask = PhysicsLayers.LOOSE
		# Estimate for a slick fabric lining. With the default high
		# friction a tilted pin could self-lock on the sloping sleeve
		# even after its support had been taken out.
		var lining := PhysicsMaterial.new()
		lining.friction = 0.18
		body.physics_material_override = lining
		body.set_meta(ComponentRegistry.META_COMPONENT, ComponentRegistry.component_of(chute))
		body.add_child(shape)
		sleeve.add_child(body)
		_watch_support(sleeve, start.distance_to(end))
		var axis := start.direction_to(end)
		_tube(chute, end - axis * 0.018, end, 0.073, LOOP, "Hem")
		_tube(chute, start, start + axis * 0.024, 0.082, LOOP, "Band")


## Removing a held obstruction can leave a sleeping body balanced on
## empty space. Wake only sleepers in this sleeve when support leaves.
static func _watch_support(sleeve: Node3D, length: float) -> void:
	var sensor := Area3D.new()
	sensor.collision_layer = 0
	sensor.collision_mask = PhysicsLayers.HELD_PIN | PhysicsLayers.LOOSE | PhysicsLayers.PINS
	var volume := CylinderShape3D.new()
	volume.radius = 0.082
	volume.height = length
	var shape := CollisionShape3D.new()
	shape.shape = volume
	sensor.add_child(shape)
	sleeve.add_child(sensor)
	sensor.body_exited.connect(func(_removed: Node3D) -> void:
		for other: Node3D in sensor.get_overlapping_bodies():
			var body := other as RigidBody3D
			if body != null and body.sleeping and not body.freeze:
				body.sleeping = false)


## Each chute runs from the end of its lane to its sock, and its rear wall stops a pin that flies
## off the belts. The stock clamps and mounts stay, with a rolled rim for the turning pin. On the
## right they move out toward the lane, or the slanted wall would swing the pin round on its way in.
static func _open_throat(steel: MeshInstance3D) -> void:
	if _throat.is_empty():
		var data := steel.mesh.surface_get_arrays(0)
		var vertices := data[Mesh.ARRAY_VERTEX] as PackedVector3Array
		var index := data[Mesh.ARRAY_INDEX] as PackedInt32Array
		var kept := PackedInt32Array()
		for i: int in range(0, index.size(), 3):
			var rim := true
			var foot := true
			for k: int in 3:
				var p := vertices[index[i + k]]
				rim = rim and absf(p.y + 0.266) < 0.016
				foot = foot and p.z > -0.0085 and absf(absf(p.x) - LIP) < 0.021
			if rim or foot:
				kept.append_array(index.slice(i, i + 3))
		for i: int in vertices.size():
			var p := vertices[i]
			if absf(p.y + 0.266) < 0.016:
				var axis := Vector3(signf(p.x) * LIP, p.y, -0.319)
				vertices[i] = axis + (p - axis) * 1.32
			elif p.z > -0.0085:
				vertices[i].y = minf(p.y, -0.024) # the mounts end below the new floor
			if p.x > 0.0:
				vertices[i].x += _lip(1.0) - LIP
		data[Mesh.ARRAY_VERTEX] = vertices
		data[Mesh.ARRAY_INDEX] = kept
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, data)
		mesh.surface_set_material(0, steel.mesh.surface_get_material(0))
		var rims := mesh.create_trimesh_shape()
		rims.backface_collision = true
		var metal := Metal.new()
		metal.origin = steel.global_position * Vector3(0, 1, 1)
		_tray(metal, -1.0, Layout.LANES[0], 0.080)
		_tray(metal, 1.0, Layout.LANES[3], 0.068)
		metal.shapes.append([rims, Transform3D.IDENTITY])
		var pieces := metal.shapes.size()
		# The side walls reach up to the last stations, so that no pin leaves the lane before the chute.
		for wing: Array in [[-0.2505, -19.1640, -0.3010], [-0.4520, -19.3120, -0.4610], [0.4620, -19.3120, 0.4534]]:
			metal.wall(Vector3(wing[0], 0.0, wing[1]), Vector3(wing[2], 0.0, FRONT), 0.955, 1.060, STEEL, SHEET)
		_throat = [metal.finish(mesh), metal.shapes.slice(0, pieces), metal.shapes.slice(pieces)]
	steel.mesh = _throat[0]
	var body := steel.get_node("distributor_overflow_chute__col") as StaticBody3D
	# Painted steel worn smooth by the pins. Estimate, like the lining of the sock.
	var worn := PhysicsMaterial.new()
	worn.friction = 0.18
	body.physics_material_override = worn
	for old: Node in body.get_children():
		if old is CollisionShape3D:
			old.free()
	var pieces := Metal.new()
	pieces.shapes = _throat[1]
	pieces.mount(body)
	# The wings stand right behind the stops of stations 7 and 10. A pin meets both in one step, so
	# they must not spring back where the stop does not.
	var wings := StaticBody3D.new()
	wings.name = "Wings"
	wings.collision_layer = body.collision_layer
	wings.collision_mask = body.collision_mask
	wings.set_meta(ComponentRegistry.META_COMPONENT, ComponentRegistry.component_of(steel))
	var dull := PhysicsMaterial.new()
	dull.friction = 0.18
	dull.bounce = 0.5
	dull.absorbent = true
	wings.physics_material_override = dull
	steel.add_child(wings)
	var sides := Metal.new()
	sides.shapes = _throat[2]
	sides.mount(wings)


static func _tray(metal: Metal, side: float, lane: float, outside: float) -> void:
	const EDGE := -19.7475
	const BACK := -19.9035
	var lip := _lip(side)
	var near := [side * lane - 0.080, lip - 0.078]
	var far := [side * lane + outside, lip + 0.078]
	var at := func(x: float, y: float, z: float) -> Vector3: return Vector3(side * x, y, z)
	metal.plate(PackedVector3Array([at.call(near[0], 0.925, FRONT), at.call(far[0], 0.925, FRONT),
		at.call(far[1], 0.722, EDGE), at.call(near[1], 0.722, EDGE)]), SHEET, STEEL)
	for edge: Array in [near, far]:
		var out := Vector3.RIGHT * side * (SHEET if edge == far else -SHEET)
		metal.panel(PackedVector3Array([at.call(edge[0], 0.921, FRONT), at.call(edge[0], 1.060, FRONT),
			at.call(edge[1], 0.930, EDGE), at.call(edge[1], 0.718, EDGE)]), out, STEEL)
		metal.panel(PackedVector3Array([at.call(edge[1], 0.671, EDGE), at.call(edge[1], 0.930, EDGE),
			at.call(edge[1], 0.900, BACK), at.call(edge[1], 0.671, BACK)]), out, STEEL)
	metal.panel(PackedVector3Array([at.call(near[1], 0.671, BACK), at.call(near[1], 0.900, BACK),
		at.call(far[1], 0.900, BACK), at.call(far[1], 0.671, BACK)]), Vector3.FORWARD * SHEET, STEEL)
	# The square shaft ends in the round neck of the sock. A sloping sheet in each corner keeps the
	# crown of a pin off the rim.
	const MOUTH := -19.8275
	const NECK := 0.0745
	for corner: Vector2 in [Vector2(-1, -1), Vector2(-1, 1), Vector2(1, -1), Vector2(1, 1)]:
		var top: Vector3 = at.call(lip + corner.x * 0.078, 0.800, BACK if corner.y < 0.0 else EDGE)
		var one: Vector3 = at.call(lip + corner.x * NECK * cos(PI / 8.0), 0.668, MOUTH + corner.y * NECK * sin(PI / 8.0))
		var two: Vector3 = at.call(lip + corner.x * NECK * sin(PI / 8.0), 0.668, MOUTH + corner.y * NECK * cos(PI / 8.0))
		metal.panel(PackedVector3Array([top, one, two]), Vector3(side * corner.x, -0.4, corner.y).normalized() * SHEET, STEEL)


static func _tube(parent: Node3D, start: Vector3, end: Vector3, radius: float, color: Color, label: String) -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius + (0.009 if start.distance_to(end) > 0.1 else 0.0)
	mesh.bottom_radius = radius
	mesh.height = start.distance_to(end)
	mesh.cap_top = false
	mesh.cap_bottom = false
	mesh.radial_segments = 24
	var mat := StandardMaterial3D.new()
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.albedo_color = color
	mat.roughness = 0.96
	mesh.material = mat
	var tube := MeshInstance3D.new()
	tube.mesh = mesh
	tube.name = label
	parent.add_child(tube)
	tube.global_transform = Transform3D(Basis(Quaternion(Vector3.DOWN, start.direction_to(end))), start.lerp(end, 0.5))
	return tube


static func _lip(side: float) -> float:
	return LIP if side < 0.0 else LIP_RIGHT


static func _neck(mouth: Vector3, side: float) -> Vector3:
	return mouth + Vector3(_lip(side) * side, -0.266, -0.319)


static func _hem(mouth: Vector3, side: float) -> Vector3:
	var lean := LEAN if side < 0.0 else LEAN_RIGHT
	return mouth + Vector3((_lip(side) - lean) * side, -0.805, -0.333)


## The player's upright grip leaves the base 80 mm above the clamp.
## From this release pose both loose pins and distributor pins fall under
## gravity. The grip offset is an estimate.
static func sock_entry(mouth: Vector3, side: float) -> Transform3D:
	return Transform3D(Basis.IDENTITY, _neck(mouth, side) + Vector3.UP * 0.08)
