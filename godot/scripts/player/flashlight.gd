class_name Flashlight
extends SpotLight3D
## The mechanic's flashlight: a cone of light from the player's eye along the view, so the inside
## of the machine (table, distributor, elevator) can be seen. Group "flashlight".
##
## - The 'flashlight' action (L) toggles it while the player is the mechanic.
## - Choosing the flashlight tool (tool prop tool_flashlight, InteractionSystem.TOOL_PROPS) turns
##   it on; choosing another tool leaves it as it is.
## - Back to the bowler role turns it off.
## Brightness, range and cone are gameplay_assumption (a typical LED work light; no document
## describes the mechanic's light).

const GROUP: StringName = &"flashlight"
const TOOL_ID: StringName = &"tool_flashlight"
const RANGE_M: float = 9.0
const CONE_DEG: float = 24.0
const ENERGY: float = 9.0
## Held a little below and to the right of the eye, like a light in the hand.
const OFFSET: Vector3 = Vector3(0.12, -0.1, -0.05)

var player: PlayerController = null


func _enter_tree() -> void:
	add_to_group(GROUP)


func _ready() -> void:
	name = "Flashlight"
	spot_range = RANGE_M
	spot_angle = CONE_DEG
	spot_angle_attenuation = 1.6
	spot_attenuation = 1.0
	light_energy = ENERGY
	light_color = Color(1.0, 0.96, 0.88)
	light_projector = _reflector()
	shadow_enabled = true
	position = OFFSET
	visible = false
	EventBus.tool_changed.connect(_on_tool_changed)
	EventBus.player_role_changed.connect(_on_role_changed)


## The pattern of a small reflector: a hot centre, a faint ring where the cup's edge doubles the light,
## and a soft spill out to the cone.
static func _reflector() -> GradientTexture2D:
	var fade := Gradient.new()
	fade.offsets = PackedFloat32Array([0.0, 0.16, 0.34, 0.50, 0.60, 0.70, 1.0])
	fade.colors = PackedColorArray([Color.WHITE, Color(0.96, 0.96, 0.95), Color(0.56, 0.56, 0.55), Color(0.42, 0.42, 0.42), Color(0.50, 0.49, 0.47), Color(0.36, 0.35, 0.34), Color(0.12, 0.12, 0.12)])
	var pattern := GradientTexture2D.new()
	pattern.gradient = fade
	pattern.fill = GradientTexture2D.FILL_RADIAL
	pattern.fill_from = Vector2(0.5, 0.5)
	pattern.fill_to = Vector2(1.0, 0.5)
	pattern.width = 128
	pattern.height = 128
	return pattern


static func find(tree: SceneTree) -> Flashlight:
	return tree.get_first_node_in_group(GROUP) as Flashlight


## Adds the flashlight to the player's eye (once). Returns it.
static func attach(to_player: PlayerController) -> Flashlight:
	if to_player == null or to_player.eye == null:
		return null
	for child: Node in to_player.eye.get_children():
		if child is Flashlight:
			return child as Flashlight
	var light: Flashlight = Flashlight.new()
	light.player = to_player
	to_player.eye.add_child(light)
	return light


func is_on() -> bool:
	return visible


func set_on(on: bool) -> void:
	if on and not _mechanic():
		return
	visible = on


func toggle() -> void:
	set_on(not visible)


func _mechanic() -> bool:
	return player == null or player.role == PlayerController.ROLE_MECHANIC


func _on_tool_changed(tool: StringName) -> void:
	if tool == TOOL_ID:
		set_on(true)


func _on_role_changed(role: StringName) -> void:
	if role != PlayerController.ROLE_MECHANIC:
		visible = false


func _unhandled_input(event: InputEvent) -> void:
	if not InputMap.has_action(&"flashlight") or event.is_echo():
		return
	if not event.is_action_pressed(&"flashlight") or not _mechanic():
		return
	var ui: UiRoot = UiRoot.find(get_tree())
	if ui != null and ui.is_capturing():
		return
	toggle()
	get_viewport().set_input_as_handled()
