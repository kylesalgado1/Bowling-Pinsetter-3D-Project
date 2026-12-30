extends GutTest
## From the grating behind each elevator, use the actual caps and toggle.

var hall: BowlingCenter
var player: PlayerController
var interaction: InteractionSystem
var previous_mode: StringName


func before_each() -> void:
	ComponentRegistry.clear()
	previous_mode = Config.game_mode
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	hall = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child_autofree(hall)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	player = PlayerController.find(get_tree())
	interaction = InteractionSystem.find(get_tree())
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")


func after_each() -> void:
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(previous_mode)


func _stand_at_box(number: int) -> Node3D:
	var box := ComponentRegistry.node_of(ComponentRegistry.mounted_id(&"controls.rear_control_box", number))
	var grate := ComponentRegistry.world_aabb(&"lane.mechanic_walkway" if number <= 2 else &"lane.mechanic_walkway@3")
	var side := 1.0 if number % 2 else -1.0
	player.global_position = Vector3(box.global_position.x + side * 0.35, grate.end.y + 0.02, box.global_position.z - 0.72)
	player.velocity = Vector3.ZERO
	await wait_physics_frames(24)
	assert_true(player.is_on_floor())
	return box


func _aim(target: Vector3, id: StringName) -> void:
	var to := target - player.eye.global_position
	player.set_look(atan2(-to.x, -to.z), atan2(to.y, Vector2(to.x, to.z).length()))
	await wait_physics_frames(3)
	assert_eq(interaction.hovered_id, id, "rear target %s" % id)
	assert_lte(interaction.hit_distance(interaction.hovered_hit), InteractionSystem.HAND_REACH_M)


func _press(action: StringName = &"operate_machine") -> void:
	var event := InputEventAction.new()
	event.action = action
	event.pressed = true
	get_viewport().push_input(event)
	event.pressed = false
	get_viewport().push_input(event)
	await wait_physics_frames(3)


func test_rear_nexgen_toggle_tracks_catwalk_but_keeps_mechanic_stop_independent() -> void:
	for number: int in range(1, 5):
		var box := await _stand_at_box(number)
		var front := ComponentRegistry.mounted_id(OperatorControls.STOP_RUN, number)
		var rear := ComponentRegistry.mounted_id(OperatorControls.MECHANIC_STOP, number)
		var machine := hall.lane.controller.machine(number)
		await _aim(box.global_position + Vector3.FORWARD * 0.056, front)
		var run_pose := ComponentRegistry.node_of(front).transform
		var toggle := interaction.hovered_hit.collider.get_parent() as Node3D
		var toggle_pose := toggle.transform
		await _press()
		assert_true(machine.safety.stop_run_at_stop)
		assert_false(machine.safety.mechanic_stop_switch_off)
		assert_ne(ComponentRegistry.node_of(front).transform, run_pose)
		assert_ne(toggle.transform, toggle_pose)
		var rear_set := ComponentRegistry.mounted_id(&"controls.rear_set_switch", number)
		await _aim(ComponentRegistry.world_aabb(rear_set).get_center(), rear_set)
		await _press()
		assert_false(interaction.last_result.allowed, "SET cannot bypass STOP")
		assert_false(hall.lane.cycles[number - 1].running)
		assert_eq(hall.controls.operate(front), "")
		await wait_physics_frames(3)
		assert_false(machine.safety.stop_run_at_stop)
		assert_eq(toggle.transform, toggle_pose)
		await _aim(ComponentRegistry.world_aabb(rear).get_center(), rear)
		await _press()
		assert_true(machine.safety.mechanic_stop_switch_off)
		assert_false(machine.safety.stop_run_at_stop)
		await _press()
		assert_false(machine.safety.mechanic_stop_switch_off)


