extends Node
## Records what the simulation does, so a visual or interface change can be proved to leave it
## alone. Run it headless with a fixed step, once on the old project and once on the new one, then
## compare the two files with tools/compare_traces.py:
##
##   godot --headless --fixed-fps 120 --path godot res://tools/trace_simulation.tscn -- --out=trace.json
##
## The scenario is scripted and seeded. All four lanes run, two balls are thrown, a tool jams the
## 03/04 accelerator until the pair trips and is cleared, and a mechanic walks the service aisle,
## jumps, crouches and crawls. The file holds:
## - manifest: every collision body and joint (layers, masks, shapes, transforms, mass, inertia,
##   friction, restitution), the solver settings and the player's capsule;
## - motion: a SHA-256 per simulated second over the exact bits of every moving body's transform and
##   velocity, plus readable samples for locating a difference;
## - events: every simulation event on the EventBus with its tick, the machine state changes and
##   the four controller input logs;
## - cycles: when each pinsetter cycle started and ended.
## Nothing here changes the simulation. --seconds=N shortens the run, --manifest-only skips it and
## --timing runs the scenario without the recorder, to measure what a tick costs on its own.
## --loads-early puts back the pin loading order of the first releases (PinDeck.loads_early), whose
## trace must stay equal to the one recorded before that order was changed.
## --assistant fires the assistant's approved actions the whole time, on every part, contact and lane, and
## takes them back again. The trace must stay equal to the one of a run without them. With --assistant=still
## it only shows the marks and instruments of tools/assistant_marks.gd once, for measuring what they cost.

const HZ: int = 120
## Ticks between two actions of the assistant.
const ACTION_TICKS: int = 4
const SEED_VALUE: int = 4201
const MAIN: PackedScene = preload("res://scenes/bowling_center/main.tscn")
const Marks: GDScript = preload("res://tools/assistant_marks.gd")
## Bus signals that describe the interface, not the simulation.
const SKIPPED_SIGNALS: Array[StringName] = [
	&"clock_advanced", &"selection_changed", &"camera_target_changed", &"highlight_changed",
	&"assistant_answered", &"info_requested", &"repair_step_requested", &"doc_reference_requested",
	&"demonstration_requested", &"tool_changed", &"observation_made",
]

var hall: BowlingCenter = null
var lanes: LaneController = null
var service: AcceleratorJam = null
var tool: RigidBody3D = null
var tick: int = -HZ
var seconds: int = 75
var manifest_only: bool = false
var timing_only: bool = false
var with_assistant: bool = false
var marks_stand: bool = false
## How often each approved action was shown.
var shown: Dictionary[String, int] = {}
var out_path: String = "trace.json"
## The first delivery's power. Any other value than 0.75 is the negative control: the digest must move.
var power: float = 0.75
var problems: PackedStringArray = PackedStringArray()
var events: Array = []
var cycles: Array = []
var motion: Array[Dictionary] = []
var contacts: int = 0
var player_path: Array = []
var _start_place: Vector3 = Vector3.ZERO
var _manifest: Dictionary = {}
var _hash: HashingContext = null
var _was_running: Array[bool] = [false, false, false, false]
var _movers: Array[Node3D] = []
var _started_us: int = 0
var _tick_us: PackedInt64Array = PackedInt64Array()
var _previous_us: int = 0


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out_path = arg.trim_prefix("--out=")
		elif arg.begins_with("--seconds="):
			seconds = int(arg.trim_prefix("--seconds="))
		elif arg.begins_with("--power="):
			power = float(arg.trim_prefix("--power="))
		elif arg == "--manifest-only":
			manifest_only = true
		elif arg == "--timing":
			timing_only = true
		elif arg == "--loads-early":
			PinDeck.loads_early = true
		elif arg.begins_with("--assistant"):
			with_assistant = true
			marks_stand = arg == "--assistant=still"
	process_physics_priority = 100000
	seed(SEED_VALUE)
	Config.set_game_mode(Config.MODE_SANDBOX)
	Config.rng_seed = SEED_VALUE
	hall = MAIN.instantiate() as BowlingCenter
	add_child(hall)
	UiRoot.find(get_tree()).close_all()
	lanes = hall.lane.controller
	lanes.configure_probabilities(FaultProfiles.factory(FaultProfiles.CUSTOM), SEED_VALUE)
	service = lanes.service_for(3)
	_start_place = hall.services.player.global_position
	_manifest = {"bodies": PackedStringArray(), "joints": PackedStringArray()} if timing_only else _build_manifest()
	if manifest_only:
		_report()
		return
	if not timing_only:
		_listen()
	for node: Node in hall.find_children("*", "CollisionObject3D", true, false):
		if node is AnimatableBody3D or node is RigidBody3D or node is CharacterBody3D:
			_movers.append(node as Node3D)
	_hash = HashingContext.new()
	_hash.start(HashingContext.HASH_SHA256)
	_started_us = Time.get_ticks_usec()


