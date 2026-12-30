extends Node3D
## Fixed centering shoes on the ascending side. Coordinates are measured
## from the shaft line, with world Y as height above the deck.
const Pan := preload("res://scripts/bowling/elevator_pan.gd")
const ID := &"elevator.guides"
const ENTRY := Vector2(0.223, -0.319)
const THROAT := Vector2(0.194, 0.110)
const EXIT := Vector2(0.192, 0.195)
const REAR := 0.017
const FRONT := 0.083
const WEB := 0.238 # inside face of the existing entry deflector
static var _trays := {}
static var _steel: StandardMaterial3D
static var _cast: StandardMaterial3D
static var _bolt: CylinderMesh


func mount(lift: ElevatorDrive) -> void:
	name = "ElevatorGuides"
	var first: Dictionary = lift._shovels.front()
	var axis: Vector3 = first.rest.origin
	global_position = Vector3(axis.x, 0, axis.z)
	for flight: Dictionary in lift._shovels:
		_clearance(flight.node, flight.rest_angle)
	lift.mount_flights(self)
	# Install after the imported machine bodies on all four lanes.
	_build.call_deferred(lift._number)


func _build(lane: int) -> void:
	if _steel == null:
		_steel = StandardMaterial3D.new()
		_steel.albedo_color = Color("cfd0cc")
		_steel.metallic = 0.67
		_steel.roughness = 0.28
		_cast = StandardMaterial3D.new()
		_cast.albedo_color = Color("949690")
		_cast.metallic = 0.29
		_cast.roughness = 0.43
		_bolt = CylinderMesh.new()
		_bolt.top_radius = 0.005
		_bolt.bottom_radius = 0.005
		_bolt.height = 0.004
		_bolt.radial_segments = 6
		var fastener := _steel.duplicate() as StandardMaterial3D
		fastener.albedo_color = Color("4b4d4c")
		_bolt.material = fastener
	for side: float in [-1.0, 1.0]:
		var label := "Left" if side < 0 else "Right"
		var gauge := Vector2(0.005, 0)
		var strip := _prism([ENTRY, THROAT, EXIT, EXIT + gauge, THROAT + gauge, ENTRY + gauge], REAR, FRONT, side)
		var rib := _prism([ENTRY + gauge, THROAT + gauge, EXIT + gauge,
			Vector2(WEB, EXIT.y), Vector2(WEB, ENTRY.y)], REAR + 0.002, FRONT - 0.006, side)
		_part(label + "Shoe", _mesh(strip, _steel))
		_part(label + "Backing", _mesh(rib, _cast))
		# One convex surface spanning the bend keeps the pin from catching
		# on a seam as it leaves the slanted section.
		_contact(_fixture(label + "ShoeContact", lane), strip + rib)
		# A sloping load can clear the first shoe and then settle
		# sideways. Keep the second taper alongside the head until
		# the belly clears the shoe, before the frame crossbar.
		var mouth := Vector2(0.25, 0.21)
		var stop := Vector2(0.192, 0.59)
		var return_strip := _prism([mouth, stop, stop + gauge, mouth + gauge], 0.002, 0.105, side)
		_part(label + "ReturnGuide", _mesh(return_strip, _steel))
		_contact(_fixture(label + "ReturnContact", lane), return_strip)
		# The folded front cover leaves a slot for the rolled bead. Its
		# return stops 4 mm clear of the passing edge at 81 mm.
		var cover := _prism([ENTRY + gauge, THROAT + gauge, EXIT + gauge,
			Vector2(0.300, EXIT.y), Vector2(0.300, ENTRY.y)], 0.105, 0.110, side)
		var lip := _prism([ENTRY, THROAT, EXIT, EXIT + gauge, THROAT + gauge, ENTRY + gauge],
			0.084, 0.145, side)
		_part(label + "Cover", _mesh(cover, _cast))
		_part(label + "Lip", _mesh(lip, _steel))
		var body := _fixture(label + "CoverContact", lane)
		_contact(body, cover)
		_contact(body, lip)
		for i: int in 3:
			var bolt := _part(label + "Bolt" + str(i + 1), _bolt)
			bolt.position = Vector3(0.267 * side, -0.053 + i * 0.110, 0.112)
			bolt.rotation.x = PI * 0.5


## Keep the tray slot open between two separate pieces of steel.
func _fixture(label: String, lane: int) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = label
	body.set_meta(ComponentRegistry.META_COMPONENT, ComponentRegistry.mounted_id(ID, lane))
	body.collision_layer = PhysicsLayers.PIN_CONTACT
	body.collision_mask = 0
	body.physics_material_override = PhysicsMaterial.new()
	body.physics_material_override.friction = 0.055
	add_child(body)
	return body


