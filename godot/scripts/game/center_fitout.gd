class_name CenterFitout
extends Node3D
## What a working centre collects on its walls: painted numerals, notices, legend plates, pipework.
## Everything here is a picture or a mesh without a collider, flush with a wall, overhead or fixed to a
## machine's own panel, so the routes, the drop-down openings and the ladders stay as they were.
##
## Paint is projected (Decal), so it follows the masonry and the door it is sprayed on. The numbers
## along the lanes are feet from the foul line, measured in the scene. The rest is art direction
## (gameplay_assumption); the notices are ordinary workshop wording and quote no Brunswick document.

const Surfaces = preload("res://scripts/game/surface_library.gd")
const SIGNS: String = "res://materials/signs/"
## How much of a lane number's picture is lettering: 512 of 912 rows. The rest is an empty border
## (tools/make_signs.py says why).
const NUMERAL_SHARE: float = 512.0 / 912.0
const FOOT_M: float = 0.3048
const PLAIN_FACE: FontFile = preload("res://fonts/BackEnd-Regular.ttf")
const BOLD_FACE: FontFile = preload("res://fonts/BackEnd-Bold.ttf")
const STENCIL_FACE: FontFile = preload("res://fonts/BackEnd-Stencil.ttf")

var _building: CenterBuilding = null
var _plates: Dictionary[String, StandardMaterial3D] = {}
## Plain bars and tubes of one finish become one mesh, so the pipework costs a handful of draws.
var _batches: Dictionary[Material, SurfaceTool] = {}
var _back_y: float = -0.4318


func build(building: CenterBuilding) -> void:
	name = "CenterFitout"
	_building = building
	_back_y = building.mechanic_floor.end.y
	_hall()
	_lounge()
	_batch("LoungeTrim")
	_machine_room()
	_services()
	_batch("Services")


func _hall() -> void:
	var left: float = _building.left_x
	var right: float = _building.right_x
	for feet: int in [10, 20, 30, 40, 50]:
		var z: float = -float(feet) * FOOT_M
		paint("%dft" % feet, Vector3(left, 2.10, z), Vector3.RIGHT, Vector3.UP, 1.34, Surfaces.OXBLOOD)
		paint("%dft" % feet, Vector3(right, 2.10, z), Vector3.LEFT, Vector3.UP, 1.34, Surfaces.OXBLOOD)
	paint("feet", Vector3(left, 1.50, -1.30), Vector3.RIGHT, Vector3.UP, 0.115, Surfaces.OXBLOOD)
	paint("feet", Vector3(right, 1.50, -1.30), Vector3.LEFT, Vector3.UP, 0.115, Surfaces.OXBLOOD)
	# Lane numbers over the masking units, sprayed on the corrugated header.
	for number: int in range(1, CenterBuilding.NEIGHBOUR_LANES + 2):
		var x: float = _building.lane_center_x(number) + _building.masking.get_center().x
		paint("%02d" % number, Vector3(x, 3.16, _building.masking.end.z), Vector3.BACK, Vector3.UP, 0.78, Surfaces.BONE, 0.10)
	# The way to the machines.
	plate("mechanics_only", Vector3(left + 0.006, 1.72, -13.70), Vector3.RIGHT, 0.24)
	paint("machine_room", Vector3(left, 1.62, 5.6), Vector3.RIGHT, Vector3.UP, 0.20, Surfaces.CHARCOAL)
	paint("arrow", Vector3(left, 1.62, 4.35), Vector3.RIGHT, Vector3.UP, 0.34, Surfaces.CHARCOAL)
	paint("lanes", Vector3(right, 2.10, 9.4), Vector3.LEFT, Vector3.UP, 0.42, Surfaces.OXBLOOD)


