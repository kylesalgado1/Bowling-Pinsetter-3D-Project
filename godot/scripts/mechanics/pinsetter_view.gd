class_name PinsetterView
extends Node3D
## The GS pinsetter in the scene (SPEC section 6): binds the imported GLB to the component
## registry and the core's component state, and drives its documented motions.
##
## - Instances assets/models/pinsetter.glb (it also holds the Nexgen controller; Track 2 asset
##   manifest) and registers every node by component_id (ComponentRegistry).
## - Turns the collision bodies of every animated part into AnimatableBody3D so moving parts push
##   pins (a moved StaticBody3D does not), then drives motions with a MotionDriver.
## - Shows the physical state the core holds as root conditions: a stuck object in the table
##   (table.swing_shaft obstruction) holds the swing shaft off horizontal with the J1 jam clips
##   (GS-TS p.6-12 J1 item 1); the TS1 jam mechanism out of adjustment sits the actuator arm high
##   (item 2). The poses follow component_state_changed; the readings follow the poses (TS1 from
##   the arm's lift, Ts1JamSensor), and the core derives the code from the readings.
## - Pauses pausable motions while the machine is stopped (p.6-3: the CPU stops the pinsetter).

signal motion_completed_local(component_id: StringName, action: StringName)
## Emitted first in reset_from_core, before any motion is cleared: the cycle drops itself here, so
## no coroutine of the old cycle can resume on the reset's pose_applied (PinsetterCycle.setup).
signal reset_started()

const ASSET: String = "pinsetter"
const GLB_PATH: String = "res://assets/models/pinsetter.glb"
const SIDECAR_PATH: String = "res://assets/models/pinsetter.components.json"
const SWING_SHAFT: StringName = &"table.swing_shaft"
const TS1_MECHANISM: StringName = &"table.ts1_mechanism"
## J1 jam clips: the shaft stands at 3 degrees from frame 11 to 26 of 36 (30 fps) (assets/README.md
## "J1 (TS1 Jam)"; angle and timing gameplay_assumption). The arm's lift varies inside that hold and
## reaches the TS1 make point only near its start, so the jam is held at the clip time of the
## arm's highest lift, found when the view is built (jam_hold_time). This is the fallback.
const JAM_HOLD_FALLBACK: float = 11.0 / 30.0
## Search window for the highest lift: the clip's hold (frames 11 to 26).
const JAM_HOLD_WINDOW: Vector2 = Vector2(10.0 / 30.0, 26.0 / 30.0)
## The motions the scene reports to the core as motion_completed (machine events, SPEC section 8):
## the cycle motions only. The jam pose is the visible result of a stuck object, not a commanded
## motion, so it is never reported.
const REPORTED_MOTIONS: PackedStringArray = [
	"table.assembly__lower_to_set", "table.assembly__respot", "table.assembly__lower_to_detect",
	"sweep.assembly__lower_guard", "sweep.assembly__sweep_once", "sweep.assembly__raise_waiting",
]

var driver: MotionDriver = null
var ts1: Ts1JamSensor = null
var glb_root: Node3D = null
var jammed: bool = false
## Clip time at which a stuck object holds the swing shaft (the arm's highest lift).
var jam_hold_time: float = JAM_HOLD_FALLBACK
var ts1_misadjusted: bool = false

var _arm: Node3D = null
var _arm_rest: Transform3D = Transform3D.IDENTITY
var _stuck_object: Node3D = null
## Sweep collision bodies -> their last global z (see _update_sweep_contact).
var _sweep_bodies: Dictionary = {}
## machine state id -> kind ("operating", "stopped", ...), from data/machine_states.json.
var _state_kind: Dictionary = {}


