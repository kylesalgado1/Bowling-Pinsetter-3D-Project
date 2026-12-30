extends RefCounted
## GS Operations and Service Manual, figs. 1-8, 1-11 and 5-25. Each
## outside run has its own chute. Their sleeves point in toward the band.
## Dimensions follow tools/blender/pinsetter/distributor.py. Jolt resolves
## the falling pin against the same triangles that form the visible sleeve.

const INNER := 0.14
const OUTER := 0.41
const LIP := 0.42
const HALF := Pin.HEIGHT_M * 0.5
const PRELOAD_N := 24.0
const FABRIC := Color("4d4e47")
const LOOP := Color("8f897b")
const LEFT := [8, 5, 2, 1, 4, 7]
const RIGHT := [9, 6, 3, 10]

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


## The stock ramp extends into the clamp opening. Trim its downstream
## lip and flare the rolled rim for the turning pin. Keep the visible
## steel and its collision on exactly the same triangles.
static func _open_throat(steel: MeshInstance3D) -> void:
	var data := steel.mesh.surface_get_arrays(0)
	var vertices := data[Mesh.ARRAY_VERTEX] as PackedVector3Array
	for i: int in vertices.size():
		var p := vertices[i]
		if absf(p.y + 0.266) < 0.016:
			var axis := Vector3(signf(p.x) * LIP, p.y, -0.319)
			vertices[i] = axis + (p - axis) * 1.32
		elif p.z < -0.15:
			vertices[i] += Vector3(signf(p.x) * (0.031 if absf(p.x) > LIP else -0.012), 0.052, 0.062)
	data[Mesh.ARRAY_VERTEX] = vertices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, data)
	mesh.surface_set_material(0, steel.mesh.surface_get_material(0))
	steel.mesh = mesh
	var body := steel.get_node("distributor_overflow_chute__col") as StaticBody3D
	var shell := mesh.create_trimesh_shape()
	shell.backface_collision = true
	(body.get_child(0) as CollisionShape3D).shape = shell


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


static func _neck(mouth: Vector3, side: float) -> Vector3:
	return mouth + Vector3(LIP * side, -0.266, -0.319)


static func _hem(mouth: Vector3, side: float) -> Vector3:
	return mouth + Vector3(0.31 * side, -0.805, -0.333)


## The player's upright grip leaves the base 80 mm above the clamp.
## From this release pose both loose pins and distributor pins fall under
## gravity. The grip offset is an estimate.
static func sock_entry(mouth: Vector3, side: float) -> Transform3D:
	return Transform3D(Basis.IDENTITY, _neck(mouth, side) + Vector3.UP * 0.08)
