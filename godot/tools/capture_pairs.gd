extends Node
## Reproducible, unobstructed review cameras in the running game. Run via
## res://tools/capture_pairs.tscn -- <output directory> with a rendering device.

func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	var folder := OS.get_cmdline_user_args()[0] if not OS.get_cmdline_user_args().is_empty() else "user://pair_review"
	DirAccess.make_dir_recursive_absolute(folder)
	var hall := (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate() as BowlingCenter
	add_child(hall)
	for frame: int in 8:
		await get_tree().process_frame
	var ui := UiRoot.find(get_tree())
	ui.close_all()
	ui.hide()
	var camera := Camera3D.new()
	add_child(camera)
	camera.near = 0.01
	var axis := MachinePairAssembly.CHANNEL_X
	var middle := axis + MachinePairAssembly.PAIR_PITCH_M * 0.5
	for shot: Array in [
		["rear", Vector3(middle, 1.58, -25.50), Vector3(middle, 0.80, -19.8), 51.0],
		["return", Vector3(axis, 0.94, -22.25), Vector3(axis, 0.46, -19.88), 56.0],
		["above", Vector3(axis, 3.84, -20.0), Vector3(axis, 0.80, -18.81), 57.0],
		["passage", Vector3(axis, 2.15, -20.26), Vector3(axis, 1.20, -17.9), 63.0],
		["front", Vector3(0.74, 1.93, -16.49), Vector3(0.68, 0.67, -18.15), 66.0],
		["deck", Vector3(-0.02, 0.23, -16.45), Vector3(0, 0.18, -18.9), 45.0],
		["lanes", Vector3(middle, 1.48, -7.5), Vector3(middle, 1.0, -17), 38.0],
		["panel", Vector3(0.25, 1.55, -17.1), Vector3(0.25, 1.33, -17.27), 48.0],
	]:
		if shot[0] == "panel":
			hall.lane.controller.inject_variant("BA", "as_cable_disconnected")
		camera.fov = shot[3]
		camera.look_at_from_position(shot[1], shot[2])
		for frame: int in 10:
			camera.make_current()
			await get_tree().process_frame
		await RenderingServer.frame_post_draw
		var result := get_viewport().get_texture().get_image().save_png(folder.path_join(shot[0] + ".png"))
		if result != OK:
			get_tree().quit(1)
			return
	get_tree().quit(0)
