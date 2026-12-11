class_name InteractionSystem
extends Node
## The mechanic's interaction system (SPEC sections 11 and 12, Track 3 deliverable 4).
## Group "interaction_system".
##
## - A ray from the active camera's centre (PhysicsLayers.INTERACTION_MASK) finds the hovered
##   component (ComponentRegistry.component_of) or prop (ComponentRegistry.prop_of).
## - interact on a component selects it: EventBus.selection_changed and the neutral "selected"
##   outline (HighlightService). interact on a tool prop picks that tool up.
## - perform(interaction) sends the selected component, the interaction and the current tool to
##   LaneController.interact: SafetyState and RepairValidator in the core decide. Nothing here
##   decides a repair; a refusal's reason is kept (last_blocked_reason) and signalled for the HUD.
## - All 13 interaction types of the core are offered (data/schemas/repair_procedure.schema.json
##   through CoreData.interaction_types); the core refuses the ones no documented step allows.
## - close_up frames the selection (CameraRig), exploded_view toggles the exploded view of the
##   selected assembly (ExplodedView); orbiting is the camera rig's.
## - Reach (SPEC section 11: the mechanic walks to the machine). The player's own input (the
##   interact key, an action chosen in the action menu) reaches REACH_M from the walking player's
##   eye (PlayerController.eye), never from the view camera: a camera focused on a part from the
##   approach does not bring the player's hands there. Out of reach, nothing is selected or sent to
##   the core; the refusal is kept and signalled like the core's (reason_id &"out_of_reach").
##   select() and perform() stay the unchecked API for services and tests. Operating the Nexgen
##   panel's controls (OperatorControls) is not limited by reach: the panel sends the same events
##   from anywhere.
##
## Tools. The data and the core use one tool id: "ohmmeter" (RepairValidator.TOOL_OHMMETER, for
## measure: "check continuity with an ohmmeter", GS-TS-47-902739-000 p.6-7, Cable Repair); every
## J1 repair step has tool null. The environment's tool props map to tool ids in TOOL_PROPS:
## - tool_multimeter -> "ohmmeter": gameplay_assumption (a multimeter on its resistance range is
##   an ohmmeter; the manual names the ohmmeter only).
## - every other tool prop keeps its prop id as its tool id ("tool_wrench", ...). No data step
##   names them, so they satisfy no documented tool requirement (TODO(UNVERIFIED): which tools the
##   GS manual's procedures need beyond the ohmmeter).

## The ray found a different component / prop (&"" when nothing).
signal hovered_changed(component_id: StringName, prop_id: StringName)
## perform() finished; the result is the core's.
signal interaction_performed(result: InteractionResult)
## The core refused an interaction: the reason the HUD shows.
signal interaction_blocked(component_id: StringName, interaction: StringName, reason: String)

const GROUP: StringName = &"interaction_system"
const OPERATE_CONTROL: StringName = &"operate_control"
## How far the player can reach or point at a part (metres, gameplay_assumption), measured from
## the player's eye.
const REACH_M: float = 6.0
const OUT_OF_REACH: StringName = &"out_of_reach"
const NO_TOOL: StringName = &""
## Tool props of environment.glb -> the tool id the player carries (see the header).
const TOOL_PROPS: Dictionary = {
	"tool_multimeter": &"ohmmeter",
	"tool_flashlight": &"tool_flashlight",
	"tool_nut_driver": &"tool_nut_driver",
	"tool_pliers": &"tool_pliers",
	"tool_screwdriver": &"tool_screwdriver",
	"tool_wrench": &"tool_wrench",
}

var selected_id: StringName = &""
var hovered_id: StringName = &""
var hovered_prop: StringName = &""
var current_tool: StringName = NO_TOOL
## The core's answer to the last perform() (null before the first).
var last_result: InteractionResult = null
## Reason of the last refused interaction ("" when the last one was allowed).
var last_blocked_reason: String = ""
## Input is read only while true (UI panels with focus turn it off).
var input_enabled: bool = true
## The last refusal came from the reach check of the interact key (cleared by a selection in reach).
var _reach_refused: bool = false


