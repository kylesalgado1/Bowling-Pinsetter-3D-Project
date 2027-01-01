extends GutTest

const SpareShelf := preload("res://scripts/mechanics/spare_shelf.gd")
var hall: BowlingCenter
var shelf: SpareShelf
var _previous_mode: StringName


func before_each() -> void:
	ComponentRegistry.clear()
	_previous_mode = Config.game_mode
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	hall = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child_autofree(hall)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	shelf = SpareShelf.find(get_tree()) as SpareShelf


func after_each() -> void:
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(_previous_mode)


func _interact() -> void:
	var key := InputEventAction.new()
	key.action = &"interact"
	for pressed: bool in [true, false]:
		key.pressed = pressed
		get_viewport().push_input(key)
		await wait_physics_frames(2)


func test_each_replaceable_component_has_one_stocked_bin_for_all_lanes() -> void:
	# The shelf keeps the parts behind the faults that come up by themselves. A part that
	# breaks only in Mechanic Training is replaced at the machine with the F menu.
	var components := {}
	var training := {}
	var procedures := Config.core_data().procedures
	for code: String in procedures:
		for procedure: Dictionary in procedures[code]:
			var drawn := {}
			for variant: Array in FaultEffects.variants(code, procedure.cause_id):
				for effect: Dictionary in variant:
					drawn[effect.component_id] = true
			for step: Dictionary in procedure.steps:
				if step.interaction_type == "replace":
					(components if drawn.has(step.target_component_id) else training)[StringName(step.target_component_id)] = true
	assert_eq(SpareShelf.STOCK.size(), components.size())
	assert_eq(get_tree().get_node_count_in_group(SpareShelf.GROUP), 1)
	assert_not_null(shelf)
	if shelf == null:
		return
	var slots := {}
	for id: StringName in components:
		var key := SpareShelf.slot_name(id)
		assert_false(key.is_empty())
		assert_false(slots.has(key))
		slots[key] = id
		assert_false(SpareShelf.part_name(id).is_empty())
		for lane: int in range(1, 5):
			var mounted := ComponentRegistry.mounted_id(id, lane)
			assert_eq(SpareShelf.part_name(mounted), SpareShelf.part_name(id))
			assert_same(shelf.part(mounted), shelf.part(id))
			assert_eq(SpareShelf.slot_name(mounted), key)
		assert_eq(SpareShelf.part_of(shelf.part(id)), id)
	assert_gt(training.size(), 0)
	for id: StringName in training:
		if not components.has(id):
			assert_eq(SpareShelf.slot_name(id) + SpareShelf.part_name(id), "", str(id))
			assert_null(shelf.take(id), str(id))
	assert_eq(SpareShelf.part_name(&"table.assembly"), "")
	assert_null(shelf.take(&"table.assembly"))
	assert_eq(SpareShelf.part_of(ComponentRegistry.prop_node(&"parts_shelf")), &"")


func test_standing_by_the_shelf_can_pick_every_bin_and_return_a_kit() -> void:
	assert_not_null(shelf)
	if shelf == null:
		return
	var player := PlayerController.find(get_tree())
	var action := InteractionSystem.find(get_tree())
	var hand := HandGrab.find(get_tree())
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	var area := ServiceAisle.prop_aabb(&"parts_shelf")
	player.global_position = Vector3(area.get_center().x, area.position.y + 0.02, area.end.z + 0.64)
	player.velocity = Vector3.ZERO
	await wait_physics_frames(10)
	for id: StringName in SpareShelf.STOCK:
		var bin := shelf.part(id)
		var kit := bin.get_node("Kit") as Node3D
		assert_true(area.encloses(kit.global_transform * StuckObject.local_bounds(kit)), str(id))
		var ray := bin.global_position - player.eye.global_position
		player.set_look(atan2(-ray.x, -ray.z), atan2(ray.y, Vector2(ray.x, ray.z).length()))
		await wait_physics_frames(3)
		var hit := action.pick_from_camera()
		assert_eq(SpareShelf.part_of(hit.get("collider")), id, str(id))
		assert_lte(action.hit_distance(hit), InteractionSystem.HAND_REACH_M)
		await _interact()
		assert_eq(hand.held_kind, HandGrab.KIND_SPARE, str(id))
		assert_eq(hand.spare_id, id)
		var item := hand.held
		assert_not_null(item)
		if item == null:
			continue
		assert_true(item.find_children("*", "CollisionObject3D", true, false).is_empty())
		assert_false(item.find_children("*", "MeshInstance3D", true, false).is_empty())
		assert_null(shelf.take(ComponentRegistry.mounted_id(id, 4)), "a kit already in the hand cannot be taken twice")
		assert_false(kit.visible)
		assert_eq(SpareShelf.part_of(action.pick_from_camera().get("collider")), id, "empty bin accepts a return")
		await _interact()
		assert_true(kit.visible)
		assert_false(hand.is_holding())
		assert_eq(hand.spare_id, &"")
		assert_false(is_instance_valid(item))
	var meter := ServiceAisle.prop_aabb(&"tool_multimeter").get_center()
	assert_eq(action.pick(meter + Vector3.UP * 0.5, Vector3.DOWN).get("prop_id"), &"tool_multimeter")
