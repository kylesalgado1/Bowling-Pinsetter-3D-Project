extends RefCounted
## Moulded sheaves on the distributor's shafts. Centres and sizes come
## from the belt layout.
## Each shaft retains its registered mesh instance and rigid contacts.
const PLASTIC := Color("d4d0bf")
const EDGE := Color("e2dfd2")
const GROOVE := Color("827f73")
const WEB := Color("b4b4a9")
const BOSS := Color("c9c7b8")
const SLEEVE := Color("696f70")
const STEPS := 48
static var _shared: Dictionary[int, ArrayMesh] = {}
var _groups := {}


## `half` is half the width of the tread in mm, zero for the usual one.
func add(id: StringName, center: Vector3, axis := Vector3.RIGHT, groove := 0.066, half := 0.0) -> void:
	if not _groups.has(id):
		_groups[id] = []
	_groups[id].append([center, axis, groove, half])


func fit(deck: PinDeck, belt: MeshInstance3D) -> void:
	for id: StringName in _groups:
		var shaft := deck._part(id)
		var index := 2 if id == &"distributor.assembly" else 1
		var node := shaft.get_node("%s__mesh_%02d" % [shaft.name, index]) as MeshInstance3D
		var key := node.mesh.get_instance_id()
		if not _shared.has(key):
			var tool := SurfaceTool.new()
			tool.begin(Mesh.PRIMITIVE_TRIANGLES)
			var from_belt := node.global_transform.affine_inverse() * belt.global_transform
			for match_data: Array in _groups[id]:
				_wheel(tool, from_belt * (match_data[0] as Vector3),
						from_belt.basis * (match_data[1] as Vector3), match_data[2], match_data[3])
			tool.index()
			var finish := StandardMaterial3D.new()
			finish.vertex_color_use_as_albedo = true
			finish.roughness = 0.47
			tool.set_material(finish)
			_shared[key] = tool.commit()
		node.mesh = _shared[key]


# Revolve one stepped section, with a recessed web, shaft bushing and
# rolled flange on each side. Dimensions in the drawing below are mm.
static func _wheel(tool: SurfaceTool, center: Vector3, axis: Vector3, groove: float, half: float) -> void:
	var radius := groove * 1000.0
	if half == 0.0:
		half = 10.0 if radius > 40.0 else 8.0
	var outside := radius * 1.12 if radius > 40.0 else radius + 5.0
	var lip := half * 1.15
	# The hub shrinks with a small wheel.
	var hub := minf(1.0, (radius - 6.0) / 28.0)
	var profile := [
		[0.0, radius, GROOVE], [half * 0.76, radius, GROOVE],
		[half * 0.85, radius + 1.8, WEB], [half * 0.85, outside - 0.9, PLASTIC],
		[half * 0.94, outside, EDGE], [lip - 0.9, outside, PLASTIC],
		[lip, outside - 0.9, EDGE], [lip, radius - 2.0, PLASTIC],
		[lip - 1.1, radius - 3.4, WEB], [half * 0.55, radius - 4.0, GROOVE],
		[half * 0.48, radius - 5.5, WEB], [half * 0.48, 26.0 * hub, PLASTIC],
		[half * 0.65, 24.0 * hub, WEB], [lip, 23.0 * hub, BOSS], [lip + 1.25, 21.8 * hub, EDGE],
		[lip + 1.25, 16.0 * hub, PLASTIC], [lip + 1.85, 15.0 * hub, SLEEVE],
		[lip + 1.85, minf(8.0, 14.0 * hub), SLEEVE],
	]
	var radial := PackedVector3Array()
	var across := axis.cross(Vector3.UP)
	for j: int in STEPS + 1:
		var angle := TAU * j / STEPS
		radial.append(Vector3.UP * cos(angle) + across * sin(angle))
	for side: int in [-1, 1]:
		for i: int in range(1, profile.size()):
			var a: Array = profile[i - 1 if side > 0 else i]
			var b: Array = profile[i if side > 0 else i - 1]
			var dx := float(b[0] - a[0]) * side
			var dr := float(b[1] - a[1])
			var albedo: Color = profile[i][2]
			tool.set_color(albedo.srgb_to_linear())
			for j: int in STEPS:
				for k: int in [0, 1, 2, 2, 1, 3]:
					var p: Array = a if k % 2 == 0 else b
					var n := radial[j + (k >> 1)]
					tool.set_normal((n * dx - axis * dr).normalized())
					tool.add_vertex(center + (axis * (p[0] * side) + n * p[1]) * 0.001)