func test_rear_reset_and_set_drive_only_their_own_deck() -> void:
	for number: int in range(1, 5):
		var box := await _stand_at_box(number)
		var cycle := hall.lane.cycles[number - 1]
		cycle.deck.reset_all(1 << number)
		var cap := box.get_node("controls_rear_control_box__mesh_01") as MeshInstance3D
		var unpressed := cap.transform
		await _aim(cap.to_global(cap.get_aabb().get_center()), ComponentRegistry.mounted_id(OperatorControls.RESET, number))
		await _press(&"interact")
		var result := interaction.perform_by_player(InteractionSystem.OPERATE_CONTROL)
		assert_true(result.allowed, result.reason)
		assert_true(cycle.running)
		await wait_physics_frames(2)
		assert_ne(cap.transform, unpressed)
	for cycle: PinsetterCycle in hall.lane.cycles:
		assert_true(await wait_until(cycle.is_ready, 40.0))
		assert_eq(cycle.deck.standing_mask(), PinsetterCycle.FULL_RACK)
	for number: int in range(1, 5):
		await _stand_at_box(number)
		var button := ComponentRegistry.mounted_id(&"controls.rear_set_switch", number)
		await _aim(ComponentRegistry.world_aabb(button).get_center(), button)
		await _press()
		assert_true(hall.lane.cycles[number - 1].running)
	for cycle: PinsetterCycle in hall.lane.cycles:
		assert_true(await wait_until(cycle.is_ready, 40.0))
		assert_eq(cycle.deck.standing_mask(), 1 << cycle.view.number)
	assert_true(hall.lane.controller.deliveries.is_empty())


func test_ba_pair_can_complete_the_timed_restart_entirely_at_the_rear() -> void:
	var lane := hall.lane.controller
	lane.clock_running = false
	assert_true(lane.second_pair.inject_variant(1, "BA", "as_cable_disconnected"))
	for number: int in [3, 4]:
		var box := await _stand_at_box(number)
		await _aim(box.global_position + Vector3.FORWARD * 0.056, ComponentRegistry.mounted_id(OperatorControls.STOP_RUN, number))
		await _press()
	assert_true(lane.interact(&"ball_accelerator.as_cable@3", &"connect").validated)
	lane.advance_clock(4.9)
	assert_true(lane.second_pair.link.latched)
	lane.advance_clock(0.2)
	assert_false(lane.second_pair.link.latched)
	for number: int in [4, 3]:
		var box := await _stand_at_box(number)
		await _aim(box.global_position + Vector3.FORWARD * 0.056, ComponentRegistry.mounted_id(OperatorControls.STOP_RUN, number))
		await _press()
		assert_ne(lane.machine_state(number), &"running")
		if number == 4:
			var cap := box.get_node("controls_rear_control_box__mesh_01") as MeshInstance3D
			await _aim(cap.to_global(cap.get_aabb().get_center()), &"nexgen.reset_button@4")
		else:
			await _aim(ComponentRegistry.world_aabb(&"controls.rear_set_switch@3").get_center(), &"controls.rear_set_switch@3")
		await _press()
		assert_eq(lane.machine_state(number), &"running")
		assert_false(lane.is_case_open(number))
	assert_true(lane.pair.link.energized())
	assert_true(lane.deliveries.is_empty())


func test_rebinding_replaces_rear_targets(pending_free: Variant = use_parameters([true, false])) -> void:
	var id := &"controls.rear_control_box"
	var old := ComponentRegistry.node_of(id)
	var machine := (load("res://assets/models/pinsetter.glb") as PackedScene).instantiate()
	var fresh := MachinePairAssembly.components(machine)[id] as Node3D
	fresh.get_parent().remove_child(fresh)
	machine.free()
	old.get_parent().add_child(fresh)
	fresh.global_transform = old.global_transform
	ComponentRegistry.unregister_scene(old)
	old.queue_free()
	if not pending_free:
		await wait_physics_frames(2)
	ComponentRegistry.register_scene(fresh, "pinsetter")
	hall.lane.pair_view.bind()
	await _stand_at_box(1)
	await _aim(fresh.global_position + Vector3.FORWARD * 0.056, OperatorControls.STOP_RUN)
	await _press()
	assert_false(hall.controls.stop_run_at_run())
	var cap := fresh.get_node("controls_rear_control_box__mesh_01") as MeshInstance3D
	await _aim(cap.to_global(cap.get_aabb().get_center()), OperatorControls.RESET)