## The boxes that people walk around stay as they are. This is their upholstery, laminate and lettering.
func _lounge() -> void:
	var settee: AABB = _building._prop_or(&"bowler_settee", CenterBuilding.FALLBACK_SETTEE)
	var desk: AABB = _building._prop_or(&"scoring_console", CenterBuilding.FALLBACK_CONSOLE)
	var laminate: Material = Surfaces.finish("enamel", Color("2f3133"), 0.0, 0.0, 0.05, 0.30, true)
	var rail: Material = Surfaces.finish("enamel", Color("cfc6b1"), 0.0, 0.03, 0.05, 0.40, true)
	var seam: Material = Surfaces.finish("vinyl", Color("3a120d"), 0.0, 0.0, 0.0, 0.0, true)
	var kick: Material = Surfaces.finish("rubber", Color("1d1e1f"), 0.0, 0.0, 0.20, 0.30, true)
	var length: float = settee.size.x
	var back: float = settee.end.z
	var rest: float = back - 0.15
	for first: int in range(1, CenterBuilding.NEIGHBOUR_LANES + 2, 2):
		var x: float = _building.lane_center_x(first) + settee.get_center().x
		_bar(Vector3(x, 0.52, back + 0.006), Vector3(length, 0.86, 0.012), laminate)
		_bar(Vector3(x, 0.05, back + 0.009), Vector3(length, 0.10, 0.018), kick)
		_bar(Vector3(x, 0.05, settee.position.z - 0.004), Vector3(length, 0.10, 0.008), kick)
		_bar(Vector3(x, settee.end.y + 0.011, back - 0.066), Vector3(length + 0.024, 0.022, 0.18), rail)
		for side: float in [-1.0, 1.0]:
			var end: float = x + side * (length * 0.5 + 0.006)
			_bar(Vector3(end, 0.225, settee.get_center().z), Vector3(0.012, 0.45, settee.size.z), laminate)
			_bar(Vector3(end, 0.70, back - 0.075), Vector3(0.012, 0.50, 0.15), laminate)
		for i: int in range(1, 6):
			var at: float = x + (float(i) / 6.0 - 0.5) * length
			_bar(Vector3(at, 0.275, settee.position.z - 0.001), Vector3(0.007, 0.35, 0.003), seam)
			_bar(Vector3(at, 0.4505, (settee.position.z + rest) * 0.5), Vector3(0.007, 0.003, rest - settee.position.z), seam)
			_bar(Vector3(at, 0.70, rest - 0.001), Vector3(0.007, 0.49, 0.003), seam)
		for i: int in 2:
			paint("%02d" % (first + i), Vector3(x + (float(i) - 0.5) * 1.24, 0.53, back + 0.012), Vector3.BACK, Vector3.UP, 0.50, Surfaces.BONE)
		var top := Vector3(_building.lane_center_x(first) + desk.get_center().x, desk.end.y + 0.014, desk.get_center().z)
		_bar(top, Vector3(desk.size.x + 0.08, 0.028, desk.size.z + 0.08), rail)
		_bar(top - Vector3(0.0, desk.end.y - 0.036, 0.0), Vector3(desk.size.x + 0.012, 0.10, desk.size.z + 0.012), kick)
		plate("plate_%d%d" % [first, first + 1], Vector3(top.x, desk.end.y - 0.13, desk.end.z + 0.006), Vector3.BACK, 0.085)


func _machine_room() -> void:
	var rear: float = _building.rear_z
	var left: float = _building.machine_room_left_x
	var right: float = _building.right_x
	for number: int in range(1, CenterBuilding.NEIGHBOUR_LANES + 2):
		var x: float = _building.lane_center_x(number)
		# Where to stand behind each machine, read while facing it.
		paint("%02d" % number, Vector3(x, _back_y, -21.95), Vector3.UP, Vector3.BACK, 0.62, Color("d8d0ba"))
		# The same number high on the back of the header, over the machine.
		paint("%02d" % number, Vector3(x + _building.masking.get_center().x, 3.02, _building.masking.position.z), Vector3.FORWARD, Vector3.UP, 0.78, Surfaces.CHARCOAL, 0.10)
	plate("plate_bench", Vector3(0.0, 1.52, rear + 0.006), Vector3.BACK, 0.062)
	plate("rack_chart", Vector3(1.95, 1.42, rear + 0.006), Vector3.BACK, 0.82)
	plate("plate_12", Vector3(3.10, 1.72, rear + 0.006), Vector3.BACK, 0.085)
	plate("plate_34", Vector3(5.00, 1.72, rear + 0.006), Vector3.BACK, 0.085)
	plate("caution_moving", Vector3(3.10, 1.42, rear + 0.006), Vector3.BACK, 0.30)
	plate("caution_narrow", Vector3(5.00, 1.42, rear + 0.006), Vector3.BACK, 0.30)
	plate("caution_moving", Vector3(left + 0.006, 1.10, -22.2), Vector3.RIGHT, 0.32)
	plate("caution_drop", Vector3(right - 0.006, 1.10, -18.4), Vector3.LEFT, 0.32)
	paint("keep_clear", Vector3(-1.62, _back_y, -21.4), Vector3.UP, Vector3.BACK, 0.17, Surfaces.HAZARD)


