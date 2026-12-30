class_name HighlightService
extends Node
## The one highlight service (SPEC section 15, Track 3 deliverable 5). Group "highlight_service".
##
## Roles and the SPEC section 15 colours they show:
##   &"confirmed"   red     confirmed faulty (only the diagnostic engine's confirmed cause)
##   &"suspected"   yellow  suspected
##   &"repair_step" blue    current repair step
##   &"verified"    green   inspected and verified
##   &"selected"    neutral the neutral outline of the selection
##   &""            none    no highlight
##
## Look: a thin outline plus a faint tint (godot/shaders/highlight_outline.gdshader with
## highlight_tint.gdshader as next_pass) set as material_overlay on ComponentRegistry.meshes_of(id).
## The overlay a mesh had before its first highlight is kept and restored exactly (the same
## Material instance, or null) when its last highlight goes.
##
## Several sources may highlight one component (the assistant, the repair HUD, the selection, the
## service's own &"diagnosis" source). The shown role is the highest priority among them:
##   confirmed > selected > repair_step > verified > suspected
## Red always wins so a confirmed fault is never hidden; the selection comes next so the player
## always sees what is selected; then the repair step the player works on, then what is verified,
## then suspects (gameplay_assumption: SPEC section 15 gives the colours, not their precedence).
##
## Red is refused unless every id (or every member of a group id) is in
## LaneController.confirmed_component_ids(). The service shows the confirmed cause itself (source
## &"diagnosis") while a case is open and turns it green when the test cycle verifies the repair.
## It reads only LaneController's public getters: never the hidden fault.
##
## Every other source's highlights (the assistant's suspects and repair step) belong to the case
## they were drawn for: when the case closes (the repair verified) or another case opens, they are
## cleared (clear(&""): the diagnosis and the selection stay), so the repaired cause shows green
## and the ruled-out suspects lose their yellow (SPEC sections 15 and 16). gameplay_assumption:
## every non-engine source is cleared then, not only the assistant's (the selection is kept).

## Emitted when apply() refuses a request (also returned as the refusal string).
signal highlight_refused(ids: PackedStringArray, role: StringName, reason: String)

const GROUP: StringName = &"highlight_service"
const ROLE_CONFIRMED: StringName = &"confirmed"
const ROLE_SUSPECTED: StringName = &"suspected"
const ROLE_REPAIR_STEP: StringName = &"repair_step"
const ROLE_VERIFIED: StringName = &"verified"
const ROLE_SELECTED: StringName = &"selected"
const ROLE_NONE: StringName = &""
## The service's own source: the diagnostic engine's confirmed cause and its verification.
const SOURCE_DIAGNOSIS: StringName = &"diagnosis"
## The interaction system's selection (the neutral outline follows the selection, not clear()).
const SOURCE_SELECTION: StringName = &"selection"
const SOURCE_LOCATOR := &"locator"
const FaultLocator := preload("res://scripts/highlighting/fault_locator.gd")
## Higher wins when several sources highlight one component.
const PRIORITY: Dictionary = {
	ROLE_CONFIRMED: 5,
	ROLE_SELECTED: 4,
	ROLE_REPAIR_STEP: 3,
	ROLE_VERIFIED: 2,
	ROLE_SUSPECTED: 1,
}
## SPEC section 15 colours (the exact shades are gameplay_assumption). Alpha is the outline's.
const COLORS: Dictionary = {
	ROLE_CONFIRMED: Color(0.95, 0.16, 0.12, 0.95),
	ROLE_SUSPECTED: Color(1.0, 0.82, 0.10, 0.9),
	ROLE_REPAIR_STEP: Color(0.22, 0.52, 1.0, 0.9),
	ROLE_VERIFIED: Color(0.22, 0.85, 0.36, 0.9),
	ROLE_SELECTED: Color(0.92, 0.92, 0.90, 0.75),
}
const OUTLINE_SHADER: String = "res://shaders/highlight_outline.gdshader"
const TINT_SHADER: String = "res://shaders/highlight_tint.gdshader"
const OUTLINE_WIDTH_M: float = 0.004

## source -> {component id (String) -> role (StringName)}
var _sources: Dictionary = {}
## component id (String) -> role currently shown
var _shown: Dictionary = {}
## MeshInstance3D instance id -> {"mesh": MeshInstance3D, "overlay": Material or null}
var _saved_overlays: Dictionary = {}
## Live pins, balls and detached parts have no stable registry mesh id.
var _body_meshes: Dictionary = {}
## role -> ShaderMaterial (shared by every mesh of that role)
var _materials: Dictionary = {}
## The case refresh_diagnosis last saw: open or not, and its code.
var _case_was_open: bool = false
var _case_code: String = ""