func _enter_tree() -> void:
	add_to_group(GROUP)


func _ready() -> void:
	EventBus.lane_reset.connect(_on_lane_reset)


static func find(tree: SceneTree) -> InteractionSystem:
	return tree.get_first_node_in_group(GROUP) as InteractionSystem


## The 13 interaction types of the core, in schema order.
func interactions() -> PackedStringArray:
	return Config.core_data().interaction_types.duplicate()


## Tool ids the player can carry here: bare hands first, then one per tool prop in the scene.
func tools() -> Array[StringName]:
	var result: Array[StringName] = [NO_TOOL]
	var props: Array = TOOL_PROPS.keys()
	props.sort()
	for prop: Variant in props:
		if ComponentRegistry.prop_node(StringName(str(prop))) != null:
			var tool: StringName = TOOL_PROPS[prop]
			if not result.has(tool):
				result.append(tool)
	return result


## The tool id a prop gives, or &"" when the prop is not a tool.
static func tool_of_prop(prop_id: StringName) -> StringName:
	return TOOL_PROPS.get(String(prop_id), NO_TOOL)


func set_tool(tool: StringName) -> bool:
	if tool != NO_TOOL and not tools().has(tool):
		return false
	if tool == current_tool:
		return true
	current_tool = tool
	EventBus.tool_changed.emit(tool)
	return true


## Cycles through tools() (tool_next / tool_prev).
func cycle_tool(step: int) -> void:
	var list: Array[StringName] = tools()
	var index: int = list.find(current_tool)
	set_tool(list[posmod(index + step, list.size())])


## Selects a component (&"" clears the selection). Returns false for an unknown id.
func select(component_id: StringName) -> bool:
	if not component_id.is_empty() and not ComponentRegistry.has_component(component_id):
		return false
	if component_id == selected_id:
		return true
	selected_id = component_id
	var highlight: HighlightService = HighlightService.find(get_tree())
	if highlight != null:
		highlight.clear(HighlightService.SOURCE_SELECTION)
		if not component_id.is_empty():
			highlight.apply(PackedStringArray([String(component_id)]), HighlightService.ROLE_SELECTED, HighlightService.SOURCE_SELECTION)
	EventBus.selection_changed.emit(component_id)
	return true


## One interaction on the selected component with the current tool. The core decides.
func perform(interaction: StringName) -> InteractionResult:
	var result: InteractionResult = null
	var lane: LaneController = LaneController.find(get_tree())
	if selected_id.is_empty() or lane == null:
		result = InteractionResult.new()
		result.component_id = selected_id
		result.interaction = interaction
		result.reason_id = &"nothing_selected" if selected_id.is_empty() else &"no_lane"
		result.reason = "select a component first" if selected_id.is_empty() else "no lane is running"
	elif interaction == OPERATE_CONTROL and OperatorControls.is_operable(selected_id):
		result = _operate(selected_id)
	else:
		result = lane.interact(selected_id, interaction, current_tool)
	return _finish(result, interaction)


## perform() for the player's own choice (the action menu): the selected component must be within
## REACH_M of the player's eye, else the interaction is refused here and the core is not asked.
## operate_control on an OperatorControls control is not limited (see the header).
func perform_by_player(interaction: StringName) -> InteractionResult:
	var operator_control: bool = interaction == OPERATE_CONTROL and OperatorControls.is_operable(selected_id)
	var refusal: String = "" if selected_id.is_empty() or operator_control else reach_refusal(selected_id)
	if refusal.is_empty():
		return perform(interaction)
	var result: InteractionResult = InteractionResult.new()
	result.component_id = selected_id
	result.interaction = interaction
	result.reason_id = OUT_OF_REACH
	result.reason = refusal
	return _finish(result, interaction)


