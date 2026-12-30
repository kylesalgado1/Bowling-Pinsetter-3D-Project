extends GutTest
## Removal, floor parking, retrieval, mounting and save round trips through the game services.

const MAIN: String = "res://scenes/bowling_center/main.tscn"

var center: BowlingCenter
var player: PlayerController
var hand: HandGrab
var hud: MechanicHud


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	center = (load(MAIN) as PackedScene).instantiate() as BowlingCenter
	add_child_autofree(center)
	await wait_physics_frames(3)
	var ui: UiRoot = UiRoot.find(get_tree())
	ui.close_all()
	hud = ui.panel("mechanic_hud") as MechanicHud
	player = center.services["player"] as PlayerController
	hand = center.services["hand"] as HandGrab
	center.saves.save_dir = "user://test_ladder_%d" % OS.get_process_id()
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")


func after_each() -> void:
	for action: StringName in [&"interact", &"jump", &"crouch", &"move_forward"]:
		Input.action_release(action)
	await wait_physics_frames(2)
	var folder: String = ProjectSettings.globalize_path(center.saves.save_dir)
	if DirAccess.dir_exists_absolute(folder):
		for file: String in DirAccess.get_files_at(folder):
			DirAccess.remove_absolute(folder.path_join(file))
		DirAccess.remove_absolute(folder)
	ComponentRegistry.clear()


func _at_foot(ladder: RearLadder) -> void:
	player.global_position = ladder.foot_approach() + Vector3.UP * 0.01
	player.velocity = Vector3.ZERO
	await wait_physics_frames(8)
	await _aim(ladder.placement_grip())


func _aim(target: Vector3) -> void:
	var to: Vector3 = target - player.eye.global_position
	player.set_look(atan2(-to.x, -to.z), atan2(to.y, Vector2(to.x, to.z).length()))
	await wait_physics_frames(3)
	await wait_process_frames(2)
	hud.refresh_crosshair()


func _interact() -> void:
	for pressed: bool in [true, false]:
		var event: InputEventAction = InputEventAction.new()
		event.action = &"interact"
		event.pressed = pressed
		Input.parse_input_event(event)
		await wait_process_frames(2)
	await wait_physics_frames(3)


func _walk(yaw: float) -> void:
	player.set_look(yaw, 0.0)
	Input.action_press(&"move_forward")
	await wait_physics_frames(20)
	Input.action_release(&"move_forward")
	await wait_physics_frames(25)


func _mounted_hit(ladder: RearLadder) -> bool:
	var at: Vector3 = ladder.mount_transform.origin + Vector3.UP * 0.50 * (ladder.platform_top_y() - ladder.base_y)
	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(at + Vector3.FORWARD * 0.15, at + Vector3.BACK * 0.08, PhysicsLayers.WORLD)
	var hit: Dictionary = center.get_world_3d().direct_space_state.intersect_ray(query)
	return HandGrab.carriable_of(hit.get("collider") as Node) == ladder


## The player needs the full 0.60 m body width at the landing, on the aisle
## and when crouched in front of the accelerator.
func _check_normal_clearance(feet: Vector3, height: float) -> void:
	var capsule: CapsuleShape3D = CapsuleShape3D.new()
	capsule.radius = PlayerController.CAPSULE_RADIUS
	capsule.height = height
	var query: PhysicsShapeQueryParameters3D = PhysicsShapeQueryParameters3D.new()
	query.shape = capsule
	query.collision_mask = player.collision_mask
	query.exclude = [player.get_rid()]
	query.margin = player.safe_margin
	query.transform.origin = feet + Vector3.UP * (height * 0.5 + 0.008)
	var hits: Array[Dictionary] = center.get_world_3d().direct_space_state.intersect_shape(query, 1)
	assert_true(hits.is_empty(), "normal clearance at %s, contacts %s" % [feet, hits])


