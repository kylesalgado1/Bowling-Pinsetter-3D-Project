class_name MotionDriver
extends Node
## The controller commands the shafts. Their measured rotation and the
## guard pendulum constrain the moving hardware. The authored part groups
## identify the affected joints and their end stops at assembly time.
const Linkage := preload("res://scripts/mechanics/mechanical_linkage.gd")
var _machine := Linkage.new()

signal motion_finished(component_id: StringName, action: StringName, readings: Dictionary)
signal drive_stalled(component_id: StringName)
## Emitted after every tick that changed a pose (sensors read the new pose then).
signal pose_applied()

## Each action couples a set of components to the same shaft.
## The identifiers match the assembly records in the imported rig.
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
	# The TS-2 lever carries the sprocket on its stub.
	"tower.ts2_lever__swing_on_jam": ["swing_on_jam"],
	# J2 wedged object: the table held short of home, and its rise home after the repair, are poses
	# of the set stroke's lift (the table and the tower parts it drives, no pin holder swing).
	# Track 3 motion names; never reported to the core (PinsetterView.REPORTED_MOTIONS).
	"table.assembly__held_short": ["lower_to_set"],
	"table.assembly__rise_home": ["lower_to_set"],
	"table.spotting_tongs__close": ["close"],
	"shark.assembly__flip_left": ["flip_left"],
}

const PARK_GUARD := &"park_fault_guard"
const DRIVEN_ACTIONS := [&"sweep_once", &"lower_to_detect", &"lower_to_set", &"respot", &"raise_waiting"]
## Simulation assumption. No continuous, powered movement away from
## home for this long is a failed start. STOP never counts toward it.
const STALL_DWELL_S := 0.5

## The machine is stopped: pausable motions hold where they are.
var paused: bool = false:
	set(value):
		paused = value
		if paused:
			shaft.brake()
			table_condition.rest(0.0)
			sweep_condition.rest(0.0)
## Simulation rate for the motors and controls.
var speed: float = 1.0
## A physical contact can stop travel without completing the stroke.
var cpu: RefCounted
var linkage := GsPhysics.create(&"GsLinkage")
var guard_travel: Callable
var shaft := preload("res://scripts/mechanics/shaft_drive.gd").new()
var drive_load: Callable
var drive_wear: Callable
var stroke_position: Callable
var stroke_sample: Callable
var reverse_requested: Callable
## Sandbox condition on the output shaft. The controller only sees motion.
var drive_fault: Dictionary = {}
const Condition := preload("res://scripts/mechanics/drive_condition.gd")
var table_condition := Condition.new(false)
var sweep_condition := Condition.new(true)
var distributor_condition := Condition.new(false, true)
var model_duty := false
var tong_supply := true
var limiter_supply := true
const LIMITER_PULSE_S := 0.18 # Estimated release interval on a full set.

var _root: Node3D = null
## Assembly action names map to joint limits, nominal shaft periods and components.
var _clips: Dictionary = {}
## verb -> PackedStringArray of godot clip names.
var _by_verb: Dictionary = {}
## Node3D -> Transform3D at bind time (the GLB rest pose: the machine at home).
var _rest: Dictionary = {}
## Active motions: [{"component_id", "action", "clips", "time", "from", "to", "hold", "pausable"}]
var _active: Array = []
## A physical stop can shorten a stroke before it starts or during
## travel. The attempted motion still finishes and samples its switches.
var _travel_limits: Dictionary[String, float] = {}
## Mirror arms: [{"owner": Node3D, "mirror": Node3D, "axis": Vector3, "factor": float}]
var _mirrors: Array = []


## Binds to an instanced pinsetter GLB. `sidecar` is its components.json (animations and nodes).
func setup(root: Node3D, player: AnimationPlayer, sidecar: Dictionary, set_strokes_only: bool = false) -> void:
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
		var part := str(component_by_clip.get(String(clip_name), "")).get_slice(".", 0)
		# Only PairReturn drives the pit boards, panels and locking bolts.
		if part == "ball_return" or (set_strokes_only and part not in ["table", "tower", "sweep", "shark"]):
			continue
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
			tracks.append(Linkage.bind(node, animation, track))
			if not _rest.has(node):
				_rest[node] = node.transform
		_clips[String(clip_name)] = {"period": animation.length, "tracks": tracks, "component_id": component_by_clip.get(String(clip_name), "")}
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


## Mounts driven by a joint. Each moving contact gets a body on an elastic bearing.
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
			longest = maxf(longest, float(clip.period))
	return longest


