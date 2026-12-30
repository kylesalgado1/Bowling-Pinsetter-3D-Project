extends RefCounted
## Shared finishes for the room, the playable lane and its neighbours. Targeting individual
## material slots leaves the original markings, moving mechanisms and pick meshes intact.
## All art direction and room dimensions are gameplay assumptions.

const WOOD: Shader = preload("res://shaders/lane_finish.gdshader")
const PANEL: Shader = preload("res://shaders/masking_art.gdshader")
const PIN: Shader = preload("res://shaders/pin_finish.gdshader")
const SURFACE: Shader = preload("res://shaders/center_surfaces.gdshader")
const Surfaces = preload("res://scripts/game/surface_library.gd")
const SEAM_CLEARANCE_M := 0.0005

var wall: ShaderMaterial
var floor_material: ShaderMaterial
var carpet: ShaderMaterial
var guard: ShaderMaterial
var header: ShaderMaterial
var maple: ShaderMaterial
var panel: ShaderMaterial
var ceiling: ShaderMaterial
var structure: ShaderMaterial
var rail: ShaderMaterial
var upholstery: ShaderMaterial
var cabinet: ShaderMaterial
var capping: ShaderMaterial
var _pin_lights := Vector4.ONE
var _deck_materials: Array[ShaderMaterial] = []
var _replacements: Dictionary[String, Material] = {}
var _separated: Dictionary[Mesh, ArrayMesh] = {}


func _init(masking: AABB) -> void:
	const Zone = Surfaces.Zone
	wall = Surfaces.room("block", Zone.WALL, Surfaces.BONE, Surfaces.BUFF, Vector4(0.012, 0.0, 0.10, 0.06))
	floor_material = Surfaces.room("concrete", Zone.FLOOR, Color("b4ada0"), Color("b9b4a8"), Vector4(0.0, 0.05, 0.16, 0.25))
	carpet = Surfaces.room("carpet", Zone.CARPET, Color("3a3a3b"), Color("3a3a3b"), Vector4(0.0, 0.0, 0.05, 0.0))
	carpet.set_shader_parameter(&"ink", Color("b5a98f"))
	carpet.set_shader_parameter(&"dado", Color("93372a"))
	guard = Surfaces.room("enamel", Zone.PLAIN, Color("3b3d3e"), Surfaces.REST_GREEN, Vector4(0.035, 0.02, 0.12, 0.35))
	header = Surfaces.room("deck", Zone.PLAIN, Surfaces.CHARCOAL, Surfaces.BUFF, Vector4(0.0, 0.0, 0.14, 0.0))
	ceiling = Surfaces.room("deck", Zone.PLAIN, Color("323334"), Color("c9c0a8"), Vector4(0.0, 0.0, 0.10, 0.0))
	structure = Surfaces.room("enamel", Zone.PLAIN, Color("28292b"), Color("8f948c"), Vector4(0.01, 0.0, 0.30, 0.10))
	rail = Surfaces.finish("enamel", Surfaces.OXBLOOD, 0.03, 0.02, 0.08, 0.5, true)
	upholstery = Surfaces.finish("vinyl", Surfaces.OXBLOOD, 0.0, 0.0, 0.05, 0.35, true)
	cabinet = Surfaces.finish("enamel", Color("35373a"), 0.015, 0.02, 0.14, 0.30, true)
	maple = _deck_material(WOOD)
	panel = _deck_material(PANEL)
	panel.set_shader_parameter("panel_center", Vector2(masking.get_center().x, masking.get_center().y))
	panel.set_shader_parameter("albedo_map", load(Surfaces.FOLDER + "enamel_albedo.webp"))
	panel.set_shader_parameter("orm_map", load(Surfaces.FOLDER + "enamel_orm.jpg"))
	panel.set_shader_parameter("field", Surfaces.BONE)
	capping = Surfaces.finish("enamel", Color("46484a"), 0.012, 0.0, 0.06, 0.45, true)
	_replacements = {
		"lane_maple": maple, "lane_pine": maple, "masking_panel": panel,
		"capping": capping, "gutter_composite": Surfaces.finish("plastic", Color("3d3f41"), 0.0, 0.03, 0.05, 0.55, true),
		"floor_carpet": carpet, "floor_concrete": floor_material, "wall_paint": wall,
		"walkway_grating": _grating(), "upholstery": upholstery,
	}


func set_pin_light(index: int, lit: bool) -> void:
	_pin_lights[index] = 1.0 if lit else 0.0
	for material: ShaderMaterial in _deck_materials:
		material.set_shader_parameter("pin_lights", _pin_lights)


func _deck_material(shader: Shader) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = shader
	material.set_shader_parameter("pair_pitch", CenterBuilding.PAIR_PITCH_M)
	material.set_shader_parameter("partner_spacing", CenterBuilding.PARTNER_SPACING_M)
	material.set_shader_parameter("pin_lights", _pin_lights)
	_deck_materials.append(material)
	return material


func _grating() -> ShaderMaterial:
	var made := ShaderMaterial.new()
	made.shader = SURFACE
	return made


func dress(root: Node3D) -> void:
	if root == null:
		return
	for mesh: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		var mounted := ComponentRegistry.component_of(mesh)
		var id := ComponentRegistry.base_id(mounted)
		if id in [&"lane.gutter.01", &"lane.gutter.02", &"lane.pit"] and ComponentRegistry.node_of(mounted) == mesh:
			_separate_floor_faces(mesh, id == &"lane.pit")
		for surface: int in mesh.mesh.get_surface_count():
			var original: Material = mesh.mesh.surface_get_material(surface)
			if original == null:
				continue
			# Share one finish for each of the pin model's two original colours.
			if original is StandardMaterial3D and original.resource_name in ["pin_white", "pin_red"] and not _replacements.has(original.resource_name):
				var pin := _deck_material(PIN)
				pin.set_shader_parameter("tint", original.albedo_color)
				pin.set_shader_parameter("gloss_roughness", original.roughness)
				_replacements[original.resource_name] = pin
			if _replacements.has(original.resource_name):
				mesh.set_surface_override_material(surface, _replacements[original.resource_name])


## The inner gutter lips share 6 mm of the playing surface, and the back
## 20 cm of the pit slab shares the concrete floor. Both seams are at local
## y = 0. Offset just those render vertices, keeping the imported bodies intact.
func _separate_floor_faces(mesh: MeshInstance3D, pit: bool) -> void:
	var source := mesh.mesh
	if source.get_surface_count() != 1:
		return
	if not _separated.has(source):
		var arrays := source.surface_get_arrays(0)
		var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		for i: int in points.size():
			if is_zero_approx(points[i].y) and (pit or points[i].x * mesh.position.x < 0.0):
				points[i].y += SEAM_CLEARANCE_M if pit else -SEAM_CLEARANCE_M
		arrays[Mesh.ARRAY_VERTEX] = points
		var display := ArrayMesh.new()
		display.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		display.surface_set_material(0, source.surface_get_material(0))
		_separated[source] = display
	mesh.mesh = _separated[source]


static func solid(tint: Color, roughness: float, metal: float = 0.0) -> StandardMaterial3D:
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.albedo_color = tint
	material.roughness = roughness
	material.metallic = metal
	return material


static func luminous(tint: Color, energy: float) -> StandardMaterial3D:
	var material: StandardMaterial3D = solid(tint, 0.4)
	material.emission_enabled = true
	material.emission = tint
	material.emission_energy_multiplier = energy
	return material
