extends GutTest

const Shelf := preload("res://scripts/mechanics/spare_shelf.gd")

var hall: BowlingCenter
var player: PlayerController
var lane: LaneController
var hand: HandGrab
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
	hand = HandGrab.find(get_tree())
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


func _press(key: Key) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = key
	event.pressed = true
	Input.parse_input_event(event)
	await wait_process_frames(2)
	event.pressed = false
	Input.parse_input_event(event)
	await wait_physics_frames(2)


func test_guide_opens_the_live_code_and_esc_returns_to_gameplay() -> void:
	assert_true(lane.inject_variant("EL", "pin_jam_at_shark_guides"))
	lane.advance_clock(5.0)
	await wait_physics_frames(15)
	await _press(KEY_I)
	var guide := ui.panel("repair_guide")
	assert_not_null(guide)
	if guide == null:
		return
	assert_true(guide.visible)
	assert_true(ui.has_modal())
	assert_false(actions.input_enabled)
	assert_eq(guide.get("code"), "EL")
	var locations := hall.lane.deck.shark_pins()
	var codes := GameSession.training_codes()
	codes.append("PF")
	for fault: String in codes:
		guide.call("show_code", fault)
		assert_eq(guide.get("code"), fault)
		assert_gt((guide.get("steps_box") as VBoxContainer).get_child_count(), 0)
	await _press(KEY_ESCAPE)
	assert_false(ui.has_modal())
	assert_false(guide.visible)
	assert_true(actions.input_enabled)
	assert_eq(lane.displayed_code(), "EL")
	assert_eq(hall.lane.deck.shark_pins(), locations)
	assert_true(lane.completed_steps().is_empty())


func test_shelf_is_in_the_main_scene() -> void:
	assert_not_null(Shelf.find(get_tree()))


func _coach() -> Dictionary:
	hud.refresh_crosshair(0.11, true)
	return hud.get_node("MachineMarkers").get("coach") as Dictionary


func _take_bin(id: StringName) -> void:
	var area := ServiceAisle.prop_aabb(&"parts_shelf")
	player.global_position = Vector3(area.get_center().x, area.position.y + 0.02, area.end.z + 0.64)
	player.velocity = Vector3.ZERO
	await wait_physics_frames(10)
	var shelf := Shelf.find(get_tree()) as Shelf
	var ray := shelf.part(id).global_position - player.eye.global_position
	player.set_look(atan2(-ray.x, -ray.z), atan2(ray.y, Vector2(ray.x, ray.z).length()))
	await wait_physics_frames(3)
	await _press(KEY_E)
	assert_eq(hand.spare_id, id)


func test_guide_only_recommends_a_wiring_kit_after_matching_meter_evidence() -> void:
	var id := &"wiring.switch_ts1"
	assert_true(lane.inject_variant("J1", "ts1_wiring_shorted"))
	await wait_physics_frames(16)
	assert_eq(_coach().get("part", &""), &"")
	assert_true(lane.interact(&"table.switch_ts1", &"measure", &"ohmmeter").allowed)
	assert_eq(_coach().get("part", &""), &"")
	assert_true(lane.interact(id, &"measure", &"ohmmeter").allowed)
	assert_eq(_coach().get("part"), id)
	assert_string_contains(_coach().get("text", ""), "13")
	assert_eq(hall.session.set_level(&"expert"), "")
	assert_true(_coach().is_empty())
	assert_eq(hall.session.set_level(&"beginner"), "")
	await _take_bin(&"wiring.switch_ts2")
	assert_true(actions.select(id))
	var denied := actions.perform_by_player(&"replace")
	assert_false(denied.allowed)
	assert_string_contains(denied.reason, "different part")
	assert_true(hand.is_holding())
	await _press(KEY_E)
	assert_false(hand.is_holding())
	await _take_bin(id)
	assert_string_contains(_coach().get("text", ""), "install")
	assert_false(actions.perform_by_player(&"replace").allowed, "too far")
	assert_eq(hand.spare_id, id)
	var aisle := CenterBuilding.find(get_tree()).aisle
	player.global_position = Vector3(aisle.inner_x - PlayerController.CAPSULE_RADIUS - 0.05, aisle.floor_top_y + 0.02, -17.75)
	player.velocity = Vector3.ZERO
	await wait_physics_frames(55)
	var point := MechanicAim.aim_point(actions, player.eye.global_position, id)
	assert_true(point.is_finite(), "Cable visible beside the distributor")
	if not point.is_finite():
		return
	var ray := point - player.eye.global_position
	player.set_look(atan2(-ray.x, -ray.z), atan2(ray.y, Vector2(ray.x, ray.z).length()))
	await wait_physics_frames(5)
	assert_eq(hud.crosshair_view().get("install_target"), id)
	await _press(KEY_E)
	assert_true(actions.last_result.allowed and actions.last_result.validated, actions.last_result.reason)
	assert_false(hand.is_holding())
	assert_true((Shelf.find(get_tree()) as Shelf).part(id).get_node("Kit").visible)
	assert_eq(_coach().get("part", &""), &"")


