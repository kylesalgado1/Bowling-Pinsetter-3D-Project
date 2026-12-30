extends RefCounted
## A pair of cord tracks carries the load through the station. Each track
## and its outboard cross rollers stay on the same rigid, hinged leaf.
## All dimensions below are visual fits inside the existing bearing span.
const Profile := preload("res://scripts/bowling/belt_profile.gd")
const PITCH := 0.014
const SLEEVE := 0.008
const Hardware := preload("res://scripts/bowling/belt_hardware.gd")
static var _models: Dictionary[Vector2, ArrayMesh] = {}
var _bracket := Hardware.new()
var _rolls := SurfaceTool.new()


static func fit(part: MeshInstance3D, slot: CollisionShape3D, surface: ShaderMaterial) -> float:
	var size := (slot.shape as BoxShape3D).size
	# The fixed pair shares a central origin. Each drop leaf has its own
	# pivot at its outside edge, hence the opposite sign in that frame.
	var side := signf(slot.position.x)
	if slot.get_parent() is RigidBody3D:
		side = -side
	var key := Vector2(side, size.z)
	if not _models.has(key):
		_models[key] = new()._build(size.z, side)
	part.mesh = _models[key]
	part.material_override = null
	part.set_surface_override_material(0, surface)
	part.set_surface_override_material(1, surface)
	return (size.z - 2.0 * (PITCH + Profile.CORD_R)) * 2.0 + TAU * PITCH


func _build(length: float, side: float) -> ArrayMesh:
	var z := length * 0.5 - PITCH - Profile.CORD_R
	var cord_x := -side * 0.012
	var axle_x := side * 0.013
	var web := Profile.new()
	var a := Vector3(cord_x, -PITCH, -z)
	var b := Vector3(cord_x, -PITCH, z)
	web.cord(PackedVector3Array([a, b]), PITCH)
	var mesh := web.build()
	_rolls.begin(Mesh.PRIMITIVE_TRIANGLES)
	# The return runs below a continuous saddle. Leave a visible space
	# between the two leaves so a pin can fall through when they open.
	_bracket.block(Vector3(0, -0.012, 0), Vector3(0.046, 0.005, 2.0 * z), Hardware.FRAME)
	_bracket.block(Vector3(cord_x, -0.008, 0), Vector3(0.020, 0.004, 2.0 * z - 0.018), Hardware.RECESS)
	for s: int in [-1, 1]:
		_bracket.block(Vector3(cord_x + s * 0.0083, -0.005, 0), Vector3(0.003, 0.009, 2.0 * z - 0.018), Hardware.BEARING)
		_bracket.block(Vector3(cord_x + s * 0.012, -0.014, 0), Vector3(0.002, 0.014, 2.0 * z + 0.011), Hardware.FRAME)
		var end := Vector3(cord_x, -PITCH, s * z)
		_bracket.drum(end, 0.008, 0.018, Hardware.POLYMER)
		_bracket.drum(end, 0.0035, 0.028, Hardware.STEEL)
		for face: int in [-1, 1]:
			var edge := end + Vector3.RIGHT * face * 0.0083
			_bracket.drum(edge, 0.012, 0.003, Hardware.POLYMER)
			_bracket.drum(end + Vector3.RIGHT * face * 0.014, 0.003, 0.002, Hardware.BEARING, Vector3.RIGHT, 6)
	# A common shaft turns the short transverse rollers. Their angular
	# travel is independent of the cord and comes from the same contact run.
	var span := length - 0.031
	var count := maxi(1, roundi(span / 0.071))
	var step := span / count
	var center := Vector3(axle_x, Profile.CORD_R - SLEEVE, 0)
	_bracket.drum(center, 0.0036, span + 0.012, Hardware.STEEL, Vector3.BACK, 12)
	for j: int in count:
		var hub := center + Vector3.BACK * (step * (j + 0.5) - span * 0.5)
		_sleeve(hub, step - 0.006)
	for j: int in count + 1:
		var hub := center + Vector3.BACK * (step * j - span * 0.5)
		_bracket.drum(hub, 0.0064, 0.004, Hardware.STEEL, Vector3.BACK)
		_bracket.block(hub + Vector3.DOWN * 0.006, Vector3(0.012, 0.009, 0.003), Hardware.BEARING)
	_rolls.index()
	_rolls.commit(mesh)
	return _bracket.finish(mesh)


func _sleeve(p: Vector3, length: float) -> void:
	var roll := CylinderMesh.new()
	roll.top_radius = SLEEVE
	roll.bottom_radius = SLEEVE
	roll.height = length
	roll.radial_segments = 16
	roll.rings = 0
	var data := roll.get_mesh_arrays()
	var points: PackedVector3Array = data[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = data[Mesh.ARRAY_NORMAL]
	var indices: PackedInt32Array = data[Mesh.ARRAY_INDEX]
	var basis := Basis(Vector3.RIGHT, PI * 0.5)
	for j: int in indices:
		var v := basis * points[j]
		var n := basis * normals[j]
		_rolls.set_normal(n)
		_rolls.set_uv(Vector2(n.x, n.y))
		_rolls.set_uv2(Vector2(-SLEEVE, v.z))
		_rolls.add_vertex(p + v)
