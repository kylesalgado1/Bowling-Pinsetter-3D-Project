extends GutTest
## Real centre-ray operations. No action menu, selection or Nexgen panel is required.

var center: BowlingCenter
var player: PlayerController
var interaction: InteractionSystem
var hud: MechanicHud
var ui: UiRoot


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	center = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate() as BowlingCenter
	add_child_autofree(center)
	await wait_physics_frames(3)
	ui = UiRoot.find(get_tree())
	ui.close_all()
	hud = ui.panel("mechanic_hud") as MechanicHud
	interaction = InteractionSystem.find(get_tree())
	player = PlayerController.find(get_tree())
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	await wait_physics_frames(3)


func after_each() -> void:
	await wait_physics_frames(1)
	ComponentRegistry.clear()


func _press(action: StringName) -> void:
	var event: InputEventAction = InputEventAction.new()
	event.action = action
	event.pressed = true
	get_viewport().push_input(event)
	event.pressed = false
	get_viewport().push_input(event)
	await wait_physics_frames(3)


func _aim(id: StringName, offset: Vector3) -> void:
	var target: Vector3 = ComponentRegistry.world_aabb(id).get_center()
	var walkway := ComponentRegistry.world_aabb(&"lane.mechanic_walkway@3" if ComponentRegistry.instance_lane(id) >= 3 else &"lane.mechanic_walkway")
	player.global_position = Vector3(target.x, walkway.end.y + 0.03, target.z) + offset
	player.velocity = Vector3.ZERO
	await wait_physics_frames(24)
	var to: Vector3 = target - player.eye.global_position
	player.set_look(atan2(-to.x, -to.z), atan2(to.y, Vector2(to.x, to.z).length()))
	await wait_physics_frames(5)
	assert_eq(interaction.hovered_id, id, "aim at " + String(id))


func test_rear_switch_operates_without_changing_selection_and_h_resizes_hud() -> void:
	var id: StringName = OperatorControls.MECHANIC_STOP
	await _aim(id, Vector3(0, 0, -0.55))
	assert_true(interaction.select(&"table.swing_shaft"))
	assert_false(hud.get_node("Status").is_visible_in_tree())
	assert_false(hud.get_node("Assistance").is_visible_in_tree())
	assert_string_contains(hud.control_title.text, "RUN")
	assert_string_contains(hud.control_effect.text, "Stops lane 1")
	assert_string_contains(hud.prompt_label.text, "STOP")
	assert_string_contains(hud.prompt_label.text, "R")
	await _press(&"operate_machine")
	assert_true(center.lane.controller.is_isolated())
	assert_false(center.controls.mechanic_stop_switch_on())
	assert_eq(interaction.selected_id, &"table.swing_shaft")
	assert_false(ui.has_modal())
	assert_string_contains(hud.control_title.text, "STOP")
	assert_string_contains(hud.prompt_label.text, "RUN")
	assert_gt(float(center.lane.pair_view.control_pose(id).get("turn_rad", 0.0)), 0.1)
	await _press(&"operate_machine")
	assert_true(center.controls.mechanic_stop_switch_on())
	assert_almost_eq(float(center.lane.pair_view.control_pose(id).get("turn_rad", 1.0)), 0.0, 0.01)
	await _press(&"mechanic_details")
	assert_true(hud.get_node("Status").is_visible_in_tree())
	assert_true(hud.get_node("Assistance").is_visible_in_tree())
	await _press(&"mechanic_details")
	assert_false(hud.get_node("Status").is_visible_in_tree())
	await _press(&"toggle_nexgen")
	assert_true(ui.has_modal())
	await _press(&"operate_machine")
	assert_true(center.controls.mechanic_stop_switch_on(), "modal input gate")


func test_main_power_and_lockout_follow_the_real_controller(first: Variant = use_parameters([1, 3])) -> void:
	var id := ComponentRegistry.mounted_id(OperatorControls.MAIN_POWER, first)
	var lane := center.lane.controller
	var power := lane.machine_pair(first).power
	var other := lane.machine_pair(4 - first).power
	await _aim(id, Vector3(0.0, 0, -0.71))
	assert_true(player.is_on_floor())
	assert_lte(interaction.hit_distance(interaction.hovered_hit), InteractionSystem.HAND_REACH_M)
	await _press(&"operate_machine")
	assert_false(power.contactors_on)
	assert_true(other.contactors_on)
	assert_string_contains(hud.prompt_label.text, "K")
	await _press(&"toggle_lockout")
	assert_true(lane.safety_controller_state(first)["locked_out"])
	await _press(&"operate_machine")
	assert_string_contains(interaction.last_blocked_reason, "locked")
	assert_true(hud.reason_label.visible)
	assert_false(lane.safety_controller_state(first)["main_power_on"])
	await _press(&"toggle_lockout")
	await _press(&"operate_machine")
	assert_true(lane.safety_controller_state(first)["main_power_on"])
	assert_false(power.contactors_on, "turning on the switch alone cannot restart the controller")
	assert_true(other.contactors_on)
	assert_eq(interaction.last_blocked_reason, "")


func test_out_of_reach_does_not_change_state() -> void:
	await _aim(OperatorControls.MAIN_POWER, Vector3(0, 0, -1.55))
	assert_gt(interaction.hit_distance(interaction.hovered_hit), InteractionSystem.HAND_REACH_M)
	await _press(&"operate_machine")
	assert_string_contains(interaction.last_blocked_reason, "reach")
	assert_true(center.lane.controller.nexgen_powered())


func test_every_operable_button_has_an_action_and_explanation() -> void:
	for id: StringName in OperatorControls.operable():
		var hint: Dictionary = MechanicUiText.control_hint(id, center.lane.controller)
		assert_string_contains(hint["title"], ComponentRegistry.display_name(id))
		assert_ne(hint["effect"], "", String(id))
		assert_ne(hint["action"], "", String(id))


func test_world_toggles_and_reset_follow_each_lane_independently() -> void:
	var view: LanePairView = center.lane.pair_view
	for id: StringName in [OperatorControls.STOP_RUN, OperatorControls.PARTNER_STOP_RUN]:
		assert_eq(center.controls.operate(id), "")
		view.refresh()
		assert_gt(float(view.control_pose(id).get("turn_rad", 0.0)), 0.1)
		assert_eq(center.controls.operate(id), "")
		view.refresh()
		assert_almost_eq(float(view.control_pose(id).get("turn_rad", 1.0)), 0.0, 0.01)
	for id: StringName in [OperatorControls.RESET, OperatorControls.PARTNER_RESET]:
		assert_eq(center.controls.operate(id), "")
		view.refresh()
		assert_gt(float(view.control_pose(id).get("depth_m", 0.0)), 0.0)
		await wait_process_frames(40)
		assert_almost_eq(float(view.control_pose(id).get("depth_m", 1.0)), 0.0, 0.0001)
