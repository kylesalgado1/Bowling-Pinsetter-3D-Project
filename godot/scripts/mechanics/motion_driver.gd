class_name MotionDriver
extends Node
## Plays the pinsetter's documented motions (Track 2 GLB actions) on the physics tick.
##
## One imported AnimationPlayer plays one clip at a time, but a GS motion is several clips on one
## clock (the sweep cycle is seven actions; the set stroke is the table, the ten pin holders, the
## swing shaft and the tower), some must be held part way (the J1 jam) and some played backwards
## (the table shaft's counterclockwise turn). So this driver samples the Animation resources
## itself: each clip contributes only the tracks of the nodes it animates (the sidecar's
## target_paths; Godot's importer adds one-key rest tracks for every other node, which are
## ignored), and every active motion is sampled at its own time each physics tick.
##
## Animations only move parts. A motion never decides a result: when it ends the driver emits
## motion_finished and the owner reports motion_completed to the core (docs/EVENTS.md).
## While paused (the machine is stopped) no pausable motion moves or finishes. Motions the
## mechanic causes on a stopped machine (a cleared jam springing back) are not pausable.
##
## Motion groups (which clips form one logical motion) follow assets/README.md "The pinsetter":
## the clip verbs played together, cited there to the GS-TS and OSM pages each clip records as its
## motion_source.

signal motion_finished(component_id: StringName, action: StringName)
## Emitted after every tick that changed a pose (sensors read the new pose then).
signal pose_applied()

## Logical motion -> the clip verbs that run on its clock (assets/README.md):
## - set stroke: table.assembly__lower_to_set with the ten table.pinholder.NN__swing_to_set,
##   table.swing_shaft__swing_and_return and every tower.*__lower_to_set (76 frames);
## - detect stroke: table.assembly__lower_to_detect with the tower parts; the detector plates and
##   switch fingers of standing pins are added per call (extra clips);
## - sweep: lower_guard (13 frames), sweep_once (61 frames, seven actions), raise_waiting;
## - J1 jam: table.swing_shaft__jam_ts1 with table.ts1_actuator_arm__jam_ts1 (36 frames);
## - J2 jam: tower.ts2_lever__swing_on_jam with tower.sprocket__swing_on_jam (36 frames).
const MOTION_GROUPS: Dictionary = {
	"table.assembly__lower_to_set": ["lower_to_set", "swing_to_set", "swing_and_return"],
	# gameplay_assumption: a respot lowers the table with the gripped pins and leaves the pin
	# holders up (only a new rack swings them, lower_to_set).
	"table.assembly__respot": ["lower_to_set"],
	"table.assembly__lower_to_detect": ["lower_to_detect"],
	"sweep.assembly__lower_guard": ["lower_guard"],
	"sweep.assembly__sweep_once": ["sweep_once"],
	"sweep.assembly__raise_waiting": ["raise_waiting"],
	"table.swing_shaft__jam_ts1": ["jam_ts1"],
	# J2 (TS2 jam, PinsetterView): the TS-2 lever and the sprocket riding its stub swing together on
	# one 36-frame clock (assets/README.md "TS-2 jam (J2)").
	"tower.ts2_lever__swing_on_jam": ["swing_on_jam"],
	# J2 wedged object: the table held short of home, and its rise home after the repair, are poses
	# of the set stroke's lift (the table and the tower parts it drives, no pin holder swing).
	# Track 3 motion names; never reported to the core (PinsetterView.REPORTED_MOTIONS).
	"table.assembly__held_short": ["lower_to_set"],
	"table.assembly__rise_home": ["lower_to_set"],
	"table.spotting_tongs__close": ["close"],
	"shark.assembly__flip_left": ["flip_left"],
	"ball_return.ball_door__open_close": ["open_close"],
	"ball_return.ball_cushion__absorb_impact": ["absorb_impact"],
}

## The machine is stopped: pausable motions hold where they are.
var paused: bool = false
## Playback speed of every motion (1.0 = the clips' own 30 fps timing).
var speed: float = 1.0

var _root: Node3D = null
## godot clip name -> {"animation": Animation, "tracks": [{"node", "type", "track"}], "component_id"}
var _clips: Dictionary = {}
## verb -> PackedStringArray of godot clip names.
var _by_verb: Dictionary = {}
## Node3D -> Transform3D at bind time (the GLB rest pose: the machine at home).
var _rest: Dictionary = {}
## Active motions: [{"component_id", "action", "clips", "time", "from", "to", "hold", "pausable"}]
var _active: Array = []
## Mirror arms: [{"owner": Node3D, "mirror": Node3D, "axis": Vector3, "factor": float}]
var _mirrors: Array = []