func _remove_and_park(ladder: RearLadder) -> void:
	await _at_foot(ladder)
	assert_true(_mounted_hit(ladder))
	assert_string_contains(hud.prompt_label.text, "Climb Ladder")
	assert_string_contains(hud.prompt_label.text, "Remove Ladder")
	await _interact()
	assert_eq(hand.held, ladder)
	assert_eq(ladder.state, RearLadder.State.CARRIED)
	assert_false(_mounted_hit(ladder), "no collider remains behind")
	assert_false(ladder.can_climb_from(player.global_position, Vector3.BACK))
	assert_ne(ladder.carry_pick_up(player), "", "cannot take twice")
	player.set_look(0.0, 0.0)
	await wait_physics_frames(3)
	await _interact()
	assert_false(hand.is_holding(), hand.last_refusal)
	assert_eq(ladder.state, RearLadder.State.DETACHED)
	assert_false(ladder.can_climb_from(player.global_position, Vector3.BACK))
	assert_false(_mounted_hit(ladder))


func test_each_ladder_can_be_removed_parked_retrieved_and_installed() -> void:
	assert_eq(get_tree().get_nodes_in_group(RearLadder.GROUP).size(), 2)
	assert_null(RearLadder.for_gap(get_tree(), 2))
	var deck: ServiceAisle.Catwalk = CenterBuilding.find(get_tree()).aisle.catwalk
	for gap: int in [1, 3]:
		var ladder: RearLadder = RearLadder.for_gap(get_tree(), gap)
		var home: Transform3D = ladder.global_transform
		assert_eq(ladder.find_children("Rung*", "MeshInstance3D", true, false).size(), 4)
		assert_eq(ladder.find_children("*Grip", "MeshInstance3D", true, false).size(), 2)
		var landing: Rect2 = deck.passage_for_gap(gap).sections.front()
		assert_almost_eq(ladder.center_x(), landing.get_center().x, 0.0001)
		assert_lte(ladder.width_m, landing.size.x)
		assert_almost_eq(ladder.width_m, 0.250, 0.001)
		for side: String in ["Left", "Right"]:
			var rail: MeshInstance3D = ladder.find_child(side + "Rail", true, false) as MeshInstance3D
			var expected: float = landing.get_center().x + (-0.5 if side == "Left" else 0.5) * ladder.carry_span()
			assert_almost_eq(rail.global_position.x, expected, 0.0001)
		assert_true(landing.has_point(Vector2(ladder.top_center().x, ladder.top_center().z)))
		assert_almost_eq(ladder.top_rung().y + RearLadder.RAIL_SIZE_M * 0.5, ServiceAisle.Catwalk.DECK_Y, 0.001)
		assert_almost_eq(ladder.base_y, ServiceAisle.prop_aabb(&"mechanic_floor").end.y, 0.001)
		_check_normal_clearance(ladder.foot_approach(), PlayerController.CAPSULE_HEIGHT)
		_check_normal_clearance(ladder.climb_path(ladder.foot_approach())[1], PlayerController.CAPSULE_HEIGHT)
		_check_normal_clearance(ladder.top_center(), PlayerController.CAPSULE_HEIGHT)
		if gap == 1:
			assert_lt(ladder.front_z, ComponentRegistry.world_aabb(&"ball_accelerator.box").position.z)
			assert_lt(ladder.front_z, ComponentRegistry.world_aabb(&"ball_accelerator.assembly").position.z)
		await _remove_and_park(ladder)
		if gap == 1:
			var access: Vector3 = ladder.foot_approach()
			access.x = ComponentRegistry.world_aabb(&"ball_accelerator.box").get_center().x
			access.z = ladder.front_z - PlayerController.CAPSULE_RADIUS - 0.05
			_check_normal_clearance(access, PlayerController.CROUCH_HEIGHT)
		await _walk(0.0)
		Input.action_press(&"crouch")
		await wait_physics_frames(50)
		await _aim(ladder.placement_grip())
		assert_string_contains(hud.prompt_label.text, "Pick Up Ladder")
		await _interact()
		assert_eq(hand.held, ladder)
		Input.action_release(&"crouch")
		await wait_physics_frames(30)
		await _walk(PI)
		await _aim(home.origin + Vector3.UP)
		assert_string_contains(hud.prompt_label.text, "Install Ladder")
		await _interact()
		assert_false(hand.is_holding(), hand.last_refusal)
		assert_eq(ladder.global_transform, home)
		assert_true(_mounted_hit(ladder))
		assert_true(ladder.is_home())