## Evaluate the mechanical stop without moving the machine, its colliders or
## its switches while solving for the time a mechanism reaches a stop.
func hinge_at(node: Node3D, clips: PackedStringArray, time: float) -> Basis:
	for name_key: String in clips:
		var clip: Dictionary = _clips[name_key]
		for entry: Dictionary in clip.tracks:
			if entry.node == node and entry.type == Animation.TYPE_ROTATION_3D:
				var fraction := clampf(time / clip.period, 0.0, 1.0)
				return Basis(entry.axis, entry.limit * fraction)
	push_error("No hinge track for %s" % node.name)
	return rest_transform(node).basis


func set_travel_limit(component_id: StringName, action: StringName, time: float = -1.0) -> void:
	var key := "%s__%s" % [component_id, action]
	if time < 0.0:
		_travel_limits.erase(key)
	else:
		_travel_limits[key] = time


## Starts a logical motion. from/to are clip times in seconds (to < 0: the end; to < from plays
## backwards). hold = true keeps the motion at `to` without finishing (a held pose such as the J1
## jam). Returns false when the motion has no clips or is already active.
## clip_timing (optional): clip name -> {"offset": seconds, "span": seconds, "reverse": bool}. Such a clip starts
## `offset` seconds into the motion, runs over `span` (default imported length) and, reversed, plays from
## its end back to its start (a closed spotting tong opening on the set stroke).
func play(component_id: StringName, action: StringName, extra_clips: PackedStringArray = PackedStringArray(), from: float = 0.0, to: float = -1.0, hold: bool = false, pausable: bool = true, clip_timing: Dictionary = {}) -> bool:
	if is_active(component_id, action):
		return false
	# Nexgen runs one measured shaft command at a time. A second
	# command must never borrow a rotating shaft's inertia or braking.
	if action in DRIVEN_ACTIONS and has_drive_command():
		return false
	var clips: PackedStringArray = clips_of_motion(component_id, action)
	clips.append_array(extra_clips)
	if clips.is_empty():
		push_error("MotionDriver: no clips for motion %s__%s" % [component_id, action])
		return false
	var end: float = duration_of(clips) if to < 0.0 else to
	for clip_name: Variant in clip_timing:
		# Offset tong actions are independent of the carriage clips.
		if not clips.has(str(clip_name)):
			clips.append(str(clip_name))
		var timing: Dictionary = clip_timing[clip_name]
		var span := float(timing.span) if timing.has("span") else duration_of(PackedStringArray([str(clip_name)]))
		end = maxf(end, float(timing.get("offset", 0.0)) + span)
	var motion := {
		"component_id": component_id, "action": action, "clips": clips,
		"time": from, "from": from, "to": end, "hold": hold, "pausable": pausable,
		"timing": clip_timing.duplicate(true), "stalled_s": 0.0, "readings": {},
	}
	if action == &"lower_to_set" and not limiter_supply:
		latch_short_stroke(motion)
	_active.append(motion)
	sample_stroke(motion, from)
	if stroke_position.is_valid() and NexgenCycle.measured_stroke(component_id, action):
		var start: int = stroke_position.call(action)
		motion.readings = {"excursion": start, "endpoint": start}
	return true


## The release latch has already tripped. Only the hinge can keep
## moving with the motors off. A waiting cycle still owns completion.
func release_guard_from(at: float) -> void:
	if play(NexgenCycle.SWEEP, &"lower_guard", PackedStringArray(), at):
		_active.back().gravity = true


## Stops a held or running motion where it is (no motion_finished).
func release(component_id: StringName, action: StringName) -> void:
	for i: int in range(_active.size() - 1, -1, -1):
		var motion: Dictionary = _active[i]
		if motion["component_id"] == component_id and motion["action"] == action:
			if action in DRIVEN_ACTIONS:
				shaft.brake()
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


func has_drive_command() -> bool:
	for motion: Dictionary in _active:
		if motion.action in DRIVEN_ACTIONS:
			return true
	return false


## Snapshot of the active motions (for save/debug): [{component_id, action, time, to, hold}].
func active_motions() -> Array:
	var result: Array = []
	for motion: Dictionary in _active:
		result.append({"component_id": String(motion["component_id"]), "action": String(motion["action"]), "time": motion["time"], "to": motion["to"], "hold": motion["hold"],
			"moves_tongs": not (motion["timing"] as Dictionary).is_empty()})
	return result