func _enter_tree() -> void:
	add_to_group(GROUP)


func _ready() -> void:
	EventBus.interaction_result.connect(_on_interaction_result)
	EventBus.verification_changed.connect(_on_verification_changed)
	EventBus.fault_raised.connect(_on_fault_raised)
	EventBus.machine_state_changed.connect(_on_machine_state_changed)
	EventBus.lane_reset.connect(_on_lane_reset)
	EventBus.observation_made.connect(refresh_diagnosis.unbind(3))
	var controller := LaneController.find(get_tree())
	if controller != null:
		controller.machine_phase_changed.connect(refresh_diagnosis.unbind(3))
		controller.machine_fault_raised.connect(refresh_diagnosis.unbind(2))
		controller.machine_verification_changed.connect(refresh_diagnosis.unbind(3))
	refresh_diagnosis.call_deferred()


func _exit_tree() -> void:
	_restore_all()


## The service of the running scene, or null (headless tests may have none).
static func find(tree: SceneTree) -> HighlightService:
	return tree.get_first_node_in_group(GROUP) as HighlightService


static func roles() -> Array[StringName]:
	return [ROLE_CONFIRMED, ROLE_SUSPECTED, ROLE_REPAIR_STEP, ROLE_VERIFIED, ROLE_SELECTED]


## Highlights `ids` with `role` for `source` (added to what that source already shows; a role of
## &"" removes these ids from the source). Group and alias ids resolve to their members.
## Returns "" when applied, otherwise the refusal reason (nothing changes then).
func apply(ids: PackedStringArray, role: StringName, source: StringName) -> String:
	if source.is_empty():
		return _refuse(ids, role, "a highlight needs a source")
	if role != ROLE_NONE and not PRIORITY.has(role):
		return _refuse(ids, role, "unknown highlight role '%s'" % role)
	if source == SOURCE_DIAGNOSIS:
		return _refuse(ids, role, "the '%s' source belongs to the diagnostic engine" % SOURCE_DIAGNOSIS)
	var leaves: PackedStringArray = PackedStringArray()
	for id: String in ids:
		var resolved: PackedStringArray = _leaves_of(StringName(id))
		if resolved.is_empty():
			return _refuse(ids, role, "unknown component '%s'" % id)
		leaves.append_array(resolved)
	if role == ROLE_CONFIRMED:
		var confirmed: PackedStringArray = _confirmed_ids()
		for id: String in ids:
			if not _is_confirmed(StringName(id), confirmed):
				return _refuse(ids, role, "'%s' is not the diagnostic engine's confirmed cause: red is shown only for a confirmed fault (SPEC section 15)" % id)
	var entries: Dictionary = _sources.get(source, {})
	for leaf: String in leaves:
		if role == ROLE_NONE:
			entries.erase(leaf)
		else:
			entries[leaf] = role
	_sources[source] = entries
	_update(leaves)
	return ""


## Removes the highlights of one source; &"" removes every source's highlights except the
## diagnostic engine's (a confirmed fault stays red until its case closes) and the selection's
## (the neutral outline stays while the part is selected).
func clear(source: StringName = &"") -> void:
	var touched: PackedStringArray = PackedStringArray()
	for key: Variant in _sources.keys():
		var name: StringName = key
		if (source.is_empty() and name != SOURCE_DIAGNOSIS and name != SOURCE_SELECTION) or name == source:
			var entries: Dictionary = _sources[name]
			for id: Variant in entries:
				touched.append(str(id))
			_sources.erase(name)
	_update(touched)


## The role shown on a component (&"" when none). A group id answers for its first member.
func role_of(id: StringName) -> StringName:
	var leaves: PackedStringArray = _leaves_of(id)
	var key: String = leaves[0] if not leaves.is_empty() else String(id)
	return _shown.get(key, ROLE_NONE)


## Every highlighted component and its shown role: {id: role}.
func shown() -> Dictionary:
	return _shown.duplicate()


## The ids a source highlights with a role (for HUDs and tests).
func ids_of(source: StringName, role: StringName) -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	var entries: Dictionary = _sources.get(source, {})
	for id: Variant in entries:
		if entries[id] == role:
			result.append(str(id))
	result.sort()
	return result