func _ready() -> void:
	var packed: PackedScene = load(GLB_PATH) as PackedScene
	glb_root = packed.instantiate() as Node3D
	add_child(glb_root)
	var sidecar: Dictionary = _read_json(SIDECAR_PATH)
	var player: AnimationPlayer = glb_root.find_children("*", "AnimationPlayer", true, false)[0] as AnimationPlayer
	driver = MotionDriver.new()
	driver.name = "MotionDriver"
	add_child(driver)
	driver.setup(glb_root, player, sidecar)
	ComponentRegistry.register_scene(glb_root, ASSET)
	_bind_mirrors()
	# After registration and mirrors: every animated node is known; the swap copies the metadata.
	_swap_moving_bodies()
	_move_table_to_layer()
	_collect_sweep_bodies()
	_arm = ComponentRegistry.node_of(Ts1JamSensor.ARM_ID)
	_arm_rest = driver.rest_transform(_arm) if _arm != null else Transform3D.IDENTITY
	ts1 = Ts1JamSensor.new()
	ts1.setup(_arm, _arm_rest.origin.y, ComponentRegistry.pivot_of(Ts1JamSensor.ARM_ID))
	# Before pose_applied is connected: scanning the clip must not report the switch.
	jam_hold_time = _find_jam_hold_time()
	for state: Variant in Config.core_data().machine.get("states", []):
		var entry: Dictionary = state
		_state_kind[str(entry["state_id"])] = str(entry.get("kind", ""))
	driver.motion_finished.connect(_on_motion_finished)
	driver.pose_applied.connect(_on_pose_applied)
	EventBus.component_state_changed.connect(_on_component_state_changed)
	EventBus.machine_state_changed.connect(_on_machine_state_changed)
	EventBus.lane_reset.connect(reset_from_core)
	sync_from_core.call_deferred()


## True when the machine state lets the pinsetter move (running phases and diagnostics cycling).
func machine_moves(state: StringName) -> bool:
	var kind: String = str(_state_kind.get(String(state), ""))
	return kind == "operating" or kind == "diagnostic"


## A new lane or a loaded save: the machine back at home, then the core's conditions shown again.
func reset_from_core() -> void:
	reset_started.emit()
	jammed = false
	ts1_misadjusted = false
	_show_stuck_object("none")
	driver.reset_to_rest()
	_restore_sweep_contact()
	sync_from_core()


## Re-reads the core: poses, pause and the TS1 report.
func sync_from_core() -> void:
	var lane: LaneController = LaneController.find(get_tree())
	if lane == null or lane.physical_field(SWING_SHAFT, ComponentStore.FIELD_OBSTRUCTION) == null:
		return
	driver.paused = not machine_moves(lane.machine_state())
	ts1.last_reported = lane.reported_switch(Ts1JamSensor.SWITCH_ID)
	var obstruction: String = str(lane.physical_field(SWING_SHAFT, ComponentStore.FIELD_OBSTRUCTION))
	var mechanical: String = str(lane.physical_field(TS1_MECHANISM, ComponentStore.FIELD_MECHANICAL))
	_set_jam(obstruction != "none", obstruction, true)
	_set_misadjusted(mechanical == "out_of_adjustment")
	ts1.update()


func _on_component_state_changed(id: StringName, field: StringName, value: Variant) -> void:
	if id == SWING_SHAFT and field == ComponentStore.FIELD_OBSTRUCTION:
		_set_jam(str(value) != "none", str(value), false)
	elif id == TS1_MECHANISM and field == ComponentStore.FIELD_MECHANICAL:
		_set_misadjusted(str(value) == "out_of_adjustment")
		ts1.update()


func _on_machine_state_changed(_from_state: StringName, to_state: StringName) -> void:
	driver.paused = not machine_moves(to_state)


## The core hears a motion first: a fault it raises on motion_completed stops the machine (and
## pauses the driver) before the cycle starts its next motion from motion_completed_local.
func _on_motion_finished(component_id: StringName, action: StringName) -> void:
	if component_id == &"sweep.assembly":
		_restore_sweep_contact()
	if REPORTED_MOTIONS.has("%s__%s" % [component_id, action]):
		EventBus.motion_completed.emit(component_id, action)
	motion_completed_local.emit(component_id, action)


func _on_pose_applied() -> void:
	_update_sweep_contact()
	if ts1_misadjusted and not jammed and _arm != null:
		_arm.position.y = _arm_rest.origin.y + ts1.makes_switch_at_m
	ts1.update()


