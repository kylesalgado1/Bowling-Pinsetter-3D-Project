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
## - close_up leans over the aimed cushion, looks into an open return,
##   or frames the selection (CameraRig). exploded_view toggles the selected assembly.
## - Reach (SPEC section 11: the mechanic walks to the machine). Ranges are measured from the
##   walking player's eye (PlayerController.eye), never from the view camera (a camera focused on a
##   part from the approach does not bring the player's hands there):
##   - POINT_RANGE_M: how far the centre ray looks (hover, "Looking at").
##   - HAND_REACH_M: arm's reach (gameplay_assumption: a 1.75 m adult reaches about 0.75 m from
##     the shoulder, which sits about 0.25 m below and beside the eye; leaning gives a little more).
##     Hands-on actions need it: the interact key's selection of a part to work on and its grabs
##     (activate_by_player, the distance to the hit point), and the action menu's interactions
##     (perform_by_player, the distance to the nearest point of the selected part's bounds).
##   - AcceleratorJam.SERVICE_REACH_M allows a longer reach to the affected return only.
##   Out of reach, nothing is selected or sent to the core; the refusal is kept and signalled like
##   the core's (reason_id &"out_of_reach"). select() and perform() stay the unchecked API for
##   services and tests. The operator controls the Nexgen panel also operates
##   (OperatorControls.remote_operable: STOP/RUN, the rear stop switch, SET, RESET) are exempt: the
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
const ReturnPlunger := preload("res://scripts/interaction/return_plunger.gd")
const OPERATE_CONTROL: StringName = &"operate_control"
## How far the centre ray points (metres, gameplay_assumption), from the player's eye.
const POINT_RANGE_M: float = 6.0
## Arm's reach for hands-on actions (metres, gameplay_assumption, see the header), from the eye.
const HAND_REACH_M: float = 1.1
## Measure kicks at the pit board and feed plates from the mechanic's feet.
const KICK_REACH_M := 0.95
const KICK := &"kick"
## In practice the mechanic can lean over a carrier while standing.
const MACHINE_PIN_REACH_M := 2.15
## How far behind the fingers of a shovel a clamped pin is still in the grip (metres). The pin
## tapers toward both ends, so its neck and base lie deeper than its belly.
const FINGER_REACH_M := 0.10
## Left mouse held on a pin in the return: draw it out instead of taking it.
const DRAG := &"drag"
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
func perform_by_player(interaction: StringName, aimed_pin: Pin = null) -> InteractionResult:
	if interaction == &"clear_obstruction" and not selected_id.is_empty():
		var jam := _stuck_object_at(selected_id) as Pin
		if jam != null or aimed_pin != null:
			return _take_jammed_pin(aimed_pin if aimed_pin != null else jam)
	var operator_control: bool = interaction == OPERATE_CONTROL and OperatorControls.is_remote_operable(selected_id)
	var refusal: String = ""
	var reason_id: StringName = OUT_OF_REACH
	if not selected_id.is_empty() and not operator_control:
		refusal = _hands_part_refusal(selected_id, interaction)
		if not refusal.is_empty():
			reason_id = HANDS_ON
		else:
			refusal = reach_refusal(selected_id, POINT_RANGE_M if read_by_sight(selected_id, interaction) else HAND_REACH_M)
	var spare := HandGrab.find(get_tree()) if interaction == &"replace" else null
	if spare != null and not spare.spare_id.is_empty() and ComponentRegistry.base_id(selected_id) != spare.spare_id:
		refusal = "The %s is for a different part. Keep it or return it at the shelf." % HandGrab.SpareShelf.part_name(spare.spare_id)
		reason_id = HANDS_ON
	if refusal.is_empty() and interaction in [&"disconnect", &"connect"] and ComponentRegistry.base_id(selected_id) in LaneSimulation.ServiceCircuit.ids():
		# Preserve the prescribed BA repair, including its audit and
		# restart prompts. Free maintenance also works before any code.
		var lane := LaneController.find(get_tree())
		var work := preload("res://scripts/interaction/field_station.gd").new(self, selected_id)
		if interaction == &"disconnect" or work.id != LaneSimulation.ServiceCircuit.AS_LEAD or lane.case_code(work.number) != "BA" or not lane.is_case_open(work.number):
			var answer := InteractionResult.new()
			answer.component_id = selected_id
			answer.interaction = interaction
			answer.reason = work.apply("unplug" if interaction == &"disconnect" else "connect")
			answer.allowed = answer.reason.is_empty()
			answer.reason_id = &"ok" if answer.allowed else &"service_refused"
			if answer.allowed:
				answer.reason = work.circuit.inspect(work.id)
			return _finish(answer,interaction)
	if refusal.is_empty():
		var component: StringName = selected_id
		var done: InteractionResult = perform(interaction)
		if spare != null and done.allowed and done.validated:
			spare.return_spare()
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