## Overhead services. All of it hangs above 2.7 m.
func _services() -> void:
	var middle: float = CenterBuilding.center_for_index(CenterBuilding.NEIGHBOUR_LANES) * 0.5
	var zinc: Material = Surfaces.finish("zinc", Color("dcdedb"), 0.0, 0.06, 0.34, 0.2, true)
	var painted: Material = Surfaces.finish("enamel", Color("9c3a2c"), 0.02, 0.0, 0.30, 0.2, true)
	var tray: Material = Surfaces.finish("zinc", Color("b9bcb8"), 0.0, 0.0, 0.40, 0.2, true)
	var width: float = _building.right_x - _building.machine_room_left_x
	var x: float = (_building.right_x + _building.machine_room_left_x) * 0.5
	# Supply duct with flanged joints and a row of downward grilles behind the machines.
	var duct_z: float = -23.35
	_tube(Vector3(_building.machine_room_left_x, 4.02, duct_z), Vector3(_building.right_x, 4.02, duct_z), 0.20, zinc, 20)
	for i: int in 9:
		_tube(Vector3(_building.machine_room_left_x + 0.7 + 1.32 * i, 4.02, duct_z), Vector3(_building.machine_room_left_x + 0.73 + 1.32 * i, 4.02, duct_z), 0.215, zinc, 20)
	# Sprinkler main with drops, and the power tray that feeds the four machines.
	_tube(Vector3(_building.machine_room_left_x, 4.24, -20.05), Vector3(_building.right_x, 4.24, -20.05), 0.035, painted, 10)
	for i: int in 4:
		_tube(Vector3(-1.2 + 2.6 * i, 4.24, -20.05), Vector3(-1.2 + 2.6 * i, 4.08, -20.05), 0.012, painted, 8)
	for side: float in [-1.0, 1.0]:
		_bar(Vector3(x, 3.42, -17.05 + side * 0.12), Vector3(width, 0.05, 0.006), tray)
	for i: int in 30:
		_bar(Vector3(_building.machine_room_left_x + 0.2 + i * (width - 0.4) / 29.0, 3.40, -17.05), Vector3(0.018, 0.006, 0.24), tray)
	for i: int in 3:
		_tube(Vector3(_building.machine_room_left_x, 3.415, -17.12 + 0.06 * i), Vector3(_building.right_x, 3.415, -17.12 + 0.06 * i), 0.014, Surfaces.part("wire_black"), 8)
	for i: int in 6:
		_bar(Vector3(-2.6 + 2.0 * i, 3.94, -17.05), Vector3(0.012, 1.02, 0.012), zinc)
	# Purlins under the hall's roof deck, between the main beams.
	for i: int in 7:
		_bar(Vector3(middle, 4.40, 11.3 - 4.3 * i), Vector3(_building.right_x - _building.left_x, 0.09, 0.05), _building.structure())