## J1 item 1 (p.6-12): a pin, broken part or tool stuck in the table holds the rear swing shaft
## off horizontal, its roller lifts the TS1 actuator arm and makes the switch. Clearing it lets
## the shaft return (the rest of the jam clips) and the arm drops.
func _set_jam(on: bool, obstruction: String, instant: bool) -> void:
	if on == jammed:
		_show_stuck_object(obstruction if on else "none")
		return
	jammed = on
	_show_stuck_object(obstruction if on else "none")
	if on:
		driver.release(SWING_SHAFT, &"jam_ts1")
		driver.play(SWING_SHAFT, &"jam_ts1", PackedStringArray(), jam_hold_time if instant else 0.0, jam_hold_time, true, false)
	else:
		driver.release(SWING_SHAFT, &"jam_ts1")
		if instant:
			for clip: String in driver.clips_of_motion(SWING_SHAFT, &"jam_ts1"):
				driver.pose(PackedStringArray([clip]), 0.0)
		else:
			driver.play(SWING_SHAFT, &"jam_ts1", PackedStringArray(), jam_hold_time, -1.0, false, false)


## J1 item 2 (p.6-12): the TS1 jam mechanism out of adjustment makes the switch with the shafts
## in their normal rotation. Shown as the arm set high on its slide, at the lift that makes the
## switch (offset within the arm's recorded travel, -0.020 to 0.009 m; gameplay_assumption).
## The time in the jam clip's hold where the TS1 arm is lifted highest. A jammed shaft must keep
## TS1 made (p.6-12 J1 item 1), so an error is logged if even that lift misses the make point.
func _find_jam_hold_time() -> float:
	var clips: PackedStringArray = driver.clips_of_motion(SWING_SHAFT, &"jam_ts1")
	if clips.is_empty() or _arm == null:
		push_error("PinsetterView: no J1 jam clip or TS1 arm; jam hold uses the fallback time")
		return JAM_HOLD_FALLBACK
	var best_time: float = JAM_HOLD_FALLBACK
	var best_lift: float = -INF
	var t: float = JAM_HOLD_WINDOW.x
	while t <= JAM_HOLD_WINDOW.y + 0.0001:
		driver.pose(clips, t)
		var lift: float = ts1.lift()
		if lift > best_lift:
			best_lift = lift
			best_time = t
		t += 1.0 / 240.0
	driver.reset_to_rest()
	if best_lift < ts1.makes_switch_at_m - Ts1JamSensor.EPSILON_M:
		push_error("PinsetterView: the J1 jam clip lifts the TS1 arm %.5f m, below the make point %.5f m" % [best_lift, ts1.makes_switch_at_m])
	return best_time


func _set_misadjusted(on: bool) -> void:
	ts1_misadjusted = on
	if _arm == null or jammed:
		return
	_arm.position.y = _arm_rest.origin.y + (ts1.makes_switch_at_m if on else 0.0)


## The stuck object itself, visible in the table at the rear swing shaft (gameplay_assumption: its
## exact place and shape; the manual names only "a pin, broken part or tool"). It belongs to
## table.swing_shaft for selection, so removing it is the clear_obstruction interaction.
func _show_stuck_object(kind: String) -> void:
	if _stuck_object != null:
		_stuck_object.queue_free()
		_stuck_object = null
	if kind == "none" or kind.is_empty():
		return
	var shaft: Node3D = ComponentRegistry.node_of(SWING_SHAFT)
	if shaft == null:
		return
	_stuck_object = StuckObject.build(kind)
	_stuck_object.set_meta(ComponentRegistry.META_COMPONENT, String(SWING_SHAFT))
	shaft.add_child(_stuck_object)


func _swap_moving_bodies() -> void:
	var seen: Dictionary = {}
	for node: Node3D in driver.animated_nodes():
		for body: Node in node.find_children("*", "StaticBody3D", true, false):
			seen[body] = true
	for body: Variant in seen:
		_to_animatable(body as StaticBody3D)


func _collect_sweep_bodies() -> void:
	var sweep: Node3D = ComponentRegistry.node_of(&"sweep.assembly")
	if sweep == null:
		push_error("PinsetterView: sweep.assembly not registered")
		return
	for body: Node in sweep.find_children("*", "CollisionObject3D", true, false):
		_sweep_bodies[body] = (body as Node3D).global_position.z
	_solidify_board()


