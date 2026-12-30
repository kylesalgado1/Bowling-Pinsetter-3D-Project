extends Node3D
## Reusable training spares, stocked in the existing rear shelf. Slot order
## follows the printed bin numbers. Each lane accepts the same kit for a part.
## The GLB supplies the shelf's entire solid volume. Only the pick ray needs
## extra surfaces here. Package dimensions and colours are gameplay estimates.

const GROUP := &"spare_shelf"
const BIN := &"spare_bin"
const INK := Color("1f2022")
const PANEL := Color("4b4e49")
const LINER := Color("8f9388")
const STEEL := Color("c3c5c1")
const GOLD := Color("c9a052")
const ACCENTS := [Color("dcd3bf"), Color("9db3a0"), Color("c88d7e"), Color("a9b2bb")]
const SHORT_LABELS := {
	&"shark.pin_count_switch": "PIN COUNT",
	&"nexgen.cpu_pcb": "CPU BOARD",
	&"distributor.motor": "DIST. MOTOR",
	&"wiring.pin_count_switch": "COUNT WIRE",
}
const STOCK := {
	&"table.switch_a": "Switch A",
	&"switch_cluster.switch_b": "Switch B",
	&"switch_cluster.switch_c": "Switch C",
	&"switch_cluster.switch_d": "Switch D",
	&"sweep.switch_sm": "SM switch",
	&"sweep.switch_g": "G switch",
	&"table.switch_st": "ST switch",
	&"tower.switch_oor": "OOR switch",
	&"table.switch_ts1": "TS1 switch",
	&"shark.pin_count_switch": "Pin count switch",
	&"nexgen.cpu_pcb": "Nexgen CPU board",
	&"distributor.motor": "Distributor motor",
	&"wiring.switch_ts1": "TS1 wiring",
	&"wiring.switch_ts2": "TS2 wiring",
	&"wiring.pin_count_switch": "Pin count wiring",
	&"ball_accelerator.as_cable": "AS cable",
}

var _bins := {}
var _issued := {}
var _finishes := {}


static func find(tree: SceneTree) -> Node3D:
	return tree.get_first_node_in_group(GROUP) as Node3D


static func part_name(id: StringName) -> String:
	return STOCK.get(ComponentRegistry.base_id(id), "")


static func slot_name(id: StringName) -> String:
	var index := STOCK.keys().find(ComponentRegistry.base_id(id))
	return "%02d" % (index + 1) if index >= 0 else ""


static func part_of(collider: Node) -> StringName:
	if collider is StaticBody3D and collider.collision_layer == PhysicsLayers.PICKABLE and collider.has_meta(BIN):
		return collider.get_meta(BIN)
	return &""


func part(id: StringName) -> Node3D:
	return _bins.get(ComponentRegistry.base_id(id))


func take(id: StringName) -> Node3D:
	var bin := part(id) as StaticBody3D
	if bin == null:
		return null
	var stock := bin.get_node("Kit") as Node3D
	if not stock.visible:
		return null
	var item := stock.duplicate() as Node3D
	item.name = "Spare" + slot_name(id)
	add_child(item)
	item.global_transform = stock.global_transform
	_issued[item] = bin
	stock.hide()
	return item


func restock(item: Node3D) -> void:
	if not _issued.has(item):
		return
	var bin := _issued[item] as StaticBody3D
	_issued.erase(item)
	(bin.get_node("Kit") as Node3D).show()
	item.hide()
	item.queue_free()


