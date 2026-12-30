extends "res://tools/capture_physics.gd"
## In-game close-ups of the actual 01 holder. A loose obstruction sits in
## one jaw's opening arc. The original spare must load after it is removed.

func _run() -> void:
	folder = OS.get_cmdline_user_args()[0] if not OS.get_cmdline_user_args().is_empty() else "user://jaw_review"
	DirAccess.make_dir_recursive_absolute(folder)
	hall = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child(hall)
	await _frames(9)
	var ui := UiRoot.find(get_tree())
	ui.close_all()
	hall.session.start(Config.MODE_SANDBOX, &"beginner", 2305)
	player = hall.services.player
	player.set_role(PlayerController.ROLE_MECHANIC)
	lanes = hall.lane.controller
	lanes.configure_probabilities(FaultProfiles.factory(FaultProfiles.CUSTOM), 2305)
	menu = (ui.panel("mechanic_hud") as MechanicHud).action_menu
	await _frames()
	player.set_physics_process(false)
	player.eye.fov = 43
	player.eye.near = 0.112
	var deck := hall.lane.deck
	var source := deck.free_distributor_pin()
	var departing := deck.holder_pin(1)
	var holder := deck._holders[1]
	var arms := deck.jaws.jaw(1)
	if arms == null:
		get_tree().quit(1)
		return
	var neck := holder.to_global(Vector3(0, 0.07, -0.045))
	_look(neck + Vector3(0, 0.150, 0.040), neck)
	await _shot("01-gripped")
	var debris := StaticBody3D.new()
	var size := Vector3(0.004, 0.03, 0.005)
	debris.collision_layer = PhysicsLayers.LOOSE
	debris.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	debris.add_child(shape)
	var visual := MeshInstance3D.new()
	var solid := BoxMesh.new()
	solid.size = size
	var finish := StandardMaterial3D.new()
	finish.albedo_color = Color("ec6504")
	solid.material = finish
	visual.mesh = solid
	debris.add_child(visual)
	holder.add_child(debris)
	debris.position = Vector3(-0.041, 0.078, -0.034)
	deck.take_carried_pin(departing)
	departing.global_position += Vector3.UP * 3.0
	await _frames(52)
	await _shot("02-obstructed")
	var stuck: bool = arms.blocked(0) and not arms.blocked(1) and deck.holder_pin(1) == null
	print("One arm blocked ", stuck, " gaps ", arms.opening(0), " ", arms.opening(1))
	debris.free()
	await _shot("03-open")
	var opened: bool = arms.clear()
	await _frames(60)
	await _shot("04-reloaded")
	var captured: bool = arms.gripped() and deck.holder_pin(1) == source
	print("Both arms open ", opened, " same pin captured ", captured, " forces ", arms.force_n(0), " ", arms.force_n(1))
	get_tree().quit(0 if stuck and opened and captured else 1)
