extends GutTest


var hall: BowlingCenter
var player: PlayerController
var lane: LaneController
var actions: InteractionSystem
var hud: MechanicHud
var ui: UiRoot


func before_each() -> void:
	ComponentRegistry.clear()
	hall = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child_autofree(hall)
	await wait_physics_frames(4)
	ui = UiRoot.find(get_tree())
	ui.close_all()
	hud = ui.panel("mechanic_hud")
	lane = hall.lane.controller
	actions = InteractionSystem.find(get_tree())
	player = PlayerController.find(get_tree())
	assert_eq(hall.session.start(Config.MODE_SANDBOX, &"beginner", 439), "")
	lane.clock_running = false
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")


func after_each() -> void:
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_assistance_level(&"beginner")
	Config.set_game_mode(Config.MODE_FREE_BOWLING)


func job() -> Dictionary:
	hud.refresh_crosshair(0.11, true)
	return hud.get_node("MachineMarkers").get("coach") as Dictionary


func test_misalignment_highlights_inspection_then_adjust_and_stops_on_repair() -> void:
	var id := &"table.ts1_mechanism"
	assert_true(lane.inject_variant("J1", "ts1_mechanism_out_of_adjustment"))
	await wait_physics_frames(16)
	assert_true(actions.select(id))
	assert_eq(job().get("target"), id)
	assert_eq(job().get("action"), &"inspect")
	var menu := hud.action_menu
	assert_eq(menu.open(), "")
	assert_eq(menu.get("suggested"), &"inspect")
	assert_true(menu.button_for(&"inspect").has_focus())
	menu.close()
	assert_true(actions.perform(&"inspect").allowed)
	assert_string_contains(job().get("result", "").to_lower(), "misaligned")
	assert_eq(job().get("action"), &"adjust")
	assert_eq(menu.open(), "")
	assert_eq(menu.get("suggested"), &"adjust")
	assert_true(menu.button_for(&"adjust").has_focus())
	menu.close()
	assert_true(actions.perform(&"adjust").validated)
	assert_eq(job().get("action", &""), &"")
	assert_false(str(job().get("result", "")).contains("misaligned"))
	assert_eq(menu.open(), "")
	assert_eq(menu.get("suggested"), &"")
	menu.close()


func test_normal_switch_clears_the_first_marker_and_the_short_sends_you_to_the_right_bin() -> void:
	var wire := &"wiring.switch_ts1"
	var contact := &"table.switch_ts1"
	assert_true(lane.inject_variant("J1", "ts1_wiring_shorted"))
	await wait_physics_frames(16)
	assert_eq(job().get("target"), contact)
	assert_true(actions.select(contact))
	assert_eq(job().get("action"), &"measure")
	assert_string_contains(job().get("text", ""), "ohmmeter")
	assert_true(actions.perform(&"inspect").allowed)
	assert_eq(job().get("target"), contact, "visual checks cannot rule out a short")
	assert_eq(job().get("action"), &"measure")
	assert_true(actions.set_tool(&"ohmmeter"))
	assert_true(actions.perform(&"measure").allowed)
	assert_eq(job().get("target"), wire)
	assert_string_contains(job().get("result", "").to_lower(), "normal")
	assert_string_contains(job().get("text", ""), "TS1 wiring")
	assert_eq(hud.action_menu.open(), "")
	assert_eq(hud.action_menu.get("suggested"), &"", "move on from the healthy switch")
	hud.action_menu.close()
	assert_true(actions.select(wire))
	assert_true(actions.perform(&"measure").allowed)
	assert_eq(job().get("action"), &"replace")
	assert_eq(job().get("part"), wire)
	assert_string_contains(job().get("result", "").to_lower(), "short")
	assert_string_contains(job().get("text", ""), "13")
	assert_eq(hud.action_menu.open(), "")
	assert_eq(hud.action_menu.get("suggested"), &"replace")
	hud.action_menu.close()


func test_visual_motor_check_does_not_rule_out_a_missing_electrical_connection() -> void:
	var motor := &"distributor.motor"
	assert_true(lane.inject_variant("EJ", "distributor_motor_open_circuit"))
	lane.advance_clock(6)
	await wait_physics_frames(16)
	assert_true(actions.select(motor))
	assert_eq(job().get("action"), &"inspect")
	assert_true(actions.perform(&"inspect").allowed)
	assert_eq(job().get("target"), motor)
	assert_eq(job().get("action"), &"measure")
	assert_string_contains(job().get("text", ""), "ohmmeter")
	assert_true(actions.set_tool(&"ohmmeter"))
	assert_true(actions.perform(&"measure").allowed)
	assert_eq(job().get("action"), &"replace")
	assert_string_contains(job().get("result", "").to_lower(), "open circuit")
	assert_eq(job().get("part"), motor)


