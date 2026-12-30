extends Node
## Run the game with res://tools/capture_field.tscn -- <review directory>.
## Use actual service UI, couplers and motor in the assembled four-lane hall.
const AS_ID := &"ball_accelerator.as_cable"
var hall: BowlingCenter
var player: PlayerController
var interaction: InteractionSystem
var menu: ActionMenu
var lanes: LaneController
var folder: String


func _ready() -> void:
	_run.call_deferred()


func _frames(count: int = 5) -> void:
	for i: int in count:
		await get_tree().process_frame


func _shot(label: String) -> void:
	await _frames()
	await RenderingServer.frame_post_draw
	print(label, "   ", menu.get_global_rect(), "   ", menu.field._note.text)
	get_viewport().get_texture().get_image().save_png(folder.path_join(label + ".png"))


func _run() -> void:
	folder = OS.get_cmdline_user_args()[0] if not OS.get_cmdline_user_args().is_empty() else "user://field_review"
	DirAccess.make_dir_recursive_absolute(folder)
	hall = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child(hall)
	await _frames(9)
	var ui := UiRoot.find(get_tree())
	ui.close_all()
	hall.session.start(Config.MODE_SANDBOX, &"expert", 8037)
	player = hall.services.player
	player.set_role(PlayerController.ROLE_MECHANIC)
	interaction = hall.services.interaction
	lanes = hall.lane.controller
	menu = (ui.panel("mechanic_hud") as MechanicHud).action_menu
	var ladder := RearLadder.for_gap(get_tree(), 1)
	ladder._set_pose(RearLadder.State.DETACHED, ladder._parking_pose(Vector3(-0.2,ladder.base_y,-21.7),0.0))
	await _frames(5)
	player.set_physics_process(false)
	player.eye.near = 0.004
	player.eye.fov = 35.0
	var port := lanes.machine_view().code_visuals.connector(AS_ID)
	_look(Vector3(0.94,0.35,-20.68), port.plug.global_position + Vector3(-0.010,-0.004,0))
	await _frames()
	print("camera ",player.eye.global_position, " target ", port.plug.global_position," / ", interaction.pick_from_camera().get("component_id"))
	await _shot("01-seated")
	interaction.select(AS_ID)
	menu.open()
	await _shot("02-actions")
	menu.service_button.pressed.emit()
	menu.field._equip()
	await _shot("03-meter")
	lanes.pair.set_run_both(false)
	assert(lanes.pair.link.all_stopped())
	assert(lanes.pair.power.contactors_on and not lanes.pair.power.locked_out)
	menu.field._show("Connector")
	menu.field._apply("unplug")
	await _shot("04-unplug")
	menu.field._show("Meter")
	menu.field._range(1)
	var red := menu.field.find_child("Red",true,false) as OptionButton
	var black := menu.field.find_child("Black",true,false) as OptionButton
	red.select(3)
	red.item_selected.emit(3)
	black.select(4)
	black.item_selected.emit(4)
	await _shot("05-open")
	menu.field._show("Connector")
	menu.field._apply("connect")
	await _shot("06-reconnected")
	menu.close()
	player.eye.fov = 50
	var id := &"sweep.motor"
	_look(Vector3(-1.29,1.54,-18.46),Vector3(-0.8,1.5,-18.39))
	await _frames()
	interaction.select(id)
	menu.open()
	menu.service_button.pressed.emit()
	menu.field._show("Exercise")
	await _shot("07-exercise")
	menu.field._apply("break_belt")
	menu.field._show("Drive")
	menu.field._look()
	await _shot("08-belt")
	menu.field._apply("remove_belt")
	await _shot("09-removed")
	menu.close()
	player.eye.fov = 37.0
	_look(Vector3(-0.14,1.34,-17.05),lanes.machine_view().code_visuals.connector(&"nexgen.connector_p1").plug.global_position)
	await _shot("10-p1")
	# Close-up engineering cameras for checking the mounted service geometry.
	# Player reach is checked separately by the interaction suites.
	player.eye.fov = 58
	for part: StringName in [&"shark.solenoid", &"table.stroke_limiter_solenoid", &"table.pinholder_solenoid.07", &"table.pinholder_switch.07"]:
		var fitted := lanes.machine_view().code_visuals.connector(part)
		if fitted == null:
			push_error("Missing service fitting " + String(part))
			continue
		var offset := fitted.plug.global_basis.orthonormalized() * Vector3(0.025,-0.048,0.095)
		if part == &"shark.solenoid":
			offset = Vector3(0.042,-0.04,-0.125)
		if part == &"table.stroke_limiter_solenoid":
			offset = Vector3(0.143,0.035,-0.053)
		_look(fitted.plug.global_position + offset, fitted.plug.global_position)
		await _frames()
		print(part, "  eye ",player.eye.global_position, "  pick ",interaction.pick_from_camera().get("component_id"))
		await _shot("check-" + String(part))
	get_tree().quit()


func _look(pos: Vector3, target: Vector3) -> void:
	player.global_position += pos - player.eye.global_position
	var aim := target - pos
	player.set_look(atan2(-aim.x,-aim.z),atan2(aim.y,Vector2(aim.x,aim.z).length()))
	player.eye.make_current()
