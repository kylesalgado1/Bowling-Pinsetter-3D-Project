extends RefCounted
## Worn finishes for the imported parts. Blender gives every surface a plain colour under a
## material name. This table says which drawn texture set belongs to that name and how it has aged.
## One material per finish serves all four lanes, so the wear adds no draw calls.
##
## Only materials change: meshes, nodes and colliders stay as imported. The materials keep their
## imported resource_name. The look is art direction (gameplay_assumption) and never shows the
## state of a component.

const FULL: Shader = preload("res://shaders/industrial.gdshader")
const LIGHT: Shader = preload("res://shaders/industrial_low.gdshader")
const ROOM: Shader = preload("res://shaders/industrial_room.gdshader")
const ROOM_LIGHT: Shader = preload("res://shaders/industrial_room_low.gdshader")
const FOLDER: String = "res://materials/textures/"
## The width of one tile in metres, as drawn by tools/make_textures.py.
const TILE_M: Dictionary[String, float] = {
	"enamel": 0.5, "machined": 0.25, "mill": 0.5, "zinc": 0.4, "rubber": 0.2, "plastic": 0.12, "concrete": 2.4,
	"block": 1.6, "chequer": 0.12, "deck": 0.608, "acoustic": 0.6, "vinyl": 0.16, "carpet": 0.5, "bench": 1.0,
}
## The paint of the building. Oxblood marks the hall the bowlers use, green the mechanics' side.
## Yellow stays reserved for hazards.
const BONE := Color("dcd3bf")
const BUFF := Color("d2c6a6")
const OXBLOOD := Color("7a2a20")
const REST_GREEN := Color("7d9682")
const CHARCOAL := Color("2c2e30")
const HAZARD := Color("d79a12")
enum Zone { PLAIN, WALL, FLOOR, CARPET }

## Imported material name: [texture set, colour, chips, grease, dust, scratches].
const PARTS: Dictionary[String, Array] = {
	"painted_steel": ["enamel", "8a2a20", 0.075, 0.20, 0.34, 0.45],
	"frame_steel": ["zinc", "d3d6d3", 0.0, 0.16, 0.42, 0.30],
	"machined_steel": ["machined", "dcdedd", 0.0, 0.20, 0.16, 0.30],
	"table_steel": ["mill", "f2f1ec", 0.0, 0.14, 0.24, 0.40],
	"guard_steel": ["enamel", "8d9186", 0.05, 0.10, 0.36, 0.45],
	"bracket_grey": ["enamel", "7f847c", 0.06, 0.18, 0.34, 0.40],
	"controller_case": ["enamel", "34373a", 0.03, 0.04, 0.26, 0.35],
	"motor_housing": ["enamel", "28506f", 0.06, 0.26, 0.48, 0.30],
	"ball_return_hood": ["enamel", "3a3f42", 0.03, 0.04, 0.12, 0.40],
	"switch_actuator": ["machined", "d5b04a", 0.0, 0.14, 0.12, 0.20],
	"solenoid_coil": ["machined", "9a5a2c", 0.0, 0.10, 0.30, 0.10],
	"brass": ["machined", "c9a052", 0.0, 0.16, 0.14, 0.25],
	"plastic_white": ["plastic", "e6e2d6", 0.0, 0.16, 0.20, 0.40],
	"plastic_black": ["plastic", "26272a", 0.0, 0.08, 0.26, 0.30],
	"switch_body": ["plastic", "3a3b3f", 0.0, 0.06, 0.24, 0.20],
	"wire_black": ["plastic", "1d1d1f", 0.0, 0.0, 0.30, 0.0],
	"wire_grey": ["plastic", "8a8b8c", 0.0, 0.10, 0.24, 0.0],
	"rubber": ["rubber", "2b2b2a", 0.0, 0.10, 0.22, 0.20],
	"pit_cushion": ["vinyl", "2f3032", 0.0, 0.10, 0.38, 0.50],
	"pit_curtain": ["vinyl", "1e1f21", 0.0, 0.04, 0.30, 0.20],
	"kickback_panel": ["enamel", "3b3d3f", 0.10, 0.10, 0.34, 0.70],
	"tool_red": ["enamel", "8c241c", 0.05, 0.12, 0.16, 0.40],
	"tool_chrome": ["machined", "e4e5e4", 0.0, 0.10, 0.05, 0.25],
	"tool_grip": ["plastic", "c79a2a", 0.0, 0.14, 0.10, 0.40],
	"wood_bench": ["bench", "a98a62", 0.0, 0.26, 0.12, 0.60],
	# Parts that the game's own scripts build.
	"step_plate": ["chequer", "c9ccca", 0.0, 0.16, 0.22, 0.35],
	"catwalk_steel": ["zinc", "a9aeac", 0.0, 0.18, 0.40, 0.35],
}

