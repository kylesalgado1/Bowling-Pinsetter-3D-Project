class_name InteractionSystem
extends Node
## The mechanic's interaction system (SPEC sections 11 and 12, Track 3 deliverable 4).
## Group "interaction_system".
##
## - A ray from the active camera's centre (PhysicsLayers.INTERACTION_MASK) finds the hovered
##   component (ComponentRegistry.component_of) or prop (ComponentRegistry.prop_of).
## - operate_machine works the control under the dot without touching the selection. The main
##   switch also accepts toggle_lockout. Both use the physical hit, never an exploded copy.
## - interact on a component selects it: EventBus.selection_changed and the neutral "selected"
##   outline (HighlightService). interact on the part that is already selected selects its
##   assembly (registry parent_id, when that is in the scene: selectable_parent), so an assembly
##   with no geometry of its own (table.assembly) can be inspected; interact on the part again
##   selects the part. interact on a tool prop picks that tool up.
## - perform(interaction) sends the selected component, the interaction and the current tool to
##   LaneController.interact: SafetyState and RepairValidator in the core decide. Nothing here
##   decides a repair; a refusal's reason is kept (last_blocked_reason) and signalled for the HUD.
## - All 13 interaction types of the core are offered (data/schemas/repair_procedure.schema.json
##   through CoreData.interaction_types); the core refuses the ones no documented step allows.
## - close_up frames the selection (CameraRig), exploded_view toggles the exploded view of the
##   selected assembly (ExplodedView); orbiting is the camera rig's.
## - Reach (SPEC section 11: the mechanic walks to the machine). Two ranges, both measured from the
##   walking player's eye (PlayerController.eye), never from the view camera (a camera focused on a
##   part from the approach does not bring the player's hands there):
##   - POINT_RANGE_M: how far the centre ray looks (hover, "Looking at").
##   - HAND_REACH_M: arm's reach (gameplay_assumption: a 1.75 m adult reaches about 0.75 m from
##     the shoulder, which sits about 0.25 m below and beside the eye; leaning gives a little more).
##     Hands-on actions need it: the interact key's selection of a part to work on and its grabs
##     (activate_by_player, the distance to the hit point), and the action menu's interactions
##     (perform_by_player, the distance to the nearest point of the selected part's bounds).
##   Out of reach, nothing is selected or sent to the core; the refusal is kept and signalled like
##   the core's (reason_id &"out_of_reach"). select() and perform() stay the unchecked API for
##   services and tests. The operator controls the Nexgen panel also operates
##   (OperatorControls.remote_operable: STOP/RUN, the rear stop switch, RESET) are exempt: the
##   panel operates them from anywhere, so selecting and operating them is limited only by
##   POINT_RANGE_M. The partner lane's STOP/RUN and RESET and the Safety Power Controller's
##   controls have no panel control: they need arm's reach like any hands-on action. Reading a display (registry kind "display": the Nexgen
##   diagnostic display) is looking, not touching: selecting it and inspect on it are limited by
##   POINT_RANGE_M (gameplay_assumption; the Nexgen panel shows the same display).
## - Grabbing (HandGrab): interact on a grabbable (a loose pin, a loose ball, a fault's stuck
##   object, a tool prop) within HAND_REACH_M takes it into the hand; interact while holding puts it
##   down. A stuck object's grab is its removal interaction on its component, decided by the core.
##   With a tool in the hand, interact on a part, a control or another tool selects it (the tool
##   stays in the hand: a mechanic works with the tool in hand); anywhere else (a floor, a bench,
##   nothing) it puts the tool down (selects_while_holding).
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
## How far the centre ray points (metres, gameplay_assumption), from the player's eye.
const POINT_RANGE_M: float = 6.0
## Arm's reach for hands-on actions (metres, gameplay_assumption, see the header), from the eye.
const HAND_REACH_M: float = 1.1
const OUT_OF_REACH: StringName = &"out_of_reach"
## A hands part refused the player's remove / reinstall (perform_by_player).
const HANDS_ON: StringName = &"hands_on"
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
## The last centre-ray pick of the mechanic's view ({} when it hit nothing): the HUD's crosshair.
var hovered_hit: Dictionary = {}
var current_tool: StringName = NO_TOOL
## The core's answer to the last perform() (null before the first).
var last_result: InteractionResult = null
## Reason of the last refused interaction ("" when the last one was allowed).
var last_blocked_reason: String = ""
## Input is read only while true (UI panels with focus turn it off).
var input_enabled: bool = true
## The last refusal came from the reach check of the interact key (cleared by a selection in reach).
var _reach_refused: bool = false
## The interaction perform() is sending to the core now (&"" otherwise): HandGrab tells a clear
## the player made from one the core made otherwise.
var performing: StringName = &""
## Hovered colliders whose tree_exiting is watched (instance id -> true).
var _watched: Dictionary = {}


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
		performing = interaction
		result = lane.interact(selected_id, interaction, current_tool)
		performing = &""
	return _finish(result, interaction)


