class_name ComponentStateView
extends Node
## Shows what the mechanic's allowed physical interactions did to a part (SPEC section 12:
## remove/reinstall, attach/detach, connect/disconnect, replace). Group "component_state_view".
##
## Driven only by the core's events. component_state_changed (connection_status) is tracked per
## part: when it returns to "connected" a part shown off its place goes back. An
## interaction_result with allowed = true is the core's statement that
## RepairValidator accepted the action and applied its effect (the generic effects in
## repair_validator.gd: remove, detach and disconnect all set connection_status "disconnected";
## reinstall, attach and connect set "connected"; replace restores the part). Those three cannot be
## told apart from component_state_changed alone, so the allowed interaction says which visual to
## show. A connection_status change without an allowed player interaction (a fault) shows nothing:
## it would reveal the hidden cause.
##
## Parts carried in the hands move their actual meshes and colliders together. For other
## parts the real meshes are made invisible in place (GeometryInstance3D
## transparency; its colliders and the motion driver are untouched) and a copy (GhostCopy) is drawn
## where the part now is:
## - removed: on the workbench (environment prop "workbench"), one slot per removed part;
## - detached: pulled 10 cm away from its parent assembly;
## - disconnected: pulled 4 cm away (the connector is apart);
## - replaced: back in place (a new part); reinstall, attach and connect put the part back.
## Placements are gameplay_assumption.

signal component_view_changed(component_id: StringName, state: StringName)

const GROUP: StringName = &"component_state_view"
const STATE_IN_PLACE: StringName = &""
const STATE_REMOVED: StringName = &"removed"
const STATE_DETACHED: StringName = &"detached"
const STATE_DISCONNECTED: StringName = &"disconnected"
const STATE_REPLACED: StringName = &"replaced"
## Interaction -> the state it leaves the part in.
const STATE_OF_INTERACTION: Dictionary = {
	"remove": STATE_REMOVED,
	"detach": STATE_DETACHED,
	"disconnect": STATE_DISCONNECTED,
	"replace": STATE_REPLACED,
	"reinstall": STATE_IN_PLACE,
	"attach": STATE_IN_PLACE,
	"connect": STATE_IN_PLACE,
}
const DETACH_OFFSET_M: float = 0.10
const DISCONNECT_OFFSET_M: float = 0.04
const BENCH_SLOT_M: float = 0.3
const BENCH_MARGIN_M: float = 0.15

## component id -> state (only parts not in their normal place, plus replaced ones).
var states: Dictionary = {}
## component id -> last connection_status the core reported (component_state_changed).
var connection: Dictionary = {}

var _holder: Node3D = null
## component id -> GhostCopy
var _copies: Dictionary = {}
## component id -> [{"mesh": MeshInstance3D, "transparency": float}]
var _hidden: Dictionary = {}
## Bench slot index -> component id.
var _bench: Array[String] = []


func _enter_tree() -> void:
	add_to_group(GROUP)


func _ready() -> void:
	_holder = Node3D.new()
	_holder.name = "ComponentStateCopies"
	add_child(_holder)
	EventBus.interaction_result.connect(_on_interaction_result)
	EventBus.component_state_changed.connect(_on_component_state_changed)
	EventBus.lane_reset.connect(restore_all)


func _exit_tree() -> void:
	restore_all()


static func find(tree: SceneTree) -> ComponentStateView:
	return tree.get_first_node_in_group(GROUP) as ComponentStateView


func state_of(component_id: StringName) -> StringName:
	return states.get(String(component_id), STATE_IN_PLACE)


## The copy drawn where the part now is (null when the part is in place).
func copy_of(component_id: StringName) -> Node3D:
	var copy: GhostCopy = _copies.get(String(component_id))
	return copy.root if copy != null else null


## Every part back in place (a new lane).
func restore_all() -> void:
	for id: Variant in states.keys():
		_put_back(str(id))
	states.clear()
	connection.clear()
	_bench.clear()


func _on_interaction_result(component_id: StringName, interaction: StringName, allowed: bool, _reason: String) -> void:
	if not allowed or not STATE_OF_INTERACTION.has(String(interaction)):
		return
	show_state(component_id, STATE_OF_INTERACTION[String(interaction)])