## Painted lane number on every elevator guard, and a legend plate for each assembly the player can
## find from the walkway. They belong to the panel they are fixed to, and leave with it.
func dress_machines() -> void:
	var lamps: Array[Vector3] = []
	for number: int in range(1, CenterBuilding.NEIGHBOUR_LANES + 2):
		var guard: Node3D = _component(&"elevator.rear_guard", number)
		if guard != null:
			var face: AABB = ComponentRegistry.world_aabb(ComponentRegistry.instance_id(&"elevator.rear_guard", number) if number > 1 else &"elevator.rear_guard")
			var decal: Decal = paint("%02d" % number, Vector3(face.get_center().x, face.position.y + 0.60, face.position.z), Vector3.FORWARD, Vector3.UP, 0.40, Surfaces.CHARCOAL, 0.06)
			decal.reparent(guard)
		var lamp: AABB = ComponentRegistry.world_aabb(&"elevator.trouble_light" if number == 1 else ComponentRegistry.instance_id(&"elevator.trouble_light", number))
		lamps.append(lamp.get_center())
	_building.lighting.follow_beacons(lamps)


func _component(component: StringName, number: int) -> Node3D:
	return ComponentRegistry.node_of(component if number == 1 else ComponentRegistry.instance_id(component, number))


## Sprays a stencil at `at` on a surface with this normal. `up` is the top of the letters.
func paint(picture: String, at: Vector3, normal: Vector3, up: Vector3, height: float, tint: Color, depth: float = 0.05) -> Decal:
	var art: Texture2D = load(SIGNS + "paint_" + picture + ".webp") as Texture2D
	if picture.is_valid_int():
		height /= NUMERAL_SHARE
	var decal := Decal.new()
	decal.name = "Paint_" + picture
	decal.texture_albedo = art
	decal.modulate = tint
	decal.albedo_mix = 1.0
	decal.normal_fade = 0.35
	decal.upper_fade = 0.02
	decal.lower_fade = 0.02
	decal.size = Vector3(height * art.get_width() / art.get_height(), depth, height)
	decal.transform = Transform3D(Basis(up.cross(normal), normal, -up), at)
	decal.distance_fade_enabled = false
	add_child(decal)
	return decal


## An enamelled or engraved plate, 4 mm thick, `height` metres high.
func plate(picture: String, at: Vector3, normal: Vector3, height: float) -> MeshInstance3D:
	if not _plates.has(picture):
		var made := StandardMaterial3D.new()
		made.albedo_texture = load(SIGNS + picture + ".webp") as Texture2D
		made.roughness = 0.46
		made.metallic_specular = 0.4
		made.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
		_plates[picture] = made
	var art: Texture2D = _plates[picture].albedo_texture
	var mesh := QuadMesh.new()
	mesh.size = Vector2(height * art.get_width() / art.get_height(), height)
	mesh.material = _plates[picture]
	var part := MeshInstance3D.new()
	part.name = "Plate_" + picture
	part.mesh = mesh
	part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	part.transform = Transform3D(Basis(Vector3.UP.cross(normal), Vector3.UP, normal), at)
	add_child(part)
	return part


func _bar(at: Vector3, size: Vector3, finish: Material) -> void:
	var mesh := BoxMesh.new()
	mesh.size = size
	_add(mesh, finish, Transform3D(Basis.IDENTITY, at))


func _tube(from: Vector3, to: Vector3, radius: float, finish: Material, sides: int) -> void:
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = from.distance_to(to)
	mesh.radial_segments = sides
	mesh.rings = 1
	_add(mesh, finish, Transform3D(Basis(Quaternion(Vector3.UP, from.direction_to(to))), (from + to) * 0.5))


func _add(piece: PrimitiveMesh, finish: Material, at: Transform3D) -> void:
	if not _batches.has(finish):
		_batches[finish] = SurfaceTool.new()
		_batches[finish].begin(Mesh.PRIMITIVE_TRIANGLES)
	_batches[finish].append_from(piece, 0, at)


func _batch(part_name: String) -> void:
	var mesh: ArrayMesh = null
	for finish: Material in _batches:
		mesh = _batches[finish].commit(mesh)
		mesh.surface_set_material(mesh.get_surface_count() - 1, finish)
	_batches.clear()
	if mesh == null:
		return
	var part := MeshInstance3D.new()
	part.name = part_name
	part.mesh = mesh
	part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(part)
