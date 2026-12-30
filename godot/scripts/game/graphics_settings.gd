class_name GraphicsSettings
extends Node
## The four rendering presets and what each one switches. Only the picture changes: the physics clock,
## the machines, the colliders and the sensors never see which preset is on.
##
## The first start picks a preset from the graphics card's name; the player's own choice is kept in
## user://graphics.cfg. A test or a benchmark can call apply_preset() without saving anything.

signal changed(preset: Preset)

enum Preset { LOW, MEDIUM, HIGH, ULTRA }
const Budget = preload("res://scripts/game/render_budget.gd")
const GROUP: StringName = &"graphics_settings"
const NAMES: Array[String] = ["Low", "Medium", "High", "Ultra"]
const NOTES: Array[String] = [
	"Integrated graphics. Plain lamps, no reflections or ambient shadow, drawn at 77% and enlarged.",
	"Balanced. Area lights, ambient shadow and one shadowed row over the machines.",
	"The lanes and the steel mirror what stands on them. Sharper shadows, finer ambient shadow.",
	"Adds light bounced between nearby parts and the smoothest edges. Needs a strong graphics card.",
]
const FILE: String = "user://graphics.cfg"

var preset: Preset = Preset.MEDIUM
var overhead_lights: bool = true
var _environment: Environment = null


func _enter_tree() -> void:
	add_to_group(GROUP)


static func find(tree: SceneTree) -> GraphicsSettings:
	return tree.get_first_node_in_group(GROUP) as GraphicsSettings


## Called once the hall stands.
func start(environment: Environment) -> void:
	_environment = environment
	var file := ConfigFile.new()
	var chosen: int = recommended()
	if DisplayServer.get_name() != "headless" and file.load(FILE) == OK:
		chosen = clampi(int(file.get_value("graphics", "preset", chosen)), 0, Preset.ULTRA)
	apply(chosen as Preset)
	# Several assemblies finish building themselves at the end of the first frame.
	await get_tree().process_frame
	await get_tree().process_frame
	Budget.apply(get_parent(), int(preset))


## A first guess from the card. Apple's chips report themselves as integrated, so they go by name.
## An M5 Pro keeps 60 frames per second in Medium even while all four machines cycle. In High it does at
## rest and with one machine cycling, so High is left for the player to choose there (docs/reports, M03).
static func recommended() -> Preset:
	var card: String = RenderingServer.get_video_adapter_name().to_lower()
	if card.contains("apple m"):
		return Preset.HIGH if card.contains("max") or card.contains("ultra") else Preset.MEDIUM
	match RenderingServer.get_video_adapter_type():
		RenderingDevice.DEVICE_TYPE_DISCRETE_GPU:
			return Preset.HIGH
		RenderingDevice.DEVICE_TYPE_INTEGRATED_GPU:
			return Preset.LOW
	return Preset.MEDIUM


func choose(wanted: Preset) -> void:
	apply(wanted)
	var file := ConfigFile.new()
	file.set_value("graphics", "preset", int(wanted))
	var problem: Error = file.save(FILE)
	if problem != OK:
		push_warning("The graphics preset could not be saved: " + error_string(problem))


## For the benchmark: a preset by name, false when there is none.
func apply_preset(wanted: String) -> bool:
	var index: int = NAMES.find(wanted.capitalize())
	if index < 0:
		return false
	apply(index as Preset)
	return true


func set_overhead_lights(on: bool) -> void:
	overhead_lights = on
	var lighting: CenterLighting = CenterLighting.find(get_tree())
	if lighting != null:
		lighting.set_overhead(on)
	_ambient()


func apply(wanted: Preset) -> void:
	preset = wanted
	var q: int = int(wanted)
	var view: Viewport = get_viewport()
	# Low draws fewer pixels, so without this the thin edges of lanes and boards break up and shimmer.
	view.msaa_3d = [Viewport.MSAA_2X, Viewport.MSAA_2X, Viewport.MSAA_2X, Viewport.MSAA_4X][q]
	view.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA
	view.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR if q == 0 else Viewport.SCALING_3D_MODE_BILINEAR
	view.scaling_3d_scale = 0.77 if q == 0 else 1.0
	view.positional_shadow_atlas_size = [1024, 2048, 4096, 8192][q]
	view.mesh_lod_threshold = [4.0, 2.0, 1.0, 1.0][q]
	RenderingServer.positional_soft_shadow_filter_set_quality([RenderingServer.SHADOW_QUALITY_HARD, RenderingServer.SHADOW_QUALITY_SOFT_LOW, RenderingServer.SHADOW_QUALITY_SOFT_LOW, RenderingServer.SHADOW_QUALITY_SOFT_MEDIUM][q])
	CenterBuilding.Surfaces.use_light(q == 0)
	var lighting: CenterLighting = CenterLighting.find(get_tree())
	if lighting != null:
		lighting.apply_quality(q)
	if _environment != null:
		_picture(q)
	Budget.apply(get_parent(), q)
	changed.emit(preset)


func _picture(q: int) -> void:
	_environment.ssao_enabled = q >= 1
	_environment.ssao_radius = 0.34
	_environment.ssao_intensity = 2.2
	_environment.ssao_power = 1.5
	_environment.ssao_light_affect = 0.12
	RenderingServer.environment_set_ssao_quality([RenderingServer.ENV_SSAO_QUALITY_VERY_LOW, RenderingServer.ENV_SSAO_QUALITY_LOW, RenderingServer.ENV_SSAO_QUALITY_MEDIUM, RenderingServer.ENV_SSAO_QUALITY_HIGH][q], q < 3, 0.5, 2, 30.0, 60.0)
	_environment.ssr_enabled = q >= 2
	_environment.ssr_max_steps = 48 if q == 2 else 96
	_environment.ssil_enabled = q == 3
	_environment.glow_enabled = q >= 1
	_environment.glow_intensity = 0.35
	_environment.glow_bloom = 0.0
	_environment.glow_hdr_threshold = 1.4
	_ambient()


## What the reflection probes start from. Each probe then photographs its own room and lights it with
## that picture, which is how the walls, the floor and the ceiling throw light back.
func _ambient() -> void:
	if _environment == null:
		return
	_environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	_environment.ambient_light_color = Color("cfc6b6") if overhead_lights else Color("6b7280")
	_environment.ambient_light_energy = 0.30 if overhead_lights else 0.035