func _ready() -> void:
	var bounds := ServiceAisle.prop_aabb(&"parts_shelf")
	if not bounds.has_volume():
		return
	add_to_group(GROUP)
	global_position = Vector3(bounds.get_center().x, bounds.position.y, bounds.end.z)
	# Two pairs of rows fit between the GLB's steel shelves at .75, 1.25
	# and 1.75 metres. The lowest kit is reachable while standing.
	_box(self, Vector3(0, 1.89, -0.060), Vector3(0.94, 0.18, 0.12), INK)
	_box(self, Vector3(0, 1.963, 0.001), Vector3(0.936, 0.009, 0.003), ACCENTS[0])
	_print(self, "SPARE PARTS", Vector3(0, 1.89, 0.002), 0.078, ACCENTS[0])
	# Top sign is the only extra solid beyond the shelf's box.
	var sign := StaticBody3D.new()
	sign.collision_layer = PhysicsLayers.WORLD
	sign.collision_mask = 0
	sign.set_meta(ComponentRegistry.META_PROP, "parts_shelf")
	add_child(sign)
	sign.position = Vector3(0, 1.89, -0.060)
	_bounds(sign, Vector3(0.94, 0.18, 0.12))
	for y: float in [0.78, 1.28]:
		_box(self, Vector3(0, y + 0.235, -0.215), Vector3(0.85, 0.47, 0.012), INK)
		_box(self, Vector3(0, y + 0.232, -0.108), Vector3(0.85, 0.008, 0.20), INK)
	var index := 0
	for id: StringName in STOCK:
		_bin(id, index)
		index += 1


func _bin(id: StringName, index: int) -> void:
	var row := index >> 2
	var accent: Color = ACCENTS[row]
	var bin := StaticBody3D.new()
	bin.name = "Bin" + slot_name(id)
	bin.collision_layer = PhysicsLayers.PICKABLE
	bin.collision_mask = 0
	bin.set_meta(BIN, id)
	add_child(bin)
	# Put the ray target just in front of the existing solid box. Keep
	# the display inside the cabinet and the actual walkway unobstructed.
	bin.position = Vector3((index % 4 - 1.5) * 0.212, 1.635 - 0.25 * row + 0.015 * (row % 2), 0.005)
	_bounds(bin, Vector3(0.210, 0.229, 0.009))
	_bins[id] = bin
	# Recess the backing by the depth of the actual kit so the shaft and
	# connectors remain within the existing solid shelf.
	var kit := Node3D.new()
	kit.name = "Kit"
	bin.add_child(kit)
	match id:
		&"distributor.motor":
			_motor(kit)
		&"nexgen.cpu_pcb":
			_board(kit)
		_:
			if row == 3:
				_cable(kit, index % 4)
			else:
				_switch(kit, id, accent)
	var bounds := StuckObject.local_bounds(kit)
	kit.position = Vector3(0, 0.021, -0.010 - bounds.end.z)
	var back := kit.position.z + bounds.position.z
	_box(bin, Vector3(0, 0, (back - 0.221) * 0.5), Vector3(0.209, 0.227, back + 0.207), PANEL)
	_box(bin, Vector3(0, 0.021, back - 0.0035), Vector3(0.197, 0.167, 0.007), LINER)
	_box(bin, Vector3(0, -0.086, -0.012), Vector3(0.208, 0.049, 0.016), INK)
	_box(bin, Vector3(-0.080, -0.086, -0.003), Vector3(0.043, 0.042, 0.003), accent)
	_print(bin, slot_name(id), Vector3(-0.080, -0.086, 0), 0.023, INK)
	var nameplate: String = SHORT_LABELS.get(id, part_name(id).to_upper())
	_print(bin, nameplate, Vector3(0.022, -0.086, -0.001), 0.018, ACCENTS[0])


func _switch(kit: Node3D, id: StringName, accent: Color) -> void:
	_box(kit, Vector3.ZERO, Vector3(0.118, 0.072, 0.042), INK)
	_box(kit, Vector3(0, 0, 0.021), Vector3(0.103, 0.056, 0.004), accent)
	var mark := part_name(id).replace("Switch ", "").replace(" switch", "").to_upper()
	_print(kit, mark, Vector3(0, 0, 0.024), 0.016 if mark.length() > 4 else 0.026, INK)
	var arm := _box(kit, Vector3(0.012, 0.047, 0), Vector3(0.126, 0.009, 0.017), STEEL)
	arm.rotation.z = 0.18
	_disc(kit, Vector3(0.071, 0.056, 0), 0.014, 0.022, INK)
	_disc(kit, Vector3(0.071, 0.056, 0.011), 0.006, 0.002, STEEL)
	for x: float in [-0.035, 0.0, 0.035]:
		_box(kit, Vector3(x, -0.049, 0), Vector3(0.013, 0.026, 0.007), GOLD)