## Poses clips at a time without starting a motion (static views, tests).
func pose(clip_names: PackedStringArray, time: float) -> void:
	_sample(clip_names, time)
	pose_applied.emit()


## Every animated part back to its rest pose (the machine at home) and no active motion.
func reset_to_rest() -> void:
	_active.clear()
	drive_fault = {}
	table_condition = Condition.new(false)
	sweep_condition = Condition.new(true)
	distributor_condition = Condition.new(false, true)
	shaft.brake()
	for node: Variant in _rest:
		if is_instance_valid(node):
			(node as Node3D).transform = _rest[node]
	pose_applied.emit()


func rest_transform(node: Node3D) -> Transform3D:
	return _rest.get(node, node.transform)


## The mechanical mount can relocate an imported hinge after clip setup.
## Keep its home position through a fresh game or a service reset.
func mount_hinge(node: Node3D, at: Vector3) -> void:
	node.position = at
	if _rest.has(node):
		_rest[node] = Transform3D(rest_transform(node).basis, at)


func condition_for(component: StringName) -> Condition:
	if component == &"distributor.motor":
		return distributor_condition
	return sweep_condition if component == NexgenCycle.SWEEP else table_condition


func effective_wear(sweep: bool) -> float:
	if model_duty:
		return sweep_condition.wear if sweep else table_condition.wear
	return drive_wear.call()


## Try the current load on an independent copy of the shaft model.
## No motor in the scene moves as a side effect of a restart check.
func can_start_drive(component: StringName) -> bool:
	if drive_fault.get("component") == component and drive_fault.get("active", false):
		return false
	var sweep := component == NexgenCycle.SWEEP
	var action := &"sweep_once" if sweep else &"lower_to_set"
	var period := duration_of(clips_of_motion(component, action))
	for motion: Dictionary in _active:
		if motion.component_id == component and motion.action in DRIVEN_ACTIONS:
			period = absf(motion.to - motion.from)
			action = motion.action
			break
	var drive := condition_for(component)
	if not drive.line_ok:
		return false
	if model_duty and (drive.locked() or drive.uncoupled() or drive.constrained() or not drive.available(action == &"lower_to_detect")):
		return false
	var probe := preload("res://scripts/mechanics/shaft_drive.gd").new()
	probe.engage(sweep, period, effective_wear(sweep))
	return probe.test_start(drive_load.call(sweep), drive if model_duty else null, action == &"lower_to_detect")


## The tower sees resistance only on the lifting side of a powered
## stroke. Lost supply on a braked shaft cannot pull against the chain.
func _drive_step(motion: Dictionary, delta: float, from: float, to: float) -> float:
	var sweep: bool = motion.action == &"sweep_once"
	var reverse: bool = motion.component_id == NexgenCycle.TABLE and reverse_requested.is_valid() and reverse_requested.call()
	if motion.get("backing", false) != reverse:
		shaft.brake()
		motion.backing = reverse
		motion.reverse_s = 0.0
	if not shaft.running:
		shaft.engage(sweep, absf(to - from), effective_wear(sweep))
	var fault := drive_fault
	var applicable: bool = not fault.is_empty() and fault.component == motion.component_id and from == 0.0 and to > 0.0
	var stop_at: float = float(fault.phase) * motion.to * 0.001 if applicable else INF
	if applicable and motion.time >= stop_at:
		fault.active = true
	var engaged: bool = applicable and fault.active
	var powered: bool = not (engaged and fault.kind == &"power_loss")
	var condition: Condition = null
	# The separate lift clip visualizes the end of the same table
	# revolution. It has no independent motor start or duty cycle.
	if motion.action != &"raise_waiting":
		var motor := sweep_condition if sweep else table_condition
		if model_duty:
			condition = motor
		else:
			powered = powered and motor.line_ok
	var ccw: bool
	if cpu != null:
		var relays: int = cpu.drive_relays(NexgenCycle.ShaftContacts.axis(motion.action), reverse)
		powered = powered and (relays & 1) != 0
		ccw = (relays & 2) != 0
	else:
		ccw = (motion.action == &"lower_to_detect") != reverse
	if reverse:
		# The one-way obstruction unloads when backing off. A jammed
		# shaft or a missing supply can still prevent reaching C.
		var step := minf(delta, 1.5 - float(motion.reverse_s))
		motion.reverse_s += step
		return -minf(motion.time, shaft.travel(step * speed, drive_load.call(false), powered, false, condition, ccw))
	var elapsed := shaft.travel(delta * speed, drive_load.call(sweep), powered, engaged and fault.kind == &"jam", condition, ccw)
	if applicable and not engaged and motion.time + elapsed >= stop_at:
		elapsed = maxf(0.0, stop_at - motion.time)
		fault.active = true
	return elapsed


