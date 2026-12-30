extends "res://tools/capture_field.gd"
## Windowed assembled-scene review. Run res://tools/capture_circulation.tscn
## with -- /absolute/output/folder. All interaction uses game controls.
const EC := &"elevator.switch_ec"


func _run() -> void:
	folder = OS.get_cmdline_user_args()[0] if not OS.get_cmdline_user_args().is_empty() else "user://circulation_review"
	DirAccess.make_dir_recursive_absolute(folder)
	hall = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child(hall)
	await _frames(9)
	var ui := UiRoot.find(get_tree())
	ui.close_all()
	hall.session.start(Config.MODE_SANDBOX, &"beginner", 8044)
	player = hall.services.player
	player.set_role(PlayerController.ROLE_MECHANIC)
	interaction = hall.services.interaction
	lanes = hall.lane.controller
	lanes.configure_probabilities(FaultProfiles.factory(FaultProfiles.CUSTOM), 8044)
	menu = (ui.panel("mechanic_hud") as MechanicHud).action_menu
	await _frames(4)
	player.set_physics_process(false)
	player.eye.near = 0.005
	player.eye.fov = 45.0
	var lift := lanes.machine_view().elevator
	var target := ComponentRegistry.world_aabb(EC).get_center()
	print("EC center ",target, " native ", lift.physics != null)
	var eye := target + Vector3(0.18, 0.085, -0.39)
	_look(eye, target)
	await _frames()
	print("pick from rear ", interaction.pick_from_camera().get("component_id"))
	await _shot("01-elevator")
	lanes.pair.set_run_both(false)
	var lid := lanes.interact(&"elevator.rear_guard", &"remove")
	print("lid removed ",lid.validated, " ", lid.reason)
	await _frames(74)
	_look(eye, target)
	await _frames()
	print("pick after removal ", interaction.pick_from_camera().get("component_id"))
	await _shot("02-guard-off")
	interaction.select(EC)
	menu.open()
	menu.service_button.pressed.emit()
	menu.field._show("Chain")
	menu.field._look()
	await _shot("03-chain")
	var pulses := lift.pulses_sent
	for i: int in 16:
		menu.field._apply("index_chain")
		if lift.at_switch():
			break
	await _shot("04-index")
	print("hand index ",lift.inspect_chain()," new pulse count ", lift.pulses_sent - pulses)
	menu.field._apply("remove_chain")
	await _shot("05-removed")
	menu.field._apply("new_chain")
	menu.field._apply("raise_chain")
	await _shot("06-new")
	menu.close()
	var installed := lanes.interact(&"elevator.rear_guard", &"reinstall")
	print("lid installed ", installed.validated, " ", installed.reason)
	await _frames(75)
	lanes.pair.set_run_both(true)
	print("start ", hall.controls.operate(OperatorControls.RESET))
	lanes.advance_clock(3.1)
	print("EC pulses ",lift.pulses_sent - pulses," state ",lanes.machine_state()," display ",lanes.displayed_code())
	await _shot("07-running")
	get_tree().quit()