## perform() for the player's own choice (the action menu, a grab): the selected component must be
## within HAND_REACH_M of the player's eye, else the interaction is refused here and the core is
## not asked.
## operate_control on a control the Nexgen panel also operates is not limited (see the header).
## A part the hands take off and put back (PinsetterView.hands_part: the rear elevator guard) is
## asked first, whichever way the player chose the action (its handles or the action menu): a
## removal needs free hands, a reinstall needs the part carried in the hands to within arm's reach
## of its mount. A removal the core allows comes into the hands once free (HandGrab.expect_part).
func perform_by_player(interaction: StringName) -> InteractionResult:
	var operator_control: bool = interaction == OPERATE_CONTROL and OperatorControls.is_remote_operable(selected_id)
	var refusal: String = ""
	var reason_id: StringName = OUT_OF_REACH
	if not selected_id.is_empty() and not operator_control:
		refusal = _hands_part_refusal(selected_id, interaction)
		if not refusal.is_empty():
			reason_id = HANDS_ON
		else:
			refusal = reach_refusal(selected_id, POINT_RANGE_M if read_by_sight(selected_id, interaction) else HAND_REACH_M)
	if refusal.is_empty():
		var component: StringName = selected_id
		var done: InteractionResult = perform(interaction)
		if done.allowed and interaction in [&"remove", &"detach", &"disconnect"] and RepairValidator.effect_fields(interaction).has("connection_status"):
			var hand: HandGrab = HandGrab.find(get_tree())
			if hand != null:
				hand.expect_part(component)
		return done
	var result: InteractionResult = InteractionResult.new()
	result.component_id = selected_id
	result.interaction = interaction
	result.reason_id = reason_id
	result.reason = refusal
	return _finish(result, interaction)


## The hands part's own refusal for the player's interaction on it ("" when there is none).
func _hands_part_refusal(component_id: StringName, interaction: StringName) -> String:
	var lane: LaneController = LaneController.find(get_tree())
	var bowling: BowlingLane = lane.get_parent() as BowlingLane if lane != null else null
	if bowling == null or bowling.view == null:
		return ""
	var part: Node = bowling.view.hands_part(component_id)
	if part == null or not part.has_method(&"player_refusal"):
		return ""
	return str(part.call(&"player_refusal", interaction, PlayerController.find(get_tree())))


func _finish(result: InteractionResult, interaction: StringName) -> InteractionResult:
	last_result = result
	last_blocked_reason = "" if result.allowed else result.reason
	_reach_refused = false
	if not result.allowed:
		interaction_blocked.emit(result.component_id, interaction, result.reason)
	interaction_performed.emit(result)
	return result


## Why the player cannot reach the component from where they stand: "" when its bounds are within
## HAND_REACH_M of the player's eye, when there is no player, or when it has no geometry to measure.
func reach_refusal(component_id: StringName, reach: float = HAND_REACH_M) -> String:
	var eye: Camera3D = _player_eye()
	if eye == null or ComponentRegistry.resolve(component_id).is_empty():
		return ""
	var box: AABB = ComponentRegistry.world_aabb(component_id)
	# An object stuck at the part is what the hands work on: reach is measured to it (an assembly's
	# bounds can be near while the object in it is far).
	var stuck: Node3D = _stuck_object_at(component_id)
	if stuck != null:
		box = stuck.global_transform * StuckObject.local_bounds(stuck)
		return _reach_text(str(stuck.get_meta(StuckObject.META_KIND, "object")).replace("_", " "), eye.global_position.distance_to(eye.global_position.clamp(box.position, box.end)), reach)
	var from: Vector3 = eye.global_position
	var nearest: Vector3 = from.clamp(box.position, box.end)
	return _reach_text(ComponentRegistry.display_name(component_id), from.distance_to(nearest), reach)


func _stuck_object_at(component_id: StringName) -> Node3D:
	var lane: LaneController = LaneController.find(get_tree())
	var bowling: BowlingLane = lane.get_parent() as BowlingLane if lane != null else null
	if bowling == null or bowling.view == null:
		return null
	return bowling.view.stuck_object(component_id)


## True when `interaction` on the component is reading it by sight (inspect on a display; see the
## header): limited by POINT_RANGE_M, not by arm's reach.
static func read_by_sight(component_id: StringName, interaction: StringName) -> bool:
	return interaction == &"inspect" and is_display(component_id)