func _take_jammed_pin(pin: Pin) -> InteractionResult:
	var lane := LaneController.find(get_tree())
	var view := lane.machine_view(maxi(1, ComponentRegistry.instance_lane(selected_id)))
	var hand := HandGrab.find(get_tree())
	var result := InteractionResult.new()
	result.component_id = selected_id
	result.interaction = &"clear_obstruction"
	result.reason_id = HANDS_ON
	var id := ComponentRegistry.base_id(selected_id)
	var elevator := view != null and view.deck != null and view.deck.elevator_contact.jam_pin(id) == pin
	if view == null or not (elevator or view.shark.owns_pin(id, pin)):
		result.reason = "That pin is no longer jammed here."
	elif hand == null or hand.is_holding():
		result.reason = "Put down the item in your hand first."
	else:
		result.reason = reach_refusal(selected_id, HAND_REACH_M, pin)
		if result.reason.is_empty():
			performing = &"clear_obstruction"
			if elevator:
				result = view.deck.elevator_contact.take_pin(pin, current_tool, hand)
			else:
				result = view.shark.take_pin(pin, current_tool, hand)
			performing = &""
		else:
			result.reason_id = OUT_OF_REACH
	return _finish(result, &"clear_obstruction")


## The hands part's own refusal for the player's interaction on it ("" when there is none).
func _hands_part_refusal(component_id: StringName, interaction: StringName) -> String:
	var lane: LaneController = LaneController.find(get_tree())
	var view := lane.machine_view(maxi(1, ComponentRegistry.instance_lane(component_id))) if lane != null else null
	if view == null:
		return ""
	var part: Node = view.hands_part(ComponentRegistry.base_id(component_id))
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
func reach_refusal(component_id: StringName, reach: float = HAND_REACH_M, aimed_pin: Pin = null) -> String:
	var eye: Camera3D = _player_eye()
	if eye == null or ComponentRegistry.resolve(component_id).is_empty():
		return ""
	var box: AABB = ComponentRegistry.world_aabb(component_id)
	# An object stuck at the part is what the hands work on: reach is measured to it (an assembly's
	# bounds can be near while the object in it is far).
	var stuck: Node3D = aimed_pin if aimed_pin != null else _stuck_object_at(component_id)
	if stuck != null:
		if stuck is Pin:
			reach = maxf(reach, _machine_pin_reach(stuck as Pin))
		if ComponentRegistry.base_id(component_id) == AcceleratorJam.ASSEMBLY:
			var access := AcceleratorJam.target(pick_from_camera())
			if access != null and access.stuck_pin() == stuck and access.service_refusal().is_empty():
				reach = access.reach({"collider": stuck.get_node("GrabHandle")})
		# Clamp in the object's frame. The enclosing world box of an
		# angled pin can include empty space beside its ends.
		var local := StuckObject.local_bounds(stuck)
		var grip := stuck.to_global(stuck.to_local(eye.global_position).clamp(local.position, local.end))
		return _reach_text(str(stuck.get_meta(StuckObject.META_KIND, "object")).replace("_", " "), eye.global_position.distance_to(grip), reach)
	var from: Vector3 = eye.global_position
	var nearest: Vector3 = from.clamp(box.position, box.end)
	if ComponentRegistry.base_id(component_id) in [OperatorControls.STOP_RUN, OperatorControls.RESET]:
		var rear := LanePairView.rear_copy(get_tree(), component_id)
		if rear != null:
			var rear_box := rear.global_transform * rear.get_aabb()
			var other := from.clamp(rear_box.position, rear_box.end)
			if from.distance_squared_to(other) < from.distance_squared_to(nearest):
				nearest = other
	return _reach_text(ComponentRegistry.display_name(component_id), from.distance_to(nearest), reach)


func _stuck_object_at(component_id: StringName) -> Node3D:
	var lane: LaneController = LaneController.find(get_tree())
	var view := lane.machine_view(maxi(1, ComponentRegistry.instance_lane(component_id))) if lane != null else null
	return view.stuck_object(ComponentRegistry.base_id(component_id)) if view != null else null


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
	if parent.is_empty():
		return &""
	parent = ComponentRegistry.mounted_id(parent, ComponentRegistry.instance_lane(component_id))
	if ComponentRegistry.resolve(parent).is_empty():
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
	return not component.is_empty() and not HandGrab.PUT_DOWN_COMPONENTS.has(ComponentRegistry.base_id(component))


static func _reach_text(what: String, distance: float, reach: float = HAND_REACH_M) -> String:
	if distance <= reach:
		return ""
	return "%s is out of reach (%.1f m away; arm's reach %.1f m): step closer" % [what, distance, reach]