func test_loose_as_plug_needs_no_kit() -> void:
	assert_true(lane.inject_variant("BA", "as_cable_disconnected"))
	lane.advance_clock(5.0)
	await wait_physics_frames(15)
	assert_eq(lane.displayed_code(), "BA")
	assert_eq(_coach().get("part", &""), &"")


func test_broken_as_cable_has_a_visible_kit() -> void:
	assert_true(lane.inject_variant("BA", "as_cable_broken"))
	lane.advance_clock(5.0)
	await wait_physics_frames(15)
	assert_eq(lane.displayed_code(), "BA")
	assert_eq(_coach().get("part"), &"ball_accelerator.as_cable")


func test_kit_can_climb_the_ladder_and_fit_through_the_interact_key() -> void:
	assert_eq(hall.session.start(Config.MODE_MECHANIC_TRAINING, &"beginner", 180, "61"), "")
	lane.clock_running = false
	lane.machine_input(1, &"ball_detected")
	assert_eq(lane.displayed_code(), "61")
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	assert_true(lane.interact(NexgenCycle.B, &"measure", &"ohmmeter").allowed)
	assert_eq(_coach().get("part"), NexgenCycle.B)
	await _take_bin(NexgenCycle.B)
	var ladder := RearLadder.for_gap(get_tree(), 1)
	player.global_position = ladder.foot_approach() + Vector3.UP * 0.02
	player.set_look(PI, 0.0)
	await wait_physics_frames(14)
	await _press(KEY_SPACE)
	assert_true(player.is_climbing())
	await wait_physics_frames(155)
	assert_false(player.is_climbing())
	assert_eq(hand.spare_id, NexgenCycle.B)
	# Same landing used by the procedure reach test. Lie down to see the ABCD cluster.
	player.global_position = Vector3(-0.06, 1.06, -19.12)
	player.velocity = Vector3.ZERO
	await _press(KEY_C)
	await wait_physics_frames(45)
	await _press(KEY_C)
	await wait_physics_frames(45)
	var aim := MechanicAim.aim_point(actions, player.eye.global_position, NexgenCycle.B)
	assert_true(aim.is_finite(), "Switch B visible")
	if not aim.is_finite():
		return
	var ray := aim - player.eye.global_position
	player.set_look(atan2(-ray.x, -ray.z), atan2(ray.y, Vector2(ray.x, ray.z).length()))
	await wait_physics_frames(4)
	assert_eq(actions.pick_from_camera().get("component_id"), NexgenCycle.B)
	assert_eq(InteractionSystem.spare_target(hand, actions.pick_from_camera()), NexgenCycle.B)
	await _press(KEY_E)
	assert_false(hand.is_holding(), actions.last_blocked_reason)
	assert_eq(actions.selected_id, NexgenCycle.B)
	assert_eq(lane.verification_status(), &"pending")
	assert_eq(_coach().get("part", &""), &"")
	assert_eq(hall.controls.operate(OperatorControls.RESET), "")
	assert_eq(lane.displayed_code(), "")
	assert_false(lane.is_case_open())


func test_only_failed_parts_route_the_player_to_a_replacement() -> void:
	for code: String in ["EJ", "J1", "J2", "EL"]:
		for variant: String in FaultEffects.all_variant_ids(code):
			assert_eq(hall.session.start(Config.MODE_SANDBOX, &"beginner", 391), "")
			lane.clock_running = false
			assert_true(lane.inject_variant(code, variant))
			if code in ["EL", "EJ"]:
				lane.advance_clock(6.0)
			await wait_physics_frames(2)
			if code == "J1":
				assert_true(await wait_until(func() -> bool: return lane.displayed_code() == "J1", 2.0))
			assert_eq(lane.displayed_code(), code)
			assert_eq(_coach().get("part"), &"", variant)
			var index := FaultEffects.find_variant(code, variant)
			var effect: Dictionary = FaultEffects.variants(code, index.cause_id)[index.variant_index][0]
			if effect.field == "obstruction":
				continue
			var id := StringName(effect.component_id)
			var meter: bool = effect.field == "electrical_condition"
			var reading := lane.interact(id, &"measure" if meter else &"inspect", &"ohmmeter" if meter else &"")
			assert_true(reading.allowed, variant)
			var required: bool = effect.value in ["broken", "shorted", "open_circuit"]
			assert_eq(_coach().get("part"), id if required else &"", variant)


func test_starting_a_new_case_returns_the_uninstalled_kit() -> void:
	var id := NexgenCycle.A
	await _take_bin(id)
	var shelf := Shelf.find(get_tree()) as Shelf
	assert_false(shelf.part(id).get_node("Kit").visible)
	for mount: StringName in [NexgenCycle.B, NexgenCycle.C, NexgenCycle.D]:
		var hit := {"component_id": ComponentRegistry.mounted_id(mount, 3)}
		assert_eq(InteractionSystem.spare_target(hand, hit), ComponentRegistry.mounted_id(id, 3))
	assert_eq(hall.session.start(Config.MODE_SANDBOX, &"beginner", 42), "")
	assert_true(shelf.part(id).get_node("Kit").visible)
	assert_false(hand.is_holding())
	assert_eq(hand.spare_id, &"")