static func is_display(component_id: StringName) -> bool:
	return not component_id.is_empty() and str(ComponentRegistry.entry(component_id).get("kind", "")) == "display"


## The assembly the interact key selects when it is pressed on the selected part again: the
## registry parent (parent_id) when it is in the scene, else &"".
func selectable_parent(component_id: StringName) -> StringName:
	if component_id.is_empty():
		return &""
	var parent: StringName = StringName(str(ComponentRegistry.entry(component_id).get("parent_id", "")))
	if parent.is_empty() or not ComponentRegistry.has_component(parent) or ComponentRegistry.resolve(parent).is_empty():
		return &""
	return parent


## True when the interact key, with a tool in the hand, selects what the hit is (a part, a control,
## another tool) rather than putting the tool down (a floor, a bench, nothing; see the header).
static func selects_while_holding(hit: Dictionary) -> bool:
	if hit.is_empty() or (hit.has("collider") and not is_instance_valid(hit["collider"])):
		return false
	if tool_of_prop(StringName(hit.get("prop_id", &""))) != NO_TOOL:
		return true
	var component: StringName = hit.get("component_id", &"")
	return not component.is_empty() and not HandGrab.PUT_DOWN_COMPONENTS.has(component)


static func _reach_text(what: String, distance: float, reach: float = HAND_REACH_M) -> String:
	if distance <= reach:
		return ""
	return "%s is out of reach (%.1f m away; arm's reach %.1f m): step closer" % [what, distance, reach]


## The reach that applies to the interact key on this hit: POINT_RANGE_M for a control the Nexgen
## panel also operates and for a display (see the header), HAND_REACH_M for everything else.
static func reach_for(hit: Dictionary) -> float:
	var component: StringName = hit.get("component_id", &"")
	return POINT_RANGE_M if OperatorControls.is_remote_operable(component) or is_display(component) else HAND_REACH_M


## Distance from the walking player's eye to the hit point (INF without a player or a point).
func hit_distance(hit: Dictionary) -> float:
	var eye: Camera3D = _player_eye()
	if eye == null or not hit.has("position"):
		return INF
	return eye.global_position.distance_to(hit["position"] as Vector3)


func _player_eye() -> Camera3D:
	var player: PlayerController = PlayerController.find(get_tree())
	return player.eye if player != null and player.eye != null and player.eye.is_inside_tree() else null


## What the centre ray hits: {"component_id", "prop_id", "position", "collider"}; {} for nothing.
## origin/direction are world space. The exploded view's parts are picked first while it is open.
func pick(origin: Vector3, direction: Vector3, length: float = POINT_RANGE_M) -> Dictionary:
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


## The interact action on a pick result: a tool prop is picked up (the current tool, held in the
## hand by HandGrab), a component is selected, nothing clears the selection.
func activate(hit: Dictionary) -> void:
	var prop: StringName = hit.get("prop_id", &"")
	var component: StringName = hit.get("component_id", &"")
	var tool: StringName = tool_of_prop(prop)
	if tool != NO_TOOL:
		set_tool(tool)
		var hand: HandGrab = HandGrab.find(get_tree())
		if hand != null:
			hand.hold_tool_prop(prop)
	elif not component.is_empty():
		var parent: StringName = selectable_parent(component) if component == selected_id else &""
		select(parent if not parent.is_empty() else component)
	else:
		select(&"")


## operate_control on an operator control (STOP/RUN, the rear mechanic's stop switch, RESET)
## sends its operator event through OperatorControls, the same service the Nexgen panel uses; the
## core then decides what the event does. Other controls go to the core like any interaction.
func _operate(component_id: StringName, lockout: bool = false) -> InteractionResult:
	var result: InteractionResult = InteractionResult.new()
	result.component_id = component_id
	result.interaction = OperatorControls.LOCKOUT_ACTION if lockout else OPERATE_CONTROL
	var controls: OperatorControls = OperatorControls.find(get_tree())
	if controls == null:
		result.reason = "no operator controls in this scene"
	elif lockout:
		result.reason = controls.toggle_lockout()
	else:
		result.reason = controls.operate(component_id)
	result.allowed = result.reason.is_empty()
	result.reason_id = &"ok" if result.allowed else &"not_operable"
	return result


## The same eligibility test drives both the prompt and the actual input. A tool leaves one
## hand free for the key binding. A mouse click with any item held is reserved for tossing it.
static func aimed_control(hit: Dictionary, hand: HandGrab) -> StringName:
	if hand != null and hand.is_holding() and hand.held_kind != HandGrab.KIND_TOOL:
		return &""
	if not is_instance_valid(hit.get("collider")):
		return &""
	var component: StringName = hit.get("component_id", &"")
	return component if OperatorControls.is_operable(component) else &""