func _finish(result: InteractionResult, interaction: StringName) -> InteractionResult:
	last_result = result
	last_blocked_reason = "" if result.allowed else result.reason
	_reach_refused = false
	if not result.allowed:
		interaction_blocked.emit(result.component_id, interaction, result.reason)
	interaction_performed.emit(result)
	return result


## Why the player cannot reach the component from where they stand: "" when its bounds are within
## REACH_M of the player's eye, when there is no player, or when it has no geometry to measure.
func reach_refusal(component_id: StringName) -> String:
	var eye: Camera3D = _player_eye()
	if eye == null or ComponentRegistry.resolve(component_id).is_empty():
		return ""
	var box: AABB = ComponentRegistry.world_aabb(component_id)
	var from: Vector3 = eye.global_position
	var nearest: Vector3 = from.clamp(box.position, box.end)
	return _reach_text(ComponentRegistry.display_name(component_id), from.distance_to(nearest))


static func _reach_text(what: String, distance: float) -> String:
	if distance <= REACH_M:
		return ""
	return "%s is out of reach (%.1f m away; reach %.0f m): walk to it first" % [what, distance, REACH_M]


func _player_eye() -> Camera3D:
	var player: PlayerController = PlayerController.find(get_tree())
	return player.eye if player != null and player.eye != null and player.eye.is_inside_tree() else null


## What the centre ray hits: {"component_id", "prop_id", "position", "collider"}; {} for nothing.
## origin/direction are world space. The exploded view's parts are picked first while it is open.
func pick(origin: Vector3, direction: Vector3, length: float = REACH_M) -> Dictionary:
	var dir: Vector3 = direction.normalized()
	var exploded: ExplodedView = ExplodedView.find(get_tree())
	var exploded_hit: Dictionary = exploded.pick(origin, dir, length) if exploded != null and exploded.is_active() else {}
	var viewport: Viewport = get_viewport()
	if viewport == null or viewport.world_3d == null:
		return exploded_hit
	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(origin, origin + dir * length, PhysicsLayers.INTERACTION_MASK)
	var hit: Dictionary = viewport.world_3d.direct_space_state.intersect_ray(query)
	if not exploded_hit.is_empty():
		var exploded_distance: float = origin.distance_to(exploded_hit["position"] as Vector3)
		if hit.is_empty() or exploded_distance <= origin.distance_to(hit["position"] as Vector3):
			return exploded_hit
	if hit.is_empty():
		return {}
	var collider: Object = hit.get("collider")
	var node: Node = collider as Node
	if node == null:
		return {}
	return {
		"component_id": ComponentRegistry.component_of(node),
		"prop_id": ComponentRegistry.prop_of(node),
		"position": hit["position"],
		"collider": node,
	}


## The interact action on a pick result: a tool prop is picked up, a component is selected,
## nothing clears the selection.
func activate(hit: Dictionary) -> void:
	var prop: StringName = hit.get("prop_id", &"")
	var component: StringName = hit.get("component_id", &"")
	var tool: StringName = tool_of_prop(prop)
	if tool != NO_TOOL:
		set_tool(tool)
	elif not component.is_empty():
		select(component)
	else:
		select(&"")


## operate_control on an operator control (STOP/RUN, the rear mechanic's stop switch, RESET)
## sends its operator event through OperatorControls, the same service the Nexgen panel uses; the
## core then decides what the event does. Other controls go to the core like any interaction.
func _operate(component_id: StringName) -> InteractionResult:
	var result: InteractionResult = InteractionResult.new()
	result.component_id = component_id
	result.interaction = OPERATE_CONTROL
	var controls: OperatorControls = OperatorControls.find(get_tree())
	result.reason = "no operator controls in this scene" if controls == null else controls.operate(component_id)
	result.allowed = result.reason.is_empty()
	result.reason_id = &"ok" if result.allowed else &"not_operable"
	return result