## The reach that applies to the interact key on this hit: POINT_RANGE_M for a control the Nexgen
## panel also operates and for a display, service reach for a return jam, HAND_REACH_M otherwise.
static func reach_for(hit: Dictionary) -> float:
	var access := AcceleratorJam.target(hit)
	if access != null:
		return access.reach(hit)
	var stray := AcceleratorJam.for_stray(hit.get("collider") as Node)
	if stray != null:
		return stray.stray_reach(hit.collider)
	if hit.get("collider") is Pin:
		return _machine_pin_reach(hit.collider)
	# In assisted play a standing player can bend to pick up a loose
	# cover at their feet. Keep the same horizontal reach and sight ray.
	var guard := HandGrab.carriable_of(hit.get("collider") as Node) as ElevatorRearGuard
	if guard != null and guard.carry_available() and hit.has("position"):
		var lane := LaneController.find(guard.get_tree())
		var player := PlayerController.find(guard.get_tree())
		if lane != null and not lane.enforces_safety() and player != null and player.eye != null:
			var drop := maxf(0.0, player.eye.global_position.y - (hit.position as Vector3).y)
			return minf(2.0, Vector2(HAND_REACH_M, drop).length())
	var component: StringName = hit.get("component_id", &"")
	return POINT_RANGE_M if OperatorControls.is_remote_operable(component) or is_display(component) else HAND_REACH_M


static func _machine_pin_reach(pin: Pin) -> float:
	if (pin.state in [Pin.State.SHARK, Pin.State.ELEVATOR] or pin.is_machine_carried()) and pin.is_inside_tree():
		var lane := LaneController.find(pin.get_tree())
		if lane != null and not lane.enforces_safety():
			return MACHINE_PIN_REACH_M
	return HAND_REACH_M


## Aim at a guide to pull its exposed jammed pin. A direct hit on a
## specific pin always takes that body, including a backed-up feed pin.
func shark_grab_target(hit: Dictionary) -> Dictionary:
	var id := StringName(hit.get("component_id", &""))
	if hit.get("collider") is Pin or ComponentRegistry.base_id(id) not in SharkDrive.GRAB_SURFACES:
		return hit
	var lane := LaneController.find(get_tree())
	if lane == null or lane.enforces_safety() or not hit.has("position"):
		return hit
	var rig := lane.machine_view(maxi(1, ComponentRegistry.instance_lane(id)))
	if rig == null or rig.deck == null:
		return hit
	var pins := rig.deck.shark_pins()
	if pins.is_empty():
		return hit
	var pin := pins.back() as Pin
	var center := pin.global_transform * (Vector3.UP * Pin.HEIGHT_M * 0.5)
	if center.distance_to(hit.position) > Pin.HEIGHT_M:
		return hit
	return {"component_id": ComponentRegistry.component_of(pin), "prop_id": &"pin",
		"position": center, "collider": pin}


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
	var left_behind: Array[RID] = []
	for body: CollisionObject3D in get_tree().get_nodes_in_group(ComponentRegistry.LEFT_BEHIND_GROUP):
		left_behind.append(body.get_rid())
	query.exclude = left_behind
	var hit: Dictionary = viewport.world_3d.direct_space_state.intersect_ray(query)
	var solid := hit
	# Some parts have a small working collider and a larger visible mount.
	# Test the mount's exact triangles only up to the nearest obstruction.
	var end: Vector3 = hit.get("position", query.to)
	for mount: MeshInstance3D in get_tree().get_nodes_in_group(ComponentRegistry.PICK_MESH_GROUP):
		if not mount.is_visible_in_tree() or mount.mesh == null:
			continue
		var local := mount.global_transform.affine_inverse()
		var from := local * origin
		var to := local * end
		if mount.get_aabb().intersects_segment(from, to) == null:
			continue
		var contact := mount.mesh.generate_triangle_mesh().intersect_segment(from, to)
		if not contact.is_empty():
			end = mount.to_global(contact.position)
			hit = {"collider": mount, "position": end}
	if _is_clamping_shovel(hit, solid):
		hit = solid
	if not exploded_hit.is_empty():
		var exploded_distance: float = origin.distance_to(exploded_hit["position"] as Vector3)
		if hit.is_empty() or exploded_distance <= origin.distance_to(hit["position"] as Vector3):
			return exploded_hit
	if hit.is_empty():
		return {}
	var node := hit.get("collider") as Node
	if node == null:
		return {}
	var component := ComponentRegistry.component_of(node)
	if node.has_meta(ComponentRegistry.META_PICK_AS):
		component = StringName(str(node.get_meta(ComponentRegistry.META_PICK_AS)))
	var base := ComponentRegistry.base_id(component)
	var direct := {
		"component_id": component,
		"prop_id": ComponentRegistry.prop_of(node),
		"position": hit["position"],
		"collider": node,
	}
	# The open mini door has its own aiming aids. From above the pit,
	# only the first surface the mechanic can actually see is reachable.
	var player := PlayerController.find(get_tree())
	if player != null and player.inspection is PlayerController.PitInspection:
		return direct
	if node is PhysicsBody3D and base == &"table.rack":
		var wedged := _wedged_behind_rack(viewport.world_3d.direct_space_state, query, node)
		if not wedged.is_empty():
			return wedged
	if node is PhysicsBody3D and (base in [AcceleratorJam.ASSEMBLY, AcceleratorJam.BOX, &"ball_accelerator.flat_belt", &"lane.pit",
			&"ball_return.ball_cushion", &"ball_return.assembly", &"ball_return.transport_band"] \
			or node.name.begins_with("MaintenancePassage")):
		var controller := LaneController.find(get_tree())
		if controller != null:
			for detector: AcceleratorJam in controller.accelerators.values():
				var jam := detector.jam_hit(origin, query.to)
				if not jam.is_empty():
					return jam
	if node is PhysicsBody3D and base in [AcceleratorJam.ASSEMBLY, &"lane.pit", &"ball_return.ball_cushion"]:
		var behind := _ball_behind_return_frame(viewport.world_3d.direct_space_state, query, node, component)
		if not behind.is_empty():
			return behind
	# Only the return's own fixed frame and pit are transparent to a
	# doorway aim. Actual panels, pins, balls and the ladder win the ray.
	if node is PhysicsBody3D and base in [AcceleratorJam.ASSEMBLY, AcceleratorJam.BOX, &"lane.pit",
			&"ball_return.ball_cushion", &"ball_return.assembly", &"ball_return.transport_band"]:
		var lane := LaneController.find(get_tree())
		var service := lane.service_for(ComponentRegistry.instance_lane(component)) if lane != null else null
		if service != null:
			var doorway := service.doorway_hit(origin, dir, length)
			if not doorway.is_empty():
				return doorway
	return direct