## Binds to an instanced pinsetter GLB. `sidecar` is its components.json (animations and nodes).
func setup(root: Node3D, player: AnimationPlayer, sidecar: Dictionary) -> void:
	_root = root
	var glb_to_godot: Dictionary = {}
	for node_entry: Variant in sidecar.get("nodes", []):
		var n: Dictionary = node_entry
		glb_to_godot[str(n.get("path", ""))] = str(n.get("godot_path", ""))
	var targets_by_clip: Dictionary = {}
	var component_by_clip: Dictionary = {}
	for anim_entry: Variant in sidecar.get("animations", []):
		var a: Dictionary = anim_entry
		var paths: PackedStringArray = PackedStringArray()
		for target: Variant in a.get("target_paths", []):
			paths.append(str(glb_to_godot.get(str(target), "")))
		targets_by_clip[str(a.get("godot_name", ""))] = paths
		component_by_clip[str(a.get("godot_name", ""))] = str(a.get("component_id", ""))
	for clip_name: StringName in player.get_animation_list():
		var animation: Animation = player.get_animation(clip_name)
		var targets: PackedStringArray = targets_by_clip.get(String(clip_name), PackedStringArray())
		var tracks: Array = []
		for track: int in animation.get_track_count():
			var path: String = String(animation.track_get_path(track))
			var wanted: bool = targets.has(path) if not targets.is_empty() else animation.track_get_key_count(track) > 1
			if not wanted:
				continue
			var node: Node3D = root.get_node_or_null(NodePath(path)) as Node3D
			if node == null:
				push_error("MotionDriver: clip %s targets missing node %s" % [clip_name, path])
				continue
			var type: int = animation.track_get_type(track)
			if type != Animation.TYPE_POSITION_3D and type != Animation.TYPE_ROTATION_3D and type != Animation.TYPE_SCALE_3D:
				continue
			tracks.append({"node": node, "type": type, "track": track})
			if not _rest.has(node):
				_rest[node] = node.transform
		_clips[String(clip_name)] = {"animation": animation, "tracks": tracks, "component_id": component_by_clip.get(String(clip_name), "")}
		var verb: String = String(clip_name).get_slice("__", 1)
		var list: PackedStringArray = _by_verb.get(verb, PackedStringArray())
		list.append(String(clip_name))
		_by_verb[verb] = list
	player.stop()
	set_physics_process(true)


## Registers a __mirror arm that turns about `axis` (owner-local) by the owner's angle * factor.
func add_mirror(owner_node: Node3D, mirror: Node3D, axis: Vector3, factor: float) -> void:
	_mirrors.append({"owner": owner_node, "mirror": mirror, "axis": axis.normalized(), "factor": factor})
	if not _rest.has(owner_node):
		_rest[owner_node] = owner_node.transform
	if not _rest.has(mirror):
		_rest[mirror] = mirror.transform


## Every node any clip animates (their collision bodies must be kinematic to push pins).
func animated_nodes() -> Array[Node3D]:
	var result: Array[Node3D] = []
	for node: Variant in _rest:
		result.append(node as Node3D)
	return result


func has_clip(clip_name: String) -> bool:
	return _clips.has(clip_name)


## The godot clip names of a logical motion ("<component_id>__<action>"), [] when unknown.
func clips_of_motion(component_id: StringName, action: StringName) -> PackedStringArray:
	var key: String = "%s__%s" % [component_id, action]
	var result: PackedStringArray = PackedStringArray()
	if MOTION_GROUPS.has(key):
		for verb: Variant in MOTION_GROUPS[key]:
			result.append_array(_by_verb.get(str(verb), PackedStringArray()))
	else:
		var own: String = "%s__%s" % [String(component_id).replace(".", "_"), action]
		if _clips.has(own):
			result.append(own)
	return result


## Clips of one verb whose component id starts with `prefix` (e.g. per-spot detector plates).
func clips_with_verb(verb: String, component_prefix: String = "") -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	for clip_name: String in _by_verb.get(verb, PackedStringArray()):
		var clip: Dictionary = _clips[clip_name]
		if component_prefix.is_empty() or str(clip["component_id"]).begins_with(component_prefix):
			result.append(clip_name)
	return result


## Duration in seconds of the longest clip of a set.
func duration_of(clip_names: PackedStringArray) -> float:
	var longest: float = 0.0
	for clip_name: String in clip_names:
		var clip: Dictionary = _clips.get(clip_name, {})
		if not clip.is_empty():
			longest = maxf(longest, (clip["animation"] as Animation).length)
	return longest


## Starts a logical motion. from/to are clip times in seconds (to < 0: the end; to < from plays
## backwards). hold = true keeps the motion at `to` without finishing (a held pose such as the J1
## jam). Returns false when the motion has no clips or is already active.
## clip_timing (optional): clip name -> {"offset": seconds, "reverse": bool}. Such a clip starts
## `offset` seconds into the motion (it holds its first pose before that) and, reversed, plays from
## its end back to its start (a closed spotting tong opening on the set stroke).
func play(component_id: StringName, action: StringName, extra_clips: PackedStringArray = PackedStringArray(), from: float = 0.0, to: float = -1.0, hold: bool = false, pausable: bool = true, clip_timing: Dictionary = {}) -> bool:
	if is_active(component_id, action):
		return false
	var clips: PackedStringArray = clips_of_motion(component_id, action)
	clips.append_array(extra_clips)
	if clips.is_empty():
		push_error("MotionDriver: no clips for motion %s__%s" % [component_id, action])
		return false
	var end: float = duration_of(clips) if to < 0.0 else to
	for clip_name: Variant in clip_timing:
		var timing: Dictionary = clip_timing[clip_name]
		end = maxf(end, float(timing.get("offset", 0.0)) + duration_of(PackedStringArray([str(clip_name)])))
	_active.append({
		"component_id": component_id, "action": action, "clips": clips,
		"time": from, "from": from, "to": end, "hold": hold, "pausable": pausable,
		"timing": clip_timing.duplicate(true),
	})
	_sample(clips, from, clip_timing)
	return true