# --- the static part ------------------------------------------------------------------------------

static func _round(value: float) -> float:
	return snappedf(value, 0.000001)


static func _vec(v: Vector3) -> Array:
	return [_round(v.x), _round(v.y), _round(v.z)]


static func _xform(t: Transform3D) -> Array:
	return _vec(t.basis.x) + _vec(t.basis.y) + _vec(t.basis.z) + _vec(t.origin)


static func _digest(bytes: PackedByteArray) -> String:
	var context: HashingContext = HashingContext.new()
	context.start(HashingContext.HASH_SHA256)
	if not bytes.is_empty():
		context.update(bytes)
	return context.finish().hex_encode().left(16)


static func _shape(shape: Shape3D) -> Dictionary:
	var info: Dictionary = {"type": shape.get_class(), "margin": _round(shape.margin)}
	if shape is BoxShape3D:
		info["size"] = _vec((shape as BoxShape3D).size)
	elif shape is SphereShape3D:
		info["radius"] = _round((shape as SphereShape3D).radius)
	elif shape is CapsuleShape3D:
		info["radius"] = _round((shape as CapsuleShape3D).radius)
		info["height"] = _round((shape as CapsuleShape3D).height)
	elif shape is CylinderShape3D:
		info["radius"] = _round((shape as CylinderShape3D).radius)
		info["height"] = _round((shape as CylinderShape3D).height)
	elif shape is ConvexPolygonShape3D:
		var points: PackedVector3Array = (shape as ConvexPolygonShape3D).points
		info["points"] = points.size()
		info["digest"] = _digest(points.to_byte_array())
	elif shape is ConcavePolygonShape3D:
		var faces: PackedVector3Array = (shape as ConcavePolygonShape3D).get_faces()
		info["faces"] = faces.size()
		info["digest"] = _digest(faces.to_byte_array())
	return info


func _body(node: CollisionObject3D) -> Dictionary:
	var info: Dictionary = {
		"class": node.get_class(),
		"layer": node.collision_layer,
		"mask": node.collision_mask,
		"at": _xform(node.global_transform),
		"shapes": [],
	}
	var physics: PhysicsMaterial = null
	if node is StaticBody3D:
		physics = (node as StaticBody3D).physics_material_override
	elif node is RigidBody3D:
		var rigid: RigidBody3D = node as RigidBody3D
		physics = rigid.physics_material_override
		info["mass"] = _round(rigid.mass)
		info["inertia"] = _vec(rigid.inertia)
		info["center_of_mass"] = _vec(rigid.center_of_mass)
		info["gravity_scale"] = _round(rigid.gravity_scale)
		info["damp"] = [_round(rigid.linear_damp), _round(rigid.angular_damp)]
		info["ccd"] = rigid.continuous_cd
		info["freeze"] = [rigid.freeze, rigid.freeze_mode]
	if physics != null:
		info["friction"] = _round(physics.friction)
		info["bounce"] = _round(physics.bounce)
		info["rough"] = physics.rough
		info["absorbent"] = physics.absorbent
	for owner_id: int in node.get_shape_owners():
		for index: int in node.shape_owner_get_shape_count(owner_id):
			var shape: Dictionary = _shape(node.shape_owner_get_shape(owner_id, index))
			shape["at"] = _xform(node.shape_owner_get_transform(owner_id))
			shape["disabled"] = node.is_shape_owner_disabled(owner_id)
			(info["shapes"] as Array).append(shape)
	return info