## The shovel that clamps a pin covers most of it from behind and leaves only the narrow gaps
## between its fingers. The hand reaches in around them, so the comb right in front of the pin
## does not take the aim. The other shovels and a mounted rear guard still do.
func _is_clamping_shovel(front: Dictionary, solid: Dictionary) -> bool:
	var shovel := front.get("collider") as MeshInstance3D
	if shovel == null or not solid.get("collider") is Pin \
			or (front.position as Vector3).distance_to(solid.position) > FINGER_REACH_M:
		return false
	var part := StringName(str(shovel.get_meta(ComponentRegistry.META_PICK_AS, "")))
	if ComponentRegistry.base_id(part) != ElevatorDrive.SHOVEL:
		return false
	if HandGrab.kind_of(solid) == HandGrab.KIND_STUCK:
		return true
	# Let go halfway it is an ordinary pin again, but it still lies under the shovel.
	var lane := LaneController.find(get_tree())
	var view := lane.machine_view(maxi(1, ComponentRegistry.instance_lane(part))) if lane != null else null
	return view != null and not view.elevator.is_turning() and view.elevator.touches(solid.collider as Pin)


## The rack collides as one hull per machined solid. The hull of a side frame closes the opening
## between its post and its rails. An object wedged in plain sight behind that opening can still
## be grabbed (J2). The drawn steel of the rack covers whatever lies behind it.
func _wedged_behind_rack(space: PhysicsDirectSpaceState3D, query: PhysicsRayQueryParameters3D, rack: PhysicsBody3D) -> Dictionary:
	var passed: Array[RID] = query.exclude
	query.exclude = passed + ([rack.get_rid()] as Array[RID])
	var behind := space.intersect_ray(query)
	query.exclude = passed
	if HandGrab.kind_of(behind) != HandGrab.KIND_STUCK:
		return {}
	var steel := rack.find_children("*", "MeshInstance3D", true, false)
	if steel.is_empty():
		return {}
	for part: MeshInstance3D in steel:
		if part.mesh == null or not part.is_visible_in_tree():
			continue
		var local := part.global_transform.affine_inverse()
		if not part.mesh.generate_triangle_mesh().intersect_segment(local * query.from, local * (behind.position as Vector3)).is_empty():
			return {}
	var object := behind.collider as Node
	return {"component_id": ComponentRegistry.component_of(object), "prop_id": ComponentRegistry.prop_of(object),
		"position": behind.position, "collider": object}


