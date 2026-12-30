class_name DemonstrationService
extends Node
## Shows how a component moves in normal operation (SPEC sections 13 and 14:
## "How does this normally work?", normal-operation demos). Group "demonstration_service".
## Answers EventBus.demonstration_requested (the assistant's demonstrate_normal_operation command,
## or the UI).
##
## The demonstration has an independent shaft, guard and spring actuators.
## Only meshes are copied. The documented motion records name the joints
## and their limits. They never supply playback poses or move the real lane.

const Linkage := preload("res://scripts/mechanics/mechanical_linkage.gd")
const ShaftDrive := preload("res://scripts/mechanics/shaft_drive.gd")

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
var _joints: Dictionary = {}
var _verb_index := 0
var _machine := Linkage.new()
var _shaft := ShaftDrive.new()
var _stroke := 0.0
var _period := 0.0
var _guard := Vector2.ZERO
var _returning := false
var _board := Vector2.ZERO
var _moment := 0.0
var _damper := GsPhysics.create(&"GsReturn")
var _gap := 0.0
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
	set_physics_process(false)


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
	var sources: Array = []
	motions = PackedStringArray()
	var verbs: Array = clips.keys()
	verbs.sort()
	for verb: String in verbs:
		var entries: Array = []
		for clip: Dictionary in clips[verb]:
			var tracks: Array = []
			for track: Dictionary in clip.tracks:
				var ghost := _copy.map.get(track.node) as Node3D
				if ghost != null:
					var joint := Linkage.bind(ghost, clip.animation, track.track)
					joint.rest = ghost.transform
					tracks.append(joint)
			if not tracks.is_empty():
				entries.append({"id": clip.id, "period": clip.animation.length, "tracks": tracks})
				sources.append(clip.source)
		if not entries.is_empty():
			_joints[verb] = entries
			motions.append(verb)
	if motions.is_empty():
		stop()
		return _refuse(id, "No visible joints are available for this component.")
	_verb_index = 0
	_start_drive()
	set_physics_process(true)
	demonstration_started.emit(id, motions, sources)
	return ""


## Ends the demonstration and removes the copy.
func stop() -> void:
	set_physics_process(false)
	if _copy != null:
		var holder: Node = _copy.root.get_parent() if _copy.root != null and is_instance_valid(_copy.root) else null
		_copy.free_copy()
		if holder != null and is_instance_valid(holder):
			holder.queue_free()
	_copy = null
	_joints.clear()
	_shaft.brake()
	if component_id.is_empty():
		return
	var stopped: StringName = component_id
	component_id = &""
	motions = PackedStringArray()
	demonstration_stopped.emit(stopped)


func _start_drive() -> void:
	var verb := motions[_verb_index]
	_period = 0.0
	for entry: Dictionary in _joints[verb]:
		_period = maxf(_period, entry.period)
	_stroke = 0.0
	_guard = Vector2.ZERO
	_returning = false
	_gap = 0.0
	if verb == "absorb_impact":
		# Example impact of a ball delivering 26 N·s, 40 cm below the pivot.
		_board = Vector2.ZERO
		_moment = 26.0 * 0.4
	elif verb not in ["lower_guard", "drop_sweep", "raise_waiting"]:
		_shaft.engage(verb == "sweep_once", _period, 0.0)


func _physics_process(delta: float) -> void:
	if _copy == null or motions.is_empty():
		return
	if _gap > 0.0:
		_gap -= delta
		if _gap <= 0.0:
			_verb_index = (_verb_index + 1) % motions.size()
			_start_drive()
		return
	var verb := motions[_verb_index]
	var hinged := verb in ["lower_guard", "drop_sweep", "raise_waiting"]
	if verb == "absorb_impact":
		_board = PairReturn.cushion_step(_board, _moment, delta, _damper)
		_moment = 0.0
	elif hinged:
		if _returning:
			_guard = Linkage.lift_guard(delta, _guard.x, 1.0, _guard.y)
		else:
			_guard = Linkage.drop(delta, _guard.x, 1.0, _guard.y)
			_returning = _guard.x >= 1.0
	else:
		_stroke = minf(_period, _stroke + _shaft.travel(delta, 0.0))
	var turn := _stroke / maxf(_period, 0.00001)
	if verb == "sweep_once":
		_machine.sweep(turn)
	var done := turn >= 1.0
	if hinged:
		done = _returning and _guard.x <= 0.0
	elif verb == "absorb_impact":
		done = _board == Vector2.ZERO
	for entry: Dictionary in _joints[verb]:
		var travel: float
		match verb:
			"absorb_impact":
				travel = _board.x / deg_to_rad(4.0)
			"lower_guard", "drop_sweep":
				travel = _guard.x
			"raise_waiting":
				travel = 1.0 - _guard.x
			"rotate", "rotate_clockwise":
				travel = turn
			"close", "receive_pin", "release_pin", "open_close", "lock", "push_up", "flip_left":
				# A contact or coil loads the spring. At the end of the
				# stroke it unloads and the joint returns to its stop.
				travel = Linkage.actuator(entry, turn < 0.5, delta)
				done = done and travel <= 0.0
			_:
				travel = _machine.travel(entry, verb, turn, delta, false)
		for joint: Dictionary in entry.tracks:
			_machine.apply_joint(joint, joint.rest, entry.id, verb, travel)
	if done:
		_shaft.brake()
		_gap = GAP_S


## Read the documented mounts on this component and its descendants.
## Only the preview's own nodes become joints.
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
			tracks.append({"node": animated, "track": track})
		if tracks.is_empty():
			continue
		var list: Array = result.get(verb, [])
		list.append({"id": str(a.component_id), "animation": animation, "tracks": tracks, "source": (source as Dictionary).duplicate()})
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