## The sweep board's GLB collider is a one-sided trimesh shell: a lying pin that gets past its
## lower edge passes through it from behind and is left on the deck. The board pushes pins as the
## solid it is: its collider becomes the convex hull of the same faces (Track 2 geometry, no new
## shape; gameplay_assumption that the hull's filled concavity never holds a pin).
func _solidify_board() -> void:
	var board: Node3D = ComponentRegistry.node_of(&"sweep.board")
	if board == null:
		push_error("PinsetterView: sweep.board not registered")
		return
	for shape_node: Node in board.find_children("*", "CollisionShape3D", true, false):
		var holder: CollisionShape3D = shape_node as CollisionShape3D
		var concave: ConcavePolygonShape3D = holder.shape as ConcavePolygonShape3D
		if concave == null:
			continue
		var hull: ConvexPolygonShape3D = ConvexPolygonShape3D.new()
		hull.points = concave.get_faces()
		holder.shape = hull


## The sweep pushes pins toward the pit on its back stroke. On the return stroke toward the foul
## line its parts pass over the pit and the pit edge, where the deadwood it pushed now lies; a
## sweep collider moving forward would throw those pins back down the lane. gameplay_assumption:
## a sweep part travelling toward the foul line does not touch pins (it is on the TABLE layer for
## that frame; the GLB's simplified colliders cannot ride over them as the real parts do).
func _update_sweep_contact() -> void:
	for body: Variant in _sweep_bodies:
		var node: CollisionObject3D = body as CollisionObject3D
		if not is_instance_valid(node):
			continue
		var z: float = node.global_position.z
		var forward: bool = z > float(_sweep_bodies[body]) + 0.0001
		_sweep_bodies[body] = z
		node.collision_layer = PhysicsLayers.TABLE if forward else PhysicsLayers.WORLD


## A sweep at rest touches pins again (the guard stops pins and the ball).
func _restore_sweep_contact() -> void:
	for body: Variant in _sweep_bodies:
		var node: CollisionObject3D = body as CollisionObject3D
		if is_instance_valid(node):
			node.collision_layer = PhysicsLayers.WORLD
			_sweep_bodies[body] = node.global_position.z


func _move_table_to_layer() -> void:
	var table: Node3D = ComponentRegistry.node_of(&"table.assembly")
	if table == null:
		push_error("PinsetterView: table.assembly not registered")
		return
	for body: Node in table.find_children("*", "CollisionObject3D", true, false):
		(body as CollisionObject3D).collision_layer = PhysicsLayers.TABLE


static func _to_animatable(body: StaticBody3D) -> AnimatableBody3D:
	var replacement: AnimatableBody3D = AnimatableBody3D.new()
	replacement.sync_to_physics = false
	replacement.name = body.name
	replacement.transform = body.transform
	replacement.collision_layer = body.collision_layer
	replacement.collision_mask = body.collision_mask
	for meta: StringName in body.get_meta_list():
		replacement.set_meta(meta, body.get_meta(meta))
	for child: Node in body.get_children():
		body.remove_child(child)
		replacement.add_child(child)
	var parent: Node = body.get_parent()
	var index: int = body.get_index()
	parent.remove_child(body)
	body.free()
	parent.add_child(replacement)
	parent.move_child(replacement, index)
	return replacement


func _bind_mirrors() -> void:
	var record: Dictionary = ComponentRegistry.build_record(ASSET)
	var pivots: Dictionary = record.get("pivots", {})
	for id: Variant in pivots:
		var pivot: Dictionary = pivots[id]
		var mirror: Variant = pivot.get("mirror")
		if not (mirror is Dictionary):
			continue
		var owner_node: Node3D = ComponentRegistry.node_of(StringName(str(id)))
		if owner_node == null:
			continue
		var mirror_node: Node3D = null
		for sibling: Node in owner_node.get_parent().get_children():
			if sibling.get_meta(ComponentRegistry.META_ROLE, &"") == ComponentRegistry.ROLE_MIRROR and str(sibling.get_meta(ComponentRegistry.META_COMPONENT, "")) == str(id):
				mirror_node = sibling as Node3D
		if mirror_node == null:
			push_error("PinsetterView: mirror arm of %s not found" % id)
			continue
		var axis_values: Array = pivot.get("axis_vector", [0.0, 0.0, 1.0])
		# Blender (x, y, z) arrives in Godot as (x, z, -y) (ASSET_CONTRACT section 2).
		var axis: Vector3 = Vector3(float(axis_values[0]), float(axis_values[2]), -float(axis_values[1]))
		driver.add_mirror(owner_node, mirror_node, axis, float((mirror as Dictionary).get("factor", -1.0)))


static func _read_json(path: String) -> Dictionary:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if parsed is Dictionary else {}