## The return crossbar can hide a drum ball. At an open mini door the
## pit lip and cushion can also hide a ball that stopped at the entrance.
## Keep the exact aim ray so a pin, ladder or intervening door still wins.
func _ball_behind_return_frame(space: PhysicsDirectSpaceState3D, query: PhysicsRayQueryParameters3D,
		frame: PhysicsBody3D, component: StringName) -> Dictionary:
	var lane := LaneController.find(get_tree())
	var number := maxi(1, ComponentRegistry.instance_lane(component))
	var service := lane.service_for(number) if lane != null else null
	if service == null or not service.can_reach_behind_rail(query.from):
		return {}
	var at_pit := ComponentRegistry.base_id(component) != AcceleratorJam.ASSEMBLY
	var side := number - service.first
	if at_pit and (not service.inspection_ready() or not service.door_open(side)):
		return {}
	query.exclude = [frame.get_rid()]
	var behind := space.intersect_ray(query)
	var next := behind.get("collider") as PhysicsBody3D
	if at_pit and next != null and lane.machine_view(number).deck.intake.on_foot(next):
		# The sheet of the flare stands right behind the cushion.
		query.exclude += [next.get_rid()]
		behind = space.intersect_ray(query)
		next = behind.get("collider") as PhysicsBody3D
	if at_pit and next != null \
			and ComponentRegistry.component_of(next) == ComponentRegistry.mounted_id(&"ball_return.ball_cushion", number):
		query.exclude += [next.get_rid()]
		behind = space.intersect_ray(query)
	var ball := behind.get("collider") as BowlingBall
	if ball == null or not service.is_ball_target(ball) or (at_pit and service.door_target(side) != ball):
		return {}
	return {"component_id": &"", "prop_id": &"", "position": behind.position, "collider": ball}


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
		result.reason = controls.toggle_lockout(component_id)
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


func kick_target(hit: Dictionary, hand: HandGrab) -> Dictionary:
	var component: StringName = hit.get("component_id", &"")
	var base := ComponentRegistry.base_id(component)
	if base not in [PairReturn.PIT_BOARD, PinDeck.ELEVATOR] or not is_instance_valid(hit.get("collider")) \
			or not hit.has("position") or hand == null or hand.is_holding():
		return {}
	var player := PlayerController.find(get_tree())
	if player == null or player.role != PlayerController.ROLE_MECHANIC or player.is_climbing() or player.is_prone() or player.inspection != null:
		return {}
	var lane := LaneController.find(get_tree())
	var number := maxi(1, ComponentRegistry.instance_lane(component))
	var rig := lane.machine_view(number) if lane != null else null
	if rig == null or rig.deck == null:
		return {}
	var board := base == PairReturn.PIT_BOARD
	var at: Vector3 = hit.position - rig.deck.spots[1].origin
	if board:
		# Only the back of the mounted pit stop is exposed to a kick.
		# Leave the ball door, the band and the lane-facing side alone.
		var body := hit.collider as RigidBody3D
		if body == null or body.get_parent() != ComponentRegistry.node_of(component) \
				or player.global_position.z >= (hit.position as Vector3).z:
			return {}
	elif not rig.deck.intake.on_foot(hit.collider):
		# The folded feet have a dedicated collider. On the shared elevator
		# mesh limit the kick to the 6 mm upright with 1 mm of ray tolerance.
		var inner := PinDeck.DEFLECTOR_INNER
		var outer := PinDeck.DEFLECTOR_OUTER
		var plan := Vector2(absf(at.x), at.z)
		var plate := Geometry2D.get_closest_point_to_segment(plan, Vector2(inner.x, inner.z), Vector2(outer.x, outer.z))
		if at.y < inner.y - 0.001 or at.y > outer.y + 0.001 or plan.distance_to(plate) > 0.004:
			return {}
	var far := player.global_position.distance_to(hit.position) > KICK_REACH_M
	var stopped := lane.machine(number).safety.stopped_for_service() and rig.driver.paused
	var target := {"number": number, "deck": rig.deck, "board": board, "side": int(signf(at.x)), "stopped": stopped,
			"reason_id": &"ok", "refusal": ""}
	if far:
		target.reason_id = OUT_OF_REACH
		target.refusal = "Step closer to kick the pit board." if board else "Step closer to kick the red plate."
	elif not player.is_on_floor():
		target.reason_id = &"not_grounded"
		target.refusal = "Plant your feet before kicking."
	elif not stopped and lane.enforces_safety():
		target.reason_id = &"not_isolated"
		target.refusal = "Set lane %02d to STOP and wait for the belt to stop." % number
	return target


