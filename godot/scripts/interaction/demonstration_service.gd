class_name DemonstrationService
extends Node
## Shows how a component moves in normal operation (SPEC sections 13 and 14:
## "How does this normally work?", normal-operation demos). Group "demonstration_service".
## Answers EventBus.demonstration_requested (the assistant's demonstrate_normal_operation command,
## or the UI).
##
## The real machine never moves for a demonstration (SPEC section 14: the AI never moves
## mechanical parts). A translucent visual copy of the component (GhostCopy: meshes only, no
## collider, no metadata) is drawn beside it, posed at the machine's home pose, and the
## component's own animation clips are sampled onto the copy. The clips are Track 2's documented
## motions: each clip's build record (assets/build_records/pinsetter.json) carries a
## motion_source citation, and only clips with one are used. Fault and manual clips are not
## normal operation and are never shown (NON_NORMAL_VERBS). A component with no such clip is
## refused with a reason.

signal demonstration_started(component_id: StringName, motions: PackedStringArray, sources: Array)
signal demonstration_refused(component_id: StringName, reason: String)
signal demonstration_stopped(component_id: StringName)

const GROUP: StringName = &"demonstration_service"
const RECORD_PATH: String = "res://assets/build_records/pinsetter.json"
## Clip verbs that are not normal operation:
## - jam_ts1: the J1 jam (GS-TS-47-902739-000 p.6-12, TS1 Jam);
## - swing_on_jam: the TS2 lever swinging on a jam (bb_osm_47_902735_000 p.2-14);
## - turn_by_hand: the sweep pulley turned by hand by the mechanic (GS-TS p.6-17).
const NON_NORMAL_VERBS: PackedStringArray = ["jam_ts1", "swing_on_jam", "turn_by_hand"]
## Pause between two motions of the demonstration (seconds).
const GAP_S: float = 0.6
## Space between the component and its demonstration copy (metres).
const SIDE_GAP_M: float = 0.3

var component_id: StringName = &""
## The motions (clip verbs) being demonstrated, in play order.
var motions: PackedStringArray = PackedStringArray()

var _copy: GhostCopy = null
var _material: StandardMaterial3D = null
## verb -> [{"animation": Animation, "tracks": [{"node": Node3D (copy), "type": int, "track": int}]}]
var _clips: Dictionary = {}
var _verb_index: int = 0
var _time: float = 0.0
## Copy node -> its home transform (reset between motions).
var _home: Dictionary = {}
var _record: Dictionary = {}


func _enter_tree() -> void:
	add_to_group(GROUP)


func _ready() -> void:
	_material = StandardMaterial3D.new()
	_material.albedo_color = Color(0.80, 0.90, 1.0, 0.35)
	_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	EventBus.demonstration_requested.connect(_on_demonstration_requested)
	EventBus.lane_reset.connect(stop)
	set_process(false)


func _exit_tree() -> void:
	stop()


static func find(tree: SceneTree) -> DemonstrationService:
	return tree.get_first_node_in_group(GROUP) as DemonstrationService


func is_active() -> bool:
	return not component_id.is_empty()


## The demonstration copy's root (null when none runs).
func copy_root() -> Node3D:
	return _copy.root if _copy != null else null


## Starts the demonstration of `id`. Returns "" when it started, else the refusal reason.
func demonstrate(id: StringName) -> String:
	var node: Node3D = ComponentRegistry.node_of(id)
	if node == null:
		return _refuse(id, "'%s' has no geometry in the scene to demonstrate" % id)
	var view: PinsetterView = _view_of(node)
	if view == null:
		return _refuse(id, "'%s' has no documented motion clip (it is not a moving part of the pinsetter)" % id)
	var clips: Dictionary = _clips_for(view, node)
	if clips.is_empty():
		return _refuse(id, "'%s' has no documented normal-operation motion clip" % id)
	stop()
	component_id = id
	_copy = GhostCopy.build(node, _material, view.driver.rest_transform, _is_stuck_object)
	var parent_transform: Transform3D = (node.get_parent() as Node3D).global_transform if node.get_parent() is Node3D else Transform3D.IDENTITY
	var box: AABB = ComponentRegistry.world_aabb(id)
	var offset: Vector3 = Vector3(-(box.size.x + SIDE_GAP_M), 0.0, 0.0)
	var holder: Node3D = Node3D.new()
	holder.name = "Demonstration"
	add_child(holder)
	holder.global_transform = Transform3D(parent_transform.basis, parent_transform.origin + offset)
	holder.add_child(_copy.root)
	_home.clear()
	for source: Variant in _copy.map:
		var ghost: Node3D = _copy.map[source]
		_home[ghost] = ghost.transform
	_clips = {}
	var sources: Array = []
	motions = PackedStringArray()
	var verbs: Array = clips.keys()
	verbs.sort()
	for verb: Variant in verbs:
		var entries: Array = []
		for clip: Dictionary in clips[verb]:
			var tracks: Array = []
			for track: Dictionary in clip["tracks"]:
				var ghost_node: Variant = _copy.map.get(track["node"])
				if ghost_node != null:
					tracks.append({"node": ghost_node, "type": track["type"], "track": track["track"]})
			if not tracks.is_empty():
				entries.append({"animation": clip["animation"], "tracks": tracks})
				sources.append(clip["source"])
		if not entries.is_empty():
			_clips[verb] = entries
			motions.append(str(verb))
	_verb_index = 0
	_time = 0.0
	set_process(true)
	demonstration_started.emit(id, motions, sources)
	return ""


