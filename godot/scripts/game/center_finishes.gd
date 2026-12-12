extends RefCounted
## Shared finishes for the room, the playable lane and its neighbours. Targeting individual
## material slots leaves the original markings, moving mechanisms and pick meshes intact.
## All art direction and room dimensions are gameplay assumptions.

const WOOD: Shader = preload("res://shaders/lane_finish.gdshader")
const PANEL: Shader = preload("res://shaders/masking_art.gdshader")
const SURFACE: Shader = preload("res://shaders/center_surfaces.gdshader")

enum Finish { WALL, FLOOR, CARPET, GUARD, HEADER, GRATE }

var wall: ShaderMaterial
var floor_material: ShaderMaterial
var carpet: ShaderMaterial
var guard: ShaderMaterial
var header: ShaderMaterial
var maple: ShaderMaterial
var capping: StandardMaterial3D
var _replacements: Dictionary[String, Material] = {}


func _init(masking: AABB, pitch: float, ceiling: float) -> void:
	wall = ShaderMaterial.new()
	wall.shader = SURFACE
	wall.set_shader_parameter("curtain_z", masking.position.z)
	floor_material = _surface(Finish.FLOOR)
	carpet = _surface(Finish.CARPET)
	guard = _surface(Finish.GUARD)
	header = _surface(Finish.HEADER)
	maple = ShaderMaterial.new()
	maple.shader = WOOD
	maple.set_shader_parameter("lights_y", ceiling - 0.146)
	maple.set_shader_parameter("mask_z", masking.end.z)
	maple.set_shader_parameter("pair_pitch", CenterBuilding.PAIR_PITCH_M)
	maple.set_shader_parameter("partner_spacing", CenterBuilding.PARTNER_SPACING_M)
	var panel: ShaderMaterial = ShaderMaterial.new()
	panel.shader = PANEL
	panel.set_shader_parameter("panel_center", Vector2(masking.get_center().x, masking.get_center().y))
	panel.set_shader_parameter("lane_pitch", pitch)
	panel.set_shader_parameter("pair_pitch", CenterBuilding.PAIR_PITCH_M)
	panel.set_shader_parameter("partner_spacing", CenterBuilding.PARTNER_SPACING_M)
	capping = solid(Color("223342"), 0.3, 0.45)
	_replacements = {
		"lane_maple": maple, "lane_pine": maple, "masking_panel": panel,
		"capping": capping, "gutter_composite": solid(Color("283440"), 0.27, 0.36),
		"floor_carpet": carpet, "floor_concrete": floor_material, "wall_paint": wall,
		"walkway_grating": _surface(Finish.GRATE), "upholstery": solid(Color("87422e"), 0.61),
		"ball_return_hood": solid(Color("284357"), 0.32, 0.27),
	}


func _surface(kind: Finish) -> ShaderMaterial:
	var mat: ShaderMaterial = wall.duplicate() as ShaderMaterial
	mat.set_shader_parameter("finish", kind)
	return mat


func dress(root: Node3D) -> void:
	if root == null:
		return
	for mesh: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		for surface: int in mesh.mesh.get_surface_count():
			var original: Material = mesh.mesh.surface_get_material(surface)
			if original != null and _replacements.has(original.resource_name):
				mesh.set_surface_override_material(surface, _replacements[original.resource_name])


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
