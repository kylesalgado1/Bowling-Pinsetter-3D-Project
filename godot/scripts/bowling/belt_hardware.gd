extends RefCounted
## Batch small fixed fittings in the frame of the belt or hinge, without
## creating extra physics bodies or a draw call for every fastener.
const STEEL := Color("abada9")
const FRAME := Color("4b4d4b")
const POLYMER := Color("cfccb9")
const BEARING := Color("5d5f5f")
const RECESS := Color("2a2b2c")
var _surface := SurfaceTool.new()


func _init() -> void:
	_surface.begin(Mesh.PRIMITIVE_TRIANGLES)


func block(p: Vector3, size: Vector3, tint: Color) -> void:
	var box := BoxMesh.new()
	box.size = size
	_add(box, p, Basis.IDENTITY, tint)


func drum(p: Vector3, radius: float, width: float, tint: Color, axis := Vector3.RIGHT, sides := 16) -> void:
	var wheel := CylinderMesh.new()
	wheel.top_radius = radius
	wheel.bottom_radius = radius
	wheel.height = width
	wheel.radial_segments = sides
	wheel.rings = 0
	_add(wheel, p, Basis(Quaternion(Vector3.UP, axis)), tint)


func bolt(p: Vector3, axis := Vector3.UP, r := 0.0055) -> void:
	drum(p + axis * r * 0.11, r * 1.42, r * 0.22, BEARING, axis)
	drum(p + axis * r * 0.52, r, r * 0.60, STEEL, axis, 6)
	drum(p + axis * r * 0.835, r * 0.46, r * 0.04, RECESS, axis, 6)


func _add(part: PrimitiveMesh, p: Vector3, basis: Basis, tint: Color) -> void:
	var data := part.get_mesh_arrays()
	var points: PackedVector3Array = data[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = data[Mesh.ARRAY_NORMAL]
	var indices: PackedInt32Array = data[Mesh.ARRAY_INDEX]
	_surface.set_color(tint.srgb_to_linear())
	for j: int in indices:
		_surface.set_normal(basis * normals[j])
		_surface.add_vertex(p + basis * points[j])


func finish(mesh: ArrayMesh = null) -> ArrayMesh:
	_surface.index()
	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.metallic = 0.36
	material.roughness = 0.46
	_surface.set_material(material)
	return _surface.commit(mesh)


## The two bent frame flanges follow the fitted axle centres. The slotted
## ends take the tension adjusters. Keep the lip below the running face
## and out of the ball door. The red drive pulley is part of the rig.
static func band_frame(box: AABB) -> ArrayMesh:
	var kit := new()
	var radius := box.size.y * 0.5
	var z0 := box.position.z + radius
	var z1 := box.end.z - radius
	var span := z1 - z0
	for side: int in [-1, 1]:
		var x := side * (box.size.x * 0.5 + 0.018)
		var center := Vector3(x, box.end.y - 0.010, (z0 + z1) * 0.5)
		kit.block(center, Vector3(0.029, 0.008, span + 0.046), FRAME)
		kit.block(center + Vector3(side * 0.010, 0.001, 0), Vector3(0.004, 0.012, span + 0.045), BEARING)
		kit.block(center - Vector3(side * 0.013, 0.003, 0), Vector3(0.003, 0.001, span + 0.044), STEEL)
		for z: float in [z0, z1]:
			var p := Vector3(x - side * 0.002, center.y + 0.004, z)
			kit.block(p, Vector3(0.008, 0.001, 0.038), RECESS)
			kit.bolt(p, Vector3.UP, 0.006)
		for t: float in [0.23, 0.77]:
			kit.bolt(Vector3(x - side * 0.002, center.y + 0.004, lerpf(z0, z1, t)))
	return kit.finish()