## The mechanic's locator never selects, inspects or confirms a part. Keep
## only one pointer to a physical object even if both lanes report it.
func locate_faults(lane: LaneController) -> Array[Dictionary]:
	var targets: Array[Dictionary] = []
	var components := {}
	var bodies := {}
	var seen := {}
	for number: int in range(1, 5):
		if not lane.is_case_open(number):
			continue
		for item: Dictionary in FaultLocator.targets(lane, number):
			if not item.confirmed and Config.assistance_level == AssistanceFilter.LEVEL_EXPERT:
				continue
			var node := item.node as Node3D
			if seen.has(node):
				var other: Dictionary = seen[node]
				if other.number != number:
					other.pair = number
				other.confirmed = other.confirmed or item.confirmed
				continue
			seen[node] = item
			item.number = number
			item.code = lane.case_code(number)
			targets.append(item)
	for item: Dictionary in targets:
		var node := item.node as Node3D
		if item.body:
			var meshes := node.find_children("*", "MeshInstance3D", true, false)
			if node is MeshInstance3D:
				meshes.append(node)
			for mesh: MeshInstance3D in meshes:
				bodies[mesh] = ROLE_CONFIRMED if item.confirmed else ROLE_SUSPECTED
			item.anchor = node.get_aabb().get_center() if node is MeshInstance3D else StuckObject.center_of(node)
		else:
			item.anchor = node.to_local(ComponentRegistry.world_aabb(item.id).get_center())
			# Confirmed components already belong to SOURCE_DIAGNOSIS.
			if not item.confirmed:
				for leaf: String in _leaves_of(item.id):
					components[leaf] = ROLE_SUSPECTED
	_set_locator(components, bodies)
	return targets


func clear_locator() -> void:
	_set_locator({}, {})


func _set_locator(components: Dictionary, bodies: Dictionary) -> void:
	var previous: Dictionary = _sources.get(SOURCE_LOCATOR, {})
	if components != previous:
		_sources[SOURCE_LOCATOR] = components
		_update(PackedStringArray(previous.keys() + components.keys()))
	var before := _body_meshes
	_body_meshes = bodies
	for mesh: Variant in before.keys() + bodies.keys():
		if not is_instance_valid(mesh) or before.get(mesh) == bodies.get(mesh):
			continue
		# A shovel or board can also have a selection or a repair role.
		# An obstruction may carry a component id for grabbing without
		# actually being one of the registered meshes of that component.
		var id := ComponentRegistry.component_of(mesh)
		var role := role_of(id) if not id.is_empty() and ComponentRegistry.meshes_of(id).has(mesh) else ROLE_NONE
		_paint_mesh(mesh, role)
	for key: Variant in _saved_overlays.keys():
		if not is_instance_valid(_saved_overlays[key].mesh):
			_saved_overlays.erase(key)


## Re-reads the diagnostic engine's visible result: red on the confirmed cause while its case is
## open, green on it once the test cycle verified the repair, nothing otherwise.
func refresh_diagnosis() -> void:
	var lane: LaneController = LaneController.find(get_tree()) if is_inside_tree() else null
	var wanted: Dictionary = {}
	if lane != null and lane.is_node_ready():
		# The assistant's transient highlights belong to the playable case.
		# Preserve them when only another machine starts or closes a case.
		var primary_open := lane.is_case_open()
		var code := lane.case_code()
		if _case_was_open != primary_open or (primary_open and code != _case_code):
			clear()
		_case_was_open = primary_open
		_case_code = code
		for number: int in range(1, 5):
			var active := lane.is_case_open(number)
			var verified := lane.verification_status(number) == &"passed"
			if not active and not verified:
				continue
			for id: String in lane.confirmed_component_ids(number):
				for leaf: String in _leaves_of(ComponentRegistry.mounted_id(id, number)):
					if active:
						wanted[leaf] = ROLE_CONFIRMED
					elif not wanted.has(leaf):
						wanted[leaf] = ROLE_VERIFIED
	var before: Dictionary = _sources.get(SOURCE_DIAGNOSIS, {})
	var touched: PackedStringArray = PackedStringArray()
	for id: Variant in before:
		touched.append(str(id))
	for id: Variant in wanted:
		touched.append(str(id))
	_sources[SOURCE_DIAGNOSIS] = wanted
	_update(touched)


## The overlay material the service uses for a role (tests and HUD legends).
func material_for(role: StringName) -> ShaderMaterial:
	if not _materials.has(role):
		var outline: ShaderMaterial = ShaderMaterial.new()
		outline.shader = load(OUTLINE_SHADER) as Shader
		var color: Color = COLORS[role]
		outline.set_shader_parameter(&"outline_color", color)
		outline.set_shader_parameter(&"outline_width", OUTLINE_WIDTH_M)
		var tint: ShaderMaterial = ShaderMaterial.new()
		tint.shader = load(TINT_SHADER) as Shader
		tint.set_shader_parameter(&"tint_color", Color(color.r, color.g, color.b, 1.0))
		outline.next_pass = tint
		outline.render_priority = 1
		tint.render_priority = 1
		_materials[role] = outline
	return _materials[role]


