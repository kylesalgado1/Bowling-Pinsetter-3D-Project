extends "res://tools/capture_physics.gd"
## Drive two spares into one another without a seeded failure. Use F3 to
## inspect the blocked feed, then pull the second pin and watch the first.

func _run() -> void:
	folder = OS.get_cmdline_user_args()[0] if not OS.get_cmdline_user_args().is_empty() else "user://transfer_review"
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
	player.eye.fov = 47
	player.eye.near = 0.004
	var deck := hall.lane.deck
	var first := deck.free_distributor_pin()
	for spot: int in [5, 6]:
		var outgoing := deck.holder_pin(spot)
		deck.take_carried_pin(outgoing)
		outgoing.global_position += Vector3.UP * 3.0
	await _frames(125)
	var pin := deck.transfers.stalled_pin()
	if pin != first or pin == null:
		push_error("Expected a real two-pin obstruction")
		get_tree().quit(1)
		return
	var point := pin.global_transform * (Vector3.UP * Pin.HEIGHT_M * 0.5)
	print("Stalled at ", point, " against ", pin.get_colliding_bodies())
	_look(point + Vector3(0.17,0.62,0.26),point + Vector3(0.09,0,0))
	_key(KEY_F3)
	await _frames(12)
	await _shot("01-jam")
	_look(point + Vector3(-0.26,0.42,-0.12),point + Vector3(0.0,0.0,0.07))
	await _shot("02-jam")
	var other := deck.pins[21]
	var hand := HandGrab.find(get_tree())
	var hit := {"collider": other, "prop_id": &"pin", "position": other.global_transform * (Vector3.UP * Pin.HEIGHT_M * 0.5)}
	var issue := hand.grab(hit)
	print("Grip ",issue)
	# Carry the obstruction away before turning to inspect the other body.
	_look(point + Vector3(-0.48,0.86,-0.12),point + Vector3(-0.75,1.035,0.66))
	await _frames(130)
	print("Holder 05 ",deck.holder_pin(5)," hand ",hand.held," mate ",other," body ",first.global_position)
	_look(point + Vector3(0.28,0.325,0.19),point + Vector3(0.19,-0.27,-0.28))
	await _shot("03-cleared")
	var ok := hand.held == other and deck.holder_pin(5) == first and deck.holder_pin(6) == null
	print("Same pin captured ",ok)
	get_tree().quit(0 if ok else 1)