## Ends the demonstration and removes the copy.
func stop() -> void:
	set_process(false)
	if _copy != null:
		var holder: Node = _copy.root.get_parent() if _copy.root != null and is_instance_valid(_copy.root) else null
		_copy.free_copy()
		if holder != null and is_instance_valid(holder):
			holder.queue_free()
	_copy = null
	_clips = {}
	_home.clear()
	if component_id.is_empty():
		return
	var stopped: StringName = component_id
	component_id = &""
	motions = PackedStringArray()
	demonstration_stopped.emit(stopped)


func _process(delta: float) -> void:
	if _copy == null or motions.is_empty():
		return
	_time += delta
	var verb: String = motions[_verb_index]
	var entries: Array = _clips[verb]
	var length: float = 0.0
	for entry: Dictionary in entries:
		length = maxf(length, (entry["animation"] as Animation).length)
	if _time > length + GAP_S:
		_time = 0.0
		_verb_index = (_verb_index + 1) % motions.size()
		for ghost: Variant in _home:
			if is_instance_valid(ghost):
				(ghost as Node3D).transform = _home[ghost]
		return
	var t: float = minf(_time, length)
	for entry: Dictionary in entries:
		var animation: Animation = entry["animation"]
		var local: float = clampf(t, 0.0, animation.length)
		for track: Dictionary in entry["tracks"]:
			var ghost: Node3D = track["node"]
			var index: int = track["track"]
			match int(track["type"]):
				Animation.TYPE_POSITION_3D:
					ghost.position = animation.position_track_interpolate(index, local)
				Animation.TYPE_ROTATION_3D:
					ghost.quaternion = animation.rotation_track_interpolate(index, local)
				Animation.TYPE_SCALE_3D:
					ghost.scale = animation.scale_track_interpolate(index, local)


## Documented normal-operation clips that animate `node` or its descendants:
## verb -> [{"animation", "tracks": [{"node" (real), "type", "track"}], "source": citation}].
func _clips_for(view: PinsetterView, node: Node3D) -> Dictionary:
	var players: Array[Node] = view.glb_root.find_children("*", "AnimationPlayer", true, false)
	if players.is_empty():
		return {}
	var player: AnimationPlayer = players[0] as AnimationPlayer
	var sidecar: Dictionary = _read_json(PinsetterView.SIDECAR_PATH)
	var glb_to_godot: Dictionary = {}
	for node_entry: Variant in sidecar.get("nodes", []):
		var n: Dictionary = node_entry
		glb_to_godot[str(n.get("path", ""))] = str(n.get("godot_path", ""))
	var animations: Dictionary = _record_animations()
	var result: Dictionary = {}
	for anim_entry: Variant in sidecar.get("animations", []):
		var a: Dictionary = anim_entry
		var clip_name: String = str(a.get("name", ""))
		var verb: String = clip_name.get_slice("__", 1)
		if NON_NORMAL_VERBS.has(verb):
			continue
		var record: Dictionary = animations.get(clip_name, {})
		var source: Variant = record.get("motion_source")
		if not (source is Dictionary) or str((source as Dictionary).get("doc_id", "")).is_empty():
			continue
		var godot_name: StringName = StringName(str(a.get("godot_name", "")))
		if not player.has_animation(godot_name):
			continue
		var targets: PackedStringArray = PackedStringArray()
		for target: Variant in a.get("target_paths", []):
			targets.append(str(glb_to_godot.get(str(target), "")))
		var animation: Animation = player.get_animation(godot_name)
		var tracks: Array = []
		for track: int in animation.get_track_count():
			var path: String = String(animation.track_get_path(track))
			if not targets.has(path):
				continue
			var type: int = animation.track_get_type(track)
			if type != Animation.TYPE_POSITION_3D and type != Animation.TYPE_ROTATION_3D and type != Animation.TYPE_SCALE_3D:
				continue
			var animated: Node3D = view.glb_root.get_node_or_null(NodePath(path)) as Node3D
			if animated == null or not (animated == node or node.is_ancestor_of(animated)):
				continue
			tracks.append({"node": animated, "type": type, "track": track})
		if tracks.is_empty():
			continue
		var list: Array = result.get(verb, [])
		list.append({"animation": animation, "tracks": tracks, "source": (source as Dictionary).duplicate()})
		result[verb] = list
	return result


func _record_animations() -> Dictionary:
	if _record.is_empty():
		_record = _read_json(RECORD_PATH)
	var animations: Variant = _record.get("animations", {})
	return animations if animations is Dictionary else {}


func _refuse(id: StringName, reason: String) -> String:
	demonstration_refused.emit(id, reason)
	return reason


static func _view_of(node: Node) -> PinsetterView:
	var current: Node = node
	while current != null:
		if current is PinsetterView:
			return current as PinsetterView
		current = current.get_parent()
	return null


## The J1 stuck object is a fault, not part of the component's normal operation.
static func _is_stuck_object(node: Node) -> bool:
	return String(node.name).begins_with("StuckObject_")


static func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if parsed is Dictionary else {}


func _on_demonstration_requested(id: StringName) -> void:
	demonstrate(id)
