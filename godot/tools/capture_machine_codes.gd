extends Node
## Captures of the EL / EJ / BA machine conditions and the removable ladder (agent B's views;
## capture_views.gd is the game's own set). Run:
##   Godot --path godot --resolution 1280x720 res://tools/capture_machine_codes.tscn -- <outdir>
## Each view loads a fresh main scene, forces a variant on a real delivery, applies the core's
## repair steps where the view needs them (sandbox interactions, the same validator), and shoots
## from a free camera. Nothing is posed by hand: every condition is the core's.

const MAIN: String = "res://scenes/bowling_center/main.tscn"

var _out: String = ""
var _center: BowlingCenter = null
var _camera: Camera3D = null


func _ready() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	_out = args[0] if args.size() > 0 else OS.get_user_data_dir().path_join("captures_machine_codes")
	DirAccess.make_dir_recursive_absolute(_out)
	_run.call_deferred()


func _run() -> void:
	# EJ: pin at the top bracket, guard off (locked out), seen through the open back of the elevator.
	await _fresh()
	await _force("EJ", "pin_at_top_bracket")
	await _until(func() -> bool: return _lane().displayed_code() == "EJ", 10.0)
	_isolate_and_lock_out()
	_do(&"elevator.rear_guard", &"remove")
	await _seconds(1.0)
	await _shot("ej_pin_top_bracket_from_rear", Vector3(-0.05, 1.55, -21.2), Vector3(0.0, 1.42, -20.13))
	await _shot("ej_pin_top_bracket_from_inside", Vector3(0.25, 2.05, -19.25), Vector3(0.0, 1.45, -20.13))
	await _shot("ej_rear_guard_removed", Vector3(0.4, 1.4, -23.3), Vector3(-0.6, -0.2, -21.4))
	# EJ: flipped shovel, guard off.
	await _fresh()
	await _force("EJ", "flipped_shovel")
	await _until(func() -> bool: return _lane().displayed_code() == "EJ", 10.0)
	_isolate_and_lock_out()
	_do(&"elevator.rear_guard", &"remove")
	await _seconds(1.0)
	var flipped: Node3D = _view().elevator.flipped_shovel
	var at: Vector3 = flipped.global_position if flipped != null else Vector3(0.0, 0.6, -20.33)
	await _shot("ej_flipped_shovel", Vector3(0.45, at.y + 0.35, -21.15), at)
	# EL: pins jammed at the shark's pin guides, linkage held.
	await _fresh()
	await _force("EL", "pin_jam_at_shark_guides")
	await _until(func() -> bool: return _lane().displayed_code() == "EL", 10.0)
	var guide: AABB = ComponentRegistry.world_aabb(&"shark.pin_guide")
	await _shot("el_jammed_pins_linkage_held", Vector3(0.45, 1.75, -19.15), guide.get_center() + Vector3(0.0, 0.05, 0.1))
	await _shot("el_linkage_held_close", Vector3(-0.3, 1.25, -19.25), ComponentRegistry.world_aabb(&"shark.solenoid_linkage").get_center())
	# BA: ball in the accelerator, seen from the walkway's end through the box's open rear.
	await _fresh()
	_ladder().place_at(Vector3(-0.6, -0.4318, -22.35), PI / 2.0)
	await _force("BA", "ball_in_accelerator")
	await _until(func() -> bool: return _lane().displayed_code() == "BA", 10.0)
	# Follow the physical delivery all the way into the blocked accelerator.
	await _until(func() -> bool: return _lane().accelerator.lodged(_center.lane.ball), 10.0)
	_isolate_and_lock_out()
	await _shot("ba_ball_in_accelerator", Vector3(0.78, 0.29, -20.99), _lane().accelerator.global_position)
	# BA: AS cable unplugged.
	await _fresh()
	_ladder().place_at(Vector3(-0.6, -0.4318, -22.35), PI / 2.0)
	await _force("BA", "as_cable_disconnected")
	await _until(func() -> bool: return _lane().displayed_code() == "BA", 10.0)
	var plug: Node3D = _view().code_visuals.unplugged_plug()
	await _shot("ba_as_cable_unplugged", Vector3(1.05, 0.55, -20.8), plug.global_position if plug != null else Vector3(0.93, 0.15, -20.08))
	# The ladder moved off its home place onto the mechanic floor.
	await _fresh()
	var refusal: String = _ladder().place_at(Vector3(-0.6, -0.4318, -22.35), PI / 2.0)
	print("ladder placed: '%s'" % refusal)
	await _shot("ladder_moved", Vector3(1.6, 1.9, -24.2), Vector3(-0.4, 0.0, -21.8))
	get_tree().quit()


func _fresh() -> void:
	if _center != null and is_instance_valid(_center):
		_center.queue_free()
		await _frames(2)
	ComponentRegistry.clear()
	_center = (load(MAIN) as PackedScene).instantiate() as BowlingCenter
	add_child(_center)
	await _frames(20)
	var ui: UiRoot = UiRoot.find(get_tree())
	if ui != null:
		ui.close_all()
	if _camera == null:
		_camera = Camera3D.new()
		_camera.fov = 70.0
		_camera.near = 0.02
		add_child(_camera)
	_camera.current = true


func _force(code: String, variant: String) -> void:
	if not _lane().force_variant(code, variant):
		push_error("capture: %s %s not forced" % [code, variant])
	_center.lane.bowler.throw_ball(0.7)
	await _until(func() -> bool: return _lane().sim.faults.active_codes().has(code), 20.0)


func _isolate_and_lock_out() -> void:
	_center.controls.operate(OperatorControls.STOP_RUN)
	_center.controls.set_main_power(false)
	_center.controls.set_lockout(true)


func _do(id: StringName, kind: StringName) -> void:
	var interaction: InteractionSystem = _center.services["interaction"] as InteractionSystem
	interaction.select(id)
	var result: InteractionResult = interaction.perform(kind)
	print("capture: %s %s -> %s %s" % [id, kind, result.allowed, result.reason])


func _shot(label: String, from: Vector3, target: Vector3) -> void:
	_camera.current = true
	_camera.global_position = from
	_camera.look_at(target)
	await _frames(8)
	var image: Image = get_viewport().get_texture().get_image()
	var path: String = _out.path_join(label + ".png")
	print("capture %s: %s" % [label, "ok" if image.save_png(path) == OK else "FAILED"])


func _lane() -> LaneController:
	return _center.lane.controller


func _view() -> PinsetterView:
	return _center.lane.view


func _ladder() -> RearLadder:
	return get_tree().get_first_node_in_group(RearLadder.GROUP) as RearLadder


func _frames(count: int) -> void:
	for i: int in count:
		await get_tree().process_frame


func _seconds(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


func _until(condition: Callable, timeout_s: float) -> void:
	var start: int = Time.get_ticks_msec()
	while not bool(condition.call()) and Time.get_ticks_msec() - start < int(timeout_s * 1000.0):
		await get_tree().process_frame
