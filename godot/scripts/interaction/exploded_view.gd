class_name ExplodedView
extends Node
## Exploded view of an assembly (SPEC section 12). Group "exploded_view".
##
## The member components of the selected assembly (registry parent_id hierarchy, data/components)
## are shown pushed outward from the assembly's centre. It is visual only: the real parts stay
## where they are (their colliders, the motion driver's poses and the sensor readings that follow
## those poses never change). Each real member is faded in place and a visual copy (GhostCopy, no
## collider, no metadata) is drawn at the offset place. collapse() frees the copies and restores
## the fading exactly. The copies can be picked (pick), so a member can be selected from the
## exploded view.
##
## Expert requires a stopped machine. Lower levels allow an exploded snapshot in motion.
## If the machine starts moving while the view is open, the view closes.
##
## A selected component with fewer than two registered members explodes its nearest ancestor
## that has them (gameplay_assumption: the exploded view is of an assembly).

signal exploded_changed(assembly_id: StringName, active: bool)
signal exploded_refused(component_id: StringName, reason: String)

const GROUP: StringName = &"exploded_view"
## Machine state kinds during which the machine moves.
const MOVING_KINDS: PackedStringArray = ["operating", "diagnostic", "clearing"]
## How far the members move out, as a share of the assembly's bounding radius (gameplay_assumption).
const SPREAD: float = 0.6
const MIN_OFFSET_M: float = 0.12
const MAX_OFFSET_M: float = 0.9
## Transparency of a faded real member (GeometryInstance3D.transparency).
const FADE: float = 0.8

var assembly_id: StringName = &""
var member_ids: PackedStringArray = PackedStringArray()

var _holder: Node3D = null
## member id -> GhostCopy
var _copies: Dictionary = {}
## member id -> offset (world)
var _offsets: Dictionary = {}
## MeshInstance3D instance id -> {"mesh": MeshInstance3D, "transparency": float}
var _faded: Dictionary = {}
## machine state id -> kind
var _state_kind: Dictionary = {}


func _enter_tree() -> void:
	add_to_group(GROUP)


func _ready() -> void:
	_holder = Node3D.new()
	_holder.name = "ExplodedParts"
	add_child(_holder)
	for state: Variant in Config.core_data().machine.get("states", []):
		var entry: Dictionary = state
		_state_kind[str(entry["state_id"])] = str(entry.get("kind", ""))
	EventBus.machine_state_changed.connect(_on_machine_state_changed.bind(1))
	var lane := LaneController.find(get_tree())
	if lane != null:
		lane.machine_phase_changed.connect(_on_machine_phase_changed)
	EventBus.lane_reset.connect(collapse)


func _exit_tree() -> void:
	collapse()


static func find(tree: SceneTree) -> ExplodedView:
	return tree.get_first_node_in_group(GROUP) as ExplodedView


func is_active() -> bool:
	return not assembly_id.is_empty()


## Opens the exploded view of `component_id`'s assembly. Returns "" when shown, else the reason.
func explode(component_id: StringName) -> String:
	var lane: LaneController = LaneController.find(get_tree())
	var number := maxi(1, ComponentRegistry.instance_lane(component_id))
	if lane != null and lane.is_node_ready() and lane.enforces_safety() and machine_moves(lane.machine_state(number)):
		return _refuse(component_id, "the machine is running (%s): stop the pinsetter before opening the exploded view" % lane.machine_state(number))
	var target: StringName = assembly_for(component_id)
	if target.is_empty():
		return _refuse(component_id, "'%s' has no member components to show exploded" % component_id)
	collapse()
	assembly_id = target
	member_ids = registered_children(target)
	var assembly_box: AABB = ComponentRegistry.world_aabb(target)
	var center: Vector3 = assembly_box.get_center()
	var distance: float = clampf(assembly_box.size.length() * 0.5 * SPREAD, MIN_OFFSET_M, MAX_OFFSET_M)
	var index: int = 0
	for member: String in member_ids:
		var node: Node3D = ComponentRegistry.node_of(StringName(member))
		var member_box: AABB = ComponentRegistry.world_aabb(StringName(member))
		var direction: Vector3 = member_box.get_center() - center
		if direction.length() < 0.02:
			var angle: float = float(index) * 2.39996
			direction = Vector3(cos(angle), 0.35, sin(angle))
		var offset: Vector3 = direction.normalized() * distance
		var copy: GhostCopy = GhostCopy.build(node)
		_holder.add_child(copy.root)
		copy.root.global_transform = Transform3D(node.global_basis, node.global_position + offset)
		_copies[member] = copy
		_offsets[member] = offset
		_fade(node)
		index += 1
	exploded_changed.emit(assembly_id, true)
	if lane != null and not lane.is_isolated(number) and machine_moves(lane.machine_state(number)):
		lane.note_safety_skip(number, "Opened the exploded view before STOP.")
	return ""