func test_each_landing_fits_a_standing_mechanic_before_turning_sideways() -> void:
	for gap: int in [1, 3]:
		var ladder: RearLadder = RearLadder.for_gap(get_tree(), gap)
		await _at_foot(ladder)
		Input.action_press(&"jump")
		await wait_physics_frames(3)
		Input.action_release(&"jump")
		assert_true(player.is_climbing())
		await wait_physics_frames(180)
		assert_true(player.is_on_floor())
		assert_lt(player.global_position.distance_to(ladder.top_center()), 0.01)
		assert_false(player.is_sideways() or player.is_crouched())
		assert_true((player.get_node("Body") as CollisionShape3D).shape is CapsuleShape3D)
		assert_string_contains(player.sideways_hint(), "Toggle Sideways Movement")


func test_climbing_reserves_the_installed_ladder() -> void:
	var ladder: RearLadder = RearLadder.for_gap(get_tree(), 1)
	await _at_foot(ladder)
	Input.action_press(&"jump")
	await wait_physics_frames(3)
	Input.action_release(&"jump")
	assert_true(player.is_climbing())
	assert_string_contains(ladder.carry_pick_up(player), "finish climbing")
	await _interact()
	assert_true(ladder.is_home())
	assert_false(hand.is_holding())
	await wait_physics_frames(220)
	assert_almost_eq(player.global_position.y, ladder.platform_top_y(), 0.02)
	assert_false(player.is_sideways(), "the mechanic stands normally on the rear landing")
	# A player reaching down to lift it at the top can snap it back without
	# being stranded up on the maintenance platform.
	Input.action_press(&"crouch")
	await wait_physics_frames(50)
	assert_true(player.is_crouched() and not player.is_sideways())
	await _aim(ladder.top_rung())
	assert_string_contains(hud.prompt_label.text, "Remove Ladder")
	await _interact()
	assert_eq(hand.held, ladder)
	assert_string_contains(hud.crosshair_view()["prompt"], "Install Ladder")
	await _interact()
	assert_true(ladder.is_home(), hand.last_refusal)
	assert_false(hand.is_holding())
	Input.action_release(&"crouch")
	player.set_look(0.0, 0.0)
	await wait_physics_frames(25)
	Input.action_press(&"jump")
	await wait_physics_frames(3)
	Input.action_release(&"jump")
	assert_true(player.is_climbing())
	await wait_physics_frames(180)
	assert_lt(player.global_position.distance_to(ladder.foot_approach()), 0.025)
	assert_false(player.is_sideways(), "recover the full standing profile in the aisle")


func test_independent_states_and_positions_survive_loading() -> void:
	var first: RearLadder = RearLadder.for_gap(get_tree(), 1)
	var second: RearLadder = RearLadder.for_gap(get_tree(), 3)
	await _remove_and_park(first)
	var parked: Transform3D = first.global_transform
	await _at_foot(second)
	await _interact()
	assert_eq(hand.held, second)
	assert_ne(first.carry_pick_up(player), "", "the carried ladder already occupies both hands")
	assert_eq(center.saves.save_slot(1), "")
	await _interact()
	assert_true(second.is_home(), hand.last_refusal)
	center.lane.controller.start_lane(42, Config.MODE_FREE_BOWLING)
	await wait_physics_frames(3)
	assert_true(first.is_home())
	assert_eq(center.saves.load_slot(1), "")
	await wait_physics_frames(3)
	assert_eq(first.state, RearLadder.State.DETACHED)
	assert_true(first.global_transform.is_equal_approx(parked))
	assert_eq(hand.held, second)
	assert_true(second.carried)
	assert_false(_mounted_hit(first))
	assert_false(_mounted_hit(second))
	# At the first ladder's empty mount, the second cannot snap into its place.
	player.global_position = first.foot_approach()
	player.set_look(PI, 0.0)
	await wait_physics_frames(8)
	await _interact()
	assert_eq(hand.held, second)
	assert_eq(first.state, RearLadder.State.DETACHED)
	assert_string_contains(hand.last_refusal, "between lanes 03 and 04")


