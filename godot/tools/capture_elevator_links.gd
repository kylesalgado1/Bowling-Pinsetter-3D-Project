extends "res://tools/capture_belts.gd"
## Isolate the original mounted strand and wheel, then expose the
## engagement by removing the camera-side plate faces on this view only.

func _run() -> void:
	folder = OS.get_cmdline_user_args()[0] if not OS.get_cmdline_user_args().is_empty() else "user://elevator_review"
	DirAccess.make_dir_recursive_absolute(folder)
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	ComponentRegistry.clear()
	hall = BowlingLane.new()
	add_child(hall)
	await _frames(28)
	hall.controller.clock_running = false
	var lift := hall.views[0].elevator
	if lift.physics == null or DisplayServer.get_name() == "headless":
		push_error("Roller-chain review requires C++ and a rendering device")
		get_tree().quit(1)
		return
	var strand := lift._links._strands[0]
	var wheel := lift._links._wheels[0]
	strand.layers = LAYER
	wheel.layers = LAYER
	var camera := Camera3D.new()
	camera.cull_mask = LAYER
	camera.environment = Environment.new()
	camera.environment.background_mode = Environment.BG_COLOR
	camera.environment.background_color = Color("172333")
	camera.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	camera.environment.ambient_light_color = Color.WHITE
	camera.environment.ambient_light_energy = 0.75
	hall.add_child(camera)
	camera.make_current()
	camera.set_orthogonal(0.159, 0.03, 0.27)
	var aim := wheel.global_position + Vector3(0,-0.01,-0.044)
	camera.global_position = aim + Vector3(-0.15, 0.042, 0.075)
	camera.look_at(aim)
	var light := OmniLight3D.new()
	light.layers = LAYER
	light.light_cull_mask = LAYER
	light.omni_range = 0.32
	light.light_energy = 0.08
	light.light_specular = 0.07
	hall.add_child(light)
	light.global_position = wheel.global_position + Vector3(-0.085,0.061,0.008)
	var accent := Color("91ebdc")
	_label("LANE 1    /    ELEVATOR", Vector2(48,40), 19, accent)
	var title := _label("Drive sprocket", Vector2(46,78), 40, Color.WHITE)
	var state: Vector4 = lift.physics.sprockets(lift.advance)
	var loaded: PackedVector2Array = lift.physics.link_loads(lift.advance)
	var count := 0
	var peak: float = lift.physics.peak_tension(lift.advance)
	for roller: Vector2 in loaded:
		if roller.y == 1:
			count += 1
	_label("%d teeth\n%d seated rollers\n%d links per strand" % [state.w, count, loaded.size()], Vector2(48,159), 24, Color.WHITE)
	_label("Pitch radius   %.2f mm\nPeak link tension   %.1f N" % [state.z * 1000.0, peak], Vector2(48,312), 21, accent)
	var note := _label("Left strand and upper wheel", Vector2(48,727), 19, Color.WHITE)
	var ok := await _save_view("01-drive")
	_cutaway(strand)
	title.text = "Roller contact"
	note.text = "Near plates hidden"
	camera.set_orthogonal(0.101, 0.03, 0.27)
	aim = wheel.global_position + Vector3(0,0.026,-0.035)
	camera.global_position = aim + Vector3(-0.15,0.03,0.035)
	camera.look_at(aim)
	ok = await _save_view("02-contact") and ok
	get_tree().quit(0 if ok and count == 11 else 1)


func _cutaway(strand: MultiMeshInstance3D) -> void:
	var mesh := strand.multimesh.mesh
	var data := mesh.surface_get_arrays(0)
	var uv: PackedVector2Array = data[Mesh.ARRAY_TEX_UV]
	var indices: PackedInt32Array = data[Mesh.ARRAY_INDEX]
	var keep := PackedInt32Array()
	for i: int in indices:
		if uv[i].x >= 0:
			keep.append(i)
	data[Mesh.ARRAY_INDEX] = keep
	var section := ArrayMesh.new()
	section.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, data)
	section.surface_set_material(0, mesh.surface_get_material(0))
	strand.multimesh = strand.multimesh.duplicate()
	strand.multimesh.mesh = section


func _save_view(id: String) -> bool:
	await _frames(5)
	await RenderingServer.frame_post_draw
	var path := folder.path_join(id + ".png")
	print("GS_RIM ", path)
	return get_viewport().get_texture().get_image().save_png(path) == OK