## Closes the view: copies freed, real parts shown as before.
func collapse() -> void:
	for member: Variant in _copies:
		(_copies[member] as GhostCopy).free_copy()
	_copies.clear()
	_offsets.clear()
	for key: Variant in _faded:
		var saved: Dictionary = _faded[key]
		if is_instance_valid(saved["mesh"]):
			(saved["mesh"] as MeshInstance3D).transparency = float(saved["transparency"])
	_faded.clear()
	if assembly_id.is_empty():
		return
	var closed: StringName = assembly_id
	assembly_id = &""
	member_ids = PackedStringArray()
	exploded_changed.emit(closed, false)


## The visual copy of a member (null when the view does not show it).
func copy_of(member_id: StringName) -> Node3D:
	var copy: GhostCopy = _copies.get(String(member_id))
	return copy.root if copy != null else null


## The world offset a member's copy is drawn at.
func offset_of(member_id: StringName) -> Vector3:
	return _offsets.get(String(member_id), Vector3.ZERO)


## The member copy a ray hits first: {"component_id", "prop_id", "position", "collider"} or {}.
func pick(origin: Vector3, direction: Vector3, length: float) -> Dictionary:
	var best: Dictionary = {}
	var best_distance: float = INF
	var end: Vector3 = origin + direction.normalized() * length
	for member: Variant in _copies:
		var box: AABB = (_copies[member] as GhostCopy).world_aabb()
		var hit: Variant = box.intersects_segment(origin, end)
		if hit == null:
			continue
		var point: Vector3 = hit
		var distance: float = origin.distance_to(point)
		if distance < best_distance:
			best_distance = distance
			best = {"component_id": StringName(str(member)), "prop_id": &"", "position": point, "collider": null}
	return best


## The assembly the exploded view shows for `component_id` ("" when none qualifies).
func assembly_for(component_id: StringName) -> StringName:
	var current: String = String(component_id)
	while not current.is_empty():
		if registered_children(StringName(current)).size() >= 2:
			return StringName(current)
		var parent: Variant = ComponentRegistry.entry(StringName(current)).get("parent_id")
		if not parent is String or parent.is_empty():
			return &""
		current = String(ComponentRegistry.mounted_id(parent, ComponentRegistry.instance_lane(current)))
	return &""


## Registry children (data parent_id) that have a node in the scene, sorted.
static func registered_children(id: StringName) -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	var components: Dictionary = Config.core_data().components
	var number := ComponentRegistry.instance_lane(id)
	var base := String(ComponentRegistry.base_id(id))
	for child: Variant in components:
		var entry: Dictionary = components[child]
		if str(entry.get("parent_id", "")) != base:
			continue
		var member := StringName(str(child)) if number <= 1 else ComponentRegistry.instance_id(child, number)
		if ComponentRegistry.node_of(member) != null:
			result.append(String(member))
	result.sort()
	return result


func machine_moves(state: StringName) -> bool:
	return MOVING_KINDS.has(str(_state_kind.get(String(state), "")))


func _fade(node: Node3D) -> void:
	var meshes: Array[Node] = node.find_children("*", "MeshInstance3D", true, false)
	if node is MeshInstance3D:
		meshes.append(node)
	for child: Node in meshes:
		var mesh: MeshInstance3D = child as MeshInstance3D
		var key: int = mesh.get_instance_id()
		if _faded.has(key):
			continue
		_faded[key] = {"mesh": mesh, "transparency": mesh.transparency}
		mesh.transparency = maxf(mesh.transparency, FADE)


func _refuse(component_id: StringName, reason: String) -> String:
	exploded_refused.emit(component_id, reason)
	return reason


func _on_machine_phase_changed(number: int, from_state: StringName, to_state: StringName) -> void:
	_on_machine_state_changed(from_state, to_state, number)


func _on_machine_state_changed(_from_state: StringName, to_state: StringName, number: int) -> void:
	if is_active() and number == maxi(1, ComponentRegistry.instance_lane(assembly_id)) and machine_moves(to_state):
		collapse()