func _build_manifest() -> Dictionary:
	var bodies: PackedStringArray = PackedStringArray()
	var classes: Dictionary = {}
	for node: Node in hall.find_children("*", "CollisionObject3D", true, false):
		bodies.append(JSON.stringify(_body(node as CollisionObject3D), "", true))
		classes[node.get_class()] = int(classes.get(node.get_class(), 0)) + 1
	bodies.sort()
	var joints: PackedStringArray = PackedStringArray()
	for node: Node in hall.find_children("*", "Joint3D", true, false):
		var values: Dictionary = {"class": node.get_class()}
		for property: Dictionary in node.get_property_list():
			var key: String = str(property["name"])
			if int(property["usage"]) & PROPERTY_USAGE_STORAGE and not key in ["node_a", "node_b", "script", "name"]:
				values[key] = var_to_str(node.get(key))
		joints.append(JSON.stringify(values, "", true))
	joints.sort()
	var settings: Dictionary = {}
	for property: Dictionary in ProjectSettings.get_property_list():
		var key: String = str(property["name"])
		if key.begins_with("physics/") or key.begins_with("threading/"):
			settings[key] = var_to_str(ProjectSettings.get_setting(key))
	return {
		"counts": classes,
		"bodies": bodies,
		"joints": joints,
		"physics_settings": settings,
		"ticks_per_second": Engine.physics_ticks_per_second,
		"player": {"radius": PlayerController.CAPSULE_RADIUS, "height": PlayerController.CAPSULE_HEIGHT,
			"walk": PlayerController.WALK_SPEED, "sprint": PlayerController.SPRINT_SPEED},
	}


# --- the run --------------------------------------------------------------------------------------

func _listen() -> void:
	for info: Dictionary in EventBus.get_script().get_script_signal_list():
		var signal_name: StringName = StringName(str(info["name"]))
		if SKIPPED_SIGNALS.has(signal_name):
			continue
		var count: int = (info["args"] as Array).size()
		EventBus.connect(signal_name, _note.bind(signal_name) if count == 0 else _recorder(signal_name, count))
	lanes.machine_phase_changed.connect(func(number: int, from_state: StringName, to_state: StringName) -> void: _note_args(&"machine_phase", [number, from_state, to_state]))
	lanes.machine_fault_raised.connect(func(number: int, code: String) -> void: _note_args(&"machine_fault", [number, code]))


func _recorder(signal_name: StringName, count: int) -> Callable:
	match count:
		1: return func(a: Variant) -> void: _note_args(signal_name, [a])
		2: return func(a: Variant, b: Variant) -> void: _note_args(signal_name, [a, b])
		3: return func(a: Variant, b: Variant, c: Variant) -> void: _note_args(signal_name, [a, b, c])
		4: return func(a: Variant, b: Variant, c: Variant, d: Variant) -> void: _note_args(signal_name, [a, b, c, d])
		5: return func(a: Variant, b: Variant, c: Variant, d: Variant, e: Variant) -> void: _note_args(signal_name, [a, b, c, d, e])
	return func(a: Variant, b: Variant, c: Variant, d: Variant, e: Variant, f: Variant) -> void: _note_args(signal_name, [a, b, c, d, e, f])


func _note(signal_name: StringName) -> void:
	_note_args(signal_name, [])


func _note_args(signal_name: StringName, args: Array) -> void:
	events.append([tick, String(signal_name), var_to_str(args)])


func _check(condition: bool, reason: String) -> void:
	if not condition:
		problems.append("tick %d: %s" % [tick, reason])


func _physics_process(_delta: float) -> void:
	if manifest_only or _hash == null:
		return
	if tick >= 0:
		var now: int = Time.get_ticks_usec()
		if tick > 0:
			_tick_us.append(now - _previous_us)
		_previous_us = now
		_script_step()
		if with_assistant and tick % ACTION_TICKS == 0:
			_use_assistant(tick / ACTION_TICKS)
		if not timing_only:
			_record()
			if tick > 0 and tick % HZ == 0:
				_close_second()
		if tick >= seconds * HZ:
			_report()
			return
	tick += 1


func _record() -> void:
	var bits: PackedFloat32Array = PackedFloat32Array()
	for node: Node3D in _movers:
		if not is_instance_valid(node) or not node.is_inside_tree():
			bits.append(-1.0)
			continue
		var t: Transform3D = node.global_transform
		bits.append_array([t.origin.x, t.origin.y, t.origin.z, t.basis.x.x, t.basis.x.y, t.basis.x.z, t.basis.y.x, t.basis.y.y, t.basis.y.z])
		var rigid: RigidBody3D = node as RigidBody3D
		if rigid != null:
			bits.append_array([rigid.linear_velocity.x, rigid.linear_velocity.y, rigid.linear_velocity.z,
				rigid.angular_velocity.x, rigid.angular_velocity.y, rigid.angular_velocity.z])
			contacts += rigid.get_contact_count()
	_hash.update(bits.to_byte_array())
	for index: int in hall.lane.cycles.size():
		var running: bool = hall.lane.cycles[index].running
		if running != _was_running[index]:
			_was_running[index] = running
			cycles.append([tick, index + 1, "start" if running else "end"])