## This is a physical impulse only. The repair validator and the elevator
## jam monitor still require their own observations.
func _kick(hit: Dictionary, target: Dictionary) -> void:
	var result := InteractionResult.new()
	result.component_id = hit.component_id
	result.interaction = KICK
	result.reason = target.refusal
	result.reason_id = target.reason_id
	if result.reason.is_empty():
		var deck: PinDeck = target.deck
		var count := deck.kick_pit_board(hit.position) if target.board else deck.kick_deflector(target.side)
		if count == PinDeck.KICK_UNAVAILABLE:
			result.reason_id = &"unavailable"
			result.reason = "Pit board unavailable." if target.board else "Kicking requires native pin physics."
		elif count == PinDeck.KICK_RECOVERING:
			result.reason_id = &"kick_cooldown"
			result.reason = "Wait a moment before kicking again."
		else:
			result.allowed = true
			if target.board:
				result.reason = "Kicked the pit board."
			else:
				result.reason = "No pins against this plate." if count == 0 else "Nudged %d %s." % [count, "pin" if count == 1 else "pins"]
			if not target.stopped:
				var part := "pit board" if target.board else "feed plate"
				LaneController.find(get_tree()).note_safety_skip(target.number, "Kicked the %s before STOP." % part)
	_finish(result, KICK)


func _operate_aimed(lockout: bool, mouse: bool) -> bool:
	var hand: HandGrab = HandGrab.find(get_tree())
	if mouse and (hand == null or hand.is_holding()):
		return false
	var hit: Dictionary = pick_from_camera()
	if mouse:
		if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED and DisplayServer.get_name() != "headless":
			return false
		var access := AcceleratorJam.target(hit)
		if access != null and access.action(hit, hand) == AcceleratorJam.Action.PULL_BALL \
				and access.needs_drag(access.pull_target(hit)):
			return _use_accelerator(hit, hand)
		if access != null and access.wedged_pin() != null and access.action(hit, hand) == AcceleratorJam.Action.PULL_PIN:
			return _use_accelerator(hit, hand, DRAG)
		if access == null and _drag_stray(hit, hand):
			return true
		if click_grabs(hit):
			activate_by_player(hit)
			return true
		if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
			return false
	if not lockout and hand != null:
		var target := kick_target(hit, hand)
		if not target.is_empty():
			_kick(hit, target)
			return true
		if (not hand.is_holding() or hand.holding_pin()) and _use_accelerator(hit, hand, &"operate_machine"):
			return true
	var component: StringName = aimed_control(hit, hand)
	if component.is_empty() or (lockout and ComponentRegistry.base_id(component) != OperatorControls.MAIN_POWER):
		return false
	var refusal: String = _reach_text(ComponentRegistry.display_name(component), hit_distance(hit), reach_for(hit))
	if not refusal.is_empty():
		_refuse_reach(component, refusal)
	else:
		var result: InteractionResult = _operate(component, lockout)
		_finish(result, result.interaction)
	return true


## Use the same reach, isolation and door checks as two deliberate E presses.
## A refused grip leaves the real pin in the prop for the player to retrieve.
func try_grip_behind_pin(hand: HandGrab) -> bool:
	if not input_enabled or not _mechanic_input() or (Input.mouse_mode != Input.MOUSE_MODE_CAPTURED and DisplayServer.get_name() != "headless"):
		return false
	var hit := pick_from_camera()
	var access := AcceleratorJam.target(hit)
	if access == null or not access.can_prop_and_pull(hand) or access.action(hit, hand) != AcceleratorJam.Action.PROP:
		return false
	_use_accelerator(hit, hand)
	if not hand.is_holding() and access.door_propped():
		_use_accelerator(hit, hand)
	return true


## Over the ball cushion a left click takes the pin or ball under the dot (Kyle, 2026-12-31).
## Everywhere else the click keeps its other jobs and only the interact key grabs.
func click_grabs(hit: Dictionary) -> bool:
	var player := PlayerController.find(get_tree())
	return player != null and player.inspection is PlayerController.PitInspection \
			and HandGrab.kind_of(hit) in [HandGrab.KIND_PIN, HandGrab.KIND_BALL, HandGrab.KIND_LOOSE, HandGrab.KIND_STUCK]


## A loose pin in a return comes out on the mouse like a recorded jam.
func _drag_stray(hit: Dictionary, hand: HandGrab) -> bool:
	var service := AcceleratorJam.for_stray(hit.get("collider") as Node)
	if service == null:
		return false
	var why := service.stray_refusal(hit.collider)
	if why.is_empty() and hit_distance(hit) > reach_for(hit):
		why = "Move closer to the rear of the accelerator."
	if why.is_empty():
		why = hand.refusal(hit)
	if why.is_empty():
		last_blocked_reason = ""
		why = hand.drag_pin(service, hit.collider)
	if not why.is_empty():
		_refuse_reach(ComponentRegistry.mounted_id(AcceleratorJam.ASSEMBLY, service.first), why)
	return true