## Stops a held or running motion where it is (no motion_finished).
func release(component_id: StringName, action: StringName) -> void:
	for i: int in range(_active.size() - 1, -1, -1):
		var motion: Dictionary = _active[i]
		if motion["component_id"] == component_id and motion["action"] == action:
			_active.remove_at(i)


## Current time (seconds) of an active motion, or -1.0 when it is not active.
func motion_time(component_id: StringName, action: StringName) -> float:
	for motion: Dictionary in _active:
		if motion["component_id"] == component_id and motion["action"] == action:
			return float(motion["time"])
	return -1.0


func is_active(component_id: StringName, action: StringName) -> bool:
	for motion: Dictionary in _active:
		if motion["component_id"] == component_id and motion["action"] == action:
			return true
	return false


## True while any motion runs (held motions count).
func is_busy() -> bool:
	return not _active.is_empty()


## Snapshot of the active motions (for save/debug): [{component_id, action, time, to, hold}].
func active_motions() -> Array:
	var result: Array = []
	for motion: Dictionary in _active:
		result.append({"component_id": String(motion["component_id"]), "action": String(motion["action"]), "time": motion["time"], "to": motion["to"], "hold": motion["hold"]})
	return result


## Poses clips at a time without starting a motion (static views, tests).
func pose(clip_names: PackedStringArray, time: float) -> void:
	_sample(clip_names, time)
	pose_applied.emit()


## Every animated part back to its rest pose (the machine at home) and no active motion.
func reset_to_rest() -> void:
	_active.clear()
	for node: Variant in _rest:
		if is_instance_valid(node):
			(node as Node3D).transform = _rest[node]
	pose_applied.emit()


func rest_transform(node: Node3D) -> Transform3D:
	return _rest.get(node, node.transform)


func _physics_process(delta: float) -> void:
	if _active.is_empty():
		return
	var finished: Array = []
	for motion: Dictionary in _active:
		if paused and bool(motion["pausable"]):
			continue
		var from: float = motion["from"]
		var to: float = motion["to"]
		var direction: float = 1.0 if to >= from else -1.0
		var time: float = float(motion["time"]) + delta * speed * direction
		var done: bool = (direction > 0.0 and time >= to) or (direction < 0.0 and time <= to)
		if done:
			time = to
		motion["time"] = time
		_sample(motion["clips"], time, motion["timing"])
		if done and not bool(motion["hold"]):
			finished.append(motion)
	for motion: Dictionary in finished:
		_active.erase(motion)
	pose_applied.emit()
	for motion: Dictionary in finished:
		motion_finished.emit(motion["component_id"], motion["action"])


func _sample(clip_names: PackedStringArray, time: float, timing: Dictionary = {}) -> void:
	for clip_name: String in clip_names:
		var clip: Dictionary = _clips.get(clip_name, {})
		if clip.is_empty():
			continue
		var animation: Animation = clip["animation"]
		var local: float = time
		var clip_timing: Dictionary = timing.get(clip_name, {})
		if not clip_timing.is_empty():
			local = time - float(clip_timing.get("offset", 0.0))
			if bool(clip_timing.get("reverse", false)):
				local = animation.length - local
		var t: float = clampf(local, 0.0, animation.length)
		for entry: Dictionary in clip["tracks"]:
			var node: Node3D = entry["node"]
			var track: int = entry["track"]
			match int(entry["type"]):
				Animation.TYPE_POSITION_3D:
					node.position = animation.position_track_interpolate(track, t)
				Animation.TYPE_ROTATION_3D:
					node.quaternion = animation.rotation_track_interpolate(track, t)
				Animation.TYPE_SCALE_3D:
					node.scale = animation.scale_track_interpolate(track, t)
	_update_mirrors()


func _update_mirrors() -> void:
	for entry: Dictionary in _mirrors:
		var owner_node: Node3D = entry["owner"]
		var mirror: Node3D = entry["mirror"]
		var axis: Vector3 = entry["axis"]
		var rest_owner: Transform3D = _rest[owner_node]
		var delta_basis: Basis = rest_owner.basis.inverse() * owner_node.basis
		var delta_q: Quaternion = delta_basis.get_rotation_quaternion()
		var angle: float = delta_q.get_angle()
		if delta_q.get_axis().dot(axis) < 0.0:
			angle = -angle
		var rest_mirror: Transform3D = _rest[mirror]
		mirror.transform = Transform3D(rest_mirror.basis * Basis(axis, angle * float(entry["factor"])), rest_mirror.origin)