## The sweep is the red part that the bowlers see, so its paint is kept smooth and clean.
const SWEEP_RED := Color("a3231b")

static var _sweep_paint: StandardMaterial3D = null
static var _shared: Dictionary[String, ShaderMaterial] = {}
static var _made: Array[WeakRef] = []
static var _light: bool = false


## Gives every listed surface under `root` its worn finish. The change is made once on the shared
## mesh, so the other machines and every mesh cut from this one later follow by themselves.
static func dress(root: Node) -> void:
	for node: Node in root.find_children("*", "MeshInstance3D", true, false):
		var mesh: Mesh = (node as MeshInstance3D).mesh
		if mesh == null:
			continue
		for surface: int in mesh.get_surface_count():
			var original: Material = mesh.surface_get_material(surface)
			if original is BaseMaterial3D and PARTS.has(original.resource_name):
				var clean: bool = original.resource_name == "painted_steel" and _component_id(node).begins_with("sweep.")
				mesh.surface_set_material(surface, sweep_paint() if clean else part(original.resource_name))


## The component a mesh belongs to, as the asset itself names it: the registry has not read the scene yet.
static func _component_id(node: Node) -> String:
	var current: Node = node
	while current != null:
		var extras: Variant = current.get_meta(&"extras", {})
		if extras is Dictionary and (extras as Dictionary).has("component_id"):
			return str((extras as Dictionary)["component_id"])
		current = current.get_parent()
	return ""


## Fresh gloss paint with no texture: no chips, grease, dust or scratches.
static func sweep_paint() -> StandardMaterial3D:
	if _sweep_paint == null:
		_sweep_paint = StandardMaterial3D.new()
		_sweep_paint.resource_name = "sweep_paint"
		_sweep_paint.albedo_color = SWEEP_RED
		_sweep_paint.roughness = 0.34
		_sweep_paint.metallic_specular = 0.5
	return _sweep_paint


static func part(name: String) -> ShaderMaterial:
	if not _shared.has(name):
		var row: Array = PARTS[name]
		var made: ShaderMaterial = finish(row[0] as String, Color(row[1] as String), row[2] as float, row[3] as float, row[4] as float, row[5] as float)
		made.resource_name = name
		_shared[name] = made
	return _shared[name]


## A finish of its own. `in_world` lines the pattern up across separate slabs of the building.
static func finish(set_name: String, tint: Color, chips: float = 0.0, grease: float = 0.0, dust: float = 0.0,
		scratches: float = 0.0, in_world: bool = false) -> ShaderMaterial:
	var made: ShaderMaterial = ShaderMaterial.new()
	made.shader = LIGHT if _light else FULL
	made.set_shader_parameter(&"albedo_map", load(FOLDER + set_name + "_albedo.webp"))
	made.set_shader_parameter(&"normal_map", load(FOLDER + set_name + "_normal.jpg"))
	made.set_shader_parameter(&"orm_map", load(FOLDER + set_name + "_orm.jpg"))
	made.set_shader_parameter(&"wear_map", load(FOLDER + "wear.webp"))
	made.set_shader_parameter(&"tile_m", TILE_M[set_name])
	made.set_shader_parameter(&"tint", tint)
	made.set_shader_parameter(&"chips", chips)
	made.set_shader_parameter(&"grease", grease)
	made.set_shader_parameter(&"dust", dust)
	made.set_shader_parameter(&"scratches", scratches)
	made.set_shader_parameter(&"in_world", in_world)
	_made.append(weakref(made))
	return made


## Low quality reads every texture along one axis instead of two. The materials stay the same objects.
static func use_light(on: bool) -> void:
	if on == _light:
		return
	_light = on
	var alive: Array[WeakRef] = []
	for held: WeakRef in _made:
		var material: ShaderMaterial = held.get_ref() as ShaderMaterial
		if material == null:
			continue
		alive.append(held)
		if material.shader == ROOM or material.shader == ROOM_LIGHT:
			material.shader = ROOM_LIGHT if on else ROOM
		else:
			material.shader = LIGHT if on else FULL
	_made = alive


## A painted surface of the building: `front` in the hall, `back` behind the masking units.
static func room(set_name: String, zone: Zone, front: Color, back: Color, wear: Vector4 = Vector4.ZERO) -> ShaderMaterial:
	var made: ShaderMaterial = finish(set_name, front, wear.x, wear.y, wear.z, wear.w, true)
	made.shader = ROOM_LIGHT if _light else ROOM
	made.set_shader_parameter(&"zone", zone)
	made.set_shader_parameter(&"tint_back", back)
	made.set_shader_parameter(&"dado", OXBLOOD)
	made.set_shader_parameter(&"dado_back", REST_GREEN)
	made.set_shader_parameter(&"ink", CHARCOAL)
	made.set_shader_parameter(&"hazard", HAZARD)
	return made