func _close_second() -> void:
	var sample: Array = []
	for view: PinsetterView in hall.lane.views:
		for index: int in [0, 6, 13]:
			var pin: Pin = view.deck.pins[index]
			sample.append(_vec(pin.global_position) if is_instance_valid(pin) else null)
	sample.append(_vec(hall.lane.ball.global_position))
	motion.append({"second": tick / HZ, "digest": _hash.finish().hex_encode(), "contacts": contacts, "sample": sample})
	_hash = HashingContext.new()
	_hash.start(HashingContext.HASH_SHA256)
	var player: PlayerController = hall.services.player
	player_path.append(_vec(player.global_position))


## One more approved action, and the one of a second ago is taken back. Every five seconds all of them are,
## and the panel closes or opens. In 75 s each part of the registry is marked several times.
func _use_assistant(step: int) -> void:
	var panel: AssistantPanel = UiRoot.find(get_tree()).panel("assistant_panel") as AssistantPanel
	var actions: AssistantActions = hall.actions
	if marks_stand:
		if step == 0:
			panel.set_expanded(true)
			for action: Dictionary in Marks.wanted():
				if actions.show_action(action, 1, "").is_empty():
					shown[action["name"]] = shown.get(action["name"], 0) + 1
		return
	if step % (5 * HZ / ACTION_TICKS) == 0:
		actions.take_back_all()
		panel.set_expanded(not panel.is_expanded())
	for which: int in [step, step - HZ / ACTION_TICKS]:
		if which < 0:
			continue
		var action: Dictionary = _action(which)
		if which != step:
			actions.take_back(action, 1)
		elif actions.show_action(action, 1, "").is_empty():
			shown[action["name"]] = shown.get(action["name"], 0) + 1


func _action(step: int) -> Dictionary:
	var names: Array = AssistantActions.ACTIONS.keys()
	var name_: String = names[step % names.size()]
	var round_: int = step / names.size()
	var parts: Array = Config.core_data().components.keys()
	var contacts: Array = lanes.sensor_readings(1).keys()
	var arguments: Dictionary = {}
	for argument: String in AssistantActions.ACTIONS[name_]:
		match str(AssistantActions.ACTIONS[name_][argument]):
			"lane":
				arguments[argument] = 1 + round_ % 4
			"part":
				arguments[argument] = str(parts[round_ % parts.size()])
			"sensor":
				arguments[argument] = str(contacts[round_ % contacts.size()])
			"document":
				arguments[argument] = "bb_om_47_902005_gbr"
			"page":
				arguments[argument] = str(4 + round_ % 57)
	return {"name": name_, "arguments": arguments}


func _toggle_pair() -> void:
	for number: int in [3, 4]:
		var reason: String = hall.controls.operate(ComponentRegistry.mounted_id(OperatorControls.STOP_RUN, number))
		_check(reason.is_empty(), "STOP/RUN %d: %s" % [number, reason])


func _clear_jam() -> void:
	_check(service._wedged == tool, "the dropped tool is not the obstruction")
	_toggle_pair()
	var player: PlayerController = hall.services.player
	_check(player.set_role(PlayerController.ROLE_MECHANIC).is_empty(), "mechanic role refused")
	var interaction: InteractionSystem = hall.services.interaction
	_check(interaction.select(ComponentRegistry.mounted_id(AcceleratorJam.ASSEMBLY, 3)), "selection failed")
	var result: InteractionResult = interaction.perform(AcceleratorJam.CLEAR)
	_check(result.allowed and hall.services.hand.held == tool, "tool removal failed: " + result.reason)


func _hold(action: StringName, down: bool) -> void:
	if down:
		Input.action_press(action)
	else:
		Input.action_release(action)