func _use_accelerator(hit: Dictionary, hand: HandGrab, action: StringName = &"interact") -> bool:
	var access := AcceleratorJam.target(hit)
	if access == null:
		return false
	var verb := access.action(hit, hand)
	if action == &"operate_machine":
		verb = access.door_action(hit)
	if verb == AcceleratorJam.Action.NONE:
		return false
	var component := ComponentRegistry.mounted_id(AcceleratorJam.ASSEMBLY, access.first)
	if hit_distance(hit) > access.reach(hit):
		_refuse_reach(component, "Move closer to the rear of the accelerator.")
		return true
	var toggle := verb in [AcceleratorJam.Action.OPEN, AcceleratorJam.Action.CLOSE]
	var why := access.toggle_door(hit) if toggle else access.action_refusal(verb, hit)
	if why.is_empty():
		last_blocked_reason = ""
		if not toggle:
			access.select_exit(hit)
		match verb:
			AcceleratorJam.Action.PROP:
				access.prop_door(hand.leave_pin())
			AcceleratorJam.Action.REMOVE_PROP:
				why = access.remove_prop(hand)
			AcceleratorJam.Action.PULL_BALL:
				var ball := access.pull_target(hit)
				why = hand.grab({"collider": ball})
			AcceleratorJam.Action.PULL_PIN when action == DRAG:
				why = hand.drag_pin(access, access.wedged_pin())
			AcceleratorJam.Action.PULL_PIN:
				var handle := access.stuck_pin().get_node("GrabHandle")
				hand.grab({"component_id": component, "collider": handle})
	if not why.is_empty():
		var refusal := InteractionResult.new()
		refusal.component_id = component
		refusal.interaction = &"interact"
		refusal.reason_id = HANDS_ON
		refusal.reason = why
		_finish(refusal, refusal.interaction)
	return true


## The interact key on what the view centres on: a grab (HandGrab) or activate(), unless the hit
## point is out of the walking player's reach (the view camera may be focused far from the player;
## see reach_for). Then nothing changes but the refusal, which the HUD shows like the core's.
func activate_by_player(hit: Dictionary, allow_grab: bool = true) -> void:
	if hit.has("collider") and not is_instance_valid(hit["collider"]):
		hit = {}
	var hand: HandGrab = HandGrab.find(get_tree())
	if hand != null and hand.held is ReturnPlunger:
		var tool := hand.held as ReturnPlunger
		if tool.busy():
			tool.disengage()
			return
		var action := tool.offer(hit)
		if action.is_empty():
			hand.drop()
			return
		last_blocked_reason = tool.use(hit, action)
		if not last_blocked_reason.is_empty():
			interaction_blocked.emit(hit.get("component_id", &""), &"interact", last_blocked_reason)
		return
	if allow_grab and hand != null and not hand.is_holding():
		hit = shark_grab_target(hit)
	var eye: Camera3D = _player_eye()
	var component: StringName = hit.get("component_id", &"")
	var prop: StringName = hit.get("prop_id", &"")
	var grabbable: bool = allow_grab and hand != null and hand.is_grabbable(hit)
	if eye != null and hit.has("position") and (grabbable or not (component.is_empty() and prop.is_empty())):
		var what: String = ComponentRegistry.display_name(component) if not component.is_empty() else HandGrab.item_name(hit)
		var refusal: String = _reach_text(what, eye.global_position.distance_to(hit["position"] as Vector3), reach_for(hit))
		if not refusal.is_empty():
			var stray := AcceleratorJam.for_stray(hit.get("collider") as Node)
			var why := stray.stray_refusal(hit.collider) if stray != null else ""
			_refuse_reach(component, refusal if why.is_empty() else why)
			return
	if _reach_refused:
		last_blocked_reason = ""
		_reach_refused = false
	if allow_grab and hand != null and not hand.is_holding():
		if _use_accelerator(hit, hand):
			return
		var sweep := MachineCodeVisuals.sweep_target(get_tree(), hit)
		if sweep != null:
			sweep.grab_sweep(hit, self, hand)
			return
	if grabbable:
		hand.grab(hit)
		return
	activate(hit)


func _refuse_reach(component: StringName, refusal: String) -> void:
	last_blocked_reason = refusal
	_reach_refused = true
	interaction_blocked.emit(component, &"interact", refusal)


## A kit is reusable across lanes but only fits its own component type.
## A is mounted behind the other cluster switches. Apply the same access
## and reach checks as the Mounted parts menu, including the target itself.
static func spare_target(hand: HandGrab, hit: Dictionary) -> StringName:
	var id: StringName = hit.get("component_id", &"")
	if ComponentRegistry.base_id(id) == hand.spare_id:
		return id
	for fitting: StringName in ActionMenu.fittings_for(id):
		if ComponentRegistry.base_id(fitting) == hand.spare_id:
			return fitting
	return &""