# --- Internals ----------------------------------------------------------------------------------

func _refuse(ids: PackedStringArray, role: StringName, reason: String) -> String:
	highlight_refused.emit(ids, role, reason)
	return reason


## Leaf component ids of `id`: its group/alias members, or itself. [] for an id that is neither
## registered in the scene nor in the component registry data.
func _leaves_of(id: StringName) -> PackedStringArray:
	var members: PackedStringArray = ComponentRegistry.members_of(id)
	if not members.is_empty():
		return members
	if ComponentRegistry.has_component(id) or not ComponentRegistry.entry(id).is_empty():
		return PackedStringArray([String(id)])
	return PackedStringArray()


func _is_confirmed(id: StringName, confirmed: PackedStringArray) -> bool:
	if confirmed.has(String(id)):
		return true
	var members: PackedStringArray = ComponentRegistry.members_of(id)
	if members.is_empty():
		return false
	for member: String in members:
		if not confirmed.has(member):
			return false
	return true


func _confirmed_ids() -> PackedStringArray:
	var lane: LaneController = LaneController.find(get_tree()) if is_inside_tree() else null
	var result := PackedStringArray()
	if lane != null and lane.is_node_ready():
		for number: int in range(1, 5):
			if lane.is_case_open(number):
				for id: String in lane.confirmed_component_ids(number):
					result.append(String(ComponentRegistry.mounted_id(id, number)))
	return result


func _role_for(id: String) -> StringName:
	var best: StringName = ROLE_NONE
	var best_priority: int = 0
	for source: Variant in _sources:
		var entries: Dictionary = _sources[source]
		var role: StringName = entries.get(id, ROLE_NONE)
		var priority: int = int(PRIORITY.get(role, 0))
		if priority > best_priority:
			best = role
			best_priority = priority
	return best


func _update(ids: PackedStringArray) -> void:
	var done: Dictionary = {}
	for id: String in ids:
		if done.has(id):
			continue
		done[id] = true
		var role: StringName = _role_for(id)
		var old: StringName = _shown.get(id, ROLE_NONE)
		if role == old:
			continue
		if role == ROLE_NONE:
			_shown.erase(id)
		else:
			_shown[id] = role
		_paint(StringName(id), role)
		EventBus.highlight_changed.emit(StringName(id), role)


func _paint(id: StringName, role: StringName) -> void:
	for mesh: MeshInstance3D in ComponentRegistry.meshes_of(id):
		_paint_mesh(mesh, role)


func _paint_mesh(mesh: MeshInstance3D, role: StringName) -> void:
	var key := mesh.get_instance_id()
	var body_role: StringName = _body_meshes.get(mesh, ROLE_NONE)
	if PRIORITY.get(body_role, 0) > PRIORITY.get(role, 0):
		role = body_role
	if role == ROLE_NONE:
		if _saved_overlays.has(key):
			mesh.material_overlay = _saved_overlays[key].overlay as Material
			_saved_overlays.erase(key)
		return
	if not _saved_overlays.has(key):
		_saved_overlays[key] = {"mesh": mesh, "overlay": mesh.material_overlay}
	mesh.material_overlay = material_for(role)


func _restore_all() -> void:
	for key: Variant in _saved_overlays:
		var saved: Dictionary = _saved_overlays[key]
		var mesh: Variant = saved["mesh"]
		if is_instance_valid(mesh):
			(mesh as MeshInstance3D).material_overlay = saved["overlay"] as Material
	_saved_overlays.clear()
	_body_meshes.clear()
	_shown.clear()
	_sources.clear()


func _on_interaction_result(_component_id: StringName, _interaction: StringName, _allowed: bool, _reason: String) -> void:
	refresh_diagnosis()


func _on_verification_changed(_code: String, _status: StringName) -> void:
	refresh_diagnosis()


func _on_fault_raised(_code: String) -> void:
	refresh_diagnosis()


func _on_machine_state_changed(_from_state: StringName, _to_state: StringName) -> void:
	refresh_diagnosis()


## A new lane: the old meshes may be gone. Restore what still exists, forget every highlight
## (they named the old simulation's case) and show the new lane's diagnosis.
func _on_lane_reset() -> void:
	clear_locator()
	var touched: PackedStringArray = PackedStringArray()
	for id: Variant in _shown:
		touched.append(str(id))
	_sources.clear()
	_case_was_open = false
	_case_code = ""
	_update(touched)
	for key: Variant in _saved_overlays.keys():
		var saved: Dictionary = _saved_overlays[key]
		if not is_instance_valid(saved["mesh"]):
			_saved_overlays.erase(key)
	refresh_diagnosis()