static func _contact(body: StaticBody3D, points: PackedVector3Array) -> void:
	var solid := ConvexPolygonShape3D.new()
	solid.points = points
	solid.margin = 0.0001
	var contact := CollisionShape3D.new()
	contact.shape = solid
	body.add_child(contact)


func _part(label: String, mesh: Mesh) -> MeshInstance3D:
	var part := MeshInstance3D.new()
	part.name = label
	part.mesh = mesh
	add_child(part)
	return part


## The fixed ramp and moving shovel are interleaved at pickup. Replace
## the solid plate and front bead together, keeping the original hub,
## shaft, wheels and lever. The same faces are visible and collide.
static func _clearance(node: MeshInstance3D, rest_angle: float) -> void:
	var shell := node.find_children("*", "CollisionShape3D", true, false).front() as CollisionShape3D
	var key := node.mesh.get_instance_id()
	if not _trays.has(key):
		var pose := Basis(Vector3.RIGHT, deg_to_rad(rest_angle))
		var plate := _prism([Vector2(-0.225, 0.004),Vector2(0.225, 0.004),
			Vector2(0.225, 0.016), Vector2(-0.225, 0.016)],-0.003,0.003)
		var turn := Basis(Vector3.RIGHT, PI * 0.5)
		for i: int in plate.size():
			plate[i] = turn * plate[i]
		var cross := Basis(Vector3.BACK, Vector3.DOWN, Vector3.RIGHT)
		var profile := PackedVector2Array([Vector2(0.016,-0.003)])
		for i: int in range(-6, 7):
			profile.append(Vector2(0.073,0) + Vector2.from_angle(i * PI / 8.0) * 0.008)
		profile.append(Vector2(0.016,0.003))
		for i: int in range(-Pan.HALF_TEETH + 1, Pan.HALF_TEETH):
			var start := (i - 0.5) * Pan.TOOTH_PITCH + Pan.SLOT * 0.5
			var end := (i + 0.5) * Pan.TOOTH_PITCH - Pan.SLOT * 0.5
			var tooth := _prism(profile, start, end)
			for point: Vector3 in tooth:
				plate.append(cross * point)
		for i: int in plate.size():
			plate[i] = pose * plate[i]
		var mesh := _mesh(plate, node.mesh.surface_get_material(0))
		var attrs := node.mesh.surface_get_arrays(0)
		attrs[Mesh.ARRAY_INDEX] = _without_plate(attrs[Mesh.ARRAY_VERTEX], attrs[Mesh.ARRAY_INDEX], pose.inverse())
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, attrs)
		mesh.surface_set_material(1, node.mesh.surface_get_material(0))
		var old := shell.shape as ConcavePolygonShape3D
		var faces := old.get_faces()
		var shape := ConcavePolygonShape3D.new()
		shape.backface_collision = old.backface_collision
		var kept := _without_plate(faces, PackedInt32Array(range(faces.size())), pose.inverse())
		for index: int in kept:
			plate.append(faces[index])
		shape.set_faces(plate)
		_trays[key] = [mesh, shape]
	node.mesh = _trays[key][0]
	shell.shape = _trays[key][1]


static func _without_plate(vertices: PackedVector3Array, indices: PackedInt32Array, level: Basis) -> PackedInt32Array:
	var kept := PackedInt32Array()
	for i: int in range(0, indices.size(), 3):
		var tray := false
		for index: int in range(i, i + 3):
			var p := level * vertices[indices[index]]
			if absf(p.x) < 0.2251 and p.z > 0.015:
				tray = true
		if not tray:
			kept.append_array(indices.slice(i, i + 3))
	return kept


static func _prism(outline: PackedVector2Array, rear: float, front: float, side := 1.0) -> PackedVector3Array:
	var a := PackedVector3Array()
	var b := PackedVector3Array()
	for p: Vector2 in outline:
		a.append(Vector3(p.x * side, p.y, rear))
		b.append(Vector3(p.x * side, p.y, front))
	var faces := PackedVector3Array()
	var caps := Geometry2D.triangulate_polygon(outline)
	for k: int in range(0, caps.size(), 3):
		var i := caps[k]
		var j := caps[k + 1]
		var h := caps[k + 2]
		faces.append_array([a[i], a[j], a[h], b[h], b[j], b[i]])
	if Geometry2D.is_polygon_clockwise(outline):
		a.reverse()
		b.reverse()
	for i: int in a.size():
		faces.append_array([a[i - 1], b[i - 1], b[i], a[i - 1], b[i], a[i]])
	if side < 0:
		faces.reverse()
	return faces


static func _mesh(faces: PackedVector3Array, material: Material) -> ArrayMesh:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	surface.set_material(material)
	surface.set_smooth_group(-1)
	for p: Vector3 in faces:
		surface.add_vertex(p)
	surface.generate_normals()
	return surface.commit()