## The table can rest on an off-spot pin while the shaft continues
## through B, C and D. Match the lift to the same maximum descent.
func linkage_time(motion: Dictionary, at: float) -> float:
	if linkage != null:
		return linkage.carrier(at, motion.to, motion.get("off_spot", false))
	if not motion.get("off_spot", false):
		return at
	return minf(at, 0.52) if at <= motion.to * 0.5 else maxf(at, motion.to - 0.52)


## OSM 2-21. An uncleared plate catches the T-stop and leaves the
## holder swing locked. The shaft still turns on its full set cycle.
## Use the short carriage stroke, leaving the holder shaft disengaged.
func latch_short_stroke(motion: Dictionary) -> void:
	motion.limited_clips = clips_of_motion(NexgenCycle.TABLE, &"lower_to_detect")
	motion.short_span = duration_of(motion.limited_clips)


func short_stroke() -> bool:
	for motion: Dictionary in _active:
		if motion.has("limited_clips"):
			return true
	return false


func sample_stroke(motion: Dictionary, at: float, dt := 0.0) -> void:
	if motion.has("limited_clips"):
		_sample(motion.limited_clips, motion.short_span * (at / motion.to), {}, dt)
	else:
		_sample(motion.clips, linkage_time(motion, at), motion.timing, dt)