func test_blocked_floor_placement_keeps_the_ladder_in_both_hands() -> void:
	var ladder: RearLadder = RearLadder.for_gap(get_tree(), 1)
	await _at_foot(ladder)
	await _interact()
	var block: StaticBody3D = StaticBody3D.new()
	var collider: CollisionShape3D = CollisionShape3D.new()
	var shape: BoxShape3D = BoxShape3D.new()
	shape.size = Vector3(0.16, 0.3, 0.16)
	collider.shape = shape
	block.add_child(collider)
	block.collision_layer = PhysicsLayers.WORLD
	center.add_child(block)
	var near_end: float = (ladder.platform_top_y() - ladder.base_y) * 0.45
	block.global_position = player.global_position + Vector3.FORWARD * RearLadder.PLACE_AHEAD_M + Vector3.RIGHT * near_end
	player.set_look(0.0, 0.0)
	await wait_physics_frames(3)
	assert_string_contains(hud.crosshair_view()["prompt"], "behind the grating")
	await _interact()
	assert_eq(hand.held, ladder, "even the end of the ladder must be clear")
	assert_eq(ladder.state, RearLadder.State.CARRIED)
	assert_string_contains(hand.last_refusal, "no room")
	block.queue_free()
	await wait_physics_frames(3)
	await _interact()
	assert_eq(ladder.state, RearLadder.State.DETACHED)
	assert_false(hand.is_holding())


func test_invalid_ladder_saves_are_refused_before_scene_reset() -> void:
	var first: RearLadder = RearLadder.for_gap(get_tree(), 1)
	await _remove_and_park(first)
	var records: Dictionary = RearLadder.save_all(get_tree())
	records[String(RearLadder.id_for_gap(3))] = records[String(first.ladder_id)].duplicate()
	assert_ne(RearLadder.check_placements(get_tree(), records), "", "no two ladders can occupy the same spot")
	records[String(first.ladder_id)]["z"] = -17.0
	assert_ne(RearLadder.check_placements(get_tree(), records), "", "no detached ladder on a bowling lane")
	records[String(first.ladder_id)] = {"state": "CARRIED"}
	records[String(RearLadder.id_for_gap(3))] = {"state": "CARRIED"}
	assert_ne(RearLadder.check_save(records), "", "no duplicate hands")
	assert_eq(first.state, RearLadder.State.DETACHED)


func test_legacy_division_ladder_is_retired_without_discarding_pair_states() -> void:
	var first: RearLadder = RearLadder.for_gap(get_tree(), 1)
	await _remove_and_park(first)
	var parked: Transform3D = first.global_transform
	var old: Dictionary = RearLadder.save_all(get_tree())
	old["ladder_02_03"] = {"state": "CARRIED"}
	assert_eq(RearLadder.check_save(old), "")
	assert_eq(RearLadder.check_placements(get_tree(), old), "")
	first.go_home()
	RearLadder.restore_all(get_tree(), old)
	assert_eq(first.state, RearLadder.State.DETACHED)
	assert_true(first.global_transform.is_equal_approx(parked))
	assert_false(hand.is_holding())
	assert_true(RearLadder.for_gap(get_tree(), 3).is_home())
	assert_false(RearLadder.save_all(get_tree()).has("ladder_02_03"))
	old.erase("ladder_03_04")
	assert_ne(RearLadder.check_save(old), "", "a real pair cannot be missing")