func _operate_aimed(lockout: bool, mouse: bool) -> bool:
	var hand: HandGrab = HandGrab.find(get_tree())
	if mouse and (Input.mouse_mode != Input.MOUSE_MODE_CAPTURED or (hand != null and hand.is_holding())):
		return false
	var hit: Dictionary = pick_from_camera()
	var component: StringName = aimed_control(hit, hand)
	if component.is_empty() or (lockout and component != OperatorControls.MAIN_POWER):
		return false
	var refusal: String = _reach_text(ComponentRegistry.display_name(component), hit_distance(hit), reach_for(hit))
	if not refusal.is_empty():
		_refuse_reach(component, refusal)
	else:
		var result: InteractionResult = _operate(component, lockout)
		_finish(result, result.interaction)
	return true


## The interact key on what the view centres on: a grab (HandGrab) or activate(), unless the hit
## point is out of the walking player's reach (the view camera may be focused far from the player;
## see reach_for). Then nothing changes but the refusal, which the HUD shows like the core's.
func activate_by_player(hit: Dictionary, allow_grab: bool = true) -> void:
	if hit.has("collider") and not is_instance_valid(hit["collider"]):
		hit = {}
	var eye: Camera3D = _player_eye()
	var component: StringName = hit.get("component_id", &"")
	var prop: StringName = hit.get("prop_id", &"")
	var hand: HandGrab = HandGrab.find(get_tree())
	var grabbable: bool = allow_grab and hand != null and hand.is_grabbable(hit)
	if eye != null and hit.has("position") and (grabbable or not (component.is_empty() and prop.is_empty())):
		var what: String = ComponentRegistry.display_name(component) if not component.is_empty() else HandGrab.item_name(hit)
		var refusal: String = _reach_text(what, eye.global_position.distance_to(hit["position"] as Vector3), reach_for(hit))
		if not refusal.is_empty():
			_refuse_reach(component, refusal)
			return
	if _reach_refused:
		last_blocked_reason = ""
		_reach_refused = false
	if grabbable:
		hand.grab(hit)
		return
	activate(hit)


func _refuse_reach(component: StringName, refusal: String) -> void:
	last_blocked_reason = refusal
	_reach_refused = true
	interaction_blocked.emit(component, &"interact", refusal)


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
	hovered_hit = hit
	var collider: Node = hit.get("collider") as Node
	if collider != null and not _watched.has(collider.get_instance_id()):
		_watched[collider.get_instance_id()] = true
		collider.tree_exiting.connect(_on_hovered_exiting.bind(collider), CONNECT_ONE_SHOT)
	var component: StringName = hit.get("component_id", &"")
	var prop: StringName = hit.get("prop_id", &"")
	if component != hovered_id or prop != hovered_prop:
		hovered_id = component
		hovered_prop = prop
		hovered_changed.emit(component, prop)


func _unhandled_input(event: InputEvent) -> void:
	if not input_enabled or not _mechanic_input() or event.is_echo():
		return
	if event.is_action_pressed(&"operate_machine") or event.is_action_pressed(&"toggle_lockout"):
		if _operate_aimed(event.is_action_pressed(&"toggle_lockout"), event is InputEventMouseButton):
			get_viewport().set_input_as_handled()
	elif event.is_action_pressed(&"interact"):
		var player: PlayerController = PlayerController.find(get_tree())
		if player != null and player.is_climbing():
			get_viewport().set_input_as_handled()
			return
		var hand: HandGrab = HandGrab.find(get_tree())
		var hit: Dictionary = pick_from_camera()
		if hand != null and hand.is_holding():
			if hand.held_kind == HandGrab.KIND_TOOL and selects_while_holding(hit):
				activate_by_player(hit, false)
			else:
				hand.drop()
		elif player == null or not player.try_catwalk_mantle(hit):
			activate_by_player(hit)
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


## The hovered item left the tree (freed: a lane reset, a load): forget the hit at once, so nothing
## reads a freed collider before the next physics frame.
func _on_hovered_exiting(collider: Node) -> void:
	_watched.erase(collider.get_instance_id())
	if hovered_hit.get("collider") == collider:
		hovered_hit = {}
		if not hovered_id.is_empty() or not hovered_prop.is_empty():
			hovered_id = &""
			hovered_prop = &""
			hovered_changed.emit(hovered_id, hovered_prop)


func _on_lane_reset() -> void:
	hovered_hit = {}
	select(&"")
	last_result = null
	last_blocked_reason = ""
	_reach_refused = false