## The core changed a part's connection: back in place when it is connected again (whatever
## interaction did it). A disconnection alone shows nothing: only an allowed player interaction
## says how the part came apart (a fault's disconnection must not reveal the hidden cause).
func _on_component_state_changed(id: StringName, field: StringName, value: Variant) -> void:
	if field != ComponentStore.FIELD_CONNECTION:
		return
	connection[String(id)] = str(value)
	var state: StringName = state_of(id)
	if str(value) == "connected" and (state == STATE_REMOVED or state == STATE_DETACHED or state == STATE_DISCONNECTED):
		show_state(id, STATE_IN_PLACE)


## Shows a part in a state (called for allowed core results; public for the HUD's replay).
func show_state(component_id: StringName, state: StringName) -> void:
	var id: String = String(component_id)
	var node: Node3D = ComponentRegistry.node_of(component_id)
	if node == null:
		return
	_put_back(id)
	# Keep reporting state for carried parts. Hiding the real part here would
	# leave an invisible pickup on the floor and a useless copy on the bench.
	if HandGrab.carriable_of(node) == null:
		match state:
			STATE_REMOVED:
				_show_copy(id, node, node.global_position)
				_put_on_bench(id)
			STATE_DETACHED:
				_show_copy(id, node, node.global_position + _away_from_parent(component_id, node) * DETACH_OFFSET_M)
			STATE_DISCONNECTED:
				_show_copy(id, node, node.global_position + _away_from_parent(component_id, node) * DISCONNECT_OFFSET_M)
	if state == STATE_IN_PLACE:
		states.erase(id)
	else:
		states[id] = state
	component_view_changed.emit(component_id, state)


func _show_copy(id: String, node: Node3D, place: Vector3) -> void:
	var copy: GhostCopy = GhostCopy.build(node)
	_holder.add_child(copy.root)
	copy.root.global_transform = Transform3D(node.global_basis, place)
	_copies[id] = copy
	var saved: Array = []
	var meshes: Array[Node] = node.find_children("*", "MeshInstance3D", true, false)
	if node is MeshInstance3D:
		meshes.append(node)
	for child: Node in meshes:
		var mesh: MeshInstance3D = child as MeshInstance3D
		saved.append({"mesh": mesh, "transparency": mesh.transparency})
		mesh.transparency = 1.0
	_hidden[id] = saved


func _put_back(id: String) -> void:
	var copy: GhostCopy = _copies.get(id)
	if copy != null:
		copy.free_copy()
	_copies.erase(id)
	for saved: Variant in _hidden.get(id, []):
		var entry: Dictionary = saved
		if is_instance_valid(entry["mesh"]):
			(entry["mesh"] as MeshInstance3D).transparency = float(entry["transparency"])
	_hidden.erase(id)
	var slot: int = _bench.find(id)
	if slot >= 0:
		_bench[slot] = ""


## Moves a part's copy onto a free slot of the workbench top, left to right.
func _put_on_bench(id: String) -> void:
	var slot: int = _bench.find("")
	if slot < 0:
		slot = _bench.size()
		_bench.append(id)
	else:
		_bench[slot] = id
	var copy: GhostCopy = _copies[id]
	var bench: AABB = ServiceAisle.prop_aabb(&"workbench")
	if bench.size == Vector3.ZERO:
		return
	var part: AABB = copy.world_aabb()
	var x: float = minf(bench.position.x + BENCH_MARGIN_M + BENCH_SLOT_M * float(slot), bench.end.x - BENCH_MARGIN_M)
	var spot: Vector3 = Vector3(x, bench.end.y + 0.005, bench.get_center().z)
	var bottom_center: Vector3 = Vector3(part.get_center().x, part.position.y, part.get_center().z)
	copy.root.global_position += spot - bottom_center


func _away_from_parent(component_id: StringName, node: Node3D) -> Vector3:
	var parent: Variant = ComponentRegistry.entry(component_id).get("parent_id")
	var center: Vector3 = node.global_position
	if parent is String and ComponentRegistry.has_component(StringName(str(parent))):
		center = ComponentRegistry.world_aabb(StringName(str(parent))).get_center()
	var direction: Vector3 = ComponentRegistry.world_aabb(component_id).get_center() - center
	if direction.length() < 0.01:
		return Vector3.UP
	return direction.normalized()