func _board(kit: Node3D) -> void:
	_box(kit, Vector3.ZERO, Vector3(0.166, 0.131, 0.009), Color("3f5a43"))
	for x: float in [-0.045, 0.0, 0.045]:
		_box(kit, Vector3(x, 0.019, 0.005), Vector3(0.040, 0.064, 0.004), STEEL)
		_box(kit, Vector3(x, 0.019, 0.011), Vector3(0.030, 0.068, 0.009), INK)
		_box(kit, Vector3(x, -0.044, 0.011), Vector3(0.033, 0.020, 0.018), GOLD)


func _motor(kit: Node3D) -> void:
	var paint := Color("28506f")
	_disc(kit, Vector3.ZERO, 0.066, 0.102, paint)
	_disc(kit, Vector3(0, 0, 0.049), 0.061, 0.012, STEEL)
	_disc(kit, Vector3(0, 0, 0.055), 0.040, 0.014, PANEL)
	_disc(kit, Vector3(0, 0, 0.069), 0.013, 0.032, STEEL)
	_box(kit, Vector3(0, -0.066, 0), Vector3(0.160, 0.016, 0.088), paint)
	for angle: float in [0.0, PI * 0.5, PI, PI * 1.5]:
		_disc(kit, Vector3(cos(angle) * 0.050, sin(angle) * 0.050, 0.056), 0.005, 0.006, INK)


func _cable(kit: Node3D, index: int) -> void:
	var finish: Color = [Color("ba3e29"), Color("255586"), INK, Color("58646b")][index]
	for r: float in [0.048, 0.061]:
		var coil := TorusMesh.new()
		coil.inner_radius = r - 0.006
		coil.outer_radius = r + 0.006
		coil.rings = 28
		coil.ring_segments = 8
		_piece(kit, coil, Vector3.ZERO, finish).rotation.x = PI * 0.5
	_box(kit, Vector3(0, 0.055, 0), Vector3(0.017, 0.032, 0.016), GOLD)
	for side: float in [-1.0, 1.0]:
		_box(kit, Vector3(0.055 * side, -0.027, 0), Vector3(0.012, 0.051, 0.012), finish)
		_box(kit, Vector3(0.055 * side, -0.057, 0), Vector3(0.026, 0.029, 0.026), STEEL)


func _print(parent: Node3D, text: String, at: Vector3, height: float, color: Color) -> void:
	var tag := Label3D.new()
	tag.font_size = 48
	tag.pixel_size = height / tag.font_size
	tag.text = text
	tag.modulate = color
	tag.outline_size = 0
	tag.font = CenterFitout.BOLD_FACE
	tag.double_sided = false
	parent.add_child(tag)
	tag.position = at


func _bounds(body: StaticBody3D, size: Vector3) -> void:
	var shape := BoxShape3D.new()
	shape.size = size
	var hit := CollisionShape3D.new()
	hit.shape = shape
	body.add_child(hit)


func _box(parent: Node3D, at: Vector3, size: Vector3, color: Color) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	return _piece(parent, mesh, at, color)


func _disc(parent: Node3D, at: Vector3, radius: float, length: float, color: Color) -> void:
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.radial_segments = 20
	mesh.height = length
	_piece(parent, mesh, at, color).rotation.x = PI * 0.5


func _piece(parent: Node3D, mesh: PrimitiveMesh, at: Vector3, color: Color) -> MeshInstance3D:
	if not _finishes.has(color):
		var finish := StandardMaterial3D.new()
		finish.albedo_color = color
		finish.roughness = 0.52
		_finishes[color] = finish
	mesh.material = _finishes[color]
	var result := MeshInstance3D.new()
	result.mesh = mesh
	parent.add_child(result)
	result.position = at
	return result
