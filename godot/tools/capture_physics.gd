extends "res://tools/capture_field.gd"
## Windowed, in-game check with four active lanes. No changes to player saves.
## Pass -- /absolute/output/folder to the Godot executable.


func _key(code: Key, shift: bool = false) -> void:
	for down: bool in [true, false]:
		var key := InputEventKey.new()
		key.pressed = down
		key.keycode = code
		key.physical_keycode = code
		key.shift_pressed = shift
		get_viewport().push_input(key)


func _run() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	folder = OS.get_cmdline_user_args()[0] if not OS.get_cmdline_user_args().is_empty() else "user://physics_review"
	DirAccess.make_dir_recursive_absolute(folder)
	hall = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	# Only the camera harness should run during an inspector freeze.
	hall.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child(hall)
	await _frames(10)
	var ui := UiRoot.find(get_tree())
	ui.close_all()
	hall.session.start(Config.MODE_SANDBOX, &"beginner", 926)
	player = hall.services.player
	player.set_role(PlayerController.ROLE_MECHANIC)
	lanes = hall.lane.controller
	lanes.configure_probabilities(FaultProfiles.factory(FaultProfiles.CUSTOM), 926)
	menu = (ui.panel("mechanic_hud") as MechanicHud).action_menu
	await _frames()
	player.set_physics_process(false)
	player.eye.fov = 68
	var board := lanes.machine_view(1)._rig_node(&"sweep.board")
	_look(board.global_position + Vector3(0.42,-0.192,1.18),board.global_position + Vector3(0.24,-0.16,-0.22))
	print("Board ",board.global_position, "    camera ",player.eye.global_position)
	_key(KEY_F3)
	_key(KEY_F7)
	for number: int in range(1,5):
		print("Lane ",number," SET ",hall.lane.request_set(number))
	await _frames(22)
	await _shot("11-released")
	await _frames(72)
	_key(KEY_BACKSLASH)
	await _shot("12-inspector")
	var initial := lanes.clock_ms() * 1000 + lanes.pending_clock_us()
	_key(KEY_BRACKETRIGHT)
	await _shot("13-step")
	print("Elapsed us ",lanes.clock_ms() * 1000 + lanes.pending_clock_us() - initial)
	_key(KEY_BACKSLASH)
	_key(KEY_F3,true)
	await _frames(316)
	await _shot("14-timing")
	_key(KEY_F3)
	get_tree().quit()