## One scripted scenario; every step is tied to a tick.
func _script_step() -> void:
	var player: PlayerController = hall.services.player
	var aisle: ServiceAisle = CenterBuilding.find(get_tree()).aisle
	match tick:
		0:
			_check(hall.lane.bowler.throw_ball(power), "first delivery refused")
			for number: int in [2, 3, 4]:
				_check(hall.lane.request_set(number).is_empty(), "SET %d refused" % number)
			_check(hall.lane.ball_return.feed_spare(4), "lane 04 feed refused")
		12 * HZ:
			tool = StuckObject.build_debris("tool")
			hall.lane.add_child(tool)
			tool.global_transform = Transform3D(Basis(Vector3.UP, 0.90), service._drum + Vector3.BACK * 0.32)
		18 * HZ:
			_clear_jam()
		19 * HZ:
			_check(hall.services.hand.drop(), "tool still held")
		20 * HZ:
			# The mechanic's walk: down the aisle ramp into the machine room.
			var x: float = (aisle.outer_x + aisle.inner_x) * 0.5
			player.global_position = Vector3(x, aisle.floor_height_at(2.0) + 0.02, 2.0)
			player.velocity = Vector3.ZERO
			player.set_look(0.0, 0.0)
			_hold(&"move_forward", true)
			_hold(&"sprint", true)
		25 * HZ:
			_hold(&"sprint", false)
			_hold(&"jump", true)
		25 * HZ + 6:
			_hold(&"jump", false)
		27 * HZ:
			_hold(&"move_forward", false)
			_hold(&"crouch", true)
		27 * HZ + 6:
			_hold(&"crouch", false)
			_hold(&"move_left", true)
		29 * HZ:
			_hold(&"move_left", false)
			_hold(&"crouch", true)
		29 * HZ + 6:
			_hold(&"crouch", false)
			_hold(&"move_back", true)
		31 * HZ:
			_hold(&"move_back", false)
			_hold(&"crouch", true)
		31 * HZ + 6:
			_hold(&"crouch", false)
		33 * HZ:
			# Back on the approach, where the player bowls from.
			player.global_position = _start_place
			player.velocity = Vector3.ZERO
		33 * HZ + 12:
			_check(player.set_role(PlayerController.ROLE_BOWLER).is_empty(), "bowler role refused")
		35 * HZ:
			_toggle_pair()
			for number: int in [3, 4]:
				_check(lanes.request_restart(number), "restart %d refused" % number)
		36 * HZ:
			_check(hall.lane.ball_return.feed_spare(3), "lane 03 feed refused")
		60 * HZ:
			_check(hall.lane.bowler.throw_ball(0.75), "second delivery refused")


func _report() -> void:
	var logs: Dictionary = {}
	var final_state: Dictionary = {}
	var stats: Dictionary = {}
	if not manifest_only:
		for number: int in range(1, 5):
			var machine: LaneSimulation = lanes.machine(number)
			var text: String = var_to_str(machine.event_log)
			logs[str(number)] = {"entries": machine.event_log.size(), "digest": _digest(text.to_utf8_buffer())}
			var view: PinsetterView = hall.lane.views[number - 1]
			final_state[str(number)] = {"state": String(lanes.machine_state(number)), "code": lanes.displayed_code(number),
				"standing": view.deck.standing_mask(), "loaded": view.deck.loaded_count(), "ec": view.elevator.pulses_sent,
				"shark": view.shark.pins_passed}
		_tick_us.sort()
		var total: int = 0
		for value: int in _tick_us:
			total += value
		var count: int = maxi(1, _tick_us.size())
		stats = {"ticks": count, "mean_us": float(total) / count, "p50_us": _tick_us[count / 2],
			"p95_us": _tick_us[count * 95 / 100], "p99_us": _tick_us[count * 99 / 100],
			"wall_s": (Time.get_ticks_usec() - _started_us) / 1000000.0}
	if timing_only:
		print("GS_TRACE ", JSON.stringify({"problems": problems, "timing": stats}))
		set_physics_process(false)
		get_tree().quit(0)
		return
	var payload: Dictionary = {
		"seed": SEED_VALUE, "seconds": seconds, "power": power, "movers": _movers.size(), "manifest": _manifest, "motion": motion, "events": events,
		"cycles": cycles, "logs": logs, "final": final_state, "player_path": player_path,
		"problems": problems, "timing": stats, "assistant": shown,
	}
	var file: FileAccess = FileAccess.open(out_path, FileAccess.WRITE)
	if file == null:
		push_error("Cannot write %s" % out_path)
		get_tree().quit(2)
		return
	file.store_string(JSON.stringify(payload, "", true))
	file.close()
	print("GS_TRACE ", JSON.stringify({"out": out_path, "movers": _movers.size(), "bodies": (_manifest["bodies"] as PackedStringArray).size(),
		"joints": (_manifest["joints"] as PackedStringArray).size(), "events": events.size(), "cycles": cycles.size(),
		"problems": problems, "timing": stats, "assistant": shown}))
	set_physics_process(false)
	get_tree().quit(0)