## The interact key on what the view centres on: activate(), unless the hit point is out of the
## walking player's reach (the view camera may be focused far from the player). Then nothing
## changes but the refusal, which the HUD shows like the core's.
func activate_by_player(hit: Dictionary) -> void:
	var eye: Camera3D = _player_eye()
	var component: StringName = hit.get("component_id", &"")
	var prop: StringName = hit.get("prop_id", &"")
	if eye != null and hit.has("position") and not (component.is_empty() and prop.is_empty()):
		var what: String = ComponentRegistry.display_name(component) if not component.is_empty() else String(prop)
		var refusal: String = _reach_text(what, eye.global_position.distance_to(hit["position"] as Vector3))
		if not refusal.is_empty():
			last_blocked_reason = refusal
			_reach_refused = true
			interaction_blocked.emit(component, &"interact", refusal)
			return
	if _reach_refused:
		last_blocked_reason = ""
		_reach_refused = false
	activate(hit)


## The ray from the active camera's centre (forward along -Z), or {} without a camera.
func pick_from_camera() -> Dictionary:
	var camera: Camera3D = active_camera()
	if camera == null:
		return {}
	return pick(camera.global_position, -camera.global_basis.z)


## The camera the player sees through: the viewport's current one, else the rig's, else the
## player's eye.
func active_camera() -> Camera3D:
	var viewport: Viewport = get_viewport()
	var camera: Camera3D = viewport.get_camera_3d() if viewport != null else null
	if camera != null:
		return camera
	var rig: CameraRig = CameraRig.find(get_tree())
	if rig != null:
		return rig.camera
	var player: PlayerController = PlayerController.find(get_tree())
	return player.eye if player != null else null


func _physics_process(_delta: float) -> void:
	if not input_enabled or not _mechanic_input():
		return
	var hit: Dictionary = pick_from_camera()
	var component: StringName = hit.get("component_id", &"")
	var prop: StringName = hit.get("prop_id", &"")
	if component != hovered_id or prop != hovered_prop:
		hovered_id = component
		hovered_prop = prop
		hovered_changed.emit(component, prop)


func _unhandled_input(event: InputEvent) -> void:
	if not input_enabled or not _mechanic_input() or event.is_echo():
		return
	if event.is_action_pressed(&"interact"):
		activate_by_player(pick_from_camera())
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed(&"tool_next"):
		cycle_tool(1)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed(&"tool_prev"):
		cycle_tool(-1)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed(&"close_up"):
		toggle_close_up()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed(&"exploded_view"):
		toggle_exploded_view()
		get_viewport().set_input_as_handled()


## Frames the selection with the camera rig, or returns to the player view when it already does.
func toggle_close_up() -> bool:
	var rig: CameraRig = CameraRig.find(get_tree())
	if rig == null or selected_id.is_empty():
		return false
	if rig.is_focusing() and rig.focused_id == selected_id:
		rig.release_focus()
		return true
	return rig.focus_on(selected_id)


## Opens the exploded view of the selected assembly, or closes an open one. Returns the refusal
## reason ("" when it opened or closed).
func toggle_exploded_view() -> String:
	var exploded: ExplodedView = ExplodedView.find(get_tree())
	if exploded == null:
		return "the exploded view is not available"
	if exploded.is_active():
		exploded.collapse()
		return ""
	if selected_id.is_empty():
		return "select an assembly first"
	return exploded.explode(selected_id)


## Input is the mechanic's: with no player in the scene, or while the player is the mechanic.
func _mechanic_input() -> bool:
	var player: PlayerController = PlayerController.find(get_tree())
	return player == null or player.role == PlayerController.ROLE_MECHANIC


func _on_lane_reset() -> void:
	select(&"")
	last_result = null
	last_blocked_reason = ""
	_reach_refused = false
