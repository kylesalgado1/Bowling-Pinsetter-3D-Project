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
const ENERGY: float = 6.0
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
	shadow_enabled = true
	position = OFFSET
	visible = false
	EventBus.tool_changed.connect(_on_tool_changed)
	EventBus.player_role_changed.connect(_on_role_changed)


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