func _physics_process(delta: float) -> void:
	if model_duty:
		# A stopped controller still loses heat to the room. A paused
		# game suspends physics itself and therefore freezes motor time.
		var table_on := false
		var sweep_on := false
		if not paused:
			for command: Dictionary in _active:
				if command.action == &"sweep_once":
					sweep_on = true
				elif command.component_id == NexgenCycle.TABLE and command.action in DRIVEN_ACTIONS:
					table_on = true
		if not table_on:
			table_condition.rest(delta * speed)
		if not sweep_on:
			sweep_condition.rest(delta * speed)
	if _active.is_empty():
		return
	var finished: Array = []
	var stalled: StringName = &""
	# A contact fault can park the guard while this list is being walked.
	for motion: Dictionary in _active.duplicate():
		var swinging: bool = motion.action in [&"lower_guard", PARK_GUARD] and guard_travel.is_valid()
		var drop := swinging and _travel_limits.is_empty()
		var powered: bool = drive_load.is_valid() and motion.action in DRIVEN_ACTIONS
		var falling: bool = drop and motion.get("gravity", false)
		if paused and motion.pausable:
			motion.stalled_s = 0.0
			if not falling or motion.time >= motion.to:
				continue
		var from: float = motion["from"]
		var to: float = motion["to"]
		if not _travel_limits.is_empty() and to >= from:
			var key := "%s__%s" % [motion.component_id, motion.action]
			to = minf(to, _travel_limits.get(key, to))
		var direction: float = 1.0 if to >= from else -1.0
		var elapsed := delta * speed
		if swinging:
			var omega: float = motion.get("fall_speed", 0.0)
			var fall: Vector2 = linkage.drop(elapsed, motion.time, motion.to, omega) if linkage != null \
					else Linkage.drop(elapsed, motion.time, motion.to, omega)
			elapsed = to - float(motion.time) if fall.y == 0.0 and elapsed > 0.0 else maxf(0.0, fall.x - float(motion.time))
			motion.fall_speed = fall.y
		elif motion.action == &"recover_parked_guard":
			var up := Linkage.lift_guard(elapsed, motion.time, duration_of(motion.clips), motion.get("lift_speed", 0.0))
			elapsed = maxf(0.0, motion.time - up.x)
			motion.lift_speed = up.y
		elif motion.action in [&"jam_ts1", &"swing_on_jam", &"held_short", &"rise_home"]:
			# A shaft hung on a foreign object reaches a mechanical stop.
			# The spring and damper act on the remaining stroke. The table
			# has a lower natural frequency than the switch arms.
			var table: bool = motion.component_id == NexgenCycle.TABLE
			var travel := Linkage.actuator(motion, true, elapsed, 6.0 if table else 25.0)
			elapsed = maxf(0.0, absf(to - from) * travel - absf(motion.time - from))
		if powered:
			elapsed = _drive_step(motion, delta, from, to)
			# A supply loss after the return contact closed owes no more
			# edges. End at the measured pose. No drive can wait forever for
			# the last fraction of a clip with SM or A already satisfied.
			if elapsed == 0.0 and speed > 0.0 and motion.time > to * 0.5 and not motion.readings.is_empty() \
					and motion.readings.excursion > 20 and motion.readings.endpoint <= 20 \
					and not motion.get("backing", false) and motion.action != &"raise_waiting":
				to = motion.time
			# Only commanded standstill accumulates dwell. A slowed shaft,
			# coast during braking, or a pause breaks the interval.
			if not motion.get("backing", false) and speed > 0.0 and elapsed == 0.0 and to > motion.time and not motion.readings.is_empty():
				motion.stalled_s += delta
				var lifting: bool = motion.component_id == NexgenCycle.TABLE and motion.time > to * 0.60 and motion.readings.endpoint < motion.readings.excursion
				if lifting and shaft.powered and stroke_sample.is_valid() and motion.stalled_s >= 0.05 and not motion.get("lift_reported", false):
					motion.lift_reported = true
					stroke_sample.call(motion, false, true)
				elif motion.stalled_s >= STALL_DWELL_S - 1.0e-9:
					motion.stalled_s = 0.0
					if stroke_sample.is_valid():
						stroke_sample.call(motion, true)
					else:
						stalled = motion.component_id
				continue
			motion.stalled_s = 0.0
			motion.lift_reported = false
		var time: float = float(motion["time"]) + elapsed * direction
		var done: bool = (direction > 0.0 and time >= to) or (direction < 0.0 and time <= to)
		if done:
			time = to
		if drop:
			var proposed := time
			time = guard_travel.call(motion, proposed, delta)
			if time < proposed:
				motion.fall_speed = 0.0
			done = time >= to
			# A drop parked at its lower stop during isolation still owes
			# its completion edge to the cycle when the drive restarts.
			if not done and time == float(motion.time):
				continue
		# Subdivide by output shaft travel, including at accelerated speeds.
		# No step can jump over a 4% cam window. Stop on the first bad edge.
		var readings: Dictionary = motion.readings
		var live: bool = stroke_sample.is_valid() and not readings.is_empty() and to == motion.to and to > from
		var interval := minf(0.025, (to - from) * 0.01) if live else 0.05
		while true:
			var at := time if readings.is_empty() else move_toward(float(motion.time), time, interval)
			var substep := absf(at - motion.time) * delta / maxf(absf(elapsed), 0.000001)
			motion.time = at
			sample_stroke(motion, at, substep)
			if not readings.is_empty():
				readings.endpoint = stroke_position.call(motion.action)
				readings.excursion = maxi(readings.excursion, readings.endpoint)
			if live:
				stroke_sample.call(motion, false)
			if paused and motion.pausable:
				# A released guard can settle while isolated. Notify the
				# waiting cycle only after the controller accepts RUN.
				done = false
				if not falling:
					break
			if at == time:
				break
		if done and not bool(motion["hold"]):
			if powered:
				shaft.brake()
				condition_for(motion.component_id).rest(0.0)
			finished.append(motion)
	for motion: Dictionary in finished:
		_active.erase(motion)
	# A stop can release the guard. Defer until the motion list is stable.
	if stalled != &"":
		drive_stalled.emit(stalled)
	pose_applied.emit()
	for motion: Dictionary in finished:
		motion_finished.emit(motion["component_id"], motion["action"], motion.readings)


func _sample(clip_names: PackedStringArray, at: float, timing: Dictionary = {}, dt := 0.0) -> void:
	for key: String in clip_names:
		var clip: Dictionary = _clips[key]
		var schedule: Dictionary = timing.get(key, {})
		if not schedule.is_empty() and not tong_supply:
			continue
		var span: float = schedule.get("span", clip.period)
		var shaft_turn := clampf((at - schedule.get("offset", 0.0)) / maxf(0.00001, span), 0.0, 1.0)
		if schedule.get("reverse", false):
			shaft_turn = 1.0 - shaft_turn
		var verb := key.get_slice("__", 1)
		if verb == "sweep_once":
			_machine.sweep(shaft_turn)
		var displacement := _machine.travel(clip, verb, shaft_turn, dt, schedule.get("reverse", false))
		for joint: Dictionary in clip.tracks:
			_machine.apply_joint(joint, _rest[joint.node], clip.component_id, verb, displacement)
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
