extends Node
## Pictures of the red lamps on the masking units in the real hall. The machines set them: lane 1 waits
## for a first throw, lane 2 for a second one, lane 3 has an error and its power is cut for the repair,
## and lane 4 is dark because it hangs on the same power.
##
##     godot --path godot --disable-vsync res://tools/capture_ball_lights.tscn -- --out=/folder [--preset=high]
##
## macOS stops drawing a window that others cover, so every picture is drawn on demand.

const MAIN: PackedScene = preload("res://scenes/bowling_center/main.tscn")

var out: String = OS.get_user_data_dir().path_join("captures")
var preset: StringName = &"high"
var center: BowlingCenter = null
var picture: SubViewport = null
var camera: Camera3D = null


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out = arg.trim_prefix("--out=")
		elif arg.begins_with("--preset="):
			preset = StringName(arg.trim_prefix("--preset="))
	DirAccess.make_dir_recursive_absolute(out)
	_run.call_deferred()


func _run() -> void:
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	picture = SubViewport.new()
	picture.size = Vector2i(2560, 1440)
	picture.audio_listener_enable_3d = false
	picture.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(picture)
	center = MAIN.instantiate() as BowlingCenter
	picture.add_child(center)
	await _seconds(0.2)
	UiRoot.find(get_tree()).close_all()
	for layer: Node in center.find_children("*", "CanvasLayer", true, false):
		(layer as CanvasLayer).visible = false
	center.graphics.apply_preset(preset)
	camera = Camera3D.new()
	picture.add_child(camera)
	camera.make_current()
	await _seconds(1.0)
	await _hall("start_hall")
	# Nothing is drawn while the machines work, so that they keep their real speed.
	picture.render_target_update_mode = SubViewport.UPDATE_DISABLED
	await _second_throw(2)
	await _repair(3)
	picture.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	await _seconds(1.0)
	await _hall("four_hall")
	await _row("four_row")
	await _panels()
	get_tree().quit()


## The cycle that a first ball asks for: guard down, look, lift what stands, sweep, put it back.
func _second_throw(number: int) -> void:
	var cycle: PinsetterCycle = center.lane.cycles[number - 1]
	cycle.view.manual_cycle = true
	cycle.run_cycle(cycle.deck.standing_mask(), true, true)
	while not cycle.is_ready():
		await get_tree().physics_frame


## A pin that never reaches its holder (code 09), then STOP and the main switch.
func _repair(number: int) -> void:
	var lane: LaneController = center.lane.controller
	center.lane.request_set(number)
	await _seconds(0.5)
	lane.machine_input(number, &"motion_blocked", {"component_id": NexgenCycle.station(9), "blocker_id": NexgenCycle.SURFACE})
	while lane.displayed_code(number).is_empty() and lane.machine_pair(number).clock_ms < ControllerMonitors.LOAD_MS * 2:
		# Both elevators of the pair keep turning, so nothing else goes wrong.
		for one: int in [number, number + 1]:
			lane.machine_input(one, &"elevator_pulsed")
		lane.machine_pair(number).advance_time_ms(2000)
	print("GS_LAMPS lane %d shows %s" % [number, lane.displayed_code(number)])
	for part: StringName in [OperatorControls.STOP_RUN, OperatorControls.MAIN_POWER]:
		center.controls.operate(ComponentRegistry.mounted_id(part, number))


func _hall(file: String) -> void:
	camera.fov = 52.0
	camera.position = Vector3(1.15, 1.66, 3.6)
	camera.look_at(Vector3(2.75, 1.25, -16.0))
	await _save(file)


func _row(file: String) -> void:
	camera.fov = 20.0
	camera.position = Vector3(2.85, 1.5, -3.0)
	camera.look_at(Vector3(2.85, 1.75, -16.3))
	await _save(file)


func _panels() -> void:
	var building: CenterBuilding = CenterBuilding.find(get_tree())
	camera.fov = 34.0
	for number: int in range(1, 5):
		var middle := Vector3(building.lane_center_x(number) + building.masking.get_center().x, building.masking.get_center().y, building.masking.end.z)
		camera.position = middle + Vector3(-0.5, 0.1, 2.9)
		camera.look_at(middle)
		print("GS_LAMPS lane %d: %s" % [number, BallLights.Shown.find_key(building.ball_lights.shown(number))])
		await _save("lane%d" % number)


func _save(file: String) -> void:
	for i: int in 6:
		await get_tree().process_frame
		RenderingServer.force_draw(false)
	picture.get_texture().get_image().save_png(out.path_join(file + ".png"))


func _seconds(time: float) -> void:
	await get_tree().create_timer(time, false).timeout