func test_other_difficulties_and_clean_lanes_keep_the_original_menu() -> void:
	var menu := hud.action_menu
	assert_true(actions.select(&"table.switch_ts1"))
	assert_eq(menu.open(), "")
	assert_eq(menu.get("suggested"), &"")
	menu.close()
	assert_true(lane.inject_variant("J1", "ts1_switch_shorted"))
	await wait_physics_frames(16)
	for level: StringName in [&"intermediate", &"expert"]:
		assert_eq(hall.session.set_level(level), "")
		assert_eq(menu.open(), "")
		assert_eq(menu.get("suggested"), &"")
		menu.close()
		assert_false(job().has("target"))


func test_a_wrong_angle_advances_to_the_next_and_feedback_resets_with_the_case() -> void:
	assert_true(lane.inject_variant("J2", "angle_2_wrong"))
	await wait_physics_frames(15)
	assert_true(actions.select(&"table.angle_adjustment.01"))
	assert_true(actions.perform(&"inspect").allowed)
	await wait_physics_frames(15)
	var feedback := hud.find_child("RepairFinding", true, false) as Label
	assert_not_null(feedback)
	if feedback == null:
		return
	assert_true(feedback.is_visible_in_tree())
	assert_string_contains(feedback.text, "normal")
	var next := job()
	assert_ne(next.target, &"table.angle_adjustment.01")
	assert_eq(next.action, &"inspect")
	assert_true(actions.select(&"table.angle_adjustment.02"))
	assert_true(actions.perform(&"inspect").allowed)
	await wait_physics_frames(15)
	assert_string_contains(feedback.text, "misaligned")
	assert_string_contains(hud.find_child("RepairNextAction", true, false).text, "Adjust")
	assert_eq(hall.session.start(Config.MODE_SANDBOX, &"beginner", 483), "")
	await wait_physics_frames(15)
	assert_false(feedback.is_visible_in_tree())
	assert_true(job().is_empty())


func test_meter_shortcut_equips_then_highlights_measure_without_reading_for_the_player() -> void:
	assert_true(lane.inject_variant("J1", "ts1_switch_shorted"))
	await wait_physics_frames(15)
	assert_true(actions.select(&"table.switch_ts1"))
	var menu := hud.action_menu
	var before := lane.diagnosis()
	assert_eq(menu.open(), "")
	var equip := menu.find_child("EquipMeter", true, false) as Button
	assert_not_null(equip)
	if equip == null:
		return
	assert_true(equip.is_visible_in_tree())
	assert_true(equip.has_focus())
	assert_eq(actions.current_tool, &"")
	equip.pressed.emit()
	await wait_process_frames(2)
	assert_eq(actions.current_tool, &"ohmmeter")
	assert_false(equip.visible)
	assert_true(menu.button_for(&"measure").has_focus())
	assert_true(menu.button_for(&"measure").text.begins_with("→"))
	assert_eq(lane.diagnosis(), before)
	assert_true(menu.get_global_rect().end.y <= get_viewport().get_visible_rect().end.y)
	menu.close()


func test_the_prompt_at_the_dot_changes_as_the_player_clicks_through_an_electrical_test() -> void:
	assert_true(lane.inject_variant("J1", "ts1_switch_shorted"))
	var id := &"table.switch_ts1"
	player.global_position = CenterBuilding.find(get_tree()).aisle.table_side_spot() + Vector3.UP * 0.02
	player.velocity = Vector3.ZERO
	await wait_physics_frames(40)
	var aim := MechanicAim.aim_point(actions, player.eye.global_position, id)
	assert_true(aim.is_finite())
	if not aim.is_finite():
		return
	var ray := aim - player.eye.global_position
	player.set_look(atan2(-ray.x, -ray.z), atan2(ray.y, Vector2(ray.x, ray.z).length()))
	await wait_physics_frames(12)
	actions.activate_by_player(actions.pick_from_camera())
	await wait_physics_frames(6)
	assert_string_contains(hud.prompt_label.text, "ohmmeter")
	var menu := hud.action_menu
	assert_eq(menu.open(), "")
	(menu.find_child("EquipMeter", true, false) as Button).pressed.emit()
	menu.button_for(&"measure").pressed.emit()
	await wait_physics_frames(15)
	assert_true(actions.last_result.allowed)
	assert_string_contains(hud.prompt_label.text, "Replace")
	assert_eq(menu.open(), "")
	menu.button_for(&"replace").pressed.emit()
	await wait_physics_frames(15)
	assert_true(actions.last_result.validated)
	assert_false(hud.prompt_label.text.contains("Replace"))
	assert_eq(lane.verification_status(), &"pending")


