extends GutTest
## ComponentStateView (SPEC section 12): only the core's allowed interaction results move a part's
## picture (a removed part sits on the workbench, a detached one is pulled away, reinstall puts it
## back); refused interactions and the real nodes are never changed. The J1 data has no remove /
## detach steps, so the allowed results are emitted on the bus as the core would.

var lane: BowlingLane = null
var holder: Node3D = null
var services: Dictionary = {}

const PART: StringName = &"table.switch_ts1"


func before_each() -> void:
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	ComponentRegistry.clear()
	lane = BowlingLane.new()
	add_child_autofree(lane)
	await wait_physics_frames(3)
	holder = Node3D.new()
	add_child_autofree(holder)
	services = InteractionServices.install(holder, lane)
	await wait_physics_frames(2)


func after_each() -> void:
	lane = null
	holder = null
	services = {}
	await wait_physics_frames(1)
	ComponentRegistry.clear()


func _view() -> ComponentStateView:
	return services["state_view"]


func _meshes(node: Node3D) -> Array[MeshInstance3D]:
	var result: Array[MeshInstance3D] = []
	if node is MeshInstance3D:
		result.append(node as MeshInstance3D)
	for child: Node in node.find_children("*", "MeshInstance3D", true, false):
		result.append(child as MeshInstance3D)
	return result


func test_removed_part_goes_to_the_workbench_and_comes_back() -> void:
	var view: ComponentStateView = _view()
	var node: Node3D = ComponentRegistry.node_of(PART)
	var home: Transform3D = node.global_transform
	var meshes: Array[MeshInstance3D] = _meshes(node)
	assert_gt(meshes.size(), 0)
	var fades: Array[float] = []
	for mesh: MeshInstance3D in meshes:
		fades.append(mesh.transparency)
	EventBus.interaction_result.emit(PART, &"remove", true, "")
	assert_eq(view.state_of(PART), ComponentStateView.STATE_REMOVED)
	var copy: Node3D = view.copy_of(PART)
	assert_not_null(copy)
	assert_eq(copy.find_children("*", "CollisionObject3D", true, false).size(), 0)
	var bench: AABB = ServiceAisle.prop_aabb(&"workbench")
	var copy_box: AABB = AABB()
	var first: bool = true
	for mesh: MeshInstance3D in _meshes(copy):
		var box: AABB = mesh.global_transform * mesh.get_aabb()
		copy_box = box if first else copy_box.merge(box)
		first = false
	var c: Vector3 = copy_box.get_center()
	assert_true(c.x > bench.position.x and c.x < bench.end.x and c.z > bench.position.z and c.z < bench.end.z, "on the workbench: %s in %s" % [c, bench])
	assert_almost_eq(copy_box.position.y, bench.end.y, 0.02, "resting on its top")
	for mesh: MeshInstance3D in meshes:
		assert_eq(mesh.transparency, 1.0, "gone from its place")
	assert_true(node.global_transform.is_equal_approx(home), "the real node did not move")
	# Reinstall: back in place, the copy gone, the real meshes exactly as before.
	EventBus.interaction_result.emit(PART, &"reinstall", true, "")
	assert_eq(view.state_of(PART), ComponentStateView.STATE_IN_PLACE)
	assert_null(view.copy_of(PART))
	for i: int in meshes.size():
		assert_eq(meshes[i].transparency, fades[i])
	await wait_process_frames(2)
	assert_false(is_instance_valid(copy))


func test_detach_and_disconnect_pull_the_part_away() -> void:
	var view: ComponentStateView = _view()
	var node: Node3D = ComponentRegistry.node_of(PART)
	EventBus.interaction_result.emit(PART, &"detach", true, "")
	assert_eq(view.state_of(PART), ComponentStateView.STATE_DETACHED)
	assert_almost_eq(view.copy_of(PART).global_position.distance_to(node.global_position), ComponentStateView.DETACH_OFFSET_M, 0.001)
	EventBus.interaction_result.emit(PART, &"disconnect", true, "")
	assert_eq(view.state_of(PART), ComponentStateView.STATE_DISCONNECTED)
	assert_almost_eq(view.copy_of(PART).global_position.distance_to(node.global_position), ComponentStateView.DISCONNECT_OFFSET_M, 0.001)
	# The core reports the part connected again (whatever did it): it is back in place.
	EventBus.component_state_changed.emit(PART, ComponentStore.FIELD_CONNECTION, "connected")
	assert_eq(view.state_of(PART), ComponentStateView.STATE_IN_PLACE)
	assert_null(view.copy_of(PART))
	assert_eq(view.connection.get(String(PART)), "connected")
	# A disconnection without an allowed player interaction (a fault) shows nothing.
	EventBus.component_state_changed.emit(PART, ComponentStore.FIELD_CONNECTION, "disconnected")
	assert_eq(view.state_of(PART), ComponentStateView.STATE_IN_PLACE)
	EventBus.interaction_result.emit(PART, &"replace", true, "")
	assert_eq(view.state_of(PART), ComponentStateView.STATE_REPLACED)
	assert_null(view.copy_of(PART), "a replaced part is in place")
	EventBus.lane_reset.emit()
	assert_eq(view.state_of(PART), ComponentStateView.STATE_IN_PLACE)


func test_refused_interactions_change_nothing() -> void:
	var view: ComponentStateView = _view()
	EventBus.interaction_result.emit(PART, &"remove", false, "not isolated")
	assert_eq(view.state_of(PART), ComponentStateView.STATE_IN_PLACE)
	# The real core refuses removing the switch (no documented step): nothing is shown.
	EventBus.mechanic_stop_switch_changed.emit(false)
	var result: InteractionResult = lane.controller.interact(PART, &"remove")
	assert_false(result.allowed)
	assert_eq(view.state_of(PART), ComponentStateView.STATE_IN_PLACE)
	assert_null(view.copy_of(PART))
