extends GutTest
## Fault 65 from an actual SET stroke. Work from the front catwalk with
## the player's own ray, mounted-parts menu and meter, on both pairs.

var hall: BowlingCenter
var player: PlayerController
var lane: LaneController
var actions: InteractionSystem
var hud: MechanicHud
var menu: ActionMenu
var _mode: StringName
var _level: StringName
var _seed: int


func before_each() -> void:
	_mode = Config.game_mode
	_level = Config.assistance_level
	_seed = Config.rng_seed
	ComponentRegistry.clear()
	hall = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child_autofree(hall)
	await wait_physics_frames(4)
	var ui := UiRoot.find(get_tree())
	ui.close_all()
	assert_eq(hall.session.start(Config.MODE_SANDBOX, &"beginner", 783), "")
	hud = ui.panel("mechanic_hud")
	menu = hud.action_menu
	lane = hall.lane.controller
	actions = InteractionSystem.find(get_tree())
	player = PlayerController.find(get_tree())
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")


func after_each() -> void:
	Input.action_release(&"crouch")
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(_mode)
	Config.set_assistance_level(_level)
	Config.rng_seed = _seed


func _press(action: StringName) -> void:
	var event := InputEventAction.new()
	event.action = action
	event.pressed = true
	get_viewport().push_input(event)
	event.pressed = false
	get_viewport().push_input(event)
	await wait_physics_frames(4)


func _look_at(target: Vector3) -> void:
	var ray := target - player.eye.global_position
	player.set_look(atan2(-ray.x, -ray.z), atan2(ray.y, Vector2(ray.x, ray.z).length()))
	await wait_physics_frames(4)


func _coach() -> Dictionary:
	hud.refresh_crosshair(0.11, true)
	return hud.get_node("MachineMarkers").get("coach") as Dictionary


func test_measure_replace_and_restart_from_the_front_of_all_four_machines() -> void:
	var profile := FaultProfiles.factory(FaultProfiles.CUSTOM)
	for n: int in range(1, 5):
		profile.rows["%02d" % n]["65"] = {"enabled": true, "percent": 100.0}
	lane.configure_probabilities(profile, 783)
	for n: int in range(1, 5):
		assert_eq(hall.lane.request_set(n), "")
	for n: int in range(1, 5):
		assert_true(await wait_until(func() -> bool: return lane.displayed_code(n) == "65", 10.0))
	assert_string_contains(_coach().text, "catwalk")
	Input.action_press(&"crouch")
	for n: int in range(1, 5):
		var id := ComponentRegistry.mounted_id(NexgenCycle.G, n)
		var release := ComponentRegistry.mounted_id(&"sweep.release", n)
		var stop := ComponentRegistry.mounted_id(OperatorControls.STOP_RUN, n)
		assert_eq(hall.controls.operate(stop), "")
		player.global_position = Vector3(ComponentRegistry.world_aabb(id).get_center().x, 0.65, -17.03)
		player.velocity = Vector3.ZERO
		await wait_physics_frames(40)
		assert_true(player.is_on_floor())
		assert_true(player.is_crouched())
		await _look_at(ComponentRegistry.world_aabb(id).get_center())
		assert_has([id, release], actions.hovered_id, "aiming at lane %02d marker" % n)
		_coach()
		assert_false(hud.sweep_label.text.contains("Clear the opening"), "a blocked descent isn't a repair step")
		await _press(&"interact")
		await _press(&"action_menu")
		assert_true(menu.visible)
		if not menu.visible:
			return
		if actions.selected_id == release:
			assert_true(menu.fittings.has_focus())
			var index := -1
			for i: int in menu.fittings.item_count:
				if menu.fittings.get_item_metadata(i) == id:
					index = i
			assert_gt(index, 0, "the release covers this lane's switch")
			if index < 1:
				return
			menu.fittings.select(index)
			menu.fittings.item_selected.emit(index)
		assert_eq(actions.selected_id, id)
		if n == 1:
			assert_true(menu.get_node("Box/EquipMeter").has_focus())
			await _press(&"ui_accept")
		assert_eq(actions.current_tool, &"ohmmeter")
		assert_true(menu.button_for(&"measure").has_focus())
		assert_string_contains(menu.suggestion_label.text, "ready")
		assert_true(lane.diagnosis(n).completed_inspections.is_empty())
		await _press(&"ui_accept")
		assert_true(actions.last_result.allowed)
		assert_true(menu.visible, "keep the reading visible until the player chooses what to do")
		assert_string_contains(menu.suggestion_label.text, "short circuit")
		assert_true(menu.button_for(&"replace").has_focus())
		assert_true(lane.completed_steps(n).is_empty())
		if n == 2:
			await _press(&"action_menu")
			assert_false(menu.visible)
			assert_string_contains(_coach().text, "Replace")
			await _press(&"action_menu")
			assert_true(menu.button_for(&"replace").has_focus())
		await _press(&"ui_accept")
		assert_true(actions.last_result.validated)
		assert_false(menu.visible)
		assert_eq(lane.verification_status(n), &"pending")
		assert_string_contains(_coach().text, "RUN")
		assert_eq(hall.controls.operate(stop), "")
		assert_string_contains(_coach().text, "SET or RESET")
		assert_eq(hall.controls.operate(ComponentRegistry.mounted_id(OperatorControls.SET_PINS, n)), "")
		assert_false(lane.is_case_open(n))


func test_training_banner_leaves_meter_readings_clear_and_returns_on_close() -> void:
	assert_eq(hall.session.start(Config.MODE_MECHANIC_TRAINING, &"beginner", 180, "65"), "")
	lane.machine_input(1, &"ball_detected")
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	var banner := UiRoot.find(get_tree()).panel("challenge_hud").get_node("Panel") as Control
	assert_true(banner.is_visible_in_tree())
	assert_true(actions.select(NexgenCycle.G))
	assert_eq(menu.open(), "")
	await wait_process_frames(4)
	assert_false(banner.is_visible_in_tree(), "the scenario banner covers the G switch reading at 720p")
	assert_true(menu.suggestion_label.is_visible_in_tree())
	menu.close()
	await wait_process_frames(2)
	assert_true(banner.is_visible_in_tree())


func test_visible_bracket_is_selectable_even_beside_the_tiny_switch_contact() -> void:
	for n: int in range(1, 5):
		var id := ComponentRegistry.mounted_id(NexgenCycle.G, n)
		var center := ComponentRegistry.world_aabb(id).get_center()
		var position := Vector3(center.x + 0.20, 1.55, -17.03)
		var pick := actions.pick(position, center - position, InteractionSystem.HAND_REACH_M)
		assert_eq(pick.get("component_id"), id)
		assert_true(pick.get("collider") is MeshInstance3D, "select the bracket without adding a physics body")