static func at_shelf(hit: Dictionary) -> bool:
	return hit.get("prop_id") == &"parts_shelf" or not HandGrab.SpareShelf.part_of(hit.get("collider") as Node).is_empty()


func _use_spare(hand: HandGrab, hit: Dictionary) -> void:
	var returning := at_shelf(hit)
	var target := spare_target(hand, hit)
	var reason := _reach_text("spare part", hit_distance(hit), HAND_REACH_M)
	if returning or not target.is_empty():
		if not reason.is_empty():
			_refuse_reach(target, reason)
			return
		if returning:
			hand.return_spare()
			last_blocked_reason = ""
			return
		if select(target):
			perform_by_player(&"replace")
			return
	last_blocked_reason = "Aim at %s to install it, or at the parts shelf to return it." % HandGrab.SpareShelf.part_name(hand.spare_id)
	interaction_blocked.emit(target, &"replace", last_blocked_reason)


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


static func _pin_scroll_steps(event: InputEvent) -> float:
	if event is InputEventPanGesture:
		return -event.delta.y
	if event is InputEventMouseButton and event.pressed:
		var steps := absf(event.factor) if event.factor != 0.0 else 1.0
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			return steps
		if event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			return -steps
	return 0.0


func _unhandled_input(event: InputEvent) -> void:
	if not input_enabled or not _mechanic_input() or event.is_echo():
		return
	# A close-up keeps the mouse for orbit and zoom.
	var scroll := _pin_scroll_steps(event)
	var turn: bool = event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_RIGHT
	if scroll != 0.0 or turn or event.is_action_pressed(&"feed_sock"):
		var hand := HandGrab.find(get_tree())
		if hand != null and hand.is_holding() and hand.holding_pin():
			if scroll != 0.0 or turn:
				var rig := CameraRig.find(get_tree())
				if rig != null and rig.is_focusing():
					return
			var player := PlayerController.find(get_tree())
			if player == null or not player.is_climbing():
				if scroll != 0.0:
					hand.scroll_pin(scroll)
				elif turn:
					hand.begin_pin_turn()
				else:
					hand.toggle_sock()
			get_viewport().set_input_as_handled()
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
			if hand.drag_lane() > 0:
				# The grip stays constrained until the ball clears the door.
				get_viewport().set_input_as_handled()
				return
			if hand.held_kind == HandGrab.KIND_SPARE:
				_use_spare(hand, hit)
				get_viewport().set_input_as_handled()
				return
			if hand.holding_pin() and _use_accelerator(hit, hand):
				get_viewport().set_input_as_handled()
				return
			if hand.held is ReturnPlunger or (hand.held_kind == HandGrab.KIND_TOOL and selects_while_holding(hit)):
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


## Only the open return under the dot offers a look inside the accelerator.
## A paused grip on that pair can travel with the mechanic's view.
func inspection_offer(hit: Dictionary) -> AcceleratorJam:
	var access := AcceleratorJam.target(hit)
	if access == null or not access.door_open(access.aimed_side(hit)):
		return null
	var player := PlayerController.find(get_tree())
	if player == null or not player.can_inspect_return(access) or hit_distance(hit) > access.reach(hit):
		return null
	var hand := HandGrab.find(get_tree())
	if hand != null and hand.is_holding() and hand.drag_lane() not in [access.first, access.first + 1]:
		return null
	return access


## The same exposed cushion and red plates offer a look over the board.
## A blocked kick on a running lane can still be inspected.
func pit_inspection_offer(hit: Dictionary) -> int:
	var target := kick_target(hit, HandGrab.find(get_tree()))
	if target.is_empty():
		return 0
	var number: int = target.number
	var board := ComponentRegistry.node_of(ComponentRegistry.mounted_id(PairReturn.PIT_BOARD, number))
	var player := PlayerController.find(get_tree())
	return number if board != null and player.can_inspect_pit(board, hit.position) else 0


## Use the mechanic's own eye so the grip and camera stay aligned.
## Other selections keep the orbiting close-up.
func toggle_close_up() -> bool:
	var player := PlayerController.find(get_tree())
	if player != null and player.inspection != null:
		player.leave_inspection()
		return true
	var hit := pick_from_camera()
	var service := inspection_offer(hit)
	if service != null:
		# Looking through the other opening must not redirect a paused pull.
		var hand := HandGrab.find(get_tree())
		if hand == null or hand.drag_lane() == 0:
			service.select_exit(hit)
		player.inspect_return(service)
		return true
	var pit := pit_inspection_offer(hit)
	if pit != 0:
		player.inspect_pit(ComponentRegistry.node_of(ComponentRegistry.mounted_id(PairReturn.PIT_BOARD, pit)), pit)
		return true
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