func test_nexgen_lights_the_restart_choices_only_after_a_repair() -> void:
	var panel := ui.panel("nexgen_panel") as NexgenPanel
	assert_true(lane.inject_variant("J1", "ts1_mechanism_out_of_adjustment"))
	await wait_physics_frames(16)
	panel.open()
	assert_null(panel.set_button.theme)
	panel.close()
	assert_true(lane.interact(&"table.ts1_mechanism", &"inspect").allowed)
	assert_true(lane.interact(&"table.ts1_mechanism", &"adjust").validated)
	await wait_physics_frames(75)
	assert_eq(hall.controls.operate(OperatorControls.STOP_RUN), "")
	panel.open()
	assert_not_null(panel.stop_run_button.theme)
	assert_null(panel.set_button.theme)
	panel.stop_run_button.pressed.emit()
	await wait_physics_frames(3)
	assert_null(panel.stop_run_button.theme)
	assert_not_null(panel.set_button.theme)
	assert_not_null(panel.reset_button.theme)
	assert_true(panel.set_button.has_focus(), "Keyboard guidance must match the highlighted controls")
	panel.set_button.pressed.emit()
	await wait_physics_frames(5)
	assert_null(panel.set_button.theme)
	assert_null(panel.reset_button.theme)
	panel.close()


func test_multiple_lanes_keep_observations_and_menu_targets_separate() -> void:
	assert_true(lane.inject_variant("J1", "ts1_switch_shorted"))
	assert_true(lane.second_pair.inject_variant(1, "J1", "ts1_wiring_shorted"))
	await wait_physics_frames(16)
	var local := &"table.switch_ts1"
	var other := &"table.switch_ts1@4"
	assert_true(lane.interact(local, &"measure", &"ohmmeter").allowed)
	assert_true(lane.interact(other, &"measure", &"ohmmeter").allowed)
	assert_true(actions.select(other))
	await wait_physics_frames(6)
	assert_eq(job().get("target"), &"wiring.switch_ts1@4")
	assert_string_contains(job().get("result", ""), "normal")
	assert_eq(hud.action_menu.open(), "")
	assert_eq(hud.action_menu.suggested, &"")
	hud.action_menu.close()
	assert_true(actions.select(local))
	await wait_physics_frames(6)
	assert_eq(job().get("target"), local)
	assert_eq(job().get("part"), local)
	assert_eq(hud.action_menu.open(), "")
	assert_eq(hud.action_menu.suggested, &"replace")
	hud.action_menu.close()


func test_hidden_switch_a_points_to_its_fitting_before_measurement() -> void:
	assert_eq(hall.session.start(Config.MODE_MECHANIC_TRAINING, &"beginner", 180, "60"), "")
	lane.clock_running = false
	lane.machine_input(1, &"ball_detected")
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	player.global_position = Vector3(-0.06, 1.06, -19.12)
	player.velocity = Vector3.ZERO
	for tap: int in 2:
		Input.action_press(&"crouch")
		await wait_physics_frames(3)
		Input.action_release(&"crouch")
		await wait_physics_frames(45)
	var aim := MechanicAim.aim_point(actions, player.eye.global_position, NexgenCycle.B)
	assert_true(aim.is_finite())
	if not aim.is_finite():
		return
	var ray := aim - player.eye.global_position
	player.set_look(atan2(-ray.x, -ray.z), atan2(ray.y, Vector2(ray.x, ray.z).length()))
	await wait_physics_frames(5)
	actions.activate_by_player(actions.pick_from_camera())
	assert_eq(actions.selected_id, NexgenCycle.B)
	var menu := hud.action_menu
	assert_eq(menu.open(), "")
	assert_true(menu.fittings.visible)
	assert_true(menu.fittings.has_focus())
	assert_eq(actions.selected_id, NexgenCycle.B)
	assert_true(menu.fittings.get_item_text(1).begins_with("→"))
	menu.fittings.select(1)
	menu.fittings.item_selected.emit(1)
	assert_eq(actions.selected_id, NexgenCycle.A)
	assert_eq(menu.suggested, &"measure")
	assert_true((menu.find_child("EquipMeter", true, false) as Button).has_focus())
	assert_true(lane.diagnosis().completed_inspections.is_empty())
	menu.close()
